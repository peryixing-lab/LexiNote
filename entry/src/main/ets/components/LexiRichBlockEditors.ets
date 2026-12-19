import { KeyCode } from '@kit.InputKit';
import { LexiTheme, LexiThemePalette } from '../core/LexiTheme';
import { LexiTokens } from '../core/LexiTokens';
import { LexiRichBlockModel, LexiRichMarkdown, LexiRichRun } from '../core/LexiRichMarkdown';
import { MarkdownEngine } from '../core/MarkdownEngine';
import { LexiMathView } from './LexiMathView';

export class LexiRichFormatController {
  applyFormat: (action: string) => boolean = (_action: string): boolean => false;
  focusInput: () => void = (): void => {};
  setSelection: (plainStart: number, plainEnd: number) => void = (_start: number, _end: number): void => {};
}

class LexiRichToolDef {
  action: string;
  label: string;
  constructor(action: string, label: string) {
    this.action = action;
    this.label = label;
  }
}

const LEXI_BLOCK_TOOLS: LexiRichToolDef[] = [
  new LexiRichToolDef('heading-clear', '正文'),
  new LexiRichToolDef('h1', 'H1'),
  new LexiRichToolDef('h2', 'H2'),
  new LexiRichToolDef('h3', 'H3'),
  new LexiRichToolDef('bullet', '• 列表'),
  new LexiRichToolDef('ordered', '1. 列表'),
  new LexiRichToolDef('todo', '☑ 待办'),
  new LexiRichToolDef('quote', '引用'),
  new LexiRichToolDef('callout', '提示框')
];

const LEXI_INLINE_TOOLS: LexiRichToolDef[] = [
  new LexiRichToolDef('bold', 'B'),
  new LexiRichToolDef('italic', 'I'),
  new LexiRichToolDef('strike', 'S'),
  new LexiRichToolDef('highlight', '高亮'),
  new LexiRichToolDef('inline-code', '代码'),
  new LexiRichToolDef('clear-format', '清除')
];

const LEXI_CALLOUT_KINDS: string[] = ['NOTE', 'TIP', 'WARNING', 'IMPORTANT', 'CAUTION', 'QUESTION', 'EXAMPLE'];

@Component
export struct LexiRichTextBlockEditor {
  @StorageProp('lexiThemePalette') private palette: LexiThemePalette = LexiTheme.current();
  @StorageProp('lexiFontSize') private noteFontSize: number = 16;
  @StorageProp('lexiEffectiveAccent') private noteAccent: string = '#6E44D9';
  @Prop @Watch('externalMarkdownChanged') markdownText: string = '';
  @Prop @Watch('sessionKeyChanged') blockSessionKey: number = 0;
  @Prop editorId: string = 'live-rich-editor';
  @Prop placeholderText: string = '点击这里开始记录…';
  @Prop isEditable: boolean = true;
  @Prop initialPlainStart: number = -1;
  @Prop initialPlainEnd: number = -1;
  richFormatController: LexiRichFormatController = new LexiRichFormatController();
  onMarkdownChange: (markdown: string, plainStart: number, plainEnd: number) => void =
    (_md: string, _start: number, _end: number): void => {};
  onSelectionChanged: (plainStart: number, plainEnd: number) => void = (_start: number, _end: number): void => {};
  onAdvanceBlock: (currentMarkdown: string, nextMarkdown: string) => void =
    (_curr: string, _next: string): void => {};
  onRequestSource: () => void = (): void => {};
  onFinish: () => void = (): void => {};
  onExternalKey: (event: KeyEvent) => boolean = (_event: KeyEvent): boolean => false;

  @State private blockKind: string = 'paragraph';
  @State private headingLevel: number = 1;
  @State private todoChecked: boolean = false;
  @State private orderedLabel: string = '1';
  @State private listIndentDp: number = 0;
  @State private calloutKind: string = 'NOTE';
  @State private calloutTitle: string = '';
  @State private selBold: boolean = false;
  @State private selItalic: boolean = false;
  @State private selStrike: boolean = false;
  @State private selHighlight: boolean = false;
  @State private selCode: boolean = false;
  @State private activeSelStart: number = 0;
  @State private activeSelEnd: number = 0;

  private richController: RichEditorController = new RichEditorController();
  private blockModel: LexiRichBlockModel = new LexiRichBlockModel();
  private editorReady: boolean = false;
  private isHydrating: boolean = false;
  private pendingHydrate: boolean = false;
  private pendingSelectionApply: boolean = false;
  private lastEmittedMarkdown: string = '';
  private lastToolbarActionAt: number = 0;

  aboutToAppear(): void {
    this.loadModelFromMarkdown(this.markdownText, this.initialPlainStart, this.initialPlainEnd);
    this.richFormatController.applyFormat = (action: string): boolean => this.applyFormatAction(action);
    this.richFormatController.focusInput = (): void => { this.requestEditorFocus(); };
    this.richFormatController.setSelection = (start: number, end: number): void => {
      this.applySelectionToEditor(start, end, true);
    };
  }

  aboutToDisappear(): void {
    this.richFormatController.applyFormat = (_action: string): boolean => false;
    this.richFormatController.focusInput = (): void => {};
    this.richFormatController.setSelection = (_start: number, _end: number): void => {};
  }

  private sessionKeyChanged(): void {
    this.loadModelFromMarkdown(this.markdownText, this.initialPlainStart, this.initialPlainEnd);
    this.hydrateEditor();
    this.requestEditorFocus();
  }

  private externalMarkdownChanged(): void {
    if (this.markdownText === this.lastEmittedMarkdown) { return; }
    const start = this.initialPlainStart >= 0 ? this.initialPlainStart : this.activeSelStart;
    const end = this.initialPlainEnd >= 0 ? this.initialPlainEnd : this.activeSelEnd;
    this.loadModelFromMarkdown(this.markdownText, start, end);
    this.hydrateEditor();
  }

