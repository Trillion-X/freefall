// tools/drive-the-screen/read-data/put-item.mjs
//
// Canonical Physics for the screen-layer `put` verb (task screen-layer:put-verb).
// Places ANY item kind (text, caption, badge, arrow, highlight, card, cursor, or any future DATA kind)
// onto an addressed space without hardcoding item kinds or actor types. Every actor (person, AI, script)
// is recorded identically in `made_by`.
import { randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';

export const putItemData = JSON.parse(readFileSync(new URL('./put-item.json', import.meta.url), 'utf8'));

export class PutRefusal extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}

const trimBounded = (value, max) => {
  if (typeof value !== 'string') return '';
  return value.trim().slice(0, max);
};

/** Validates and normalizes an addressed space string (e.g. `screen`, `window:Dia`, `canvas:main`, `frame:clip-1@12.5s`). */
export function normalizeSpaceAddress(rawSpace, data = putItemData) {
  const space = trimBounded(rawSpace, data.limits.space_max_chars);
  if (!space) throw new PutRefusal('bad_space', data.words.bad_space);
  const colon = space.indexOf(':');
  const prefix = colon === -1 ? space : space.slice(0, colon);
  const target = colon === -1 ? '' : space.slice(colon + 1).trim();
  if (!data.space_prefixes.includes(prefix) || (colon !== -1 && !target)) {
    throw new PutRefusal('bad_space', data.words.bad_space);
  }
  return colon === -1 ? prefix : `${prefix}:${target}`;
}

/**
 * Builds one canonical placed-item record for an addressed space.
 * Item kinds are open DATA strings (never hardcoded); persistence and space prefixes come from put-item.json.
 */
export function buildPlacedItem(input, options = {}) {
  const data = options.data ?? putItemData;
  const nowIso = options.now instanceof Date ? options.now.toISOString() : new Date().toISOString();

  const space = normalizeSpaceAddress(input?.space, data);
  const kind = trimBounded(input?.item_kind ?? input?.kind, data.limits.kind_max_chars);
  if (!kind) throw new PutRefusal('bad_kind', data.words.bad_kind);

  const persistence = trimBounded(input?.persistence ?? data.default_persistence, 40) || data.default_persistence;
  if (!data.persistence_modes.includes(persistence)) {
    throw new PutRefusal('bad_persistence', data.words.bad_persistence.replace('{modes}', data.persistence_modes.join(', ')));
  }

  const madeBy = trimBounded(input?.made_by, data.limits.made_by_max_chars);
  if (!madeBy) throw new PutRefusal('bad_made_by', data.words.bad_made_by);

  const layer = trimBounded(input?.layer ?? data.default_layer, data.limits.layer_max_chars) || data.default_layer;
  const itemId = trimBounded(input?.item_id, data.limits.item_id_max_chars) || `placed:${kind}:${randomUUID()}`;
  const payload = input?.payload !== undefined ? input.payload : (input?.text !== undefined ? { text: String(input.text) } : {});
  const at = input?.at && typeof input.at === 'object' ? { ...input.at } : null;

  return {
    item_id: itemId,
    space,
    kind,
    layer,
    persistence,
    made_by: madeBy,
    at,
    payload,
    placed_at: nowIso,
  };
}

/**
 * Pure store transition: upserts one placed item by `item_id` (replacing an earlier item with the same id)
 * and returns the next items array plus the placed record.
 */
export function putItemInStore(items, input, options = {}) {
  const placed = buildPlacedItem(input, options);
  const existing = Array.isArray(items) ? items : [];
  const next = [...existing.filter(row => row?.item_id !== placed.item_id), placed];
  return { placed, items: next };
}

/** Clears placed items matching any supplied filter (`item_id`, `space`, `made_by`, `layer`, `persistence`). */
export function clearPlacedItems(items, filter = {}) {
  const existing = Array.isArray(items) ? items : [];
  const hasFilter = Boolean(filter.item_id || filter.space || filter.made_by || filter.layer || filter.persistence);
  if (!hasFilter) return { removed: existing.length, items: [] };
  const matches = row =>
    (!filter.item_id || row?.item_id === filter.item_id) &&
    (!filter.space || row?.space === filter.space) &&
    (!filter.made_by || row?.made_by === filter.made_by) &&
    (!filter.layer || row?.layer === filter.layer) &&
    (!filter.persistence || row?.persistence === filter.persistence);
  const kept = existing.filter(row => !matches(row));
  return { removed: existing.length - kept.length, items: kept };
}

/** Lists placed items filtered by space, actor (`made_by` / `actor_ids`), kind, layer, or persistence. */
export function listPlacedItems(items, filter = {}) {
  const existing = Array.isArray(items) ? items : [];
  const actors = Array.isArray(filter.actor_ids) && filter.actor_ids.length ? new Set(filter.actor_ids) : null;
  return existing.filter(row =>
    (!filter.space || row?.space === filter.space) &&
    (!filter.made_by || row?.made_by === filter.made_by) &&
    (!actors || actors.has(row?.made_by)) &&
    (!filter.kind || row?.kind === filter.kind) &&
    (!filter.layer || row?.layer === filter.layer) &&
    (!filter.persistence || row?.persistence === filter.persistence),
  );
}

/**
 * Persists a set of ephemeral or persistent screen-layer placed items into a durable, shareable
 * workspace board record (`record:screen-board`, V78-4). Reuses the exact placed-item shape.
 */
export function exportBoardRecord(items, options = {}) {
  const data = options.data ?? putItemData;
  const nowIso = options.now instanceof Date ? options.now.toISOString() : new Date().toISOString();
  const madeBy = trimBounded(options.made_by, data.limits.made_by_max_chars);
  if (!madeBy) throw new PutRefusal('bad_made_by', data.words.bad_made_by);
  const space = options.space ? normalizeSpaceAddress(options.space, data) : 'screen';
  const title = trimBounded(options.title ?? 'Saved screen board', 160) || 'Saved screen board';
  const boardId = trimBounded(options.board_id, data.limits.item_id_max_chars) || `record:screen-board:${randomUUID()}`;
  const filtered = listPlacedItems(items, options.filter ?? {});
  return {
    id: boardId,
    type: 'record:screen-board',
    title,
    space,
    made_by: madeBy,
    saved_at: nowIso,
    items: filtered.map(row => ({ ...row, persistence: 'persistent' })),
  };
}

/** Restores a kept `record:screen-board` back into canonical placed items validated by buildPlacedItem. */
export function restoreBoardRecord(board, options = {}) {
  if (!board || board.type !== 'record:screen-board' || !Array.isArray(board.items)) {
    throw new PutRefusal('bad_board', 'board must be a record:screen-board with an items array.');
  }
  return board.items.map(row => buildPlacedItem({
    item_id: row.item_id,
    space: options.space ?? row.space ?? board.space,
    item_kind: row.kind ?? row.item_kind,
    layer: row.layer,
    persistence: row.persistence ?? 'persistent',
    made_by: row.made_by ?? board.made_by,
    at: row.at,
    payload: row.payload,
  }, options));
}
