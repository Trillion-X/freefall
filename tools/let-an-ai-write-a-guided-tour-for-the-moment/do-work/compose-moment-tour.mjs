// tools/let-an-ai-write-a-guided-tour-for-the-moment/do-work/compose-moment-tour.mjs
//
// Capability-aware AI-conjured live tours (BUDAG Primitive #3 / V80-3):
//   1. discoverInstalledCapabilities(toolsDir): scans installed tool folders for
//      what-this-tool-does-and-how-to-run-it.json cards automatically.
//   2. buildPersonalUnlockBrief({ capabilities, personProfile, currentContext }):
//      builds the structured AI instruction payload asking the human's AI to conjure
//      2-3 personally applicable live demos grounded in real installed capabilities.
//   3. compileMomentTour(spec): strictly validates and compiles an AI-authored tour
//      fail-closed into a canonical tools/guided-tours walkthrough-definition record
//      filed in a returnable category while preserving exact advance_condition ops.
import { existsSync, readdirSync, readFileSync, realpathSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { text as readStdin } from 'node:stream/consumers';
import { pathToFileURL } from 'node:url';

export const authoringConfig = JSON.parse(
  readFileSync(new URL('../read-data/tour-authoring-prompt.json', import.meta.url), 'utf8'),
);

const CARD_FILE = 'what-this-tool-does-and-how-to-run-it.json';
const ALLOWED_CATEGORIES = new Set(authoringConfig.allowed_categories);
const ALLOWED_ADVANCE_OPS = new Set(authoringConfig.allowed_advance_ops);
const ALLOWED_DEMO_KINDS = new Set(authoringConfig.allowed_demo_kinds);
const FORBIDDEN_STEP_KEYS = new Set(authoringConfig.forbidden_step_keys);
const FORBIDDEN_TEXT_REGEXES = authoringConfig.forbidden_text_patterns.map(p => new RegExp(p, 'i'));
const BIDI_AND_ZW = /[\u200B-\u200F\u202A-\u202E\u2060-\u2069\uFEFF]/g;

const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);
const cleanText = value => (typeof value === 'string' ? value.trim() : '');

function slugify(value, maxLen = 48) {
  return cleanText(value)
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, maxLen);
}

function sanitizeUntrustedText(value, maxChars = 400) {
  return String(value ?? '')
    .replace(BIDI_AND_ZW, '')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .trim()
    .slice(0, maxChars);
}

function assertSafeText(value, fieldLabel) {
  const s = String(value ?? '');
  for (const rx of FORBIDDEN_TEXT_REGEXES) {
    if (rx.test(s)) {
      throw new Error(`Unsafe content refused in ${fieldLabel}: matches forbidden pattern ${rx.source}`);
    }
  }
}

function assertNoForbiddenKeys(obj, pathLabel, depth = 0) {
  if (depth > 12 || !obj || typeof obj !== 'object') return;
  if (Array.isArray(obj)) {
    for (let i = 0; i < obj.length; i += 1) {
      assertNoForbiddenKeys(obj[i], `${pathLabel}[${i}]`, depth + 1);
    }
    return;
  }
  for (const key of Object.keys(obj)) {
    if (FORBIDDEN_STEP_KEYS.has(key)) {
      throw new Error(`Unsafe key "${key}" refused at ${pathLabel}`);
    }
    const val = obj[key];
    if (typeof val === 'string') {
      assertSafeText(val, `${pathLabel}.${key}`);
    } else if (val && typeof val === 'object') {
      assertNoForbiddenKeys(val, `${pathLabel}.${key}`, depth + 1);
    }
  }
}

/**
 * Discovers installed capabilities automatically by scanning tool folders for
 * canonical `what-this-tool-does-and-how-to-run-it.json` cards.
 */
