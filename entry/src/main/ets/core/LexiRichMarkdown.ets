import { LexiCodeFence } from './LexiCodeFence';
import { LexiMathSyntax } from './LexiMathSyntax';
import { MarkdownEngine } from './MarkdownEngine';

export class LexiRichRun {
  text: string = '';
  bold: boolean = false;
  italic: boolean = false;
  strike: boolean = false;
  highlight: boolean = false;
  highlightColor: string = '';
  code: boolean = false;
  wikiTarget: string = '';
  wikiExplicitAlias: boolean = false;
  linkUrl: string = '';
  mathRaw: boolean = false;

  clone(nextText?: string): LexiRichRun {
    const copy = new LexiRichRun();
    copy.text = nextText !== undefined ? nextText : this.text;
    copy.bold = this.bold;
    copy.italic = this.italic;
    copy.strike = this.strike;
    copy.highlight = this.highlight;
    copy.highlightColor = this.highlightColor;
    copy.code = this.code;
    copy.wikiTarget = this.wikiTarget;
    copy.wikiExplicitAlias = this.wikiExplicitAlias;
    copy.linkUrl = this.linkUrl;
    copy.mathRaw = this.mathRaw;
    return copy;
  }

  sameStyle(other: LexiRichRun): boolean {
    return this.bold === other.bold &&
      this.italic === other.italic &&
      this.strike === other.strike &&
      this.highlight === other.highlight &&
      this.highlightColor === other.highlightColor &&
      this.code === other.code &&
      this.wikiTarget === other.wikiTarget &&
      this.wikiExplicitAlias === other.wikiExplicitAlias &&
      this.linkUrl === other.linkUrl &&
      this.mathRaw === other.mathRaw;
  }

  isPlain(): boolean {
    return !this.bold && !this.italic && !this.strike && !this.highlight &&
      !this.code && !this.wikiTarget && !this.linkUrl && !this.mathRaw;
  }
}

export class LexiRichBlockModel {
  kind: string = 'paragraph';
  headingLevel: number = 1;
  indent: string = '';
  listMarker: string = '-';
  orderedNumber: string = '1';
  checked: boolean = false;
  calloutKind: string = 'NOTE';
  calloutTitle: string = '';
  runs: LexiRichRun[] = [];
  tableRows: string[][] = [];
  tableAlignments: string[] = [];
  formulaBody: string = '';
  formulaOpener: string = '$$';
  formulaCloser: string = '$$';
  formulaMultiline: boolean = true;
  codeLanguage: string = '';
  codeBody: string = '';
  codeRaw: string = '';
  imageAlt: string = '';
  imageSource: string = '';
  embedTarget: string = '';
  embedAlias: string = '';
  newline: string = '\n';

  clone(): LexiRichBlockModel {
    const copy = new LexiRichBlockModel();
    copy.kind = this.kind;
    copy.headingLevel = this.headingLevel;
    copy.indent = this.indent;
    copy.listMarker = this.listMarker;
    copy.orderedNumber = this.orderedNumber;
    copy.checked = this.checked;
    copy.calloutKind = this.calloutKind;
    copy.calloutTitle = this.calloutTitle;
    copy.runs = this.runs.map((run: LexiRichRun): LexiRichRun => run.clone());
    copy.tableRows = this.tableRows.map((row: string[]): string[] => row.slice());
    copy.tableAlignments = this.tableAlignments.slice();
    copy.formulaBody = this.formulaBody;
    copy.formulaOpener = this.formulaOpener;
    copy.formulaCloser = this.formulaCloser;
    copy.formulaMultiline = this.formulaMultiline;
    copy.codeLanguage = this.codeLanguage;
    copy.codeBody = this.codeBody;
    copy.codeRaw = this.codeRaw;
    copy.imageAlt = this.imageAlt;
    copy.imageSource = this.imageSource;
    copy.embedTarget = this.embedTarget;
    copy.embedAlias = this.embedAlias;
    copy.newline = this.newline;
    return copy;
  }
}

export class LexiRichInlineResult {
  runs: LexiRichRun[] = [];
  selectionStart: number = 0;
  selectionEnd: number = 0;
}

export class LexiRichShorthandResult {
  matched: boolean = false;
  model: LexiRichBlockModel = new LexiRichBlockModel();
  caretOffset: number = 0;
}

class LexiRichInlineFlags {
  bold: boolean = false;
  italic: boolean = false;
  strike: boolean = false;
  highlight: boolean = false;
  highlightColor: string = '';

  clone(): LexiRichInlineFlags {
    const copy = new LexiRichInlineFlags();
    copy.bold = this.bold;
    copy.italic = this.italic;
    copy.strike = this.strike;
    copy.highlight = this.highlight;
    copy.highlightColor = this.highlightColor;
    return copy;
  }
}

class LexiRichCharStyle {
  bold: boolean = false;
  italic: boolean = false;
  strike: boolean = false;
  highlight: boolean = false;
  highlightColor: string = '';
  code: boolean = false;
  wikiTarget: string = '';
  wikiExplicitAlias: boolean = false;
  linkUrl: string = '';
  mathRaw: boolean = false;

  static fromRun(run: LexiRichRun): LexiRichCharStyle {
    const style = new LexiRichCharStyle();
    style.bold = run.bold;
    style.italic = run.italic;
    style.strike = run.strike;
    style.highlight = run.highlight;
    style.highlightColor = run.highlightColor;
    style.code = run.code;
    style.wikiTarget = run.wikiTarget;
    style.wikiExplicitAlias = run.wikiExplicitAlias;
    style.linkUrl = run.linkUrl;
    style.mathRaw = run.mathRaw;
    return style;
  }

  toRun(text: string): LexiRichRun {
    const run = new LexiRichRun();
    run.text = text;
    run.bold = this.bold;
    run.italic = this.italic;
    run.strike = this.strike;
    run.highlight = this.highlight;
    run.highlightColor = this.highlightColor;
    run.code = this.code;
    run.wikiTarget = this.wikiTarget;
    run.wikiExplicitAlias = this.wikiExplicitAlias;
    run.linkUrl = this.linkUrl;
    run.mathRaw = this.mathRaw;
    return run;
  }
}

const VALID_HIGHLIGHT_COLORS: string[] = ['red', 'orange', 'yellow', 'green', 'blue', 'purple'];
const IMAGE_EXT_PATTERN: RegExp = /\.(?:png|jpe?g|gif|webp|svg|bmp|avif)$/i;

