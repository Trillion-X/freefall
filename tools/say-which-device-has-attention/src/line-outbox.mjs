// Lines said or typed while the computer sleeps are kept on the phone. Each kept line takes the next sequence number
// when it is kept. On wake, every line after the last delivered sequence number is delivered in sequence order, once.

export function newOutbox() {
  return { next: 1, lines: [], delivered_through: 0 };
}

export function keep(box, text) {
  const seq = box.next;
  box.next += 1;
  box.lines.push({ seq, text });
  return { ok: true, seq };
}

export function deliverOnWake(box) {
  const due = box.lines.filter((line) => line.seq > box.delivered_through).sort((a, b) => a.seq - b.seq);
  if (due.length) box.delivered_through = due[due.length - 1].seq;
  return { ok: true, delivered: due, delivered_through: box.delivered_through };
}
