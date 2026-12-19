#!/usr/bin/env node
// do-work/render.mjs
//
// Renders one style row speaking one WAV with a declared emotion: a PNG frame sequence, an MP4 with the WAV, the face
// track as JSON, and a report with the frame times. Headless Chrome draws the frames.
//
//   node do-work/render.mjs --style ID --wav FILE.wav --out DIR [--emotion EMOTION] [--text TEXT]
//       [--rhubarb PATH] [--cache DIR] [--fps 30] [--place x,y,scale] [--ffmpeg ffmpeg] [--chrome PATH]
//       [--agent AGENT_ID] [--state STATE]
//
// --chrome is the Chrome binary puppeteer drives (default: the one puppeteer's install holds). --emotion defaults to the style row's default_emotion. Without --rhubarb the mouth follows the WAV's loudness.
// The model of a kind "vrm" row is downloaded from the row's URL into --cache and refused unless its sha256 is the row's sha256.
// A kind "generated" row downloads nothing: --agent names the agent id whose shape, colour and state set are drawn, and
// --state picks one of its states (default: the row's default_state).
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { createReadStream, existsSync, mkdirSync, readFileSync, renameSync, statSync, writeFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join, resolve, sep, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import puppeteer from 'puppeteer';
import { readData } from './data.mjs';
import { readWavFile } from './wav.mjs';
import { cuesFromAmplitude, cuesFromRhubarb } from './lip-sync.mjs';
import { buildFaceTrack } from './face-track.mjs';
import { resolveAgent, validateTable } from './generated-shape.mjs';

const TOOL = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const { values: args } = parseArgs({
  options: {
    style: { type: 'string' },
    wav: { type: 'string' },
    out: { type: 'string' },
    emotion: { type: 'string' },
    text: { type: 'string', default: '' },
    rhubarb: { type: 'string' },
    cache: { type: 'string', default: join(tmpdir(), 'show-an-ai-as-a-living-face-cache') },
    fps: { type: 'string', default: '30' },
    place: { type: 'string' },
    ffmpeg: { type: 'string', default: 'ffmpeg' },
    chrome: { type: 'string' },
    agent: { type: 'string' },
    state: { type: 'string' },
  },
  strict: true,
});

const need = (value, name) => {
  if (!value) throw new Error(`--${name} is required`);
  return value;
};

// The agent's shape, colour and state, resolved from the rows; the state is --state or the row's default_state.
function generatedFace() {
  const table = readData('agent-shapes.json');
  validateTable(table);
  return resolveAgent(need(args.agent, 'agent'), table, args.state ?? style.default_state);
}
const sha256 = bytes => createHash('sha256').update(bytes).digest('hex');
const round = (n, d = 3) => Number(n.toFixed(d));

function stats(values) {
  const s = [...values].sort((a, b) => a - b);
  const at = p => s[Math.min(s.length - 1, Math.floor(p * s.length))];
  return { n: s.length, mean_ms: round(s.reduce((a, b) => a + b, 0) / s.length), p50_ms: round(at(0.5)), p95_ms: round(at(0.95)), max_ms: round(s.at(-1)) };
}

async function modelFile(source, cacheDir) {
  mkdirSync(cacheDir, { recursive: true });
  const file = join(cacheDir, `${source.sha256}.vrm`);
  if (existsSync(file) && sha256(readFileSync(file)) === source.sha256) return file;
  const res = await fetch(source.url);
  if (!res.ok) throw new Error(`model download ${res.status} from ${source.url}`);
  const bytes = Buffer.from(await res.arrayBuffer());
  const got = sha256(bytes);
  if (got !== source.sha256) throw new Error(`model at ${source.url} has sha256 ${got}; its style row names ${source.sha256}; refused`);
  writeFileSync(`${file}.part`, bytes);
  renameSync(`${file}.part`, file);
  return file;
}

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.vrm': 'model/gltf-binary',
};

function inside(root, rel) {
  const p = resolve(root, rel);
  return p.startsWith(root + sep) ? p : null;
}

function serve({ modelPath, trackJson }) {
  const nodeModules = join(TOOL, 'node_modules');
  const server = createServer((req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    let file = null;
    if (url.pathname === '/') file = join(TOOL, 'do-work', 'stage.html');
    else if (url.pathname === '/model.vrm') file = modelPath;
    else if (url.pathname === '/track.json') {
      res.writeHead(200, { 'Content-Type': MIME['.json'] });
      return res.end(trackJson);
    } else if (url.pathname.startsWith('/node_modules/')) file = inside(nodeModules, decodeURIComponent(url.pathname.slice('/node_modules/'.length)));
    else if (url.pathname.endsWith('.mjs')) file = inside(join(TOOL, 'do-work'), decodeURIComponent(url.pathname.slice(1)));
    if (!file || !existsSync(file) || !statSync(file).isFile()) {
      res.writeHead(404);
      return res.end('not found');
    }
    res.writeHead(200, { 'Content-Type': MIME[file.slice(file.lastIndexOf('.'))] ?? 'application/octet-stream' });
    createReadStream(file).pipe(res);
  });
  return new Promise(done => server.listen(0, '127.0.0.1', () => done(server)));
}