/** Lossless WYSIWYG block/inline Markdown codec with zero ArkUI dependencies. */
export class LexiRichMarkdown {
  static parseBlock(raw: string): LexiRichBlockModel {
    const model = new LexiRichBlockModel();
    model.newline = raw.includes('\r\n') ? '\r\n' : '\n';
    const normalized = raw.replace(/\r\n/g, '\n');
    const lines = normalized.split('\n');
    const firstTrimmed = (lines[0] || '').trim();

    if (/^\s*(`{3,}|~{3,})/.test(lines[0] || '')) {
      const fence = LexiCodeFence.parse(raw);
      const langLower = fence.language.toLowerCase();
      if (langLower === 'math' || langLower === 'katex') {
        model.kind = 'formula';
        model.formulaOpener = fence.marker + fence.language;
        model.formulaCloser = fence.closing || fence.marker;
        model.formulaMultiline = true;
        model.formulaBody = fence.body.trim().replace(/^(?:\$\$|\\\[)\s*([\s\S]*?)\s*(?:\$\$|\\\])$/, '$1').trim();
        return model;
      }
      model.kind = 'code';
      model.codeLanguage = fence.language;
      model.codeBody = fence.body;
      model.codeRaw = raw;
      return model;
    }

    const formula = LexiMathSyntax.displayBlock(lines, 0);
    if (formula && formula.endLine === lines.length - 1) {
      model.kind = 'formula';
      model.formulaBody = formula.text;
      if (firstTrimmed.startsWith('$$')) {
        model.formulaOpener = '$$';
        model.formulaCloser = '$$';
        model.formulaMultiline = lines.length > 1;
      } else if (firstTrimmed.startsWith('\\[')) {
        model.formulaOpener = '\\[';
        model.formulaCloser = '\\]';
        model.formulaMultiline = lines.length > 1;
      } else {
        model.formulaOpener = 'env';
        model.formulaCloser = '';
        model.formulaMultiline = true;
      }
      return model;
    }

    if (lines.length >= 2 && firstTrimmed.includes('|')) {
      const separator = MarkdownEngine.splitTableRow(lines[1]);
      if (separator.length > 0 && separator.every((cell: string): boolean => /^:?-{3,}:?$/.test(cell))) {
        const headers = MarkdownEngine.splitTableRow(lines[0]);
        if (headers.length === separator.length) {
          model.kind = 'table';
          model.tableAlignments = separator.map((cell: string): string => {
            if (cell.startsWith(':') && cell.endsWith(':')) { return 'center'; }
            if (cell.endsWith(':')) { return 'right'; }
            return 'left';
          });
          model.tableRows.push(headers);
          for (let i = 2; i < lines.length; i++) {
            const rowLine = lines[i].trim();
            if (!rowLine || !rowLine.includes('|')) { continue; }
            const cells = MarkdownEngine.splitTableRow(lines[i]);
            while (cells.length < headers.length) { cells.push(''); }
            model.tableRows.push(cells.slice(0, headers.length));
          }
          return model;
        }
      }
    }

    if (lines.length === 1) {
      const heading = /^\s*(#{1,6})[ \t]+(.*)$/.exec(lines[0] || '');
      if (heading) {
        model.kind = 'heading';
        model.headingLevel = heading[1].length;
        const headingText = heading[2].replace(/\s+#+\s*$/, '').trim();
        model.runs = LexiRichMarkdown.parseInlineRuns(headingText);
        return model;
      }

      if (/^(?:\*\s*){3,}$|^(?:-\s*){3,}$|^(?:_\s*){3,}$/.test(firstTrimmed)) {
        model.kind = 'hr';
        return model;
      }

      const image = /^!\[([^\]]*)\]\((<[^>]+>|[^)]+?)(?:\s+"[^"]*")?\)$/.exec(firstTrimmed);
      if (image) {
        model.kind = 'image';
        model.imageAlt = image[1];
        model.imageSource = image[2];
        return model;
      }

      const embed = /^!\[\[([^\[\]]+)\]\]$/.exec(firstTrimmed);
      if (embed) {
        const parts = embed[1].split('|');
        const target = parts[0].trim();
        const alias = parts.length > 1 ? parts.slice(1).join('|').trim() : '';
        if (IMAGE_EXT_PATTERN.test(target)) {
          model.kind = 'image';
          model.imageSource = target;
          model.imageAlt = alias;
        } else {
          model.kind = 'embed';
          model.embedTarget = target;
          model.embedAlias = alias;
        }
        return model;
      }

      const rawLine = lines[0] || '';
      const todo = /^(\s*)([-*+])\s+\[([ xX])\](?:[ \t]+(.*))?$/.exec(rawLine);
      if (todo) {
        model.kind = 'todo';
        model.indent = todo[1];
        model.listMarker = todo[2];
        model.checked = todo[3].toLowerCase() === 'x';
        model.runs = LexiRichMarkdown.parseInlineRuns(todo[4] || '');
        return model;
      }

      const ordered = /^(\s*)(\d{1,9})([.)])[ \t]+(.*)$/.exec(rawLine);
      if (ordered) {
        model.kind = 'ordered';
        model.indent = ordered[1];
        model.orderedNumber = ordered[2];
        model.listMarker = ordered[3];
        model.runs = LexiRichMarkdown.parseInlineRuns(ordered[4] || '');
        return model;
      }

      const bullet = /^(\s*)([-*+])[ \t]+(.*)$/.exec(rawLine);
      if (bullet) {
        model.kind = 'bullet';
        model.indent = bullet[1];
        model.listMarker = bullet[2];
        model.runs = LexiRichMarkdown.parseInlineRuns(bullet[3] || '');
        return model;
      }
    }

    if (lines.length > 0 && lines.every((line: string): boolean => {
      const trimmed = line.trim();
      return trimmed === '>' || trimmed.startsWith('>');
    })) {
      const callout = /^>\s*\[!([A-Za-z]+)\][ \t]*(.*)$/.exec(firstTrimmed);
      if (callout) {
        model.kind = 'callout';
        model.calloutKind = callout[1].toUpperCase();
        model.calloutTitle = (callout[2] || '').trim();
        const bodyLines: string[] = [];
        for (let i = 1; i < lines.length; i++) {
          bodyLines.push(lines[i].trim().replace(/^>\s?/, ''));
        }
        model.runs = LexiRichMarkdown.parseInlineRuns(bodyLines.join('\n'));
        return model;
      }
      model.kind = 'quote';
      const quoteLines = lines.map((line: string): string => line.trim().replace(/^>\s?/, ''));
      model.runs = LexiRichMarkdown.parseInlineRuns(quoteLines.join('\n'));
      return model;
    }

    model.kind = 'paragraph';
    model.runs = LexiRichMarkdown.parseInlineRuns(normalized);
    return model;
  }

  static parseInlineRuns(markdown: string): LexiRichRun[] {
    const flags = new LexiRichInlineFlags();
    const rawRuns: LexiRichRun[] = [];
    LexiRichMarkdown.appendInlineSegment(rawRuns, markdown, flags);
    return LexiRichMarkdown.normalizeRuns(rawRuns);
  }

  private static appendInlineSegment(runs: LexiRichRun[], text: string, flags: LexiRichInlineFlags): void {
    if (!text) { return; }
    const mathTokens = LexiMathSyntax.inlineTokens(text);
    const maskedChars: string[] = [];
    let mathCursor = 0;
    for (const token of mathTokens) {
      while (mathCursor < token.start) {
        maskedChars.push(text[mathCursor]);
        mathCursor++;
      }
      while (mathCursor < token.end) {
        maskedChars.push('\uFFFC');
        mathCursor++;
      }
    }
    while (mathCursor < text.length) {
      maskedChars.push(text[mathCursor]);
      mathCursor++;
    }
    const masked = maskedChars.join('');

    let buffer = '';
    const flushBuffer = (): void => {
      if (!buffer) { return; }
      const run = new LexiRichRun();
      run.text = buffer;
      run.bold = flags.bold;
      run.italic = flags.italic;
      run.strike = flags.strike;
      run.highlight = flags.highlight;
      run.highlightColor = flags.highlightColor;
      runs.push(run);
      buffer = '';
    };

    const findMasked = (needle: string, from: number, allowNewline: boolean): number => {
      for (let pos = from; pos <= masked.length - needle.length; pos++) {
        if (!allowNewline && (masked[pos] === '\n' || masked[pos] === '\r')) { return -1; }
        if (masked.substring(pos, pos + needle.length) === needle) { return pos; }
      }
      return -1;
    };

    const findDoubleClose = (ch: string, from: number): number => {
      let hasSingle = false;
      for (let pos = from; pos <= masked.length - 2; pos++) {
        if (masked[pos] === '\n' || masked[pos] === '\r') { return -1; }
        if (masked[pos] === ch) {
          if (masked[pos + 1] === ch) {
            if (pos + 2 < masked.length && masked[pos + 2] === ch && hasSingle) {
              return pos + 1;
            }
            return pos;
          }
          hasSingle = true;
        }
      }
      return -1;
    };

    const findSingleClose = (ch: string, from: number): number => {
      for (let pos = from; pos < masked.length; pos++) {
        if (masked[pos] === '\n' || masked[pos] === '\r') { return -1; }
        if (masked[pos] === ch) {
          if (pos + 1 < masked.length && masked[pos + 1] === ch) {
            if (pos + 2 < masked.length && masked[pos + 2] === ch) {
              return pos;
            }
            pos++;
            continue;
          }
          return pos;
        }
      }
      return -1;
    };

    let idx = 0;
    let mathIdx = 0;
    while (idx < text.length) {
      if (masked[idx] === '\uFFFC') {
        while (mathIdx < mathTokens.length && mathTokens[mathIdx].end <= idx) { mathIdx++; }
        if (mathIdx < mathTokens.length && mathTokens[mathIdx].start === idx) {
          flushBuffer();
          const token = mathTokens[mathIdx];
          const mathRun = new LexiRichRun();
          mathRun.text = text.substring(token.start, token.end);
          mathRun.mathRaw = true;
          mathRun.bold = flags.bold;
          mathRun.italic = flags.italic;
          mathRun.strike = flags.strike;
          mathRun.highlight = flags.highlight;
          mathRun.highlightColor = flags.highlightColor;
          runs.push(mathRun);
          idx = token.end;
          mathIdx++;
          continue;
        }
      }

      const ch = masked[idx];
      if (ch === '`') {
        let count = 1;
        while (idx + count < masked.length && masked[idx + count] === '`') { count++; }
        const fence = '`'.repeat(count);
        let close = findMasked(fence, idx + count, false);
        while (close >= 0 && (masked[close - 1] === '`' || masked[close + count] === '`')) {
          close = findMasked(fence, close + count, false);
        }
        if (close > idx + count) {
          flushBuffer();
          let codeText = text.substring(idx + count, close);
          if (count > 1 && codeText.startsWith(' ') && codeText.endsWith(' ') && codeText.trim().length > 0) {
            codeText = codeText.substring(1, codeText.length - 1);
          }
          const run = new LexiRichRun();
          run.text = codeText;
          run.code = true;
          run.bold = flags.bold;
          run.italic = flags.italic;
          run.strike = flags.strike;
          run.highlight = flags.highlight;
          run.highlightColor = flags.highlightColor;
          runs.push(run);
          idx = close + count;
          continue;
        }
      }

      if (ch === '[' && masked[idx + 1] === '[') {
        const close = findMasked(']]', idx + 2, false);
        if (close > idx + 2) {
          flushBuffer();
          const inner = text.substring(idx + 2, close);
          const parts = inner.split('|');
          const target = parts[0].trim();
          const explicitAlias = parts.length > 1;
          const display = explicitAlias ? parts.slice(1).join('|').trim() : target;
          const run = new LexiRichRun();
          run.text = display;
          run.wikiTarget = target;
          run.wikiExplicitAlias = explicitAlias;
          run.bold = flags.bold;
          run.italic = flags.italic;
          run.strike = flags.strike;
          run.highlight = flags.highlight;
          run.highlightColor = flags.highlightColor;
          runs.push(run);
          idx = close + 2;
          continue;
        }
      }

      if (ch === '[' && masked[idx + 1] !== '[') {
        const sep = findMasked('](', idx + 1, false);
        if (sep > idx + 1) {
          const close = findMasked(')', sep + 2, false);
          if (close > sep + 2) {
            const urlPart = text.substring(sep + 2, close).trim();
            const spaceIdx = urlPart.search(/\s+"/);
            const cleanUrl = spaceIdx >= 0 ? urlPart.substring(0, spaceIdx).trim() : urlPart;
            if (cleanUrl.length > 0 && !/\s/.test(cleanUrl)) {
              flushBuffer();
              const run = new LexiRichRun();
              run.text = text.substring(idx + 1, sep);
              run.linkUrl = cleanUrl;
              run.bold = flags.bold;
              run.italic = flags.italic;
              run.strike = flags.strike;
              run.highlight = flags.highlight;
              run.highlightColor = flags.highlightColor;
              runs.push(run);
              idx = close + 1;
              continue;
            }
          }
        }
      }

      if (ch === '<' && masked.substring(idx, idx + 18) === '<mark data-color="') {
        const markMatch = /^<mark data-color="(red|orange|yellow|green|blue|purple)">/.exec(masked.substring(idx));
        if (markMatch) {
          const close = findMasked('</mark>', idx + markMatch[0].length, true);
          if (close > idx + markMatch[0].length) {
            flushBuffer();
            const nextFlags = flags.clone();
            nextFlags.highlight = true;
            nextFlags.highlightColor = markMatch[1];
            LexiRichMarkdown.appendInlineSegment(runs, text.substring(idx + markMatch[0].length, close), nextFlags);
            idx = close + 7;
            continue;
          }
        }
      }

      if ((ch === '*' || ch === '_') && masked[idx + 1] === ch && masked[idx + 2] === ch) {
        const triple = ch + ch + ch;
        const close = findMasked(triple, idx + 3, false);
        if (close > idx + 3) {
          flushBuffer();
          const nextFlags = flags.clone();
          nextFlags.bold = true;
          nextFlags.italic = true;
          LexiRichMarkdown.appendInlineSegment(runs, text.substring(idx + 3, close), nextFlags);
          idx = close + 3;
          continue;
        }
      }

      if ((ch === '*' || ch === '_') && masked[idx + 1] === ch) {
        const close = findDoubleClose(ch, idx + 2);
        if (close > idx + 2) {
          flushBuffer();
          const nextFlags = flags.clone();
          nextFlags.bold = true;
          LexiRichMarkdown.appendInlineSegment(runs, text.substring(idx + 2, close), nextFlags);
          idx = close + 2;
          continue;
        }
      }

      if (ch === '=' && masked[idx + 1] === '=') {
        const close = findMasked('==', idx + 2, false);
        if (close > idx + 2) {
          flushBuffer();
          const nextFlags = flags.clone();
          nextFlags.highlight = true;
          nextFlags.highlightColor = '';
          LexiRichMarkdown.appendInlineSegment(runs, text.substring(idx + 2, close), nextFlags);
          idx = close + 2;
          continue;
        }
      }

      if (ch === '~' && masked[idx + 1] === '~') {
        const close = findMasked('~~', idx + 2, false);
        if (close > idx + 2) {
          flushBuffer();
          const nextFlags = flags.clone();
          nextFlags.strike = true;
          LexiRichMarkdown.appendInlineSegment(runs, text.substring(idx + 2, close), nextFlags);
          idx = close + 2;
          continue;
        }
      }

      if ((ch === '*' || ch === '_') && masked[idx + 1] !== ch) {
        const prev = idx > 0 ? text[idx - 1] : '';
        const snakeBoundary = ch === '_' && /[A-Za-z0-9]/.test(prev);
        if (!snakeBoundary) {
          const close = findSingleClose(ch, idx + 1);
          if (close > idx + 1) {
            const after = close + 1 < text.length ? text[close + 1] : '';
            const endSnake = ch === '_' && /[A-Za-z0-9]/.test(after);
            if (!endSnake) {
              flushBuffer();
              const nextFlags = flags.clone();
              nextFlags.italic = true;
              LexiRichMarkdown.appendInlineSegment(runs, text.substring(idx + 1, close), nextFlags);
              idx = close + 1;
              continue;
            }
          }
        }
      }

      buffer += text[idx];
      idx++;
    }
    flushBuffer();
  }

  static normalizeRuns(runs: LexiRichRun[]): LexiRichRun[] {
    const merged: LexiRichRun[] = [];
    for (const run of runs) {
      if (run.text.length === 0) { continue; }
      const last = merged.length > 0 ? merged[merged.length - 1] : undefined;
      if (last && last.sameStyle(run) && !last.mathRaw && !last.wikiTarget && !last.linkUrl) {
        last.text += run.text;
      } else {
        merged.push(run.clone());
      }
    }
    return merged;
  }

  static plainTextOfRuns(runs: LexiRichRun[]): string {
    let result = '';
    for (const run of runs) {
      result += run.text;
    }
    return result;
  }

  static serializeInlineRuns(runs: LexiRichRun[]): string {
    const normalized = LexiRichMarkdown.normalizeRuns(runs);
    if (normalized.length === 0) { return ''; }
    let out = '';
    let openStrike = false;
    let openHighlight = false;
    let openHighlightColor = '';
    let openBold = false;
    let openItalic = false;

    const closeAll = (): void => {
      if (openItalic) { out += '*'; openItalic = false; }
      if (openBold) { out += '**'; openBold = false; }
      if (openHighlight) {
        out += openHighlightColor ? '</mark>' : '==';
        openHighlight = false;
        openHighlightColor = '';
      }
      if (openStrike) { out += '~~'; openStrike = false; }
    };

    for (const run of normalized) {
      if (run.mathRaw) {
        closeAll();
        out += run.text;
        continue;
      }

      const wantStrike = run.strike;
      const wantHighlight = run.highlight;
      const wantHighlightColor = wantHighlight ? run.highlightColor : '';
      const wantBold = run.bold;
      const wantItalic = run.italic;

      const strikeChanged = wantStrike !== openStrike;
      const highlightChanged = wantHighlight !== openHighlight || (wantHighlight && wantHighlightColor !== openHighlightColor);
      const boldChanged = wantBold !== openBold;
      const italicChanged = wantItalic !== openItalic;

      // Close inner marks before outer marks if an outer mark closes or changes.
      if (strikeChanged && openStrike) {
        closeAll();
      } else if (highlightChanged && openHighlight) {
        if (openItalic) { out += '*'; openItalic = false; }
        if (openBold) { out += '**'; openBold = false; }
        out += openHighlightColor ? '</mark>' : '==';
        openHighlight = false;
        openHighlightColor = '';
      } else if (boldChanged && openBold) {
        if (openItalic) { out += '*'; openItalic = false; }
        out += '**';
        openBold = false;
      } else if (italicChanged && openItalic) {
        out += '*';
        openItalic = false;
      }

      if (wantStrike && !openStrike) { out += '~~'; openStrike = true; }
      if (wantHighlight && !openHighlight) {
        out += wantHighlightColor ? `<mark data-color="${wantHighlightColor}">` : '==';
        openHighlight = true;
        openHighlightColor = wantHighlightColor;
      }
      if (wantBold && !openBold) { out += '**'; openBold = true; }
      if (wantItalic && !openItalic) { out += '*'; openItalic = true; }

      if (run.wikiTarget.length > 0) {
        if (!run.wikiExplicitAlias || run.text === run.wikiTarget) {
          out += `[[${run.text}]]`;
        } else {
          out += `[[${run.wikiTarget}|${run.text}]]`;
        }
      } else if (run.linkUrl.length > 0) {
        out += `[${run.text}](${run.linkUrl})`;
      } else if (run.code) {
        const tickCount = run.text.includes('`') ? 2 : 1;
        const ticks = '`'.repeat(tickCount);
        const pad = tickCount > 1 && (run.text.startsWith('`') || run.text.endsWith('`')) ? ' ' : '';
        out += `${ticks}${pad}${run.text}${pad}${ticks}`;
      } else {
        out += run.text;
      }
    }

    closeAll();
    return out;
  }

  private static escapeTableCell(text: string): string {
    const mathTokens = LexiMathSyntax.inlineTokens(text);
    let mathIndex = 0;
    let out = '';
    let inCode = false;
    for (let i = 0; i < text.length; i++) {
      const ch = text[i];
      const token = mathTokens[mathIndex];
      if (token && i === token.start) {
        out += text.substring(token.start, token.end);
        i = token.end - 1;
        mathIndex++;
      } else if (ch === '\\' && text[i + 1] === '|') {
        out += '\\|';
        i++;
      } else if (ch === '`') {
        inCode = !inCode;
        out += ch;
      } else if (ch === '|' && !inCode) {
        out += '\\|';
      } else if (ch === '\n' || ch === '\r') {
        out += ' ';
      } else {
        out += ch;
      }
    }
    return out.trim();
  }

  static serializeBlock(model: LexiRichBlockModel): string {
    const nl = model.newline || '\n';
    if (model.kind === 'code') {
      if (model.codeRaw) {
        return LexiCodeFence.update(model.codeRaw, model.codeBody, model.codeLanguage);
      }
      return `\`\`\`${model.codeLanguage}${nl}${model.codeBody}${nl}\`\`\``;
    }
    if (model.kind === 'formula') {
      const body = model.formulaBody.trim();
      if (model.formulaOpener === 'env') {
        return body.replace(/\r?\n/g, nl);
      }
      if (model.formulaOpener.startsWith('```') || model.formulaOpener.startsWith('~~~')) {
        return `${model.formulaOpener}${nl}${body}${nl}${model.formulaCloser || model.formulaOpener.substring(0, 3)}`;
      }
      if (model.formulaOpener === '\\[') {
        return model.formulaMultiline ? `\\[${nl}${body}${nl}\\]` : `\\[${body}\\]`;
      }
      return model.formulaMultiline ? `$$${nl}${body}${nl}$$` : `$$${body}$$`;
    }
    if (model.kind === 'table') {
      const colCount = Math.max(1, model.tableRows.length > 0 ? model.tableRows[0].length : model.tableAlignments.length);
      const alignments: string[] = [];
      for (let c = 0; c < colCount; c++) {
        const align = model.tableAlignments[c] || 'left';
        alignments.push(align === 'center' ? ':---:' : align === 'right' ? '---:' : ':---');
      }
      const headerRow = model.tableRows.length > 0 ? model.tableRows[0] : [];
      const headerCells: string[] = [];
      for (let c = 0; c < colCount; c++) {
        headerCells.push(LexiRichMarkdown.escapeTableCell(headerRow[c] || ''));
      }
      const outLines: string[] = [
        `| ${headerCells.join(' | ')} |`,
        `| ${alignments.join(' | ')} |`
      ];
      for (let r = 1; r < model.tableRows.length; r++) {
        const row = model.tableRows[r];
        const rowCells: string[] = [];
        for (let c = 0; c < colCount; c++) {
          rowCells.push(LexiRichMarkdown.escapeTableCell(row[c] || ''));
        }
        outLines.push(`| ${rowCells.join(' | ')} |`);
      }
      return outLines.join(nl);
    }
    if (model.kind === 'hr') {
      return '---';
    }
    if (model.kind === 'image') {
      return `![${model.imageAlt}](${model.imageSource})`;
    }
    if (model.kind === 'embed') {
      return model.embedAlias ? `![[${model.embedTarget}|${model.embedAlias}]]` : `![[${model.embedTarget}]]`;
    }

    const inline = LexiRichMarkdown.serializeInlineRuns(model.runs);
    if (model.kind === 'heading') {
      const level = Math.max(1, Math.min(6, model.headingLevel));
      return `${'#'.repeat(level)} ${inline}`;
    }
    if (model.kind === 'bullet') {
      return `${model.indent}${model.listMarker || '-'} ${inline}`;
    }
    if (model.kind === 'ordered') {
      return `${model.indent}${model.orderedNumber || '1'}${model.listMarker || '.'} ${inline}`;
    }
    if (model.kind === 'todo') {
      return `${model.indent}${model.listMarker || '-'} [${model.checked ? 'x' : ' '}] ${inline}`;
    }
    if (model.kind === 'callout') {
      const header = model.calloutTitle.trim()
        ? `> [!${model.calloutKind || 'NOTE'}] ${model.calloutTitle.trim()}`
        : `> [!${model.calloutKind || 'NOTE'}]`;
      const bodyLines = inline.split('\n');
      const lines: string[] = [header];
      for (const line of bodyLines) {
        lines.push(line.length > 0 ? `> ${line}` : '>');
      }
      return lines.join(nl);
    }
    if (model.kind === 'quote') {
      const bodyLines = inline.split('\n');
      return bodyLines.map((line: string): string => (line.length > 0 ? `> ${line}` : '>')).join(nl);
    }
    return inline.replace(/\n/g, nl);
  }

  private static runsToChars(runs: LexiRichRun[]): LexiRichCharStyle[] {
    const chars: LexiRichCharStyle[] = [];
    for (const run of runs) {
      for (let i = 0; i < run.text.length; i++) {
        chars.push(LexiRichCharStyle.fromRun(run));
      }
    }
    return chars;
  }

  private static charsToRuns(chars: LexiRichCharStyle[], runs: LexiRichRun[]): LexiRichRun[] {
    const result: LexiRichRun[] = [];
    let idx = 0;
    for (const run of runs) {
      for (let i = 0; i < run.text.length; i++) {
        if (idx >= chars.length) { break; }
        const built = chars[idx].toRun(run.text[i]);
        result.push(built);
        idx++;
      }
    }
    return LexiRichMarkdown.normalizeRuns(result);
  }

  static toggleInlineFormat(runs: LexiRichRun[], start: number, end: number, action: string): LexiRichInlineResult {
    const plain = LexiRichMarkdown.plainTextOfRuns(runs);
    const totalLen = plain.length;
    const from = Math.max(0, Math.min(totalLen, Math.min(start, end)));
    const to = Math.max(from, Math.min(totalLen, Math.max(start, end)));
    const normalized = LexiRichMarkdown.normalizeRuns(runs);

    if (action === 'link' || action === 'wiki') {
      const selectedText = from < to ? plain.substring(from, to) : '笔记标题';
      const insertion = new LexiRichRun();
      insertion.text = selectedText;
      if (action === 'wiki') {
        insertion.wikiTarget = selectedText;
        insertion.wikiExplicitAlias = false;
      } else {
        insertion.linkUrl = 'https://';
      }
      const nextRuns = LexiRichMarkdown.spliceRuns(normalized, from, to, [insertion]);
      const res = new LexiRichInlineResult();
      res.runs = nextRuns;
      res.selectionStart = from;
      res.selectionEnd = from + selectedText.length;
      return res;
    }

    if (from === to) {
      const placeholder = action === 'bold' ? '粗体内容'
        : action === 'italic' ? '强调内容'
        : action === 'strike' ? '待修订内容'
        : action === 'highlight' || action.startsWith('highlight-') ? '重点内容'
        : action === 'inline-code' ? 'code'
        : '';
      if (!placeholder) {
        const res = new LexiRichInlineResult();
        res.runs = normalized;
        res.selectionStart = from;
        res.selectionEnd = to;
        return res;
      }
      const inserted = new LexiRichRun();
      inserted.text = placeholder;
      if (action === 'bold') { inserted.bold = true; }
      else if (action === 'italic') { inserted.italic = true; }
      else if (action === 'strike') { inserted.strike = true; }
      else if (action === 'highlight') { inserted.highlight = true; }
      else if (action.startsWith('highlight-')) {
        const color = action.substring(10);
        if (VALID_HIGHLIGHT_COLORS.includes(color)) {
          inserted.highlight = true;
          inserted.highlightColor = color;
        }
      } else if (action === 'inline-code') {
        inserted.code = true;
      }
      const res = new LexiRichInlineResult();
      res.runs = LexiRichMarkdown.spliceRuns(normalized, from, to, [inserted]);
      res.selectionStart = from;
      res.selectionEnd = from + placeholder.length;
      return res;
    }

    const styles = LexiRichMarkdown.runsToChars(normalized);
    if (action === 'clear-format') {
      for (let i = from; i < to; i++) {
        styles[i].bold = false;
        styles[i].italic = false;
        styles[i].strike = false;
        styles[i].highlight = false;
        styles[i].highlightColor = '';
        styles[i].code = false;
      }
    } else if (action === 'bold') {
      const allSet = LexiRichMarkdown.allRangeMatch(styles, from, to, (s: LexiRichCharStyle): boolean => s.bold);
      for (let i = from; i < to; i++) { styles[i].bold = !allSet; }
    } else if (action === 'italic') {
      const allSet = LexiRichMarkdown.allRangeMatch(styles, from, to, (s: LexiRichCharStyle): boolean => s.italic);
      for (let i = from; i < to; i++) { styles[i].italic = !allSet; }
    } else if (action === 'strike') {
      const allSet = LexiRichMarkdown.allRangeMatch(styles, from, to, (s: LexiRichCharStyle): boolean => s.strike);
      for (let i = from; i < to; i++) { styles[i].strike = !allSet; }
    } else if (action === 'highlight') {
      const allSet = LexiRichMarkdown.allRangeMatch(styles, from, to, (s: LexiRichCharStyle): boolean => s.highlight && s.highlightColor === '');
      for (let i = from; i < to; i++) {
        styles[i].highlight = !allSet;
        styles[i].highlightColor = '';
      }
    } else if (action.startsWith('highlight-')) {
      const color = action.substring(10);
      if (VALID_HIGHLIGHT_COLORS.includes(color)) {
        const allSet = LexiRichMarkdown.allRangeMatch(styles, from, to, (s: LexiRichCharStyle): boolean => s.highlight && s.highlightColor === color);
        for (let i = from; i < to; i++) {
          styles[i].highlight = !allSet;
          styles[i].highlightColor = allSet ? '' : color;
        }
      }
    } else if (action === 'inline-code') {
      const allSet = LexiRichMarkdown.allRangeMatch(styles, from, to, (s: LexiRichCharStyle): boolean => s.code);
      for (let i = from; i < to; i++) { styles[i].code = !allSet; }
    }

    const res = new LexiRichInlineResult();
    res.runs = LexiRichMarkdown.charsToRuns(styles, normalized);
    res.selectionStart = from;
    res.selectionEnd = to;
    return res;
  }

  private static allRangeMatch(styles: LexiRichCharStyle[], from: number, to: number, pred: (s: LexiRichCharStyle) => boolean): boolean {
    if (from >= to) { return false; }
    for (let i = from; i < to; i++) {
      if (!pred(styles[i])) { return false; }
    }
    return true;
  }

  static spliceRuns(runs: LexiRichRun[], start: number, end: number, replacement: LexiRichRun[]): LexiRichRun[] {
    const plain = LexiRichMarkdown.plainTextOfRuns(runs);
    const from = Math.max(0, Math.min(plain.length, Math.min(start, end)));
    const to = Math.max(from, Math.min(plain.length, Math.max(start, end)));
    const out: LexiRichRun[] = [];
    let offset = 0;
    let inserted = false;

    for (const run of runs) {
      const runEnd = offset + run.text.length;
      if (runEnd <= from) {
        out.push(run.clone());
      } else if (offset >= to) {
        if (!inserted) {
          for (const rep of replacement) { out.push(rep.clone()); }
          inserted = true;
        }
        out.push(run.clone());
      } else {
        if (offset < from) {
          out.push(run.clone(run.text.substring(0, from - offset)));
        }
        if (!inserted) {
          for (const rep of replacement) { out.push(rep.clone()); }
          inserted = true;
        }
        if (runEnd > to) {
          out.push(run.clone(run.text.substring(to - offset)));
        }
      }
      offset = runEnd;
    }
    if (!inserted) {
      for (const rep of replacement) { out.push(rep.clone()); }
    }
    return LexiRichMarkdown.normalizeRuns(out);
  }

  static sliceRuns(runs: LexiRichRun[], start: number, end: number): LexiRichRun[] {
    const plain = LexiRichMarkdown.plainTextOfRuns(runs);
    const from = Math.max(0, Math.min(plain.length, Math.min(start, end)));
    const to = Math.max(from, Math.min(plain.length, Math.max(start, end)));
    const out: LexiRichRun[] = [];
    let offset = 0;
    for (const run of runs) {
      const runEnd = offset + run.text.length;
      if (runEnd > from && offset < to) {
        const sliceStart = Math.max(0, from - offset);
        const sliceEnd = Math.min(run.text.length, to - offset);
        out.push(run.clone(run.text.substring(sliceStart, sliceEnd)));
      }
      offset = runEnd;
    }
    return LexiRichMarkdown.normalizeRuns(out);
  }

  static applyBlockTransform(model: LexiRichBlockModel, action: string): LexiRichBlockModel {
    const next = model.clone();
    if (/^h[1-6]$/.test(action)) {
      const targetLevel = Number(action.substring(1));
      if (next.kind === 'heading' && next.headingLevel === targetLevel) {
        next.kind = 'paragraph';
      } else {
        next.kind = 'heading';
        next.headingLevel = targetLevel;
      }
      return next;
    }
    if (action === 'heading-clear') {
      next.kind = 'paragraph';
      return next;
    }
    if (action === 'bullet') {
      next.kind = next.kind === 'bullet' ? 'paragraph' : 'bullet';
      if (!next.listMarker || next.listMarker === '.' || next.listMarker === ')') { next.listMarker = '-'; }
      return next;
    }
    if (action === 'ordered') {
      next.kind = next.kind === 'ordered' ? 'paragraph' : 'ordered';
      if (!next.orderedNumber) { next.orderedNumber = '1'; }
      next.listMarker = '.';
      return next;
    }
    if (action === 'todo') {
      if (next.kind === 'todo') {
        next.checked = !next.checked;
      } else {
        next.kind = 'todo';
        next.checked = false;
        if (!next.listMarker || next.listMarker === '.' || next.listMarker === ')') { next.listMarker = '-'; }
      }
      return next;
    }
    if (action === 'quote') {
      next.kind = next.kind === 'quote' ? 'paragraph' : 'quote';
      return next;
    }
    if (action === 'callout') {
      if (next.kind === 'callout') {
        next.kind = 'paragraph';
      } else {
        next.kind = 'callout';
        if (!next.calloutKind) { next.calloutKind = 'NOTE'; }
      }
      return next;
    }
    if (action === 'indent' && (next.kind === 'bullet' || next.kind === 'ordered' || next.kind === 'todo')) {
      if (next.indent.length < 8) { next.indent += '  '; }
      return next;
    }
    if (action === 'outdent' && (next.kind === 'bullet' || next.kind === 'ordered' || next.kind === 'todo')) {
      next.indent = next.indent.replace(/^( {1,2}|\t)/, '');
      return next;
    }
    return next;
  }

  static applyTypingShorthand(model: LexiRichBlockModel, caretOffset: number): LexiRichShorthandResult {
    const result = new LexiRichShorthandResult();
    result.model = model.clone();
    result.caretOffset = caretOffset;

    if (result.model.kind === 'bullet' && result.model.runs.length > 0 && result.model.runs[0].isPlain()) {
      const bulletTodo = /^\[([ xX])\] ([\s\S]*)$/.exec(result.model.runs[0].text);
      if (bulletTodo && caretOffset >= 4) {
        result.model.kind = 'todo';
        result.model.checked = bulletTodo[1].toLowerCase() === 'x';
        result.model.runs = LexiRichMarkdown.spliceRuns(result.model.runs, 0, 4, []);
        result.caretOffset = Math.max(0, caretOffset - 4);
        result.matched = true;
        return result;
      }
    }

    if (result.model.kind === 'paragraph' && result.model.runs.length > 0 && result.model.runs[0].isPlain()) {
      const firstText = result.model.runs[0].text;
      let prefixLen = 0;
      let matchedBlock = false;
      const heading = /^(#{1,6}) ([\s\S]*)$/.exec(firstText);
      const todo = /^(\s*)([-*+]) \[([ xX])\] ([\s\S]*)$/.exec(firstText);
      const ordered = /^(\s*)(\d{1,9})([.)]) ([\s\S]*)$/.exec(firstText);
      const bullet = /^(\s*)([-*+]) ([\s\S]*)$/.exec(firstText);
      const quote = /^> ([\s\S]*)$/.exec(firstText);

      if (heading) {
        prefixLen = heading[1].length + 1;
        if (caretOffset >= prefixLen) {
          result.model.kind = 'heading';
          result.model.headingLevel = heading[1].length;
          matchedBlock = true;
        }
      } else if (todo) {
        prefixLen = todo[1].length + todo[2].length + 5;
        if (caretOffset >= prefixLen) {
          result.model.kind = 'todo';
          result.model.indent = todo[1];
          result.model.listMarker = todo[2];
          result.model.checked = todo[3].toLowerCase() === 'x';
          matchedBlock = true;
        }
      } else if (ordered) {
        prefixLen = ordered[1].length + ordered[2].length + ordered[3].length + 1;
        if (caretOffset >= prefixLen) {
          result.model.kind = 'ordered';
          result.model.indent = ordered[1];
          result.model.orderedNumber = ordered[2];
          result.model.listMarker = ordered[3];
          matchedBlock = true;
        }
      } else if (bullet) {
        prefixLen = bullet[1].length + bullet[2].length + 1;
        if (caretOffset >= prefixLen) {
          result.model.kind = 'bullet';
          result.model.indent = bullet[1];
          result.model.listMarker = bullet[2];
          matchedBlock = true;
        }
      } else if (quote) {
        prefixLen = 2;
        if (caretOffset >= prefixLen) {
          result.model.kind = 'quote';
          matchedBlock = true;
        }
      }

      if (matchedBlock) {
        result.model.runs = LexiRichMarkdown.spliceRuns(result.model.runs, 0, prefixLen, []);
        result.caretOffset = Math.max(0, caretOffset - prefixLen);
        result.matched = true;
        return result;
      }
    }

    if (result.model.kind === 'paragraph' || result.model.kind === 'heading' ||
      result.model.kind === 'bullet' || result.model.kind === 'ordered' ||
      result.model.kind === 'todo' || result.model.kind === 'quote' || result.model.kind === 'callout') {
      let runStart = 0;
      for (let i = 0; i < result.model.runs.length; i++) {
        const run = result.model.runs[i];
        const runEnd = runStart + run.text.length;
        if (run.isPlain() && result.caretOffset > runStart && result.caretOffset <= runEnd) {
          const localCaret = result.caretOffset - runStart;
          const beforeCaret = run.text.substring(0, localCaret);
          let matchLen = 0;
          let removedMarkers = 0;
          const styledRun = new LexiRichRun();

          const boldMatch = /\*\*([^*\n]+)\*\*$/.exec(beforeCaret);
          const strikeMatch = /~~([^~\n]+)~~$/.exec(beforeCaret);
          const hlMatch = /==([^=\n]+)==$/.exec(beforeCaret);
          const codeMatch = /`([^`\n]+)`$/.exec(beforeCaret);
          const italicMatch = /(?:^|[^*])\*([^*\n]+)\*$/.exec(beforeCaret);

          if (boldMatch) {
            matchLen = boldMatch[0].length;
            removedMarkers = 4;
            styledRun.text = boldMatch[1];
            styledRun.bold = true;
          } else if (strikeMatch) {
            matchLen = strikeMatch[0].length;
            removedMarkers = 4;
            styledRun.text = strikeMatch[1];
            styledRun.strike = true;
          } else if (hlMatch) {
            matchLen = hlMatch[0].length;
            removedMarkers = 4;
            styledRun.text = hlMatch[1];
            styledRun.highlight = true;
          } else if (codeMatch) {
            matchLen = codeMatch[0].length;
            removedMarkers = 2;
            styledRun.text = codeMatch[1];
            styledRun.code = true;
          } else if (italicMatch) {
            const full = italicMatch[0];
            const inner = italicMatch[1];
            const exactLen = inner.length + 2;
            if (full.length >= exactLen) {
              matchLen = exactLen;
              removedMarkers = 2;
              styledRun.text = inner;
              styledRun.italic = true;
            }
          }

          if (matchLen > 0) {
            const replaceFrom = result.caretOffset - matchLen;
            const replaceTo = result.caretOffset;
            result.model.runs = LexiRichMarkdown.spliceRuns(result.model.runs, replaceFrom, replaceTo, [styledRun]);
            result.caretOffset = Math.max(0, result.caretOffset - removedMarkers);
            result.matched = true;
            return result;
          }
        }
        runStart = runEnd;
      }
    }

    return result;
  }

  static nextBlockAfterEnter(model: LexiRichBlockModel): string {
    if (model.kind === 'bullet') {
      return `${model.indent}${model.listMarker || '-'} `;
    }
    if (model.kind === 'ordered') {
      const current = parseInt(model.orderedNumber || '1', 10);
      const nextNum = Number.isFinite(current) ? current + 1 : 1;
      return `${model.indent}${String(nextNum)}${model.listMarker || '.'} `;
    }
    if (model.kind === 'todo') {
      return `${model.indent}${model.listMarker || '-'} [ ] `;
    }
    return '';
  }

  static tableMutate(model: LexiRichBlockModel, action: string, rowIdx: number, colIdx: number, nextValue: string = ''): LexiRichBlockModel {
    const next = model.clone();
    if (next.tableRows.length === 0) {
      next.tableRows = [['列 1', '列 2'], ['', '']];
      next.tableAlignments = ['left', 'left'];
    }
    const colCount = Math.max(1, next.tableRows[0].length);
    while (next.tableAlignments.length < colCount) { next.tableAlignments.push('left'); }

    if (action === 'update-cell') {
      if (rowIdx >= 0 && rowIdx < next.tableRows.length && colIdx >= 0 && colIdx < colCount) {
        next.tableRows[rowIdx][colIdx] = nextValue;
      }
      return next;
    }
    if (action === 'add-row') {
      const emptyRow: string[] = [];
      for (let c = 0; c < colCount; c++) { emptyRow.push(''); }
      const insertAt = rowIdx >= 1 && rowIdx < next.tableRows.length ? rowIdx + 1 : next.tableRows.length;
      next.tableRows.splice(insertAt, 0, emptyRow);
      return next;
    }
    if (action === 'del-row') {
      if (next.tableRows.length > 1) {
        const target = rowIdx >= 1 && rowIdx < next.tableRows.length ? rowIdx : next.tableRows.length - 1;
        if (target >= 1) { next.tableRows.splice(target, 1); }
      }
      return next;
    }
    if (action === 'add-col') {
      const insertCol = colIdx >= 0 && colIdx < colCount ? colIdx + 1 : colCount;
      for (let r = 0; r < next.tableRows.length; r++) {
        next.tableRows[r].splice(insertCol, 0, r === 0 ? `列 ${colCount + 1}` : '');
      }
      next.tableAlignments.splice(insertCol, 0, 'left');
      return next;
    }
    if (action === 'del-col') {
      if (colCount > 1) {
        const target = colIdx >= 0 && colIdx < colCount ? colIdx : colCount - 1;
        for (let r = 0; r < next.tableRows.length; r++) {
          next.tableRows[r].splice(target, 1);
        }
        next.tableAlignments.splice(target, 1);
      }
      return next;
    }
    if (action === 'align-left' || action === 'align-center' || action === 'align-right') {
      const target = colIdx >= 0 && colIdx < colCount ? colIdx : 0;
      next.tableAlignments[target] = action.substring(6);
      return next;
    }
    return next;
  }

  static blockPrefixLength(model: LexiRichBlockModel): number {
    if (model.kind === 'heading') {
      return Math.max(1, Math.min(6, model.headingLevel)) + 1;
    }
    if (model.kind === 'bullet') {
      return model.indent.length + (model.listMarker || '-').length + 1;
    }
    if (model.kind === 'ordered') {
      return model.indent.length + (model.orderedNumber || '1').length + (model.listMarker || '.').length + 1;
    }
    if (model.kind === 'todo') {
      return model.indent.length + (model.listMarker || '-').length + 5;
    }
    if (model.kind === 'quote') {
      return 2;
    }
    if (model.kind === 'callout') {
      const header = model.calloutTitle.trim()
        ? `> [!${model.calloutKind || 'NOTE'}] ${model.calloutTitle.trim()}`
        : `> [!${model.calloutKind || 'NOTE'}]`;
      return header.length + (model.newline || '\n').length + 2;
    }
    return 0;
  }

  private static buildPlainToMdOffsets(model: LexiRichBlockModel): number[] {
    const nl = model.newline || '\n';
    const map: number[] = [];
    let mdOffset = LexiRichMarkdown.blockPrefixLength(model);

    if (model.kind === 'paragraph' || model.kind === 'heading' ||
      model.kind === 'bullet' || model.kind === 'ordered' ||
      model.kind === 'todo' || model.kind === 'quote' || model.kind === 'callout') {
      const normalized = LexiRichMarkdown.normalizeRuns(model.runs);
      let openStrike = false;
      let openHighlight = false;
      let openHighlightColor = '';
      let openBold = false;
      let openItalic = false;

      const advanceCloseAll = (): void => {
        if (openItalic) { mdOffset += 1; openItalic = false; }
        if (openBold) { mdOffset += 2; openBold = false; }
        if (openHighlight) {
          mdOffset += openHighlightColor ? 7 : 2;
          openHighlight = false;
          openHighlightColor = '';
        }
        if (openStrike) { mdOffset += 2; openStrike = false; }
      };

      for (const run of normalized) {
        if (run.mathRaw) {
          advanceCloseAll();
          for (let i = 0; i < run.text.length; i++) {
            map.push(mdOffset + i);
          }
          mdOffset += run.text.length;
          continue;
        }

        const wantStrike = run.strike;
        const wantHighlight = run.highlight;
        const wantHighlightColor = wantHighlight ? run.highlightColor : '';
        const wantBold = run.bold;
        const wantItalic = run.italic;

        if (wantStrike !== openStrike && openStrike) {
          advanceCloseAll();
        } else if ((wantHighlight !== openHighlight || (wantHighlight && wantHighlightColor !== openHighlightColor)) && openHighlight) {
          if (openItalic) { mdOffset += 1; openItalic = false; }
          if (openBold) { mdOffset += 2; openBold = false; }
          mdOffset += openHighlightColor ? 7 : 2;
          openHighlight = false;
          openHighlightColor = '';
        } else if (wantBold !== openBold && openBold) {
          if (openItalic) { mdOffset += 1; openItalic = false; }
          mdOffset += 2;
          openBold = false;
        } else if (wantItalic !== openItalic && openItalic) {
          mdOffset += 1;
          openItalic = false;
        }

        if (wantStrike && !openStrike) { mdOffset += 2; openStrike = true; }
        if (wantHighlight && !openHighlight) {
          mdOffset += wantHighlightColor ? `<mark data-color="${wantHighlightColor}">`.length : 2;
          openHighlight = true;
          openHighlightColor = wantHighlightColor;
        }
        if (wantBold && !openBold) { mdOffset += 2; openBold = true; }
        if (wantItalic && !openItalic) { mdOffset += 1; openItalic = true; }

        if (run.wikiTarget.length > 0) {
          mdOffset += 2;
          if (run.wikiExplicitAlias && run.text !== run.wikiTarget) {
            mdOffset += run.wikiTarget.length + 1;
          }
          for (let i = 0; i < run.text.length; i++) {
            map.push(mdOffset + i);
          }
          mdOffset += run.text.length + 2;
        } else if (run.linkUrl.length > 0) {
          mdOffset += 1;
          for (let i = 0; i < run.text.length; i++) {
            map.push(mdOffset + i);
          }
          mdOffset += run.text.length + 2 + run.linkUrl.length + 1;
        } else if (run.code) {
          const tickCount = run.text.includes('`') ? 2 : 1;
          const pad = tickCount > 1 && (run.text.startsWith('`') || run.text.endsWith('`')) ? 1 : 0;
          mdOffset += tickCount + pad;
          for (let i = 0; i < run.text.length; i++) {
            map.push(mdOffset + i);
          }
          mdOffset += run.text.length + pad + tickCount;
        } else {
          const isQuote = model.kind === 'quote' || model.kind === 'callout';
          const fullPlain = isQuote ? LexiRichMarkdown.plainTextOfRuns(normalized) : '';
          for (let i = 0; i < run.text.length; i++) {
            map.push(mdOffset);
            if (isQuote && run.text[i] === '\n') {
              const globalIdx = map.length - 1;
              const nextChar = globalIdx + 1 < fullPlain.length ? fullPlain[globalIdx + 1] : '';
              mdOffset += nl.length + 1 + (nextChar && nextChar !== '\n' ? 1 : 0);
            } else if (model.kind === 'paragraph' && run.text[i] === '\n') {
              mdOffset += nl.length;
            } else {
              mdOffset += 1;
            }
          }
        }
      }
      advanceCloseAll();
      map.push(mdOffset);
      return map;
    }

