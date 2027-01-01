#!/usr/bin/env python3
"""Inspect the assembled candidate without a signing key or a connected Android device."""
from hashlib import sha256
from pathlib import Path
import os
import re
import struct
import subprocess
import zipfile

os.chdir(Path(__file__).resolve().parent.parent)
TOOLS = Path(os.environ["ANDROID_HOME"]) / "build-tools/35.0.0"
APKS = Path("app/build/outputs/apk")
DEBUG = APKS / "debug/app-debug.apk"
RELEASE = APKS / "release/app-release-unsigned.apk"
SMOKE = APKS / "androidTest/debug/app-debug-androidTest.apk"
PROBE = Path("probe/build/outputs/apk/debug/probe-debug.apk")


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def tool(name, *args):
    return subprocess.check_output([TOOLS / name, *args], text=True)


def inspect_elf(name, data, machine):
    require(data[:6] == b"\x7fELF\x02\x01" and
            struct.unpack_from("<H", data, 18)[0] == machine, f"ABI mismatch {name}")
    offset, = struct.unpack_from("<Q", data, 32)
    size, count = struct.unpack_from("<HH", data, 54)
    alignments = []
    for i in range(count):
        header = offset + i * size
        if struct.unpack_from("<I", data, header)[0] != 1:  # PT_LOAD
            continue
        file_offset, virtual = struct.unpack_from("<QQ", data, header + 8)
        alignment, = struct.unpack_from("<Q", data, header + 48)
        require(alignment >= 16384 and alignment & (alignment - 1) == 0 and
                (virtual - file_offset) % 16384 == 0, f"ELF page alignment {name}")
        alignments.append(alignment)
    require(alignments, f"No load segments in {name}")
    print(f"  {name}  min PT_LOAD alignment {min(alignments)}")


def check_product(path):
    desc = tool("aapt", "dump", "badging", path)
    for value in ("package: name='org.eimg.mboard' versionCode='31' versionName='0.9.0'",
                  "sdkVersion:'26'", "targetSdkVersion:'36'", "provides-component:'ime'",
                  "uses-feature-not-required: name='android.hardware.microphone'"):
        require(value in desc, f"{path} missing {value}")
    require(("application-debuggable" in desc) == (path == DEBUG), f"Debug flag on {path}")
    manifest = tool("aapt", "dump", "xmltree", path, "AndroidManifest.xml")
    exported = "android:exported(0x01010010)=(type 0x12)0xffffffff"
    services = re.findall(r'E: service [^\n]*(?:\n +A: [^\n]*)*', manifest)
    require("android:allowBackup(0x01010280)=(type 0x12)0x0" in manifest and
            "androidx.work.WorkManagerInitializer" not in manifest and
            "com.google.mlkit.common.internal.MlKitInitProvider" not in manifest and
            manifest.count(exported) == 3 and
            any('"org.eimg.mboard.Practice"' in entry and exported in entry
                for entry in re.findall(r'E: activity [^\n]*(?:\n +A: [^\n]*)*', manifest)),
            f"Backup or component policy for {path}")
    for name, permission in (("org.eimg.mboard.Keyboard", "BIND_INPUT_METHOD"),
                             ("androidx.work.impl.background.systemjob.SystemJobService", "BIND_JOB_SERVICE")):
        require(any(f'"{name}"' in entry and exported in entry and
                    f'"android.permission.{permission}"' in entry for entry in services),
                f"Missing or unprotected {name} in {path}")
    # Keep the user-started continuous recorder private and microphone-only.
    recorder = [service for service in services
                if '"org.eimg.mboard.speech.RecordingService"' in service]
    require(len(recorder) == 1 and
            "android:exported(0x01010010)=(type 0x12)0x0" in recorder[0] and
            re.search(r'android:foregroundServiceType\(0x01010599\)=\(type 0x11\)0x80$', recorder[0], re.M),
            f"Continuous recording service for {path}")
    # AndroidX Core protects unexported runtime receivers on older Android releases.
    require(re.search(r'E: permission .*\n +A: android:name.*"org.eimg.mboard.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION".*\n'
                      r' +A: android:protectionLevel.*=\(type 0x11\)0x2\b', manifest),
            f"Missing signature protection in {path}")
    with zipfile.ZipFile(path) as apk:
        require(apk.testzip() is None, f"ZIP integrity for {path}")
        native = {f"lib/{abi}/lib{lib}.so": machine
                  for abi, machine in (("arm64-v8a", 183), ("x86_64", 62))
                  for lib in ("mbtranslate", "digitalink", "language_id_l2c_jni", "translate_jni", "onnxruntime", "onnxruntime4j_jni", "androidx.graphics.path")}
        require(set(n for n in apk.namelist() if n.startswith("lib/")) == native.keys(),
                f"Unexpected native code in {path}")
        for name, machine in native.items():
            require(apk.getinfo(name).compress_type == zipfile.ZIP_STORED, name)
            inspect_elf(name, apk.read(name), machine)
        for file in Path("app/src/main/assets").rglob("*"):
            if file.is_file():
                name = file.relative_to("app/src/main").as_posix()
                if name.endswith(".nara") or name in {"assets/nara/pack/voice.json", "assets/speech/Burmese.mbt", "assets/nara/index.html",
                            "assets/nara/render.js", "assets/nara/pack/rules.json"} or (name.startswith("assets/nara/pack/") and
                        file.name != "english.js" and file.suffix in {".bin", ".onnx", ".wasm", ".mjs", ".js"}):
                    require(name not in apk.NameToInfo, f"Unexpected duplicate voice asset {name}")
                    continue
                require(name in apk.NameToInfo and apk.read(name) == file.read_bytes(), f"Changed or missing asset {name}")
                if name.startswith("assets/voices/") and name.endswith(".m4a"):
                    require(apk.getinfo(name).compress_type == zipfile.ZIP_STORED,
                            f"Voice preview needs an uncompressed asset for openFd: {name}")
        require(not any(name.endswith(".nara") or name.startswith("assets/nara/pack/") and
                        name != "assets/nara/pack/english.js" for name in apk.namelist()),
                "Read Aloud models must be downloaded separately")
        require(apk.getinfo("assets/language/PrefixPredictions.mbp").compress_type == zipfile.ZIP_STORED,
                "Prefix prediction table must be directly mappable")
        require(apk.getinfo("assets/speech/speech.ort").compress_type == zipfile.ZIP_STORED,
                "Speech model must be directly mappable")


