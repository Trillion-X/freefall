/**
 * Hybrid Sync Transport Layer for `share-cursors-between-people-and-computers` (V80-19 #8).
 *
 * Zero external runtime dependencies — isomorphic ES module for both Browser and Node.js.
 *
 * Transports:
 * - `local_only`: Strict on-device mode (zero outbound network packets; refuses peers/cloud).
 * - `tailscale_p2p`: Zero-relay direct peer mesh over Tailscale (100.64.0.0/10, fd7a:115c:a1e0::/48,
 *   *.ts.net MagicDNS), RFC1918 LAN, or loopback with signed HMAC capability tokens & envelopes.
 * - `cloud_sync`: Provider-agnostic signed snapshot & delta relay (works with self-hosted HTTP/Postgres
 *   or optional managed Elestio Postgres — never vendor-locked).
 * - `hybrid_failover`: Prefers zero-COGS `tailscale_p2p`, fails over seamlessly to `cloud_sync` when
 *   P2P peers are unreachable, and recovers automatically when local mesh peers return.
 *
 * Invariants:
 * - Heavy AI compute (`stt`, `tts`, `vision`, `local_llm`) always executes on `local_device`;
 *   raw media/inference payloads are rejected fail-closed before touching any transport.
 * - Every actor (person, AI, script) uses the exact same signed envelope & capability path;
 *   `actorKind` and `madeBy` are recorded facts, never authorization branches.
 */

export const SYNC_PROTOCOL_VERSION = 1;
export const CAPABILITY_TOKEN_PREFIX = 'xdcap1';

export const DEFAULT_SYNC_POLICIES = Object.freeze({
  schema_version: 'sync-policies-v1',
  default_transport_mode: 'tailscale_p2p',
  heavy_compute_workloads: Object.freeze({
    stt: Object.freeze({
      execution: 'local_device',
      never_over_transport: true,
      allow_remote_payload: false,
      description: 'Speech-to-text microphone audio and transcription execute strictly on the local device.',
    }),
    tts: Object.freeze({
      execution: 'local_device',
      never_over_transport: true,
      allow_remote_payload: false,
      description: 'Text-to-speech synthesis executes on the local device; only short structured voice_state metadata and cues traverse sync.',
    }),
    vision: Object.freeze({
      execution: 'local_device',
      never_over_transport: true,
      allow_remote_payload: false,
      description: 'Camera frames, gesture landmark tensors, and vision inference execute on the local device.',
    }),
    local_llm: Object.freeze({
      execution: 'local_device',
      never_over_transport: true,
      allow_remote_payload: false,
      description: 'Local LLM prompts, KV caches, weights, and completions stay on the local device; only tiny structured layer cards and deltas traverse sync.',
    }),
  }),
  allowed_delta_operations: Object.freeze([
    'add_layer',
    'update_cursor',
    'pin_card',
    'voice_state',
    'dissolve_actor',
  ]),
  forbidden_operations: Object.freeze([
    'stt',
    'tts',
    'vision',
    'local_llm',
    'raw_audio',
    'raw_video',
    'inference_request',
    'inference_response',
  ]),
  forbidden_payload_keys: Object.freeze([
    'audioBuffer',
    'audio_buffer',
    'audioBytes',
    'audio_bytes',
    'pcm',
    'pcmFrame',
    'pcm_frame',
    'videoFrame',
    'video_frame',
    'rawFrame',
    'raw_frame',
    'imageBytes',
    'image_bytes',
    'imageTensor',
    'image_tensor',
    'modelWeights',
    'model_weights',
    'embeddingTensor',
    'embedding_tensor',
    'llmPrompt',
    'llm_prompt',
    'llmCompletion',
    'llm_completion',
    'sttAudio',
    'stt_audio',
    'ttsAudio',
    'tts_audio',
    'visionFrame',
    'vision_frame',
  ]),
  max_delta_payload_bytes: 16384,
  max_envelope_clock_skew_ms: 300000,
  allowed_p2p_networks: Object.freeze({
    tailscale_cgnat: Object.freeze(['100.64.0.0/10']),
    tailscale_ipv6: Object.freeze(['fd7a:115c:a1e0::/48']),
    tailscale_magicdns_suffixes: Object.freeze(['.ts.net']),
    lan_rfc1918: Object.freeze(['10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16']),
    lan_mdns_suffixes: Object.freeze(['.local']),
    loopback: Object.freeze(['127.0.0.0/8', '::1', 'localhost']),
  }),
  transport_modes: Object.freeze({
    local_only: Object.freeze({
      network_egress: false,
      local_mesh_only: true,
      p2p_enabled: false,
      cloud_enabled: false,
      primary: 'local_only',
      failover_to: null,
      zero_cogs: true,
      requires_signed_envelope: false,
    }),
    tailscale_p2p: Object.freeze({
      network_egress: true,
      local_mesh_only: true,
      p2p_enabled: true,
      cloud_enabled: false,
      primary: 'tailscale_p2p',
      failover_to: null,
      zero_cogs: true,
      requires_signed_envelope: true,
    }),
    cloud_sync: Object.freeze({
      network_egress: true,
      local_mesh_only: false,
      p2p_enabled: false,
      cloud_enabled: true,
      primary: 'cloud_sync',
      failover_to: null,
      zero_cogs: false,
      requires_signed_envelope: true,
      provider_agnostic: true,
    }),
    hybrid_failover: Object.freeze({
      network_egress: true,
      local_mesh_only: false,
      p2p_enabled: true,
      cloud_enabled: true,
      primary: 'tailscale_p2p',
      failover_to: 'cloud_sync',
      failover_after_consecutive_failures: 1,
      recovery_probe_interval_ms: 15000,
      zero_cogs_on_primary: true,
      requires_signed_envelope: true,
      provider_agnostic: true,
    }),
  }),
});

export const VALID_TRANSPORT_MODES = Object.freeze(Object.keys(DEFAULT_SYNC_POLICIES.transport_modes));

// ---------------------------------------------------------------------------
// Structured Error Hierarchy (fail-closed diagnostics)
// ---------------------------------------------------------------------------

export class SyncTransportError extends Error {
  constructor(message, code = 'SYNC_TRANSPORT_ERROR', details = {}) {
    super(message);
    this.name = 'SyncTransportError';
    this.code = code;
    this.details = details;
  }
}

export class TransportAddressError extends SyncTransportError {
  constructor(message, details = {}) {
    super(message, 'INVALID_P2P_ADDRESS', details);
    this.name = 'TransportAddressError';
  }
}

export class EnvelopeVerificationError extends SyncTransportError {
  constructor(message, code = 'ENVELOPE_VERIFICATION_FAILED', details = {}) {
    super(message, code, details);
    this.name = 'EnvelopeVerificationError';
  }
}

export class HeavyComputePolicyError extends SyncTransportError {
  constructor(message, details = {}) {
    super(message, 'HEAVY_COMPUTE_LEAK_BLOCKED', details);
    this.name = 'HeavyComputePolicyError';
  }
}

export class LocalOnlyPrivacyError extends SyncTransportError {
  constructor(message, details = {}) {
    super(message, 'LOCAL_ONLY_PRIVACY_VIOLATION', details);
    this.name = 'LocalOnlyPrivacyError';
  }
}

// ---------------------------------------------------------------------------
// Zero-Dependency Pure-JS SHA-256 & RFC 2104 HMAC-SHA256 (Browser + Node)
// ---------------------------------------------------------------------------

const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder();

const SHA256_K = new Uint32Array([
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]);

function toBytes(input) {
  if (input instanceof Uint8Array) return input;
  if (typeof input === 'string') return textEncoder.encode(input);
  if (input instanceof ArrayBuffer) return new Uint8Array(input);
  throw new TypeError('Expected string, Uint8Array, or ArrayBuffer');
}

function bytesToHex(bytes) {
  let out = '';
  for (let i = 0; i < bytes.length; i += 1) {
    out += bytes[i].toString(16).padStart(2, '0');
  }
  return out;
}