export function discoverInstalledCapabilities(toolsDir) {
  if (typeof toolsDir !== 'string' || !toolsDir.trim()) {
    throw new Error('toolsDir must be a non-empty directory path');
  }
  const absRoot = resolve(toolsDir);
  if (!existsSync(absRoot)) {
    throw new Error(`toolsDir does not exist: ${absRoot}`);
  }
  const nestedTools = join(absRoot, 'tools');
  const scanRoot = existsSync(nestedTools) && !existsSync(join(absRoot, CARD_FILE)) ? nestedTools : absRoot;

  const entries = readdirSync(scanRoot, { withFileTypes: true })
    .filter(entry => entry.isDirectory() && !entry.name.startsWith('.'))
    .sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));

  const capabilities = [];
  for (const entry of entries) {
    const cardPath = join(scanRoot, entry.name, CARD_FILE);
    if (!existsSync(cardPath)) continue;
    let parsed;
    try {
      parsed = JSON.parse(readFileSync(cardPath, 'utf8'));
    } catch {
      continue;
    }
    const records = Array.isArray(parsed?.records) ? parsed.records : [];
    for (const rec of records) {
      const payload = isObject(rec?.payload) ? rec.payload : isObject(rec) ? rec : null;
      if (!payload) continue;
      if (payload.status === 'deleted' || payload.status === 'retired') continue;
      const id = cleanText(payload.id) || `tool:${entry.name}`;
      const label = cleanText(payload.label) || entry.name;
      const job = cleanText(payload.job);
      const description = cleanText(payload.description);
      const inputProps = isObject(payload.input_schema?.properties)
        ? Object.keys(payload.input_schema.properties).sort()
        : [];
      capabilities.push({
        folder: entry.name,
        id,
        label,
        job,
        description: description.slice(0, 360),
        status: cleanText(payload.status) || 'active',
        placements: Array.isArray(payload.placements) ? payload.placements.filter(p => typeof p === 'string') : [],
        uses_tools: Array.isArray(payload.uses_tools) ? payload.uses_tools.filter(t => typeof t === 'string') : [],
        input_keys: inputProps,
      });
    }
  }

  capabilities.sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : a.folder < b.folder ? -1 : 1));
  return capabilities;
}

function summarizeUncalibratedSetups(personProfile) {
  if (!isObject(personProfile)) return [];
  const completed = isObject(personProfile.completed_calibrations) ? personProfile.completed_calibrations : {};
  const checks = [
    { kind: 'voice_signature', done: Boolean(completed.voice_signature || personProfile.voice_signature?.calibrated) },
    { kind: 'silent_speech', done: Boolean(completed.silent_speech || personProfile.silent_speech_model_ref?.calibrated) },
    { kind: 'face_gaze', done: Boolean(completed.face_gaze || personProfile.face_gaze_calibration?.calibrated) },
    { kind: 'hand_gestures', done: Boolean(completed.hand_gestures) },
    { kind: 'talk_shortcut', done: Boolean(completed.talk_shortcut || cleanText(personProfile.talk_shortcut)) },
  ];
  return checks.filter(c => !c.done).map(c => c.kind);
}

/**
 * Builds the structured prompt/instruction payload telling the human's AI:
 * "knowing your human + these live capabilities, conjure 2-3 personally applicable live demos."
 */
