'use strict';

const assert = require('node:assert/strict');
const { resolveSkills, parseSkillMarkdown, isVaultSkillPath } = require('../src/skills');
const { executeTool } = require('../src/tools');
const { createSession, historyForModel, loadSession, saveSession } = require('../src/session');
const { runTurn } = require('../src/agent');

let assertions = 0;
function ok(v, m) { assertions += 1; assert.ok(v, m); }
function eq(a, b, m) { assertions += 1; assert.deepEqual(a, b, m); }

function makeMockCtx(overrides = {}) {
  const storageMap = new Map();
  const vaultNotes = new Map([
    ['Skills/academic-paper.md', [
      '---',
      'name: academic-paper',
      'description: 学术论文精读与方法论拆解',
      'whenToUse: 用户上传论文笔记或要求精读文献时',
      '---',
      '# 论文精读',
      '1. 提炼研究问题与假设',
      '2. 梳理实验设计与基线对比'
    ].join('\n')],
    ['技能/note-organizer.md', [
      '---',
      'description: 自定义覆盖版笔记整理',
      '---',
      '# 自定义整理流程\n只保留三行核心结论。'
    ].join('\n')],
    ['项目/架构设计.md', '# 分布式同步架构\n采用三方合并与 AES-256-GCM 端到端加密。']
  ]);

  const files = Array.from(vaultNotes.keys()).map((path, i) => ({
    id: `f-${i + 1}`,
    vaultId: 'v-1',
    path,
    name: path.split('/').pop(),
    mtime: Date.now() - i * 1000
  }));

  const caps = new Set(['vault.read', 'vault.write', 'editor.read', 'editor.write', 'ai.inference', 'plugin.storage']);
  const ctx = {
    vaultId: 'v-1',
    capabilities: { has: (c) => caps.has(c), list: () => Array.from(caps) },
    storage: {
      async get(k) { return storageMap.has(k) ? JSON.parse(storageMap.get(k)) : null; },
      async set(k, v) { storageMap.set(k, JSON.stringify(v)); return null; },
      async remove(k) { storageMap.delete(k); return null; },
      _raw: storageMap
    },
    vault: {
      async listMarkdown() { return files.slice(); },
      async read(ref) {
        const key = typeof ref === 'string' ? ref : ref.path;
        if (!vaultNotes.has(key)) { throw new Error('E_NOT_FOUND'); }
        return vaultNotes.get(key);
      },
      async semanticSearch(query, limit) {
        if (overrides.semanticUnsupported) {
          const err = new Error('unsupported');
          err.code = 'E_UNSUPPORTED_API';
          throw err;
        }
        return [{
          fileId: 'f-3',
          path: '项目/架构设计.md',
          title: '架构设计',
          score: 0.91,
          snippet: '采用三方合并与 AES-256-GCM 端到端加密。',
          tags: ['sync', 'security'],
          engine: 'arkdata-hybrid'
        }].slice(0, limit);
      }
    },
    ai: {
      async chatStream(req, onChunk) {
        ctx._lastAiRequest = req;
        if (onChunk) {
          onChunk({ streamId: req.streamId, kind: 'text', text: '收到并分析完成' });
          onChunk({ streamId: req.streamId, kind: 'done', finishReason: 'stop' });
        }
        return {
          text: '收到并分析完成',
          reasoning: '',
          toolCalls: [],
          finishReason: 'stop',
          model: 'test-vl',
          usage: { inputTokens: 120, outputTokens: 20 }
        };
      }
    },
    log() {}
  };
  return Object.assign(ctx, overrides);
}