    const serializedLen = LexiRichMarkdown.serializeBlock(model).length;
    map.push(Math.min(mdOffset, serializedLen));
    return map;
  }

  static plainOffsetToMarkdownOffset(model: LexiRichBlockModel, plainOffset: number): number {
    const map = LexiRichMarkdown.buildPlainToMdOffsets(model);
    if (map.length === 0) { return 0; }
    const idx = Math.max(0, Math.min(map.length - 1, plainOffset));
    return map[idx];
  }

  /**
   * RichEditorTextStyleResult.fontWeight reports OHOS::Ace::FontWeight enum ordinals (0..14),
   * where 9=Bold, 11=Bolder, 14=Regular, 5..8=600..900, and also supports CSS 100..900 values.
   */
  static isBoldFontWeight(weight: number, isHeading: boolean): boolean {
    if (!Number.isFinite(weight)) { return false; }
    if (isHeading) {
      return weight === 7 || weight === 8 || weight === 11 || weight >= 800;
    }
    return weight === 5 || weight === 6 || weight === 7 || weight === 8 ||
      weight === 9 || weight === 11 || weight >= 600;
  }

  static markdownOffsetToPlainOffset(raw: string, mdOffset: number): number {
    const model = LexiRichMarkdown.parseBlock(raw);
    const map = LexiRichMarkdown.buildPlainToMdOffsets(model);
    if (map.length === 0) { return 0; }
    const clamped = Math.max(0, mdOffset);
    for (let i = 0; i < map.length; i++) {
      if (map[i] >= clamped) {
        return i;
      }
    }
    return map.length - 1;
  }
}
