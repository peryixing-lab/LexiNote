'use strict';

const {
  createMessage,
  ensureSystem,
  buildSystemPrompt,
  historyForModel,
  saveSession,
  titleFromInput
} = require('./session');
const { TOOL_DEFINITIONS, executeTool } = require('./tools');
const { resolveSkills } = require('./skills');
const { formatContextForModel, toContextMeta } = require('./context');
const { extractCitations, mergeCitationsWithContext } = require('./citations');
const { parseJson, text, errorText, normalizePath } = require('./util');

/**
 * The agent loop.
 *
 * One turn = one user message, then up to `MAX_STEPS` model calls. Each model reply may
 * carry tool calls; every call is executed against the plugin API and fed back as a
 * `tool` message. The loop ends when the model answers without tool calls, when the user
 * aborts, or when the step budget is exhausted.
 *
 * All hooks are optional and synchronous; the view uses them to repaint incrementally.
 * Errors from `ctx.ai.chat` are re-thrown after the session is persisted so the composer
 * can show a precise error and the user can retry.
 */

const MAX_STEPS = 8;

function normalizeCalls(rawCalls) {
  if (!Array.isArray(rawCalls)) {
    return [];
  }
  const calls = [];
  for (const raw of rawCalls) {
    if (!raw || typeof raw.name !== 'string' || raw.name.length === 0) {
      continue;
    }
    calls.push({
      id: typeof raw.id === 'string' && raw.id.length > 0 ? raw.id : `call_${calls.length}`,
      name: raw.name,
      arguments: typeof raw.arguments === 'string' ? raw.arguments : '{}'
    });
  }
  return calls;
}

function emit(hooks, event) {
  if (hooks && typeof hooks.onEvent === 'function') {
    try {
      hooks.onEvent(event);
    } catch (error) {
      // UI failures must not abort a model turn.
    }
  }
}

function injectTurnContext(modelMessages, formattedContext) {
  if (!formattedContext || !Array.isArray(modelMessages) || modelMessages.length === 0) {
    return modelMessages;
  }
  const separator = '\n\n---\n用户请求：\n';
  const notice = '\n…（上下文已截断）';
  const maxChars = 32000;
  for (let i = modelMessages.length - 1; i >= 0; i -= 1) {
    if (modelMessages[i] && modelMessages[i].role === 'user') {
      const original = text(modelMessages[i].content);
      const rawContext = text(formattedContext);
      const maxContextBudget = maxChars - separator.length - original.length;
      if (maxContextBudget <= 0) {
        modelMessages[i].content = original.length > maxChars ? original.slice(0, maxChars) : original;
      } else if (rawContext.length > maxContextBudget) {
        const keep = Math.max(0, maxContextBudget - notice.length);
        const trimmedContext = keep > 0 ? `${rawContext.slice(0, keep)}${notice}` : rawContext.slice(0, maxContextBudget);
        modelMessages[i].content = `${trimmedContext}${separator}${original}`;
      } else {
        modelMessages[i].content = `${rawContext}${separator}${original}`;
      }
      break;
    }
  }
  return modelMessages;
}

// Reserve room in the 6 MiB RPC envelope for tools, context and conversation history.
function imagesFitRequest(images) {
  return images.reduce((size, img) => size + img.data.length, 0) <= 4 * 1024 * 1024;
}

