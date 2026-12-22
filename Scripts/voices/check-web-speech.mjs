// Headless integration check. Intercept every request, including the document.
// Only use a locally verified, unpacked voice and the synthetic paragraph.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {join} from 'node:path';
import {chromium} from 'playwright-core';

const root = 'android/app/src/main/assets/nara';
const voice = process.argv[2];
const wide = process.argv.includes('--wide');
const paragraph = readFileSync('Scripts/voices/Paragraph.txt', 'utf8');
const browser = await chromium.launch({executablePath:process.env.CHROMIUM || '/usr/bin/chromium'});
async function open(mode) {
    const page = await browser.newPage();
    const requests = [];
    await page.route('**/*', route => {
        const url = new URL(route.request().url());
        assert.equal(url.origin, 'https://speech.test');
        const path = url.pathname;
        requests.push(path);
        const model = /^\/pack\/(voice\.json|(encoder|decoder)\.(bin|onnx))$/.exec(path);
        const headers = mode === 'plain' ? {} : {
            'Cross-Origin-Opener-Policy':'same-origin', 'Cross-Origin-Embedder-Policy':'require-corp'
        };
        return route.fulfill({headers, path:model ? join(voice, model[1]) : join(root, path)});
    });
    await page.goto('https://speech.test/index.html');
    return {page, requests};
}

try {
    for (const mode of ['plain','blocked','copy','hung','downgrade']) {
        const {page, requests} = await open(mode);
        const rejected = await page.evaluate(async mode => {
            if (mode === 'blocked') window.Worker = undefined;
            if (mode === 'copy') window.Worker = class extends Worker {
                postMessage() { super.postMessage({buffer:new ArrayBuffer(4)}); }
            };
            if (mode === 'hung') window.Worker = class extends Worker { postMessage() {} };
            if (mode === 'downgrade') window.session = async () => { ort.env.wasm.numThreads = 1; };
            try { await warmSpeech(2); return false; } catch { return true; }
        }, mode);
        assert(rejected, mode);
        for (const worker of page.workers()) await worker.waitForEvent('close', {timeout:3000});
        assert(!requests.includes('/pack/encoder.bin'));
        await page.close();
    }
    let samples;
    for (const count of [1,2,3]) {
        const {page} = await open(count === 1 ? 'plain' : 'isolated');
        const result = await page.evaluate(async ({count, paragraph, wide}) => {
            if (count === 2 && !delete window.SharedArrayBuffer) throw Error('Cannot hide constructor');
            const start = performance.now();
            if (count === 1) await warmSpeech();
            else await warmSpeech(count);
            const setup = performance.now() - start;
            let input = paragraph, first, samples = 0, ms = 0, windows = 0;
            for (;;) {
                const packet = await nextSpeech(input, wide && windows > 1);
                if (!packet) break;
                first ??= performance.now() - start;
                input = null;
                samples += atob(packet.pcm).length / 2;
                ms += packet.milliseconds;
                windows++;
            }
            return {threads:ort.env.wasm.numThreads, setup, first, samples, windows, cost:ms * 24 / samples};
        }, {count, paragraph, wide});
        console.log(result, 'live workers', page.workers().length);
        assert.equal(result.threads, count);
        assert.equal(page.workers().length, count - 1);
        assert(result.windows > 2 && result.cost > 0);
        samples ??= result.samples;
        assert.equal(result.samples, samples);
        await page.close();
    }
} finally {
    await browser.close();
}
