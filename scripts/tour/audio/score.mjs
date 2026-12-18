#!/usr/bin/env node
// "Lift", an original score for the Airframe tour. Node 18.3+, no samples or packages.
// Run with --help for the cue format. Pass the exact cut length, including the end card.
// The last two bars (~5s) carry the closing chord. Leave room for it in the narration.
// Music renders near -25 LUFS. Lower it by about 5 dB under a -16 LUFS voice as a starting point.
import { closeSync, mkdirSync, openSync, readFileSync, writeSync } from 'node:fs'
import { dirname } from 'node:path'
import { parseArgs } from 'node:util'

const { values } = parseArgs({ options: {
  duration: { type: 'string' }, output: { type: 'string' }, seed: { type: 'string', default: '88' },
  cues: { type: 'string' }, help: { type: 'boolean', short: 'h' },
} })
const duration = Number(values.duration)
const seed = Number(values.seed)
if (values.help || !values.output || !(duration >= 5 && duration <= 1800) || !Number.isSafeInteger(seed)) {
  console.error(`node scripts/tour/audio/score.mjs --duration SECONDS --output FILE.wav [--seed 88] [--cues FILE.json]
  5–1800 seconds, 48 kHz stereo 24-bit PCM. Cues land at their 'time' in seconds.
  Example: [{"time": 8, "type": "chapter"}, {"time": 12.4, "type": "tap", "gain": 0.9, "pan": -0.3}]
  Types: chapter, swoosh, tap. Linear gain 0–3. Pan -1 (left) to 1 (right).`)
  process.exit(values.help ? 0 : 1)
}

const cues = values.cues ? JSON.parse(readFileSync(values.cues, 'utf8')) : []
if (!Array.isArray(cues)) throw new Error('Expected a JSON array of audio cues')
for (const cue of cues) {
  const { time, type, gain = 1, pan = 0 } = cue ?? {}
  if (!['tap', 'swoosh', 'chapter'].includes(type) || !Number.isFinite(time) || time < 0 || time > duration
    || !Number.isFinite(gain) || gain < 0 || gain > 3 || !Number.isFinite(pan) || Math.abs(pan) > 1) {
    throw new Error('Invalid audio cue ' + JSON.stringify(cue))
  }
}

const rate = 48000
const frames = Math.round(duration * rate)
const L = new Float32Array(frames)
const R = new Float32Array(frames)
const room = new Float32Array(frames)
const tau = 2 * Math.PI
const { sin, cos, exp } = Math
const bars = Math.round(duration / 2.5) // Fit whole bars, about 96 BPM, including a two-bar cadence.
const bar = duration / bars
const beat = bar / 4
const ramp = x => Math.sin(0.25 * tau * Math.min(1, Math.max(0, x))) ** 2
let state = seed >>> 0
function random() {
  state = (Math.imul(state, 1664525) + 1013904223) >>> 0
  return state / 4294967296
}
const jitter = amount => amount * (2 * random() - 1)

// Each voice has its own distance from the listener, with equal-power stereo placement.
function play(at, length, velocity, pan, send, source) {
  if (velocity <= 0) return
  const start = Math.round(at * rate)
  const end = Math.min(frames, start + Math.round(length * rate))
  const angle = (1 + pan) * tau / 8
  const left = cos(angle), right = sin(angle)
  for (let i = Math.max(0, start); i < end; i++) {
    const sample = velocity * source((i - start) / rate)
    L[i] += left * sample
    R[i] += right * sample
    room[i] += send * sample
  }
}

function keys(at, hz, hold, velocity, pan) {
  const f = tau * hz * (1 + jitter(0.0007))
  const detune = 1 + jitter(0.0025)
  const length = hold + 0.42
  let hammer = 0
  play(at, length, velocity, pan, 0.35, t => {
    const a = t * f
    const body = 0.76 * sin(a) + 0.24 * sin(a * detune) + 0.23 * sin(2.001 * a) * exp(-2.2 * t)
    const tine = 0.12 * sin(3.005 * a) + 0.048 * sin(4.025 * a) + 0.02 * sin(6.08 * a)
    if (t < 0.09) hammer += 0.26 * (jitter(1) - hammer)
    return ramp(t / 0.009) * ramp((length - t) / 0.42) *
      (body * exp(-1.85 * t) + tine * exp(-8 * t) + 0.115 * hammer * exp(-65 * t))
  })
}