const style = readData('styles.json').find(s => s.id === need(args.style, 'style'));
if (!style) throw new Error(`no style row "${args.style}" in read-data/styles.json`);
if (style.kind !== 'vrm' && style.kind !== 'generated') throw new Error(`style ${style.id} is kind "${style.kind}"; this renderer draws kinds "vrm" and "generated"`);
if (style.kind === 'vrm' && (args.agent || args.state)) throw new Error(`--agent and --state are for kind "generated"; style ${style.id} is kind "vrm"`);
const wavPath = resolve(need(args.wav, 'wav'));
const outDir = resolve(need(args.out, 'out'));
const fps = Number(args.fps);
const emotion = args.emotion ?? style.default_emotion;
const place = args.place ? (([x, y, scale]) => ({ x, y, scale }))(args.place.split(',').map(Number)) : style.placement;
const stageCfg = readData('stage.json');
const started = Date.now();

const generated = style.kind === 'generated' ? generatedFace() : null;
const wav = readWavFile(wavPath);
const lipSyncEngine = args.rhubarb ? 'rhubarb' : 'amplitude';
const cues = args.rhubarb ? cuesFromRhubarb(args.rhubarb, wavPath) : cuesFromAmplitude(wav);
const track = buildFaceTrack({
  text: args.text,
  emotion,
  durationSec: wav.durationSec,
  cues,
  fps,
  place,
  framing: style.framing,
  stage: stageCfg,
  lipSyncEngine,
});
const modelPath = style.kind === 'vrm' ? await modelFile(style.source, resolve(args.cache)) : null;
const trackJson = JSON.stringify({ ...track, kind: style.kind, generated });
mkdirSync(outDir, { recursive: true });
const framesDir = join(outDir, 'frames');
mkdirSync(framesDir, { recursive: true });
writeFileSync(join(outDir, 'track.json'), trackJson);

const server = await serve({ modelPath, trackJson });
const browser = await puppeteer.launch({
  headless: true,
  ...(args.chrome ? { executablePath: args.chrome } : {}),
  args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'],
});
const renderMs = [];
const captureMs = [];
try {
  const page = await browser.newPage();
  await page.setViewport({ width: stageCfg.width, height: stageCfg.height, deviceScaleFactor: 1 });
  await page.goto(`http://127.0.0.1:${server.address().port}/`, { waitUntil: 'load' });
  await page.waitForFunction(() => window.stage && (window.stage.ready || window.stage.error), { timeout: 180000, polling: 250 });
  const error = await page.evaluate(() => window.stage.error);
  if (error) throw new Error(`stage failed: ${error}`);
  const frameCount = await page.evaluate(() => window.stage.frameCount);
  for (let i = 0; i < frameCount; i++) {
    renderMs.push(await page.evaluate(n => window.stage.renderFrame(n), i));
    const c0 = performance.now();
    const dataUrl = await page.evaluate(() => window.stage.capture());
    captureMs.push(performance.now() - c0);
    writeFileSync(join(framesDir, `frame_${String(i + 1).padStart(5, '0')}.png`), Buffer.from(dataUrl.split(',')[1], 'base64'));
  }
} finally {
  await browser.close();
  server.close();
}

const mp4 = join(outDir, 'render.mp4');
execFileSync(args.ffmpeg, [
  '-y', '-loglevel', 'error',
  '-framerate', String(fps), '-i', join(framesDir, 'frame_%05d.png'),
  '-i', wavPath,
  '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest',
  mp4,
], { stdio: ['ignore', 'inherit', 'inherit'] });

const report = {
  style: { id: style.id, name: style.name, kind: style.kind, licence: style.licence.name, licence_url: style.licence.url, credit_line: style.licence.credit_line },
  ...(style.kind === 'vrm' ? { model_sha256: style.source.sha256 } : { generated }),
  emotion,
  expression: track.expression,
  lip_sync: lipSyncEngine,
  fps,
  frame_count: track.frameCount,
  duration_sec: round(wav.durationSec),
  place,
  outputs: { frames: framesDir, mp4, track: join(outDir, 'track.json') },
  render_frame_ms: stats(renderMs),
  capture_frame_ms: stats(captureMs),
  wall_sec: round((Date.now() - started) / 1000, 1),
};
writeFileSync(join(outDir, 'render-report.json'), JSON.stringify(report, null, 2));
console.log(JSON.stringify(report, null, 2));
