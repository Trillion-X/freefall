# Show an AI as a living face

Draws an AI as a face of any style row. Two kinds of row: `vrm` draws a VRM avatar (it speaks a WAV, its mouth follows
the speech through Rhubarb Lip Sync shapes mapped to VRM visemes); `generated` draws an agent's own shape, colour and
motion state, drawn by this repository's code, with no model downloaded. Either way the face shows a declared emotion,
and the output is a PNG frame sequence and an MP4 with the WAV.

## What is here

| Path | What it is |
|---|---|
| `read-data/styles.json` | The style rows, one kind each: `vrm` (id, name, model URL, sha256, licence, default emotion, placement and framing; a model is never committed here, the row names its URL) and `generated` (`agent-shape`: the table it reads, its licence, default emotion and default state). |
| `read-data/agent-shapes.json` | The generated kind's DATA, written in this repository: the selector (32-bit FNV-1a of the agent id picks one shape, one colour and one state set), six parametric shapes, a palette, three state sets and five states with their motion numbers (bob amplitude and speed, blink interval and duration, mouth gain). |
| `read-data/emotions.json` | Emotion rows (neutral, happy, sad, angry, surprised, relaxed), each with its VRM preset and intensity per sentence mark; the ramp and blink timing. |
| `read-data/viseme-map.json` | Rhubarb mouth shapes (A to H, X) to VRM 1.0 presets; the amplitude fallback settings. |
| `read-data/stage.json` | Stage size and background. |
| `do-work/emotion-timeline.mjs` | `expressionTimeline({ text, emotion, durationSec, fps })`: text and a declared emotion in, the expression weights per frame out. |
| `do-work/lip-sync.mjs` | Rhubarb cues from a WAV (`cuesFromRhubarb`), or amplitude cues (`cuesFromAmplitude`); `mouthWeightsAt`. |
| `do-work/face-track.mjs` | Joins the emotion and mouth timelines into one face track. |
| `do-work/wav.mjs` | Reads a WAV (PCM 16/24/32, float 32) without a dependency. |
| `do-work/voice.mjs` | Asks the local voice server (127.0.0.1:8179) for one WAV line. No microphone. |
| `do-work/render.mjs` | The renderer: downloads and checks the model, drives headless Chrome, writes frames and an MP4, and reports frame times. |
| `do-work/stage.html`, `do-work/stage.mjs` | The browser side: loads the track and hands it to the drawer of its kind. `window.stage` is the contract the renderer uses. |
| `do-work/vrm-stage.mjs` | Kind `vrm`: three.js and @pixiv/three-vrm 3.6.1 draw one frame per call. |
| `do-work/generated-stage.mjs` | Kind `generated`: builds the frame's SVG; `capture()` rasterises it onto a canvas and returns a PNG. |
| `do-work/generated-shape.mjs` | Pure: `fnv1a32`, `validateTable`, `resolveAgent`, `outlinePath`, `faceSvg`, Notion-style `resolveCharacterTraits`/`characterSvg`, and Kliourr Globs `resolveGlobTraits`/`resolveAvatarStyle` (`style: "globs"`). Shared by the render and the stage page. |
| `show/globs/globs.js` | Kliourr Globs zero-dependency animated avatar engine (cursor eye-tracking, blinking, breathing, squish, 12 emotions, 20 bodies, `<kl-glob>` custom element, `globSvg`). |
| `read-data/globs/nimbus/` | 12 pre-exported Nimbus emotion SVGs (`nimbus-*.svg` across `happy`, `sad`, `angry`, `confused`, `laughing`, `love`, `neutral`, `sleepy`, `surprised`, `suspicious`, `wink`, `worried`). |
| `do-work/blink.mjs` | Pure: the blink weight at a time, from an interval and a duration. Shared by both kinds. |
| `test/` | Unit tests for the pure parts (`npm test`). |

## How to run

```
npm install                       # three 0.187.0, @pixiv/three-vrm 3.6.1, puppeteer 25.19.0 (its Chrome)
node do-work/voice.mjs "Words to say." speech.wav        # optional: one WAV from the local voice server
node do-work/render.mjs --style seed-san --wav speech.wav --text "Words to say." --emotion happy \
  --rhubarb /path/to/rhubarb --out OUT_DIR [--chrome PATH_TO_CHROME] [--place x,y,scale]
```

`--rhubarb` is the Rhubarb Lip Sync binary (MIT, https://github.com/DanielSWolf/rhubarb-lip-sync). Without it the mouth
follows the WAV's loudness.

A generated face needs no model and no download:

```
node do-work/render.mjs --style agent-shape --agent agent-a-7f3 --state idle --wav speech.wav --text "Words." \
  --emotion happy --out OUT_DIR
```

`--agent` is the agent id; the same id always gives the same shape, colour and state set. `--state` must be one of
that agent's state set (default: the row's `default_state`, `idle`). `--agent` and `--state` are refused on a `vrm` row.

## Licences of the models in the rows

- Seed-san: VRM Public License 1.0 (https://vrm.dev/licenses/1.0/), author VirtualCast, Inc.; credit required. The
  terms are in its VRMC_vrm.meta: allowRedistribution true, commercialUsage corporation, modification allowed.
- VRM1 Constraint Twist Sample: VRM Public License 1.0, author pixiv Inc.; credit unnecessary. Same terms in its meta.

Each row carries its sha256; a download that does not match is refused.

- Agent shape (kind `generated`, row `agent-shape`): original work of this repository, no third-party assets. Its shapes,
  palette and state numbers are written in `read-data/agent-shapes.json`; no model, image or font is downloaded.

## Measured (see the proof in the PR description)

Frame time is the browser's time to set the expressions, update the model and draw one frame (`render_frame_ms`
in render-report.json). Capture time (PNG encode) is reported separately because it is not part of the avatar.

For a generated face, `render_frame_ms` is the time to build the frame's SVG; the browser's rasterisation of that SVG
happens in capture, so it is counted in `capture_frame_ms`. The two figures are not the same work as the VRM's.

## Not in this version

- Amplitude mouth: built and unit-tested; not yet rendered end to end.
- Other face sources (a face from one photo, GNM Head Prediction): not in this tool yet.
- Placement moves over time: `place` is one fixed position per render.
