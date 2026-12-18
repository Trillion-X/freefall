// Keyed playback of one reply. Each part has a key: its position in the reply (0, 1, 2 ...). Any surface may play the
// next part after the last acknowledged key, so a surface that takes over mid-reply resumes at the next keyed part.
// An acknowledgement moves the cursor forward by exactly one key: a repeat is refused ("already played") and a skipped
// key is refused ("out of order"). The row holds the text; the surface only reads and acknowledges.

export function newPlaybackRow() {
  return { replies: {} };
}

export function addPart(row, replyId, text, voice = "") {
  const reply = (row.replies[replyId] ??= { parts: [], acked: -1, by: [] });
  const key = reply.parts.length;
  reply.parts.push({ key, text, voice });
  return { ok: true, key };
}

export function nextPart(row, replyId) {
  const reply = row.replies[replyId];
  if (!reply) return { ok: false, reason: "no such reply" };
  return { ok: true, acked: reply.acked, part: reply.parts[reply.acked + 1] ?? null };
}

export function ack(row, replyId, key, surface) {
  const reply = row.replies[replyId];
  if (!reply) return { ok: false, reason: "no such reply" };
  if (!reply.parts[key]) return { ok: false, reason: "no such part", key };
  if (key <= reply.acked) return { ok: false, reason: "already played", key, acked: reply.acked };
  if (key !== reply.acked + 1) return { ok: false, reason: "out of order", key, acked: reply.acked };
  reply.acked = key;
  reply.by.push({ key, surface });
  return { ok: true, key, acked: key };
}