  private loadModelFromMarkdown(raw: string, selStart: number, selEnd: number): void {
    this.lastEmittedMarkdown = raw;
    this.blockModel = LexiRichMarkdown.parseBlock(raw);
    const plainLen = LexiRichMarkdown.plainTextOfRuns(this.blockModel.runs).length;
    const clampedStart = selStart >= 0 ? Math.max(0, Math.min(plainLen, selStart)) : plainLen;
    const clampedEnd = selEnd >= 0 ? Math.max(clampedStart, Math.min(plainLen, selEnd)) : clampedStart;
    this.activeSelStart = clampedStart;
    this.activeSelEnd = clampedEnd;
    this.syncVisualStates();
  }

  private syncVisualStates(): void {
    this.blockKind = this.blockModel.kind;
    this.headingLevel = this.blockModel.headingLevel;
    this.todoChecked = this.blockModel.checked;
    this.orderedLabel = this.blockModel.orderedNumber || '1';
    this.listIndentDp = Math.min(4, Math.floor(this.blockModel.indent.length / 2)) * 18;
    this.calloutKind = this.blockModel.calloutKind || 'NOTE';
    this.calloutTitle = this.blockModel.calloutTitle || '';
    this.refreshSelectionFlags();
  }

  private refreshSelectionFlags(): void {
    const plainLen = LexiRichMarkdown.plainTextOfRuns(this.blockModel.runs).length;
    if (plainLen === 0 || this.blockModel.runs.length === 0) {
      this.selBold = false;
      this.selItalic = false;
      this.selStrike = false;
      this.selHighlight = false;
      this.selCode = false;
      return;
    }
    let from = this.activeSelStart;
    let to = this.activeSelEnd;
    if (from === to) {
      from = Math.max(0, from - 1);
      to = Math.min(plainLen, from + 1);
    }
    const sliced = LexiRichMarkdown.sliceRuns(this.blockModel.runs, from, to);
    if (sliced.length === 0) {
      this.selBold = false;
      this.selItalic = false;
      this.selStrike = false;
      this.selHighlight = false;
      this.selCode = false;
      return;
    }
    this.selBold = sliced.every((r: LexiRichRun): boolean => r.bold);
    this.selItalic = sliced.every((r: LexiRichRun): boolean => r.italic);
    this.selStrike = sliced.every((r: LexiRichRun): boolean => r.strike);
    this.selHighlight = sliced.every((r: LexiRichRun): boolean => r.highlight);
    this.selCode = sliced.every((r: LexiRichRun): boolean => r.code);
  }

  private effectiveFontSize(): number {
    if (this.blockKind === 'heading') {
      const base = this.headingLevel === 1 ? 24 : this.headingLevel === 2 ? 20 : 17;
      return base * this.noteFontSize / 16;
    }
    if (this.blockKind === 'quote' || this.blockKind === 'callout') {
      return 14 * this.noteFontSize / 16;
    }
    return this.noteFontSize;
  }

  private effectiveLineHeight(): number {
    if (this.blockKind === 'heading') {
      const base = this.headingLevel === 1 ? 34 : this.headingLevel === 2 ? 28 : 26;
      return base * this.noteFontSize / 16;
    }
    if (this.blockKind === 'quote' || this.blockKind === 'callout') {
      return 23 * this.noteFontSize / 16;
    }
    return this.noteFontSize * 1.75;
  }

  private highlightBgColor(colorName: string): string {
    if (colorName === 'red') { return '#40F87171'; }
    if (colorName === 'orange') { return '#40FB923C'; }
    if (colorName === 'yellow') { return '#60FACC15'; }
    if (colorName === 'green') { return '#404ADE80'; }
    if (colorName === 'blue') { return '#4060A5FA'; }
    if (colorName === 'purple') { return '#40C084FC'; }
    return this.palette.brand_soft;
  }

  private isComposingIme(): boolean {
    if (!this.editorReady) { return false; }
    try {
      const preview = this.richController.getPreviewText();
      return preview !== undefined && preview.value !== undefined && preview.value.length > 0;
    } catch {
      return false;
    }
  }

  private baseTextStyle(): RichEditorTextStyle {
    const isHeading = this.blockKind === 'heading';
    const isMuted = this.blockKind === 'quote' || (this.blockKind === 'todo' && this.todoChecked);
    const deco: DecorationStyleInterface = {
      type: this.blockKind === 'todo' && this.todoChecked ? TextDecorationType.LineThrough : TextDecorationType.None
    };
    const bg: TextBackgroundStyle = { color: Color.Transparent, radius: 0 };
    const style: RichEditorTextStyle = {
      fontColor: isMuted ? this.palette.text_secondary : this.palette.text_primary,
      fontSize: this.effectiveFontSize(),
      lineHeight: this.effectiveLineHeight(),
      fontWeight: isHeading ? FontWeight.Bold : FontWeight.Regular,
      fontStyle: FontStyle.Normal,
      fontFamily: 'HarmonyOS Sans',
      decoration: deco,
      textBackgroundStyle: bg
    };
    return style;
  }

