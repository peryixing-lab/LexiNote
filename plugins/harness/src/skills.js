'use strict';

/**
 * Bundled skills. Skills are prompt fragments the model can load on demand through the
 * `skill` tool. They are plain data: no code, no file access, no network.
 *
 * Ported from the built-in Harness catalogue and trimmed to the Markdown-only surface a
 * plugin actually has (no mind map / canvas / form tools).
 */

const SKILLS = [
  {
    name: 'note-organizer',
    description: '整理单篇笔记：摘要、结构、待办、双链与标签建议',
    whenToUse: '用户要求整理、润色、提炼、拆分或补全一篇笔记时',
    content: [
      '# 笔记整理',
      '',
      '## 步骤',
      '1. 先用 `read_note` 读取原文，不要凭标题猜测内容。',
      '2. 给出 3-6 条要点摘要，保留原文事实，不补充原文没有的信息。',
      '3. 指出结构问题：标题层级、重复段落、过长列表、缺失的结论。',
      '4. 提取未完成任务（`- [ ]`）并整理成可执行行动项。',
      '5. 建议 1-3 条 `[[双链]]`：只能引用 `list_notes` / `search_notes` 里真实存在的笔记；正文引用使用 `[标题](相对路径.md)`。',
      '6. 建议标签时优先复用笔记里已有的标签。',
      '',
      '## 写入规则',
      '- 当用户要求修改、整理写入、创建笔记或生成思维导图时，直接调用 `update_note`、`append_to_note`、`create_note` 或 `create_mindmap` 执行生效（笔记变更会自动生成可撤销记录）。',
      '- 遇到 `E_CONFLICT` 就重新读取后再更新；遇到 `E_PERMISSION_DENIED` 提示用户检查权限。',
      '- 不删除用户的段落，除非用户明确要求。'
    ].join('\n')
  },
  {
    name: 'daily-review',
    description: '生成今日回顾：今日改动、未完成任务、下一步',
    whenToUse: '用户询问“今天做了什么”“今日回顾”“这周进展”时',
    content: [
      '# 今日回顾',
      '',
      '## 步骤',
      '1. 用 `list_notes` 获取笔记列表，按 mtime 找出今天/本周更新的笔记。',
      '2. 对 3-5 篇最重要的笔记用 `read_note` 读取，提炼进展。',
      '3. 汇总未完成任务（`- [ ]`），按“今天 / 本周 / 稍后”分组。',
      '4. 给出 1-3 个下一步建议，每条都能在 30 分钟内开始。',
      '5. 如果用户要求保存，直接用 `create_note` 写入 `今日/<日期>.md`（目录必须已存在，否则写根目录；写入后自动生成可撤销 Diff 卡片）。',
      '',
      '## 约束',
      '- 没有数据的日期不要编造；明确写“没有找到相关记录”。',
      '- 不做价值判断，只陈述笔记里的内容。'
    ].join('\n')
  },
  {
    name: 'knowledge-graph',
    description: '查找相关笔记并补充真实存在的双链',
    whenToUse: '用户要求找关联、建立知识图谱、补充反向链接时',
    content: [
      '# 知识关联',
      '',
      '## 步骤',
      '1. 用 `read_note` 读取目标笔记，提取 3-8 个核心概念。',
      '2. 用 `search_notes` 分别搜索这些概念，记录命中的真实路径。',
      '3. 只保留确实相关的笔记，说明关联理由（共同概念/因果/上下游）。',
      '4. 给出建议插入的双链位置（引用原句或标题）。',
      '5. 用户明确要求写入时，直接调用写入工具并保持原有 Markdown 结构（写入后自动生成可撤销 Diff 卡片）。',
      '',
      '## 红线',
      '- 绝不链接不存在的笔记（不要凭想象创建 `[[标题]]`）。',
      '- 不批量改写；一次只处理用户指定的笔记。'
    ].join('\n')
  }
];

const SKILL_FOLDERS = ['skills/', '技能/', '_skills/', '.skills/'];
const MAX_VAULT_SKILLS = 24;

function isVaultSkillPath(rawPath) {
  if (typeof rawPath !== 'string') { return false; }
  const lower = rawPath.replace(/\\/g, '/').replace(/^\/+/, '').toLowerCase();
  if (!lower.endsWith('.md')) { return false; }
  for (const prefix of SKILL_FOLDERS) {
    if (lower.startsWith(prefix)) { return true; }
  }
  return false;
}

