"""Single-worker MBoard Pro service. All inference requires a current device grant."""

import asyncio
import base64
import json
import math
import os
import re
import sqlite3
import time
from collections import Counter
from contextlib import asynccontextmanager
from datetime import UTC, datetime
from pathlib import Path

import httpx
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from starlette.requests import ClientDisconnect

import intent
import refine
import speech
from enrollment import PAUSED, RECOVERY_SEATS, Access, Activation, Grant, digest
from settings import CONFIG
from voice_schema import MODEL, SPEECH_MODEL, SYSTEM, TASKS, TRANSLATIONS, Payload

ROOT = "https://openrouter.ai/api/v1/"
HOST = CONFIG.host
STYLES = refine.STYLES.keys() | TRANSLATIONS.keys()
ROUTES = {SPEECH_MODEL: ("elevenlabs",), MODEL: ("digitalocean", "fireworks")}
# USD, in millionths. Keep the reservation on ambiguous provider failures.
DAY, MONTH = CONFIG.daily_micros, CONFIG.monthly_micros
RECOVERY_DAY, RECOVERY_CLIENT = 500_000, 100_000
CLIENT_MINUTE, CLIENT_DAY, CLIENT_USD_MICROS = (
    CONFIG.client_per_minute,
    CONFIG.client_per_day,
    CONFIG.client_daily_micros,
)
MAX_BODY = 1_400_000
ACTIVATION_UPLOAD_SECONDS, VOICE_UPLOAD_SECONDS = (
    CONFIG.activation_upload_seconds,
    CONFIG.voice_upload_seconds,
)


