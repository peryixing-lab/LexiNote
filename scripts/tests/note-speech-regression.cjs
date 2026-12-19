// Exercises the pure read-aloud lifecycle with a stand-in offline TTS engine (API 26.0.0).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.LEXI_TYPESCRIPT || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript');

let supported = true;
let engineFactory;
let uuid = 0;
const cache = new Map();
const timers = new Map();
let timerId = 0;
function later(fn, ms) { const id = ++timerId; timers.set(id, { fn, ms }); return id; }
function clearLater(id) { timers.delete(id); }
global.canIUse = () => supported;

function load(name) {
  if (cache.has(name)) { return cache.get(name); }
  const filename = path.resolve(__dirname, '../../entry/src/main/ets/core/' + name + '.ets');
  const js = ts.transpileModule(fs.readFileSync(filename, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 }
  }).outputText;
  const mod = { exports: {} };
  vm.runInThisContext('(function(require,module,exports,setTimeout,clearTimeout){' + js + '\n})', { filename })(spec => {
    if (spec.startsWith('./')) { return load(spec.slice(2)); }
    if (spec === '@kit.CoreSpeechKit') {
      return { textToSpeech: { createEngine: () => { return engineFactory(); } } };
    }
    if (spec === '@kit.ArkTS') {
      return { util: { generateRandomUUID: () => `abc-123-def-${++uuid}` } };
    }
    throw new Error(spec);
  }, mod, mod.exports, later, clearLater);
  cache.set(name, mod.exports);
  return mod.exports;
}

const { LexiNoteSpeech: Speech } = load('LexiNoteSpeech');
const { MarkdownEngine } = load('MarkdownEngine');

function engine() {
  return {
    listener: undefined,
    speaks: [],
    stopCalls: 0,
    shutdownCalls: 0,
    setListener(listener) { this.listener = listener; },
    speak(text, params) { this.speaks.push({ text, params }); },
    stop() { this.stopCalls++; },
    shutdown() { this.shutdownCalls++; }
  };
}

function reset() {
  Speech.interruptAll();
  supported = true; uuid = 0; engineFactory = async () => engine(); timers.clear();
}

async function started(text = '第一段。第二段。') {
  const speech = new Speech();
  const engineInstance = engine();
  engineFactory = async () => engineInstance;
  const snapshots = [];
  await speech.start(text, snapshot => snapshots.push(snapshot));
  return { speech, engineInstance, snapshots };
}