def check_release_bundle():
    outputs = APKS.parent
    with zipfile.ZipFile(outputs / "bundle/release/app-release.aab") as bundle:
        mapping = "BUNDLE-METADATA/com.android.tools.build.obfuscation/proguard.map"
        local = outputs / "mapping/release/mapping.txt"
        require(mapping in bundle.namelist() and local.is_file() and local.stat().st_size > 0 and
                bundle.read(mapping) == local.read_bytes(), "Missing or mismatched release R8 mapping")
        dex = [bundle.read(name) for name in bundle.namelist()
               if name.startswith("base/dex/") and name.endswith(".dex")]
        # These names are resolved from native libraries and must survive shrinking.
        for descriptor in (b"Lai/onnxruntime/OrtSession;", b"Lorg/eimg/mboard/translation/Decoder;"):
            require(any(descriptor in data for data in dex), f"Missing JNI class name {descriptor!r}")
        print(f"Release bundle DEX: {sum(map(len, dex)):,} bytes. R8 mapping and JNI names verified.")


def main():
    for entry in Path("ci/read-aloud.sha256").read_text().splitlines():
        digest, name = entry.split("  ")
        require(sha256(Path("app/src/main/assets", name).read_bytes()).hexdigest() == digest, name)
    for resource, digest in (
        ("test/resources/GboardBurmese.tsv", "c6247e182b7dd6bd76a2ff1f5ee6722b5a643f3f79a1286c53b8571b8588da65"),
        ("main/assets/speech/speech.ort", "8f433f1129ef220ddddc8cda5f50effc97ebf6348de08df0bb806b31b142e8da"),
        ("main/assets/speech/silero_vad_16k_op15.onnx", "59892301a48e373121ff29ef512598b4e5ff7ebba1a461e05d490fb3c21b354b"),
        ("main/assets/speech/vocab.json", "5154e188dec1e665f0d6411f003ba91bbdf62757f45c5188f39d018e058a4e8e"),
    ):
        require(sha256(Path("app/src", resource).read_bytes()).hexdigest() == digest, resource)
    print("Original Unicode fixture and speech assets verified")
    check_release_bundle()
    certificates = set()
    for path in (DEBUG, RELEASE, SMOKE, PROBE):
        print(f"{path.name}  {path.stat().st_size} bytes")
        tool("zipalign", "-c", "-P", "16", "4", path)
        product = path in (DEBUG, RELEASE)
        permissions = tool("aapt", "dump", "permissions", path).splitlines()[1:]
        expected = ["uses-permission: name='android.permission.RECORD_AUDIO'",
                    "uses-permission: name='android.permission.FOREGROUND_SERVICE'",
                    "uses-permission: name='android.permission.FOREGROUND_SERVICE_MICROPHONE'",
                    "uses-permission: name='android.permission.ACCESS_NETWORK_STATE'",
                    "uses-permission: name='android.permission.INTERNET'",
                    "uses-permission: name='android.permission.VIBRATE'",
                    "permission: org.eimg.mboard.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION",
                    "uses-permission: name='org.eimg.mboard.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION'"] if product else []
        require(permissions == expected, f"Unexpected permissions for {path} {permissions}")
        if product:
            check_product(path)
        if path == RELEASE:
            result = subprocess.run([TOOLS / "apksigner", "verify", path], capture_output=True, text=True)
            require(result.returncode != 0 and "Missing META-INF/MANIFEST.MF" in result.stderr,
                    f"Expected unsigned release, got {result.stderr}")
        else:
            info = tool("apksigner", "verify", "--print-certs", path)
            digests = re.findall(r"certificate SHA-256 digest: ([0-9a-f]{64})", info)
            require(len(digests) == 1, f"Expected one signer for {path}")
            certificates.add(digests[0])
    require(len(certificates) == 1, "Debug signers differ")
    print("Debug signer SHA-256", certificates.pop())
    print("PASS permissions, backup, IME, assets, ELF, ZIP alignment and debug signing. Release unsigned.")


if __name__ == "__main__":
    main()
