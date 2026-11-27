'use strict';

/**
 * Regression: JavaScript plugin runtime security boundaries.
 *
 * These tests prove the *explicit* limits of the trusted-code loader: module
 * whitelisting, source validation, plugin-identity binding, manifest validation and the
 * absence of any Obsidian private escape hatch. They do not (and cannot) prove WebView
 * sandboxing — that is provided by ArkWeb, not by JavaScript.
 *
 * Run with:
 *   /Applications/DevEco-Studio.app/Contents/tools/node/bin/node \
 *     scripts/tests/plugin-security-regression.cjs
 */

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const {
  ROOT,
  createRuntime,
  createSuite,
  rejectsWith,
  makeFile
} = require('./lib/js-runtime-harness.cjs');
const { createSandbox } = require('./lib/plugin-sandbox.cjs');

const suite = createSuite('plugin-security-regression');

const IDLE_PLUGIN = `const { definePlugin } = require('@lexinote/sdk');
module.exports = definePlugin({
  async activate(ctx) { globalThis.__securityCtx = ctx; },
  async deactivate() {}
});`;

function expectCode(fn, code, message) {
  let caught = null;
  try {
    fn();
  } catch (error) {
    caught = error;
  }
  assert.ok(caught, message || `expected ${code}`);
  assert.equal(caught.code, code, `${message || ''} (got ${caught.message})`.trim());
  return caught;
}

suite.test('require() rejects fs, electron, child_process and path with E_UNSUPPORTED_MODULE', async () => {
  const handle = createRuntime();
  try {
    const loader = handle.modules.loader;
    const forbidden = ['fs', 'electron', 'child_process', 'path', 'http', 'https', 'node:fs', 'fs/promises'];
    for (const name of forbidden) {
      const error = expectCode(
        () => loader.executeBundle(`require(${JSON.stringify(name)});`, {}),
        'E_UNSUPPORTED_MODULE',
        `require(${name})`
      );
      assert.ok(error.message.startsWith(`E_UNSUPPORTED_MODULE: ${name}`), error.message);
    }
    // A computed module name cannot bypass the whitelist either.
    expectCode(() => loader.executeBundle("require('f' + 's');", {}), 'E_UNSUPPORTED_MODULE', 'computed fs');
    expectCode(() => loader.executeBundle("require('obsidian/../../fs');", {}), 'E_UNSUPPORTED_MODULE', 'traversal');
    expectCode(() => loader.executeBundle("require('./util');", {}), 'E_UNSUPPORTED_MODULE', 'relative id');
  } finally {
    await handle.runtime.unload();
  }
});

suite.test('Obsidian private access cannot reach a filesystem adapter', async () => {
  const handle = createRuntime();
  try {
    const source = `const { Plugin } = require('obsidian');
class PrivateProbe extends Plugin {
  async onload() { globalThis.__privateProbe = this; }
  async onunload() {}
}
module.exports = new PrivateProbe();`;
    const result = await handle.boot({ kind: 'obsidian', sourceCode: source, files: [makeFile('f1', 'a.md')] });
    assert.equal(result.ok, true, result.error);
    const plugin = globalThis.__privateProbe;
    const error = expectCode(() => plugin.app.vault.adapter, 'E_UNSUPPORTED_API', 'vault.adapter');
    assert.ok(error.message.includes('adapter'), error.message);
    assert.equal('plugins' in plugin.app, false, 'app.plugins is not fabricated');
    assert.equal('requestUrl' in plugin.app, false, 'no network helper on app');

    // Accessing the private adapter while the bundle is evaluated must fail the boot
    // with the explicit code, not a generic crash or a silent undefined.
    const evil = `require('obsidian').app.vault.adapter.read('/etc/passwd');`;
    const failed = await handle.boot({ kind: 'obsidian', sourceCode: evil });
    assert.equal(failed.ok, false);
    assert.equal(failed.code, 'E_UNSUPPORTED_API');
    assert.ok(failed.error.startsWith('E_UNSUPPORTED_API: '), failed.error);
  } finally {
    await handle.runtime.unload();
  }
});

