// do-work/stage.mjs
// Browser side. Loads the face track at /track.json and hands it to the drawer of its kind (vrm-stage.mjs or
// generated-stage.mjs). window.stage is the only interface the Node renderer uses: ready, error, frameCount,
// renderFrame(i) (returns the frame's milliseconds) and capture() (returns a PNG data URL, possibly after a promise).
import { setupVrm } from './vrm-stage.mjs';
import { setupGenerated } from './generated-stage.mjs';

window.stage = { ready: false, error: null, frameCount: 0, renderFrame: null, capture: null };

try {
  const track = await (await fetch('/track.json')).json();
  const drawer = track.kind === 'generated' ? await setupGenerated(track) : await setupVrm(track);
  Object.assign(window.stage, drawer, { ready: true });
} catch (error) {
  window.stage.error = String(error?.stack ?? error);
}
