// do-work/voice.mjs
// Asks the local voice server for one line as WAV (POST /v1/audio/speech on 127.0.0.1:8179). Nothing is sent off this
// computer, and no microphone is used.
//
//   node do-work/voice.mjs "the words" OUT.wav [VOICE_ID]
import { writeFileSync } from 'node:fs';
import { resolve } from 'node:path';

export async function speechWav({ input, voice, base = 'http://127.0.0.1:8179' }) {
  const url = new URL(base);
  if (url.hostname !== '127.0.0.1') throw new Error('the voice server is asked on 127.0.0.1 only');
  const res = await fetch(new URL('/v1/audio/speech', url), {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ input, ...(voice ? { voice } : {}) }),
  });
  if (!res.ok) throw new Error(`voice server ${res.status}: ${await res.text()}`);
  return Buffer.from(await res.arrayBuffer());
}

if (process.argv[1] === new URL(import.meta.url).pathname) {
  const [input, out, voice] = process.argv.slice(2);
  if (!input || !out) throw new Error('usage: node do-work/voice.mjs "the words" OUT.wav [VOICE_ID]');
  const bytes = await speechWav({ input, voice });
  writeFileSync(resolve(out), bytes);
  console.log(JSON.stringify({ out: resolve(out), bytes: bytes.length, voice: voice ?? 'default' }));
}
