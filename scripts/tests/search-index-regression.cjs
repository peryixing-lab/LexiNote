// M2 Step 5: CJK bi-gram + BM25 inverted index & cross-note global Find/Replace regression.
const assert = require('node:assert/strict');
const { createSandbox } = require('./lib/plugin-sandbox.cjs');

const box = createSandbox();
box.reset();
const S = box.prepareStorage();
const context = box.contexts;

const { NoteItem } = box.load('core/LexiModels');
const { LexiSearchIndex, LexiFindReplaceOptions } = box.load('core/LexiSearchIndex');

let assertions = 0;
const ok = (v, m) => { assertions += 1; assert.ok(v, m); };
const eq = (a, b, m) => { assertions += 1; assert.deepEqual(a, b, m); };

(async () => {
  const vault = await S.createVault(context, '搜索测试库', '');
  const notes = [];
  for (let i = 0; i < 60; i++) {
    const n = new NoteItem();
    n.id = `s-note-${i}`;
    n.vaultId = vault.id;
    n.title = i === 12 ? '分布式端到端加密同步' : (i === 37 ? 'SQLite Inverted Index Design' : `常规学习记录 ${i}`);
    n.content = i === 12
      ? '# 分布式同步\n使用 PBKDF2 与 AES-256-GCM 保障多端隐私安全，支持三方合并。'
      : (i === 37 ? '# Search\nBM25 ranking with CJK bigram tokenization for fast lookup.' : `这是第 ${i} 篇普通笔记，记录日常工作 todo_legacy_${i}。`);
    n.tags = i === 12 ? ['sync', 'crypto'] : ['daily'];
    n.updatedAt = 1700000000000 + i * 1000;
    await S.saveNote(context, n);
    notes.push(n);
  }

  const index = new LexiSearchIndex();
  const initialIndexed = index.syncNotes(notes);
  eq(initialIndexed, 60, 'initial sync indexes all 60 notes');
  eq(index.syncNotes(notes), 0, 'second sync is zero-cost incremental no-op');

  // CJK substring query matches accurately via bi-grams and ranks title hit #1.
  const cjkHits = index.search('端到端加密');
  ok(cjkHits.length >= 1, 'CJK query finds hits');
  eq(cjkHits[0].noteId, 's-note-12', 'title + body CJK hit ranked first');

  // English BM25 query.
  const enHits = index.search('BM25 tokenization');
  ok(enHits.length >= 1, 'English BM25 query finds hits');
  eq(enHits[0].noteId, 's-note-37', 'English hit ranked first');

  // Incremental update re-indexes ONLY the modified note.
  notes[5].content = '更新了量子计算专题笔记';
  notes[5].updatedAt += 5000;
  eq(index.syncNotes(notes), 1, 'incremental sync re-indexes only 1 changed note');
  eq(index.search('量子计算')[0].noteId, 's-note-5', 'updated note immediately searchable');

  // Global Find & Replace: dryRun preview first, then regex atomic replacement!
  const dryOpts = new LexiFindReplaceOptions();
  dryOpts.useRegex = true;
  dryOpts.dryRun = true;
  const dryRep = await LexiSearchIndex.replaceInVault(context, notes, 'todo_legacy_(\\d+)', 'task_v2_$1', dryOpts);
  eq(dryRep.matchedNotes, 57, 'dryRun finds all 57 notes with legacy token');
  eq(dryRep.modifiedNotes, 0, 'dryRun modifies 0 notes');

  const applyOpts = new LexiFindReplaceOptions();
  applyOpts.useRegex = true;
  applyOpts.dryRun = false;
  applyOpts.noteIds = ['s-note-0', 's-note-1', 's-note-2'];
  const applyRep = await LexiSearchIndex.replaceInVault(context, notes, 'todo_legacy_(\\d+)', 'task_v2_$1', applyOpts);
  eq(applyRep.modifiedNotes, 3, 'scoped replace modifies exactly 3 notes');
  eq(applyRep.totalReplacements, 3, '3 regex replacements applied');
  const reloaded0 = await S.getNoteById('s-note-0');
  ok(reloaded0.content.includes('task_v2_0'), 'regex capture group replacement persisted to storage');

  console.log(`search-index-regression: ${assertions} assertions passed`);
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