class Ledger:
    def __init__(self, path):
        self.db = sqlite3.connect(path)
        self.db.executescript("""
        PRAGMA secure_delete=ON;
        CREATE TABLE IF NOT EXISTS used(nonce TEXT PRIMARY KEY, expires INTEGER);
        CREATE TABLE IF NOT EXISTS counts(key TEXT PRIMARY KEY, minute INTEGER, burst INTEGER, day TEXT, n INTEGER);
        CREATE INDEX IF NOT EXISTS expiry ON used(expires);
        CREATE TABLE IF NOT EXISTS budget(day TEXT PRIMARY KEY, amount INTEGER);
        CREATE TABLE IF NOT EXISTS unlocked_budget(day TEXT PRIMARY KEY, amount INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS recovery_budget(day TEXT PRIMARY KEY, amount INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS suspensions(kid TEXT PRIMARY KEY, until INTEGER);
        CREATE TABLE IF NOT EXISTS recent(kid TEXT, at INTEGER);
        CREATE INDEX IF NOT EXISTS by_request ON recent(kid,at);
        CREATE INDEX IF NOT EXISTS by_time ON recent(at);
        CREATE TABLE IF NOT EXISTS client_budget(kid TEXT PRIMARY KEY,day TEXT,amount INTEGER);
        """)

    def expire(self, now):
        day = datetime.fromtimestamp(now, UTC).date().isoformat()
        with self.db as db:
            db.execute("DELETE FROM recent WHERE at<=?", (now - 60,))
            db.execute("DELETE FROM client_budget WHERE day!=?", (day,))
            db.execute("DELETE FROM used WHERE expires < ?", (now,))
            db.execute("DELETE FROM counts WHERE day != ?", (day,))
            db.execute("DELETE FROM budget WHERE day < ?", (day[:7] + "-01",))
            db.execute("DELETE FROM unlocked_budget WHERE day < ?", (day[:7] + "-01",))
            db.execute("DELETE FROM recovery_budget WHERE day < ?", (day[:7] + "-01",))

    def admit(self, kid, stamp, nonce, now, paid):
        day = datetime.fromtimestamp(now, UTC).date().isoformat()
        minute = now // 60
        with self.db as db:
            db.execute("BEGIN IMMEDIATE")
            if db.execute("SELECT 1 FROM used WHERE nonce=?", (nonce,)).fetchone():
                return 409
            entry = db.execute(
                "SELECT minute,burst,n,day FROM counts WHERE key=?", (kid,)
            ).fetchone()
            burst = entry[1] if entry and entry[0] == minute else 0
            count = entry[2] if entry and entry[3] == day else 0
            if burst >= CONFIG.signed_per_minute:
                return 429
            if paid:
                if count >= CLIENT_DAY:
                    return 402
                recent = db.execute(
                    "SELECT count(*) FROM recent WHERE kid=? AND at>?", (kid, now - 60)
                ).fetchone()[0]
                if recent >= CLIENT_MINUTE:
                    return 429
                db.execute("INSERT INTO recent VALUES(?,?)", (kid, now))
            db.execute("INSERT INTO used VALUES (?,?)", (nonce, stamp + 90))
            db.execute(
                "INSERT OR REPLACE INTO counts VALUES (?,?,?,?,?)",
                (kid, minute, burst + 1, day, count + int(paid)),
            )
        return 200

    def reserve(self, amount, kid):
        day = datetime.now(UTC).date().isoformat()
        with self.db as db:
            db.execute("BEGIN IMMEDIATE")
            grant = db.execute(
                """SELECT paired FROM devices WHERE kid=? AND NOT EXISTS (
                    SELECT 1 FROM suspensions s WHERE s.kid=devices.kid
                    AND (until IS NULL OR until>?))""",
                (kid, int(time.time())),
            ).fetchone()
            if not grant or grant[0] not in tuple(Grant):
                raise PermissionError()
            cohort = Grant(grant[0])
            client_limit = CLIENT_USD_MICROS
            if cohort == Grant.RECOVERY:
                client_limit = min(client_limit, RECOVERY_CLIENT)
                db.execute("INSERT OR IGNORE INTO recovery_budget VALUES (?,0)", (day,))
                if not db.execute(
                    """UPDATE recovery_budget SET amount=amount+?
                    WHERE day=? AND amount+?<=?""",
                    (amount, day, amount, RECOVERY_DAY),
                ).rowcount:
                    raise Limit()
            elif cohort == Grant.UNLOCKED:
                db.execute("INSERT OR IGNORE INTO unlocked_budget VALUES (?,0)", (day,))
                if not db.execute(
                    """UPDATE unlocked_budget SET amount=amount+?
                    WHERE day=? AND amount+?<=?""",
                    (amount, day, amount, CONFIG.unlocked_daily_micros),
                ).rowcount:
                    raise Limit()
            row = db.execute(
                "SELECT amount FROM client_budget WHERE kid=? AND day=?", (kid, day)
            ).fetchone()
            used = row[0] if row else 0
            if used + amount > client_limit:
                raise Limit()
            db.execute(
                "INSERT OR REPLACE INTO client_budget VALUES(?,?,?)", (kid, day, used + amount)
            )
            db.execute("INSERT OR IGNORE INTO budget VALUES (?,0)", (day,))
            today = db.execute("SELECT amount FROM budget WHERE day=?", (day,)).fetchone()[0]
            month = db.execute(
                "SELECT SUM(amount) FROM budget WHERE day LIKE ?", (day[:7] + "%",)
            ).fetchone()[0]
            if today + amount > DAY or month + amount > MONTH:
                raise Limit()
            db.execute("UPDATE budget SET amount=amount+? WHERE day=?", (amount, day))
        # A grant may change while the provider is processing this request.
        return day, cohort

    def settle(self, reservation, amount, cost, kid):
        day, cohort = reservation
        if type(cost) not in (int, float) or not 0 <= cost <= 1_000_000 or not math.isfinite(cost):
            return
        charge = math.ceil(cost * 1_000_000)
        with self.db as db:
            db.execute(
                "UPDATE client_budget SET amount=amount+? WHERE kid=? AND day=?",
                (charge - amount, kid, day),
            )
            db.execute("UPDATE budget SET amount=amount+? WHERE day=?", (charge - amount, day))
            if cohort == Grant.RECOVERY:
                db.execute(
                    "UPDATE recovery_budget SET amount=amount+? WHERE day=?", (charge - amount, day)
                )
            elif cohort == Grant.UNLOCKED:
                db.execute(
                    "UPDATE unlocked_budget SET amount=amount+? WHERE day=?", (charge - amount, day)
                )


