// Shared sandbox for plugin-* regressions.
//
// It transpiles the real .ets sources with the DevEco bundled TypeScript and executes them
// against an in-memory file system, RDB and preferences implementation. Nothing here replaces
// device verification: ArkWeb, ArkUI and real signing still need a device/emulator.
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const crypto = require('node:crypto');
const ts = require(process.env.LEXI_TYPESCRIPT ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript');

const ETS_ROOT = path.resolve(__dirname, '../../../entry/src/main/ets');

function createSandbox() {
  const state = {
    noteRows: new Map(), contentRows: new Map(), linkRows: [], sqlCalls: [], insertCalls: [],
    nativeLocks: new Map(), files: new Map(), values: new Map(), handles: new Map(),
    directories: new Set(), symlinks: new Map(), persistentGrants: new Set(), prefs: new Map(), secretPrefs: new Map(),
    assetStore: new Map(), assetAvailable: true,
    appStorage: new Map(), pickerCalls: [], pickerSelection: async () => [], fixedUuids: [],
    httpRequests: [], httpResponses: [], httpStreamResponses: [], httpDestroyedCount: 0,
    failInsert: undefined, db: undefined
  };

  function fileStat(p) {
    if (!state.files.has(p) && !state.directories.has(p) && !state.symlinks.has(p)) throw new Error('ENOENT ' + p);
    const val = state.files.get(p);
    const byteSize = val === undefined ? 0 : (Buffer.isBuffer(val) || ArrayBuffer.isView(val) || val instanceof ArrayBuffer
      ? Buffer.byteLength(val)
      : Buffer.byteLength(String(val)));
    return {
      size: byteSize, mtime: Date.now() / 1000,
      isDirectory: () => state.directories.has(p),
      isFile: () => state.files.has(p) && !state.symlinks.has(p),
      isSymbolicLink: () => state.symlinks.has(p)
    };
  }

  function listNamesSync(p) {
    const prefix = p + '/';
    return [...new Set([...state.files.keys(), ...state.directories, ...state.symlinks.keys()]
      .filter((x) => x.startsWith(prefix) && x !== p)
      .map((x) => x.slice(prefix.length).split('/')[0]))];
  }

  function removeDirSync(dirPath) {
    const prefix = dirPath + '/';
    state.directories.delete(dirPath);
    for (const d of [...state.directories]) { if (d.startsWith(prefix)) state.directories.delete(d); }
    for (const f of [...state.files.keys()]) { if (f === dirPath || f.startsWith(prefix)) state.files.delete(f); }
    for (const s of [...state.symlinks.keys()]) { if (s === dirPath || s.startsWith(prefix)) state.symlinks.delete(s); }
  }

  const fakeFs = {
    accessSync: (p) => state.files.has(p) || state.directories.has(p) || state.symlinks.has(p),
    mkdirSync(p) {
      const parts = p.split('/');
      for (let i = 1; i <= parts.length; i++) { state.directories.add(parts.slice(0, i).join('/') || '/'); }
    },
    async mkdir(p) { fakeFs.mkdirSync(p); },
    rmdirSync: removeDirSync,
    stat: async (fdOrPath) => typeof fdOrPath === 'number' ? fileStat(state.handles.get(fdOrPath)) : fileStat(fdOrPath),
    lstat: async (fdOrPath) => typeof fdOrPath === 'number' ? fileStat(state.handles.get(fdOrPath)) : fileStat(fdOrPath),
    statSync: fileStat, lstatSync: fileStat,
    readText: async (p) => { const v = state.files.get(p); return Buffer.isBuffer(v) ? v.toString('utf8') : v; },
    readTextSync: (p) => { const v = state.files.get(p); return Buffer.isBuffer(v) ? v.toString('utf8') : v; },
    listFile: async (p) => listNamesSync(p),
    listFileSync: listNamesSync,
    openSync(p, mode) {
      const fd = state.handles.size + 1; state.handles.set(fd, p);
      const isReadOnly = mode === 0;
      if (!isReadOnly && !p.endsWith('/lexinote-mutation.lock')) state.files.set(p, '');
      return {
        fd,
        tryLock() {
          if (state.nativeLocks.has(p)) throw Object.assign(new Error('busy'), { code: 13900034 });
          state.nativeLocks.set(p, fd);
        },
        unlock() { state.nativeLocks.delete(p); }
      };
    },
    async open(p, mode) { return fakeFs.openSync(p, mode); },
    readSync(fd, buffer) {
      const p = state.handles.get(fd);
      const val = state.files.get(p);
      if (val === undefined) return 0;
      const src = Buffer.isBuffer(val) ? val : (val instanceof ArrayBuffer ? Buffer.from(new Uint8Array(val)) : Buffer.from(String(val), 'utf8'));
      const dst = new Uint8Array(buffer);
      const count = Math.min(src.length, dst.byteLength);
      dst.set(src.subarray(0, count));
      return count;
    },
    async read(fd, buffer) { return fakeFs.readSync(fd, buffer); },
    writeSync(fd, data) {
      const p = state.handles.get(fd);
      if (data instanceof ArrayBuffer) {
        const buf = Buffer.from(new Uint8Array(data));
        state.files.set(p, buf);
        return buf.length;
      }
      if (ArrayBuffer.isView(data)) {
        const buf = Buffer.from(data.buffer, data.byteOffset, data.byteLength);
        state.files.set(p, buf);
        return buf.length;
      }
      state.files.set(p, data);
      return Buffer.byteLength(data);
    },
    fsyncSync() {},
    closeSync(file) {
      const fd = typeof file === 'number' ? file : file.fd;
      if (state.nativeLocks.get(state.handles.get(fd)) === fd) state.nativeLocks.delete(state.handles.get(fd));
    },
    async close(file) { fakeFs.closeSync(file); },
    renameSync(from, to) {
      if (state.directories.has(from)) {
        removeDirSync(to);
        const fromPrefix = from + '/';
        fakeFs.mkdirSync(to);
        for (const d of [...state.directories]) {
          if (d.startsWith(fromPrefix)) {
            state.directories.delete(d);
            fakeFs.mkdirSync(to + '/' + d.slice(fromPrefix.length));
          }
        }
        state.directories.delete(from);
        for (const [k, v] of [...state.files.entries()]) {
          if (k.startsWith(fromPrefix)) {
            state.files.delete(k);
            state.files.set(to + '/' + k.slice(fromPrefix.length), v);
          }
        }
        for (const [k, v] of [...state.symlinks.entries()]) {
          if (k.startsWith(fromPrefix)) {
            state.symlinks.delete(k);
            state.symlinks.set(to + '/' + k.slice(fromPrefix.length), v);
          }
        }
        return;
      }
      state.files.set(to, state.files.get(from)); state.files.delete(from);
    },
    unlinkSync(p) { state.files.delete(p); state.symlinks.delete(p); },
    OpenMode: { READ_ONLY: 0, CREATE: 1, WRITE_ONLY: 2, TRUNC: 4, READ_WRITE: 8 }
  };

  const db = {
    version: 0,
    async querySql(sql, args = []) {
      let data = [];
      if (sql.includes('FROM notes_meta')) {
        data = [...state.noteRows.values()]
          .filter((row) => sql.includes('notes_meta.id = ?') ? row.id === args[0] :
            sql.includes('vault_id = ?') ? row.vault_id === args[0] : true)
          .map((row) => [row.metadata_json, (state.contentRows.get(row.id) || {}).content || '']);
      } else {
        const val = state.values.get(args[0]);
        if (val !== undefined) data = [[val]];
      }
      let cursor = -1;
      return {
        goToFirstRow: () => { cursor = 0; return data.length > 0; },
        goToNextRow: () => ++cursor < data.length,
        getString: (i) => data[cursor][i],
        close() {}
      };
    },
    async insert(table, row) {
      await new Promise((resolve) => setTimeout(resolve, 0));
      state.insertCalls.push({ table, row: structuredClone(row) });
      if (table === state.failInsert || (table === 'kv_store' && row.key === state.failInsert)) throw new Error('RDB failure');
      if (table === 'kv_store') state.values.set(row.key, row.value);
      else if (table === 'notes_meta') state.noteRows.set(row.id, structuredClone(row));
      else if (table === 'notes_content') state.contentRows.set(row.id, structuredClone(row));
      else if (table === 'link_index') state.linkRows.push(structuredClone(row));
    },
    async executeSql(sql, args = []) {
      state.sqlCalls.push({ sql, args });
      if (sql === 'DELETE FROM notes_meta') state.noteRows.clear();
      else if (sql === 'DELETE FROM notes_content') state.contentRows.clear();
      else if (sql === 'DELETE FROM link_index') state.linkRows = [];
      else if (sql === 'DELETE FROM link_index WHERE source_id = ?') state.linkRows = state.linkRows.filter((r) => r.source_id !== args[0]);
      else if (sql === 'DELETE FROM kv_store WHERE key = ?') state.values.delete(args[0]);
    },
    async beginTransaction() { state.snapshot = { values: new Map(state.values), noteRows: new Map(state.noteRows), contentRows: new Map(state.contentRows), linkRows: structuredClone(state.linkRows) }; },
    async commit() { state.snapshot = undefined; },
    async rollBack() {
      if (!state.snapshot) return;
      state.values = new Map(state.snapshot.values); state.noteRows = new Map(state.snapshot.noteRows);
      state.contentRows = new Map(state.snapshot.contentRows); state.linkRows = structuredClone(state.snapshot.linkRows);
      state.snapshot = undefined;
    }
  };
  state.db = db;

  const fakePicker = {
    DocumentSelectMode: { FOLDER: 1, FILE: 1 },
    DocumentSelectOptions: class {},
    DocumentViewPicker: class {
      async select(options) { state.pickerCalls.push(options); return state.pickerSelection(options); }
    }
  };
  const fakeFileShare = {
    OperationMode: { READ_MODE: 1, WRITE_MODE: 2, CREATE_MODE: 4, DELETE_MODE: 8, RENAME_MODE: 16 },
    async persistPermission(policies) { for (const p of policies) state.persistentGrants.add(p.uri); },
    async activatePermission(policies) {
      for (const p of policies) if (!state.persistentGrants.has(p.uri)) throw new Error('authorization revoked');
    }
  };
  class FakeFileUri {
    constructor(uri) { this.path = uri.startsWith('file:') ? decodeURIComponent(new URL(uri).pathname) : uri; }
  }

  const kitMocks = {
    '@kit.CoreFileKit': {
      fileIo: fakeFs, picker: fakePicker, fileShare: fakeFileShare,
      Environment: { getUserDocumentDir: () => '/user/Documents' },
      fileUri: { FileUri: FakeFileUri, getUriFromPath: (p) => 'file://docs' + p }
    },
    '@kit.ArkData': {
      relationalStore: { ConflictResolution: { ON_CONFLICT_REPLACE: 1 }, SecurityLevel: { S2: 2 }, getRdbStore: async () => db },
      preferences: {
        removePreferencesFromCacheSync() {},
        getPreferences: async (_ctx, name) => name === 'lexinote_plugin_secrets' ? sandbox.secretSettings : sandbox.settings
      },
      intelligence: {
        ModelVersion: { BASIC_MODEL: 0 },
        async getTextEmbeddingModel(_cfg) {
          return {
            async loadModel() {},
            async releaseModel() {},
            async getEmbedding(texts) {
              state.embeddingCallCount = (state.embeddingCallCount || 0) + 1;
              state.embeddedTextsCount = (state.embeddedTextsCount || 0) + texts.length;
              return texts.map((t) => {
                const vec = new Array(16).fill(0);
                const s = String(t || '').toLowerCase();
                for (let i = 0; i < s.length - 1; i++) {
                  const code = (s.charCodeAt(i) * 31 + s.charCodeAt(i + 1)) % 16;
                  vec[code] += 1;
                }
                vec[0] += 0.01;
                return vec;
              });
            }
          };
        }
      }
    },
    '@kit.ArkTS': {
      util: {
        generateRandomUUID: () => state.fixedUuids.length ? state.fixedUuids.shift() : crypto.randomUUID(),
        TextEncoder: class {
          encodeInto(text) { return new Uint8Array(Buffer.from(String(text || ''), 'utf8')); }
        },
        TextDecoder: class {
          constructor(encoding = 'utf-8') { this.encoding = encoding; }
          static create(encoding = 'utf-8') { return new (class { decodeToString(bytes) { return Buffer.from(bytes).toString('utf8'); } })(); }
          decodeToString(bytes) { return Buffer.from(bytes).toString('utf8'); }
        },
        Base64Helper: class {
          encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); }
          decodeSync(src) {
            const raw = typeof src === 'string' ? src : Buffer.from(src).toString('utf8');
            return new Uint8Array(Buffer.from(raw, 'base64'));
          }
        }
      }
    },
    '@kit.AbilityKit': { common: {}, bundleManager: {}, wantConstant: {} },
    '@kit.BasicServicesKit': {
      pasteboard: { getSystemPasteboard: () => ({ setData: async () => {} }), createData: () => ({}) },
      zlib: {
        async decompressFile(zipPath, extractDir) {
          const raw = state.files.get(zipPath);
          if (!raw) throw new Error('ENOENT ' + zipPath);
          const buf = Buffer.isBuffer(raw) ? raw : Buffer.from(raw);
          const view = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
          let eocd = -1;
          for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65557); i--) {
            if (view.getUint32(i, true) === 0x06054b50 && i + 22 + view.getUint16(i + 20, true) === buf.length) {
              eocd = i; break;
            }
          }
          if (eocd < 0) throw new Error('invalid zip eocd');
          const count = view.getUint16(eocd + 10, true);
          let cursor = view.getUint32(eocd + 16, true);
          fakeFs.mkdirSync(extractDir);
          for (let idx = 0; idx < count; idx++) {
            const comp = view.getUint32(cursor + 20, true);
            const nameLen = view.getUint16(cursor + 28, true);
            const extraLen = view.getUint16(cursor + 30, true);
            const commentLen = view.getUint16(cursor + 32, true);
            const extAttr = view.getUint32(cursor + 38, true);
            const lfh = view.getUint32(cursor + 42, true);
            const name = buf.subarray(cursor + 46, cursor + 46 + nameLen).toString('utf8');
            const lfhNameLen = view.getUint16(lfh + 26, true);
            const lfhExtraLen = view.getUint16(lfh + 28, true);
            const payload = buf.subarray(lfh + 30 + lfhNameLen + lfhExtraLen, lfh + 30 + lfhNameLen + lfhExtraLen + comp);
            const dest = `${extractDir}/${name.replace(/\/+$/, '')}`;
            if (name.endsWith('/')) {
              fakeFs.mkdirSync(dest);
            } else {
              fakeFs.mkdirSync(path.posix.dirname(dest));
              if (((extAttr >>> 16) & 0xF000) === 0xA000) {
                state.symlinks.set(dest, payload.toString('utf8'));
              } else {
                state.files.set(dest, Buffer.from(payload));
              }
            }
            cursor += 46 + nameLen + extraLen + commentLen;
          }
        }
      }
    },
    '@kit.CryptoArchitectureKit': {
      cryptoFramework: {
        CryptoMode: { ENCRYPT_MODE: 0, DECRYPT_MODE: 1 },
        createMd(alg) {
          const hash = crypto.createHash(String(alg || 'SHA256').toLowerCase());
          return {
            updateSync(blob) { hash.update(Buffer.from(blob.data)); },
            digestSync() { return { data: new Uint8Array(hash.digest()) }; }
          };
        },
        createRandom() {
          return {
            generateRandomSync(len) { return { data: new Uint8Array(crypto.randomBytes(len)) }; }
          };
        },
        createKdf(alg) {
          const digest = String(alg || 'PBKDF2|SHA256').split('|')[1]?.toLowerCase() || 'sha256';
          return {
            generateSecretSync(spec) {
              const pwd = typeof spec.password === 'string' ? Buffer.from(spec.password, 'utf8') : Buffer.from(spec.password);
              const derived = crypto.pbkdf2Sync(pwd, Buffer.from(spec.salt), spec.iterations, spec.keySize, digest);
              return { data: new Uint8Array(derived) };
            }
          };
        },
        createSymKeyGenerator(_alg) {
          return {
            convertKeySync(blob) { return { _raw: Buffer.from(blob.data) }; }
          };
        },
        createCipher(_transformation) {
          let mode = 0;
          let keyBuf = null;
          let gcmParams = null;
          return {
            initSync(opMode, symKey, params) {
              mode = opMode;
              keyBuf = symKey._raw;
              gcmParams = params;
            },
            doFinalSync(blob) {
              const iv = Buffer.from(gcmParams.iv.data);
              const aad = gcmParams.aad && gcmParams.aad.data ? Buffer.from(gcmParams.aad.data) : Buffer.alloc(0);
              const input = blob && blob.data ? Buffer.from(blob.data) : Buffer.alloc(0);
              if (mode === 0) {
                const cipher = crypto.createCipheriv('aes-256-gcm', keyBuf, iv);
                if (aad.length > 0) { cipher.setAAD(aad); }
                const enc = Buffer.concat([cipher.update(input), cipher.final()]);
                const tag = cipher.getAuthTag();
                return { data: new Uint8Array(Buffer.concat([enc, tag])) };
              }
              const decipher = crypto.createDecipheriv('aes-256-gcm', keyBuf, iv);
              if (aad.length > 0) { decipher.setAAD(aad); }
              decipher.setAuthTag(Buffer.from(gcmParams.authTag.data));
              const dec = Buffer.concat([decipher.update(input), decipher.final()]);
              return { data: new Uint8Array(dec) };
            }
          };
        }
      }
    },
    '@kit.FormKit': { formBindingData: { createFormBindingData: (data) => data }, formProvider: { getPublishedRunningFormInfos: async () => [] } },
    '@kit.PerformanceAnalysisKit': { hilog: { warn() {}, info() {}, error() {}, debug() {} } },
    '@kit.ArkUI': { promptAction: {}, display: { getDefaultDisplaySync: () => ({ densityPixels: 2 }) }, window: {} },
    '@kit.LocalizationKit': { i18n: { System: { getAppPreferredLanguage: () => 'zh-Hans', getSystemLanguage: () => 'zh-Hans' } } },
    '@kit.InputKit': { KeyCode: {}, inputConsumer: {} },
    '@kit.ArkWeb': { webview: { WebviewController: class {} } },
    '@kit.PDFKit': { pdfService: { PdfDocument: class {}, TextStyle: class {}, FontInfo: class {} } },
    '@kit.AssetStoreKit': {
      asset: {
        Tag: {
          SECRET: 0x30000001,
          ALIAS: 0x30000002,
          ACCESSIBILITY: 0x20000003,
          SYNC_TYPE: 0x20000010,
          RETURN_TYPE: 0x20000040,
          CONFLICT_RESOLUTION: 0x20000044
        },
        Accessibility: { DEVICE_POWERED_ON: 0, DEVICE_FIRST_UNLOCKED: 1, DEVICE_UNLOCKED: 2 },
        SyncType: { NEVER: 0, THIS_DEVICE: 1, TRUSTED_DEVICE: 2 },
        ConflictResolution: { OVERWRITE: 0, THROW_ERROR: 1 },
        ReturnType: { ALL: 0, ATTRIBUTES: 1 },
        addSync(attr) {
          if (!state.assetAvailable) { throw Object.assign(new Error('asset unavailable'), { code: 24000001 }); }
          const alias = Buffer.from(attr.get(0x30000002)).toString('utf8');
          const secret = new Uint8Array(attr.get(0x30000001));
          state.assetStore.set(alias, secret);
        },
        querySync(query) {
          if (!state.assetAvailable) { throw Object.assign(new Error('asset unavailable'), { code: 24000001 }); }
          const alias = Buffer.from(query.get(0x30000002)).toString('utf8');
          if (!state.assetStore.has(alias)) { throw Object.assign(new Error('not found'), { code: 24000002 }); }
          const row = new Map();
          row.set(0x30000002, new Uint8Array(Buffer.from(alias, 'utf8')));
          row.set(0x30000001, new Uint8Array(state.assetStore.get(alias)));
          return [row];
        },
        removeSync(query) {
          if (!state.assetAvailable) { throw Object.assign(new Error('asset unavailable'), { code: 24000001 }); }
          const alias = Buffer.from(query.get(0x30000002)).toString('utf8');
          if (!state.assetStore.has(alias)) { throw Object.assign(new Error('not found'), { code: 24000002 }); }
          state.assetStore.delete(alias);
        }
      }
    },
    '@kit.NetworkKit': {
      http: {
        RequestMethod: { OPTIONS: 'OPTIONS', GET: 'GET', HEAD: 'HEAD', POST: 'POST', PUT: 'PUT', DELETE: 'DELETE' },
        HttpDataType: { STRING: 0, ARRAY_BUFFER: 1 },
        createHttp: () => {
          const listeners = new Map();
          let destroyed = false;
          let abortReject = null;
          return {
            async request(url, options) {
              state.httpRequests.push({ url, options });
              if (typeof state.httpHandler === 'function') {
                const handled = await state.httpHandler(url, options);
                if (handled) {
                  return { responseCode: handled.status || 200, result: handled.body === undefined ? '' : handled.body };
                }
              }
              const next = state.httpResponses.shift();
              if (!next) { throw new Error('no scripted HTTP response'); }
              if (next.throws) { throw new Error(next.throws); }
              return { responseCode: next.status || 200, result: next.body === undefined ? '' : next.body };
            },
            async requestInStream(url, options) {
              state.httpRequests.push({ url, options, stream: true });
              const next = state.httpStreamResponses.shift();
              if (!next) { throw new Error('no scripted HTTP stream response'); }
              if (next.throws) { throw new Error(next.throws); }
              const emitChunk = (raw) => {
                const cb = listeners.get('dataReceive');
                if (!cb || destroyed) { return; }
                const buf = Buffer.isBuffer(raw) ? raw : Buffer.from(String(raw), 'utf8');
                const ab = buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength);
                cb(ab);
              };
              if (next.hangUntilDestroy) {
                return await new Promise((resolve, reject) => {
                  abortReject = () => reject(new Error('request destroyed'));
                  if (Array.isArray(next.chunks)) {
                    for (const ch of next.chunks) { emitChunk(ch); }
                  }
                  if (destroyed) { reject(new Error('request destroyed')); }
                });
              }
              const chunks = Array.isArray(next.chunks) ? next.chunks : (next.body ? [next.body] : []);
              for (const ch of chunks) {
                if (destroyed) { throw new Error('request destroyed'); }
                await new Promise((resolve) => setTimeout(resolve, 0));
                emitChunk(ch);
              }
              return next.status || 200;
            },
            on(type, cb) { listeners.set(type, cb); },
            off(type) { listeners.delete(type); },
            destroy() {
              if (!destroyed) {
                destroyed = true;
                state.httpDestroyedCount += 1;
                if (abortReject) { abortReject(); abortReject = null; }
              }
            }
          };
        }
      }
    }
  };

  const cache = new Map();
  const overrides = new Map();

  function resolveSpec(spec, fromFile) {
    const baseDir = fromFile ? path.posix.dirname(fromFile) : '';
    const joined = path.posix.normalize(path.posix.join(baseDir, spec));
    return joined.replace(/\.ets$/, '');
  }

  function loadFile(id) {
    const key = id.replace(/\.ets$/, '');
    if (overrides.has(key)) return overrides.get(key);
    if (cache.has(key)) return cache.get(key);
    const filename = path.join(ETS_ROOT, key + '.ets');
    const source = fs.readFileSync(filename, 'utf8');
    const js = ts.transpileModule(source, {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 }
    }).outputText;
    const moduleExports = {};
    cache.set(key, moduleExports);
    const req = (spec) => {
      if (kitMocks[spec]) return kitMocks[spec];
      if (spec.startsWith('@kit.')) throw new Error('Unhandled kit import: ' + spec);
      return loadFile(resolveSpec(spec, key + '.ets'));
    };
    vm.runInThisContext('(function(require,module,exports){' + js + '\n})', { filename })(req, { exports: moduleExports }, moduleExports);
    return moduleExports;
  }

  const sandbox = {
    state,
    fakeFs,
    db,
    settings: {
      get: async (k, fallback) => state.prefs.has(k) ? state.prefs.get(k) : fallback,
      put: async (k, v) => state.prefs.set(k, v),
      delete: async (k) => state.prefs.delete(k),
      flush: async () => {}
    },
    secretSettings: {
      get: async (k, fallback) => state.secretPrefs.has(k) ? state.secretPrefs.get(k) : fallback,
      put: async (k, v) => state.secretPrefs.set(k, v),
      delete: async (k) => state.secretPrefs.delete(k),
      flush: async () => {}
    },
    load: loadFile,
    override(id, value) { overrides.set(id.replace(/\.ets$/, ''), value); },
    /** Queues one HTTP result for PluginAiService: `{ status, body }` or `{ throws }`. */
    expectHttp(value) { state.httpResponses.push(value); },
    /** Installs a stateful HTTP handler `(url, options) => { status, body }` for WebDAV tests. */
    onHttp(handler) { state.httpHandler = handler; },
    /** Queues one streaming HTTP result: `{ status, chunks, hangUntilDestroy?, throws? }`. */
    expectHttpStream(value) { state.httpStreamResponses.push(value); },
    contexts: { filesDir: '/sandbox/files', getApplicationContext() { return this; } },
    reset() {
      state.noteRows = new Map(); state.contentRows = new Map(); state.linkRows = [];
      state.sqlCalls = []; state.insertCalls = []; state.nativeLocks = new Map();
      state.files = new Map(); state.values = new Map(); state.handles = new Map();
      state.directories = new Set(); state.symlinks = new Map(); state.persistentGrants = new Set();
      state.prefs = new Map(); state.secretPrefs = new Map(); state.assetStore = new Map(); state.assetAvailable = true;
      state.appStorage = new Map();
      state.pickerCalls = []; state.pickerSelection = async () => []; state.fixedUuids = [];
      state.httpRequests = []; state.httpResponses = []; state.httpStreamResponses = []; state.httpDestroyedCount = 0;
      state.httpHandler = null;
      state.failInsert = undefined; state.snapshot = undefined; db.version = 0;
      cache.clear();
      global.AppStorage = {
        get: (key) => state.appStorage.get(key),
        setOrCreate: (key, value) => state.appStorage.set(key, value)
      };
      global.canIUse = () => true;
      return sandbox;
    }
  };

  // The storage service caches singletons across resets; expose the very object the modules see.
  sandbox.storage = () => loadFile('core/LexiStorageService').LexiStorageService;
  sandbox.prepareStorage = () => {
    const S = sandbox.storage();
    S.store = db; S.appContext = sandbox.contexts; S.notesIndexReady = true;
    S.settings = sandbox.settings; S.pluginSecrets = sandbox.secretSettings; S.initPromise = Promise.resolve();
    S.actionTransaction = false; S.writeQueue = Promise.resolve();
    S.mutationQueue = Promise.resolve(); S.templateQueue = Promise.resolve();
    S.storagePromptNoteId = '';
    return S;
  };
  return sandbox;
}

module.exports = { createSandbox, ETS_ROOT };
