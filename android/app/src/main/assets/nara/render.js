"use strict";
// The caller creates an isolated local page per panel. No text in URLs or storage.
async function asset(file) {
    const response = await fetch('pack/' + file);
    if (!response.ok) throw Error('Missing asset');
    return new Uint8Array(await response.arrayBuffer());
}

// An isolated page can still lack module workers or shared-memory cloning.
// Prove that a worker can mutate the same Wasm page before loading either model.
async function checkSpeechThreads() {
    if (globalThis.crossOriginIsolated !== true) throw Error('Speech page not isolated');
    const memory = new WebAssembly.Memory({initial:1, maximum:1, shared:true});
    const view = new Int32Array(memory.buffer);
    // WebKit's blob worker can report a different isolation flag from its
    // isolated parent. Test the actual shared write across the two contexts.
    const source = `self.onmessage = ({data}) => {
        Atomics.store(new Int32Array(data.buffer), 0, 1);
        self.postMessage(null);
    };`;
    const url = URL.createObjectURL(new Blob([source], {type:'text/javascript'}));
    let worker, timer;
    try {
        worker = new Worker(url, {type:'module'});
        await new Promise((resolve, reject) => {
            timer = setTimeout(() => reject(Error('Speech worker timeout')), 1500);
            worker.onerror = worker.onmessageerror = reject;
            worker.onmessage = resolve;
            worker.postMessage(memory);
        });
        if (Atomics.load(view, 0) !== 1) throw Error('Speech memory not shared');
        // ORT 1.24.2 checks the global even when Wasm exposes its constructor.
        if (typeof SharedArrayBuffer === 'undefined') globalThis.SharedArrayBuffer = memory.buffer.constructor;
    } finally {
        clearTimeout(timer);
        worker?.terminate();
        URL.revokeObjectURL(url);
    }
}

async function configure(threads) {
    const module = URL.createObjectURL(new Blob([await asset('ort-wasm-simd-threaded.mjs')], {type:'text/javascript'}));
    ort.env.wasm.numThreads = threads;
    ort.env.wasm.wasmPaths = {mjs:module, wasm:new URL('pack/ort-wasm-simd-threaded.wasm',location.href).href};
}

async function session(name) {
    const bin = name + '.bin';
    return ort.InferenceSession.create(await asset(name + '.onnx'), {
        executionProviders:['wasm'], enableMemPattern:false, enableCpuMemArena:false,
        externalData:[{path:bin, data:await asset(bin)}]
    });
}

// Expand only the requested window. Each duration gives the number of frames
// occupied by one token in the two channel-major feature matrices.
function expand(feature, indices) {
    const [, channels, tokens] = feature.dims;
    const data = new Float32Array(channels * indices.length);
    for (let c = 0; c < channels; ++c) {
        for (let i = 0; i < indices.length; ++i) {
            data[c * indices.length + i] = feature.data[c * tokens + indices[i]];
        }
    }
    return new ort.Tensor('float32', data, [1,channels,indices.length]);
}

async function* decode(decoder, {durations, prosody, text, style}) {
    const context = 10, hop = 600, fade = 240;
    const counts = Array.from(durations.data, Number);
    const frames = counts.reduce((a,b) => a+b,0);
    if (frames > 6000 || !counts.length || counts.some(n => n < 1)) throw Error('Invalid duration');
    const indices = new Uint16Array(frames);
    let offset = 0;
    counts.forEach((n,i) => { indices.fill(i, offset, offset+n); offset += n; });
    // Keep just the end of the previous window for the crossfade.
    let overlap, gain;
    for (let pos = 0; pos < frames;) {
        const end = Math.min(frames, pos + windowFrames);
        const left = Math.max(0, pos - context), right = Math.min(frames, end + context);
        const selection = indices.subarray(left,right);
        const {audio} = await decoder.run({style, prosody:expand(prosody,selection), text:expand(text,selection)});
        if (audio.data.length !== selection.length * hop) throw Error('Invalid window');
        const from = (pos-left)*hop - (pos ? fade : 0);
        const to = (end-left)*hop - (end < frames ? fade : 0);
        const pcm = audio.data.subarray(from,to);
        if (overlap) {
            for (let j = 0; j < overlap.length; ++j) {
                const t = j / (overlap.length-1);
                pcm[j] = overlap[j] * (1-t) + pcm[j] * t;
            }
        }
        if (end < frames) overlap = audio.data.slice(to,to+2*fade);
        if (!gain) {
            let peak = 0;
            for (const x of pcm) peak = Math.max(peak,Math.abs(x));
            if (!Number.isFinite(peak) || peak < 0.0001) throw Error('Invalid samples');
            gain = 28000/peak;
        }
        yield {pcm: encodePCM(pcm, gain), phraseEnd: end === frames};
        pos = end;
    }
}

