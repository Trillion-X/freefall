// do-work/generated-shape.mjs
// A generated agent face as pure functions: no file read and no Node or browser API, so the render (Node) and the
// stage page (browser) run the same code. The rows are read by the caller from read-data/agent-shapes.json.
//
//   fnv1a32(text)                         32-bit FNV-1a over the UTF-8 bytes of text. A selector, not a content
//                                         identity: it picks one row out of a short list, so SHA-256 and BLAKE3 (the
//                                         content identities) are not used here.
//   validateTable(table)                  refuses a rows file whose picks, state sets or states do not line up.
//   resolveAgent(agentId, table, state)   one agent's shape, colour and state set, and the parameters of the state.
//   faceSvg({ width, height, background, generated, frame, place })   one frame as an SVG string.
//   resolveCharacterTraits(actorId, table) deterministic Notion-style illustrated character traits (any actor).
//   characterBlinkWeight(traits, t)       staggered natural blink weight in [0, 1] via blink.mjs.
//   characterSvg({ actorId, lookX, lookY, blink, mouthOpen, emotion }) illustrated character SVG string.
//   resolveGlobTraits(actorId, table, opts) deterministic Kliourr Globs avatar selection (style: "globs").
//   resolveAvatarStyle(actorId, opts)     select between "illustrated-character" and "globs" for any actor.
import { blinkWeight } from './blink.mjs';

const FNV_OFFSET = 0x811c9dc5;
const FNV_PRIME = 0x01000193;
const INK = '#1f1d24';
const PAPER_LIGHT = '#fffdf8';
const PAPER_DARK = '#f5f0e6';
const CHARCOAL = '#1c1917';
const BLUSH_TONE = '#e58a8a';
const TONGUE_TONE = '#d96b6b';
const HEX = /^#[0-9a-f]{6}$/i;

export const AVATAR_STYLES = ['illustrated-character', 'globs'];

export const GLOBS_EMOTIONS = [
  'happy',
  'sad',
  'angry',
  'confused',
  'laughing',
  'love',
  'neutral',
  'sleepy',
  'surprised',
  'suspicious',
  'wink',
  'worried',
];

export const DEFAULT_GLOBS_TABLE = {
  id: 'globs',
  style: 'globs',
  name: 'Globs',
  engine: 'show/globs/globs.js',
  svg_dir: 'read-data/globs/nimbus',
  default_glob: 'nimbus',
  default_emotion: 'neutral',
  selector: {
    hash: 'fnv1a-32 over the UTF-8 bytes of the actor id',
    picks: {
      body: { from: 'bodies', shift: 5 },
    },
  },
  bodies: [
    'nimbus', 'drip', 'peak', 'orb', 'pill', 'clover', 'hex', 'ember', 'boo', 'tile',
    'lime', 'cub', 'ninja', 'kit', 'pup', 'zorp', 'waddle', 'bolt', 'hop', 'imp',
  ],
  emotions: GLOBS_EMOTIONS,
  svg_files: Object.fromEntries(
    GLOBS_EMOTIONS.map(emotion => [emotion, `read-data/globs/nimbus/nimbus-${emotion}.svg`]),
  ),
  features: {
    cursor_eye_tracking: true,
    blinking: true,
    breathing: true,
    squish: true,
    reduced_motion: true,
  },
};

export const DEFAULT_CHARACTER_TABLE = {
  selector: {
    hash: 'fnv1a-32 over the UTF-8 bytes of the actor id',
    picks: {
      head: { from: 'heads', shift: 3 },
      topper: { from: 'toppers', shift: 11 },
      eyewear: { from: 'eyewear', shift: 13 },
      backdrop: { from: 'backdrops', shift: 19 },
      blush: { from: 'blushes', shift: 7 },
      brows: { from: 'brows', shift: 25 },
    },
  },
  backdrops: [
    { id: 'apricot', light_hex: '#fae6cf', dark_hex: '#4a3728', accent_hex: '#d97757' },
    { id: 'sage', light_hex: '#dcecdf', dark_hex: '#2b4233', accent_hex: '#4f8a5b' },
    { id: 'lavender', light_hex: '#e7e1f7', dark_hex: '#393152', accent_hex: '#6b4f8a' },
    { id: 'sky', light_hex: '#dcebfa', dark_hex: '#283b50', accent_hex: '#3f7f8c' },
    { id: 'butter', light_hex: '#f8efc9', dark_hex: '#483f24', accent_hex: '#c9a227' },
    { id: 'blush', light_hex: '#f9dfe5', dark_hex: '#4b2d37', accent_hex: '#b8475a' },
  ],
  heads: [
    { id: 'round', rx: 26, ry: 26, chin: 0 },
    { id: 'oval', rx: 24, ry: 28, chin: 2 },
    { id: 'soft-square', rx: 26, ry: 25, chin: -1.5 },
    { id: 'pear', rx: 25, ry: 27, chin: 3 },
  ],
  toppers: [
    { id: 'tuft' },
    { id: 'bob' },
    { id: 'beanie' },
    { id: 'ears' },
    { id: 'curls' },
    { id: 'cap' },
  ],
  eyewear: [
    { id: 'none' },
    { id: 'round' },
    { id: 'square' },
  ],
  blushes: [
    { id: 'none' },
    { id: 'rosy' },
    { id: 'freckles' },
  ],
  brows: [
    { id: 'arched' },
    { id: 'straight' },
    { id: 'curious' },
  ],
  blink: {
    interval_min_sec: 2.8,
    interval_span_sec: 1.8,
    duration_sec: 0.14,
    phase_span_sec: 2.4,
  },
};