class Limit(Exception):
    pass


class InFlight:
    """One process. Count each device in the queue as well as in service."""

    def __init__(
        self,
        capacity=CONFIG.requests_in_flight,
        backlog=CONFIG.requests_waiting,
        wait=CONFIG.queue_seconds,
    ):
        self.slots = asyncio.Semaphore(capacity)
        self.capacity = capacity
        self.backlog = backlog
        self.wait = wait
        self.active = {}
        self.running = self.queued = self.peak = self.peak_queue = 0
        self.since = int(time.time())
        self.metrics = Counter()

    async def acquire(self, kid):
        full = self.slots.locked()
        if self.active.get(kid, 0) >= CONFIG.outstanding_per_client or (
            full and self.queued >= self.backlog
        ):
            self.metrics["overload"] += 1
            return False
        self.active[kid] = self.active.get(kid, 0) + 1
        if full:
            self.queued += 1
            self.peak_queue = max(self.peak_queue, self.queued)
        acquired = False
        try:
            async with asyncio.timeout(self.wait):
                await self.slots.acquire()
                acquired = True
            self.running += 1
            self.peak = max(self.peak, self.running)
            return True
        except TimeoutError:
            self.metrics["queue_timeout"] += 1
            return False
        finally:
            if full:
                self.queued -= 1
            if not acquired:
                self._remove(kid)

    def _remove(self, kid):
        self.active[kid] -= 1
        if not self.active[kid]:
            del self.active[kid]

    def release(self, kid):
        self.running -= 1
        self._remove(kid)
        self.slots.release()


def purge(state):
    # A brief database lock must not end the cleanup task. Retry next minute.
    for expire in (lambda: state.ledger.expire(int(time.time())), state.access.expire):
        try:
            expire()
        except sqlite3.Error:
            state.inflight.metrics["cleanup_error"] += 1


@asynccontextmanager
async def life(app):
    CONFIG.require_deployment()
    state = app.state
    state.inflight = InFlight()
    state.ledger = Ledger(CONFIG.database)
    state.access = Access(state.ledger.db)
    state.key = (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "openrouter").read_text().strip()
    if not state.key:
        raise RuntimeError("Missing credential")
    state.refresh_lock = asyncio.Lock()
    state.fresh = 0
    async with httpx.AsyncClient(
        timeout=18, trust_env=False, limits=httpx.Limits(keepalive_expiry=45)
    ) as client:
        state.client = client

        # Purge expired metadata even on an idle pilot.
        async def cleanup():
            while True:
                await asyncio.sleep(60)
                purge(state)

        state.ledger.expire(int(time.time()))
        state.access.expire()
        task = asyncio.create_task(cleanup())
        try:
            yield
        finally:
            task.cancel()
            await asyncio.gather(task, return_exceptions=True)
            state.ledger.db.close()


app = FastAPI(
    redirect_slashes=False, lifespan=life, openapi_url=None, docs_url=None, redoc_url=None
)


async def eligible(state, model):
    async with state.refresh_lock:
        return await select_route(state, model)


async def select_route(state, model):
    if time.monotonic() >= state.fresh:
        state.routes = set()
        state.fresh = time.monotonic() + 5
        cat = await state.client.get(ROOT + "endpoints/zdr", timeout=6)
        cat.raise_for_status()
        state.routes = {
            (x["model_id"], x["tag"])
            for x in cat.json()["data"]
            if x.get("safety_retention") is False
            and x.get("status") == 0
            and (x["model_id"] != SPEECH_MODEL or float(x["pricing"]["prompt"]) <= 0.00006)
        }
        state.fresh = time.monotonic() + 300
    allowed = [p for p in ROUTES[model] if (model, p) in state.routes]
    if not allowed:
        raise ValueError("No eligible route")
    return allowed


