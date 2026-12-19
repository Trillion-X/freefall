// tools/route-model-calls/do-work/harnesses-and-byo.mjs
//
// Universal Agent Harnesses & BYO Models/Providers (V80-7):
//   - DATA-driven catalogs in ../read-data/agent-harnesses.json & ../read-data/byo-providers.json.
//   - Non-invasive harness probing: checks executable presence on absolute PATH dirs,
//     macOS .app bundles, and socket env var presence — NEVER executes CLIs and NEVER reads credentials.
//   - Fail-closed BYO model/provider validation: http:// is allowed ONLY on loopback
//     (localhost / 127.0.0.1 / ::1); remote endpoints require https://; secrets are never
//     accepted inline (only opaque Keychain/vault api_key_ref names).
import { accessSync, constants, existsSync, readFileSync, realpathSync, statSync } from 'node:fs';
import { homedir } from 'node:os';
import { delimiter, isAbsolute, join } from 'node:path';
import { text as readStdin } from 'node:stream/consumers';
import { pathToFileURL } from 'node:url';

export const harnessCatalog = JSON.parse(
  readFileSync(new URL('../read-data/agent-harnesses.json', import.meta.url), 'utf8'),
);

export const byoProvidersCatalog = JSON.parse(
  readFileSync(new URL('../read-data/byo-providers.json', import.meta.url), 'utf8'),
);

const VALID_CATEGORIES = new Set(harnessCatalog.categories || ['cli', 'ide', 'orchestrator', 'protocol']);
const VALID_PROTOCOLS = new Set(harnessCatalog.protocols || ['mcp', 'acp', 'unix-socket', 'openai-compat']);
const VALID_API_STYLES = new Set(byoProvidersCatalog.api_styles || ['openai-compatible', 'anthropic', 'gemini']);
const PROVIDERS_BY_ID = new Map((byoProvidersCatalog.providers || []).map(p => [p.id, p]));

const FORBIDDEN_SECRET_KEYS = new Set([
  'api_key',
  'apikey',
  'apiKey',
  'secret',
  'secret_key',
  'secretKey',
  'token',
  'access_token',
  'accessToken',
  'password',
  'authorization',
  'bearer',
]);

const SAFE_ID_RE = /^[a-z0-9][a-z0-9._-]{0,95}$/;
const SAFE_KEY_REF_RE = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/;

const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);
const cleanText = value => (typeof value === 'string' ? value.trim() : '');
const clone = value => structuredClone(value);

function slugify(value, maxLen = 64) {
  return cleanText(value)
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, maxLen);
}

/**
 * True ONLY when a URL hostname is loopback (localhost, 127.0.0.0/8, ::1, ::ffff:127.0.0.0/8).
 */
export function isLoopbackHost(hostname) {
  if (typeof hostname !== 'string' || !hostname.trim()) return false;
  let host = hostname.trim().toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.slice(1, -1);
  }
  while (host.endsWith('.')) host = host.slice(0, -1);
  if (host === 'localhost' || host === '::1') return true;
  if (host.startsWith('::ffff:')) {
    const mapped = host.slice('::ffff:'.length);
    return isIPv4Loopback(mapped);
  }
  return isIPv4Loopback(host);
}

function isIPv4Loopback(host) {
  const parts = host.split('.');
  if (parts.length !== 4) return false;
  const nums = [];
  for (const part of parts) {
    if (!/^\d{1,3}$/.test(part)) return false;
    const n = Number(part);
    if (!Number.isInteger(n) || n < 0 || n > 255) return false;
    nums.push(n);
  }
  return nums[0] === 127;
}

function defaultExecutableCheck(filePath) {
  try {
    const st = statSync(filePath);
    if (!st.isFile()) return false;
    accessSync(filePath, constants.X_OK);
    return true;
  } catch {
    return false;
  }
}

function defaultAppBundleCheck(bundlePath) {
  try {
    return existsSync(bundlePath) && statSync(bundlePath).isDirectory();
  } catch {
    return false;
  }
}