export function fnv1a32(text) {
  let h = FNV_OFFSET;
  for (const byte of new TextEncoder().encode(text)) h = Math.imul(h ^ byte, FNV_PRIME);
  return h >>> 0;
}

export function validateTable(table) {
  const need = (ok, what) => {
    if (!ok) throw new Error(`read-data/agent-shapes.json: ${what}`);
  };
  need(Object.keys(table.selector?.picks ?? {}).length === 3, 'selector.picks must name shape, colour and state_set');
  for (const [name, pick] of Object.entries(table.selector.picks)) {
    need(Array.isArray(table[pick.from]) && table[pick.from].length > 0, `pick ${name} names no non-empty list "${pick.from}"`);
  }
  const states = new Map(table.states.map(s => [s.id, s]));
  for (const s of table.states) {
    need(s.bob_amplitude >= 0 && s.bob_hz > 0 && s.blink_interval_sec > s.blink_duration_sec && s.mouth_gain > 0, `state ${s.id} has a parameter out of range`);
  }
  for (const set of table.state_sets) {
    for (const id of set.states) need(states.has(id), `state set ${set.id} names the state ${id}, which has no row`);
  }
  for (const shape of table.shapes) {
    need(shape.exponent > 0 && shape.aspect > 0 && shape.lobes >= 1, `shape ${shape.id} has a parameter out of range`);
  }
  for (const colour of table.palette) need(HEX.test(colour.hex), `colour ${colour.id} is not a #rrggbb hex`);

  if (table.illustrated_character) {
    validateCharacterTable(table.illustrated_character, need);
  }
  if (table.globs) {
    validateGlobsTable(table.globs, need);
  }
}

function validateGlobsTable(globsTable, need) {
  need(globsTable.style === 'globs', 'globs.style must be "globs"');
  need(typeof globsTable.engine === 'string' && globsTable.engine.length > 0, 'globs.engine must name the engine path');
  need(Array.isArray(globsTable.bodies) && globsTable.bodies.length > 0, 'globs.bodies must be a non-empty list');
  need(globsTable.bodies.includes(globsTable.default_glob), 'globs.default_glob must be listed in globs.bodies');
  need(Array.isArray(globsTable.emotions) && globsTable.emotions.length === GLOBS_EMOTIONS.length,
    `globs.emotions must list all ${GLOBS_EMOTIONS.length} emotions`);
  for (const emotion of GLOBS_EMOTIONS) {
    need(globsTable.emotions.includes(emotion), `globs.emotions is missing "${emotion}"`);
    need(typeof globsTable.svg_files?.[emotion] === 'string' && globsTable.svg_files[emotion].endsWith('.svg'),
      `globs.svg_files.${emotion} must name an SVG asset path`);
  }
  need(globsTable.emotions.includes(globsTable.default_emotion), 'globs.default_emotion must be listed in globs.emotions');
  const pick = globsTable.selector?.picks?.body;
  need(pick && typeof pick.shift === 'number' && Array.isArray(globsTable[pick.from]) && globsTable[pick.from].length > 0,
    'globs selector.picks.body must name a non-empty list and shift');
}

function validateCharacterTable(charTable, need) {
  const picks = charTable.selector?.picks ?? {};
  for (const key of ['head', 'topper', 'eyewear', 'backdrop', 'blush', 'brows']) {
    const pick = picks[key];
    need(pick && typeof pick.shift === 'number' && Array.isArray(charTable[pick.from]) && charTable[pick.from].length > 0,
      `illustrated_character pick ${key} must name a non-empty list and shift`);
  }
  for (const bg of charTable.backdrops) {
    need(HEX.test(bg.light_hex) && HEX.test(bg.dark_hex) && HEX.test(bg.accent_hex),
      `illustrated_character backdrop ${bg.id} must have #rrggbb light_hex, dark_hex and accent_hex`);
  }
  for (const head of charTable.heads) {
    need(head.rx > 0 && head.ry > 0, `illustrated_character head ${head.id} has invalid radii`);
  }
  const b = charTable.blink ?? {};
  need(b.interval_min_sec > 0 && b.interval_span_sec >= 0 && b.duration_sec > 0 && b.duration_sec < b.interval_min_sec && b.phase_span_sec >= 0,
    'illustrated_character blink timing parameters are out of range');
}

