#!/usr/bin/env node
// The keyed playback run. Standard input: { "rows": <playback row or omitted>, "ops": [ ... ] }. Each op is applied in
// order; the standard output is { "results": [...], "rows": <playback row after the ops> }. Ops:
//   { "op": "addPart", "reply", "text", "voice" } | { "op": "nextPart", "reply" } | { "op": "ack", "reply", "key", "surface" }
import { readFileSync } from "node:fs";
import { addPart, nextPart, ack, newPlaybackRow } from "../src/playback-row.mjs";

const input = JSON.parse(readFileSync(0, "utf8"));
const rows = { playback: input.rows ?? newPlaybackRow() };
const results = input.ops.map((step) => {
  const { op, ...args } = step;
  if (op === "addPart") return addPart(rows.playback, args.reply, args.text, args.voice);
  if (op === "nextPart") return nextPart(rows.playback, args.reply);
  if (op === "ack") return ack(rows.playback, args.reply, args.key, args.surface);
  return { ok: false, reason: `unknown op ${op}` };
});
process.stdout.write(JSON.stringify({ results, rows: rows.playback }, null, 2) + "\n");
