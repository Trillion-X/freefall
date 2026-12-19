/**
 * Globs by Kliourr — avatars that say everything with two eyes.
 *
 * One file, no dependencies. Use it three ways:
 *
 *   HTML:       <script type="module">
 *                 import { defineGlobElement } from "./globs.js";
 *                 defineGlobElement();
 *               </script>
 *               <kl-glob name="nimbus" emotion="happy"></kl-glob>
 *
 *   Any JS:     const glob = createGlob(document.querySelector("#avatar"), { glob: "mint" });
 *               glob.setEmotion("love"); glob.react("surprised"); glob.blink();
 *
 *   Frameworks: the Glob.tsx / Glob.vue / Glob.svelte wrappers next to this file.
 *
 * Options: glob (id or a custom body), emotion, follow ("cursor" | "none" | element | selector),
 * blink, breathe, press, still, label. Emotions: neutral, happy, laughing, love, wink, surprised, confused, suspicious, sleepy, sad, worried, angry.
 *
 * Generated from src/globs by scripts/build-glob-kit.mjs.
 */

const __emotions = (() => {
  /**
   * The Globs emotion spec — the one place every expression is defined.
   *
   * A glob's face is only two eyes, and each eye is one clean shape: a capsule (a line with round
   * ends) that can be long or short, thick or thin, upright or tilted, straight or bent, or melt
   * into a heart. Every emotion is just a setting of that one shape, so moving between any two
   * emotions is one continuous morph — a pill bends into a smile, thins into a sleepy line,
   * swells into a dot — with nothing cut, clipped or swapped. Every glob renders the same numbers.
   *
   * ── The rig ──────────────────────────────────────────────────────────────────────────────────
   * Units are relative to the glob's eye unit `r`, so the spec is size-independent. Numbers are
   * for the right eye (viewer's right); the left eye is its mirror image, so a tilt or a bend
   * always points the same way relative to the other eye.
   *
   *   Eye
   *     length   Length of the capsule's centre line, in r. 0 makes a round dot.
   *     thick    Thickness (the width of a pill, the weight of a line), in r.
   *     angle    Direction of the centre line, in degrees: 90 is upright, 0 is level. Positive
   *              tilts of a level line drop its outer end (its inner end rises: sad); negative
   *              drop its inner end (angry).
   *     bend     How far the centre line arches, -1…1. On a level line, > 0 arches up (^) and
   *              < 0 sags (‿). On an upright line, < 0 points toward the other eye (> <).
   *     heart    0–1 morph from the capsule into a heart.
   *     dx, dy   Nudge from the eye's resting place, in r (dy > 0 is lower).
   *     look     Resting glance, x and y in -1…1 of the eye's travel. The whole eye moves; the
   *              cursor adds to this, softly clamped so eyes stay on the face.
   *
   *   Face
   *     spacing  Distance between the eyes, as a multiple of the glob's base spacing.
   *     y        Lift or drop of both eyes, in r.
   *     roll     Tilt of the eye pair, in degrees (a head-tilt).
   *     gaze     How strongly the eyes follow the cursor, 0–1.
   *     bob      How hard the whole glob jiggles while live (laughter). Exports are drawn at rest.
   *
   *   Blink and body (live only)
   *     rate     Blink frequency, as a multiple of the default (one every ~2.5–6 s).
   *     speed    Blink speed, as a multiple of the default (~260 ms close-and-open).
   *     kick     The body's reaction on arriving at this emotion: <0 springs up and stretches
   *              (delight, surprise), >0 sinks and squashes (sadness, weariness).
   *
   * ── How an emotion is judged ─────────────────────────────────────────────────────────────────
   * Each entry's `criteria` says what must read at a glance. An emotion passes only if it reads
   * at 48 px, no two emotions look alike, it reads the same with the cursor anywhere, the morph
   * into it from any other emotion stays a clean single shape all the way, and it never relies on
   * colour, a mouth, brows or props.
   */
  const EMOTION_IDS = [
      "neutral",
      "happy",
      "laughing",
      "love",
      "wink",
      "surprised",
      "confused",
      "suspicious",
      "sleepy",
      "sad",
      "worried",
      "angry",
  ];
  /** The resting eye: an upright pill. */
  const BASE_EYE = { length: 0.9, thick: 0.64, angle: 90, bend: 0, heart: 0, dx: 0, dy: 0, look: { x: 0, y: 0 } };
  const BASE_FACE = { spacing: 1, y: 0, roll: 0, gaze: 1, bob: 0 };
  const BASE_BLINK = { rate: 1, speed: 1, kick: -0.3 };
  const eye = (d = {}) => ({ ...BASE_EYE, ...d, look: { ...BASE_EYE.look, ...d.look } });
  function emotion(id, label, criteria, spec) {
      const merge = (side) => ({ ...spec.both, ...side, look: { ...spec.both?.look, ...side?.look } });
      return {
          id,
          label,
          criteria,
          face: { ...BASE_FACE, ...spec.face },
          left: eye(merge(spec.left)),
          right: eye(merge(spec.right)),
          blink: { ...BASE_BLINK, ...spec.blink },
      };
  }
  // The shared closed-eye arc (^), used by happy and wink.
  const SMILE = { angle: 0, length: 1, thick: 0.26, bend: 0.62, dy: 0.06 };
  const EMOTIONS = {
      neutral: emotion("neutral", "Neutral", "Two upright pills looking straight out. Calm and attentive, not blank.", {}),
      happy: emotion("happy", "Happy", "Both eyes closed into soft upward arches (^ ^): smiling eyes.", {
          both: SMILE,
          face: { y: -0.05, gaze: 0.6 },
          blink: { rate: 0, kick: -0.8 },
      }),
      laughing: emotion("laughing", "Laughing", "Both eyes squeezed into chevrons pointing at each other (> <), and the whole glob shakes.", {
          both: { angle: 90, length: 1, thick: 0.26, bend: -1 },
          face: { spacing: 1.04, y: -0.03, bob: 0.05, gaze: 0.4 },
          blink: { rate: 0, kick: -1 },
      }),
      love: emotion("love", "Love", "Both eyes become hearts. Warm, open, never closed.", {
          both: { heart: 1, dy: -0.02 },
          blink: { rate: 0.6, speed: 0.8, kick: -0.7 },
      }),
      wink: emotion("wink", "Wink", "Left eye an open pill, right eye closed into an upward arch (^), with a small head-tilt.", {
          right: SMILE,
          face: { roll: -5 },
          blink: { rate: 0, kick: -0.6 },
      }),
      surprised: emotion("surprised", "Surprised", "The pills round out into big dots, spread apart and lifted.", {
          both: { length: 0, thick: 1.02 },
          face: { spacing: 1.06, y: -0.1 },
          blink: { rate: 0.3, kick: -1.2 },
      }),
      confused: emotion("confused", "Confused", "One tall raised pill glancing up, one flat tilted dash lower down, and a head-tilt. Asymmetry is the whole read.", {
          left: { length: 1.1, dy: -0.14, look: { x: -0.2, y: -0.4 } },
          right: { angle: -12, length: 0.72, thick: 0.28, dy: 0.12 },
          face: { roll: -6, gaze: 0.6 },
          blink: { kick: -0.4 },
      }),
      suspicious: emotion("suspicious", "Suspicious", "Both eyes level, short and narrowed, glancing hard to one side. Side-eye, not anger.", {
          both: { angle: 0, length: 0.5, thick: 0.42, look: { x: 0.7 } },
          right: { thick: 0.34 },
          face: { gaze: 0.4 },
          blink: { rate: 0.5, kick: 0.3 },
      }),
      sleepy: emotion("sleepy", "Sleepy", "Both eyes closed into soft sagging lines (‿ ‿), sitting low. Slow, long blinks.", {
          both: { angle: 0, length: 0.96, thick: 0.24, bend: -0.4, dy: 0.12, look: { y: 0.2 } },
          face: { y: 0.04, gaze: 0.3 },
          blink: { rate: 1.2, speed: 0.45, kick: 0.6 },
      }),
      sad: emotion("sad", "Sad", "Short dashes sloping down and away from each other (inner ends high), sitting low and glancing down.", {
          both: { angle: 24, length: 0.62, thick: 0.34, bend: -0.12, dy: 0.14, look: { y: 0.35 } },
          face: { y: 0.04, gaze: 0.7 },
          blink: { speed: 0.75, kick: 0.8 },
      }),
      worried: emotion("worried", "Worried", "Small, short pills leaning in at the top, lifted and glancing up and away. Smaller and higher than sad.", {
          both: { angle: 76, length: 0.36, thick: 0.5, dy: -0.06, look: { x: -0.35, y: -0.4 } },
          face: { spacing: 1.04, gaze: 0.55 },
          blink: { rate: 1.6, speed: 1.3, kick: -0.4 },
      }),
      angry: emotion("angry", "Angry", "Short thick dashes sloping down toward each other (inner ends low), drawn together.", {
          both: { angle: -26, length: 0.62, thick: 0.4, dy: 0.02 },
          face: { spacing: 0.9 },
          blink: { rate: 0.6, kick: 0.5 },
      }),
  };
  const EMOTION_LIST = EMOTION_IDS.map((id) => EMOTIONS[id]);
  function isEmotionId(value) {
      return typeof value === "string" && EMOTION_IDS.includes(value);
  }
  // ── Flat vectors, so poses can be eased and sprung as plain numbers ─────────────────────────────
  const EYE_KEYS = 9;
  const POSE_LENGTH = 5 + EYE_KEYS * 2;
  function writeEye(out, e) {
      out.push(e.length, e.thick, e.angle, e.bend, e.heart, e.dx, e.dy, e.look.x, e.look.y);
  }
  function readEye(v, i) {
      return {
          length: v[i],
          thick: v[i + 1],
          angle: v[i + 2],
          bend: v[i + 3],
          heart: v[i + 4],
          dx: v[i + 5],
          dy: v[i + 6],
          look: { x: v[i + 7], y: v[i + 8] },
      };
  }
  function poseToVector(p) {
      const f = p.face;
      const out = [f.spacing, f.y, f.roll, f.gaze, f.bob];
      writeEye(out, p.left);
      writeEye(out, p.right);
      return out;
  }
  function vectorToPose(v) {
      return {
          face: { spacing: v[0], y: v[1], roll: v[2], gaze: v[3], bob: v[4] },
          left: readEye(v, 5),
          right: readEye(v, 5 + EYE_KEYS),
      };
  }
  return { EMOTION_IDS, BASE_EYE, BASE_FACE, EMOTIONS, EMOTION_LIST, isEmotionId, POSE_LENGTH, poseToVector, vectorToPose };
})();

