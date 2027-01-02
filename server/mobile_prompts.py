"""Export the worker's first-pass writing prompts for direct mobile Chat Completions."""

import argparse
import json
from pathlib import Path

import intent
import pilot
from voice_schema import Payload

DESTINATION = Path(__file__).resolve().parents[1] / "android/app/src/main/assets/ProPrompts"


def check_user(messages, fields):
    user = messages.pop()
    if user["role"] != "user" or json.loads(user["content"]) != fields:
        raise ValueError("Update the mobile final message format before regenerating prompts")


def templates():
    files = {}
    styles = {}
    for style in sorted(pilot.STYLES):
        name = "burmese" if style == "မြန်မာ" else style.lower().replace(":", "").replace(" ", "-")
        if not name.isascii() or not name.replace("-", "").isalpha() or name in files:
            raise ValueError(f"Invalid or duplicate prompt name for {style}")
        variants = styles[style] = [name]
        field = "incoming" if style in pilot.REPLY_SENDERS else "draft"
        for draft in ("sample", "sample က"):
            data = Payload(op="style", style=style, draft=draft)
            messages, _ = pilot.writing_messages(data, "")
            check_user(messages, {field: draft})
            if name not in files:
                files[name] = messages
            elif messages != files[name]:
                variants.append(name + "-my")
                files[variants[-1]] = messages

            # Verify that mobile can append the fixed rules and supply only the final JSON.
            data.preference = "sample preference"
            preferred, _ = pilot.writing_messages(data, "")
            expected = [dict(m) for m in messages]
            expected[0]["content"] += pilot.PREFERENCE_RULES
            check_user(preferred, {field: draft, "preference": data.preference})
            if preferred != expected:
                raise ValueError(f"Unexpected preference format for {style}")

    for name, draft in (("compose", ""), ("edit", "sample")):
        messages, _ = pilot.writing_messages(Payload(op="intent", draft=draft), "sample instruction")
        fields = {"instruction": "sample instruction"}
        if draft:
            fields["draft"] = draft
        check_user(messages, fields)
        files["voice-" + name] = messages
    files["index"] = {"styles": styles, "replies": sorted(pilot.REPLY_SENDERS),
                      "preference": pilot.PREFERENCE_RULES, "command": intent.END.pattern,
                      "english": intent.ENGLISH.pattern, "phrases": intent.ECHO_PHRASES}
    return {name + ".json": (json.dumps(value, ensure_ascii=False, indent=2) + "\n").encode()
            for name, value in files.items()}


def stale_files(expected):
    actual = {p.name: p.read_bytes() for p in DESTINATION.glob("*.json")}
    return sorted(k for k in actual.keys() | expected.keys() if actual.get(k) != expected.get(k))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail if the bundled prompts differ")
    args = parser.parse_args()
    expected = templates()
    if not args.check:
        DESTINATION.mkdir(parents=True, exist_ok=True)
        for name, data in expected.items():
            (DESTINATION / name).write_bytes(data)
    if stale := stale_files(expected):
        raise SystemExit("Regenerate mobile prompts and remove obsolete files: " + ", ".join(stale))
    print(f"{len(expected)} files, largest {max(map(len, expected.values()))} bytes")


if __name__ == "__main__":
    main()