export function resolveAgent(agentId, table, state) {
  if (typeof agentId !== 'string' || agentId.length === 0) throw new Error('an agent id is a non-empty string');
  const h = fnv1a32(agentId);
  const pick = name => {
    const { from, shift } = table.selector.picks[name];
    const rows = table[from];
    return rows[(h >>> shift) % rows.length];
  };
  const stateSet = pick('state_set');
  if (!stateSet.states.includes(state)) {
    throw new Error(`state "${state}" is not in the state set "${stateSet.id}" of agent ${agentId} (${stateSet.states.join(', ')})`);
  }
  return {
    agent: agentId,
    hash: h.toString(16).padStart(8, '0'),
    shape: pick('shape'),
    colour: pick('colour'),
    state_set: stateSet.id,
    state: table.states.find(s => s.id === state),
  };
}

const num = v => v.toFixed(2);
const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));

// The outline as an SVG path. Its radius at angle theta is R * (1 + lobe_amplitude * cos(lobes * theta)), and its
// points lie on the superellipse |x|^n + |y|^n = 1 with n = exponent (2 a circle, 1 a diamond, 4 a squircle), its width
// scaled by aspect. The point on the superellipse is x = sgn(cos) |cos|^(2/n), y = sgn(sin) |sin|^(2/n).
export function outlinePath(shape, { cx, cy, radius, steps = 180 }) {
  const points = [];
  const e = 2 / shape.exponent;
  for (let i = 0; i < steps; i++) {
    const theta = (2 * Math.PI * i) / steps;
    const c = Math.cos(theta);
    const s = Math.sin(theta);
    const r = 1 + shape.lobe_amplitude * Math.cos(shape.lobes * theta);
    const x = Math.sign(c) * Math.abs(c) ** e;
    const y = Math.sign(s) * Math.abs(s) ** e;
    points.push(`${num(cx + radius * shape.aspect * r * x)} ${num(cy + radius * r * y)}`);
  }
  return `M${points.join(' L')} Z`;
}

// One frame. The bob and the blink follow the state's motion parameters and frame.t; the mouth opens on the lip-sync
// weights in frame.w (aa, ih, ee, oh, ou); the eyes, brows and mouth curve follow the emotion weights in frame.w.
// place.x and place.y are offsets from the stage centre as fractions of its width and height; place.scale multiplies
// the head's radius, which is a fraction of the shorter stage side.
export function faceSvg({ width, height, background, generated, frame, place }) {
  const { shape, colour, state } = generated;
  const R = Math.min(width, height) * 0.28 * place.scale;
  const cx = width / 2 + place.x * width;
  const bob = R * state.bob_amplitude * Math.sin(2 * Math.PI * state.bob_hz * frame.t);
  const cy = height / 2 - place.y * height + bob;
  const w = name => frame.w[name] ?? 0;
  const blink = blinkWeight(frame.t, { first_sec: 0, interval_sec: state.blink_interval_sec, duration_sec: state.blink_duration_sec });
  const strokeWidth = num(Math.max(3, 0.03 * R));

  const eyeRy = Math.max(0, 0.16 * R * (1 + 0.25 * w('surprised') - 0.15 * w('relaxed')) * (1 - blink));
  const eyes = [-1, 1]
    .map(side => `<ellipse cx="${num(cx + side * 0.26 * R)}" cy="${num(cy - 0.1 * R)}" rx="${num(0.1 * R)}" ry="${num(eyeRy)}" fill="${INK}"/>`)
    .join('');

  const tilt = 0.6 * w('angry') - 0.5 * w('sad');
  const browY = cy - 0.36 * R;
  const dy = 0.08 * R * tilt;
  const brows = `<path d="M${num(cx - 0.44 * R)} ${num(browY - dy)} L${num(cx - 0.2 * R)} ${num(browY + dy)} M${num(cx + 0.2 * R)} ${num(browY + dy)} L${num(cx + 0.44 * R)} ${num(browY - dy)}" stroke="${INK}" stroke-width="${strokeWidth}" stroke-linecap="round" fill="none"/>`;

  const mouthY = cy + 0.22 * R;
  const half = 0.2 * R;
  const curve = clamp(0.5 * w('happy') + 0.2 * w('relaxed') - 0.5 * w('sad') - 0.2 * w('angry'), -1, 1);
  const open = clamp(Math.max(w('aa'), w('oh'), w('ou'), 0.6 * w('ee'), 0.6 * w('ih')) * state.mouth_gain, 0, 1);
  const openMouth = open > 0.02
    ? `<ellipse cx="${num(cx)}" cy="${num(mouthY)}" rx="${num(0.6 * half)}" ry="${num(0.04 * R + 0.14 * R * open)}" fill="${INK}"/>`
    : '';
  const mouth = `${openMouth}<path d="M${num(cx - half)} ${num(mouthY)} Q${num(cx)} ${num(mouthY + curve * 0.12 * R)} ${num(cx + half)} ${num(mouthY)}" stroke="${INK}" stroke-width="${strokeWidth}" stroke-linecap="round" fill="none"/>`;

  return `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}">`
    + `<rect width="${width}" height="${height}" fill="${background}"/>`
    + `<path d="${outlinePath(shape, { cx, cy, radius: R })}" fill="${colour.hex}"/>`
    + eyes + brows + mouth
    + '</svg>';
}