async function runTurn(ctx, session, input, hooks) {
  const prompt = text(input).trim();
  const images = hooks && Array.isArray(hooks.images)
    ? hooks.images.filter((img) => img && typeof img.mimeType === 'string' && typeof img.data === 'string' && img.data.length > 0).slice(0, 4)
    : [];
  if (prompt.length === 0 && images.length === 0) {
    return;
  }
  if (!imagesFitRequest(images)) { throw new Error('图片总大小超出限制，请减少图片或压缩后再发送'); }
  session.aborted = false;
  const effectivePrompt = prompt.length > 0 ? prompt : '请分析我附上的图片内容。';
  titleFromInput(session, effectivePrompt);
  let skillsList = null;
  try {
    skillsList = await resolveSkills(ctx);
  } catch (_err) {
    skillsList = null;
  }
  ensureSystem(session, buildSystemPrompt(ctx, skillsList));

  const rawEffort = hooks && typeof hooks.reasoningEffort === 'string'
    ? hooks.reasoningEffort
    : (typeof session.reasoningEffort === 'string' ? session.reasoningEffort : '');
  const reasoningEffort = ['off', 'low', 'medium', 'high'].includes(rawEffort.trim().toLowerCase())
    ? rawEffort.trim().toLowerCase()
    : '';

  const ctxRes = hooks && hooks.contextResult ? hooks.contextResult : null;
  const contextMeta = ctxRes ? toContextMeta(ctxRes) : null;
  const formattedContext = ctxRes && ctxRes.ok ? formatContextForModel(ctxRes) : '';
  const contextRefs = ctxRes && ctxRes.ok && Array.isArray(ctxRes.notes) ? ctxRes.notes : [];

  const knownNotes = new Map();
  function registerKnown(ref) {
    if (!ref || typeof ref !== 'object' || typeof ref.path !== 'string') { return; }
    const cleanPath = normalizePath(ref.path);
    if (!cleanPath) { return; }
    knownNotes.set(cleanPath.toLowerCase(), {
      id: text(ref.id),
      path: cleanPath,
      name: text(ref.name),
      fragment: text(ref.fragment)
    });
  }
  for (const item of contextRefs) {
    registerKnown(item);
  }

  const turnProposalIds = [];
  const seenProposalIds = new Set();
  function onProposal(proposal) {
    if (proposal && proposal.id && !seenProposalIds.has(proposal.id)) {
      seenProposalIds.add(proposal.id);
      turnProposalIds.push(proposal.id);
    }
  }

  const toolHooks = {
    changesStore: hooks && hooks.changesStore,
    contextResult: ctxRes,
    inlineSelection: hooks && hooks.inlineSelection,
    recordNote: registerKnown,
    onProposal
  };

  const userExtra = {};
  if (contextMeta) { userExtra.contextMeta = contextMeta; }
  if (images.length > 0) {
    userExtra.images = images;
    userExtra.imageNames = images.map((img, i) => text(img.name) || `图片 ${i + 1}`);
  }
  session.messages.push(createMessage('user', effectivePrompt, Object.keys(userExtra).length > 0 ? userExtra : undefined));
  await saveSession(ctx, session);
  emit(hooks, { kind: 'user' });

  let lastAssistantMsg = null;
  let attachedProposals = false;

  try {
    for (let step = 0; step < MAX_STEPS; step += 1) {
      if (session.aborted) {
        emit(hooks, { kind: 'status', text: '已停止' });
        break;
      }
      emit(hooks, { kind: 'status', text: step === 0 ? '正在思考…' : `继续处理（第 ${step + 1} 轮）…` });
      const modelMessages = injectTurnContext(historyForModel(session), formattedContext);
      const streamId = `s_${Date.now().toString(36)}_${step}_${Math.floor(Math.random() * 1e5).toString(36)}`;
      session.activeStreamId = streamId;
      let streamText = '';
      let streamReasoning = '';
      let streamUsage = null;
      let reply;
      try {
        const requestBase = {
          messages: modelMessages,
          tools: toolHooks.inlineSelection
            ? TOOL_DEFINITIONS.filter((tool) => tool.name === 'replace_selection')
            : TOOL_DEFINITIONS,
          maxTokens: 4096,
          temperature: 0.3
        };
        if (reasoningEffort) {
          requestBase.reasoningEffort = reasoningEffort;
        }
        if (ctx && ctx.ai && typeof ctx.ai.chatStream === 'function') {
          reply = await ctx.ai.chatStream(Object.assign({ streamId }, requestBase), (chunk) => {
            if (!chunk || typeof chunk !== 'object' || session.aborted) { return; }
            if (chunk.kind === 'text' && typeof chunk.text === 'string' && chunk.text.length > 0) {
              streamText += chunk.text;
              emit(hooks, { kind: 'assistant-delta', text: streamText, reasoning: streamReasoning, usage: streamUsage });
            } else if (chunk.kind === 'reasoning' && typeof chunk.reasoning === 'string' && chunk.reasoning.length > 0) {
              streamReasoning += chunk.reasoning;
              emit(hooks, { kind: 'assistant-delta', text: streamText, reasoning: streamReasoning, usage: streamUsage });
            } else if (chunk.kind === 'usage' && chunk.usage && typeof chunk.usage === 'object') {
              streamUsage = {
                inputTokens: Number(chunk.usage.inputTokens) || 0,
                outputTokens: Number(chunk.usage.outputTokens) || 0
              };
              emit(hooks, { kind: 'assistant-delta', text: streamText, reasoning: streamReasoning, usage: streamUsage });
            }
          });
        } else {
          reply = await ctx.ai.chat(requestBase);
        }
      } catch (err) {
        const errCode = err && typeof err.code === 'string' ? err.code : '';
        if (session.aborted || errCode === 'E_CANCELLED') {
          if (streamText.trim().length > 0 || streamReasoning.trim().length > 0) {
            const partial = createMessage('assistant', streamText, {
              reasoning: streamReasoning,
              toolCalls: [],
              stopped: true,
              usage: streamUsage || undefined
            });
            lastAssistantMsg = partial;
            session.messages.push(partial);
            emit(hooks, { kind: 'assistant', message: partial });
            await saveSession(ctx, session);
          }
          emit(hooks, { kind: 'status', text: '已停止' });
          break;
        }
        throw err;
      } finally {
        session.activeStreamId = '';
      }
      if (session.aborted) {
        emit(hooks, { kind: 'status', text: '已停止' });
        break;
      }
      const calls = normalizeCalls(reply.toolCalls);
      const replyUsage = reply && reply.usage && typeof reply.usage === 'object'
        ? {
            inputTokens: Number(reply.usage.inputTokens) || 0,
            outputTokens: Number(reply.usage.outputTokens) || 0
          }
        : streamUsage;
      const assistant = createMessage('assistant', reply.text || streamText || '', {
        reasoning: reply.reasoning || streamReasoning || '',
        toolCalls: calls,
        usage: replyUsage && (replyUsage.inputTokens > 0 || replyUsage.outputTokens > 0) ? replyUsage : undefined
      });
      lastAssistantMsg = assistant;

      if (calls.length === 0) {
        let vaultFiles = [];
        if (ctx.vault && typeof ctx.vault.listMarkdown === 'function') {
          try {
            vaultFiles = await ctx.vault.listMarkdown();
          } catch (_error) {
            vaultFiles = [];
          }
        }
        const knownList = Array.from(knownNotes.values());
        const extracted = extractCitations(assistant.content, knownList, vaultFiles);
        const fallbackNotes = contextRefs.filter((n) => n && n.path);
        const citations = mergeCitationsWithContext(extracted, fallbackNotes.length > 0 ? fallbackNotes : knownList);
        if (citations.length > 0) {
          assistant.citations = citations;
        }
        if (turnProposalIds.length > 0 && !attachedProposals) {
          assistant.proposalIds = turnProposalIds.slice();
          attachedProposals = true;
        }
      }

      session.messages.push(assistant);
      emit(hooks, { kind: 'assistant', message: assistant });
      await saveSession(ctx, session);
      if (calls.length === 0) {
        break;
      }
      const pushCancelledToolCalls = (startIndex) => {
        for (let j = startIndex; j < calls.length; j += 1) {
          const pending = calls[j];
          const cancelOutcome = {
            title: pending.name,
            subtitle: '已停止',
            text: '已由用户停止执行，未运行该工具。',
            isError: true
          };
          const cancelMessage = createMessage('tool', cancelOutcome.text, {
            toolCallId: pending.id,
            toolName: pending.name,
            isError: true,
            title: cancelOutcome.title,
            subtitle: cancelOutcome.subtitle
          });
          session.messages.push(cancelMessage);
          emit(hooks, { kind: 'tool-end', call: pending, outcome: cancelOutcome, message: cancelMessage });
        }
      };

      for (let i = 0; i < calls.length; i += 1) {
        if (session.aborted) {
          pushCancelledToolCalls(i);
          await saveSession(ctx, session);
          break;
        }
        const call = calls[i];
        emit(hooks, { kind: 'tool-start', call });
        let args = {};
        try {
          args = parseJson(call.arguments, {});
          if (!args || typeof args !== 'object' || Array.isArray(args)) {
            args = {};
          }
        } catch (error) {
          args = {};
        }
        const outcome = await executeTool(ctx, session, call.name, args, toolHooks);
        const toolMessage = createMessage('tool', outcome.text, {
          toolCallId: call.id,
          toolName: call.name,
          isError: outcome.isError === true,
          title: outcome.title,
          subtitle: outcome.subtitle
        });
        session.messages.push(toolMessage);
        emit(hooks, { kind: 'tool-end', call, outcome, message: toolMessage });
        if (session.aborted && i + 1 < calls.length) {
          pushCancelledToolCalls(i + 1);
          await saveSession(ctx, session);
          break;
        }
        await saveSession(ctx, session);
        if (session.aborted) {
          break;
        }
      }
      if (session.aborted) {
        emit(hooks, { kind: 'status', text: '已停止' });
        break;
      }
      if (step === MAX_STEPS - 1) {
        const limitExtra = turnProposalIds.length > 0 && !attachedProposals
          ? { proposalIds: turnProposalIds.slice() }
          : undefined;
        if (limitExtra) { attachedProposals = true; }
        session.messages.push(createMessage('assistant',
          '已达到单轮工具调用上限。请缩小任务范围后继续，或让我先给出当前结论。', limitExtra));
        emit(hooks, { kind: 'assistant-limit' });
        await saveSession(ctx, session);
      }
    }
  } finally {
    if (!attachedProposals && turnProposalIds.length > 0 && lastAssistantMsg) {
      lastAssistantMsg.proposalIds = turnProposalIds.slice();
      attachedProposals = true;
    }
    session.aborted = false;
    session.activeStreamId = '';
    await saveSession(ctx, session);
    emit(hooks, { kind: 'done' });
  }
}

function stopTurn(session, ctx) {
  if (!session || typeof session !== 'object') { return false; }
  session.aborted = true;
  const streamId = typeof session.activeStreamId === 'string' ? session.activeStreamId : '';
  if (streamId && ctx && ctx.ai && typeof ctx.ai.cancel === 'function') {
    try {
      const p = ctx.ai.cancel(streamId);
      if (p && typeof p.catch === 'function') { p.catch(() => {}); }
    } catch (_error) {
      // Best-effort cancellation must never throw into UI handlers.
    }
  }
  return true;
}

module.exports = { imagesFitRequest, runTurn, stopTurn, MAX_STEPS, normalizeCalls, injectTurnContext, errorText };