(async () => {
  reset();
  assert.deepEqual(Speech.chunksOf(''), []);
  const chunks = Speech.chunksOf('第一句。第二句！\n\n第三段？');
  assert.deepEqual(chunks, ['第一句。第二句！', '第三段？']);
  const long = Speech.chunksOf('长'.repeat(6000));
  assert.equal(long.length, 3);
  assert.ok(long.every(chunk => chunk.length <= 2400));
  console.log('PASS read-aloud text is split at sentence boundaries and capped below the TTS request limit');

  const readable = MarkdownEngine.readableText('# 标题\n\n- [ ] 待办事项\n\n![图片](local.png)\n\n```md\ncode only\n```\n\n正文 [链接](https://example.com)。');
  assert.ok(readable.includes('标题'));
  assert.ok(readable.includes('待办事项'));
  assert.ok(readable.includes('正文'));
  assert.ok(!readable.includes('local.png'));
  assert.ok(!readable.includes('code only'));
  assert.ok(!readable.includes('https://'));
  console.log('PASS Markdown narration keeps prose and task text while dropping code, images and raw URLs');

  reset();
  supported = false;
  let snapshots = [];
  await new Speech().start('内容', snapshot => snapshots.push(snapshot));
  assert.equal(snapshots.at(-1).state, 'error');
  assert.equal(snapshots.at(-1).total, 1);
  console.log('PASS devices without the TTS capability fail visibly without creating an engine');

  reset();
  let speech;
  let engineInstance;
  ({ speech, engineInstance, snapshots } = await started('一。\n\n二。\n\n三。'));
  const first = engineInstance.speaks.at(-1);
  assert.match(first.params.requestId, /^[A-Za-z0-9]+$/, 'requestId must contain only letters and digits');
  engineInstance.listener.onStart(first.params.requestId, {});
  assert.equal(snapshots.at(-1).state, 'speaking');
  // Synthesis completion (type=0) must NOT advance chunks or shut down while audio is playing.
  engineInstance.listener.onComplete(first.params.requestId, { type: 0, message: 'synthesis complete' });
  assert.equal(snapshots.at(-1).progress, 0);
  assert.equal(engineInstance.speaks.length, 1);
  assert.equal(engineInstance.shutdownCalls, 0);
  // Playback completion (type=1) advances strictly for the active requestId.
  engineInstance.listener.onComplete(first.params.requestId, { type: 1, message: 'playback complete' });
  assert.equal(snapshots.at(-1).progress, 1);
  assert.equal(engineInstance.speaks.length, 2);
  // Duplicate completion for an earlier chunk is ignored.
  engineInstance.listener.onComplete(first.params.requestId, { type: 1, message: 'stale' });
  assert.equal(snapshots.at(-1).progress, 1);
  assert.equal(engineInstance.speaks.length, 2);
  const second = engineInstance.speaks.at(-1);
  engineInstance.listener.onComplete(second.params.requestId, { type: 0, message: 'synthesis' });
  assert.equal(engineInstance.speaks.length, 2);
  engineInstance.listener.onComplete(second.params.requestId, { type: 1, message: 'playback' });
  assert.equal(engineInstance.speaks.length, 3);
  const third = engineInstance.speaks.at(-1);
  engineInstance.listener.onComplete(third.params.requestId, { type: 0, message: 'synthesis' });
  assert.equal(engineInstance.shutdownCalls, 0);
  engineInstance.listener.onComplete(third.params.requestId, { type: 1, message: 'playback' });
  assert.equal(snapshots.at(-1).state, 'complete');
  assert.equal(engineInstance.shutdownCalls, 1);
  console.log('PASS alphanumeric requestId, synthesis-vs-playback completion and stale callback filtering work in order');

  reset();
  const firstSession = await started('第一窗口内容。');
  const secondSession = await started('第二窗口内容。');
  assert.equal(firstSession.engineInstance.stopCalls, 1);
  assert.equal(firstSession.engineInstance.shutdownCalls, 1);
  assert.equal(firstSession.snapshots.at(-1).state, 'stopped');
  assert.equal(secondSession.snapshots.at(-1).state, 'speaking');
  secondSession.speech.stop();
  console.log('PASS starting a new read-aloud session cleanly stops any prior active session');

  reset();
  Speech.onWindowForeground('EntryAbility');
  Speech.onWindowForeground('DocumentAbility:1');
  ({ speech, engineInstance } = await started());
  Speech.onWindowBackground('DocumentAbility:1');
  assert.equal(engineInstance.stopCalls, 0, 'backgrounding one window while another stays foreground must keep reading');
  Speech.onWindowBackground('EntryAbility');
  assert.equal(engineInstance.stopCalls, 1, 'backgrounding the last foreground window stops reading cleanly');
  console.log('PASS multi-window background tracking only stops speech when no app window remains foreground');

  reset();
  ({ speech, engineInstance, snapshots } = await started('超时测试。'));
  assert.equal(timers.size, 1);
  const timeoutEntry = Array.from(timers.values())[0];
  timeoutEntry.fn();
  assert.equal(snapshots.at(-1).state, 'error');
  assert.equal(engineInstance.shutdownCalls, 1);
  console.log('PASS ready timeout fires if onStart never arrives after speak()');

  reset();
  ({ speech, engineInstance, snapshots } = await started());
  const requestId = engineInstance.speaks.at(-1).params.requestId;
  speech.stop();
  assert.equal(engineInstance.stopCalls, 1);
  assert.equal(engineInstance.shutdownCalls, 1);
  assert.equal(snapshots.at(-1).state, 'stopped');
  const count = snapshots.length;
  engineInstance.listener.onError(requestId, 1, 'late');
  engineInstance.listener.onComplete(requestId, { type: 1, message: 'late' });
  assert.equal(snapshots.length, count);
  console.log('PASS stopping releases the engine and ignores late callbacks');

  reset();
  ({ speech, engineInstance, snapshots } = await started());
  const current = engineInstance.speaks.at(-1).params.requestId;
  engineInstance.listener.onError(current, 1002300005, 'offline');
  assert.equal(snapshots.at(-1).state, 'error');
  assert.equal(engineInstance.shutdownCalls, 1);
  console.log('PASS engine errors stop reading and preserve a visible message');

  reset();
  ({ speech, engineInstance } = await started());
  speech.dispose();
  assert.equal(engineInstance.stopCalls, 1);
  assert.equal(engineInstance.shutdownCalls, 1);
  assert.equal(Speech.chunksOf('   ').length, 0);
  console.log('PASS disposal releases the active engine');
  console.log('10 read-aloud lifecycle regression groups passed (API 26.0.0). Native voice availability still requires a device.');
})().catch(error => { console.error(error); process.exitCode = 1; });