export function sha256Bytes(input) {
  const msg = toBytes(input);
  const bitLenHi = Math.floor((msg.length * 8) / 0x100000000);
  const bitLenLo = (msg.length * 8) >>> 0;

  const paddedLen = (((msg.length + 9 + 63) >> 6) << 6);
  const padded = new Uint8Array(paddedLen);
  padded.set(msg);
  padded[msg.length] = 0x80;
  const dv = new DataView(padded.buffer);
  dv.setUint32(paddedLen - 8, bitLenHi, false);
  dv.setUint32(paddedLen - 4, bitLenLo, false);

  let h0 = 0x6a09e667;
  let h1 = 0xbb67ae85;
  let h2 = 0x3c6ef372;
  let h3 = 0xa54ff53a;
  let h4 = 0x510e527f;
  let h5 = 0x9b05688c;
  let h6 = 0x1f83d9ab;
  let h7 = 0x5be0cd19;

  const w = new Uint32Array(64);
  for (let offset = 0; offset < paddedLen; offset += 64) {
    for (let i = 0; i < 16; i += 1) {
      w[i] = dv.getUint32(offset + i * 4, false);
    }
    for (let i = 16; i < 64; i += 1) {
      const s0 = ((w[i - 15] >>> 7) | (w[i - 15] << 25)) ^ ((w[i - 15] >>> 18) | (w[i - 15] << 14)) ^ (w[i - 15] >>> 3);
      const s1 = ((w[i - 2] >>> 17) | (w[i - 2] << 15)) ^ ((w[i - 2] >>> 19) | (w[i - 2] << 13)) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
    }

    let a = h0;
    let b = h1;
    let c = h2;
    let d = h3;
    let e = h4;
    let f = h5;
    let g = h6;
    let h = h7;

    for (let i = 0; i < 64; i += 1) {
      const S1 = ((e >>> 6) | (e << 26)) ^ ((e >>> 11) | (e << 21)) ^ ((e >>> 25) | (e << 7));
      const ch = (e & f) ^ (~e & g);
      const temp1 = (h + S1 + ch + SHA256_K[i] + w[i]) >>> 0;
      const S0 = ((a >>> 2) | (a << 30)) ^ ((a >>> 13) | (a << 19)) ^ ((a >>> 22) | (a << 10));
      const maj = (a & b) ^ (a & c) ^ (b & c);
      const temp2 = (S0 + maj) >>> 0;

      h = g;
      g = f;
      f = e;
      e = (d + temp1) >>> 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) >>> 0;
    }

    h0 = (h0 + a) >>> 0;
    h1 = (h1 + b) >>> 0;
    h2 = (h2 + c) >>> 0;
    h3 = (h3 + d) >>> 0;
    h4 = (h4 + e) >>> 0;
    h5 = (h5 + f) >>> 0;
    h6 = (h6 + g) >>> 0;
    h7 = (h7 + h) >>> 0;
  }

  const out = new Uint8Array(32);
  const outView = new DataView(out.buffer);
  outView.setUint32(0, h0, false);
  outView.setUint32(4, h1, false);
  outView.setUint32(8, h2, false);
  outView.setUint32(12, h3, false);
  outView.setUint32(16, h4, false);
  outView.setUint32(20, h5, false);
  outView.setUint32(24, h6, false);
  outView.setUint32(28, h7, false);
  return out;
}

export function sha256Hex(input) {
  return bytesToHex(sha256Bytes(input));
}

export function hmacSha256Hex(secret, message) {
  if (typeof secret !== 'string' || secret.length === 0) {
    throw new EnvelopeVerificationError('HMAC secret must be a non-empty string', 'MISSING_SECRET');
  }
  const blockSize = 64;
  let keyBytes = toBytes(secret);
  if (keyBytes.length > blockSize) {
    keyBytes = sha256Bytes(keyBytes);
  }
  const paddedKey = new Uint8Array(blockSize);
  paddedKey.set(keyBytes);

  const oKeyPad = new Uint8Array(blockSize);
  const iKeyPad = new Uint8Array(blockSize);
  for (let i = 0; i < blockSize; i += 1) {
    oKeyPad[i] = paddedKey[i] ^ 0x5c;
    iKeyPad[i] = paddedKey[i] ^ 0x36;
  }

  const msgBytes = toBytes(message);
  const innerInput = new Uint8Array(blockSize + msgBytes.length);
  innerInput.set(iKeyPad, 0);
  innerInput.set(msgBytes, blockSize);
  const innerHash = sha256Bytes(innerInput);

  const outerInput = new Uint8Array(blockSize + innerHash.length);
  outerInput.set(oKeyPad, 0);
  outerInput.set(innerHash, blockSize);
  return bytesToHex(sha256Bytes(outerInput));
}

export function constantTimeEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string') return false;
  const ab = toBytes(a);
  const bb = toBytes(b);
  if (ab.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ab.length; i += 1) {
    diff |= ab[i] ^ bb[i];
  }
  return diff === 0;
}

function base64UrlEncode(str) {
  const bytes = toBytes(str);
  let binary = '';
  for (let i = 0; i < bytes.length; i += 1) {
    binary += String.fromCharCode(bytes[i]);
  }
  const b64 = typeof btoa === 'function'
    ? btoa(binary)
    : Buffer.from(bytes).toString('base64');
  return b64.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
}

function base64UrlDecode(b64url) {
  if (typeof b64url !== 'string' || !/^[A-Za-z0-9_-]+$/.test(b64url)) {
    throw new EnvelopeVerificationError('Malformed base64url segment', 'MALFORMED_TOKEN');
  }
  const padded = b64url.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - (b64url.length % 4)) % 4);
  if (typeof atob === 'function') {
    const binary = atob(padded);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i += 1) {
      bytes[i] = binary.charCodeAt(i);
    }
    return textDecoder.decode(bytes);
  }
  return Buffer.from(padded, 'base64').toString('utf8');
}

export function canonicalizeJson(value) {
  if (value === null || typeof value !== 'object') {
    return JSON.stringify(value);
  }
  if (Array.isArray(value)) {
    return `[${value.map((item) => (item === undefined ? 'null' : canonicalizeJson(item))).join(',')}]`;
  }
  const keys = Object.keys(value)
    .filter((k) => value[k] !== undefined)
    .sort();
  return `{${keys.map((k) => `${JSON.stringify(k)}:${canonicalizeJson(value[k])}`).join(',')}}`;
}

function generateId(prefix = 'env') {
  if (globalThis.crypto && typeof globalThis.crypto.randomUUID === 'function') {
    return `${prefix}:${globalThis.crypto.randomUUID()}`;
  }
  const rand = Math.random().toString(16).slice(2) + Date.now().toString(16);
  return `${prefix}:${sha256Hex(rand).slice(0, 24)}`;
}

// ---------------------------------------------------------------------------
// Tailscale CGNAT / MagicDNS / RFC1918 LAN / Loopback Address Validation
// ---------------------------------------------------------------------------

function extractHostFromAddress(rawAddress) {
  if (typeof rawAddress !== 'string') return null;
  const trimmed = rawAddress.trim();
  if (!trimmed || /\s/.test(trimmed) || trimmed.includes('@')) return null;

  let candidate = trimmed;
  if (/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(candidate)) {
    try {
      const parsed = new URL(candidate);
      if (parsed.username || parsed.password) return null;
      candidate = parsed.hostname;
    } catch {
      return null;
    }
  } else if (candidate.startsWith('[')) {
    const endIdx = candidate.indexOf(']');
    if (endIdx < 2) return null;
    const after = candidate.slice(endIdx + 1);
    if (after && !/^:\d{1,5}$/.test(after)) return null;
    candidate = candidate.slice(1, endIdx);
  } else {
    const colonCount = (candidate.match(/:/g) || []).length;
    if (colonCount === 1) {
      const [h, p] = candidate.split(':');
      if (!/^\d{1,5}$/.test(p)) return null;
      const port = Number(p);
      if (port < 1 || port > 65535) return null;
      candidate = h;
    }
    if (candidate.includes('/')) return null;
  }

  return candidate.replace(/^\[|\]$/g, '').replace(/\.$/, '').toLowerCase() || null;
}

function parseStrictIpv4(host) {
  const parts = host.split('.');
  if (parts.length !== 4) return null;
  const octets = [];
  for (const part of parts) {
    if (!/^\d{1,3}$/.test(part)) return null;
    if (part.length > 1 && part.startsWith('0')) return null; // Reject octal/leading-zero spoofing
    const n = Number(part);
    if (n < 0 || n > 255) return null;
    octets.push(n);
  }
  return octets;
}

function isValidDnsLabel(label) {
  return label.length >= 1 && label.length <= 63 && /^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$/.test(label);
}

function isValidHostnameWithSuffix(host, suffix) {
  if (!host.endsWith(suffix)) return false;
  const prefix = host.slice(0, -suffix.length);
  if (!prefix) return false;
  const labels = prefix.split('.');
  return labels.length >= 1 && labels.every(isValidDnsLabel);
}

function normalizeIpv6(host) {
  if (!host.includes(':')) return null;
  const raw = host.split('%')[0]; // Strip zone id if present
  if (!/^[0-9a-f:]+$/.test(raw)) return null;
  const halves = raw.split('::');
  if (halves.length > 2) return null;
  const left = halves[0] ? halves[0].split(':') : [];
  const right = halves.length === 2 && halves[1] ? halves[1].split(':') : [];
  const missing = 8 - (left.length + right.length);
  if (halves.length === 1 && left.length !== 8) return null;
  if (halves.length === 2 && missing < 1) return null;
  const groups = halves.length === 2
    ? [...left, ...Array(missing).fill('0'), ...right]
    : left;
  if (groups.length !== 8) return null;
  if (!groups.every((g) => /^[0-9a-f]{1,4}$/.test(g))) return null;
  return groups.map((g) => g.padStart(4, '0')).join(':');
}

