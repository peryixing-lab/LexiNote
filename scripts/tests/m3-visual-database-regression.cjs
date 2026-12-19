// M3 Regression: JSON Canvas 1.0 import/export, SVG exports, Graph ego-hop filter, and Database Table + CSV.
const assert = require('node:assert/strict');
const { createSandbox } = require('./lib/plugin-sandbox.cjs');

const box = createSandbox();
box.reset();

const {
  CanvasBoard,
  CanvasCard,
  CanvasEdge,
  GraphEdge,
  GraphNode,
  MindMapDoc,
  MindMapNode,
  NoteItem,
  NoteProperty
} = box.load('core/LexiModels');
const { LexiVisualExport } = box.load('core/LexiVisualExport');
const { LexiGraphFilter, LexiGraphFilterOptions } = box.load('core/LexiGraphFilter');
const { LexiDatabaseTable, LexiDatabaseQuery } = box.load('core/LexiDatabaseTable');

let assertions = 0;
const ok = (v, m) => { assertions += 1; assert.ok(v, m); };
const eq = (a, b, m) => { assertions += 1; assert.deepEqual(a, b, m); };

// 1. JSON Canvas 1.0 export & round-trip import (plus Obsidian file/link/group nodes)
const board = new CanvasBoard();
board.id = 'canvas-m3';
board.vaultId = 'v1';
board.title = '架构白板 <M3>';

const c1 = new CanvasCard();
c1.id = 'c1';
c1.title = '核心引擎';
c1.content = '支持 JSON Canvas 1.0 & SVG';
c1.x = 100;
c1.y = 80;
c1.colorTag = 'rose';
c1.noteRefTitle = '架构说明';

const c2 = new CanvasCard();
c2.id = 'c2';
c2.title = '数据表视图';
c2.content = '支持 CSV 导出';
c2.x = 420;
c2.y = 140;
c2.colorTag = 'teal';

const e1 = new CanvasEdge();
e1.id = 'e1';
e1.fromId = 'c1';
e1.toId = 'c2';
e1.label = '关联';

board.cards = [c1, c2];
board.edges = [e1];

const exportedJson = LexiVisualExport.exportCanvasToJsonCanvas(board);
const parsed = JSON.parse(exportedJson);
eq(parsed.nodes.length, 2, 'exported JSON Canvas has 2 nodes');
eq(parsed.edges.length, 1, 'exported JSON Canvas has 1 edge');
eq(parsed.nodes[0].color, '1', 'rose maps to JSON Canvas color 1');
eq(parsed.nodes[1].color, '4', 'teal maps to JSON Canvas color 4');

const roundTripped = LexiVisualExport.importCanvasFromJsonCanvas(exportedJson, 'v1', '回环白板');
eq(roundTripped.cards.length, 2, 'round-trip preserves 2 cards');
eq(roundTripped.edges.length, 1, 'round-trip preserves 1 edge');
eq(roundTripped.cards[0].title, '核心引擎', 'round-trip restores heading title');
eq(roundTripped.cards[0].colorTag, 'rose', 'round-trip restores rose colorTag');
eq(roundTripped.cards[1].colorTag, 'teal', 'round-trip restores teal colorTag');
eq(roundTripped.edges[0].label, '关联', 'round-trip preserves edge label');

// Import external Obsidian .canvas containing file / link / group nodes
const obsidianPayload = JSON.stringify({
  nodes: [
    { id: 'n-file', type: 'file', file: '设计/知萤架构.md', x: 0, y: 0, color: '5' },
    { id: 'n-link', type: 'link', url: 'https://jsoncanvas.org', x: 300, y: 0, color: '2' },
    { id: 'n-group', type: 'group', label: '分组 <A>', x: 0, y: 200 }
  ],
  edges: [
    { id: 'ed1', fromNode: 'n-file', toNode: 'n-link', label: '规范' }
  ]
});
const importedObs = LexiVisualExport.importCanvasFromJsonCanvas(obsidianPayload, 'v1', 'Obsidian 导入');
eq(importedObs.cards.length, 3, 'imports file/link/group Obsidian nodes');
eq(importedObs.cards[0].title, '知萤架构', 'file node extracts basename without .md');
eq(importedObs.cards[0].colorTag, 'indigo', 'color 5 maps to indigo');
eq(importedObs.cards[1].content, 'https://jsoncanvas.org', 'link node preserves URL');
eq(importedObs.cards[2].title, '分组 <A>', 'group node preserves label');