function cloud(at, hz, length, velocity, pan) {
  const f = tau * hz * (1 + jitter(0.0028))
  const phase = random() * tau
  play(at, length, velocity, pan, 0.43, t => {
    const a = f * t + phase + 0.17 * sin(2.5 * t + phase)
    return ramp(t / 0.83) * ramp((length - t) / 0.98) *
      (0.66 * sin(a) + 0.34 * sin(a * 1.004) + 0.16 * sin(2 * a) + 0.05 * sin(3 * a))
  })
}

// Short, palm-muted string. Its higher harmonics decay before the fundamental.
function pluck(at, hz, hold, velocity, pan) {
  const f = tau * hz * (1 + jitter(0.0014))
  const length = hold + 0.21
  play(at, length, velocity, pan, 0.46, t => {
    const a = f * t + 0.19 * (1 - exp(-27 * t))
    const body = sin(a) + 0.37 * sin(2 * a) + 0.13 * sin(3.001 * a)
    const pick = 0.16 * sin(4.003 * a) + 0.11 * sin(6.014 * a)
    return ramp(t / 0.006) * ramp((length - t) / 0.21) * (body * exp(-4.3 * t) + pick * exp(-18 * t))
  })
}

function bass(at, hz, length, velocity) {
  play(at, length, velocity, 0, 0.03, t => {
    const a = tau * hz * t + 0.065 * (1 - exp(-90 * t))
    return ramp(t / 0.026) * ramp((length - t) / 0.19) * exp(-0.88 * t) *
      (sin(a) + 0.43 * sin(2 * a) + 0.17 * sin(3 * a) * exp(-1.4 * t))
  })
}

function pulse(at, velocity) {
  play(at, 0.4, velocity, 0, 0.035, t => {
    const a = tau * (49 * t + 2.5 * (1 - exp(-32 * t)))
    return ramp(t / 0.004) * ramp((0.4 - t) / 0.1) * exp(-14 * t) * (sin(a) + 0.23 * sin(2 * a))
  })
}

function wood(at, velocity, pan, hz) {
  let tick = 0
  play(at, 0.15, velocity, pan, 0.21, t => {
    tick += 0.4 * (jitter(1) - tick)
    const a = tau * hz * t
    return ramp(t / 0.0017) * ramp((0.15 - t) / 0.04) *
      ((sin(a) + 0.52 * sin(1.59 * a)) * exp(-45 * t) + 1.6 * tick * exp(-85 * t))
  })
}

// Subtract two low-pass filters to give the noise a soft, band-limited texture.
function air(at, length, velocity, pan, swell = false) {
  let fast = 0, slow = 0, filtered = 0
  play(at, length, velocity, pan, 0.25, t => {
    const x = t / length
    const open = swell ? ramp(x / 0.62) * ramp((1 - x) / 0.38) : exp(-5 * x)
    const cut = swell ? 0.09 + 0.22 * open : 0.57
    const noise = jitter(1)
    fast += cut * (noise - fast)
    slow += (swell ? 0.033 : 0.25) * (noise - slow)
    filtered += cut * (fast - slow - filtered)
    return filtered * open * ramp(t / 0.006) * ramp((length - t) / 0.015)
  })
}

