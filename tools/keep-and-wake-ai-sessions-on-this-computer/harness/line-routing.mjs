// tools/keep-and-wake-ai-sessions-on-this-computer/harness/line-routing.mjs
//
// Pure rules (voice plan V30) for three questions the router asks of a row before waking anything:
//   1. Is this row a line the person said? An answer row (by = answer_by) never is, and neither is a row with no `by`.
//   2. Which AI names does a row wake? An answer row wakes none, so an AI mentioned inside an answer is not woken by it.
//   3. May an AI-to-AI chain of causes relay again? A chain stops after max_hops relays.
// Every word and number is DATA in line-routing.json, and the AI names are passed in from the AI rows, never written here.
// Nothing calls this yet: take-open-work.mjs is not wired to it, and the cause-row store does not exist yet.
import { readFileSync } from 'node:fs';

export const lineRoutingData = JSON.parse(readFileSync(new URL('./line-routing.json', import.meta.url), 'utf8'));

/** True only for a row the person said: its `by` is the person_by value from the DATA. */
export const isLineFromPerson = row => row?.by === lineRoutingData.person_by;

/** True for a row an AI wrote: its `by` is the answer_by value from the DATA. */
export const isAnswerRow = row => row?.by === lineRoutingData.answer_by;

const wordsIn = text => new Set(String(text ?? '').toLowerCase().match(/[\p{L}\p{N}_-]+/gu) ?? []);

/** The AI names a row wakes: none for an answer row, otherwise each of `aiNames` the row's text says as a word. */
export function aiNamesToWake(row, aiNames = []) {
  if (isAnswerRow(row)) return [];
  const said = wordsIn(row?.text);
  return aiNames.filter(name => said.has(String(name).toLowerCase()));
}

/**
 * Relays one cause chain may still make. `hop` is how many AI-to-AI relays the chain has already made (0 for a line
 * from the person). A relay is allowed only while hop is below max_hops.
 */
export function mayRelay(hop, maxHops = lineRoutingData.max_hops) {
  return Number.isInteger(hop) && hop >= 0 && hop < maxHops
    ? { allowed: true, hop }
    : { allowed: false, hop, stopped_at: maxHops, why: 'the cause chain reached max_hops' };
}

/**
 * Runs a chain of relays from `start` to the cap, where each relay hands the next one on. `relay(hop)` returns the
 * next row's hop (hop + 1). Returns how many relays were made and the refusal that stopped it (null when none).
 */
export function runChainToCap(relay, maxHops = lineRoutingData.max_hops) {
  let hop = 0;
  const made = [];
  for (;;) {
    const verdict = mayRelay(hop, maxHops);
    if (!verdict.allowed) return { relays: made.length, made, refused: verdict };
    made.push(relay(hop));
    hop += 1;
  }
}

/** The cause block a taken line carries: its relay's cause_id and hop (input.cause), or a new chain at hop 0. */
export const causeOfLine = item => item?.input?.cause
  ? { cause_id: item.input.cause.cause_id, hop: item.input.cause.hop }
  : { cause_id: item?.handoff_id, hop: 0 };

/** The by=ai answer row an AI's answer becomes: the same chain, one hop further on. */
export const answerRowOf = (cause, text) => ({ by: lineRoutingData.answer_by, cause_id: cause.cause_id, hop: cause.hop + 1, text: String(text) });