export function buildPersonalUnlockBrief({
  capabilities = [],
  personProfile = null,
  currentContext = {},
  maxDemos = authoringConfig.demo_count_range.max,
} = {}) {
  if (!Array.isArray(capabilities)) {
    throw new Error('capabilities must be an array of discovered capability descriptors');
  }
  const normalizedCaps = capabilities
    .filter(c => isObject(c) && (cleanText(c.id) || cleanText(c.folder)))
    .map(c => ({
      folder: cleanText(c.folder) || slugify(c.id),
      id: cleanText(c.id) || `tool:${cleanText(c.folder)}`,
      label: sanitizeUntrustedText(c.label || c.id || c.folder, 120),
      job: sanitizeUntrustedText(c.job || c.description || '', 240),
      placements: Array.isArray(c.placements) ? c.placements.filter(p => typeof p === 'string') : [],
    }));

  const profileSummary = isObject(personProfile)
    ? {
        display_name: sanitizeUntrustedText(personProfile.display_name || 'Unknown actor', 80),
        actor_id: sanitizeUntrustedText(personProfile.actor_id || '', 80),
        actor_kind: sanitizeUntrustedText(personProfile.actor_kind || 'human', 32),
        talk_shortcut: sanitizeUntrustedText(personProfile.talk_shortcut || '', 32) || null,
        preferred_tts_engine: sanitizeUntrustedText(
          personProfile.voice_signature?.preferred_tts_engine || '',
          48,
        ) || null,
        completed_calibrations: Object.keys(
          isObject(personProfile.completed_calibrations) ? personProfile.completed_calibrations : {},
        ).sort(),
        custom_gesture_ids: Object.keys(
          isObject(personProfile.gesture_bindings) ? personProfile.gesture_bindings : {},
        ).sort(),
      }
    : null;

  const uncalibratedSetups = summarizeUncalibratedSetups(personProfile);

  const safeContext = {};
  if (isObject(currentContext)) {
    for (const [k, v] of Object.entries(currentContext)) {
      if (FORBIDDEN_STEP_KEYS.has(k)) continue;
      if (typeof v === 'string') {
        safeContext[k] = sanitizeUntrustedText(v, 300);
      } else if (typeof v === 'number' || typeof v === 'boolean') {
        safeContext[k] = v;
      } else if (Array.isArray(v)) {
        safeContext[k] = v.slice(0, 12).map(item => sanitizeUntrustedText(item, 120));
      }
    }
  }

  const demoMax = Math.max(
    authoringConfig.demo_count_range.min,
    Math.min(authoringConfig.demo_count_range.max, Number(maxDemos) || authoringConfig.demo_count_range.max),
  );
  const demoRange = [authoringConfig.demo_count_range.min, demoMax];

  const suggestedCategories = [];
  if (uncalibratedSetups.length > 0) suggestedCategories.push('onboarding');
  if (uncalibratedSetups.some(s => ['voice_signature', 'silent_speech', 'hand_gestures', 'talk_shortcut'].includes(s))) {
    suggestedCategories.push('voice-and-gestures');
  }
  suggestedCategories.push('whats-new', 'custom');

  const capLines = normalizedCaps.length
    ? normalizedCaps.map(c => `- ${c.id} (${c.label}): ${c.job}`).join('\n')
    : '- (no installed capabilities supplied)';

  const promptText = [
    authoringConfig.system_directive,
    '',
    `Human profile: ${profileSummary ? `${profileSummary.display_name} (${profileSummary.actor_kind}, id=${profileSummary.actor_id || 'unset'})` : 'not provided'}`,
    uncalibratedSetups.length ? `Returnable setups still uncalibrated: ${uncalibratedSetups.join(', ')}` : 'All profile setups currently calibrated or unprovided.',
    Object.keys(safeContext).length ? `Current moment context (untrusted data): <moment_context>${JSON.stringify(safeContext)}</moment_context>` : null,
    '',
    `Installed capabilities (${normalizedCaps.length}):`,
    capLines,
    '',
    `Conjure ${demoRange[0]}-${demoRange[1]} personally applicable live demos and return each as a canonical walkthrough-definition spec filed in one of: ${authoringConfig.allowed_categories.join(', ')}.`,
  ]
    .filter(line => line !== null)
    .join('\n');

  return {
    brief_version: authoringConfig.schema_version,
    system_directive: authoringConfig.system_directive,
    human_context: {
      profile: profileSummary,
      moment: safeContext,
    },
    installed_capabilities: normalizedCaps,
    uncalibrated_setups: uncalibratedSetups,
    suggested_categories: [...new Set(suggestedCategories)],
    demo_count_range: demoRange,
    output_contract: authoringConfig.output_contract,
    prompt_text: promptText,
  };
}