function resolveCharacterSource(table) {
  if (!table) return DEFAULT_CHARACTER_TABLE;
  return table.illustrated_character ?? table;
}

// Deterministic Notion-style hand-drawn character traits from any actor id or display name
// (works identically for humans, AIs, scripts, or raccoons).
export function resolveCharacterTraits(actorId, table) {
  if (typeof actorId !== 'string' || actorId.trim().length === 0) {
    throw new Error('an actor id is a non-empty string');
  }
  const src = resolveCharacterSource(table);
  const h = fnv1a32(actorId);
  const pick = name => {
    const { from, shift } = src.selector.picks[name];
    const rows = src[from];
    return rows[(h >>> shift) % rows.length];
  };
  const b = src.blink;
  const intervalFrac = ((h >>> 2) & 0xff) / 255;
  const phaseFrac = ((h >>> 10) & 0xff) / 255;
  return {
    actor: actorId,
    hash: h.toString(16).padStart(8, '0'),
    hashU32: h,
    backdrop: pick('backdrop'),
    head: pick('head'),
    topper: pick('topper'),
    eyewear: pick('eyewear'),
    blush: pick('blush'),
    brows: pick('brows'),
    blink: {
      first_sec: Number((phaseFrac * b.phase_span_sec).toFixed(4)),
      interval_sec: Number((b.interval_min_sec + intervalFrac * b.interval_span_sec).toFixed(4)),
      duration_sec: b.duration_sec,
    },
  };
}

// Staggered natural blink weight in [0, 1] using the shared blink.mjs curve.
export function characterBlinkWeight(traits, t) {
  if (!Number.isFinite(t)) return 0;
  return clamp(blinkWeight(t, traits.blink), 0, 1);
}

function topperBackSvg(topperId, { cx, cy, rx, ry, ink }) {
  if (topperId === 'bob') {
    return `<path d="M${num(cx - rx - 4)} ${num(cy + 14)} Q${num(cx - rx - 6)} ${num(cy - ry - 6)} ${num(cx)} ${num(cy - ry - 9)} Q${num(cx + rx + 6)} ${num(cy - ry - 6)} ${num(cx + rx + 4)} ${num(cy + 14)} L${num(cx + rx - 2)} ${num(cy + 15)} Q${num(cx + rx - 1)} ${num(cy - 6)} ${num(cx)} ${num(cy - ry + 4)} Q${num(cx - rx + 1)} ${num(cy - 6)} ${num(cx - rx + 2)} ${num(cy + 15)} Z" fill="${ink}"/>`;
  }
  if (topperId === 'curls') {
    const puffs = [
      [cx - rx + 1, cy - 8, 10],
      [cx + rx - 1, cy - 8, 10],
      [cx - rx + 6, cy - ry + 2, 11],
      [cx + rx - 6, cy - ry + 2, 11],
      [cx, cy - ry - 3, 12],
    ];
    return puffs.map(([x, y, r]) => `<circle cx="${num(x)}" cy="${num(y)}" r="${num(r)}" fill="${ink}"/>`).join('');
  }
  if (topperId === 'ears') {
    return `<path d="M${num(cx - 21)} ${num(cy - ry + 11)} L${num(cx - 26)} ${num(cy - ry - 11)} Q${num(cx - 17)} ${num(cy - ry - 11)} ${num(cx - 9)} ${num(cy - ry + 3)} Z" fill="${ink}"/>`
      + `<path d="M${num(cx + 21)} ${num(cy - ry + 11)} L${num(cx + 26)} ${num(cy - ry - 11)} Q${num(cx + 17)} ${num(cy - ry - 11)} ${num(cx + 9)} ${num(cy - ry + 3)} Z" fill="${ink}"/>`
      + `<path d="M${num(cx - 19)} ${num(cy - ry + 7)} L${num(cx - 22)} ${num(cy - ry - 5)} L${num(cx - 12)} ${num(cy - ry + 3)} Z" fill="${BLUSH_TONE}" opacity="0.65"/>`
      + `<path d="M${num(cx + 19)} ${num(cy - ry + 7)} L${num(cx + 22)} ${num(cy - ry - 5)} L${num(cx + 12)} ${num(cy - ry + 3)} Z" fill="${BLUSH_TONE}" opacity="0.65"/>`;
  }
  return '';
}