const pitch = note => {
  const semitone = { C: 0, D: 2, E: 4, F: 5, G: 7, A: 9, B: 11 }[note[0]] + Number(note.includes('#'))
  return 440 * 2 ** (Number(note.at(-1)) - 4 + (semitone - 9) / 12)
}
// D major. The bass moves beneath shared upper notes, with more space on the turnaround.
const chords = {
  D: 'D2 A3 D4 E4 F#4', Df: 'F#2 A3 C#4 D4 F#4', G: 'G1 G3 B3 D4 F#4',
  G6: 'G1 A3 B3 D4 E4', Bm: 'B1 F#3 A3 D4 F#4', Ba: 'A1 F#3 B3 D4 F#4',
  Em: 'E2 G3 B3 D4 E4', Fsm: 'F#2 F#3 A3 C#4 E4', A: 'A1 E3 A3 C#4 E4',
  As: 'A1 E3 A3 D4 E4', C: 'C2 G3 B3 D4 E4', Ga: 'A1 G3 B3 D4 E4',
}
const phrases = [
  'D Df G G6 Bm Ba G6 As',
  'D D Em G Fsm Bm Em A',
  'Bm Ba G Df Em G As A',
  'G G6 Fsm Bm Em Df G Ga',
  'Em G D Df C G Em As',
  'Bm G D D Fsm Bm G6 As',
  'D G6 Df G Bm Em Ga A',
  'Em Em Bm Ba G6 G Df D',
  'G Df Em D C G6 As Ga',
  'D Df Bm G6 Df Em G A',
]
// Twelve minutes of eight-bar phrases, in three movements. Shorter cuts sample the form
// proportionally. Each part selects its changes, accompaniment and optional melody.
const form = [
  [0, 'flow', 'lift'], [1, 'flow', 'reply'], [2, 'skip'], [3, 'skip', 'fall'],
  [6, 'roll', 'rise'], [5, 'roll'], [1, 'flow', 'turn'], [0, 'flow', 'lift'],
  [7, 'sparse', 'reply'], [4, 'sparse'], [8, 'skip', 'fall'], [6, 'roll', 'turn'],

  [5, 'pulse', 'rise'], [2, 'pulse'], [3, 'flow', 'reply'], [9, 'skip', 'lift'],
  [7, 'sparse', 'fall'], [4, 'sparse'], [8, 'sparse', 'reply'], [7, 'sparse', 'turn'],
  [2, 'pulse'], [6, 'pulse', 'rise'], [9, 'roll', 'turn'], [3, 'roll', 'reply'],

  [0, 'flow', 'lift'], [5, 'skip'], [6, 'roll', 'fall'], [1, 'roll', 'rise'],
  [4, 'sparse'], [8, 'sparse', 'turn'], [2, 'pulse', 'reply'], [3, 'skip'],
  [9, 'roll', 'lift'], [6, 'flow', 'rise'], [0, 'flow', 'turn'], [1, 'sparse', 'reply'],
]
const sections = Math.max(1, Math.ceil((bars - 4) / 8))
function partAt(b) {
  const section = Math.min(sections - 1, Math.floor(b / 8))
  const index = Math.floor(section * Math.max(1, form.length / sections))
  return form[index % form.length]
}
const harmony = Array.from({ length: bars }, (_, b) => {
  const closing = ['Em', 'As', 'D', 'D']
  const [changes] = partAt(b)
  const key = b >= bars - 4 ? closing[4 - (bars - b)] : phrases[changes].split(' ')[b % 8]
  return chords[key].split(' ').map(pitch)
})

const melodies = {
  lift: [[0, 'A4'], [1.5, 'E5'], [2.5, 'D5'], [4.5, 'A4'], [6, 'F#4']],
  reply: [[0, 'E4'], [1.5, 'B4'], [2.5, 'A4'], [4, 'F#4'], [5.5, 'E4']],
  rise: [[1.5, 'F#4'], [2, 'A4'], [3.5, 'B4'], [5, 'D5'], [7, 'A4']],
  fall: [[0.5, 'D5'], [2, 'B4'], [3, 'A4'], [6, 'E4']],
  turn: [[1, 'A4'], [2.5, 'F#4'], [3.5, 'E4'], [5, 'A4'], [6.5, 'B4']],
}
function motif(b, velocity, line) {
  for (const [i, [offset, note]] of melodies[line].entries()) {
    const lead = line === 'turn' || line === 'rise' ? pluck : keys
    lead(b * bar + offset * beat + 0.08 + jitter(0.01), pitch(note), beat * 1.45,
      velocity * [1, 0.78, 0.86, 0.72, 0.57][i], 0.09 + jitter(0.19))
  }
}