// 2. Vector SVG exports (Canvas, MindMap, Graph) + MindMap Markdown outline
const canvasSvg = LexiVisualExport.exportCanvasToSvg(board, true);
ok(canvasSvg.startsWith('<svg ') && canvasSvg.endsWith('</svg>'), 'Canvas SVG valid root');
ok(canvasSvg.includes('JSON Canvas 1.0 &amp; SVG'), 'Canvas SVG XML-escapes ampersand');
ok(canvasSvg.includes('#1C1A24'), 'Canvas dark SVG uses dark background');

const mind = new MindMapDoc();
mind.id = 'm1';
mind.title = '2.1 路线图';
mind.rootNodeId = 'r';
const r = new MindMapNode(); r.id = 'r'; r.text = '知萤 2.1 <核心>'; r.colorTag = 'purple';
const mA = new MindMapNode(); mA.id = 'a'; mA.parentId = 'r'; mA.text = '流式 AI'; mA.order = 0; mA.colorTag = 'indigo';
const mB = new MindMapNode(); mB.id = 'b'; mB.parentId = 'a'; mB.text = 'Harness 2.0'; mB.order = 0; mB.colorTag = 'teal';
mind.nodes = [r, mA, mB];

const mindSvg = LexiVisualExport.exportMindMapToSvg(mind, false);
ok(mindSvg.startsWith('<svg ') && mindSvg.endsWith('</svg>'), 'MindMap SVG valid');
ok(mindSvg.includes('知萤 2.1 &lt;核心&gt;'), 'MindMap SVG XML-escapes node labels');
const mindMd = LexiVisualExport.exportMindMapToMarkdown(mind);
ok(mindMd.includes('# 知萤 2.1 <核心>') && mindMd.includes('## 流式 AI') && mindMd.includes('- Harness 2.0'), 'MindMap Markdown outline preserves hierarchy');

// 3. Graph Ego-Hop Filter (1-hop vs 2-hop BFS, orphansOnly, tagFilter, SVG export)
const mkNode = (id, label, deg, tags = []) => {
  const n = new GraphNode();
  n.id = id; n.label = label; n.degree = deg; n.x = 0.5; n.y = 0.5; n.tags = tags;
  return n;
};
const mkEdge = (s, t) => {
  const e = new GraphEdge();
  e.sourceId = s; e.targetId = t; e.kind = 'link';
  return e;
};
const gNodes = [
  mkNode('A', '中心节点', 1, ['core']),
  mkNode('B', '一跳节点', 2, ['core']),
  mkNode('C', '二跳节点', 2, ['ext']),
  mkNode('D', '三跳节点', 1, ['ext']),
  mkNode('Z', '孤立节点', 0, ['orphan'])
];
const gEdges = [mkEdge('A', 'B'), mkEdge('B', 'C'), mkEdge('C', 'D')];

const hop1 = LexiGraphFilter.egoNeighborhood('A', gEdges, 1);
eq(Array.from(hop1).sort(), ['A', 'B'], '1-hop ego around A returns A,B');
const hop2 = LexiGraphFilter.egoNeighborhood('A', gEdges, 2);
eq(Array.from(hop2).sort(), ['A', 'B', 'C'], '2-hop ego around A returns A,B,C');