const __bodies = (() => {
  /**
   * The globs. Each one is pure data: a body and where its eyes sit. The eyes come from the shared
   * rig in `emotions.ts`, so a new glob is just a new entry here.
   *
   * Coordinates are in a 256 × 256 box.
   *
   * ── Rule 0: the dead rule (permanent) ────────────────────────────────────────────────────────
   * Every glob has the same two eyes and the same emotions. Globs differ only in their body — its
   * shape, in one flat colour. A glob never adds, removes, restyles, recolours, resizes or reshapes
   * its eyes, never adds a face feature, and never overrides an emotion: every glob's eyes are black
   * (`INK`), the same size and the same distance apart (face r = 24, d = 54). Where the eyes sit
   * (face x, y) is the only eye property a glob sets. This rule does not change. Enforced by
   * scripts/tests/globs.test.mjs, which fails if any glob's eyes differ from the others'.
   *
   * ── One colour (permanent) ───────────────────────────────────────────────────────────────────
   * A glob is monochrome: one flat colour for the body and every part — no gradients, no second
   * colour, no markings, no patches. People recolour a glob (`paint`) and the whole body changes;
   * a colour too dark for the black eyes is lifted to the nearest tint that keeps them legible.
   *
   * ── The glob checklist ───────────────────────────────────────────────────────────────────────
   * Every glob must also pass all of these before it ships. [test] items are enforced by
   * scripts/tests/globs.test.mjs (and the kit by globs-kit.test.mjs); [review] items are checked by
   * eye on the rendered sheet (full size and 48 px), in the running gallery, and with motion
   * measured in headless Chrome, every time a glob is added or changed.
   *
   * Body
   *  1. [test]   No background. Only the glob paints.
   *  2. [test]   One flat colour for the body and its parts: no gradients, second colours,
   *              markings, patches, filters, blur, masks or images.
   *  3. [test]   Measurable shapes: circles, ellipses, rounded rects, hulls, blobs, or one closed
   *              path of absolute M/L/C/Q/Z commands. A depth body is a single outline.
   *  4. [test]   Sits on the shared baseline: its lowest point at y = 220, so every glob lands on
   *              its card the same way.
   *  5. [test]   Centred: the silhouette's middle within 4 of x = 128, and inside the box with
   *              room to squash, stretch and lean (x 16–240, top ≥ 32).
   *  6. [review] A silhouette of its own, and smooth: every join soft (a `hull` for rounded
   *              polygons, a `blob` for melted shapes, tangent-continuous curves for anything
   *              else). No kinks, pinched waists or lumps. Simple enough to draw from memory.
   *              Follow the reference the user gives, in our own proportions and colours.
   *  7. [test]   A colour of its own: its hue at least 25° from every other coloured glob, or
   *              clearly lighter or darker (near-grey bodies are exempt).
   *
   * Face
   *  8. [test]   Rule 0: the same black eyes as every other glob.
   *  9. [test]   The black eyes have at least 3:1 contrast on the body (WCAG's bar for graphics),
   *              and on every colour in the recolour palette.
   * 10. [test]   Eyes stay fully on the body, with a margin, in every emotion and at
   *              every glance extreme, including hearts and head-tilts.
   * 11. [test]   The face sits on the centre line (face x within 8 of the body's middle), so the
   *              body leans and squashes around it evenly.
   * 12. [review] Eyes sit on the body's broad, calm area, at a size that suits it (r is the knob).
   *
   * Character and motion
   * 13. [review] It reads as one clean colour with nothing on it but the eyes, in its own colour
   *              and in every palette colour.
   * 14. [review] A characteristic of its own — its silhouette — so it is more than a recolour.
   * 15. [test]   Parts sway gently (0–12), pivot at least 8 inside the body, and keep their join
   *              covered at their fullest swing.
   * 16. [review] All twelve emotions read at a glance on this body, and no two look alike at 48 px.
   * 17. [review] Live: eyes lead the cursor and the body follows; it breathes, squishes on press,
   *              blinks, and morphs between emotions as one clean shape at 60 fps.
   *
   * Delivery
   * 18. [test]   Exports in every emotion as valid standalone SVG, transparent 1024 px PNG and ZIP.
   * 19. [review] In the gallery its card looks right beside the others: bottom-aligned and cropped
   *              cleanly by the card's curve; the card opens and closes smoothly.
   * 20. [test]   A short, original one-word name and a unique id.
   * 21. [test]   Ships in the developer kit: rebuild it (node scripts/build-glob-kit.mjs) so
   *              globs.js carries it, and its name appears in the kit README and types.
   *
   * One family
   * 22. [test]   The same visual weight as the rest: its silhouette (body and parts) covers
   *              15,500–21,000 square units, so no glob looks shrunken or swollen beside the others.
   * 23. [review] Designed, not assembled: built deliberately (tangent hulls with inward notches,
   *              fitted to a reference where there is one), judged large with its construction
   *              shown and again at 48 px, side by side with the whole set, before it ships. It has
   *              to stand up in a top-tier product, not just exist.
   */
  /** Every glob's eyes: black, always (rule 0). */
  const INK = "#0a0a0a";
  /** Lowest contrast the black eyes may have on a body (WCAG's bar for graphics). */
  const MIN_CONTRAST = 3;
  const channel = (v) => (v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4);
  const rgb = (hex) => [1, 3, 5].map((i) => parseInt(hex.slice(i, i + 2), 16) / 255);
  const luminance = (hex) => {
      const [r, g, b] = rgb(hex).map(channel);
      return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  };
  /** WCAG contrast ratio of two #rrggbb colours. */
  function contrast(a, b) {
      const [x, y] = [luminance(a), luminance(b)].sort((m, n) => n - m);
      return (x + 0.05) / (y + 0.05);
  }
  /** Normalises any #rgb / #rrggbb string to lower-case #rrggbb, or null if it isn't one. */
  function hexColor(value) {
      const m = /^#?([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(String(value ?? "").trim());
      if (!m)
          return null;
      const h = m[1].length === 3 ? m[1].replace(/./g, (c) => c + c) : m[1];
      return `#${h.toLowerCase()}`;
  }
  /**
   * A colour the black eyes stay legible on: the colour itself when it already clears 3:1,
   * otherwise the nearest lighter tint of it that does.
   */
  function legible(color) {
      const hex = hexColor(color) ?? GLOBS[0].body.color;
      if (contrast(INK, hex) >= MIN_CONTRAST)
          return hex;
      const [r, g, b] = rgb(hex);
      for (let t = 0.02; t <= 1; t += 0.02) {
          const mix = [r, g, b].map((v) => Math.round((v + (1 - v) * t) * 255).toString(16).padStart(2, "0"));
          const out = `#${mix.join("")}`;
          if (contrast(INK, out) >= MIN_CONTRAST)
              return out;
      }
      return "#ffffff";
  }
  /** The glob in another colour (one flat colour, kept legible). The shape is untouched. */
  function paint(glob, color) {
      const hex = color ? legible(color) : null;
      if (!hex || hex === glob.body.color)
          return glob;
      return { ...glob, body: { ...glob.body, color: hex } };
  }
  /** Colours offered when someone recolours a glob. Every one keeps black eyes legible. */
  const PALETTE = ["#ff6a1a", "#ff4f5e", "#ff7ab6", "#b08cff", "#4c9bff", "#2cc7d6", "#34c77b", "#b6e34a", "#ffd23f", "#ffc79e", "#c9ced6"];
  /** Where every glob's body rests. */
  const BASELINE = 220;
  const GLOBS = [
      {
          // A cloud: a flat base with round ends and three bumps rising to the top, a soft dip resting on
          // each pair of neighbours.
          id: "nimbus",
          name: "Nimbus",
          body: { shape: [{ hull: [[74, 188, 32], [44, 155.8, 12, -1], [90, 142, 36], [89.2, 94, 12, -1], [140, 122, 46], [195.8, 106.1, 12, -1], [182, 150, 34], [217.6, 172.3, 8, -1], [184, 190, 30]] }], color: "#ff6a1a" },
          face: { x: 128, y: 162, r: 24, d: 54 },
      },
      {
          // A drop, its tip leaning to one side.
          id: "drip",
          name: "Drip",
          body: { shape: [{ hull: [[153.6, 52.2, 15.1], [128, 150.1, 69.9]] }], color: "#8e939b" },
          face: { x: 121, y: 150.1, r: 24, d: 54 },
      },
      {
          // A soft triangle: three round corners joined by straight sides.
          id: "peak",
          name: "Peak",
          body: { shape: [{ hull: [[128, 82.4, 22.3], [191.2, 195.8, 24.2], [64.8, 195.8, 24.2]] }], color: "#3d8bff" },
          face: { x: 128, y: 169.8, r: 24, d: 54 },
      },
      {
          // A perfect circle.
          id: "orb",
          name: "Orb",
          body: { shape: [{ circle: [128, 148, 72] }], color: "#8c6cff" },
          face: { x: 128, y: 142, r: 24, d: 54 },
      },
      {
          // A wide pill, like a lozenge.
          id: "pill",
          name: "Pill",
          body: { shape: [{ rect: [28.6, 118.3, 198.9, 101.7, 50.8] }], color: "#1fbf6a" },
          face: { x: 128, y: 167, r: 24, d: 54 },
      },
      {
          // Four equal round lobes, a soft dip resting between each pair.
          id: "clover",
          name: "Clover",
          body: { shape: [{ hull: [[96, 118, 38], [128, 77, 14, -1], [160, 118, 38], [201, 150, 14, -1], [160, 182, 38], [128, 223, 14, -1], [96, 182, 38], [55, 150, 14, -1]] }], color: "#a8ecc8" },
          face: { x: 128, y: 150, r: 24, d: 54 },
      },
      {
          // A hexagon with round corners.
          id: "hex",
          name: "Hex",
          body: { shape: [{ hull: [[194.4, 147.5, 14.9], [161.2, 205.1, 14.9], [94.8, 205.1, 14.9], [61.6, 147.5, 14.9], [94.8, 90, 14.9], [161.2, 90, 14.9]] }], color: "#ffd21f" },
          face: { x: 128, y: 150.3, r: 24, d: 54 },
      },
      {
          // A bean: two round lobes, the right a little bigger, with a soft dip resting on both.
          id: "ember",
          name: "Ember",
          body: { shape: [{ hull: [[88, 170, 50], [116.7, 97.5, 28, -1], [168, 164, 56]] }], color: "#ef3340" },
          face: { x: 128, y: 162, r: 24, d: 54 },
      },
      {
          // A ghost: a round dome dropping straight to a hem of three round scallops.
          id: "boo",
          name: "Boo",
          body: { shape: [{ hull: [[128, 138, 62], [168, 200, 20], [148, 218.1, 7, -1], [128, 200, 20], [108, 218.1, 7, -1], [88, 200, 20]] }], color: "#e04aa8" },
          face: { x: 128, y: 150, r: 24, d: 54 },
      },
      {
          // A rounded square.
          id: "tile",
          name: "Tile",
          body: { shape: [{ rect: [56, 76, 144, 144, 44] }], color: "#1fb5c6" },
          face: { x: 128, y: 146, r: 24, d: 54 },
      },
      {
          // A leaf-heart: two round lobes, the right a touch fuller, a soft dip between them and a round
          // point below.
          id: "lime",
          name: "Lime",
          body: { shape: [{ hull: [[90, 120.4, 42.4], [122.6, 75.9, 12.7, -1], [166, 116.3, 46.6], [144, 203, 17]] }], color: "#a9dc3f" },
          face: { x: 126, y: 136, r: 24, d: 54 },
      },
      {
          // A bear cub: a round head and two round ears, with a soft dip on both sides of every ear.
          id: "cub",
          name: "Cub",
          body: { shape: [{ hull: [[74, 96, 26], [105.6, 83.5, 8, -1], [128, 154, 66], [150.4, 83.5, 8, -1], [182, 96, 26], [196.8, 126.6, 8, -1], [128, 154, 66], [59.2, 126.6, 8, -1]] }], color: "#c86ae6" },
          face: { x: 128, y: 162, r: 24, d: 54 },
      },
      {
          // A ninja: a round hood with a knotted headband whose two tails trail every move.
          id: "ninja",
          name: "Ninja",
          body: { shape: [{ circle: [112, 148, 72] }], color: "#7d8aa3" },
          parts: [
              {
                  shape: [
                      { circle: [162, 112, 20] },
                      { path: "M160 100 C180 92 198 88 216 92 C206 100 190 108 168 112 Z" },
                      { path: "M162 110 C180 112 196 122 206 136 C192 134 176 126 162 120 Z" },
                  ],
                  pivot: [162, 112],
                  sway: 7,
              },
          ],
          face: { x: 112, y: 149, r: 24, d: 54 },
      },
      {
          // A cat, sitting: a round head with two small rounded-triangle ears (each joined by soft
          // notches) and a tail that curls up beside it and sways.
          id: "kit",
          name: "Kit",
          body: { shape: [{ hull: [[106, 154, 66], [44.9, 115.9, 6, -1], [57.7, 113.5, 7], [49.4, 81.5, 6], [80.4, 96.4, 7], [86.2, 84.8, 6, -1], [106, 154, 66], [125.8, 84.8, 6, -1], [131.6, 96.4, 7], [162.6, 81.5, 6], [154.3, 113.5, 7], [167.1, 115.9, 6, -1]] }], color: "#ffc79e" },
          parts: [{ shape: [{ circle: [144, 196, 15] }, { blob: { circles: [[132, 207, 10.5], [135.7, 207.1, 10.4], [139.3, 207.1, 10.4], [142.8, 206.9, 10.3], [146.2, 206.7, 10.3], [149.5, 206.3, 10.2], [152.6, 205.8, 10.2], [155.7, 205.2, 10.1], [158.6, 204.5, 10.1], [161.4, 203.7, 10], [164.1, 202.8, 9.9], [166.8, 201.8, 9.9], [169.3, 200.7, 9.8], [171.7, 199.5, 9.8], [173.9, 198.3, 9.7], [176.1, 196.9, 9.7], [178.2, 195.5, 9.6], [180.2, 194, 9.6], [182.1, 192.4, 9.5], [183.9, 190.8, 9.4], [185.5, 189.1, 9.4], [187.1, 187.4, 9.3], [188.6, 185.6, 9.3], [190, 183.7, 9.2], [191.2, 181.8, 9.2], [192.4, 179.9, 9.1], [193.5, 177.9, 9.1], [194.5, 175.9, 9], [195.4, 173.8, 8.9], [196.2, 171.7, 8.9], [196.9, 169.6, 8.8], [197.5, 167.5, 8.8], [198.1, 165.3, 8.7], [198.5, 163.1, 8.7], [198.8, 161, 8.6], [199.1, 158.8, 8.6], [199.3, 156.6, 8.5], [199.3, 154.4, 8.4], [199.3, 152.1, 8.4], [199.2, 150, 8.3], [199.1, 147.8, 8.3], [198.8, 145.6, 8.2], [198.4, 143.4, 8.2], [198, 141.3, 8.1], [197.5, 139.2, 8.1], [196.9, 137.1, 8], [196.2, 135, 7.9], [195.5, 133, 7.9], [194.6, 131, 7.8], [193.7, 129, 7.8], [192.7, 127.1, 7.7], [191.7, 125.3, 7.7], [190.5, 123.5, 7.6], [189.3, 121.7, 7.6], [188, 120, 7.5]], smooth: 3 } }], pivot: [144, 196], sway: 3 }],
          face: { x: 106, y: 160, r: 24, d: 54 },
      },
      {
          // A puppy: a round head with soft floppy ears that drop from the top and hang beside it,
          // swinging a little as it moves.
          id: "pup",
          name: "Pup",
          body: { shape: [{ circle: [128, 156, 64] }], color: "#c2b4a6" },
          parts: [
              { shape: [{ hull: [[84, 110, 16], [54, 176, 20]] }], pivot: [90, 116], sway: 5 },
              { shape: [{ hull: [[202, 176, 20], [172, 110, 16]] }], pivot: [166, 116], sway: 5 },
          ],
          face: { x: 128, y: 162, r: 24, d: 54 },
      },
      {
          // An alien: a wide head tapering to a narrow chin, with two antennae that bob.
          id: "zorp",
          name: "Zorp",
          body: { shape: [{ hull: [[128, 118, 70], [128, 198, 22]] }], color: "#5fd35a" },
          parts: [
              { shape: [{ circle: [110, 86, 10] }, { ellipse: [100, 63, 4, 24, -22] }, { circle: [91, 40, 8] }], pivot: [110, 86], sway: 9 },
              { shape: [{ circle: [146, 86, 10] }, { ellipse: [156, 63, 4, 24, 22] }, { circle: [165, 40, 8] }], pivot: [146, 86], sway: 9 },
          ],
          face: { x: 128, y: 124, r: 24, d: 54 },
      },
      {
          // A penguin: an upright egg on two little feet, with tapered flippers that flap as it moves.
          id: "waddle",
          name: "Waddle",
          body: { shape: [{ ellipse: [128, 142, 66, 78] }], color: "#a9d4ff" },
          parts: [
              { shape: [{ ellipse: [104, 214, 16, 6] }], pivot: [104, 210], sway: 0 },
              { shape: [{ ellipse: [152, 214, 16, 6] }], pivot: [152, 210], sway: 0 },
              { shape: [{ hull: [[76, 132, 15], [50, 172, 8]] }], pivot: [78, 134], sway: 8 },
              { shape: [{ hull: [[206, 172, 8], [180, 132, 15]] }], pivot: [178, 134], sway: 8 },
          ],
          face: { x: 128, y: 140, r: 24, d: 54 },
      },
      {
          // A robot: a steel head with a glass screen for eyes, side bolts and an antenna.
          id: "bolt",
          name: "Bolt",
          body: { shape: [{ rect: [56.6, 94, 142.9, 126, 32] }], color: "#c9ced6" },
          parts: [
              { shape: [{ circle: [128, 60.2, 9.4] }, { rect: [125.2, 60.2, 5.6, 43.2, 2.8] }, { circle: [128, 105.3, 16] }], pivot: [128, 105.3], sway: 8 },
              { shape: [{ rect: [45.3, 135.4, 18.8, 33.8, 8.5] }], pivot: [60.3, 152.3], sway: 0 },
              { shape: [{ rect: [191.9, 135.4, 18.8, 33.8, 8.5] }], pivot: [195.7, 152.3], sway: 0 },
          ],
          face: { x: 128, y: 155, r: 24, d: 54 },
      },
      {
          // A bunny: a round head with two long capsule ears, leaning out a little, melted in.
          id: "hop",
          name: "Hop",
          body: { shape: [{ blob: { circles: [[128, 160, 60]], hulls: [[[90, 58, 17], [106, 130, 17]], [[166, 58, 17], [150, 130, 17]]], smooth: 14 } }], color: "#ffc9dd" },
          face: { x: 128, y: 166, r: 24, d: 54 },
      },
      {
          // An imp: a round head with two narrow horns standing up from the crown, leaning out a little,
          // melted in so every join is a soft fillet.
          id: "imp",
          name: "Imp",
          body: {
              shape: [{ blob: { circles: [[128, 152.2, 67.8]], hulls: [[[85.6, 46.2, 3.7], [106.8, 92.8, 8.5], [92, 97, 8.5]], [[164, 97, 8.5], [149.2, 92.8, 8.5], [170.4, 46.2, 3.7]]], smooth: 12.7 } }],
              color: "#f4bdff",
          },
          face: { x: 128, y: 158.5, r: 24, d: 54 },
      },
  ];
  const GLOB_IDS = GLOBS.map((g) => g.id);
  function globById(id) {
      return GLOBS.find((g) => g.id === id);
  }
  return { INK, MIN_CONTRAST, contrast, hexColor, legible, paint, PALETTE, BASELINE, GLOBS, GLOB_IDS, globById };
})();

