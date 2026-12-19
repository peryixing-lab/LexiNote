// Batch 1 Firefly Protocol v2 cross-app regression tests:
// 1. Zone-based lossless sync (primary key match, preserve handwritten notes/tags/properties, v1.3 migration)
// 2. Analytics report with 1200x900 chart PNG asset materialization + offline Mermaid pie SVG rendering
// 3. Slash commands (/scan, /ocr) -> LumiKit callback routing -> lexinote://insert back into target note
// 4. Vector PDF export handoff from LexiNote -> LumiKit pdf-protect / pdf-compress with URI permission
// 5. Version contract: LexiNote stays 2.1.0, LumiKit is 2.0.0
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const crypto = require('node:crypto');
const ts = require(process.env.LEXI_TYPESCRIPT || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript');

const lexiNoteRoot = path.resolve(__dirname, '../..');
const lexiNoteCore = path.join(lexiNoteRoot, 'entry/src/main/ets/core');
const lumiKitRepo = [
  path.resolve(__dirname, '../../../../LumiKit'),
  path.resolve(__dirname, '../../../LumiKit')
].find(candidate => fs.existsSync(path.join(candidate, 'entry/src/main/ets/core/EcosystemBridge.ets'))) ||
  path.resolve(__dirname, '../../../../LumiKit');
const lumiKitRoot = path.join(lumiKitRepo, 'entry/src/main/ets');

const files = new Map();
const dirs = new Set();
const handles = new Map();
const notes = new Map();
let saveCalls = 0;
let importedAttachments = [];
const appStorage = new Map();

global.AppStorage = {
  get: k => appStorage.get(k),
  setOrCreate: (k, v) => appStorage.set(k, v)
};

class FakeLocalStorage {
  constructor() { this.values = new Map(); }
  setOrCreate(k, v) { this.values.set(k, v); }
  set(k, v) { this.values.set(k, v); }
  get(k) { return this.values.get(k); }
}

const nativeFs = {
  accessSync: p => files.has(p) || dirs.has(p),
  mkdirSync: p => dirs.add(p),
  statSync: p => {
    const val = files.get(p);
    if (val === undefined) throw new Error('ENOENT: ' + p);
    return { isFile: () => true, size: Buffer.isBuffer(val) ? val.length : Buffer.byteLength(String(val)) };
  },
  lstatSync: p => ({ isFile: () => files.has(p), isSymbolicLink: () => false }),
  readTextSync: p => String(files.get(p) || ''),
  OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4, READ_ONLY: 0, READ_WRITE: 3 },
  openSync(p) { const fd = handles.size + 1; handles.set(fd, p); return { fd }; },
  writeSync(fd, data) { files.set(handles.get(fd), data); },
  fsyncSync() {},
  closeSync() {},
  renameSync(a, b) { files.set(b, files.get(a)); files.delete(a); },
  unlinkSync: p => files.delete(p),
  async open(p) { const fd = handles.size + 1; handles.set(fd, p); return { fd }; },
  async write(fd, data) { files.set(handles.get(fd), data instanceof ArrayBuffer ? Buffer.from(data) : data); },
  async close() {}
};

let vaultsList = [{ id: 'v', name: 'Vault', archived: false }];
let activeVaultId = 'v';