  private textStyleForRun(run: LexiRichRun): RichEditorTextStyle {
    const isHeading = this.blockKind === 'heading';
    const isTodoDone = this.blockKind === 'todo' && this.todoChecked;
    const isLink = run.wikiTarget.length > 0 || run.linkUrl.length > 0;
    const isMuted = this.blockKind === 'quote' || isTodoDone;

    let color: ResourceColor = isLink ? this.noteAccent
      : run.mathRaw ? this.palette.brand_ink
      : isMuted ? this.palette.text_secondary
      : this.palette.text_primary;

    let weight: FontWeight | number = (run.bold || isHeading) ? FontWeight.Bold : FontWeight.Regular;
    if (isHeading && run.bold) {
      weight = 800;
    }

    let decoType: TextDecorationType = TextDecorationType.None;
    if (run.strike || isTodoDone) {
      decoType = TextDecorationType.LineThrough;
    } else if (isLink) {
      decoType = TextDecorationType.Underline;
    }

    let bgColor: ResourceColor = Color.Transparent;
    let bgRadius = 0;
    if (run.highlight) {
      bgColor = this.highlightBgColor(run.highlightColor);
      bgRadius = 4;
    } else if (run.code) {
      bgColor = this.palette.soft_surface;
      bgRadius = 4;
    } else if (run.mathRaw) {
      bgColor = this.palette.brand_soft;
      bgRadius = 4;
    }

    const deco: DecorationStyleInterface = { type: decoType };
    const bg: TextBackgroundStyle = { color: bgColor, radius: bgRadius };
    const style: RichEditorTextStyle = {
      fontColor: color,
      fontSize: run.code ? Math.max(12, this.effectiveFontSize() - 1) : this.effectiveFontSize(),
      lineHeight: this.effectiveLineHeight(),
      fontWeight: weight,
      fontStyle: run.italic ? FontStyle.Italic : FontStyle.Normal,
      fontFamily: (run.code || run.mathRaw) ? 'monospace' : 'HarmonyOS Sans',
      decoration: deco,
      textBackgroundStyle: bg
    };
    return style;
  }

  private urlStyleForRun(run: LexiRichRun): RichEditorUrlStyle | undefined {
    if (run.wikiTarget.length > 0) {
      const encoded = encodeURIComponent(run.wikiTarget);
      const suffix = run.wikiExplicitAlias ? '#alias' : '';
      const urlStyle: RichEditorUrlStyle = { url: `lexi-wiki://${encoded}${suffix}` };
      return urlStyle;
    }
    if (run.linkUrl.length > 0) {
      const urlStyle: RichEditorUrlStyle = { url: `lexi-link://${encodeURIComponent(run.linkUrl)}` };
      return urlStyle;
    }
    if (run.highlight && run.highlightColor) {
      const urlStyle: RichEditorUrlStyle = { url: `lexi-hl://${run.highlightColor}` };
      return urlStyle;
    }
    if (run.mathRaw) {
      const urlStyle: RichEditorUrlStyle = { url: 'lexi-math://1' };
      return urlStyle;
    }
    return undefined;
  }

  private hydrateEditor(): void {
    if (!this.editorReady) {
      this.pendingHydrate = true;
      return;
    }
    if (this.isComposingIme()) {
      this.pendingHydrate = true;
      return;
    }
    this.pendingHydrate = false;
    this.isHydrating = true;
    try {
      this.richController.deleteSpans();
      for (const run of this.blockModel.runs) {
        if (!run.text) { continue; }
        const opts: RichEditorTextSpanOptions = {
          style: this.textStyleForRun(run)
        };
        const uStyle = this.urlStyleForRun(run);
        if (uStyle !== undefined) {
          opts.urlStyle = uStyle;
        }
        this.richController.addTextSpan(run.text, opts);
      }
      this.richController.setTypingStyle(this.baseTextStyle());
      this.applySelectionToEditor(this.activeSelStart, this.activeSelEnd, false);
    } finally {
      this.isHydrating = false;
    }
  }

  private applySelectionToEditor(start: number, end: number, requestFocus: boolean): void {
    const plainLen = LexiRichMarkdown.plainTextOfRuns(this.blockModel.runs).length;
    const clampedStart = Math.max(0, Math.min(plainLen, start));
    const clampedEnd = Math.max(clampedStart, Math.min(plainLen, end));
    this.activeSelStart = clampedStart;
    this.activeSelEnd = clampedEnd;
    if (!this.editorReady) {
      this.pendingSelectionApply = true;
      return;
    }
    this.pendingSelectionApply = false;
    try {
      if (requestFocus) {
        this.getUIContext().getFocusController().requestFocus(this.editorId);
      }
      if (clampedStart === clampedEnd) {
        this.richController.setCaretOffset(clampedStart);
      } else {
        this.richController.setSelection(clampedStart, clampedEnd);
      }
      this.refreshSelectionFlags();
    } catch {}
  }

  private requestEditorFocus(): void {
    if (!this.editorReady || !this.isEditable) { return; }
    try {
      this.getUIContext().getFocusController().requestFocus(this.editorId);
      this.applySelectionToEditor(this.activeSelStart, this.activeSelEnd, false);
    } catch {}
  }

  private runsFromController(): LexiRichRun[] {
    const spans = this.richController.getSpans();
    if (!spans) { return []; }
    const isHeading = this.blockKind === 'heading';
    const isTodoDone = this.blockKind === 'todo' && this.todoChecked;
    const runs: LexiRichRun[] = [];
    for (let i = 0; i < spans.length; i++) {
      const span = spans[i] as RichEditorTextSpanResult;
      if (span.value === undefined || span.value.length === 0) { continue; }
      const run = new LexiRichRun();
      run.text = span.value;
      const st = span.textStyle;
      if (st !== undefined) {
        run.bold = st.fontWeight !== undefined
          ? LexiRichMarkdown.isBoldFontWeight(Number(st.fontWeight), isHeading)
          : false;
        run.italic = st.fontStyle === FontStyle.Italic;
        run.code = (st.fontFamily || '').toLowerCase().includes('mono');
        if (!isTodoDone && st.decoration !== undefined && st.decoration.type === TextDecorationType.LineThrough) {
          run.strike = true;
        }
        if (st.textBackgroundStyle !== undefined && st.textBackgroundStyle.color !== undefined) {
          const bgStr = String(st.textBackgroundStyle.color);
          const hasBg = st.textBackgroundStyle.color !== Color.Transparent &&
            bgStr !== 'rgba(0,0,0,0)' && bgStr !== '#00000000' && bgStr !== '0';
          if (hasBg && !run.code) {
            run.highlight = true;
          }
        }
      }
      const rawUrl = span.urlStyle !== undefined && span.urlStyle.url !== undefined ? String(span.urlStyle.url) : '';
      if (rawUrl.startsWith('lexi-wiki://')) {
        const rest = rawUrl.substring('lexi-wiki://'.length);
        const hashIdx = rest.indexOf('#alias');
        const encodedTarget = hashIdx >= 0 ? rest.substring(0, hashIdx) : rest;
        run.wikiExplicitAlias = hashIdx >= 0;
        try { run.wikiTarget = decodeURIComponent(encodedTarget); } catch { run.wikiTarget = encodedTarget; }
      } else if (rawUrl.startsWith('lexi-link://')) {
        const encodedUrl = rawUrl.substring('lexi-link://'.length);
        try { run.linkUrl = decodeURIComponent(encodedUrl); } catch { run.linkUrl = encodedUrl; }
      } else if (rawUrl.startsWith('lexi-hl://')) {
        run.highlight = true;
        run.highlightColor = rawUrl.substring('lexi-hl://'.length);
      } else if (rawUrl.startsWith('lexi-math://')) {
        run.mathRaw = true;
        run.code = false;
        run.highlight = false;
      }
      runs.push(run);
    }
    return LexiRichMarkdown.normalizeRuns(runs);
  }