suite.test('large UTF-8 source runs while invalid source types are rejected', async () => {
  const handle = createRuntime();
  try {
    const loader = handle.modules.loader;
    const source = `module.exports = 'loaded';/*${'知萤'.repeat(400000)}*/`;
    assert.ok(Buffer.byteLength(source, 'utf8') > 2 * 1024 * 1024);
    assert.equal(loader.executeBundle(source, {}), 'loaded');
    for (const source of [null, undefined, 123, {}]) {
      expectCode(() => loader.executeBundle(source, {}), 'E_INVALID_ARGUMENT', 'invalid source');
    }
  } finally {
    await handle.runtime.unload();
  }
});

suite.test('the bridge rejects a forged pluginId or token before the host sees it', async () => {
  const handle = createRuntime();
  const { runtime, host } = handle;
  try {
    await handle.boot({ sourceCode: IDLE_PLUGIN, files: [makeFile('f1', 'a.md')] });
    const bridge = runtime.__inspect().bridge;
    const context = globalThis.__securityCtx;
    const before = host.calls.length;

    const forged = {
      protocol: 1,
      id: 'forged-1',
      pluginId: 'other.plugin',
      token: 'token-1',
      method: 'vault.readText',
      params: { vaultId: 'vault-1', fileId: 'f1' }
    };
    const pluginError = await rejectsWith(bridge.sendRaw(forged), 'E_PERMISSION_DENIED');
    assert.ok(pluginError.message.includes('other.plugin'), pluginError.message);
    assert.equal(host.calls.length, before, 'a forged request must never reach the host');

    const badToken = Object.assign({}, forged, {
      id: 'forged-2',
      pluginId: 'example.test',
      token: 'stolen-token'
    });
    await rejectsWith(bridge.sendRaw(badToken), 'E_PERMISSION_DENIED');

    const wrongProtocol = Object.assign({}, forged, {
      id: 'forged-3',
      pluginId: 'example.test',
      protocol: 2
    });
    await rejectsWith(bridge.sendRaw(wrongProtocol), 'E_PROTOCOL');

    // The plugin's own identity still works through the low-level helper.
    assert.equal(await bridge.sendRaw({
      protocol: 1,
      id: 'valid-1',
      pluginId: 'example.test',
      token: 'token-1',
      method: 'plugin.ping',
      params: {}
    }), true);

    // Host-side defence in depth: bypassing the bridge with the raw proxy still fails
    // validation in the fake host, and no privileged call is recorded.
    const invalidBefore = host.invalid.length;
    const ack = host.bridge.request(JSON.stringify(forged));
    assert.equal(typeof ack, 'string', 'the fake bridge always returns an ack string');
    assert.ok(host.invalid.length > invalidBefore, 'the host must independently reject a forged plugin id');
    assert.equal(host.calls.length, before + 1, 'only the valid ping is recorded');

    assert.equal(runtime.runCommand('other.plugin:whatever'), false);
    assert.equal(runtime.receiveEvent(JSON.stringify({
      protocol: 1,
      type: 'event',
      pluginId: 'other.plugin',
      event: 'vault.created',
      seq: 1,
      payload: '{}'
    })), false, 'foreign events are dropped');

    // The SDK itself still works after the forged attempts.
    assert.equal(await context.vault.read('a.md'), '');
  } finally {
    await handle.runtime.unload();
  }
});

