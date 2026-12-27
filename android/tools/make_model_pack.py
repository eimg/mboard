#!/usr/bin/env python3
"""Package the unchanged, pinned Freococo files for the local Android picker."""
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

REVISION = "a54829110fb5e663fadd427c13270fde8636060c"
BASE = "https://huggingface.co/freococo/MyanmarTranslator-210M-Pro/resolve/"
FILES = {
    "tokenizer.model": (2210735, "abb0486c9edaaf32ee5b10074db0077263407d1fe4006c74ad2c6261285b6403"),
    "model.safetensors": (421812880, "b5792cccff854efe02b92ee77817de84786ddcadb022a26bdfe9ee6c594a2349"),
}


def digest(path):
    with path.open("rb") as data:
        return hashlib.file_digest(data, "sha256").hexdigest()


def download(path, size, check):
    # Some mirrors lack the revision URL. Only accept the same pinned bytes
    # from the original publisher, even when the current URL is used.
    with tempfile.TemporaryDirectory(dir=path.parent) as folder:
        tmp = Path(folder) / path.name
        for revision in (REVISION, "main"):
            result = subprocess.run([
                "curl", "-fsSL", "--proto", "=https", "--retry", "2", "--max-filesize", str(size),
                "--write-out", "%{http_code}", f"{BASE}{revision}/{path.name}", "-o", str(tmp),
            ], stdout=subprocess.PIPE, text=True)
            if revision == REVISION and result.returncode == 22 and result.stdout == "404":
                continue
            result.check_returncode()
            break
        if tmp.stat().st_size != size or digest(tmp) != check:
            raise SystemExit("Bad download: " + path.name)
        # Publish the verified file without replacing a concurrent writer.
        path.hardlink_to(tmp)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("folder", type=Path)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--download", action="store_true", help="Fetch missing files from the original public release")
    args = parser.parse_args()
    if args.download:
        args.folder.mkdir(exist_ok=True, parents=True)
    for name, (size, check) in FILES.items():
        path = args.folder / name
        if args.download and not path.exists():
            download(path, size, check)
        if path.stat().st_size != size or digest(path) != check:
            raise SystemExit("Incorrect file: " + name)
    licenses = Path(__file__).resolve().parents[1] / "app/src/main/assets/licenses"
    sources = {name: args.folder / name for name in FILES}
    sources["LICENSE.txt"] = licenses / "Model-LICENSE.txt"
    # The pinned test ZIP contains original BF16 weights. The app's
    # Translation.txt describes the separately quantized 10-bit download.
    sources["SOURCE.txt"] = Path(__file__).with_name("translation-fixture.txt")
    with zipfile.ZipFile(args.archive, "x", compression=zipfile.ZIP_STORED) as pack:
        for name, path in sources.items():
            info = zipfile.ZipInfo(name, (2026, 1, 1, 0, 0, 0))
            info.external_attr = 0o100644 << 16
            with path.open("rb") as data, pack.open(info, "w") as output:
                shutil.copyfileobj(data, output, 1024 * 1024)
    with zipfile.ZipFile(args.archive) as pack:
        if pack.testzip() is not None:
            raise SystemExit("Unreadable archive")
    print(digest(args.archive), "", args.archive.name)


if __name__ == "__main__":
    main()
