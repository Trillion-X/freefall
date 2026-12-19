// tools/keep-a-space-board/read-data/resolve-item-kind.mjs
//
// Pure DATA-driven resolver mapping placed board item kinds to their renderer owner.
// ZERO hardcoded `if (kind === ...)` switches: all kinds live in item-kinds.json (or
// caller-supplied descriptor arrays) and unknown kinds fall back to `link-card`.

import defaultRegistry from './item-kinds.json' with { type: 'json' };

function indexDescriptors(source = defaultRegistry) {
  const rows = Array.isArray(source) ? source : Array.isArray(source?.kinds) ? source.kinds : defaultRegistry.kinds;
  const fallback = (!Array.isArray(source) && source?.fallback) ? source.fallback : defaultRegistry.fallback;
  const byKind = new Map();
  for (const row of rows) {
    if (row && typeof row.kind === 'string' && row.kind.trim()) {
      byKind.set(row.kind.trim().toLowerCase(), row);
    }
  }
  return { byKind, rows, fallback };
}

/** Resolve one item kind descriptor via pure DATA table lookup; unknown kinds fall back to link-card. */
export function resolveItemKind(kind, source = defaultRegistry) {
  const { byKind, fallback } = indexDescriptors(source);
  const key = typeof kind === 'string' ? kind.trim().toLowerCase() : '';
  const match = key ? byKind.get(key) : undefined;
  if (match) return { ...match, matched: true };
  return {
    ...fallback,
    requested_kind: key || null,
    matched: false,
  };
}

/** Return all registered open DATA item-kind descriptors. */
export function listItemKinds(source = defaultRegistry) {
  const { rows } = indexDescriptors(source);
  return rows.map((row) => ({ ...row }));
}

/**
 * Infer an item kind from a file path, URL, or MIME type purely by matching
 * `mime_prefixes` and `extensions` declared on the DATA rows (no hardcoded switch).
 */
export function inferItemKind({ path, mime, url } = {}, source = defaultRegistry) {
  const { rows, fallback } = indexDescriptors(source);
  const lowerMime = typeof mime === 'string' ? mime.trim().toLowerCase() : '';
  if (lowerMime) {
    const byMime = rows.find((row) =>
      Array.isArray(row.mime_prefixes) && row.mime_prefixes.some((prefix) => lowerMime.startsWith(prefix.toLowerCase())),
    );
    if (byMime) return { ...byMime, matched: true };
  }
  const target = String(path || url || '').split('?')[0].split('#')[0].trim().toLowerCase();
  if (target) {
    const byExt = rows.find((row) =>
      Array.isArray(row.extensions) && row.extensions.some((ext) => target.endsWith(ext.toLowerCase())),
    );
    if (byExt) return { ...byExt, matched: true };
  }
  return { ...fallback, matched: false };
}

/** Return a new descriptor registry with `descriptor` added or replaced by `kind`. */
export function registerItemKind(descriptor, source = defaultRegistry) {
  if (!descriptor || typeof descriptor.kind !== 'string' || !descriptor.kind.trim()) {
    throw new Error('descriptor must have a non-empty string kind');
  }
  const { rows, fallback } = indexDescriptors(source);
  const normalized = descriptor.kind.trim().toLowerCase();
  const nextRows = rows.filter((row) => row.kind.toLowerCase() !== normalized);
  nextRows.push({ ...descriptor, kind: normalized });
  return { fallback, kinds: nextRows };
}