  private readCurrentCaretRange(): [number, number] {
    try {
      const sel = this.richController.getSelection();
      if (sel !== undefined && sel.selection !== undefined) {
        return [sel.selection[0], sel.selection[1]];
      }
    } catch {}
    try {
      const caret = this.richController.getCaretOffset();
      if (caret >= 0) { return [caret, caret]; }
    } catch {}
    return [this.activeSelStart, this.activeSelEnd];
  }

  private syncFromEditor(): void {
    if (this.isHydrating || !this.editorReady) { return; }
    if (this.isComposingIme()) { return; }

    this.blockModel.runs = this.runsFromController();
    const caretPair = this.readCurrentCaretRange();
    let selStart = caretPair[0];
    let selEnd = caretPair[1];

    const plain = LexiRichMarkdown.plainTextOfRuns(this.blockModel.runs);

    // Check newline handling in WYSIWYG.
    const nlIdx = plain.indexOf('\n');
    if (nlIdx >= 0) {
      const isMultiLine = this.blockKind === 'quote' || this.blockKind === 'callout';
      if (!isMultiLine) {
        const beforeRuns = LexiRichMarkdown.sliceRuns(this.blockModel.runs, 0, nlIdx);
        const afterRuns = LexiRichMarkdown.sliceRuns(this.blockModel.runs, nlIdx + 1, plain.length);
        if ((this.blockKind === 'bullet' || this.blockKind === 'ordered' || this.blockKind === 'todo') &&
          beforeRuns.length === 0 && afterRuns.length === 0) {
          this.blockModel.kind = 'paragraph';
          this.blockModel.runs = [];
          this.activeSelStart = 0;
          this.activeSelEnd = 0;
          this.syncVisualStates();
          this.emitModelMarkdown();
          this.hydrateEditor();
          return;
        }
        const currModel = this.blockModel.clone();
        currModel.runs = beforeRuns;
        const currMd = LexiRichMarkdown.serializeBlock(currModel);
        const nextPrefix = LexiRichMarkdown.nextBlockAfterEnter(this.blockModel);
        const afterMd = nextPrefix + LexiRichMarkdown.serializeInlineRuns(afterRuns);
        this.onAdvanceBlock(currMd, afterMd);
        return;
      } else if (plain.endsWith('\n\n')) {
        const trimmedRuns = LexiRichMarkdown.sliceRuns(this.blockModel.runs, 0, plain.length - 2);
        const currModel = this.blockModel.clone();
        currModel.runs = trimmedRuns;
        this.onAdvanceBlock(LexiRichMarkdown.serializeBlock(currModel), '');
        return;
      }
    }

    // Check inline or block Markdown shorthand conversion (e.g. "# Title", "- Item", "**bold**").
    const shorthand = LexiRichMarkdown.applyTypingShorthand(this.blockModel, selStart);
    if (shorthand.matched) {
      this.blockModel = shorthand.model;
      this.activeSelStart = shorthand.caretOffset;
      this.activeSelEnd = shorthand.caretOffset;
      this.syncVisualStates();
      this.emitModelMarkdown();
      this.hydrateEditor();
      return;
    }

    this.activeSelStart = selStart;
    this.activeSelEnd = selEnd;
    this.refreshSelectionFlags();
    this.emitModelMarkdown();
  }

  private emitModelMarkdown(): void {
    const serialized = LexiRichMarkdown.serializeBlock(this.blockModel);
    this.lastEmittedMarkdown = serialized;
    this.onMarkdownChange(serialized, this.activeSelStart, this.activeSelEnd);
  }

  private applyFormatAction(action: string): boolean {
    this.lastToolbarActionAt = Date.now();
    if (!this.isEditable) { return false; }
    if (this.editorReady && !this.isComposingIme()) {
      this.blockModel.runs = this.runsFromController();
    }
    if (action === 'heading-clear' || /^h[1-6]$/.test(action) || action === 'bullet' ||
      action === 'ordered' || action === 'todo' || action === 'quote' || action === 'callout' ||
      action === 'indent' || action === 'outdent') {
      this.blockModel = LexiRichMarkdown.applyBlockTransform(this.blockModel, action);
      this.syncVisualStates();
      this.emitModelMarkdown();
      this.hydrateEditor();
      this.requestEditorFocus();
      return true;
    }
    if (action === 'bold' || action === 'italic' || action === 'strike' || action === 'highlight' ||
      action.startsWith('highlight-') || action === 'inline-code' || action === 'clear-format' ||
      action === 'link' || action === 'wiki') {
      const caretPair = this.readCurrentCaretRange();
      const res = LexiRichMarkdown.toggleInlineFormat(this.blockModel.runs, caretPair[0], caretPair[1], action);
      this.blockModel.runs = res.runs;
      this.activeSelStart = res.selectionStart;
      this.activeSelEnd = res.selectionEnd;
      this.syncVisualStates();
      this.emitModelMarkdown();
      this.hydrateEditor();
      this.requestEditorFocus();
      return true;
    }
    return false;
  }

