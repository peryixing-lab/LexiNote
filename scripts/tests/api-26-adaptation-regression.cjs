// Static wiring and API 26.0.0 compatibility guard checks. Runtime behavior
// that needs ArkUI, CoreSpeechKit or a real card host is verified on a device.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const root = path.resolve(__dirname, '../..');
function read(relative) { return fs.readFileSync(path.join(root, relative), 'utf8'); }

function walkEts(dir, out = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) { walkEts(full, out); }
    else if (entry.name.endsWith('.ets')) { out.push(full); }
  }
  return out;
}

// 1. Project & build configs must stay pinned to API 26.0.0.
assert.match(read('build-profile.example.json5'), /"targetSdkVersion":\s*"26\.0\.0"/);
assert.match(read('build-profile.example.json5'), /"compatibleSdkVersion":\s*"26\.0\.0"/);
assert.match(read('hvigor/hvigor-config.json5'), /"modelVersion":\s*"26\.0\.0"/);
assert.match(read('oh-package.json5'), /"modelVersion":\s*"26\.0\.0"/);
assert.equal(fs.existsSync(path.join(root, 'entry/src/main/ets/core/LexiApiCompat.ets')), false,
  '26.0.1-only LexiApiCompat should not exist under API 26.0.0');

// 2. No 26.0.1-only APIs may appear anywhere in ArkTS sources.
const forbidden2601 = [
  /apiAvailable\(['"]26\.0\.1['"]\)/,
  /\bcreateFormBindingDataEx\b/,
  /\bisSupportMoreImages\b/,
  /\bpreferDefaultBrowser\b/,
  /\bpreloadPath\b/,
  /\brecyclePagesOnLowMemory\b/,
  /\bonWindowFocusStateChange\b/,
  /\boffWindowFocusStateChange\b/,
  /\bWindowFocusState\b/,
  /\bscrollBarState\b/,
  /\benableBlankScreenMonitor\b/,
  /\bonMonitoredBlankScreen\b/,
  /\bMonitoredBlankScreenEventInfo\b/,
  /\bpayload\.put\(/
];
for (const file of walkEts(path.join(root, 'entry/src/main/ets'))) {
  const source = fs.readFileSync(file, 'utf8');
  for (const pattern of forbidden2601) {
    assert.doesNotMatch(source, pattern, `${path.relative(root, file)} must not use API 26.0.1 symbol ${pattern}`);
  }
}

// 3. Kept API 26.0.0 capabilities remain wired properly.
const entry = read('entry/src/main/ets/entryability/EntryAbility.ets');
const documentAbility = read('entry/src/main/ets/entryability/DocumentAbility.ets');
for (const ability of [entry, documentAbility]) {
  assert.match(ability, /on\('windowEvent', this\.windowEventListener\)/);
  assert.match(ability, /off\('windowEvent', this\.windowEventListener\)/);
  assert.match(ability, /WindowEventType\.WINDOW_ACTIVE/);
  assert.match(ability, /WindowEventType\.WINDOW_INACTIVE/);
  assert.match(ability, /flushRegisteredDrafts\(\)/);
  assert.match(ability, /registerWindow\(/);
  assert.match(ability, /LexiNoteSpeech\.onWindowForeground\(/);
  assert.match(ability, /LexiNoteSpeech\.onWindowBackground\(/);
}

const graph = read('entry/src/main/ets/core/GraphLayout.ets');
const graphTask = read('entry/src/main/ets/core/LexiGraphLayoutTask.ets');
assert.match(graph, /collections\.Map<string, collections\.Array<string>>/);
assert.match(graph, /payload\.set\('nodeIds'/);
assert.doesNotMatch(graph, /JSON\.stringify\(payload\)/);
assert.match(graphTask, /@Concurrent/);
assert.match(graphTask, /collections\.Map<string, collections\.Array<string>>/);
assert.match(graphTask, /collections\.Array\.create<number>/);
assert.match(graphTask, /payload\.get\('nodeIds'\)/);

const links = read('entry/src/main/ets/core/LexiLinkActions.ets');
assert.match(links, /entity\.system\.browsable/);
assert.match(links, /action:\s*'ohos\.want\.action\.viewData',\s*\n\s*uri:\s*uri/);
const desktop = read('entry/src/main/ets/components/LexiDesktopWorkspace.ets');
assert.match(desktop, /LexiLinkActions\.openExternal\(this\.context\(\), target\)/);
const panels = read('entry/src/main/ets/components/LexiEditorPanels.ets');
assert.match(panels, /LexiLinkActions\.openExternal\(context, segment\.target\)/);

const formService = read('entry/src/main/ets/core/LexiFormService.ets');
assert.match(formService, /createFormBindingData\(data\)/);
assert.match(formService, /images\[LexiFormService\.imageKey\]/);
assert.match(formService, /stageImage\(context, snapshot\)/);
assert.match(formService, /handle\.close\(\)/);
const todayCard = read('entry/src/main/ets/lexiform/pages/LexiTodayCard.ets');
assert.match(todayCard, /Image\(`memory:\/\/\$\{this\.cardImageKey\}`\)/);
const quickCard = read('entry/src/main/ets/lexiform/pages/LexiQuickCard.ets');
assert.match(quickCard, /Image\(`memory:\/\/\$\{this\.cardImageKey\}`\)/);

const speech = read('entry/src/main/ets/core/LexiNoteSpeech.ets');
assert.match(speech, /SystemCapability\.AI\.TextToSpeech/);
assert.match(speech, /online: 1/);
assert.match(speech, /response\.type !== 1/);
assert.match(speech, /CHUNK_LIMIT: number = 2400/);

console.log('API 26.0.0 compatibility and wiring checks passed. Device-only behavior remains pending.');