function topperFrontSvg(topperId, { cx, cy, rx, ry, ink, accent }) {
  if (topperId === 'tuft') {
    return `<path d="M${num(cx - 15)} ${num(cy - ry + 5)} Q${num(cx - 6)} ${num(cy - ry - 12)} ${num(cx + 4)} ${num(cy - ry - 3)} Q${num(cx + 10)} ${num(cy - ry - 13)} ${num(cx + 16)} ${num(cy - ry + 2)} Q${num(cx + 4)} ${num(cy - ry + 8)} ${num(cx - 15)} ${num(cy - ry + 5)} Z" fill="${ink}"/>`;
  }
  if (topperId === 'bob') {
    return `<path d="M${num(cx - rx + 1)} ${num(cy - 8)} Q${num(cx - 6)} ${num(cy - ry + 6)} ${num(cx + rx - 1)} ${num(cy - 12)} Q${num(cx + rx - 3)} ${num(cy - ry - 5)} ${num(cx)} ${num(cy - ry - 7)} Q${num(cx - rx + 3)} ${num(cy - ry - 5)} ${num(cx - rx + 1)} ${num(cy - 8)} Z" fill="${ink}"/>`;
  }
  if (topperId === 'beanie') {
    const brimY = cy - ry + 9;
    return `<circle cx="${num(cx)}" cy="${num(cy - ry - 10)}" r="5" fill="${accent}" stroke="${ink}" stroke-width="2.4"/>`
      + `<path d="M${num(cx - rx - 1)} ${num(brimY)} Q${num(cx - rx + 2)} ${num(cy - ry - 11)} ${num(cx)} ${num(cy - ry - 10)} Q${num(cx + rx - 2)} ${num(cy - ry - 11)} ${num(cx + rx + 1)} ${num(brimY)} Z" fill="${accent}" stroke="${ink}" stroke-width="2.4" stroke-linejoin="round"/>`
      + `<rect x="${num(cx - rx - 2)}" y="${num(brimY - 4)}" width="${num((rx + 2) * 2)}" height="8" rx="4" fill="${accent}" stroke="${ink}" stroke-width="2.4"/>`;
  }
  if (topperId === 'cap') {
    const brimY = cy - ry + 8;
    return `<path d="M${num(cx - rx)} ${num(brimY)} Q${num(cx - rx + 3)} ${num(cy - ry - 11)} ${num(cx)} ${num(cy - ry - 10)} Q${num(cx + rx - 3)} ${num(cy - ry - 11)} ${num(cx + rx)} ${num(brimY)} Z" fill="${accent}" stroke="${ink}" stroke-width="2.4" stroke-linejoin="round"/>`
      + `<path d="M${num(cx - rx - 2)} ${num(brimY)} Q${num(cx + 6)} ${num(brimY - 3)} ${num(cx + rx + 11)} ${num(brimY + 1.5)} Q${num(cx + 8)} ${num(brimY + 5)} ${num(cx - rx - 1)} ${num(brimY + 2)} Z" fill="${ink}"/>`;
  }
  if (topperId === 'curls') {
    return `<circle cx="${num(cx - 10)}" cy="${num(cy - ry + 2)}" r="7.5" fill="${ink}"/>`
      + `<circle cx="${num(cx + 2)}" cy="${num(cy - ry)}" r="8" fill="${ink}"/>`
      + `<circle cx="${num(cx + 13)}" cy="${num(cy - ry + 3)}" r="7" fill="${ink}"/>`;
  }
  if (topperId === 'ears') {
    return `<path d="M${num(cx - 7)} ${num(cy - ry + 4)} Q${num(cx)} ${num(cy - ry - 5)} ${num(cx + 8)} ${num(cy - ry + 4)} Q${num(cx)} ${num(cy - ry + 6)} ${num(cx - 7)} ${num(cy - ry + 4)} Z" fill="${ink}"/>`;
  }
  return '';
}

