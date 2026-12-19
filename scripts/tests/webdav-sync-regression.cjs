// M2 Step 3: WebDAV 3-way sync & PBKDF2 + AES-256-GCM E2EE cross-platform regression.
const assert = require('node:assert/strict');
const { createSandbox } = require('./lib/plugin-sandbox.cjs');

const box = createSandbox();
box.reset();
const S = box.prepareStorage();
const context = box.contexts;

const { NoteItem, MindMapDoc, MindMapNode, CanvasBoard, CanvasCard } = box.load('core/LexiModels');
const { LexiWebDavCrypto, WEBDAV_E2EE_PREFIX } = box.load('core/LexiWebDavCrypto');
const { LexiWebDavSync } = box.load('core/LexiWebDavSync');

let assertions = 0;
const ok = (v, m) => { assertions += 1; assert.ok(v, m); };
const eq = (a, b, m) => { assertions += 1; assert.deepEqual(a, b, m); };

(async () => {
  // 1. Deterministic cross-platform E2EE vector (shared with macOS SelfTest.swift!).
  const fixedSalt = new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16]);
  const fixedIv = new Uint8Array([21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32]);
  const derivedKey = LexiWebDavCrypto.deriveKey('lexinote-vector-pass', fixedSalt, 10000);
  eq(derivedKey.byteLength, 32, 'PBKDF2 produces 32-byte AES-256 key');
  const envelope = LexiWebDavCrypto.encryptTextWithIv('知萤 WebDAV E2EE 跨端向量', derivedKey, 'lexinote-sync-v1:note:vec', fixedIv);
  ok(envelope.startsWith(WEBDAV_E2EE_PREFIX), 'envelope uses LXE1: prefix');
  const roundTripped = LexiWebDavCrypto.decryptText(envelope, derivedKey, 'lexinote-sync-v1:note:vec');
  eq(roundTripped, '知萤 WebDAV E2EE 跨端向量', 'AES-256-GCM round-trip matches plaintext');

  // Empty plaintext round-trip (must not crash on empty DataBlob).
  const emptyEnv = LexiWebDavCrypto.encryptText('', derivedKey, 'lexinote-sync-v1:empty');
  eq(LexiWebDavCrypto.decryptText(emptyEnv, derivedKey, 'lexinote-sync-v1:empty'), '', 'empty plaintext encrypts/decrypts cleanly');

  // Tampered AAD or wrong key must fail authentication!
  assert.throws(() => LexiWebDavCrypto.decryptText(envelope, derivedKey, 'wrong-aad'), 'wrong AAD fails GCM auth');
  const wrongKey = LexiWebDavCrypto.deriveKey('wrong-pass', fixedSalt, 10000);
  assert.throws(() => LexiWebDavCrypto.decryptText(envelope, wrongKey, 'lexinote-sync-v1:note:vec'), 'wrong key fails GCM auth');
  assertions += 2;

  // Verifier metadata rejects wrong passphrase.
  const meta = LexiWebDavCrypto.createE2eeMetadata('strong-secret-2026');
  const verifiedKey = LexiWebDavCrypto.verifyAndDeriveKey('strong-secret-2026', meta);
  eq(verifiedKey.byteLength, 32, 'correct passphrase verifies');
  assert.throws(() => LexiWebDavCrypto.verifyAndDeriveKey('wrong-secret', meta), 'wrong passphrase rejected');
  assertions += 1;

  // 2. URL validation enforces HTTPS on public hosts, permits loopback/LAN HTTP.
  eq(LexiWebDavSync.normalizeUrl('https://dav.jianguoyun.com/dav/LexiNote'), 'https://dav.jianguoyun.com/dav/LexiNote/', 'trailing slash added');
  eq(LexiWebDavSync.normalizeUrl('http://192.168.1.50:5005/notes'), 'http://192.168.1.50:5005/notes/', 'LAN HTTP allowed');
  assert.throws(() => LexiWebDavSync.normalizeUrl('http://dav.jianguoyun.com/dav/'), 'public HTTP rejected');
  assertions += 1;

  // 3. Full stateful WebDAV server mock: E2EE upload, zero plaintext leak, download to second vault, 3-way conflict, delete sync!
  const remoteFiles = new Map();
  const baseUrl = 'https://dav.example.com/LexiNote/';
  box.onHttp((url, options) => {
    const auth = (options.header || {})['Authorization'] || '';
    const expected = 'Basic ' + Buffer.from('alice:app-pass-123').toString('base64');
    if (auth !== expected) { return { status: 401, body: 'Unauthorized' }; }
    const method = options.method;
    if (method === 'OPTIONS') { return { status: 200, body: '' }; }
    if (method === 'GET') {
      if (!remoteFiles.has(url)) { return { status: 404, body: 'Not Found' }; }
      return { status: 200, body: remoteFiles.get(url) };
    }
    if (method === 'PUT') {
      remoteFiles.set(url, String(options.extraData || ''));
      return { status: 201, body: '' };
    }
    if (method === 'DELETE') {
      remoteFiles.delete(url);
      return { status: 204, body: '' };
    }
    return { status: 405, body: '' };
  });

  const vaultA = await S.createVault(context, '设备 A', '');
  const vaultB = await S.createVault(context, '设备 B', '');

  await LexiWebDavSync.saveConfig(baseUrl, 'alice', 'app-pass-123', true, 'e2ee-master-key', true);
  // Secrets must be in AssetStore, NOT plaintext settings!
  const rawCfg = await S.getSetting('webdav.sync.config.v1', '');
  ok(!rawCfg.includes('app-pass-123'), 'WebDAV password NOT in plaintext settings');
  ok(!rawCfg.includes('e2ee-master-key'), 'E2EE passphrase NOT in plaintext settings');
  ok(box.state.assetStore.size >= 2, 'WebDAV secrets stored in AssetStore');

  const testRes = await LexiWebDavSync.testConnection(baseUrl, 'alice');
  eq(testRes.ok, true, 'WebDAV testConnection succeeds with stored secret');

  // Create note in Vault A and sync up with E2EE.
  const n1 = new NoteItem();
  n1.id = 'sync-n1';
  n1.vaultId = vaultA.id;
  n1.title = '机密架构笔记';
  n1.content = '# 机密内容\n不要让服务器看到明文。';
  n1.tags = ['security'];
  await S.saveNote(context, n1);

  const rep1 = await LexiWebDavSync.syncVault(context, vaultA.id);
  eq(rep1.ok, true, 'Vault A initial E2EE sync succeeds');
  eq(rep1.e2eeActive, true, 'E2EE active');
  eq(rep1.uploaded, 1, 'uploaded 1 note');
  ok(remoteFiles.has(`${baseUrl}lexinote-sync-e2ee.json`), 'E2EE meta file uploaded');
  ok(remoteFiles.has(`${baseUrl}lexinote-sync-manifest.enc`), 'encrypted manifest uploaded');
  // Zero plaintext leak check across ALL remote files!
  for (const [k, v] of remoteFiles.entries()) {
    ok(!v.includes('机密架构笔记') && !v.includes('不要让服务器看到明文'), `zero plaintext leak on server file ${k}`);
  }

  const otherServer = await LexiWebDavSync.testConnection('https://other.example.org/', 'alice');
  eq(otherServer.ok, false, 'secrets never follow edits to a new server');
  await assert.rejects(LexiWebDavSync.saveConfig(baseUrl, 'bob', undefined, true, undefined), /重新输入/);
  await LexiWebDavSync.saveConfig(baseUrl, 'alice', undefined, false, undefined);
  const switched = await LexiWebDavSync.syncVault(context, vaultA.id);
  eq(switched.ok, false, 'switching modes in the same directory is blocked');
  eq((await S.getNotes(vaultA.id))[0].trashedAt, 0, 'missing plain manifest does not trash encrypted notes');
  await LexiWebDavSync.saveConfig(baseUrl, 'alice', undefined, true, undefined);
  const savedManifest = remoteFiles.get(baseUrl + 'lexinote-sync-manifest.enc');
  remoteFiles.delete(baseUrl + 'lexinote-sync-manifest.enc');
  eq((await LexiWebDavSync.syncVault(context, vaultA.id)).ok, false, 'missing manifest is not deletion');
  remoteFiles.set(baseUrl + 'lexinote-sync-manifest.enc', savedManifest);
  eq((await LexiWebDavSync.syncVault(context, vaultA.id)).uploaded, 0, 'safe retry');

  // Wrong passphrase on Vault B must fail cleanly without touching notes.
  const wrongRep = await LexiWebDavSync.syncVault(context, vaultB.id, undefined, 'wrong-passphrase');
  eq(wrongRep.ok, false, 'wrong passphrase blocks sync');
  ok(wrongRep.message.includes('口令'), 'clear error message on wrong passphrase');

  // Sync Vault B with correct passphrase -> downloads n1!
  const repB1 = await LexiWebDavSync.syncVault(context, vaultB.id);
  eq(repB1.ok, true, 'Vault B initial E2EE sync succeeds');
  eq(repB1.downloaded, 1, 'Vault B downloaded 1 note');
  const bNotes = await S.getNotes(vaultB.id);
  eq(bNotes.length, 1, 'Vault B now has 1 note');
  eq(bNotes[0].title, '机密架构笔记', 'decrypted title matches');
  ok(bNotes[0].content.includes('不要让服务器看到明文'), 'decrypted content matches');

  // 3-way conflict test: edit n1 on BOTH Vault A (push) and Vault B (local edit) before Vault B syncs!
  const noteA = (await S.getNotes(vaultA.id))[0];
  noteA.content = '# 设备 A 的修改\n新增段落 A';
  noteA.updatedAt = Date.now() + 1000;
  await S.saveNote(context, noteA);
  const repA2 = await LexiWebDavSync.syncVault(context, vaultA.id);
  eq(repA2.uploaded, 1, 'Vault A pushed concurrent edit');

  const noteB = (await S.getNotes(vaultB.id))[0];
  noteB.content = '# 设备 B 的修改\n新增段落 B';
  noteB.updatedAt = Date.now() + 2000;
  await S.saveNote(context, noteB);
  const repB2 = await LexiWebDavSync.syncVault(context, vaultB.id);
  eq(repB2.ok, true, 'Vault B conflict sync completes safely');
  eq(repB2.conflicts.length, 1, '3-way conflict detected');
  const bNotesAfterConflict = await S.getNotes(vaultB.id);
  eq(bNotesAfterConflict.length, 2, 'local note preserved AND conflict copy created');
  ok(bNotesAfterConflict.some((n) => n.content.includes('新增段落 B')), 'local Vault B edit preserved');
  ok(bNotesAfterConflict.some((n) => n.title.includes('WebDAV冲突') && n.content.includes('新增段落 A')), 'remote edit saved as conflict copy');

  const repeat = await LexiWebDavSync.syncVault(context, vaultB.id);
  eq(repeat.ok, true, 'repeat after conflict succeeds');
  eq(repeat.conflicts.length, 0, 'conflict copy is not duplicated');
  eq((await S.getNotes(vaultB.id)).length, 2, 'only one copy kept');

  const c = await S.createVault(context, 'C', '');
  const d = await S.createVault(context, 'D', '');
  const url = baseUrl + 'plain/';
  await LexiWebDavSync.saveConfig(url, 'alice', 'app-pass-123', false, undefined);
  const plain = Object.assign(new NoteItem(), { vaultId: c.id, id: 'test', title: 'Demo', content: 'test' });
  await S.saveNote(context, plain);
  await S.saveMindMap(context, Object.assign(new MindMapDoc(), { vaultId: c.id, id: 'map-a', title: 'Map',
    nodes: [Object.assign(new MindMapNode(), { id: 'root', text: 'Root' })] }));
  await S.saveCanvas(context, Object.assign(new CanvasBoard(), { vaultId: c.id, id: 'board-a', title: 'Canvas',
    cards: [Object.assign(new CanvasCard(), { id: 'card', title: 'A', content: 'Test', x: 12, y: 20 })] }));
  eq((await LexiWebDavSync.syncVault(context, c.id)).uploaded, 3, 'upload three document kinds');
  const plainKey = url + 'lexinote-sync-manifest.json';
  const manifest = JSON.parse(remoteFiles.get(plainKey));
  eq(manifest.entries['note:test'].sha256, 'd10568f8011ecb46c32e844e441e950cb169538b242aac2e7cf6d85f05932d15', 'macOS shared digest');
  eq(manifest.entries['mindmap:map-a'].sha256, 'e83355aedd44348516687460e1682503691432d8a5bce8fb52a723f0f078b56b', 'shared map digest');
  eq(manifest.entries['canvas:board-a'].sha256, '7778035f0dc514bbffb23e30e266c5a8fe324052a2adb7e1e4f15bb0d8317552', 'shared canvas digest');
  const originalBoards = await S.getRawValue('canvases');
  await S.setRawValue('canvases', '{');
  eq((await LexiWebDavSync.syncVault(context, c.id)).ok, false, 'unreadable storage never implies deletion');
  eq(remoteFiles.get(plainKey), JSON.stringify(manifest), 'remote manifest retained');
  await S.setRawValue('canvases', originalBoards);
  eq((await LexiWebDavSync.syncVault(context, d.id)).downloaded, 3, 'download preserves unrelated vault IDs');
  eq((await S.getMindMaps(c.id)).length, 1, 'map remains in source vault');
  eq((await S.getCanvases(c.id)).length, 1, 'canvas remains in source vault');
  const again = await LexiWebDavSync.syncVault(context, d.id);
  eq(again.ok, true, 'round trip clean');
  eq(again.uploaded, 0, 'unchanged documents do not upload again');
  for (const raw of ['{', '{}', JSON.stringify({ ...manifest, entries: {} })]) {
    remoteFiles.set(plainKey, raw);
    eq((await LexiWebDavSync.syncVault(context, c.id)).ok, false, 'invalid or incomplete manifest rejected');
    eq((await S.getNotes(c.id))[0].trashedAt, 0, 'local content preserved');
  }
  remoteFiles.set(plainKey, JSON.stringify(manifest));
  await S.setNoteTrash(context, plain.id, true);
  eq((await LexiWebDavSync.syncVault(context, c.id)).deletedRemote, 1, 'explicit remote tombstone');
  eq((await LexiWebDavSync.syncVault(context, d.id)).deletedLocal, 1, 'explicit tombstone trashes remapped note');

  // Emit cross-platform test vector hex for verification parity with macOS.
  console.log(`CROSS_PLATFORM_VECTOR=${envelope}`);
  console.log(`webdav-sync-regression: ${assertions} assertions passed`);
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
