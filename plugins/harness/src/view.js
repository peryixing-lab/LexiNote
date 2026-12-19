'use strict';

const { runTurn, stopTurn, imagesFitRequest } = require('./agent');
const { SKILLS, resolveSkills } = require('./skills');
const { createSession, ensureSystem, buildSystemPrompt, saveSession, listConversations,
  selectConversation, deleteConversation, historyNotice } = require('./session');
const { clip, text, errorText } = require('./util');
const { renderMarkdown } = require('./markdown');
const { serviceName } = require('./providers');
const { apiKeyFailure, isLoopbackHttpUrl } = require('./profile-store');
const { resolveContextScope, normalizeContextState, SCOPE_ACTIVE, SCOPE_SELECTION, SCOPE_NOTES } = require('./context');
const { resolveCitationHref } = require('./citations');
const { loadChanges, getProposal, confirmProposal, rejectProposal, undoProposal } = require('./changes');
const {
  CONTEXT_DIFF_STYLE,
  renderScopeBar,
  renderMessageContextTag,
  renderCitationsBar,
  renderProposalCard,
  renderNotePickerModal
} = require('./ui-context-diff');

/**
 * The Harness chat view.
 *
 * Rendered inside the plugin runtime WebView via `ctx.views.register`. All text is
 * written with `textContent`; Markdown is parsed into safe DOM nodes. The controller
 * survives view remounts because the session lives in the
 * plugin instance, not in the DOM.
 */