function eyewearSvg(eyewearId, { leftX, rightX, eyeY, ink }) {
  if (eyewearId === 'round') {
    return `<g data-eyewear="round" fill="none" stroke="${ink}" stroke-width="2.2" stroke-linecap="round">`
      + `<circle cx="${num(leftX)}" cy="${num(eyeY)}" r="7.8"/>`
      + `<circle cx="${num(rightX)}" cy="${num(eyeY)}" r="7.8"/>`
      + `<path d="M${num(leftX + 7.8)} ${num(eyeY)} Q${num((leftX + rightX) / 2)} ${num(eyeY - 2.2)} ${num(rightX - 7.8)} ${num(eyeY)}"/>`
      + '</g>';
  }
  if (eyewearId === 'square') {
    return `<g data-eyewear="square" fill="none" stroke="${ink}" stroke-width="2.2" stroke-linejoin="round">`
      + `<rect x="${num(leftX - 8.2)}" y="${num(eyeY - 6.8)}" width="16.4" height="13.6" rx="3.2"/>`
      + `<rect x="${num(rightX - 8.2)}" y="${num(eyeY - 6.8)}" width="16.4" height="13.6" rx="3.2"/>`
      + `<line x1="${num(leftX + 8.2)}" y1="${num(eyeY)}" x2="${num(rightX - 8.2)}" y2="${num(eyeY)}"/>`
      + '</g>';
  }
  return '';
}

function blushSvg(blushId, { cx, eyeY, ink }) {
  const y = eyeY + 8.5;
  if (blushId === 'rosy') {
    return `<g data-blush="rosy" fill="${BLUSH_TONE}" opacity="0.48">`
      + `<ellipse cx="${num(cx - 17.5)}" cy="${num(y)}" rx="4.4" ry="2.6"/>`
      + `<ellipse cx="${num(cx + 17.5)}" cy="${num(y)}" rx="4.4" ry="2.6"/>`
      + '</g>';
  }
  if (blushId === 'freckles') {
    const dots = [
      [cx - 19, y - 0.8], [cx - 16, y + 1.2], [cx - 13.5, y - 0.6],
      [cx + 19, y - 0.8], [cx + 16, y + 1.2], [cx + 13.5, y - 0.6],
    ];
    return `<g data-blush="freckles" fill="${ink}" opacity="0.34">`
      + dots.map(([x, py]) => `<circle cx="${num(x)}" cy="${num(py)}" r="1.0"/>`).join('')
      + '</g>';
  }
  return '';
}

