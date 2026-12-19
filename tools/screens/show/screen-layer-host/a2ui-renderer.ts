// tools/screens/show/screen-layer-host/a2ui-renderer.ts
//
// Interactive A2UI v0.9 & parts-spec screen/widget renderer styled with screen-look tokens.
// Every placed screen/widget includes an inline "Improve this" prompt box + append-only
// version history & Revert popover backed directly by build-a-screen-from-patches.

import { isA2UIv09 } from '../a2ui-messages.mjs';
import {
  applyChildPatch,
  createVersionTree,
  getHead,
  listAllVersions,
  listHistory,
  revertToVersion,
} from '../../../build-a-screen-from-patches/read-data/recipe-versions.mjs';
import type { PlacedItemRecord, RecipeVersionNode, RecipeVersionTree } from './types.ts';

interface SpecElement {
  type: string;
  props?: Record<string, unknown>;
  children?: string[];
  on?: Record<string, unknown>;
}

interface NormalizedSpec {
  root: string | null;
  elements: Record<string, SpecElement>;
  state: Record<string, unknown>;
}

function getByPointer(obj: unknown, path: string): unknown {
  if (!path || path === '/') return obj;
  const parts = path.replace(/^\//, '').split('/');
  let cur: unknown = obj;
  for (const part of parts) {
    if (cur && typeof cur === 'object' && part in (cur as Record<string, unknown>)) {
      cur = (cur as Record<string, unknown>)[part];
    } else {
      return undefined;
    }
  }
  return cur;
}

function setByPointer(obj: Record<string, unknown>, path: string, value: unknown): void {
  const parts = path.replace(/^\//, '').split('/').filter(Boolean);
  if (parts.length === 0) return;
  let cur: Record<string, unknown> = obj;
  for (let i = 0; i < parts.length - 1; i += 1) {
    const k = parts[i]!;
    if (!cur[k] || typeof cur[k] !== 'object') cur[k] = {};
    cur = cur[k] as Record<string, unknown>;
  }
  cur[parts[parts.length - 1]!] = value;
}

function resolveProp(value: unknown, state: Record<string, unknown>): unknown {
  if (value && typeof value === 'object' && !Array.isArray(value)) {
    const rec = value as Record<string, unknown>;
    if (typeof rec.$state === 'string') return getByPointer(state, rec.$state);
    if (typeof rec.$bindState === 'string') return getByPointer(state, rec.$bindState);
    if (typeof rec.$template === 'string') {
      return rec.$template.replace(/\$\{([^}]+)\}/g, (_, p: string) => {
        const found = getByPointer(state, p.trim());
        return found == null ? '' : String(found);
      });
    }
    if (typeof rec.literalString === 'string') return rec.literalString;
    if (typeof rec.literalNumber === 'number') return rec.literalNumber;
    if (typeof rec.literalBoolean === 'boolean') return rec.literalBoolean;
    if (typeof rec.path === 'string') return getByPointer(state, rec.path);
  }
  return value;
}

/** Convert either A2UI v0.9 message stream OR a parts-spec recipe into a normalized renderable spec. */
export function normalizeScreenRecipe(recipe: unknown): NormalizedSpec {
  if (isA2UIv09(recipe)) {
    const elements: Record<string, SpecElement> = {};
    const state: Record<string, unknown> = {};
    let root: string | null = null;
    for (const msg of recipe as Array<Record<string, unknown>>) {
      if (msg.updateComponents && typeof msg.updateComponents === 'object') {
        const upd = msg.updateComponents as Record<string, unknown>;
        const list = Array.isArray(upd.components) ? upd.components : [];
        for (const comp of list as Array<Record<string, unknown>>) {
          const id = String(comp.id ?? '');
          if (!id) continue;
          if (!root || id === 'root') root = id;
          const type = String(comp.component ?? comp.type ?? 'Card');
          const { id: _id, component: _c, type: _t, children, ...rest } = comp;
          elements[id] = {
            type,
            props: rest,
            children: Array.isArray(children) ? children.map(String) : undefined,
          };
        }
      }
      if (msg.updateDataModel && typeof msg.updateDataModel === 'object') {
        const dm = msg.updateDataModel as Record<string, unknown>;
        if (typeof dm.path === 'string') {
          setByPointer(state, dm.path, dm.value);
        } else if (dm.value && typeof dm.value === 'object') {
          Object.assign(state, dm.value as Record<string, unknown>);
        }
      }
    }
    return { root, elements, state };
  }

  if (recipe && typeof recipe === 'object' && !Array.isArray(recipe)) {
    const rec = recipe as Record<string, unknown>;
    if (rec.elements && typeof rec.elements === 'object') {
      return {
        root: typeof rec.root === 'string' ? rec.root : Object.keys(rec.elements as Record<string, unknown>)[0] ?? null,
        elements: rec.elements as Record<string, SpecElement>,
        state: (rec.state && typeof rec.state === 'object' ? structuredClone(rec.state) : {}) as Record<string, unknown>,
      };
    }
  }

  return {
    root: 'fallback',
    elements: {
      fallback: {
        type: 'Text',
        props: { text: typeof recipe === 'string' ? recipe : JSON.stringify(recipe ?? {}, null, 2) },
      },
    },
    state: {},
  };
}

/** Ensure a placed screen item has an initialized append-only RecipeVersionTree. */
export function ensureItemVersionTree(item: PlacedItemRecord): RecipeVersionTree {
  if (item.version_tree && item.version_tree.versions && item.version_tree.headId) {
    return item.version_tree;
  }
  const initial = item.data.messages ?? item.data.recipe ?? item.data.spec ?? {
    root: 'card',
    elements: {
      card: { type: 'Card', props: { title: item.title || 'Screen' }, children: ['body'] },
      body: { type: 'Text', props: { text: 'Interactive screen ready.' } },
    },
    state: {},
  };
  item.version_tree = createVersionTree(initial, {
    actor: item.made_by || 'actor:system',
    note: 'initial',
  }) as RecipeVersionTree;
  return item.version_tree;
}

/**
 * Derive a concrete RFC 6902 patch from an inline "Improve this" prompt when no remote
 * agent intercepts it (or if the user types raw JSON RFC 6902 ops directly).
 */
export function buildLocalImprovePatch(recipe: unknown, prompt: string): unknown[] | null {
  const trimmed = prompt.trim();
  if (!trimmed) return null;
  if (trimmed.startsWith('[')) {
    try {
      const parsed = JSON.parse(trimmed);
      if (Array.isArray(parsed)) return parsed;
    } catch {
      return null;
    }
  }
  // If recipe is a parts-spec object, allow safe live text/title/note additions locally
  // while emitting the improve event to the host bridge so an AI agent can also respond.
  if (recipe && typeof recipe === 'object' && !Array.isArray(recipe)) {
    const rec = recipe as Record<string, unknown>;
    const elements = rec.elements as Record<string, SpecElement> | undefined;
    const rootId = typeof rec.root === 'string' ? rec.root : null;
    if (elements && rootId && elements[rootId]) {
      const renameMatch = /^(?:rename|title)\s*[:=]\s*(.+)$/i.exec(trimmed);
      if (renameMatch) {
        return [{ op: 'add', path: `/elements/${rootId}/props/title`, value: renameMatch[1]!.trim() }];
      }
      const noteId = `note_${Date.now().toString(36)}`;
      const existingChildren = Array.isArray(elements[rootId]!.children) ? [...elements[rootId]!.children!] : [];
      return [
        {
          op: 'add',
          path: `/elements/${noteId}`,
          value: { type: 'Badge', props: { text: trimmed } },
        },
        {
          op: 'add',
          path: `/elements/${rootId}/children`,
          value: [...existingChildren, noteId],
        },
      ];
    }
  }
  return null;
}

export interface RenderA2uiWidgetOptions {
  item: PlacedItemRecord;
  actor: string;
  onPatch: (itemId: string, ops: unknown[], actor: string, note: string) => RecipeVersionNode;
  onRevert: (itemId: string, targetVersionId: string, actor: string) => RecipeVersionNode;
  onImproveRequested: (itemId: string, prompt: string, headVersionId: string) => void;
  onAction: (itemId: string, action: string, detail: Record<string, unknown>) => void;
}

export function renderA2uiWidget(container: HTMLElement, opts: RenderA2uiWidgetOptions): void {
  const { item, actor, onPatch, onRevert, onImproveRequested, onAction } = opts;
  const tree = ensureItemVersionTree(item);
  const head = getHead(tree) as RecipeVersionNode | null;
  const spec = normalizeScreenRecipe(head?.recipe);
  const localState: Record<string, unknown> = structuredClone(spec.state);

  container.innerHTML = '';
  container.className = 'sl-a2ui-wrap';

  const bodyEl = document.createElement('div');
  bodyEl.className = 'sl-a2ui-body';
  container.appendChild(bodyEl);

  const renderElementTree = () => {
    bodyEl.innerHTML = '';
    const renderNode = (id: string, depth = 0): HTMLElement => {
      const el = spec.elements[id];
      if (!el || depth > 24) {
        const miss = document.createElement('div');
        miss.className = 'sl-a2ui-muted';
        miss.textContent = `Missing element: ${id}`;
        return miss;
      }
      const props = el.props ?? {};
      const type = String(el.type || 'Text');
      const appendChildren = (parent: HTMLElement) => {
        for (const childId of el.children ?? []) {
          parent.appendChild(renderNode(childId, depth + 1));
        }
      };

      const renderers: Record<string, () => HTMLElement> = {
        Card: () => {
          const card = document.createElement('div');
          card.className = 'sl-a2ui-card';
          const title = resolveProp(props.title, localState);
          if (title) {
            const h = document.createElement('div');
            h.className = 'sl-a2ui-card-title';
            h.textContent = String(title);
            card.appendChild(h);
          }
          const sub = resolveProp(props.subtitle, localState);
          if (sub) {
            const s = document.createElement('div');
            s.className = 'sl-a2ui-muted';
            s.textContent = String(sub);
            card.appendChild(s);
          }
          appendChildren(card);
          return card;
        },
        Column: () => {
          const col = document.createElement('div');
          col.className = 'sl-a2ui-col';
          appendChildren(col);
          return col;
        },
        Stack: () => {
          const col = document.createElement('div');
          col.className = 'sl-a2ui-col';
          appendChildren(col);
          return col;
        },
        Row: () => {
          const row = document.createElement('div');
          row.className = 'sl-a2ui-row';
          appendChildren(row);
          return row;
        },
        Heading: () => {
          const h = document.createElement('div');
          h.className = 'sl-a2ui-heading';
          h.textContent = String(resolveProp(props.text ?? props.label ?? '', localState) ?? '');
          return h;
        },
        Text: () => {
          const p = document.createElement('div');
          p.className = 'sl-a2ui-text';
          p.textContent = String(resolveProp(props.text ?? props.value ?? '', localState) ?? '');
          return p;
        },
        Badge: () => {
          const b = document.createElement('span');
          b.className = 'sl-a2ui-badge';
          b.textContent = String(resolveProp(props.text ?? props.label ?? '', localState) ?? '');
          return b;
        },
        Metric: () => {
          const box = document.createElement('div');
          box.className = 'sl-a2ui-metric';
          const lbl = document.createElement('div');
          lbl.className = 'sl-a2ui-metric-label';
          lbl.textContent = String(resolveProp(props.label ?? '', localState) ?? '');
          const val = document.createElement('div');
          val.className = 'sl-a2ui-metric-value';
          val.textContent = String(resolveProp(props.value ?? '', localState) ?? '');
          box.append(lbl, val);
          return box;
        },
        Progress: () => {
          const wrap = document.createElement('div');
          wrap.className = 'sl-a2ui-progress';
          const bar = document.createElement('div');
          bar.className = 'sl-a2ui-progress-fill';
          const rawVal = Number(resolveProp(props.value ?? 0, localState) ?? 0);
          const max = Number(resolveProp(props.max ?? 100, localState) ?? 100) || 100;
          bar.style.width = `${Math.max(0, Math.min(100, (rawVal / max) * 100))}%`;
          wrap.appendChild(bar);
          return wrap;
        },
        Button: () => {
          const btn = document.createElement('button');
          btn.type = 'button';
          btn.className = 'sl-a2ui-btn';
          btn.textContent = String(resolveProp(props.label ?? props.text ?? 'Action', localState) ?? 'Action');
          btn.addEventListener('click', (e) => {
            e.stopPropagation();
            const actionName = String(props.action ?? (el.on?.press as { action?: string } | undefined)?.action ?? 'click');
            onAction(item.id, actionName, { elementId: id, state: structuredClone(localState) });
          });
          return btn;
        },
        TextField: () => {
          const wrap = document.createElement('label');
          wrap.className = 'sl-a2ui-field';
          if (props.label) {
            const lbl = document.createElement('span');
            lbl.className = 'sl-a2ui-field-label';
            lbl.textContent = String(resolveProp(props.label, localState) ?? '');
            wrap.appendChild(lbl);
          }
          const input = document.createElement('input');
          input.type = 'text';
          input.className = 'sl-a2ui-input';
          input.value = String(resolveProp(props.value ?? '', localState) ?? '');
          input.placeholder = String(resolveProp(props.placeholder ?? '', localState) ?? '');
          input.addEventListener('input', () => {
            const bind = (props.value as { $bindState?: string } | undefined)?.$bindState;
            if (bind) setByPointer(localState, bind, input.value);
          });
          wrap.appendChild(input);
          return wrap;
        },
        Slider: () => {
          const wrap = document.createElement('label');
          wrap.className = 'sl-a2ui-field';
          const lbl = document.createElement('span');
          lbl.className = 'sl-a2ui-field-label';
          const currentVal = Number(resolveProp(props.value ?? 50, localState) ?? 50);
          lbl.textContent = `${String(resolveProp(props.label ?? 'Value', localState) ?? 'Value')}: ${currentVal}`;
          const input = document.createElement('input');
          input.type = 'range';
          input.min = String(props.min ?? 0);
          input.max = String(props.max ?? 100);
          input.value = String(currentVal);
          input.addEventListener('input', () => {
            const num = Number(input.value);
            lbl.textContent = `${String(resolveProp(props.label ?? 'Value', localState) ?? 'Value')}: ${num}`;
            const bind = (props.value as { $bindState?: string } | undefined)?.$bindState;
            if (bind) {
              setByPointer(localState, bind, num);
              renderElementTree();
            }
          });
          wrap.append(lbl, input);
          return wrap;
        },
        Checkbox: () => {
          const wrap = document.createElement('label');
          wrap.className = 'sl-a2ui-check';
          const input = document.createElement('input');
          input.type = 'checkbox';
          input.checked = Boolean(resolveProp(props.checked ?? props.value ?? false, localState));
          input.addEventListener('change', () => {
            const bind = ((props.checked ?? props.value) as { $bindState?: string } | undefined)?.$bindState;
            if (bind) setByPointer(localState, bind, input.checked);
            onAction(item.id, 'toggle', { elementId: id, checked: input.checked });
          });
          const txt = document.createElement('span');
          txt.textContent = String(resolveProp(props.label ?? '', localState) ?? '');
          wrap.append(input, txt);
          return wrap;
        },
        Divider: () => {
          const hr = document.createElement('hr');
          hr.className = 'sl-a2ui-divider';
          return hr;
        },
        Image: () => {
          const img = document.createElement('img');
          img.className = 'sl-a2ui-img';
          img.src = String(resolveProp(props.src ?? props.url ?? '', localState) ?? '');
          img.alt = String(resolveProp(props.alt ?? '', localState) ?? '');
          return img;
        },
      };

      const builder = renderers[type];
      if (builder) return builder();
      const generic = document.createElement('div');
      generic.className = 'sl-a2ui-col';
      if (props.text || props.label) {
        const span = document.createElement('span');
        span.textContent = String(resolveProp(props.text ?? props.label, localState) ?? '');
        generic.appendChild(span);
      }
      appendChildren(generic);
      return generic;
    };

    if (spec.root) {
      bodyEl.appendChild(renderNode(spec.root));
    }
  };

  renderElementTree();

  // Inline "Improve this" footer + append-only version history & Revert popover
  const footer = document.createElement('div');
  footer.className = 'sl-improve-bar';
  footer.dataset.noDrag = 'true';

  const form = document.createElement('form');
  form.className = 'sl-improve-form';
  const input = document.createElement('input');
  input.type = 'text';
  input.className = 'sl-improve-input';
  input.placeholder = 'Improve this… (prompt or RFC 6902 JSON)';
  input.setAttribute('aria-label', 'Improve this widget');

  const sendBtn = document.createElement('button');
  sendBtn.type = 'submit';
  sendBtn.className = 'sl-improve-btn';
  sendBtn.textContent = 'Improve';

  const allVersions = listAllVersions(tree) as RecipeVersionNode[];
  const historyBtn = document.createElement('button');
  historyBtn.type = 'button';
  historyBtn.className = 'sl-history-btn';
  historyBtn.title = 'Version history & Revert';
  historyBtn.textContent = `${tree.headId} (${allVersions.length})`;

  const statusLine = document.createElement('div');
  statusLine.className = 'sl-improve-status';

  const historyPanel = document.createElement('div');
  historyPanel.className = 'sl-history-panel';
  historyPanel.hidden = true;

  const renderHistoryList = () => {
    historyPanel.innerHTML = '';
    const hdr = document.createElement('div');
    hdr.className = 'sl-history-header';
    hdr.textContent = `Versions (${listAllVersions(item.version_tree ?? tree).length})`;
    historyPanel.appendChild(hdr);
    const chain = listHistory(item.version_tree ?? tree) as RecipeVersionNode[];
    const all = listAllVersions(item.version_tree ?? tree) as RecipeVersionNode[];
    const currentHeadId = (item.version_tree ?? tree).headId;
    const ordered = [...all].reverse();
    for (const v of ordered) {
      const row = document.createElement('div');
      row.className = `sl-history-row${v.id === currentHeadId ? ' is-head' : ''}`;
      const meta = document.createElement('div');
      meta.className = 'sl-history-meta';
      const inChain = chain.some((c) => c.id === v.id);
      meta.textContent = `${v.id} · ${v.kind} · ${v.actor}${v.note ? ` — ${v.note}` : ''}${!inChain ? ' (branch)' : ''}`;
      row.appendChild(meta);
      if (v.id !== currentHeadId) {
        const revBtn = document.createElement('button');
        revBtn.type = 'button';
        revBtn.className = 'sl-revert-btn';
        revBtn.textContent = 'Revert';
        revBtn.addEventListener('click', (e) => {
          e.stopPropagation();
          onRevert(item.id, v.id, actor);
        });
        row.appendChild(revBtn);
      }
      historyPanel.appendChild(row);
    }
  };

  historyBtn.addEventListener('click', (e) => {
    e.stopPropagation();
    historyPanel.hidden = !historyPanel.hidden;
    if (!historyPanel.hidden) renderHistoryList();
  });

  form.addEventListener('submit', (e) => {
    e.preventDefault();
    e.stopPropagation();
    const prompt = input.value.trim();
    if (!prompt) return;
    const currentHead = getHead(item.version_tree ?? tree) as RecipeVersionNode;
    onImproveRequested(item.id, prompt, currentHead.id);
    const localOps = buildLocalImprovePatch(currentHead.recipe, prompt);
    if (localOps) {
      try {
        onPatch(item.id, localOps, actor, prompt);
        input.value = '';
        statusLine.textContent = '';
      } catch (err) {
        statusLine.textContent = err instanceof Error ? err.message : String(err);
      }
    } else {
      input.value = '';
      statusLine.textContent = 'Sent to agent…';
    }
  });

  form.append(input, sendBtn, historyBtn);
  footer.append(form, statusLine, historyPanel);
  container.appendChild(footer);
}

export { applyChildPatch, revertToVersion };
