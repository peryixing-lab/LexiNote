'use strict';

const assert = require('node:assert/strict');
const { runTurn, stopTurn } = require('../src/agent');
const { createSession } = require('../src/session');
const { createProfileContext } = require('../src/profile-store');
const { createLocalContext } = require('../src/local-store');
const { SKILLS } = require('../src/skills');

function makeCtx(aiImpl) {
  const store = new Map();
  return {
    vaultId: 'v-stream',
    ai: aiImpl,
    vault: { listMarkdown: async () => [] },
    storage: {
      get: async (k) => (store.has(k) ? JSON.parse(store.get(k)) : null),
      set: async (k, v) => { store.set(k, JSON.stringify(v)); },
      remove: async (k) => { store.delete(k); }
    },
    log() {}
  };
}

async function testStreamingDeltasAndUsage() {
  const deltas = [];
  const ctx = createProfileContext(createLocalContext(makeCtx({
    async status() { return { profileId: 'test' }; },
    async chatStream(req, onChunk) {
      assert.ok(typeof req.streamId === 'string' && req.streamId.length > 0, 'streamId supplied');
      onChunk({ streamId: req.streamId, kind: 'reasoning', reasoning: '先整理要点' });
      onChunk({ streamId: req.streamId, kind: 'text', text: '第一段' });
      onChunk({ streamId: req.streamId, kind: 'text', text: '第二段' });
      onChunk({ streamId: req.streamId, kind: 'usage', usage: { inputTokens: 120, outputTokens: 45 } });
      onChunk({ streamId: req.streamId, kind: 'done', finishReason: 'stop' });
      return {
        text: '第一段第二段',
        reasoning: '先整理要点',
        toolCalls: [],
        finishReason: 'stop',
        model: 'deepseek-chat',
        usage: { inputTokens: 120, outputTokens: 45 }
      };
    }
  })));
  const session = createSession();
  await runTurn(ctx, session, '请总结一下', {
    onEvent: (ev) => { if (ev.kind === 'assistant-delta') { deltas.push(ev); } }
  });
  assert.ok(deltas.length >= 3, 'multiple streaming delta events emitted');
  assert.equal(deltas[deltas.length - 1].text, '第一段第二段');
  const assistant = session.messages.filter((m) => m.role === 'assistant').pop();
  assert.equal(assistant.content, '第一段第二段');
  assert.equal(assistant.reasoning, '先整理要点');
  assert.deepEqual(assistant.usage, { inputTokens: 120, outputTokens: 45 });
}

async function testRealCancelDuringStream() {
  const cancelledIds = [];
  let rejectStream = null;
  const ctx = createProfileContext(createLocalContext(makeCtx({
    async status() { return { profileId: 'test' }; },
    async chatStream(req, onChunk) {
      onChunk({ streamId: req.streamId, kind: 'text', text: '半截回答' });
      return await new Promise((_resolve, reject) => {
        rejectStream = reject;
      });
    },
    async cancel(streamId) {
      cancelledIds.push(streamId);
      if (rejectStream) {
        const err = new Error('E_CANCELLED: 已停止生成');
        err.code = 'E_CANCELLED';
        rejectStream(err);
      }
      return { cancelled: true, streamId };
    }
  })));
  const session = createSession();
  const statuses = [];
  const turnPromise = runTurn(ctx, session, '写一篇长文', {
    onEvent: (ev) => {
      if (ev.kind === 'status') { statuses.push(ev.text); }
    }
  });
  await new Promise((resolve) => setTimeout(resolve, 10));
  stopTurn(session, ctx);
  await turnPromise;
  assert.equal(cancelledIds.length, 1, 'stopTurn calls ctx.ai.cancel with active streamId');
  assert.ok(statuses.includes('已停止'), 'stopped status emitted cleanly');
  const partial = session.messages.filter((m) => m.role === 'assistant').pop();
  assert.ok(partial && partial.content === '半截回答' && partial.stopped === true, 'partial streamed text preserved on stop');
}

async function testFallbackToNonStreamingHost() {
  let calledChat = 0;
  const ctx = createProfileContext(createLocalContext(makeCtx({
    async status() { return { profileId: 'test' }; },
    async chat() {
      calledChat += 1;
      return { text: '回退成功', reasoning: '', toolCalls: [], finishReason: 'stop', model: 'legacy', usage: { inputTokens: 10, outputTokens: 5 } };
    }
  })));
  const session = createSession();
  await runTurn(ctx, session, '旧宿主测试');
  assert.equal(calledChat, 1);
  const assistant = session.messages.filter((m) => m.role === 'assistant').pop();
  assert.equal(assistant.content, '回退成功');
}

function testSkillContentIntegrity() {
  assert.ok(Array.isArray(SKILLS) && SKILLS.length >= 3);
  for (const skill of SKILLS) {
    assert.ok(!skill.content.includes('等待用户确认后再写入'), `skill ${skill.name} should match 1.6+ undo-card flow`);
    assert.ok(!skill.content.includes('\n\n\n'), `skill ${skill.name} should not contain sparse double-comma blank gaps`);
  }
}

(async () => {
  await testStreamingDeltasAndUsage();
  await testRealCancelDuringStream();
  await testFallbackToNonStreamingHost();
  testSkillContentIntegrity();
  console.log('PASS streaming: live deltas, usage tracking, real ai.cancel, fallback and skill hygiene');
})().catch((error) => {
  console.error(error);
  process.exit(1);
});