function parsePathDirs(pathEnv) {
  if (typeof pathEnv !== 'string' || !pathEnv.trim()) return [];
  const seen = new Set();
  const out = [];
  for (const raw of pathEnv.split(delimiter)) {
    const dir = raw.trim();
    // Ignore relative or empty PATH entries for safety.
    if (!dir || !isAbsolute(dir)) continue;
    if (seen.has(dir)) continue;
    seen.add(dir);
    out.push(dir);
  }
  return out;
}

function parseAppsDirs(appsDir) {
  if (appsDir === null || appsDir === false) return [];
  const rawList = Array.isArray(appsDir)
    ? appsDir
    : typeof appsDir === 'string' && appsDir.trim()
      ? [appsDir]
      : ['/Applications', join(homedir(), 'Applications')];
  const seen = new Set();
  const out = [];
  for (const entry of rawList) {
    const dir = cleanText(entry);
    if (!dir || !isAbsolute(dir) || seen.has(dir)) continue;
    seen.add(dir);
    out.push(dir);
  }
  return out;
}

function normalizeHarnessRow(raw) {
  if (!isObject(raw)) return null;
  const id = slugify(raw.id || raw.name);
  const name = cleanText(raw.name) || id;
  if (!id || !name) return null;
  const category = VALID_CATEGORIES.has(cleanText(raw.category)) ? cleanText(raw.category) : 'protocol';
  const binaries = Array.isArray(raw.binaries)
    ? raw.binaries.map(cleanText).filter(b => b && !b.includes('/') && !b.includes('\\'))
    : [];
  const appBundles = Array.isArray(raw.app_bundles)
    ? raw.app_bundles.map(cleanText).filter(a => a && !a.includes('/') && !a.includes('\\'))
    : [];
  const protocols = Array.isArray(raw.protocols)
    ? raw.protocols.map(cleanText).filter(p => VALID_PROTOCOLS.has(p))
    : [];
  const statusArgs = Array.isArray(raw.status_args)
    ? raw.status_args.map(a => String(a))
    : [];
  return {
    id,
    name,
    category,
    binaries,
    app_bundles: appBundles,
    protocols: protocols.length > 0 ? protocols : ['mcp'],
    status_args: statusArgs,
    connect_hint: cleanText(raw.connect_hint) || '',
    default_socket_env: cleanText(raw.default_socket_env) || null,
  };
}

/**
 * Non-invasively lists all DATA-cataloged (plus optional extra) agent harnesses,
 * probing installed binaries and macOS .app bundles without executing anything or
 * reading any credential files.
 */
export function listHarnesses({
  pathEnv = process.env.PATH ?? '',
  appsDir,
  extraHarnesses = [],
  env = process.env,
  isExecutable = defaultExecutableCheck,
  isAppBundle = defaultAppBundleCheck,
} = {}) {
  const pathDirs = parsePathDirs(pathEnv);
  const appDirs = parseAppsDirs(appsDir);
  const merged = new Map();

  for (const row of harnessCatalog.harnesses || []) {
    const norm = normalizeHarnessRow(row);
    if (norm) merged.set(norm.id, norm);
  }
  if (Array.isArray(extraHarnesses)) {
    for (const extra of extraHarnesses) {
      const norm = normalizeHarnessRow(extra);
      if (norm) merged.set(norm.id, norm);
    }
  }

  const results = [];
  for (const row of merged.values()) {
    let detectedBinary = null;
    for (const binName of row.binaries) {
      for (const dir of pathDirs) {
        const candidate = join(dir, binName);
        if (isExecutable(candidate)) {
          detectedBinary = candidate;
          break;
        }
      }
      if (detectedBinary) break;
    }

    let detectedApp = null;
    for (const bundleName of row.app_bundles) {
      for (const dir of appDirs) {
        const candidate = join(dir, bundleName);
        if (isAppBundle(candidate)) {
          detectedApp = candidate;
          break;
        }
      }
      if (detectedApp) break;
    }

    const socketConfigured = Boolean(
      row.default_socket_env &&
        env &&
        typeof env[row.default_socket_env] === 'string' &&
        env[row.default_socket_env].trim().length > 0,
    );

    const installed = Boolean(detectedBinary || detectedApp || socketConfigured);

    let connectMode;
    if (socketConfigured) {
      connectMode = 'unix-socket';
    } else if (installed) {
      connectMode = row.protocols[0] || 'mcp';
    } else if (row.category === 'protocol') {
      connectMode = row.protocols[0] || 'mcp';
    } else {
      connectMode = 'not-installed';
    }

    results.push({
      ...row,
      installed,
      connect_mode: connectMode,
      detected_binary: detectedBinary,
      detected_app: detectedApp,
      socket_configured: socketConfigured,
    });
  }

  return results;
}

