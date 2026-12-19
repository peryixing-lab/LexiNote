import { NoteItem, OutlineHeading } from './LexiModels';
import { MarkdownEngine } from './MarkdownEngine';

export class LexiLinkTarget {
  noteName: string = '';
  anchor: string = '';
}

export class LexiCompletionContext {
  kind: string = '';
  query: string = '';
  noteName: string = '';
  start: number = 0;
  end: number = 0;
}

export class LexiCompletionCandidate {
  id: string = '';
  label: string = '';
  detail: string = '';
  insertion: string = '';
}

export class LexiCompletionEdit {
  text: string = '';
  cursor: number = 0;
}

/** Shared cursor-aware completion and link handling for both editor surfaces. */
export class LexiCompletion {
  static splitTarget(raw: string): LexiLinkTarget {
    const target = new LexiLinkTarget();
    const clean = raw.replace(/^!\[\[|^\[\[|\]\]$/g, '').split('|')[0].trim();
    const marker = clean.indexOf('#');
    target.noteName = (marker < 0 ? clean : clean.substring(0, marker)).trim();
    target.anchor = marker < 0 ? '' : clean.substring(marker + 1).trim();
    try { target.anchor = decodeURIComponent(target.anchor); } catch {}
    return target;
  }

  static context(text: string, start: number, end: number = start): LexiCompletionContext {
    const result = new LexiCompletionContext();
    if (start !== end || start < 0 || start > text.length || LexiCompletion.inCode(text, start)) { return result; }
    const before = text.substring(0, start);
    const wiki = /\[\[([^\[\]\n]{0,160})$/.exec(before);
    if (wiki) {
      result.kind = 'note'; result.query = wiki[1]; result.start = start - wiki[0].length; result.end = start;
      const hash = result.query.indexOf('#');
      if (hash >= 0) {
        result.kind = 'heading'; result.noteName = result.query.substring(0, hash).trim();
        result.query = result.query.substring(hash + 1);
      }
      return result;
    }
    const tag = /(?:^|\s)#([\u4e00-\u9fffA-Za-z0-9_\/-]{0,48})$/.exec(before);
    if (tag && !/^\s*#{1,6}\s/.test(before.substring(before.lastIndexOf('\n') + 1))) {
      result.kind = 'tag'; result.query = tag[1]; result.start = start - tag[1].length - 1; result.end = start;
      return result;
    }
    const linePrefix = before.substring(before.lastIndexOf('\n') + 1);
    const slash = /(?:^|\s)\/([A-Za-z0-9\u4e00-\u9fff_-]{0,24})$/.exec(linePrefix);
    if (slash && !/https?:\/\/\S*$/.test(linePrefix)) {
      result.kind = 'slash';
      result.query = slash[1];
      result.start = start - slash[1].length - 1;
      result.end = start;
    }
    return result;
  }

  private static slashCandidates(query: string): LexiCompletionCandidate[] {
    const today = new Date();
    const pad = (n: number): string => n < 10 ? `0${n}` : `${n}`;
    const dateStr = `${today.getFullYear()}-${pad(today.getMonth() + 1)}-${pad(today.getDate())}`;
    const defs: string[][] = [
      ['slash-h1', '/h1 一级标题', 'Markdown 标题', '# '],
      ['slash-h2', '/h2 二级标题', 'Markdown 章节标题', '## '],
      ['slash-h3', '/h3 三级标题', 'Markdown 小节标题', '### '],
      ['slash-todo', '/todo 待办清单', '插入可勾选任务项', '- [ ] '],
      ['slash-code', '/code 代码块', '插入多行代码围栏', '```ts\n\n```'],
      ['slash-math', '/math 块级公式', '插入 LaTeX 公式块', '$$\n\n$$'],
      ['slash-mermaid', '/mermaid 流程图', '插入离线 Mermaid 图表', '```mermaid\nflowchart TD\n  A[开始] --> B[处理] --> C[完成]\n```'],
      ['slash-table', '/table 表格', '插入 2 列表格', '| 列 1 | 列 2 |\n| --- | --- |\n| 内容 | 内容 |'],
      ['slash-callout', '/callout 提示块', '插入高亮 Callout', '> [!NOTE] 提示\n> '],
      ['slash-quote', '/quote 引用块', '插入引用段落', '> '],
      ['slash-hr', '/hr 分隔线', '插入水平分隔线', '\n---\n'],
      ['slash-footnote', '/footnote 脚注', '插入脚注引用与定义', '[^1]\n\n[^1]: '],
      ['slash-embed', '/embed 嵌入笔记', '跨笔记嵌入引用 ![[笔记]]', '![[]]'],
      ['slash-date', '/date 今日日期', `插入 ${dateStr}`, dateStr],
      ['slash-lumikit-scan', '/scan 集萤文档扫描', '调用集萤扫描文档并插回当前笔记', ''],
      ['slash-lumikit-ocr', '/ocr 集萤 OCR 识字', '调用集萤识别图片文字并插回当前笔记', '']
    ];
    const q = query.trim().toLowerCase();
    const out: LexiCompletionCandidate[] = [];
    for (let i = 0; i < defs.length; i++) {
      const row = defs[i];
      if (q.length > 0 && !row[1].toLowerCase().includes(q) && !row[2].toLowerCase().includes(q) && !row[0].includes(q)) {
        continue;
      }
      const c = new LexiCompletionCandidate();
      c.id = row[0];
      c.label = row[1];
      c.detail = row[2];
      c.insertion = row[3];
      out.push(c);
      if (out.length >= 8) { break; }
    }
    return out;
  }

  static candidates(context: LexiCompletionContext, notes: NoteItem[], currentId: string): LexiCompletionCandidate[] {
    const results: LexiCompletionCandidate[] = [];
    const query = context.query.trim().toLowerCase();
    if (context.kind === 'slash') {
      return LexiCompletion.slashCandidates(query);
    }
    if (context.kind === 'heading') {
      const note = notes.find((n: NoteItem): boolean => n.trashedAt === 0 &&
        (context.noteName ? n.id === context.noteName || n.title.trim().toLowerCase() === context.noteName.toLowerCase() : n.id === currentId));
      if (!note) { return results; }
      for (const heading of MarkdownEngine.extractOutline(note.content)) {
        if (query && !heading.title.toLowerCase().includes(query)) { continue; }
        const candidate = new LexiCompletionCandidate();
        candidate.id = `${note.id}-${heading.id}`; candidate.label = heading.title;
        candidate.detail = `${MarkdownEngine.displayTitle(note)} · 章节`;
        candidate.insertion = `[[${context.noteName}#${heading.title}]]`;
        results.push(candidate);
        if (results.length >= 6) { break; }
      }
    } else if (context.kind === 'note') {
      for (const note of notes) {
        if (note.trashedAt > 0 || note.id === currentId) { continue; }
        const title = MarkdownEngine.displayTitle(note);
        if (query && !title.toLowerCase().includes(query)) { continue; }
        const candidate = new LexiCompletionCandidate();
        candidate.id = note.id; candidate.label = title; candidate.detail = note.notebook || '笔记';
        candidate.insertion = `[[${title}]]`; results.push(candidate);
        if (results.length >= 6) { break; }
      }
    } else if (context.kind === 'tag') {
      const seen = new Set<string>();
      for (const note of notes) {
        if (note.trashedAt > 0) { continue; }
        const tags = note.tags.concat(MarkdownEngine.extractInlineTags(note.content));
        for (const tag of tags) {
          if (seen.has(tag) || (query && !tag.toLowerCase().includes(query))) { continue; }
          seen.add(tag);
          const candidate = new LexiCompletionCandidate();
          candidate.id = `tag-${tag}`; candidate.label = `#${tag}`; candidate.detail = '已有标签';
          candidate.insertion = `#${tag} `; results.push(candidate);
          if (results.length >= 6) { return results; }
        }
      }
    }
    return results;
  }

  static ecosystemToolForCandidate(candidateId: string): string {
    if (candidateId === 'slash-lumikit-scan') { return 'doc-scan'; }
    if (candidateId === 'slash-lumikit-ocr') { return 'image-ocr'; }
    return '';
  }

  static apply(text: string, context: LexiCompletionContext, candidate: LexiCompletionCandidate): LexiCompletionEdit {
    const edit = new LexiCompletionEdit();
    let end = context.end;
    if (context.kind !== 'tag' && context.kind !== 'slash' && text.substring(end, end + 2) === ']]') { end += 2; }
    edit.text = text.substring(0, context.start) + candidate.insertion + text.substring(end);
    edit.cursor = context.start + candidate.insertion.length;
    return edit;
  }

  static findHeading(headings: OutlineHeading[], anchor: string): OutlineHeading | undefined {
    const normalize = (title: string): string => title.trim().toLowerCase().replace(/[*`~]/g, '').replace(/\s+/g, '-');
    return headings.find((heading: OutlineHeading): boolean => normalize(heading.title) === normalize(anchor));
  }

  static linkFirstMention(markdown: string, title: string): string {
    const needle = title.trim();
    if (!needle || /[\[\]\n|]/.test(needle)) { return markdown; }
    let offset = 0;
    while (offset < markdown.length) {
      const found = markdown.toLowerCase().indexOf(needle.toLowerCase(), offset);
      if (found < 0) { return markdown; }
      offset = found + needle.length;
      if (LexiCompletion.inCode(markdown, found)) { continue; }
      const before = markdown.substring(0, found);
      const after = markdown.substring(offset);
      // Never rewrite existing wiki/Markdown links, URLs, frontmatter, or part of an English word.
      const fmEnd = markdown.startsWith('---\n') ? markdown.indexOf('\n---', 4) : -1;
      if (fmEnd >= 0 && found < fmEnd + 4) { continue; }
      if (before.lastIndexOf('[[') > before.lastIndexOf(']]')) { continue; }
      if (before.lastIndexOf('[') > before.lastIndexOf(']') || /\]\([^)]*$/.test(before)) { continue; }
      if (/(?:https?:\/\/|file:\/\/)[^\s]*$/.test(before)) { continue; }
      if ((/[A-Za-z0-9_]$/.test(before) && /^[A-Za-z0-9_]/.test(needle)) ||
        (/[A-Za-z0-9_]$/.test(needle) && /^[A-Za-z0-9_]/.test(after))) { continue; }
      return markdown.substring(0, found) + `[[${needle}]]` + after;
    }
    return markdown;
  }

  private static inCode(text: string, position: number): boolean {
    const before = text.substring(0, position);
    const lines = before.split('\n');
    let fence = '';
    for (const line of lines) {
      const match = /^\s*(`{3,}|~{3,})/.exec(line);
      if (!match) { continue; }
      if (!fence) { fence = match[1]; }
      else if (match[1].charAt(0) === fence.charAt(0) && match[1].length >= fence.length) { fence = ''; }
    }
    if (fence) { return true; }
    const line = lines[lines.length - 1] || '';
    return (line.match(/`/g) || []).length % 2 === 1;
  }
}
