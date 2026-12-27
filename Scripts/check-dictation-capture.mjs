// Exercise the keyboard's actual inline script without accessing a microphone or a network.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import { runInNewContext } from 'node:vm'

const source = readFileSync(new URL('../Dictation/WebAudioCapture.swift', import.meta.url), 'utf8')
const script = source.match(/<script>([\s\S]*?)<\/script>/)[1]
  .replace('\\(Int(sampleRate))', '16000').replace('\\(handlerName)', 'capture')

function page() {
  const requests = [], messages = [], timers = new Set()
  let now = 0
  const window = {
    addEventListener(event, fn) { this[event] = fn },
    webkit: { messageHandlers: { capture: { postMessage: m => messages.push(m) } } }
  }
  const mediaDevices = {
    getUserMedia(options) {
      return new Promise((resolve, reject) => requests.push({ options, resolve, reject }))
    }
  }
  runInNewContext(script, {
    window, btoa, navigator: { mediaDevices }, performance: { now: () => now },
    setInterval: fn => { timers.add(fn); return fn },
    clearInterval: fn => timers.delete(fn)
  })
  assert.equal(messages.shift().type, 'ready')
  return { window, requests, messages, expire() { now += 4000; timers.forEach(fn => fn()) } }
}

for (const action of ['stopCapture', 'pagehide', 'restart', 'expire']) {
  test(action + ' during startup prevents a second microphone request', async () => {
    const { window, requests, expire } = page()
    const first = window.startCapture(1)
    if (action === 'expire') expire()
    else if (action === 'restart') window.startCapture(2)
    else window[action]()
    requests[0].reject({ name: 'OverconstrainedError' })
    await new Promise(resolve => setImmediate(resolve))
    assert.equal(requests.length, action === 'restart' ? 2 : 1)
    await first
    window.stopCapture()
  })
}

test('an active request can retry and a late stream is released after stop', async () => {
  const { window, requests, messages } = page()
  const start = window.startCapture(1)
  requests[0].reject({ name: 'OverconstrainedError' })
  await new Promise(resolve => setImmediate(resolve))
  assert.equal(requests[1].options.audio, true)
  window.stopCapture()
  let stopped = 0
  requests[1].resolve({ getTracks: () => [{ stop: () => stopped++ }] })
  await start
  assert.equal(stopped, 1)
  assert.equal(messages.length, 0)
})

async function startAudio(rate) {
  const { window, requests, messages, expire } = page()
  const processor = { connect() {}, disconnect() {} }
  window.AudioContext = class {
    sampleRate = rate
    async resume() {}
    async close() {}
    createScriptProcessor() { return processor }
    createAnalyser() { return { disconnect() {} } }
    createMediaStreamSource() { return { connect() {}, disconnect() {} } }
  }
  let stopped = 0
  const tracks = [{ stop: () => stopped++ }]
  const start = window.startCapture(1)
  requests[0].resolve({ getAudioTracks: () => tracks, getTracks: () => tracks })
  await start
  assert.equal(messages.shift().type, 'started')
  return { window, messages, processor, expire, stops: () => stopped }
}

test('live capture sends 16 kHz PCM and releases the microphone on heartbeat loss', async () => {
  const { messages, processor, expire, stops } = await startAudio(48000)
  processor.onaudioprocess({ inputBuffer: { getChannelData: () => new Float32Array(480).fill(0.25) } })
  const audio = messages.shift()
  assert.equal(audio.type, 'audio')
  assert.equal(Buffer.from(audio.data, 'base64').length, 160 * 2)
  expire()
  assert.equal(messages.shift().type, 'interrupted')
  assert.equal(stops(), 1)
  assert.equal(processor.onaudioprocess, null)
})

for (const rate of [8000, 11025, 12000, 16000, 44100, 48000]) {
  test('one second at ' + rate + ' Hz stays one second across capture buffers', async () => {
    const { window, messages, processor } = await startAudio(rate)
    for (let i = 0; i < rate; i += 2048) {
      const chunk = new Float32Array(Math.min(2048, rate - i)).fill(0.25)
      processor.onaudioprocess({ inputBuffer: { getChannelData: () => chunk } })
    }
    window.stopCapture()
    const pcm = Buffer.concat(messages.map(m => Buffer.from(m.data, 'base64')))
    assert.ok(Math.abs(pcm.length / 2 - 16000) <= 1, 'received ' + pcm.length / 2 + ' samples')
    for (let i = 0; i < pcm.length; i += 2) assert.equal(pcm.readInt16LE(i), 8191)
  })
}

test('narrowband interpolation connects adjacent audio buffers', async () => {
  const { window, messages, processor } = await startAudio(8000)
  for (const sample of [-0.5, 0.5]) {
    processor.onaudioprocess({ inputBuffer: { getChannelData: () => Float32Array.of(sample) } })
  }
  window.stopCapture()
  const second = Buffer.from(messages[1].data, 'base64')
  assert.equal(second.readInt16LE(0), 0)
  assert.ok(second.readInt16LE(2) > 0)
})