/**
 * Returns a fresh copy of all BYO provider templates from ../read-data/byo-providers.json.
 */
export function listByoProviderTemplates() {
  return clone(byoProvidersCatalog.providers || []);
}

/**
 * Validates and normalizes a user-added BYO model/provider entry.
 * Never allows plaintext secrets inline; http:// is permitted only on loopback hosts.
 */
export function validateCustomModelEntry(entry) {
  const errors = [];
  if (!isObject(entry)) {
    return { valid: false, errors: ['model entry must be a JSON object'] };
  }

  for (const key of Object.keys(entry)) {
    if (FORBIDDEN_SECRET_KEYS.has(key) || FORBIDDEN_SECRET_KEYS.has(key.toLowerCase())) {
      errors.push(`raw secret field "${key}" is refused; store secrets in Keychain/vault and pass api_key_ref`);
    }
  }

  const providerIdRaw = cleanText(entry.provider_id) || 'custom-openai-compatible';
  const providerId = slugify(providerIdRaw, 64);
  if (!providerId) {
    errors.push('provider_id must be a valid slug');
  }
  const template = PROVIDERS_BY_ID.get(providerId) || null;

  const displayName = cleanText(entry.display_name ?? entry.name);
  if (!displayName) {
    errors.push('display_name is required');
  } else if (displayName.length > 120) {
    errors.push('display_name must be at most 120 characters');
  }

  const modelId = cleanText(entry.model_id);
  if (!modelId) {
    errors.push('model_id is required');
  } else if (modelId.length > 200) {
    errors.push('model_id must be at most 200 characters');
  } else if (/[\s\r\n\t\x00-\x1f]/.test(modelId)) {
    errors.push('model_id must not contain whitespace or control characters');
  }

  const apiStyle = cleanText(entry.api_style) || template?.api_style || 'openai-compatible';
  if (!VALID_API_STYLES.has(apiStyle)) {
    errors.push(`invalid api_style "${apiStyle}"; allowed: ${[...VALID_API_STYLES].join(', ')}`);
  }

  const baseUrlRaw = cleanText(entry.base_url) || template?.default_base_url || '';
  let normalizedUrl = '';
  if (!baseUrlRaw) {
    errors.push('base_url is required');
  } else {
    let parsed;
    try {
      parsed = new URL(baseUrlRaw);
    } catch {
      errors.push('base_url must be a valid http(s) URL');
      parsed = null;
    }
    if (parsed) {
      if (parsed.username || parsed.password) {
        errors.push('base_url must not embed credentials');
      }
      if (parsed.protocol === 'https:') {
        normalizedUrl = parsed.href.replace(/\/+$/, '');
      } else if (parsed.protocol === 'http:') {
        if (!isLoopbackHost(parsed.hostname)) {
          errors.push('http:// base_url is allowed only for loopback hosts (127.0.0.1, localhost, ::1); use https:// for remote endpoints');
        } else {
          normalizedUrl = parsed.href.replace(/\/+$/, '');
        }
      } else {
        errors.push(`unsupported base_url scheme "${parsed.protocol}"; use https:// (or http:// on loopback)`);
      }
    }
  }

  let apiKeyRef = null;
  if (entry.api_key_ref !== undefined && entry.api_key_ref !== null && entry.api_key_ref !== '') {
    if (typeof entry.api_key_ref !== 'string') {
      errors.push('api_key_ref must be a string identifier');
    } else {
      const ref = entry.api_key_ref.trim();
      if (!SAFE_KEY_REF_RE.test(ref)) {
        errors.push('api_key_ref must match ^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$ (pass a Keychain/vault account ref, never a raw secret)');
      } else {
        apiKeyRef = ref;
      }
    }
  }

  const explicitId = cleanText(entry.id);
  let id;
  if (explicitId) {
    if (!SAFE_ID_RE.test(explicitId)) {
      errors.push('id must match ^[a-z0-9][a-z0-9._-]{0,95}$');
      id = explicitId;
    } else {
      id = explicitId;
    }
  } else {
    id = slugify(`${providerId}-${modelId || displayName}`, 96) || 'custom-model';
  }

  const enabled = entry.enabled === undefined ? true : Boolean(entry.enabled);

  if (errors.length > 0) {
    return { valid: false, errors };
  }

  return {
    valid: true,
    errors: [],
    normalized: {
      id,
      display_name: displayName,
      provider_id: providerId,
      base_url: normalizedUrl,
      model_id: modelId,
      api_style: apiStyle,
      api_key_ref: apiKeyRef,
      enabled,
    },
  };
}

