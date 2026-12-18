// tools/voice-local-server/serve.mjs
//
// Purpose
//   Speaks Freefall's `say` lines on this Mac in a voice an agent chose, with a speech model on this computer, and
//   answers OpenAI-compatible text-to-speech on 127.0.0.1 for any client that wants the sound itself:
//
//     node serve.mjs --speech <folder holding speak.mjs> --rows "<command printing the voice rows as JSON>" [--port 8179]
//       [--warm <engine ids kept loaded, default kokoro>] [--mute]
//
//   GET  /v1/audio/voices   -> { voices: [{ id, name, engine, paid, default }] }   the voices offered to agents whose
//                                                                         engine runs here, read from the rows, default first;
//                                                                         paid is false: every engine here is local
//   POST /v1/audio/speech   { input, voice? }                          -> audio/wav (the OpenAI request shape; `model`
//                                                                         and `response_format` other than wav are refused)
//   POST /v1/audio/say      { input, voice? }                          plays the line on this Mac's speakers after every
//                                                                         line asked before it -> { voice, seconds }
//   POST /v1/audio/stop                                                stops the line playing and drops the queued ones
//
// Non-negotiable invariants
//   1. Voices are rows, never a list here: `--rows` prints a JSON array of { id, label, engine, speaker?, reference?,
//      reference_text?, lang_code?, speed?, agents }, and only rows whose `agents` is "default" or "offered" are spoken
//      or listed; exactly one row is "default" and speaks when a request names no voice. Adding a voice is adding a row;
//      the rows are read at start and again in the background when older than ROWS_FRESH_MS, so a changed row speaks
//      within seconds and no request waits on the store.
//   2. The speaking itself is the speech tool's own code (`speak.mjs` of tool:generate-speech: sayHere, warmSpeaker and
//      its speak.json engines and loudness); this file only chooses the row and plays the sound.
//   3. Nothing leaves this computer: it listens on 127.0.0.1 only, the model runs here, and each sound is written to
//      this server's own folder (SOUNDS) and removed once it is played or sent.
//   4. One speech program stays warm while lines come and is closed after IDLE_MS without a line, so a large model
//      (Ming Tiny holds ~18 GB and the one-model lock, speak-with-mlx.py invariant 5) never sits loaded while idle.
//      An engine named by --warm (default kokoro: 82M, 0.63-1.6 s a sentence once loaded and 16-20 s the first time,
//      speak.json) stays loaded, and the default voice is loaded at start, so a line never waits on a load.
//   6. A line is said sentence by sentence: the first sentence plays as soon as it is made and the next is made
//      while it plays, so speaking starts after one sentence's making, not the whole line's (Jibran, Dec 16 2026
//      9:01 PM CST: a 21.2 s line took 30.26 s before any sound).
//   5. A voice that cannot be made is an error naming why; it is never swapped for another voice.
//   7. Speed (V51, owner request of Dec 17 2026): any positive speed, no ceiling or floor. The one rule is data
//      (speedAt below): a seat's own row, its groups' rows, then everyone's row, then its voice row, then 1. A line is
//      stretched with the pitch kept (ffmpeg atempo), never resampled, so 0.5x and 2.75x sound like the same voice.
import { execFile, spawn } from 'node:child_process';
import { mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const argument = (name, fallback = '') => { const at = process.argv.indexOf(name); return at > 0 ? process.argv[at + 1] : fallback; };
// --place: a tool place record ({ place: { at } }) naming the installed tools tree that holds tools/generate-speech;
// when the record names another tree, this server ends once idle so its keeper starts it on the new one.
const placeFile = argument('--place');
const placeAt = () => JSON.parse(readFileSync(placeFile, 'utf8')).place.at;
const startedAt = placeFile ? placeAt() : null;
const speechFolder = argument('--speech') || (startedAt && path.join(startedAt, 'tools', 'generate-speech', 'read-data'));
const rowsCommand = argument('--rows');
// --files-range-source: tools/read-files-as-byte-ranges/do-work/files_range_source.py. A voice row whose reference is a
// Files identity (1f:...) has its reference read from Files by byte range, identity-checked, into one temporary file for
// the one line being said, and that file is removed when the line is made. Nothing else is kept.
const filesRangeSource = argument('--files-range-source');
const port = Number(argument('--port', '8179'));
if (!speechFolder || !rowsCommand) {
  console.error('usage: node serve.mjs (--speech <folder holding speak.mjs> | --place <tool place record>) --rows "<command printing voice rows as JSON>" [--port 8179]');
  process.exit(2);
}
const { engineFor, sayHere, speakSettings, warmSpeaker } = await import(pathToFileURL(path.join(speechFolder, 'speak.mjs')).href);

const ROWS_FRESH_MS = 5_000;
const IDLE_MS = 120_000;
// --mute: every line is made and timed as if played, and nothing comes out of the speakers (tests and proofs).
const MUTE = process.argv.includes('--mute');
const WARM = new Set(argument('--warm', 'kokoro').split(',').map(id => id.trim()).filter(Boolean));
const SOUNDS = path.join(os.homedir(), 'Library', 'Caches', 'freefall-voice-local');
mkdirSync(SOUNDS, { recursive: true, mode: 0o700 });

// Speed rows (V51). The file names and the command words are data in src/freefall/hearing.json (speech_speed);
// rows_file holds { rows: { "<path>": { speed?, group? } } } written by src/freefall/audio/speech_speed.py.
const SPEECH = JSON.parse(readFileSync(new URL('../../src/freefall/hearing.json', import.meta.url), 'utf8')).speech_speed;
const homeFile = file => file.replace(/^~(?=$|\/)/, os.homedir());
const readJson = (file, fallback) => { try { return JSON.parse(readFileSync(homeFile(file), 'utf8')); } catch { return fallback; } };
const seatPath = name => `speech.seat.${name}`;
// The one writer of the speed rows (menu bar, spoken commands and the GET reads all use these routes).
const readSpeedRows = () => readJson(SPEECH.rows_file, {}).rows ?? {};
function writeRows(rows) {
  const file = homeFile(SPEECH.rows_file);
  mkdirSync(path.dirname(file), { recursive: true });
  writeFileSync(`${file}.tmp`, `${JSON.stringify({ rows }, null, 2)}\n`);
  renameSync(`${file}.tmp`, file);
}
const seatOf = voiceId => Object.values(readJson(SPEECH.seats_file, {})).find(seat => seat?.voice === voiceId) ?? null;
// The speed of a voice's own row (the lowest level of speedAt); null when the row is not offered.
const voiceSpeedOf = async voiceId => (voiceId ? Number((await currentRows()).find(row => row.id === voiceId)?.speed) || null : null);
const voiceOfSeat = name => Object.values(readJson(SPEECH.seats_file, {})).find(seat => seat?.name === name)?.voice ?? null;
// A group path and every group it sits in, nearest first: speech.group.a.b gives speech.group.a.b, then speech.group.a.
const groupPaths = group => {
  const parts = String(group).split('.');
  const out = [];
  for (let n = parts.length; n >= 3; n -= 1) out.push(parts.slice(0, n).join('.'));
  return out;
};
// The one speed rule: the nearest explicit row wins. A seat looks at its own row, then its groups (nearest first); a
// group looks at itself and the groups above it; then everyone (`speech`), then the voice's own row speed, then 1.
export function speedAt(p, voiceSpeed = null) {
  const rows = readJson(SPEECH.rows_file, {}).rows ?? {};
  const explicit = key => { const s = Number(rows[key]?.speed); return rows[key] && Number.isFinite(s) && s > 0 ? s : null; };
  const chain = p.startsWith('speech.seat.') ? [p, ...groupPaths(rows[p]?.group ?? '')]
    : p.startsWith('speech.group.') ? groupPaths(p) : [p];
  for (const key of [...chain, 'speech']) {
    const s = explicit(key);
    if (s !== null) return s;
  }
  return voiceSpeed ?? 1;
}
// The made length at a native speed, as a ratio of its length at speed 1 (speech_speed.native.duration_ratio, measured;
// linear between the measured points).
export function durationRatioAt(native) {
  const points = SPEECH.native?.duration_ratio ?? [];
  if (native === null || points.length === 0) return 1;
  for (let i = 1; i < points.length; i += 1) {
    const [x0, y0] = points[i - 1], [x1, y1] = points[i];
    if (native <= x1) return y0 + (y1 - y0) * (native - x0) / (x1 - x0);
  }
  return points[points.length - 1][1];
}
// The model's own speed (Kokoro's speed argument) for a speed inside its natural range; outside it, the range's edge, and the
// pitch-kept stretch takes the rest. null when the model's own speed is not used (speed 1, or no native range).
export function nativeFor(speed) {
  const range = SPEECH.native;
  if (!range || speed === 1 || settings.native_speed?.supported !== true) return null; // the speech program must read it
  const value = Math.min(range.max, Math.max(range.min, speed));
  return value === 1 ? null : value;
}
// ffmpeg atempo takes any stage from 0.5 to 100; each stage here is 0.5 to 2, the range that keeps speech clean, and
// stages are chained until the whole factor is reached, so any positive speed is one call.
export function tempoStages(factor) {
  const stages = [];
  let f = factor;
  while (f > 2) { stages.push(2); f /= 2; }
  while (f < 0.5) { stages.push(0.5); f /= 0.5; }
  stages.push(f);
  return stages;
}
function stretch(file, speed) {
  const out = file.replace(/\.wav$/, `-at-${speed}.wav`);
  const filter = tempoStages(speed).map(stage => `atempo=${stage}`).join(',');
  return new Promise((resolve, reject) => execFile('ffmpeg', ['-v', 'error', '-y', '-i', file, '-filter:a', filter, out], { timeout: 120_000 }, (error, _stdout, stderr) => {
    if (error) return reject(new Error(`the speed change failed: ${String(stderr).trim().split('\n').pop() || error.message}`));
    resolve(out);
  }));
}

const settings = speakSettings();
const OFFERED = new Set(['default', 'offered']);

// The sex of a voice: the row's own sex when it has one, else the Kokoro speaker code's second letter
// (af_ and bf_ are women, am_ and bm_ are men); null for a voice without one (Ming, a clone).
function sexOf(row) {
  if (row.sex === 'female' || row.sex === 'male') return row.sex;
  const code = /^[a-z]([fm])_/.exec(String(row.speaker || ''));
  return code ? (code[1] === 'f' ? 'female' : 'male') : null;
}
let rows = { at: 0, list: [] };
function readRows() {
  return new Promise((resolve, reject) => execFile('/bin/sh', ['-c', rowsCommand], { maxBuffer: 4 << 20, timeout: 30_000 }, (error, stdout, stderr) => {
    if (error) return reject(new Error(`the voice rows could not be read: ${String(stderr).trim().split('\n').pop() || error.message}`));
    try {
      // Only rows offered to agents whose engine runs here; the default first.
      const list = JSON.parse(String(stdout).trim() || '[]')
        .filter(row => OFFERED.has(row?.agents) && engineFor(row, settings))
        .sort((a, b) => (b.agents === 'default') - (a.agents === 'default'));
      rows = { at: Date.now(), list };
      resolve(list);
    } catch (parse) { reject(new Error(`the voice rows are not a JSON array: ${parse.message}`)); }
  }));
}
// Rows are read once at start and again in the background when older than ROWS_FRESH_MS, so no request waits on the
// store (a read takes about 1.5 s on this Mac, Dec 16 2026 7:46 PM CST) and a changed row speaks within seconds.
let reading = null;
function currentRows() {
  if (Date.now() - rows.at >= ROWS_FRESH_MS) {
    // A failed background read keeps the rows last read; with none read yet the caller gets the error.
    reading ??= readRows().catch(error => { if (!rows.at) throw error; console.log(error.message); return rows.list; })
      .finally(() => { reading = null; });
  }
  return rows.at ? Promise.resolve(rows.list) : reading;
}

async function pickVoice(asked) {
  const list = await currentRows();
  const defaults = list.filter(row => row.agents === 'default');
  if (defaults.length !== 1) throw Object.assign(new Error(`exactly one voice row must have agents "default"; ${defaults.length} do`), { status: 500 });
  const row = asked ? list.find(item => item.id === asked) : defaults[0];
  if (!row) throw Object.assign(new Error(`no voice ${asked}; offered: ${list.map(item => item.id).join(', ')}`), { status: 400 });
  return { row, list };
}

let warm = null;
let idle = null;
let keepWarm = false; // the last line's engine is one --warm names
function speaker() {
  clearTimeout(idle);
  if (!keepWarm) idle = setTimeout(() => { warm?.close(); warm = null; }, IDLE_MS);
  warm ??= warmSpeaker({ settings });
  return warm;
}

// One sentence at a time (invariant 6); a piece under MIN_PIECE characters joins the next one.
const MIN_PIECE = 24;
export function sentences(text) {
  const pieces = text.split(/(?<=[.!?…])\s+/).filter(Boolean);
  const out = [];
  for (const piece of pieces) {
    if (out.length && out[out.length - 1].length < MIN_PIECE) out[out.length - 1] += ` ${piece}`;
    else out.push(piece);
  }
  return out.length ? out : [text];
}

let made = 0;
// The reference of a voice row whose reference is a Files identity: its verified bytes in one temporary file.
function referenceFromFiles(identity) {
  if (!filesRangeSource) throw Object.assign(new Error(`the voice reference ${identity} is a Files identity and this server was not given --files-range-source`), { status: 500 });
  const file = path.join(os.tmpdir(), `voice-ref-${process.pid}-${++made}.wav`);
  return new Promise((resolve, reject) => execFile('/opt/homebrew/anaconda3/bin/python3', ['-I', filesRangeSource, '--identity', identity, '--out', file], { timeout: 600_000 }, (error, stdout, stderr) => {
    let answer = null;
    try { answer = JSON.parse(String(stdout).trim().split('\n').pop()); } catch { /* reported below */ }
    if (error || !answer?.result?.ok) { rmSync(file, { force: true }); return reject(new Error(`the voice reference ${identity} could not be read from Files: ${answer?.error || String(stderr).trim().split('\n').pop() || error?.message}`)); }
    resolve(file);
  }));
}
async function makeSound(text, asked) {
  const { row, list } = await pickVoice(asked);
  keepWarm = WARM.has(engineFor(row, settings)?.id);
  const out = path.join(SOUNDS, `line-${process.pid}-${++made}.wav`);
  const reference = row.reference && String(row.reference).startsWith('1f:') ? await referenceFromFiles(row.reference) : null;
  const voices = reference ? list.map(item => (item.id === row.id ? { ...item, reference } : item)) : list;
  const person = { chosen: row.id, voices, speed: null };
  // The seat's speed (speedAt). The model's own speed takes the part inside its natural range (speech_speed.native, data);
  // the rest is the pitch-kept stretch. The made line is then `speed / rest` long.
  const seat = seatOf(row.id)?.name ?? null;
  const speed = speedAt(seat ? seatPath(seat) : 'speech', Number(row.speed) || null);
  const native = nativeFor(speed);
  let answer;
  try {
    answer = await sayHere({ text, voice: row.id, out, native_speed: native }, { settings, ask: request => speaker().ask(request), person, allowFallback: false });
  } catch (error) {
    warm?.close(); warm = null; // a program that failed a line is not reused
    rmSync(out, { force: true });
    throw error;
  } finally {
    if (reference) rmSync(reference, { force: true });
  }
  // The stretch takes what the model's native speed did not: speed times the made length's ratio for that native speed.
  const rest = native === null ? speed : speed * durationRatioAt(native);
  let played = out;
  try {
    if (rest !== 1) { played = await stretch(out, rest); rmSync(out, { force: true }); }
  } catch (error) {
    rmSync(out, { force: true });
    throw error;
  }
  return { out: played, voice: answer.voice, seconds: answer.seconds == null ? undefined : answer.seconds / rest, took_seconds: answer.took_seconds, speed };
}

// Lines play in the order they were asked; `stop` ends the one playing and drops the rest.
let queue = Promise.resolve();
let generation = 0;
let playing = null;
// The file already carries its seat's speed (makeSound), so it plays at its own length.
function play(file, seconds) {
  if (MUTE) return new Promise(resolve => setTimeout(resolve, (seconds ?? 0) * 1000));
  return new Promise(resolve => {
    playing = spawn('/usr/bin/afplay', [file], { stdio: 'ignore' });
    playing.on('exit', () => { playing = null; resolve(); });
    playing.on('error', () => { playing = null; resolve(); });
  });
}
function sayAloud(text, asked) {
  const mine = generation;
  const turn = queue.then(async () => {
    if (mine !== generation) return { stopped: true };
    const started = Date.now();
    const parts = sentences(text);
    let first = null;
    let seconds = 0;
    let voice = null;
    let next = makeSound(parts[0], asked);
    for (let i = 0; i < parts.length && next; i += 1) {
      const sound = await next;
      // The next sentence is made while this one plays.
      next = i + 1 < parts.length && mine === generation ? makeSound(parts[i + 1], asked) : null;
      next?.catch(() => {}); // its error is thrown when it is awaited
      try {
        if (mine !== generation) break;
        first ??= (Date.now() - started) / 1000;
        voice ??= sound.voice;
        seconds += sound.seconds ?? 0;
        await play(sound.out, sound.seconds);
      } finally { rmSync(sound.out, { force: true }); }
    }
    next?.then(sound => rmSync(sound.out, { force: true }), () => {}); // stopped before it played
    return { voice, seconds, sentences: parts.length, first_sound_after_seconds: first, stopped: mine !== generation };
  });
  queue = turn.catch(() => {});
  return turn;
}
function stop() {
  generation += 1;
  playing?.kill();
}

// A moved tool place: end between requests, so no line is cut and the keeper starts the new tree.
let busy = 0;
if (placeFile) setInterval(() => {
  let now = startedAt;
  try { now = placeAt(); } catch { /* a record being rewritten: look again next time */ }
  if (now !== startedAt && busy === 0) { console.log(`tool place moved to ${now}: ending`); warm?.close(); process.exit(0); }
}, 60_000).unref();

function body(request) {
  return new Promise((resolve, reject) => {
    const parts = [];
    request.on('data', part => parts.push(part));
    request.on('end', () => { try { resolve(JSON.parse(Buffer.concat(parts).toString('utf8') || '{}')); } catch { reject(Object.assign(new Error('the body is not JSON'), { status: 400 })); } });
    request.on('error', reject);
  });
}
const reply = (response, status, payload) => {
  const data = Buffer.from(JSON.stringify(payload));
  response.writeHead(status, { 'Content-Type': 'application/json', 'Content-Length': data.length });
  response.end(data);
};
const words = input => {
  const text = String(input?.input ?? '').trim();
  if (!text) throw Object.assign(new Error('`input` holds no words'), { status: 400 });
  return text;
};

http.createServer(async (request, response) => {
  busy += 1;
  response.on('close', () => { busy -= 1; });
  try {
    const route = `${request.method} ${request.url}`;
    if (route === 'GET /health') return reply(response, 200, { status: 'ok' });
    // GET /v1/audio/speed?path=speech.seat.NAME -> the speed that path gives now (speedAt; the voice's own row for a seat)
    if (request.method === 'GET' && request.url.startsWith('/v1/audio/speed?')) {
      const p = new URL(request.url, 'http://127.0.0.1').searchParams.get('path') ?? 'speech';
      if (p !== 'speech' && !p.startsWith('speech.')) throw Object.assign(new Error(`path ${p} is not a speech path`), { status: 400 });
      const seatName = p.startsWith('speech.seat.') ? p.slice('speech.seat.'.length) : null;
      return reply(response, 200, { path: p, speed: speedAt(p, seatName ? await voiceSpeedOf(voiceOfSeat(seatName)) : null) });
    }
    // GET /v1/audio/speech-rows -> every seat and group with the speed it has now (the menu bar reads this).
    if (route === 'GET /v1/audio/speech-rows') {
      const rows = readSpeedRows();
      const named = Object.values(readJson(SPEECH.seats_file, {})).filter(seat => seat?.name);
      const seats = await Promise.all(named.map(async seat => {
        const path_ = seatPath(seat.name);
        return { name: seat.name, path: path_, speed: speedAt(path_, await voiceSpeedOf(seat.voice)), group: rows[path_]?.group ?? null };
      }));
      const groups = [...new Set([...Object.keys(rows).filter(key => key.startsWith('speech.group.')), ...seats.map(seat => seat.group).filter(Boolean)])];
      return reply(response, 200, { everyone: speedAt('speech'), step: SPEECH.step, seats, groups: groups.map(group => ({ path: group, speed: speedAt(group) })) });
    }
    // POST /v1/audio/speed/set {path, op: faster|slower|set|reset|join|leave, value?, group?} -> {path, speed, group}: writes the row.
    if (route === 'POST /v1/audio/speed/set') {
      const input = await body(request);
      const target = String(input.path ?? '');
      if (!(target === 'speech' || target.startsWith('speech.seat.') || target.startsWith('speech.group.'))) throw Object.assign(new Error(`path ${target} is not a speech path`), { status: 400 });
      const rows = readSpeedRows();
      if (input.op === 'join') {
        if (!target.startsWith('speech.seat.') || !String(input.group ?? '').startsWith('speech.group.')) throw Object.assign(new Error('join names a seat and a group path'), { status: 400 });
        rows[target] = { ...(rows[target] ?? {}), group: input.group };
      } else if (input.op === 'leave') {
        const { group: _left, ...kept } = rows[target] ?? {};
        rows[target] = kept;
      } else if (input.op === 'reset') {
        const { speed: _dropped, ...kept } = rows[target] ?? {};
        rows[target] = kept;
      } else {
        const seatName = target.startsWith('speech.seat.') ? target.slice('speech.seat.'.length) : null;
        const current = speedAt(target, seatName ? await voiceSpeedOf(voiceOfSeat(seatName)) : null);
        const next = input.op === 'set' ? Number(input.value) : input.op === 'faster' ? current * SPEECH.step : input.op === 'slower' ? current / SPEECH.step : NaN;
        if (!(Number.isFinite(next) && next > 0)) throw Object.assign(new Error(`a speed must be a positive number; ${input.value ?? input.op} is not one`), { status: 400 });
        rows[target] = { ...(rows[target] ?? {}), speed: Math.round(next * 1e6) / 1e6 };
      }
      writeRows(rows);
      const seatName = target.startsWith('speech.seat.') ? target.slice('speech.seat.'.length) : null;
      return reply(response, 200, { path: target, speed: speedAt(target, seatName ? await voiceSpeedOf(voiceOfSeat(seatName)) : null), group: rows[target]?.group ?? null });
    }
    if (route === 'GET /v1/audio/voices') {
      const list = await currentRows();
      return reply(response, 200, { voices: list.map(row => ({ id: row.id, name: row.label, engine: engineFor(row, settings).id, paid: false, default: row.agents === 'default', sex: sexOf(row) })) });
    }
    if (route === 'POST /v1/audio/stop') { stop(); return reply(response, 200, { stopped: true }); }
    if (route === 'POST /v1/audio/say') {
      const input = await body(request);
      return reply(response, 200, await sayAloud(words(input), input.voice || null));
    }
    if (route === 'POST /v1/audio/speech') {
      const input = await body(request);
      if (input.response_format && input.response_format !== 'wav') throw Object.assign(new Error('only response_format wav is made'), { status: 400 });
      const sound = await makeSound(words(input), input.voice || null);
      try {
        const data = readFileSync(sound.out);
        response.writeHead(200, { 'Content-Type': 'audio/wav', 'Content-Length': data.length, 'X-Voice': sound.voice.id });
        return response.end(data);
      } finally { rmSync(sound.out, { force: true }); }
    }
    reply(response, 404, { error: 'not found' });
  } catch (error) {
    reply(response, error.status ?? 500, { error: String(error?.message ?? error) });
  }
}).listen(port, '127.0.0.1', () => currentRows().then(
  async () => {
    // Load the default voice now, so the first line said does not wait on the model (invariant 4).
    const warmed = Date.now();
    try {
      const sound = await makeSound('Ready.', null);
      rmSync(sound.out, { force: true });
      console.log(`voice-local ready on 127.0.0.1:${port}, default voice loaded in ${((Date.now() - warmed) / 1000).toFixed(1)} s`);
    } catch (error) { console.log(`voice-local ready on 127.0.0.1:${port}; the default voice did not load: ${error.message}`); }
  },
  error => console.log(`voice-local on 127.0.0.1:${port}; ${error.message}`),
));
