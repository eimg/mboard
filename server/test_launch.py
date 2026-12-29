"""Synthetic Android attestation, counter and queue checks. Never contact production."""

import asyncio
import base64
import datetime as dt
import hashlib
import json
import sqlite3
import unittest
from types import SimpleNamespace
from unittest.mock import AsyncMock, patch

from asn1crypto import parser
from cryptography import x509
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.verification import VerificationError

import android_attestation as android
import codes
import enrollment
import pilot
import test_pilot


def b64(data):
    return base64.b64encode(data).decode()


def cert(key, subject, issuer, authority, serial, desc=None, *, expired=False):
    now = dt.datetime.now(dt.UTC)
    if expired:
        now -= dt.timedelta(days=1)
    builder = (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(issuer)
        .public_key(key.public_key())
        .serial_number(serial)
        .not_valid_before(now - dt.timedelta(minutes=10))
        .not_valid_after(now + dt.timedelta(hours=1))
        .add_extension(x509.BasicConstraints(ca=desc is None, path_length=None), critical=True)
        .add_extension(x509.SubjectKeyIdentifier.from_public_key(key.public_key()), critical=False)
        .add_extension(
            x509.AuthorityKeyIdentifier.from_issuer_public_key(authority.public_key()),
            critical=False,
        )
    )
    if desc is not None:
        builder = builder.add_extension(
            x509.UnrecognizedExtension(android.ATTEST, desc), critical=False
        )
    return builder.sign(authority, hashes.SHA256())


def fixture(
    token,
    point,
    signer=android.SIGNER,
    package=android.PACKAGE,
    locked=True,
    boot=0,
    version=27,
    level=1,
    expired=False,
    issuer=None,
):
    def seq(*parts):
        return parser.emit(0, 1, 16, b"".join(parts))

    def group(content):
        return parser.emit(0, 1, 17, content)

    def field(tag, value):
        return parser.emit(2, 1, tag, value)

    def value(tag, i):
        return parser.emit(0, 0, tag, bytes([i]))

    def octets(content):
        return parser.emit(0, 0, 4, content)

    binding = hashlib.sha256(b"MBoard Android v1:" + token.encode() + b":" + point).digest()
    app = seq(
        group(seq(octets(package), value(2, version))), group(octets(signer) if signer else b"")
    )
    root = seq(
        octets(bytes(32)), value(1, 255 if locked else 0), value(10, boot), octets(bytes(32))
    )
    record = seq(
        value(2, 4),
        value(10, level),
        value(2, 41),
        value(10, level),
        octets(binding),
        octets(b""),
        seq(field(709, octets(app))),
        seq(field(702, value(2, 0)), field(704, root)),
    )
    name = lambda s: x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, s)])
    ca = ec.generate_private_key(ec.SECP256R1())
    key = ec.generate_private_key(ec.SECP256R1())
    anchor = cert(ca, name("Test root"), name("Test root"), ca, 111)
    chain = [anchor]
    if issuer:
        middle = ec.generate_private_key(ec.SECP256R1())
        batch = ec.generate_private_key(ec.SECP256R1())
        title = x509.NameOID.SERIAL_NUMBER if issuer == "factory" else x509.NameOID.COMMON_NAME
        subject = x509.Name([x509.NameAttribute(title, "123456")])
        chain.insert(0, cert(middle, subject, anchor.subject, ca, 112))
        chain.insert(0, cert(batch, name("Test batch"), subject, middle, 113, expired=True))
        ca = batch
    chain.insert(0, cert(key, name("Test leaf"), chain[0].subject, ca, 1, record, expired=expired))
    chain = [b64(c.public_bytes(serialization.Encoding.DER)) for c in chain]
    return anchor, SimpleNamespace(
        challenge=token,
        keyID="",
        androidChain=chain,
        proof=b64(key.sign(binding, ec.ECDSA(hashes.SHA256()))),
    )