  private isBlockToolActive(action: string): boolean {
    if (action === 'heading-clear') { return this.blockKind === 'paragraph'; }
    if (action === 'h1') { return this.blockKind === 'heading' && this.headingLevel === 1; }
    if (action === 'h2') { return this.blockKind === 'heading' && this.headingLevel === 2; }
    if (action === 'h3') { return this.blockKind === 'heading' && this.headingLevel === 3; }
    return this.blockKind === action;
  }

  private isInlineToolActive(action: string): boolean {
    if (action === 'bold') { return this.selBold; }
    if (action === 'italic') { return this.selItalic; }
    if (action === 'strike') { return this.selStrike; }
    if (action === 'highlight') { return this.selHighlight; }
    if (action === 'inline-code') { return this.selCode; }
    return false;
  }

  private handlePreImeKey(event: KeyEvent): boolean {
    if (event.type === KeyType.Down && event.keyCode === KeyCode.KEYCODE_DEL &&
      this.activeSelStart === 0 && this.activeSelEnd === 0 && this.blockKind !== 'paragraph') {
      this.blockModel = LexiRichMarkdown.applyBlockTransform(this.blockModel, 'heading-clear');
      this.syncVisualStates();
      this.emitModelMarkdown();
      this.hydrateEditor();
      return true;
    }
    return this.onExternalKey(event);
  }

  private toggleTodoChecked(checked: boolean): void {
    this.lastToolbarActionAt = Date.now();
    this.blockModel.checked = checked;
    this.syncVisualStates();
    this.emitModelMarkdown();
    this.hydrateEditor();
  }

  private updateCalloutKind(index: number): void {
    this.lastToolbarActionAt = Date.now();
    if (index < 0 || index >= LEXI_CALLOUT_KINDS.length) { return; }
    this.blockModel.calloutKind = LEXI_CALLOUT_KINDS[index];
    this.syncVisualStates();
    this.emitModelMarkdown();
  }

  private calloutOptions(): SelectOption[] {
    return LEXI_CALLOUT_KINDS.map((name: string): SelectOption => ({ value: name }));
  }

  private surfaceBackground(): ResourceColor {
    if (this.blockKind === 'callout') { return LexiTokens.calloutBg(this.palette); }
    if (this.blockKind === 'quote') { return this.palette.soft_surface; }
    return this.palette.workspace_page;
  }

