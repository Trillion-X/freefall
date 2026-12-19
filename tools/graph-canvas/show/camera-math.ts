// tools/graph-canvas/show/camera-math.ts
//
// Pure 2D spatial camera math for GraphCanvas and nested sub-canvas frames.
// Zero React or DOM dependencies so hooks, hosts, and tests share one owner.

import type { CanvasCamera, CanvasNodeFrame } from './types.ts';

export interface CameraZoomBounds {
  readonly minZoom?: number;
  readonly maxZoom?: number;
}

export const DEFAULT_CAMERA: CanvasCamera = Object.freeze({
  pan_x: 0,
  pan_y: 0,
  zoom: 1,
});

/** Broad infinite-canvas zoom bounds (2% .. 6400%) — no artificial 4x low ceiling. */
export const DEFAULT_MIN_ZOOM = 0.02;
export const DEFAULT_MAX_ZOOM = 64;

export function clampZoom(
  zoom: number,
  { minZoom = DEFAULT_MIN_ZOOM, maxZoom = DEFAULT_MAX_ZOOM }: CameraZoomBounds = {},
): number {
  if (!Number.isFinite(zoom) || zoom <= 0) return DEFAULT_CAMERA.zoom;
  return Math.max(minZoom, Math.min(maxZoom, zoom));
}

export function resetCamera(): CanvasCamera {
  return { pan_x: 0, pan_y: 0, zoom: 1 };
}

/** Smooth exponential wheel/pinch zoom factor from pixel deltaY (negative = zoom in). */
export function zoomFactorFromWheelDelta(deltaPixelsY: number, sensitivity = 0.0025): number {
  if (!Number.isFinite(deltaPixelsY) || deltaPixelsY === 0) return 1;
  // Clamp extreme single-event spikes so mouse wheels and trackpads both feel smooth.
  const clamped = Math.max(-240, Math.min(240, deltaPixelsY));
  return Math.exp(-clamped * sensitivity);
}

/** Zoom `camera` by `factor`, anchoring the viewport focal point `(screenX, screenY)`. */
export function zoomCameraAtPoint(
  camera: CanvasCamera,
  factor: number,
  screenX: number,
  screenY: number,
  bounds?: CameraZoomBounds,
): CanvasCamera {
  const safeFactor = Number.isFinite(factor) && factor > 0 ? factor : 1;
  const worldX = (screenX - camera.pan_x) / camera.zoom;
  const worldY = (screenY - camera.pan_y) / camera.zoom;
  const nextZoom = clampZoom(camera.zoom * safeFactor, bounds);
  return {
    zoom: nextZoom,
    pan_x: screenX - worldX * nextZoom,
    pan_y: screenY - worldY * nextZoom,
  };
}

/** Pan `camera` by screen-space deltas `(dx, dy)`. */
export function panCamera(camera: CanvasCamera, dx: number, dy: number): CanvasCamera {
  return {
    pan_x: camera.pan_x + (Number.isFinite(dx) ? dx : 0),
    pan_y: camera.pan_y + (Number.isFinite(dy) ? dy : 0),
    zoom: camera.zoom,
  };
}

export function screenToWorld(
  camera: CanvasCamera,
  screenX: number,
  screenY: number,
): { x: number; y: number } {
  return {
    x: (screenX - camera.pan_x) / camera.zoom,
    y: (screenY - camera.pan_y) / camera.zoom,
  };
}

export function worldToScreen(
  camera: CanvasCamera,
  worldX: number,
  worldY: number,
): { x: number; y: number } {
  return {
    x: worldX * camera.zoom + camera.pan_x,
    y: worldY * camera.zoom + camera.pan_y,
  };
}

/**
 * Compose a parent canvas camera with a nested sub-canvas frame and its own local
 * child camera, yielding the effective world-to-viewport camera for items inside
 * the nested sub-canvas.
 */
export function composeNestedCamera(
  parentCamera: CanvasCamera,
  frame: Pick<CanvasNodeFrame, 'x' | 'y'>,
  childCamera: CanvasCamera,
): CanvasCamera {
  const effectiveZoom = parentCamera.zoom * childCamera.zoom;
  const frameScreenX = frame.x * parentCamera.zoom + parentCamera.pan_x;
  const frameScreenY = frame.y * parentCamera.zoom + parentCamera.pan_y;
  return {
    pan_x: frameScreenX + childCamera.pan_x * parentCamera.zoom,
    pan_y: frameScreenY + childCamera.pan_y * parentCamera.zoom,
    zoom: effectiveZoom,
  };
}

/** Format a camera transform for CSS `transform` (`translate(...) scale(...)`). */
export function cameraTransformCss(camera: CanvasCamera): string {
  return `translate(${camera.pan_x}px, ${camera.pan_y}px) scale(${camera.zoom})`;
}