// One Notion-style illustrated character frame as a crisp standalone SVG string.
// Accepts { actorId, table, traits, width, height, lookX, lookY, blink, t, mouthOpen, emotion, theme, speaking }.
export function characterSvg({
  actorId,
  table,
  traits: givenTraits,
  width = 64,
  height = 64,
  lookX = 0,
  lookY = 0,
  blink,
  t,
  mouthOpen = 0,
  emotion = 'neutral',
  theme = 'light',
  speaking = false,
} = {}) {
  const traits = givenTraits ?? resolveCharacterTraits(actorId, table);
  const gx = clamp(Number.isFinite(lookX) ? lookX : 0, -1, 1);
  const gy = clamp(Number.isFinite(lookY) ? lookY : 0, -1, 1);
  const blinkVal = Number.isFinite(blink)
    ? clamp(blink, 0, 1)
    : (Number.isFinite(t) ? characterBlinkWeight(traits, t) : 0);
  const open = clamp(Number.isFinite(mouthOpen) ? mouthOpen : 0, 0, 1);

  const isDark = theme === 'dark';
  const bgHex = isDark ? traits.backdrop.dark_hex : traits.backdrop.light_hex;
  const accent = traits.backdrop.accent_hex;
  const paper = isDark ? PAPER_DARK : PAPER_LIGHT;
  const ink = CHARCOAL;
  const clipId = `char-clip-${traits.hash}`;

  const cx = 50;
  const cy = 56;
  const { rx, ry, chin } = traits.head;
  const leftEyeX = cx - 9.8;
  const rightEyeX = cx + 9.8;
  const eyeY = cy - 1.5;

  const pupilDx = gx * 3.1;
  const pupilDy = gy * 2.3;
  const eyeSquash = Math.max(0.08, 1 - blinkVal);
  const eyeScaleY = eyeSquash * (emotion === 'surprised' ? 1.15 : emotion === 'relaxed' ? 0.85 : 1);

  const eyes = blinkVal >= 0.78
    ? `<g data-eyes="closed" fill="none" stroke="${ink}" stroke-width="2.6" stroke-linecap="round">`
      + `<path d="M${num(leftEyeX - 4.2)} ${num(eyeY + 0.5)} Q${num(leftEyeX)} ${num(eyeY + 3.8)} ${num(leftEyeX + 4.2)} ${num(eyeY + 0.5)}"/>`
      + `<path d="M${num(rightEyeX - 4.2)} ${num(eyeY + 0.5)} Q${num(rightEyeX)} ${num(eyeY + 3.8)} ${num(rightEyeX + 4.2)} ${num(eyeY + 0.5)}"/>`
      + '</g>'
    : `<g data-eyes="open" data-look-x="${num(gx)}" data-look-y="${num(gy)}">`
      + [leftEyeX, rightEyeX].map(ex => {
        const px = ex + pupilDx;
        const py = eyeY + pupilDy;
        const pr = 3.2;
        const catchlight = blinkVal < 0.45
          ? `<circle cx="${num(px - 1.0)}" cy="${num(py - 1.0 * eyeScaleY)}" r="1.05" fill="#ffffff"/>`
          : '';
        return `<ellipse cx="${num(ex)}" cy="${num(eyeY)}" rx="5.2" ry="${num(5.4 * eyeScaleY)}" fill="#ffffff" stroke="${ink}" stroke-width="1.5"/>`
          + `<ellipse data-pupil="true" cx="${num(px)}" cy="${num(py)}" rx="${num(pr)}" ry="${num(Math.max(0.7, pr * eyeScaleY))}" fill="${ink}"/>`
          + catchlight;
      }).join('')
      + '</g>';

  const browLift = (emotion === 'surprised' ? -2.2 : emotion === 'happy' ? -0.9 : 0) + gy * 1.1;
  const angryTilt = emotion === 'angry' ? 2.2 : emotion === 'sad' ? -1.8 : 0;
  const browBaseY = eyeY - 9.2 + browLift;
  const leftCuriousLift = traits.brows.id === 'curious' ? -1.5 : 0;
  const browArch = traits.brows.id === 'straight' ? 0 : -2.0;
  const brows = `<g data-brows="${traits.brows.id}" fill="none" stroke="${ink}" stroke-width="2.2" stroke-linecap="round">`
    + `<path d="M${num(leftEyeX - 5.2)} ${num(browBaseY - angryTilt + leftCuriousLift)} Q${num(leftEyeX)} ${num(browBaseY + browArch + leftCuriousLift)} ${num(leftEyeX + 4.6)} ${num(browBaseY + angryTilt + leftCuriousLift)}"/>`
    + `<path d="M${num(rightEyeX - 4.6)} ${num(browBaseY + angryTilt)} Q${num(rightEyeX)} ${num(browBaseY + browArch)} ${num(rightEyeX + 5.2)} ${num(browBaseY - angryTilt)}"/>`
    + '</g>';

  const mouthY = cy + 12.2;
  const smileCurve = emotion === 'happy' ? 5.6
    : emotion === 'relaxed' ? 4.0
    : emotion === 'sad' ? -3.4
    : emotion === 'angry' ? -2.4
    : emotion === 'surprised' ? 0.5
    : 3.4;

  const mouth = open > 0.05
    ? `<g data-mouth="speaking" data-mouth-open="${num(open)}">`
      + `<ellipse cx="${num(cx)}" cy="${num(mouthY)}" rx="${num(4.2 + 2.6 * open)}" ry="${num(1.8 + 5.6 * open)}" fill="${ink}"/>`
      + (open > 0.45 ? `<ellipse cx="${num(cx)}" cy="${num(mouthY + 2.4 * open)}" rx="${num(2.6 + 1.0 * open)}" ry="${num(1.2 + 1.4 * open)}" fill="${TONGUE_TONE}"/>` : '')
      + '</g>'
    : `<path data-mouth="rest" d="M${num(cx - 6.4)} ${num(mouthY)} Q${num(cx)} ${num(mouthY + smileCurve)} ${num(cx + 6.4)} ${num(mouthY)}" fill="none" stroke="${ink}" stroke-width="2.4" stroke-linecap="round"/>`;

  const sideEars = (traits.topper.id === 'bob' || traits.topper.id === 'curls')
    ? ''
    : `<circle cx="${num(cx - rx + 1)}" cy="${num(cy + 2)}" r="4.6" fill="${paper}" stroke="${ink}" stroke-width="2.3"/>`
      + `<circle cx="${num(cx + rx - 1)}" cy="${num(cy + 2)}" r="4.6" fill="${paper}" stroke="${ink}" stroke-width="2.3"/>`;

  const headPath = `M${num(cx - rx)} ${num(cy - 2)} `
    + `C${num(cx - rx)} ${num(cy - ry - 1)}, ${num(cx + rx)} ${num(cy - ry - 1)}, ${num(cx + rx)} ${num(cy - 2)} `
    + `C${num(cx + rx)} ${num(cy + ry - chin)}, ${num(cx + rx * 0.55)} ${num(cy + ry + chin * 0.4)}, ${num(cx)} ${num(cy + ry + chin * 0.4)} `
    + `C${num(cx - rx * 0.55)} ${num(cy + ry + chin * 0.4)}, ${num(cx - rx)} ${num(cy + ry - chin)}, ${num(cx - rx)} ${num(cy - 2)} Z`;

  const shoulders = `<path d="M${num(cx - 29)} 98 Q${num(cx - 24)} 82 ${num(cx)} 82 Q${num(cx + 24)} 82 ${num(cx + 29)} 98 Z" fill="${accent}" stroke="${ink}" stroke-width="2.4"/>`;
  const speakingHalo = speaking
    ? `<circle data-speaking="true" cx="50" cy="50" r="47.5" fill="none" stroke="${accent}" stroke-width="3.2" opacity="0.85"/>`
    : `<circle cx="50" cy="50" r="47.5" fill="none" stroke="${ink}" stroke-width="1.6" opacity="${isDark ? '0.28' : '0.16'}"/>`;

  return `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 100 100" data-actor="${traits.hash}" data-topper="${traits.topper.id}" data-backdrop="${traits.backdrop.id}">`
    + `<defs><clipPath id="${clipId}"><circle cx="50" cy="50" r="47.5"/></clipPath></defs>`
    + `<circle cx="50" cy="50" r="47.5" fill="${bgHex}"/>`
    + `<g clip-path="url(#${clipId})">`
    + shoulders
    + topperBackSvg(traits.topper.id, { cx, cy, rx, ry, ink })
    + sideEars
    + `<path d="${headPath}" fill="${paper}" stroke="${ink}" stroke-width="2.5" stroke-linejoin="round"/>`
    + blushSvg(traits.blush.id, { cx, eyeY, ink })
    + eyes
    + brows
    + eyewearSvg(traits.eyewear.id, { leftX: leftEyeX, rightX: rightEyeX, eyeY, ink })
    + mouth
    + topperFrontSvg(traits.topper.id, { cx, cy, rx, ry, ink, accent })
    + '</g>'
    + speakingHalo
    + '</svg>';
}

