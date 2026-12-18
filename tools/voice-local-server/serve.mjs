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
//   POST /v1/audio/hold                                                pauses the line playing (the person talks over it)
//   POST /v1/audio/resume                                              plays the held line on from where it stopped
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
import { execFile, spawn } from 'node:child_process';
import { mkdirSync, readFileSync, rmSync } from 'node:fs';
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

const settings = speakSettings();
const OFFERED = new Set(['default', 'offered']);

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
async function makeSound(text, asked) {
  const { row, list } = await pickVoice(asked);
  keepWarm = WARM.has(engineFor(row, settings)?.id);
  const out = path.join(SOUNDS, `line-${process.pid}-${++made}.wav`);
  const person = { chosen: row.id, voices: list, speed: row.speed ?? null };
  try {
    const answer = await sayHere({ text, voice: row.id, out }, { settings, ask: request => speaker().ask(request), person, allowFallback: false });
    return { out, voice: answer.voice, seconds: answer.seconds, took_seconds: answer.took_seconds, speed: answer.speed };
  } catch (error) {
    warm?.close(); warm = null; // a program that failed a line is not reused
    rmSync(out, { force: true });
    throw error;
  }
}

// Lines play in the order they were asked; `stop` ends the one playing and drops the rest.
let queue = Promise.resolve();
let generation = 0;
let playing = null;
let held = false;
function play(file, speed, seconds) {
  if (MUTE) return new Promise(resolve => setTimeout(resolve, (seconds ?? 0) * 1000 / (speed || 1)));
  return new Promise(resolve => {
    const rate = speed && speed !== 1 ? ['-r', String(speed)] : [];
    playing = spawn('/usr/bin/afplay', [...rate, file], { stdio: 'ignore' });
    if (held) playing.kill('SIGSTOP');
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
        await play(sound.out, sound.speed, sound.seconds);
      } finally { rmSync(sound.out, { force: true }); }
    }
    next?.then(sound => rmSync(sound.out, { force: true }), () => {}); // stopped before it played
    return { voice, seconds, sentences: parts.length, first_sound_after_seconds: first, stopped: mine !== generation };
  });
  queue = turn.catch(() => {});
  return turn;
}
// Hold: the line playing pauses where it is while the person talks over it (SIGSTOP to afplay). Resume plays on from
// that point; stop ends it and drops the lines waiting (generation). A hold also covers the sentences of one line:
// play() stops a new sentence at once while held.
function hold() {
  held = true;
  playing?.kill('SIGSTOP');
  return { held };
}
function resume() {
  held = false;
  playing?.kill('SIGCONT');
  return { held };
}
function stop() {
  generation += 1;
  held = false;
  if (playing) { playing.kill('SIGCONT'); playing.kill(); } // a stopped process needs SIGCONT before SIGTERM lands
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
    if (route === 'GET /v1/audio/voices') {
      const list = await currentRows();
      return reply(response, 200, { voices: list.map(row => ({ id: row.id, name: row.label, engine: engineFor(row, settings).id, paid: false, default: row.agents === 'default' })) });
    }
    if (route === 'POST /v1/audio/stop') { stop(); return reply(response, 200, { stopped: true }); }
    if (route === 'POST /v1/audio/hold') return reply(response, 200, hold());
    if (route === 'POST /v1/audio/resume') return reply(response, 200, resume());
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