/**
 * Classifies a peer address for `tailscale_p2p` mesh eligibility.
 * Accepts ONLY Tailscale CGNAT (100.64.0.0/10), Tailscale IPv6 (fd7a:115c:a1e0::/48),
 * Tailscale MagicDNS (*.ts.net), RFC1918 LAN (10/8, 172.16/12, 192.168/16, *.local),
 * and loopback (127.0.0.0/8, ::1, localhost). Everything else fails closed.
 */
export function classifyPeerAddress(address) {
  const host = extractHostFromAddress(address);
  if (!host) {
    return { ok: false, host: null, network: 'invalid', reason: 'Malformed or empty peer address' };
  }

  if (host === 'localhost') {
    return { ok: true, host, network: 'loopback', reason: 'Loopback hostname' };
  }

  const ipv4 = parseStrictIpv4(host);
  if (ipv4) {
    const [a, b] = ipv4;
    if (a === 100 && b >= 64 && b <= 127) {
      return { ok: true, host, network: 'tailscale_cgnat', reason: 'Tailscale CGNAT 100.64.0.0/10' };
    }
    if (a === 10) {
      return { ok: true, host, network: 'lan_rfc1918', reason: 'RFC1918 LAN 10.0.0.0/8' };
    }
    if (a === 172 && b >= 16 && b <= 31) {
      return { ok: true, host, network: 'lan_rfc1918', reason: 'RFC1918 LAN 172.16.0.0/12' };
    }
    if (a === 192 && b === 168) {
      return { ok: true, host, network: 'lan_rfc1918', reason: 'RFC1918 LAN 192.168.0.0/16' };
    }
    if (a === 127) {
      return { ok: true, host, network: 'loopback', reason: 'IPv4 loopback 127.0.0.0/8' };
    }
    return {
      ok: false,
      host,
      network: 'public_or_disallowed_ipv4',
      reason: `IPv4 ${host} is outside Tailscale CGNAT (100.64.0.0/10), RFC1918 LAN, and loopback`,
    };
  }

  const ipv6 = normalizeIpv6(host);
  if (ipv6) {
    if (ipv6 === '0000:0000:0000:0000:0000:0000:0000:0001') {
      return { ok: true, host, network: 'loopback', reason: 'IPv6 loopback ::1' };
    }
    if (ipv6.startsWith('fd7a:115c:a1e0:')) {
      return { ok: true, host, network: 'tailscale_ipv6', reason: 'Tailscale IPv6 fd7a:115c:a1e0::/48' };
    }
    return {
      ok: false,
      host,
      network: 'public_or_disallowed_ipv6',
      reason: `IPv6 ${host} is outside Tailscale ULA (fd7a:115c:a1e0::/48) and loopback`,
    };
  }

  if (isValidHostnameWithSuffix(host, '.ts.net')) {
    return { ok: true, host, network: 'tailscale_magicdns', reason: 'Tailscale MagicDNS *.ts.net' };
  }
  if (isValidHostnameWithSuffix(host, '.local')) {
    return { ok: true, host, network: 'lan_mdns', reason: 'Local mDNS *.local' };
  }

  return {
    ok: false,
    host,
    network: 'public_or_disallowed_host',
    reason: `Host ${host} is not a Tailscale (*.ts.net), LAN (*.local), or loopback address`,
  };
}

export function validateLocalMeshAddress(address) {
  const result = classifyPeerAddress(address);
  if (!result.ok) {
    throw new TransportAddressError(result.reason, { address, classification: result });
  }
  return result;
}

// ---------------------------------------------------------------------------
// Local Heavy Compute Policy Enforcement
// ---------------------------------------------------------------------------

export function getHeavyComputePolicy(workload, policy = DEFAULT_SYNC_POLICIES) {
  const entry = policy?.heavy_compute_workloads?.[workload];
  if (!entry) {
    return null;
  }
  return { workload, ...entry };
}

export function assertNoHeavyComputeLeak(delta, policy = DEFAULT_SYNC_POLICIES) {
  if (!delta || typeof delta !== 'object') {
    throw new HeavyComputePolicyError('Sync delta must be a structured object');
  }

  const op = delta.op;
  const allowedOps = new Set(policy.allowed_delta_operations || DEFAULT_SYNC_POLICIES.allowed_delta_operations);
  const forbiddenOps = new Set(policy.forbidden_operations || DEFAULT_SYNC_POLICIES.forbidden_operations);
  const heavyWorkloads = new Set(Object.keys(policy.heavy_compute_workloads || DEFAULT_SYNC_POLICIES.heavy_compute_workloads));

  if (typeof op !== 'string' || !op.trim()) {
    throw new HeavyComputePolicyError('Sync delta missing required `op` field', { op });
  }
  if (forbiddenOps.has(op) || heavyWorkloads.has(op)) {
    throw new HeavyComputePolicyError(
      `Operation "${op}" is a local-device heavy compute workload and may never traverse sync transport`,
      { op, execution: 'local_device' }
    );
  }
  if (!allowedOps.has(op)) {
    throw new HeavyComputePolicyError(
      `Operation "${op}" is not an allowed lightweight layer delta (${Array.from(allowedOps).join(', ')})`,
      { op }
    );
  }

  const forbiddenKeys = new Set(
    (policy.forbidden_payload_keys || DEFAULT_SYNC_POLICIES.forbidden_payload_keys).map((k) => k.toLowerCase())
  );

  const payload = delta.payload ?? {};
  if (typeof payload !== 'object' || payload === null || Array.isArray(payload)) {
    throw new HeavyComputePolicyError('Sync delta `payload` must be a plain structured object', { op });
  }

  const visited = new WeakSet();
  function inspectNode(node, path, depth) {
    if (depth > 16) {
      throw new HeavyComputePolicyError(`Delta payload nesting too deep at ${path}`, { op, path });
    }
    if (node === null || node === undefined) return;
    if (ArrayBuffer.isView(node) || node instanceof ArrayBuffer) {
      throw new HeavyComputePolicyError(
        `Raw binary buffer at "${path}" is blocked from sync transport (heavy media/inference stays on local_device)`,
        { op, path }
      );
    }
    if (typeof node === 'string') {
      if (/^data:(audio\/[^;]+|video\/[^;]+|application\/octet-stream);/i.test(node)) {
        throw new HeavyComputePolicyError(
          `Raw media data URI at "${path}" is blocked from sync transport (stays on local_device)`,
          { op, path }
        );
      }
      return;
    }
    if (typeof node !== 'object') return;
    if (visited.has(node)) {
      throw new HeavyComputePolicyError(`Circular reference detected in delta payload at ${path}`, { op, path });
    }
    visited.add(node);

    if (Array.isArray(node)) {
      for (let i = 0; i < node.length; i += 1) {
        inspectNode(node[i], `${path}[${i}]`, depth + 1);
      }
      return;
    }

    // Check explicit heavy compute offload attempts
    if (
      typeof node.workload === 'string' &&
      heavyWorkloads.has(node.workload.toLowerCase()) &&
      node.execution !== 'local_device'
    ) {
      throw new HeavyComputePolicyError(
        `Heavy compute workload "${node.workload}" must stay execution="local_device" (refused at ${path})`,
        { op, path, workload: node.workload }
      );
    }

    for (const [key, val] of Object.entries(node)) {
      const nextPath = path ? `${path}.${key}` : key;
      if (forbiddenKeys.has(key.toLowerCase())) {
        throw new HeavyComputePolicyError(
          `Forbidden heavy-compute / raw-media payload field "${key}" blocked at ${nextPath}`,
          { op, key, path: nextPath }
        );
      }
      inspectNode(val, nextPath, depth + 1);
    }
  }

  inspectNode(payload, 'payload', 0);

  const maxBytes = Number(policy.max_delta_payload_bytes || DEFAULT_SYNC_POLICIES.max_delta_payload_bytes);
  const serialized = canonicalizeJson(payload);
  const byteLength = toBytes(serialized).length;
  if (byteLength > maxBytes) {
    throw new HeavyComputePolicyError(
      `Delta payload size (${byteLength} bytes) exceeds lightweight sync cap (${maxBytes} bytes)`,
      { op, byteLength, maxBytes }
    );
  }

  return { ok: true, op, byteLength };
}

// ---------------------------------------------------------------------------
// Signed Room Capability Tokens & Delta Envelopes (HMAC-SHA256)
// ---------------------------------------------------------------------------

