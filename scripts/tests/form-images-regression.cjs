// Exercises card image staging, path containment, symlink rejection and FD lifecycle (API 26.0.0).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.LEXI_TYPESCRIPT || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript');

let copied = [];
let unlinked = [];
let opened = 0;
let closed = 0;
let updates = [];
let snapshots = new Map();
let bindingCalls = 0;
let fileMeta = new Map();
let symlinks = new Set();
const cache = new Map();

const store = {
  async get(key, fallback) { return snapshots.has(key) ? snapshots.get(key) : fallback; },
  getSync(key, fallback) { return snapshots.has(key) ? snapshots.get(key) : fallback; },
  async put(key, value) { snapshots.set(key, value); },
  async flush() {}
};

function addFile(filePath, size = 1024, mtime = 100) {
  fileMeta.set(filePath, { size, mtime });
}

const fakeFs = {
  OpenMode: { READ_ONLY: 1 },
  accessSync(p) { return fileMeta.has(p) || symlinks.has(p) || p === '/sandbox/files/lexiform'; },
  mkdirSync() {},
  statSync(p) {
    const meta = fileMeta.get(p);
    if (!meta) { throw new Error('ENOENT: ' + p); }
    return { size: meta.size, mtime: meta.mtime, isFile: () => true, isSymbolicLink: () => symlinks.has(p) };
  },
  lstatSync(p) {
    if (symlinks.has(p)) { return { size: 0, mtime: 0, isFile: () => false, isSymbolicLink: () => true }; }
    const meta = fileMeta.get(p);
    if (meta) { return { size: meta.size, mtime: meta.mtime, isFile: () => true, isSymbolicLink: () => false }; }
    // Existing directory segment
    return { size: 0, mtime: 0, isFile: () => false, isSymbolicLink: () => false };
  },
  listFileSync(dir) {
    const prefix = dir.endsWith('/') ? dir : `${dir}/`;
    const names = [];
    for (const p of fileMeta.keys()) {
      if (p.startsWith(prefix) && !p.substring(prefix.length).includes('/')) {
        names.push(p.substring(prefix.length));
      }
    }
    return names;
  },
  unlinkSync(p) { unlinked.push(p); fileMeta.delete(p); },
  copyFileSync(source, target) {
    const meta = fileMeta.get(source);
    copied.push({ source, target });
    fileMeta.set(target, { size: meta ? meta.size : 1024, mtime: 9999 });
  },
  openSync(p) { opened++; return { fd: 40 + opened, path: p }; },
  closeSync() { closed++; }
};
global.canIUse = () => true;

function load(name) {
  if (cache.has(name)) { return cache.get(name); }
  const filename = path.resolve(__dirname, '../../entry/src/main/ets/core/' + name + '.ets');
  const js = ts.transpileModule(fs.readFileSync(filename, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 }
  }).outputText;
  const mod = { exports: {} };
  vm.runInThisContext('(function(require,module,exports){' + js + '\n})', { filename })(spec => {
    if (spec === './LexiStorageLock') {
      return { LexiStorageLock: { run: async (_context, work) => work() } };
    }
    if (spec.startsWith('./')) { return load(spec.slice(2)); }
    if (spec === '@kit.AbilityKit') { return {}; }
    if (spec === '@kit.ArkData') {
      return { preferences: { removePreferencesFromCacheSync() {}, getPreferences: async () => store, getPreferencesSync: () => store } };
    }
    if (spec === '@kit.FormKit') {
      return {
        formBindingData: {
          createFormBindingData: data => { bindingCalls++; return data; }
        },
        formProvider: {
          getPublishedRunningFormInfos: async () => [{ abilityName: 'LexiFormAbility', formId: 'form-1' }],
          updateForm: async (formId, binding) => { updates.push({ formId, binding }); }
        }
      };
    }
    if (spec === '@kit.PerformanceAnalysisKit') { return { hilog: { warn() {} } }; }
    if (spec === '@kit.CoreFileKit') { return { fileIo: fakeFs }; }
    throw new Error(spec);
  }, mod, mod.exports);
  cache.set(name, mod.exports);
  return mod.exports;
}

const { LexiFormService: Service } = load('LexiFormService');
const { LexiFormData: Data } = load('LexiFormData');
const { NoteItem: Note } = load('LexiModels');
const context = { filesDir: '/sandbox/files', getApplicationContext() { return this; } };

function reset() {
  Service.releaseSyncImages();
  copied = []; unlinked = []; opened = 0; closed = 0; updates = []; snapshots = new Map();
  bindingCalls = 0; fileMeta = new Map(); symlinks = new Set();
}

