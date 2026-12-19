// do-work/data.mjs
// Reads one DATA row file from read-data/ beside this tool. Styles, emotions, visemes and stage size are rows there,
// never constants in code.
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));

export function readData(name) {
  return JSON.parse(readFileSync(join(HERE, '..', 'read-data', name), 'utf8'));
}
