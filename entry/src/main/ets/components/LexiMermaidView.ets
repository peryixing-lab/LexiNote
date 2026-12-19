import { LexiTheme, LexiThemePalette } from '../core/LexiTheme';
import { LexiMermaidSvg } from '../core/LexiMermaidSvg';

/**
 * Native ArkUI Canvas renderer for offline LexiMermaidSvg diagrams.
 *
 * HarmonyOS ArkUI `Image(svg)` uses a lightweight SVG subset that omits `<text>` and `<marker>`
 * arrowheads. Drawing the exact primitives from `LexiMermaidSvg.renderSvg(...)` onto
 * `CanvasRenderingContext2D` renders crisp CJK/Latin labels, directional arrowheads, curves,
 * and properly capped diagram heights across all 5 Mermaid diagram families.
 */
@Component
export struct LexiMermaidView {
  @StorageProp('lexiThemePalette') @Watch('redraw') private palette: LexiThemePalette = LexiTheme.current();
  @StorageProp('lexiColorMode') @Watch('redraw') colorMode: number = -1;
  @Prop @Watch('redraw') code: string = '';
  @State private viewHeight: number = 220;

  private readonly settings: RenderingContextSettings = new RenderingContextSettings(true);
  private readonly ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private canvasWidth: number = 0;
  private canvasHeight: number = 0;
  private canvasReady: boolean = false;

  private isDarkPalette(): boolean {
    const bg = this.palette.background.toLowerCase();
    return bg.startsWith('#1') || bg.startsWith('#0') || bg.startsWith('#2');
  }

  private attr(tag: string, name: string): string {
    const re = new RegExp(`\\b${name}="([^"]*)"`);
    const m = re.exec(tag);
    return m ? m[1] : '';
  }

  private numAttr(tag: string, name: string, fallback: number = 0): number {
    const raw = this.attr(tag, name);
    if (raw.length === 0) {
      return fallback;
    }
    const v = parseFloat(raw);
    return Number.isFinite(v) ? v : fallback;
  }

