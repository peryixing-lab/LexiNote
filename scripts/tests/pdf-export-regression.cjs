// HarmonyOS rich vector PDF export regression: HTML rendering, XSS safety, KaTeX math, tables, and createPdf bridge.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.env.LEXI_TYPESCRIPT ||
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript');

const ETS_ROOT = path.resolve(__dirname, '../../entry/src/main/ets');
const RAW_ROOT = path.resolve(__dirname, '../../entry/src/main/resources/rawfile/lexi-math');

let assertions = 0;
const ok = (cond, msg) => { assertions++; assert.ok(cond, msg); };
const eq = (a, b, msg) => { assertions++; assert.deepEqual(a, b, msg); };

const appStorage = new Map();
global.AppStorage = {
  get: (k) => appStorage.get(k),
  setOrCreate: (k, v) => appStorage.set(k, v)
};

const savedFiles = [];
const kitMocks = {
  '@kit.AbilityKit': { common: {} },
  '@kit.ArkWeb': { webview: { WebviewController: class {} } },
  '@kit.ArkTS': {
    util: {
      Base64Helper: class {
        encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); }
      }
    }
  },
  '@kit.CoreFileKit': {
    fileIo: {
      OpenMode: { READ_ONLY: 0, WRITE_ONLY: 2, TRUNC: 4 },
      accessSync: () => false,
      statSync: () => { throw new Error('ENOENT'); },
      open: async (p) => ({ fd: p }),
      write: async (fd, bytes) => { savedFiles.push({ path: fd, bytes: Buffer.from(bytes) }); },
      close: async () => {}
    },
    fileUri: { FileUri: class { constructor(u) { this.path = u; } } },
    picker: {
      DocumentViewPicker: class {
        async save(opts) { return [`/exports/${opts.newFileNames[0]}`]; }
      }
    }
  },
  '@kit.PDFKit': {
    pdfService: {
      TextStyle: class {},
      FontInfo: class {},
      PdfDocument: class {
        createDocument() { return true; }
        insertBlankPage() {}
        getPage() { return { addTextObject() {} }; }
        saveDocument() { return false; }
        releaseDocument() {}
      }
    }
  }
};

const cache = new Map();
function loadEts(rel) {
  const key = rel.replace(/\.ets$/, '');
  if (cache.has(key)) { return cache.get(key); }
  const source = fs.readFileSync(path.join(ETS_ROOT, `${key}.ets`), 'utf8');
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 }
  }).outputText;
  const mod = { exports: {} };
  cache.set(key, mod.exports);
  const req = (spec) => {
    if (kitMocks[spec]) { return kitMocks[spec]; }
    const resolved = path.posix.normalize(path.posix.join(path.posix.dirname(`${key}.ets`), spec));
    return loadEts(resolved);
  };
  vm.runInThisContext(`(function(require,module,exports){${js}\n})`, { filename: `${key}.ets` })(req, mod, mod.exports);
  return mod.exports;
}

const { LexiExportService } = loadEts('core/LexiExportService');
const { LexiPdfExportRenderer } = loadEts('core/LexiPdfExportRenderer');
const { NoteItem } = loadEts('core/LexiModels');

(async () => {
  // 1. Offline PDF shell assets exist with strict CSP and no inline scripts.
  const shellHtml = fs.readFileSync(path.join(RAW_ROOT, 'pdf-export.html'), 'utf8');
  const shellJs = fs.readFileSync(path.join(RAW_ROOT, 'pdf-export.js'), 'utf8');
  const shellCss = fs.readFileSync(path.join(RAW_ROOT, 'pdf-export.css'), 'utf8');
  ok(shellHtml.includes("script-src 'self'"), 'PDF shell enforces strict self-only script CSP');
  ok(shellHtml.includes('katex/katex.min.js'), 'PDF shell bundles offline KaTeX');
  ok(shellJs.includes('window.lexiRenderPdf') && shellJs.includes('window.lexiPdfBridge.ready'), 'PDF shell renders and signals readiness');
  ok(shellCss.includes('@page { size: A4;'), 'PDF stylesheet configures A4 paging');

  // 2. HTML builder renders Markdown blocks, KaTeX math, tables, callouts, checklists, and escapes XSS.
  const note = new NoteItem();
  note.title = '算法 <script>alert(1)</script> 笔记';
  note.notebook = '计算机';
  note.tags = ['数学', '算法'];
  note.updatedAt = Date.UTC(2026, 11, 12, 1, 0, 0);
  note.content = [
    '---',
    'id: n-1',
    'title: 算法笔记',
    '---',
    '# 一级标题',
    '',
    '行内 **加粗**、`code`、$E=mc^2$ 与 [安全链接](https://example.com) 及 [恶意](javascript:alert(1))。',
    '',
    '$$',
    '\\int_0^1 x^2 \\, dx = \\frac{1}{3}',
    '$$',
    '',
    '- [x] 已完成任务',
    '- [ ] 待办任务',
    '',
    '| 指标 | 数值 |',
    '| :--- | ---: |',
    '| 速度 | 100 |',
    '',
    '> [!NOTE] 提示内容',
    '',
    '```ts',
    'const x = 1 < 2;',
    '```'
  ].join('\n');

  const html = LexiExportService.buildPdfHtml(note);
  ok(!html.includes('<script>alert(1)</script>'), 'title HTML is escaped');
  ok(!html.includes('javascript:alert(1)'), 'javascript: URLs are stripped');
  ok(html.includes('href="https://example.com"'), 'https links preserved');
  ok(html.includes('class="math-inline" data-latex="E=mc^2"'), 'inline KaTeX math marked up');
  ok(html.includes('class="math-block" data-latex="\\int_0^1 x^2 \\, dx = \\frac{1}{3}"'), 'display KaTeX math marked up');
  ok(html.includes('todo-box checked') && html.includes('todo-done'), 'completed checklist rendered');
  ok(html.includes('<table>') && html.includes('text-align:right'), 'table & column alignment rendered');
  ok(html.includes('callout-title') && html.includes('NOTE'), 'callout rendered');
  ok(html.includes('code-lang') && html.includes('const x = 1 &lt; 2;'), 'fenced code block escaped');
  ok(!html.includes('id: n-1'), 'YAML frontmatter excluded from exported body');

  // 3. Renderer integrates with WebviewController.createPdf and writes real PDF bytes.
  LexiPdfExportRenderer.resetForTests();
  const fakePdfPayload = Buffer.from('%PDF-1.7\n1 0 obj\n%%EOF\n', 'utf8');
  const fakeController = {
    async runJavaScript(script) {
      const m = script.match(/lexiRenderPdf\("([^"]+)"/);
      assert.ok(m, 'script passes jobId');
      setTimeout(() => LexiPdfExportRenderer.complete(m[1]), 5);
      return 'ok';
    },
    async createPdf(config) {
      eq(config.width, 8.27, 'A4 width in inches');
      eq(config.height, 11.69, 'A4 height in inches');
      eq(config.shouldPrintBackground, true, 'prints background shading');
      return { pdfArrayBuffer: () => new Uint8Array(fakePdfPayload) };
    }
  };
  LexiPdfExportRenderer.register(fakeController);
  await LexiExportService.pdf({ cacheDir: '/tmp' }, note);
  eq(savedFiles.length, 1, 'PDF saved via DocumentViewPicker');
  ok(savedFiles[0].bytes.toString('utf8').startsWith('%PDF-1.7'), 'vector PDF bytes written');

  console.log(`pdf-export-regression: ${assertions} assertions passed`);
})().catch((err) => {
  console.error(err);
  process.exit(1);
});
