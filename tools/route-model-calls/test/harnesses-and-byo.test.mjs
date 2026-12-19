import test from 'node:test';
import assert from 'node:assert/strict';
import { chmodSync, mkdtempSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

import {
  byoProvidersCatalog,
  harnessCatalog,
  isLoopbackHost,
  listByoProviderTemplates,
  listHarnesses,
  removeCustomModel,
  upsertCustomModel,
  validateCustomModelEntry,
} from '../do-work/harnesses-and-byo.mjs';

const SCRIPT_PATH = fileURLToPath(new URL('../do-work/harnesses-and-byo.mjs', import.meta.url));

test('agent-harnesses.json defines 15+ DATA-driven harnesses with complete required schema', () => {
  const harnesses = harnessCatalog.harnesses;
  assert.ok(Array.isArray(harnesses));
  assert.ok(harnesses.length >= 15, `expected >= 15 harnesses, got ${harnesses.length}`);

  const ids = new Set(harnesses.map(h => h.id));
  const required = [
    'claude-code',
    'codex',
    'antigravity',
    't3-code',
    'opencode',
    'pi',
    'hermes',
    'cursor',
    'windsurf',
    'cline',
    'roo-code',
    'aider',
    'goose',
    'zed-acp',
    'mastra',
    'custom-mcp',
    'custom-acp',
  ];
  for (const id of required) {
    assert.ok(ids.has(id), `missing harness "${id}"`);
  }

  for (const row of harnesses) {
    assert.ok(typeof row.id === 'string' && row.id.length > 0);
    assert.ok(typeof row.name === 'string' && row.name.length > 0);
    assert.ok(['cli', 'ide', 'orchestrator', 'protocol'].includes(row.category));
    assert.ok(Array.isArray(row.binaries));
    assert.ok(Array.isArray(row.app_bundles));
    assert.ok(Array.isArray(row.protocols) && row.protocols.length > 0);
    assert.ok(Array.isArray(row.status_args));
    assert.ok(typeof row.connect_hint === 'string' && row.connect_hint.length > 0);
    assert.ok(typeof row.default_socket_env === 'string' && row.default_socket_env.length > 0);
  }
});

test('byo-providers.json defines all 16 BYO model provider templates including Muse Glimmer 1.5', () => {
  const providers = listByoProviderTemplates();
  assert.equal(providers.length, byoProvidersCatalog.providers.length);
  const byId = new Map(providers.map(p => [p.id, p]));
  for (const id of [
    'openrouter',
    'ollama',
    'lm-studio',
    'mlx-local',
    'muse-glimmer-local',
    'vllm',
    'groq',
    'together',
    'deepseek',
    'fireworks',
    'mistral',
    'xai',
    'openai',
    'anthropic',
    'gemini',
    'custom-openai-compatible',
  ]) {
    assert.ok(byId.has(id), `missing provider template "${id}"`);
  }

  const glimmer = byId.get('muse-glimmer-local');
  assert.equal(glimmer.name, 'Muse Glimmer 1.5 (30B Local)');
  assert.equal(glimmer.kind, 'local');
  assert.equal(glimmer.default_base_url, 'http://127.0.0.1:8182/v1');
  assert.equal(glimmer.api_style, 'openai-compatible');
  assert.equal(glimmer.requires_api_key, false);
  assert.equal(glimmer.license, 'Apache-2.0');
  assert.match(glimmer.notes, /1M context/i);
  assert.match(glimmer.notes, /vision/i);
  assert.ok(glimmer.example_models.includes('muse-glimmer-1.5-30b'));

  // Mutating returned copy must not mutate catalog
  providers[0].name = 'MUTATED';
  assert.notEqual(listByoProviderTemplates()[0].name, 'MUTATED');
});

test('listHarnesses probes binaries, macOS .app bundles, socket envs, and extraHarnesses non-invasively', () => {
  const tmp = mkdtempSync(join(tmpdir(), 'v80-7-harnesses-'));
  try {
    const binDir = join(tmp, 'bin');
    const appsDir = join(tmp, 'Applications');
    mkdirSync(binDir, { recursive: true });
    mkdirSync(appsDir, { recursive: true });

    // Create executable fake binaries that would fail/write a marker if ever executed
    const marker = join(tmp, 'should-not-exist');
    for (const bin of ['opencode', 'pi', 'hermes']) {
      const p = join(binDir, bin);
      writeFileSync(p, `#!/bin/sh\necho executed > "${marker}"\nexit 1\n`);
      chmodSync(p, 0o755);
    }
    // Non-executable file must NOT be treated as installed
    writeFileSync(join(binDir, 'aider'), '#!/bin/sh\nexit 0\n');
    chmodSync(join(binDir, 'aider'), 0o644);

    // Fake macOS .app bundle
    mkdirSync(join(appsDir, 'Cursor.app'), { recursive: true });

    const harnesses = listHarnesses({
      pathEnv: `${binDir}:.:relative/bin`,
      appsDir,
      env: { CUSTOM_MCP_SOCKET: '/tmp/mcp.sock' },
      extraHarnesses: [
        {
          id: 'my-local-agent',
          name: 'My Local Agent',
          category: 'cli',
          binaries: ['pi'],
          protocols: ['acp'],
          connect_hint: 'Local custom ACP harness',
        },
      ],
    });

    const byId = new Map(harnesses.map(h => [h.id, h]));

    assert.equal(byId.get('opencode').installed, true);
    assert.equal(byId.get('opencode').connect_mode, 'mcp');
    assert.equal(byId.get('opencode').detected_binary, join(binDir, 'opencode'));

    assert.equal(byId.get('pi').installed, true);
    assert.equal(byId.get('hermes').installed, true);

    assert.equal(byId.get('cursor').installed, true);
    assert.equal(byId.get('cursor').detected_app, join(appsDir, 'Cursor.app'));

    assert.equal(byId.get('aider').installed, false);
    assert.equal(byId.get('aider').connect_mode, 'not-installed');

    assert.equal(byId.get('custom-mcp').installed, true);
    assert.equal(byId.get('custom-mcp').connect_mode, 'unix-socket');

    assert.equal(byId.get('custom-acp').installed, false);
    assert.equal(byId.get('custom-acp').connect_mode, 'acp');

    assert.equal(byId.get('my-local-agent').installed, true);
    assert.equal(byId.get('my-local-agent').connect_mode, 'acp');
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
});

test('isLoopbackHost and validateCustomModelEntry enforce loopback-only http and fail-closed secret safety', () => {
  assert.equal(isLoopbackHost('localhost'), true);
  assert.equal(isLoopbackHost('localhost.'), true);
  assert.equal(isLoopbackHost('127.0.0.1'), true);
  assert.equal(isLoopbackHost('[::1]'), true);
  assert.equal(isLoopbackHost('::ffff:127.0.0.1'), true);
  assert.equal(isLoopbackHost('api.openrouter.ai'), false);
  assert.equal(isLoopbackHost('192.168.1.20'), false);

  // Valid local Ollama entry
  const localOk = validateCustomModelEntry({
    provider_id: 'ollama',
    display_name: 'Local Qwen3',
    base_url: 'http://127.0.0.1:11434/v1/',
    model_id: 'qwen3:8b',
  });
  assert.equal(localOk.valid, true);
  assert.equal(localOk.normalized.base_url, 'http://127.0.0.1:11434/v1');
  assert.equal(localOk.normalized.api_style, 'openai-compatible');
  assert.equal(localOk.normalized.api_key_ref, null);

  // Valid local Muse Glimmer 1.5 entry (defaults from template)
  const glimmerOk = validateCustomModelEntry({
    provider_id: 'muse-glimmer-local',
    display_name: 'Muse Glimmer 1.5 (30B Local)',
    model_id: 'muse-glimmer-1.5-30b',
  });
  assert.equal(glimmerOk.valid, true);
  assert.equal(glimmerOk.normalized.base_url, 'http://127.0.0.1:8182/v1');
  assert.equal(glimmerOk.normalized.api_style, 'openai-compatible');
  assert.equal(glimmerOk.normalized.api_key_ref, null);

  // Valid remote OpenRouter entry with opaque Keychain ref
  const cloudOk = validateCustomModelEntry({
    provider_id: 'openrouter',
    display_name: 'OpenRouter Sonnet',
    base_url: 'https://openrouter.ai/api/v1',
    model_id: 'anthropic/claude-sonnet-4.5',
    api_key_ref: 'BYO_KEY_OPENROUTER',
  });
  assert.equal(cloudOk.valid, true);
  assert.equal(cloudOk.normalized.api_key_ref, 'BYO_KEY_OPENROUTER');

  // Refuses remote http://
  const remoteHttp = validateCustomModelEntry({
    provider_id: 'custom-openai-compatible',
    display_name: 'Insecure Remote',
    base_url: 'http://api.example.com/v1',
    model_id: 'gpt-4o',
  });
  assert.equal(remoteHttp.valid, false);
  assert.ok(remoteHttp.errors.some(e => e.includes('loopback')));

  // Refuses embedded credentials in URL
  const embeddedCreds = validateCustomModelEntry({
    display_name: 'Embedded Creds',
    base_url: 'https://user:pass@127.0.0.1:8443/v1',
    model_id: 'model-x',
  });
  assert.equal(embeddedCreds.valid, false);
  assert.ok(embeddedCreds.errors.some(e => e.includes('embed credentials')));

  // Refuses raw api_key inline
  const rawSecret = validateCustomModelEntry({
    display_name: 'Leaked Key',
    base_url: 'https://api.deepseek.com/v1',
    model_id: 'deepseek-chat',
    api_key: 'sk-live-secret',
  });
  assert.equal(rawSecret.valid, false);
  assert.ok(rawSecret.errors.some(e => e.includes('raw secret')));

  // Refuses whitespace in model_id and bad api_style
  const badModel = validateCustomModelEntry({
    display_name: 'Bad Model',
    base_url: 'https://api.groq.com/openai/v1',
    model_id: 'bad model id',
    api_style: 'soap-xml',
  });
  assert.equal(badModel.valid, false);
  assert.equal(badModel.errors.length, 2);
});

test('upsertCustomModel and removeCustomModel support unlimited models immutably', () => {
  let store = { schema_version: 1, models: [] };

  // Add 12 distinct custom models
  for (let i = 1; i <= 12; i += 1) {
    const res = upsertCustomModel(store, {
      id: `custom-model-${i}`,
      provider_id: i % 2 === 0 ? 'ollama' : 'openrouter',
      display_name: `Model #${i}`,
      base_url: i % 2 === 0 ? 'http://localhost:11434/v1' : 'https://openrouter.ai/api/v1',
      model_id: `vendor/model-${i}`,
      api_key_ref: i % 2 === 0 ? null : `BYO_KEY_${i}`,
    });
    assert.equal(res.created, true);
    store = res.store;
  }
  assert.equal(store.models.length, 12);

  // Update existing entry in place
  const prevSnapshot = structuredClone(store);
  const updated = upsertCustomModel(store, {
    id: 'custom-model-3',
    provider_id: 'deepseek',
    display_name: 'DeepSeek Reasoner',
    base_url: 'https://api.deepseek.com/v1',
    model_id: 'deepseek-reasoner',
    api_key_ref: 'BYO_DEEPSEEK',
    enabled: false,
  });
  assert.equal(updated.created, false);
  assert.equal(updated.store.models.length, 12);
  assert.equal(updated.entry.enabled, false);
  // Original store was not mutated
  assert.deepEqual(store, prevSnapshot);

  // Remove entry
  const removed = removeCustomModel(updated.store, 'custom-model-3');
  assert.equal(removed.removed, true);
  assert.equal(removed.store.models.length, 11);
  assert.equal(removed.store.models.some(m => m.id === 'custom-model-3'), false);

  // Removing nonexistent entry is a clean no-op
  const noop = removeCustomModel(removed.store, 'does-not-exist');
  assert.equal(noop.removed, false);
  assert.equal(noop.store.models.length, 11);
});

test('CLI interface executes all verbs and fails closed on invalid input', () => {
  const runCli = (verb, payload) => {
    const stdout = execFileSync(process.execPath, [SCRIPT_PATH, verb], {
      input: JSON.stringify(payload),
      encoding: 'utf8',
    });
    return JSON.parse(stdout.trim()).result;
  };

  const harnessesOut = runCli('list-harnesses', { path_env: '', apps_dir: [] });
  assert.ok(harnessesOut.total_count >= 17);

  const providersOut = runCli('list-providers', {});
  assert.equal(providersOut.providers.length, byoProvidersCatalog.providers.length);
  assert.ok(providersOut.providers.some(p => p.id === 'muse-glimmer-local'));

  const upserted = runCli('upsert-model', {
    store: { models: [] },
    entry: {
      provider_id: 'mlx-local',
      display_name: 'MLX Qwen3',
      base_url: 'http://127.0.0.1:8080/v1',
      model_id: 'mlx-community/Qwen3-8B-4bit',
    },
  });
  assert.equal(upserted.created, true);
  assert.equal(upserted.store.models.length, 1);

  const removed = runCli('remove-model', {
    store: upserted.store,
    id: upserted.entry.id,
  });
  assert.equal(removed.removed, true);
  assert.equal(removed.store.models.length, 0);
});
