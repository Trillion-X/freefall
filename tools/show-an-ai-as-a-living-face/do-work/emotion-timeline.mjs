// do-work/emotion-timeline.mjs
// Text and a declared emotion in, the expression timeline out. Pure: no browser, no file write.
//
//   expressionTimeline({ text, emotion, durationSec, fps }) -> { frames: [{ t, expressions: { name: weight } }], ... }
//
// The declared emotion sets the expression; its intensity per sentence comes from the sentence's closing mark
// (read-data/emotions.json). It ramps in from neutral and out again over timing.ramp_sec, so the change is visible
// on the frames. Blinks are added on their own timeline. The sentences share durationSec by their character counts,
// because no word timing is passed in; the lip sync is the part that follows the audio.
import { readData } from './data.mjs';
import { blinkWeight } from './blink.mjs';

export function sentencesOf(text, defaultMark = '.') {
  return (text.match(/[^.!?]+[.!?]*/g) ?? [])
    .map(s => s.trim())
    .filter(Boolean)
    .map(s => {
      const last = s.slice(-1);
      const mark = /[.!?]/.test(last) ? last : defaultMark;
      return { text: s.replace(/[.!?]+$/, '').trim() || s, mark };
    });
}

function smooth(x) {
  const c = Math.min(1, Math.max(0, x));
  return c * c * (3 - 2 * c);
}

export function expressionTimeline({ text = '', emotion, durationSec, fps = 30 }) {
  const cfg = readData('emotions.json');
  const preset = cfg[emotion];
  if (!preset || emotion === 'timing' || emotion === 'blink') {
    const rows = Object.keys(cfg).filter(k => k !== 'timing' && k !== 'blink');
    throw new Error(`emotion "${emotion}" has no row in read-data/emotions.json (rows: ${rows.join(', ')})`);
  }
  const sentences = sentencesOf(text, cfg.timing.default_mark);
  const chars = sentences.reduce((a, s) => a + s.text.length, 0) || 1;
  let at = 0;
  for (const s of sentences) {
    s.start = at;
    s.end = at + (durationSec * s.text.length) / chars;
    at = s.end;
    s.level = preset.intensity[s.mark] ?? preset.intensity[cfg.timing.default_mark];
  }
  const frameCount = Math.max(1, Math.ceil(durationSec * fps));
  const ramp = cfg.timing.ramp_sec;
  const frames = [];
  for (let i = 0; i < frameCount; i++) {
    const t = i / fps;
    const expressions = {};
    const sentence = sentences.find(s => t >= s.start && t < s.end) ?? sentences.at(-1);
    const env = smooth(t / ramp) * smooth((durationSec - t) / ramp);
    if (sentence && preset.expression !== 'neutral' && sentence.level > 0) {
      expressions[preset.expression] = Number((sentence.level * env).toFixed(4));
    }
    const blink = blinkWeight(t, cfg.blink);
    if (blink > 0) expressions[cfg.blink.expression] = Number(blink.toFixed(4));
    frames.push({ t: Number(t.toFixed(4)), expressions });
  }
  return {
    emotion,
    expression: preset.expression,
    fps,
    durationSec,
    sentences: sentences.map(s => ({ text: s.text, mark: s.mark, level: s.level, start: s.start, end: s.end })),
    frames,
  };
}