const optsHop1 = new LexiGraphFilterOptions();
optsHop1.selectedId = 'A';
optsHop1.maxHops = 1;
const f1 = LexiGraphFilter.filter(gNodes, gEdges, optsHop1);
eq(f1.nodes.map((n) => n.id).sort(), ['A', 'B'], 'filter maxHops=1 narrows nodes');
eq(f1.edges.length, 1, 'filter maxHops=1 keeps only A-B edge');

const optsOrphan = new LexiGraphFilterOptions();
optsOrphan.orphansOnly = true;
const fOrphan = LexiGraphFilter.filter(gNodes, gEdges, optsOrphan);
eq(fOrphan.nodes.map((n) => n.id), ['Z'], 'orphansOnly isolates Z');
eq(fOrphan.edges.length, 0, 'orphansOnly returns 0 edges');

const optsTag = new LexiGraphFilterOptions();
optsTag.tagFilter = 'core';
const fTag = LexiGraphFilter.filter(gNodes, gEdges, optsTag);
eq(fTag.nodes.map((n) => n.id).sort(), ['A', 'B'], 'tagFilter selects tagged nodes');

const filteredSvg = LexiGraphFilter.exportFilteredSvg(gNodes, gEdges, optsHop1, false);
ok(filteredSvg.startsWith('<svg ') && filteredSvg.includes('中心节点') && !filteredSvg.includes('三跳节点'), 'exportFilteredSvg renders only filtered subgraph');

// 4. Workspace Database Table & RFC-4180 CSV export
const n1 = new NoteItem();
n1.id = 'db-1';
n1.title = '发布清单, "2.1"';
n1.notebook = '工程';
n1.noteType = 'markdown';
n1.tags = ['release', 'v2.1'];
n1.properties = [new NoteProperty('priority', 'P0'), new NoteProperty('owner', 'Core')];
n1.content = '---\nstatus: done\n---\n核心发布任务内容';
n1.pinned = true;
n1.updatedAt = 1760000000000;

const n2 = new NoteItem();
n2.id = 'db-2';
n2.title = '图谱研究';
n2.notebook = '研究';
n2.noteType = 'study';
n2.tags = ['graph'];
n2.properties = [new NoteProperty('priority', 'P1')];
n2.content = '一跳与二跳子图实验记录超长正文内容测试字数统计';
n2.updatedAt = 1760000100000;

const nTrashed = new NoteItem();
nTrashed.id = 'db-trash';
nTrashed.title = '已删除';
nTrashed.trashedAt = 1760000050000;
nTrashed.properties = [new NoteProperty('ghost', '1')];

const cols = LexiDatabaseTable.discoverPropertyColumns([n1, n2, nTrashed]);
eq(cols[0], 'priority', 'most frequent property column ranks first');
ok(cols.includes('status') && cols.includes('owner'), 'discovers both inline YAML frontmatter and structured properties');
ok(!cols.includes('ghost'), 'ignores properties from trashed notes');

const qAll = new LexiDatabaseQuery();
qAll.sortBy = 'prop:priority';
qAll.ascending = true;
const sortedRows = LexiDatabaseTable.queryRows([n1, n2, nTrashed], qAll);
eq(sortedRows.map((row) => row.noteId), ['db-1', 'db-2'], 'skips trashed notes and sorts by custom property');

const qFilter = new LexiDatabaseQuery();
qFilter.propertyKey = 'status';
qFilter.propertyValue = 'done';
const doneRows = LexiDatabaseTable.queryRows([n1, n2, nTrashed], qFilter);
eq(doneRows.map((row) => row.noteId), ['db-1'], 'filters rows by frontmatter property value');

const csv = LexiDatabaseTable.exportCsv(sortedRows, cols);
ok(csv.startsWith('\uFEFF'), 'CSV starts with UTF-8 BOM');
ok(csv.includes('"发布清单, ""2.1"""'), 'RFC-4180 escapes commas and double quotes');
ok(csv.includes('priority') && csv.includes('P0') && csv.includes('done'), 'CSV includes dynamic property columns and values');

console.log(`M3 visual & database regression PASS (${assertions} assertions)`);