suite.test('manifest validation rejects unknown capabilities and schema drift', async () => {
  const handle = createRuntime();
  try {
    const loader = handle.modules.loader;
    const schemaPath = path.join(ROOT, 'packages/plugin-contracts/manifest.schema.json');
    const schema = JSON.parse(fs.readFileSync(schemaPath, 'utf8'));

    assert.deepEqual(schema.required.slice().sort(), [
      'apiVersion',
      'format',
      'formatVersion',
      'id',
      'main',
      'name',
      'version'
    ].sort());
    assert.equal(schema.additionalProperties, false);
    assert.equal(schema.properties.id.pattern, loader.ID_PATTERN.source);
    assert.deepEqual(
      schema.properties.capabilities.items.enum.slice().sort(),
      loader.CAPABILITIES.slice().sort(),
      'manifest schema and loader capability enum must not drift'
    );

    const valid = {
      format: 'lexinote-plugin',
      formatVersion: 1,
      id: 'example.hello',
      name: '示例插件',
      version: '1.0.0',
      apiVersion: '1.0',
      main: 'main.js',
      description: 'test',
      author: 'LexiNote',
      capabilities: ['vault.read', 'ui.notice'],
      targets: ['harmonyos'],
      isDesktopOnly: false
    };
    const roundTripped = JSON.parse(JSON.stringify(valid));
    const accepted = loader.validateManifest(roundTripped, 'lexinote');
    assert.equal(accepted.ok, true, accepted.errors.join('; '));
    assert.deepEqual(accepted.manifest, valid);

    const unknown = Object.assign({}, roundTripped, {
      capabilities: ['vault.read', 'fs.read']
    });
    const rejected = loader.validateManifest(unknown, 'lexinote');
    assert.equal(rejected.ok, false);
    assert.ok(rejected.errors.some((item) => item.includes('未知能力 fs.read')), rejected.errors.join('; '));

    const badId = Object.assign({}, roundTripped, { id: 'Bad ID' });
    assert.equal(loader.validateManifest(badId, 'lexinote').ok, false);
    assert.equal(loader.validateManifest(Object.assign({}, roundTripped, { main: '../escape.js' }), 'lexinote').ok, false);
    assert.equal(loader.validateManifest(Object.assign({}, roundTripped, { script: 'evil.js' }), 'lexinote').ok, false);
    assert.equal(loader.validateManifest({ id: 'x' }, 'lexinote').ok, false);
    assert.equal(loader.validateManifest('{not json', 'lexinote').ok, false);

    const obsidian = {
      id: 'obsidian.hello',
      name: 'Obsidian Hello',
      version: '1.0.0',
      minAppVersion: '1.0.0',
      description: 'test',
      author: 'test',
      isDesktopOnly: false
    };
    assert.equal(loader.validateManifest(obsidian, 'obsidian').ok, true);
    assert.equal(loader.validateManifest(Object.assign({}, obsidian, { isDesktopOnly: 'no' }), 'obsidian').ok, false);
    assert.equal(loader.validateManifest(Object.assign({}, obsidian, { capabilities: [] }), 'obsidian').ok, false);
  } finally {
    await handle.runtime.unload();
  }
});

suite.test('malformed host input never throws out of the runtime', async () => {
  const handle = createRuntime();
  const { runtime } = handle;
  try {
    assert.equal((await runtime.boot('{')).ok, false);
    assert.equal((await runtime.boot('{}')).code, 'E_PROTOCOL');
    assert.equal(runtime.receiveResponse('{'), false);
    assert.equal(runtime.receiveResponse('null'), false);
    assert.equal(runtime.receiveEvent('[]'), false);
    assert.equal(runtime.receiveEvent('{}'), false);
    assert.equal(runtime.runCommand(''), false);
    assert.equal(runtime.runCommand('no-colon'), false);
    assert.equal(await runtime.unload(), false);
  } finally {
    await runtime.unload();
  }
});

