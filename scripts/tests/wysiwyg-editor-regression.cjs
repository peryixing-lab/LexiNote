const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const ts = require(process.env.LEXI_TYPESCRIPT || '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript');
const core = path.resolve(__dirname, '../../entry/src/main/ets/core');
const cache = new Map();

function load(name) {
  if (cache.has(name)) return cache.get(name);
  const filename = path.join(core, name + '.ets');
  const js = ts.transpileModule(fs.readFileSync(filename, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 }
  }).outputText;
  const mod = { exports: {} };
  cache.set(name, mod.exports);
  vm.runInThisContext('(function(require,module,exports){' + js + '\n})', { filename })(
    spec => load(spec.slice(2)),
    mod,
    mod.exports
  );
  cache.set(name, mod.exports);
  return mod.exports;
}

const { LexiRichMarkdown: R, LexiRichBlockModel, LexiRichRun } = load('LexiRichMarkdown');

const tests = [
  ['paragraph inline styles parse without syntax markers and serialize losslessly', () => {
    const raw = '这是 **粗体**、*斜体*、~~删除~~、==高亮==、<mark data-color="blue">蓝标</mark>、`code`、[[目标笔记]]、[[引用#小节|别名]]、[官网](https://example.com) 和 $x^2 + y^2$。';
    const model = R.parseBlock(raw);
    assert.equal(model.kind, 'paragraph');
    const plain = R.plainTextOfRuns(model.runs);
    assert.equal(plain, '这是 粗体、斜体、删除、高亮、蓝标、code、目标笔记、别名、官网 和 $x^2 + y^2$。');
    assert.ok(!plain.includes('**'));
    assert.ok(!plain.includes('~~'));
    assert.ok(!plain.includes('=='));
    assert.ok(!plain.includes('<mark'));
    assert.ok(!plain.includes('[['));
    assert.equal(R.serializeBlock(model), raw);
  }],

  ['nested emphasis runs serialize without delimiter collisions', () => {
    const raw = '**加粗与 *斜体*** 以及 ***斜粗体***';
    const model = R.parseBlock(raw);
    assert.equal(R.plainTextOfRuns(model.runs), '加粗与 斜体 以及 斜粗体');
    const out = R.serializeBlock(model);
    assert.equal(out, '**加粗与 *斜体*** 以及 ***斜粗体***');
    assert.equal(R.plainTextOfRuns(R.parseBlock(out).runs), '加粗与 斜体 以及 斜粗体');
  }],

  ['headings H1-H6 strip hashes in WYSIWYG and serialize cleanly', () => {
    for (let level = 1; level <= 6; level++) {
      const prefix = '#'.repeat(level) + ' ';
      const model = R.parseBlock(prefix + '**核心**标题');
      assert.equal(model.kind, 'heading');
      assert.equal(model.headingLevel, level);
      assert.equal(R.plainTextOfRuns(model.runs), '核心标题');
      assert.equal(R.serializeBlock(model), prefix + '**核心**标题');
    }
    const emptyH1 = R.parseBlock('# ');
    assert.equal(emptyH1.kind, 'heading');
    assert.equal(emptyH1.headingLevel, 1);
    assert.equal(R.serializeBlock(emptyH1), '# ');
  }],

  ['lists, ordered items, and todos edit visually and compute enter continuations', () => {
    const todo = R.parseBlock('  - [x] 完成 **WYSIWYG**');
    assert.equal(todo.kind, 'todo');
    assert.equal(todo.indent, '  ');
    assert.equal(todo.checked, true);
    assert.equal(R.plainTextOfRuns(todo.runs), '完成 WYSIWYG');
    assert.equal(R.serializeBlock(todo), '  - [x] 完成 **WYSIWYG**');
    assert.equal(R.nextBlockAfterEnter(todo), '  - [ ] ');

    const ordered = R.parseBlock('3. 第三项');
    assert.equal(ordered.kind, 'ordered');
    assert.equal(ordered.orderedNumber, '3');
    assert.equal(R.nextBlockAfterEnter(ordered), '4. ');

    const bullet = R.parseBlock('* 项目');
    assert.equal(bullet.kind, 'bullet');
    assert.equal(R.nextBlockAfterEnter(bullet), '* ');
  }],

  ['quotes and callouts preserve markers, kind, title, and multi-line content', () => {
    const quote = R.parseBlock('> 第一行 **引用**\n> 第二行');
    assert.equal(quote.kind, 'quote');
    assert.equal(R.plainTextOfRuns(quote.runs), '第一行 引用\n第二行');
    assert.equal(R.serializeBlock(quote), '> 第一行 **引用**\n> 第二行');

    const callout = R.parseBlock('> [!TIP] 技巧\n> 使用可视化编辑');
    assert.equal(callout.kind, 'callout');
    assert.equal(callout.calloutKind, 'TIP');
    assert.equal(callout.calloutTitle, '技巧');
    assert.equal(R.plainTextOfRuns(callout.runs), '使用可视化编辑');
    assert.equal(R.serializeBlock(callout), '> [!TIP] 技巧\n> 使用可视化编辑');
  }],

  ['tables support cell editing, pipe escaping, row/column mutations, and alignment', () => {
    const raw = '| 名称 | 数值 |\n| :--- | ---: |\n| A | 10 |';
    let table = R.parseBlock(raw);
    assert.equal(table.kind, 'table');
    assert.deepEqual(table.tableAlignments, ['left', 'right']);
    table = R.tableMutate(table, 'update-cell', 1, 0, 'x|y');
    table = R.tableMutate(table, 'add-row', 1, 0);
    table = R.tableMutate(table, 'update-cell', 2, 0, 'B');
    table = R.tableMutate(table, 'update-cell', 2, 1, '20');
    table = R.tableMutate(table, 'add-col', 0, 1);
    table = R.tableMutate(table, 'align-center', 0, 2);
    const out = R.serializeBlock(table);
    assert.equal(out, '| 名称 | 数值 | 列 3 |\n| :--- | ---: | :---: |\n| x\\|y | 10 |  |\n| B | 20 |  |');

    table = R.tableMutate(table, 'del-row', 1, 0);
    table = R.tableMutate(table, 'del-col', 0, 2);
    assert.equal(table.tableRows.length, 2);
    assert.equal(table.tableRows[0].length, 2);
  }],

  ['display math blocks strip delimiters for editing and preserve original fences', () => {
    const d1 = R.parseBlock('$$\nE = mc^2\n$$');
    assert.equal(d1.kind, 'formula');
    assert.equal(d1.formulaBody, 'E = mc^2');
    d1.formulaBody = 'a^2 + b^2 = c^2';
    assert.equal(R.serializeBlock(d1), '$$\na^2 + b^2 = c^2\n$$');

    const d2 = R.parseBlock('\\[\n\\int_0^1 x dx\n\\]');
    assert.equal(d2.kind, 'formula');
    assert.equal(R.serializeBlock(d2), '\\[\n\\int_0^1 x dx\n\\]');

    const env = R.parseBlock('\\begin{align}\na &= 1\\\\\nb &= 2\n\\end{align}');
    assert.equal(env.kind, 'formula');
    assert.equal(R.serializeBlock(env), '\\begin{align}\na &= 1\\\\\nb &= 2\n\\end{align}');
  }],

  ['toggleInlineFormat applies and reverses marks cleanly without syntax exposure', () => {
    let runs = R.parseInlineRuns('这是重点内容');
    let res = R.toggleInlineFormat(runs, 2, 4, 'bold');
    assert.equal(R.serializeInlineRuns(res.runs), '这是**重点**内容');
    res = R.toggleInlineFormat(res.runs, 2, 4, 'italic');
    assert.equal(R.serializeInlineRuns(res.runs), '这是***重点***内容');
    res = R.toggleInlineFormat(res.runs, 2, 4, 'bold');
    assert.equal(R.serializeInlineRuns(res.runs), '这是*重点*内容');
    res = R.toggleInlineFormat(res.runs, 2, 4, 'clear-format');
    assert.equal(R.serializeInlineRuns(res.runs), '这是重点内容');

    const emptyRes = R.toggleInlineFormat([], 0, 0, 'highlight');
    assert.equal(R.plainTextOfRuns(emptyRes.runs), '重点内容');
    assert.equal(emptyRes.selectionStart, 0);
    assert.equal(emptyRes.selectionEnd, 4);
    assert.equal(R.serializeInlineRuns(emptyRes.runs), '==重点内容==');
  }],

  ['applyBlockTransform switches block types while preserving inline styles', () => {
    let m = R.parseBlock('普通 **文本**');
    m = R.applyBlockTransform(m, 'h2');
    assert.equal(R.serializeBlock(m), '## 普通 **文本**');
    m = R.applyBlockTransform(m, 'todo');
    assert.equal(R.serializeBlock(m), '- [ ] 普通 **文本**');
    m = R.applyBlockTransform(m, 'todo');
    assert.equal(R.serializeBlock(m), '- [x] 普通 **文本**');
    m = R.applyBlockTransform(m, 'quote');
    assert.equal(R.serializeBlock(m), '> 普通 **文本**');
    m = R.applyBlockTransform(m, 'heading-clear');
    assert.equal(R.serializeBlock(m), '普通 **文本**');
  }],

  ['applyTypingShorthand converts block prefixes and inline delimiters live', () => {
    let p = R.parseBlock('# 第一章');
    // parseBlock sees '# 第一章' as heading; simulate typing '# 第一章' inside an active paragraph:
    const rawPara = new LexiRichBlockModel();
    const r = new LexiRichRun();
    r.text = '## 小节标题';
    rawPara.runs = [r];
    let res = R.applyTypingShorthand(rawPara, 8);
    assert.equal(res.matched, true);
    assert.equal(res.model.kind, 'heading');
    assert.equal(res.model.headingLevel, 2);
    assert.equal(R.plainTextOfRuns(res.model.runs), '小节标题');
    assert.equal(res.caretOffset, 5);
    assert.equal(R.serializeBlock(res.model), '## 小节标题');

    // Simulate typing '- ' then '[ ] 任务':
    const b = new LexiRichBlockModel();
    const r2 = new LexiRichRun();
    r2.text = '- ';
    b.runs = [r2];
    let step1 = R.applyTypingShorthand(b, 2);
    assert.equal(step1.matched, true);
    assert.equal(step1.model.kind, 'bullet');
    const r3 = new LexiRichRun();
    r3.text = '[ ] 任务';
    step1.model.runs = [r3];
    let step2 = R.applyTypingShorthand(step1.model, 4);
    assert.equal(step2.matched, true);
    assert.equal(step2.model.kind, 'todo');
    assert.equal(R.serializeBlock(step2.model), '- [ ] 任务');

    // Inline shorthand '**加粗**'
    const inl = new LexiRichBlockModel();
    const r4 = new LexiRichRun();
    r4.text = '前置 **加粗**';
    inl.runs = [r4];
    const inlRes = R.applyTypingShorthand(inl, 9);
    assert.equal(inlRes.matched, true);
    assert.equal(R.plainTextOfRuns(inlRes.model.runs), '前置 加粗');
    assert.equal(inlRes.caretOffset, 5);
    assert.equal(R.serializeBlock(inlRes.model), '前置 **加粗**');
  }],

  ['offset mapping converts accurately between Markdown and plain rich text', () => {
    const raw = '## 前言 **重点** 尾注';
    const model = R.parseBlock(raw);
    const plainIdx = R.markdownOffsetToPlainOffset(raw, raw.indexOf('重点'));
    assert.equal(plainIdx, 3);
    assert.equal(R.plainOffsetToMarkdownOffset(model, plainIdx), raw.indexOf('重点'));
  }],

  ['isBoldFontWeight handles both OHOS FontWeight enums (0..14) and CSS weights cleanly', () => {
    // Non-heading: Bold=9, Bolder=11, 600..900 ordinals (5..8) and CSS (>=600) are bold; Regular=14, Normal=10, Medium=13, Lighter=12, 100..500 (0..4) are not.
    for (const w of [5, 6, 7, 8, 9, 11, 600, 700, 800, 900]) {
      assert.equal(R.isBoldFontWeight(w, false), true, `expected bold for paragraph weight ${w}`);
    }
    for (const w of [0, 1, 2, 3, 4, 10, 12, 13, 14, 100, 400, 500, NaN]) {
      assert.equal(R.isBoldFontWeight(w, false), false, `expected non-bold for paragraph weight ${w}`);
    }
    // Heading: base weight uses Bold=9 / 700=6, so only 800=7 / 900=8 / Bolder=11 / CSS>=800 are inline bold.
    for (const w of [7, 8, 11, 800, 900]) {
      assert.equal(R.isBoldFontWeight(w, true), true, `expected inline bold for heading weight ${w}`);
    }
    for (const w of [5, 6, 9, 10, 12, 13, 14, 600, 700, NaN]) {
      assert.equal(R.isBoldFontWeight(w, true), false, `expected heading base/non-bold for weight ${w}`);
    }
  }],

  ['editor UI bindings keep @State block reactivity and separate bindSheet hosts', () => {
    const etsRoot = path.resolve(__dirname, '../../entry/src/main/ets');
    const blockEditorsSrc = fs.readFileSync(path.join(etsRoot, 'components/LexiRichBlockEditors.ets'), 'utf8');
    assert.ok(blockEditorsSrc.includes('LexiRichMarkdown.isBoldFontWeight('));
    assert.ok(!blockEditorsSrc.includes('st.fontWeight >= 600'));

    const liveSrc = fs.readFileSync(path.join(etsRoot, 'components/LexiLiveMarkdownEditor.ets'), 'utf8');
    assert.ok(liveSrc.includes('@State private activeBlockKind: string'));
    assert.ok(liveSrc.includes('@State private hasBodyContent: boolean'));
    const buildBody = liveSrc.slice(liveSrc.indexOf('  build() {'));
    assert.ok(buildBody.includes("this.activeBlockKind === 'table'"));
    assert.ok(buildBody.includes('this.hasBodyContent'));
    assert.ok(!buildBody.includes('this.activeRange.kind'));
    assert.ok(!buildBody.includes('LexiLiveMarkdown.hasBody(this.documentText)'));

    for (const rel of ['pages/NoteEditorPage.ets', 'components/LexiWorkspaceEditor.ets']) {
      const uiSrc = fs.readFileSync(path.join(etsRoot, rel), 'utf8');
      assert.ok(!/\}\)\s*\n\s*\.bindSheet\(/.test(uiSrc), `${rel} must not chain .bindSheet directly after another .bindSheet`);
      const totalSheets = (uiSrc.match(/\.bindSheet\(\$\$/g) || []).length;
      const dedicatedHosts = (uiSrc.match(/Column\(\)\s*\{\s*\}\.width\(0\)\.height\(0\)\s*\n\s*\.bindSheet\(\$\$/g) || []).length;
      assert.equal(dedicatedHosts, totalSheets, `${rel} must mount every .bindSheet on its own zero-size host`);
    }
  }]
];

for (const [name, fn] of tests) {
  fn();
  console.log('PASS ' + name);
}
console.log(`${tests.length} wysiwyg-editor regression groups passed.`);