function parseSkillMarkdown(raw, fallbackName, path) {
  const source = typeof raw === 'string' ? raw : '';
  let name = '';
  let description = '';
  let whenToUse = '';
  let body = source;
  const fmMatch = source.match(/^---\r?\n([\s\S]*?)\r?\n---\r?\n?([\s\S]*)$/);
  if (fmMatch) {
    const lines = fmMatch[1].split(/\r?\n/);
    for (const line of lines) {
      const m = line.match(/^\s*([A-Za-z0-9_-]+)\s*:\s*(.*)\s*$/);
      if (!m) { continue; }
      const key = m[1].toLowerCase();
      const val = m[2].trim().replace(/^['"]|['"]$/g, '');
      if (key === 'name' || key === 'id') { name = val; }
      else if (key === 'description' || key === 'desc') { description = val; }
      else if (key === 'whentouse' || key === 'when_to_use' || key === 'trigger') { whenToUse = val; }
    }
    body = fmMatch[2].trim();
  } else {
    body = source.trim();
  }
  const cleanName = (name || fallbackName || 'custom-skill')
    .trim()
    .toLowerCase()
    .replace(/\.md$/i, '')
    .replace(/\s+/g, '-')
    .slice(0, 48);
  const firstHeading = body.match(/^#\s+(.+)$/m);
  const firstLine = body.split(/\r?\n/).map((l) => l.replace(/^#+\s*/, '').trim()).find(Boolean) || '';
  return {
    name: cleanName || 'custom-skill',
    description: description || (firstHeading ? firstHeading[1].trim() : firstLine).slice(0, 80) || '自定义知识库技能',
    whenToUse: whenToUse || '用户显式调用该技能或匹配相关写作/整理任务时',
    content: body.slice(0, 8000),
    source: 'vault',
    path: path || ''
  };
}

async function discoverVaultSkills(ctx) {
  if (!ctx || !ctx.vault || typeof ctx.vault.listMarkdown !== 'function' || typeof ctx.vault.read !== 'function') {
    return [];
  }
  if (ctx.capabilities && typeof ctx.capabilities.has === 'function' && !ctx.capabilities.has('vault.read')) {
    return [];
  }
  let files = [];
  try {
    files = await ctx.vault.listMarkdown();
  } catch (_err) {
    return [];
  }
  if (!Array.isArray(files)) { return []; }
  const skillFiles = files.filter((ref) => ref && isVaultSkillPath(ref.path)).slice(0, MAX_VAULT_SKILLS);
  const custom = [];
  for (const ref of skillFiles) {
    try {
      const content = await ctx.vault.read(ref);
      const baseName = String(ref.name || ref.path || '').split('/').pop().replace(/\.md$/i, '');
      const parsed = parseSkillMarkdown(content, baseName, ref.path);
      if (parsed.content.length > 0) {
        custom.push(parsed);
      }
    } catch (_err) {
      // Skip unreadable skill files.
    }
  }
  return custom;
}

async function resolveSkills(ctx) {
  const custom = await discoverVaultSkills(ctx);
  if (custom.length === 0) { return SKILLS.slice(); }
  const merged = new Map();
  for (const builtin of SKILLS) {
    merged.set(builtin.name, Object.assign({ source: 'builtin' }, builtin));
  }
  for (const item of custom) {
    merged.set(item.name, item);
  }
  return Array.from(merged.values());
}

function findSkill(name, list) {
  const target = typeof name === 'string' ? name.trim().toLowerCase() : '';
  const source = Array.isArray(list) ? list : SKILLS;
  return source.find((skill) => skill.name === target) || null;
}

async function findSkillAsync(ctx, name) {
  const all = await resolveSkills(ctx);
  return findSkill(name, all);
}

function catalog(list) {
  const source = Array.isArray(list) ? list : SKILLS;
  return source.map((skill) => {
    const tag = skill.source === 'vault' ? ' [知识库]' : '';
    return `- ${skill.name}${tag}：${skill.description}`;
  }).join('\n');
}

module.exports = {
  SKILLS,
  SKILL_FOLDERS,
  isVaultSkillPath,
  parseSkillMarkdown,
  discoverVaultSkills,
  resolveSkills,
  findSkill,
  findSkillAsync,
  catalog
};