export function issueRoomCapabilityToken({
  roomId,
  spaceId,
  actorId,
  actorKind = 'person',
  role = 'member',
  capabilities = ['read', 'write'],
  secret,
  issuedAt = Date.now(),
  expiresAt = issuedAt + 3600_000,
}) {
  if (!roomId || typeof roomId !== 'string') throw new EnvelopeVerificationError('roomId is required', 'INVALID_TOKEN_PARAMS');
  if (!actorId || typeof actorId !== 'string') throw new EnvelopeVerificationError('actorId is required', 'INVALID_TOKEN_PARAMS');
  if (!secret || typeof secret !== 'string') throw new EnvelopeVerificationError('secret is required', 'MISSING_SECRET');

  const claims = {
    v: SYNC_PROTOCOL_VERSION,
    roomId,
    spaceId: spaceId || roomId,
    actorId,
    actorKind,
    role,
    capabilities: Array.from(new Set(capabilities)).sort(),
    issuedAt: Math.trunc(issuedAt),
    expiresAt: Math.trunc(expiresAt),
  };
  const encoded = base64UrlEncode(canonicalizeJson(claims));
  const sig = hmacSha256Hex(secret, `${CAPABILITY_TOKEN_PREFIX}.${encoded}`);
  return `${CAPABILITY_TOKEN_PREFIX}.${encoded}.${sig}`;
}

export function verifyRoomCapabilityToken(token, {
  secret,
  expectedRoomId,
  expectedSpaceId,
  requiredCapability,
  now = Date.now(),
} = {}) {
  if (typeof token !== 'string') {
    throw new EnvelopeVerificationError('Capability token must be a string', 'MALFORMED_TOKEN');
  }
  const parts = token.split('.');
  if (parts.length !== 3 || parts[0] !== CAPABILITY_TOKEN_PREFIX) {
    throw new EnvelopeVerificationError('Invalid capability token prefix or structure', 'MALFORMED_TOKEN');
  }
  const [, encoded, providedSig] = parts;
  const expectedSig = hmacSha256Hex(secret, `${CAPABILITY_TOKEN_PREFIX}.${encoded}`);
  if (!constantTimeEqual(providedSig, expectedSig)) {
    throw new EnvelopeVerificationError('Capability token signature mismatch (tampered)', 'INVALID_SIGNATURE');
  }

  let claims;
  try {
    claims = JSON.parse(base64UrlDecode(encoded));
  } catch {
    throw new EnvelopeVerificationError('Capability token payload is not valid JSON', 'MALFORMED_TOKEN');
  }

  if (typeof claims.expiresAt === 'number' && now > claims.expiresAt) {
    throw new EnvelopeVerificationError('Capability token expired', 'TOKEN_EXPIRED', { expiresAt: claims.expiresAt, now });
  }
  if (expectedRoomId && claims.roomId !== expectedRoomId) {
    throw new EnvelopeVerificationError('Capability token room mismatch', 'ROOM_MISMATCH', {
      expectedRoomId,
      actualRoomId: claims.roomId,
    });
  }
  if (expectedSpaceId && claims.spaceId !== expectedSpaceId) {
    throw new EnvelopeVerificationError('Capability token space mismatch', 'SPACE_MISMATCH', {
      expectedSpaceId,
      actualSpaceId: claims.spaceId,
    });
  }
  if (requiredCapability && (!Array.isArray(claims.capabilities) || !claims.capabilities.includes(requiredCapability))) {
    throw new EnvelopeVerificationError(
      `Capability token lacks required capability "${requiredCapability}"`,
      'MISSING_CAPABILITY',
      { requiredCapability }
    );
  }
  return claims;
}

export function signSyncEnvelope(delta, {
  secret,
  roomId,
  spaceId,
  actorId,
  actorKind = 'person',
  madeBy,
  seq = 1,
  sentAt = Date.now(),
  envelopeId = generateId('env'),
  capabilityToken = null,
  policy = DEFAULT_SYNC_POLICIES,
} = {}) {
  const effectiveRoomId = delta.roomId || roomId;
  const effectiveSpaceId = delta.spaceId || spaceId || effectiveRoomId;
  const effectiveActorId = delta.actorId || actorId;
  const effectiveActorKind = delta.actorKind || actorKind || 'person';
  const effectiveMadeBy = delta.madeBy || madeBy || effectiveActorId;

  if (!effectiveRoomId) throw new EnvelopeVerificationError('Envelope missing roomId', 'MISSING_ROOM_ID');
  if (!effectiveActorId) throw new EnvelopeVerificationError('Envelope missing actorId', 'MISSING_ACTOR_ID');

  assertNoHeavyComputeLeak(delta, policy);

  const payload = delta.payload ?? {};
  const payloadCanonical = canonicalizeJson(payload);
  const payloadHash = `sha256:${sha256Hex(payloadCanonical)}`;

  const core = {
    version: SYNC_PROTOCOL_VERSION,
    envelopeId,
    roomId: effectiveRoomId,
    spaceId: effectiveSpaceId,
    op: delta.op,
    actorId: effectiveActorId,
    actorKind: effectiveActorKind,
    madeBy: effectiveMadeBy,
    seq: Number(seq),
    sentAt: Math.trunc(sentAt),
    payloadHash,
    payload,
  };
  if (capabilityToken) {
    core.capabilityToken = capabilityToken;
  }

  const signature = `hmac-sha256:${hmacSha256Hex(secret, canonicalizeJson(core))}`;
  return { ...core, signature };
}

export function verifySyncEnvelope(envelope, {
  secret,
  expectedRoomId,
  expectedSpaceId,
  requireCapabilityToken = false,
  requiredCapability = 'write',
  maxSkewMs = DEFAULT_SYNC_POLICIES.max_envelope_clock_skew_ms,
  now = Date.now(),
  policy = DEFAULT_SYNC_POLICIES,
} = {}) {
  if (!envelope || typeof envelope !== 'object') {
    throw new EnvelopeVerificationError('Envelope must be an object', 'MALFORMED_ENVELOPE');
  }
  if (envelope.version !== SYNC_PROTOCOL_VERSION) {
    throw new EnvelopeVerificationError(`Unsupported envelope version: ${envelope.version}`, 'UNSUPPORTED_VERSION');
  }
  if (typeof envelope.signature !== 'string' || !envelope.signature.startsWith('hmac-sha256:')) {
    throw new EnvelopeVerificationError('Envelope missing hmac-sha256 signature', 'MISSING_SIGNATURE');
  }

  const { signature, ...unsigned } = envelope;
  const providedSig = signature.slice('hmac-sha256:'.length);
  const expectedSig = hmacSha256Hex(secret, canonicalizeJson(unsigned));
  if (!constantTimeEqual(providedSig, expectedSig)) {
    throw new EnvelopeVerificationError('Envelope HMAC signature verification failed (tampered)', 'INVALID_SIGNATURE');
  }

  const actualPayloadHash = `sha256:${sha256Hex(canonicalizeJson(unsigned.payload ?? {}))}`;
  if (!constantTimeEqual(unsigned.payloadHash || '', actualPayloadHash)) {
    throw new EnvelopeVerificationError('Envelope payload hash mismatch', 'PAYLOAD_HASH_MISMATCH');
  }

  if (expectedRoomId && unsigned.roomId !== expectedRoomId) {
    throw new EnvelopeVerificationError('Envelope roomId mismatch', 'ROOM_MISMATCH');
  }
  if (expectedSpaceId && unsigned.spaceId !== expectedSpaceId) {
    throw new EnvelopeVerificationError('Envelope spaceId mismatch', 'SPACE_MISMATCH');
  }
  if (typeof maxSkewMs === 'number' && maxSkewMs >= 0 && typeof unsigned.sentAt === 'number') {
    if (Math.abs(now - unsigned.sentAt) > maxSkewMs) {
      throw new EnvelopeVerificationError('Envelope timestamp outside allowed clock skew window', 'CLOCK_SKEW_EXCEEDED', {
        sentAt: unsigned.sentAt,
        now,
        maxSkewMs,
      });
    }
  }

  if (requireCapabilityToken || unsigned.capabilityToken) {
    const claims = verifyRoomCapabilityToken(unsigned.capabilityToken, {
      secret,
      expectedRoomId: expectedRoomId || unsigned.roomId,
      expectedSpaceId: expectedSpaceId || unsigned.spaceId,
      requiredCapability,
      now,
    });
    if (claims.actorId !== unsigned.actorId) {
      throw new EnvelopeVerificationError(
        'Envelope actorId does not match capability token actorId',
        'ACTOR_MISMATCH',
        { tokenActorId: claims.actorId, envelopeActorId: unsigned.actorId }
      );
    }
  }

  assertNoHeavyComputeLeak(unsigned, policy);
  return { ok: true, envelope };
}

export function signLayerSnapshot(snapshotData, {
  secret,
  roomId,
  spaceId,
  actorId,
  actorKind = 'person',
  version = 1,
  savedAt = Date.now(),
  policy = DEFAULT_SYNC_POLICIES,
} = {}) {
  const payload = snapshotData ?? {};
  // Ensure snapshots also never embed raw audio/video/inference buffers
  assertNoHeavyComputeLeak({ op: 'add_layer', payload }, policy);
  const core = {
    kind: 'xdive-layer-snapshot-v1',
    roomId,
    spaceId: spaceId || roomId,
    actorId,
    actorKind,
    version: Number(version),
    savedAt: Math.trunc(savedAt),
    stateHash: `sha256:${sha256Hex(canonicalizeJson(payload))}`,
    state: payload,
  };
  const signature = `hmac-sha256:${hmacSha256Hex(secret, canonicalizeJson(core))}`;
  return { ...core, signature };
}