const __render = (() => {
  /**
   * Draws globs as SVG. One code path serves the live gallery and every download:
   * `eyeAttributes` turns a pose into attribute values for a fixed set of eye elements, the export
   * serialises them into markup, and the live view writes the same values onto the same elements
   * each frame. Nothing here touches the DOM, so it also runs in Node.
   */
  const { INK } = __bodies;
  const { EMOTIONS } = __emotions;
  const TILE = 256;
  /** How far an emotion's own resting glance (thinking looks up) moves the eye, in r. */
  const TRAVEL = { x: 0.38, y: 0.26 };
  const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
  const lerp = (a, b, t) => a + (b - a) * t;
  const n = (v) => Math.round(v * 100) / 100;
  // ── Eyes ───────────────────────────────────────────────────────────────────────────────────────
  const SAMPLES = 48;
  /**
   * A drawn heart, two round lobes and a soft point, in a 2-wide unit box. Sampled evenly by arc
   * length from the cleft, clockwise — the same order the pill is sampled in — so the two morph
   * point for point, with the tip landing exactly opposite the cleft.
   */
  const HEART = (() => {
      const right = [
          [[0, -0.52], [0.12, -0.98], [1, -1.02], [1, -0.34]],
          [[1, -0.34], [1, 0.16], [0.42, 0.52], [0, 0.92]],
      ];
      const bez = ([a, b, c, d], t) => {
          const u = 1 - t;
          return [
              u * u * u * a[0] + 3 * u * u * t * b[0] + 3 * u * t * t * c[0] + t * t * t * d[0],
              u * u * u * a[1] + 3 * u * u * t * b[1] + 3 * u * t * t * c[1] + t * t * t * d[1],
          ];
      };
      const half = [];
      for (const seg of right)
          for (let i = 0; i < 200; i++)
              half.push(bez(seg, i / 200));
      half.push([0, 0.92]);
      // Mirror for the left half, walking from the tip back up to the cleft.
      const line = half.concat(half.slice(0, -1).reverse().slice(0, -1).map(([x, y]) => [-x, y]));
      line.push(line[0]);
      const len = [0];
      for (let i = 1; i < line.length; i++)
          len.push(len[i - 1] + Math.hypot(line[i][0] - line[i - 1][0], line[i][1] - line[i - 1][1]));
      const total = len[len.length - 1];
      const out = [];
      let j = 0;
      for (let i = 0; i < SAMPLES; i++) {
          const want = (i / SAMPLES) * total;
          while (len[j + 1] < want)
              j++;
          const t = (want - len[j]) / (len[j + 1] - len[j] || 1);
          out.push([lerp(line[j][0], line[j + 1][0], t), lerp(line[j][1], line[j + 1][1], t) + 0.04]);
      }
      return out;
  })();
  /**
   * The eye's outline: a capsule — a centre line (a gentle quadratic curve) with a round cap at
   * each end — sampled clockwise into SAMPLES points, so it can melt point for point into the heart.
   * Built in the right eye's frame; `mirror` flips it for the left eye.
   */
  function capsule(e, r, mirror) {
      const L = Math.max(0, e.length) * r, T = Math.max(0.05, e.thick) * r;
      // The bend is capped so the curve never turns tighter than half the thickness: the inner edge
      // can then never fold over itself, whatever two emotions an eye is morphing between.
      const most = L > 1e-6 ? L / (4 * 0.55 * T) : 0;
      const bend = Math.sign(e.bend) * Math.min(Math.abs(clamp(e.bend, -1, 1)), most);
      const h = (bend * L) / 2;
      const a = (e.angle * Math.PI) / 180, ca = Math.cos(a), sa = Math.sin(a);
      // Centre line from (-L/2, 0) to (L/2, 0) through (0, -h); its tangent at s.
      const at = (s) => [-L / 2 + L * s, -2 * h * 2 * s * (1 - s)];
      const tangent = (s) => {
          const dx = L, dy = -4 * h * (1 - 2 * s), l = Math.hypot(dx, dy);
          return l < 1e-6 ? [1, 0] : [dx / l, dy / l];
      };
      const side = (s, k) => {
          const p = at(s), t = tangent(s);
          return [p[0] + t[1] * k * (T / 2), p[1] - t[0] * k * (T / 2)];
      };
      const cap = (s, from, i, n) => {
          const p = at(s), t = tangent(s), base = Math.atan2(-t[0], t[1]) + from, q = base + (Math.PI * (i + 1)) / (n + 1);
          return [p[0] + Math.cos(q) * (T / 2), p[1] + Math.sin(q) * (T / 2)];
      };
      const SIDE = 14, CAP = 10;
      const pts = [];
      for (let i = 0; i < SIDE; i++)
          pts.push(side(i / (SIDE - 1), 1)); // along the top, left to right
      for (let i = 0; i < CAP; i++)
          pts.push(cap(1, 0, i, CAP)); // round the right end
      for (let i = SIDE - 1; i >= 0; i--)
          pts.push(side(i / (SIDE - 1), -1)); // back along the bottom
      for (let i = 0; i < CAP; i++)
          pts.push(cap(0, Math.PI, i, CAP)); // round the left end
      // Turn to the eye's angle, mirror for the left eye (reversing so it still runs clockwise).
      let out = pts.map(([x, y]) => [x * ca - y * sa, x * sa + y * ca]);
      if (mirror)
          out = out.map(([x, y]) => [-x, y]).reverse();
      // Start from the topmost point, as the heart does, so a morph never twists.
      let top = 0;
      out.forEach((p, i) => (p[1] < out[top][1] ? (top = i) : 0));
      return out.slice(top).concat(out.slice(0, top));
  }
  /** The eye outline's samples: the capsule, melted toward the heart by `e.heart`. */
  /** `sx`/`sy` squash the eye about (ax, cy): its centre by default, or an edge kept still. */
  function eyeOutline(cx, cy, e, r, mirror, sx = 1, sy = 1, ax = cx) {
      const heart = clamp(e.heart, 0, 1), size = 0.62 * r;
      return capsule(e, r, mirror).map(([x, y], i) => [ax + (cx + lerp(x, HEART[i][0] * size, heart) - ax) * sx, cy + lerp(y, HEART[i][1] * size, heart) * sy]);
  }
  /** The eye as a smooth closed path: the capsule, melted toward the heart by `e.heart`. */
  function eyeShape(cx, cy, e, r, mirror, sx = 1, sy = 1, ax = cx) {
      const N = SAMPLES;
      const pts = eyeOutline(cx, cy, e, r, mirror, sx, sy, ax);
      // Catmull–Rom through the samples, as cubic Béziers.
      let d = `M${n(pts[0][0])} ${n(pts[0][1])}`;
      for (let i = 0; i < N; i++) {
          const p0 = pts[(i - 1 + N) % N], p1 = pts[i], p2 = pts[(i + 1) % N], p3 = pts[(i + 2) % N];
          d += `C${n(p1[0] + (p2[0] - p0[0]) / 6)} ${n(p1[1] + (p2[1] - p0[1]) / 6)} ${n(p2[0] - (p3[0] - p1[0]) / 6)} ${n(p2[1] - (p3[1] - p1[1]) / 6)} ${n(p2[0])} ${n(p2[1])}`;
      }
      return d + "Z";
  }
  /** Where an eye sits at rest in a frame, before any glance: its centre and its own shape. */
  function restingEye(glob, pose, side) {
      const e = side < 0 ? pose.left : pose.right;
      const f = pose.face, { r } = glob.face;
      const [lx, ly] = [clamp(e.look.x, -1, 1), clamp(e.look.y, -1, 1)];
      return {
          e,
          cx: glob.face.x + (side * glob.face.d * f.spacing) / 2 + side * e.dx * r + lx * TRAVEL.x * r,
          cy: glob.face.y + f.y * r + e.dy * r + ly * TRAVEL.y * r,
      };
  }
  /**
   * The eyes turn as if painted on a ball. As a glance carries them toward one side, the eye
   * leading the turn rounds the rim and narrows (against its outer edge, so it still reaches the
   * body's side), the trailing eye faces you a touch more, widens and draws closer to it; looking
   * up or down shortens both. At rest nothing changes, so every still image and export is exactly
   * as before.
   */
  const TURN = { narrow: 0.36, widen: 0.08, squash: 0.16, converge: 0.12 };
  /**
   * One eye of a face turned by (u, v) (a glance direction scaled by how far it goes), before the
   * glance moves the pair: its centre, its own shape, and how it is squashed (about `ax`, cy).
   */
  function turnedEye(glob, pose, side, u, v) {
      const { e, cx: rx, cy } = restingEye(glob, pose, side);
      const { r } = glob.face, mirror = side < 0;
      const lead = Math.max(0, side * u), trail = Math.max(0, -side * u);
      const sx = 1 - TURN.narrow * lead ** 1.4 + TURN.widen * trail;
      const sy = 1 - TURN.squash * Math.abs(v) ** 1.4;
      const cx = rx - side * ((glob.face.d * pose.face.spacing) / 2) * TURN.converge * trail;
      // The leading eye narrows against its outer edge; the trailing one about its centre.
      const edge = lead > 0 ? side * Math.max(...eyeOutline(cx, cy, e, r, mirror).map(([x]) => side * (x - cx))) : 0;
      return { e, cx, cy, sx, sy, edge, r, mirror };
  }
  function eye(glob, frame, side, glance, turn, out) {
      const { e, cx: tx, cy: ty, sx, sy, edge, r, mirror } = turnedEye(glob, frame.pose, side, turn[0], turn[1]);
      const cx = tx + glance[0], cy = ty + glance[1];
      const key = side < 0 ? "L" : "R";
      // A blink squashes the eye flat about its centre, whatever shape it is in.
      const b = clamp(frame.blink, 0, 1), bs = 1 - 0.88 * b * b * (3 - 2 * b);
      out[`${key}.eye`] = { transform: `matrix(1 0 0 ${n(bs)} 0 ${n(cy * (1 - bs))})` };
      out[`${key}.ink`] = { d: eyeShape(cx, cy, e, r, mirror, sx, sy, cx + edge) };
  }
  /**
   * Attribute values for every animated element, keyed by its `data-r` role.
   * Deterministic: the same glob and frame always produce the same values.
   */
  function eyeAttributes(glob, frame) {
      const out = {};
      out.face = { transform: `rotate(${n(frame.pose.face.roll)} ${glob.face.x} ${glob.face.y})` };
      // Both eyes glance together, as far toward the body's edge as the look asks for.
      const g = clamp(frame.pose.face.gaze, 0, 1);
      const lx = frame.look.x * g, ly = frame.look.y * g, m = Math.max(1, Math.hypot(lx, ly));
      const glance = gazeOffset(glob, lx, ly, frame.pose), turn = [lx / m, ly / m];
      eye(glob, frame, -1, glance, turn, out);
      eye(glob, frame, 1, glance, turn, out);
      return out;
  }
  function restingFrame(emotion) {
      const { face, left, right } = EMOTIONS[emotion];
      return { pose: { face, left, right }, look: { x: 0, y: 0 }, blink: 0 };
  }
  // ── Gaze reach ─────────────────────────────────────────────────────────────────────────────────
  //
  // A glance moves both eyes together right up to the body's edge, the way a pupil rides to the
  // corner of an eye: a full look left puts the eyes against the left side of the body, whatever
  // its shape and whatever the face is doing. The reach is measured for the face actually shown
  // (its eye shapes, spacing and roll), in REACH_DIRS directions, against the body shrunk by
  // REACH_MARGIN, and cached until the face changes. Wide heart eyes reach a little less far than
  // slim neutral ones, and a morph between them slides the eyes in smoothly.
  const REACH_DIRS = 48;
  const REACH_MARGIN = 4;
  /** Never further than this, in r, however big the body. */
  const REACH_MAX = 1.9;
  /** A closed outline (absolute M, L, C, Q, Z) as points. */
  function flatten(d) {
      const pts = [];
      let cur = [0, 0];
      for (const c of d.match(/[MLCQZ][^MLCQZ]*/g) ?? []) {
          const v = (c.slice(1).match(/-?\d*\.?\d+(?:e-?\d+)?/g) ?? []).map(Number);
          if (c[0] === "M" || c[0] === "L") {
              for (let i = 0; i + 1 < v.length; i += 2)
                  pts.push((cur = [v[i], v[i + 1]]));
          }
          else if (c[0] === "C") {
              for (let i = 0; i + 5 < v.length; i += 6) {
                  for (let t = 1; t <= 8; t++) {
                      const s = t / 8, u = 1 - s;
                      pts.push([
                          u * u * u * cur[0] + 3 * u * u * s * v[i] + 3 * u * s * s * v[i + 2] + s * s * s * v[i + 4],
                          u * u * u * cur[1] + 3 * u * u * s * v[i + 1] + 3 * u * s * s * v[i + 3] + s * s * s * v[i + 5],
                      ]);
                  }
                  cur = [v[i + 4], v[i + 5]];
              }
          }
          else if (c[0] === "Q") {
              for (let i = 0; i + 3 < v.length; i += 4) {
                  for (let t = 1; t <= 8; t++) {
                      const s = t / 8, u = 1 - s;
                      pts.push([u * u * cur[0] + 2 * u * s * v[i] + s * s * v[i + 2], u * u * cur[1] + 2 * u * s * v[i + 1] + s * s * v[i + 3]]);
                  }
                  cur = [v[i + 2], v[i + 3]];
              }
          }
      }
      return pts;
  }
  /** Any primitive's outline as points. */
  function outline(p) {
      if ("hull" in p)
          return flatten(hullPath(p.hull));
      if ("blob" in p)
          return flatten(blobPath(p.blob));
      if ("path" in p)
          return flatten(p.path);
      const ring = (cx, cy, rx, ry, rot) => {
          const a = (rot * Math.PI) / 180, ca = Math.cos(a), sa = Math.sin(a);
          return Array.from({ length: 96 }, (_, i) => {
              const t = (i / 96) * Math.PI * 2, x = Math.cos(t) * rx, y = Math.sin(t) * ry;
              return [cx + x * ca - y * sa, cy + x * sa + y * ca];
          });
      };
      if ("circle" in p)
          return ring(p.circle[0], p.circle[1], p.circle[2], p.circle[2], 0);
      if ("ellipse" in p)
          return ring(p.ellipse[0], p.ellipse[1], p.ellipse[2], p.ellipse[3], p.ellipse[4] ?? 0);
      const [x, y, w, h, r0 = 0] = p.rect, r = Math.min(r0, w / 2, h / 2), pts = [];
      const corners = [[x + w - r, y + r, -90], [x + w - r, y + h - r, 0], [x + r, y + h - r, 90], [x + r, y + r, 180]];
      for (const [cx, cy, a0] of corners) {
          for (let i = 0; i <= 8; i++) {
              const a = ((a0 + (90 * i) / 8) * Math.PI) / 180;
              pts.push([cx + Math.cos(a) * r, cy + Math.sin(a) * r]);
          }
      }
      return pts;
  }
  /**
   * Where an eye point may sit: the body filled into a one-unit grid (each shape by scanline, then
   * joined), then shrunk by REACH_MARGIN, so one lookup says "inside, with room to spare".
   */
  const roomy = new WeakMap();
  function roomMask(glob) {
      const hit = roomy.get(glob);
      if (hit)
          return hit;
      const N = TILE + 1, full = new Uint8Array(N * N);
      for (const shape of glob.body.shape) {
          const pts = outline(shape);
          for (let j = 0; j < N; j++) {
              const xs = [];
              for (let i = 0, k = pts.length - 1; i < pts.length; k = i++) {
                  const [x1, y1] = pts[i], [x2, y2] = pts[k];
                  if (y1 > j !== y2 > j)
                      xs.push(x1 + ((j - y1) * (x2 - x1)) / (y2 - y1));
              }
              xs.sort((a, b) => a - b);
              for (let q = 0; q + 1 < xs.length; q += 2) {
                  for (let i = Math.max(0, Math.ceil(xs[q])); i <= Math.min(N - 1, Math.floor(xs[q + 1])); i++)
                      full[j * N + i] = 1;
              }
          }
      }
      // Distance to the outside in two sweeps (a 5-7-11 chamfer, within ~2% of the true distance),
      // so shrinking the body costs a couple of passes over the grid, not a disc per pixel. The grid
      // gets a two-cell border of "outside" so the sweeps need no bounds checks.
      const W = N + 4, dist = new Float32Array(W * W);
      for (let j = 0; j < N; j++)
          for (let i = 0; i < N; i++)
              if (full[j * N + i])
                  dist[(j + 2) * W + i + 2] = 1e6;
      const o1 = -1, o2 = -W, o3 = -W - 1, o4 = -W + 1, o5 = -W - 2, o6 = -2 * W - 1, o7 = -2 * W + 1, o8 = -W + 2;
      for (let q = 2 * W + 2; q < W * W - 2 * W; q++) {
          const d = dist[q];
          if (d)
              dist[q] = Math.min(d, dist[q + o1] + 5, dist[q + o2] + 5, dist[q + o3] + 7, dist[q + o4] + 7, dist[q + o5] + 11, dist[q + o6] + 11, dist[q + o7] + 11, dist[q + o8] + 11);
      }
      for (let q = W * W - 2 * W - 3; q >= 2 * W; q--) {
          const d = dist[q];
          if (d)
              dist[q] = Math.min(d, dist[q - o1] + 5, dist[q - o2] + 5, dist[q - o3] + 7, dist[q - o4] + 7, dist[q - o5] + 11, dist[q - o6] + 11, dist[q - o7] + 11, dist[q - o8] + 11);
      }
      const room = new Uint8Array(N * N), need = (REACH_MARGIN + 1) * 5;
      for (let j = 0; j < N; j++)
          for (let i = 0; i < N; i++)
              room[j * N + i] = dist[(j + 2) * W + i + 2] >= need ? 1 : 0;
      roomy.set(glob, room);
      return room;
  }
  /** The current face's reach per direction, filled in lazily; reset when the face changes. */
  const reachCache = new WeakMap();
  function reachFor(glob, pose) {
      const key = poseKey(pose);
      const hit = reachCache.get(glob);
      if (hit && hit.key === key)
          return hit;
      const entry = { key, pose, raw: new Float64Array(REACH_DIRS).fill(NaN) };
      reachCache.set(glob, entry);
      return entry;
  }
  /**
   * Whether the face's two eyes, turned fully toward (ux, uy) as a full look turns them, fit with
   * room to spare once the pair has moved by (dx, dy). Measured with the eyes as they are drawn.
   */
  function fitter(glob, pose, ux, uy) {
      const room = roomMask(glob), N = TILE + 1;
      const { x: fx, y: fy } = glob.face;
      const pts = [];
      for (const side of [-1, 1]) {
          const { e, cx, cy, sx, sy, edge, r, mirror } = turnedEye(glob, pose, side, ux, uy);
          eyeOutline(cx, cy, e, r, mirror, sx, sy, cx + edge).forEach((p) => pts.push(p[0] - fx, p[1] - fy));
      }
      const a = (pose.face.roll * Math.PI) / 180, ca = Math.cos(a), sa = Math.sin(a);
      return (dx, dy) => {
          for (let i = 0; i < pts.length; i += 2) {
              const x = pts[i] + dx, y = pts[i + 1] + dy;
              const X = Math.round(fx + x * ca - y * sa), Y = Math.round(fy + x * sa + y * ca);
              if (X < 0 || Y < 0 || X >= N || Y >= N || !room[Y * N + X])
                  return false;
          }
          return true;
      };
  }
  const poseKey = (pose) => {
      const f = pose.face, e = (x) => [x.length, x.thick, x.bend, x.angle, x.heart, x.dx, x.dy, x.look.x, x.look.y].map((v) => v.toFixed(3)).join();
      return [f.spacing.toFixed(3), f.y.toFixed(3), f.roll.toFixed(2), e(pose.left), e(pose.right)].join("|");
  };
  /** How far the eyes can travel in direction k: out to the first step that doesn't fit, refined. */
  function rawReach(glob, entry, k) {
      const i = ((k % REACH_DIRS) + REACH_DIRS) % REACH_DIRS;
      if (!Number.isNaN(entry.raw[i]))
          return entry.raw[i];
      const a = (i / REACH_DIRS) * Math.PI * 2, ux = Math.cos(a), uy = Math.sin(a), most = REACH_MAX * glob.face.r;
      const fits = fitter(glob, entry.pose, ux, uy);
      let lo = 0, hi = -1;
      for (let t = 1.5; t < most + 1.5; t += 1.5) {
          const tt = Math.min(t, most);
          if (!fits(ux * tt, uy * tt)) {
              hi = tt;
              break;
          }
          lo = tt;
      }
      if (hi > 0) {
          for (let q = 0; q < 4; q++) {
              const mid = (lo + hi) / 2;
              if (fits(ux * mid, uy * mid))
                  lo = mid;
              else
                  hi = mid;
          }
      }
      return (entry.raw[i] = lo);
  }
  /**
   * The reach in direction k, smoothed: a soft blur over its neighbours, never past what was
   * measured there. A gaze circling the edge glides instead of catching on corners, and the
   * margin covers the small dips between measured directions.
   */
  function reach(glob, entry, k) {
      const here = rawReach(glob, entry, k);
      return Math.min(here, 0.25 * rawReach(glob, entry, k - 1) + 0.5 * here + 0.25 * rawReach(glob, entry, k + 1));
  }
  /**
   * Measures a glob's reach ahead of time (its body and its resting face in every direction), so
   * the first glance costs nothing. Call it when the browser is idle.
   */
  function prepareGaze(glob, emotion = "neutral") {
      const entry = reachFor(glob, restingFrame(emotion).pose);
      for (let k = 0; k < REACH_DIRS; k++)
          rawReach(glob, entry, k);
  }
  /**
   * A glance (a vector up to length 1) as the eyes' shift in units, for a face: a full look carries
   * the eyes to the body's edge.
   */
  function gazeOffset(glob, x, y, pose = restingFrame("neutral").pose) {
      const m = Math.hypot(x, y);
      if (m < 1e-4)
          return [0, 0];
      const entry = reachFor(glob, pose);
      const f = (Math.atan2(y, x) / (Math.PI * 2) + 1) * REACH_DIRS, i = Math.floor(f);
      const far = lerp(reach(glob, entry, i), reach(glob, entry, i + 1), f - i);
      const k = Math.min(1, m);
      return [(x / m) * k * far, (y / m) * k * far];
  }
  // ── Markup ─────────────────────────────────────────────────────────────────────────────────────
  const attr = (a) => Object.entries(a)
      .map(([k, v]) => ` ${k}="${v}"`)
      .join("");
  // ── Blobs ──────────────────────────────────────────────────────────────────────────────────────
  /** A hull's outline as points (its path, sampled), cached. */
  const hullPts = new Map();
  function hullPoints(circles) {
      const key = JSON.stringify(circles);
      const hit = hullPts.get(key);
      if (hit)
          return hit;
      const v = (hullPath(circles).match(/-?\d+(\.\d+)?/g) ?? []).map(Number);
      // M x y, then C segments (3 points each) and L segments: sample each cubic finely.
      const pts = [];
      const d = hullPath(circles);
      const cmds = d.match(/[MCLZ][^MCLZ]*/g) ?? [];
      let cur = [v[0], v[1]];
      for (const c of cmds) {
          const n2 = (c.slice(1).match(/-?\d+(\.\d+)?/g) ?? []).map(Number);
          if (c[0] === "M" || c[0] === "L") {
              cur = [n2[0], n2[1]];
              pts.push(cur);
          }
          else if (c[0] === "C") {
              for (let t = 1; t <= 12; t++) {
                  const s = t / 12, u = 1 - s;
                  pts.push([
                      u * u * u * cur[0] + 3 * u * u * s * n2[0] + 3 * u * s * s * n2[2] + s * s * s * n2[4],
                      u * u * u * cur[1] + 3 * u * u * s * n2[1] + 3 * u * s * s * n2[3] + s * s * s * n2[5],
                  ]);
              }
              cur = [n2[4], n2[5]];
          }
      }
      hullPts.set(key, pts);
      return pts;
  }
  /** Signed distance from a point to a closed polygon (negative inside). */
  function polygonDistance(pts, x, y) {
      let d = Infinity, inside = false;
      for (let i = 0, j = pts.length - 1; i < pts.length; j = i++) {
          const [ax, ay] = pts[j], [bx, by] = pts[i];
          const ex = bx - ax, ey = by - ay, l = ex * ex + ey * ey || 1;
          const t = clamp(((x - ax) * ex + (y - ay) * ey) / l, 0, 1);
          d = Math.min(d, Math.hypot(x - ax - ex * t, y - ay - ey * t));
          if (ay > y !== by > y && x < ((bx - ax) * (y - ay)) / (by - ay) + ax)
              inside = !inside;
      }
      return inside ? -d : d;
  }
  /** Signed distance to a blob: its shapes joined with a smooth minimum, so joins are fillets. */
  function blobDistance(b, x, y) {
      let d = Infinity;
      const melt = (e) => {
          if (d === Infinity)
              return void (d = e);
          const h = Math.max(b.smooth - Math.abs(d - e), 0) / b.smooth;
          d = Math.min(d, e) - (h * h * b.smooth) / 4;
      };
      for (const [cx, cy, r] of b.circles)
          melt(Math.hypot(x - cx, y - cy) - r);
      for (const hull of b.hulls ?? [])
          melt(polygonDistance(hullPoints(hull), x, y));
      for (const [cx, cy, rx, ry, rot = 0] of b.ellipses ?? []) {
          const a = (-rot * Math.PI) / 180, dx = x - cx, dy = y - cy;
          const u = dx * Math.cos(a) - dy * Math.sin(a), v = dx * Math.sin(a) + dy * Math.cos(a);
          melt((Math.hypot(u / rx, v / ry) - 1) * Math.min(rx, ry));
      }
      return d;
  }
  const blobs = new Map();
  /**
   * A blob's outline as a smooth closed path: trace the zero line of its distance field
   * (marching squares), resample it evenly, and draw Catmull–Rom curves through the samples.
   * Deterministic and cached, so the live view and every export draw the same outline.
   */
  function blobPath(b) {
      const key = JSON.stringify(b);
      const hit = blobs.get(key);
      if (hit)
          return hit;
      // The grid is offset by a fraction so no sample lands exactly on an edge (which would start
      // two segments at one point and break the loop).
      const S = 1, O = 0.137, N = TILE / S + 1;
      const f = new Float64Array(N * N);
      for (let j = 0; j < N; j++)
          for (let i = 0; i < N; i++)
              f[j * N + i] = blobDistance(b, i * S + O, j * S + O);
      // Edges where the field crosses zero, chained into loops.
      const at = (i, j) => f[j * N + i];
      const cross = (i0, j0, i1, j1) => {
          const a = at(i0, j0), c = at(i1, j1), t = a / (a - c);
          return [(i0 + (i1 - i0) * t) * S + O, (j0 + (j1 - j0) * t) * S + O];
      };
      const next = new Map();
      const k = (p) => `${p[0].toFixed(3)},${p[1].toFixed(3)}`;
      for (let j = 0; j < N - 1; j++) {
          for (let i = 0; i < N - 1; i++) {
              const tl = at(i, j) < 0, tr = at(i + 1, j) < 0, br = at(i + 1, j + 1) < 0, bl = at(i, j + 1) < 0;
              const top = () => cross(i, j, i + 1, j), right = () => cross(i + 1, j, i + 1, j + 1);
              const bottom = () => cross(i, j + 1, i + 1, j + 1), left = () => cross(i, j, i, j + 1);
              // Each segment is turned so the inside is on its left; then pieces chain head to tail.
              const seg = (p, q) => {
                  const mx = (p[0] + q[0]) / 2, my = (p[1] + q[1]) / 2;
                  const dx = q[0] - p[0], dy = q[1] - p[1], l = Math.hypot(dx, dy) || 1;
                  const leftInside = blobDistance(b, mx + (dy / l) * 0.3, my - (dx / l) * 0.3) < 0;
                  if (leftInside)
                      next.set(k(p), q);
                  else
                      next.set(k(q), p);
              };
              switch ((tl ? 8 : 0) | (tr ? 4 : 0) | (br ? 2 : 0) | (bl ? 1 : 0)) {
                  case 1:
                  case 14:
                      seg(bottom(), left());
                      break;
                  case 2:
                  case 13:
                      seg(right(), bottom());
                      break;
                  case 3:
                  case 12:
                      seg(right(), left());
                      break;
                  case 4:
                  case 11:
                      seg(top(), right());
                      break;
                  case 6:
                  case 9:
                      seg(top(), bottom());
                      break;
                  case 7:
                  case 8:
                      seg(top(), left());
                      break;
                  case 5:
                      seg(top(), left());
                      seg(bottom(), right());
                      break;
                  case 10:
                      seg(top(), right());
                      seg(bottom(), left());
                      break;
              }
          }
      }
      // The longest loop is the outline.
      let best = [];
      const seen = new Set();
      for (const [start] of next) {
          if (seen.has(start))
              continue;
          const loop = [];
          let key2 = start;
          while (!seen.has(key2) && next.has(key2)) {
              seen.add(key2);
              const p = next.get(key2);
              loop.push(p);
              key2 = k(p);
          }
          if (loop.length > best.length)
              best = loop;
      }
      // Resample evenly by length, then curve through the samples.
      const len = [0];
      for (let i = 1; i <= best.length; i++) {
          const a = best[i - 1], c = best[i % best.length];
          len.push(len[i - 1] + Math.hypot(c[0] - a[0], c[1] - a[1]));
      }
      const total = len[len.length - 1];
      const count = Math.max(24, Math.round(total / 7));
      const pts = [];
      let s = 0;
      for (let q = 0; q < count; q++) {
          const want = (q / count) * total;
          while (len[s + 1] < want)
              s++;
          const a = best[s], c = best[(s + 1) % best.length], t = (want - len[s]) / (len[s + 1] - len[s] || 1);
          pts.push([lerp(a[0], c[0], t), lerp(a[1], c[1], t)]);
      }
      let d = `M${n(pts[0][0])} ${n(pts[0][1])}`;
      for (let q = 0; q < count; q++) {
          const p0 = pts[(q - 1 + count) % count], p1 = pts[q], p2 = pts[(q + 1) % count], p3 = pts[(q + 2) % count];
          d += `C${n(p1[0] + (p2[0] - p0[0]) / 6)} ${n(p1[1] + (p2[1] - p0[1]) / 6)} ${n(p2[0] - (p3[0] - p1[0]) / 6)} ${n(p2[1] - (p3[1] - p1[1]) / 6)} ${n(p2[0])} ${n(p2[1])}`;
      }
      d += "Z";
      blobs.set(key, d);
      return d;
  }
  // ── Hulls ──────────────────────────────────────────────────────────────────────────────────────
  const hulls = new Map();
  function hullPath(circles) {
      const key = JSON.stringify(circles);
      const hit = hulls.get(key);
      if (hit)
          return hit;
      // Signed radius: an inward (-1) circle is passed on its far side.
      const sr = (c) => c[2] * (c[3] ?? 1);
      const tangent = (A, B) => {
          const dx = B[0] - A[0], dy = B[1] - A[1], dist = Math.hypot(dx, dy), ux = dx / dist, uy = dy / dist;
          const ra = sr(A), rb = sr(B);
          const t = -Math.acos(clamp((ra - rb) / dist, -1, 1)), nx = ux * Math.cos(t) - uy * Math.sin(t), ny = ux * Math.sin(t) + uy * Math.cos(t);
          return [[A[0] + ra * nx, A[1] + ra * ny], [B[0] + rb * nx, B[1] + rb * ny]];
      };
      const arc = (c, from, to) => {
          const a0 = Math.atan2(from[1] - c[1], from[0] - c[0]);
          let sweep = Math.atan2(to[1] - c[1], to[0] - c[0]) - a0;
          // Outward circles turn clockwise; inward ones turn back the other way.
          if ((c[3] ?? 1) > 0)
              while (sweep <= 0)
                  sweep += Math.PI * 2;
          else
              while (sweep >= 0)
                  sweep -= Math.PI * 2;
          const k = Math.ceil(Math.abs(sweep) / (Math.PI / 2) - 1e-9);
          let d = "";
          for (let i = 0; i < k; i++) {
              const s = a0 + (sweep * i) / k, e = a0 + (sweep * (i + 1)) / k, h = (4 / 3) * Math.tan((e - s) / 4), R = c[2];
              const p0 = [c[0] + R * Math.cos(s), c[1] + R * Math.sin(s)], p3 = [c[0] + R * Math.cos(e), c[1] + R * Math.sin(e)];
              d += `C${n(p0[0] - h * R * Math.sin(s))} ${n(p0[1] + h * R * Math.cos(s))} ${n(p3[0] + h * R * Math.sin(e))} ${n(p3[1] - h * R * Math.cos(e))} ${n(p3[0])} ${n(p3[1])}`;
          }
          return d;
      };
      const joins = circles.map((c, i) => tangent(c, circles[(i + 1) % circles.length]));
      let d = `M${n(joins[joins.length - 1][1][0])} ${n(joins[joins.length - 1][1][1])}`;
      circles.forEach((c, i) => {
          d += arc(c, joins[(i - 1 + joins.length) % joins.length][1], joins[i][0]);
          if (i < circles.length - 1)
              d += `L${n(joins[i][1][0])} ${n(joins[i][1][1])}`;
      });
      d += "Z";
      hulls.set(key, d);
      return d;
  }
  function prim(p, extra = "") {
      if ("hull" in p)
          return `<path d="${hullPath(p.hull)}"${extra}/>`;
      if ("blob" in p)
          return `<path d="${blobPath(p.blob)}"${extra}/>`;
      if ("circle" in p)
          return `<circle cx="${p.circle[0]}" cy="${p.circle[1]}" r="${p.circle[2]}"${extra}/>`;
      if ("ellipse" in p) {
          const [cx, cy, rx, ry, rot = 0] = p.ellipse;
          const t = rot ? ` transform="rotate(${rot} ${cx} ${cy})"` : "";
          return `<ellipse cx="${cx}" cy="${cy}" rx="${rx}" ry="${ry}"${t}${extra}/>`;
      }
      if ("path" in p)
          return `<path d="${p.path}"${extra}/>`;
      const [x, y, w, h, rr = 0] = p.rect;
      return `<rect x="${x}" y="${y}" width="${w}" height="${h}"${rr ? ` rx="${rr}"` : ""}${extra}/>`;
  }
  /**
   * The body: one flat colour for the body and its parts, nothing else. Every painted group is
   * marked `data-paint` so the live view can recolour it in place.
   */
  function bodyMarkup(glob, uid) {
      const { body } = glob;
      const fill = body.color;
      const shape = body.shape.map((p) => prim(p)).join("");
      // Parts sit behind the body so it covers their joins.
      const parts = (glob.parts ?? [])
          .map((part, i) => `<g data-r="part${i}"><g data-paint="body" fill="${fill}">${part.shape.map((p) => prim(p)).join("")}</g></g>`)
          .join("");
      void uid;
      return { defs: "", body: parts + `<g data-paint="body" fill="${fill}">${shape}</g>` };
  }
  /** The eye elements. Attribute values are filled from `eyeAttributes`. */
  function eyesMarkup(glob, values) {
      const v = (role) => ` data-r="${role}"${values ? attr(values[role]) : ""}`;
      // The dead rule: every glob has these same two black eyes.
      void glob;
      const one = (k) => `<g${v(`${k}.eye`)}><path${v(`${k}.ink`)} fill="${INK}"/></g>`;
      return `<g${v("face")}>${one("L")}${one("R")}</g>`;
  }
  /**
   * The inside of a glob's <svg>, with eyes at the given values. Elements keep their `data-r`
   * roles so the live view can animate them in place.
   */
  function globMarkup(glob, uid, values) {
      const b = bodyMarkup(glob, uid);
      // `rig` holds the whole character so the live view can breathe, lean and squash it as one.
      return `${b.defs ? `<defs>${b.defs}</defs>` : ""}<g data-r="rig">${b.body}${eyesMarkup(glob, values)}</g>`;
  }
  /** A complete, standalone SVG of one glob in one emotion, at rest, on a transparent canvas. */
  function globSvg(glob, emotion, size = TILE) {
      const uid = `glob-${glob.id}-${emotion}`;
      return (`<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="0 0 ${TILE} ${TILE}" fill="none">` +
          `<title>${glob.name} — ${EMOTIONS[emotion].label}</title>` +
          globMarkup(glob, uid, eyeAttributes(glob, restingFrame(emotion))) +
          `</svg>`).replace(/ data-(r|paint)="[^"]+"/g, "");
  }
  return { TILE, eyeAttributes, restingFrame, prepareGaze, gazeOffset, blobPath, hullPath, bodyMarkup, eyesMarkup, globMarkup, globSvg };
})();