async def invoke(state, body, authorized):
    audio = body["model"] == SPEECH_MODEL
    routes = await eligible(state, body["model"])
    pref = {"only": routes, "zdr": True, "data_collection": "deny"}
    if not audio:
        pref["max_price"] = {"prompt": 0.16, "completion": 0.65, "request": 0}
    reserve = 2000 if audio else 12_000
    kid = authorized()
    reservation = state.ledger.reserve(reserve, kid)
    res = await state.client.post(
        ROOT + ("audio/transcriptions" if audio else "chat/completions"),
        json={**body, "provider": pref},
        headers={"Authorization": "Bearer " + state.key},
    )
    res.raise_for_status()
    resp = res.json()
    state.ledger.settle(reservation, reserve, (resp.get("usage") or {}).get("cost"), kid)
    if audio:
        text = resp["text"]
    else:
        choice = resp["choices"][0]
        if choice["finish_reason"] != "stop":
            raise ValueError()
        text = choice["message"]["content"]
    if (
        not isinstance(text, str)
        or len(text) > 5000
        or text.strip() == "[EMPTY]"
        or not intent.compact(text)
    ):
        raise ValueError()
    return text.strip()


async def write(state, data, raw, authorized):
    for attempt in range(2 if data.op == "intent" else 1):
        if data.op == "intent":
            messages = intent.messages(raw, data.draft, retry=bool(attempt))
            temperature = 0.15
        elif data.style in refine.STYLES:
            messages = refine.messages(data.style, data.draft)
            temperature = refine.temperature(data.style)
        else:
            messages = [
                {"role": "system", "content": SYSTEM + "\n" + TASKS["style"] + TRANSLATIONS[data.style]},
                {"role": "user", "content": json.dumps({"draft": data.draft}, ensure_ascii=False)},
            ]
            temperature = 0.15
        text = await invoke(
            state,
            {
                "model": MODEL,
                "messages": messages,
                "temperature": temperature,
                "max_tokens": 1500,
                "reasoning": {"enabled": False},
            },
            authorized,
        )
        if data.op != "intent" or not intent.echoes(raw, text, data.draft):
            return text
    raise ValueError("Repeated instruction")


def validate(data):
    if data.op in ("dictate", "intent"):
        if not data.cloud or data.style or (data.op == "dictate" and data.draft):
            raise ValueError()
        pcm = base64.b64decode(data.audio, validate=True)
        if not 3200 <= len(pcm) <= 960000 or len(pcm) % 2:
            raise ValueError()
        return pcm
    if data.audio:
        raise ValueError()
    if data.op == "style":
        if data.cloud or not data.draft.strip() or data.style not in STYLES:
            raise ValueError()
    elif data.cloud or data.draft or data.style:
        raise ValueError()
    return b""


def reject(code, retry=4):
    # Close now. An unread upload would otherwise keep its worker connection open.
    headers = {"Connection": "close"}
    if code in (429, 503):
        headers["Retry-After"] = str(retry)
    return JSONResponse({"message": "Unavailable."}, status_code=code, headers=headers)


