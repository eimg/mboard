"use strict";
// Bilingual adaptation of Nara Mini v1's frontend (Apache 2.0, see NaraMini.txt).
// CMUdict uses American pronunciations. Use Nara's English token boundaries:
// consecutive ASCII letters form one unit, other IPA symbols stand alone.
function pronunciation(word) {
    let left = 0, right = englishTable.length;
    while (left < right) {
        const mid = Math.floor((left+right)/2);
        const start = englishTable.lastIndexOf('\n', mid-1)+1;
        const tab = englishTable.indexOf('\t', start);
        const entry = englishTable.slice(start,tab);
        if (entry > word) right = start;
        else {
            const end = englishTable.indexOf('\n',tab);
            if (word === entry) return englishTable.slice(tab+1,end);
            left = end+1;
        }
    }
}

const letters = 'A biː siː diː iː ɛf ʤiː Aʧ I ʤA kA ɛl ɛm ɛn O piː kjuː ɑːɹ ɛs tiː juː viː dʌbəljuː ɛks wI ziː'.split(' ');
function english(word) {
    const lower = word.toLowerCase();
    const acronym = /^(AI|API|CPU|GPU|USB|UK|US|UI|UX|URL|SMS|PDF|PC|TV|GPS|IT|ID|OK|CEO|USA|BBC|HTML|CSS|ATM|VIP|FAQ|TTS|OTP)$/i;
    const spell = (acronym.test(word) && (word === word.toUpperCase() || lower === 'ai')) ||
                  (/^[A-Z]{2,5}$/.test(word) && !/[AEIOU]/.test(word));
    function symbols(p) { return p.match(/[a-zA-Z]+|[^\s]/g).join(' '); }
    if (!spell) {
        const direct = pronunciation(lower);
        if (direct) return [symbols(direct)];
        // Preserve the pronunciation of known components in compound product names.
        const parts = word.replace(/([a-z])([A-Z])/g, '$1 $2').split(' ');
        if (parts.length > 1) {
            // Array.flatMap is missing from the original Android 8 and 9 WebViews.
            const tokens = [];
            for (const part of parts) tokens.push(...english(part));
            return tokens;
        }
        if (lower.endsWith("'s")) {
            const base = pronunciation(lower.slice(0,-2));
            if (base) return [symbols(base + 'z')];
        }
    }
    return [...lower].filter(c => c !== "'").map(c => symbols(letters[c.charCodeAt(0)-97]));
}

// Inference may need several phrases for one sentence. Keep playback boundaries
// separate, including when a full stop lands exactly on the model input limit.
function speechPhrases(tokens) {
    const phrases = [];
    let group = [], size = 0;
    function finish(sentenceEnd = false) {
        if (group.some(t => !',.!?'.includes(t))) phrases.push({symbols:group, sentenceEnd});
        else if (sentenceEnd && phrases.length) phrases[phrases.length-1].sentenceEnd = true;
        group = [];
        size = 0;
    }
    for (const token of tokens) {
        if (size + token.length + 1 > 200 || group.length >= 48) finish();
        group.push(token);
        size += token.length + 1;
        if ('.!?'.includes(token)) finish(true);
        else if (token === ',' && size >= 130) finish();
    }
    finish(true);
    return phrases;
}

// Keep word breaks during pronunciation. Only thin the pauses inferred from
// whitespace, never the commas written by the user.
function readingPauses(tokens) {
    const result = [];
    let run = 0;
    for (let i = 0; i < tokens.length; ++i) {
        const token = tokens[i];
        if (token === ' ') {
            if (run < 7) continue;
            // Avoid an extra pause immediately before the end of a clause.
            let ahead = 0;
            for (let j = i + 1; j < tokens.length && ahead < 3; ++j) {
                if (',.!?'.includes(tokens[j])) break;
                if (tokens[j] !== ' ') ++ahead;
            }
            if (ahead < 3) continue;
            result.push(',');
            run = 0;
        } else {
            result.push(token);
            run = ',.!?'.includes(token) ? 0 : run + 1;
        }
    }
    return result;
}