const STYLE = `
#plugin-surface:has(> .harness-root) { padding:0; overflow:hidden; }
.harness-root {
  --h-bg:var(--background-primary,#f7f5f8);
  --h-surface:var(--background-secondary,#eeeaf1);
  --h-card:#ffffff;
  --h-card:color-mix(in srgb,var(--background-primary,#f7f5f8) 62%,#ffffff);
  --h-card-subtle:#f1eef5;
  --h-card-subtle:color-mix(in srgb,var(--background-secondary,#eeeaf1) 70%,var(--background-primary,#f7f5f8));
  --h-border:var(--background-modifier-border,#e1dce6);
  --h-border-subtle:#e9e4ee;
  --h-border-subtle:color-mix(in srgb,var(--background-modifier-border,#e1dce6) 62%,transparent);
  --h-text:var(--text-normal,#2c2834);
  --h-muted:var(--text-muted,#6f6878);
  --h-faint:var(--text-faint,#948c9e);
  --h-accent:var(--interactive-accent,#7b6cd9);
  --h-accent-hover:var(--interactive-accent-hover,#6a5cc7);
  --h-accent-text:var(--text-accent,#6a5cc7);
  --h-accent-soft:rgba(123,108,217,.10);
  --h-accent-soft:color-mix(in srgb,var(--interactive-accent,#7b6cd9) 11%,transparent);
  --h-accent-soft-strong:rgba(123,108,217,.17);
  --h-accent-soft-strong:color-mix(in srgb,var(--interactive-accent,#7b6cd9) 17%,transparent);
  --h-accent-border:rgba(123,108,217,.30);
  --h-accent-border:color-mix(in srgb,var(--interactive-accent,#7b6cd9) 32%,var(--background-modifier-border,#e1dce6));
  --h-on-accent:#ffffff;
  --h-hover:rgba(30,24,42,.05);
  --h-hover:color-mix(in srgb,var(--text-normal,#2c2834) 6%,transparent);
  --h-active:rgba(30,24,42,.09);
  --h-active:color-mix(in srgb,var(--text-normal,#2c2834) 10%,transparent);
  --h-success:#1e7a50;
  --h-success-bg:rgba(46,160,108,.12);
  --h-warn:#9a6212;
  --h-warn-bg:rgba(212,146,44,.14);
  --h-danger:var(--text-error,#b8334f);
  --h-danger-bg:rgba(208,68,96,.10);
  --h-danger-solid:#c9445e;
  --h-info:#325ca8;
  --h-info-bg:rgba(76,124,208,.12);
  --h-shadow-sm:0 1px 2px rgba(20,16,32,.05),0 1px 3px rgba(20,16,32,.04);
  --h-shadow-md:0 6px 18px rgba(20,16,32,.10);
  --h-shadow-lg:0 18px 42px rgba(18,14,30,.20);
  --h-scrim:rgba(18,14,28,.34);
  --h-radius-xs:6px;
  --h-radius-sm:8px;
  --h-radius-md:10px;
  --h-radius-lg:14px;
  --h-font-ui:-apple-system,BlinkMacSystemFont,"SF Pro Text","HarmonyOS Sans SC","PingFang SC",sans-serif;
  --h-font-mono:ui-monospace,SFMono-Regular,"SF Mono",Menlo,Monaco,Consolas,monospace;
  position:relative; display:flex; flex-direction:column; height:100%; width:100%; min-height:0; min-width:0;
  overflow:hidden; color:var(--h-text); background:var(--h-bg);
  font:13px/1.55 var(--h-font-ui); -webkit-font-smoothing:antialiased;
}
@media (prefers-color-scheme: dark) {
  .harness-root:not(.harness-light) {
    --h-card:#2b2733;
    --h-card:color-mix(in srgb,var(--background-secondary,#302b38) 88%,var(--background-primary,#25212b));
    --h-card-subtle:#282430;
    --h-card-subtle:color-mix(in srgb,var(--background-secondary,#302b38) 52%,var(--background-primary,#25212b));
    --h-border-subtle:#3a3444;
    --h-border-subtle:color-mix(in srgb,var(--background-modifier-border,#453e4f) 68%,transparent);
    --h-accent-soft:rgba(162,148,238,.16);
    --h-accent-soft:color-mix(in srgb,var(--interactive-accent,#8c7eab) 18%,transparent);
    --h-accent-soft-strong:rgba(162,148,238,.25);
    --h-accent-soft-strong:color-mix(in srgb,var(--interactive-accent,#8c7eab) 26%,transparent);
    --h-accent-border:rgba(170,156,240,.38);
    --h-accent-border:color-mix(in srgb,var(--interactive-accent,#8c7eab) 42%,var(--background-modifier-border,#453e4f));
    --h-hover:rgba(255,255,255,.07);
    --h-active:rgba(255,255,255,.12);
    --h-success:#72d5a4;
    --h-success-bg:rgba(78,196,138,.16);
    --h-warn:#f2bf6d;
    --h-warn-bg:rgba(235,176,78,.16);
    --h-danger:#ff94a7;
    --h-danger-bg:rgba(235,96,122,.16);
    --h-danger-solid:#c84760;
    --h-info:#8db4ff;
    --h-info-bg:rgba(108,154,240,.17);
    --h-shadow-sm:0 1px 3px rgba(0,0,0,.28);
    --h-shadow-md:0 8px 22px rgba(0,0,0,.38);
    --h-shadow-lg:0 20px 48px rgba(0,0,0,.52);
    --h-scrim:rgba(8,6,14,.58);
  }
}
.harness-root.harness-dark {
  --h-card:#2b2733;
  --h-card:color-mix(in srgb,var(--background-secondary,#302b38) 88%,var(--background-primary,#25212b));
  --h-card-subtle:#282430;
  --h-card-subtle:color-mix(in srgb,var(--background-secondary,#302b38) 52%,var(--background-primary,#25212b));
  --h-border-subtle:#3a3444;
  --h-border-subtle:color-mix(in srgb,var(--background-modifier-border,#453e4f) 68%,transparent);
  --h-accent-soft:rgba(162,148,238,.16);
  --h-accent-soft:color-mix(in srgb,var(--interactive-accent,#8c7eab) 18%,transparent);
  --h-accent-soft-strong:rgba(162,148,238,.25);
  --h-accent-soft-strong:color-mix(in srgb,var(--interactive-accent,#8c7eab) 26%,transparent);
  --h-accent-border:rgba(170,156,240,.38);
  --h-accent-border:color-mix(in srgb,var(--interactive-accent,#8c7eab) 42%,var(--background-modifier-border,#453e4f));
  --h-hover:rgba(255,255,255,.07);
  --h-active:rgba(255,255,255,.12);
  --h-success:#72d5a4;
  --h-success-bg:rgba(78,196,138,.16);
  --h-warn:#f2bf6d;
  --h-warn-bg:rgba(235,176,78,.16);
  --h-danger:#ff94a7;
  --h-danger-bg:rgba(235,96,122,.16);
  --h-danger-solid:#c84760;
  --h-info:#8db4ff;
  --h-info-bg:rgba(108,154,240,.17);
  --h-shadow-sm:0 1px 3px rgba(0,0,0,.28);
  --h-shadow-md:0 8px 22px rgba(0,0,0,.38);
  --h-shadow-lg:0 20px 48px rgba(0,0,0,.52);
  --h-scrim:rgba(8,6,14,.58);
}
.harness-root * { box-sizing:border-box; }
.harness-messages::-webkit-scrollbar,
.harness-code-block pre::-webkit-scrollbar,
.harness-reasoning-body::-webkit-scrollbar,
.harness-tool-body::-webkit-scrollbar,
.harness-diff-body::-webkit-scrollbar,
.harness-models-list::-webkit-scrollbar,
.harness-services-list::-webkit-scrollbar,
.harness-history-list::-webkit-scrollbar,
.harness-picker-list::-webkit-scrollbar,
.harness-slash-menu::-webkit-scrollbar,
.harness-settings::-webkit-scrollbar { width:5px; height:5px; }
.harness-messages::-webkit-scrollbar-track,
.harness-code-block pre::-webkit-scrollbar-track,
.harness-reasoning-body::-webkit-scrollbar-track,
.harness-tool-body::-webkit-scrollbar-track,
.harness-diff-body::-webkit-scrollbar-track,
.harness-models-list::-webkit-scrollbar-track,
.harness-services-list::-webkit-scrollbar-track,
.harness-history-list::-webkit-scrollbar-track,
.harness-picker-list::-webkit-scrollbar-track,
.harness-slash-menu::-webkit-scrollbar-track,
.harness-settings::-webkit-scrollbar-track { background:transparent; }
.harness-messages::-webkit-scrollbar-thumb,
.harness-code-block pre::-webkit-scrollbar-thumb,
.harness-reasoning-body::-webkit-scrollbar-thumb,
.harness-tool-body::-webkit-scrollbar-thumb,
.harness-diff-body::-webkit-scrollbar-thumb,
.harness-models-list::-webkit-scrollbar-thumb,
.harness-services-list::-webkit-scrollbar-thumb,
.harness-history-list::-webkit-scrollbar-thumb,
.harness-picker-list::-webkit-scrollbar-thumb,
.harness-slash-menu::-webkit-scrollbar-thumb,
.harness-settings::-webkit-scrollbar-thumb { background:var(--h-border); border-radius:999px; }

.harness-header { display:flex; align-items:center; justify-content:space-between; gap:8px;
  padding:9px 12px; background:var(--h-card-subtle);
  border-bottom:1px solid var(--h-border-subtle); flex:0 0 auto; min-width:0; }
.harness-header-brand { display:flex; align-items:center; gap:8px; min-width:0; flex:1 1 auto; }
.harness-header-copy { display:flex; flex-direction:column; min-width:0; gap:1px; }
.harness-title { font-weight:650; font-size:12.5px; line-height:1.2; color:var(--h-text); letter-spacing:-.01em; }
.harness-dot { width:7px; height:7px; border-radius:50%; background:var(--h-faint); flex:0 0 auto;
  transition:background .2s ease,box-shadow .2s ease; }
.harness-dot.on { background:#34b378; box-shadow:0 0 0 3px rgba(52,179,120,.20); }
.harness-sub { color:var(--h-muted); font-size:10.5px; line-height:1.25; min-width:0; overflow:hidden;
  text-overflow:ellipsis; white-space:nowrap; }
.harness-actions { display:flex; align-items:center; gap:3px; flex:0 0 auto; }
.harness-btn { border:1px solid var(--h-border); border-radius:var(--h-radius-sm);
  background:var(--h-card); color:var(--h-text); padding:4px 9px; font-size:11.5px; line-height:1.3;
  cursor:pointer; white-space:nowrap; transition:background .15s ease,border-color .15s ease,color .15s ease,opacity .15s ease; }
.harness-btn:hover:not(:disabled) { background:var(--h-hover); border-color:var(--h-accent-border); }
.harness-btn:active:not(:disabled) { background:var(--h-active); }
.harness-btn.primary { background:var(--h-accent); border-color:var(--h-accent); color:var(--h-on-accent); font-weight:500; }
.harness-btn.primary:hover:not(:disabled) { background:var(--h-accent-hover); border-color:var(--h-accent-hover); }
.harness-btn.active { background:var(--h-accent-soft); border-color:var(--h-accent-border); color:var(--h-accent-text); }
.harness-btn:disabled { opacity:.45; cursor:default; }
.harness-actions .harness-btn { height:26px; padding:0 8px; border-color:transparent; background:transparent;
  color:var(--h-muted); font-size:11px; border-radius:var(--h-radius-xs); }
.harness-actions .harness-btn:hover:not(:disabled) { background:var(--h-hover); color:var(--h-text); border-color:transparent; }

.harness-messages { flex:1 1 auto; min-height:0; overflow-y:auto; padding:12px 12px 10px;
  display:flex; flex-direction:column; gap:12px; scroll-behavior:auto; }
.harness-empty { display:flex; flex-direction:column; gap:10px; padding:12px 2px 6px; margin:auto 0; }
.harness-empty-hero { display:flex; flex-direction:column; align-items:flex-start; gap:6px; padding:2px 2px 4px; }
.harness-empty-mark { width:34px; height:34px; border-radius:11px; display:flex; align-items:center; justify-content:center;
  background:var(--h-accent-soft-strong); border:1px solid var(--h-accent-border);
  color:var(--h-accent-text); font-size:16px; line-height:1; box-shadow:var(--h-shadow-sm); }
.harness-empty-title { font-size:14.5px; font-weight:650; color:var(--h-text); letter-spacing:-.01em; margin-top:2px; }
.harness-empty-desc { color:var(--h-muted); font-size:12px; line-height:1.65; }
.harness-chips { display:flex; flex-direction:column; gap:6px; margin-top:2px; }
.harness-chip { display:flex; align-items:center; justify-content:space-between; gap:10px; width:100%;
  border:1px solid var(--h-border); border-radius:var(--h-radius-md); padding:9px 11px;
  font-size:12px; line-height:1.4; text-align:left; cursor:pointer;
  color:var(--h-text); background:var(--h-card); box-shadow:var(--h-shadow-sm);
  transition:background .15s ease,border-color .15s ease,transform .12s ease; }
.harness-chip::after { content:"→"; flex:0 0 auto; color:var(--h-faint); font-size:12px;
  transition:transform .15s ease,color .15s ease; }
.harness-chip:hover { background:var(--h-accent-soft); border-color:var(--h-accent-border); }
.harness-chip:hover::after { color:var(--h-accent-text); transform:translateX(2px); }

.harness-msg { margin:0; display:flex; flex-direction:column; gap:6px; min-width:0; }
.harness-msg-user { align-items:flex-end; }
.harness-msg-user-wrap { display:flex; flex-direction:column; align-items:flex-end; gap:4px; max-width:90%; min-width:0; }
.harness-bubble { padding:9px 12px; border-radius:14px 14px 4px 14px; background:var(--h-accent);
  color:var(--h-on-accent); white-space:pre-wrap; word-break:break-word; line-height:1.58;
  box-shadow:var(--h-shadow-sm); max-width:100%; }
.harness-msg-assistant .harness-bubble { background:transparent; color:var(--h-text); padding:0 1px;
  border-radius:0; box-shadow:none; max-width:100%; white-space:normal; }
.harness-msg-foot { display:flex; align-items:center; justify-content:space-between; gap:8px; margin-top:4px; min-height:20px; }
.harness-usage { font-size:10.5px; color:var(--h-faint); font-variant-numeric:tabular-nums; letter-spacing:.01em; }
.harness-msg-copy { border:0; background:transparent; color:var(--h-faint); font-size:10.5px;
  padding:2px 6px; border-radius:var(--h-radius-xs); cursor:pointer; margin-left:auto;
  transition:background .14s ease,color .14s ease; }
.harness-msg-copy:hover { background:var(--h-hover); color:var(--h-text); }
.harness-msg-copy.copied { color:var(--h-success); }

.harness-markdown { white-space:normal; overflow-wrap:anywhere; min-width:0; line-height:1.68; font-size:13px; color:var(--h-text); }
.harness-markdown p { margin:0 0 .72em; }
.harness-markdown > :last-child { margin-bottom:0; }
.harness-markdown h1 { font-size:1.22em; font-weight:700; line-height:1.38; margin:1.05em 0 .45em;
  padding-bottom:.25em; border-bottom:1px solid var(--h-border-subtle); }
.harness-markdown h2 { font-size:1.12em; font-weight:650; line-height:1.4; margin:1em 0 .42em; }
.harness-markdown h3 { font-size:1.04em; font-weight:650; line-height:1.45; margin:.92em 0 .38em; }
.harness-markdown h4,.harness-markdown h5,.harness-markdown h6 { font-size:1em; font-weight:600; line-height:1.45; margin:.82em 0 .32em; color:var(--h-muted); }
.harness-markdown > :first-child { margin-top:0; }
.harness-markdown ul,.harness-markdown ol { padding-left:1.5em; margin:.38em 0 .78em; }
.harness-markdown li { margin:.22em 0; }
.harness-markdown li > p { margin:0 0 .28em; }
.harness-markdown li.harness-task-item { list-style:none; margin-left:-1.25em; display:flex; align-items:flex-start; gap:6px; }
.harness-markdown li.harness-task-item input { margin:.32em 0 0; flex:0 0 auto; accent-color:var(--h-accent); }
.harness-markdown li.harness-task-done { color:var(--h-muted); text-decoration:line-through; }
.harness-markdown code { font:.88em/1.45 var(--h-font-mono);
  background:var(--h-surface); border:1px solid var(--h-border-subtle);
  border-radius:5px; padding:.08em .36em; white-space:pre-wrap; word-break:break-word; }
.harness-code-block { margin:.68em 0; border:1px solid var(--h-border); border-radius:var(--h-radius-md);
  background:var(--h-card); overflow:hidden; box-shadow:var(--h-shadow-sm); }
.harness-code-head { display:flex; align-items:center; justify-content:space-between; gap:8px;
  padding:5px 10px; background:var(--h-card-subtle); border-bottom:1px solid var(--h-border-subtle); }
.harness-code-lang { font:600 10.5px/1.2 var(--h-font-mono); color:var(--h-muted); text-transform:lowercase; }
.harness-code-copy { border:1px solid var(--h-border); border-radius:5px; background:var(--h-card);
  color:var(--h-muted); font-size:10.5px; line-height:1.25; padding:2px 7px; cursor:pointer;
  transition:background .14s ease,color .14s ease,border-color .14s ease; }
.harness-code-copy:hover { background:var(--h-hover); color:var(--h-text); border-color:var(--h-accent-border); }
.harness-code-copy.copied { color:var(--h-success); border-color:var(--h-success); }
.harness-markdown pre { max-width:100%; overflow:auto; margin:0; padding:10px 12px;
  background:var(--h-card); font-size:12px; line-height:1.52; }
.harness-markdown pre code { white-space:pre; word-break:normal; padding:0; border:0; background:transparent; font-size:1em; }
.harness-markdown blockquote { margin:.68em 0; padding:6px 11px; border-left:3px solid var(--h-accent);
  border-radius:0 var(--h-radius-sm) var(--h-radius-sm) 0; background:var(--h-accent-soft); color:var(--h-muted); }
.harness-markdown blockquote > :last-child { margin-bottom:0; }
.harness-markdown a { color:var(--h-accent-text); text-decoration:underline; text-underline-offset:2px; cursor:pointer; }
.harness-markdown a.harness-wikilink { display:inline; text-decoration:none; padding:1px 5px; border-radius:5px;
  background:var(--h-accent-soft); border:1px solid var(--h-accent-border); font-size:.93em; }
.harness-markdown a.harness-wikilink:hover { background:var(--h-accent-soft-strong); }
.harness-markdown .harness-inline-img { display:inline-block; padding:1px 6px; border-radius:5px;
  background:var(--h-surface); color:var(--h-muted); font-size:.9em; }
.harness-markdown hr { border:0; border-top:1px solid var(--h-border); margin:1em 0; }
.harness-markdown table { display:block; max-width:100%; overflow:auto; border-collapse:collapse; margin:.72em 0;
  border:1px solid var(--h-border); border-radius:var(--h-radius-sm); font-size:12px; }
.harness-markdown th,.harness-markdown td { border:1px solid var(--h-border-subtle); padding:6px 9px; text-align:left; }
.harness-markdown th { background:var(--h-card-subtle); font-weight:600; }
.harness-markdown tbody tr:nth-child(even) { background:var(--h-card-subtle); }

.harness-reasoning { margin:0 0 8px; border:1px solid var(--h-border-subtle);
  border-left:2px solid var(--h-accent-border); border-radius:0 var(--h-radius-sm) var(--h-radius-sm) 0;
  background:var(--h-card-subtle); color:var(--h-muted); font-size:11.5px; overflow:hidden; }
.harness-reasoning summary { display:flex; align-items:center; gap:5px; cursor:pointer;
  padding:6px 9px; font-weight:500; user-select:none; list-style:none; }
.harness-reasoning summary::-webkit-details-marker { display:none; }
.harness-reasoning summary::before { content:"▸"; font-size:10px; color:var(--h-faint);
  transition:transform .16s ease; }
.harness-reasoning[open] summary::before { transform:rotate(90deg); }
.harness-reasoning[open] summary { border-bottom:1px solid var(--h-border-subtle); color:var(--h-text); }
.harness-reasoning-body { padding:7px 9px; max-height:180px; overflow:auto;
  white-space:pre-wrap; word-break:break-word; line-height:1.55; }

.harness-streaming-cursor { display:inline-block; width:6px; height:13px; margin-left:3px; vertical-align:-2px;
  border-radius:2px; background:var(--h-accent); animation:harness-pulse .95s ease-in-out infinite; }
.harness-tool { border:1px solid var(--h-border); border-radius:var(--h-radius-md);
  padding:7px 9px; margin:0; background:var(--h-card); box-shadow:var(--h-shadow-sm); }
.harness-tool.running { border-color:var(--h-accent-border); background:var(--h-accent-soft); }
.harness-tool-head { display:flex; gap:7px; align-items:center; min-width:0; }
.harness-tool-dot { width:6px; height:6px; border-radius:50%; background:var(--h-success); flex:0 0 auto; }
.harness-tool.running .harness-tool-dot { background:var(--h-accent); animation:harness-pulse 1s ease-in-out infinite; }
.harness-tool.error .harness-tool-dot { background:var(--h-danger); }
.harness-tool-name { font:600 10.5px/1.3 var(--h-font-mono); color:var(--h-accent-text);
  background:var(--h-accent-soft); border-radius:5px; padding:1px 6px; flex:0 0 auto; max-width:52%;
  overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
.harness-tool-sub { font-size:11px; color:var(--h-muted); overflow:hidden;
  text-overflow:ellipsis; white-space:nowrap; flex:1 1 auto; min-width:0; }
.harness-tool-open { border:1px solid var(--h-border); border-radius:5px; background:var(--h-card-subtle);
  color:var(--h-muted); font-size:10.5px; padding:2px 7px; cursor:pointer; flex:0 0 auto;
  transition:background .14s ease,color .14s ease; }
.harness-tool-open:hover { background:var(--h-hover); color:var(--h-text); }
.harness-tool-body { margin:7px 0 0; padding:8px 9px; border-radius:var(--h-radius-sm);
  border:1px solid var(--h-border-subtle); background:var(--h-card-subtle); color:var(--h-text);
  font:11px/1.5 var(--h-font-mono); white-space:pre-wrap; word-break:break-word;
  max-height:240px; overflow:auto; }
.harness-tool.error { border-color:var(--h-danger); background:var(--h-danger-bg); }
.harness-tool.error .harness-tool-name { color:var(--h-danger); background:var(--h-danger-bg); }

.harness-status { display:flex; align-items:center; gap:7px; color:var(--h-muted);
  font-size:11.5px; padding:2px 2px 4px; }
.harness-spinner { width:8px; height:8px; border-radius:50%; background:var(--h-accent); flex:0 0 auto;
  animation:harness-pulse 1s ease-in-out infinite; }
@keyframes harness-pulse { 0%,100%{opacity:.28;transform:scale(.82)} 50%{opacity:1;transform:scale(1)} }
@keyframes harness-fade-in { from{opacity:0;transform:translateY(4px) scale(.985)} to{opacity:1;transform:translateY(0) scale(1)} }
@keyframes harness-pop-up { from{opacity:0;transform:translateY(4px) scale(.97)} to{opacity:1;transform:translateY(0) scale(1)} }
.harness-error { border:1px solid var(--h-danger); background:var(--h-danger-bg); color:var(--h-danger);
  border-radius:var(--h-radius-md); padding:8px 10px; font-size:11.5px; line-height:1.5; margin:0; white-space:pre-wrap; }
.harness-todos { border:1px solid var(--h-border); border-left:3px solid var(--h-accent);
  border-radius:var(--h-radius-md); padding:8px 10px; margin:0; background:var(--h-card);
  color:var(--h-muted); font-size:11.5px; box-shadow:var(--h-shadow-sm); display:flex; flex-direction:column; gap:3px; }
.harness-todos-head { display:flex; align-items:center; justify-content:space-between; gap:8px; margin-bottom:2px; }
.harness-todos-head b { color:var(--h-text); font-weight:650; font-size:11.5px; }
.harness-todos-count { font-size:10.5px; font-variant-numeric:tabular-nums; color:var(--h-accent-text);
  background:var(--h-accent-soft); padding:1px 6px; border-radius:999px; }
.harness-todo-item { line-height:1.45; }
.harness-todo-item.done { color:var(--h-faint); text-decoration:line-through; }
.harness-todo-item.active { color:var(--h-text); font-weight:500; }

.harness-composer { flex:0 0 auto; border-top:1px solid var(--h-border-subtle);
  padding:8px 10px 10px; background:var(--h-card-subtle);
  display:flex; flex-direction:column; gap:6px; min-width:0; }
.harness-toolbar { display:flex; align-items:center; flex-wrap:wrap; gap:5px; min-width:0; }
.harness-model-trigger { display:flex; align-items:center; justify-content:space-between; gap:6px;
  flex:1 1 135px; min-width:0; height:28px; min-height:28px; padding:0 8px; text-align:left;
  border-radius:var(--h-radius-sm); border:1px solid var(--h-border); background:var(--h-card);
  color:var(--h-text); cursor:pointer; }
.harness-model-trigger:hover:not(:disabled) { background:var(--h-hover); border-color:var(--h-accent-border); }
.harness-model-trigger:disabled { opacity:.55; cursor:default; }
.harness-model-trigger-copy { display:flex; align-items:center; gap:5px; min-width:0; flex:1 1 auto; }
.harness-provider-name { color:var(--h-accent-text); background:var(--h-accent-soft);
  padding:1px 5px; border-radius:4px; font-size:10px; line-height:1.35; font-weight:600;
  flex:0 0 auto; max-width:92px; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
.harness-current-model { color:var(--h-text); font-size:11.5px; line-height:1.3; font-weight:500;
  min-width:0; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
.harness-switch-label { flex:0 0 auto; color:var(--h-faint); font-size:10px; }
.harness-effort-wrap { position:relative; flex:0 0 auto; }
.harness-effort-select { position:absolute; width:1px; height:1px; padding:0; margin:-1px;
  overflow:hidden; clip:rect(0 0 0 0); white-space:nowrap; border:0; opacity:0; pointer-events:none; }
.harness-effort-trigger { display:inline-flex; align-items:center; gap:5px; height:28px; min-height:28px;
  padding:0 9px; border:1px solid var(--h-border); border-radius:var(--h-radius-sm);
  background:var(--h-card); color:var(--h-text); font:11px/1 var(--h-font-ui);
  cursor:pointer; white-space:nowrap;
  transition:background .15s ease,border-color .15s ease,color .15s ease,box-shadow .15s ease; }
.harness-effort-trigger:hover:not(:disabled) { background:var(--h-hover); border-color:var(--h-accent-border); }
.harness-effort-trigger.open,.harness-effort-trigger.active {
  border-color:var(--h-accent-border); background:var(--h-accent-soft); }
.harness-effort-trigger:disabled { opacity:.55; cursor:default; }
.harness-effort-label { color:var(--h-muted); font-size:10.5px; }
.harness-effort-val { color:var(--h-text); font-weight:500; }
.harness-effort-trigger.active .harness-effort-val { color:var(--h-accent-text); font-weight:600; }
.harness-effort-caret { width:5px; height:5px; margin-left:1px;
  border-right:1.5px solid var(--h-faint); border-bottom:1.5px solid var(--h-faint);
  transform:rotate(45deg) translateY(-1.5px); transition:transform .16s ease,border-color .15s ease; }
.harness-effort-trigger.open .harness-effort-caret {
  transform:rotate(-135deg) translateY(-1px); border-color:var(--h-accent-text); }
.harness-effort-menu { position:absolute; left:0; bottom:calc(100% + 6px); z-index:30;
  min-width:168px; padding:5px; border:1px solid var(--h-border); border-radius:12px;
  background:var(--h-card); box-shadow:var(--h-shadow-md);
  display:flex; flex-direction:column; gap:2px;
  animation:harness-pop-up .14s cubic-bezier(.16,1,.3,1); }
.harness-effort-menu.align-right { left:auto; right:0; }
.harness-effort-menu-head { padding:4px 8px 5px; margin-bottom:2px; font-size:10px; font-weight:600;
  color:var(--h-faint); border-bottom:1px solid var(--h-border-subtle); letter-spacing:.02em; }
.harness-effort-opt { display:flex; align-items:center; justify-content:space-between; gap:10px; width:100%;
  padding:6px 8px; border:0; border-radius:8px; background:transparent; color:var(--h-text);
  text-align:left; cursor:pointer; font:12px/1.35 var(--h-font-ui);
  transition:background .12s ease,color .12s ease; }
.harness-effort-opt:hover { background:var(--h-hover); }
.harness-effort-opt.selected { background:var(--h-accent-soft-strong); color:var(--h-accent-text); font-weight:600; }
.harness-effort-opt-copy { display:flex; align-items:baseline; gap:6px; min-width:0; }
.harness-effort-opt-desc { font-size:10.5px; font-weight:400; color:var(--h-muted); }
.harness-effort-opt.selected .harness-effort-opt-desc { color:var(--h-accent-text); opacity:.82; }
.harness-effort-opt-check { font-size:11px; font-weight:700; color:var(--h-accent-text); flex:0 0 auto; }
.harness-toolbar > .harness-btn { height:28px; min-height:28px; border-radius:var(--h-radius-sm);
  padding:0 8px; font-size:11px; flex:0 0 auto; }
.harness-model-trigger:focus-visible,.harness-model-option:focus-visible,.harness-btn:focus-visible,
.harness-chip:focus-visible,.harness-cite-pill:focus-visible,.harness-effort-trigger:focus-visible,
.harness-effort-opt:focus-visible {
  outline:none; border-color:var(--h-accent); box-shadow:0 0 0 2px var(--h-accent-soft-strong); }

.harness-quota { display:flex; flex-direction:column; gap:4px; font-size:11px; color:var(--h-muted);
  padding:9px 10px; background:var(--h-card); border:1px solid var(--h-border);
  border-radius:var(--h-radius-md); box-shadow:var(--h-shadow-sm); }
.harness-quota:empty,.harness-toolbar-error:empty { display:none; }
.harness-quota p { margin:0; line-height:1.45; }
.harness-quota-title { font-weight:600; color:var(--h-text); }
.harness-quota progress { width:100%; height:6px; appearance:none; -webkit-appearance:none;
  border:0; border-radius:999px; overflow:hidden; background:var(--h-surface); accent-color:var(--h-accent); }
.harness-quota progress::-webkit-progress-bar { background:var(--h-surface); border-radius:999px; }
.harness-quota progress::-webkit-progress-value { background:var(--h-accent); border-radius:999px; }
.harness-quota-foot { display:flex; align-items:center; justify-content:space-between; gap:8px; margin-top:2px; }
.harness-toolbar-error { font-size:11px; color:var(--h-danger); background:var(--h-danger-bg);
  border-radius:var(--h-radius-xs); padding:5px 8px; white-space:pre-wrap; }

.harness-input-card { display:flex; flex-direction:column; gap:4px; padding:7px 8px 6px;
  border:1px solid var(--h-border); border-radius:12px; background:var(--h-card);
  box-shadow:var(--h-shadow-sm); transition:border-color .15s ease,box-shadow .15s ease; }
.harness-input-card:focus-within { border-color:var(--h-accent);
  box-shadow:0 0 0 2px var(--h-accent-soft-strong); }
.harness-input { width:100%; resize:none; min-height:44px; max-height:140px; border:0;
  border-radius:0; padding:1px 2px; background:transparent; color:var(--h-text);
  font:13px/1.52 var(--h-font-ui); outline:none; overflow-y:auto; }
.harness-input::placeholder { color:var(--h-faint); }
.harness-compose-row { display:flex; align-items:center; justify-content:space-between; gap:6px;
  padding-top:4px; border-top:1px solid var(--h-border-subtle); }
.harness-compose-left { display:flex; align-items:center; gap:6px; min-width:0; }
.harness-btn-ghost { border-color:transparent; background:transparent; color:var(--h-muted);
  padding:3px 7px; font-size:11px; border-radius:var(--h-radius-xs); }
.harness-btn-ghost:hover:not(:disabled) { background:var(--h-hover); color:var(--h-text); border-color:transparent; }
.harness-compose-row > .harness-btn { height:26px; padding:0 11px; font-size:11.5px; border-radius:999px; }
.harness-hint { color:var(--h-faint); font-size:10.5px; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }

.harness-setup { border:1px solid var(--h-accent-border); border-radius:var(--h-radius-md);
  padding:11px 12px; margin:0; background:var(--h-accent-soft); }
.harness-setup b { display:block; margin-bottom:3px; color:var(--h-text); font-size:12.5px; }
.harness-setup p { margin:0 0 9px; color:var(--h-muted); font-size:11.5px; line-height:1.5; }

.harness-overlay { position:absolute; inset:0; background:var(--h-scrim);
  backdrop-filter:blur(4px); -webkit-backdrop-filter:blur(4px);
  display:flex; align-items:flex-start; justify-content:center; padding:10px; z-index:10; overflow:auto; }
.harness-settings { width:100%; min-width:0; max-width:390px; max-height:100%; overflow-y:auto;
  background:var(--h-card); border:1px solid var(--h-border); border-radius:var(--h-radius-lg);
  padding:14px; box-shadow:var(--h-shadow-lg); animation:harness-fade-in .16s ease-out; }
.harness-settings h3 { margin:0 0 4px; font-size:14px; font-weight:650; color:var(--h-text); }
.harness-settings p { margin:0 0 10px; color:var(--h-muted); font-size:11px; line-height:1.5; }
.harness-field { display:flex; flex-direction:column; gap:4px; margin:0 0 9px; }
.harness-field label { font-size:11px; font-weight:500; color:var(--h-muted); }
.harness-field input,.harness-field select { width:100%; min-width:0; border:1px solid var(--h-border);
  border-radius:var(--h-radius-sm); padding:7px 9px; background:var(--h-card-subtle); color:var(--h-text);
  font:12px/1.4 var(--h-font-ui); outline:none; transition:border-color .15s ease,box-shadow .15s ease; }
.harness-field input:focus,.harness-field select:focus { border-color:var(--h-accent);
  box-shadow:0 0 0 2px var(--h-accent-soft); }
.harness-settings-actions { display:flex; gap:6px; justify-content:flex-end; margin-top:8px; }
.harness-settings-error { color:var(--h-danger); background:var(--h-danger-bg);
  border:1px solid var(--h-danger); border-radius:var(--h-radius-sm);
  padding:6px 8px; font-size:11px; margin:4px 0 8px; white-space:pre-wrap; }
.harness-key-row { display:flex; align-items:center; gap:6px; }
.harness-key-row input { flex:1; min-width:0; }
.harness-key-row .harness-btn { flex:0 0 auto; padding:6px 9px; }
.harness-cred-hint { display:flex; align-items:center; justify-content:space-between; gap:6px;
  font-size:10px; color:var(--h-muted); margin-top:2px; }
.harness-link-btn { border:0; background:transparent; color:var(--h-accent-text); font:inherit;
  font-size:10px; cursor:pointer; padding:0; text-decoration:underline; }
.harness-advanced { border:1px solid var(--h-border); border-radius:var(--h-radius-sm);
  padding:7px 9px; margin:4px 0 8px; background:var(--h-card-subtle); }
.harness-advanced summary { font-size:11px; color:var(--h-muted); cursor:pointer; user-select:none; }
.harness-advanced[open] summary { margin-bottom:8px; color:var(--h-text); font-weight:500; }

.harness-models { border-radius:var(--h-radius-lg); padding:14px; }
.harness-models-head { display:flex; align-items:center; justify-content:space-between; gap:8px; margin-bottom:12px; }
.harness-models-head h3 { margin:0; font-size:14.5px; font-weight:650; }
.harness-models-head .harness-btn { border-color:transparent; background:transparent; color:var(--h-muted); }
.harness-models-service { padding:11px 12px; border:1px solid var(--h-border);
  border-radius:var(--h-radius-md); margin-bottom:10px; background:var(--h-card-subtle); }
.harness-models-service b { display:block; font-size:13.5px; font-weight:650; overflow-wrap:anywhere; color:var(--h-text); }
.harness-models-service p { margin:4px 0 0; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
.harness-models-service .harness-service-protocol { font-size:10px; margin-top:2px; color:var(--h-muted); }
.harness-models-service .harness-service-model { color:var(--h-text); margin-top:8px; font-size:11.5px; font-weight:500; }
.harness-models-actions { display:flex; gap:6px; margin-bottom:12px; }
.harness-models-actions .harness-btn { min-height:30px; padding:5px 10px; border-radius:var(--h-radius-sm); }
.harness-models-list { display:flex; flex-direction:column; gap:5px; max-height:280px; overflow:auto; }
.harness-model-option { display:flex; align-items:center; justify-content:space-between; gap:8px; width:100%;
  min-height:40px; padding:8px 10px; border:1px solid var(--h-border); border-left:3px solid transparent;
  border-radius:var(--h-radius-sm); color:var(--h-text); background:var(--h-card-subtle);
  text-align:left; cursor:pointer; transition:background .14s ease,border-color .14s ease; }
.harness-model-option span:first-child { min-width:0; overflow-wrap:anywhere; font-size:12px; }
.harness-model-option.selected { border-color:var(--h-accent-border); border-left-color:var(--h-accent);
  background:var(--h-accent-soft); }
.harness-model-option:disabled { cursor:default; opacity:.65; }
.harness-model-badge { flex:0 0 auto; font-size:10px; font-weight:600; color:var(--h-accent-text); }
.harness-models-tip { margin:10px 0 0 !important; color:var(--h-faint) !important; }
.harness-services-head { display:flex; align-items:center; justify-content:space-between; gap:8px; margin:0 0 7px; }
.harness-services-head b { font-size:11px; color:var(--h-muted); font-weight:600; }
.harness-services-list { display:flex; flex-direction:column; gap:5px; max-height:180px; overflow:auto; margin:0 0 12px; }
.harness-service-row { display:flex; gap:4px; align-items:center; padding:4px 6px 4px 5px;
  border:1px solid var(--h-border); border-left:3px solid transparent; border-radius:var(--h-radius-md);
  background:var(--h-card-subtle); transition:background .14s ease,border-color .14s ease; }
.harness-service-row.selected { border-color:var(--h-accent-border); border-left-color:var(--h-accent);
  background:var(--h-accent-soft); }
.harness-service-choice { min-width:0; flex:1; text-align:left; border:0; background:transparent;
  color:var(--h-text); cursor:pointer; padding:4px 6px; }
.harness-service-choice b,.harness-service-choice span { display:block; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
.harness-service-choice b { font-size:12px; font-weight:600; }
.harness-service-choice span { font-size:10px; color:var(--h-muted); margin-top:2px; }
.harness-service-row > .harness-btn { padding:4px 6px; font-size:10.5px; border-color:transparent;
  background:transparent; color:var(--h-muted); }
.harness-remove-confirm { padding:10px 11px; margin:0 0 10px; background:var(--h-danger-bg);
  border:1px solid var(--h-danger); border-radius:var(--h-radius-md); }
.harness-remove-confirm p { margin:0; color:var(--h-text); font-size:11.5px; }
.harness-confirm-actions { display:flex; justify-content:flex-end; gap:6px; margin-top:8px; flex-wrap:wrap; }
.harness-history-search { width:100%; border:1px solid var(--h-border); padding:8px 10px; margin:0 0 10px;
  border-radius:var(--h-radius-sm); background:var(--h-card-subtle); color:var(--h-text);
  font:12px/1.4 var(--h-font-ui); outline:none; transition:border-color .15s ease,box-shadow .15s ease; }
.harness-history-search:focus { border-color:var(--h-accent); box-shadow:0 0 0 2px var(--h-accent-soft); }
.harness-history-list { display:flex; flex-direction:column; gap:6px; max-height:360px; overflow:auto; }
.harness-history-row { display:flex; align-items:center; gap:4px; padding:5px 6px 5px 5px;
  border:1px solid var(--h-border); border-left:3px solid transparent; border-radius:var(--h-radius-md);
  background:var(--h-card-subtle); transition:background .14s ease,border-color .14s ease; }
.harness-history-row.selected { border-color:var(--h-accent-border); border-left-color:var(--h-accent);
  background:var(--h-accent-soft); }
.harness-history-choice { flex:1; min-width:0; border:0; padding:5px 6px; background:transparent;
  color:var(--h-text); text-align:left; cursor:pointer; }
.harness-history-choice b,.harness-history-choice span { display:block; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }
.harness-history-choice b { font-size:12px; font-weight:600; }
.harness-history-choice .harness-history-preview { font-size:11px; color:var(--h-muted); margin:3px 0; }
.harness-history-meta { font-size:10px; color:var(--h-faint); font-variant-numeric:tabular-nums; }
.harness-history-row > .harness-btn { border-color:transparent; background:transparent; color:var(--h-muted); padding:5px 6px; font-size:10.5px; }
.harness-history-empty { padding:22px 8px; text-align:center; color:var(--h-muted); }

.harness-attach-bar { display:flex; flex-wrap:wrap; gap:5px; margin:0 0 2px; }
.harness-attach-chip { display:inline-flex; align-items:center; gap:5px; padding:2px 6px 2px 3px;
  border:1px solid var(--h-border); border-radius:var(--h-radius-sm);
  background:var(--h-card-subtle); font-size:11px; max-width:170px; color:var(--h-text); }
.harness-attach-thumb { width:20px; height:20px; object-fit:cover; border-radius:4px; flex:0 0 auto; }
.harness-attach-name { overflow:hidden; text-overflow:ellipsis; white-space:nowrap; min-width:0; }
.harness-attach-rm { border:0; background:transparent; color:var(--h-muted); cursor:pointer; padding:0 2px; font-size:12px; }
.harness-attach-rm:hover { color:var(--h-danger); }
.harness-user-images { display:flex; flex-wrap:wrap; gap:5px; justify-content:flex-end; }
.harness-user-img-thumb { max-width:128px; max-height:92px; border-radius:var(--h-radius-sm);
  border:1px solid var(--h-border); object-fit:cover; }
.harness-user-img-tag { font-size:10.5px; padding:2px 8px; border-radius:999px;
  border:1px solid var(--h-accent-border); background:var(--h-accent-soft); color:var(--h-accent-text); }

.harness-slash-menu { position:relative; border:1px solid var(--h-border); border-radius:var(--h-radius-md);
  background:var(--h-card); box-shadow:var(--h-shadow-md); max-height:200px; overflow:auto; padding:4px; }
.harness-slash-head { padding:3px 8px 5px; font-size:10px; font-weight:600; color:var(--h-faint);
  border-bottom:1px solid var(--h-border-subtle); margin-bottom:3px; }
.harness-slash-item { display:flex; align-items:center; justify-content:space-between; gap:8px; width:100%;
  border:0; background:transparent; color:var(--h-text); text-align:left; padding:6px 8px;
  border-radius:var(--h-radius-xs); cursor:pointer; font:inherit; }
.harness-slash-item:hover,.harness-slash-item.active { background:var(--h-accent-soft-strong); }
.harness-slash-cmd { font:600 11.5px/1.3 var(--h-font-mono); color:var(--h-accent-text); white-space:nowrap; }
.harness-slash-desc { font-size:11px; color:var(--h-muted); overflow:hidden; text-overflow:ellipsis; white-space:nowrap; flex:1; }

@media (hover:hover) and (pointer:fine) {
  .harness-model-option:hover:not(.selected):not(:disabled) { background:var(--h-hover); }
  .harness-service-row:hover:not(.selected),.harness-history-row:hover:not(.selected) { background:var(--h-hover); }
}
@media (max-width:320px) {
  .harness-header { padding:8px 9px; gap:6px; }
  .harness-actions .harness-btn { padding:0 6px; font-size:10.5px; }
  .harness-messages { padding:10px 9px 8px; gap:10px; }
  .harness-composer { padding:7px 8px 9px; }
  .harness-provider-name { max-width:68px; }
  .harness-hint { display:none; }
}
@media (pointer:coarse) {
  .harness-actions .harness-btn { min-height:30px; }
  .harness-model-trigger,.harness-effort-trigger,.harness-toolbar > .harness-btn { min-height:32px; height:32px; }
  .harness-compose-row > .harness-btn { min-height:30px; }
  .harness-chip { padding:11px 12px; }
}
@media (prefers-reduced-motion:reduce) {
  .harness-spinner,.harness-streaming-cursor,.harness-tool.running .harness-tool-dot,.harness-settings,.harness-effort-menu { animation:none !important; }
  .harness-root *,.harness-chip::after,.harness-reasoning summary::before,.harness-effort-caret { transition:none !important; }
}
`;

