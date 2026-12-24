"""Google-rooted Android key attestation for Play and our Play-signed universal APK."""

import asyncio
import base64
import hashlib
import json
import time
from pathlib import Path

import httpx
from asn1crypto import parser
from cryptography import x509
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.verification import (
    Criticality,
    ExtensionPolicy,
    PolicyBuilder,
    Store,
)

from settings import CONFIG

# Google https://android.googleapis.com/attestation/root, reviewed 2026-12-24.
# Ship a pinned snapshot; clients cannot select trust roots.
ROOTS = [
    x509.load_pem_x509_certificate(p.encode())
    for p in json.loads(Path(__file__).with_name("android-roots.json").read_text())
]
STATUS = "https://android.googleapis.com/attestation/status"
ATTEST = x509.ObjectIdentifier("1.3.6.1.4.1.11129.2.1.17")
PROVISION = x509.ObjectIdentifier("1.3.6.1.4.1.11129.2.1.30")
SIGNER = bytes.fromhex(CONFIG.android_signer_sha256)
PACKAGE = CONFIG.android_package.encode("ascii")


class Unavailable(Exception):
    pass


class Revocations:
    def __init__(self):
        self.lock = asyncio.Lock()
        self.refresh = self.expires = 0
        self.blocked = None

    async def get(self):
        async with self.lock:
            now = time.monotonic()
            if now >= self.refresh:
                self.refresh = now + 30
                try:
                    async with httpx.AsyncClient(timeout=5, trust_env=False) as client:
                        res = await client.get(STATUS)
                        res.raise_for_status()
                        entries = res.json()["entries"]
                        if not isinstance(entries, dict) or not entries:
                            raise ValueError()
                        blocked = frozenset(int(serial, 16) for serial in entries)
                        self.expires = now + 86400
                        self.refresh = now + 3600
                        self.blocked = blocked
                except (KeyError, ValueError, httpx.HTTPError):
                    pass
            if self.blocked is None or time.monotonic() >= self.expires:
                raise Unavailable()
            return self.blocked


def require(test):
    if not test:
        raise ValueError("Android proof invalid")


# Read only the documented explicit tags of the Android KeyDescription.
# Never recursively decode untrusted application-defined objects.
def contents(encoded, tag):
    cls, method, number, _, data, trailer = parser.parse(encoded, strict=True)
    require((cls, number, method) == (0, tag, int(tag in (16, 17))) and not trailer)
    return data


def items(encoded, tag=16):
    data = contents(encoded, tag)
    result = []
    while data:
        require(len(result) < 100)
        length = parser.peek(data)
        result.append(data[:length])
        data = data[length:]
    return result


def field(encoded, tag):
    matches = []
    for obj in items(encoded):
        cls, method, number, _, data, trailer = parser.parse(obj, strict=True)
        require((cls, method) == (2, 1) and not trailer)
        if number == tag:
            matches.append(data)
    require(len(matches) == 1)
    return matches[0]


def check_description(encoded, binding):
    desc = items(encoded)
    require(len(desc) == 8)
    for level in (desc[1], desc[3]):
        require(contents(level, 10) in (b"\x01", b"\x02"))  # TEE or StrongBox
    require(contents(desc[4], 4) == binding)
    boot = items(field(desc[7], 704))
    require(contents(boot[1], 1) == b"\xff" and contents(boot[2], 10) == b"\0")
    packages, signers = items(contents(field(desc[6], 709), 4))
    (package,) = items(packages, 17)
    name, version = items(package)
    require(
        contents(name, 4) == PACKAGE
        and int.from_bytes(contents(version, 2), "big", signed=True) >= CONFIG.android_min_version
    )
    (signer,) = items(signers, 17)
    require(contents(signer, 4) == SIGNER)


def check_ca(_policy, _cert, constraints):
    require(constraints.ca)


def verify(data, point, blocked, roots=None):
    require(2 <= len(data.androidChain) <= 8 and len(data.proof) <= 96 and not data.keyID)
    chain = [
        x509.load_der_x509_certificate(base64.b64decode(v, validate=True))
        for v in data.androidChain
    ]
    ca = ExtensionPolicy.permit_all().require_present(
        x509.BasicConstraints, Criticality.AGNOSTIC, check_ca
    )
    verifier = (
        PolicyBuilder()
        .store(Store(ROOTS if roots is None else roots))
        .max_chain_depth(7)
        .extension_policies(ca_policy=ca, ee_policy=ExtensionPolicy.permit_all())
        .build_client_verifier()
    )
    path = verifier.verify(chain[0], chain[1:]).chain
    require(len(path) >= 2)
    for i, cert in enumerate(path):
        require(cert.serial_number not in blocked)
        oids = {ext.oid for ext in cert.extensions}
        # Trust only the first attestation from the root, and require it to
        # name the actual proof key. Reject extra child certificates.
        require((ATTEST in oids) == (i == 0))
        require(PROVISION not in oids or i == 1)
        if i and x509.ExtensionOID.KEY_USAGE in oids:
            require(cert.extensions.get_extension_for_class(x509.KeyUsage).value.key_cert_sign)
    leaf = path[0]
    key = leaf.public_key()
    require(isinstance(key, ec.EllipticCurvePublicKey) and isinstance(key.curve, ec.SECP256R1))
    binding = hashlib.sha256(
        b"MBoard Android v1:" + data.challenge.encode("ascii") + b":" + point
    ).digest()
    key.verify(base64.b64decode(data.proof, validate=True), binding, ec.ECDSA(hashes.SHA256()))
    check_description(leaf.extensions.get_extension_for_oid(ATTEST).value.value, binding)
