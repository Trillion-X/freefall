#!/usr/bin/env node
// Attention and phone-kept lines run. Standard input: { "rows"?: { attention, outbox }, "ops": [ ... ] }; output:
// { "results", "rows" }. Ops: { "op": "touch", "device" } | { "op": "holder" } | { "op": "keep", "text" } | { "op": "deliverOnWake" }.
// Keyed playback is the tool stream-an-answer-in-keyed-parts (do-work/keyed-playback.mjs).
import { readFileSync } from "node:fs";
import { touch, holderOf, newAttentionRow } from "../src/attention-row.mjs";
import { keep, deliverOnWake, newOutbox } from "../src/line-outbox.mjs";

const input = JSON.parse(readFileSync(0, "utf8"));
const rows = { attention: input.rows?.attention ?? newAttentionRow(), outbox: input.rows?.outbox ?? newOutbox() };
const results = input.ops.map((step) => {
  const { op, ...args } = step;
  if (op === "touch") return touch(rows.attention, args.device);
  if (op === "holder") return holderOf(rows.attention);
  if (op === "keep") return keep(rows.outbox, args.text);
  if (op === "deliverOnWake") return deliverOnWake(rows.outbox);
  return { ok: false, reason: `unknown op ${op}` };
});
process.stdout.write(JSON.stringify({ results, rows }, null, 2) + "\n");