export function verifyLayerSnapshot(snapshot, {
  secret,
  expectedRoomId,
  policy = DEFAULT_SYNC_POLICIES,
} = {}) {
  if (!snapshot || typeof snapshot !== 'object' || snapshot.kind !== 'xdive-layer-snapshot-v1') {
    throw new EnvelopeVerificationError('Invalid layer snapshot document', 'MALFORMED_SNAPSHOT');
  }
  if (typeof snapshot.signature !== 'string' || !snapshot.signature.startsWith('hmac-sha256:')) {
    throw new EnvelopeVerificationError('Snapshot missing hmac-sha256 signature', 'MISSING_SIGNATURE');
  }
  const { signature, ...unsigned } = snapshot;
  const expectedSig = hmacSha256Hex(secret, canonicalizeJson(unsigned));
  if (!constantTimeEqual(signature.slice('hmac-sha256:'.length), expectedSig)) {
    throw new EnvelopeVerificationError('Snapshot signature verification failed (tampered)', 'INVALID_SIGNATURE');
  }
  const computedHash = `sha256:${sha256Hex(canonicalizeJson(unsigned.state ?? {}))}`;
  if (!constantTimeEqual(unsigned.stateHash || '', computedHash)) {
    throw new EnvelopeVerificationError('Snapshot state hash mismatch', 'PAYLOAD_HASH_MISMATCH');
  }
  if (expectedRoomId && unsigned.roomId !== expectedRoomId) {
    throw new EnvelopeVerificationError('Snapshot roomId mismatch', 'ROOM_MISMATCH');
  }
  assertNoHeavyComputeLeak({ op: 'add_layer', payload: unsigned.state ?? {} }, policy);
  return { ok: true, snapshot };
}

// ---------------------------------------------------------------------------
// Minimal Event Bus Helper
// ---------------------------------------------------------------------------

class SimpleEmitter {
  constructor() {
    this._listeners = new Map();
  }

  on(event, fn) {
    if (typeof fn !== 'function') return () => {};
    if (!this._listeners.has(event)) {
      this._listeners.set(event, new Set());
    }
    this._listeners.get(event).add(fn);
    return () => this.off(event, fn);
  }

  off(event, fn) {
    const set = this._listeners.get(event);
    if (set) set.delete(fn);
  }

  emit(event, payload) {
    const set = this._listeners.get(event);
    if (!set) return;
    for (const fn of Array.from(set)) {
      fn(payload);
    }
  }

  clear() {
    this._listeners.clear();
  }
}

// ---------------------------------------------------------------------------
// Transport A: Tailscale / LAN Zero-Relay P2P Mesh (`tailscale_p2p`)
// ---------------------------------------------------------------------------

export class TailscaleP2PTransport {
  constructor({
    roomId,
    spaceId,
    actorId,
    actorKind = 'person',
    role = 'member',
    secret,
    capabilityToken = null,
    localAddress = '127.0.0.1',
    requireCapabilityToken = true,
    policy = DEFAULT_SYNC_POLICIES,
    nowFn = () => Date.now(),
  }) {
    if (!roomId) throw new SyncTransportError('TailscaleP2PTransport requires roomId', 'MISSING_ROOM_ID');
    if (!actorId) throw new SyncTransportError('TailscaleP2PTransport requires actorId', 'MISSING_ACTOR_ID');
    if (!secret) throw new SyncTransportError('TailscaleP2PTransport requires HMAC secret', 'MISSING_SECRET');

    this.transportKind = 'tailscale_p2p';
    this.roomId = roomId;
    this.spaceId = spaceId || roomId;
    this.actorId = actorId;
    this.actorKind = actorKind;
    this.role = role;
    this.secret = secret;
    this.requireCapabilityToken = requireCapabilityToken;
    this.policy = policy;
    this.nowFn = nowFn;
    this.localAddressInfo = validateLocalMeshAddress(localAddress);
    this.localAddress = localAddress;

    this.capabilityToken = capabilityToken || issueRoomCapabilityToken({
      roomId: this.roomId,
      spaceId: this.spaceId,
      actorId: this.actorId,
      actorKind: this.actorKind,
      role: this.role,
      capabilities: role === 'read-only' ? ['read'] : ['read', 'write'],
      secret: this.secret,
      issuedAt: this.nowFn(),
    });

    this._seq = 0;
    this._peers = new Map();
    this._seenEnvelopeIds = new Set();
    this._emitter = new SimpleEmitter();
  }

  on(event, fn) {
    return this._emitter.on(event, fn);
  }

  off(event, fn) {
    this._emitter.off(event, fn);
  }

  addPeer({ peerId, actorId, actorKind = 'person', address, sendFn, pingFn }) {
    if (!peerId) throw new SyncTransportError('addPeer requires peerId', 'INVALID_PEER');
    const addrInfo = validateLocalMeshAddress(address);
    const record = {
      peerId,
      actorId: actorId || peerId,
      actorKind,
      address,
      network: addrInfo.network,
      host: addrInfo.host,
      sendFn: typeof sendFn === 'function' ? sendFn : null,
      pingFn: typeof pingFn === 'function' ? pingFn : null,
      status: 'connected',
      rttMs: null,
      emaRttMs: null,
      lastSeenAt: this.nowFn(),
      packetsSent: 0,
      packetsReceived: 0,
      failures: 0,
    };
    this._peers.set(peerId, record);
    this._emitter.emit('peer:added', this._publicPeerView(record));
    return this._publicPeerView(record);
  }

  removePeer(peerId) {
    const existed = this._peers.delete(peerId);
    if (existed) {
      this._emitter.emit('peer:removed', { peerId });
    }
    return existed;
  }

  _publicPeerView(peer) {
    return {
      peerId: peer.peerId,
      actorId: peer.actorId,
      actorKind: peer.actorKind,
      address: peer.address,
      network: peer.network,
      host: peer.host,
      status: peer.status,
      rttMs: peer.rttMs,
      emaRttMs: peer.emaRttMs,
      lastSeenAt: peer.lastSeenAt,
      packetsSent: peer.packetsSent,
      packetsReceived: peer.packetsReceived,
      failures: peer.failures,
    };
  }

  getPeers() {
    return Array.from(this._peers.values()).map((p) => this._publicPeerView(p));
  }

  getConnectedPeers() {
    return Array.from(this._peers.values())
      .filter((p) => p.status === 'connected' || p.status === 'degraded')
      .map((p) => this._publicPeerView(p));
  }

  recordPeerLatency(peerId, rttMs) {
    const peer = this._peers.get(peerId);
    if (!peer) return null;
    const ms = Math.max(0, Number(rttMs));
    peer.rttMs = ms;
    peer.emaRttMs = peer.emaRttMs === null ? ms : Number((peer.emaRttMs * 0.7 + ms * 0.3).toFixed(2));
    peer.lastSeenAt = this.nowFn();
    peer.failures = 0;
    peer.status = ms > 250 ? 'degraded' : 'connected';
    return this._publicPeerView(peer);
  }

  async pingPeer(peerId) {
    const peer = this._peers.get(peerId);
    if (!peer) {
      throw new SyncTransportError(`Unknown peer "${peerId}"`, 'UNKNOWN_PEER');
    }
    const started = this.nowFn();
    try {
      let measuredRtt;
      if (peer.pingFn) {
        const res = await peer.pingFn(peer);
        measuredRtt = typeof res === 'number' ? res : Math.max(0, this.nowFn() - started);
      } else {
        measuredRtt = 0;
      }
      return this.recordPeerLatency(peerId, measuredRtt);
    } catch (err) {
      peer.failures += 1;
      peer.status = 'offline';
      this._emitter.emit('peer:degraded', { peerId, error: err?.message || String(err) });
      return this._publicPeerView(peer);
    }
  }

  async sendDelta(delta) {
    this._seq += 1;
    const envelope = signSyncEnvelope(delta, {
      secret: this.secret,
      roomId: this.roomId,
      spaceId: this.spaceId,
      actorId: delta.actorId || this.actorId,
      actorKind: delta.actorKind || this.actorKind,
      madeBy: delta.madeBy || delta.actorId || this.actorId,
      seq: this._seq,
      sentAt: this.nowFn(),
      capabilityToken: this.capabilityToken,
      policy: this.policy,
    });

    const deliveredTo = [];
    const failedPeers = [];

    for (const peer of this._peers.values()) {
      const start = this.nowFn();
      try {
        if (peer.sendFn) {
          await peer.sendFn(envelope, this._publicPeerView(peer));
        }
        const elapsed = Math.max(0, this.nowFn() - start);
        peer.packetsSent += 1;
        this.recordPeerLatency(peer.peerId, elapsed);
        deliveredTo.push(peer.peerId);
      } catch (err) {
        peer.failures += 1;
        peer.status = 'offline';
        failedPeers.push({ peerId: peer.peerId, error: err?.message || String(err) });
      }
    }

    const result = {
      ok: this._peers.size > 0 && deliveredTo.length > 0,
      transport: 'tailscale_p2p',
      zeroCogs: true,
      envelope,
      deliveredTo,
      failedPeers,
    };
    this._emitter.emit('delta:sent', result);
    return result;
  }

