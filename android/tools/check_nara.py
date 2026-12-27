"""Compare the bundled mobile pronunciation port with the pinned Nara frontend."""
import json
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[2]
voices = root / 'Scripts/voices'
sys.path.insert(0, str(voices / '.build/nara'))
from frontend.my_numbers import verbalize
from frontend.nara_frontend import phonemize

samples = [(voices / name).read_text().strip() for name in ('Sample.txt', 'Paragraph.txt')]
samples += ['မင်္ဂလာပါရှင်။ နေကောင်းလား။', 'ဒီနေ့ ရာသီဥတု အရမ်းကောင်းတယ်။',
            '၁၉၉၀ ခုနှစ်မှာ ငွေ ၅၀၀၀ ကျပ်။']
folder = root / 'android/app/src/main/assets/nara'
# Expected English sequences from Nara's US English frontend.
mixed = {
    'Hello world!': 'h ə l ˈ O w ˈ ɜ ː ld !',
    'မင်္ဂလာပါ Hello World ဒီနေ့': 'miɴ→ ɡə la→ pa→ h ə l ˈ O w ˈ ɜ ː ld di→ ne↓',
    'ဒီနေ့ meeting ရှိတယ်။': 'di→ ne↓ m ˈ i ː ɾ ɪ ŋ ʃi↓ dɛ→ .',
    'iPhone Android Google keyboard English voice test MBoard':
        'ˈ I f ˈ On ˈ æ nd ɹ Yd ɡ ˈ u ː ɡ ə l k ˈ i ː b ɔ ː ɹ d ˈ ɪ ŋ ɡ l ɪ ʃ v ˈ Ys t ˈ ɛ st ˈ ɛ m b ˈ ɔ ː ɹ d',
}
samples.extend(mixed)
script = (folder / 'frontend.js').read_text() + r"""
const fs = require('fs');
const englishTable = require('vm').runInNewContext(fs.readFileSync('pack/english.js', 'utf8')+';englishTable');
const convert = burmeseFrontend(JSON.parse(fs.readFileSync('pack/rules.json','utf8')));
const inputs = JSON.parse(fs.readFileSync(0,'utf8'));
const vocab = JSON.parse(fs.readFileSync(process.argv[1], 'utf8')).vocab;
const unknown = convert('qzx'.repeat(600));
if (unknown.length !== 1800) throw Error('Unknown word letters were skipped');
const assert = require('node:assert/strict');
const read = input => readingPhrases(input, convert);
// Android 8 and 9 shipped with WebViews older than Chromium 69.
const flatMap = Array.prototype.flatMap;
try {
    delete Array.prototype.flatMap;
    assert.deepEqual(read('helloWorld'), read('Hello world'));
    assert.deepEqual(read('ဒီနေ့ MyMessage'), read('ဒီနေ့ My Message'));
} finally {
    Array.prototype.flatMap = flatMap;
}
const symbols = input => read(input).flatMap(p => p.symbols);
const words = tokens => tokens.filter(t => !',.!?'.includes(t));
const sample = 'ဒီနေ့ မိုးရွာတယ်။ အပြင်မထွက်ဖြစ်ဘူး။ အိမ်မှာပဲ နေလိုက်တယ်။';
assert.deepEqual(read(sample), read('ဒီနေ့ မိုးရွာတယ်၊ အပြင်မထွက်ဖြစ်ဘူး၊ အိမ်မှာပဲ နေလိုက်တယ်။'));
assert.deepEqual(symbols(sample).filter(t => ',.!?'.includes(t)), [',', ',', '.']);
assert.deepEqual(read(sample), read('   ဒီနေ့ \t  မိုးရွာတယ်။   အပြင်မထွက်ဖြစ်ဘူး။  အိမ်မှာပဲ\nနေလိုက်တယ်။   '));
assert.equal(read('ဒီနေ့။\r\n မနက်ဖြန်။\n \n နောက်နေ့။').length, 3);
assert.equal(read('ဒီနေ့\n\nမနက်ဖြန်').length, 2);
assert.equal(read('ဒီနေ့။'.repeat(7)).length, 3);
assert.equal(read('ကျောင်း။' + 'မြန်မာ'.repeat(20) + '။')[0].symbols.at(-1), '.');
assert.deepEqual(symbols('ဒီနေ့၊ မနက်ဖြန်။').filter(t => ',.'.includes(t)), [',', '.']);
assert.deepEqual(symbols('ဒီနေ့။ Hello   world! Good morning?'), convert('ဒီနေ့။ Hello world! Good morning?'));
assert.deepEqual(symbols('ကျောင်း။ သင်္ကြန်? ဟုတ်တယ်!').filter(t => '.!?'.includes(t)), ['.', '?', '!']);
assert.deepEqual(readingPauses([...Array(7).fill('a'), ' ', 'b', 'c', 'd']), [...Array(7).fill('a'), ',', 'b', 'c', 'd']);
for (const [tokens, expected] of [
    [convert('မင်္ဂလာပါ။ Hello! Hello? hello'), [true, true, true, true]],
    [[...Array(49).fill('a'), '.', 'b'], [false, true, true]],
    [[...Array(48).fill('a'), '.', 'b'], [true, true]],
    [[...Array(35).fill('abc'), ',', 'b'], [false, true]]
]) {
    const ends = speechPhrases(tokens).map(p => p.sentenceEnd);
    if (JSON.stringify(ends) !== JSON.stringify(expected)) throw Error('Incorrect sentence boundaries: '+ends);
}
for (const input of [...inputs, sample, 'qzx'.repeat(600), "AI USB WiFi can't", 'meetingရှိတယ်',
                     '၁၂.၅ % နှင့် 5,000 MMK', 'မင်္ဂလာပါ။'.repeat(300)]) {
    const tokens = convert(input);
    const phrases = read(input);
    assert.deepEqual(words(phrases.flatMap(p => p.symbols)), words(tokens));
    assert.ok(phrases.every(p => p.symbols.length <= 48 && !p.symbols.includes(' ')));
    if (!phrases.length || phrases.some(p => p.symbols.join(' ').length > 508)) throw Error('Invalid phrase');
    if ([...tokens.join(' ')].some(c => vocab[c] == null)) throw Error('Unsupported pronunciation symbol');
}
console.log(JSON.stringify(inputs.map(text => convert(text).join(' '))));
"""
actual = json.loads(subprocess.check_output(['node', '-e', script, voices / '.build/nara/onnx/htet-myat/voice.json'], cwd=folder,
                                           input=json.dumps(samples), text=True))
for sample, result in zip(samples, actual, strict=True):
    expected = mixed[sample] if sample in mixed else phonemize(verbalize(sample))
    if expected != result:
        raise ValueError(f'{sample}\nExpected {expected}\nReceived {result}')
print(f'Mobile pronunciation matched Nara for {len(samples)} samples.')
print('Speech spacing, punctuation, paragraph and phrase limit checks passed.')