# Expose only /v1/activate and /v1/voice at the proxy. Keep stats on loopback.
@app.get("/internal/stats")
async def stats(request: Request):
    if not request.client or request.client.host != "127.0.0.1":
        return reject(404)
    state = request.app.state
    slots = state.inflight
    day = datetime.now(UTC).date().isoformat()
    db = state.ledger.db
    today, month = db.execute(
        """SELECT COALESCE(SUM(CASE WHEN day=? THEN amount END),0),
        COALESCE(SUM(amount),0) FROM budget WHERE day LIKE ?""",
        (day, day[:7] + "%"),
    ).fetchone()
    redeemed, pending = db.execute(
        """SELECT count(redeemed), count(*) FILTER (
        WHERE redeemed IS NULL AND state!='revoked' AND expires>?)
        FROM recovery JOIN codes ON code=hash""",
        (int(time.time()),),
    ).fetchone()
    return {
        "since": slots.since,
        "running": slots.running,
        "waiting": slots.queued,
        "peak": slots.peak,
        "peak_waiting": slots.peak_queue,
        "capacity": slots.capacity,
        "queue_capacity": slots.backlog,
        "queue_seconds": slots.wait,
        "counts": slots.metrics,
        "android_proofs": state.access.android_proofs,
        "recovery": {
            "seats": RECOVERY_SEATS,
            "redeemed": redeemed,
            "pending": pending,
            "registrations": db.execute(
                "SELECT count(*) FROM devices WHERE paired=?", (Grant.RECOVERY,)
            ).fetchone()[0],
            "daily_usd": db.execute(
                "SELECT coalesce(sum(amount),0) FROM recovery_budget WHERE day=?", (day,)
            ).fetchone()[0]
            / 1e6,
            "day_limit": RECOVERY_DAY / 1e6,
            "client_limit": min(RECOVERY_CLIENT, CLIENT_USD_MICROS) / 1e6,
            "events": state.access.recovery_events,
        },
        "unlocked_registrations": db.execute(
            "SELECT count(*) FROM devices WHERE paired=?", (Grant.UNLOCKED,)
        ).fetchone()[0],
        "unlocked_daily_usd": db.execute(
            "SELECT coalesce(sum(amount),0) FROM unlocked_budget WHERE day=?", (day,)
        ).fetchone()[0]
        / 1e6,
        "unlocked_day_limit": CONFIG.unlocked_daily_micros / 1e6,
        "daily_usd": today / 1e6,
        "monthly_usd": month / 1e6,
        "day_limit": DAY / 1e6,
        "month_limit": MONTH / 1e6,
        "client_rolling_minute": CLIENT_MINUTE,
        "client_daily_requests": CLIENT_DAY,
        "client_daily_usd": CLIENT_USD_MICROS / 1e6,
        "suspended": db.execute(
            "SELECT count(*) FROM suspensions WHERE until IS NULL OR until>?", (int(time.time()),)
        ).fetchone()[0],
        "registrations": db.execute("SELECT count(*) FROM devices").fetchone()[0],
    }


@app.post("/v1/activate")
@app.post("/v1/voice")
async def voice(request: Request):
    start = time.monotonic()
    counts = request.app.state.inflight.metrics
    route = "activation" if request.url.path == "/v1/activate" else "voice_or_status"
    status = 500
    try:
        result = await handle(request)
        status = getattr(result, "status_code", 200)
        return result
    finally:
        counts[f"{route}_{status}"] += 1
        elapsed = time.monotonic() - start
        bucket = next((n for n in (1, 2, 4, 8, 16, 32, 60) if elapsed <= n), "over60")
        counts[f"{route}_seconds_{bucket}"] += 1


async def read_body(request, access=None):
    """Read within a deadline. Activations also need an upload slot; None means none is free."""
    source = None
    if access is not None:
        source = access.begin_upload(request.headers.get("x-mboard-peer", "local"))
        if source is None:
            return None
    try:
        async with asyncio.timeout(
            VOICE_UPLOAD_SECONDS if access is None else ACTIVATION_UPLOAD_SECONDS
        ):
            return b"".join([chunk async for chunk in request.stream()])
    finally:
        if source is not None:
            access.end_upload(source)


