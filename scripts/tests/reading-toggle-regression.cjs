'use strict';
// Execute the workspace command and editor transition without an ArkUI renderer.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const ts = require(process.env.LEXI_TYPESCRIPT || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript');
const read = name => fs.readFileSync('entry/src/main/ets/' + name + '.ets', 'utf8');
const workspace = read('components/LexiDesktopWorkspace');
const editor = read('components/LexiWorkspaceEditor');
function section(source, from, to) {
  const start = source.indexOf(from);
  const end = source.indexOf(to, start);
  assert.ok(start >= 0 && end > start);
  return source.slice(start, end);
}
const tsCode = [
  read('core/LexiShortcutRouter').replace(/^import .*$/m, '').replace('export class', 'class'),
  'class Workspace {',
  section(workspace, '  private activeEditor(', '  private async extraCommand('),
  section(workspace, '  private async executeCommand(', '  private async openFromPalette('),
  '}',
  'class Editor {',
  section(editor, '  private toggleReadingView(', '  private toggleSourceMode('),
  '}',
  'globalThis.types = { Workspace, Editor, LexiShortcutRouter };'
].join('\n');
const sandbox = { AppStorage: { get: () => 'group' }, PluginCommandRegistry: { isPluginCommand: () => false } };
vm.runInNewContext(ts.transpileModule(tsCode, { compilerOptions: { target: ts.ScriptTarget.ES2021 } }).outputText, sandbox);
const { Workspace, Editor, LexiShortcutRouter: router } = sandbox.types;
const notices = [];
const ui = () => ({ getPromptAction: () => ({ showToast: ({ message }) => notices.push(message) }) });
let finished = 0;
const pane = Object.assign(new Editor(), {
  loaded: true, reading: false, editing: true, folded: true, focusRevision: 0,
  liveController: { finishEditing() { finished++; } }, getUIContext: ui
});
const main = { noteId: 'doc', controller: { ownerId: 'main', toggleReading() { assert.fail('hidden tab'); } } };
const group = { noteId: 'split', controller: { ownerId: 'group', toggleReading: () => pane.toggleReadingView() } };
const work = Object.assign(new Workspace(), {
  extraCommand: async () => false, selectedId: 'doc', tabs: [main], groupTabs: [group],
  activeSection: 1, routeActive: false, routingStack: {}, getUIContext: ui, tr: text => text
});
(async () => {
  await work.executeCommand('reading');
  assert.equal(pane.reading, true);
  assert.equal(pane.folded, false);
  await work.executeCommand('reading');
  assert.equal(pane.reading, false);
  assert.equal(pane.editing, true);
  assert.equal(finished, 2);
  work.routeActive = true;
  let routed = 0;
  const old = () => assert.fail('covered route');
  router.bindReading(work.routingStack, old);
  router.bindReading(work.routingStack, () => routed++);
  router.unbindReading(work.routingStack, old);
  await work.executeCommand('reading');
  assert.equal(routed, 1);
  work.routeActive = false;
  work.tabs = [];
  work.groupTabs = [];
  await work.executeCommand('reading');
  assert.match(notices.at(-1), /笔记/);
  assert.equal(finished, 2);
  console.log('PASS reading toggle: split focus, fold, source restoration, routed editor, missing note');
})().catch(error => { console.error(error); process.exitCode = 1; });
