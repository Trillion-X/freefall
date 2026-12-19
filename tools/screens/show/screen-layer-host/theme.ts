// tools/screens/show/screen-layer-host/theme.ts
//
// Applies canonical screen-look palette tokens onto :root while preserving a
// 100% transparent document canvas for desktop overlay hosting.

import { resolveScreenLookPalette } from '../../../screen-look/read-data/resolve-screen-look-palette.js';

export const DEFAULT_OVERLAY_THEME = {
  id: 'screen-layer-overlay-dark',
  mode: 'dark',
  tokens: [
    { key: 'bgPrimary', value: '#0f1117' },
    { key: 'bgSecondary', value: '#171a23' },
    { key: 'bgTertiary', value: '#222634' },
    { key: 'textPrimary', value: '#f3f5f9' },
    { key: 'textSecondary', value: '#a5afc2' },
    { key: 'textMuted', value: '#7c869c' },
    { key: 'accentPrimary', value: '#6366f1' },
    { key: 'colorInfo', value: '#3b82f6' },
    { key: 'colorSuccess', value: '#22c55e' },
    { key: 'colorWarning', value: '#f59e0b' },
    { key: 'colorError', value: '#ef4444' },
    { key: 'borderPrimary', value: 'rgba(255, 255, 255, 0.14)' },
  ],
};

export function applyScreenLookTheme(
  theme: Record<string, unknown> = DEFAULT_OVERLAY_THEME,
  doc: Document = document,
): Record<string, string> {
  const palette = resolveScreenLookPalette(theme) as Record<string, string>;
  const root = doc.documentElement;
  for (const [name, value] of Object.entries(palette)) {
    if (name.startsWith('--') && typeof value === 'string' && value.length > 0) {
      root.style.setProperty(name, value);
    }
  }
  // Ensure starter token defaults always resolve cleanly even in minimal custom themes.
  const guarantees: Record<string, string> = {
    '--color-info': palette['--color-info'] || '#3b82f6',
    '--accent-primary': palette['--accent-primary'] || '#6366f1',
    '--color-success': palette['--color-success'] || '#22c55e',
    '--color-warning': palette['--color-warning'] || '#f59e0b',
    '--color-error': palette['--color-error'] || '#ef4444',
    '--text-primary': palette['--text-primary'] || '#f3f5f9',
    '--text-secondary': palette['--text-secondary'] || '#a5afc2',
    '--border-primary': palette['--border-primary'] || 'rgba(255, 255, 255, 0.16)',
    '--sl-glass-bg': 'rgba(18, 21, 30, 0.88)',
    '--sl-glass-surface': 'rgba(22, 26, 36, 0.94)',
    '--sl-glass-hover': 'rgba(255, 255, 255, 0.09)',
    '--sl-shadow': '0 12px 32px rgba(0, 0, 0, 0.34), 0 1px 0 rgba(255, 255, 255, 0.06) inset',
  };
  for (const [k, v] of Object.entries(guarantees)) {
    root.style.setProperty(k, v);
  }
  return palette;
}