const store = {
  async init() {},
  async getVaults() { return vaultsList.map(v => JSON.parse(JSON.stringify(v))); },
  async getActiveVaultId() { return activeVaultId; },
  async setActiveVaultId(id) { activeVaultId = id; },
  async setActiveProjectId() {},
  async updateScope(_kind, id, name, _fav, archived) {
    const v = vaultsList.find(x => x.id === id);
    if (v) { if (name) v.name = name; if (archived !== undefined) v.archived = archived; }
  },
  async createVault(_context, name, description) {
    const created = { id: 'vault-' + (vaultsList.length + 1), name, description, archived: false };
    vaultsList.push(created);
    activeVaultId = created.id;
    return JSON.parse(JSON.stringify(created));
  },
  async getNotes(v) { return [...notes.values()].filter(n => !v || n.vaultId === v).map(n => JSON.parse(JSON.stringify(n))); },
  async getNoteById(id) { return notes.has(id) ? JSON.parse(JSON.stringify(notes.get(id))) : undefined; },
  async saveNote(_context, n) {
    saveCalls++;
    const saved = JSON.parse(JSON.stringify(n));
    if (!saved.id) saved.id = 'note-' + saveCalls;
    if (typeof saved.trashedAt !== 'number') saved.trashedAt = 0;
    saved.content = loadNoteModule('LexiFrontmatter').LexiFrontmatter.serialize(saved);
    notes.set(saved.id, saved);
    return saved;
  },
  async importAttachmentUriForVault(_context, vaultId, _projectId, _notePath, uri, preferredName) {
    const safeName = (preferredName || path.basename(uri)).replace(/[^A-Za-z0-9._\u4e00-\u9fff-]/g, '_');
    const relPath = `../attachments/${safeName}`;
    importedAttachments.push({ vaultId, uri, preferredName, relPath });
    return relPath;
  }
};

const noteCache = new Map();
function loadNoteModule(name) {
  if (noteCache.has(name)) return noteCache.get(name);
  const source = fs.readFileSync(path.join(lexiNoteCore, name + '.ets'), 'utf8');
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 }
  }).outputText;
  const module = { exports: {} };
  noteCache.set(name, module.exports);
  const req = spec => {
    if (spec === './LexiStorageService') return { LexiStorageService: store };
    if (spec === './LexiPdfExportRenderer') {
      return {
        LexiPdfExportRenderer: {
          async renderToPdfBytes() { return new Uint8Array(Buffer.from('%PDF-1.7\n%mock-vector-pdf\n%%EOF')); }
        }
      };
    }
    if (spec.startsWith('./')) return loadNoteModule(spec.slice(2));
    if (spec === '@kit.ArkTS') {
      return {
        url: { URL: { parseURL: s => new URL(s) } },
        util: {
          generateRandomUUID: () => crypto.randomUUID(),
          TextEncoder: class { encodeInto(t) { return new TextEncoder().encode(t); } },
          Base64Helper: class { encodeToStringSync(b) { return Buffer.from(b).toString('base64'); } }
        }
      };
    }
    if (spec === '@kit.CoreFileKit') {
      return {
        fileIo: nativeFs,
        fileUri: { getUriFromPath: p => 'file://com.lovexjy.lexinote' + p, FileUri: class { constructor(u) { this.path = u; } } },
        picker: { DocumentViewPicker: class { async save() { return []; } } }
      };
    }
    if (spec === '@kit.ShareKit') return { systemShare: {} };
    if (spec === '@kit.AbilityKit') return { wantConstant: { Flags: { FLAG_AUTH_READ_URI_PERMISSION: 1 } } };
    if (spec === '@kit.ArkData' || spec === '@kit.PDFKit') return {};
    throw new Error('Unmocked LexiNote import: ' + spec);
  };
  vm.runInThisContext('(function(require,module,exports,LocalStorage){' + js + '\n})', { filename: name })(req, module, module.exports, FakeLocalStorage);
  noteCache.set(name, module.exports);
  return module.exports;
}