async def handle(request: Request):
    state = request.app.state
    h = request.headers
    kid = h.get("x-mboard-key", "")
    if PAUSED.exists():
        return reject(503)
    registering = request.url.path == "/v1/activate"
    if not re.fullmatch("[a-f0-9]{64}", kid):
        return reject(401)
    if not registering:
        key = state.access.lookup(kid)
        if not key:
            return reject(401)
    elif not state.access.throttle(h.get("x-mboard-peer", "local")):
        return reject(429)
    try:
        limit = 52000 if registering else MAX_BODY
        if (
            request.url.query
            or h.get("content-type") != "application/json"
            or h.get("content-encoding")
            or h.get("transfer-encoding")
            or not 0 < int(h.get("content-length", 0)) <= limit
        ):
            return reject(400)
        stamp = int(h.get("x-mboard-time", ""))
        nonce = h.get("x-mboard-nonce", "")
        if abs(time.time() - stamp) > 90 or not re.fullmatch("[0-9a-f]{32}", nonce):
            return reject(401)
        encoded = h.get("x-mboard-signature", "")
        if not encoded or len(encoded) > 96:
            return reject(401)
        sig = base64.b64decode(encoded, validate=True)
        body = await read_body(request, state.access if registering else None)
        if body is None:
            return reject(429)
        if len(body) != int(h["content-length"]):
            return reject(400)
        if registering:
            activation = Activation.model_validate_json(body, strict=True)
            key = activation.public(kid)
        prefix = f"POST\n{HOST}\n{request.url.path}\n"
        key.verify(
            sig,
            (prefix + str(stamp) + "\n" + nonce + "\n").encode() + body,
            ec.ECDSA(hashes.SHA256()),
        )
        if abs(time.time() - stamp) > 90:
            return reject(401)
    except (ClientDisconnect, TimeoutError):
        return reject(408)
    except (ValueError, InvalidSignature):
        return reject(401)
    out = {"configured": True, "asr": SPEECH_MODEL, "model": MODEL}
    if registering:
        checking = activation.op in ("check", "resume")
        try:
            # Only disclose registration state after verifying the installation signature.
            if checking:
                status, registration = state.access.registration(kid)
                if status != 200:
                    return reject(status)
            else:
                invitation = digest(activation.code)
                if not state.access.allowed(invitation, kid):
                    if state.access.recovery(invitation):
                        state.access.recovery_events["denied"] += 1
                    return reject(403)
            # Reject reused signed challenges before permitting any enrollment.
            result = state.ledger.admit(kid, stamp, nonce, int(time.time()), False)
            if result != 200:
                return reject(result)
            if checking:
                code, detail = await state.access.check(kid, activation, registration)
            else:
                code, detail = await state.access.register(kid, activation)
            return {**out, **detail} if code == 200 else reject(code)
        except Exception:  # noqa: BLE001 - Fail closed without logging request or provider data.
            return reject(503 if checking else 403)
    try:
        data = Payload.model_validate_json(body, strict=True)
        pcm = validate(data)
        data.audio = ""
        del body
    except ValueError:
        return reject(400)

    def recovery_event(event):
        if state.ledger.db.execute(
            "SELECT 1 FROM devices WHERE kid=? AND paired=?", (kid, Grant.RECOVERY)
        ).fetchone():
            state.access.recovery_events[event] += 1

    result = state.ledger.admit(kid, stamp, nonce, int(time.time()), data.op != "status")
    if result != 200:
        recovery_event({429: "throttle", 402: "limit", 409: "replay"}[result])
        if result in (402, 429):
            state.inflight.metrics["client_limit"] += 1
        return reject(result, 60)

    def authorized():
        if PAUSED.exists():
            raise InterruptedError()
        if not state.access.lookup(kid):
            raise PermissionError()
        return kid

    if data.op == "status":
        return out if state.access.lookup(kid) else reject(401)
    if not await state.inflight.acquire(kid):
        recovery_event("throttle")
        return reject(429)
    try:
        authorized()
        if await request.is_disconnected():
            return reject(408)
        async with asyncio.timeout(50):
            raw = ""
            if pcm:
                if not speech.has_signal(pcm):
                    return dict(out, raw="", message="No speech recognized.")
                t = time.monotonic()
                raw = await invoke(
                    state,
                    {"model": SPEECH_MODEL, "language": "my", "input_audio": speech.wav_data(pcm)},
                    authorized,
                )
                authorized()
                out.update(raw=raw, speechMS=round((time.monotonic() - t) * 1000))
                if data.op == "dictate":
                    return dict(out, text=raw)
            if await request.is_disconnected():
                return reject(408)
            t = time.monotonic()
            text = await write(state, data, raw, authorized)
            authorized()
            return dict(out, text=text, writingMS=round((time.monotonic() - t) * 1000))
    except Limit:
        recovery_event("limit")
        return reject(402)
    except PermissionError:
        return reject(401)
    except Exception:  # noqa: BLE001 - Fail closed without logging request or provider data.
        return reject(503)
    finally:
        state.inflight.release(kid)
