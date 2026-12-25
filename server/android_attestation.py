"""Google-rooted Android key attestation for Play and our Play-signed universal APK."""

import asyncio
import base64
import hashlib
import json
import os
import subprocess
import threading
import time
from datetime import UTC, datetime
from enum import Enum
from pathlib import Path

import httpx
from asn1crypto import parser
from cryptography import x509
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.verification import (
    Criticality,
    ExtensionPolicy,
    PolicyBuilder,
    Store,
    VerificationError,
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


class BootState(Enum):
    VERIFIED = "verified"
    UNLOCKED = "unlocked"


class Unavailable(Exception):
    pass


class VerifierUnavailable(Unavailable):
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


class Rejected(ValueError):
    """Only fixed internal labels may reach the aggregate counters."""


def require(test, reason="description_format"):
    if not test:
        raise Rejected(reason)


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
    require(len(matches) == 1, "boot_field" if tag == 704 else "app_field")
    return matches[0]


def check_description(encoded, binding):
    desc = items(encoded)
    require(len(desc) == 8)
    for level in (desc[1], desc[3]):
        require(contents(level, 10) in (b"\x01", b"\x02"), "security_level")
    require(contents(desc[4], 4) == binding, "challenge")
    boot = items(field(desc[7], 704))
    locked, state = contents(boot[1], 1), contents(boot[2], 10)
    # Only classify coherent Android RootOfTrust pairs. ORANGE is a separate
    # authorization class. Its OS-reported app identity has lower assurance.
    if (locked, state) == (b"\xff", b"\0"):
        boot_state = BootState.VERIFIED
    elif (locked, state) == (b"\0", b"\x02"):
        boot_state = BootState.UNLOCKED
    else:
        raise Rejected("boot_unverified")
    packages, signers = items(contents(field(desc[6], 709), 4))
    apps = items(packages, 17)
    require(apps, "package_missing")
    require(len(apps) == 1, "package_multiple")
    name, version = items(apps[0])
    package = contents(name, 4)
    version_code = int.from_bytes(contents(version, 2), "big", signed=True)
    digests = items(signers, 17)
    if package != PACKAGE:
        if package == b"UnknownPackage" and version_code == 1:
            raise Rejected("package_unknown")
        if not package:
            raise Rejected("package_empty")
        if not digests:
            raise Rejected("package_other_no_signer")
        if len(digests) != 1:
            raise Rejected("package_other_multiple_signers")
        if contents(digests[0], 4) == SIGNER:
            raise Rejected("package_other_expected_signer")
        raise Rejected("package_other_signer")
    require(version_code >= CONFIG.android_min_version, "version")
    require(len(digests) == 1, "signer_count")
    require(contents(digests[0], 4) == SIGNER, "signer")
    return boot_state


def check_ca(_policy, _cert, constraints):
    require(constraints.ca, "chain_ca")


def failure_reason(error):
    # Never count exception text, certificate subjects or input-derived values.
    if isinstance(error, Rejected):
        return error.args[0]
    if isinstance(error, InvalidSignature):
        return "proof_signature"
    if isinstance(error, VerificationError):
        # These hints are diagnostic only. Unknown library messages stay generic.
        message = str(error).lower()
        for hint, label in (
            ("not valid at validation time", "chain_time"),
            ("expired", "chain_time"),
            ("algorithm", "chain_algorithm"),
            ("extension", "chain_extension"),
            ("signature", "chain_signature"),
            ("max depth", "chain_depth"),
            ("issuer", "chain_issuer"),
        ):
            if hint in message:
                return label
        return "chain_invalid"
    return "malformed" if isinstance(error, (ValueError, IndexError)) else "unexpected"


def standard_path(chain, roots):
    ca = ExtensionPolicy.permit_all().require_present(
        x509.BasicConstraints, Criticality.AGNOSTIC, check_ca
    )
    verifier = (
        PolicyBuilder()
        .store(Store(roots))
        .max_chain_depth(7)
        .extension_policies(ca_policy=ca, ee_policy=ExtensionPolicy.permit_all())
        .build_client_verifier()
    )
    try:
        return verifier.verify(chain[0], chain[1:]).chain
    except VerificationError as exc:
        # Diagnose only after rejection. Never retry at a different time or
        # treat a certificate supplied by the client as a trust anchor.
        if failure_reason(exc) == "chain_time":
            now = datetime.now(UTC)
            for i, cert in enumerate(chain):
                if cert.not_valid_after_utc < now:
                    raise Rejected("issuer_expired" if i else "leaf_expired") from exc
                if cert.not_valid_before_utc > now:
                    raise Rejected("issuer_future" if i else "leaf_future") from exc
        raise


VERIFIER_LIB = (
    Path(__file__).resolve().parent / "verifier" / "build" / "install" / "mboard-verifier" / "lib"
)
_java_slot = threading.BoundedSemaphore(1)


def factory_path(chain, roots, now):
    # Only the server's pinned anchor can terminate the path. Check signatures
    # before starting a JVM, so unauthenticated chains cannot consume its slot.
    anchor = next(
        (
            root
            for root in roots
            if root.subject == chain[2].issuer and root.public_key() == chain[-1].public_key()
        ),
        None,
    )
    require(anchor is not None, "chain_issuer")
    path = [*chain[:3], anchor]
    require(anchor.not_valid_before_utc <= now <= anchor.not_valid_after_utc, "chain_time")
    require(path[0].not_valid_before_utc <= now <= path[0].not_valid_after_utc, "leaf_time")
    for i, cert in enumerate(path):
        require(PROVISION not in {ext.oid for ext in cert.extensions}, "issuer_expired")
        require(cert.not_valid_before_utc <= now, "issuer_future")
        require(
            not any(
                ext.critical and isinstance(ext.value, x509.UnrecognizedExtension)
                for ext in cert.extensions
            ),
            "chain_extension",
        )
        if i:
            ca = cert.extensions.get_extension_for_class(x509.BasicConstraints).value
            require(ca.ca and (ca.path_length is None or ca.path_length >= i - 1), "chain_ca")
        if i < 3:
            try:
                cert.verify_directly_issued_by(path[i + 1])
            except (InvalidSignature, ValueError) as exc:
                raise Rejected("chain_signature") from exc
    return path


def google_verify(path, binding, blocked):
    # Only trusted settings, canonical encodings and hex serials cross the
    # private pipe. Never pass request data in arguments or log JVM output.
    lines = [
        PACKAGE,
        str(CONFIG.android_min_version).encode(),
        base64.b64encode(SIGNER),
        base64.b64encode(binding),
        b" ".join(b"%x" % serial for serial in blocked),
        *(base64.b64encode(cert.public_bytes(serialization.Encoding.DER)) for cert in path),
    ]
    if not _java_slot.acquire(blocking=False):
        raise VerifierUnavailable()
    try:
        result = subprocess.run(
            [
                "java",
                "-Xmx96m",
                "-XX:ActiveProcessorCount=2",
                "-XX:+UseSerialGC",
                "-XX:-UsePerfData",
                "-XX:ErrorFile=/dev/null",
                "-XX:-CreateCoredumpOnCrash",
                "-cp",
                str(VERIFIER_LIB / "*"),
                "FactoryVerifier",
            ],
            input=b"\n".join(lines) + b"\n",
            stdout=subprocess.PIPE,
            env={"PATH": os.environ.get("PATH", os.defpath)},
            stderr=subprocess.DEVNULL,
            timeout=6,
            check=True,
        )
    except (OSError, subprocess.SubprocessError) as exc:
        raise VerifierUnavailable() from exc
    finally:
        _java_slot.release()
    outcomes = {
        b"nonfactory": "issuer_expired",
        b"path": "factory_path",
        b"constraint": "factory_constraint",
        b"extension": "factory_extension",
        b"invalid": "factory_invalid",
    }
    verdict = result.stdout.strip()
    if verdict in outcomes:
        raise Rejected(outcomes[verdict])
    if verdict != b"verified":
        raise VerifierUnavailable()


def verify(data, point, blocked, roots=None):
    require(2 <= len(data.androidChain) <= 8 and len(data.proof) <= 96 and not data.keyID, "format")
    try:
        chain = [
            x509.load_der_x509_certificate(base64.b64decode(v, validate=True))
            for v in data.androidChain
        ]
    except ValueError as exc:
        raise Rejected("certificate_format") from exc
    roots = ROOTS if roots is None else roots
    now = datetime.now(UTC)
    # Google classifies factory provisioning and applies Android's validity
    # policy. Its verdict is mandatory on this route. No clock overrides.
    factory = len(chain) == 4 and any(c.not_valid_after_utc < now for c in chain[1:3])
    path = factory_path(chain, roots, now) if factory else standard_path(chain, roots)
    require(len(path) >= 2, "chain_length")
    for i, cert in enumerate(path):
        require(cert.serial_number not in blocked, "revoked")
        oids = {ext.oid for ext in cert.extensions}
        # Trust only the first attestation from the root, and require it to
        # name the actual proof key. Reject extra child certificates.
        require((ATTEST in oids) == (i == 0), "attestation_position")
        require(PROVISION not in oids or i == 1, "provisioning_position")
        if i and x509.ExtensionOID.KEY_USAGE in oids:
            require(
                cert.extensions.get_extension_for_class(x509.KeyUsage).value.key_cert_sign,
                "ca_usage",
            )
    leaf = path[0]
    key = leaf.public_key()
    require(
        isinstance(key, ec.EllipticCurvePublicKey) and isinstance(key.curve, ec.SECP256R1),
        "key_type",
    )
    binding = hashlib.sha256(
        b"MBoard Android v1:" + data.challenge.encode("ascii") + b":" + point
    ).digest()
    key.verify(base64.b64decode(data.proof, validate=True), binding, ec.ECDSA(hashes.SHA256()))
    boot = check_description(leaf.extensions.get_extension_for_oid(ATTEST).value.value, binding)
    if factory:
        google_verify(path, binding, blocked)
    return boot, factory
