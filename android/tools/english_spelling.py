"""Rebuild both keyboards' correction vocabulary in the full MBoard checkout."""
import bz2
from collections import Counter
import hashlib
from pathlib import Path
import re

ANDROID = Path(__file__).resolve().parents[1]
SOURCE = ANDROID.parent / "Dictionary/eng_sentences_CC0.tsv.bz2"
OUTPUT = ANDROID / "app/src/main/assets/language/EnglishSpelling.txt"
SHA256 = "c2e2edd063a31cbbc8e416a4858225e934bbb0afff485031821e59f230ccf1ca"


def build():
    data = SOURCE.read_bytes()
    if hashlib.sha256(data).hexdigest() != SHA256:
        raise ValueError("Unexpected Tatoeba snapshot")
    counts = Counter()
    for row in bz2.decompress(data).decode("utf-8").splitlines():
        _, language, sentence, _ = row.split("\t")
        if language != "eng":
            raise ValueError("Unexpected language")
        for token in sentence.split():
            word = token.strip('.,?!:;"()')
            if re.fullmatch("[a-z]{3,18}", word):
                counts[word] += 1
    # Exclude rare spellings, names and explicit terms from unsolicited corrections.
    skip = re.compile("ass$|asshole|bitch|bastard|bullshit|cock$|crap$|cunt|damn|dick$|fuck|porn|pussy|sex|shit|slut|whore")
    return [w for w in sorted(counts, key=lambda w: (-counts[w], w))
            if counts[w] >= 8 and not skip.match(w)]


if __name__ == "__main__":
    words = "\n".join(build()) + "\n"
    for path in (OUTPUT, ANDROID.parent / "Core/Resources/EnglishSpelling.txt"):
        path.write_text(words, encoding="utf-8")