function normalizeStore(store) {
  if (Array.isArray(store)) {
    return { schema_version: 1, models: clone(store) };
  }
  if (isObject(store) && Array.isArray(store.models)) {
    return { schema_version: Number(store.schema_version) || 1, models: clone(store.models) };
  }
  return { schema_version: 1, models: [] };
}

/**
 * Validates and upserts a BYO model entry into an immutable store.
 * Supports unlimited user-added models/providers.
 */
export function upsertCustomModel(store, entry, options = {}) {
  const check = validateCustomModelEntry(entry);
  if (!check.valid) {
    throw new Error(`Invalid BYO model entry: ${check.errors.join('; ')}`);
  }
  const nextStore = normalizeStore(store);
  const now = (options.now instanceof Date ? options.now : new Date()).toISOString();
  const idx = nextStore.models.findIndex(m => m && m.id === check.normalized.id);
  const existing = idx >= 0 ? nextStore.models[idx] : null;
  const saved = {
    ...check.normalized,
    created_at: existing?.created_at || now,
    updated_at: now,
  };
  if (idx >= 0) {
    nextStore.models[idx] = saved;
  } else {
    nextStore.models.push(saved);
  }
  return {
    store: nextStore,
    entry: clone(saved),
    created: idx < 0,
  };
}

/**
 * Removes a BYO model entry by id from an immutable store.
 */
export function removeCustomModel(store, id) {
  const targetId = cleanText(id);
  if (!targetId) {
    throw new Error('id is required to remove a custom model');
  }
  const nextStore = normalizeStore(store);
  const before = nextStore.models.length;
  nextStore.models = nextStore.models.filter(m => !m || m.id !== targetId);
  return {
    store: nextStore,
    removed: nextStore.models.length < before,
    removed_id: targetId,
  };
}

export function runCommand(input = {}) {
  if (!isObject(input)) throw new Error('input must be a JSON object');
  const verb = cleanText(input.verb);
  if (verb === 'list-harnesses') {
    const harnesses = listHarnesses({
      pathEnv: input.path_env !== undefined ? input.path_env : (process.env.PATH ?? ''),
      appsDir: input.apps_dir,
      extraHarnesses: input.extra_harnesses,
      env: isObject(input.env) ? input.env : process.env,
    });
    return {
      harnesses,
      total_count: harnesses.length,
      installed_count: harnesses.filter(h => h.installed).length,
    };
  }
  if (verb === 'list-providers') {
    return { providers: listByoProviderTemplates() };
  }
  if (verb === 'validate-model') {
    return validateCustomModelEntry(input.entry);
  }
  if (verb === 'upsert-model') {
    return upsertCustomModel(input.store, input.entry);
  }
  if (verb === 'remove-model') {
    return removeCustomModel(input.store, input.id);
  }
  throw new Error(
    `unknown verb "${verb || '(empty)'}": use list-harnesses, list-providers, validate-model, upsert-model, or remove-model`,
  );
}

if (import.meta.url === (process.argv[1] ? pathToFileURL(realpathSync(process.argv[1])).href : '')) {
  try {
    const raw = (await readStdin(process.stdin)) || '{}';
    const parsed = JSON.parse(raw);
    const verb = process.argv[2] || parsed.verb;
    const result = runCommand({ ...parsed, verb });
    console.log(JSON.stringify({ result }));
  } catch (err) {
    console.log(JSON.stringify({ error: String(err?.message ?? err) }));
    process.exitCode = 1;
  }
}