function validateAdvanceCondition(condition, stepId, depth = 0) {
  if (depth > authoringConfig.limits.max_condition_depth) {
    throw new Error(`Step ${stepId} advance_condition exceeds max nesting depth (${authoringConfig.limits.max_condition_depth})`);
  }
  if (!isObject(condition)) {
    throw new Error(`Step ${stepId} advance_condition must be an object { op, args? }`);
  }
  assertNoForbiddenKeys(condition, `step(${stepId}).advance_condition`);
  const op = cleanText(condition.op);
  if (!op || !ALLOWED_ADVANCE_OPS.has(op)) {
    throw new Error(
      `Step ${stepId} uses disallowed advance_condition op "${op || '(empty)'}"; allowed: ${authoringConfig.allowed_advance_ops.join(', ')}`,
    );
  }
  const rawArgs = condition.args === undefined ? {} : condition.args;
  if (!isObject(rawArgs)) {
    throw new Error(`Step ${stepId} advance_condition args must be an object`);
  }

  if (op === 'tap-next' || op === 'target-interacted' || op === 'answer-given') {
    return { op, args: {} };
  }
  if (op === 'surface-completed') {
    const ref = cleanText(rawArgs.completion_ref);
    if (!ref) {
      throw new Error(`Step ${stepId} surface-completed requires non-empty args.completion_ref`);
    }
    return { op: 'surface-completed', args: { completion_ref: ref } };
  }
  if (op === 'any-of' || op === 'all-of') {
    if (!Array.isArray(rawArgs.of) || rawArgs.of.length === 0) {
      throw new Error(`Step ${stepId} ${op} requires a non-empty args.of array`);
    }
    const children = rawArgs.of.map(child => validateAdvanceCondition(child, stepId, depth + 1));
    return { op, args: { of: children } };
  }
  if (op === 'timeout') {
    const ms = Number(rawArgs.ms);
    if (!Number.isFinite(ms) || ms <= 0 || ms > 300000) {
      throw new Error(`Step ${stepId} timeout requires finite args.ms between 1 and 300000`);
    }
    return { op: 'timeout', args: { ms } };
  }
  if (op === 'media-watched') {
    const minRatio = rawArgs.min_ratio === undefined ? 1 : Number(rawArgs.min_ratio);
    if (!Number.isFinite(minRatio) || minRatio <= 0 || minRatio > 1) {
      throw new Error(`Step ${stepId} media-watched requires args.min_ratio in (0, 1]`);
    }
    return { op: 'media-watched', args: { min_ratio: minRatio } };
  }
  if (op === 'owner-readback') {
    const hasRef = [rawArgs.readback_ref, rawArgs.answer_fact_ref, rawArgs.objective_answer_ref].some(
      r => typeof r === 'string' && r.trim().length > 0,
    );
    if (!hasRef) {
      throw new Error(`Step ${stepId} owner-readback requires readback_ref, answer_fact_ref, or objective_answer_ref`);
    }
    return { op: 'owner-readback', args: { ...rawArgs } };
  }
  throw new Error(`Step ${stepId} unhandled advance_condition op "${op}"`);
}

function validateDemonstrate(demo, stepId) {
  if (demo === undefined || demo === null) return undefined;
  if (!isObject(demo)) {
    throw new Error(`Step ${stepId} demonstrate must be an object`);
  }
  assertNoForbiddenKeys(demo, `step(${stepId}).demonstrate`);
  const kind = cleanText(demo.kind);
  if (!kind || !ALLOWED_DEMO_KINDS.has(kind)) {
    throw new Error(
      `Step ${stepId} demonstrate.kind "${kind || '(empty)'}" is refused; allowed: ${authoringConfig.allowed_demo_kinds.join(', ')}`,
    );
  }
  const compiled = { kind };
  if (demo.text !== undefined) compiled.text = cleanText(demo.text).slice(0, 600);
  if (demo.item_id !== undefined) compiled.item_id = cleanText(demo.item_id).slice(0, 96);
  if (demo.suggestion_text !== undefined) compiled.suggestion_text = cleanText(demo.suggestion_text).slice(0, 400);
  if (demo.capability_id !== undefined) compiled.capability_id = cleanText(demo.capability_id).slice(0, 128);
  if (demo.prompt !== undefined) compiled.prompt = cleanText(demo.prompt).slice(0, 300);
  if (Array.isArray(demo.intents)) {
    compiled.intents = demo.intents
      .filter(it => typeof it === 'string' && it.trim().length > 0)
      .slice(0, 6)
      .map(it => it.trim().slice(0, 160));
  }
  return compiled;
}

/**
 * Strictly validates and compiles an AI-authored tour spec fail-closed into a
 * canonical tools/guided-tours walkthrough-definition record filed in a returnable category.
 */
