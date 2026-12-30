#!/usr/bin/env python3
"""Regenerate the offline emoji table from pinned Unicode/CLDR sources.

Downloads are cached outside the repository. Example:
    python3 Scripts/generate_emoji.py --cache /tmp/mboard-emoji-sources
Use --offline to regenerate from the verified cache without network access.
"""
import argparse
import hashlib
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET

SOURCES = {
    "emoji-test.txt": ("https://www.unicode.org/Public/18.0.0/emoji/emoji-test.txt", "8f3735cda1f92a779d78af67cf86066bb1f07143dc22f2ac29394d9bc57ab21a"),
    "en.xml": ("https://raw.githubusercontent.com/unicode-org/cldr/release-48/common/annotations/en.xml", "8511aadd046fdba2f0ffe590266ced8bbf48175ad139b2675d85d7141057b235"),
    "my.xml": ("https://raw.githubusercontent.com/unicode-org/cldr/release-48/common/annotations/my.xml", "334f438de3464c151d57fa26aeb25adba7939cd845f40def40478485debc7b3d"),
    "derived-en.xml": ("https://raw.githubusercontent.com/unicode-org/cldr/release-48/common/annotationsDerived/en.xml", "d76bd041c8c9e7b00b716aff8b7d9dbf509877010e191d5efd068be2553e066e"),
    "derived-my.xml": ("https://raw.githubusercontent.com/unicode-org/cldr/release-48/common/annotationsDerived/my.xml", "a767ed31c4d878dcb98f7b7cb57268ebbedd94b9cb34f872eff22112ee6c43a4"),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, required=True)
    parser.add_argument("--offline", action="store_true")
    args = parser.parse_args()
    args.cache.mkdir(parents=True, exist_ok=True)
    for name, (url, digest) in SOURCES.items():
        path = args.cache / name
        if not path.exists() and not args.offline:
            subprocess.run(["curl", "--fail", "--location", "--connect-timeout", "10",
                            "--max-time", "30", url, "--output", str(path)], check=True)
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise ValueError(f"Upstream checksum mismatch: {name}")

    annotations = {}
    for name in ("en.xml", "derived-en.xml", "my.xml", "derived-my.xml"):
        for annotation in ET.parse(args.cache / name).iter("annotation"):
            if not annotation.text or annotation.text == "↑↑↑":
                continue
            glyph = annotation.attrib["cp"].replace("\ufe0f", "")
            terms = annotations.setdefault(glyph, [])
            for term in annotation.text.split(" | "):
                if term not in terms:
                    terms.append(term)

    # One source for both platforms. Only starred phrases suggest while typing.
    # Keep the small typing index independent of the full picker and its font scan.
    suggestions = {}
    aliases = {}
    for line in Path(__file__).with_name("emoji_terms.tsv").read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#"):
            continue
        group, phrases = line.split("\t")
        glyphs = group.split()
        for phrase in phrases.split("|"):
            term = phrase.removeprefix("*")
            if not term or term != term.strip() or term != term.lower():
                raise ValueError(phrase)
            if phrase.startswith("*"):
                if term in suggestions or len(term) > 48:
                    raise ValueError(phrase)
                suggestions[term] = glyphs[0]
            for glyph in glyphs:
                aliases.setdefault(glyph, []).append(term)

    rows = []
    versions = {}
    group = ""
    for line in (args.cache / "emoji-test.txt").read_text().splitlines():
        if line.startswith("# group: "):
            group = line.removeprefix("# group: ")
        match = re.match(r"^([0-9A-F ]+)\s*; fully-qualified\s*# \S+ E([\d.]+) (.+)$", line)
        if not match:
            continue
        codepoints, version, name = match.groups()
        glyph = "".join(chr(int(cp, 16)) for cp in codepoints.split())
        versions[glyph] = float(version)
        terms = annotations.get(glyph.replace("\ufe0f", ""), []) + aliases.get(glyph, [])
        rows.append("\t".join([group, glyph, name, " | ".join(dict.fromkeys(terms)), version]))
    if unknown := aliases.keys() - versions.keys():
        raise ValueError(f"Unknown emoji: {unknown}")
    # iOS 16 minimum. Android additionally tests the installed font.
    if any(versions[glyph] > 14 for glyph in suggestions.values()):
        raise ValueError("A typing suggestion requires a newer emoji font")
    index = "".join(f"{term}\t{glyph}\n" for term, glyph in sorted(suggestions.items()))
    root = Path(__file__).resolve().parents[1]
    for target in ("Keyboard/Resources/Emoji.tsv", "android/app/src/main/assets/language/Emoji.tsv"):
        (root / target).write_text("\n".join(rows) + "\n", encoding="utf-8")
    for target in ("Core/Resources/EmojiSuggestions.tsv", "android/app/src/main/assets/language/EmojiSuggestions.tsv"):
        (root / target).write_text(index, encoding="utf-8")
    print(f"Wrote {len(rows)} Emoji 18.0 entries and {len(suggestions)} typing phrases for both keyboards.")


if __name__ == "__main__":
    main()
