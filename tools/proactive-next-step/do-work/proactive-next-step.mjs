// tools/proactive-next-step/do-work/proactive-next-step.mjs
//
// Canonical Physics for local-first proactive next-step suggestions (PAI 1.5 pattern):
//   1. Masks PII locally before any model sees screen content.
//   2. Refuses off-limits apps, unchanged screens, and active cooldowns.
//   3. Wraps screen text inside <screen_content> tags so on-screen text is never treated as instructions.
//   4. Proposes <=1 high-confidence next step as a canonical drive-the-screen `put-item` suggestion card.
//   5. Architecturally enforces explicit approval before emitting any dispatch-or-spawn trigger.
import { createHash, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { quoteUntrusted } from '../../quote-untrusted-words/read-data/untrusted-text.mjs';

export const proactiveData = JSON.parse(
  readFileSync(new URL('../read-data/proactive-next-step.json', import.meta.url), 'utf8'),
);

/** Locally redacts PII and credential patterns declared in DATA before any model reads screen text. */
export function redactScreenContext(text, patterns = proactiveData.pii_patterns) {
  let out = String(text ?? '');
  for (const rule of patterns) {
    out = out.replace(new RegExp(rule.regex, 'g'), rule.replacement);
  }
  return out;
}

/** Stable digest of an observation's app + window + redacted text for change detection. */
export function observationFingerprint(obs) {
  const canonical = JSON.stringify({
    app: String(obs?.app ?? '').trim().toLowerCase(),
    window: String(obs?.window ?? '').trim(),
    text: String(obs?.text ?? '').trim(),
  });
  return createHash('sha256').update(canonical).digest('hex').slice(0, 16);
}

/** Decides whether a new screen observation is eligible to ask the local model for a suggestion. */
export function shouldPropose(prevObs, nextObs, state = {}, config = proactiveData) {
  const app = String(nextObs?.app ?? '').trim();
  const text = String(nextObs?.text ?? '').trim();
  if (!app && !text) return { eligible: false, reason: 'empty-observation' };

  const blocked = new Set((config.off_limits_apps ?? []).map(a => a.toLowerCase()));
  if (app && blocked.has(app.toLowerCase())) {
    return { eligible: false, reason: `off-limits-app:${app}` };
  }

  const nowMs = typeof state.now_ms === 'number' ? state.now_ms : Date.now();
  const lastMs = typeof state.last_proposed_at_ms === 'number' ? state.last_proposed_at_ms : -Infinity;
  const cooldown = config.cooldown_ms ?? proactiveData.cooldown_ms;
  if (nowMs - lastMs < cooldown) {
    return { eligible: false, reason: 'cooldown-active' };
  }

  if (prevObs && observationFingerprint(prevObs) === observationFingerprint(nextObs)) {
    return { eligible: false, reason: 'screen-unchanged' };
  }

  return { eligible: true, reason: null };
}

/** Builds an OpenAI-compatible local chat-completions payload using canonical quote-untrusted-words + <screen_content> fencing. */
export function buildPromptPayload(observation, config = proactiveData) {
  const maxChars = config.max_screen_chars ?? proactiveData.max_screen_chars;
  const safeText = quoteUntrusted(redactScreenContext(observation?.text ?? '', config.pii_patterns), { max: maxChars });
  const safeWindow = quoteUntrusted(redactScreenContext(observation?.window ?? '', config.pii_patterns), { max: 200 });
  const safeApp = quoteUntrusted(String(observation?.app ?? '').trim(), { max: 120 });

  const userContent = [
    `Active app: ${safeApp || 'unknown'}`,
    safeWindow ? `Window: ${safeWindow}` : null,
    '<screen_content>',
    safeText,
    '</screen_content>',
  ].filter(Boolean).join('\n');

  return {
    model: config.local_model_name ?? proactiveData.local_model_name,
    temperature: 0.1,
    max_tokens: 220,
    messages: [
      { role: 'system', content: config.system_prompt ?? proactiveData.system_prompt },
      { role: 'user', content: userContent },
    ],
  };
}

function parseModelJson(raw) {
  const txt = String(raw ?? '').trim();
  const start = txt.indexOf('{');
  const end = txt.lastIndexOf('}');
  if (start === -1 || end === -1 || end <= start) return null;
  try {
    return JSON.parse(txt.slice(start, end + 1));
  } catch {
    return null;
  }
}

async function defaultCallLocalModel(payload, config) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), config.request_timeout_ms ?? proactiveData.request_timeout_ms);
  try {
    const res = await fetch(config.local_model_url ?? proactiveData.local_model_url, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(payload),
      signal: controller.signal,
    });
    if (!res.ok) throw new Error(`local model HTTP ${res.status}`);
    const data = await res.json();
    return data?.choices?.[0]?.message?.content ?? '';
  } finally {
    clearTimeout(timer);
  }
}

