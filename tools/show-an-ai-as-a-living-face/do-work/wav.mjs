// do-work/wav.mjs
// Reads a RIFF WAVE file into mono float samples in [-1, 1]. PCM 16, 24 and 32 bit, and IEEE float 32 bit.
import { readFileSync } from 'node:fs';

export function readWav(buffer) {
  if (buffer.toString('ascii', 0, 4) !== 'RIFF' || buffer.toString('ascii', 8, 12) !== 'WAVE') {
    throw new Error('not a RIFF WAVE file');
  }
  let fmt = null;
  let data = null;
  for (let p = 12; p + 8 <= buffer.length;) {
    const id = buffer.toString('ascii', p, p + 4);
    const size = buffer.readUInt32LE(p + 4);
    const body = p + 8;
    if (id === 'fmt ') {
      fmt = {
        format: buffer.readUInt16LE(body),
        channels: buffer.readUInt16LE(body + 2),
        sampleRate: buffer.readUInt32LE(body + 4),
        bits: buffer.readUInt16LE(body + 14),
      };
    }
    if (id === 'data') data = buffer.subarray(body, Math.min(buffer.length, body + size));
    p = body + size + (size & 1);
  }
  if (!fmt || !data) throw new Error('WAVE file has no fmt or data chunk');
  const isFloat = fmt.format === 3;
  if (!isFloat && fmt.format !== 1 && fmt.format !== 0xfffe) throw new Error(`WAVE format ${fmt.format} is not PCM or float`);
  const bytes = fmt.bits / 8;
  const frame = bytes * fmt.channels;
  const count = Math.floor(data.length / frame);
  const samples = new Float32Array(count);
  for (let i = 0; i < count; i++) {
    let sum = 0;
    for (let c = 0; c < fmt.channels; c++) {
      const o = i * frame + c * bytes;
      if (isFloat && fmt.bits === 32) sum += data.readFloatLE(o);
      else if (fmt.bits === 16) sum += data.readInt16LE(o) / 32768;
      else if (fmt.bits === 24) sum += data.readIntLE(o, 3) / 8388608;
      else if (fmt.bits === 32) sum += data.readInt32LE(o) / 2147483648;
      else throw new Error(`WAVE ${fmt.bits}-bit samples are not read here`);
    }
    samples[i] = sum / fmt.channels;
  }
  return { sampleRate: fmt.sampleRate, durationSec: count / fmt.sampleRate, samples };
}

export function readWavFile(path) {
  return readWav(readFileSync(path));
}
