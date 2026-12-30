"""Activation and per-request authorization. Store no codes in clear text."""

import asyncio
import base64
import hashlib
import re
import secrets
import time
from collections import Counter
from enum import IntEnum
from typing import Literal

from cryptography.hazmat.primitives.asymmetric import ec
from pyattest.attestation import Attestation
from pyattest.configs.apple import AppleConfig
from pydantic import BaseModel, ConfigDict, Field

import android_attestation as android_proof
from settings import CONFIG, EXAMPLE

APP_ID = CONFIG.apple_app_id

PAUSED = CONFIG.control_dir / "disabled"
UPLOADS, UPLOADS_PER_SOURCE = CONFIG.activation_uploads, CONFIG.activation_uploads_per_peer
RECOVERY_SEATS = 10


class Grant(IntEnum):
    # Stored in the original devices.paired column. Older workers deny unknown values.
    STANDARD = 0
    DEVELOPMENT = 1
    UNLOCKED = 2
    RECOVERY = 3


def digest(code):
    normalized = code.strip().upper()
    if not re.fullmatch("[A-Z0-9-]{6,48}", normalized):
        raise ValueError()
    return hashlib.sha256(normalized.encode()).hexdigest()


class Activation(BaseModel):
    model_config = ConfigDict(extra="forbid")
    op: Literal[
        "challenge", "activate", "publicChallenge", "publicActivate",
        "check", "resume", "catalog", "personalChallenge", "personalActivate",
    ]
    publicKey: str = Field(max_length=88)
    code: str = Field(default="", max_length=48)
    challenge: str = Field(default="", max_length=64)
    keyID: str = Field(default="", max_length=64)
    androidChain: list[str] = Field(default_factory=list, max_length=8)
    proof: str = Field(default="", max_length=48000)

    @property
    def automatic(self):
        return self.op in ("publicChallenge", "publicActivate")

    def public(self, kid):
        point = base64.b64decode(self.publicKey, validate=True)
        if len(point) != 65 or hashlib.sha256(point).hexdigest() != kid:
            raise ValueError()
        return ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), point)


async def attest(data, nonce):
    config = AppleConfig(base64.b64decode(data.keyID, validate=True), APP_ID, production=True)
    proof = Attestation(base64.b64decode(data.proof, validate=True), nonce, config)
    await proof.verify()
    # Require Apple's specific App Attest trust anchor and format.
    chain = list(proof.data["certs"].iter_certs(include_root=True))
    if (
        chain[0].dump() != config.root_ca.dump()
        or proof.data["data"]["raw"]["fmt"] != "apple-appattest"
    ):
        raise ValueError()


