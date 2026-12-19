// do-work/face-track.mjs
// Joins the emotion timeline and the mouth cues into one face track: per frame, the weight of each named expression.
// The browser stage reads this track and draws it; it makes no decision of its own.
import { expressionTimeline } from './emotion-timeline.mjs';
import { mouthWeightsAt } from './lip-sync.mjs';

export function buildFaceTrack({ text, emotion, durationSec, cues, fps, place, framing, stage, lipSyncEngine }) {
  const expr = expressionTimeline({ text, emotion, durationSec, fps });
  const frames = expr.frames.map(f => {
    const w = { ...f.expressions };
    for (const [name, v] of Object.entries(mouthWeightsAt(cues, f.t))) {
      w[name] = Math.min(1, (w[name] ?? 0) + v);
    }
    return { t: f.t, w };
  });
  const expressionNames = [...new Set(frames.flatMap(f => Object.keys(f.w)))].sort();
  return {
    emotion,
    expression: expr.expression,
    fps,
    durationSec,
    lip_sync: lipSyncEngine,
    place,
    framing,
    stage,
    sentences: expr.sentences,
    expressionNames,
    frameCount: frames.length,
    frames,
  };
}
