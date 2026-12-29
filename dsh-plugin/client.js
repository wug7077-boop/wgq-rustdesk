/**
 * @wgq/dsh-rustdesk — DSH Web Client half (lazy-CJS, zero external dependencies).
 *
 * - Styled natively with `@wgq/workbench-ui` tokens + automatic `--dsw-alias-*` DSH host bridge.
 * - Zero boot overhead: CSS & API requests only execute when the user opens the panel.
 * - Full client configuration inside DSH Web + Android / Linux / Windows download center.
 */
window.__ModuleLoader__.load({
  id: '@wgq/dsh-rustdesk',
  factory: (require) => {
    const React = require('react');
    const { useCallback, useEffect, useMemo, useState } = React;
    const h = React.createElement;

    const PANEL_KEY = 'wgq-rustdesk';
    const PANEL_LABEL = '远程桌面';
    const STYLE_ID = 'wgq-rustdesk-workbench-css';
    const API_BASE = '/rustdesk/api';

    /* @workbench-css */
    const CSS = `
:root {
  --wb-raw-bg: #f6f7f9;
  --wb-raw-surface-1: #ffffff;
  --wb-raw-surface-2: #eef1f6;
  --wb-raw-input: #ffffff;
  --wb-raw-border-1: rgba(15, 23, 42, 0.11);
  --wb-raw-border-2: rgba(15, 23, 42, 0.2);
  --wb-raw-border-3: rgba(15, 23, 42, 0.3);
  --wb-raw-text-1: #181d27;
  --wb-raw-text-2: #5c667a;
  --wb-raw-text-3: #7b869c;
  --wb-raw-brand: #2563eb;
  --wb-raw-brand-hover: #1d4ed8;
  --wb-raw-brand-fg: #ffffff;
  --wb-raw-brand-soft: rgba(37, 99, 235, 0.13);
  --wb-raw-ok: #16a34a;
  --wb-raw-ok-soft: rgba(22, 163, 74, 0.13);
  --wb-raw-warn: #d97706;
  --wb-raw-warn-soft: rgba(217, 119, 6, 0.14);
  --wb-raw-err: #dc2626;
  --wb-raw-err-soft: rgba(220, 38, 38, 0.12);
  --wb-raw-purple: #7c3aed;
  --wb-raw-purple-soft: rgba(124, 58, 237, 0.13);
  --wb-raw-hover: rgba(15, 23, 42, 0.045);
  --wb-raw-hover-danger: rgba(220, 38, 38, 0.1);
  --wb-raw-focus: rgba(37, 99, 235, 0.24);
  --wb-raw-shadow-sm: 0 1px 3px rgba(15, 23, 42, 0.07);
  --wb-raw-shadow-lg: 0 24px 60px rgba(15, 23, 42, 0.22);

  --wb-term-bg: #0d1117;
  --wb-term-bar: #161b22;
  --wb-term-border: rgba(148, 163, 184, 0.22);
  --wb-term-fg: #dbe7f3;
  --wb-term-muted: #94a3b8;
  --wb-term-dot-r: #f87171;
  --wb-term-dot-y: #fbbf24;
  --wb-term-dot-g: #34d399;

  --wb-bg: var(--dsw-alias-bg-base, var(--wb-raw-bg));
  --wb-surface-1: var(--dsw-alias-bg-layer-1, var(--wb-raw-surface-1));
  --wb-surface-2: var(--dsw-alias-bg-layer-2, var(--wb-raw-surface-2));
  --wb-card-bg: var(--dsw-alias-settings-card-fill, var(--wb-surface-1));
  --wb-card-border: var(--dsw-alias-settings-card-stroke, var(--wb-border-1));
  --wb-input-bg: var(--dsw-alias-bg-base, var(--wb-raw-input));
  --wb-border-1: var(--dsw-alias-border-l1, var(--wb-raw-border-1));
  --wb-border-2: var(--dsw-alias-border-l2, var(--wb-raw-border-2));
  --wb-border-3: var(--dsw-alias-border-l3, var(--wb-raw-border-3));
  --wb-text-1: var(--dsw-alias-label-primary, var(--wb-raw-text-1));
  --wb-text-2: var(--dsw-alias-label-secondary, var(--wb-raw-text-2));
  --wb-text-3: var(--dsw-alias-label-tertiary, var(--wb-raw-text-3));
  --wb-brand: var(--dsw-alias-brand-primary, var(--wb-raw-brand));
  --wb-btn-primary: var(--dsw-alias-button-primary-fill, var(--wb-brand));
  --wb-btn-primary-hover: var(--dsw-alias-button-primary-hover, var(--wb-raw-brand-hover));
  --wb-btn-primary-fg: var(--dsw-alias-label-primary-foreground, var(--wb-raw-brand-fg));
  --wb-brand-soft: var(--wb-raw-brand-soft);
  --wb-ok: var(--dsw-alias-state-success-primary, var(--wb-raw-ok));
  --wb-ok-soft: var(--wb-raw-ok-soft);
  --wb-warn: var(--dsw-alias-state-warn-primary, var(--wb-raw-warn));
  --wb-warn-soft: var(--wb-raw-warn-soft);
  --wb-err: var(--dsw-alias-state-error-primary, var(--wb-raw-err));
  --wb-err-soft: var(--wb-raw-err-soft);
  --wb-purple: var(--wb-raw-purple);
  --wb-purple-soft: var(--wb-raw-purple-soft);
  --wb-hover: var(--dsw-alias-interactive-bg-hover, var(--wb-raw-hover));
  --wb-hover-danger: var(--dsw-alias-interactive-bg-hover-danger, var(--wb-raw-hover-danger));
  --wb-focus-ring: var(--dsw-focus-ring-color, var(--wb-raw-focus));
  --wb-elevation: var(--dsw-elevation-prominent, var(--wb-raw-shadow-lg));
  --wb-elevation-stroke: var(--dsw-elevation-stroke-color, var(--wb-border-2));
  --wb-shadow-sm: var(--wb-raw-shadow-sm);
  --wb-mask-bg: rgba(15, 23, 42, 0.52);
  --wb-mono: var(--dsw-font-mono, ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace);
  --wb-radius-xs: var(--dsw-radius-xs, 7px);
  --wb-radius-sm: var(--dsw-radius-sm, 8px);
  --wb-radius-md: var(--dsw-radius-md, 10px);
  --wb-radius-lg: var(--dsw-radius-lg, 14px);
  --wb-radius-xl: var(--dsw-radius-xl, 16px);
}

@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) {
    --wb-raw-bg: #0f1218;
    --wb-raw-surface-1: #171c27;
    --wb-raw-surface-2: #202635;
    --wb-raw-input: #11151e;
    --wb-raw-border-1: rgba(148, 163, 184, 0.17);
    --wb-raw-border-2: rgba(148, 163, 184, 0.3);
    --wb-raw-border-3: rgba(148, 163, 184, 0.42);
    --wb-raw-text-1: #e7ecf5;
    --wb-raw-text-2: #94a0b8;
    --wb-raw-text-3: #79859e;
    --wb-raw-brand: #4f8cff;
    --wb-raw-brand-hover: #3b7bff;
    --wb-raw-brand-soft: rgba(79, 140, 255, 0.17);
    --wb-raw-ok: #22c55e;
    --wb-raw-ok-soft: rgba(34, 197, 94, 0.16);
    --wb-raw-warn: #f59e0b;
    --wb-raw-warn-soft: rgba(245, 158, 11, 0.16);
    --wb-raw-err: #f87171;
    --wb-raw-err-soft: rgba(239, 68, 68, 0.16);
    --wb-raw-purple: #a78bfa;
    --wb-raw-purple-soft: rgba(139, 92, 246, 0.18);
    --wb-raw-hover: rgba(255, 255, 255, 0.055);
    --wb-raw-hover-danger: rgba(239, 68, 68, 0.14);
    --wb-raw-shadow-sm: 0 1px 3px rgba(0, 0, 0, 0.32);
    --wb-raw-shadow-lg: 0 24px 64px rgba(0, 0, 0, 0.56);
  }
}

.rd-shell {
  width: 100%;
  height: 100%;
  overflow-y: auto;
  background: var(--wb-bg);
  color: var(--wb-text-1);
  font-size: 13px;
  line-height: 1.5;
  box-sizing: border-box;
}
.rd-main {
  max-width: 1080px;
  margin: 0 auto;
  padding: 18px 20px 56px;
  display: flex;
  flex-direction: column;
  gap: 14px;
  box-sizing: border-box;
}
.rd-topbar { display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap; min-width: 0; }
.rd-title-row { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.rd-title { font-size: 18px; font-weight: 700; color: var(--wb-text-1); margin: 0; letter-spacing: -0.01em; }
.rd-sub { font-size: 12px; color: var(--wb-text-2); margin: 0; }
.rd-mono { font-family: var(--wb-mono); font-variant-numeric: tabular-nums; }
.rd-muted { color: var(--wb-text-2); }
.rd-subtle { color: var(--wb-text-3); }
.rd-row { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; }
.rd-between { display: flex; align-items: center; justify-content: space-between; gap: 10px; flex-wrap: wrap; }
.rd-stack { display: flex; flex-direction: column; gap: 12px; }
.rd-actions { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; }

@keyframes rd-pulse {
  0%, 100% { box-shadow: 0 0 0 0 var(--wb-ok-soft); }
  60% { box-shadow: 0 0 0 5px transparent; }
}
.rd-dot { width: 8px; height: 8px; border-radius: 999px; display: inline-block; flex-shrink: 0; }
.rd-dot-ok { background: var(--wb-ok); }
.rd-dot-warn { background: var(--wb-warn); }
.rd-dot-err { background: var(--wb-err); }
.rd-dot-info { background: var(--wb-brand); }
.rd-dot-subtle { background: var(--wb-text-3); }
.rd-dot-pulse { animation: rd-pulse 2.2s ease-in-out infinite; }

.rd-hero-grid { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 10px; }
@media (max-width: 780px) { .rd-hero-grid { grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 8px; } }
.rd-hero-card {
  border: 1px solid var(--wb-card-border);
  border-radius: var(--wb-radius-md);
  padding: 12px 14px;
  background: var(--wb-card-bg);
  display: flex;
  flex-direction: column;
  gap: 5px;
  min-width: 0;
}
.rd-hero-top { display: flex; align-items: center; justify-content: space-between; gap: 6px; }
.rd-hero-label { font-size: 12px; color: var(--wb-text-2); font-weight: 500; }
.rd-hero-val { font-size: 16.5px; font-weight: 700; color: var(--wb-text-1); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.rd-hero-sub { font-size: 11.5px; color: var(--wb-text-3); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }

.rd-seg-tabs {
  display: inline-flex;
  gap: 3px;
  padding: 3px;
  border-radius: var(--wb-radius-md);
  background: var(--wb-surface-2);
  border: 1px solid var(--wb-border-1);
  max-width: 100%;
  overflow-x: auto;
  scrollbar-width: none;
}
.rd-seg-tabs::-webkit-scrollbar { display: none; }
.rd-seg-tab {
  appearance: none;
  border: 1px solid transparent;
  border-radius: var(--wb-radius-xs);
  background: transparent;
  color: var(--wb-text-2);
  font: inherit;
  font-size: 12.5px;
  font-weight: 500;
  padding: 6px 12px;
  cursor: pointer;
  display: inline-flex;
  align-items: center;
  gap: 6px;
  white-space: nowrap;
  flex-shrink: 0;
}
.rd-seg-tab:hover { color: var(--wb-text-1); }
.rd-seg-tab-active {
  background: var(--wb-surface-1);
  color: var(--wb-text-1);
  font-weight: 600;
  border-color: var(--wb-border-1);
  box-shadow: var(--wb-shadow-sm);
}
.rd-pill {
  font-size: 11px;
  font-weight: 600;
  padding: 0 6px;
  border-radius: 999px;
  background: var(--wb-surface-2);
  color: var(--wb-text-2);
}
.rd-seg-tab-active .rd-pill { background: var(--wb-brand-soft); color: var(--wb-brand); }

.rd-card {
  border: 1px solid var(--wb-card-border);
  border-radius: var(--wb-radius-lg);
  padding: 15px 16px;
  background: var(--wb-card-bg);
}
.rd-subcard {
  border: 1px solid var(--wb-border-1);
  border-radius: var(--wb-radius-md);
  padding: 12px 14px;
  background: var(--wb-bg);
}
.rd-card-head { display: flex; align-items: flex-start; justify-content: space-between; gap: 10px; flex-wrap: wrap; margin-bottom: 12px; }
.rd-card-title { font-size: 14.5px; font-weight: 700; color: var(--wb-text-1); margin: 0; }
.rd-grid-2 { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 12px; }
.rd-grid-3 { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px; }
@media (max-width: 780px) { .rd-grid-2, .rd-grid-3 { grid-template-columns: 1fr; } }

.rd-device-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 14px;
  border: 1px solid var(--wb-border-1);
  border-radius: var(--wb-radius-md);
  background: var(--wb-card-bg);
  flex-wrap: wrap;
}
.rd-device-info { min-width: 0; flex: 1; display: flex; flex-direction: column; gap: 3px; }
.rd-device-name { font-size: 14px; font-weight: 600; color: var(--wb-text-1); }
.rd-device-meta { font-size: 12px; color: var(--wb-text-2); font-family: var(--wb-mono); word-break: break-all; }

.rd-filter-pill {
  appearance: none;
  border: 1px solid var(--wb-border-1);
  border-radius: 999px;
  background: transparent;
  color: var(--wb-text-2);
  font: inherit;
  font-size: 11.5px;
  font-weight: 500;
  padding: 4px 10px;
  cursor: pointer;
}
.rd-filter-pill-active {
  border-color: var(--wb-brand);
  background: var(--wb-brand-soft);
  color: var(--wb-brand);
  font-weight: 600;
}

.rd-badge { display: inline-flex; align-items: center; gap: 5px; padding: 2px 8px; border-radius: 999px; font-size: 11px; font-weight: 600; white-space: nowrap; }
.rd-badge-ok { background: var(--wb-ok-soft); color: var(--wb-ok); }
.rd-badge-info { background: var(--wb-brand-soft); color: var(--wb-brand); }
.rd-badge-warn { background: var(--wb-warn-soft); color: var(--wb-warn); }
.rd-badge-err { background: var(--wb-err-soft); color: var(--wb-err); }
.rd-badge-purple { background: var(--wb-purple-soft); color: var(--wb-purple); }
.rd-badge-subtle { background: var(--wb-surface-2); color: var(--wb-text-2); }

.rd-alert { padding: 10px 13px; border-radius: var(--wb-radius-sm); font-size: 12.5px; border: 1px solid var(--wb-border-1); background: var(--wb-surface-2); color: var(--wb-text-1); }
.rd-alert-ok { background: var(--wb-ok-soft); border-color: var(--wb-ok); color: var(--wb-text-1); }
.rd-alert-warn { background: var(--wb-warn-soft); border-color: var(--wb-warn); color: var(--wb-text-1); }
.rd-alert-err { background: var(--wb-err-soft); border-color: var(--wb-err); color: var(--wb-err); }

.rd-field { display: flex; flex-direction: column; gap: 5px; min-width: 0; }
.rd-label { font-size: 12px; font-weight: 500; color: var(--wb-text-2); }
.rd-input, .rd-select {
  width: 100%;
  box-sizing: border-box;
  border: 1px solid var(--wb-border-2);
  border-radius: var(--wb-radius-sm);
  background: var(--wb-input-bg);
  color: var(--wb-text-1);
  font: inherit;
  font-size: 12.5px;
  padding: 7px 10px;
  outline: none;
}
.rd-input:focus, .rd-select:focus {
  border-color: var(--wb-brand);
  box-shadow: 0 0 0 2px var(--wb-focus-ring);
}

.rd-btn {
  appearance: none;
  border: 1px solid var(--wb-border-2);
  border-radius: var(--wb-radius-sm);
  background: var(--wb-surface-1);
  color: var(--wb-text-1);
  font: inherit;
  font-size: 12.5px;
  font-weight: 500;
  padding: 6px 12px;
  cursor: pointer;
  text-decoration: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 5px;
  white-space: nowrap;
  box-sizing: border-box;
}
.rd-btn:hover:not(:disabled) { border-color: var(--wb-border-3); background: var(--wb-hover); }
.rd-btn:disabled { opacity: 0.48; cursor: default; }
.rd-btn-xs { padding: 4px 10px; font-size: 12px; border-radius: var(--wb-radius-xs); }
.rd-btn-primary { background: var(--wb-btn-primary); border-color: transparent; color: var(--wb-btn-primary-fg); }
.rd-btn-primary:hover:not(:disabled) { background: var(--wb-btn-primary-hover); border-color: transparent; color: var(--wb-btn-primary-fg); }
.rd-btn-danger { border-color: var(--wb-err); color: var(--wb-err); background: transparent; }
.rd-btn-danger:hover:not(:disabled) { background: var(--wb-hover-danger); }

.rd-switch-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 9px 0;
  border-bottom: 1px solid var(--wb-border-1);
}
.rd-switch-row:last-child { border-bottom: 0; }
.rd-switch {
  appearance: none;
  border: 0;
  padding: 2px;
  width: 34px;
  height: 20px;
  border-radius: 999px;
  background: var(--wb-border-3);
  position: relative;
  cursor: pointer;
  flex-shrink: 0;
  display: inline-flex;
  align-items: center;
  transition: background 0.16s ease;
}
.rd-switch-on { background: var(--wb-btn-primary); }
.rd-switch-thumb {
  width: 16px;
  height: 16px;
  border-radius: 999px;
  background: var(--wb-btn-primary-fg);
  transform: translateX(0);
  transition: transform 0.16s ease;
}
.rd-switch-on .rd-switch-thumb { transform: translateX(14px); }

.rd-table-wrap { overflow-x: auto; -webkit-overflow-scrolling: touch; border: 1px solid var(--wb-border-1); border-radius: var(--wb-radius-md); }
.rd-table { width: 100%; border-collapse: collapse; font-size: 12.2px; }
.rd-table th, .rd-table td { text-align: left; padding: 8px 11px; border-bottom: 1px solid var(--wb-border-1); }
.rd-table th { color: var(--wb-text-2); font-weight: 600; font-size: 11.5px; white-space: nowrap; background: var(--wb-surface-2); }
.rd-table tr:last-child td { border-bottom: 0; }

.rd-term { border-radius: var(--wb-radius-md); overflow: hidden; border: 1px solid var(--wb-term-border); background: var(--wb-term-bg); color: var(--wb-term-fg); }
.rd-term-bar { display: flex; align-items: center; justify-content: space-between; padding: 7px 11px; background: var(--wb-term-bar); border-bottom: 1px solid var(--wb-term-border); }
.rd-term-dots { display: inline-flex; gap: 5px; }
.rd-term-dot-r, .rd-term-dot-y, .rd-term-dot-g { width: 8px; height: 8px; border-radius: 999px; display: inline-block; opacity: 0.8; }
.rd-term-dot-r { background: var(--wb-term-dot-r); }
.rd-term-dot-y { background: var(--wb-term-dot-y); }
.rd-term-dot-g { background: var(--wb-term-dot-g); }
.rd-term-title { font-size: 11.5px; color: var(--wb-term-muted); font-family: var(--wb-mono); }
.rd-term-body { margin: 0; padding: 11px 13px; font-family: var(--wb-mono); font-size: 12px; line-height: 1.55; max-height: 280px; overflow: auto; white-space: pre-wrap; word-break: break-all; color: var(--wb-term-fg); }

.rd-dl-card {
  border: 1px solid var(--wb-card-border);
  border-radius: var(--wb-radius-lg);
  padding: 15px 16px;
  background: var(--wb-card-bg);
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.rd-dl-url {
  font-family: var(--wb-mono);
  font-size: 11px;
  color: var(--wb-text-2);
  background: var(--wb-bg);
  border: 1px solid var(--wb-border-1);
  border-radius: var(--wb-radius-xs);
  padding: 6px 8px;
  word-break: break-all;
}

.rd-modal-mask { position: fixed; inset: 0; z-index: 9999; background: var(--wb-mask-bg); backdrop-filter: blur(4px); display: flex; align-items: center; justify-content: center; padding: 20px; }
.rd-modal { width: min(100%, 560px); max-height: 88vh; overflow: auto; border-radius: var(--wb-radius-xl); border: 1px solid var(--wb-elevation-stroke); background: var(--wb-surface-1); color: var(--wb-text-1); box-shadow: var(--wb-elevation); }
.rd-modal-head { display: flex; align-items: flex-start; justify-content: space-between; gap: 12px; padding: 14px 18px; border-bottom: 1px solid var(--wb-border-1); }
.rd-modal-body { padding: 15px 18px 18px; display: flex; flex-direction: column; gap: 12px; }
.rd-modal-foot { display: flex; align-items: center; justify-content: flex-end; gap: 8px; padding-top: 12px; border-top: 1px solid var(--wb-border-1); }

@media (max-width: 640px) {
  .rd-main { padding: 12px 12px 44px; gap: 11px; }
  .rd-card, .rd-dl-card { padding: 12px 13px; border-radius: var(--wb-radius-md); }
  .rd-btn { min-height: 36px; }
  .rd-modal-mask { align-items: flex-end; padding: 0; }
  .rd-modal { width: 100%; max-height: 90dvh; border-radius: 16px 16px 0 0; border-bottom: 0; border-left: 0; border-right: 0; }
  .rd-modal-body { padding: 13px 15px calc(18px + env(safe-area-inset-bottom, 0px)); }
  .rd-modal-foot { flex-direction: column-reverse; align-items: stretch; }
  .rd-modal-foot .rd-btn { width: 100%; }
}
.rd-check-row {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  font-size: 12.5px;
  color: var(--wb-text-1);
  cursor: pointer;
}
.rd-check-row input[type="checkbox"] {
  margin-top: 2px;
  accent-color: var(--wb-brand);
}
.rd-et-bar {
  background: var(--wb-card-bg);
  border: 1px solid var(--wb-card-border);
  border-radius: var(--wb-radius-lg);
  padding: 10px 14px;
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.rd-strategy-list {
  display: flex;
  flex-direction: column;
  gap: 8px;
}
.rd-strategy-card {
  display: flex;
  align-items: flex-start;
  gap: 10px;
  padding: 10px 12px;
  border-radius: var(--wb-radius-md);
  border: 1px solid var(--wb-border-1);
  background: var(--wb-surface-2);
  cursor: pointer;
  transition: border-color 0.14s ease, background 0.14s ease;
}
.rd-strategy-card-active {
  border-color: var(--wb-brand);
  background: var(--wb-surface-1);
}
.rd-strategy-card input[type="radio"] {
  margin-top: 3px;
  accent-color: var(--wb-brand);
}
.rd-strategy-title { font-size: 13px; font-weight: 600; color: var(--wb-text-1); }
.rd-strategy-desc { font-size: 11.8px; color: var(--wb-text-2); margin-top: 2px; line-height: 1.45; }
.rd-section-divider {
  border-top: 1px solid var(--wb-border-1);
  margin: 10px 0 6px;
  padding-top: 10px;
}
.rd-intro-details {
  background: var(--wb-card-bg);
  border: 1px solid var(--wb-card-border);
  border-radius: var(--wb-radius-lg);
  padding: 12px 16px;
}
.rd-intro-summary {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  cursor: pointer;
  list-style: none;
  font-size: 13px;
  font-weight: 600;
  color: var(--wb-text-2);
}
.rd-intro-summary::-webkit-details-marker { display: none; }
.rd-intro-body {
  margin-top: 12px;
  padding-top: 12px;
  border-top: 1px solid var(--wb-border-1);
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
}
.rd-intro-item {
  background: var(--wb-surface-2);
  border: 1px solid var(--wb-border-1);
  border-radius: var(--wb-radius-md);
  padding: 10px 12px;
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.rd-intro-item strong { font-size: 12.5px; color: var(--wb-text-1); }
.rd-intro-item p { margin: 0; font-size: 12px; color: var(--wb-text-2); line-height: 1.5; }
@media (max-width: 760px) {
  .rd-intro-body { grid-template-columns: 1fr; }
}
@media (max-width: 640px) and (pointer: coarse) {
  .rd-input, .rd-select { font-size: 16px; }
}
`;

    function ensureStyleInjected() {
      if (typeof document === 'undefined') return;
      if (document.getElementById(STYLE_ID)) return;
      const el = document.createElement('style');
      el.id = STYLE_ID;
      el.textContent = CSS;
      document.head.appendChild(el);
    }

    function formatId(raw) {
      const s = String(raw || '').replace(/\s+/g, '');
      if (!s) return '-';
      if (!/^\d+$/.test(s) || s.length <= 6) return s;
      return s.replace(/\B(?=(\d{3})+(?!\d))/g, ' ');
    }

    function formatSize(bytes) {
      if (!bytes || bytes <= 0) return '';
      const mb = bytes / (1024 * 1024);
      return `${mb.toFixed(1)} MB`;
    }

    function cleanIp(raw) {
      return String(raw || '').replace(/^::ffff:/i, '').trim();
    }

    async function apiFetch(path, opts) {
      const res = await fetch(`${API_BASE}${path}`, {
        credentials: 'same-origin',
        headers: { 'content-type': 'application/json', ...(opts?.headers || {}) },
        ...opts,
      });
      let data = null;
      try { data = await res.json(); } catch {}
      if (!res.ok || (data && data.ok === false)) {
        const err = new Error(data?.error || `HTTP ${res.status}`);
        err.data = data;
        err.status = res.status;
        throw err;
      }
      return data || { ok: true };
    }

    function RustDeskIcon(props) {
      const size = props && props.size ? props.size : 16;
      return h(
        'svg',
        {
          viewBox: '0 0 24 24',
          width: size,
          height: size,
          fill: 'none',
          stroke: 'currentColor',
          strokeWidth: 1.7,
          strokeLinecap: 'round',
          strokeLinejoin: 'round',
          'aria-hidden': 'true',
          style: { display: 'block' },
        },
        h('rect', { x: 2.5, y: 3.5, width: 19, height: 13, rx: 2.2 }),
        h('path', { d: 'M8 20.5h8M12 16.5v4' }),
        h('circle', { cx: 12, cy: 10, r: 2.2 }),
      );
    }

    function SwitchRow({ label, desc, checked, disabled, onToggle }) {
      return h(
        'div',
        { className: 'rd-switch-row' },
        h(
          'div',
          { style: { minWidth: 0 } },
          h('div', { style: { fontWeight: 600, fontSize: 13 } }, label),
          desc ? h('div', { className: 'rd-muted', style: { fontSize: 11.5 } }, desc) : null,
        ),
        h(
          'button',
          {
            type: 'button',
            role: 'switch',
            'aria-checked': Boolean(checked),
            disabled: Boolean(disabled),
            className: `rd-switch${checked ? ' rd-switch-on' : ''}`,
            onClick: () => onToggle(!checked),
          },
          h('span', { className: 'rd-switch-thumb' }),
        ),
      );
    }

    function TerminalBox({ title, text, emptyText }) {
      return h(
        'div',
        { className: 'rd-term' },
        h(
          'div',
          { className: 'rd-term-bar' },
          h(
            'span',
            { className: 'rd-term-dots' },
            h('i', { className: 'rd-term-dot-r' }),
            h('i', { className: 'rd-term-dot-y' }),
            h('i', { className: 'rd-term-dot-g' }),
          ),
          h('span', { className: 'rd-term-title' }, title || 'output'),
        ),
        h('pre', { className: 'rd-term-body' }, text || emptyText || '暂无输出'),
      );
    }

    function RustDeskWorkbenchPanel() {
      // 配置放上：默认直达「配置与登录」页，插件介绍折叠置于最底部
      const [tab, setTab] = useState('config');
      const [loading, setLoading] = useState(true);
      const [busy, setBusy] = useState(false);
      const [notice, setNotice] = useState(null);
      const [overview, setOverview] = useState(null);
      const [devices, setDevices] = useState([]);
      const [filter, setFilter] = useState('all');
      const [search, setSearch] = useState('');

      // Login form (bidirectional shared auth with desktop client)
      const [loginServer, setLoginServer] = useState('');
      const [loginUser, setLoginUser] = useState('');
      const [loginPass, setLoginPass] = useState('');
      const [loginAccountId, setLoginAccountId] = useState('');
      const [showSwitchLogin, setShowSwitchLogin] = useState(false);

      // In-plugin client install / reinstall / uninstall modal
      const [pkgModal, setPkgModal] = useState(null); // null | 'reinstall' | 'uninstall'
      const [pkgKeepConfig, setPkgKeepConfig] = useState(true);
      const [pkgSudoPass, setPkgSudoPass] = useState('');
      const [pkgSourceUrl, setPkgSourceUrl] = useState('');
      const [pkgLogs, setPkgLogs] = useState('');
      const [pkgNeedSudo, setPkgNeedSudo] = useState(false);

      // Plugin / download config form
      const [binaryPath, setBinaryPath] = useState('');
      const [releaseRepo, setReleaseRepo] = useState('');
      const [dlAndroid, setDlAndroid] = useState('');
      const [dlLinux, setDlLinux] = useState('');
      const [dlWindows, setDlWindows] = useState('');

      // Headless exec modal
      const [execModal, setExecModal] = useState(null);
      const [execCmd, setExecCmd] = useState('uname -a');
      const [execOutput, setExecOutput] = useState('');

      // EasyTier linkage & per-device 3-way strategy modal
      const [etDirectModal, setEtDirectModal] = useState(null); // { device, strategy, endpoint, detectedEndpoint, mode }
      const [etManualOpen, setEtManualOpen] = useState(false);
      const [etSettingsOpen, setEtSettingsOpen] = useState(false);
      const [etDefaultEndpoint, setEtDefaultEndpoint] = useState('127.0.0.1:22118');
      const [etdeckUrlInput, setEtdeckUrlInput] = useState('http://127.0.0.1:18510');

      // SSH deploy form
      const [sshProfileId, setSshProfileId] = useState('');
      const [sshHost, setSshHost] = useState('');
      const [sshPort, setSshPort] = useState('22');
      const [sshUser, setSshUser] = useState('root');
      const [sshPass, setSshPass] = useState('');
      const [sshKey, setSshKey] = useState('');
      const [sshRegAccount, setSshRegAccount] = useState('admin');
      const [sshRegPass, setSshRegPass] = useState('');
      const [sshRegRole, setSshRegRole] = useState('admin');
      const [sshOutput, setSshOutput] = useState('');

      // Admin state
      const [adminData, setAdminData] = useState(null);
      const [adminLogs, setAdminLogs] = useState([]);
      const [logService, setLogService] = useState('hbbs');

      const showNotice = useCallback((type, text) => {
        setNotice({ type, text });
      }, []);

      const refreshAll = useCallback(async () => {
        setLoading(true);
        try {
          const ov = await apiFetch('/overview');
          setOverview(ov);
          if (ov.session?.server && !loginServer) setLoginServer(ov.session.server);
          if (ov.session?.username && !loginUser) setLoginUser(ov.session.username);
          setBinaryPath(ov.pluginConfig?.binaryPath || '');
          setReleaseRepo(ov.pluginConfig?.releaseRepo || '');
          setDlAndroid(ov.pluginConfig?.downloads?.android || '');
          setDlLinux(ov.pluginConfig?.downloads?.linux || '');
          setDlWindows(ov.pluginConfig?.downloads?.windows || '');
          if (ov.easytier?.defaultEndpoint) setEtDefaultEndpoint(ov.easytier.defaultEndpoint);
          if (ov.easytier?.etdeckUrl) setEtdeckUrlInput(ov.easytier.etdeckUrl);

          if (ov.session?.logged_in) {
            try {
              const devRes = await apiFetch('/devices');
              setDevices(devRes.devices || []);
            } catch {
              setDevices([]);
            }
          } else {
            setDevices([]);
          }
        } catch (err) {
          showNotice('err', `加载失败: ${err.message}`);
        } finally {
          setLoading(false);
        }
      }, [loginServer, loginUser, showNotice]);

      const loadAdmin = useCallback(async () => {
        try {
          const [ov, logs] = await Promise.all([
            apiFetch('/admin/overview'),
            apiFetch(`/admin/logs?service=${encodeURIComponent(logService)}&lines=120`),
          ]);
          setAdminData(ov);
          setAdminLogs(logs.lines || []);
        } catch (err) {
          showNotice('err', `加载运维信息失败: ${err.message}`);
        }
      }, [logService, showNotice]);

      useEffect(() => {
        ensureStyleInjected();
        refreshAll();
      }, []);

      // Auto-sync shared desktop authentication whenever browser regains focus
      const sessionSigRef = React.useRef('');
      useEffect(() => {
        const s = overview?.session;
        if (s) {
          sessionSigRef.current = `${Boolean(s.logged_in)}|${s.username || ''}|${s.server || ''}|${s.device_id || ''}`;
        }
      }, [overview?.session]);

      useEffect(() => {
        let active = true;
        const checkSharedSession = async () => {
          if (!active || document.hidden) return;
          try {
            const res = await apiFetch('/auth/session');
            const s = res?.session;
            if (!active || !s) return;
            const nextSig = `${Boolean(s.logged_in)}|${s.username || ''}|${s.server || ''}|${s.device_id || ''}`;
            if (sessionSigRef.current && nextSig !== sessionSigRef.current) {
              sessionSigRef.current = nextSig;
              await refreshAll();
              showNotice(
                'ok',
                s.logged_in
                  ? `已自动同步桌面端登录态：${s.username}`
                  : '检测到桌面端已退出登录，DSH 登录态已同步清空',
              );
            }
          } catch {
            // ignore transient background checks
          }
        };
        const onVis = () => { if (!document.hidden) checkSharedSession(); };
        window.addEventListener('focus', checkSharedSession);
        document.addEventListener('visibilitychange', onVis);
        const iv = setInterval(checkSharedSession, 12000);
        return () => {
          active = false;
          window.removeEventListener('focus', checkSharedSession);
          document.removeEventListener('visibilitychange', onVis);
          clearInterval(iv);
        };
      }, [refreshAll, showNotice]);

      useEffect(() => {
        if (tab === 'admin' && overview?.session?.is_admin) {
          loadAdmin();
        }
      }, [tab, overview?.session?.is_admin, loadAdmin]);

      const runtime = overview?.runtime || {};
      const session = overview?.session || {};
      const clientOptions = overview?.clientOptions || {};
      const downloads = overview?.downloads || { items: [] };
      const easytier = overview?.easytier || {
        enabled: true,
        available: false,
        etdeckUrl: 'http://127.0.0.1:18510',
        defaultEndpoint: '127.0.0.1:22118',
        forwards: [],
        rustdeskForwards: [],
        activeRustdeskCount: 0,
        deviceOverrides: {},
      };
      const rustdeskForwards = useMemo(
        () => (Array.isArray(easytier.rustdeskForwards)
          ? easytier.rustdeskForwards
          : (easytier.forwards || []).filter((f) => Boolean(f?.isRustDesk))),
        [easytier],
      );
      const activeRustdeskForwards = useMemo(
        () => rustdeskForwards.filter((f) => Boolean(f?.active)),
        [rustdeskForwards],
      );
      const authHub = overview?.authHub || { available: false, unlocked: false, sshHosts: [], accounts: [] };
      const selectedAuthAccount = useMemo(
        () => (authHub.accounts || []).find((a) => a.id === loginAccountId) || null,
        [authHub.accounts, loginAccountId],
      );
      const selectedAuthSsh = useMemo(
        () => (authHub.sshHosts || []).find((s) => s.id === sshProfileId) || null,
        [authHub.sshHosts, sshProfileId],
      );
      const effectiveSshReady = Boolean(selectedAuthSsh || sshHost);
      const onlineCount = useMemo(() => devices.filter((d) => d.online).length, [devices]);
      const filteredDevices = useMemo(() => {
        const q = search.trim().toLowerCase();
        return devices.filter((d) => {
          if (filter === 'online' && !d.online) return false;
          if (filter === 'offline' && d.online) return false;
          if (!q) return true;
          return (
            String(d.hostname || '').toLowerCase().includes(q) ||
            String(d.device_id || '').toLowerCase().includes(q) ||
            String(d.os || '').toLowerCase().includes(q) ||
            cleanIp(d.last_ip).toLowerCase().includes(q)
          );
        });
      }, [devices, filter, search]);

      const copyText = (text, label) => {
        if (!text) return;
        navigator.clipboard?.writeText(String(text)).then(
          () => showNotice('ok', `已复制${label}`),
          () => showNotice('warn', '浏览器未授予剪贴板权限'),
        );
      };

      const runRuntimeAction = async (action, extra = {}) => {
        setBusy(true);
        try {
          const res = await apiFetch('/runtime', {
            method: 'POST',
            body: JSON.stringify({ action, ...extra }),
          });
          showNotice('ok', res.message || '操作已完成');
          await refreshAll();
        } catch (err) {
          showNotice('err', err.message);
        } finally {
          setBusy(false);
        }
      };

      const toggleClientOption = async (key, value) => {
        setBusy(true);
        try {
          const res = await apiFetch('/config', {
            method: 'PATCH',
            body: JSON.stringify({ clientOptions: { [key]: value } }),
          });
          setOverview((prev) => (prev
            ? {
                ...prev,
                clientOptions: res.clientOptions,
                ...(res.runtime ? { runtime: res.runtime } : {}),
              }
            : prev));
          if (key === 'direct-server' && res?.needsServiceRestart) {
            showNotice(
              'warn',
              `已写入 direct-server = ${value ? 'Y' : 'N'} 至 RustDesk2.toml；请点击右上角「重启后台服务」使 21118 端口变更立即生效`,
            );
          } else {
            showNotice('ok', `已保存客户端配置 ${key}`);
          }
        } catch (err) {
          showNotice('err', `保存失败: ${err.message}`);
        } finally {
          setBusy(false);
        }
      };

      const savePluginSettings = async () => {
        setBusy(true);
        try {
          const res = await apiFetch('/config', {
            method: 'PATCH',
            body: JSON.stringify({
              pluginConfig: {
                binaryPath,
                releaseRepo,
                downloads: { android: dlAndroid, linux: dlLinux, windows: dlWindows },
              },
            }),
          });
          setOverview((prev) => (prev ? { ...prev, pluginConfig: res.pluginConfig, downloads: res.downloads } : prev));
          showNotice('ok', '插件与三端下载配置已保存');
        } catch (err) {
          showNotice('err', err.message);
        } finally {
          setBusy(false);
        }
      };

      const handleLogin = async (e) => {
        e.preventDefault();
        setBusy(true);
        try {
          const body = selectedAuthAccount
            ? { accountProfileId: selectedAuthAccount.id }
            : { server: loginServer, username: loginUser, password: loginPass };
          const res = await apiFetch('/auth/login', {
            method: 'POST',
            body: JSON.stringify(body),
          });
          setLoginPass('');
          setShowSwitchLogin(false);
          showNotice(
            'ok',
            res?.mode === 'direct-shared-config'
              ? 'DSH 登录成功并已写入共享配置，安装/打开桌面端后自动共享登录态'
              : '登录成功并已与桌面端及后台服务双向共享鉴权（全程零 Key）',
          );
          await refreshAll();
        } catch (err) {
          showNotice('err', `登录失败: ${err.message}`);
        } finally {
          setBusy(false);
        }
      };

      const handleLogout = async () => {
        if (!window.confirm('退出登录将同步清空桌面端与 DSH 的共享登录态，确定继续吗？')) return;
        setBusy(true);
        try {
          await apiFetch('/auth/logout', { method: 'POST' });
          setShowSwitchLogin(false);
          showNotice('ok', '已退出登录，桌面端与 DSH 共享登录态已同步清除');
          await refreshAll();
        } catch (err) {
          showNotice('err', err.message);
        } finally {
          setBusy(false);
        }
      };

      const openPkgModal = (mode) => {
        setPkgModal(mode);
        setPkgKeepConfig(true);
        setPkgSudoPass('');
        setPkgSourceUrl('');
        setPkgLogs('');
        setPkgNeedSudo(false);
      };

      const handlePkgSubmit = async (e) => {
        e.preventDefault();
        if (!pkgModal) return;
        const isUninstall = pkgModal === 'uninstall';
        if (isUninstall && !pkgKeepConfig) {
          if (!window.confirm('您取消了「保留配置」，卸载将同时清除本机 RustDesk 账号与配置目录，确定继续吗？')) {
            return;
          }
        }
        setBusy(true);
        setPkgLogs(isUninstall ? '正在卸载本机 RustDesk 客户端...' : '正在准备并安装本机 RustDesk 客户端...');
        const sudoToSend = pkgSudoPass;
        setPkgSudoPass('');
        try {
          const endpoint = isUninstall ? '/client/uninstall' : '/client/reinstall';
          const payload = isUninstall
            ? { keepConfig: pkgKeepConfig, sudoPassword: sudoToSend }
            : { keepConfig: pkgKeepConfig, sourceUrl: pkgSourceUrl.trim(), sudoPassword: sudoToSend };
          const res = await apiFetch(endpoint, {
            method: 'POST',
            body: JSON.stringify(payload),
          });
          setPkgLogs(res.logs || res.message || '操作已完成');
          setPkgNeedSudo(false);
          showNotice('ok', res.message || (isUninstall ? '客户端已卸载' : '客户端安装/重装完成'));
          await refreshAll();
        } catch (err) {
          const needSudo = Boolean(err?.data?.needsSudoPassword);
          setPkgNeedSudo(needSudo);
          setPkgLogs([err?.data?.logs, `ERROR: ${err.message}`].filter(Boolean).join('\n'));
          showNotice('err', err.message);
        } finally {
          setBusy(false);
        }
      };

      const handleConnect = async (deviceOrId, mode, explicitDirectEndpoint = '') => {
        const isObj = deviceOrId && typeof deviceOrId === 'object';
        const deviceId = isObj ? String(deviceOrId.device_id || '') : String(deviceOrId || '');
        // Only bypass RustDesk ID when the user explicitly pinned a per-device override
        // or clicked the explicit EasyTier direct button; otherwise connect via RustDesk ID
        // so RustDesk core executes 4-tier automatic priority:
        // LAN -> true P2P (IPv6/IPv4/WebRTC) -> EasyTier tunnel (verified) -> hbbr relay.
        const pinnedOverride = isObj
          && deviceOrId.easytier_direct?.active
          && deviceOrId.easytier_direct?.source === 'override'
          ? String(deviceOrId.easytier_direct.endpoint || '')
          : '';
        const directEndpoint = String(explicitDirectEndpoint || pinnedOverride || '').trim();
        setBusy(true);
        try {
          await apiFetch('/devices/connect', {
            method: 'POST',
            body: JSON.stringify(
              directEndpoint
                ? { target: deviceId, mode, directEndpoint }
                : { target: deviceId, mode },
            ),
          });
          showNotice(
            'ok',
            directEndpoint
              ? `已通过 EasyTier 直连拉起本地客户端 (${directEndpoint} · ${mode})`
              : `已按自动四级择优拉起连接 ${formatId(deviceId)} (${mode}：内网 → P2P → EasyTier → 中继)`,
          );
        } catch (err) {
          showNotice('err', err.message);
        } finally {
          setBusy(false);
        }
      };

      const saveEasyTierConfig = async (patch, okMsg) => {
        setBusy(true);
        try {
          const res = await apiFetch('/easytier/config', {
            method: 'PUT',
            body: JSON.stringify(patch),
          });
          if (res?.easytier) {
            setOverview((prev) => (prev ? { ...prev, easytier: res.easytier, pluginConfig: res.pluginConfig || prev.pluginConfig } : prev));
          }
          showNotice('ok', okMsg || '已保存 EasyTier 内网直连设置');
          await refreshAll();
        } catch (err) {
          showNotice('err', err.message);
        } finally {
          setBusy(false);
        }
      };

      const openEasyTierModalForDevice = (device) => {
        const direct = device?.easytier_direct || {};
        const fallback = easytier.defaultEndpoint || '127.0.0.1:22118';
        const strategy = direct.source === 'override'
          ? 'override'
          : (direct.source === 'disabled-by-device' ? 'off' : 'auto');
        const detectedEndpoint = direct.source === 'etdeck-auto'
          ? String(direct.endpoint || '')
          : String(direct.matchedForward?.connectAddr || '');
        setEtDirectModal({
          device,
          strategy,
          endpoint: direct.endpoint || detectedEndpoint || fallback,
          detectedEndpoint,
          mode: 'desktop',
        });
      };

      const submitEasyTierDirectModal = async () => {
        if (!etDirectModal || !etDirectModal.device?.device_id) return;
        const dev = etDirectModal.device;
        const label = dev.hostname || dev.device_id;
        if (etDirectModal.strategy === 'auto') {
          await saveEasyTierConfig(
            { deviceId: dev.device_id, endpoint: '' },
            `已将 ${label} 设为自动四级择优（内网 → P2P → EasyTier → 中继）`,
          );
          setEtDirectModal(null);
          return;
        }
        if (etDirectModal.strategy === 'off') {
          await saveEasyTierConfig(
            { deviceId: dev.device_id, endpoint: '__off__' },
            `已为 ${label} 禁用 EasyTier 回退（仅走 RustDesk 原生链路）`,
          );
          setEtDirectModal(null);
          return;
        }
        const ep = String(etDirectModal.endpoint || '').trim();
        if (!ep) {
          showNotice('err', '请输入有效的直连地址（如 127.0.0.1:22118）');
          return;
        }
        await saveEasyTierConfig(
          { deviceId: dev.device_id, endpoint: ep, enabled: true },
          `已为 ${label} 固定直连地址 ${ep}`,
        );
        setEtDirectModal(null);
      };

      const handleUnbind = async (deviceId) => {
        if (!window.confirm(`确定从当前账号解绑设备 ${formatId(deviceId)} 吗？`)) return;
        setBusy(true);
        try {
          await apiFetch('/devices/unbind', {
            method: 'POST',
            body: JSON.stringify({ target: deviceId }),
          });
          showNotice('ok', `已解绑设备 ${formatId(deviceId)}`);
          await refreshAll();
        } catch (err) {
          showNotice('err', err.message);
        } finally {
          setBusy(false);
        }
      };

      const handleExec = async () => {
        if (!execModal) return;
        setBusy(true);
        setExecOutput('执行中...');
        try {
          const res = await apiFetch('/devices/exec', {
            method: 'POST',
            body: JSON.stringify({ target: execModal.device_id, command: execCmd, timeout: 30 }),
          });
          setExecOutput(
            res.data?.stdout || res.stdout || res.stderr || JSON.stringify(res.data || res, null, 2),
          );
        } catch (err) {
          setExecOutput(`ERROR: ${err.message}`);
        } finally {
          setBusy(false);
        }
      };

      const handleSshAction = async (kind) => {
        setBusy(true);
        setSshOutput(`正在执行 SSH ${kind}...`);
        try {
          const payload = selectedAuthSsh
            ? { sshProfileId: selectedAuthSsh.id }
            : {
                host: sshHost,
                port: Number(sshPort) || 22,
                user: sshUser || 'root',
                password: sshPass,
                keyPath: sshKey,
              };
          if (kind === 'register') {
            payload.account = sshRegAccount;
            payload.accountPassword = sshRegPass;
            payload.role = sshRegRole;
          }
          const res = await apiFetch(`/ssh/${kind}`, {
            method: 'POST',
            body: JSON.stringify(payload),
          });
          setSshOutput(JSON.stringify(res.data || res, null, 2));
          if (kind === 'register') setSshRegPass('');
          showNotice('ok', `SSH ${kind} 已完成（零 Key 策略）`);
        } catch (err) {
          setSshOutput(`ERROR: ${err.message}`);
          showNotice('err', err.message);
        } finally {
          setBusy(false);
        }
      };

      const tabs = [
        { id: 'config', label: '配置与登录' },
        { id: 'devices', label: '我的设备', badge: session.logged_in ? `${onlineCount}/${devices.length}` : null },
        { id: 'downloads', label: '客户端下载', badge: '3 端' },
        { id: 'deploy', label: 'SSH 部署' },
        ...(session.is_admin ? [{ id: 'admin', label: '服务端运维' }] : []),
      ];

      return h(
        'div',
        { className: 'rd-shell' },
        h(
          'div',
          { className: 'rd-main' },
          // Header
          h(
            'div',
            { className: 'rd-topbar' },
            h(
              'div',
              { className: 'rd-title-row' },
              h('h2', { className: 'rd-title' }, '远程桌面工作台'),
              session.logged_in
                ? h('span', { className: 'rd-badge rd-badge-ok' }, `已与桌面端共享登录 · ${session.username}`)
                : h('span', { className: 'rd-badge rd-badge-subtle' }, '未登录（桌面端 / DSH 双向共享）'),
              runtime.serviceRunning
                ? h('span', { className: 'rd-badge rd-badge-info' }, '后台服务运行中')
                : h('span', { className: 'rd-badge rd-badge-warn' }, runtime.installed ? '服务未启动' : '客户端未安装'),
            ),
            h(
              'div',
              { className: 'rd-actions' },
              h(
                'button',
                {
                  type: 'button',
                  className: 'rd-btn rd-btn-xs',
                  disabled: busy || loading,
                  onClick: refreshAll,
                },
                loading ? '同步中...' : '同步状态',
              ),
              h(
                'button',
                {
                  type: 'button',
                  className: 'rd-btn rd-btn-xs rd-btn-primary',
                  disabled: busy || !runtime.installed,
                  onClick: () => runRuntimeAction('open-gui'),
                },
                '打开桌面端',
              ),
            ),
          ),

          // 4-Card Operational Overview Hero Strip
          h(
            'div',
            { className: 'rd-hero-grid' },
            h(
              'div',
              { className: 'rd-hero-card' },
              h(
                'div',
                { className: 'rd-hero-top' },
                h('span', { className: 'rd-hero-label' }, '本机设备 ID'),
                session.device_id
                  ? h(
                      'button',
                      {
                        type: 'button',
                        className: 'rd-btn rd-btn-xs',
                        onClick: () => copyText(session.device_id, '设备 ID'),
                      },
                      '复制',
                    )
                  : null,
              ),
              h('div', { className: 'rd-hero-val rd-mono' }, formatId(session.device_id)),
              h('div', { className: 'rd-hero-sub' }, `${runtime.platform || '-'} / ${runtime.arch || '-'}`),
            ),
            h(
              'div',
              { className: 'rd-hero-card' },
              h(
                'div',
                { className: 'rd-hero-top' },
                h('span', { className: 'rd-hero-label' }, '后台服务与托盘'),
                h('span', {
                  className: `rd-dot ${runtime.serviceRunning ? 'rd-dot-ok rd-dot-pulse' : 'rd-dot-warn'}`,
                }),
              ),
              h(
                'div',
                { className: 'rd-hero-val' },
                runtime.serviceRunning
                  ? (runtime.trayRunning ? '服务 + 托盘运行中' : '服务运行中')
                  : (runtime.installed ? '后台服务未启动' : '未安装客户端'),
              ),
              h('div', { className: 'rd-hero-sub' }, 'DSH 退出不影响后台服务与托盘'),
            ),
            h(
              'div',
              { className: 'rd-hero-card' },
              h(
                'div',
                { className: 'rd-hero-top' },
                h('span', { className: 'rd-hero-label' }, '当前账号'),
                session.logged_in
                  ? h(
                      'span',
                      { className: `rd-badge ${session.is_admin ? 'rd-badge-warn' : 'rd-badge-info'}` },
                      session.is_admin ? '管理员' : '普通用户',
                    )
                  : h('span', { className: 'rd-badge rd-badge-subtle' }, '未登录'),
              ),
              h('div', { className: 'rd-hero-val' }, session.logged_in ? session.username : '未登录'),
              h(
                'div',
                { className: 'rd-hero-sub rd-mono' },
                session.logged_in
                  ? `${session.server || '-'} · 双方共享`
                  : '桌面端或 DSH 内登录均双向共享',
              ),
            ),
            h(
              'div',
              { className: 'rd-hero-card' },
              h(
                'div',
                { className: 'rd-hero-top' },
                h('span', { className: 'rd-hero-label' }, '绕过 TUN / P2P'),
                h('span', {
                  className: `rd-dot ${clientOptions['enable-bypass-tun'] ? 'rd-dot-ok' : 'rd-dot-subtle'}`,
                }),
              ),
              h(
                'div',
                { className: 'rd-hero-val' },
                clientOptions['enable-bypass-tun'] ? '已开启绕过 TUN' : '未开启绕过 TUN',
              ),
              h(
                'div',
                { className: 'rd-hero-sub' },
                `UDP:${clientOptions['enable-udp-punch'] ? '开' : '关'} · IPv6:${clientOptions['enable-ipv6-punch'] ? '开' : '关'} · WebRTC:${clientOptions['enable-webrtc'] ? '开' : '关'} · EasyTier:${easytier.enabled ? '开' : '关'}`,
              ),
            ),
          ),

          // Notice banner
          notice
            ? h(
                'div',
                {
                  className: `rd-alert ${notice.type === 'err' ? 'rd-alert-err' : notice.type === 'warn' ? 'rd-alert-warn' : 'rd-alert-ok'} rd-between`,
                },
                h('span', null, notice.text),
                h(
                  'button',
                  {
                    type: 'button',
                    className: 'rd-btn rd-btn-xs',
                    onClick: () => setNotice(null),
                  },
                  '关闭',
                ),
              )
            : null,

          // Segmented Pill Navigation
          h(
            'div',
            { className: 'rd-topbar' },
            h(
              'div',
              { className: 'rd-seg-tabs' },
              tabs.map((t) =>
                h(
                  'button',
                  {
                    key: t.id,
                    type: 'button',
                    className: `rd-seg-tab${tab === t.id ? ' rd-seg-tab-active' : ''}`,
                    onClick: () => setTab(t.id),
                  },
                  t.label,
                  t.badge ? h('span', { className: 'rd-pill' }, t.badge) : null,
                ),
              ),
            ),
            h(
              'div',
              { className: 'rd-actions' },
              h(
                'button',
                {
                  type: 'button',
                  className: 'rd-btn rd-btn-xs',
                  disabled: busy || !runtime.installed,
                  onClick: () => runRuntimeAction('start-tray'),
                },
                runtime.trayRunning ? '托盘运行中' : '拉起独立托盘',
              ),
              h(
                'button',
                {
                  type: 'button',
                  className: 'rd-btn rd-btn-xs',
                  disabled: busy || !runtime.installed,
                  onClick: () => runRuntimeAction(runtime.serviceRunning ? 'restart-service' : 'start-service'),
                },
                runtime.serviceRunning ? '重启后台服务' : '启动后台服务',
              ),
            ),
          ),

          // TAB 1: DEVICES
          tab === 'devices'
            ? h(
                'div',
                { className: 'rd-stack' },
                !runtime.installed
                  ? h(
                      'div',
                      { className: 'rd-alert rd-alert-warn rd-between' },
                      h('span', null, '本机未检测到 RustDesk 客户端，请先前往「客户端下载」安装 Linux 或 Windows 客户端。'),
                      h(
                        'button',
                        {
                          type: 'button',
                          className: 'rd-btn rd-btn-xs rd-btn-primary',
                          onClick: () => setTab('downloads'),
                        },
                        '去下载客户端',
                      ),
                    )
                  : null,
                // Compact single-row EasyTier status strip (manual IP:port & settings collapse cleanly)
                h(
                  'div',
                  { className: 'rd-et-bar' },
                  h(
                    'div',
                    { className: 'rd-between' },
                    h(
                      'div',
                      { className: 'rd-row' },
                      h('span', {
                        className: `rd-dot ${easytier.enabled && activeRustdeskForwards.length > 0 ? 'rd-dot-ok rd-dot-pulse' : (easytier.enabled && easytier.available ? 'rd-dot-warn' : 'rd-dot-subtle')}`,
                      }),
                      h('strong', { style: { fontSize: 12.8 } }, '四级自动择优'),
                      h(
                        'span',
                        { className: 'rd-sub' },
                        '内网 → 真 P2P → EasyTier 隧道 → 中继',
                      ),
                      h(
                        'span',
                        {
                          className: `rd-badge ${!easytier.enabled ? 'rd-badge-subtle' : (activeRustdeskForwards.length > 0 ? 'rd-badge-ok' : 'rd-badge-subtle')}`,
                        },
                        !easytier.enabled
                          ? 'EasyTier 回退已暂停'
                          : (easytier.available
                              ? (activeRustdeskForwards.length > 0
                                  ? `EasyTier 备选 ${activeRustdeskForwards.length} 条`
                                  : 'etdeck 在线 · 暂无 21118 转发')
                              : '未检测到本机 etdeck'),
                      ),
                    ),
                    h(
                      'div',
                      { className: 'rd-actions' },
                      h(
                        'button',
                        {
                          type: 'button',
                          className: `rd-btn rd-btn-xs${(etManualOpen || !session.logged_in) ? ' rd-btn-primary' : ''}`,
                          disabled: busy,
                          onClick: () => setEtManualOpen((v) => !v),
                        },
                        (etManualOpen || !session.logged_in) ? '收起手动直连' : '手动 IP 直连',
                      ),
                      h(
                        'button',
                        {
                          type: 'button',
                          className: `rd-btn rd-btn-xs${etSettingsOpen ? ' rd-btn-primary' : ''}`,
                          disabled: busy,
                          onClick: () => setEtSettingsOpen((v) => !v),
                        },
                        etSettingsOpen ? '收起设置' : '联动设置',
                      ),
                    ),
                  ),
                  (etManualOpen || !session.logged_in)
                    ? h(
                        'div',
                        { className: 'rd-stack', style: { gap: '8px' } },
                        h(
                          'div',
                          { className: 'rd-row', style: { flexWrap: 'wrap', gap: '8px' } },
                          h('input', {
                            className: 'rd-input rd-mono',
                            style: { flex: '1 1 220px', minWidth: 180 },
                            placeholder: '输入 IP:端口（默认 127.0.0.1:22118，如 10.144.144.10:21118）',
                            value: etDefaultEndpoint,
                            onChange: (e) => setEtDefaultEndpoint(e.target.value),
                            onKeyDown: (e) => {
                              if (e.key === 'Enter' && !busy && etDefaultEndpoint.trim()) {
                                handleConnect('', 'desktop', etDefaultEndpoint.trim());
                              }
                            },
                          }),
                          h(
                            'button',
                            {
                              type: 'button',
                              className: 'rd-btn rd-btn-xs rd-btn-primary',
                              disabled: busy || !runtime.installed || !etDefaultEndpoint.trim(),
                              onClick: () => handleConnect('', 'desktop', etDefaultEndpoint.trim()),
                            },
                            '直连桌面',
                          ),
                          h(
                            'button',
                            {
                              type: 'button',
                              className: 'rd-btn rd-btn-xs',
                              disabled: busy || !runtime.installed || !etDefaultEndpoint.trim(),
                              onClick: () => handleConnect('', 'file', etDefaultEndpoint.trim()),
                            },
                            '文件',
                          ),
                          h(
                            'button',
                            {
                              type: 'button',
                              className: 'rd-btn rd-btn-xs',
                              disabled: busy || !runtime.installed || !etDefaultEndpoint.trim(),
                              onClick: () => handleConnect('', 'terminal', etDefaultEndpoint.trim()),
                            },
                            '终端',
                          ),
                          h(
                            'button',
                            {
                              type: 'button',
                              className: 'rd-btn rd-btn-xs',
                              disabled: busy || !etDefaultEndpoint.trim(),
                              onClick: () => saveEasyTierConfig(
                                { defaultEndpoint: etDefaultEndpoint.trim() },
                                `已将默认手动直连地址保存为 ${etDefaultEndpoint.trim()}`,
                              ),
                            },
                            '设为默认',
                          ),
                        ),
                        rustdeskForwards.length > 0
                          ? h(
                              'div',
                              { className: 'rd-actions' },
                              h('span', { className: 'rd-sub' }, 'RustDesk 隧道快选：'),
                              rustdeskForwards.map((f, idx) => h(
                                'button',
                                {
                                  key: `bar-fwd-${idx}-${f.bindAddr}`,
                                  type: 'button',
                                  className: `rd-btn rd-btn-xs${etDefaultEndpoint.trim() === f.connectAddr ? ' rd-btn-primary' : ''}`,
                                  onClick: () => setEtDefaultEndpoint(f.connectAddr),
                                  title: `点击填入 ${f.connectAddr}（目标 ${f.dstAddr}）`,
                                },
                                `${f.connectAddr} → ${f.dstAddr}${f.comment ? ` (${f.comment})` : ''}`,
                              )),
                            )
                          : null,
                      )
                    : null,
                  etSettingsOpen
                    ? h(
                        'div',
                        { className: 'rd-subcard rd-stack' },
                        h(SwitchRow, {
                          label: '自动回退 EasyTier 隧道（全局）',
                          desc: '打洞失败时由客户端自动探测并加密验签本机 EasyTier 21118 转发，不经 hbbr 中继',
                          checked: Boolean(easytier.enabled),
                          disabled: busy,
                          onToggle: (v) => saveEasyTierConfig(
                            { enabled: v },
                            v ? '已开启全局 EasyTier 自动回退' : '已暂停全局 EasyTier 自动回退',
                          ),
                        }),
                        h(
                          'div',
                          { className: 'rd-field' },
                          h('label', { className: 'rd-label' }, '本机 etdeck 控制面地址（只读探测 21118 转发规则）'),
                          h('div', { className: 'rd-row' },
                            h('input', {
                              className: 'rd-input rd-mono',
                              placeholder: 'http://127.0.0.1:18510',
                              value: etdeckUrlInput,
                              onChange: (e) => setEtdeckUrlInput(e.target.value),
                            }),
                            h(
                              'button',
                              {
                                type: 'button',
                                className: 'rd-btn rd-btn-xs rd-btn-primary',
                                disabled: busy,
                                onClick: () => saveEasyTierConfig(
                                  { etdeckUrl: etdeckUrlInput.trim() },
                                  `已保存 etdeck 地址 ${etdeckUrlInput.trim()}`,
                                ),
                              },
                              '保存地址',
                            ),
                          ),
                        ),
                      )
                    : null,
                ),
                !session.logged_in
                  ? h(
                      'div',
                      { className: 'rd-card rd-between' },
                      h(
                        'div',
                        null,
                        h('h3', { className: 'rd-card-title' }, '尚未登录同账号远程桌面'),
                        h('p', { className: 'rd-sub' }, '上方已可直接通过 IP:端口 直连；登录同账号后还可自动同步在线设备列表。'),
                      ),
                      h(
                        'button',
                        {
                          type: 'button',
                          className: 'rd-btn rd-btn-primary',
                          onClick: () => setTab('config'),
                        },
                        '前往登录与配置',
                      ),
                    )
                  : h(
                      'div',
                      { className: 'rd-card rd-stack' },
                      h(
                        'div',
                        { className: 'rd-between' },
                        h(
                          'div',
                          { className: 'rd-row' },
                          h(
                            'button',
                            {
                              type: 'button',
                              className: `rd-filter-pill${filter === 'all' ? ' rd-filter-pill-active' : ''}`,
                              onClick: () => setFilter('all'),
                            },
                            `全部 (${devices.length})`,
                          ),
                          h(
                            'button',
                            {
                              type: 'button',
                              className: `rd-filter-pill${filter === 'online' ? ' rd-filter-pill-active' : ''}`,
                              onClick: () => setFilter('online'),
                            },
                            `在线 (${onlineCount})`,
                          ),
                          h(
                            'button',
                            {
                              type: 'button',
                              className: `rd-filter-pill${filter === 'offline' ? ' rd-filter-pill-active' : ''}`,
                              onClick: () => setFilter('offline'),
                            },
                            `离线 (${devices.length - onlineCount})`,
                          ),
                        ),
                        h('input', {
                          className: 'rd-input',
                          style: { maxWidth: 240 },
                          placeholder: '搜索主机名 / 设备 ID / IP',
                          value: search,
                          onChange: (e) => setSearch(e.target.value),
                        }),
                      ),
                      filteredDevices.length === 0
                        ? h('div', { className: 'rd-muted', style: { padding: '20px 0', textAlign: 'center' } }, '当前筛选条件下暂无设备')
                        : filteredDevices.map((d) => {
                            const isSelf = String(d.device_id) === String(session.device_id);
                            const etDir = d.easytier_direct || {};
                            const pinnedEtOverride = Boolean(etDir.active && etDir.source === 'override' && etDir.endpoint);
                            const disabledEt = etDir.source === 'disabled-by-device';
                            const autoEtReady = Boolean(etDir.active && etDir.source === 'etdeck-auto' && etDir.endpoint);
                            return h(
                              'div',
                              { key: d.device_id, className: 'rd-device-row' },
                              h(
                                'div',
                                { className: 'rd-device-info' },
                                h(
                                  'div',
                                  { className: 'rd-row' },
                                  h('span', {
                                    className: `rd-dot ${d.online ? 'rd-dot-ok rd-dot-pulse' : 'rd-dot-subtle'}`,
                                  }),
                                  h('span', { className: 'rd-device-name' }, d.hostname || d.device_id),
                                  isSelf ? h('span', { className: 'rd-badge rd-badge-info' }, '本机') : null,
                                  d.online
                                    ? h('span', { className: 'rd-badge rd-badge-ok' }, '在线')
                                    : h('span', { className: 'rd-badge rd-badge-subtle' }, '离线'),
                                  !isSelf && pinnedEtOverride
                                    ? h(
                                        'span',
                                        {
                                          className: 'rd-badge rd-badge-warn rd-mono',
                                          style: { cursor: 'pointer' },
                                          title: `已固定直连 ${etDir.endpoint}，点击切换连接策略`,
                                          onClick: () => openEasyTierModalForDevice(d),
                                        },
                                        `固定直连 ${etDir.endpoint}`,
                                      )
                                    : null,
                                  !isSelf && disabledEt
                                    ? h(
                                        'span',
                                        {
                                          className: 'rd-badge rd-badge-subtle',
                                          style: { cursor: 'pointer' },
                                          title: '该设备已禁用 EasyTier 回退，点击调整策略',
                                          onClick: () => openEasyTierModalForDevice(d),
                                        },
                                        '已禁用 EasyTier',
                                      )
                                    : null,
                                  !isSelf && autoEtReady
                                    ? h(
                                        'span',
                                        {
                                          className: 'rd-badge rd-badge-info',
                                          style: { cursor: 'pointer' },
                                          title: `自动择优（EasyTier 备选 ${etDir.endpoint}），点击调整策略或单次直连`,
                                          onClick: () => openEasyTierModalForDevice(d),
                                        },
                                        'EasyTier 备选',
                                      )
                                    : null,
                                ),
                                h(
                                  'div',
                                  { className: 'rd-device-meta' },
                                  `ID ${formatId(d.device_id)} · ${d.os || '-'} · ${cleanIp(d.last_ip) || '-'}`,
                                ),
                              ),
                              h(
                                'div',
                                { className: 'rd-actions' },
                                !isSelf
                                  ? [
                                      h(
                                        'button',
                                        {
                                          key: 'desk',
                                          type: 'button',
                                          className: 'rd-btn rd-btn-xs rd-btn-primary',
                                          disabled: busy,
                                          title: pinnedEtOverride
                                            ? `通过固定地址 ${etDir.endpoint} 连接`
                                            : '按 内网 → 真 P2P → EasyTier 隧道 → hbbr 中继 自动择优连接',
                                          onClick: () => handleConnect(d, 'desktop'),
                                        },
                                        pinnedEtOverride ? '连接桌面 (固定直连)' : '连接桌面',
                                      ),
                                      h(
                                        'button',
                                        {
                                          key: 'file',
                                          type: 'button',
                                          className: 'rd-btn rd-btn-xs',
                                          disabled: busy,
                                          onClick: () => handleConnect(d, 'file'),
                                        },
                                        '文件',
                                      ),
                                      h(
                                        'button',
                                        {
                                          key: 'term',
                                          type: 'button',
                                          className: 'rd-btn rd-btn-xs',
                                          disabled: busy,
                                          onClick: () => handleConnect(d, 'terminal'),
                                        },
                                        '终端',
                                      ),
                                      h(
                                        'button',
                                        {
                                          key: 'et-strategy',
                                          type: 'button',
                                          className: 'rd-btn rd-btn-xs',
                                          disabled: busy,
                                          onClick: () => openEasyTierModalForDevice(d),
                                        },
                                        '连接策略',
                                      ),
                                      h(
                                        'button',
                                        {
                                          key: 'exec',
                                          type: 'button',
                                          className: 'rd-btn rd-btn-xs',
                                          disabled: busy,
                                          onClick: () => {
                                            setExecModal(d);
                                            setExecOutput('');
                                          },
                                        },
                                        '远程命令',
                                      ),
                                    ]
                                  : null,
                                h(
                                  'button',
                                  {
                                    type: 'button',
                                    className: 'rd-btn rd-btn-xs rd-btn-danger',
                                    disabled: busy,
                                    onClick: () => handleUnbind(d.device_id),
                                  },
                                  '解绑',
                                ),
                              ),
                            );
                          }),
                    ),
              )
            : null,

          // TAB 2: ACCOUNT, SHARED AUTH, INSTALL/UNINSTALL & CLIENT CONFIG (PRIMARY TOP VIEW)
          tab === 'config'
            ? h(
                'div',
                { className: 'rd-grid-2' },
                // Left Column: Shared Login Auth + Client Install/Uninstall/Service
                h(
                  'div',
                  { className: 'rd-stack' },
                  // Shared Authentication Card
                  h(
                    'div',
                    { className: 'rd-card rd-stack' },
                    h(
                      'div',
                      { className: 'rd-card-head' },
                      h(
                        'div',
                        null,
                        h('h3', { className: 'rd-card-title' }, '账号登录（与桌面端双向共享鉴权）'),
                        h('p', { className: 'rd-sub' }, '桌面端与 DSH 共用同一套登录会话：任意一端登录或退出，另一端自动同步，全程零服务端 Key。'),
                      ),
                      session.logged_in
                        ? h('span', { className: 'rd-badge rd-badge-ok' }, '已共享登录')
                        : h('span', { className: 'rd-badge rd-badge-subtle' }, '未登录'),
                    ),
                    session.logged_in
                      ? h(
                          'div',
                          { className: 'rd-subcard rd-stack' },
                          h(
                            'div',
                            { className: 'rd-between' },
                            h(
                              'div',
                              null,
                              h(
                                'div',
                                { className: 'rd-row' },
                                h('strong', { style: { fontSize: 13.5 } }, session.username),
                                session.is_admin
                                  ? h('span', { className: 'rd-badge rd-badge-warn' }, '管理员')
                                  : h('span', { className: 'rd-badge rd-badge-info' }, '普通用户'),
                                h(
                                  'span',
                                  { className: 'rd-badge rd-badge-ok' },
                                  session.sync_source === 'desktop-config-file' ? '共享配置文件已同步' : '桌面端 IPC 已同步',
                                ),
                              ),
                              h(
                                'div',
                                { className: 'rd-muted rd-mono', style: { fontSize: 11.5, marginTop: 4 } },
                                `${session.server || '-'} · 设备 ID ${formatId(session.device_id)}`,
                              ),
                            ),
                          ),
                          h(
                            'div',
                            { className: 'rd-actions' },
                            h(
                              'button',
                              {
                                type: 'button',
                                className: 'rd-btn rd-btn-xs rd-btn-primary',
                                disabled: busy,
                                onClick: () => setTab('devices'),
                              },
                              `查看我的设备 (${devices.length})`,
                            ),
                            runtime.installed
                              ? h(
                                  'button',
                                  {
                                    type: 'button',
                                    className: 'rd-btn rd-btn-xs',
                                    disabled: busy,
                                    onClick: () => runRuntimeAction('reopen-gui'),
                                  },
                                  '刷新桌面端窗口',
                                )
                              : null,
                            h(
                              'button',
                              {
                                type: 'button',
                                className: 'rd-btn rd-btn-xs',
                                disabled: busy,
                                onClick: () => setShowSwitchLogin((v) => !v),
                              },
                              showSwitchLogin ? '收起切换表单' : '切换账号',
                            ),
                            h(
                              'button',
                              {
                                type: 'button',
                                className: 'rd-btn rd-btn-xs rd-btn-danger',
                                disabled: busy,
                                onClick: handleLogout,
                              },
                              '退出登录',
                            ),
                          ),
                        )
                      : null,
                    (!session.logged_in || showSwitchLogin)
                      ? h(
                          'form',
                          { className: 'rd-stack', onSubmit: handleLogin },
                          authHub.available
                            ? h(
                                'div',
                                { className: 'rd-subcard rd-stack' },
                                h(
                                  'div',
                                  { className: 'rd-field' },
                                  h('label', { className: 'rd-label' }, '凭据中心注入（可选 · 满足地址/账号/密码即可选来登录）'),
                                  authHub.unlocked
                                    ? h(
                                        'select',
                                        {
                                          className: 'rd-select',
                                          value: loginAccountId,
                                          onChange: (e) => setLoginAccountId(e.target.value),
                                        },
                                        h('option', { value: '' }, '手动输入服务端与账号密码'),
                                        (authHub.accounts || []).map((a) => h(
                                          'option',
                                          { key: a.id, value: a.id },
                                          `${a.matchTier === 'exact-service' ? '[专属] ' : '[通用可用] '}${a.name} (${a.username} @ ${a.endpoint})${a.isDefault ? ' ★默认' : ''}`,
                                        )),
                                      )
                                    : h(
                                        'p',
                                        { className: 'rd-sub' },
                                        '已检测到凭据中心（当前未解锁）：请先在左侧「凭据中心」主密码登录后点刷新，或直接在下方手动填写。',
                                      ),
                                ),
                                selectedAuthAccount
                                  ? h(
                                      'p',
                                      { className: 'rd-sub rd-mono' },
                                      `将由凭据中心在服务端安全注入：${selectedAuthAccount.username} @ ${selectedAuthAccount.endpoint}（浏览器不接触明文密码）`,
                                    )
                                  : null,
                              )
                            : null,
                          !selectedAuthAccount
                            ? h(
                                React.Fragment,
                                null,
                                h(
                                  'div',
                                  { className: 'rd-field' },
                                  h('label', { className: 'rd-label' }, '服务端地址（IP 或域名，默认 21114）'),
                                  h('input', {
                                    className: 'rd-input rd-mono',
                                    value: loginServer,
                                    onChange: (e) => setLoginServer(e.target.value),
                                    placeholder: 'http://192.168.1.10:21114',
                                  }),
                                ),
                                h(
                                  'div',
                                  { className: 'rd-field' },
                                  h('label', { className: 'rd-label' }, '用户名'),
                                  h('input', {
                                    className: 'rd-input',
                                    value: loginUser,
                                    onChange: (e) => setLoginUser(e.target.value),
                                    placeholder: '输入账号名',
                                  }),
                                ),
                                h(
                                  'div',
                                  { className: 'rd-field' },
                                  h('label', { className: 'rd-label' }, '密码（仅通过 stdin / HTTPS 安全传递，绝不明文落盘）'),
                                  h('input', {
                                    type: 'password',
                                    className: 'rd-input',
                                    value: loginPass,
                                    onChange: (e) => setLoginPass(e.target.value),
                                    placeholder: '输入账号密码',
                                  }),
                                ),
                              )
                            : null,
                          h(
                            'div',
                            { className: 'rd-actions' },
                            h(
                              'button',
                              { type: 'submit', className: 'rd-btn rd-btn-primary', disabled: busy },
                              selectedAuthAccount
                                ? '使用所选凭据登录并同步桌面端'
                                : (session.logged_in ? '切换并同步桌面端' : '在 DSH 内登录并同步桌面端'),
                            ),
                            !session.logged_in
                              ? h(
                                  'button',
                                  {
                                    type: 'button',
                                    className: 'rd-btn',
                                    disabled: busy || loading,
                                    onClick: refreshAll,
                                  },
                                  '检测桌面端已有登录态',
                                )
                              : null,
                          ),
                        )
                      : null,
                  ),

                  // In-plugin Client Install / Reinstall / Uninstall Card
                  h(
                    'div',
                    { className: 'rd-card rd-stack' },
                    h(
                      'div',
                      { className: 'rd-card-head' },
                      h(
                        'div',
                        null,
                        h('h3', { className: 'rd-card-title' }, '本机客户端卸载与重新安装'),
                        h(
                          'p',
                          { className: 'rd-sub rd-mono' },
                          runtime.installed
                            ? `已安装：${runtime.binaryPath || '-'} (${runtime.platform || '-'})`
                            : `未检测到本机客户端 (${runtime.platform || '-'})`,
                        ),
                      ),
                      runtime.installed
                        ? h('span', { className: 'rd-badge rd-badge-ok' }, '已安装')
                        : h('span', { className: 'rd-badge rd-badge-warn' }, '未安装'),
                    ),
                    h(
                      'div',
                      { className: 'rd-actions' },
                      h(
                        'button',
                        {
                          type: 'button',
                          className: 'rd-btn rd-btn-primary',
                          disabled: busy,
                          onClick: () => openPkgModal('reinstall'),
                        },
                        runtime.installed ? '重新安装 / 升级客户端' : '一键安装本机客户端',
                      ),
                      runtime.installed
                        ? h(
                            'button',
                            {
                              type: 'button',
                              className: 'rd-btn rd-btn-danger',
                              disabled: busy,
                              onClick: () => openPkgModal('uninstall'),
                            },
                            '卸载本机客户端',
                          )
                        : null,
                    ),
                    h(
                      'div',
                      { className: 'rd-subcard' },
                      h(SwitchRow, {
                        label: '独立系统托盘开机自启',
                        desc: '写入 OS 原生自启项（Linux autostart / Windows Startup），DSH 不启动也能常驻托盘',
                        checked: runtime.autostartTray,
                        disabled: busy || !runtime.installed,
                        onToggle: (val) => runRuntimeAction('set-autostart', { enabled: val }),
                      }),
                      h(
                        'div',
                        { className: 'rd-field', style: { marginTop: 10 } },
                        h('label', { className: 'rd-label' }, '自定义客户端可执行文件路径（可选，留空自动探测）'),
                        h('input', {
                          className: 'rd-input rd-mono',
                          value: binaryPath,
                          onChange: (e) => setBinaryPath(e.target.value),
                          placeholder: runtime.binaryPath || '/usr/bin/rustdesk 或 C:\\Program Files\\RustDesk\\rustdesk.exe',
                        }),
                      ),
                      h(
                        'div',
                        { className: 'rd-actions', style: { marginTop: 10 } },
                        h(
                          'button',
                          {
                            type: 'button',
                            className: 'rd-btn rd-btn-xs',
                            disabled: busy,
                            onClick: savePluginSettings,
                          },
                          '保存路径设置',
                        ),
                      ),
                    ),
                  ),
                ),

                // Client network / P2P / bypass-TUN options card
                h(
                  'div',
                  { className: 'rd-card rd-stack' },
                  h(
                    'div',
                    { className: 'rd-card-head' },
                    h(
                      'div',
                      null,
                      h('h3', { className: 'rd-card-title' }, '客户端网络、P2P 与绕过 TUN 配置'),
                      h('p', { className: 'rd-sub rd-mono' }, overview?.clientConfigDir || 'RustDesk_local.toml'),
                    ),
                    h('span', { className: 'rd-badge rd-badge-purple' }, '双端同步'),
                  ),
                  h(
                    'div',
                    null,
                    h(SwitchRow, {
                      label: '绕过虚拟网卡 / TUN 代理',
                      desc: '直连与打洞流量绑定物理网卡，避免代理/VPN 劫持导致打洞失败',
                      checked: clientOptions['enable-bypass-tun'],
                      disabled: busy,
                      onToggle: (v) => toggleClientOption('enable-bypass-tun', v),
                    }),
                    h(SwitchRow, {
                      label: '启用 UDP (KCP) 打洞',
                      desc: '跨公网优先 UDP 穿透直连，延迟最低',
                      checked: clientOptions['enable-udp-punch'],
                      disabled: busy,
                      onToggle: (v) => toggleClientOption('enable-udp-punch', v),
                    }),
                    h(SwitchRow, {
                      label: '启用 TCP 打洞',
                      desc: 'UDP 受限网络下回退 TCP 穿透',
                      checked: clientOptions['enable-tcp-punch'],
                      disabled: busy,
                      onToggle: (v) => toggleClientOption('enable-tcp-punch', v),
                    }),
                    h(SwitchRow, {
                      label: '启用 IPv6 直连打洞',
                      desc: '双端具备公网 IPv6 时直接点对点穿透',
                      checked: clientOptions['enable-ipv6-punch'],
                      disabled: busy,
                      onToggle: (v) => toggleClientOption('enable-ipv6-punch', v),
                    }),
                    h(SwitchRow, {
                      label: '启用 WebRTC P2P (ICE)',
                      desc: '复杂对称 NAT 环境下通过 ICE 候选对协商直连',
                      checked: clientOptions['enable-webrtc'],
                      disabled: busy,
                      onToggle: (v) => toggleClientOption('enable-webrtc', v),
                    }),
                    h(SwitchRow, {
                      label: '启用局域网内网直连发现',
                      desc: '同局域网设备自动识别并直连，不经公网中继',
                      checked: clientOptions['enable-lan-discovery'],
                      disabled: busy,
                      onToggle: (v) => toggleClientOption('enable-lan-discovery', v),
                    }),
                    h(SwitchRow, {
                      label: '允许 WebSocket 备用通道',
                      desc: '企业防火墙封锁常规端口时通过 WS 端口中继',
                      checked: clientOptions['allow-websocket'],
                      disabled: busy,
                      onToggle: (v) => toggleClientOption('allow-websocket', v),
                    }),
                    h(SwitchRow, {
                      label: '启用硬件编解码 (HWCodec)',
                      desc: '降低远控画面 CPU 占用',
                      checked: clientOptions['enable-hwcodec'],
                      disabled: busy,
                      onToggle: (v) => toggleClientOption('enable-hwcodec', v),
                    }),
                    h(SwitchRow, {
                      label: '禁用 UDP',
                      desc: '仅在网络严格限制 UDP 时开启',
                      checked: clientOptions['disable-udp'],
                      disabled: busy,
                      onToggle: (v) => toggleClientOption('disable-udp', v),
                    }),
                    h(
                      'div',
                      { className: 'rd-section-divider' },
                      h(
                        'div',
                        { className: 'rd-between', style: { marginBottom: 4 } },
                        h('strong', { style: { fontSize: 12.8 } }, 'EasyTier 隧道与直连监听'),
                        runtime.directServerListening !== null && runtime.directServerListening !== undefined
                          ? h(
                              'span',
                              { className: `rd-badge ${runtime.directServerListening ? 'rd-badge-ok' : 'rd-badge-subtle'}` },
                              runtime.directServerListening ? '21118 监听中' : '21118 未监听',
                            )
                          : null,
                      ),
                      h(SwitchRow, {
                        label: '开启本机直连监听（21118 端口 / direct-server）',
                        desc: '写入 RustDesk2.toml；开启后本机可接收 EasyTier 加密隧道与局域网 IP 直连（修改后需重启后台服务生效）',
                        checked: Boolean(clientOptions['direct-server']),
                        disabled: busy,
                        onToggle: (v) => toggleClientOption('direct-server', v),
                      }),
                      h(SwitchRow, {
                        label: '自动回退 EasyTier 隧道（全局开关）',
                        desc: '内网与真 P2P 均不通时，自动加密验签本机 EasyTier 21118 转发，不走 hbbr 中继',
                        checked: Boolean(easytier.enabled),
                        disabled: busy,
                        onToggle: (v) => saveEasyTierConfig(
                          { enabled: v },
                          v ? '已开启全局 EasyTier 自动回退' : '已暂停全局 EasyTier 自动回退',
                        ),
                      }),
                    ),
                  ),
                ),
              )
            : null,

          // TAB 3: DOWNLOADS (Android, Linux, Windows)
          tab === 'downloads'
            ? h(
                'div',
                { className: 'rd-stack' },
                h(
                  'div',
                  { className: 'rd-grid-3' },
                  (downloads.items || []).map((item) =>
                    h(
                      'div',
                      { key: item.id, className: 'rd-dl-card' },
                      h(
                        'div',
                        { className: 'rd-between' },
                        h('h3', { className: 'rd-card-title' }, item.name),
                        h('span', { className: 'rd-badge rd-badge-info' }, `v${item.version}`),
                      ),
                      h(
                        'div',
                        { className: 'rd-row' },
                        h('span', { className: 'rd-badge rd-badge-subtle rd-mono' }, item.arch),
                        item.localAvailable
                          ? h('span', { className: 'rd-badge rd-badge-ok' }, `本机已有包 ${formatSize(item.localSize)}`)
                          : h('span', { className: 'rd-badge rd-badge-warn' }, '云端 Release'),
                      ),
                      h('p', { className: 'rd-sub' }, item.installHint),
                      h('div', { className: 'rd-dl-url' }, item.downloadUrl),
                      h(
                        'div',
                        { className: 'rd-actions' },
                        ((runtime.platform === 'win32' && item.id === 'windows') ||
                          (runtime.platform !== 'win32' && item.id === 'linux'))
                          ? h(
                              'button',
                              {
                                type: 'button',
                                className: 'rd-btn rd-btn-primary rd-btn-xs',
                                disabled: busy,
                                onClick: () => openPkgModal('reinstall'),
                              },
                              runtime.installed ? '本机重新安装' : '一键安装到本机',
                            )
                          : null,
                        h(
                          'a',
                          {
                            href: item.downloadUrl,
                            target: '_blank',
                            rel: 'noreferrer',
                            className: `rd-btn ${((runtime.platform === 'win32' && item.id === 'windows') || (runtime.platform !== 'win32' && item.id === 'linux')) ? '' : 'rd-btn-primary '}rd-btn-xs`,
                          },
                          '下载安装包',
                        ),
                        item.localAvailable
                          ? h(
                              'a',
                              {
                                href: item.localUrl,
                                download: item.filename,
                                className: 'rd-btn rd-btn-xs',
                              },
                              '本机直下',
                            )
                          : null,
                        h(
                          'button',
                          {
                            type: 'button',
                            className: 'rd-btn rd-btn-xs',
                            onClick: () => copyText(item.downloadUrl, `${item.name} 下载链接`),
                          },
                          '复制链接',
                        ),
                      ),
                    ),
                  ),
                ),

                // Custom release repo / mirror override
                h(
                  'div',
                  { className: 'rd-card rd-stack' },
                  h(
                    'div',
                    { className: 'rd-between' },
                    h(
                      'div',
                      null,
                      h('h3', { className: 'rd-card-title' }, '下载源与镜像地址配置'),
                      h('p', { className: 'rd-sub' }, '默认指向 GitHub Releases 公开直链；也可单独覆写任意一端的内网/CDN 下载地址。'),
                    ),
                    downloads.releasesPage
                      ? h(
                          'a',
                          {
                            href: downloads.releasesPage,
                            target: '_blank',
                            rel: 'noreferrer',
                            className: 'rd-btn rd-btn-xs',
                          },
                          '查看 GitHub Releases',
                        )
                      : null,
                  ),
                  h(
                    'div',
                    { className: 'rd-grid-2' },
                    h(
                      'div',
                      { className: 'rd-field' },
                      h('label', { className: 'rd-label' }, 'GitHub 仓库 (owner/repo)'),
                      h('input', {
                        className: 'rd-input rd-mono',
                        value: releaseRepo,
                        onChange: (e) => setReleaseRepo(e.target.value),
                        placeholder: 'wug7077-boop/wgq-rustdesk',
                      }),
                    ),
                    h(
                      'div',
                      { className: 'rd-field' },
                      h('label', { className: 'rd-label' }, 'Android APK 自定义直链（留空走 Release）'),
                      h('input', {
                        className: 'rd-input rd-mono',
                        value: dlAndroid,
                        onChange: (e) => setDlAndroid(e.target.value),
                        placeholder: 'https://.../remoteops-1.5.6-android-arm64.apk',
                      }),
                    ),
                    h(
                      'div',
                      { className: 'rd-field' },
                      h('label', { className: 'rd-label' }, 'Linux .deb 自定义直链（留空走 Release）'),
                      h('input', {
                        className: 'rd-input rd-mono',
                        value: dlLinux,
                        onChange: (e) => setDlLinux(e.target.value),
                        placeholder: 'https://.../rustdesk-1.5.6-linux-amd64.deb',
                      }),
                    ),
                    h(
                      'div',
                      { className: 'rd-field' },
                      h('label', { className: 'rd-label' }, 'Windows x64 自定义直链（留空走 Release）'),
                      h('input', {
                        className: 'rd-input rd-mono',
                        value: dlWindows,
                        onChange: (e) => setDlWindows(e.target.value),
                        placeholder: 'https://.../rustdesk-1.5.6-windows-x64.zip',
                      }),
                    ),
                  ),
                  h(
                    'div',
                    { className: 'rd-actions' },
                    h(
                      'button',
                      {
                        type: 'button',
                        className: 'rd-btn rd-btn-primary',
                        disabled: busy,
                        onClick: savePluginSettings,
                      },
                      '保存下载源配置',
                    ),
                  ),
                ),
              )
            : null,

          // TAB 4: SSH REMOTE DEPLOY
          tab === 'deploy'
            ? h(
                'div',
                { className: 'rd-stack' },
                h(
                  'div',
                  { className: 'rd-card rd-stack' },
                  h('h3', { className: 'rd-card-title' }, '通过 SSH 远程检测 / 部署服务端 / 注册账号'),
                  h('p', { className: 'rd-sub' }, '已通过客户端部署过的服务端不会重复部署，且永不返回任何 Key。'),
                  authHub.available
                    ? h(
                        'div',
                        { className: 'rd-subcard rd-stack' },
                        h(
                          'div',
                          { className: 'rd-field' },
                          h('label', { className: 'rd-label' }, '从凭据中心选择 SSH 云服务器（支持多台切换，浏览器零明文）'),
                          authHub.unlocked
                            ? h(
                                'select',
                                {
                                  className: 'rd-select',
                                  value: sshProfileId,
                                  onChange: (e) => setSshProfileId(e.target.value),
                                },
                                h('option', { value: '' }, '手动输入 SSH 连接信息'),
                                (authHub.sshHosts || []).map((item) => h(
                                  'option',
                                  { key: item.id, value: item.id },
                                  `${item.name} (${item.user}@${item.host}:${item.port})${item.isDefault ? ' ★默认' : ''}${item.authMethods?.length ? ` · ${item.authMethods.join('/')}` : ''}`,
                                )),
                              )
                            : h(
                                'p',
                                { className: 'rd-sub' },
                                '已检测到凭据中心（当前未解锁）：在左侧「凭据中心」主密码登录后点右上角刷新即可直接选用 SSH 主机，或在下方手动填写。',
                              ),
                        ),
                        selectedAuthSsh
                          ? h(
                              'p',
                              { className: 'rd-sub rd-mono' },
                              `已选主机：${selectedAuthSsh.name} (${selectedAuthSsh.user}@${selectedAuthSsh.host}:${selectedAuthSsh.port}) · 密码/私钥将在服务端安全注入`,
                            )
                          : null,
                      )
                    : null,
                  !selectedAuthSsh
                    ? h(
                        'div',
                        { className: 'rd-grid-3' },
                        h(
                          'div',
                          { className: 'rd-field' },
                          h('label', { className: 'rd-label' }, '目标主机 IP / 域名'),
                          h('input', {
                            className: 'rd-input rd-mono',
                            value: sshHost,
                            onChange: (e) => setSshHost(e.target.value),
                            placeholder: '192.168.1.10',
                          }),
                        ),
                        h(
                          'div',
                          { className: 'rd-field' },
                          h('label', { className: 'rd-label' }, 'SSH 端口'),
                          h('input', {
                            className: 'rd-input rd-mono',
                            value: sshPort,
                            onChange: (e) => setSshPort(e.target.value),
                          }),
                        ),
                        h(
                          'div',
                          { className: 'rd-field' },
                          h('label', { className: 'rd-label' }, 'SSH 用户名'),
                          h('input', {
                            className: 'rd-input',
                            value: sshUser,
                            onChange: (e) => setSshUser(e.target.value),
                          }),
                        ),
                        h(
                          'div',
                          { className: 'rd-field' },
                          h('label', { className: 'rd-label' }, 'SSH 密码（可选）'),
                          h('input', {
                            type: 'password',
                            className: 'rd-input',
                            value: sshPass,
                            onChange: (e) => setSshPass(e.target.value),
                          }),
                        ),
                        h(
                          'div',
                          { className: 'rd-field' },
                          h('label', { className: 'rd-label' }, '私钥路径（可选）'),
                          h('input', {
                            className: 'rd-input rd-mono',
                            value: sshKey,
                            onChange: (e) => setSshKey(e.target.value),
                            placeholder: '~/.ssh/id_ed25519',
                          }),
                        ),
                      )
                    : null,
                  h(
                    'div',
                    { className: 'rd-actions' },
                    h(
                      'button',
                      {
                        type: 'button',
                        className: 'rd-btn',
                        disabled: busy || !effectiveSshReady,
                        onClick: () => handleSshAction('inspect'),
                      },
                      '检测服务端状态',
                    ),
                    h(
                      'button',
                      {
                        type: 'button',
                        className: 'rd-btn rd-btn-primary',
                        disabled: busy || !effectiveSshReady,
                        onClick: () => handleSshAction('deploy'),
                      },
                      '远程部署服务端',
                    ),
                  ),
                  h(
                    'div',
                    { className: 'rd-subcard rd-grid-3' },
                    h(
                      'div',
                      { className: 'rd-field' },
                      h('label', { className: 'rd-label' }, '注册账号名'),
                      h('input', {
                        className: 'rd-input',
                        value: sshRegAccount,
                        onChange: (e) => setSshRegAccount(e.target.value),
                      }),
                    ),
                    h(
                      'div',
                      { className: 'rd-field' },
                      h('label', { className: 'rd-label' }, '初始密码'),
                      h('input', {
                        type: 'password',
                        className: 'rd-input',
                        value: sshRegPass,
                        onChange: (e) => setSshRegPass(e.target.value),
                      }),
                    ),
                    h(
                      'div',
                      { className: 'rd-field' },
                      h('label', { className: 'rd-label' }, '角色'),
                      h(
                        'select',
                        {
                          className: 'rd-select',
                          value: sshRegRole,
                          onChange: (e) => setSshRegRole(e.target.value),
                        },
                        h('option', { value: 'admin' }, '管理员 (admin)'),
                        h('option', { value: 'user' }, '普通用户 (user)'),
                      ),
                    ),
                  ),
                  h(
                    'div',
                    { className: 'rd-actions' },
                    h(
                      'button',
                      {
                        type: 'button',
                        className: 'rd-btn',
                        disabled: busy || !effectiveSshReady || !sshRegAccount || !sshRegPass,
                        onClick: () => handleSshAction('register'),
                      },
                      '通过 SSH 注册账号',
                    ),
                  ),
                ),
                h(TerminalBox, {
                  title: 'ssh-deploy output (zero-key)',
                  text: sshOutput,
                  emptyText: '执行检测、部署或注册后，结果 JSON 将显示在这里',
                }),
              )
            : null,

          // TAB 5: ADMIN OPS
          tab === 'admin' && session.is_admin
            ? h(
                'div',
                { className: 'rd-stack' },
                h(
                  'div',
                  { className: 'rd-card rd-between' },
                  h(
                    'div',
                    null,
                    h('h3', { className: 'rd-card-title' }, '服务端运维控制'),
                    h(
                      'p',
                      { className: 'rd-sub rd-mono' },
                      `版本 ${adminData?.overview?.version || '-'} · 用户 ${adminData?.users?.length ?? '-'} · 全服设备 ${adminData?.devices?.length ?? '-'}`,
                    ),
                  ),
                  h(
                    'div',
                    { className: 'rd-actions' },
                    h(
                      'select',
                      {
                        className: 'rd-select',
                        style: { width: 110 },
                        value: logService,
                        onChange: (e) => setLogService(e.target.value),
                      },
                      h('option', { value: 'hbbs' }, 'hbbs'),
                      h('option', { value: 'hbbr' }, 'hbbr'),
                    ),
                    h(
                      'button',
                      { type: 'button', className: 'rd-btn rd-btn-xs', disabled: busy, onClick: loadAdmin },
                      '刷新运维',
                    ),
                    h(
                      'button',
                      {
                        type: 'button',
                        className: 'rd-btn rd-btn-xs rd-btn-danger',
                        disabled: busy,
                        onClick: async () => {
                          if (!window.confirm('确定重启远程服务端 hbbs + hbbr 吗？')) return;
                          setBusy(true);
                          try {
                            await apiFetch('/admin/restart', {
                              method: 'POST',
                              body: JSON.stringify({ target: 'all' }),
                            });
                            showNotice('ok', '重启指令已下发');
                          } catch (err) {
                            showNotice('err', err.message);
                          } finally {
                            setBusy(false);
                          }
                        },
                      },
                      '重启服务端',
                    ),
                  ),
                ),
                adminData?.devices?.length
                  ? h(
                      'div',
                      { className: 'rd-table-wrap' },
                      h(
                        'table',
                        { className: 'rd-table' },
                        h(
                          'thead',
                          null,
                          h(
                            'tr',
                            null,
                            h('th', null, '设备 ID'),
                            h('th', null, '主机名'),
                            h('th', null, '归属账号'),
                            h('th', null, '系统 / IP'),
                            h('th', null, '状态'),
                            h('th', null, '操作'),
                          ),
                        ),
                        h(
                          'tbody',
                          null,
                          adminData.devices.map((d) =>
                            h(
                              'tr',
                              { key: d.device_id },
                              h('td', { className: 'rd-mono' }, formatId(d.device_id)),
                              h('td', null, d.hostname || '-'),
                              h('td', null, d.username || '-'),
                              h('td', { className: 'rd-mono' }, `${d.os || '-'} · ${cleanIp(d.last_ip)}`),
                              h(
                                'td',
                                null,
                                h(
                                  'span',
                                  { className: `rd-badge ${d.online ? 'rd-badge-ok' : 'rd-badge-subtle'}` },
                                  d.online ? '在线' : '离线',
                                ),
                              ),
                              h(
                                'td',
                                null,
                                h(
                                  'button',
                                  {
                                    type: 'button',
                                    className: 'rd-btn rd-btn-xs rd-btn-danger',
                                    disabled: busy,
                                    onClick: async () => {
                                      if (!window.confirm(`确定踢下线设备 ${d.device_id} 吗？`)) return;
                                      setBusy(true);
                                      try {
                                        await apiFetch('/admin/kick', {
                                          method: 'POST',
                                          body: JSON.stringify({ deviceId: d.device_id }),
                                        });
                                        showNotice('ok', `已踢下线 ${d.device_id}`);
                                        await loadAdmin();
                                      } catch (err) {
                                        showNotice('err', err.message);
                                      } finally {
                                        setBusy(false);
                                      }
                                    },
                                  },
                                  '踢下线',
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  : null,
                h(TerminalBox, {
                  title: `${logService}.log · ${adminLogs.length} lines (redacted)`,
                  text: adminLogs.join('\n'),
                  emptyText: '暂无服务端日志输出',
                }),
              )
            : null,

          // BOTTOM SECTION: Plugin Introduction & Architecture (插件介绍放于配置下方)
          h(
            'details',
            { className: 'rd-intro-details' },
            h(
              'summary',
              { className: 'rd-intro-summary' },
              h('span', null, '关于「远程桌面」插件与架构说明'),
              h('span', { className: 'rd-badge rd-badge-subtle' }, 'v1.5.6 · 点击展开/收起'),
            ),
            h(
              'div',
              { className: 'rd-intro-body' },
              h(
                'div',
                { className: 'rd-intro-item' },
                h('strong', null, '桌面端 ↔ DSH 双向共享登录鉴权'),
                h('p', null, '共用本机 RustDesk 账号会话（RustDesk_local.toml 与后台服务 IPC）：在桌面端登录自动同步至 DSH，直接在 DSH 内登录或退出也实时同步桌面端，全程零服务端 Key 暴露。'),
              ),
              h(
                'div',
                { className: 'rd-intro-item' },
                h('strong', null, '零启动拖累 · 与 DSH 生命周期解耦'),
                h('p', null, '插件加载耗时 < 1ms，不额外起常驻子进程；Linux systemd / Windows 服务与系统托盘独立运行，DSH 启动、重载或退出均不影响后台远程桌面服务。'),
              ),
              h(
                'div',
                { className: 'rd-intro-item' },
                h('strong', null, '插件内卸载 / 重新安装客户端'),
                h('p', null, '支持在「配置与登录」或「客户端下载」直接一键卸载、升级或重新安装 Linux (.deb) / Windows 客户端，默认保留账号与配置目录。'),
              ),
              h(
                'div',
                { className: 'rd-intro-item' },
                h('strong', null, '全平台客户端与四级自动择优'),
                h('p', null, '提供 Android / Linux / Windows 三端下载，连接自动按「内网直连 → 真 P2P（UDP/IPv6/WebRTC）→ EasyTier 加密隧道 → hbbr 中继」择优，支持每设备 3 选 1 策略控制。'),
              ),
            ),
          ),
        ),

        // In-Plugin Client Reinstall / Uninstall Modal (Desktop Dialog -> Mobile Bottom Sheet)
        pkgModal
          ? h(
              'div',
              { className: 'rd-modal-mask', onClick: () => (!busy ? setPkgModal(null) : null) },
              h(
                'div',
                { className: 'rd-modal', onClick: (e) => e.stopPropagation() },
                h(
                  'div',
                  { className: 'rd-modal-head' },
                  h(
                    'div',
                    null,
                    h(
                      'h3',
                      { className: 'rd-card-title' },
                      pkgModal === 'uninstall'
                        ? '卸载本机 RustDesk 客户端'
                        : (runtime.installed ? '重新安装 / 升级本机客户端' : '一键安装本机客户端'),
                    ),
                    h(
                      'p',
                      { className: 'rd-sub rd-mono' },
                      `当前平台：${runtime.platform || '-'} / ${runtime.arch || '-'}`,
                    ),
                  ),
                  h(
                    'button',
                    {
                      type: 'button',
                      className: 'rd-btn rd-btn-xs',
                      disabled: busy,
                      onClick: () => setPkgModal(null),
                    },
                    '关闭',
                  ),
                ),
                h(
                  'form',
                  { className: 'rd-modal-body', onSubmit: handlePkgSubmit },
                  pkgModal === 'reinstall'
                    ? h(
                        'div',
                        { className: 'rd-field' },
                        h('label', { className: 'rd-label' }, '自定义安装包地址（留空自动使用本机缓存或 GitHub Release）'),
                        h('input', {
                          className: 'rd-input rd-mono',
                          value: pkgSourceUrl,
                          onChange: (e) => setPkgSourceUrl(e.target.value),
                          placeholder: runtime.platform === 'win32'
                            ? 'https://.../rustdesk-1.5.6-windows-x64.zip'
                            : 'https://.../rustdesk-1.5.6-linux-amd64.deb',
                        }),
                      )
                    : null,
                  h(
                    'label',
                    { className: 'rd-check-row' },
                    h('input', {
                      type: 'checkbox',
                      checked: pkgKeepConfig,
                      disabled: busy,
                      onChange: (e) => setPkgKeepConfig(e.target.checked),
                    }),
                    h(
                      'span',
                      null,
                      pkgModal === 'uninstall'
                        ? '保留账号与配置文件（推荐：后续重装自动恢复共享登录与设备 ID）'
                        : '保留当前账号登录态与配置文件（升级/修复安装推荐勾选）',
                    ),
                  ),
                  runtime.platform !== 'win32'
                    ? h(
                        'div',
                        { className: 'rd-field' },
                        h(
                          'label',
                          { className: 'rd-label' },
                          pkgNeedSudo
                            ? '本机 sudo 密码（必填：刚才免密/弹窗提权未通过）'
                            : '本机 sudo 密码（可选：留空优先尝试免密 sudo 或桌面授权弹窗）',
                        ),
                        h('input', {
                          type: 'password',
                          className: 'rd-input',
                          value: pkgSudoPass,
                          disabled: busy,
                          onChange: (e) => setPkgSudoPass(e.target.value),
                          placeholder: '仅通过 stdin 一次性传递，绝不保存或打印',
                        }),
                      )
                    : null,
                  h(TerminalBox, {
                    title: pkgModal === 'uninstall' ? 'client uninstall output' : 'client reinstall output',
                    text: pkgLogs,
                    emptyText: pkgModal === 'uninstall'
                      ? '点击下方「确认卸载」停止并移除本机 RustDesk 客户端'
                      : '点击下方「开始安装」下载/校验并安装本机客户端，同时启动独立后台服务与托盘',
                  }),
                  h(
                    'div',
                    { className: 'rd-modal-foot' },
                    h(
                      'button',
                      {
                        type: 'button',
                        className: 'rd-btn',
                        disabled: busy,
                        onClick: () => setPkgModal(null),
                      },
                      '取消',
                    ),
                    h(
                      'button',
                      {
                        type: 'submit',
                        className: `rd-btn ${pkgModal === 'uninstall' ? 'rd-btn-danger' : 'rd-btn-primary'}`,
                        disabled: busy,
                      },
                      busy
                        ? '执行中...'
                        : (pkgModal === 'uninstall' ? '确认卸载客户端' : '开始安装 / 重装'),
                    ),
                  ),
                ),
              ),
            )
          : null,

        // Headless Exec Modal (Desktop Dialog -> Mobile Bottom Sheet)
        execModal
          ? h(
              'div',
              { className: 'rd-modal-mask', onClick: () => setExecModal(null) },
              h(
                'div',
                { className: 'rd-modal', onClick: (e) => e.stopPropagation() },
                h(
                  'div',
                  { className: 'rd-modal-head' },
                  h(
                    'div',
                    null,
                    h('h3', { className: 'rd-card-title' }, `远程命令 · ${execModal.hostname || execModal.device_id}`),
                    h('p', { className: 'rd-sub rd-mono' }, `ID ${formatId(execModal.device_id)}`),
                  ),
                  h(
                    'button',
                    { type: 'button', className: 'rd-btn rd-btn-xs', onClick: () => setExecModal(null) },
                    '关闭',
                  ),
                ),
                h(
                  'div',
                  { className: 'rd-modal-body' },
                  h(
                    'div',
                    { className: 'rd-field' },
                    h('label', { className: 'rd-label' }, 'Shell 命令'),
                    h('input', {
                      className: 'rd-input rd-mono',
                      value: execCmd,
                      onChange: (e) => setExecCmd(e.target.value),
                      placeholder: 'uname -a && uptime',
                    }),
                  ),
                  h(TerminalBox, {
                    title: 'remote exec',
                    text: execOutput,
                    emptyText: '点击下方执行按钮运行无头远程命令',
                  }),
                  h(
                    'div',
                    { className: 'rd-modal-foot' },
                    h(
                      'button',
                      { type: 'button', className: 'rd-btn', onClick: () => setExecModal(null) },
                      '取消',
                    ),
                    h(
                      'button',
                      {
                        type: 'button',
                        className: 'rd-btn rd-btn-primary',
                        disabled: busy || !execCmd.trim(),
                        onClick: handleExec,
                      },
                      busy ? '执行中...' : '执行命令',
                    ),
                  ),
                ),
              ),
            )
          : null,
        etDirectModal
          ? h(
              'div',
              { className: 'rd-modal-mask', onClick: () => setEtDirectModal(null) },
              h(
                'div',
                { className: 'rd-modal', onClick: (e) => e.stopPropagation() },
                h(
                  'div',
                  { className: 'rd-modal-head' },
                  h(
                    'div',
                    null,
                    h(
                      'h3',
                      { className: 'rd-card-title' },
                      `连接策略 · ${etDirectModal.device?.hostname || etDirectModal.device?.device_id || ''}`,
                    ),
                    h(
                      'p',
                      { className: 'rd-sub rd-mono' },
                      `ID ${formatId(etDirectModal.device?.device_id)}${etDirectModal.detectedEndpoint ? ` · 已检测到 EasyTier 隧道 ${etDirectModal.detectedEndpoint}` : ''}`,
                    ),
                  ),
                  h(
                    'button',
                    { type: 'button', className: 'rd-btn rd-btn-xs', onClick: () => setEtDirectModal(null) },
                    '关闭',
                  ),
                ),
                h(
                  'div',
                  { className: 'rd-modal-body rd-stack' },
                  h(
                    'div',
                    { className: 'rd-strategy-list' },
                    h(
                      'label',
                      {
                        className: `rd-strategy-card${etDirectModal.strategy === 'auto' ? ' rd-strategy-card-active' : ''}`,
                      },
                      h('input', {
                        type: 'radio',
                        name: 'rd-et-strategy',
                        checked: etDirectModal.strategy === 'auto',
                        onChange: () => setEtDirectModal({ ...etDirectModal, strategy: 'auto' }),
                      }),
                      h(
                        'div',
                        null,
                        h('div', { className: 'rd-strategy-title' }, '自动四级择优（推荐）'),
                        h(
                          'div',
                          { className: 'rd-strategy-desc' },
                          etDirectModal.detectedEndpoint
                            ? `优先内网直连与真 P2P，打洞受阻时自动加密验签并回退 ${etDirectModal.detectedEndpoint}，最后兜底 hbbr 中继。`
                            : '优先内网直连与真 P2P，打洞受阻时自动加密回退本机 EasyTier 21118 转发，最后兜底 hbbr 中继。',
                        ),
                      ),
                    ),
                    h(
                      'label',
                      {
                        className: `rd-strategy-card${etDirectModal.strategy === 'override' ? ' rd-strategy-card-active' : ''}`,
                      },
                      h('input', {
                        type: 'radio',
                        name: 'rd-et-strategy',
                        checked: etDirectModal.strategy === 'override',
                        onChange: () => setEtDirectModal({ ...etDirectModal, strategy: 'override' }),
                      }),
                      h(
                        'div',
                        null,
                        h('div', { className: 'rd-strategy-title' }, '固定走指定直连地址'),
                        h('div', { className: 'rd-strategy-desc' }, '跳过 P2P 打洞，每次连接直接通过下方 IP:端口 建立桌面会话（适合已知 UDP 必封网络或专线测试）。'),
                      ),
                    ),
                    h(
                      'label',
                      {
                        className: `rd-strategy-card${etDirectModal.strategy === 'off' ? ' rd-strategy-card-active' : ''}`,
                      },
                      h('input', {
                        type: 'radio',
                        name: 'rd-et-strategy',
                        checked: etDirectModal.strategy === 'off',
                        onChange: () => setEtDirectModal({ ...etDirectModal, strategy: 'off' }),
                      }),
                      h(
                        'div',
                        null,
                        h('div', { className: 'rd-strategy-title' }, '禁用 EasyTier（仅原生链路）'),
                        h('div', { className: 'rd-strategy-desc' }, '该设备不探测也不回退 EasyTier 隧道，仅使用内网直连 → 真 P2P → hbbr 中继。'),
                      ),
                    ),
                  ),
                  etDirectModal.strategy === 'override'
                    ? h(
                        'div',
                        { className: 'rd-subcard rd-stack' },
                        rustdeskForwards.length > 0
                          ? h(
                              'div',
                              { className: 'rd-field' },
                              h('label', { className: 'rd-label' }, '从本机 etdeck 检测到的 RustDesk (21118) 隧道快速选择'),
                              h(
                                'div',
                                { className: 'rd-actions' },
                                rustdeskForwards.map((f, idx) => h(
                                  'button',
                                  {
                                    key: `et-fwd-${idx}-${f.bindAddr}`,
                                    type: 'button',
                                    className: `rd-btn rd-btn-xs${etDirectModal.endpoint === f.connectAddr ? ' rd-btn-primary' : ''}`,
                                    onClick: () => setEtDirectModal({ ...etDirectModal, endpoint: f.connectAddr }),
                                  },
                                  `${f.connectAddr} → ${f.dstAddr}${f.comment ? ` (${f.comment})` : ''}`,
                                )),
                              ),
                            )
                          : null,
                        h(
                          'div',
                          { className: 'rd-field' },
                          h('label', { className: 'rd-label' }, '固定直连地址（IP:端口）'),
                          h('input', {
                            className: 'rd-input rd-mono',
                            value: etDirectModal.endpoint,
                            onChange: (e) => setEtDirectModal({ ...etDirectModal, endpoint: e.target.value }),
                            placeholder: '127.0.0.1:22118',
                          }),
                        ),
                      )
                    : null,
                  h(
                    'div',
                    { className: 'rd-modal-foot' },
                    (etDirectModal.detectedEndpoint || (etDirectModal.strategy === 'override' && etDirectModal.endpoint.trim()))
                      ? h(
                          'button',
                          {
                            type: 'button',
                            className: 'rd-btn',
                            disabled: busy || !runtime.installed,
                            onClick: async () => {
                              const ep = (etDirectModal.strategy === 'override'
                                ? etDirectModal.endpoint
                                : (etDirectModal.detectedEndpoint || etDirectModal.endpoint)).trim();
                              setEtDirectModal(null);
                              if (ep) await handleConnect(etDirectModal.device || '', 'desktop', ep);
                            },
                          },
                          '本次直接走 EasyTier',
                        )
                      : null,
                    h(
                      'button',
                      {
                        type: 'button',
                        className: 'rd-btn',
                        disabled: busy,
                        onClick: () => setEtDirectModal(null),
                      },
                      '取消',
                    ),
                    h(
                      'button',
                      {
                        type: 'button',
                        className: 'rd-btn rd-btn-primary',
                        disabled: busy || (etDirectModal.strategy === 'override' && !etDirectModal.endpoint.trim()),
                        onClick: submitEasyTierDirectModal,
                      },
                      busy ? '保存中...' : '保存策略',
                    ),
                  ),
                ),
              ),
            )
          : null,
      );
    }

    function apply(ctx) {
      try {
        ctx.slots.inject('main', () =>
          ctx.slots.register({ name: 'main', key: PANEL_KEY }, RustDeskWorkbenchPanel),
        );
      } catch (err) {
        console.warn('[wgq-rustdesk] main panel not registered:', err);
      }
      try {
        ctx.slots.inject('sidebar.panellist', () =>
          ctx.slots.register(
            { name: 'sidebar.panellist', id: PANEL_KEY, order: 22, label: () => PANEL_LABEL },
            RustDeskIcon,
          ),
        );
      } catch (err) {
        console.warn('[wgq-rustdesk] sidebar entry not registered:', err);
      }
      try {
        ctx.slots.inject('plugins.bundle.config', () =>
          ctx.slots.register(
            { name: 'plugins.bundle.config', key: '@wgq/dsh-rustdesk' },
            RustDeskWorkbenchPanel,
          ),
        );
      } catch (err) {
        console.warn('[wgq-rustdesk] plugin manager slot not registered:', err);
      }
    }

    return { inject: ['slots'], apply, RustDeskWorkbenchPanel };
  },
});