function resolveGlobsSource(table) {
  if (!table) return DEFAULT_GLOBS_TABLE;
  return table.globs ?? table;
}

// Deterministic Kliourr Globs avatar resolution (style: "globs") for any actor id.
export function resolveGlobTraits(actorId, table, { glob, emotion, color } = {}) {
  if (typeof actorId !== 'string' || actorId.trim().length === 0) {
    throw new Error('an actor id is a non-empty string');
  }
  const src = resolveGlobsSource(table);
  const h = fnv1a32(actorId);
  const { from, shift } = src.selector.picks.body;
  const bodies = src[from];
  const chosenGlob = glob ?? bodies[(h >>> shift) % bodies.length];
  if (!src.bodies.includes(chosenGlob)) {
    throw new Error(`glob "${chosenGlob}" is not in globs.bodies (${src.bodies.join(', ')})`);
  }
  const chosenEmotion = emotion ?? src.default_emotion;
  if (!src.emotions.includes(chosenEmotion)) {
    throw new Error(`emotion "${chosenEmotion}" is not supported by globs (${src.emotions.join(', ')})`);
  }
  if (color !== undefined && color !== null && !HEX.test(color)) {
    throw new Error(`globs color "${color}" is not a #rrggbb hex`);
  }
  return {
    style: 'globs',
    actor: actorId,
    hash: h.toString(16).padStart(8, '0'),
    hashU32: h,
    glob: chosenGlob,
    emotion: chosenEmotion,
    color: color ?? null,
    engine: src.engine,
    svgPath: src.svg_files[chosenEmotion],
    features: src.features,
  };
}

// First-class selectable avatar style router ("illustrated-character" | "globs").
export function resolveAvatarStyle(actorId, { style = 'illustrated-character', table, glob, emotion, color } = {}) {
  if (style === 'globs') {
    return resolveGlobTraits(actorId, table, { glob, emotion, color });
  }
  if (style === 'illustrated-character') {
    return {
      style: 'illustrated-character',
      ...resolveCharacterTraits(actorId, table),
    };
  }
  throw new Error(`avatar style "${style}" is not registered (styles: ${AVATAR_STYLES.join(', ')})`);
}