function buildStoredZip(files) {
  const crcTable = (() => {
    const table = new Int32Array(256);
    for (let i = 0; i < 256; i++) {
      let c = i;
      for (let k = 0; k < 8; k++) c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      table[i] = c;
    }
    return table;
  })();
  const crc32 = (buf) => {
    let crc = -1;
    for (const b of buf) crc = (crc >>> 8) ^ crcTable[(crc ^ b) & 0xFF];
    return (crc ^ -1) >>> 0;
  };
  const locals = [];
  const centrals = [];
  let offset = 0;
  for (const [name, content] of files) {
    const nameBuf = Buffer.from(name, 'utf8');
    const dataBuf = Buffer.from(content, 'utf8');
    const crc = crc32(dataBuf);
    const lh = Buffer.alloc(30);
    lh.writeUInt32LE(0x04034b50, 0);
    lh.writeUInt16LE(20, 4);
    lh.writeUInt16LE(0, 8);
    lh.writeUInt32LE(crc, 14);
    lh.writeUInt32LE(dataBuf.length, 18);
    lh.writeUInt32LE(dataBuf.length, 22);
    lh.writeUInt16LE(nameBuf.length, 26);
    locals.push(lh, nameBuf, dataBuf);
    const ch = Buffer.alloc(46);
    ch.writeUInt32LE(0x02014b50, 0);
    ch.writeUInt16LE(20, 4);
    ch.writeUInt16LE(20, 6);
    ch.writeUInt32LE(crc, 16);
    ch.writeUInt32LE(dataBuf.length, 20);
    ch.writeUInt32LE(dataBuf.length, 24);
    ch.writeUInt16LE(nameBuf.length, 28);
    ch.writeUInt32LE(offset, 42);
    centrals.push(ch, nameBuf);
    offset += lh.length + nameBuf.length + dataBuf.length;
  }
  const cd = Buffer.concat(centrals);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(files.length, 8);
  eocd.writeUInt16LE(files.length, 10);
  eocd.writeUInt32LE(cd.length, 12);
  eocd.writeUInt32LE(offset, 16);
  return Buffer.concat([...locals, cd, eocd]);
}

suite.test('WebView runtime bundle freezes __lexiRuntime and omits __inspect outside Node', async () => {
  const handle = createRuntime();
  try {
    assert.equal(Object.isFrozen(handle.runtime), true, '__lexiRuntime must be frozen');
    assert.throws(() => {
      'use strict';
      handle.runtime.boot = () => {};
    }, TypeError);
  } finally {
    await handle.runtime.unload();
  }

  const bundlePath = path.join(ROOT, 'entry/src/main/resources/rawfile/plugin-runtime/runtime.bundle.js');
  const bundleCode = fs.readFileSync(bundlePath, 'utf8');
  const win = {};
  const ctx = {
    window: win,
    globalThis: undefined,
    console,
    setTimeout,
    clearTimeout,
    Promise,
    TextDecoder,
    TextEncoder,
    document: { createElement: () => ({ style: {}, classList: { add() {} }, setAttribute() {} }), head: { appendChild() {} }, body: { appendChild() {} } }
  };
  ctx.globalThis = ctx;
  ctx.window.document = ctx.document;
  vm.runInNewContext(bundleCode, ctx);
  assert.ok(ctx.__lexiRuntime, 'runtime must attach to WebView globalThis');
  assert.equal(Object.isFrozen(ctx.__lexiRuntime), true, 'WebView __lexiRuntime must be frozen');
  assert.equal(ctx.__lexiRuntime.__inspect, undefined, 'WebView must not expose __inspect');
  assert.equal(ctx.__lexiRuntime.inspect, undefined, 'WebView must not expose inspect');
  assert.throws(() => {
    'use strict';
    ctx.__lexiRuntime = { forged: true };
  }, TypeError, 'WebView __lexiRuntime binding must be non-writable');
});