const lumiCache = new Map();
function loadLumiModule(relPath) {
  if (lumiCache.has(relPath)) return lumiCache.get(relPath);
  const fullPath = path.join(lumiKitRoot, relPath);
  const dir = path.dirname(fullPath);
  const source = fs.readFileSync(fullPath, 'utf8');
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 }
  }).outputText;
  const module = { exports: {} };
  lumiCache.set(relPath, module.exports);
  const req = spec => {
    if (spec.startsWith('./') || spec.startsWith('../')) {
      const targetFull = path.resolve(dir, spec + '.ets');
      const targetRel = path.relative(lumiKitRoot, targetFull);
      return loadLumiModule(targetRel);
    }
    if (spec === '@kit.ArkTS') {
      return { util: { TextEncoder: class { encodeInto(t) { return new TextEncoder().encode(t); } } } };
    }
    if (spec === '@kit.CoreFileKit') {
      return { fileIo: nativeFs, picker: {}, fileUri: { getUriFromPath: p => 'file://com.lovexjy.LumiKit' + p } };
    }
    if (spec === '@kit.ShareKit') return { systemShare: {} };
    if (spec === '@kit.ArkData') {
      return {
        uniformTypeDescriptor: {
          UniformDataType: { FILE: 'general.file' },
          getUniformDataTypeByFilenameExtension: ext => ext === '.md' ? 'general.markdown' : ''
        }
      };
    }
    if (spec === '@kit.AbilityKit') return { wantConstant: { Flags: { FLAG_AUTH_READ_URI_PERMISSION: 1 } } };
    throw new Error('Unmocked LumiKit import: ' + spec);
  };
  vm.runInThisContext('(function(require,module,exports){' + js + '\n})', { filename: relPath })(req, module, module.exports);
  lumiCache.set(relPath, module.exports);
  return module.exports;
}

const { LexiEcosystemLink } = loadNoteModule('LexiEcosystemLink');
const { LexiShareCapture } = loadNoteModule('LexiShareCapture');
const { LexiCompletion } = loadNoteModule('LexiCompletion');
const { LexiMermaidSvg } = loadNoteModule('LexiMermaidSvg');
const { LexiExportService } = loadNoteModule('LexiExportService');
const { NoteItem, NoteProperty } = loadNoteModule('LexiModels');

const { EcosystemBridge } = loadLumiModule('core/EcosystemBridge.ets');
const { DataEngine } = loadLumiModule('features/files/DataEngine.ets');
const { InventoryItem, LendingRecord } = loadLumiModule('features/inventory/InventoryModels.ets');
const {
  resolveLaunchRoute,
  buildEcosystemCallback,
  isCallbackActiveForTool,
  extractIncomingFileUris
} = loadLumiModule('core/LaunchRoute.ets');

const context = { filesDir: '/sandbox/files' };

function reset() {
  files.clear();
  dirs.clear();
  handles.clear();
  notes.clear();
  importedAttachments = [];
  appStorage.clear();
  saveCalls = 0;
  vaultsList = [{ id: 'v', name: 'Vault', archived: false }];
  activeVaultId = 'v';
}

