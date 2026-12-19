// tools/addressed-marks/do-work/marks.mjs
//
// Canonical CLI/verb wrapper folded from draw-ink-marks into addressed-marks.
// Calls ../read-data/addressed-marks.ts and ../read-data/marks-to-svg.ts directly (single owner).
//
// Verbs (first CLI arg + JSON request on stdin):
//   see     { operations, styles?, target?, layer_path?, reader_key? } -> { marks, hidden_refs, empty_operations }
//   stroke  { tool, points }                                           -> { points, closed, erases, head }
//   erase   { operations, styles?, target, point, radius, reader_key? } -> { ref, effects }
//   svg     { operations, styles?, target?, layer_path?, default_stroke? } -> { svg, bounds }

import { text as readStdin } from 'node:stream/consumers';
import { pathToFileURL } from 'node:url';
import { realpathSync } from 'node:fs';
import {
  mapPointsForTool,
  materializeMarkRecords,
  nearestMarkPathRef,
  readMarkTarget,
  readMarkTools,
  toolEmitsClosedSet,
  toolErases,
  toolHeadSpec,
} from '../read-data/addressed-marks.ts';
import { marksToSvg } from '../read-data/marks-to-svg.ts';

const toPoint = (value, name) => {
  const values = Array.isArray(value) ? value : value?.values;
  if (!Array.isArray(values) || values.length < 2 || !values.every(Number.isFinite)) {
    throw new Error(`${name} must be a point: [x, y] or { values: [x, y] }.`);
  }
  return { values };
};

const needTarget = (input) => {
  if (typeof input.target !== 'object' || input.target === null) {
    throw new Error('target must be the space the marks are on: an object with an address.');
  }
  return readMarkTarget(input.target);
};

const materialOf = (input) => {
  if (!Array.isArray(input.operations)) throw new Error('operations must be the list of mark operations.');
  return materializeMarkRecords({
    operations: input.operations,
    styles: input.styles ?? [],
    target: input.target === undefined ? undefined : readMarkTarget(input.target),
    readerKey: input.reader_key,
    layerPath: input.layer_path,
  });
};

const verbs = {
  see(input) {
    const material = materialOf(input);
    return {
      marks: material.paths.map((path) => ({
        ref: path.ref,
        operation: path.operation.id,
        made_by: path.madeBy ?? null,
        layer_path: path.layerPath ?? null,
        points: path.coordinateSet.points.map((point) => [...point.values]),
        closed: Boolean(path.coordinateSet.closed),
        order: path.order,
        ...(path.head ? { head: path.head } : {}),
        ...(path.text ? { text: path.text } : {}),
        style: path.style && {
          stroke: path.style.stroke,
          stroke_token: path.style.strokeToken,
          stroke_width: path.style.strokeWidth,
          stroke_opacity: path.style.strokeOpacity,
          fill: path.style.fill,
          fill_opacity: path.style.fillOpacity,
          glow: Boolean(path.style.glow),
        },
      })),
      hidden_refs: [...material.hiddenRefs],
      empty_operations: material.unrendered.map((operation) => operation.id),
    };
  },
  stroke(input) {
    if (typeof input.tool !== 'object' || input.tool === null) {
      throw new Error('tool must be the tool row the stroke was drawn with.');
    }
    if (!Array.isArray(input.points) || input.points.length === 0) {
      throw new Error('points must be the points of the stroke, in order.');
    }
    const tool = readMarkTools([input.tool])[0];
    const points = input.points.map((point, index) => toPoint(point, `points[${index}]`));
    const head = toolHeadSpec(tool);
    return {
      points: mapPointsForTool(tool, points).map((point) => [...point.values]),
      closed: toolEmitsClosedSet(tool),
      erases: toolErases(tool),
      ...(head ? { head } : {}),
    };
  },
  erase(input) {
    needTarget(input);
    if (!Number.isFinite(input.radius) || input.radius < 0) {
      throw new Error("radius must be a distance of zero or more, in the space's own units.");
    }
    const ref = nearestMarkPathRef(materialOf(input), toPoint(input.point, 'point'), input.radius);
    return { ref, effects: ref === null ? null : { hide_refs: [ref] } };
  },
  svg(input) {
    const material = materialOf(input);
    return marksToSvg(material, {
      defaultStroke: typeof input.default_stroke === 'string' ? input.default_stroke : undefined,
    });
  },
};

export const runVerb = (verb, input) => {
  if (!Object.hasOwn(verbs, verb)) {
    throw new Error(`unknown ink command ${verb}: use see, stroke, erase or svg.`);
  }
  return verbs[verb](input ?? {});
};

if (import.meta.url === (process.argv[1] ? pathToFileURL(realpathSync(process.argv[1])).href : '')) {
  try {
    console.log(JSON.stringify({ result: runVerb(process.argv[2], JSON.parse((await readStdin(process.stdin)) || '{}')) }));
  } catch (error) {
    console.log(JSON.stringify({ error: error.message }));
    process.exitCode = 1;
  }
}
