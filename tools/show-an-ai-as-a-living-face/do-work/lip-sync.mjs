// do-work/lip-sync.mjs
// Mouth cues from speech, as { start, end, weights } with weights keyed by VRM 1.0 preset name.
//   cuesFromRhubarb(binary, wavPath): Rhubarb Lip Sync (MIT) run directly on the WAV; its mouthCues map through
//     read-data/viseme-map.json.
//   cuesFromAmplitude(wav): no Rhubarb: the open mouth (aa) follows the WAV's loudness envelope.
//   mouthWeightsAt(cues, t): the weights at time t, faded in and out over fadeSec at each cue's edges.
import { execFileSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { readData } from './data.mjs';

export function cuesFromRhubarb(binary, wavPath) {
  const shapes = readData('viseme-map.json').shapes;
  const dir = mkdtempSync(join(tmpdir(), 'rhubarb-'));
  try {
    const out = join(dir, 'cues.json');
    execFileSync(binary, ['-f', 'json', '--quiet', '-o', out, wavPath], { stdio: ['ignore', 'ignore', 'pipe'] });
    const doc = JSON.parse(readFileSync(out, 'utf8'));
    return doc.mouthCues.map(c => {
      if (!(c.value in shapes)) throw new Error(`Rhubarb shape ${c.value} is not a row in read-data/viseme-map.json`);
      return { start: c.start, end: c.end, weights: shapes[c.value] };
    });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

export function cuesFromAmplitude(wav) {
  const cfg = readData('viseme-map.json').amplitude;
  const win = Math.max(1, Math.round(cfg.window_sec * wav.sampleRate));
  const levels = [];
  for (let s = 0; s < wav.samples.length; s += win) {
    const e = Math.min(s + win, wav.samples.length);
    let acc = 0;
    for (let i = s; i < e; i++) acc += wav.samples[i] * wav.samples[i];
    levels.push({ start: s / wav.sampleRate, end: e / wav.sampleRate, rms: Math.sqrt(acc / (e - s)) });
  }
  const peak = Math.max(1e-9, levels.reduce((m, l) => Math.max(m, l.rms), 0));
  // Windows of equal opening (to 0.05) merge into one cue, so a cue lasts as long as the sound it follows.
  const cues = [];
  for (const l of levels) {
    const open = Math.round(Math.min(cfg.max, Math.max(0, (l.rms / peak - cfg.floor) * cfg.gain)) / 0.05) * 0.05;
    const weights = open > 0 ? { [cfg.expression]: Number(open.toFixed(2)) } : {};
    const last = cues.at(-1);
    if (last && JSON.stringify(last.weights) === JSON.stringify(weights)) last.end = l.end;
    else cues.push({ start: l.start, end: l.end, weights });
  }
  return cues;
}

export function mouthWeightsAt(cues, t, fadeSec = 0.04) {
  let lo = 0;
  let hi = cues.length - 1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    const c = cues[mid];
    if (t < c.start) hi = mid - 1;
    else if (t >= c.end) lo = mid + 1;
    else {
      const fade = Math.min(fadeSec, (c.end - c.start) / 2);
      const k = Math.min(1, (t - c.start) / fade, (c.end - t) / fade);
      const out = {};
      for (const [name, w] of Object.entries(c.weights)) out[name] = w * k;
      return out;
    }
  }
  return {};
}
