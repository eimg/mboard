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


def cert(key, subject, issuer, authority, serial, desc=None):
    now = dt.datetime.now(dt.UTC)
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


def fixture(token, point, signer=android.SIGNER, package=android.PACKAGE, locked=True, level=1):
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
    app = seq(group(seq(octets(package), value(2, 27))), group(octets(signer)))
    root = seq(octets(bytes(32)), value(1, 255 if locked else 0), value(10, 0), octets(bytes(32)))
    record = seq(
        value(2, 4),
        value(10, level),
        value(2, 41),
        value(10, level),
        octets(binding),
        octets(b""),
        seq(field(709, octets(app))),
        seq(field(704, root)),
    )
    name = lambda s: x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, s)])
    ca = ec.generate_private_key(ec.SECP256R1())
    key = ec.generate_private_key(ec.SECP256R1())
    anchor = cert(ca, name("Test root"), name("Test root"), ca, 111)
    leaf = cert(key, name("Test leaf"), name("Test root"), ca, 1, record)
    chain = [b64(c.public_bytes(serialization.Encoding.DER)) for c in [leaf, anchor]]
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
        android.verify(data, point, set(), [anchor])
        with self.assertRaises(VerificationError):
            android.verify(data, point, set())
        for blocked in [{1}, {111}]:
            with self.assertRaises(ValueError):
                android.verify(data, point, blocked, [anchor])
        with self.assertRaises(InvalidSignature):
            android.verify(data, b"other key", set(), [anchor])
        data.challenge = "21" * 32
        with self.assertRaises(InvalidSignature):
            android.verify(data, point, set(), [anchor])
        for kw in [
            {"locked": False},
            {"level": 0},
            {"signer": bytes(32)},
            {"package": b"other"},
        ]:
            anchor, data = fixture(token, point, **kw)
            with self.assertRaises(ValueError):
                android.verify(data, point, set(), [anchor])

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
        nonce = activate("challenge").json()["challenge"]
        root, proof = fixture(nonce, api.point)
        with patch.object(android, "ROOTS", [root]):
            response = activate("activate", **vars(proof))
            self.assertEqual(response.status_code, 200, response.text)
            self.assertEqual(activate("activate", **vars(proof)).status_code, 403)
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
        self.assertGreater(pilot.MONTH, pilot.DAY)
        with patch.object(pilot, "CLIENT_USD_MICROS", pilot.DAY + 1):
            day = ledger.reserve(pilot.DAY, "a")
        self.assertRaises(pilot.Limit, ledger.reserve, 1, "b")
        ledger.settle(day, pilot.DAY, 0.05, "a")
        with patch.object(pilot, "MONTH", 50000):
            self.assertRaises(pilot.Limit, ledger.reserve, 1, "b")