function encodePCM(pcm, gain) {
    const samples = new Int16Array(pcm.length);
    for (let i = 0; i < pcm.length; ++i) samples[i] = Math.max(-32768,Math.min(32767,pcm[i]*gain));
    const bytes = new Uint8Array(samples.buffer);
    let chars = '';
    for (let i=0; i<bytes.length; i+=8192) chars += String.fromCharCode(...bytes.subarray(i,i+8192));
    return btoa(chars);
}

// Session setup contains no draft or clipboard data. One request at a time
// owns the sessions, including when a stopped read is immediately restarted.
let setup;
function warmSpeech(threads = 1) {
    if (!setup) setup = (async () => {
        if (![1,2,3].includes(threads)) throw Error('Invalid speech thread count');
        if (threads > 1) await checkSpeechThreads();
        const json = async name => JSON.parse(new TextDecoder().decode(await asset(name+'.json')));
        const phonemize = burmeseFrontend(await json('rules'));
        const voice = await json('voice');
        await configure(threads);
        const encoder = await session('encoder');
        if (ort.env.wasm.numThreads !== threads) throw Error('Speech thread downgrade');
        const decoder = await session('decoder');
        return {phonemize, voice, encoder, decoder};
    })();
    return setup;
}

async function* speech(input) {
    const {phonemize, voice:{centers, styles, vocab}, encoder, decoder} = await warmSpeech();
    for (const {symbols, sentenceEnd} of readingPhrases(input, phonemize)) {
        const ids = [...symbols.join(' ')].map(c => vocab[c]).filter(n => n != null);
        if (!ids.length) continue;
        if (ids.length > 508) throw Error('Oversized phrase');
        const index = centers.reduce((a,b,i) => Math.abs(b-ids.length)<Math.abs(centers[a]-ids.length) ? i : a, 0);
        const style = new ort.Tensor('float32', Float32Array.from(styles[index]), [1,styles[index].length]);
        const tokens = new ort.Tensor('int64',BigInt64Array.from([0,...ids,0],BigInt),[1,ids.length+2]);
        // Time only inference. Page setup, backpressure and user pauses should
        // not make the keyboard think a fast device needs a large reserve.
        let start = performance.now();
        const phrase = await encoder.run({style,tokens});
        for await (const {pcm, phraseEnd} of decode(decoder, {...phrase, style})) {
            yield {pcm, phraseEnd, sentenceEnd: phraseEnd && sentenceEnd, milliseconds: performance.now() - start};
            start = performance.now();
        }
    }
}

let stream, queue = Promise.resolve();
let windowFrames = 88;
function nextSpeech(text, wide = false) {
    const result = queue.then(async () => {
        // Change stride only between serialized requests. The overlap and
        // crossfade at the previous boundary are independent of this stride.
        windowFrames = wide ? 144 : 88;
        if (text != null) stream = speech(text);
        const active = stream;
        if (!active) return null;
        const part = await active.next();
        if (stream !== active) return null;
        if (part.done) stream = null;
        return part.value || null;
    });
    queue = result.then(() => {}, () => {});
    return result;
}
function stopSpeech() { stream = null; }