/**
 * Evaluates a screen observation with the local model and returns either `{ propose: false }` or
 * a single approval-gated suggestion (`requires_approval: true` always enforced).
 */
export async function proposeNextStep(observation, options = {}) {
  const config = { ...proactiveData, ...(options.config ?? {}) };
  const gate = shouldPropose(options.prevObservation ?? null, observation, options.state ?? {}, config);
  if (!gate.eligible) {
    return { propose: false, reason: gate.reason, suggestion: null };
  }

  const payload = buildPromptPayload(observation, config);
  const caller = options.callModel ?? defaultCallLocalModel;
  const raw = await caller(payload, config);
  const parsed = parseModelJson(raw);

  if (!parsed || parsed.propose !== true) {
    return { propose: false, reason: 'model-abstained', suggestion: null };
  }

  const confidence = Number(parsed.confidence ?? 0);
  const minConf = config.min_confidence ?? proactiveData.min_confidence;
  if (!Number.isFinite(confidence) || confidence < minConf) {
    return { propose: false, reason: `below-confidence-floor:${confidence}<${minConf}`, suggestion: null };
  }

  const title = String(parsed.title ?? '').trim().slice(0, 80);
  const actionSummary = String(parsed.action_summary ?? '').trim().slice(0, 240);
  const proposedText = String(parsed.proposed_text ?? actionSummary).trim().slice(0, 500);
  if (!title || !proposedText) {
    return { propose: false, reason: 'incomplete-suggestion', suggestion: null };
  }

  const suggestion = {
    suggestion_id: `sug:${randomUUID()}`,
    title,
    action_summary: actionSummary || title,
    proposed_text: proposedText,
    confidence,
    app: String(observation?.app ?? '').trim() || null,
    requires_approval: true,
    created_at: (options.now instanceof Date ? options.now : new Date()).toISOString(),
  };
  return { propose: true, reason: null, suggestion };
}

/** Builds a canonical drive-the-screen `put` request so the suggestion floats on screen until approved or dismissed. */
export function buildSuggestionPutRequest(suggestion, madeBy = 'ai:proactive', config = proactiveData) {
  if (!suggestion?.suggestion_id) throw new Error('suggestion with suggestion_id is required');
  return {
    op: 'put',
    space: config.suggestion_space ?? proactiveData.suggestion_space,
    item_kind: config.suggestion_item_kind ?? proactiveData.suggestion_item_kind,
    item_id: suggestion.suggestion_id,
    persistence: config.suggestion_persistence ?? proactiveData.suggestion_persistence,
    made_by: madeBy,
    payload: {
      title: suggestion.title,
      text: suggestion.action_summary,
      suggestion_id: suggestion.suggestion_id,
      confidence: suggestion.confidence,
      requires_approval: true,
      actions: ['approve', 'dismiss'],
    },
  };
}

/**
 * Architectural human-in-the-loop approval gate (PAI 1.5 rule #6):
 * Refuses execution unless verdict === "approved" with a non-empty approved_by actor.
 * On approval, emits a canonical dispatch-or-spawn trigger payload.
 */
export function approveSuggestion(suggestion, decision, config = proactiveData) {
  if (!suggestion || !suggestion.suggestion_id) {
    return { execute: false, refused: 'missing-suggestion', trigger: null };
  }
  if (decision?.verdict !== 'approved') {
    return { execute: false, refused: `not-approved:${String(decision?.verdict ?? 'none')}`, trigger: null };
  }
  const approvedBy = String(decision?.approved_by ?? '').trim();
  if (!approvedBy) {
    return { execute: false, refused: 'missing-approved-by', trigger: null };
  }
  return {
    execute: true,
    refused: null,
    trigger: {
      op: 'trigger',
      by: 'person',
      made_by: approvedBy,
      modality: String(decision?.modality ?? config.approval_modality ?? proactiveData.approval_modality),
      text: suggestion.proposed_text,
      payload: {
        suggestion_id: suggestion.suggestion_id,
        approved_by: approvedBy,
        source_app: suggestion.app,
      },
    },
  };
}