// Seven eighth-note slots after the downbeat. The dash is a rest.
const patterns = {
  flow: ['213-231', '302-320'], skip: ['-21--30', '3-12--0'], roll: ['123-201', '321-013'],
  sparse: ['--3--1-', '----2--'], pulse: ['-1-3-1-', '-2-3-0-'],
}
for (let b = 0; b < bars - 2; b++) {
  const t = b * bar
  const [low, ...tones] = harmony[b]
  const [, style, line] = partAt(b)
  const progress = b / bars
  const bridge = Math.exp(-(((progress - 0.55) / 0.093) ** 2))
  const strength = { sparse: 0.34, pulse: 0.85, flow: 1, roll: 1, skip: 0.82 }[style]
  const drive = strength * ramp(b / Math.min(7, bars / 3)) * (1 - 0.96 * bridge) * ramp((bars - b - 2) / 4)
  const warmth = 1.05 - 0.34 * drive
  const downbeat = b % 4 === 0
  for (const i of [0, 1, 3]) {
    cloud(t - 0.28 + jitter(0.1), tones[i], bar + 0.95, 0.047 * warmth, [-0.46, 0.32, 0, 0.55][i])
    const delay = style === 'sparse' ? i * beat * 0.5 : 0.024 * i
    keys(t + delay + jitter(0.009), tones[i], 1.45,
      (downbeat ? 0.098 : 0.078) * (1 + jitter(0.09)), -0.27 + 0.16 * i)
  }
  bass(t, low, bar - 0.03, 0.135 + 0.041 * drive)
  bass(t + beat * (style === 'skip' ? 1.5 : 2.5), low * (b % 4 === 3 ? 1 : 2), 1.15 * beat, 0.073 * drive)
  if (line && b % 8 === 0 && b <= bars - 5) motif(b, b === 0 ? 0.157 : 0.104, line)
  if (style === 'roll' && b % 4 === 2) {
    cloud(t + 0.12, tones[0] * 2, bar * 1.43, 0.033, -0.43)
    cloud(t + 0.47, tones[1] * 2, bar * 1.33, 0.024, 0.42)
  }

  const pattern = patterns[style][b % 2]
  for (let i = 1; i < 8; i++) {
    const step = t + i * beat / 2 + (i % 2 ? 0.018 : 0) + jitter(0.009)
    const tone = pattern[i - 1]
    if (tone !== '-' && !(i === 7 && b % 4 === 3)) {
      const instrument = style === 'pulse' || style === 'roll' ? pluck : keys
      instrument(step, tones[tone], beat * 0.48, (0.044 + jitter(0.006)) * drive,
        (i % 2 ? 0.44 : -0.44) + jitter(0.14))
    }
    if (i % 2 || (i === 6 && b % 2)) {
      air(step, i === 5 ? 0.185 : 0.105, (i === 5 ? 0.14 : 0.105) * drive, jitter(0.37))
    }
  }
  pulse(t, 0.173 * drive)
  pulse(t + beat * (b % 2 && style !== 'pulse' ? 2.5 : 2), 0.131 * drive)
  if (style !== 'sparse') wood(t + beat + 0.014, 0.041 * drive, -0.17, 293)
  wood(t + beat * 3 + 0.019, 0.055 * drive, 0.19, 369)
}

// Let the last note ring over the title and end cleanly, even with no supplied cue sheet.
const landing = (bars - 2) * bar
const [root, ...voicing] = harmony.at(-1)
bass(landing, root, bar * 1.4, 0.204)
for (const [i, hz] of voicing.entries()) {
  cloud(landing - 0.22, hz, bar * 1.82, 0.052, (i - 1.5) * 0.36)
  keys(landing + i * 0.046, hz, bar, 0.101, (i - 1.5) * 0.14)
}
for (const [offset, note, volume] of [[0, 'A4', 0.155], [1.5, 'E5', 0.11], [2.5, 'D5', 0.117]]) {
  keys(landing + 0.084 + offset * beat, pitch(note), bar, volume, 0.13)
}