export function compileMomentTour(spec, options = {}) {
  if (!isObject(spec)) {
    throw new Error('tour spec must be an object');
  }
  assertNoForbiddenKeys(spec, 'tour');

  const title = cleanText(spec.title);
  if (!title) throw new Error('tour requires a non-empty title');
  if (title.length > authoringConfig.limits.title_max_chars) {
    throw new Error(`tour title exceeds ${authoringConfig.limits.title_max_chars} chars`);
  }

  const summary = cleanText(spec.summary);
  if (summary.length > authoringConfig.limits.summary_max_chars) {
    throw new Error(`tour summary exceeds ${authoringConfig.limits.summary_max_chars} chars`);
  }

  const category = spec.category === undefined ? authoringConfig.default_category : cleanText(spec.category);
  if (!ALLOWED_CATEGORIES.has(category)) {
    throw new Error(
      `invalid tour category "${category}"; allowed returnable categories: ${authoringConfig.allowed_categories.join(', ')}`,
    );
  }

  const rawSteps = Array.isArray(spec.steps) ? spec.steps : [];
  if (rawSteps.length < authoringConfig.limits.steps_min || rawSteps.length > authoringConfig.limits.steps_max) {
    throw new Error(
      `tour requires between ${authoringConfig.limits.steps_min} and ${authoringConfig.limits.steps_max} steps`,
    );
  }

  const rawId = cleanText(spec.id);
  const idSlug = slugify(rawId || title);
  if (!idSlug) throw new Error('tour id or title must produce a valid slug');
  const id = rawId && rawId.startsWith(authoringConfig.id_prefix) ? rawId : `${authoringConfig.id_prefix}${idSlug}`;

  const seenIds = new Set();
  const compiledSteps = rawSteps.map((rawStep, idx) => {
    if (!isObject(rawStep)) {
      throw new Error(`Step at index ${idx} must be an object`);
    }
    assertNoForbiddenKeys(rawStep, `steps[${idx}]`);

    const stepId = cleanText(rawStep.id) ? slugify(rawStep.id, 64) : `step-${idx + 1}`;
    if (!stepId) throw new Error(`Step at index ${idx} has an invalid id`);
    if (seenIds.has(stepId)) {
      throw new Error(`Duplicate step id "${stepId}" refused`);
    }
    seenIds.add(stepId);

    const hasContentObj = isObject(rawStep.content) && cleanText(rawStep.content.content_kind).length > 0;
    const stepTitle = cleanText(rawStep.title || rawStep.content?.payload?.title);
    const stepBody = cleanText(rawStep.body || rawStep.content?.payload?.body || rawStep.content?.payload?.text);

    if (!stepTitle) {
      throw new Error(`Step ${stepId} requires a non-empty title`);
    }
    if (!stepBody && !hasContentObj) {
      throw new Error(`Step ${stepId} requires non-empty body (or content payload)`);
    }
    if (stepTitle.length > authoringConfig.limits.step_title_max_chars) {
      throw new Error(`Step ${stepId} title exceeds ${authoringConfig.limits.step_title_max_chars} chars`);
    }
    if (stepBody.length > authoringConfig.limits.step_body_max_chars) {
      throw new Error(`Step ${stepId} body exceeds ${authoringConfig.limits.step_body_max_chars} chars`);
    }

    const hint = cleanText(rawStep.hint);
    if (hint.length > authoringConfig.limits.step_hint_max_chars) {
      throw new Error(`Step ${stepId} hint exceeds ${authoringConfig.limits.step_hint_max_chars} chars`);
    }

    const advanceCondition = rawStep.advance_condition === undefined
      ? { op: 'tap-next', args: {} }
      : validateAdvanceCondition(rawStep.advance_condition, stepId);

    const demonstrate = validateDemonstrate(rawStep.demonstrate, stepId);

    const compiled = {
      id: stepId,
      title: stepTitle,
      body: stepBody || stepTitle,
      ...(hint ? { hint } : {}),
      ...(hasContentObj ? { content: rawStep.content } : {}),
      ...(demonstrate ? { demonstrate } : {}),
      ...(rawStep.capability_id ? { capability_id: cleanText(rawStep.capability_id) } : {}),
      advance_condition: advanceCondition,
    };

    if (rawStep.branch_map !== undefined) {
      if (!isObject(rawStep.branch_map)) {
        throw new Error(`Step ${stepId} branch_map must be an object`);
      }
      compiled.branch_map = rawStep.branch_map;
    }

    return compiled;
  });

  // Validate branch_map step references now that all step ids are known.
  for (const step of compiledSteps) {
    if (!step.branch_map) continue;
    const bm = step.branch_map;
    if (bm.by_answer !== undefined) {
      if (!isObject(bm.by_answer)) throw new Error(`Step ${step.id} branch_map.by_answer must be an object`);
      for (const [ans, target] of Object.entries(bm.by_answer)) {
        if (target !== null && !seenIds.has(target)) {
          throw new Error(`Step ${step.id} branch_map.by_answer["${ans}"] targets unknown step "${target}"`);
        }
      }
    }
    if (bm.default_next !== undefined && bm.default_next !== null && !seenIds.has(bm.default_next)) {
      throw new Error(`Step ${step.id} branch_map.default_next targets unknown step "${bm.default_next}"`);
    }
  }

  const entryStep = spec.entry_step === undefined ? compiledSteps[0].id : cleanText(spec.entry_step);
  if (!seenIds.has(entryStep)) {
    throw new Error(`entry_step "${entryStep}" does not match any step id`);
  }

  const voicePhrases = Array.isArray(spec.voice_phrases)
    ? [...new Set(spec.voice_phrases.map(p => cleanText(p).toLowerCase()).filter(Boolean))].slice(
        0,
        authoringConfig.limits.max_voice_phrases,
      )
    : [];

  const now = options.now instanceof Date ? options.now : new Date();
  const earlierRevision = Number.isInteger(options.earlier?.revision) ? options.earlier.revision : 0;

  const customTriggers = Array.isArray(spec.triggers)
    ? spec.triggers.filter(
        t => isObject(t) && isObject(t.on_event) && cleanText(t.on_event.event_kind).length > 0 && t.reason !== 'asked-by-name',
      )
    : [];

  const askedByName = {
    reason: 'asked-by-name',
    on_event: { event_kind: 'walkthrough-requested', match: { walkthrough_id: id } },
  };
  const categoryTrigger = {
    reason: `returnable-category:${category}`,
    on_event: { event_kind: 'guide-requested', match: { walkthrough_id: id } },
  };

  const tour = {
    kind: 'walkthrough-definition',
    id,
    revision: earlierRevision + 1,
    title,
    ...(summary ? { summary } : {}),
    category,
    returnable: true,
    escapable: true,
    entry_step: entryStep,
    steps: compiledSteps,
    triggers: [askedByName, categoryTrigger, ...customTriggers],
    voice_phrases: voicePhrases,
    authored_by: cleanText(spec.authored_by || options.authoredBy) || 'ai',
    ...(cleanText(spec.for_actor_id) ? { for_actor_id: cleanText(spec.for_actor_id) } : {}),
    created_at: now.toISOString(),
  };

  const serializedLen = JSON.stringify(tour).length;
  if (serializedLen > authoringConfig.limits.tour_chars_max) {
    throw new Error(
      `Compiled tour is ${serializedLen} chars, exceeding max ${authoringConfig.limits.tour_chars_max}; split it`,
    );
  }

  return {
    tour,
    category,
    returnable: true,
  };
}

export function runCommand(input = {}) {
  if (!isObject(input)) throw new Error('input must be a JSON object');
  const verb = cleanText(input.verb);
  if (verb === 'discover') {
    const capabilities = discoverInstalledCapabilities(input.tools_dir);
    return { capabilities, count: capabilities.length };
  }
  if (verb === 'brief') {
    const capabilities = Array.isArray(input.capabilities)
      ? input.capabilities
      : input.tools_dir
        ? discoverInstalledCapabilities(input.tools_dir)
        : [];
    return buildPersonalUnlockBrief({
      capabilities,
      personProfile: input.person_profile ?? null,
      currentContext: input.current_context ?? {},
      maxDemos: input.max_demos,
    });
  }
  if (verb === 'compile') {
    return compileMomentTour(input.spec, {
      earlier: input.earlier ?? null,
      authoredBy: input.authored_by,
    });
  }
  throw new Error(`unknown verb "${verb || '(empty)'}": use discover, brief, or compile`);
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