  receiveEnvelope(envelope, { fromAddress = null, fromPeerId = null } = {}) {
    if (fromAddress !== null && fromAddress !== undefined) {
      validateLocalMeshAddress(fromAddress);
    }

    verifySyncEnvelope(envelope, {
      secret: this.secret,
      expectedRoomId: this.roomId,
      expectedSpaceId: this.spaceId,
      requireCapabilityToken: this.requireCapabilityToken,
      requiredCapability: 'write',
      maxSkewMs: this.policy.max_envelope_clock_skew_ms,
      now: this.nowFn(),
      policy: this.policy,
    });

    if (this._seenEnvelopeIds.has(envelope.envelopeId)) {
      return { ok: true, duplicate: true, envelope };
    }
    this._seenEnvelopeIds.add(envelope.envelopeId);
    if (this._seenEnvelopeIds.size > 4096) {
      const oldest = this._seenEnvelopeIds.values().next().value;
      this._seenEnvelopeIds.delete(oldest);
    }

    if (fromPeerId && this._peers.has(fromPeerId)) {
      const peer = this._peers.get(fromPeerId);
      peer.packetsReceived += 1;
      peer.lastSeenAt = this.nowFn();
      if (peer.status === 'offline') peer.status = 'connected';
    }

    this._emitter.emit('delta', envelope);
    this._emitter.emit(envelope.op, envelope);
    return { ok: true, duplicate: false, envelope };
  }
}

// ---------------------------------------------------------------------------
// Transport B: Provider-Agnostic Cloud Sync (`cloud_sync`)
// Works with InMemory, Self-Hosted HTTP Relay, or Postgres (Elestio / Any PG)
// ---------------------------------------------------------------------------

export class InMemoryCloudStoreAdapter {
  constructor() {
    this.providerKind = 'in_memory';
    this._deltas = new Map();
    this._snapshots = new Map();
    this._seq = new Map();
  }

  async appendDelta(roomId, signedEnvelope) {
    const nextSeq = (this._seq.get(roomId) || 0) + 1;
    this._seq.set(roomId, nextSeq);
    if (!this._deltas.has(roomId)) {
      this._deltas.set(roomId, []);
    }
    const storedAt = Date.now();
    this._deltas.get(roomId).push({ seq: nextSeq, storedAt, envelope: structuredClone(signedEnvelope) });
    return { seq: nextSeq, storedAt };
  }

  async pullDeltas(roomId, { sinceSeq = 0, limit = 200 } = {}) {
    const rows = this._deltas.get(roomId) || [];
    return rows
      .filter((r) => r.seq > sinceSeq)
      .slice(0, limit)
      .map((r) => ({ seq: r.seq, storedAt: r.storedAt, envelope: structuredClone(r.envelope) }));
  }

  async saveSnapshot(roomId, signedSnapshot) {
    const storedAt = Date.now();
    this._snapshots.set(roomId, { storedAt, snapshot: structuredClone(signedSnapshot) });
    return { version: signedSnapshot.version, storedAt };
  }

  async loadLatestSnapshot(roomId) {
    const row = this._snapshots.get(roomId);
    return row ? structuredClone(row.snapshot) : null;
  }
}

export class HttpRelayStoreAdapter {
  constructor({ baseUrl, headers = {}, fetchImpl = globalThis.fetch } = {}) {
    if (!baseUrl || typeof baseUrl !== 'string') {
      throw new SyncTransportError('HttpRelayStoreAdapter requires baseUrl', 'INVALID_ADAPTER_CONFIG');
    }
    if (typeof fetchImpl !== 'function') {
      throw new SyncTransportError('HttpRelayStoreAdapter requires a fetch implementation', 'MISSING_FETCH');
    }
    this.providerKind = 'http_relay';
    this.baseUrl = baseUrl.replace(/\/+$/, '');
    this.headers = { 'content-type': 'application/json', ...headers };
    this.fetchImpl = fetchImpl;
  }

  async appendDelta(roomId, signedEnvelope) {
    const res = await this.fetchImpl(`${this.baseUrl}/rooms/${encodeURIComponent(roomId)}/deltas`, {
      method: 'POST',
      headers: this.headers,
      body: JSON.stringify(signedEnvelope),
    });
    if (!res.ok) {
      throw new SyncTransportError(`HTTP relay appendDelta failed (${res.status})`, 'CLOUD_RELAY_ERROR', { status: res.status });
    }
    return res.json();
  }

  async pullDeltas(roomId, { sinceSeq = 0, limit = 200 } = {}) {
    const url = `${this.baseUrl}/rooms/${encodeURIComponent(roomId)}/deltas?sinceSeq=${encodeURIComponent(sinceSeq)}&limit=${encodeURIComponent(limit)}`;
    const res = await this.fetchImpl(url, { method: 'GET', headers: this.headers });
    if (!res.ok) {
      throw new SyncTransportError(`HTTP relay pullDeltas failed (${res.status})`, 'CLOUD_RELAY_ERROR', { status: res.status });
    }
    const data = await res.json();
    return Array.isArray(data) ? data : (data.deltas || []);
  }

  async saveSnapshot(roomId, signedSnapshot) {
    const res = await this.fetchImpl(`${this.baseUrl}/rooms/${encodeURIComponent(roomId)}/snapshots`, {
      method: 'PUT',
      headers: this.headers,
      body: JSON.stringify(signedSnapshot),
    });
    if (!res.ok) {
      throw new SyncTransportError(`HTTP relay saveSnapshot failed (${res.status})`, 'CLOUD_RELAY_ERROR', { status: res.status });
    }
    return res.json();
  }

  async loadLatestSnapshot(roomId) {
    const res = await this.fetchImpl(`${this.baseUrl}/rooms/${encodeURIComponent(roomId)}/snapshots/latest`, {
      method: 'GET',
      headers: this.headers,
    });
    if (res.status === 404) return null;
    if (!res.ok) {
      throw new SyncTransportError(`HTTP relay loadLatestSnapshot failed (${res.status})`, 'CLOUD_RELAY_ERROR', { status: res.status });
    }
    return res.json();
  }
}

export class PostgresRelayStoreAdapter {
  /**
   * Provider-agnostic Postgres adapter (works with managed Elestio Postgres or any self-hosted Postgres).
   * Caller supplies `query(sql, params) => Promise<{ rows: [...] }>`.
   */
  constructor({ query, tablePrefix = 'xdive_sync' } = {}) {
    if (typeof query !== 'function') {
      throw new SyncTransportError('PostgresRelayStoreAdapter requires a query(sql, params) function', 'INVALID_ADAPTER_CONFIG');
    }
    if (!/^[a-z_][a-z0-9_]*$/i.test(tablePrefix)) {
      throw new SyncTransportError('Invalid SQL tablePrefix', 'INVALID_ADAPTER_CONFIG');
    }
    this.providerKind = 'postgres_relay';
    this.query = query;
    this.deltasTable = `${tablePrefix}_deltas`;
    this.snapshotsTable = `${tablePrefix}_snapshots`;
  }

  ensureSchemaSql() {
    return [
      `CREATE TABLE IF NOT EXISTS ${this.deltasTable} (`,
      '  seq BIGSERIAL PRIMARY KEY,',
      '  room_id TEXT NOT NULL,',
      '  space_id TEXT NOT NULL,',
      '  envelope_id TEXT NOT NULL UNIQUE,',
      '  actor_id TEXT NOT NULL,',
      '  op TEXT NOT NULL,',
      '  envelope_json JSONB NOT NULL,',
      '  stored_at BIGINT NOT NULL',
      ');',
      `CREATE INDEX IF NOT EXISTS ${this.deltasTable}_room_seq_idx ON ${this.deltasTable} (room_id, seq);`,
      `CREATE TABLE IF NOT EXISTS ${this.snapshotsTable} (`,
      '  room_id TEXT PRIMARY KEY,',
      '  space_id TEXT NOT NULL,',
      '  version BIGINT NOT NULL,',
      '  snapshot_json JSONB NOT NULL,',
      '  stored_at BIGINT NOT NULL',
      ');',
    ].join('\n');
  }

