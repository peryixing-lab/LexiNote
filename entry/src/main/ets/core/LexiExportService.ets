import { common, Want, wantConstant } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit';
import { pdfService } from '@kit.PDFKit';
import { LexiMarkdownInlineSpan, MarkdownEngine } from './MarkdownEngine';
import { MarkdownBlock, NoteItem } from './LexiModels';
import { LexiPdfExportRenderer } from './LexiPdfExportRenderer';
import { LexiMermaidSvg } from './LexiMermaidSvg';

const MAX_INLINE_IMAGE_BYTES: number = 4 * 1024 * 1024;

export class LexiExportService {
  static async saveBytes(context: common.UIAbilityContext, filename: string, bytes: ArrayBuffer): Promise<void> {
    const paths = await new picker.DocumentViewPicker(context).save({ newFileNames: [filename.replace(/[\\/:*?"<>|]/g, '_')] });
    if (!paths.length) { return; }
    const file = await fs.open(paths[0], fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try { await fs.write(file.fd, bytes); } finally { await fs.close(file); }
  }

  static escapeHtml(raw: string): string {
    return raw
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  private static safeLinkHref(raw: string): string {
    const trimmed = raw.trim();
    if (/^(?:https?:\/\/|mailto:)/i.test(trimmed)) {
      return LexiExportService.escapeHtml(trimmed);
    }
    return '';
  }

  private static imageMimeType(pathStr: string): string {
    const lower = pathStr.toLowerCase();
    if (lower.endsWith('.png')) { return 'image/png'; }
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) { return 'image/jpeg'; }
    if (lower.endsWith('.webp')) { return 'image/webp'; }
    if (lower.endsWith('.gif')) { return 'image/gif'; }
    if (lower.endsWith('.bmp')) { return 'image/bmp'; }
    return '';
  }

  private static resolveLocalImageDataUri(rawSource: string, notePath: string): string {
    const cleaned = rawSource.trim().replace(/^<|>$/g, '');
    if (cleaned.length === 0) { return ''; }
    if (/^data:image\/(?:png|jpeg|jpg|webp|gif|bmp);base64,/i.test(cleaned)) {
      return cleaned;
    }
    if (/^https?:\/\//i.test(cleaned)) {
      return '';
    }
    const resolved = MarkdownEngine.resolveImageSource(cleaned, notePath);
    if (!resolved) { return ''; }
    let localPath = resolved;
    if (resolved.startsWith('file://')) {
      try {
        localPath = new fileUri.FileUri(resolved).path;
      } catch (_error) {
        return '';
      }
    }
    const mime = LexiExportService.imageMimeType(localPath);
    if (!mime) { return ''; }
    try {
      const stat = fs.statSync(localPath);
      if (!stat.isFile() || stat.size <= 0 || stat.size > MAX_INLINE_IMAGE_BYTES) {
        return '';
      }
      const fd = fs.openSync(localPath, fs.OpenMode.READ_ONLY);
      const buffer = new ArrayBuffer(stat.size);
      try {
        fs.readSync(fd.fd, buffer);
      } finally {
        fs.closeSync(fd);
      }
      const encoded = new util.Base64Helper().encodeToStringSync(new Uint8Array(buffer));
      return `data:${mime};base64,${encoded}`;
    } catch (_error) {
      return '';
    }
  }

  private static renderInlineHtml(text: string): string {
    const spans: LexiMarkdownInlineSpan[] = MarkdownEngine.inlineSpans(text);
    const parts: string[] = [];
    for (let i = 0; i < spans.length; i++) {
      const span = spans[i];
      const escaped = LexiExportService.escapeHtml(span.text);
      if (span.kind === 'bold') {
        parts.push(`<strong>${escaped}</strong>`);
      } else if (span.kind === 'italic') {
        parts.push(`<em>${escaped}</em>`);
      } else if (span.kind === 'strike') {
        parts.push(`<del>${escaped}</del>`);
      } else if (span.kind === 'code') {
        parts.push(`<code class="inline-code">${escaped}</code>`);
      } else if (span.kind === 'highlight') {
        const colorCls = span.target ? ` hl-${LexiExportService.escapeHtml(span.target)}` : '';
        parts.push(`<mark class="hl${colorCls}">${escaped}</mark>`);
      } else if (span.kind === 'link') {
        parts.push(`<span class="wikilink">${escaped}</span>`);
      } else if (span.kind === 'url') {
        const href = LexiExportService.safeLinkHref(span.target);
        if (href.length > 0) {
          parts.push(`<a class="ext-link" href="${href}">${escaped}</a>`);
        } else {
          parts.push(escaped);
        }
      } else if (span.kind === 'math') {
        parts.push(`<span class="math-inline" data-latex="${LexiExportService.escapeHtml(span.text)}">$${escaped}$</span>`);
      } else if (span.kind === 'footnote') {
        parts.push(`<sup class="footnote-ref">${escaped}</sup>`);
      } else if (span.kind === 'math-display') {
        parts.push(`<div class="math-block" data-latex="${LexiExportService.escapeHtml(span.text)}">$$${escaped}$$</div>`);
      } else {
        parts.push(escaped);
      }
    }
    return parts.join('');
  }

  private static formatTimestamp(ms: number): string {
    if (!ms || ms <= 0) { return ''; }
    const d = new Date(ms);
    const pad = (n: number): string => (n < 10 ? `0${n}` : `${n}`);
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
  }

  /** Builds escaped A4 print HTML body for the off-screen ArkWeb KaTeX PDF pipeline. */
  static buildPdfHtml(note: NoteItem): string {
    const title = LexiExportService.escapeHtml(note.title || MarkdownEngine.displayTitle(note) || '未命名笔记');
    const metaParts: string[] = [];
    if (note.notebook && note.notebook.trim().length > 0) {
      metaParts.push(`<span>笔记本：${LexiExportService.escapeHtml(note.notebook.trim())}</span>`);
    }
    const stamp = LexiExportService.formatTimestamp(note.updatedAt);
    if (stamp.length > 0) {
      metaParts.push(`<span>更新：${LexiExportService.escapeHtml(stamp)}</span>`);
    }
    if (Array.isArray(note.tags) && note.tags.length > 0) {
      const tagsText = note.tags.map((tag: string): string => `#${LexiExportService.escapeHtml(tag)}`).join(' ');
      metaParts.push(`<span>标签：${tagsText}</span>`);
    }

    const out: string[] = [];
    out.push(`<header class="doc-header"><h1>${title}</h1>`);
    if (metaParts.length > 0) {
      out.push(`<div class="doc-meta">${metaParts.join('')}</div>`);
    }
    out.push('</header>');

    const blocks: MarkdownBlock[] = MarkdownEngine.parseBlocks(note.content || '');
    let listOpen: string = '';
    const closeList = (): void => {
      if (listOpen.length > 0) {
        out.push(`</${listOpen}>`);
        listOpen = '';
      }
    };

    for (let i = 0; i < blocks.length; i++) {
      const block = blocks[i];
      if (block.kind === 'bullet' || block.kind === 'todo') {
        if (listOpen !== 'ul') { closeList(); out.push('<ul>'); listOpen = 'ul'; }
        if (block.kind === 'todo') {
          const box = block.checked ? '<span class="todo-box checked">&#10003;</span>' : '<span class="todo-box"></span>';
          const textCls = block.checked ? ' class="todo-done"' : '';
          out.push(`<li class="todo-item">${box}<span${textCls}>${LexiExportService.renderInlineHtml(block.text)}</span></li>`);
        } else {
          out.push(`<li>${LexiExportService.renderInlineHtml(block.text)}</li>`);
        }
        continue;
      }
      if (block.kind === 'ordered') {
        if (listOpen !== 'ol') { closeList(); out.push('<ol>'); listOpen = 'ol'; }
        out.push(`<li>${LexiExportService.renderInlineHtml(block.text)}</li>`);
        continue;
      }
      closeList();

      if (block.kind === 'h1' || block.kind === 'h2' || block.kind === 'h3') {
        const rawLevel = Number.parseInt(block.meta || '', 10);
        const level = Number.isFinite(rawLevel) ? Math.max(1, Math.min(6, rawLevel)) : Number.parseInt(block.kind.substring(1), 10);
        out.push(`<h${level}>${LexiExportService.renderInlineHtml(block.text)}</h${level}>`);
      } else if (block.kind === 'hr') {
        out.push('<hr>');
      } else if (block.kind === 'formula') {
        const latex = block.text.trim();
        out.push(`<div class="math-block" data-latex="${LexiExportService.escapeHtml(latex)}">$$${LexiExportService.escapeHtml(latex)}$$</div>`);
      } else if (block.kind === 'code') {
        if (LexiMermaidSvg.isMermaidLanguage(block.meta)) {
          out.push(`<div class="mermaid-block" style="margin:12px 0;text-align:center;">${LexiMermaidSvg.renderSvg(block.text, false)}</div>`);
        } else {
          const lang = block.meta && block.meta !== 'code' ? `<div class="code-lang">${LexiExportService.escapeHtml(block.meta)}</div>` : '';
          out.push(`<pre class="code-block">${lang}<code>${LexiExportService.escapeHtml(block.text)}</code></pre>`);
        }
      } else if (block.kind === 'footnote-def') {
        out.push(`<div class="footnote-def" style="font-size:12px;color:#666;margin:4px 0;"><strong>[^${LexiExportService.escapeHtml(block.meta)}]</strong> ${LexiExportService.renderInlineHtml(block.text)}</div>`);
      } else if (block.kind === 'quote') {
        out.push(`<blockquote>${LexiExportService.renderInlineHtml(block.text).replace(/\n/g, '<br>')}</blockquote>`);
      } else if (block.kind === 'callout') {
        const label = LexiExportService.escapeHtml((block.meta || 'NOTE').toUpperCase());
        out.push(`<div class="callout"><div class="callout-title">${label}</div><div>${LexiExportService.renderInlineHtml(block.text).replace(/\n/g, '<br>')}</div></div>`);
      } else if (block.kind === 'table') {
        const table = MarkdownEngine.tableData(block);
        if (table.rows.length > 0) {
          out.push('<table><thead><tr>');
          const headers = table.rows[0];
          for (let c = 0; c < headers.length; c++) {
            const align = table.alignments[c] || 'left';
            out.push(`<th style="text-align:${align}">${LexiExportService.renderInlineHtml(headers[c])}</th>`);
          }
          out.push('</tr></thead><tbody>');
          for (let r = 1; r < table.rows.length; r++) {
            out.push('<tr>');
            const row = table.rows[r];
            for (let c = 0; c < headers.length; c++) {
              const align = table.alignments[c] || 'left';
              const cell = c < row.length ? row[c] : '';
              out.push(`<td style="text-align:${align}">${LexiExportService.renderInlineHtml(cell)}</td>`);
            }
            out.push('</tr>');
          }
          out.push('</tbody></table>');
        }
      } else if (block.kind === 'image') {
        const dataUri = LexiExportService.resolveLocalImageDataUri(block.meta, note.path || '');
        const alt = LexiExportService.escapeHtml(block.text || '');
        if (dataUri.length > 0) {
          const cap = alt.length > 0 ? `<figcaption>${alt}</figcaption>` : '';
          out.push(`<figure class="img-figure"><img src="${dataUri}" alt="${alt}">${cap}</figure>`);
        } else {
          out.push(`<p>[图片：${alt || LexiExportService.escapeHtml(block.meta)}]</p>`);
        }
      } else {
        out.push(`<p>${LexiExportService.renderInlineHtml(block.text).replace(/\n/g, '<br>')}</p>`);
      }
    }
    closeList();
    return out.join('\n');
  }

  private static buildFallbackPdfBytes(context: common.UIAbilityContext, note: NoteItem): ArrayBuffer {
    const document = new pdfService.PdfDocument();
    const path = context.cacheDir + '/lexi-export-' + Date.now() + '.pdf';
    try {
      if (!document.createDocument(595, 842)) { throw new Error('无法创建 PDF'); }
      const body = MarkdownEngine.parseFrontmatter(note.content || '').body;
      const cleanTitle = note.title || MarkdownEngine.displayTitle(note) || '未命名笔记';
      const allRows: string[] = [];
      const style = new pdfService.TextStyle(); style.textSize = 11.5;
      const font = new pdfService.FontInfo(); font.fontName = 'HarmonyOS Sans SC'; style.fontInfo = font;
      for (const paragraph of (cleanTitle + '\n\n' + body).split('\n')) {
        let line = ''; let units = 0;
        const rows: string[] = [];
        for (const character of paragraph) {
          const size = character.charCodeAt(0) > 255 ? 2 : 1;
          if (units + size > 76) { rows.push(line); line = ''; units = 0; }
          line += character; units += size;
        }
        rows.push(line);
        for (const row of rows) { allRows.push(row); }
      }
      const pageCount = Math.max(1, Math.ceil(allRows.length / 37));
      for (let index = 1; index < pageCount; index++) { document.insertBlankPage(0, 595, 842); }
      for (let index = 0; index < allRows.length; index++) {
        document.getPage(Math.floor(index / 37)).addTextObject(allRows[index], 48, 790 - (index % 37) * 20, style);
      }
      if (!document.saveDocument(path)) { throw new Error('PDF 保存失败'); }
      const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
      const data = new ArrayBuffer(fs.statSync(path).size);
      try { fs.readSync(file.fd, data); } finally { fs.closeSync(file); }
      return data;
    } finally {
      document.releaseDocument();
      try { if (fs.accessSync(path)) { fs.unlinkSync(path); } } catch (_error) { /* ignore */ }
    }
  }

  static async renderPdfBytes(context: common.UIAbilityContext, note: NoteItem): Promise<ArrayBuffer> {
    const html = LexiExportService.buildPdfHtml(note);
    const richBytes = await LexiPdfExportRenderer.renderToPdfBytes(html);
    if (richBytes && richBytes.byteLength > 0) {
      const output = new ArrayBuffer(richBytes.byteLength);
      new Uint8Array(output).set(richBytes);
      return output;
    }
    return LexiExportService.buildFallbackPdfBytes(context, note);
  }

  static async pdf(context: common.UIAbilityContext, note: NoteItem): Promise<void> {
    const output = await LexiExportService.renderPdfBytes(context, note);
    await LexiExportService.saveBytes(context, (note.title || '笔记') + '.pdf', output);
  }

  private static sanitizeHandoffPdfName(rawTitle: string): string {
    const cleaned = (rawTitle || '知萤笔记')
      .replace(/\.pdf$/i, '')
      .replace(/[\\/:*?"<>|\r\n\u0000-\u001f]+/g, '_')
      .replace(/^[.\s_]+|[.\s_]+$/g, '')
      .slice(0, 72);
    return `${cleaned || '知萤笔记'}.pdf`;
  }

  static async exportPdfToLumiKit(
    context: common.UIAbilityContext,
    note: NoteItem,
    toolId: string = 'pdf-protect'
  ): Promise<string> {
    const allowedTools: string[] = ['pdf-protect', 'pdf-compress', 'pdf-merge', 'pdf-edit', 'pdf-split'];
    const targetTool = allowedTools.includes(toolId) ? toolId : 'pdf-protect';
    const bytes = await LexiExportService.renderPdfBytes(context, note);
    const handoffDir = `${context.filesDir}/ecosystem-handoff`;
    if (!fs.accessSync(handoffDir)) {
      fs.mkdirSync(handoffDir, true);
    }
    const cleanTitle = (note.title || MarkdownEngine.displayTitle(note) || '知萤笔记').trim();
    const pdfName = LexiExportService.sanitizeHandoffPdfName(cleanTitle);
    const pdfPath = `${handoffDir}/${Date.now()}_${pdfName}`;
    const outFile = await fs.open(pdfPath, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      await fs.write(outFile.fd, bytes);
    } finally {
      await fs.close(outFile);
    }
    const pdfUri = fileUri.getUriFromPath(pdfPath);
    let readFlag: number = 1;
    try {
      readFlag = wantConstant.Flags.FLAG_AUTH_READ_URI_PERMISSION;
    } catch (_) {
      readFlag = 1;
    }
    const want: Want = {
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.browsable'],
      uri: `lumikit://tool?id=${encodeURIComponent(targetTool)}&source=lexinote`,
      flags: readFlag,
      parameters: {
        'ability.params.stream': [pdfUri],
        'lumiToolId': targetTool,
        'lumiIncomingFileUris': [pdfUri],
        'lumiSourceApp': 'LexiNote',
        'lumiSourceNoteTitle': cleanTitle.slice(0, 80)
      }
    };
    await context.startAbility(want);
    return pdfPath;
  }
}
