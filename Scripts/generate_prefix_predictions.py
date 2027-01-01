"""Compile ranked, spaced continuations. Only the resulting table ships."""
import argparse
from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path
import random
import re
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUTPUTS = [ROOT / folder / 'PrefixPredictions.mbp' for folder in (
    'Core/Resources', 'android/app/src/main/assets/language')]
SOURCES = {
    'en': ('self-dialogs.json', '1e590ed0ccee279e40c2fb9e083d3b9417477c6bfe35ce5b2277167698dd858d'),
    'my': ('line_index_female.tsv', '57f077f2e43ad8f38092a14c5582f7a840629d956cf85cd60829fd211bd34d43'),
}


def documents(lang, source):
    if lang == 'en':
        for dialog in json.loads(source):
            yield [re.findall("[a-z]+(?:'[a-z]+)*", part)
                   for turn in dialog['utterances'] if turn['speaker'] == 'USER'
                   for part in re.split('[.!?;0-9]+', turn['text'].lower().replace('’', "'"))]
    else:
        for line in source.splitlines():
            yield [re.findall('[က-ဿ၌-၏]+', part)
                   for part in re.split('[၊။]', line.split('\t')[1])]


def train(lang, args, directory):
    name, digest = SOURCES[lang]
    raw = (args.sources / name).read_bytes()
    if hashlib.sha256(raw).hexdigest() != digest:
        raise ValueError(f'Unexpected input for {name}')
    docs = list(documents(lang, raw.decode()))
    # Keep the evaluation and ranking splits out of the language model.
    random.Random(72).shuffle(docs)
    counts = Counter()
    seen = set()
    corpus = directory / 'corpus'
    with corpus.open('w', encoding='utf-8') as out:
        for index, doc in enumerate(docs):
            if index >= len(docs) * .65:
                break
            for tokens in doc:
                sentence = ' '.join(tokens)
                if len(tokens) < 2 or sentence in seen:
                    continue
                seen.add(sentence)
                print(sentence, file=out)
                for i in range(1, len(tokens)):
                    counts[tokens[i - 1]] += 1
                    if i >= 2:
                        counts[' '.join(tokens[i - 2:i])] += 1

    model = directory / 'model.arpa'
    with corpus.open('rb') as src, model.open('wb') as dst:
        subprocess.run([args.lmplz, '-o', '3', '--discount_fallback', '-S', '128M',
                        '-T', str(directory)], stdin=src, stdout=dst, check=True)
    ranked = defaultdict(list)
    minimum = 3 if lang == 'en' else 2
    with model.open(encoding='utf-8') as stream:
        for line in stream:
            fields = line.rstrip().split('\t')
            if len(fields) < 2 or '<' in fields[1]:
                continue
            context, _, word = fields[1].rpartition(' ')
            if counts[context] >= minimum and 2 <= len(word) <= 30:
                ranked[context].append((float(fields[0]), word))
    return ranked


def compile_table(entries):
    # MBP1, row count, then absolute little-endian offsets including an end
    # sentinel. Each sorted UTF-8 row contains context and 1-8 tab-separated words.
    header = struct.pack('<4sI', b'MBP1', len(entries))
    offset = len(header) + 4 * (len(entries) + 1)
    rows = bytearray()
    offsets = [offset]
    for key, scores in sorted(entries.items()):
        words = [w for _, w in sorted(scores, reverse=True)[:8]]
        row = '\t'.join([key, *words]).encode()
        if len(row) > 1024:
            raise ValueError(f'Oversized row for {key}')
        rows.extend(row)
        offsets.append(offset + len(rows))
    if offsets[-1] > 1024 * 1024:
        raise ValueError('Prediction table exceeds the 1 MiB budget')
    return header + struct.pack(f'<{len(offsets)}I', *offsets) + rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('sources', type=Path)
    parser.add_argument('--lmplz', default='lmplz')
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as tmp:
        entries = {}
        for lang in SOURCES:
            entries.update(train(lang, args, Path(tmp)))
    table = compile_table(entries)
    for path in OUTPUTS:
        if args.check:
            if path.read_bytes() != table:
                raise SystemExit(f'Out of date: {path}')
        else:
            path.write_bytes(table)
    print(f'{len(entries)} contexts, {len(table)} bytes')


if __name__ == '__main__':
    main()