  async appendDelta(roomId, signedEnvelope) {
    const storedAt = Date.now();
    const res = await this.query(
      `INSERT INTO ${this.deltasTable} (room_id, space_id, envelope_id, actor_id, op, envelope_json, stored_at) VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING seq, stored_at`,
      [
        roomId,
        signedEnvelope.spaceId,
        signedEnvelope.envelopeId,
        signedEnvelope.actorId,
        signedEnvelope.op,
        JSON.stringify(signedEnvelope),
        storedAt,
      ]
    );
    const row = res?.rows?.[0] || { seq: 1, stored_at: storedAt };
    return { seq: Number(row.seq), storedAt: Number(row.stored_at || storedAt) };
  }

  async pullDeltas(roomId, { sinceSeq = 0, limit = 200 } = {}) {
    const res = await this.query(
      `SELECT seq, stored_at, envelope_json FROM ${this.deltasTable} WHERE room_id = $1 AND seq > $2 ORDER BY seq ASC LIMIT $3`,
      [roomId, Number(sinceSeq), Number(limit)]
    );
    return (res?.rows || []).map((row) => ({
      seq: Number(row.seq),
      storedAt: Number(row.stored_at),
      envelope: typeof row.envelope_json === 'string' ? JSON.parse(row.envelope_json) : row.envelope_json,
    }));
  }

  async saveSnapshot(roomId, signedSnapshot) {
    const storedAt = Date.now();
    await this.query(
      `INSERT INTO ${this.snapshotsTable} (room_id, space_id, version, snapshot_json, stored_at) VALUES ($1, $2, $3, $4, $5) ON CONFLICT (room_id) DO UPDATE SET version = EXCLUDED.version, snapshot_json = EXCLUDED.snapshot_json, stored_at = EXCLUDED.stored_at`,
      [roomId, signedSnapshot.spaceId, signedSnapshot.version, JSON.stringify(signedSnapshot), storedAt]
    );
    return { version: signedSnapshot.version, storedAt };
  }

  async loadLatestSnapshot(roomId) {
    const res = await this.query(
      `SELECT snapshot_json FROM ${this.snapshotsTable} WHERE room_id = $1 LIMIT 1`,
      [roomId]
    );
    const row = res?.rows?.[0];
    if (!row) return null;
    return typeof row.snapshot_json === 'string' ? JSON.parse(row.snapshot_json) : row.snapshot_json;
  }
}

export class CloudSyncTransport {
  constructor({
    roomId,
    spaceId,
    actorId,
    actorKind = 'person',
    role = 'member',
    secret,
    capabilityToken = null,
    storeAdapter = new InMemoryCloudStoreAdapter(),
    requireCapabilityToken = true,
    policy = DEFAULT_SYNC_POLICIES,
    nowFn = () => Date.now(),
  }) {
    if (!roomId) throw new SyncTransportError('CloudSyncTransport requires roomId', 'MISSING_ROOM_ID');
    if (!actorId) throw new SyncTransportError('CloudSyncTransport requires actorId', 'MISSING_ACTOR_ID');
    if (!secret) throw new SyncTransportError('CloudSyncTransport requires HMAC secret', 'MISSING_SECRET');

    this.transportKind = 'cloud_sync';
    this.roomId = roomId;
    this.spaceId = spaceId || roomId;
    this.actorId = actorId;
    this.actorKind = actorKind;
    this.role = role;
    this.secret = secret;
    this.storeAdapter = storeAdapter;
    this.requireCapabilityToken = requireCapabilityToken;
    this.policy = policy;
    this.nowFn = nowFn;

    this.capabilityToken = capabilityToken || issueRoomCapabilityToken({
      roomId: this.roomId,
      spaceId: this.spaceId,
      actorId: this.actorId,
      actorKind: this.actorKind,
      role: this.role,
      capabilities: role === 'read-only' ? ['read'] : ['read', 'write'],
      secret: this.secret,
      issuedAt: this.nowFn(),
    });

    this._seq = 0;
    this._lastPulledSeq = 0;
    this._snapshotVersion = 0;
    this._seenEnvelopeIds = new Set();
    this._emitter = new SimpleEmitter();
  }

  on(event, fn) {
    return this._emitter.on(event, fn);
  }

  off(event, fn) {
    this._emitter.off(event, fn);
  }

  async sendDelta(delta) {
    this._seq += 1;
    const envelope = signSyncEnvelope(delta, {
      secret: this.secret,
      roomId: this.roomId,
      spaceId: this.spaceId,
      actorId: delta.actorId || this.actorId,
      actorKind: delta.actorKind || this.actorKind,
      madeBy: delta.madeBy || delta.actorId || this.actorId,
      seq: this._seq,
      sentAt: this.nowFn(),
      capabilityToken: this.capabilityToken,
      policy: this.policy,
    });
    const receipt = await this.storeAdapter.appendDelta(this.roomId, envelope);
    this._seenEnvelopeIds.add(envelope.envelopeId);
    const result = {
      ok: true,
      transport: 'cloud_sync',
      providerKind: this.storeAdapter.providerKind || 'custom',
      seq: receipt.seq,
      storedAt: receipt.storedAt,
      envelope,
    };
    this._emitter.emit('delta:sent', result);
    return result;
  }

  async pullDeltas({ sinceSeq = this._lastPulledSeq, limit = 200, includeOwn = false } = {}) {
    const rows = await this.storeAdapter.pullDeltas(this.roomId, { sinceSeq, limit });
    const accepted = [];
    for (const row of rows) {
      const envelope = row.envelope || row;
      verifySyncEnvelope(envelope, {
        secret: this.secret,
        expectedRoomId: this.roomId,
        expectedSpaceId: this.spaceId,
        requireCapabilityToken: this.requireCapabilityToken,
        requiredCapability: 'write',
        maxSkewMs: this.policy.max_envelope_clock_skew_ms,
        now: this.nowFn(),
        policy: this.policy,
      });
      if (typeof row.seq === 'number' && row.seq > this._lastPulledSeq) {
        this._lastPulledSeq = row.seq;
      }
      if (!includeOwn && this._seenEnvelopeIds.has(envelope.envelopeId)) {
        continue;
      }
      this._seenEnvelopeIds.add(envelope.envelopeId);
      accepted.push(envelope);
      this._emitter.emit('delta', envelope);
      this._emitter.emit(envelope.op, envelope);
    }
    return { ok: true, count: accepted.length, lastSeq: this._lastPulledSeq, deltas: accepted };
  }

  async saveSnapshot(state) {
    this._snapshotVersion += 1;
    const signed = signLayerSnapshot(state, {
      secret: this.secret,
      roomId: this.roomId,
      spaceId: this.spaceId,
      actorId: this.actorId,
      actorKind: this.actorKind,
      version: this._snapshotVersion,
      savedAt: this.nowFn(),
      policy: this.policy,
    });
    const receipt = await this.storeAdapter.saveSnapshot(this.roomId, signed);
    return { ok: true, ...receipt, snapshot: signed };
  }

  async loadLatestSnapshot() {
    const snapshot = await this.storeAdapter.loadLatestSnapshot(this.roomId);
    if (!snapshot) return null;
    verifyLayerSnapshot(snapshot, {
      secret: this.secret,
      expectedRoomId: this.roomId,
      policy: this.policy,
    });
    return snapshot;
  }
}

// ---------------------------------------------------------------------------
// Hybrid Policy Coordinator (`local_only` | `tailscale_p2p` | `cloud_sync` | `hybrid_failover`)
// ---------------------------------------------------------------------------

