"""Isolated ASGI traffic with synthetic keys, zero buffers and a mocked provider. No network."""

import asyncio
import base64
import hashlib
import json
import resource
import tempfile
import time
import uuid
from collections import Counter
from pathlib import Path
from unittest.mock import patch

import httpx
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec

import pilot


async def run():
    state = pilot.app.state
    state.inflight = pilot.InFlight()
    temp = tempfile.TemporaryDirectory()
    state.ledger = pilot.Ledger(str(Path(temp.name) / "test.db"))
    state.access = pilot.Access(state.ledger.db)
    history_path = Path(temp.name) / "stats.sqlite3"
    state.inflight.history_path = history_path
    pilot.sync_totals(state)
    state.refresh_lock = asyncio.Lock()
    state.routes = {(pilot.MODEL, "fireworks"), (pilot.SPEECH_MODEL, "elevenlabs")}
    state.fresh = time.monotonic() + 3600
    state.key = "mock"
    db = state.ledger.db
    db.execute("INSERT INTO codes(hash,state) VALUES('fixture','active')")
    keys = []
    for i in range(1000):
        k = ec.generate_private_key(ec.SECP256R1())
        pt = k.public_key().public_bytes(
            serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint
        )
        kid = hashlib.sha256(pt).hexdigest()
        keys.append((k, kid))
        db.execute("INSERT INTO devices VALUES(?,?,'fixture',0)", (kid, pt))
    db.commit()
    path = "/v1/voice"

    def payload(op, n):
        obj = {"op": op}
        if op == "style":
            obj.update(style="Polite", draft="Please let them know")
        else:
            obj.update(audio=base64.b64encode(bytes(n)).decode(), cloud=True)
        return json.dumps(obj).encode()

    short = payload("dictate", 320000)
    intent = payload("intent", 320000)
    refine = payload("style", 0)
    maximum = payload("dictate", pilot.MAX_PCM)
    parts = [short, short, short, intent, refine]
    calls = 0

    async def mock(req):
        nonlocal calls
        calls += 1
        voice = req.url.path.endswith("transcriptions")
        await asyncio.sleep(delay)
        data = (
            {"text": "please tell them ten oclock"}
            if voice
            else {"choices": [{"finish_reason": "stop", "message": {"content": "We meet at ten."}}]}
        )
        return httpx.Response(200, json=dict(data, usage={"cost": 0.0005}))

    async with (
        httpx.AsyncClient(transport=httpx.MockTransport(mock)) as upstream,
        httpx.AsyncClient(
            transport=httpx.ASGITransport(app=pilot.app), base_url="https://offline.test"
        ) as local,
    ):
        state.client = upstream

        async def request(i, body):
            key, kid = keys[i % len(keys)]
            t = str(int(time.time()))
            nonce = uuid.uuid4().hex
            sig = key.sign(
                f"POST\n{pilot.HOST}\n{path}\n{t}\n{nonce}\n".encode() + body,
                ec.ECDSA(hashes.SHA256()),
            )
            headers = {
                "Content-Type": "application/json",
                "X-MBoard-Key": kid,
                "X-MBoard-Nonce": nonce,
                "X-MBoard-Time": t,
                "X-MBoard-Signature": base64.b64encode(sig).decode(),
            }
            return (await local.post(path, content=body, headers=headers)).status_code

        delay = 1
        burst = Counter(await asyncio.gather(*(request(i, maximum) for i in range(100))))
        slots = state.inflight
        print(
            "100 simultaneous 60s payloads:",
            burst,
            slots.peak,
            slots.peak_queue,
            "peak RSS",
            resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
            flush=True,
        )
        assert burst == {200: 64, 429: 36} and not slots.active and calls == 64
        slots.history.db.close()
        state.inflight = pilot.InFlight(wait=0.4)
        state.inflight.history_path = history_path
        pilot.sync_totals(state)
        delay = 0.25
        start = time.monotonic()
        tasks = []
        for i in range(5000):
            await asyncio.sleep(max(0, start + 0.012 * i - time.monotonic()))
            tasks.append(asyncio.create_task(request(i, parts[i % 5])))
        result = Counter(await asyncio.gather(*tasks))
        slots = state.inflight
        print(
            "10x compressed 1,000 x 5 actions:",
            result,
            "peaks",
            slots.peak,
            slots.peak_queue,
            "elapsed",
            round(time.monotonic() - start, 2),
            "allowed mock calls",
            calls,
            flush=True,
        )
        assert not slots.active and not slots.queued and set(result) <= {200, 429}
        pilot.sync_totals(state)
        assert not slots.metrics["stats_error"]
        reports = pilot.service_stats.report(slots.history.db, "day", 2)
        for code in (200, 429):
            assert sum(row.get(f"http.voice_or_status_{code}", 0) for row in reports.values()) == (
                result[code] + burst[code]
            )
        slots.history.db.close()
    db.close()
    temp.cleanup()


if __name__ == "__main__":
    with patch.object(pilot.speech, "has_signal", lambda _: True):
        asyncio.run(run())
