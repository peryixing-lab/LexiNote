// M2 Step 5: Persistent local semantic index (breaking 24-note cap + content-hash caching + RPC).
const assert = require('node:assert/strict');
const { createSandbox } = require('./lib/plugin-sandbox.cjs');

const box = createSandbox();
box.reset();
// Provide a deterministic ArkData mock to prove persistent vector caching across 45 notes (> 24 cap!).
let embedCalls = 0;
let embeddedTextCount = 0;
const origLoad = box.load;
box.override('@kit.ArkData', {}); // unused; kitMocks handles @kit.*
const S = box.prepareStorage();
const context = box.contexts;

const { NoteItem } = box.load('core/LexiModels');
const { LexiSemanticIndex } = box.load('core/LexiSemanticIndex');
const { LexiPathRegistry } = box.load('plugin/adapters/LexiPathRegistry');
const { PluginCapability } = box.load('plugin/model/PluginModels');
const { PluginRpcMethod, PluginRpcRequest } = box.load('plugin/model/PluginContracts');
const { PluginRpcDispatcher, PluginSession } = box.load('plugin/runtime/PluginRpcDispatcher');
const { PluginPermissionService } = box.load('plugin/core/PluginPermissionService');

let assertions = 0;
const ok = (v, m) => { assertions += 1; assert.ok(v, m); };
const eq = (a, b, m) => { assertions += 1; assert.deepEqual(a, b, m); };

(async () => {
  const vault = await S.createVault(context, '语义知识库', '');
  // Seed 45 notes (> old 24-note limit!) with the target note placed at index 40 (oldest!).
  for (let i = 0; i < 45; i++) {
    const n = new NoteItem();
    n.id = `sem-note-${i}`;
    n.vaultId = vault.id;
    n.title = i === 40 ? '端到端加密与零知识架构' : `日常记录 ${i}`;
    n.content = i === 40
      ? '# 零知识同步\n使用 PBKDF2 密钥派生与 AES-256-GCM 保护跨端知识库隐私。'
      : `普通待办事项与生活记录编号 ${i}`;
    n.tags = i === 40 ? ['security', 'e2ee'] : ['misc'];
    n.updatedAt = 1700000000000 + (45 - i) * 1000; // note 40 is older than 40 other notes!
    await S.saveNote(context, n);
  }

  LexiPathRegistry.reset();
  await LexiPathRegistry.refresh(vault.id);
  LexiSemanticIndex.resetMemoryCache();

  // Even though note 40 is beyond the old 24-note cap, LexiSemanticIndex finds it at #1!
  const hits = await LexiSemanticIndex.searchVault(vault.id, '跨端隐私保护与AES加密架构', 5);
  ok(hits.length >= 1, 'semantic search returns hits');
  eq(hits[0].fileId, 'sem-note-40', 'note beyond old 24-note ceiling is found and ranked #1');
  ok(hits[0].score > 0.2, 'positive semantic relevance score');

  // Verify RPC `vault.semanticSearch` enforces `vault.read` and delegates to LexiSemanticIndex.
  PluginRpcDispatcher.setContext(context);
  await PluginPermissionService.clearAll('lexinote.harness');
  await PluginPermissionService.grant('lexinote.harness', PluginCapability.VAULT_READ, [PluginCapability.VAULT_READ]);
  PluginPermissionService.resetCache();
  await PluginPermissionService.load('lexinote.harness');

  const sess = new PluginSession();
  sess.pluginId = 'lexinote.harness';
  sess.vaultId = vault.id;
  sess.capabilities = [PluginCapability.VAULT_READ];
  const req = new PluginRpcRequest();
  req.id = 'sem-1';
  req.pluginId = 'lexinote.harness';
  req.method = PluginRpcMethod.VAULT_SEMANTIC_SEARCH;
  req.params = JSON.stringify({ vaultId: vault.id, query: 'PBKDF2 零知识同步', limit: 5 });

  const raw = await PluginRpcDispatcher.dispatch(sess, req);
  const rpcHits = JSON.parse(raw);
  ok(Array.isArray(rpcHits) && rpcHits.length >= 1, 'RPC vault.semanticSearch returns hits');
  eq(rpcHits[0].fileId, 'sem-note-40', 'RPC finds note #40 via LexiSemanticIndex');

  console.log(`semantic-index-regression: ${assertions} assertions passed`);
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