class Launch(unittest.TestCase):
    def test_example_configuration_cannot_serve(self):
        from pydantic import ValidationError

        from settings import EXAMPLE, Settings

        async def startup():
            async with pilot.life(pilot.app):
                self.fail("Example deployment started")

        with patch.object(pilot, "CONFIG", EXAMPLE), patch.object(pilot, "Ledger") as ledger:
            with self.assertRaisesRegex(ValueError, "MBOARD_CONFIG"):
                asyncio.run(startup())
            ledger.assert_not_called()
        for invalid in (
            {"daily_micros": 0},
            {"android_signer_sha256": "invalid"},
            {"api_key": "unused"},
        ):
            with self.assertRaises(ValidationError):
                Settings.model_validate({**EXAMPLE.model_dump(), **invalid})

    def test_android(self):
        token = "12" * 32
        point = b"installation"
        anchor, data = fixture(token, point)
        self.assertEqual(
            android.verify(data, point, set(), [anchor]), (android.BootState.VERIFIED, False)
        )
        with self.assertRaises(VerificationError) as untrusted:
            android.verify(data, point, set())
        self.assertTrue(android.failure_reason(untrusted.exception).startswith("chain_"))
        # An out-of-date leaf must still fail and must not be counted as a
        # revoked key, an expired issuer or an invalid app signer.
        root, expired = fixture(token, point, expired=True)
        with self.assertRaisesRegex(android.Rejected, "leaf_expired"):
            android.verify(expired, point, set(), [root])
        for blocked in [{1}, {111}]:
            with self.assertRaises(ValueError):
                android.verify(data, point, blocked, [anchor])
        with self.assertRaises(InvalidSignature):
            android.verify(data, b"other key", set(), [anchor])
        data.challenge = "21" * 32
        with self.assertRaises(InvalidSignature):
            android.verify(data, point, set(), [anchor])
        for kw, reason in [
            ({"locked": False}, "boot_unverified"),
            ({"locked": False, "boot": 3}, "boot_unverified"),
            ({"locked": False, "boot": 1}, "boot_unverified"),
            ({"locked": False, "boot": 255}, "boot_unverified"),
            ({"boot": 2}, "boot_unverified"),
            ({"locked": False, "boot": 2, "version": 26}, "version"),
            ({"locked": False, "boot": 2, "signer": bytes(32)}, "signer"),
            ({"locked": False, "boot": 2, "level": 0}, "security_level"),
            ({"level": 0}, "security_level"),
            ({"signer": bytes(32)}, "signer"),
            ({"package": b"UnknownPackage", "version": 1}, "package_unknown"),
            ({"package": b""}, "package_empty"),
            ({"package": b"other"}, "package_other_expected_signer"),
            ({"package": b"other", "signer": bytes(32)}, "package_other_signer"),
            ({"package": b"other", "signer": None}, "package_other_no_signer"),
        ]:
            anchor, data = fixture(token, point, **kw)
            with self.assertRaises(android.Rejected) as rejected:
                android.verify(data, point, set(), [anchor])
            self.assertEqual(android.failure_reason(rejected.exception), reason)

    def test_factory_verifier(self):
        token, point = "34" * 32, b"test"
        anchor, proof = fixture(token, point, issuer="factory")
        self.assertEqual(
            android.verify(proof, point, {999}, [anchor]), (android.BootState.VERIFIED, True)
        )
        mismatch, bad = fixture(token, point, issuer="factory", package=b"other")
        with self.assertRaisesRegex(android.Rejected, "package_other_expected_signer"):
            android.verify(bad, point, set(), [mismatch])
        for serial in [1, 111, 112, 113]:
            with self.assertRaisesRegex(android.Rejected, "revoked"):
                android.verify(proof, point, {serial}, [anchor])
        with self.assertRaisesRegex(android.Rejected, "chain_issuer"):
            android.verify(proof, point, set())
        with self.assertRaises(InvalidSignature):
            android.verify(proof, b"another", set(), [anchor])
        with (
            patch.object(android, "VERIFIER_LIB", android.VERIFIER_LIB / "absent"),
            self.assertRaises(android.VerifierUnavailable),
        ):
            android.verify(proof, point, set(), [anchor])
        other, other_proof = fixture(token, point, issuer="unknown")
        with self.assertRaisesRegex(android.Rejected, "issuer_expired"):
            android.verify(other_proof, point, set(), [other])

    def test_activation_and_rotation(self):
        api = test_pilot.PrivatePilot()
        api.setUp()
        self.addCleanup(api.doCleanups)
        db = api.db
        db.execute("DELETE FROM devices")
        db.commit()
        old, new = map(enrollment.digest, ["TEST-ONE", "TEST-TWO"])
        codes.update(db, "issue", old)

        def activate(op, code="TEST-ONE", **fields):
            payload = dict(publicKey=b64(api.point), code=code, op=op, **fields)
            return api.post(json.dumps(payload).encode(), path="/v1/activate")

        api.state.access.revocations.get = AsyncMock(return_value=set())
        for bad, reason in [
            ({"locked": False, "boot": 2}, "boot_denied"),
            ({"signer": bytes(32)}, "signer"),
            ({"package": b"UnknownPackage", "version": 1, "signer": None}, "package_unknown"),
        ]:
            nonce = activate("challenge").json()["challenge"]
            root, proof = fixture(nonce, api.point, **bad)
            with patch.object(android, "ROOTS", [root]):
                response = activate("activate", **vars(proof))
            self.assertEqual(response.status_code, 422)
            self.assertNotIn(reason, response.text)
            self.assertIsNone(api.state.access.lookup(api.kid))
        with patch.object(android, "verify", side_effect=ValueError("sensitive input")):
            nonce = activate("challenge").json()["challenge"]
            _, proof = fixture(nonce, api.point)
            self.assertEqual(activate("activate", **vars(proof)).status_code, 422)
        nonce = activate("challenge").json()["challenge"]
        root, proof = fixture(nonce, api.point)
        with patch.object(android, "ROOTS", [root]):
            response = activate("activate", **vars(proof))
            self.assertEqual(response.status_code, 200, response.text)
            self.assertEqual(activate("activate", **vars(proof)).status_code, 403)
        self.assertEqual(
            api.state.access.android_proofs,
            {"boot_denied": 1, "signer": 1, "package_unknown": 1, "malformed": 1, "verified": 1},
        )
        with self.assertRaises(sqlite3.IntegrityError):
            codes.update(db, "rotate", old, old)
        self.assertTrue(api.state.access.lookup(api.kid))
        codes.update(db, "rotate", old, new)
        self.assertEqual(activate("challenge").status_code, 403)
        self.assertFalse(activate("challenge", "TEST-TWO").json()["attest"])
        self.assertTrue(api.state.access.lookup(api.kid))
        self.assertNotIn(proof.proof, str(list(db.iterdump())))
        codes.update(db, "revoke", new)
        self.assertFalse(api.state.access.lookup(api.kid))

        # Public registration after revocation still requires a new hardware proof.
        codes.update(db, "public-open")
        challenge = api.check_registration("publicChallenge").json()
        self.assertTrue(challenge["attest"])
        root, proof = fixture(challenge["challenge"], api.point)
        with patch.object(android, "ROOTS", [root]):
            self.assertEqual(api.check_registration("publicActivate", **vars(proof)).status_code, 200)
        codes.update(db, "public-revoke")
        self.assertEqual(api.check_registration().status_code, 410)

    def test_unlocked_grant_and_shared_budget(self):
        api = test_pilot.PrivatePilot()
        api.setUp()
        self.addCleanup(api.doCleanups)
        db, ledger, access = api.db, api.state.ledger, api.state.access
        code = enrollment.digest("TEST-ORANGE")
        with db:
            db.execute("DELETE FROM devices")
            db.execute("INSERT INTO codes(hash,state) VALUES(?,'active')", (code,))
        access.revocations.get = AsyncMock(return_value=set())
        config = pilot.CONFIG.model_copy(update={"unlocked_daily_micros": 20000})

        def activate(op, **fields):
            body = dict(op=op, code="TEST-ORANGE", publicKey=b64(api.point), **fields)
            return api.post(json.dumps(body).encode(), path="/v1/activate")

        with patch.object(pilot, "CONFIG", config), patch.object(enrollment, "CONFIG", config):
            nonce = activate("challenge").json()["challenge"]
            root, proof = fixture(nonce, api.point, locked=False, boot=2, issuer="factory")
            with patch.object(android, "ROOTS", [root]):
                self.assertEqual(activate("activate", **vars(proof)).status_code, 200)
                self.assertEqual(activate("activate", **vars(proof)).status_code, 403)
            self.assertEqual(access.android_proofs, {"unlocked_factory": 1})
            self.assertTrue(activate("challenge").json()["attest"])
            self.assertNotIn("challenge", api.check_registration("check").json())
            challenge = api.check_registration().json()
            self.assertTrue(challenge["attest"])
            nonce = challenge["challenge"]
            self.assertEqual(api.check_registration(challenge=nonce).status_code, 422)
            root, proof = fixture(nonce, api.point, locked=False, boot=2)
            with patch.object(android, "ROOTS", [root]):
                self.assertEqual(api.check_registration(**vars(proof)).status_code, 200)
                self.assertEqual(api.check_registration(**vars(proof)).status_code, 422)
            self.assertEqual(api.post(b'{"op":"status"}').status_code, 200)
            with db:
                db.execute("INSERT INTO devices VALUES('second',?,?,2)", (api.point, code))
                db.execute("INSERT INTO devices VALUES('standard',?,?,0)", (api.point, code))
            hold = ledger.reserve(12000, api.kid)
            self.assertRaises(pilot.Limit, ledger.reserve, 12000, "second")
            self.assertEqual(db.execute("SELECT amount FROM budget").fetchone()[0], 12000)
            ledger.settle(hold, 12000, 0.001, api.kid)
            ledger.reserve(19000, "second")
            self.assertRaises(pilot.Limit, ledger.reserve, 1, api.kid)
            ledger.reserve(12000, "standard")
            self.assertEqual(db.execute("SELECT amount FROM unlocked_budget").fetchone()[0], 20000)
            self.assertEqual(db.execute("SELECT amount FROM budget").fetchone()[0], 32000)
            # A suspension while the verifier waits for revocations must win
            # even when the submitted hardware proof is valid.
            nonce = api.check_registration().json()["challenge"]
            root, proof = fixture(nonce, api.point, locked=False, boot=2)

            async def suspend_during_check():
                with db:
                    db.execute("INSERT INTO suspensions VALUES(?,NULL)", (api.kid,))
                return set()

            access.revocations.get = suspend_during_check
            with patch.object(android, "ROOTS", [root]):
                self.assertEqual(api.check_registration(**vars(proof)).status_code, 423)
            self.assertIsNone(access.lookup(api.kid))
            self.assertRaises(PermissionError, ledger.reserve, 1, api.kid)
        self.assertIsNone(access.lookup("second"))
        self.assertIsNotNone(access.lookup("standard"))

    def test_queue_limits(self):
        async def check():
            limiter = pilot.InFlight(1, 1, 0.03)
            self.assertTrue(await limiter.acquire("a"))
            task = asyncio.create_task(limiter.acquire("b"))
            await asyncio.sleep(0)
            self.assertFalse(await limiter.acquire("c"))
            task.cancel()
            with self.assertRaises(asyncio.CancelledError):
                await task
            self.assertFalse(await limiter.acquire("d"))
            task = asyncio.create_task(limiter.acquire("b"))
            await asyncio.sleep(0)
            limiter.release("a")
            self.assertTrue(await task)
            limiter.release("b")
            self.assertFalse(limiter.active)
            self.assertEqual(limiter.running + limiter.queued, 0)

        asyncio.run(check())

    def test_spend(self):
        ledger = pilot.Ledger(":memory:")
        self.addCleanup(ledger.db.close)
        pilot.Access(ledger.db)
        with ledger.db:
            ledger.db.executemany("INSERT INTO devices VALUES(?,X'00','test',0)", [("a",), ("b",)])
        self.assertGreater(pilot.MONTH, pilot.DAY)
        with patch.object(pilot, "CLIENT_USD_MICROS", pilot.DAY + 1):
            day = ledger.reserve(pilot.DAY, "a")
        self.assertRaises(pilot.Limit, ledger.reserve, 1, "b")
        ledger.settle(day, pilot.DAY, 0.05, "a")
        with patch.object(pilot, "MONTH", 50000):
            self.assertRaises(pilot.Limit, ledger.reserve, 1, "b")
