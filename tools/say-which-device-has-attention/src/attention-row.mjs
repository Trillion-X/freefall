// Attention: the device touched last holds attention, and replies play there. Order is the touch sequence number,
// never a clock: a later touch always has a higher seq.

export function newAttentionRow() {
  return { seq: 0, holder: null, touches: [] };
}

export function touch(row, device) {
  row.seq += 1;
  row.holder = device;
  row.touches.push({ seq: row.seq, device });
  return { ok: true, seq: row.seq, holder: device };
}

export function holderOf(row) {
  return { ok: true, seq: row.seq, holder: row.holder };
}