(async () => {
  // 1. Custom vault skill discovery & override.
  ok(isVaultSkillPath('Skills/academic-paper.md'), 'Skills/*.md recognized');
  ok(isVaultSkillPath('技能/周报助手.md'), '技能/*.md recognized');
  ok(!isVaultSkillPath('普通笔记/计划.md'), 'ordinary note not treated as skill');

  const parsed = parseSkillMarkdown('# 会议纪要\n整理行动项与负责人', 'meeting', 'Skills/meeting.md');
  eq(parsed.name, 'meeting', 'fallback skill name from filename');
  eq(parsed.description, '会议纪要', 'fallback description from H1');

  const ctx = makeMockCtx();
  const skills = await resolveSkills(ctx);
  ok(skills.some((s) => s.name === 'academic-paper' && s.source === 'vault'), 'custom vault skill discovered');
  const overridden = skills.find((s) => s.name === 'note-organizer');
  eq(overridden.source, 'vault', 'vault skill overrides builtin of same name');
  eq(overridden.description, '自定义覆盖版笔记整理', 'overridden description preserved');

  // 2. `skill` tool loads vault skill dynamically.
  const session = createSession();
  const skillRes = await executeTool(ctx, session, 'skill', { name: 'academic-paper' }, {});
  eq(skillRes.isError, false, 'skill tool succeeds on vault skill');
  ok(skillRes.text.includes('提炼研究问题与假设'), 'vault skill content returned');

  // 3. `semantic_search_notes` tool uses native RPC and falls back cleanly on E_UNSUPPORTED_API.
  const semRes = await executeTool(ctx, session, 'semantic_search_notes', { query: '端到端加密同步' }, {});
  eq(semRes.isError, false, 'semantic_search_notes succeeds');
  ok(semRes.text.includes('项目/架构设计.md'), 'semantic result includes matched note');
  ok(semRes.text.includes('91%'), 'semantic score percentage formatted');

  const legacyCtx = makeMockCtx({ semanticUnsupported: true });
  const fallbackRes = await executeTool(legacyCtx, session, 'semantic_search_notes', { query: 'AES-256-GCM' }, {});
  eq(fallbackRes.isError, false, 'semantic_search_notes falls back on E_UNSUPPORTED_API');
  ok(fallbackRes.text.includes('项目/架构设计.md'), 'fallback keyword search still finds note');

  // 4. Reasoning effort & multimodal images forwarded through runTurn, while base64 is stripped on storage persistence.
  session.reasoningEffort = 'high';
  const fakePng = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
  await runTurn(ctx, session, '请解释这张架构图', {
    images: [{ mimeType: 'image/png', data: fakePng, name: 'arch.png' }]
  });
  ok(ctx._lastAiRequest, 'AI request captured');
  eq(ctx._lastAiRequest.reasoningEffort, 'high', 'reasoningEffort forwarded to ai.chatStream');
  const lastUser = ctx._lastAiRequest.messages.find((m) => m.role === 'user');
  ok(Array.isArray(lastUser.images) && lastUser.images.length === 1, 'multimodal image forwarded to model');
  eq(lastUser.images[0].mimeType, 'image/png', 'image mimeType preserved');

  // Verify system prompt includes discovered vault skill!
  const sysMsg = ctx._lastAiRequest.messages.find((m) => m.role === 'system');
  ok(sysMsg.content.includes('academic-paper'), 'system prompt includes custom vault skill');

  // Verify persisted session strips raw base64 to respect 128 KiB storage quota.
  const rawStored = Array.from(ctx.storage._raw.values()).join('\n');
  ok(!rawStored.includes(fakePng), 'raw image base64 is NOT persisted into plugin storage');
  ok(rawStored.includes('arch.png'), 'lightweight imageName metadata preserved in storage');

  await runTurn(ctx, session, '继续');
  ok(!ctx._lastAiRequest.messages.some(m => m.images), 'previous turn images are not sent again');
  await assert.rejects(runTurn(ctx, session, 'too large', {
    images: Array(3).fill({ mimeType: 'image/png', data: 'x'.repeat(1500000) })
  }), /图片总大小/);
  const changed = await executeTool({ ...ctx, editor: {
    active: async () => ({ noteId: 'note', content: 'abc', selection: { from: 1, to: 2 } }),
    replaceAll: async () => assert.fail('must not write to changed selection')
  } }, session, 'replace_selection', { content: 'new' }, {
    inlineSelection: { noteId: 'note', content: 'abc', from: 0, to: 1 }
  });
  ok(changed.isError && changed.text.includes('选区发生了变化'), 'selection changes block writes');
  console.log(`harness-20: ${assertions} assertions passed`);
})().catch((err) => {
  console.error(err);
  process.exit(1);
});