const tests = [
  ['Version contract: LexiNote HarmonyOS stays 2.1.0 and LumiKit is 2.0.0', async () => {
    const lexiApp = JSON.parse(fs.readFileSync(path.join(lexiNoteRoot, 'AppScope/app.json5'), 'utf8'));
    const lumiApp = JSON.parse(fs.readFileSync(path.join(lumiKitRepo, 'AppScope/app.json5'), 'utf8'));
    const lumiPkg = JSON.parse(fs.readFileSync(path.join(lumiKitRepo, 'entry/oh-package.json5'), 'utf8'));
    assert.equal(lexiApp.app.versionName, '2.1.0');
    assert.equal(lumiApp.app.versionName, '2.0.0');
    assert.equal(lumiPkg.version, '2.0.0');
  }],

  ['Zone-based lossless sync preserves handwritten notes, wikilinks, tags, and custom properties even after item rename', async () => {
    const item = new InventoryItem();
    item.id = 'item_sony_01';
    item.name = '微单相机';
    item.category = '摄影';
    item.brand = 'Sony';
    item.model = 'A7C2';
    item.price = '13999';
    item.warrantyDate = '2028-05-20';

    const md1 = EcosystemBridge.buildInventoryMarkdown(item, '保修有效', '2026-12-14');
    assert.ok(md1.includes('<!-- lumikit://sync/start -->'));
    assert.ok(md1.includes('<!-- lumikit://sync/end -->'));
    assert.ok(md1.includes('source_key: "lumikit:item:item_sony_01"'));

    const draft1 = LexiShareCapture.draftFromDirectWant({
      uri: 'lexinote://import?source=LumiKit',
      parameters: { lexinoteMarkdownTitle: item.name, lexinoteMarkdownContent: md1, lexinoteSourceApp: 'LumiKit' }
    }, crypto.randomUUID());
    const saved1 = await LexiShareCapture.saveToEcosystemWorkspace(context, draft1, 'LumiKit');

    // Simulate user editing the synced note in LexiNote: adding handwritten review, wikilink, custom tag & property
    const edited = JSON.parse(JSON.stringify(saved1));
    edited.tags.push('年度爱用');
    edited.properties.push(new NoteProperty('my_rating', '5星'));
    edited.content = edited.content.replace(
      '## 个人笔记与双链',
      '## 个人笔记与双链\n\n配合 [[40mm镜头评测]] 拍人像非常轻便，已购入 UV 镜。'
    );
    await store.saveNote(context, edited);

    // User renames item in LumiKit and adds a lending record, then syncs again
    item.name = '索尼 A7C2 机身';
    const loan = new LendingRecord();
    loan.id = 'loan_9';
    loan.borrower = '阿明';
    loan.lentAt = '2026-12-14';
    loan.dueDate = '2026-12-20';
    item.lending = [loan];
    const md2 = EcosystemBridge.buildInventoryMarkdown(item, '保修有效', '2026-12-15');
    const draft2 = LexiShareCapture.draftFromDirectWant({
      uri: 'lexinote://import?source=LumiKit',
      parameters: { lexinoteMarkdownTitle: item.name, lexinoteMarkdownContent: md2, lexinoteSourceApp: 'LumiKit' }
    }, crypto.randomUUID());
    const saved2 = await LexiShareCapture.saveToEcosystemWorkspace(context, draft2, 'LumiKit');

    assert.equal(saved2.id, saved1.id, 'must match existing note by stable item_id / source_key even after rename');
    assert.equal(notes.size, 1, 'must not create duplicate note');
    assert.equal(saved2.title, '索尼 A7C2 机身');
    assert.ok(saved2.content.includes('已借给 阿明'), 'synced zone must be refreshed');
    assert.ok(saved2.content.includes('配合 [[40mm镜头评测]] 拍人像非常轻便'), 'user handwritten note must survive re-sync');
    assert.ok(saved2.tags.includes('年度爱用'), 'user custom tag must be preserved');
    assert.ok(saved2.tags.includes('集萤物品'), 'incoming tag must be present');
    assert.ok(saved2.properties.some(p => p.key === 'my_rating' && p.propValue === '5星'), 'user custom property must be preserved');
  }],

  ['Legacy v1.3 note without sync markers migrates without dropping prior content', async () => {
    const merged = LexiShareCapture.mergeSyncedBody(
      '## 旧档案\n\n这是用户在 1.3 版本自己写的保修维修记录。',
      '<!-- lumikit://sync/start -->\n## 物品核心档案\n新内容\n<!-- lumikit://sync/end -->\n\n## 个人笔记与双链'
    );
    assert.ok(merged.includes('<!-- lumikit://sync/start -->'));
    assert.ok(merged.includes('新内容'));
    assert.ok(merged.includes('这是用户在 1.3 版本自己写的保修维修记录。'));
  }],

  ['Analytics report generates LexiMermaidSvg-compatible pie chart and materializes chart PNG asset', async () => {
    const csv = '部门,月份,预算\n设计,1月,120\n研发,1月,300\n设计,2月,180\n市场,2月,150';
    const table = DataEngine.parseCSV(csv);
    const stats = DataEngine.summary(table, 2);
    const groups = DataEngine.groups(table, 0, 2);

    const md = EcosystemBridge.buildAnalyticsReportMarkdown(
      '季度预算',
      table,
      0,
      2,
      stats,
      groups,
      '2026-12-14',
      'lumikit-asset://analytics-chart',
      true
    );
    assert.ok(md.includes('![分组统计图 · 季度预算](lumikit-asset://analytics-chart)'));
    assert.ok(md.includes('```mermaid'));
    const mermaidMatch = /```mermaid\n([\s\S]*?)\n```/.exec(md);
    assert.ok(mermaidMatch, 'must include mermaid pie block');
    const svg = LexiMermaidSvg.renderSvg(mermaidMatch[1], false);
    assert.ok(svg.startsWith('<svg'), 'LexiMermaidSvg must render valid SVG');
    assert.ok(!svg.includes('未能解析'), 'Mermaid pie must parse cleanly without errors');
    assert.ok(svg.includes('研发'), 'SVG legend must contain group labels');

    const chartMeta = JSON.stringify([{
      placeholder: 'lumikit-asset://analytics-chart',
      uri: 'file://com.lovexjy.LumiKit/data/storage/el2/base/files/季度预算_图表.png',
      fileName: '季度预算_图表.png',
      mime: 'image/png'
    }]);
    const draft = LexiShareCapture.draftFromDirectWant({
      uri: 'lexinote://import?source=LumiKit',
      parameters: {
        lexinoteMarkdownTitle: '数据分析报告 · 季度预算',
        lexinoteMarkdownContent: md,
        lexinoteSourceApp: 'LumiKit',
        lexinoteAssetMeta: chartMeta
      }
    }, crypto.randomUUID());
    assert.equal(draft.assets.length, 1);

    const saved = await LexiShareCapture.saveToEcosystemWorkspace(context, draft, 'LumiKit');
    assert.equal(importedAttachments.length, 1);
    assert.ok(saved.content.includes('![分组统计图 · 季度预算](../attachments/季度预算_图表.png)'));
    assert.ok(!saved.content.includes('lumikit-asset://'));
  }],

  ['Slash commands /scan and /ocr round-trip with LumiKit callback and insert back into target note', async () => {
    const scanCtx = LexiCompletion.context('会议记录\n/扫描', 8, 8);
    assert.equal(scanCtx.kind, 'slash');
    const scanItems = LexiCompletion.candidates(scanCtx, [], 'n1');
    assert.ok(scanItems.some(c => c.id === 'slash-lumikit-scan'));
    assert.equal(LexiCompletion.ecosystemToolForCandidate('slash-lumikit-scan'), 'doc-scan');

    const ocrCtx = LexiCompletion.context('/ocr', 4, 4);
    const ocrItems = LexiCompletion.candidates(ocrCtx, [], 'n1');
    assert.ok(ocrItems.some(c => c.id === 'slash-lumikit-ocr'));
    assert.equal(LexiCompletion.ecosystemToolForCandidate('slash-lumikit-ocr'), 'image-ocr');

    // Create target note in LexiNote
    const target = new NoteItem();
    target.id = 'note_meeting_42';
    target.vaultId = 'v';
    target.title = '项目评审纪要';
    target.content = '## 讨论要点\n\n第一条结论。';
    await store.saveNote(context, target);

    // LexiNote builds launch URI -> LumiKit parses callback
    const launchUri = LexiEcosystemLink.lumiKitToolLaunchUri('doc-scan', target.id, target.title);
    assert.equal(LexiEcosystemLink.isExternalDeepLink(launchUri), true);
    const lumiRoute = resolveLaunchRoute(launchUri, '', '', '');
    assert.equal(lumiRoute.toolId, 'doc-scan');
    const cb = buildEcosystemCallback(lumiRoute);
    assert.ok(cb);
    assert.equal(cb.noteId, 'note_meeting_42');
    assert.equal(cb.noteTitle, '项目评审纪要');
    assert.equal(isCallbackActiveForTool(cb, 'doc-scan'), true);
    assert.equal(isCallbackActiveForTool(cb, 'image-ocr'), true, 'callback should follow scan -> OCR chain');
    assert.equal(isCallbackActiveForTool(cb, 'pdf-protect'), false);

    // LumiKit produces inline scan snippet & sends lexinote://insert Want
    const snippet = EcosystemBridge.buildScanInsertMarkdown(['白板扫描.jpg'], ['lumikit-asset://scan-0'], '关键指标达成 95%');
    const insertWant = {
      uri: `lexinote://insert?source=LumiKit&noteId=${target.id}`,
      parameters: {
        lexinoteInsertAction: 'insert',
        lexinoteInsertNoteId: target.id,
        lexinoteInsertNoteTitle: target.title,
        lexinoteInsertMarkdown: snippet,
        lexinoteSourceApp: 'LumiKit',
        lexinoteAssetMeta: JSON.stringify([{
          placeholder: 'lumikit-asset://scan-0',
          uri: 'file://com.lovexjy.LumiKit/files/白板扫描.jpg',
          fileName: '白板扫描.jpg',
          mime: 'image/jpeg'
        }])
      }
    };
    assert.equal(LexiShareCapture.receiveWantMarkdown(insertWant), true);
    const payload = JSON.parse(appStorage.get('lexiEcosystemInsertIncoming'));
    assert.equal(payload.noteId, target.id);
    assert.equal(payload.assets.length, 1);

    const updated = await LexiShareCapture.applyInsertToStoredNote(context, payload);
    assert.ok(updated);
    assert.ok(updated.content.includes('第一条结论。'));
    assert.ok(updated.content.includes('![白板扫描.jpg](../attachments/白板扫描.jpg)'));
    assert.ok(updated.content.includes('关键指标达成 95%'));
  }],

  ['Vector PDF handoff from LexiNote launches LumiKit pdf-protect with stream URI authorization', async () => {
    const note = new NoteItem();
    note.id = 'note_contract';
    note.title = '合作协议草案';
    note.content = '## 条款\n\n公式：$a^2 + b^2 = c^2$';

    let launchedWant = null;
    const uiCtx = {
      filesDir: '/sandbox/files',
      cacheDir: '/sandbox/cache',
      async startAbility(want) { launchedWant = want; }
    };

    const pdfPath = await LexiExportService.exportPdfToLumiKit(uiCtx, note, 'pdf-protect');
    assert.ok(pdfPath.endsWith('.pdf'));
    assert.ok(files.has(pdfPath), 'PDF bytes must be written to handoff file');
    assert.ok(launchedWant, 'must call startAbility');
    assert.equal(launchedWant.flags, 1, 'must grant FLAG_AUTH_READ_URI_PERMISSION');
    assert.ok(launchedWant.uri.startsWith('lumikit://tool?id=pdf-protect'));

    // Verify LumiKit LaunchRoute resolves both toolId and authorized stream PDF URI
    const route = resolveLaunchRoute(launchedWant.uri, launchedWant.parameters.lumiToolId, '', '');
    assert.equal(route.toolId, 'pdf-protect');
    assert.equal(route.sourceApp, 'lexinote');
    const incomingUris = extractIncomingFileUris(
      launchedWant.parameters['ability.params.stream'],
      launchedWant.parameters.lumiIncomingFileUris,
      undefined
    );
    assert.equal(incomingUris.length, 1);
    assert.ok(incomingUris[0].startsWith('file://com.lovexjy.lexinote/sandbox/files/ecosystem-handoff/'));
  }]
];

(async () => {
  for (const [name, run] of tests) {
    reset();
    await run();
    console.log('PASS ' + name);
  }
  console.log(`${tests.length} Batch 1 ecosystem v2 regression groups passed`);
})().catch(e => {
  console.error(e);
  process.exitCode = 1;
});