suite.test('PluginManager.buildBoot omits files, activeFile and editor data without grants or outside vaultScopes', async () => {
  const box = createSandbox();
  box.reset();
  const S = box.prepareStorage();
  const { VaultItem, NoteItem } = box.load('core/LexiModels');
  const { PluginRecord, PluginState, PluginCapability } = box.load('plugin/model/PluginModels');
  const { LexiEditorBridge, PluginEditorHandle } = box.load('plugin/adapters/LexiEditorBridge');
  const bootCaptures = [];
  box.override('plugin/runtime/PluginRuntimeHost', {
    PluginRuntimeController: {
      isReady: () => true,
      state: () => 'ready',
      async boot(boot) { bootCaptures.push(boot); },
      async unload() {},
      async sendEvent() {},
      async runCommand() {},
      reset() {}
    }
  });
  box.override('plugin/runtime/PluginInstallService', {
    PluginInstallService: {
      readManifestJson: async () => JSON.stringify({ id: 'boot.gate' }),
      readSource: async () => 'module.exports = {};',
      readFileText: () => ''
    }
  });
  const { PluginRegistry } = box.load('plugin/core/PluginRegistry');
  const { PluginManager } = box.load('plugin/core/PluginManager');
  const { PluginDataStore } = box.load('plugin/core/PluginDataStore');

  const vaultA = await S.createVault(box.contexts, 'VaultA', '');
  await S.setActiveVaultId(vaultA.id);
  const note = new NoteItem();
  note.id = 'boot-note'; note.vaultId = vaultA.id; note.title = '秘密笔记'; note.content = 'top secret body';
  await S.saveNote(box.contexts, note);

  const handle = new PluginEditorHandle();
  handle.editorId = 'ed-1'; handle.noteId = 'boot-note'; handle.vaultId = vaultA.id;
  handle.getContent = () => 'top secret body'; handle.getBaseContent = () => 'top secret body';
  handle.isVisible = () => true; handle.isFocused = () => true;
  handle.getSelection = () => ({ from: 0, to: 0 });
  LexiEditorBridge.register(handle);

  await PluginManager.init(box.contexts);
  const rec = new PluginRecord();
  rec.id = 'boot.gate'; rec.name = 'Boot Gate'; rec.state = PluginState.INSTALLED_DISABLED;
  rec.requestedCapabilities = [
    PluginCapability.VAULT_READ, PluginCapability.WORKSPACE_VIEWS,
    PluginCapability.EDITOR_READ, PluginCapability.PLUGIN_STORAGE, PluginCapability.UI_VIEWS
  ];
  await PluginRegistry.upsert(rec);
  await PluginDataStore.set('boot.gate', 'plugin-data', '{"token":"owned"}', vaultA.id);
  await PluginManager.grant('boot.gate', PluginCapability.UI_VIEWS);
  await PluginManager.enable('boot.gate');
  assert.equal(bootCaptures.length, 1);
  assert.equal(bootCaptures[0].filesJson, '[]');
  assert.equal(bootCaptures[0].activeFileJson, 'null');
  assert.equal(bootCaptures[0].editorJson, 'null');
  assert.equal(bootCaptures[0].dataJson, '{}');
  assert.equal(bootCaptures[0].settingsJson, 'null');

  await PluginManager.disable('boot.gate');
  await PluginManager.grantAll('boot.gate');
  PluginRegistry.mutable('boot.gate').vaultScopes = ['another-vault-only'];
  await PluginManager.enable('boot.gate');
  assert.equal(bootCaptures.length, 2);
  assert.equal(bootCaptures[1].filesJson, '[]');
  assert.equal(bootCaptures[1].activeFileJson, 'null');
  assert.equal(bootCaptures[1].editorJson, 'null');
});

suite.test('PluginInstallService overwrite resets permissions, vaultScopes and AI credentials on changed bytes', async () => {
  const box = createSandbox();
  box.reset();
  box.prepareStorage();
  const { PluginInstallService } = box.load('plugin/runtime/PluginInstallService');
  const { PluginPermissionService } = box.load('plugin/core/PluginPermissionService');
  const { PluginRegistry } = box.load('plugin/core/PluginRegistry');
  const { PluginAiService } = box.load('plugin/ai/PluginAiService');

  const manifest = JSON.stringify({
    format: 'lexinote-plugin',
    formatVersion: 1,
    id: 'example.reinstall',
    name: 'Reinstall Test',
    version: '1.0.0',
    apiVersion: '1.0',
    main: 'main.js',
    capabilities: ['vault.read', 'ai.inference'],
    targets: ['harmonyos']
  });
  box.state.files.set('/tmp/reinstall-v1.zip', buildStoredZip([
    ['manifest.json', manifest],
    ['main.js', 'module.exports = { v: 1 };']
  ]));
  box.state.files.set('/tmp/reinstall-v2.zip', buildStoredZip([
    ['manifest.json', manifest],
    ['main.js', 'module.exports = { v: 2 };']
  ]));

  const first = await PluginInstallService.installZip(box.contexts, '/tmp/reinstall-v1.zip');
  assert.equal(first.ok, true, first.error);
  await PluginPermissionService.grant('example.reinstall', 'vault.read', ['vault.read', 'ai.inference']);
  const updatedRec = PluginRegistry.get('example.reinstall');
  updatedRec.grantedCapabilities = ['vault.read'];
  updatedRec.vaultScopes = ['v-scoped'];
  await PluginRegistry.upsert(updatedRec);
  await PluginAiService.configureFor('example.reinstall', JSON.stringify({
    provider: 'openai-compatible',
    baseUrl: 'https://api.deepseek.com',
    model: 'deepseek-chat',
    apiKey: 'sk-reinstall-secret-9999'
  }));
  assert.equal(JSON.parse(await PluginAiService.statusFor('example.reinstall')).configured, true);

  const second = await PluginInstallService.installZip(box.contexts, '/tmp/reinstall-v2.zip');
  assert.equal(second.ok, true, second.error);
  assert.deepEqual(second.record.grantedCapabilities, [], 'overwrite must clear grantedCapabilities');
  assert.deepEqual(second.record.vaultScopes, [], 'overwrite must clear vaultScopes');
  assert.deepEqual(await PluginPermissionService.granted('example.reinstall'), [], 'PluginPermissionService cleared');
  assert.equal(JSON.parse(await PluginAiService.statusFor('example.reinstall')).configured, false, 'PluginAiService cleared');
  assert.ok(second.warnings.some((w) => w.includes('已重置')), 'overwrite emits reset warning');
});