// Both renderers use this speech-only copy. A single wrap inside a sentence
// reads like a space. Never join across a blank line or a sentence-ending line.
function readingPhrases(input, phonemize) {
    const phrases = [];
    const lines = input.replace(/\r\n?|\u0085|\u2028/g, '\n').replace(/[\v\f\u2029]/g, '\n\n')
        .replace(/[^\S\n]+/g, ' ').replace(/ ?\n ?/g, '\n')
        .replace(/([^\n။.!?])\n(?!\n)/g, '$1 ');
    for (const line of lines.split(/\n+/)) {
        let group = [], count = 0;
        function finish() {
            if (group.length) phrases.push(...speechPhrases(group));
            group = [];
            count = 0;
        }
        for (const part of line.match(/[^။]+။*|။+/g) || []) {
            const text = part.trim();
            if (!text) continue;
            const tokens = readingPauses(phonemize(text, true));
            if (!tokens.length) continue;
            // Limit both duration and encoder workload. A short group must
            // fit in one inference phrase and retain its last sentence ending.
            const short = /[က-အ]/.test(text) && !/[.!?]/.test(text) && tokens.length <= 13;
            if (!short || count === 3 || group.length + tokens.length > 24 ||
                group.join(' ').length + tokens.join(' ').length + 1 > 112) finish();
            if (group.length) group[group.length - 1] = ',';
            group.push(...tokens);
            ++count;
            if (!short || !text.endsWith('။') || tokens[tokens.length - 1] !== '.') finish();
        }
        finish();
    }
    return phrases;
}