  private unescapeXml(raw: string): string {
    return raw
      .replace(/&lt;/g, '<')
      .replace(/&gt;/g, '>')
      .replace(/&quot;/g, '"')
      .replace(/&#39;/g, '\'')
      .replace(/&amp;/g, '&');
  }

  private drawRoundRect(x: number, y: number, w: number, h: number, r: number): void {
    const ctx = this.ctx;
    const rad = Math.max(0, Math.min(r, w / 2, h / 2));
    ctx.beginPath();
    ctx.moveTo(x + rad, y);
    ctx.lineTo(x + w - rad, y);
    ctx.quadraticCurveTo(x + w, y, x + w, y + rad);
    ctx.lineTo(x + w, y + h - rad);
    ctx.quadraticCurveTo(x + w, y + h, x + w - rad, y + h);
    ctx.lineTo(x + rad, y + h);
    ctx.quadraticCurveTo(x, y + h, x, y + h - rad);
    ctx.lineTo(x, y + rad);
    ctx.quadraticCurveTo(x, y, x + rad, y);
    ctx.closePath();
  }

  private drawArrowhead(fromX: number, fromY: number, toX: number, toY: number, color: string, scale: number): void {
    const dx = toX - fromX;
    const dy = toY - fromY;
    const len = Math.sqrt(dx * dx + dy * dy);
    if (len < 0.001) {
      return;
    }
    const ux = dx / len;
    const uy = dy / len;
    const headLen = Math.max(6, 9 * scale);
    const halfW = Math.max(3, 4.5 * scale);
    const bx = toX - ux * headLen;
    const by = toY - uy * headLen;
    const px = -uy * halfW;
    const py = ux * halfW;

    const ctx = this.ctx;
    ctx.beginPath();
    ctx.moveTo(toX, toY);
    ctx.lineTo(bx + px, by + py);
    ctx.lineTo(bx - px, by - py);
    ctx.closePath();
    ctx.fillStyle = color;
    ctx.fill();
  }

  private computeTargetHeight(svgW: number, svgH: number, availW: number): number {
    if (svgW <= 0 || svgH <= 0) {
      return 200;
    }
    const w = availW > 40 ? availW : 520;
    const idealScale = Math.min(1.15, w / svgW);
    const natural = Math.round(svgH * idealScale);
    return Math.max(150, Math.min(340, natural));
  }

  redraw(): void {
    const svg = LexiMermaidSvg.renderSvg(this.code, this.isDarkPalette());
    const vbMatch = /viewBox="0 0 ([0-9.]+) ([0-9.]+)"/.exec(svg);
    const svgW = vbMatch ? parseFloat(vbMatch[1]) : 400;
    const svgH = vbMatch ? parseFloat(vbMatch[2]) : 220;

    const desiredH = this.computeTargetHeight(svgW, svgH, this.canvasWidth);
    if (Math.abs(desiredH - this.viewHeight) >= 4) {
      this.viewHeight = desiredH;
    }

    if (!this.canvasReady || this.canvasWidth <= 0 || this.canvasHeight <= 0) {
      return;
    }

    const ctx = this.ctx;
    ctx.clearRect(0, 0, this.canvasWidth, this.canvasHeight);

    const scale = Math.min(this.canvasWidth / Math.max(1, svgW), this.canvasHeight / Math.max(1, svgH));
    const offsetX = (this.canvasWidth - svgW * scale) / 2;
    const offsetY = (this.canvasHeight - svgH * scale) / 2;
    const tx = (x: number): number => offsetX + x * scale;
    const ty = (y: number): number => offsetY + y * scale;

    // Strip <defs>...</defs> so marker internal paths are not drawn directly
    const body = svg.replace(/<defs>[\s\S]*?<\/defs>/g, '');
    const tokenRe = /<(rect|circle|polygon|line|path)\b([^>]*)\/>|<text\b([^>]*)>([\s\S]*?)<\/text>/g;
    let m: RegExpExecArray | null = tokenRe.exec(body);

    while (m !== null) {
      if (m[1]) {
        const tag = m[1];
        const attrs = m[2] || '';
        const fill = this.attr(attrs, 'fill');
        const stroke = this.attr(attrs, 'stroke');
        const strokeWidth = this.numAttr(attrs, 'stroke-width', 1.4) * scale;
        const dashRaw = this.attr(attrs, 'stroke-dasharray');
        const hasArrow = this.attr(attrs, 'marker-end').length > 0;
        const strokeOpacity = this.numAttr(attrs, 'stroke-opacity', 1);

        ctx.save();
        if (dashRaw.length > 0) {
          const parts = dashRaw.split(',').map((s: string): number => Math.max(1, parseFloat(s.trim()) * scale));
          ctx.setLineDash(parts);
        } else {
          ctx.setLineDash([]);
        }
        if (strokeOpacity < 1) {
          ctx.globalAlpha = strokeOpacity;
        }

        if (tag === 'rect') {
          const x = tx(this.numAttr(attrs, 'x', 0));
          const y = ty(this.numAttr(attrs, 'y', 0));
          const w = this.numAttr(attrs, 'width', 0) * scale;
          const h = this.numAttr(attrs, 'height', 0) * scale;
          const rx = this.numAttr(attrs, 'rx', 0) * scale;
          this.drawRoundRect(x, y, w, h, rx);
          if (fill.length > 0 && fill !== 'none') {
            ctx.fillStyle = fill;
            ctx.fill();
          }
          if (stroke.length > 0 && stroke !== 'none') {
            ctx.strokeStyle = stroke;
            ctx.lineWidth = Math.max(1, strokeWidth);
            ctx.stroke();
          }
        } else if (tag === 'circle') {
          const cx = tx(this.numAttr(attrs, 'cx', 0));
          const cy = ty(this.numAttr(attrs, 'cy', 0));
          const r = this.numAttr(attrs, 'r', 12) * scale;
          ctx.beginPath();
          ctx.arc(cx, cy, r, 0, Math.PI * 2);
          if (fill.length > 0 && fill !== 'none') {
            ctx.fillStyle = fill;
            ctx.fill();
          }
          if (stroke.length > 0 && stroke !== 'none') {
            ctx.strokeStyle = stroke;
            ctx.lineWidth = Math.max(1, strokeWidth);
            ctx.stroke();
          }
        } else if (tag === 'polygon') {
          const ptsRaw = this.attr(attrs, 'points').trim();
          const pairs = ptsRaw.split(/\s+/);
          if (pairs.length >= 3) {
            ctx.beginPath();
            for (let i = 0; i < pairs.length; i++) {
              const xy = pairs[i].split(',');
              if (xy.length === 2) {
                const px = tx(parseFloat(xy[0]));
                const py = ty(parseFloat(xy[1]));
                if (i === 0) {
                  ctx.moveTo(px, py);
                } else {
                  ctx.lineTo(px, py);
                }
              }
            }
            ctx.closePath();
            if (fill.length > 0 && fill !== 'none') {
              ctx.fillStyle = fill;
              ctx.fill();
            }
            if (stroke.length > 0 && stroke !== 'none') {
              ctx.strokeStyle = stroke;
              ctx.lineWidth = Math.max(1, strokeWidth);
              ctx.stroke();
            }
          }
        } else if (tag === 'line') {
          const x1 = tx(this.numAttr(attrs, 'x1', 0));
          const y1 = ty(this.numAttr(attrs, 'y1', 0));
          const x2 = tx(this.numAttr(attrs, 'x2', 0));
          const y2 = ty(this.numAttr(attrs, 'y2', 0));
          ctx.beginPath();
          ctx.moveTo(x1, y1);
          ctx.lineTo(x2, y2);
          if (stroke.length > 0 && stroke !== 'none') {
            ctx.strokeStyle = stroke;
            ctx.lineWidth = Math.max(1, strokeWidth);
            ctx.stroke();
          }
          if (hasArrow) {
            ctx.setLineDash([]);
            this.drawArrowhead(x1, y1, x2, y2, stroke || this.palette.brand, scale);
          }
        } else if (tag === 'path') {
          const d = this.attr(attrs, 'd').trim();
          // Cubic Bezier: M x1 y1 C c1x c1y, c2x c2y, x2 y2
          const cubicMatch = /^M\s+([-0-9.]+)\s+([-0-9.]+)\s+C\s+([-0-9.]+)\s+([-0-9.]+),?\s+([-0-9.]+)\s+([-0-9.]+),?\s+([-0-9.]+)\s+([-0-9.]+)/.exec(d);
          // Pie Arc: M cx cy L x1 y1 A r r 0 large 1 x2 y2 Z
          const arcMatch = /^M\s+([-0-9.]+)\s+([-0-9.]+)\s+L\s+([-0-9.]+)\s+([-0-9.]+)\s+A\s+([-0-9.]+)\s+([-0-9.]+)\s+0\s+([01])\s+1\s+([-0-9.]+)\s+([-0-9.]+)\s+Z/.exec(d);
          if (cubicMatch) {
            const x1 = tx(parseFloat(cubicMatch[1]));
            const y1 = ty(parseFloat(cubicMatch[2]));
            const c1x = tx(parseFloat(cubicMatch[3]));
            const c1y = ty(parseFloat(cubicMatch[4]));
            const c2x = tx(parseFloat(cubicMatch[5]));
            const c2y = ty(parseFloat(cubicMatch[6]));
            const x2 = tx(parseFloat(cubicMatch[7]));
            const y2 = ty(parseFloat(cubicMatch[8]));
            ctx.beginPath();
            ctx.moveTo(x1, y1);
            ctx.bezierCurveTo(c1x, c1y, c2x, c2y, x2, y2);
            if (stroke.length > 0 && stroke !== 'none') {
              ctx.strokeStyle = stroke;
              ctx.lineWidth = Math.max(1, strokeWidth);
              ctx.stroke();
            }
            if (hasArrow) {
              ctx.setLineDash([]);
              this.drawArrowhead(c2x, c2y, x2, y2, stroke || this.palette.text_secondary, scale);
            }
          } else if (arcMatch) {
            const cx = tx(parseFloat(arcMatch[1]));
            const cy = ty(parseFloat(arcMatch[2]));
            const x1 = tx(parseFloat(arcMatch[3]));
            const y1 = ty(parseFloat(arcMatch[4]));
            const r = parseFloat(arcMatch[5]) * scale;
            const x2 = tx(parseFloat(arcMatch[8]));
            const y2 = ty(parseFloat(arcMatch[9]));
            const startAng = Math.atan2(y1 - cy, x1 - cx);
            const endAng = Math.atan2(y2 - cy, x2 - cx);
            ctx.beginPath();
            ctx.moveTo(cx, cy);
            ctx.lineTo(x1, y1);
            ctx.arc(cx, cy, r, startAng, endAng, false);
            ctx.closePath();
            if (fill.length > 0 && fill !== 'none') {
              ctx.fillStyle = fill;
              ctx.fill();
            }
            if (stroke.length > 0 && stroke !== 'none') {
              ctx.strokeStyle = stroke;
              ctx.lineWidth = Math.max(1, strokeWidth);
              ctx.stroke();
            }
          }
        }
        ctx.restore();
      } else {
        const attrs = m[3] || '';
        const textContent = this.unescapeXml(m[4] || '');
        if (textContent.length > 0) {
          const x = tx(this.numAttr(attrs, 'x', 0));
          const y = ty(this.numAttr(attrs, 'y', 0));
          const fill = this.attr(attrs, 'fill') || this.palette.text_primary;
          const anchor = this.attr(attrs, 'text-anchor');
          const fontSize = Math.max(10, Math.round(this.numAttr(attrs, 'font-size', 12.5) * scale));
          const weight = this.attr(attrs, 'font-weight');
          ctx.save();
          ctx.fillStyle = fill;
          ctx.font = `${weight === '600' || weight === 'bold' ? 'bold ' : ''}${fontSize}vp sans-serif`;
          ctx.textAlign = anchor === 'middle' ? 'center' : (anchor === 'end' ? 'right' : 'left');
          ctx.fillText(textContent, x, y);
          ctx.restore();
        }
      }
      m = tokenRe.exec(body);
    }
  }

  build() {
    Canvas(this.ctx)
      .width('100%')
      .height(this.viewHeight)
      .borderRadius(8)
      .onReady((): void => {
        this.canvasReady = true;
        this.redraw();
      })
      .onAreaChange((_old: Area, current: Area): void => {
        this.canvasWidth = Number(current.width);
        this.canvasHeight = Number(current.height);
        this.redraw();
      })
      .accessibilityText('Mermaid 离线矢量图表')
  }
}