// Use a separate noise stream so that editing a cue cannot change the arrangement.
state = (seed ^ 0xab687e2d) >>> 0
for (const { time, type, pan = 0, gain = 1 } of cues) {
  if (type === 'tap') {
    wood(time, 0.133 * gain, pan, 460 + jitter(35))
    continue
  }
  const length = type === 'chapter' ? 1.04 : 0.42
  for (const side of [-1, 1]) {
    air(time - 0.62 * length + side * 0.024, length, gain * 0.157, 0.53 * side + 0.47 * pan, true)
  }
  if (type === 'chapter' && time > 0) {
    const [, fifth, , , top] = harmony[Math.min(bars - 1, Math.floor(time / bar))]
    keys(time, fifth * 2, 1.18, 0.093 * gain, pan)
    keys(time + 0.105, top, 1.4, 0.086 * gain, pan)
    pulse(time, 0.134 * gain)
  }
}

// A damped, four-delay, orthogonal feedback network glues the keys and soft percussion.
const delays = [1483, 1867, 2131, 2593].map(size => new Float32Array(size))
const taps = [0, 0, 0, 0]
let energy = 0, peak = 0
for (let i = 0; i < frames; i++) {
  for (let k = 0; k < 4; k++) {
    const line = delays[k]
    taps[k] += 0.39 * (line[i % line.length] - taps[k])
  }
  const [a, b, c, d] = taps
  const sum = (a + b + c + d) / 2
  for (let k = 0; k < 4; k++) {
    const line = delays[k]
    line[i % line.length] = room[i] * (k === 3 ? -1 : 1) + 0.806 * (sum - taps[k])
  }
  const fade = ramp(i / (0.046 * rate)) * ramp((frames - 1 - i) / (0.97 * rate))
  const left = L[i] = Math.tanh((L[i] + (a - c) * 0.31) * 1.65) * fade
  const right = R[i] = Math.tanh((R[i] + (b - d) * 0.31) * 1.65) * fade
  peak = Math.max(peak, Math.abs(left), Math.abs(right))
  energy += left * left + right * right
}
const rms = Math.sqrt(energy / (2 * frames))
const gain = Math.min(0.63 / peak, 0.046 / rms)
if (!(rms > 0 && Number.isFinite(rms))) throw new Error('Invalid render level')

// Interleaved 24-bit PCM, streamed in blocks to avoid an extra full-size output copy.
const header = Buffer.alloc(44)
header.write('RIFF')
header.writeUInt32LE(36 + frames * 6, 4)
header.write('WAVEfmt ', 8)
header.writeUInt32LE(16, 16)
header.writeUInt16LE(1, 20)
header.writeUInt16LE(2, 22)
header.writeUInt32LE(rate, 24)
header.writeUInt32LE(rate * 6, 28)
header.writeUInt16LE(6, 32)
header.writeUInt16LE(24, 34)
header.write('data', 36)
header.writeUInt32LE(frames * 6, 40)
mkdirSync(dirname(values.output), { recursive: true })
const file = openSync(values.output, 'w')
try {
  writeSync(file, header)
  const block = Buffer.allocUnsafe(8192 * 6)
  for (let first = 0; first < frames; first += 8192) {
    const count = Math.min(8192, frames - first)
    for (let j = 0; j < count; j++) {
      block.writeIntLE(Math.round(L[first + j] * gain * 8388607), j * 6, 3)
      block.writeIntLE(Math.round(R[first + j] * gain * 8388607), j * 6 + 3, 3)
    }
    writeSync(file, block, 0, count * 6)
  }
} finally {
  closeSync(file)
}
const db = x => (20 * Math.log10(x * gain)).toFixed(1)
console.log(`${values.output}: ${duration}s, ${bars} bars @ ${(60 / beat).toFixed(2)} BPM, ${cues.length} cues, ${db(rms)} dBFS RMS, ${db(peak)} dBFS peak`)