const __runtime = (() => {
  /**
   * The live glob, without a framework: `createGlob(host, options)` draws a glob into any element
   * and brings it to life. The gallery's React view, the downloadable `<kl-glob>` element and the
   * React, Vue and Svelte wrappers all sit on this one runtime, so a glob behaves the same
   * everywhere.
   *
   * It moves as one character, not a sticker with moving eyes: the eyes lead toward what they
   * follow and the body leans after them; it breathes; it squishes the moment it's pressed; and it
   * changes emotion in one continuous morph, with a small reaction from the body (the emotion's
   * `kick`). One shared animation loop writes attributes straight onto the SVG, the same values
   * `globSvg` exports.
   */
  const { BASELINE, GLOBS, paint } = __bodies;
  const { EMOTIONS, POSE_LENGTH, isEmotionId, poseToVector, vectorToPose } = __emotions;
  const { TILE, eyeAttributes, globMarkup, prepareGaze, restingFrame } = __render;
  // ── Shared pointer ───────────────────────────────────────────────────────────────────────────
  const pointer = { x: 0, y: 0, at: -Infinity, inside: false };
  let listening = 0;
  const onMove = (e) => {
      pointer.x = e.clientX;
      pointer.y = e.clientY;
      pointer.at = performance.now();
      pointer.inside = true;
  };
  const onLeave = () => (pointer.inside = false);
  function listen(on) {
      listening += on ? 1 : -1;
      if (on && listening === 1) {
          window.addEventListener("pointermove", onMove, { passive: true });
          window.addEventListener("pointerdown", onMove, { passive: true });
          document.documentElement.addEventListener("pointerleave", onLeave);
          window.addEventListener("blur", onLeave);
      }
      else if (!on && listening === 0) {
          window.removeEventListener("pointermove", onMove);
          window.removeEventListener("pointerdown", onMove);
          document.documentElement.removeEventListener("pointerleave", onLeave);
          window.removeEventListener("blur", onLeave);
      }
  }
  const instances = new Set();
  let raf = 0;
  let last = 0;
  function loop(now) {
      const dt = Math.min(1 / 30, Math.max(0, (now - last) / 1000));
      last = now;
      instances.forEach((i) => i.measure());
      instances.forEach((i) => i.tick(now, dt));
      raf = instances.size ? requestAnimationFrame(loop) : 0;
  }
  function register(i) {
      instances.add(i);
      if (!raf) {
          last = performance.now();
          raf = requestAnimationFrame(loop);
      }
      return () => {
          instances.delete(i);
      };
  }
  const rand = (a, b) => a + Math.random() * (b - a);
  /**
   * A spring described the way Apple does: `response` (seconds to get there) and `damping`
   * (1 = no overshoot, lower = bouncier), turned into stiffness and friction.
   */
  const spring = (response, damping) => {
      const w = (2 * Math.PI) / response;
      return { k: w * w, c: 2 * damping * w };
  };
  const SPRINGS = {
      eyes: spring(0.34, 1), // the glance leads: one long, unbroken glide that never overshoots
      idle: spring(0.62, 1), // a glance of its own is slower and unhurried, like someone thinking
      lean: spring(0.55, 0.7), // the body follows, a beat later
      pose: spring(0.42, 1), // expressions morph in one continuous, critically damped move
      body: spring(0.45, 0.55), // the body itself is soft, so it gives a little
      part: spring(0.7, 0.4), // tufts and antennae trail the body and settle with a wobble
      calm: spring(0.2, 1),
      attend: spring(0.9, 1), // how fast it settles from idle drifting into paying attention
  };
  /** A blink, start to finish, in ms: a quick flick of the lids. */
  const BLINK = 130;
  /** Advances x toward target by dt, in place on a [value, velocity] pair. */
  function step(s, target, { k, c }, dt) {
      s[1] += (k * (target - s[0]) - c * s[1]) * dt;
      s[0] += s[1] * dt;
  }
  /** How a blink closes and opens over its normalised time p (0–1): quick shut, softer open. */
  const blinkCurve = (p) => (p < 0.38 ? (p / 0.38) ** 2 : 1 - ((p - 0.38) / 0.62) ** 0.6);
  let uids = 0;
  function resolveGlob(glob) {
      if (glob && typeof glob === "object")
          return glob;
      return GLOBS.find((g) => g.id === glob) ?? GLOBS[0];
  }
  /**
   * A glob's complete <svg>, at rest. Frameworks render this up front (on the server too) so the
   * first paint is the resting face; `createGlob` then adopts it instead of redrawing.
   */
  function globElementMarkup(glob, emotion = "neutral", uid = `kl-glob-${++uids}`, color) {
      const g = paint(resolveGlob(glob), color);
      const safe = isEmotionId(emotion) ? emotion : "neutral";
      return (`<svg viewBox="0 0 ${TILE} ${TILE}" data-glob="${g.id}" aria-hidden="true" focusable="false" style="display:block;width:100%;height:100%;overflow:visible">` +
          globMarkup(g, uid, eyeAttributes(g, restingFrame(safe))) +
          `</svg>`);
  }
  function createGlob(host, options = {}) {
      let opts = { follow: "cursor", blink: true, breathe: true, press: true, still: false, ...options };
      let base = resolveGlob(opts.glob);
      let glob = paint(base, opts.color);
      let current = isEmotionId(opts.emotion) ? opts.emotion : "neutral";
      let target = { id: current, at: 0 };
      let svg;
      let roles = new Map();
      const written = new Map();
      const draw = () => {
          const existing = host.querySelector(`svg[data-glob="${glob.id}"]`);
          if (!existing)
              host.innerHTML = globElementMarkup(glob, current);
          else
              recolour(false);
          svg = host.querySelector("svg");
          roles = new Map();
          svg.querySelectorAll("[data-r]").forEach((el) => roles.set(el.getAttribute("data-r"), el));
          written.clear();
      };
      /** Paints every body group in the current colour; animated unless `animate` is false. */
      const recolour = (animate) => {
          const calm = typeof window !== "undefined" && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
          host.querySelectorAll('[data-paint="body"]').forEach((el) => {
              el.style.transition = animate && !calm ? "fill 420ms cubic-bezier(0.22, 1, 0.36, 1)" : "";
              el.setAttribute("fill", glob.body.color);
              el.style.fill = glob.body.color;
          });
      };
      const describe = () => {
          if (opts.label === "") {
              host.removeAttribute("role");
              host.removeAttribute("aria-label");
              host.setAttribute("aria-hidden", "true");
          }
          else {
              host.removeAttribute("aria-hidden");
              host.setAttribute("role", "img");
              host.setAttribute("aria-label", opts.label ?? `${glob.name}, ${EMOTIONS[current].label.toLowerCase()}`);
          }
      };
      draw();
      describe();
      const reduced = window.matchMedia("(prefers-reduced-motion: reduce)");
      let pose = Float64Array.from(poseToVector(EMOTIONS[current]));
      let vel = new Float64Array(POSE_LENGTH);
      let goal = Array.from(pose);
      let goalId = current;
      const eyes = { x: [0, 0], y: [0, 0] };
      const lean = { x: [0, 0], y: [0, 0] };
      const squash = [0, 0];
      const trail = [0, 0];
      const wander = { x: 0, y: 0, next: 0 };
      // 1 while something holds its attention (the cursor, a field, a point), 0 while it drifts.
      const attend = [0, 0];
      let blinkAt = performance.now() + rand(1200, 4000);
      let blinkStart = -1;
      let blinkDur = BLINK;
      let pressed = false;
      let visible = true;
      let gazeAt = null;
      let reactTimer = 0;
      const phase = Math.random() * 10;
      const io = new IntersectionObserver(([e]) => (visible = e.isIntersecting));
      io.observe(host);
      listen(true);
      // Measure how far the eyes can glance while the page is idle, one glob at a time.
      const ric = typeof requestIdleCallback === "function";
      const idle = (cb) => (ric ? requestIdleCallback(cb, { timeout: 1500 }) : setTimeout(cb, 60));
      const cancelIdle = (id) => (ric ? cancelIdleCallback(id) : clearTimeout(id));
      const prep = opts.still ? 0 : idle(() => prepareGaze(glob, goalId));
      // Squish on press, not on release.
      const down = () => (pressed = !!opts.press);
      const up = () => (pressed = false);
      host.addEventListener("pointerdown", down);
      window.addEventListener("pointerup", up);
      window.addEventListener("pointercancel", up);
      let rect = host.getBoundingClientRect();
      const measure = () => {
          if (visible)
              rect = svg.getBoundingClientRect();
      };
      /**
       * Where the eyes want to be, a vector up to length 1 (1 = against the body's edge), from a
       * point on the page. Straight at it, and further the further it is: just past the body the
       * eyes are most of the way there, and a little beyond that they sit right at the edge.
       */
      const toward = (x, y) => {
          const s = rect.width / TILE;
          const dx = x - (rect.left + glob.face.x * s), dy = y - (rect.top + glob.face.y * s);
          const dist = Math.hypot(dx, dy);
          if (dist < 0.5)
              return [0, 0];
          const m = 1 - Math.exp(-dist / Math.max(16, rect.width * 0.28));
          return [(dx / dist) * m, (dy / dist) * m];
      };
      const tick = (now, dt) => {
          if (!visible || opts.still)
              return;
          const calm = reduced.matches;
          // A new emotion: the face morphs from wherever it is now (so it can be interrupted
          // mid-change) and the body gives a small reaction.
          if (target.id !== goalId && now >= target.at) {
              goalId = target.id;
              goal = poseToVector(EMOTIONS[goalId]);
              if (!calm)
                  squash[1] += EMOTIONS[goalId].blink.kick * 1.2;
              blinkAt = Math.max(blinkAt, now + 900);
          }
          const emo = EMOTIONS[goalId];
          // Where to look: a point we were told, the thing we follow, or idle glances.
          let tx = 0, ty = 0, attending = true;
          const follow = opts.follow;
          const followEl = typeof follow === "string" && follow !== "cursor" && follow !== "none" ? document.querySelector(follow) : follow instanceof Element ? follow : null;
          if (gazeAt) {
              [tx, ty] = toward(gazeAt[0], gazeAt[1]);
          }
          else if (followEl) {
              const r = followEl.getBoundingClientRect();
              [tx, ty] = toward(r.left + r.width / 2, r.top + r.height / 2);
          }
          else if (follow === "cursor" && pointer.inside && now - pointer.at < 5000) {
              [tx, ty] = toward(pointer.x, pointer.y);
          }
          else if (!calm) {
              // Left alone it glances somewhere now and then, and holds it a while: few, unhurried looks.
              attending = false;
              if (now > wander.next) {
                  const home = Math.random() < 0.4;
                  const a = rand(0, Math.PI * 2), m = home ? 0 : rand(0.35, 0.85);
                  wander.x = Math.cos(a) * m;
                  wander.y = Math.sin(a) * m * 0.6;
                  wander.next = now + rand(2800, 7000);
              }
              tx = wander.x;
              ty = wander.y;
          }
          else
              attending = false;
          // Breathing, laughter and a press all live in one squash value, so they blend.
          const time = now / 1000 + phase;
          let squashTarget = pressed ? 0.08 : 0;
          if (!calm) {
              if (opts.breathe !== false)
                  squashTarget += Math.sin(time * Math.PI * 2 * 0.2) * 0.01;
              squashTarget += Math.sin(time * Math.PI * 2 * 4.4) * pose[4] * 0.5;
          }
          const steps = 2, h = dt / steps;
          for (let k = 0; k < steps; k++) {
              const glide = calm ? SPRINGS.calm : attending ? SPRINGS.eyes : SPRINGS.idle;
              step(eyes.x, tx, glide, h);
              step(eyes.y, ty, glide, h);
              step(attend, attending ? 1 : 0, SPRINGS.attend, h);
              step(lean.x, calm ? 0 : eyes.x[0], SPRINGS.lean, h);
              step(lean.y, calm ? 0 : eyes.y[0], SPRINGS.lean, h);
              step(squash, squashTarget, calm ? SPRINGS.calm : SPRINGS.body, h);
              step(trail, lean.x[0], SPRINGS.part, h);
              const { k: pk, c: pc } = calm ? SPRINGS.calm : SPRINGS.pose;
              for (let i = 0; i < POSE_LENGTH; i++) {
                  vel[i] += (pk * (goal[i] - pose[i]) - pc * vel[i]) * h;
                  pose[i] += vel[i] * h;
              }
          }
          // Blinks: quick close, slower open; sometimes twice.
          let blink = 0;
          const blinks = !calm && opts.blink !== false;
          if (blinks && (emo.blink.rate > 0 || blinkStart >= 0)) {
              if (blinkStart < 0 && now >= blinkAt) {
                  blinkStart = now;
                  blinkDur = BLINK / emo.blink.speed;
              }
              if (blinkStart >= 0) {
                  const p = (now - blinkStart) / blinkDur;
                  if (p >= 1) {
                      blinkStart = -1;
                      blinkAt = now + (Math.random() < 0.15 ? 230 : rand(4000, 8500) / Math.max(0.1, emo.blink.rate));
                  }
                  else {
                      blink = blinkCurve(p);
                  }
              }
          }
          // The body pivots and squashes from the middle of its base, like something sitting down.
          // Left alone it also sways, very slowly (one rock every nine seconds), and comes still
          // when something catches its attention. Lean and sway together stay within 2°.
          const ox = glob.face.x, oy = BASELINE, sq = squash[0];
          const drift = calm ? 0 : 1 - Math.min(1, Math.max(0, attend[0]));
          const sway = Math.sin((time * Math.PI * 2) / 9) * 0.6 * drift, bob = Math.sin((time * Math.PI * 2) / 9 + 1.1) * 0.8 * drift;
          roles.get("rig")?.setAttribute("transform", `translate(${(ox + lean.x[0] * 4).toFixed(2)} ${(oy + lean.y[0] * 2 + bob).toFixed(2)}) rotate(${(lean.x[0] * 1.6 + sway).toFixed(2)}) scale(${(1 + sq * 0.6).toFixed(4)} ${(1 - sq).toFixed(4)}) translate(${-ox} ${-oy})`);
          // Parts trail the body's lean and keep a gentle sway of their own.
          (glob.parts ?? []).forEach((part, i) => {
              // Capped at its sway, so a sharp lean can never swing a part far enough to open its join.
              const swing = calm ? 0 : (trail[0] - lean.x[0]) * part.sway * 3 + Math.sin(time * 1.6 + i) * part.sway * 0.12;
              const angle = Math.max(-part.sway, Math.min(part.sway, swing));
              roles.get(`part${i}`)?.setAttribute("transform", `rotate(${angle.toFixed(2)} ${part.pivot[0]} ${part.pivot[1]})`);
          });
          const values = eyeAttributes(glob, { pose: vectorToPose(pose), look: { x: eyes.x[0], y: eyes.y[0] }, blink });
          for (const role in values) {
              const el = roles.get(role);
              if (!el)
                  continue;
              const next = values[role], prev = written.get(role);
              for (const key in next)
                  if (!prev || prev[key] !== next[key])
                      el.setAttribute(key, String(next[key]));
              written.set(role, next);
          }
      };
      const stop = register({ measure, tick });
      /** Jump straight to an emotion with no motion (for `still`). */
      const snap = () => {
          pose = Float64Array.from(poseToVector(EMOTIONS[current]));
          vel = new Float64Array(POSE_LENGTH);
          goal = Array.from(pose);
          goalId = current;
          roles.get("rig")?.removeAttribute("transform");
          const values = eyeAttributes(glob, restingFrame(current));
          for (const role in values)
              for (const key in values[role])
                  roles.get(role)?.setAttribute(key, String(values[role][key]));
          written.clear();
      };
      const handle = {
          get emotion() {
              return current;
          },
          setEmotion(emotion, { delay = 0 } = {}) {
              if (!isEmotionId(emotion))
                  return;
              clearTimeout(reactTimer);
              current = emotion;
              target = { id: emotion, at: performance.now() + delay };
              describe();
              if (opts.still)
                  snap();
          },
          react(emotion, ms = 1200) {
              if (!isEmotionId(emotion))
                  return;
              const back = current;
              handle.setEmotion(emotion);
              reactTimer = window.setTimeout(() => handle.setEmotion(back), ms);
          },
          blink() {
              blinkStart = performance.now();
              blinkDur = BLINK;
          },
          lookAt(x, y = 0) {
              gazeAt = x === null ? null : [x, y];
          },
          set(next) {
              const before = base, beforeColor = glob.body.color;
              opts = { ...opts, ...next };
              base = resolveGlob(opts.glob);
              glob = paint(base, opts.color);
              if (base !== before) {
                  host.innerHTML = "";
                  draw();
                  snap();
              }
              else if (glob.body.color !== beforeColor)
                  recolour(true);
              if (next.emotion && next.emotion !== current)
                  handle.setEmotion(next.emotion);
              if (next.still)
                  snap();
              describe();
          },
          destroy() {
              clearTimeout(reactTimer);
              cancelIdle(prep);
              stop();
              io.disconnect();
              listen(false);
              host.removeEventListener("pointerdown", down);
              window.removeEventListener("pointerup", up);
              window.removeEventListener("pointercancel", up);
          },
      };
      if (opts.still)
          snap();
      return handle;
  }
  return { resolveGlob, globElementMarkup, createGlob };
})();