suite.test('LexiStorageService backup import whitelists safe settings and blocks sensitive keys', async () => {
  const box = createSandbox();
  box.reset();
  const S = box.prepareStorage();
  const poisonedBackup = JSON.stringify({
    format: 'LexiNote.SettingsPlugins',
    version: 1,
    settings: [
      { key: 'theme', value: 'dark' },
      { key: 'pluginAiSecret.harness', value: 'evil-secret' },
      { key: 'localRootUri', value: 'file:///etc/passwd' },
      { key: 'plugin.permissions.evil', value: '["vault.write"]' },
      { key: 'plugin.records', value: '[{"id":"evil"}]' }
    ],
    installedPlugins: JSON.stringify([{ id: 'evil', grantedCapabilities: ['vault.write'] }]),
    enabledPlugins: [
      { vaultId: 'v-safe', pluginIds: ['valid.plugin', '../traversal'] }
    ]
  });

  const applied = await S.applySettingsAndPluginsBackup(poisonedBackup);
  assert.equal(applied, 1, 'only the single allowlisted setting key must be applied');
  assert.equal(await S.getSetting('theme', ''), 'dark');
  assert.equal(await S.getRawValue('pluginAiSecret.harness', ''), '');
  assert.equal(await S.getRawValue('localRootUri', ''), '');
  assert.equal(await S.getRawValue('plugin.permissions.evil', ''), '');
  assert.equal(await S.getRawValue('plugin.records', '[]'), '[]');
  assert.deepEqual(JSON.parse(await S.getSetting('enabledPlugins', '[]', 'v-safe')), ['valid.plugin']);
});

suite.test('PluginRuntimeController.isAllowedRuntimeUrl restricts WebView navigation strictly to bundled runtime page', () => {
  const hostPath = path.join(ROOT, 'entry/src/main/ets/plugin/runtime/PluginRuntimeHost.ets');
  const src = fs.readFileSync(hostPath, 'utf8');
  const match = src.match(/static isAllowedRuntimeUrl\(url: string\): boolean \{([\s\S]*?)\n  \}/);
  assert.ok(match, 'isAllowedRuntimeUrl method found in PluginRuntimeHost.ets');
  const fn = vm.runInNewContext(`(function(url) {${match[1]}\n})`);
  assert.equal(fn('resource://rawfile/plugin-runtime/index.html'), true);
  assert.equal(fn('about:blank'), true);
  assert.equal(fn('file:///app/resources/rawfile/plugin-runtime/index.html'), true);
  assert.equal(fn('https://evil.example/payload.html'), false);
  assert.equal(fn('http://127.0.0.1:8080/'), false);
  assert.equal(fn('javascript:alert(1)'), false);
  assert.equal(fn('file:///etc/passwd'), false);
});

suite.run().then((summary) => {
  if (summary.failed > 0) {
    process.exitCode = 1;
  }
}).catch((error) => {
  console.error(error && error.stack ? error.stack : error);
  process.exitCode = 1;
});