function element(tag, className, content) {
  const node = document.createElement(tag);
  if (className) { node.className = className; }
  if (content !== undefined && content !== null) { node.textContent = String(content); }
  return node;
}

function button(label, className, onClick, disabled) {
  const node = element('button', `harness-btn${className ? ` ${className}` : ''}`, label);
  node.type = 'button';
  if (disabled) { node.disabled = true; }
  node.addEventListener('click', onClick);
  return node;
}

function createViewController(ctx, holder, options) {
  const settings = options && typeof options === 'object' ? options : {};
  let container = null;
  let dom = null;
  let busy = false;
  let status = null;
  let error = '';
  let pending = '';
  let activeTool = null;
  let streamingDraft = null;
  let streamRenderTimer = null;
  let showSettings = false;
  let showModels = false;
  let settingsReturnToModels = false;
  let modelsError = '';
  let settingsError = '';
  let settingsDraft = null;
  let settingsDirty = false;
  let saving = false;
  let switching = false;
  let loadingModels = false;
  let toolbarError = '';
  let modelLists = {};
  let serviceNames = {};
  let quota = null;
  let quotaOpen = false;
  let quotaLoading = false;
  let quotaError = '';
  let bindingRevision = 0;
  let profiles = [];
  let profilesAvailable = false;
  let profilesError = '';
  let checkingProfiles = false;
  let editingProfileId = '';
  let addingProfile = false;
  let pendingRemovalId = '';
  let showHistory = false;
  let historyEntries = [];
  let historyQuery = '';
  let historyError = '';
  let historyWorking = false;
  let historyRemovalId = '';
  let draftTimer = null;
  let draftDirty = false;
  let draftSaving = Promise.resolve();
  let contextResolved = null;
  let contextRefreshTimer = null;
  let notePicker = null;
  let diffBusyId = '';
  const diffExpanded = new Map();
  let cachedVaultFiles = [];
  let pendingImages = [];
  let availableSkills = SKILLS.slice();
  let slashOpen = false;
  let slashQuery = '';
  let slashIndex = 0;
  let effortMenuOpen = false;
  let docOutsideClick = null;
  let docKeyDown = null;
  let themeObserver = null;
  let colorSchemeQuery = null;
  let colorSchemeListener = null;

  function parseCssColorToRgb(raw) {
    const value = String(raw || '').trim();
    if (!value) { return null; }
    const hex = /^#([0-9a-f]{3,8})$/i.exec(value);
    if (hex) {
      let digits = hex[1];
      if (digits.length === 3 || digits.length === 4) {
        digits = digits[0] + digits[0] + digits[1] + digits[1] + digits[2] + digits[2];
      }
      if (digits.length >= 6) {
        return {
          r: parseInt(digits.slice(0, 2), 16),
          g: parseInt(digits.slice(2, 4), 16),
          b: parseInt(digits.slice(4, 6), 16)
        };
      }
    }
    const rgb = /^rgba?\(\s*([\d.]+)[,\s]+([\d.]+)[,\s]+([\d.]+)/i.exec(value);
    if (rgb) {
      return { r: Number(rgb[1]), g: Number(rgb[2]), b: Number(rgb[3]) };
    }
    return null;
  }

  function relativeLuminance(rgb) {
    if (!rgb) { return 0; }
    const toLinear = (c) => {
      const s = Math.max(0, Math.min(255, c)) / 255;
      return s <= 0.04045 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4);
    };
    return 0.2126 * toLinear(rgb.r) + 0.7152 * toLinear(rgb.g) + 0.0722 * toLinear(rgb.b);
  }

  function syncThemeMode() {
    if (!container || typeof window === 'undefined' || typeof window.getComputedStyle !== 'function') { return; }
    try {
      const style = window.getComputedStyle(container);
      const bgRaw = (style.getPropertyValue && style.getPropertyValue('--background-primary')) || style.backgroundColor || '';
      const bgRgb = parseCssColorToRgb(bgRaw);
      if (bgRgb) {
        const brightness = (bgRgb.r * 299 + bgRgb.g * 587 + bgRgb.b * 114) / 1000;
        const isDark = brightness < 128;
        if (container.classList) {
          container.classList.toggle('harness-dark', isDark);
          container.classList.toggle('harness-light', !isDark);
        }
      }
      const accentRaw = (style.getPropertyValue && style.getPropertyValue('--interactive-accent')) || '';
      const accentRgb = parseCssColorToRgb(accentRaw);
      if (accentRgb && container.style && typeof container.style.setProperty === 'function') {
        const lum = relativeLuminance(accentRgb);
        container.style.setProperty('--h-on-accent', lum > 0.52 ? '#181520' : '#ffffff');
      }
    } catch (_err) {
      // Non-fatal in constrained WebViews or test doubles.
    }
  }

  function attachThemeObservers() {
    if (typeof window === 'undefined') { return; }
    if (typeof MutationObserver === 'function' && typeof document !== 'undefined') {
      try {
        themeObserver = new MutationObserver(() => syncThemeMode());
        if (document.head) {
          themeObserver.observe(document.head, { childList: true, subtree: true, characterData: true });
        }
        if (document.documentElement) {
          themeObserver.observe(document.documentElement, { attributes: true, attributeFilter: ['style', 'class', 'data-theme'] });
        }
      } catch (_err) {
        themeObserver = null;
      }
    }
    if (typeof window.matchMedia === 'function') {
      try {
        colorSchemeQuery = window.matchMedia('(prefers-color-scheme: dark)');
        colorSchemeListener = () => syncThemeMode();
        if (typeof colorSchemeQuery.addEventListener === 'function') {
          colorSchemeQuery.addEventListener('change', colorSchemeListener);
        } else if (typeof colorSchemeQuery.addListener === 'function') {
          colorSchemeQuery.addListener(colorSchemeListener);
        }
      } catch (_err) {
        colorSchemeQuery = null;
        colorSchemeListener = null;
      }
    }
  }

  function detachThemeObservers() {
    if (themeObserver) {
      try { themeObserver.disconnect(); } catch (_err) {}
      themeObserver = null;
    }
    if (colorSchemeQuery && colorSchemeListener) {
      try {
        if (typeof colorSchemeQuery.removeEventListener === 'function') {
          colorSchemeQuery.removeEventListener('change', colorSchemeListener);
        } else if (typeof colorSchemeQuery.removeListener === 'function') {
          colorSchemeQuery.removeListener(colorSchemeListener);
        }
      } catch (_err) {}
      colorSchemeQuery = null;
      colorSchemeListener = null;
    }
  }

  function autoResizeInput() {
    if (!dom || !dom.input || !dom.input.style) { return; }
    const currentScroll = Number(dom.input.scrollHeight) || 0;
    if (currentScroll <= 0) { return; }
    dom.input.style.height = 'auto';
    const nextHeight = Math.max(44, Math.min(140, Number(dom.input.scrollHeight) || currentScroll));
    dom.input.style.height = `${nextHeight}px`;
  }

  function copyToClipboard(rawText, feedbackBtn) {
    const content = String(rawText || '');
    const finish = (ok) => {
      if (feedbackBtn) {
        if (ok) {
          const prevLabel = feedbackBtn._copyOrigLabel || feedbackBtn.textContent || '复制';
          feedbackBtn._copyOrigLabel = prevLabel;
          feedbackBtn.textContent = '已复制';
          if (feedbackBtn.classList) { feedbackBtn.classList.add('copied'); }
          if (feedbackBtn._copyTimer) { clearTimeout(feedbackBtn._copyTimer); }
          feedbackBtn._copyTimer = setTimeout(() => {
            feedbackBtn._copyTimer = null;
            feedbackBtn.textContent = prevLabel;
            if (feedbackBtn.classList) { feedbackBtn.classList.remove('copied'); }
          }, 1400);
        } else {
          controller.notify('当前环境不支持自动复制，请长按或划选复制');
        }
      } else {
        controller.notify(ok ? '已复制到剪贴板' : '当前环境不支持自动复制，请长按或划选复制');
      }
    };
    const fallbackExecCopy = () => {
      try {
        if (typeof document === 'undefined' || !document.body || typeof document.execCommand !== 'function') {
          finish(false);
          return;
        }
        const area = document.createElement('textarea');
        area.value = content;
        area.setAttribute('readonly', 'readonly');
        area.style.position = 'fixed';
        area.style.left = '-9999px';
        area.style.opacity = '0';
        document.body.appendChild(area);
        if (typeof area.select === 'function') { area.select(); }
        const ok = Boolean(document.execCommand('copy'));
        area.remove();
        finish(ok);
      } catch (_err) {
        finish(false);
      }
    };
    if (typeof navigator !== 'undefined' && navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
      navigator.clipboard.writeText(content).then(() => finish(true), fallbackExecCopy);
    } else {
      fallbackExecCopy();
    }
  }

  const SLASH_BUILTINS = [
    { cmd: '/polish', label: '/polish', desc: '润色当前选区或笔记', prompt: '请润色当前选区或笔记内容，保留原意与 Markdown 格式并直接应用。' },
    { cmd: '/summarize', label: '/summarize', desc: '提炼摘要与核心要点', prompt: '请先读取当前笔记，提炼 3-6 条核心摘要与行动项。' },
    { cmd: '/translate', label: '/translate', desc: '中英自然互译', prompt: '请将当前选区或笔记内容自然流畅地进行中英互译。' },
    { cmd: '/explain', label: '/explain', desc: '深度解释概念与逻辑', prompt: '请通俗清晰地解释当前选区或笔记中的核心概念。' },
    { cmd: '/semantic', label: '/semantic', desc: '语义检索知识库', prompt: '请用 semantic_search_notes 帮我检索知识库中与以下主题相关的笔记：' },
    { cmd: '/new', label: '/new', desc: '开启新会话', action: 'new' }
  ];

  async function refreshSkills() {
    try {
      availableSkills = await resolveSkills(ctx);
    } catch (_err) {
      availableSkills = SKILLS.slice();
    }
    renderSlashMenu();
  }

  function slashCandidates() {
    const q = slashQuery.trim().toLowerCase();
    const list = [];
    for (const item of SLASH_BUILTINS) {
      list.push(item);
    }
    for (const sk of availableSkills) {
      const tag = sk.source === 'vault' ? ' [知识库]' : '';
      list.push({
        cmd: `/${sk.name}`,
        label: `/${sk.name}${tag}`,
        desc: sk.description || '加载专项技能',
        prompt: `请先调用 skill 工具加载「${sk.name}」技能，并按其步骤处理当前任务：`
      });
    }
    if (!q) { return list; }
    return list.filter((it) => it.cmd.toLowerCase().includes(q) || it.desc.toLowerCase().includes(q));
  }

  function closeSlashMenu() {
    slashOpen = false;
    slashQuery = '';
    slashIndex = 0;
    renderSlashMenu();
  }

  function applySlashItem(item) {
    closeSlashMenu();
    if (!item) { return; }
    if (item.action === 'new') {
      if (dom && dom.input) { dom.input.value = ''; }
      session().draft = '';
      resetSession();
      return;
    }
    if (dom && dom.input) {
      dom.input.value = item.prompt || '';
      autoResizeInput();
      trackDraft();
      dom.input.focus();
    }
  }

  function renderSlashMenu() {
    if (!dom || !dom.slashMenu) { return; }
    dom.slashMenu.replaceChildren();
    if (!slashOpen) {
      dom.slashMenu.style.display = 'none';
      return;
    }
    const items = slashCandidates();
    if (items.length === 0) {
      dom.slashMenu.style.display = 'none';
      return;
    }
    if (slashIndex >= items.length) { slashIndex = 0; }
    if (slashIndex < 0) { slashIndex = items.length - 1; }
    dom.slashMenu.style.display = 'block';
    dom.slashMenu.appendChild(element('div', 'harness-slash-head', '快捷指令与技能 · ↑↓ 选择 · Enter 应用'));
    for (let i = 0; i < items.length; i += 1) {
      const item = items[i];
      const btn = element('button', `harness-slash-item${i === slashIndex ? ' active' : ''}`);
      btn.type = 'button';
      btn.appendChild(element('span', 'harness-slash-cmd', item.label));
      btn.appendChild(element('span', 'harness-slash-desc', item.desc));
      btn.addEventListener('mousedown', (ev) => {
        ev.preventDefault();
        applySlashItem(item);
      });
      dom.slashMenu.appendChild(btn);
    }
  }

  function updateSlashFromInput() {
    if (!dom || !dom.input) { return; }
    const val = dom.input.value || '';
    if (val.startsWith('/') && !/\s/.test(val) && val.length <= 36) {
      slashOpen = true;
      slashQuery = val.slice(1);
      slashIndex = 0;
      if (effortMenuOpen) { effortMenuOpen = false; renderToolbar(); }
    } else {
      slashOpen = false;
      slashQuery = '';
      slashIndex = 0;
    }
    renderSlashMenu();
  }

  function readImageFile(file) {
    return new Promise((resolve, reject) => {
      if (!file) { reject(new Error('空图片文件')); return; }
      const rawMime = (file.type || 'image/png').toLowerCase();
      const mimeType = rawMime === 'image/jpg' ? 'image/jpeg' : rawMime;
      if (!['image/png', 'image/jpeg', 'image/webp', 'image/gif'].includes(mimeType)) {
        reject(new Error(`暂不支持该图片格式：${mimeType}`));
        return;
      }
      if (typeof FileReader !== 'function') {
        reject(new Error('当前运行环境不支持读取图片'));
        return;
      }
      const reader = new FileReader();
      reader.onerror = () => reject(new Error('读取图片失败'));
      reader.onload = () => {
        const dataUrl = typeof reader.result === 'string' ? reader.result : '';
        const comma = dataUrl.indexOf(',');
        if (comma < 0) { reject(new Error('图片编码异常')); return; }
        const rawBase64 = dataUrl.slice(comma + 1);
        const finalize = (finalMime, finalBase64) => {
          if (finalBase64.length > 2600000) {
            reject(new Error('单张图片过大（压缩后仍超过 2MB），请裁剪后再发'));
            return;
          }
          resolve({ mimeType: finalMime, data: finalBase64, name: text(file.name) || '粘贴图片.png' });
        };
        if (rawBase64.length <= 600000 || typeof Image !== 'function' || typeof document === 'undefined' || mimeType === 'image/gif') {
          finalize(mimeType, rawBase64);
          return;
        }
        try {
          const img = new Image();
          img.onload = () => {
            try {
              const maxSide = 1280;
              let w = img.naturalWidth || img.width || maxSide;
              let h = img.naturalHeight || img.height || maxSide;
              if (w > maxSide || h > maxSide) {
                const ratio = Math.min(maxSide / w, maxSide / h);
                w = Math.max(1, Math.round(w * ratio));
                h = Math.max(1, Math.round(h * ratio));
              }
              const canvas = document.createElement('canvas');
              canvas.width = w;
              canvas.height = h;
              const ctx2d = canvas.getContext && canvas.getContext('2d');
              if (!ctx2d) { finalize(mimeType, rawBase64); return; }
              ctx2d.drawImage(img, 0, 0, w, h);
              const compressed = canvas.toDataURL('image/jpeg', 0.84);
              const cIdx = compressed.indexOf(',');
              finalize('image/jpeg', cIdx >= 0 ? compressed.slice(cIdx + 1) : rawBase64);
            } catch (_e) {
              finalize(mimeType, rawBase64);
            }
          };
          img.onerror = () => finalize(mimeType, rawBase64);
          img.src = dataUrl;
        } catch (_e) {
          finalize(mimeType, rawBase64);
        }
      };
      reader.readAsDataURL(file);
    });
  }

  async function addImageFiles(fileList) {
    if (!fileList || fileList.length === 0) { return; }
    for (let i = 0; i < fileList.length; i += 1) {
      if (pendingImages.length >= 4) {
        toolbarError = '单条消息最多附加 4 张图片';
        break;
      }
      try {
        const img = await readImageFile(fileList[i]);
        pendingImages.push(img);
        toolbarError = '';
      } catch (err) {
        toolbarError = errorText(err);
      }
    }
    renderAttachBar();
    renderToolbar();
  }

  function renderAttachBar() {
    if (!dom || !dom.attachBar) { return; }
    dom.attachBar.replaceChildren();
    if (pendingImages.length === 0) {
      dom.attachBar.style.display = 'none';
      return;
    }
    dom.attachBar.style.display = 'flex';
    for (let i = 0; i < pendingImages.length; i += 1) {
      const img = pendingImages[i];
      const chip = element('div', 'harness-attach-chip');
      const thumb = element('img', 'harness-attach-thumb');
      thumb.src = `data:${img.mimeType};base64,${img.data}`;
      thumb.alt = img.name || 'image';
      thumb.onerror = () => {
        if (thumb.style) { thumb.style.display = 'none'; }
      };
      chip.appendChild(thumb);
      chip.appendChild(element('span', 'harness-attach-name', img.name || `图片 ${i + 1}`));
      const rm = element('button', 'harness-attach-rm', '×');
      rm.type = 'button';
      rm.setAttribute('aria-label', '移除图片');
      rm.addEventListener('click', () => {
        pendingImages.splice(i, 1);
        renderAttachBar();
        renderToolbar();
      });
      chip.appendChild(rm);
      dom.attachBar.appendChild(chip);
    }
  }

  function changesStore() {
    if (!holder.changesStore) {
      holder.changesStore = { version: 1, proposals: [] };
    }
    return holder.changesStore;
  }

  function normalizeSessionContext() {
    const s = session();
    return normalizeContextState({
      scope: s.contextScope,
      selectedNoteIds: s.selectedNoteIds
    });
  }

  function renderScopeSlot() {
    if (!dom || !dom.scopeSlot) { return; }
    if (settings.enableScopeBar !== true) {
      dom.scopeSlot.replaceChildren();
      return;
    }
    const ctxState = normalizeSessionContext();
    dom.scopeSlot.replaceChildren(renderScopeBar({
      scope: ctxState.scope,
      resolved: contextResolved,
      selectedIds: ctxState.selectedNoteIds,
      busy,
      onSwitchScope: (nextScope) => { switchScope(nextScope); },
      onRefresh: () => { refreshContext().catch(() => {}); },
      onOpenPicker: () => { openNotePicker().catch(() => {}); }
    }));
  }

  async function refreshContext() {
    const s = session();
    const ctxState = normalizeSessionContext();
    s.contextScope = ctxState.scope;
    s.selectedNoteIds = ctxState.selectedNoteIds;
    try {
      if (ctx.vault && typeof ctx.vault.listMarkdown === 'function') {
        cachedVaultFiles = await ctx.vault.listMarkdown();
      }
    } catch (_ignored) {
      // Host controls vault.read capability; context resolution below handles permission errors cleanly.
    }
    contextResolved = await resolveContextScope(ctx, ctxState);
    renderScopeSlot();
    return contextResolved;
  }

  function safeDecodeURIComponent(raw) {
    try {
      return decodeURIComponent(raw);
    } catch (_error) {
      return raw;
    }
  }

  function scheduleContextRefresh() {
    cachedVaultFiles = [];
    if (settings.enableScopeBar !== true || !dom) {
      if (contextRefreshTimer) { clearTimeout(contextRefreshTimer); contextRefreshTimer = null; }
      return;
    }
    if (contextRefreshTimer) { clearTimeout(contextRefreshTimer); }
    contextRefreshTimer = setTimeout(() => {
      contextRefreshTimer = null;
      refreshContext().catch(() => {});
    }, 120);
  }

  async function switchScope(nextScope) {
    const s = session();
    const nextState = normalizeContextState({
      scope: nextScope,
      selectedNoteIds: s.selectedNoteIds
    });
    s.contextScope = nextState.scope;
    s.selectedNoteIds = nextState.selectedNoteIds;
    saveSession(ctx, s).catch(() => {});
    await refreshContext();
    if (nextState.scope === SCOPE_NOTES && nextState.selectedNoteIds.length === 0) {
      await openNotePicker();
    }
  }

  async function openCitedNote(target) {
    toolbarError = '';
    try {
      let href = '';
      let targetId = '';
      let targetFragment = '';
      if (typeof target === 'string') {
        href = target;
      } else if (target && typeof target === 'object') {
        targetId = text(target.id);
        href = text(target.path);
        targetFragment = text(target.fragment);
      }

      if (href && /^https?:|^mailto:|^tel:/i.test(href)) {
        await ctx.ui.notice(href, 5000);
        return;
      }
      if (href && href.startsWith('map:') && ctx.mindmap && typeof ctx.mindmap.open === 'function') {
        await ctx.mindmap.open(href.slice(4));
        return;
      }
      if (href && href.startsWith('canvas:') && ctx.canvas && typeof ctx.canvas.open === 'function') {
        await ctx.canvas.open(href.slice(7));
        return;
      }

      let file = null;
      const rawTarget = href.startsWith('wiki:') ? href.slice(5) : href;
      const cleanPath = safeDecodeURIComponent(rawTarget.split('#')[0] || '').trim();
      const frag = targetFragment || (rawTarget.includes('#') ? rawTarget.slice(rawTarget.indexOf('#') + 1).trim() : '');

      if (cleanPath && ctx.vault && typeof ctx.vault.get === 'function') {
        file = await ctx.vault.get(cleanPath);
      }
      if (!file && (cleanPath || targetId)) {
        if (cachedVaultFiles.length === 0 && ctx.vault && typeof ctx.vault.listMarkdown === 'function') {
          cachedVaultFiles = await ctx.vault.listMarkdown();
        }
        const resolved = resolveCitationHref(rawTarget, contextResolved && contextResolved.notes || [], cachedVaultFiles);
        if (resolved && resolved.note) {
          file = resolved.note.id ? resolved.note : await ctx.vault.get(resolved.note.path);
        } else if (targetId) {
          file = cachedVaultFiles.find((f) => f.id === targetId) || null;
        }
      }
      if (file && file.id) {
        await ctx.workspace.openFile(file);
        if (frag) {
          controller.notify(`已打开 ${file.path} (${frag})`);
        }
        return;
      }
      await ctx.ui.notice(cleanPath || href || '找不到对应笔记', 4000);
    } catch (failure) {
      toolbarError = errorText(failure);
      controller.notify(toolbarError);
      refresh();
    }
  }

  async function openNotePicker() {
    if (busy || saving || switching) { return; }
    let files = [];
    try {
      files = await ctx.vault.listMarkdown();
      cachedVaultFiles = files;
    } catch (failure) {
      toolbarError = errorText(failure);
      controller.notify(toolbarError);
      refresh();
      return;
    }
    notePicker = {
      files,
      query: '',
      selectedIds: normalizeSessionContext().selectedNoteIds.slice()
    };
    effortMenuOpen = false;
    showHistory = false;
    showModels = false;
    showSettings = false;
    settingsDirty = true;
    refresh();
  }

  async function confirmChange(id) {
    if (diffBusyId || busy) { return; }
    diffBusyId = id;
    toolbarError = '';
    refresh();
    try {
      await confirmProposal(ctx, changesStore(), id);
      cachedVaultFiles = [];
      controller.notify('已按差异确认写入（可随时撤销）');
      if (settings.enableScopeBar === true) {
        await refreshContext();
      }
    } catch (failure) {
      const msg = errorText(failure);
      toolbarError = msg;
      controller.notify(msg);
    } finally {
      diffBusyId = '';
      refresh();
    }
  }

  async function rejectChange(id) {
    if (diffBusyId || busy) { return; }
    diffBusyId = id;
    refresh();
    try {
      await rejectProposal(ctx, changesStore(), id);
      controller.notify('已拒绝该修改建议，原文保持不变');
    } catch (failure) {
      toolbarError = errorText(failure);
      controller.notify(toolbarError);
    } finally {
      diffBusyId = '';
      refresh();
    }
  }

  async function undoChange(id) {
    if (diffBusyId || busy) { return; }
    diffBusyId = id;
    toolbarError = '';
    refresh();
    try {
      await undoProposal(ctx, changesStore(), id);
      cachedVaultFiles = [];
      controller.notify('已撤销本次写入，内容已恢复');
      if (settings.enableScopeBar === true) {
        await refreshContext();
      }
    } catch (failure) {
      const msg = errorText(failure);
      toolbarError = msg;
      controller.notify(msg);
    } finally {
      diffBusyId = '';
      refresh();
    }
  }

  function legacyRoute(profile) {
    return profile ? `${profile.provider}|${profile.baseUrl}` : '';
  }

  function routeKey(profile) {
    const selected = profile || status;
    return selected ? (selected.profileId || legacyRoute(selected)) : '';
  }

  function modelNames(value) {
    return [...new Set((Array.isArray(value) ? value : text(value).split(/[,，\n]/))
      .map((name) => text(name).trim()).filter((name) => name.length > 0 && name.length <= 128))].slice(0, 300);
  }

  function currentModels(profile) {
    const selected = profile || status;
    return modelNames([selected && selected.model, ...(modelLists[routeKey(selected)] || modelLists[legacyRoute(selected)] || [])]);
  }

  function currentService() {
    return profileName(status);
  }

  function profileName(profile) {
    return serviceName(profile, profile && profile.name || serviceNames[routeKey(profile)] || serviceNames[legacyRoute(profile)]);
  }

  async function reloadProfiles() {
    const revision = bindingRevision;
    try {
      const catalog = await ctx.ai.profiles();
      if (revision !== bindingRevision) { return; }
      if (!catalog || !Array.isArray(catalog.profiles)) { throw new Error('宿主返回的服务商列表格式不正确'); }
      profiles = catalog.profiles;
      profilesAvailable = true;
      profilesError = '';
    } catch (failure) {
      if (revision === bindingRevision) {
        profilesAvailable = false;
        const detail = errorText(failure);
        profilesError = `读取插件服务商配置失败：${detail}。请重试。`;
      }
    }
  }

  async function rememberService(name, profile) {
    const selected = profile || status;
    const key = routeKey(selected);
    const next = {};
    for (const route of Object.keys(serviceNames).filter((route) => route !== key).slice(-11)) {
      next[route] = serviceNames[route];
    }
    const label = text(name).trim().slice(0, 64);
    if (label) { next[key] = label; }
    if (selected && selected.profileId) { delete next[legacyRoute(selected)]; }
    while (JSON.stringify(next).length > 10000 && Object.keys(next).length) { delete next[Object.keys(next)[0]]; }
    serviceNames = next;
    await ctx.storage.set('harness.services.v1', next);
  }

  async function rememberModels(names, profile) {
    const key = routeKey(profile);
    modelLists[key] = modelNames(names);
    // Bound storage across service changes; keys and credentials never go here.
    const routes = Object.keys(modelLists).filter((route) => route !== key).slice(-11);
    routes.push(key);
    const next = {};
    for (const route of routes) { next[route] = modelLists[route]; }
    while (JSON.stringify(next).length > 24000 && Object.keys(next).length > 1) {
      delete next[Object.keys(next)[0]];
    }
    while (JSON.stringify(next).length > 24000 && next[key].length > 1) { next[key].pop(); }
    modelLists = next;
    await ctx.storage.set('harness.models.v1', next);
  }

  function bindingChanged(next) {
    status = next;
    bindingRevision += 1;
    quota = null;
    quotaError = '';
    quotaLoading = false;
    pendingRemovalId = '';
  }

  function session() {
    return holder.session;
  }

  function isNearBottom() {
    if (!dom || !dom.messages) { return true; }
    const el = dom.messages;
    const sh = Number(el.scrollHeight) || 0;
    if (sh <= 0) { return true; }
    const ch = Number(el.clientHeight) || 0;
    const st = Number(el.scrollTop) || 0;
    return (sh - st - ch) < 72;
  }

  function scrollToBottom() {
    if (dom && dom.messages) {
      dom.messages.scrollTop = dom.messages.scrollHeight;
    }
  }

  function statusSubtitle() {
    if (!status) { return '检查模型绑定…'; }
    if (!status.configured) { return '未绑定模型'; }
    return `${currentService()} · ${status.model || '模型'}`;
  }

  function renderTodos() {
    const todos = session().todos;
    if (!Array.isArray(todos) || todos.length === 0) { return null; }
    const shown = todos.slice(0, 8);
    const doneCount = todos.filter((t) => t && t.status === 'completed').length;
    const box = element('div', 'harness-todos');
    const head = element('div', 'harness-todos-head');
    head.appendChild(element('b', '', '本次任务'));
    head.appendChild(element('span', 'harness-todos-count', `${doneCount}/${todos.length}`));
    box.appendChild(head);
    for (const todo of shown) {
      const stateCls = todo.status === 'completed' ? 'done' : (todo.status === 'in_progress' ? 'active' : 'pending');
      const mark = todo.status === 'completed' ? '✓' : (todo.status === 'in_progress' ? '◐' : '○');
      box.appendChild(element('div', `harness-todo-item ${stateCls}`, `${mark} ${todo.content}`));
    }
    return box;
  }

  function renderMessage(message, renderedProposals) {
    if (!message || message.role === 'system') { return null; }
    if (message.role === 'user') {
      const row = element('div', 'harness-msg harness-msg-user');
      const wrap = element('div', 'harness-msg-user-wrap');
      const ctxTag = renderMessageContextTag(message.contextMeta, openCitedNote);
      if (ctxTag) { wrap.appendChild(ctxTag); }
      if (Array.isArray(message.images) && message.images.length > 0) {
        const imgRow = element('div', 'harness-user-images');
        for (const img of message.images) {
          if (img && img.mimeType && img.data) {
            const pic = element('img', 'harness-user-img-thumb');
            pic.src = `data:${img.mimeType};base64,${img.data}`;
            pic.alt = img.name || 'image';
            pic.onerror = () => {
              const fallback = element('span', 'harness-user-img-tag', `🖼 ${img.name || '图片'}`);
              if (pic.parentNode && typeof pic.parentNode.replaceChild === 'function') {
                pic.parentNode.replaceChild(fallback, pic);
              } else if (pic.style) {
                pic.style.display = 'none';
              }
            };
            imgRow.appendChild(pic);
          }
        }
        wrap.appendChild(imgRow);
      } else if (Array.isArray(message.imageNames) && message.imageNames.length > 0) {
        const imgRow = element('div', 'harness-user-images');
        for (const name of message.imageNames) {
          imgRow.appendChild(element('span', 'harness-user-img-tag', `🖼 ${name}`));
        }
        wrap.appendChild(imgRow);
      }
      const bubble = element('div', 'harness-bubble', message.content);
      wrap.appendChild(bubble);
      row.appendChild(wrap);
      return row;
    }
    if (message.role === 'assistant') {
      const row = element('div', 'harness-msg harness-msg-assistant');
      const bubble = element('div', 'harness-bubble');
      const mdOptions = {
        onLink: (href) => openCitedNote(href),
        onCopy: (codeText, btn) => copyToClipboard(codeText, btn)
      };
      if (typeof message.reasoning === 'string' && message.reasoning.length > 0) {
        const details = element('details', 'harness-reasoning');
        details.appendChild(element('summary', '', '思考过程'));
        details.appendChild(element('div', 'harness-reasoning-body', clip(message.reasoning, 2000)));
        bubble.appendChild(details);
      }
      if (message.content && message.content.length > 0) {
        bubble.appendChild(renderMarkdown(message.content, mdOptions));
      } else if (Array.isArray(message.toolResults) && message.toolResults.length > 0) {
        for (let i = 0; i < message.toolResults.length; i += 1) {
          const tr = message.toolResults[i];
          const toolRow = element('div', `harness-tool${tr.ok === false ? ' error' : ''}`);
          const head = element('div', 'harness-tool-head');
          head.appendChild(element('span', 'harness-tool-dot'));
          head.appendChild(element('span', 'harness-tool-name', tr.name || 'tool'));
          head.appendChild(element('span', 'harness-tool-sub', tr.summary || '已完成'));
          toolRow.appendChild(head);
          bubble.appendChild(toolRow);
        }
      } else {
        bubble.appendChild(element('div', 'harness-tool-sub', '（调用工具）'));
      }
      const citationsNode = renderCitationsBar(message.citations, openCitedNote);
      if (citationsNode) { bubble.appendChild(citationsNode); }
      let usageText = '';
      if (message.usage && typeof message.usage === 'object') {
        const inp = Number(message.usage.inputTokens) || 0;
        const out = Number(message.usage.outputTokens) || 0;
        if (inp > 0 || out > 0) {
          const fmt = (n) => (n >= 1000 ? `${(n / 1000).toFixed(1)}k` : String(n));
          usageText = `↑${fmt(inp)} · ↓${fmt(out)} tokens`;
        }
      }
      const hasCopyableText = typeof message.content === 'string' && message.content.length > 0;
      if (usageText || hasCopyableText) {
        const foot = element('div', 'harness-msg-foot');
        if (usageText) { foot.appendChild(element('div', 'harness-usage', usageText)); }
        if (hasCopyableText) {
          const copyBtn = element('button', 'harness-msg-copy', '复制');
          copyBtn.type = 'button';
          copyBtn.setAttribute('aria-label', '复制回答');
          copyBtn.addEventListener('click', () => copyToClipboard(message.content, copyBtn));
          foot.appendChild(copyBtn);
        }
        bubble.appendChild(foot);
      }
      row.appendChild(bubble);

      if (Array.isArray(message.proposalIds) && message.proposalIds.length > 0) {
        const store = changesStore();
        for (let i = 0; i < message.proposalIds.length; i += 1) {
          const pid = message.proposalIds[i];
          if (renderedProposals && renderedProposals.has(pid)) { continue; }
          const proposal = getProposal(store, pid);
          if (!proposal) { continue; }
          if (renderedProposals) { renderedProposals.add(pid); }
          const card = renderProposalCard(proposal, {
            busyId: diffBusyId,
            expandedMap: diffExpanded,
            onToggleExpand: (id, nextExpanded) => {
              diffExpanded.set(id, nextExpanded);
              refresh();
            },
            onConfirm: (id) => { confirmChange(id).catch(() => {}); },
            onReject: (id) => { rejectChange(id).catch(() => {}); },
            onUndo: (id) => { undoChange(id).catch(() => {}); },
            onOpenNote: (target) => { openCitedNote(target).catch(() => {}); }
          });
          if (card) { row.appendChild(card); }
        }
      }
      return row;
    }
    if (message.role === 'tool') {
      const row = element('div', `harness-tool${message.isError ? ' error' : ''}`);
      const head = element('div', 'harness-tool-head');
      head.appendChild(element('span', 'harness-tool-dot'));
      head.appendChild(element('span', 'harness-tool-name', message.toolName || 'tool'));
      head.appendChild(element('span', 'harness-tool-sub', message.title || message.subtitle || ''));
      const toggle = element('button', 'harness-tool-open', '展开');
      toggle.type = 'button';
      const body = element('pre', 'harness-tool-body', message.content || '');
      body.style.display = 'none';
      toggle.addEventListener('click', () => {
        const visible = body.style.display !== 'none';
        body.style.display = visible ? 'none' : 'block';
        toggle.textContent = visible ? '展开' : '收起';
      });
      head.appendChild(toggle);
      row.appendChild(head);
      row.appendChild(body);
      return row;
    }
    return null;
  }

  function renderStreamingNode() {
    if (!streamingDraft || (streamingDraft.text.length === 0 && streamingDraft.reasoning.length === 0)) {
      return null;
    }
    const row = element('div', 'harness-msg harness-msg-assistant harness-streaming');
    const bubble = element('div', 'harness-bubble');
    if (streamingDraft.reasoning.length > 0) {
      const details = element('details', 'harness-reasoning');
      details.open = true;
      details.appendChild(element('summary', '', '正在思考…'));
      details.appendChild(element('div', 'harness-reasoning-body', clip(streamingDraft.reasoning, 2000)));
      bubble.appendChild(details);
    }
    if (streamingDraft.text.length > 0) {
      bubble.appendChild(renderMarkdown(streamingDraft.text, {
        onLink: (href) => openCitedNote(href),
        onCopy: (codeText, btn) => copyToClipboard(codeText, btn)
      }));
    }
    bubble.appendChild(element('span', 'harness-streaming-cursor'));
    row.appendChild(bubble);
    return row;
  }

  function updateStreamingInPlace() {
    if (!dom || !dom.messages) { return; }
    const shouldScroll = isNearBottom();
    const nextNode = renderStreamingNode();
    const existing = dom.messages.querySelector('.harness-streaming');
    if (nextNode) {
      if (existing && typeof dom.messages.replaceChild === 'function') {
        dom.messages.replaceChild(nextNode, existing);
      } else if (typeof dom.messages.insertBefore === 'function') {
        const anchor = dom.messages.querySelector('.harness-status')
          || dom.messages.querySelector('.harness-error')
          || dom.messages.querySelector('.harness-setup');
        dom.messages.insertBefore(nextNode, anchor || null);
      } else {
        renderMessages(shouldScroll);
        return;
      }
    } else if (existing) {
      existing.remove();
    }
    const statusRow = dom.messages.querySelector('.harness-status');
    if (statusRow && statusRow.children && statusRow.children.length >= 2) {
      statusRow.children[1].textContent = pending;
    }
    if (shouldScroll) { scrollToBottom(); }
  }

  function renderMessages(forceScroll) {
    if (!dom) { return; }
    const shouldScroll = forceScroll === true || isNearBottom();
    dom.messages.replaceChildren();
    const todos = renderTodos();
    if (todos) { dom.messages.appendChild(todos); }
    const messages = session().messages;
    const renderedProposals = new Set();
    let hasUser = false;
    if (Array.isArray(messages)) {
      for (let index = 0; index < messages.length; index += 1) {
        const message = messages[index];
        if (message.role === 'user') { hasUser = true; }
        const node = renderMessage(message, renderedProposals);
        if (node) { dom.messages.appendChild(node); }
      }
    }
    if (!hasUser) {
      dom.messages.appendChild(renderEmpty());
    }
    const streamingNode = renderStreamingNode();
    if (streamingNode) {
      dom.messages.appendChild(streamingNode);
    }
    if (activeTool) {
      const row = element('div', 'harness-tool running');
      const head = element('div', 'harness-tool-head');
      head.appendChild(element('span', 'harness-tool-dot'));
      head.appendChild(element('span', 'harness-tool-name', activeTool.name));
      head.appendChild(element('span', 'harness-tool-sub', activeTool.summary || '正在执行…'));
      row.appendChild(head);
      dom.messages.appendChild(row);
    }
    if (pending.length > 0) {
      const statusRow = element('div', 'harness-status');
      statusRow.appendChild(element('span', 'harness-spinner'));
      statusRow.appendChild(element('span', '', pending));
      dom.messages.appendChild(statusRow);
    }
    if (error.length > 0) {
      dom.messages.appendChild(element('div', 'harness-error', error));
    }
    if (status && !status.configured) {
      dom.messages.appendChild(renderSetupHint());
    }
    if (shouldScroll) { scrollToBottom(); }
  }

  function renderEmpty() {
    const box = element('div', 'harness-empty');
    const hero = element('div', 'harness-empty-hero');
    hero.appendChild(element('div', 'harness-empty-mark', '✦'));
    hero.appendChild(element('div', 'harness-empty-title', '知萤智能体 Harness'));
    hero.appendChild(element('div', 'harness-empty-desc', '无需预先选择文件，我可以直接调用软件能力帮你创建或修改笔记、生成思维导图与自由白板，或直接调整软件设置。在下面输入问题，或从这些示例开始：'));
    box.appendChild(hero);
    const chips = element('div', 'harness-chips');
    const starters = [
      '帮我创建一篇《今日工作计划.md》笔记并打开',
      '围绕“知识管理方法”生成一张思维导图',
      '把软件切换为深色外观，并将正文字号调到 18',
      '查看当前工作区状态并整理最近的笔记'
    ];
    for (const starter of starters) {
      const chip = element('button', 'harness-chip', starter);
      chip.type = 'button';
      chip.addEventListener('click', () => {
        if (dom && dom.input) {
          dom.input.value = starter;
          autoResizeInput();
          trackDraft();
          dom.input.focus();
        }
      });
      chips.appendChild(chip);
    }
    box.appendChild(chips);
    return box;
  }

  function renderSetupHint() {
    const box = element('div', 'harness-setup');
    box.appendChild(element('b', '', '还没有绑定模型服务'));
    box.appendChild(element('p', '', 'Harness 需要模型才能对话。可添加多个服务商，配置和 Key 保存在本插件的本地数据中。'));
    box.appendChild(button('绑定模型', 'primary', () => openSettings()));
    return box;
  }

  function renderHeader() {
    const header = element('div', 'harness-header');
    const brand = element('div', 'harness-header-brand');
    const dot = element('span', `harness-dot${status && status.configured ? ' on' : ''}`);
    brand.appendChild(dot);
    const copy = element('div', 'harness-header-copy');
    copy.appendChild(element('span', 'harness-title', 'Harness'));
    copy.appendChild(element('span', 'harness-sub', statusSubtitle()));
    brand.appendChild(copy);
    header.appendChild(brand);
    const actions = element('div', 'harness-actions');
    actions.appendChild(button('历史', '', () => openHistory(), busy || switching || saving || historyWorking));
    actions.appendChild(button('模型', '', () => openModels(), busy || switching || saving || historyWorking));
    actions.appendChild(button('新会话', '', () => resetSession(), busy || switching || saving || historyWorking));
    header.appendChild(actions);
    return header;
  }

  function renderComposer() {
    const composer = element('div', 'harness-composer');
    const toolbar = element('div', 'harness-toolbar');
    const quotaPanel = element('div', 'harness-quota');
    const toolbarMessage = element('div', 'harness-toolbar-error');
    const slashMenu = element('div', 'harness-slash-menu');
    slashMenu.style.display = 'none';
    const attachBar = element('div', 'harness-attach-bar');
    attachBar.style.display = 'none';
    const fileInput = document.createElement('input');
    fileInput.type = 'file';
    fileInput.accept = 'image/png,image/jpeg,image/webp,image/gif';
    fileInput.multiple = true;
    fileInput.style.display = 'none';
    fileInput.addEventListener('change', () => {
      if (fileInput.files && fileInput.files.length > 0) {
        addImageFiles(fileInput.files).catch(() => {});
      }
      fileInput.value = '';
    });
    const input = element('textarea', 'harness-input');
    input.placeholder = '输入问题，或输入 / 呼出技能与快捷指令，支持粘贴图片…';
    input.rows = 2;
    input.value = session().draft || '';
    input.addEventListener('input', () => {
      autoResizeInput();
      trackDraft();
      updateSlashFromInput();
    });
    input.addEventListener('blur', () => { flushDraft().catch(() => {}); });
    input.addEventListener('paste', (event) => {
      const items = event && event.clipboardData && event.clipboardData.items;
      if (!items || items.length === 0) { return; }
      const imageFiles = [];
      for (let i = 0; i < items.length; i += 1) {
        const it = items[i];
        if (it && it.kind === 'file' && typeof it.type === 'string' && it.type.startsWith('image/')) {
          const f = it.getAsFile && it.getAsFile();
          if (f) { imageFiles.push(f); }
        }
      }
      if (imageFiles.length > 0) {
        event.preventDefault();
        addImageFiles(imageFiles).catch(() => {});
      }
    });
    input.addEventListener('keydown', (event) => {
      if (slashOpen) {
        const items = slashCandidates();
        if (event.key === 'ArrowDown' && items.length > 0) {
          event.preventDefault();
          slashIndex = (slashIndex + 1) % items.length;
          renderSlashMenu();
          return;
        }
        if (event.key === 'ArrowUp' && items.length > 0) {
          event.preventDefault();
          slashIndex = (slashIndex - 1 + items.length) % items.length;
          renderSlashMenu();
          return;
        }
        if ((event.key === 'Enter' || event.key === 'Tab') && !event.isComposing && items.length > 0) {
          event.preventDefault();
          applySlashItem(items[slashIndex]);
          return;
        }
        if (event.key === 'Escape') {
          event.preventDefault();
          closeSlashMenu();
          return;
        }
      }
      if (event.key === 'Enter' && !event.shiftKey && !event.isComposing) {
        event.preventDefault();
        send(input.value);
      }
    });
    const row = element('div', 'harness-compose-row');
    const leftGroup = element('div', 'harness-compose-left');
    const attachBtn = button('图片', 'harness-btn-ghost', () => fileInput.click(), false);
    attachBtn.setAttribute('aria-label', '附加图片');
    attachBtn.setAttribute('title', '附加图片（最多 4 张，也支持 Ctrl/Cmd+V 粘贴）');
    leftGroup.appendChild(attachBtn);
    const hint = element('span', 'harness-hint', '/ 技能 · Enter 发送');
    leftGroup.appendChild(hint);
    row.appendChild(leftGroup);
    const sendButton = button('发送', 'primary', () => busy ? stop() : send(input.value));
    row.appendChild(sendButton);
    const inputCard = element('div', 'harness-input-card');
    inputCard.appendChild(attachBar);
    inputCard.appendChild(fileInput);
    inputCard.appendChild(input);
    inputCard.appendChild(row);
    const scopeSlot = element('div', 'harness-scope-slot');
    composer.appendChild(toolbar);
    composer.appendChild(quotaPanel);
    composer.appendChild(toolbarMessage);
    composer.appendChild(scopeSlot);
    composer.appendChild(slashMenu);
    composer.appendChild(inputCard);
    return { composer, input, scopeSlot, toolbar, quotaPanel, toolbarMessage, sendButton, slashMenu, attachBar };
  }

  function renderToolbar() {
    if (!dom) { return; }
    dom.toolbar.replaceChildren();
    const trigger = button('', 'harness-model-trigger', () => openModels(), busy || switching || saving || historyWorking);
    const configured = status && status.configured;
    const provider = configured ? currentService() : '模型服务';
    const model = configured ? status.model : '选择并配置模型';
    trigger.setAttribute('aria-label', `切换模型，服务商 ${provider}，当前模型 ${model}`);
    trigger.setAttribute('aria-haspopup', 'dialog');
    trigger.setAttribute('aria-expanded', String(showModels));
    trigger.setAttribute('title', `${provider} · ${model}`);
    const copy = element('span', 'harness-model-trigger-copy');
    copy.appendChild(element('span', 'harness-provider-name', provider));
    copy.appendChild(element('span', 'harness-current-model', model));
    trigger.appendChild(copy);
    trigger.appendChild(element('span', 'harness-switch-label', '切换'));
    dom.toolbar.appendChild(trigger);
    const effortOptions = [
      { value: '', short: '默认', label: '默认', desc: '跟随模型' },
      { value: 'off', short: '关', label: '关闭', desc: '直接输出' },
      { value: 'low', short: '低', label: '低', desc: '轻量思考' },
      { value: 'medium', short: '中', label: '中', desc: '均衡推理' },
      { value: 'high', short: '高', label: '高', desc: '深度推理' }
    ];
    const currentEffort = session().reasoningEffort || '';
    const currentOpt = effortOptions.find((o) => o.value === currentEffort) || effortOptions[0];
    const effortDisabled = busy || switching || saving;
    if (effortDisabled && effortMenuOpen) { effortMenuOpen = false; }

    const effortWrap = element('div', 'harness-effort-wrap');
    const effortSelect = element('select', 'harness-effort-select');
    effortSelect.setAttribute('aria-label', '思考强度');
    effortSelect.setAttribute('title', '思考强度（适配 OpenAI/Anthropic/DeepSeek/Qwen/GLM 等模型）');
    effortSelect.setAttribute('tabindex', '-1');
    effortSelect.setAttribute('aria-hidden', 'true');
    for (const opt of effortOptions) {
      const o = document.createElement('option');
      o.value = opt.value;
      o.textContent = `思考: ${opt.short}`;
      effortSelect.appendChild(o);
    }
    effortSelect.value = currentEffort;
    effortSelect.disabled = effortDisabled;
    effortSelect.addEventListener('change', () => {
      session().reasoningEffort = effortSelect.value;
      saveSession(ctx, session()).catch(() => {});
      renderToolbar();
    });
    effortWrap.appendChild(effortSelect);

    const effortTrigger = element('button', `harness-effort-trigger${effortMenuOpen ? ' open' : ''}${currentEffort ? ' active' : ''}`);
    effortTrigger.type = 'button';
    effortTrigger.disabled = effortDisabled;
    effortTrigger.setAttribute('aria-label', `思考强度：${currentOpt.label}`);
    effortTrigger.setAttribute('aria-haspopup', 'listbox');
    effortTrigger.setAttribute('aria-expanded', String(effortMenuOpen));
    effortTrigger.setAttribute('title', '思考强度（适配 OpenAI/Anthropic/DeepSeek/Qwen/GLM 等模型）');
    effortTrigger.appendChild(element('span', 'harness-effort-label', '思考'));
    effortTrigger.appendChild(element('span', 'harness-effort-val', currentOpt.short));
    effortTrigger.appendChild(element('span', 'harness-effort-caret'));
    effortTrigger.addEventListener('click', (ev) => {
      if (ev && typeof ev.stopPropagation === 'function') { ev.stopPropagation(); }
      if (effortDisabled) { return; }
      effortMenuOpen = !effortMenuOpen;
      if (effortMenuOpen) { closeSlashMenu(); }
      renderToolbar();
    });
    effortWrap.appendChild(effortTrigger);

    let effortMenu = null;
    if (effortMenuOpen && !effortDisabled) {
      effortMenu = element('div', 'harness-effort-menu');
      effortMenu.setAttribute('role', 'listbox');
      effortMenu.setAttribute('aria-label', '选择思考强度');
      effortMenu.appendChild(element('div', 'harness-effort-menu-head', '思考强度'));
      effortMenu.addEventListener('click', (ev) => {
        if (ev && typeof ev.stopPropagation === 'function') { ev.stopPropagation(); }
      });
      for (const opt of effortOptions) {
        const selected = opt.value === currentEffort;
        const optBtn = element('button', `harness-effort-opt${selected ? ' selected' : ''}`);
        optBtn.type = 'button';
        optBtn.setAttribute('role', 'option');
        optBtn.setAttribute('aria-selected', String(selected));
        const optCopy = element('span', 'harness-effort-opt-copy');
        optCopy.appendChild(element('span', '', opt.label));
        optCopy.appendChild(element('span', 'harness-effort-opt-desc', opt.desc));
        optBtn.appendChild(optCopy);
        if (selected) {
          optBtn.appendChild(element('span', 'harness-effort-opt-check', '✓'));
        }
        optBtn.addEventListener('click', (ev) => {
          if (ev && typeof ev.stopPropagation === 'function') { ev.stopPropagation(); }
          session().reasoningEffort = opt.value;
          effortSelect.value = opt.value;
          effortMenuOpen = false;
          saveSession(ctx, session()).catch(() => {});
          renderToolbar();
        });
        effortMenu.appendChild(optBtn);
      }
      effortWrap.appendChild(effortMenu);
    }
    dom.toolbar.appendChild(effortWrap);
    if (effortMenu && container && typeof effortMenu.getBoundingClientRect === 'function' && typeof container.getBoundingClientRect === 'function') {
      try {
        const menuRect = effortMenu.getBoundingClientRect();
        const rootRect = container.getBoundingClientRect();
        if (menuRect.right > rootRect.right - 6 && effortMenu.classList) {
          effortMenu.classList.add('align-right');
        }
      } catch (_err) {}
    }
    dom.toolbar.appendChild(button('余额 / 配额', quotaOpen ? 'active' : '', () => {
      effortMenuOpen = false;
      quotaOpen = !quotaOpen;
      refresh();
      if (quotaOpen) { fetchQuota(); }
    }, !status || !status.configured));
    dom.toolbarMessage.textContent = [toolbarError, historyNotice(ctx)].filter(Boolean).join('\n');
    dom.sendButton.textContent = busy ? '停止' : '发送';
    dom.sendButton.className = busy ? 'harness-btn danger' : 'harness-btn primary';
    dom.sendButton.disabled = !busy && (switching || saving || historyWorking || !status || !status.configured);
    dom.quotaPanel.replaceChildren();
    if (!quotaOpen) { return; }
    if (quotaLoading) { dom.quotaPanel.appendChild(element('p', '', '正在查询余额 / 配额…')); }
    else if (quotaError) { dom.quotaPanel.appendChild(element('p', 'harness-toolbar-error', quotaError)); }
    else if (quota && quota.supported) {
      dom.quotaPanel.appendChild(element('p', 'harness-quota-title', quota.provider));
      for (const window of quota.windows || []) {
        const amount = typeof window.remainingValue === 'number'
          ? `${window.unit || ''} ${window.remainingValue.toFixed(4)}`
          : `剩余 ${Math.max(0, 100 - window.usedPercent).toFixed(1)}%`;
        dom.quotaPanel.appendChild(element('p', '', `${window.label}：${amount}`));
        if (typeof window.usedPercent === 'number') {
          const progress = element('progress');
          progress.max = 100;
          progress.value = Math.max(0, 100 - window.usedPercent);
          progress.setAttribute('aria-label', `${window.label}剩余`);
          dom.quotaPanel.appendChild(progress);
        }
        if (window.resetAt) {
          dom.quotaPanel.appendChild(element('p', '', `重置：${new Date(window.resetAt).toLocaleString()}`));
        }
      }
      dom.quotaPanel.appendChild(element('p', '', `更新：${new Date(quota.updatedAt).toLocaleTimeString()} · 查询缓存 60 秒`));
    } else if (quota) {
      dom.quotaPanel.appendChild(element('p', '', '此服务暂不支持余额查询。支持 DeepSeek、OpenRouter，以及 GLM / Kimi / MiniMax Coding Plan 官方地址。'));
    } else {
      dom.quotaPanel.appendChild(element('p', '', '点击刷新查询当前服务的余额 / 配额。'));
    }
    const quotaFoot = element('div', 'harness-quota-foot');
    quotaFoot.appendChild(button('刷新', '', () => fetchQuota(true), quotaLoading || switching || saving));
    dom.quotaPanel.appendChild(quotaFoot);
  }

  async function fetchModels() {
    if (loadingModels || busy || switching || saving) { return; }
    loadingModels = true;
    modelsError = '';
    const revision = bindingRevision;
    refresh();
    try {
      if (typeof ctx.ai.models !== 'function') { throw new Error('请更新知萤宿主以获取模型列表；也可在设置中填写常用模型'); }
      const models = await ctx.ai.models();
      if (revision !== bindingRevision) { return; }
      const names = modelNames(models);
      if (names.length === 0) { throw new Error('服务未返回模型，可在设置中手动填写常用模型'); }
      await rememberModels([...currentModels(), ...names]);
    } catch (failure) {
      if (revision === bindingRevision) { modelsError = errorText(failure); }
    } finally { loadingModels = false; refresh(); }
  }

  async function switchModel(model) {
    if (busy || switching || saving || !status || model === status.model) { return; }
    switching = true;
    toolbarError = '';
    modelsError = '';
    refresh();
    try {
      bindingChanged(await ctx.ai.configure({ model }));
      await reloadProfiles();
      if (quotaOpen) { fetchQuota(); }
    } catch (failure) {
      if (showModels) { modelsError = errorText(failure); }
      else { toolbarError = errorText(failure); }
    }
    finally { switching = false; refresh(); }
  }

  async function fetchQuota(force) {
    if (quotaLoading || !status || !status.configured) { return; }
    quotaLoading = true;
    quotaError = '';
    const revision = bindingRevision;
    refresh();
    try {
      if (typeof ctx.ai.balance !== 'function') { throw new Error('请更新知萤宿主以支持余额查询'); }
      const result = await ctx.ai.balance({ force: force === true });
      if (revision === bindingRevision) { quota = result; }
    } catch (failure) { if (revision === bindingRevision) { quotaError = errorText(failure); } }
    finally { if (revision === bindingRevision) { quotaLoading = false; refresh(); } }
  }

  function renderHistoryRows(list) {
    list.replaceChildren();
    const query = historyQuery.trim().toLowerCase();
    const entries = historyEntries.filter(entry => `${entry.title} ${entry.preview}`.toLowerCase().includes(query));
    if (!entries.length) {
      list.appendChild(element('p', 'harness-history-empty', historyWorking ? '正在读取…' : query ? '没有匹配的对话' : '发送消息后会自动保存，也会保留有内容的草稿。'));
    }
    for (const entry of entries) {
      const row = element('div', `harness-history-row${entry.current ? ' selected' : ''}`);
      const choice = element('button', 'harness-history-choice');
      choice.type = 'button';
      choice.disabled = historyWorking;
      choice.setAttribute('aria-label', `打开对话 ${entry.title}`);
      if (entry.current) { choice.setAttribute('aria-current', 'true'); }
      choice.appendChild(element('b', '', `${entry.current ? '当前 · ' : ''}${entry.title}`));
      choice.appendChild(element('span', 'harness-history-preview', `${entry.draft ? '有草稿 · ' : ''}${entry.preview}`));
      const date = new Date(entry.updatedAt).toLocaleString();
      choice.appendChild(element('span', 'harness-history-meta', `${date}${entry.model ? ` · ${entry.model}` : ''}${entry.trimmed ? ' · 部分内容已压缩' : ''}`));
      choice.addEventListener('click', () => resumeHistory(entry.id));
      row.appendChild(choice);
      const remove = button('删除', '', () => {
        historyRemovalId = entry.id; settingsDirty = true; refresh();
      }, historyWorking);
      remove.setAttribute('aria-label', `删除对话 ${entry.title}`);
      row.appendChild(remove);
      list.appendChild(row);
    }
  }

  function renderHistory() {
    const overlay = element('div', 'harness-overlay');
    const panel = element('div', 'harness-settings harness-models harness-history');
    panel.setAttribute('role', 'dialog');
    panel.setAttribute('aria-label', '对话历史');
    const head = element('div', 'harness-models-head');
    head.appendChild(element('h3', '', '对话历史'));
    head.appendChild(button('关闭', '', () => { showHistory = false; settingsDirty = true; refresh(); }));
    panel.appendChild(head);
    const search = element('input', 'harness-history-search');
    search.type = 'search'; search.placeholder = '搜索对话'; search.value = historyQuery;
    search.setAttribute('aria-label', '搜索对话');
    panel.appendChild(search);
    const actions = element('div', 'harness-models-actions');
    actions.appendChild(button('新建对话', 'primary', () => resetSession(), historyWorking));
    panel.appendChild(actions);
    if (historyError) { panel.appendChild(element('div', 'harness-settings-error', historyError)); }
    const deleting = historyEntries.find(entry => entry.id === historyRemovalId);
    if (deleting) {
      const confirmation = element('div', 'harness-remove-confirm');
      confirmation.appendChild(element('p', '', `删除对话「${deleting.title}」？此操作不可恢复。`));
      const confirmActions = element('div', 'harness-confirm-actions');
      confirmActions.appendChild(button('取消删除', '', () => { historyRemovalId = ''; settingsDirty = true; refresh(); }, historyWorking));
      confirmActions.appendChild(button('确认删除对话', 'danger', () => removeHistory(deleting.id), historyWorking));
      confirmation.appendChild(confirmActions);
      panel.appendChild(confirmation);
    }
    const list = element('div', 'harness-history-list');
    list.setAttribute('aria-label', '已保存的对话');
    search.addEventListener('input', () => { historyQuery = search.value; renderHistoryRows(list); });
    renderHistoryRows(list);
    panel.appendChild(list);
    panel.appendChild(element('p', 'harness-models-tip', '本地最多保留 20 段对话；长对话保留最近内容，空间不足时清理最早历史。恢复后使用输入栏当前模型继续。'));
    overlay.appendChild(panel);
    return overlay;
  }

  function renderModels() {
    const overlay = element('div', 'harness-overlay');
    const panel = element('div', 'harness-settings harness-models');
    panel.setAttribute('role', 'dialog');
    panel.setAttribute('aria-label', '模型管理');
    const head = element('div', 'harness-models-head');
    head.appendChild(element('h3', '', '模型'));
    head.appendChild(button('关闭', '', () => closeModels()));
    panel.appendChild(head);
    const servicesHead = element('div', 'harness-services-head');
    servicesHead.appendChild(element('b', '', '服务商'));
    servicesHead.appendChild(button(checkingProfiles ? '正在检查…' : '添加服务商', '', () => openAddProfile(),
      busy || switching || saving || checkingProfiles));
    panel.appendChild(servicesHead);
    const services = element('div', 'harness-services-list');
    services.setAttribute('aria-label', '已保存的服务商');
    for (const profile of profiles) {
      const selected = status && profile.profileId === status.profileId;
      const row = element('div', `harness-service-row${selected ? ' selected' : ''}`);
      const choice = element('button', 'harness-service-choice');
      choice.type = 'button';
      choice.disabled = busy || switching || saving;
      choice.setAttribute('aria-label', `使用服务商 ${profileName(profile)}`);
      choice.setAttribute('aria-pressed', String(!!selected));
      choice.appendChild(element('b', '', profileName(profile)));
      const credSuffix = profile.needsApiKey ? ' · 需补填 Key'
        : (profile.credentialSource === 'env' ? ' · env' : '');
      choice.appendChild(element('span', '', `${selected ? '当前使用 · ' : ''}${profile.model}${credSuffix}`));
      choice.addEventListener('click', () => selectProfile(profile.profileId));
      row.appendChild(choice);
      row.appendChild(button('编辑', '', () => openSettings(profile.profileId), busy || switching || saving));
      const remove = button('删除', '', () => { pendingRemovalId = profile.profileId; refresh(); }, busy || switching || saving);
      remove.setAttribute('aria-label', `删除服务商 ${profileName(profile)}`);
      row.appendChild(remove);
      services.appendChild(row);
    }
    if (profiles.length) { panel.appendChild(services); }
    const removing = profiles.find((profile) => profile.profileId === pendingRemovalId);
    if (removing) {
      const confirmation = element('div', 'harness-remove-confirm');
      confirmation.appendChild(element('p', '', `删除「${profileName(removing)}」及保存的 API Key？`));
      const confirmActions = element('div', 'harness-confirm-actions');
      confirmActions.appendChild(button('取消删除', '', () => { pendingRemovalId = ''; refresh(); }, saving));
      confirmActions.appendChild(button('确认删除', 'danger', () => removeProfile(removing.profileId), saving));
      confirmation.appendChild(confirmActions);
      panel.appendChild(confirmation);
    }
    const service = element('div', 'harness-models-service');
    service.appendChild(element('b', '', status && status.configured ? currentService() : '尚未绑定模型服务'));
    if (status && status.configured) {
      service.appendChild(element('p', 'harness-service-protocol', status.provider === 'anthropic-compatible' ? 'Anthropic 兼容接口' : 'OpenAI 兼容接口'));
      service.appendChild(element('p', '', status.baseUrl));
      service.appendChild(element('p', 'harness-service-model', `当前使用 · ${status.model}`));
      if (status.credentialSource === 'env' && status.credentialRef) {
        service.appendChild(element('p', 'harness-service-protocol', `凭据 · 环境变量 ${status.credentialRef}`));
      } else if (status.maskedApiKey) {
        service.appendChild(element('p', 'harness-service-protocol', `凭据 · ${status.maskedApiKey}`));
      }
    }
    panel.appendChild(service);
    const actions = element('div', 'harness-models-actions');
    actions.appendChild(button('配置服务', '', () => openSettings(), busy || switching || saving));
    actions.appendChild(button(loadingModels ? '获取中…' : '获取模型', 'primary', () => fetchModels(),
      busy || switching || loadingModels || saving || !status || !status.configured));
    panel.appendChild(actions);
    if (modelsError) { panel.appendChild(element('div', 'harness-settings-error', modelsError)); }
    if (modelsError && !profilesAvailable) {
      panel.appendChild(button('重试读取配置', '', () => openAddProfile(), busy || switching || saving || checkingProfiles));
    }
    const list = element('div', 'harness-models-list');
    list.setAttribute('aria-label', '可用模型');
    if (status && status.configured) {
      for (const model of currentModels()) {
        const selected = model === status.model;
        const row = element('button', `harness-model-option${selected ? ' selected' : ''}`);
        row.type = 'button';
        row.disabled = busy || switching || saving;
        row.setAttribute('aria-label', `切换到 ${model}`);
        row.setAttribute('aria-pressed', String(selected));
        row.appendChild(element('span', '', model));
        row.appendChild(element('span', 'harness-model-badge', selected ? '当前使用' : '切换'));
        row.addEventListener('click', () => switchModel(model));
        list.appendChild(row);
      }
    } else {
      list.appendChild(element('p', '', '先配置模型服务，再获取和选择模型。'));
    }
    panel.appendChild(list);
    panel.appendChild(element('p', 'harness-models-tip', '选择模型用于下一轮对话。也可在配置中手动填写常用模型。'));
    overlay.appendChild(panel);
    return overlay;
  }

  function renderOverlay() {
    if (notePicker) {
      const overlay = element('div', 'harness-overlay');
      const panel = element('div', 'harness-settings');
      panel.setAttribute('role', 'dialog');
      panel.setAttribute('aria-label', '选择指定笔记集合');
      panel.appendChild(element('h3', '', '指定上下文笔记集合'));
      const modal = renderNotePickerModal({
        files: notePicker.files,
        selectedIds: notePicker.selectedIds,
        query: notePicker.query,
        onQueryChange: (q) => { if (notePicker) { notePicker.query = q; } },
        onToggleId: (_id, _checked, nextIds) => { if (notePicker) { notePicker.selectedIds = nextIds; } },
        onClear: () => { if (notePicker) { notePicker.selectedIds = []; } },
        onCancel: () => {
          notePicker = null;
          settingsDirty = true;
          refresh();
        },
        onApply: (nextIds) => {
          notePicker = null;
          const s = session();
          const normalized = normalizeContextState({ scope: SCOPE_NOTES, selectedNoteIds: nextIds });
          s.contextScope = SCOPE_NOTES;
          s.selectedNoteIds = normalized.selectedNoteIds;
          settingsDirty = true;
          saveSession(ctx, s).catch(() => {});
          refreshContext().catch(() => {});
          refresh();
        }
      });
      panel.appendChild(modal.box);
      overlay.appendChild(panel);
      return overlay;
    }
    if (showHistory) { return renderHistory(); }
    if (showModels) { return renderModels(); }
    if (!showSettings) { return null; }
    const overlay = element('div', 'harness-overlay');
    const panel = element('div', 'harness-settings harness-config');
    panel.setAttribute('role', 'dialog');
    panel.setAttribute('aria-label', '模型服务设置');
    panel.appendChild(element('h3', '', addingProfile ? '添加服务商' : '编辑服务商'));
    const editing = addingProfile ? null : (profiles.find((profile) => profile.profileId === editingProfileId) || status);
    panel.appendChild(element('p', '',
      editing && editing.needsApiKey
        ? '当前服务商尚未配置可用凭据，请填写 API Key 或环境变量名（本机地址可免 Key）。'
        : '配置与凭据分离：服务商参数保存在配置中，API Key 保存在宿主隔离存储（或环境变量）中，保存后仅显示脱敏摘要。编辑时留空沿用；更换 Base URL 请重新填写。'));
    const editingCompat = (editing && editing.compat) || {};
    const editingRetry = (editing && editing.retryPolicy) || {};
    const defaultRetryChoice = editingRetry.mode === 'normal'
      ? `normal:${typeof editingRetry.maxRetries === 'number' ? editingRetry.maxRetries : 2}`
      : '';
    const draft = settingsDraft || {
      provider: editing && editing.provider ? editing.provider : 'openai-compatible',
      baseUrl: editing && editing.baseUrl ? editing.baseUrl : '',
      model: editing && editing.model ? editing.model : '',
      apiKey: '',
      quickModels: editing ? currentModels(editing).join(', ') : '',
      serviceName: editing && (editing.name || serviceNames[routeKey(editing)] || serviceNames[legacyRoute(editing)]) || '',
      credentialRef: editing && editing.credentialRef ? editing.credentialRef : '',
      maxTokensField: editingCompat.maxTokensField || '',
      thinkingFormat: editingCompat.thinkingFormat || '',
      supportsDeveloperRole: typeof editingCompat.supportsDeveloperRole === 'boolean'
        ? String(editingCompat.supportsDeveloperRole) : '',
      retryChoice: defaultRetryChoice,
      clearApiKey: false,
      revealKey: false,
      advancedOpen: false
    };
    settingsDraft = draft;
    function track(node, name, event) {
      const labels = {
        serviceName: '服务商名称', provider: '接口类型', baseUrl: 'Base URL',
        model: '模型名称', apiKey: 'API Key', quickModels: '常用模型',
        credentialRef: '凭据环境变量名', maxTokensField: 'Max Tokens 字段',
        supportsDeveloperRole: 'Developer 角色支持', thinkingFormat: 'Thinking 参数格式',
        retryChoice: '请求重试策略'
      };
      node.setAttribute('aria-label', labels[name] || name);
      node.addEventListener(event || 'input', () => {
        draft[name] = node.value;
        if (name === 'apiKey' && node.value.trim()) { draft.clearApiKey = false; }
      });
      node.disabled = saving;
    }

    const nameField = element('div', 'harness-field');
    nameField.appendChild(element('label', '', '服务商名称（可选）'));
    const providerName = element('input');
    providerName.type = 'text';
    providerName.maxLength = 64;
    providerName.value = draft.serviceName || '';
    providerName.placeholder = '自动识别，也可填写中转服务名称';
    track(providerName, 'serviceName');
    nameField.appendChild(providerName);
    panel.appendChild(nameField);

    const providerField = element('div', 'harness-field');
    providerField.appendChild(element('label', '', '接口类型'));
    const provider = element('select');
    const options = [
      { value: 'openai-compatible', label: 'OpenAI 兼容（DeepSeek /v1）' },
      { value: 'anthropic-compatible', label: 'Anthropic 兼容（/v1/messages）' }
    ];
    for (const option of options) {
      const node = element('option', '', option.label);
      node.value = option.value;
      if (draft.provider === option.value) { node.selected = true; }
      provider.appendChild(node);
    }
    providerField.appendChild(provider);
    provider.value = draft.provider;
    track(provider, 'provider', 'change');
    panel.appendChild(providerField);

    const baseField = element('div', 'harness-field');
    baseField.appendChild(element('label', '', 'Base URL'));
    const baseUrl = element('input');
    baseUrl.type = 'url';
    baseUrl.inputMode = 'url';
    baseUrl.setAttribute('inputmode', 'url');
    baseUrl.setAttribute('autocapitalize', 'off');
    baseUrl.value = draft.baseUrl;
    baseUrl.placeholder = 'https://api.deepseek.com';
    baseUrl.maxLength = 8192;
    baseUrl.autocomplete = 'off';
    baseUrl.spellcheck = false;
    track(baseUrl, 'baseUrl');
    baseField.appendChild(baseUrl);
    panel.appendChild(baseField);

    const modelField = element('div', 'harness-field');
    modelField.appendChild(element('label', '', '模型名称'));
    const model = element('input');
    model.type = 'text';
    model.value = draft.model;
    model.placeholder = 'deepseek-chat';
    model.maxLength = 128;
    track(model, 'model');
    modelField.appendChild(model);
    panel.appendChild(modelField);

    const keyField = element('div', 'harness-field');
    keyField.appendChild(element('label', '', 'API Key'));
    const keyRow = element('div', 'harness-key-row');
    const apiKey = element('input');
    apiKey.type = draft.revealKey ? 'text' : 'password';
    apiKey.value = draft.apiKey || '';
    apiKey.placeholder = draft.clearApiKey
      ? '保存时将清除已存 Key'
      : (editing && editing.maskedApiKey ? `${editing.maskedApiKey}（留空保持不变）`
        : (editing && editing.needsApiKey ? '请补填此服务商的 Key'
          : (editing && editing.configured ? '此服务已保存，留空则不修改' : 'sk-…')));
    apiKey.maxLength = 8192;
    apiKey.autocomplete = 'new-password';
    track(apiKey, 'apiKey');
    keyRow.appendChild(apiKey);
    const toggleReveal = button(draft.revealKey ? '隐藏' : '显示', '', () => {
      draft.revealKey = !draft.revealKey;
      settingsDirty = true;
      refresh();
    }, saving);
    toggleReveal.setAttribute('aria-label', draft.revealKey ? '隐藏输入的 API Key' : '显示输入的 API Key');
    keyRow.appendChild(toggleReveal);
    keyField.appendChild(keyRow);
    if (!addingProfile && editing && (draft.clearApiKey || editing.credentialSource || editing.maskedApiKey)) {
      const hintRow = element('div', 'harness-cred-hint');
      if (draft.clearApiKey) {
        hintRow.appendChild(element('span', '', '保存后将移除宿主内保存的 API Key'));
        const undoClear = element('button', 'harness-link-btn', '撤销清除');
        undoClear.type = 'button';
        undoClear.disabled = saving;
        undoClear.addEventListener('click', () => {
          draft.clearApiKey = false;
          settingsDirty = true;
          refresh();
        });
        hintRow.appendChild(undoClear);
      } else {
        const sourceText = editing.credentialSource === 'env'
          ? `环境变量 ${editing.credentialRef || ''}${editing.maskedApiKey ? `（${editing.maskedApiKey}）` : ''}`
          : (editing.maskedApiKey ? `宿主已保存（${editing.maskedApiKey}）` : '已保存');
        hintRow.appendChild(element('span', '', sourceText));
        if (editing.credentialSource === 'store' || (!editing.credentialSource && editing.configured && profilesAvailable)) {
          const clearBtn = element('button', 'harness-link-btn', '清除 Key');
          clearBtn.type = 'button';
          clearBtn.disabled = saving;
          clearBtn.addEventListener('click', () => {
            draft.clearApiKey = true;
            draft.apiKey = '';
            settingsDirty = true;
            refresh();
          });
          hintRow.appendChild(clearBtn);
        }
      }
      keyField.appendChild(hintRow);
    }
    panel.appendChild(keyField);

    const quickField = element('div', 'harness-field');
    quickField.appendChild(element('label', '', '常用模型（逗号分隔，可手动填写）'));
    const quickModels = element('input');
    quickModels.type = 'text';
    quickModels.value = draft.quickModels || '';
    quickModels.placeholder = 'deepseek-chat, deepseek-reasoner';
    track(quickModels, 'quickModels');
    quickField.appendChild(quickModels);
    panel.appendChild(quickField);

    const advanced = element('details', 'harness-advanced');
    if (draft.advancedOpen) { advanced.open = true; }
    advanced.addEventListener('toggle', () => { draft.advancedOpen = !!advanced.open; });
    advanced.appendChild(element('summary', '', '高级选项（凭据环境变量 · 接口兼容 · 重试）'));

    const refField = element('div', 'harness-field');
    refField.appendChild(element('label', '', '凭据环境变量名（credentialRef，可选）'));
    const credentialRef = element('input');
    credentialRef.type = 'text';
    credentialRef.maxLength = 64;
    credentialRef.value = draft.credentialRef || '';
    credentialRef.placeholder = '例如 DEEPSEEK_API_KEY（留空自动生成）';
    track(credentialRef, 'credentialRef');
    refField.appendChild(credentialRef);
    advanced.appendChild(refField);

    const maxTokensFieldWrap = element('div', 'harness-field');
    maxTokensFieldWrap.appendChild(element('label', '', 'Max Tokens 字段兼容'));
    const maxTokensField = element('select');
    for (const opt of [
      { value: '', label: '默认（OpenAI 用 max_tokens）' },
      { value: 'max_tokens', label: '强制 max_tokens' },
      { value: 'max_completion_tokens', label: '使用 max_completion_tokens（o1/o3/o4）' }
    ]) {
      const node = element('option', '', opt.label);
      node.value = opt.value;
      if ((draft.maxTokensField || '') === opt.value) { node.selected = true; }
      maxTokensField.appendChild(node);
    }
    maxTokensField.value = draft.maxTokensField || '';
    track(maxTokensField, 'maxTokensField', 'change');
    maxTokensFieldWrap.appendChild(maxTokensField);
    advanced.appendChild(maxTokensFieldWrap);

    const devRoleWrap = element('div', 'harness-field');
    devRoleWrap.appendChild(element('label', '', 'Developer 角色支持（OpenAI 推理模型）'));
    const supportsDeveloperRole = element('select');
    for (const opt of [
      { value: '', label: '默认（跟随接口约定）' },
      { value: 'true', label: '支持 developer 角色' },
      { value: 'false', label: '强制退回 system 角色' }
    ]) {
      const node = element('option', '', opt.label);
      node.value = opt.value;
      if ((draft.supportsDeveloperRole || '') === opt.value) { node.selected = true; }
      supportsDeveloperRole.appendChild(node);
    }
    supportsDeveloperRole.value = draft.supportsDeveloperRole || '';
    track(supportsDeveloperRole, 'supportsDeveloperRole', 'change');
    devRoleWrap.appendChild(supportsDeveloperRole);
    advanced.appendChild(devRoleWrap);

    const thinkingWrap = element('div', 'harness-field');
    thinkingWrap.appendChild(element('label', '', 'Thinking 参数格式'));
    const thinkingFormat = element('select');
    for (const opt of [
      { value: '', label: '默认（auto）' },
      { value: 'auto', label: 'auto' },
      { value: 'openai', label: 'openai' },
      { value: 'deepseek', label: 'deepseek' },
      { value: 'openrouter', label: 'openrouter' },
      { value: 'zai', label: 'zai' },
      { value: 'qwen', label: 'qwen' },
      { value: 'chat-template', label: 'chat-template' }
    ]) {
      const node = element('option', '', opt.label);
      node.value = opt.value;
      if ((draft.thinkingFormat || '') === opt.value) { node.selected = true; }
      thinkingFormat.appendChild(node);
    }
    thinkingFormat.value = draft.thinkingFormat || '';
    track(thinkingFormat, 'thinkingFormat', 'change');
    thinkingWrap.appendChild(thinkingFormat);
    advanced.appendChild(thinkingWrap);

    const retryWrap = element('div', 'harness-field');
    retryWrap.appendChild(element('label', '', '网络错误自动重试'));
    const retryChoice = element('select');
    for (const opt of [
      { value: '', label: '关闭（默认）' },
      { value: 'normal:2', label: '正常重试（最多 2 次）' },
      { value: 'normal:3', label: '正常重试（最多 3 次）' }
    ]) {
      const node = element('option', '', opt.label);
      node.value = opt.value;
      if ((draft.retryChoice || '') === opt.value) { node.selected = true; }
      retryChoice.appendChild(node);
    }
    retryChoice.value = draft.retryChoice || '';
    track(retryChoice, 'retryChoice', 'change');
    retryWrap.appendChild(retryChoice);
    advanced.appendChild(retryWrap);

    panel.appendChild(advanced);

    if (settingsError.length > 0) {
      panel.appendChild(element('div', 'harness-settings-error', settingsError));
    }

    const actions = element('div', 'harness-settings-actions');
    if (!profilesAvailable && status && status.configured) {
      actions.appendChild(button('清除绑定', '', () => clearBinding(), saving));
    }
    actions.appendChild(button('取消', '', () => {
      showSettings = false;
      showModels = settingsReturnToModels;
      settingsError = '';
      settingsDraft = null;
      settingsDirty = true;
      refresh();
    }, saving));
    actions.appendChild(button(saving ? '保存中…' : (addingProfile ? '保存并使用' : '保存'), 'primary', () => saveSettings({
      provider: provider.value,
      baseUrl: baseUrl.value,
      model: model.value,
      apiKey: apiKey.value,
      quickModels: quickModels.value,
      serviceName: providerName.value,
      credentialRef: credentialRef.value,
      maxTokensField: maxTokensField.value,
      supportsDeveloperRole: supportsDeveloperRole.value,
      thinkingFormat: thinkingFormat.value,
      retryChoice: retryChoice.value,
      clearApiKey: !!draft.clearApiKey,
      revealKey: !!draft.revealKey,
      advancedOpen: !!draft.advancedOpen
    }), saving));
    panel.appendChild(actions);
    overlay.appendChild(panel);
    return overlay;
  }

  function build() {
    container.replaceChildren();
    container.classList.add('harness-root');
    const style = document.createElement('style');
    style.textContent = `${STYLE}\n${CONTEXT_DIFF_STYLE}`;
    container.appendChild(style);
    const header = renderHeader();
    const messages = element('div', 'harness-messages');
    const composerParts = renderComposer();
    container.appendChild(header);
    container.appendChild(messages);
    container.appendChild(composerParts.composer);
    dom = {
      header,
      messages,
      input: composerParts.input,
      scopeSlot: composerParts.scopeSlot,
      composerNode: composerParts.composer,
      toolbar: composerParts.toolbar,
      quotaPanel: composerParts.quotaPanel,
      toolbarMessage: composerParts.toolbarMessage,
      sendButton: composerParts.sendButton,
      slashMenu: composerParts.slashMenu,
      attachBar: composerParts.attachBar,
      root: container
    };
    const overlay = renderOverlay();
    if (overlay) { container.appendChild(overlay); }
    settingsDirty = false;
    renderScopeSlot();
    renderToolbar();
    renderAttachBar();
    renderSlashMenu();
    renderMessages();
  }

  function refresh(forceScroll) {
    if (!container) { return; }
    if (!dom) {
      build();
      return;
    }
    // Keep text inputs and the settings overlay alive across async status/turn events.
    // Replacing them drops ArkWeb's focus, caret and active IME composition.
    const header = renderHeader();
    container.replaceChild(header, dom.header);
    dom.header = header;
    if (settingsDirty || showModels) {
      const oldOverlay = container.querySelector('.harness-overlay');
      if (oldOverlay) { oldOverlay.remove(); }
      const overlay = renderOverlay();
      if (overlay) { container.appendChild(overlay); }
      settingsDirty = false;
    }
    renderScopeSlot();
    renderToolbar();
    renderMessages(forceScroll);
  }

  async function refreshStatus() {
    const revision = bindingRevision;
    try {
      const next = await ctx.ai.status();
      if (revision === bindingRevision && !saving && !switching) { status = next; }
      await reloadProfiles();
    } catch (failure) {
      if (revision === bindingRevision) { error = errorText(failure); }
    }
    refresh();
  }

  function scheduleStreamRender() {
    if (streamRenderTimer) { return; }
    streamRenderTimer = setTimeout(() => {
      streamRenderTimer = null;
      updateStreamingInPlace();
    }, 60);
  }

  function clearStreamDraft() {
    streamingDraft = null;
    if (streamRenderTimer) {
      clearTimeout(streamRenderTimer);
      streamRenderTimer = null;
    }
  }

  function onTurnEvent(event) {
    if (!event) { return; }
    if (event.kind === 'assistant-delta') {
      streamingDraft = {
        text: typeof event.text === 'string' ? event.text : '',
        reasoning: typeof event.reasoning === 'string' ? event.reasoning : '',
        usage: event.usage || null
      };
      pending = streamingDraft.text.length > 0 ? '正在生成…' : '正在思考…';
      scheduleStreamRender();
      return;
    }
    if (event.kind === 'assistant') {
      clearStreamDraft();
    } else if (event.kind === 'status') {
      pending = event.text || '';
    } else if (event.kind === 'tool-start') {
      clearStreamDraft();
      activeTool = {
        name: event.call.name,
        summary: event.call.arguments
      };
    } else if (event.kind === 'tool-end') {
      activeTool = null;
    } else if (event.kind === 'done') {
      clearStreamDraft();
      pending = '';
      activeTool = null;
    }
    refresh();
  }

  async function send(value, extraOptions) {
    const prompt = text(value).trim();
    const attached = extraOptions && Array.isArray(extraOptions.images)
      ? extraOptions.images.slice(0, 4)
      : pendingImages.slice(0, 4);
    if ((prompt.length === 0 && attached.length === 0) || busy || saving || switching || historyWorking) { return; }
    if (!imagesFitRequest(attached)) {
      toolbarError = '图片总大小超出限制，请减少图片或压缩后再发送';
      renderToolbar();
      return;
    }
    effortMenuOpen = false;
    closeSlashMenu();
    busy = true;
    error = '';
    pending = '正在思考…';
    if (draftTimer) { clearTimeout(draftTimer); draftTimer = null; }
    draftDirty = false;
    session().draft = '';
    session().service = currentService();
    session().model = status && status.model || '';
    pendingImages = [];
    renderAttachBar();
    if (dom && dom.input) {
      dom.input.value = '';
      autoResizeInput();
    }
    refresh(true);

    let resolved = null;
    if (settings.enableScopeBar === true) {
      try {
        resolved = await refreshContext();
      } catch (_failure) {
        resolved = null;
      }
    }

    try {
      await runTurn(ctx, session(), prompt, {
        onEvent: onTurnEvent,
        onUpdate: () => refresh(),
        contextResult: resolved && resolved.ok ? resolved : null,
        changesStore: changesStore(),
        images: attached,
        inlineSelection: extraOptions && extraOptions.inlineSelection,
        reasoningEffort: session().reasoningEffort || ''
      });
    } catch (failure) {
      error = errorText(failure);
    } finally {
      clearStreamDraft();
      busy = false;
      pending = '';
      activeTool = null;
      refresh();
    }
  }

  function stop() {
    stopTurn(session(), ctx);
    pending = '正在停止…';
    refresh();
  }

  async function resetSession() {
    if (busy || saving || switching || historyWorking) { return false; }
    let created = false;
    historyWorking = true; historyError = '';
    refresh();
    try {
      await persistCurrent();
      const prevCtx = normalizeSessionContext();
      const next = createSession();
      next.contextScope = prevCtx.scope;
      next.selectedNoteIds = prevCtx.selectedNoteIds;
      ensureSystem(next, buildSystemPrompt(ctx));
      await saveSession(ctx, next, { strict: true });
      setConversation(next);
      notePicker = null;
      effortMenuOpen = false;
      showHistory = false; showModels = false; showSettings = false; settingsDirty = true;
      created = true;
      if (settings.enableScopeBar === true) {
        refreshContext().catch(() => {});
      }
    } catch (failure) { historyError = errorText(failure); error = `新建对话失败：${historyError}`; }
    finally { historyWorking = false; settingsDirty = true; refresh(); }
    return created;
  }

  function trackDraft() {
    if (!dom || !dom.input) { return; }
    session().draft = dom.input.value;
    draftDirty = true;
    if (draftTimer) { clearTimeout(draftTimer); }
    draftTimer = setTimeout(() => { flushDraft().then(() => refresh()).catch(() => refresh()); }, 450);
  }

  async function flushDraft() {
    if (draftTimer) { clearTimeout(draftTimer); draftTimer = null; }
    if (!draftDirty) { return draftSaving; }
    const current = session();
    if (dom && dom.input) { current.draft = dom.input.value; }
    draftDirty = false;
    draftSaving = saveSession(ctx, current, { strict: true }).catch(failure => {
      if (session() === current) { draftDirty = true; }
      throw failure;
    });
    return draftSaving;
  }

  async function persistCurrent() {
    if (draftTimer) { clearTimeout(draftTimer); draftTimer = null; }
    if (dom && dom.input) { session().draft = dom.input.value; }
    draftDirty = false;
    draftSaving = saveSession(ctx, session(), { strict: true });
    try { await draftSaving; }
    catch (failure) { draftDirty = true; throw failure; }
  }

  function setConversation(next) {
    holder.session = next;
    ensureSystem(next, buildSystemPrompt(ctx));
    if (dom && dom.input) {
      dom.input.value = next.draft || '';
      autoResizeInput();
    }
    notePicker = null;
    error = ''; pending = ''; activeTool = null; historyRemovalId = '';
    if (settings.enableScopeBar === true) {
      refreshContext().catch(() => {});
    }
  }

  async function openHistory() {
    if (busy || saving || switching || historyWorking) { return; }
    effortMenuOpen = false;
    showHistory = true; showModels = false; showSettings = false;
    historyQuery = ''; historyError = ''; historyRemovalId = ''; historyWorking = true;
    settingsDirty = true; refresh();
    try { await persistCurrent(); historyEntries = await listConversations(ctx); }
    catch (failure) { historyError = errorText(failure); }
    finally { historyWorking = false; settingsDirty = true; refresh(); }
  }

  async function resumeHistory(id) {
    if (busy || saving || switching || historyWorking) { return; }
    historyWorking = true; historyError = ''; settingsDirty = true; refresh();
    try {
      await persistCurrent();
      const next = await selectConversation(ctx, id);
      setConversation(next);
      showHistory = false;
    } catch (failure) { historyError = errorText(failure); }
    finally { historyWorking = false; settingsDirty = true; refresh(); }
  }

  async function removeHistory(id) {
    if (busy || saving || switching || historyWorking) { return; }
    historyWorking = true; historyError = ''; settingsDirty = true; refresh();
    try {
      await persistCurrent();
      setConversation(await deleteConversation(ctx, id));
      historyEntries = await listConversations(ctx);
    } catch (failure) { historyError = errorText(failure); }
    finally { historyWorking = false; settingsDirty = true; refresh(); }
  }

  function openSettings(profileId) {
    if (busy || saving || switching || historyWorking) { return; }
    effortMenuOpen = false;
    showHistory = false;
    settingsReturnToModels = showModels;
    addingProfile = false;
    editingProfileId = typeof profileId === 'string' ? profileId : (status && status.profileId || '');
    showModels = false;
    settingsDraft = null;
    settingsError = '';
    showSettings = true;
    settingsDirty = true;
    refresh();
    if (!settingsReturnToModels) { refreshStatus().catch(() => {}); }
  }

  async function openAddProfile() {
    if (busy || saving || switching || checkingProfiles) { return; }
    if (!profilesAvailable) {
      checkingProfiles = true;
      modelsError = '';
      refresh();
      await reloadProfiles();
      checkingProfiles = false;
    }
    if (!profilesAvailable) {
      modelsError = profilesError || '服务商配置尚未读取完成，请重试读取配置。';
      refresh();
      return;
    }
    // The user may have closed the manager while the host was being checked.
    if (!showModels) {
      return;
    }
    openSettings();
    addingProfile = true;
    editingProfileId = '';
    settingsDraft = null;
    settingsDirty = true;
    refresh();
  }

  async function selectProfile(profileId) {
    if (busy || saving || switching || !profilesAvailable || status && profileId === status.profileId) { return; }
    switching = true;
    modelsError = '';
    refresh();
    try {
      bindingChanged(await ctx.ai.configure({ action: 'select', profileId }));
      await reloadProfiles();
      if (quotaOpen) { fetchQuota(); }
    } catch (failure) { modelsError = errorText(failure); }
    finally { switching = false; refresh(); }
  }

  async function removeProfile(profileId) {
    if (busy || saving || switching || !profilesAvailable) { return; }
    saving = true;
    modelsError = '';
    refresh();
    try {
      bindingChanged(await ctx.ai.configure({ action: 'remove', profileId }));
      await reloadProfiles();
      if (quotaOpen && status.configured) { fetchQuota(); }
    } catch (failure) { modelsError = errorText(failure); }
    finally { saving = false; refresh(); }
  }

  function openModels() {
    if (busy || saving || switching || historyWorking) { return; }
    effortMenuOpen = false;
    showHistory = false;
    showSettings = false;
    showModels = true;
    settingsDraft = null;
    modelsError = '';
    settingsDirty = true;
    refresh();
    refreshStatus().catch(() => {});
  }

  function closeModels() {
    showModels = false;
    settingsDirty = true;
    refresh();
  }

  async function saveSettings(patch) {
    if (saving || busy || switching) { return; }
    settingsError = '';
    settingsDraft = Object.assign({}, patch);
    const payload = {
      provider: text(patch.provider),
      baseUrl: text(patch.baseUrl).trim(),
      model: text(patch.model).trim()
    };
    const editing = profiles.find((profile) => profile.profileId === editingProfileId) || status;
    if (profilesAvailable) {
      payload.action = addingProfile ? 'create' : 'save';
      if (!addingProfile && editingProfileId) { payload.profileId = editingProfileId; }
      payload.name = text(patch.serviceName).trim();
    }
    if (!payload.baseUrl || !payload.model) {
      settingsError = '请填写完整的 Base URL 和模型名称';
      settingsDirty = true;
      refresh();
      return;
    }
    const rawKey = text(patch.apiKey);
    const trimmedKey = rawKey.trim();
    const keyFailure = rawKey.length > 0 ? apiKeyFailure(rawKey) : null;
    if (keyFailure) {
      settingsError = keyFailure;
      settingsDirty = true;
      refresh();
      return;
    }
    const trimmedRef = text(patch.credentialRef).trim();
    if (trimmedRef && !/^[A-Za-z_][A-Za-z0-9_]*$/.test(trimmedRef)) {
      settingsError = '环境变量名需以字母或下划线开头，仅包含字母、数字和下划线';
      settingsDirty = true;
      refresh();
      return;
    }
    if (trimmedRef) { payload.credentialRef = trimmedRef; }
    else if (editing && editing.credentialRef && profilesAvailable) { payload.credentialRef = ''; }
    const nextCompat = {};
    if (text(patch.maxTokensField).trim()) { nextCompat.maxTokensField = text(patch.maxTokensField).trim(); }
    if (text(patch.thinkingFormat).trim()) { nextCompat.thinkingFormat = text(patch.thinkingFormat).trim(); }
    if (patch.supportsDeveloperRole === 'true' || patch.supportsDeveloperRole === 'false') {
      nextCompat.supportsDeveloperRole = patch.supportsDeveloperRole === 'true';
    }
    if (Object.keys(nextCompat).length > 0) { payload.compat = nextCompat; }
    else if (editing && editing.compat && profilesAvailable) { payload.compat = {}; }
    if (text(patch.retryChoice).startsWith('normal:')) {
      payload.retryPolicy = { mode: 'normal', maxRetries: Number(text(patch.retryChoice).split(':')[1] || 2) };
    } else if (editing && editing.retryPolicy && editing.retryPolicy.mode === 'normal' && profilesAvailable) {
      payload.retryPolicy = { mode: 'off', maxRetries: 0 };
    }
    if (patch.clearApiKey && !trimmedKey) {
      payload.clearApiKey = true;
    } else if (trimmedKey.length > 0) {
      payload.apiKey = trimmedKey;
    } else if (!trimmedRef && !isLoopbackHttpUrl(payload.baseUrl) &&
      (addingProfile || !editing || !editing.configured || editing.needsApiKey)) {
      settingsError = '首次绑定需要填写 API Key';
      settingsDirty = true;
      refresh();
      return;
    }
    saving = true;
    settingsDirty = true;
    refresh();
    try {
      bindingChanged(await ctx.ai.configure(payload));
      const savedProfileId = addingProfile ? status.profileId : editingProfileId;
      await reloadProfiles();
      showSettings = false;
      showModels = settingsReturnToModels;
      modelsError = '';
      settingsDraft = null;
      try {
        const savedProfile = profiles.find((profile) => profile.profileId === savedProfileId);
        // Saving an inactive profile must not write its model list into the active service.
        await rememberService(patch.serviceName, savedProfile);
        await rememberModels([payload.model, ...modelNames(patch.quickModels)], savedProfile);
      }
      catch (failure) { toolbarError = `模型已绑定，常用列表保存失败：${errorText(failure)}`; }
      try { await ctx.ui.notice('模型服务已绑定', 2000); } catch (ignored) { /* notice is optional */ }
    } catch (failure) {
      settingsError = errorText(failure);
    }
    saving = false;
    settingsDirty = true;
    refresh();
    if (!showSettings && quotaOpen && status && status.configured) { fetchQuota(); }
  }

  async function clearBinding() {
    if (saving || busy || switching) { return; }
    settingsError = '';
    saving = true;
    settingsDirty = true;
    refresh();
    try {
      bindingChanged(await ctx.ai.configure({ clear: true }));
      settingsDraft = null;
      showSettings = false;
      showModels = settingsReturnToModels;
      try { await ctx.ui.notice('已清除模型绑定', 2000); } catch (ignored) { /* notice is optional */ }
    } catch (failure) {
      settingsError = errorText(failure);
    }
    saving = false;
    settingsDirty = true;
    refresh();
  }

  async function focusComposerWithSelection() {
    let snippet = '';
    try {
      const ed = ctx.editor && typeof ctx.editor.active === 'function' ? await ctx.editor.active() : null;
      if (ed && typeof ed.content === 'string' && ed.selection) {
        const from = Math.max(0, Number(ed.selection.from) || 0);
        const to = Math.max(from, Math.min(ed.content.length, Number(ed.selection.to) || from));
        if (to > from) { snippet = ed.content.slice(from, to).trim().slice(0, 600); }
      }
    } catch (_err) {
      snippet = '';
    }
    if (dom && dom.input) {
      dom.input.value = snippet ? `关于下面这段内容，请帮我分析：\n> ${snippet.replace(/\n/g, '\n> ')}\n\n我的问题是：` : '';
      autoResizeInput();
      trackDraft();
      dom.input.focus();
    }
  }

  function attachPopoverListeners() {
    detachPopoverListeners();
    if (typeof document === 'undefined' || typeof document.addEventListener !== 'function') { return; }
    docOutsideClick = (ev) => {
      if (!effortMenuOpen) { return; }
      const target = ev && ev.target;
      if (target && typeof target.closest === 'function' && target.closest('.harness-effort-wrap')) { return; }
      effortMenuOpen = false;
      renderToolbar();
    };
    docKeyDown = (ev) => {
      if (effortMenuOpen && ev && ev.key === 'Escape') {
        effortMenuOpen = false;
        renderToolbar();
      }
    };
    document.addEventListener('click', docOutsideClick);
    document.addEventListener('keydown', docKeyDown);
  }

  function detachPopoverListeners() {
    if (typeof document !== 'undefined' && typeof document.removeEventListener === 'function') {
      if (docOutsideClick) { document.removeEventListener('click', docOutsideClick); }
      if (docKeyDown) { document.removeEventListener('keydown', docKeyDown); }
    }
    docOutsideClick = null;
    docKeyDown = null;
  }

  function mount(root) {
    container = root;
    dom = null;
    effortMenuOpen = false;
    detachThemeObservers();
    detachPopoverListeners();
    build();
    syncThemeMode();
    attachThemeObservers();
    attachPopoverListeners();
    autoResizeInput();
    refreshStatus().catch(() => {});
    refreshSkills().catch(() => {});
    if (!holder.changesStore) {
      loadChanges(ctx).then((loaded) => {
        holder.changesStore = loaded;
        refresh();
      }).catch(() => {});
    }
    if (settings.enableScopeBar === true) {
      refreshContext().catch(() => {});
    }
    ctx.storage.get('harness.models.v1').then((stored) => {
      if (stored && typeof stored === 'object' && !Array.isArray(stored) && Object.keys(modelLists).length === 0) {
        const next = {};
        for (const key of Object.keys(stored).slice(-12)) { next[key] = modelNames(stored[key]); }
        modelLists = next;
        refresh();
      }
    }).catch(() => {});
    ctx.storage.get('harness.services.v1').then((stored) => {
      if (stored && typeof stored === 'object' && !Array.isArray(stored) && Object.keys(serviceNames).length === 0) {
        const next = {};
        for (const key of Object.keys(stored).slice(-12)) { next[key] = text(stored[key]).slice(0, 64); }
        serviceNames = next;
        refresh();
      }
    }).catch(() => {});
    if (settings.onMounted) { settings.onMounted(controller); }
  }

  const controller = {
    mount,
    refresh,
    refreshStatus,
    refreshContext,
    scheduleContextRefresh,
    switchScope,
    openCitedNote,
    openNotePicker,
    confirmChange,
    rejectChange,
    undoChange,
    send,
    stop,
    resetSession,
    focusComposerWithSelection,
    refreshSkills,
    openSettings,
    openModels,
    openHistory,
    async dispose() {
      clearStreamDraft();
      effortMenuOpen = false;
      detachThemeObservers();
      detachPopoverListeners();
      if (contextRefreshTimer) { clearTimeout(contextRefreshTimer); contextRefreshTimer = null; }
      if (busy) { stopTurn(session(), ctx); }
      await flushDraft().catch(() => {});
      container = null; dom = null;
    },
    isBusy() { return busy; },
    session() { return session(); },
    notify(message) {
      if (typeof ctx.ui.notice === 'function') {
        ctx.ui.notice(message, 2500).catch(() => {});
      }
    }
  };

  return controller;
}

module.exports = { createViewController, STYLE };
