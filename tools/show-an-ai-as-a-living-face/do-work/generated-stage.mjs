// do-work/generated-stage.mjs
// Browser side of kind "generated": no model is downloaded. renderFrame(i) builds the frame's SVG from the track's
// generated face (faceSvg); capture() rasterises that SVG onto a canvas and returns it as a PNG data URL.
import { faceSvg } from './generated-shape.mjs';

export async function setupGenerated(track) {
  const { width, height, background } = track.stage;
  const canvas = document.createElement('canvas');
  canvas.width = width;
  canvas.height = height;
  const ctx = canvas.getContext('2d');
  let svg = null;

  return {
    frameCount: track.frameCount,
    renderFrame(i) {
      const t0 = performance.now();
      svg = faceSvg({ width, height, background, generated: track.generated, frame: track.frames[i], place: track.place });
      return performance.now() - t0;
    },
    async capture() {
      const image = new Image();
      image.src = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
      await image.decode();
      ctx.clearRect(0, 0, width, height);
      ctx.drawImage(image, 0, 0, width, height);
      return canvas.toDataURL('image/png');
    },
  };
}