function burmeseFrontend(r) {
    const keys = Object.keys(r.lex).sort((a, b) => b.length - a.length);
    const voiced = new Set(r.voice), schwa = new Set(r.schwa);

    function number(n) {
        if (!n) return r.digits[0];
        if (n >= 100000) return number(Math.floor(n / 100000)) + 'သိန်း' + (n % 100000 ? number(n % 100000) : '');
        let out = '';
        for (let place = 4; place >= 0; --place) {
            const scale = 10 ** place, digit = Math.floor(n / scale) % 10;
            if (!digit) continue;
            if (digit !== 1 || place !== 1 || out) out += r.digits[digit];
            const unit = r.places[place] || '';
            out += n % scale && r.creaky[unit] || unit;
        }
        return out;
    }

    function normalize(text) {
        const digits = s => [...s].map(c => r.digits[c]).join(' ');
        text = text.replace(/[’‘]/g, "'").replace(/[A-Za-zÀ-ž]+/g,
            word => word.normalize('NFD').replace(/[\u0300-\u036f]/g, ''));
        text = text.replace(/(?:[၀-၉]|ဝ(?![ါ-ှ]))+/g, s => /[၀-၉]/.test(s) ? s.replace(/ဝ/g,'၀') : s)
            .replace(/[၀-၉]/g, c => String(c.charCodeAt(0) - 0x1040))
            .replace(/(\d{1,3}(?:,\d{3})+|\d+)(?:\.(\d+))?(k(?![a-z]))?(\s?%)?(\s?(?:ks|mmk|kyats?)\b)?/gi,
                (_, raw, fraction, k, percent, money) => {
                    raw = raw.replace(/,/g, '');
                    const words = (raw.length > 10 || (/^0\d/.test(raw) && !fraction)) ? digits(raw)
                        : number(Number(raw) * (k ? 1000 : 1)) + (fraction ? ' ဒသမ ' + digits(fraction) : '');
                    return ' ' + words + (percent ? ' ရာခိုင်နှုန်း' : '') + (money ? ' ကျပ်' : '') + ' ';
                })
            .replace(/[\u200b\ufeff]/g, '').replace(/့်/g, '့်').replace(/သြော်/g, 'ဪ').replace(/သြ/g, 'ဩ');
        for (const [a,b] of r.INDEP_TO_A) text = text.split(a).join(b);
        return text.replace(/င်္/g, 'င်').replace(/([က-အ])္/g, '$1်').replace(/ဿ/g, 'သ်သ')
            .replace(/၎င်း/g, 'လည်းကောင်း').replace(/၌/g, 'နှိုက်').replace(/၍/g, 'ရွေ့').replace(/၏/g, 'အိ')
            .replace(/ေ[ါာ]်/g, '\ue001').replace(/[^က-အါ-ှ၊။,.!?A-Za-z'\ue001]+/g, ' ').replace(/(^|[^A-Za-z])'|'(?![A-Za-z])/g, '$1 ').trim();
    }

    function syllable(s) {
        const match = /^([က-အ])([ျြွှ]*)([ါာိီုူေဲ]*)(?:([က-အ])်)?(ံ?)(့?)(း?)(့?)$/.exec(s.replace(/\ue001/g, 'ော'));
        if (!match) return;
        const [,base,med,vowels,end,nasal,dot,high,last] = match;
        let onset = r.ONSET[base], glide = '', w = med.includes('ွ');
        if (med.includes('ှ')) onset = r.ASPIRATE[onset] || onset;
        if (/[ျြ]/.test(med)) {
            if (r.VELAR_PAL[onset]) onset = r.VELAR_PAL[onset];
            else if (onset === 'ŋ') onset = 'ɲ';
            else if (!['ʃ','j'].includes(onset)) glide = 'j';
        }
        const order = 'ေိီုူာဲ';
        const key = [...vowels.replace(/ါ/g,'ာ')].sort((a,b) => order.indexOf(a) - order.indexOf(b)).join('');
        let [rhyme, tone] = r.V[key] || [];
        if (end || nasal) {
            tone = '˧';
            if (end === 'ယ') rhyme = key === 'ို' ? 'o' : 'ɛ';
            else if (end === 'ည') rhyme = key === 'ေ' ? 'ɛ' : 'e';
            else if (end !== 'လ' && end !== 'ဟ') {
                const fc = nasal ? 'F_N' : r.final[end];
                if (w && !key && r.closed['ွ'+fc]) {
                    rhyme = r.closed['ွ'+fc];
                    w = false;
                } else rhyme = r.closed[key+fc];
                if (!rhyme) return;
                if (base === 'ဝ' && !key) rhyme = rhyme.replace(/^a([ʔɴ])$/, 'ʊ$1');
                if (rhyme.endsWith('ʔ')) tone = '';
            }
        }
        if (!onset || !rhyme) return;
        if (tone && high) tone = '˥';
        else if (tone && (dot || last)) tone = 'ˀ';
        if (s.includes('\ue001') && rhyme === 'ɔ' && tone === '˥') tone = '˧';
        return [onset, glide + (w ? 'w' : ''), rhyme, tone].filter(Boolean);
    }

    function chars(parts) {
        const tone = ['˧','˥','ˀ'].includes(parts[parts.length-1]) ? r.char[parts.pop()] : '';
        const rhyme = r.rhyme[parts.pop()];
        if (!rhyme || parts.some(p => !r.char[p])) return '';
        return parts.map(p => r.char[p]).join('') + rhyme.map(c => r.char[c] || c).join('') + tone;
    }

    return function phonemes(input, markSpaces = false) {
        const text = normalize(input), tokens = [], run = [];
        function flush() {
            run.forEach((s, i) => {
                let parts = syllable(s);
                if (!parts) return;
                const prev = run[i-1], next = run[i+1];
                if (s === 'တစ်' && next && (r.classifiers.includes(next) || !prev ||
                    (prev !== next && !(i >= 3 && run[i-3] === prev && run[i-2] === s)))) {
                    parts = ['t','ə'];
                } else {
                    if (voiced.has(prev + ':' + s)) parts[0] = r.VOICE_MAP[parts[0]] || parts[0];
                    if (schwa.has(next + ':' + s)) parts = [parts[0], 'ə'];
                }
                const symbol = chars(parts);
                if (symbol) tokens.push(symbol);
            });
            run.length = 0;
        }
        const middle = /[ါ-း်ျြွှ]/;
        let current = '', lastEnglish = false;
        for (let i = 0; i < text.length; ++i) {
            const c = text[i];
            if (/[A-Za-z]/.test(c)) {
                if (current) { run.push(current); current = ''; }
                flush();
                const word = /^[A-Za-z]+(?:'[A-Za-z]+)*/.exec(text.slice(i))[0];
                tokens.push(...english(word));
                i += word.length - 1;
                lastEnglish = true;
                continue;
            }
            const key = keys.find(k => text.startsWith(k, i) && !middle.test(text[i+k.length] || ''));
            if (current && (key || r.PUNCT[c] || (/[က-အ]/.test(c) && text[i+1] !== '်'))) {
                run.push(current);
                current = '';
            }
            if (key) {
                flush();
                for (const p of r.lex[key].split(' ')) {
                    const symbol = chars(p.split('-'));
                    if (symbol) tokens.push(symbol);
                }
                i += key.length - 1;
            } else if (r.PUNCT[c]) {
                flush();
                const last = tokens[tokens.length-1], p = r.PUNCT[c];
                if (!last) continue;
                if (p === ' ') {
                    if (!lastEnglish && !/[A-Za-z]/.test(text[i+1] || '') && !' ,.!?'.includes(last)) {
                        tokens.push(markSpaces ? ' ' : ',');
                    }
                } else if (last === ',' || last === ' ') tokens[tokens.length-1] = p;
                else if (last !== p) tokens.push(p);
            } else current += c;
            if (c !== ' ') lastEnglish = false;
        }
        if (current) run.push(current);
        flush();
        if (tokens[tokens.length-1] === ',' || tokens[tokens.length-1] === ' ') tokens.pop();
        return tokens;
    };
}