const __element = (() => {
  /**
   * `<kl-glob>`: a glob as an HTML element, for any site with or without a framework.
   *
   *   <kl-glob name="nimbus" emotion="happy"></kl-glob>
   *
   * Attributes mirror `createGlob`'s options: name, emotion, color (#rrggbb), follow ("cursor", "none" or a CSS
   * selector), label, and the switches blink, breathe and press (set to "false" to turn off) and
   * still (present to turn on). Size it with CSS (`width`); it stays square. The element also
   * exposes the handle's methods: `el.react("love")`, `el.blink()`, `el.lookAt(x, y)`.
   */
  const { createGlob, globElementMarkup } = __runtime;
  const { isEmotionId } = __emotions;
  const ATTRS = ["name", "emotion", "color", "follow", "label", "blink", "breathe", "press", "still"];
  function defineGlobElement(tag = "kl-glob") {
      if (typeof customElements === "undefined" || customElements.get(tag))
          return;
      class GlobElement extends HTMLElement {
          static observedAttributes = ATTRS;
          #glob = null;
          #options() {
              const off = (name) => this.getAttribute(name) === "false";
              const emotion = this.getAttribute("emotion");
              return {
                  glob: this.getAttribute("name") ?? undefined,
                  emotion: isEmotionId(emotion) ? emotion : "neutral",
                  color: this.getAttribute("color") ?? undefined,
                  follow: this.getAttribute("follow") ?? "cursor",
                  label: this.getAttribute("label") ?? undefined,
                  blink: !off("blink"),
                  breathe: !off("breathe"),
                  press: !off("press"),
                  still: this.hasAttribute("still") && !off("still"),
              };
          }
          connectedCallback() {
              if (!this.style.display)
                  this.style.display = "inline-block";
              if (!this.style.aspectRatio)
                  this.style.aspectRatio = "1";
              if (!this.style.width && !this.style.height)
                  this.style.width = "96px";
              const options = this.#options();
              if (!this.firstElementChild)
                  this.innerHTML = globElementMarkup(options.glob, options.emotion, undefined, options.color);
              this.#glob = createGlob(this, options);
          }
          disconnectedCallback() {
              this.#glob?.destroy();
              this.#glob = null;
          }
          attributeChangedCallback() {
              this.#glob?.set(this.#options());
          }
          get emotion() {
              return this.#glob?.emotion ?? "neutral";
          }
          set emotion(value) {
              this.setAttribute("emotion", value);
          }
          react(emotion, ms) {
              this.#glob?.react(emotion, ms);
          }
          blink() {
              this.#glob?.blink();
          }
          lookAt(x, y) {
              this.#glob?.lookAt(x, y);
          }
      }
      customElements.define(tag, GlobElement);
  }
  return { defineGlobElement };
})();

const EMOTIONS = __emotions.EMOTIONS;
const EMOTION_IDS = __emotions.EMOTION_IDS;
const EMOTION_LIST = __emotions.EMOTION_LIST;
const isEmotionId = __emotions.isEmotionId;
const GLOBS = __bodies.GLOBS;
const BASELINE = __bodies.BASELINE;
const globSvg = __render.globSvg;
const createGlob = __runtime.createGlob;
const globElementMarkup = __runtime.globElementMarkup;
const resolveGlob = __runtime.resolveGlob;
const defineGlobElement = __element.defineGlobElement;

export { EMOTIONS, EMOTION_IDS, EMOTION_LIST, isEmotionId, GLOBS, BASELINE, globSvg, createGlob, globElementMarkup, resolveGlob, defineGlobElement };