  private surfaceBorderColor(): ResourceColor {
    if (this.blockKind === 'callout') { return LexiTokens.calloutBorder(this.palette); }
    return this.palette.workspace_line;
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Scroll() {
          Row({ space: 4 }) {
            ForEach(LEXI_BLOCK_TOOLS, (tool: LexiRichToolDef) => {
              Button(tool.label, { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
                .height(26).fontSize(11).padding({ left: 7, right: 7 }).borderRadius(6).focusable(false)
                .fontColor(this.isBlockToolActive(tool.action) ? this.palette.brand_ink : this.palette.text_secondary)
                .backgroundColor(this.isBlockToolActive(tool.action) ? this.palette.brand_soft : Color.Transparent)
                .onClick((): void => { this.applyFormatAction(tool.action); })
            }, (tool: LexiRichToolDef): string => `blk-${tool.action}`)
            Divider().vertical(true).height(14).color(this.palette.divider).margin({ left: 2, right: 2 })
            ForEach(LEXI_INLINE_TOOLS, (tool: LexiRichToolDef) => {
              Button(tool.label, { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
                .height(26).fontSize(11).padding({ left: 7, right: 7 }).borderRadius(6).focusable(false)
                .fontWeight(tool.action === 'bold' ? FontWeight.Bold : FontWeight.Regular)
                .fontStyle(tool.action === 'italic' ? FontStyle.Italic : FontStyle.Normal)
                .fontColor(this.isInlineToolActive(tool.action) ? this.palette.brand_ink : this.palette.text_secondary)
                .backgroundColor(this.isInlineToolActive(tool.action) ? this.palette.brand_soft : Color.Transparent)
                .onClick((): void => { this.applyFormatAction(tool.action); })
            }, (tool: LexiRichToolDef): string => `inl-${tool.action}`)
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).layoutWeight(1)

        Button('源码', { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .height(26).fontSize(11).padding({ left: 7, right: 7 }).borderRadius(6).focusable(false)
          .fontColor(this.palette.text_secondary)
          .onClick((): void => { this.lastToolbarActionAt = Date.now(); this.onRequestSource(); })
        Button('完成', { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
          .height(26).fontSize(11).padding({ left: 8, right: 8 }).borderRadius(6).focusable(false)
          .fontColor(this.palette.brand_ink).backgroundColor(this.palette.brand_soft)
          .onClick((): void => { this.lastToolbarActionAt = Date.now(); this.onFinish(); })
      }.width('100%').alignItems(VerticalAlign.Center)

      Column({ space: 6 }) {
        if (this.blockKind === 'callout') {
          Row({ space: 6 }) {
            Select(this.calloutOptions()).value(this.calloutKind).font({ size: 11 }).height(28)
              .onSelect((index: number): void => { this.updateCalloutKind(index); })
            TextInput({ text: this.calloutTitle, placeholder: '提示标题（选填）' })
              .layoutWeight(1).height(30).fontSize(13).fontWeight(FontWeight.Medium)
              .fontColor(this.palette.text_primary).backgroundColor(Color.Transparent)
              .onFocus((): void => { this.lastToolbarActionAt = Date.now(); })
              .onChange((text: string): void => {
                if (text !== this.calloutTitle) {
                  this.calloutTitle = text;
                  this.blockModel.calloutTitle = text;
                  this.emitModelMarkdown();
                }
              })
          }.width('100%').alignItems(VerticalAlign.Center)
        }

        Row({ space: 8 }) {
          if (this.blockKind === 'todo') {
            Checkbox({ name: `${this.editorId}-todo` }).select(this.todoChecked).selectedColor(this.noteAccent)
              .margin({ top: 4 })
              .onChange((checked: boolean): void => {
                if (checked !== this.todoChecked) { this.toggleTodoChecked(checked); }
              })
          } else if (this.blockKind === 'bullet') {
            Text('•').fontSize(16).fontWeight(FontWeight.Medium).fontColor(this.palette.brand)
              .padding({ top: 4, left: 2 })
          } else if (this.blockKind === 'ordered') {
            Text(`${this.orderedLabel}.`).fontSize(15).fontWeight(FontWeight.Medium).fontColor(this.palette.brand)
              .padding({ top: 4, left: 2 })
          }

          RichEditor({ controller: this.richController })
            .id(this.editorId)
            .enabled(this.isEditable)
            .layoutWeight(1)
            .constraintSize({ minHeight: Math.max(40, Math.ceil(this.effectiveLineHeight() + 10)), maxHeight: 480 })
            .placeholder(this.placeholderText, { fontColor: this.palette.text_secondary })
            .caretColor(this.noteAccent)
            .enablePreviewText(true)
            .backgroundColor(Color.Transparent)
            .padding({ top: 2, bottom: 2 })
            .onReady((): void => {
              this.editorReady = true;
              this.hydrateEditor();
              if (this.pendingSelectionApply) {
                this.applySelectionToEditor(this.activeSelStart, this.activeSelEnd, true);
              } else {
                this.requestEditorFocus();
              }
            })
            .onDidChange((_before: TextRange, _after: TextRange): void => {
              this.syncFromEditor();
            })
            .onDidIMEInput((_range: TextRange): void => {
              if (this.pendingHydrate && !this.isComposingIme()) {
                this.hydrateEditor();
              } else {
                this.syncFromEditor();
              }
            })
            .onSelectionChange((range: RichEditorRange): void => {
              if (this.isHydrating) { return; }
              const start = range.start ?? 0;
              const end = range.end ?? start;
              this.activeSelStart = start;
              this.activeSelEnd = end;
              this.refreshSelectionFlags();
              this.onSelectionChanged(start, end);
            })
            .onKeyPreIme((event: KeyEvent): boolean => this.handlePreImeKey(event))
            .onBlur((): void => {
              if (this.blockKind !== 'callout' && Date.now() - this.lastToolbarActionAt > 240) {
                this.onFinish();
              }
            })
        }.width('100%').alignItems(VerticalAlign.Top).padding({ left: this.listIndentDp })
      }
      .width('100%')
      .padding(this.blockKind === 'quote'
        ? { left: LexiTokens.SPACE_5, right: LexiTokens.SPACE_4, top: 8, bottom: 8 }
        : { left: 10, right: 10, top: 8, bottom: 8 })
      .backgroundColor(this.surfaceBackground())
      .border(this.blockKind === 'quote'
        ? { width: { left: 3, top: 0.5, right: 0.5, bottom: 0.5 }, color: { left: this.palette.brand, top: this.palette.workspace_line, right: this.palette.workspace_line, bottom: this.palette.workspace_line } }
        : { width: 1, color: this.surfaceBorderColor() })
      .borderRadius(10)
    }
    .width('100%')
    .padding(10)
    .backgroundColor(this.palette.soft_surface)
    .borderRadius(12)
    .border({ width: 1, color: LexiTokens.focusRing(this.palette) })
  }
}

@Component
export struct LexiRichTableEditor {
  @StorageProp('lexiThemePalette') private palette: LexiThemePalette = LexiTheme.current();
  @Prop @Watch('markdownChanged') markdownText: string = '';
  @Prop isEditable: boolean = true;
  onMarkdownChange: (markdown: string) => void = (_md: string): void => {};
  onRequestSource: () => void = (): void => {};
  onFinish: () => void = (): void => {};

  @State private tableRows: string[][] = [['列 1', '列 2'], ['', '']];
  @State private tableAlignments: string[] = ['left', 'left'];
  @State private activeRowIndex: number = 0;
  @State private activeColIndex: number = 0;
  private blockModel: LexiRichBlockModel = new LexiRichBlockModel();
  private lastEmittedMarkdown: string = '';

  aboutToAppear(): void { this.loadTable(this.markdownText); }

  private markdownChanged(): void {
    if (this.markdownText === this.lastEmittedMarkdown) { return; }
    this.loadTable(this.markdownText);
  }

  private loadTable(raw: string): void {
    this.lastEmittedMarkdown = raw;
    const parsed = LexiRichMarkdown.parseBlock(raw);
    this.blockModel = parsed;
    this.tableRows = parsed.tableRows.length > 0 ? parsed.tableRows.map((r: string[]): string[] => r.slice()) : [['列 1', '列 2'], ['', '']];
    this.tableAlignments = parsed.tableAlignments.length > 0 ? parsed.tableAlignments.slice() : ['left', 'left'];
  }

  private commitModel(next: LexiRichBlockModel): void {
    this.blockModel = next;
    this.tableRows = next.tableRows.map((r: string[]): string[] => r.slice());
    this.tableAlignments = next.tableAlignments.slice();
    const md = LexiRichMarkdown.serializeBlock(next);
    this.lastEmittedMarkdown = md;
    this.onMarkdownChange(md);
  }

  private mutate(action: string): void {
    const next = LexiRichMarkdown.tableMutate(this.blockModel, action, this.activeRowIndex, this.activeColIndex);
    this.commitModel(next);
  }

  private updateCell(rowIdx: number, colIdx: number, text: string): void {
    if (rowIdx < this.tableRows.length && colIdx < this.tableRows[rowIdx].length &&
      this.tableRows[rowIdx][colIdx] === text) { return; }
    const next = LexiRichMarkdown.tableMutate(this.blockModel, 'update-cell', rowIdx, colIdx, text);
    this.commitModel(next);
  }

  private textAlignForCol(colIdx: number): TextAlign {
    const align = this.tableAlignments[colIdx] || 'left';
    if (align === 'center') { return TextAlign.Center; }
    if (align === 'right') { return TextAlign.End; }
    return TextAlign.Start;
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 4 }) {
        Scroll() {
          Row({ space: 4 }) {
            Button('+行', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
              .fontColor(this.palette.brand_ink).onClick((): void => { this.mutate('add-row'); })
            Button('+列', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
              .fontColor(this.palette.brand_ink).onClick((): void => { this.mutate('add-col'); })
            Button('删行', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
              .fontColor(this.palette.text_secondary).enabled(this.tableRows.length > 1)
              .onClick((): void => { this.mutate('del-row'); })
            Button('删列', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
              .fontColor(this.palette.text_secondary).enabled(this.tableAlignments.length > 1)
              .onClick((): void => { this.mutate('del-col'); })
            Button('左', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
              .fontColor((this.tableAlignments[this.activeColIndex] || 'left') === 'left' ? this.palette.brand_ink : this.palette.text_secondary)
              .onClick((): void => { this.mutate('align-left'); })
            Button('中', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
              .fontColor(this.tableAlignments[this.activeColIndex] === 'center' ? this.palette.brand_ink : this.palette.text_secondary)
              .onClick((): void => { this.mutate('align-center'); })
            Button('右', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
              .fontColor(this.tableAlignments[this.activeColIndex] === 'right' ? this.palette.brand_ink : this.palette.text_secondary)
              .onClick((): void => { this.mutate('align-right'); })
          }
        }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).layoutWeight(1)
        Button('源码', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
          .fontColor(this.palette.text_secondary).onClick((): void => { this.onRequestSource(); })
        Button('完成', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 8, right: 8 })
          .fontColor(this.palette.brand_ink).backgroundColor(this.palette.brand_soft).onClick((): void => { this.onFinish(); })
      }.width('100%')

      Scroll() {
        Column() {
          ForEach(this.tableRows, (row: string[], rowIdx: number) => {
            Row() {
              ForEach(row, (cellText: string, colIdx: number) => {
                TextInput({ text: cellText, placeholder: rowIdx === 0 ? '表头' : '内容' })
                  .width(156).constraintSize({ minHeight: 42 }).padding({ left: 10, right: 10, top: 8, bottom: 8 })
                  .fontSize(13).fontWeight(rowIdx === 0 ? FontWeight.Bold : FontWeight.Regular)
                  .fontColor(this.palette.text_primary)
                  .textAlign(this.textAlignForCol(colIdx))
                  .border({ width: 0.5, color: this.palette.divider })
                  .borderRadius(0)
                  .backgroundColor(rowIdx === 0 ? this.palette.brand_soft : rowIdx % 2 === 0 ? this.palette.soft_surface : this.palette.surface)
                  .enabled(this.isEditable)
                  .onFocus((): void => { this.activeRowIndex = rowIdx; this.activeColIndex = colIdx; })
                  .onChange((nextText: string): void => { this.updateCell(rowIdx, colIdx, nextText); })
              }, (_cell: string, colIdx: number): string => `tbl-c-${rowIdx}-${colIdx}`)
            }.alignItems(VerticalAlign.Top)
          }, (_row: string[], rowIdx: number): string => `tbl-r-${rowIdx}`)
        }.alignItems(HorizontalAlign.Start)
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Auto).width('100%')
    }
    .width('100%').padding(10).backgroundColor(this.palette.soft_surface).borderRadius(12)
    .border({ width: 1, color: LexiTokens.focusRing(this.palette) })
  }
}

@Component
export struct LexiFormulaBlockEditor {
  @StorageProp('lexiThemePalette') private palette: LexiThemePalette = LexiTheme.current();
  @StorageProp('lexiFontSize') private noteFontSize: number = 16;
  @StorageProp('lexiEffectiveAccent') private noteAccent: string = '#6E44D9';
  @Prop @Watch('markdownChanged') markdownText: string = '';
  @Prop isEditable: boolean = true;
  onMarkdownChange: (markdown: string) => void = (_md: string): void => {};
  onRequestSource: () => void = (): void => {};
  onFinish: () => void = (): void => {};

  @State private formulaBody: string = '';
  private blockModel: LexiRichBlockModel = new LexiRichBlockModel();
  private lastEmittedMarkdown: string = '';

  aboutToAppear(): void { this.loadFormula(this.markdownText); }

  private markdownChanged(): void {
    if (this.markdownText === this.lastEmittedMarkdown) { return; }
    this.loadFormula(this.markdownText);
  }

  private loadFormula(raw: string): void {
    this.lastEmittedMarkdown = raw;
    this.blockModel = LexiRichMarkdown.parseBlock(raw);
    this.formulaBody = this.blockModel.formulaBody;
  }

  private updateFormula(text: string): void {
    if (text === this.formulaBody) { return; }
    this.formulaBody = text;
    this.blockModel.formulaBody = text;
    const md = LexiRichMarkdown.serializeBlock(this.blockModel);
    this.lastEmittedMarkdown = md;
    this.onMarkdownChange(md);
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text('数学公式').fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.palette.brand_ink).layoutWeight(1)
        Button('源码', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
          .fontColor(this.palette.text_secondary).onClick((): void => { this.onRequestSource(); })
        Button('完成', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 8, right: 8 })
          .fontColor(this.palette.brand_ink).backgroundColor(this.palette.brand_soft).onClick((): void => { this.onFinish(); })
      }.width('100%')

      if (this.formulaBody.trim().length > 0) {
        Column() {
          LexiMathView({ sourceText: this.formulaBody, displayMode: true, textSize: this.noteFontSize })
        }.width('100%').padding(12).backgroundColor(this.palette.workspace_page).borderRadius(10)
          .border({ width: 0.5, color: this.palette.workspace_line })
      }

      TextArea({ text: this.formulaBody, placeholder: '输入 LaTeX 公式内容，例如 \\frac{a}{b}' })
        .enabled(this.isEditable).width('100%').constraintSize({ minHeight: 68, maxHeight: 240 })
        .fontFamily('monospace').fontSize(13).lineHeight(21)
        .fontColor(this.palette.text_primary).placeholderColor(this.palette.text_secondary)
        .caretColor(this.noteAccent).backgroundColor(this.palette.workspace_page).borderRadius(8).padding(10)
        .onChange((text: string): void => { this.updateFormula(text); })
    }
    .width('100%').padding(10).backgroundColor(this.palette.soft_surface).borderRadius(12)
    .border({ width: 1, color: LexiTokens.focusRing(this.palette) })
  }
}

@Component
export struct LexiImageBlockEditor {
  @StorageProp('lexiThemePalette') private palette: LexiThemePalette = LexiTheme.current();
  @Prop @Watch('markdownChanged') markdownText: string = '';
  @Prop notePath: string = '';
  @Prop isEditable: boolean = true;
  onMarkdownChange: (markdown: string) => void = (_md: string): void => {};
  onRequestSource: () => void = (): void => {};
  onFinish: () => void = (): void => {};

  @State private imageAlt: string = '';
  @State private imageSource: string = '';
  private blockModel: LexiRichBlockModel = new LexiRichBlockModel();
  private lastEmittedMarkdown: string = '';

  aboutToAppear(): void { this.loadImage(this.markdownText); }

  private markdownChanged(): void {
    if (this.markdownText === this.lastEmittedMarkdown) { return; }
    this.loadImage(this.markdownText);
  }

  private loadImage(raw: string): void {
    this.lastEmittedMarkdown = raw;
    this.blockModel = LexiRichMarkdown.parseBlock(raw);
    this.imageAlt = this.blockModel.imageAlt;
    this.imageSource = this.blockModel.imageSource;
  }

  private emitImage(): void {
    this.blockModel.imageAlt = this.imageAlt;
    this.blockModel.imageSource = this.imageSource;
    const md = LexiRichMarkdown.serializeBlock(this.blockModel);
    this.lastEmittedMarkdown = md;
    this.onMarkdownChange(md);
  }

  private resolvedPreviewUri(): string {
    return MarkdownEngine.resolveImageSource(this.imageSource, this.notePath);
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text('图片').fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.palette.brand_ink).layoutWeight(1)
        Button('源码', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
          .fontColor(this.palette.text_secondary).onClick((): void => { this.onRequestSource(); })
        Button('完成', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 8, right: 8 })
          .fontColor(this.palette.brand_ink).backgroundColor(this.palette.brand_soft).onClick((): void => { this.onFinish(); })
      }.width('100%')

      if (this.resolvedPreviewUri().length > 0) {
        Image(this.resolvedPreviewUri()).width('100%').constraintSize({ maxHeight: 280 })
          .objectFit(ImageFit.Contain).autoResize(true).borderRadius(8)
      }

      TextInput({ text: this.imageAlt, placeholder: '图片说明（Alt）' }).enabled(this.isEditable).height(34).fontSize(13)
        .fontColor(this.palette.text_primary).backgroundColor(this.palette.workspace_page).borderRadius(8)
        .onChange((text: string): void => { this.imageAlt = text; this.emitImage(); })
      TextInput({ text: this.imageSource, placeholder: '图片路径或 URL' }).enabled(this.isEditable).height(34).fontSize(12)
        .fontColor(this.palette.text_secondary).backgroundColor(this.palette.workspace_page).borderRadius(8)
        .onChange((text: string): void => { this.imageSource = text; this.emitImage(); })
    }
    .width('100%').padding(10).backgroundColor(this.palette.soft_surface).borderRadius(12)
    .border({ width: 1, color: LexiTokens.focusRing(this.palette) })
  }
}

@Component
export struct LexiDividerBlockEditor {
  @StorageProp('lexiThemePalette') private palette: LexiThemePalette = LexiTheme.current();
  onInsertBelow: () => void = (): void => {};
  onDeleteBlock: () => void = (): void => {};
  onRequestSource: () => void = (): void => {};
  onFinish: () => void = (): void => {};

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Text('分隔线').fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.palette.brand_ink).layoutWeight(1)
        Button('下方新建段落', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
          .fontColor(this.palette.brand_ink).onClick((): void => { this.onInsertBelow(); })
        Button('删除', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
          .fontColor(this.palette.error).onClick((): void => { this.onDeleteBlock(); })
        Button('源码', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 6, right: 6 })
          .fontColor(this.palette.text_secondary).onClick((): void => { this.onRequestSource(); })
        Button('完成', { buttonStyle: ButtonStyleMode.TEXTUAL }).height(26).fontSize(11).padding({ left: 8, right: 8 })
          .fontColor(this.palette.brand_ink).backgroundColor(this.palette.brand_soft).onClick((): void => { this.onFinish(); })
      }.width('100%')
      Divider().color(this.palette.divider).strokeWidth(1).margin({ top: 4, bottom: 4 })
    }
    .width('100%').padding(10).backgroundColor(this.palette.soft_surface).borderRadius(12)
    .border({ width: 1, color: LexiTokens.focusRing(this.palette) })
  }
}