class Access:
    def __init__(self, db):
        self.db = db
        self.developers = set()
        if CONFIG is not EXAMPLE:
            for name in ("developer.keypoint", "android.keypoint"):
                path = CONFIG.control_dir / name
                if path.exists():
                    self.developers.add(path.read_bytes())
        self.revocations = android_proof.Revocations()
        self.enrollments = Counter()
        self.android_proofs = Counter()
        self.recovery_events = Counter()
        self.challenges = {}
        self.sources = {}
        self.salt = secrets.token_bytes(16)
        self.uploads = {}
        self.upload_salt = secrets.token_bytes(16)
        self.window = 0
        self.starts = 0
        db.executescript("""
        CREATE TABLE IF NOT EXISTS codes(
            hash TEXT PRIMARY KEY, state TEXT NOT NULL CHECK(state IN ('active','paused','revoked')),
            expires INTEGER, capacity INTEGER);
        CREATE TABLE IF NOT EXISTS public_invitation(
            id INTEGER PRIMARY KEY CHECK(id=1), code TEXT NOT NULL REFERENCES codes(hash));
        CREATE TABLE IF NOT EXISTS devices(
            kid TEXT PRIMARY KEY, public BLOB NOT NULL, code TEXT NOT NULL, paired INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS recovery(
            code TEXT PRIMARY KEY, redeemed INTEGER);
        CREATE INDEX IF NOT EXISTS by_code ON devices(code);
        CREATE TABLE IF NOT EXISTS suspensions(kid TEXT PRIMARY KEY, until INTEGER);
        CREATE TABLE IF NOT EXISTS personal(kid TEXT PRIMARY KEY, public BLOB NOT NULL);
        DROP TRIGGER IF EXISTS remove_suspension;
        CREATE TRIGGER remove_suspension AFTER DELETE ON devices
        WHEN NOT EXISTS (SELECT 1 FROM personal WHERE kid=OLD.kid)
        BEGIN DELETE FROM suspensions WHERE kid=OLD.kid; END;
        """)

    def suspended(self, kid):
        return self.db.execute(
            "SELECT 1 FROM suspensions WHERE kid=? AND (until IS NULL OR until>?)",
            (kid, int(time.time())),
        ).fetchone()

    def personal_key(self, kid):
        row = self.db.execute("SELECT public FROM personal WHERE kid=?", (kid,)).fetchone()
        if row and not self.suspended(kid):
            return ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), row[0])

    def personal_register(self, kid, data):
        # The request signature proves possession. This key only authorizes BYOK.
        if data.code or data.keyID or data.proof or data.androidChain:
            return 400, {}
        if self.suspended(kid):
            return 423, {}
        slot = (kid, "personal")
        if data.op == "personalChallenge":
            if data.challenge:
                return 400, {}
            token = secrets.token_hex(32)
            self.challenges[slot] = (time.monotonic() + 180, token)
            return 200, {"challenge": token, "attest": False}
        item = self.challenges.get(slot)
        if not item or item[0] <= time.monotonic() or item[1] != data.challenge:
            return 422, {}
        del self.challenges[slot]
        point = base64.b64decode(data.publicKey, validate=True)
        with self.db:
            self.db.execute("BEGIN IMMEDIATE")
            if PAUSED.exists() or self.suspended(kid) or item[0] <= time.monotonic():
                return 423, {}
            added = self.db.execute("INSERT OR IGNORE INTO personal VALUES(?,?)", (kid, point)).rowcount
        self.enrollments["new.byok"] += added
        return 200, {}

    def registration(self, kid):
        now = int(time.time())
        row = self.db.execute(
            """SELECT public, paired, state, expires, EXISTS (
                SELECT 1 FROM suspensions s WHERE s.kid=devices.kid AND (until IS NULL OR until>?))
            FROM devices JOIN codes ON devices.code=codes.hash WHERE kid=?""",
            (now, kid),
        ).fetchone()
        if not row:
            return 410, None
        point, grant, state, expires, suspended = row
        if suspended:
            return 423, None
        if state not in ("active", "paused") or (expires is not None and expires <= now):
            return 410, None
        if grant not in tuple(Grant):
            return 503, None
        if grant == Grant.DEVELOPMENT and point not in self.developers:
            return 410, None
        if grant == Grant.UNLOCKED and not CONFIG.unlocked_daily_micros:
            return 503, None
        return 200, (point, grant)

    def lookup(self, kid):
        _, registration = self.registration(kid)
        if registration is None:
            return None
        return ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), registration[0])

    def recovery(self, code):
        return self.db.execute("SELECT redeemed FROM recovery WHERE code=?", (code,)).fetchone()

    def allowed(self, code, kid):
        recovery = self.recovery(code)
        if recovery:
            # A consumed invitation can only reconnect its original, still-current
            # grant. Switching codes, upgrading or revoking never frees it for reuse.
            existing = self.db.execute(
                "SELECT code,paired FROM devices WHERE kid=?", (kid,)
            ).fetchone()
            if recovery[0] is None:
                if existing:
                    return None
            elif existing != (code, Grant.RECOVERY):
                return None
        return self.db.execute(
            """SELECT 1 FROM codes WHERE hash=? AND state='active'
            AND (expires IS NULL OR expires>?)
            AND NOT EXISTS (SELECT 1 FROM suspensions WHERE kid=? AND (until IS NULL OR until>?))
            AND (capacity IS NULL OR capacity>(SELECT COUNT(*) FROM devices WHERE code=? AND kid!=?))""",
            (code, int(time.time()), kid, int(time.time()), code, kid),
        ).fetchone()

    def expire(self):
        with self.db:
            self.db.execute("DELETE FROM suspensions WHERE until<=?", (int(time.time()),))
        if int(time.monotonic()) // 60 != self.window:
            self.sources.clear()
        self.challenges = {k: v for k, v in self.challenges.items() if v[0] > time.monotonic()}

    def throttle(self, peer):
        # Caddy overwrites the peer header. Keep only per-minute opaque buckets,
        # bounded by the global ceiling even if every request is from a new peer.
        minute = int(time.monotonic()) // 60
        if minute != self.window:
            self.starts = 0
            self.window = minute
            self.sources.clear()
            self.salt = secrets.token_bytes(16)
        if self.starts >= CONFIG.activations_per_minute:
            return False
        bucket = hashlib.blake2s(peer.encode(), key=self.salt, digest_size=16).digest()
        count = self.sources.get(bucket, 0)
        if count >= CONFIG.activations_per_peer_minute:
            return False
        self.sources[bucket] = count + 1
        self.starts += 1
        return True

    def begin_upload(self, peer):
        # Unfinished activation bodies need no invitation. Bound them well below
        # the worker's connection limit so they cannot block existing users.
        source = hashlib.blake2s(peer.encode(), key=self.upload_salt, digest_size=16).digest()
        if (
            sum(self.uploads.values()) >= UPLOADS
            or self.uploads.get(source, 0) >= UPLOADS_PER_SOURCE
        ):
            return None
        self.uploads[source] = self.uploads.get(source, 0) + 1
        return source

    def end_upload(self, source):
        self.uploads[source] -= 1
        if not self.uploads[source]:
            del self.uploads[source]

    async def android_grant(self, data, point):
        try:
            blocked = await self.revocations.get()
            boot, factory = await asyncio.to_thread(android_proof.verify, data, point, blocked)
        except android_proof.VerifierUnavailable:
            self.android_proofs["verifier_unavailable"] += 1
            return 503, None
        except android_proof.Unavailable:
            self.android_proofs["revocations_unavailable"] += 1
            return 503, None
        except Exception as exc:  # noqa: BLE001 - Fail closed without logging request data.
            self.android_proofs[android_proof.failure_reason(exc)] += 1
            return 422, None
        grant = Grant.STANDARD
        if boot is android_proof.BootState.UNLOCKED and CONFIG.unlocked_daily_micros:
            grant = Grant.UNLOCKED
        elif boot is not android_proof.BootState.VERIFIED:
            self.android_proofs["boot_denied"] += 1
            return 422, None
        self.android_proofs[boot.value + ("_factory" if factory else "")] += 1
        return 200, grant

    async def check(self, kid, data, registration):
        # This path can only confirm an existing grant. It never creates or replaces one.
        point, grant = registration
        if data.code or data.keyID:
            return 400, {}
        if not data.challenge:
            if data.androidChain or data.proof:
                return 400, {}
            if data.op == "check" or grant != Grant.UNLOCKED:
                return 200, {}
            token = secrets.token_hex(32)
            self.challenges[(kid, "resume")] = (time.monotonic() + 180, token)
            return 200, {"challenge": token, "attest": True}

        if data.op != "resume" or grant != Grant.UNLOCKED or not data.proof or not data.androidChain:
            return 422, {}
        item = self.challenges.get((kid, "resume"))
        if not item or item[0] <= time.monotonic() or item[1] != data.challenge:
            return 422, {"reason": "retry_registration"}
        del self.challenges[(kid, "resume")]
        status, verified = await self.android_grant(data, point)
        if status != 200:
            return status, {}
        if PAUSED.exists() or item[0] <= time.monotonic():
            return 503, {}
        status, current = self.registration(kid)
        if status != 200:
            return status, {}
        if current != registration or verified != grant:
            return 422, {}
        return 200, {}

    def public_code(self):
        row = self.db.execute(
            "SELECT code FROM public_invitation JOIN codes ON hash=code WHERE state='active'"
        ).fetchone()
        return row[0] if row else None

    async def register(self, kid, data):
        point = base64.b64decode(data.publicKey, validate=True)
        automatic = data.automatic
        if automatic:
            if "code" in data.model_fields_set:
                return 400, {}
            if self.suspended(kid):
                return 423, {}
            status, _ = self.registration(kid)
            if status == 200 and data.op == "publicChallenge":
                # Lost local settings must never move a manual or recovery grant.
                # The client still needs the normal signed check / unlocked resume.
                return 200, {"registered": True}
            if status != 410:
                return (409 if status == 200 else status), {}
            code = self.public_code()
            if not code:
                return 428, {}
        else:
            code = digest(data.code)
        if not self.allowed(code, kid):
            return 403, {}
        recovery = self.recovery(code)
        if data.op in ("challenge", "publicChallenge"):
            if data.challenge or data.keyID or data.proof or data.androidChain:
                return 400, {}
            # A fresh, signed challenge is required even on reactivation.
            token = secrets.token_hex(32)
            self.challenges[kid] = (time.monotonic() + 180, code, token)
            if recovery:
                self.recovery_events["challenge"] += 1
                return 200, {"challenge": token, "attest": False}
            known = self.db.execute(
                "SELECT 1 FROM devices WHERE kid=? AND paired=0", (kid,)
            ).fetchone()
            return 200, {"challenge": token, "attest": point not in self.developers and not known}
        item = self.challenges.get(kid)
        if not item or item[0] <= time.monotonic() or item[1:] != (code, data.challenge):
            return 403, {"reason": "retry_registration"}
        del self.challenges[kid]
        known = self.db.execute("SELECT 1 FROM devices WHERE kid=? AND paired=0", (kid,)).fetchone()
        # Only standard grants can reuse a previous proof. A returning
        # unlocked installation must attest on each new activation.
        paired = point in self.developers and not known
        grant = Grant.DEVELOPMENT if paired else Grant.STANDARD
        if recovery:
            if data.proof or data.keyID or data.androidChain:
                return 403, {}
            grant = Grant.RECOVERY
        elif data.androidChain:
            if paired or known or not data.proof or data.keyID:
                self.android_proofs["unexpected_fields"] += 1
                return 422, {}
            status, grant = await self.android_grant(data, point)
            if status != 200:
                return status, {}
        elif not paired and not known:
            # Bind Apple's proof to the exact signing key and one-time server nonce.
            if not data.keyID or not data.proof:
                return 403, {}
            try:
                await attest(data, bytes.fromhex(data.challenge) + point)
            except Exception:  # Reject unverified devices without exposing proof details.
                self.enrollments["proof.apple_rejected"] += 1
                return (422 if automatic else 403), {}
        if PAUSED.exists() or item[0] <= time.monotonic():
            return 403, {"reason": "retry_registration"}
        with self.db:
            self.db.execute("BEGIN IMMEDIATE")
            if automatic:
                # Attestation can outlive a pause, revocation or concurrent enrollment.
                if self.public_code() != code:
                    return 428, {}
                if self.registration(kid)[0] != 410:
                    return 409, {}
            if not self.allowed(code, kid):
                return 403, {}
            if recovery and recovery[0] is None:
                # First successful signed activation consumes the code atomically.
                # Only the redemption deadline expires, not the resulting grant.
                if not self.db.execute(
                    "UPDATE recovery SET redeemed=? WHERE code=? AND redeemed IS NULL",
                    (int(time.time()), code),
                ).rowcount:
                    return 403, {}
                self.db.execute("UPDATE codes SET expires=NULL WHERE hash=?", (code,))
            added = not self.db.execute("SELECT 1 FROM devices WHERE kid=?", (kid,)).fetchone()
            self.db.execute(
                """INSERT INTO devices VALUES(?,?,?,?)
                ON CONFLICT(kid) DO UPDATE SET public=excluded.public, code=excluded.code, paired=excluded.paired""",
                (kid, point, code, grant),
            )
        if added:
            self.enrollments["new.managed"] += 1
            if recovery:
                self.enrollments["new.recovery"] += 1
            elif automatic:
                self.enrollments["new.automatic"] += 1
        return 200, {}
