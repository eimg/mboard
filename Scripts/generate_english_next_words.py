"""Build the offline next-word table from the pinned Tatoeba English CC0 export."""
import argparse
import bz2
import hashlib
import re
from collections import Counter, defaultdict
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "Dictionary/eng_sentences_CC0.tsv.bz2"
SHA256 = "c2e2edd063a31cbbc8e416a4858225e934bbb0afff485031821e59f230ccf1ca"
OUTPUTS = (ROOT / "Core/Resources/EnglishNextWords.tsv",
           ROOT / "android/app/src/main/assets/language/EnglishNextWords.tsv")
WORD = re.compile(r"([A-Za-z]+(?:'[A-Za-z]+)*)([.,?!:;]?)")


# Limit outputs to everyday conversational words. The corpus also contains news,
# scientific prose and proper names. Contexts and ordering still come from usage.
VOCABULARY = set("""
I I'm I'd I'll I've a able about actually after afternoon again ago ahead all almost already also
always am an and another any anyone anything are aren't around as ask at away back bad be
because become bed been before being believe best better between big bit both bring but by
call called can can't care car case change check city coffee come comes coming common
continue could couldn't course day days deal did didn't different do doctor does doesn't
doing don't done door down drive during each early easy eat else end enough even evening
ever every everyone everything example expect eye eyes face family far fast favorite feel
few find fine finish first follow food for forget form forward found free friend friends
from full fun future gave get getting give go goes going good got great group guess had
hadn't half hand happen happy hard has hasn't have haven't having he he's head hear heard
hello help her here hey hi high him his hold home hope hour hours how hundred idea if
important in information inside instead into is isn't it it's its job just keep kind knew
know known last late later least leave left less let let's life light like little live
long longer look looking looks lot love lunch made make makes making man many matter may
maybe me mean means meet meeting message met might mind minute minutes miss moment money
month months more morning most move much must my name near need never new news next nice
night no nobody not nothing now number of off office often old on once one ones only open or
other others our out outside over own parents part past pay people person phone picture
place plan play please point pretty probably problem put question questions quick ready
real really reason remember reply rest return right road room run safe said same saw say
says school second see seem seen send sense sent set she she's short should shouldn't
show side since small so some someone something sometimes soon sorry sound speak spend
start stay still stop store street such sure take talk team tell than thank thanks that
that's the their them themselves then there there's these they they're thing things think
thinking this those though thought three through time times to today together told tomorrow
tonight too took town travel trip true try trying turn two understand until up us use used
using usually very visit wait walk want was wasn't watch water way ways we we'll we're
week weekend weeks well went were weren't what what's when where whether which while who
whole why will wish with without won't word words work working works world would wouldn't
write year years yes yesterday yet you you'd you'll you're you've young your yourself
account address answer appointment available book booking building busy business class classes
client company contact customer date delivery details email event feedback file friday link
location monday online order page payment photos post project report saturday schedule share
shop sunday support technology thursday training tuesday update video wednesday welcome website
window zoom
""".split())


def build():
    source = SOURCE.read_bytes()
    if hashlib.sha256(source).hexdigest() != SHA256:
        raise ValueError("Tatoeba source differs from the pinned CC0 snapshot")
    counts = defaultdict(Counter)
    for line in bz2.decompress(source).decode("utf-8").splitlines():
        _, language, sentence, _ = line.split("\t")
        if language != "eng":
            raise ValueError("Unexpected language in English corpus")
        context = []
        for token in sentence.replace("’", "'").split():
            match = WORD.fullmatch(token)
            if not match:
                context.clear()
                continue
            word, punctuation = match.groups()
            # Keep ordinary mid-sentence spelling and the first-person pronoun.
            if word.islower() or word == "I" or word.startswith("I'"):
                for size in range(1, len(context) + 1):
                    counts[" ".join(context[-size:])][word] += 1
            context = [] if punctuation else (context + [word.lower()])[-2:]

    rows = []
    for context, following in sorted(counts.items()):
        ranked = sorted(following, key=lambda word: (-following[word], word))
        # Two preceding words give a more specific but less frequent context.
        minimum = 4 if " " in context else 5
        words = [word for word in ranked if following[word] >= minimum and word in VOCABULARY][:3]
        if words:
            rows.append("\t".join([context, *words]) + "\n")
    return "".join(rows).encode("utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify the bundled table")
    args = parser.parse_args()
    data = build()
    for output in OUTPUTS:
        if args.check:
            if output.read_bytes() != data:
                parser.exit(1, f"{output} differs. Regenerate and review the English next-word table.\n")
        else:
            output.write_bytes(data)
