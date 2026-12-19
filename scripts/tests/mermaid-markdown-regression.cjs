// M2 Step 6: Offline Mermaid SVG renderer, footnotes, transclusion cycle guard, and / slash completion.
const assert = require('node:assert/strict');
const { createSandbox } = require('./lib/plugin-sandbox.cjs');

const box = createSandbox();
box.reset();
const { NoteItem } = box.load('core/LexiModels');
const { LexiMermaidSvg } = box.load('core/LexiMermaidSvg');
const { MarkdownEngine } = box.load('core/MarkdownEngine');
const { LexiExportService } = box.load('core/LexiExportService');
const { LexiCompletion } = box.load('core/LexiCompletion');

let assertions = 0;
const ok = (v, m) => { assertions += 1; assert.ok(v, m); };
const eq = (a, b, m) => { assertions += 1; assert.deepEqual(a, b, m); };

// 1. Offline Mermaid SVG for all 5 diagram families + XML escaping!
const flowSvg = LexiMermaidSvg.renderSvg('flowchart LR\n  A[输入<tag>] -->|校验| B{通过?}\n  B -->|是| C((完成))', false);
ok(flowSvg.startsWith('<svg ') && flowSvg.endsWith('</svg>'), 'flowchart outputs valid SVG');
ok(flowSvg.includes('输入&lt;tag&gt;'), 'XML special characters escaped safely');
ok(flowSvg.includes('<polygon'), 'diamond node rendered as polygon');
ok(flowSvg.includes('<circle'), 'circle node rendered as circle');
const chainedSvg = LexiMermaidSvg.renderSvg('flowchart TD\n  A[开始] --> B[处理] --> C[完成]', false);
ok(chainedSvg.includes('>开始<') && chainedSvg.includes('>处理<') && chainedSvg.includes('>完成<') && !chainedSvg.includes('--&gt;'), 'chained edges split into 3 separate nodes cleanly');

const seqSvg = LexiMermaidSvg.renderSvg('sequenceDiagram\n  Client->>Server: PUT manifest.enc\n  Server-->>Client: 201 Created', true);
ok(seqSvg.includes('PUT manifest.enc') && seqSvg.includes('#1E1C26'), 'sequenceDiagram renders dark theme SVG');

const pieSvg = LexiMermaidSvg.renderSvg('pie title 知识分布\n  "笔记" : 60\n  "导图" : 40', false);
ok(pieSvg.includes('知识分布') && pieSvg.includes('60%'), 'pie chart renders title & percentages');

const mindSvg = LexiMermaidSvg.renderSvg('mindmap\n  root((知萤 2.1))\n    同步\n      WebDAV\n    搜索\n      BM25', false);
ok(mindSvg.includes('WebDAV') && mindSvg.includes('BM25'), 'mindmap renders nested hierarchy');

const stateSvg = LexiMermaidSvg.renderSvg('stateDiagram-v2\n  [*] --> Editing\n  Editing --> Synced : save\n  Synced --> [*]', false);
ok(stateSvg.includes('Editing') && stateSvg.includes('Synced'), 'stateDiagram renders transitions');

const dataUri = LexiMermaidSvg.renderDataUri('flowchart TD\nA --> B', false);
ok(dataUri.startsWith('data:image/svg+xml;base64,'), 'renderDataUri produces base64 SVG data URI');

// 2. Footnotes inline spans + block definitions + PDF export HTML!
const md = [
  '这是一段带脚注的正文[^1]，引用自规范。',
  '',
  '```mermaid',
  'flowchart TD',
  '  Start[起点] --> End[终点]',
  '```',
  '',
  '[^1]: 知萤 2.1 端到端加密协议说明。'
].join('\n');
const blocks = MarkdownEngine.parseBlocks(md);
ok(blocks.some((b) => b.kind === 'footnote-def' && b.meta === '1'), 'footnote definition parsed as footnote-def block');
const spans = MarkdownEngine.inlineSpans('带脚注[^1]的句子');
ok(spans.some((s) => s.kind === 'footnote' && s.target === '1'), 'inline footnote ref parsed');

const note = new NoteItem();
note.id = 'n-m2';
note.title = '高级语法测试';
note.content = md;
const pdfHtml = LexiExportService.buildPdfHtml(note);
ok(pdfHtml.includes('<sup class="footnote-ref">[1]</sup>'), 'PDF HTML renders superscript footnote ref');
ok(pdfHtml.includes('class="footnote-def"') && pdfHtml.includes('端到端加密协议说明'), 'PDF HTML renders footnote definition');
ok(pdfHtml.includes('class="mermaid-block"') && pdfHtml.includes('<svg '), 'PDF HTML embeds offline vector Mermaid SVG');

// 3. Transclusion with heading extraction & cycle protection!
const nA = new NoteItem();
nA.id = 'na'; nA.title = '设计文档';
nA.content = '# 设计文档\n## 核心原理\n采用三方合并避免覆盖。\n## 其他\n忽略部分';
const nB = new NoteItem();
nB.id = 'nb'; nB.title = '循环笔记';
nB.content = '![[循环笔记]]';

const section = MarkdownEngine.resolveTransclusion('设计文档#核心原理', [nA, nB]);
ok(section.includes('三方合并避免覆盖') && !section.includes('忽略部分'), 'transclusion extracts only requested heading section');
const cycleMsg = MarkdownEngine.resolveTransclusion('循环笔记', [nA, nB], new Set(['nb']), 1);
ok(cycleMsg.includes('循环嵌入'), 'transclusion guards against infinite self/mutual cycles');

// 4. WYSIWYG / Slash command completion!
const slashCtx = LexiCompletion.context('第一行\n/mer', 8, 8);
eq(slashCtx.kind, 'slash', '/mer triggers slash completion context');
eq(slashCtx.query, 'mer', 'slash query extracted');
const candidates = LexiCompletion.candidates(slashCtx, [nA], 'na');
ok(candidates.length >= 1 && candidates[0].id === 'slash-mermaid', 'slash completion filters to /mermaid');
const applied = LexiCompletion.apply('第一行\n/mer', slashCtx, candidates[0]);
ok(applied.text.includes('```mermaid'), 'applying slash candidate inserts Mermaid template');

// URL with slash must NOT trigger slash completion!
const urlCtx = LexiCompletion.context('参考 https://example.com/mer', 26, 26);
eq(urlCtx.kind, '', 'URL path slash does not trigger slash menu');

console.log(`mermaid-markdown-regression: ${assertions} assertions passed`);
