'use strict';

const { definePlugin } = require('@lexinote/sdk');
const {
  loadSession,
  saveSession,
  createSession,
  ensureSystem,
  buildSystemPrompt
} = require('./session');
const { createViewController } = require('./view');
const { loadChanges } = require('./changes');
const { createProfileContext } = require('./profile-store');
const { createLocalContext, compactLookups } = require('./local-store');
let cleanupController = null;

/**
 * Harness — a standalone LexiNote agent plugin.
 *
 * What lives here: the agent loop, tools, skills, session persistence and chat view.
 * What lives in the host: model transport (`ai.inference`), the active API binding, the plugin
 * WebView and the sidebar surface (`ui.views`). Removing this plugin removes the agent;
 * the host has no fallback chat.
 */
module.exports = definePlugin({
  async activate(ctx) {
    // Fail fast with the code the plugin panel already understands, instead of booting
    // without the capabilities that make the view/commands useful.
    const required = ['ai.inference', 'ui.views', 'plugin.storage'];
    const missing = required.filter((capability) => !ctx.capabilities.has(capability));
    if (missing.length > 0) {
      throw new Error(`E_PERMISSION_DENIED: Harness 需要能力 ${missing.join('、')}；` +
        '请在 设置 → 插件 → Harness → 能力与诊断 中授权后重试');
    }

    ctx = createProfileContext(createLocalContext(ctx));
    await compactLookups(ctx);

    const holder = {
      session: await loadSession(ctx),
      changesStore: await loadChanges(ctx)
    };
    ensureSystem(holder.session, buildSystemPrompt(ctx));
    const controller = createViewController(ctx, holder);
    cleanupController = controller;

    function subscribeContextEvent(eventName, requiredCapability) {
      if (!ctx.events || typeof ctx.events.on !== 'function') { return; }
      if (requiredCapability && !ctx.capabilities.has(requiredCapability)) { return; }
      try {
        const sub = ctx.events.on(eventName, () => {
          controller.scheduleContextRefresh();
        });
        if (sub && sub.ready && typeof sub.ready.catch === 'function') {
          sub.ready.catch(() => {});
        }
        ctx.subscriptions.add(sub);
      } catch (_error) {}
    }

    subscribeContextEvent('workspace.active-file-changed', 'workspace.views');
    subscribeContextEvent('editor.changed', 'editor.read');
    subscribeContextEvent('vault.created', 'vault.read');
    subscribeContextEvent('vault.modified', 'vault.read');
    subscribeContextEvent('vault.renamed', 'vault.read');
    subscribeContextEvent('vault.deleted', 'vault.read');

    const view = ctx.views.register({
      id: 'harness',
      title: 'Harness',
      render(container) {
        return controller.mount(container);
      }
    });
    ctx.subscriptions.add(view);

    if (ctx.capabilities.has('ui.commands')) {
      ctx.subscriptions.add(ctx.commands.register({
        id: 'harness-open',
        title: 'Harness：打开对话',
        run: async () => {
          await view.ready;
          await ctx.views.open('harness');
        }
      }));

      ctx.subscriptions.add(ctx.commands.register({
        id: 'harness-new-session',
        title: 'Harness：新建会话',
        run: async () => {
          const created = await controller.resetSession();
          await view.ready;
          await ctx.views.open('harness');
          if (created) { controller.notify('已新建 Harness 会话'); }
        }
      }));

      ctx.subscriptions.add(ctx.commands.register({
        id: 'harness-organize-active',
        title: 'Harness：整理当前笔记',
        run: async () => {
          await view.ready;
          await ctx.views.open('harness');
          let prompt = '请先调用 get_workspace_status 了解当前工作区，再告诉我可以从哪里开始。';
          try {
            const active = await ctx.workspace.activeFile();
            if (active && active.path) {
              prompt = `请先读取并引用「${active.path}」，给出摘要、结构问题与行动项。`;
            }
          } catch (error) {
            ctx.log('warn', `读取活动笔记失败：${(error && error.message) || error}`);
          }
          await controller.send(prompt);
          controller.notify('Harness 已完成本轮整理');
        }
      }));

      async function runInlineSelectionAction(actionLabel, instruction, preferReplace) {
        await view.ready;
        await ctx.views.open('harness');
        let selectedText = '';
        let inlineSelection;
        try {
          const activeEditor = ctx.editor && typeof ctx.editor.active === 'function'
            ? await ctx.editor.active()
            : null;
          if (activeEditor && typeof activeEditor.content === 'string' && activeEditor.selection) {
            const from = Math.max(0, Number(activeEditor.selection.from) || 0);
            const to = Math.max(from, Math.min(activeEditor.content.length, Number(activeEditor.selection.to) || from));
            if (to > from) {
              selectedText = activeEditor.content.slice(from, to);
              inlineSelection = { noteId: activeEditor.noteId, from, to, content: activeEditor.content };
            }
          }
        } catch (_err) {
          selectedText = '';
        }
        if (!selectedText.trim()) { controller.notify('请先选中要处理的文字'); return; }
        if (selectedText.length > 6000) { controller.notify('选区超过 6000 字，请分段处理'); return; }
        const prompt = preferReplace
            ? `${instruction}\n\n请直接调用 \`replace_selection\` 将修改后的文本写回当前选区（会自动生成可撤销卡片）：\n\n\`\`\`\n${selectedText}\n\`\`\``
            : `${instruction}\n\n当前选中文本：\n\n\`\`\`\n${selectedText}\n\`\`\``;
        await controller.send(prompt, { images: [], inlineSelection: preferReplace ? inlineSelection : undefined });
        controller.notify(`Harness 已完成${actionLabel}`);
      }

      ctx.subscriptions.add(ctx.commands.register({
        id: 'harness-inline-polish',
        title: 'Harness：润色选中内容',
        run: () => runInlineSelectionAction('润色', '请润色以下内容，使其更清晰、精炼、地道，保留原意与 Markdown 格式。', true)
      }));

      ctx.subscriptions.add(ctx.commands.register({
        id: 'harness-inline-summarize',
        title: 'Harness：总结选中内容',
        run: () => runInlineSelectionAction('总结', '请提炼以下内容的核心要点与结论（用简洁 Markdown 列表呈现）。', false)
      }));

      ctx.subscriptions.add(ctx.commands.register({
        id: 'harness-inline-translate',
        title: 'Harness：翻译选中内容',
        run: () => runInlineSelectionAction('翻译', '请将以下内容进行自然流畅的中英互译（中文译为英文，英文译为中文），保持原格式与术语准确。', true)
      }));

      ctx.subscriptions.add(ctx.commands.register({
        id: 'harness-inline-explain',
        title: 'Harness：解释选中内容',
        run: () => runInlineSelectionAction('解释', '请用通俗清晰的方式解释以下内容的核心概念、逻辑和背景。', false)
      }));

      ctx.subscriptions.add(ctx.commands.register({
        id: 'harness-ask-selection',
        title: 'Harness：针对当前选区提问',
        run: async () => {
          await view.ready;
          await ctx.views.open('harness');
          controller.focusComposerWithSelection && await controller.focusComposerWithSelection();
        }
      }));
    }

    await saveSession(ctx, holder.session);
    ctx.log('info', 'Harness 已启用：模型请求由宿主代办，插件不联网');
  },

  async deactivate() {
    if (cleanupController) { await cleanupController.dispose(); cleanupController = null; }
    // Subscriptions (view, commands) are released by the SDK in reverse order.
  }
});
