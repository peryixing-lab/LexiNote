import {
  LexiLinkTargetPreview,
  MarkdownBlock,
  MindMapDoc,
  MindMapNode,
  NoteItem,
  NoteLink,
  OutlineHeading,
  UnlinkedMention
} from './LexiModels';
import { LexiFrontmatter, LexiFrontmatterResult } from './LexiFrontmatter';
import { LexiMathSyntax } from './LexiMathSyntax';
import { LexiSearch } from './LexiSearch';

export class RawWikiLink {
  targetText: string = '';
  anchor: string = '';
  displayText: string = '';
}

export class LexiMarkdownTable {
  rows: string[][] = [];
  alignments: string[] = [];
}

export class LexiMarkdownInlineSpan {
  id: string = '';
  text: string = '';
  kind: string = 'text';
  target: string = '';
  searchMatch: boolean = false;
}

export class MarkdownEngine {
  static parseFrontmatter(markdown: string): LexiFrontmatterResult {
    return LexiFrontmatter.parse(markdown);
  }

  static serializeFrontmatter(note: NoteItem): string {
    return LexiFrontmatter.serialize(note);
  }

  static inlineSpans(text: string): LexiMarkdownInlineSpan[] {
    const spans: LexiMarkdownInlineSpan[] = [];
    // Mask math before Markdown matching so subscripts, stars and brackets stay literal.
    let protectedText = '';
    let protectedCursor = 0;
    for (const token of LexiMathSyntax.inlineTokens(text)) {
      protectedText += text.substring(protectedCursor, token.start) + '\uFFFC'.repeat(token.end - token.start);
      protectedCursor = token.end;
    }
    protectedText += text.substring(protectedCursor);
    const pattern = /`([^`]+)`|\[\^([A-Za-z0-9_-]{1,32})\]|\[\[([^\[\]]+)\]\]|\[([^\]]+)\]\(([^\s)]+)(?:\s+"[^"]*")?\)|\*\*([^*]+)\*\*|__([^_]+)__|==([^=]+)==|~~([^~]+)~~|\*([^*\n]+)\*|_([^_\n]+)_|<mark data-color="(red|orange|yellow|green|blue|purple)">([^<]+)<\/mark>/g;
    let cursor = 0;
    let match: RegExpExecArray | null = pattern.exec(protectedText);
    while (match !== null) {
      if (match.index > cursor) {
        MarkdownEngine.appendMathSpans(spans, text.substring(cursor, match.index), cursor, 'text');
      }
      const segment = new LexiMarkdownInlineSpan();
      segment.id = `mark-${match.index}`;
      const raw = text.substring(match.index, match.index + match[0].length);
      let contentOffset = match.index + 1;
      if (match[1]) {
        segment.kind = 'code'; segment.text = raw.substring(1, raw.length - 1);
      } else if (match[2]) {
        segment.kind = 'footnote'; segment.target = match[2]; segment.text = `[${match[2]}]`;
      } else if (match[3]) {
        const parts = raw.substring(2, raw.length - 2).split('|');
        segment.kind = 'link'; segment.target = parts[0].trim();
        segment.text = parts.length > 1 ? parts.slice(1).join('|').trim() : segment.target;
      } else if (match[4]) {
        segment.kind = 'url'; segment.text = raw.substring(1, 1 + match[4].length); segment.target = match[5];
      } else if (match[6] || match[7]) {
        segment.kind = 'bold'; segment.text = raw.substring(2, raw.length - 2); contentOffset++;
      } else if (match[8]) {
        segment.kind = 'highlight'; segment.text = raw.substring(2, raw.length - 2); contentOffset++;
      } else if (match[9]) {
        segment.kind = 'strike'; segment.text = raw.substring(2, raw.length - 2); contentOffset++;
      } else if (match[12]) {
        segment.kind = 'highlight'; segment.target = match[12]; segment.text = match[13]; contentOffset = match.index + raw.indexOf('>') + 1;
      } else {
        segment.kind = 'italic'; segment.text = raw.substring(1, raw.length - 1);
      }
      if (segment.kind !== 'code' && segment.kind !== 'link' && segment.kind !== 'url' && segment.kind !== 'footnote' && LexiMathSyntax.hasMath(segment.text)) {
        MarkdownEngine.appendMathSpans(spans, segment.text, contentOffset, segment.kind);
      } else {
        spans.push(segment);
      }
      cursor = match.index + match[0].length;
      match = pattern.exec(protectedText);
    }
    if (cursor < text.length) {
      MarkdownEngine.appendMathSpans(spans, text.substring(cursor), cursor, 'text');
    }
    return spans;
  }

  private static appendMathSpans(spans: LexiMarkdownInlineSpan[], text: string, offset: number, kind: string): void {
    let cursor = 0;
    for (const token of LexiMathSyntax.inlineTokens(text)) {
      if (token.start > cursor) {
        const plain = new LexiMarkdownInlineSpan();
        plain.id = `text-${offset + cursor}`; plain.kind = kind;
        plain.text = text.substring(cursor, token.start); spans.push(plain);
      }
      const formula = new LexiMarkdownInlineSpan();
      formula.id = `math-${offset + token.start}`; formula.text = token.text;
      formula.kind = token.displayMode ? 'math-display' : 'math'; spans.push(formula);
      cursor = token.end;
    }
    if (cursor < text.length) {
      const tail = new LexiMarkdownInlineSpan();
      tail.id = `text-${offset + cursor}`; tail.kind = kind; tail.text = text.substring(cursor); spans.push(tail);
    }
  }

  static splitTableRow(line: string): string[] {
    let raw = line.trim();
    if (raw.startsWith('|')) { raw = raw.substring(1); }
    if (raw.endsWith('|') && !raw.endsWith('\\|')) { raw = raw.substring(0, raw.length - 1); }
    const cells: string[] = [];
    const mathTokens = LexiMathSyntax.inlineTokens(raw);
    let mathIndex = 0;
    let cell = '';
    let inCode = false;
    for (let index = 0; index < raw.length; index++) {
      const character = raw[index];
      const mathToken = mathTokens[mathIndex];
      if (mathToken && index === mathToken.start) {
        cell += raw.substring(mathToken.start, mathToken.end); index = mathToken.end - 1; mathIndex++;
      } else if (character === '\\' && raw[index + 1] === '|') { cell += '|'; index++; }
      else if (character === '`') { inCode = !inCode; cell += character; }
      else if (character === '|' && !inCode) { cells.push(cell.trim()); cell = ''; }
      else { cell += character; }
    }
    cells.push(cell.trim());
    return cells;
  }

  static tableData(block: MarkdownBlock): LexiMarkdownTable {
    try { return JSON.parse(block.meta) as LexiMarkdownTable; }
    catch (_) { return new LexiMarkdownTable(); }
  }

  static resolveImageSource(uri: string, notePath: string): string {
    let source = uri.trim();
    if (source.startsWith('<') && source.endsWith('>')) { source = source.slice(1, -1); }
    if (/^(https?:\/\/|file:\/\/|data:image\/|resource:\/\/)/i.test(source)) { return source; }
    if (/^[A-Za-z][A-Za-z0-9+.-]*:/.test(source)) { return ''; }
    try { source = decodeURIComponent(source); } catch (_) {}
    if (source.startsWith('/')) { return `file://${source}`; }
    if (!notePath || !source) { return ''; }
    const localPath = notePath.replace(/^file:\/\/(?:[^/]+)?/, '');
    const base = localPath.substring(0, localPath.lastIndexOf('/'));
    const components = `${base}/${source}`.split('/');
    const normalized: string[] = [];
    for (const component of components) {
      if (component === '..') { if (normalized.length > 0) { normalized.pop(); } }
      else if (component !== '.' && component.length > 0) { normalized.push(component); }
    }
    return `file:///${normalized.join('/')}`;
  }

  static extractEmbeddedSection(markdown: string, anchor: string = ''): string {
    const parsed = LexiFrontmatter.parse(markdown);
    if (!anchor.trim()) { return parsed.body.trim().slice(0, 800); }
    const headings = MarkdownEngine.extractOutline(markdown);
    const normalized = anchor.trim().toLowerCase().replace(/\s+/g, '-');
    const heading = headings.find((candidate: OutlineHeading): boolean =>
      candidate.title.trim().toLowerCase().replace(/\s+/g, '-') === normalized);
    if (!heading) { return ''; }
    const next = headings.find((candidate: OutlineHeading): boolean =>
      candidate.lineIndex > heading.lineIndex && candidate.level <= heading.level);
    return markdown.split('\n').slice(heading.lineIndex + 1, next ? next.lineIndex : undefined).join('\n').trim().slice(0, 800);
  }
  static extractWikiLinks(markdown: string): RawWikiLink[] {
    const results: RawWikiLink[] = [];
    const regex = /\[\[([^\[\]]+)\]\]/g;
    let match: RegExpExecArray | null = regex.exec(markdown);
    while (match !== null) {
      const inner = match[1].trim();
      if (inner.length > 0) {
        const pipeParts = inner.split('|');
        const left = pipeParts[0].trim();
        const display = pipeParts.length > 1 ? pipeParts.slice(1).join('|').trim() : left;
        const hashParts = left.split('#');
        const target = hashParts[0].trim();
        const anchor = hashParts.length > 1 ? hashParts.slice(1).join('#').trim() : '';
        if (target.length > 0) {
          const item = new RawWikiLink();
          item.targetText = target;
          item.anchor = anchor;
          item.displayText = display;
          results.push(item);
        }
      }
      match = regex.exec(markdown);
    }
    return results;
  }

  static extractInlineTags(markdown: string): string[] {
    const tags: string[] = [];
    const lines = markdown.split('\n');
    let fence = '';
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      if (fence) {
        if (new RegExp(`^\\s*${fence.charAt(0)}{${fence.length},}\\s*$`).test(line)) { fence = ''; }
        continue;
      }
      const fenceMatch = /^\s*(`{3,}|~{3,})/.exec(line);
      if (fenceMatch) { fence = fenceMatch[1]; continue; }
      const regex = /(?:^|\s)#([\u4e00-\u9fa5A-Za-z0-9_\/-]{1,28})/g;
      let match: RegExpExecArray | null = regex.exec(line);
      while (match !== null) {
        const tag = match[1].trim();
        if (tag.length > 0 && !tags.includes(tag)) {
          tags.push(tag);
        }
        match = regex.exec(line);
      }
    }
    return tags;
  }

  static buildNoteLinks(notes: NoteItem[]): NoteLink[] {
    const activeNotes = notes.filter((n: NoteItem): boolean => n.trashedAt === 0);
    const links: NoteLink[] = [];
    for (let i = 0; i < activeNotes.length; i++) {
      const source = activeNotes[i];
      const rawLinks = MarkdownEngine.extractWikiLinks(source.content);
      for (let j = 0; j < rawLinks.length; j++) {
        const raw = rawLinks[j];
        const target = activeNotes.find((candidate: NoteItem): boolean =>
          candidate.vaultId === source.vaultId &&
          (candidate.id === raw.targetText ||
          candidate.title.trim().toLowerCase() === raw.targetText.toLowerCase())
        );
        const link = new NoteLink();
        link.sourceId = source.id;
        link.sourceTitle = MarkdownEngine.displayTitle(source);
        link.targetId = target ? target.id : '';
        link.targetTitle = target ? MarkdownEngine.displayTitle(target) : raw.targetText;
        link.anchor = raw.anchor;
        link.displayText = raw.displayText;
        const duplicate = links.some((existing: NoteLink): boolean =>
          existing.sourceId === link.sourceId &&
          existing.targetTitle === link.targetTitle &&
          existing.anchor === link.anchor
        );
        if (!duplicate) {
          links.push(link);
        }
      }
    }
    return links;
  }

  static findUnlinkedMentions(notes: NoteItem[], links: NoteLink[]): UnlinkedMention[] {
    const active = notes.filter((n: NoteItem): boolean => n.trashedAt === 0 && n.title.trim().length >= 2);
    const mentions: UnlinkedMention[] = [];
    for (let i = 0; i < active.length; i++) {
      const target = active[i];
      const targetTitle = target.title.trim();
      for (let j = 0; j < active.length; j++) {
        const source = active[j];
        if (source.id === target.id || source.vaultId !== target.vaultId) {
          continue;
        }
        const alreadyLinked = links.some((l: NoteLink): boolean =>
          l.sourceId === source.id && (l.targetId === target.id || l.targetTitle === targetTitle)
        );
        if (alreadyLinked) {
          continue;
        }
        const idx = source.content.indexOf(targetTitle);
        if (idx >= 0) {
          const start = Math.max(0, idx - 16);
          const end = Math.min(source.content.length, idx + targetTitle.length + 24);
          const mention = new UnlinkedMention();
          mention.sourceId = source.id;
          mention.sourceTitle = MarkdownEngine.displayTitle(source);
          mention.targetId = target.id;
          mention.targetTitle = targetTitle;
          mention.snippet = source.content.substring(start, end).replace(/\n/g, ' ');
          mentions.push(mention);
          if (mentions.length >= 16) {
            return mentions;
          }
        }
      }
    }
    return mentions;
  }

  static renameLinksInMarkdown(content: string, oldTitle: string, newTitle: string): string {
    const cleanOld = oldTitle.trim();
    const cleanNew = newTitle.trim();
    if (!cleanOld || !cleanNew || cleanOld === cleanNew) {
      return content;
    }
    return content.replace(/\[\[([^\[\]]+)\]\]/g, (_full: string, inner: string): string => {
      const pipeParts = inner.split('|');
      const left = pipeParts[0].trim();
      const hashParts = left.split('#');
      const target = hashParts[0].trim();
      if (target.toLowerCase() !== cleanOld.toLowerCase()) {
        return `[[${inner}]]`;
      }
      const anchorSuffix = hashParts.length > 1 ? `#${hashParts.slice(1).join('#')}` : '';
      const displaySuffix = pipeParts.length > 1 ? `|${pipeParts.slice(1).join('|')}` : '';
      return `[[${cleanNew}${anchorSuffix}${displaySuffix}]]`;
    });
  }

  /** Plain, speakable text for read-aloud. Code, images and formulas stay out of the narration. */
  static readableText(markdown: string): string {
    const paragraphs: string[] = [];
    for (const block of MarkdownEngine.parseBlocks(markdown)) {
      if (block.kind === 'hr' || block.kind === 'code' || block.kind === 'formula' ||
        block.kind === 'image' || block.kind === 'embed') {
        continue;
      }
      let text = block.text;
      if (block.kind === 'table') {
        text = MarkdownEngine.tableData(block).rows
          .map((row: string[]): string => row.join('，')).join('；');
      } else if (block.kind === 'todo') {
        text = `${block.checked ? '已完成，' : '待办，'}${text}`;
      } else if (block.kind === 'ordered') {
        text = `第 ${block.meta} 项，${text}`;
      }
      const plain = MarkdownEngine.inlineSpans(text)
        .map((span: LexiMarkdownInlineSpan): string => span.kind === 'math' || span.kind === 'math-display' ? '公式' : span.text)
        .join('').replace(/\s+/g, ' ').trim();
      if (plain.length > 0) { paragraphs.push(plain); }
    }
    return paragraphs.join('\n');
  }

  static displayTitle(note: NoteItem): string {
    if (note.title.trim().length > 0) {
      return note.title.trim();
    }
    const firstLine = LexiFrontmatter.parse(note.content).body
      .split('\n')
      .map((line: string): string => line.replace(/^[#>*\-\s]+/, '').trim())
      .find((line: string): boolean => line.length > 0);
    if (firstLine && firstLine.length > 0) {
      return firstLine.slice(0, 28);
    }
    return '未命名速记';
  }

  /** Card excerpts share the Markdown parser with the editor instead of displaying source syntax. */
  static previewSpans(note: NoteItem, query: string = ''): LexiMarkdownInlineSpan[] {
    const segments: LexiMarkdownInlineSpan[] = [];
    let length = 0;
    const title = MarkdownEngine.displayTitle(note);
    for (const block of MarkdownEngine.parseBlocks(note.content)) {
      if (block.kind === 'hr') { continue; }
      if (segments.length === 0 && block.kind === 'h1' && block.text.trim() === title) { continue; }
      let text = block.text;
      let literal = false;
      if (block.kind === 'table') {
        text = MarkdownEngine.tableData(block).rows.slice(0, 3)
          .map((row: string[]): string => row.join(' · ')).join('；');
      } else if (block.kind === 'todo') { text = `${block.checked ? '☑' : '☐'} ${text}`; }
      else if (block.kind === 'bullet') { text = `• ${text}`; }
      else if (block.kind === 'ordered') { text = `${block.meta}. ${text}`; }
      else if (block.kind === 'image') { text = block.text || '图片'; literal = true; }
      else if (block.kind === 'embed') { text = `引用：${block.text || block.meta}`; literal = true; }
      else if (block.kind === 'formula') { text = '数学公式'; literal = true; }
      else if (block.kind === 'code') { literal = true; }
      text = text.replace(/\s+/g, ' ').trim();
      if (!text) { continue; }
      if (segments.length > 0) {
        const separator = new LexiMarkdownInlineSpan(); separator.text = ' '; segments.push(separator); length++;
      }
      if (literal) {
        const span = new LexiMarkdownInlineSpan(); span.text = text;
        span.kind = block.kind === 'code' ? 'code' : 'text'; segments.push(span);
      } else {
        for (const span of MarkdownEngine.inlineSpans(text)) { segments.push(span); }
      }
      length += text.length;
      if (!query.trim() && length >= 128) { break; }
    }
    const plain = segments.map((span: LexiMarkdownInlineSpan): string => span.text).join('');
    const plainLower = plain.toLowerCase();
    const terms = LexiSearch.highlightTerms(query);
    let match = -1;
    let matchLength = 0;
    for (const term of terms) {
      const idx = plainLower.indexOf(term);
      if (idx >= 0 && (match < 0 || idx < match)) {
        match = idx;
        matchLength = term.length;
      }
    }
    const start = match >= 0 ? Math.max(0, match - 18) : 0;
    const end = Math.min(plain.length, match >= 0 ? match + matchLength + 42 : 86);
    const sliced: LexiMarkdownInlineSpan[] = [];
    if (start > 0) { const prefix = new LexiMarkdownInlineSpan(); prefix.text = '…'; sliced.push(prefix); }
    let offset = 0;
    for (const span of segments) {
      const spanEnd = offset + span.text.length;
      if (spanEnd > start && offset < end) {
        span.text = span.text.substring(Math.max(0, start - offset), Math.min(span.text.length, end - offset));
        sliced.push(span);
      }
      offset = spanEnd;
      if (offset >= end) { break; }
    }
    if (end < plain.length) { const suffix = new LexiMarkdownInlineSpan(); suffix.text = '…'; sliced.push(suffix); }
    const preview: LexiMarkdownInlineSpan[] = [];
    if (terms.length > 0 && sliced.length > 0) {
      for (const span of sliced) {
        const parts = LexiSearch.highlightSegments(span.text, query);
        for (const part of parts) {
          const piece = new LexiMarkdownInlineSpan();
          piece.text = part.text;
          piece.kind = span.kind;
          piece.target = span.target;
          piece.searchMatch = part.hit;
          preview.push(piece);
        }
      }
    } else {
      for (const span of sliced) { preview.push(span); }
    }
    if (!preview.length) {
      const empty = new LexiMarkdownInlineSpan(); empty.text = '点击继续记录内容…'; preview.push(empty);
    }
    preview.forEach((span: LexiMarkdownInlineSpan, index: number): void => {
      span.id = `preview-${index}-${span.kind}-${span.searchMatch ? '1' : '0'}-${span.text}`;
    });
    return preview;
  }

  static extractSnippet(note: NoteItem, query: string = ''): string {
    return MarkdownEngine.previewSpans(note, query).map((span: LexiMarkdownInlineSpan): string => span.text).join('');
  }

  static linkTargetPreview(
    rawTarget: string,
    notes: NoteItem[],
    links: NoteLink[] = [],
    vaultId: string = ''
  ): LexiLinkTargetPreview {
    const preview = new LexiLinkTargetPreview();
    const cleaned = rawTarget.trim();
    const hashIdx = cleaned.indexOf('#');
    const targetName = (hashIdx >= 0 ? cleaned.substring(0, hashIdx) : cleaned).replace(/\.md$/i, '').trim();
    const anchor = hashIdx >= 0 ? cleaned.substring(hashIdx + 1).trim() : '';
    preview.targetName = targetName;
    preview.anchor = anchor;
    if (!targetName) { return preview; }
    const lower = targetName.toLowerCase();
    const active = notes.filter((n: NoteItem): boolean => n.trashedAt === 0);
    const scoped = vaultId ? active.filter((n: NoteItem): boolean => n.vaultId === vaultId) : active;
    const matchIn = (pool: NoteItem[]): NoteItem | undefined =>
      pool.find((n: NoteItem): boolean =>
        n.id === targetName ||
        n.title.trim().toLowerCase() === lower ||
        MarkdownEngine.displayTitle(n).toLowerCase() === lower);
    const found = matchIn(scoped) ?? matchIn(active);
    if (!found) {
      preview.title = targetName;
      preview.snippet = '目标笔记尚未创建，点击可新建并打开。';
      return preview;
    }
    preview.exists = true;
    preview.noteId = found.id;
    preview.title = MarkdownEngine.displayTitle(found);
    preview.notebook = found.notebook || '笔记';
    preview.tags = found.tags.slice(0, 4);
    preview.updatedAt = found.updatedAt;
    preview.lastOpenedAt = found.lastOpenedAt || 0;
    const allLinks = links.length > 0 ? links : MarkdownEngine.buildNoteLinks(active);
    preview.outgoingCount = allLinks.filter((l: NoteLink): boolean => l.sourceId === found.id).length;
    preview.backlinkCount = allLinks.filter((l: NoteLink): boolean => l.targetId === found.id).length;
    if (anchor) {
      const section = MarkdownEngine.extractEmbeddedSection(found.content, anchor);
      preview.snippet = section ? section.slice(0, 220) : MarkdownEngine.extractSnippet(found);
    } else {
      const fullPlain = MarkdownEngine.parseBlocks(found.content)
        .filter((b: MarkdownBlock): boolean => b.kind !== 'hr')
        .map((b: MarkdownBlock): string => b.text.replace(/\s+/g, ' ').trim())
        .filter((t: string): boolean => t.length > 0)
        .join(' · ');
      if (fullPlain.length > 0) {
        preview.snippet = fullPlain.length > 180 ? fullPlain.slice(0, 180) + '…' : fullPlain;
      } else {
        preview.snippet = '这篇笔记还没有正文内容。';
      }
    }
    return preview;
  }

  static extractOutline(markdown: string): OutlineHeading[] {
    const headings: OutlineHeading[] = [];
    const lines = markdown.split('\n');
    const firstBodyLine = LexiFrontmatter.parse(markdown).bodyLineOffset;
    let fence = '';
    for (let i = firstBodyLine; i < lines.length; i++) {
      const line = lines[i].trim();
      if (fence) {
        if (new RegExp(`^${fence.charAt(0)}{${fence.length},}\\s*$`).test(line)) { fence = ''; }
        continue;
      }
      const fenceMatch = /^(`{3,}|~{3,})/.exec(line);
      if (fenceMatch) { fence = fenceMatch[1]; continue; }
      const match = /^(#{1,6})\s+(.+?)(?:\s+#+\s*)?$/.exec(line);
      if (match) {
        const heading = new OutlineHeading();
        heading.id = `h-${i}`;
        heading.level = match[1].length;
        heading.title = match[2].trim();
        heading.lineIndex = i;
        headings.push(heading);
      }
    }
    return headings;
  }

  static parseBlocks(markdown: string): MarkdownBlock[] {
    const blocks: MarkdownBlock[] = [];
    const lines = markdown.split('\n');
    let i = LexiFrontmatter.parse(markdown).bodyLineOffset;
    while (i < lines.length) {
      const raw = lines[i];
      const trimmed = raw.trim();
      if (trimmed.length === 0) {
        i++;
        continue;
      }
      const fenceOpen = /^(`{3,}|~{3,})(.*)$/.exec(trimmed);
      if (fenceOpen) {
        const fence = fenceOpen[1];
        const lang = fenceOpen[2].trim().split(/\s+/)[0] || 'code';
        const codeLines: string[] = [];
        const startLine = i;
        i++;
        const closePattern = new RegExp(`^${fence.charAt(0)}{${fence.length},}\\s*$`);
        while (i < lines.length && !closePattern.test(lines[i].trim())) {
          codeLines.push(lines[i]);
          i++;
        }
        i++;
        const fenceText = codeLines.join('\n');
        const langLower = lang.toLowerCase();
        const isMathFence = langLower === 'math' || langLower === 'katex';
        const block = new MarkdownBlock();
        block.id = `block-${startLine}`;
        if (isMathFence) {
          block.kind = 'formula';
          block.text = fenceText.trim().replace(/^(?:\$\$|\\\[)\s*([\s\S]*?)\s*(?:\$\$|\\\])$/, '$1').trim();
        } else {
          block.kind = 'code';
          block.meta = lang;
          block.text = fenceText;
        }
        block.lineIndex = startLine;
        blocks.push(block);
        continue;
      }
      const formula = LexiMathSyntax.displayBlock(lines, i);
      if (formula) {
        const startLine = i;
        i = formula.endLine + 1;
        const block = new MarkdownBlock();
        block.id = `block-${startLine}`;
        block.kind = 'formula';
        block.text = formula.text;
        block.lineIndex = startLine;
        blocks.push(block);
        continue;
      }
      const block = new MarkdownBlock();
      block.id = `block-${i}`;
      block.lineIndex = i;
      const heading = /^(#{1,6})\s+(.+?)(?:\s+#+\s*)?$/.exec(trimmed);
      const ordered = /^(\d{1,9})[.)]\s+(.+)$/.exec(trimmed);
      const image = /^!\[([^\]]*)\]\((<[^>]+>|[^)]+?)(?:\s+"[^"]*")?\)$/.exec(trimmed);
      const embed = /^!\[\[([^\[\]]+)\]\]$/.exec(trimmed);
      const footnoteDef = /^\[\^([A-Za-z0-9_-]{1,32})\]:\s*(.+)$/.exec(trimmed);
      const separator = i + 1 < lines.length ? MarkdownEngine.splitTableRow(lines[i + 1]) : [];
      if (trimmed.includes('|') && separator.length > 0 && separator.every((cell: string): boolean => /^:?-{3,}:?$/.test(cell))) {
        const table = new LexiMarkdownTable();
        const headers = MarkdownEngine.splitTableRow(trimmed);
        if (headers.length === separator.length) {
          table.rows.push(headers);
          table.alignments = separator.map((cell: string): string => cell.startsWith(':') && cell.endsWith(':') ? 'center' : cell.endsWith(':') ? 'right' : 'left');
          i += 2;
          while (i < lines.length && lines[i].trim().includes('|') && lines[i].trim().length > 0) {
            const cells = MarkdownEngine.splitTableRow(lines[i]);
            while (cells.length < headers.length) { cells.push(''); }
            table.rows.push(cells.slice(0, headers.length));
            i++;
          }
          block.kind = 'table';
          block.text = headers.join(' | ');
          block.meta = JSON.stringify(table);
          blocks.push(block);
          continue;
        }
      }
      if (heading) {
        block.kind = `h${Math.min(3, heading[1].length)}`;
        block.meta = String(heading[1].length);
        block.text = heading[2].trim();
      } else if (/^(?:\*\s*){3,}$|^(?:-\s*){3,}$|^(?:_\s*){3,}$/.test(trimmed)) {
        block.kind = 'hr';
      } else if (image) {
        block.kind = 'image'; block.text = image[1]; block.meta = image[2];
      } else if (embed) {
        block.kind = /\.(?:png|jpe?g|gif|webp|svg|bmp|avif)$/i.test(embed[1].split('|')[0].trim()) ? 'image' : 'embed';
        block.meta = embed[1].split('|')[0].trim();
        block.text = embed[1].split('|').slice(1).join('|').trim() || block.meta;
      } else if (footnoteDef) {
        block.kind = 'footnote-def';
        block.meta = footnoteDef[1];
        block.text = footnoteDef[2].trim();
      } else if (ordered) {
        block.kind = 'ordered'; block.meta = ordered[1]; block.text = ordered[2];
      } else if (/^[-*+]\s+\[[xX]\](?:\s|$)/.test(trimmed)) {
        block.kind = 'todo';
        block.checked = true;
        block.text = trimmed.replace(/^[-*+]\s+\[[xX]\]\s*/, '');
      } else if (/^[-*+]\s+\[ \](?:\s|$)/.test(trimmed)) {
        block.kind = 'todo';
        block.checked = false;
        block.text = trimmed.replace(/^[-*+]\s+\[ \]\s*/, '');
      } else if (trimmed.startsWith('- ') || trimmed.startsWith('* ') || trimmed.startsWith('+ ')) {
        block.kind = 'bullet';
        block.text = trimmed.substring(2).trim();
      } else if (trimmed.startsWith('> [!')) {
        block.kind = 'callout';
        const calloutMatch = /^>\s*\[!([A-Za-z]+)\]/.exec(trimmed);
        block.meta = calloutMatch ? calloutMatch[1] : 'NOTE';
        const bodyLines: string[] = [trimmed.replace(/^>\s*\[![A-Za-z]+\]\s*/, '')];
        while (i + 1 < lines.length && lines[i + 1].trim().startsWith('>')) {
          i++;
          bodyLines.push(lines[i].trim().replace(/^>\s?/, ''));
        }
        block.text = bodyLines.filter((s: string): boolean => s.length > 0).join('\n');
      } else if (trimmed === '>' || trimmed.startsWith('> ')) {
        block.kind = 'quote';
        const quoteLines: string[] = [trimmed.replace(/^>\s?/, '')];
        while (i + 1 < lines.length && (lines[i + 1].trim() === '>' || lines[i + 1].trim().startsWith('> ')) &&
          !lines[i + 1].trim().startsWith('> [!')) {
          i++;
          quoteLines.push(lines[i].trim().replace(/^>\s?/, ''));
        }
        block.text = quoteLines.filter((s: string): boolean => s.length > 0).join('\n');
      } else {
        block.kind = 'paragraph';
        block.text = trimmed;
      }
      blocks.push(block);
      i++;
    }
    return blocks;
  }

  /** Resolves `![[note]]` or `![[note#heading]]` transclusion with cycle protection (max depth 3). */
  static resolveTransclusion(
    rawTarget: string,
    notes: NoteItem[],
    visitedIds: Set<string> = new Set<string>(),
    depth: number = 0
  ): string {
    if (depth > 3) { return '（嵌入层级过深，已停止展开）'; }
    const clean = rawTarget.replace(/^!\[\[|\]\]$/g, '').split('|')[0].trim();
    const hashIdx = clean.indexOf('#');
    const noteName = (hashIdx >= 0 ? clean.slice(0, hashIdx) : clean).trim();
    const anchor = (hashIdx >= 0 ? clean.slice(hashIdx + 1) : '').trim();
    const lowerName = noteName.toLowerCase();
    const target = notes.find((n: NoteItem): boolean =>
      n.trashedAt === 0 && (n.id === noteName || n.title.trim().toLowerCase() === lowerName)
    );
    if (!target) {
      return `未找到可嵌入的笔记：${noteName}`;
    }
    if (visitedIds.has(target.id)) {
      return `检测到循环嵌入（[[${target.title}]]），已跳过。`;
    }
    const nextVisited = new Set<string>(visitedIds);
    nextVisited.add(target.id);
    const body = MarkdownEngine.parseFrontmatter(target.content || '').body;
    if (anchor.length > 0) {
      const lines = body.replace(/\r\n/g, '\n').split('\n');
      const normAnchor = anchor.toLowerCase().replace(/\s+/g, '-');
      let startIdx = -1;
      let startLevel = 6;
      for (let i = 0; i < lines.length; i++) {
        const hm = /^(#{1,6})\s+(.+?)\s*$/.exec(lines[i].trim());
        if (hm) {
          const title = hm[2].trim();
          if (title.toLowerCase() === anchor.toLowerCase() || title.toLowerCase().replace(/\s+/g, '-') === normAnchor) {
            startIdx = i + 1;
            startLevel = hm[1].length;
            break;
          }
        }
      }
      if (startIdx >= 0) {
        const sectionLines: string[] = [];
        for (let i = startIdx; i < lines.length; i++) {
          const hm = /^(#{1,6})\s+/.exec(lines[i].trim());
          if (hm && hm[1].length <= startLevel) { break; }
          sectionLines.push(lines[i]);
        }
        const excerpt = sectionLines.join('\n').trim();
        return excerpt.length > 0 ? excerpt.slice(0, 1200) : `章节「${anchor}」暂无正文`;
      }
      return `在「${target.title}」中未找到章节「${anchor}」`;
    }
    const trimmed = body.trim();
    return trimmed.length > 0 ? trimmed.slice(0, 1200) : '（目标笔记暂无内容）';
  }

  static computeMindMapLayout(doc: MindMapDoc): MindMapNode[] {
    const nodes = doc.nodes;
    const root = nodes.find((n: MindMapNode): boolean => n.id === doc.rootNodeId) || nodes[0];
    if (!root) {
      return [];
    }
    const visible: MindMapNode[] = [];
    const childrenOf = (parentId: string): MindMapNode[] => {
      return nodes
        .filter((n: MindMapNode): boolean => n.parentId === parentId)
        .sort((a: MindMapNode, b: MindMapNode): number => a.order - b.order);
    };

    const measureLeaves = (node: MindMapNode): number => {
      if (node.collapsed) {
        return 1;
      }
      const ch = childrenOf(node.id);
      if (ch.length === 0) {
        return 1;
      }
      let sum = 0;
      for (let i = 0; i < ch.length; i++) {
        sum += measureLeaves(ch[i]);
      }
      return Math.max(1, sum);
    };

    if (doc.layoutKind === 'org') {
      const hStep = 166;
      const vStep = 92;
      const placeOrg = (node: MindMapNode, level: number, startLeaf: number): number => {
        const span = measureLeaves(node);
        node.level = level;
        node.boxWidth = Math.min(184, Math.max(116, node.text.length * 14 + 34));
        node.boxHeight = node.note.length > 0 || node.noteRefId.length > 0 ? 54 : 42;
        node.x = 80 + (startLeaf + span / 2) * hStep;
        node.y = 76 + level * vStep;
        visible.push(node);
        if (!node.collapsed) {
          const ch = childrenOf(node.id);
          let cursor = startLeaf;
          for (let i = 0; i < ch.length; i++) {
            cursor += placeOrg(ch[i], level + 1, cursor);
          }
        }
        return span;
      };
      placeOrg(root, 0, 0);
      MarkdownEngine.applyMindMapOffsets(visible);
      return visible;
    }

    if (doc.layoutKind === 'balanced') {
      const topChildren = childrenOf(root.id);
      const rightGroup: MindMapNode[] = [];
      const leftGroup: MindMapNode[] = [];
      for (let i = 0; i < topChildren.length; i++) {
        if (i % 2 === 0) {
          rightGroup.push(topChildren[i]);
        } else {
          leftGroup.push(topChildren[i]);
        }
      }
      const vGap = 68;
      const hGap = 205;
      let rightLeaves = 0;
      for (let i = 0; i < rightGroup.length; i++) {
        rightLeaves += measureLeaves(rightGroup[i]);
      }
      let leftLeaves = 0;
      for (let i = 0; i < leftGroup.length; i++) {
        leftLeaves += measureLeaves(leftGroup[i]);
      }
      const totalLeaves = Math.max(3, Math.max(rightLeaves, leftLeaves));
      const centerY = Math.max(210, (totalLeaves * vGap) / 2 + 48);
      const centerX = 480;

      root.level = 0;
      root.boxWidth = Math.min(196, Math.max(132, root.text.length * 15 + 36));
      root.boxHeight = 48;
      root.x = centerX;
      root.y = centerY;
      visible.push(root);

      if (!root.collapsed) {
        const placeSide = (node: MindMapNode, level: number, startLeaf: number, dir: number, baseTop: number): number => {
          const span = measureLeaves(node);
          node.level = level;
          node.boxWidth = Math.min(184, Math.max(114, node.text.length * 13 + 34));
          node.boxHeight = node.note.length > 0 || node.noteRefId.length > 0 ? 52 : 42;
          node.x = centerX + dir * level * hGap;
          node.y = baseTop + (startLeaf + span / 2) * vGap;
          visible.push(node);
          if (!node.collapsed) {
            const ch = childrenOf(node.id);
            let cursor = startLeaf;
            for (let i = 0; i < ch.length; i++) {
              cursor += placeSide(ch[i], level + 1, cursor, dir, baseTop);
            }
          }
          return span;
        };

        const rightTop = centerY - (Math.max(1, rightLeaves) * vGap) / 2;
        let rCursor = 0;
        for (let i = 0; i < rightGroup.length; i++) {
          rCursor += placeSide(rightGroup[i], 1, rCursor, 1, rightTop);
        }

        const leftTop = centerY - (Math.max(1, leftLeaves) * vGap) / 2;
        let lCursor = 0;
        for (let i = 0; i < leftGroup.length; i++) {
          lCursor += placeSide(leftGroup[i], 1, lCursor, -1, leftTop);
        }
      }
      MarkdownEngine.applyMindMapOffsets(visible);
      return visible;
    }

    // Default 'right' tree layout
    const vGap = 68;
    const hGap = 206;
    const placeRight = (node: MindMapNode, level: number, startLeaf: number): number => {
      const span = measureLeaves(node);
      node.level = level;
      node.boxWidth = Math.min(192, Math.max(118, node.text.length * 14 + 34));
      node.boxHeight = node.note.length > 0 || node.noteRefId.length > 0 ? 52 : 42;
      node.x = 124 + level * hGap;
      node.y = 64 + (startLeaf + span / 2) * vGap;
      visible.push(node);
      if (!node.collapsed) {
        const ch = childrenOf(node.id);
        let cursor = startLeaf;
        for (let i = 0; i < ch.length; i++) {
          cursor += placeRight(ch[i], level + 1, cursor);
        }
      }
      return span;
    };
    placeRight(root, 0, 0);
    MarkdownEngine.applyMindMapOffsets(visible);
    return visible;
  }

  private static applyMindMapOffsets(nodes: MindMapNode[]): void {
    for (const node of nodes) {
      node.x += Number.isFinite(node.offsetX) ? node.offsetX : 0;
      node.y += Number.isFinite(node.offsetY) ? node.offsetY : 0;
    }
  }

  static mindMapToMarkdownOutline(doc: MindMapDoc): string {
    const lines: string[] = [`# ${doc.title}`];
    const childrenOf = (parentId: string): MindMapNode[] => {
      return doc.nodes
        .filter((n: MindMapNode): boolean => n.parentId === parentId)
        .sort((a: MindMapNode, b: MindMapNode): number => a.order - b.order);
    };
    const walk = (node: MindMapNode, depth: number): void => {
      if (depth > 0) {
        const indent = '  '.repeat(Math.max(0, depth - 1));
        const linkSuffix = node.noteRefTitle.length > 0 ? ` → [[${node.noteRefTitle}]]` : '';
        const noteSuffix = node.note.length > 0 ? ` （${node.note}）` : '';
        lines.push(`${indent}- ${node.text}${linkSuffix}${noteSuffix}`);
      }
      const ch = childrenOf(node.id);
      for (let i = 0; i < ch.length; i++) {
        walk(ch[i], depth + 1);
      }
    };
    const root = doc.nodes.find((n: MindMapNode): boolean => n.id === doc.rootNodeId) || doc.nodes[0];
    if (root) {
      walk(root, 0);
    }
    return lines.join('\n');
  }

  static markdownToMindMapNodes(title: string, markdown: string, noteId: string = ''): MindMapNode[] {
    const nodes: MindMapNode[] = [];
    const root = new MindMapNode();
    root.id = 'root';
    root.parentId = '';
    root.text = title.trim() || '核心主题';
    root.noteRefId = noteId;
    root.noteRefTitle = title.trim();
    root.colorTag = 'purple';
    root.order = 0;
    nodes.push(root);

    const lines = markdown.split('\n');
    let lastH1Id = 'root';
    let lastH2Id = 'root';
    let orderCounter = 1;
    const colors: string[] = ['purple', 'indigo', 'teal', 'amber', 'rose'];

    for (let i = 0; i < lines.length; i++) {
      const trimmed = lines[i].trim();
      if (trimmed.length === 0 || trimmed.startsWith('```')) {
        continue;
      }
      if (trimmed.startsWith('# ')) {
        const node = new MindMapNode();
        node.id = `node-${orderCounter}`;
        node.parentId = 'root';
        node.text = trimmed.substring(2).trim().slice(0, 32);
        node.order = orderCounter;
        node.colorTag = colors[orderCounter % colors.length];
        nodes.push(node);
        lastH1Id = node.id;
        lastH2Id = node.id;
        orderCounter++;
      } else if (trimmed.startsWith('## ')) {
        const node = new MindMapNode();
        node.id = `node-${orderCounter}`;
        node.parentId = lastH1Id;
        node.text = trimmed.substring(3).trim().slice(0, 32);
        node.order = orderCounter;
        node.colorTag = colors[orderCounter % colors.length];
        nodes.push(node);
        lastH2Id = node.id;
        orderCounter++;
      } else if (trimmed.startsWith('### ') || trimmed.startsWith('- ')) {
        const text = trimmed.startsWith('### ') ? trimmed.substring(4).trim() : trimmed.substring(2).trim();
        if (text.length > 0 && nodes.length < 48) {
          const node = new MindMapNode();
          node.id = `node-${orderCounter}`;
          node.parentId = lastH2Id;
          node.text = text.replace(/^\[[ xX]\]\s*/, '').slice(0, 32);
          node.order = orderCounter;
          node.colorTag = colors[orderCounter % colors.length];
          nodes.push(node);
          orderCounter++;
        }
      }
    }

    if (nodes.length === 1) {
      const branches: string[] = ['核心要点', '关联知识', '行动清单'];
      for (let i = 0; i < branches.length; i++) {
        const child = new MindMapNode();
        child.id = `node-${i + 1}`;
        child.parentId = 'root';
        child.text = branches[i];
        child.order = i + 1;
        child.colorTag = colors[i % colors.length];
        nodes.push(child);
      }
    }
    return nodes;
  }
}