export class HybridSyncTransport {
  constructor({
    mode = DEFAULT_SYNC_POLICIES.default_transport_mode,
    roomId = 'room:local',
    spaceId,
    actorId = 'actor:local',
    actorKind = 'person',
    role = 'member',
    secret = null,
    capabilityToken = null,
    localAddress = '127.0.0.1',
    peers = [],
    cloudStoreAdapter = null,
    requireCapabilityToken = true,
    failoverThreshold = 1,
    policy = DEFAULT_SYNC_POLICIES,
    nowFn = () => Date.now(),
  } = {}) {
    if (!VALID_TRANSPORT_MODES.includes(mode)) {
      throw new SyncTransportError(
        `Invalid transport mode "${mode}". Valid modes: ${VALID_TRANSPORT_MODES.join(', ')}`,
        'INVALID_TRANSPORT_MODE'
      );
    }

    this.mode = mode;
    this.roomId = roomId;
    this.spaceId = spaceId || roomId;
    this.actorId = actorId;
    this.actorKind = actorKind;
    this.role = role;
    this.policy = policy;
    this.nowFn = nowFn;
    this.failoverThreshold = Math.max(1, Number(failoverThreshold || 1));

    this._emitter = new SimpleEmitter();
    this._localSeq = 0;
    this._consecutiveP2PFailures = 0;
    this._failoverCount = 0;
    this._networkEgressCount = 0;
    this._p2p = null;
    this._cloud = null;

    if (mode === 'local_only') {
      if (peers.length > 0) {
        throw new LocalOnlyPrivacyError('Cannot configure remote P2P peers in local_only mode');
      }
      if (cloudStoreAdapter) {
        throw new LocalOnlyPrivacyError('Cannot attach a cloudStoreAdapter in local_only mode');
      }
      this.activeTransport = 'local_only';
    } else {
      const effectiveSecret = secret;
      if (!effectiveSecret) {
        throw new SyncTransportError(`Transport mode "${mode}" requires a room HMAC secret`, 'MISSING_SECRET');
      }

      if (mode === 'tailscale_p2p' || mode === 'hybrid_failover') {
        this._p2p = new TailscaleP2PTransport({
          roomId: this.roomId,
          spaceId: this.spaceId,
          actorId: this.actorId,
          actorKind: this.actorKind,
          role: this.role,
          secret: effectiveSecret,
          capabilityToken,
          localAddress,
          requireCapabilityToken,
          policy: this.policy,
          nowFn: this.nowFn,
        });
        this._p2p.on('delta', (env) => {
          this._emitter.emit('delta', env);
          this._emitter.emit(env.op, env);
        });
        for (const p of peers) {
          this._p2p.addPeer(p);
        }
      }

      if (mode === 'cloud_sync' || mode === 'hybrid_failover') {
        this._cloud = new CloudSyncTransport({
          roomId: this.roomId,
          spaceId: this.spaceId,
          actorId: this.actorId,
          actorKind: this.actorKind,
          role: this.role,
          secret: effectiveSecret,
          capabilityToken,
          storeAdapter: cloudStoreAdapter || new InMemoryCloudStoreAdapter(),
          requireCapabilityToken,
          policy: this.policy,
          nowFn: this.nowFn,
        });
        this._cloud.on('delta', (env) => {
          this._emitter.emit('delta', env);
          this._emitter.emit(env.op, env);
        });
      }

      this.activeTransport = mode === 'cloud_sync' ? 'cloud_sync' : 'tailscale_p2p';
    }
  }

  on(event, fn) {
    return this._emitter.on(event, fn);
  }

  off(event, fn) {
    this._emitter.off(event, fn);
  }

  get p2p() {
    return this._p2p;
  }

  get cloud() {
    return this._cloud;
  }

  addPeer(peerConfig) {
    if (this.mode === 'local_only') {
      throw new LocalOnlyPrivacyError('Refused addPeer: local_only mode blocks all network peers');
    }
    if (!this._p2p) {
      throw new SyncTransportError(`Cannot add P2P peer in "${this.mode}" mode`, 'P2P_NOT_ENABLED');
    }
    return this._p2p.addPeer(peerConfig);
  }

  removePeer(peerId) {
    if (!this._p2p) return false;
    return this._p2p.removePeer(peerId);
  }

  getPeers() {
    return this._p2p ? this._p2p.getPeers() : [];
  }

  async sendDelta(delta) {
    // Always enforce heavy-compute privacy policy regardless of transport mode
    assertNoHeavyComputeLeak(delta, this.policy);

    if (this.mode === 'local_only') {
      this._localSeq += 1;
      const envelope = {
        version: SYNC_PROTOCOL_VERSION,
        envelopeId: generateId('local'),
        roomId: this.roomId,
        spaceId: this.spaceId,
        op: delta.op,
        actorId: delta.actorId || this.actorId,
        actorKind: delta.actorKind || this.actorKind,
        madeBy: delta.madeBy || delta.actorId || this.actorId,
        seq: this._localSeq,
        sentAt: Math.trunc(this.nowFn()),
        payload: delta.payload ?? {},
      };
      this._emitter.emit('delta', envelope);
      this._emitter.emit(envelope.op, envelope);
      return {
        ok: true,
        transport: 'local_only',
        zeroCogs: true,
        networkEgress: false,
        envelope,
      };
    }

    if (this.mode === 'tailscale_p2p') {
      this._networkEgressCount += 1;
      return this._p2p.sendDelta(delta);
    }

    if (this.mode === 'cloud_sync') {
      this._networkEgressCount += 1;
      return this._cloud.sendDelta(delta);
    }

    // hybrid_failover: try tailscale_p2p first unless currently failed over
    if (this.activeTransport === 'tailscale_p2p') {
      const p2pRes = await this._p2p.sendDelta(delta);
      if (p2pRes.ok) {
        this._consecutiveP2PFailures = 0;
        this._networkEgressCount += 1;
        return p2pRes;
      }

      this._consecutiveP2PFailures += 1;
      if (this._consecutiveP2PFailures >= this.failoverThreshold && this._cloud) {
        const previous = this.activeTransport;
        this.activeTransport = 'cloud_sync';
        this._failoverCount += 1;
        const reason = p2pRes.failedPeers.length > 0
          ? `All P2P deliveries failed (${p2pRes.failedPeers.map((f) => f.peerId).join(', ')})`
          : 'No reachable Tailscale/LAN peers';
        this._emitter.emit('transport:failover', {
          from: previous,
          to: 'cloud_sync',
          reason,
          consecutiveFailures: this._consecutiveP2PFailures,
          failoverCount: this._failoverCount,
        });
        const cloudRes = await this._cloud.sendDelta(delta);
        this._networkEgressCount += 1;
        return { ...cloudRes, failoveredFrom: 'tailscale_p2p', failoverReason: reason };
      }
      return p2pRes;
    }

    // Currently failed over to cloud_sync
    const cloudRes = await this._cloud.sendDelta(delta);
    this._networkEgressCount += 1;
    return cloudRes;
  }

  receiveP2PEnvelope(envelope, meta = {}) {
    if (this.mode === 'local_only') {
      throw new LocalOnlyPrivacyError('Refused remote P2P envelope in local_only mode');
    }
    if (!this._p2p) {
      throw new SyncTransportError(`Cannot receive P2P envelope in "${this.mode}" mode`, 'P2P_NOT_ENABLED');
    }
    return this._p2p.receiveEnvelope(envelope, meta);
  }

  async pullCloudDeltas(options = {}) {
    if (this.mode === 'local_only') {
      throw new LocalOnlyPrivacyError('Refused cloud pull in local_only mode');
    }
    if (!this._cloud) {
      throw new SyncTransportError(`Cloud sync is not enabled in "${this.mode}" mode`, 'CLOUD_NOT_ENABLED');
    }
    return this._cloud.pullDeltas(options);
  }

  async saveCloudSnapshot(state) {
    if (this.mode === 'local_only') {
      throw new LocalOnlyPrivacyError('Refused cloud snapshot save in local_only mode');
    }
    if (!this._cloud) {
      throw new SyncTransportError(`Cloud sync is not enabled in "${this.mode}" mode`, 'CLOUD_NOT_ENABLED');
    }
    return this._cloud.saveSnapshot(state);
  }

  async loadCloudSnapshot() {
    if (this.mode === 'local_only') {
      throw new LocalOnlyPrivacyError('Refused cloud snapshot load in local_only mode');
    }
    if (!this._cloud) {
      throw new SyncTransportError(`Cloud sync is not enabled in "${this.mode}" mode`, 'CLOUD_NOT_ENABLED');
    }
    return this._cloud.loadLatestSnapshot();
  }

  async probeP2PRecovery() {
    if (this.mode !== 'hybrid_failover' || !this._p2p) {
      return { recovered: false, activeTransport: this.activeTransport };
    }
    const peers = this._p2p.getPeers();
    const healthy = [];
    for (const p of peers) {
      const res = await this._p2p.pingPeer(p.peerId);
      if (res.status === 'connected' || res.status === 'degraded') {
        healthy.push(res.peerId);
      }
    }
    if (healthy.length > 0 && this.activeTransport !== 'tailscale_p2p') {
      const from = this.activeTransport;
      this.activeTransport = 'tailscale_p2p';
      this._consecutiveP2PFailures = 0;
      this._emitter.emit('transport:recovered', {
        from,
        to: 'tailscale_p2p',
        healthyPeers: healthy,
      });
      return { recovered: true, activeTransport: this.activeTransport, healthyPeers: healthy };
    }
    return { recovered: false, activeTransport: this.activeTransport, healthyPeers: healthy };
  }

  getStatus() {
    return {
      mode: this.mode,
      activeTransport: this.activeTransport,
      zeroCogsActive: this.activeTransport === 'local_only' || this.activeTransport === 'tailscale_p2p',
      networkEgressCount: this._networkEgressCount,
      p2pPeers: this.getPeers(),
      cloudConfigured: Boolean(this._cloud),
      cloudProviderKind: this._cloud ? (this._cloud.storeAdapter.providerKind || 'custom') : null,
      failoverCount: this._failoverCount,
      consecutiveP2PFailures: this._consecutiveP2PFailures,
      localComputePolicy: this.policy.heavy_compute_workloads,
    };
  }
}

export function createSyncTransport(options = {}) {
  return new HybridSyncTransport(options);
}