function reviewNote(id, imageRef, notePath = `/sandbox/files/vaults/vault-one/notes/${id}.md`) {
  const note = new Note(); note.id = id; note.vaultId = 'vault-one'; note.title = '带图回顾';
  note.content = `# 回顾\n![海边](${imageRef})`; note.path = notePath;
  note.createdAt = Date.now() - 86400000; note.updatedAt = Date.now();
  return note;
}

(async () => {
  reset();
  addFile('/sandbox/files/vaults/vault-one/attachments/my beach.png', 1024, 500);
  await Service.sync(context, [reviewNote('cover', '../attachments/my%20beach.png?w=200')], 'vault-one');
  assert.equal(copied.length, 1);
  assert.match(copied[0].target, /^\/sandbox\/files\/lexiform\/cover-[0-9a-f]{8}\.png$/);
  const snapshot = Data.decode(snapshots.get('snapshot'));
  assert.equal(snapshot.imagePath, copied[0].target);
  assert.equal(snapshot.imageAlt, '海边');
  assert.equal(updates.length, 1);
  assert.equal(updates[0].binding.reviewImageKey, 'lexi_card_image');
  assert.equal(bindingCalls, 1);
  assert.equal(opened, closed, 'async sync/update must close the temporary image FD after updateForm');
  console.log('PASS card sync resolves URL-encoded relative image, uses createFormBindingData, and closes FDs');

  // Switching to another note image with the SAME byte size and OLDER mtime must NOT reuse stale cache.
  const firstCover = copied[0].target;
  addFile('/sandbox/files/vaults/vault-one/attachments/mountain.png', 1024, 100);
  await Service.sync(context, [reviewNote('cover2', '../attachments/mountain.png')], 'vault-one');
  assert.equal(copied.length, 2);
  assert.notEqual(copied[1].target, firstCover);
  assert.ok(unlinked.includes(firstCover), 'stale cover file should be cleaned up after switching images');
  console.log('PASS switching to a same-size older image invalidates cover cache and removes stale cover');

  reset();
  addFile('/sandbox/files/vaults/vault-other/attachments/secret.png', 1024, 100);
  await Service.sync(context, [reviewNote('escape', '../../vault-other/attachments/secret.png')], 'vault-one');
  assert.equal(copied.length, 0);
  assert.equal(Data.decode(snapshots.get('snapshot')).imagePath, '');
  assert.equal(updates[0].binding.reviewImageKey, '');
  console.log('PASS vault path traversal is rejected when staging card cover images');

  reset();
  addFile('/sandbox/files/vaults/vault-one/attachments/link.png', 1024, 100);
  symlinks.add('/sandbox/files/vaults/vault-one/attachments/link.png');
  await Service.sync(context, [reviewNote('sym', '../attachments/link.png')], 'vault-one');
  assert.equal(copied.length, 0);
  assert.equal(Data.decode(snapshots.get('snapshot')).imagePath, '');
  console.log('PASS symbolic link image sources are rejected when staging card cover images');

  reset();
  addFile('/sandbox/files/vaults/vault-one/attachments/beach.png', 1024, 200);
  await Service.sync(context, [reviewNote('cover', '../attachments/beach.png')], 'vault-one');
  const readBinding = Service.read(context);
  assert.equal(readBinding.reviewImageKey, 'lexi_card_image');
  assert.ok(opened > closed, 'sync read keeps FD open until FormExtensionAbility releases it');
  Service.releaseSyncImages();
  assert.equal(opened, closed, 'releaseSyncImages closes FDs retained by synchronous onAddForm reads');
  console.log('PASS synchronous onAddForm reads retain FDs safely and releaseSyncImages frees them');

  reset();
  await Service.sync(context, [reviewNote('missing', '../attachments/missing.png')], 'vault-one');
  const noImage = Service.read(context);
  assert.equal(noImage.reviewImageKey, '');
  assert.deepEqual(noImage.formImages, {});
  console.log('PASS a missing source image never advertises a stale card cover');

  reset();
  addFile('/sandbox/files/vaults/vault-one/attachments/beach.png', 1024, 200);
  await Service.sync(context, [reviewNote('cover', '../attachments/beach.png')], 'vault-one');
  await Service.update(context, 'form-1', '已更新');
  assert.equal(updates.at(-1).binding.taskStatus, '已更新');
  assert.equal(opened, closed);
  console.log('PASS card updates apply status text and close FDs after updateForm');
  console.log('7 form image regression groups passed (API 26.0.0). Launcher rendering still requires a device.');
})().catch(error => { console.error(error); process.exitCode = 1; });
