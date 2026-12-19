import { util } from '@kit.ArkTS';

class FlowNode {
  id: string = '';
  label: string = '';
  shape: string = 'rect'; // rect | rounded | diamond | circle
  layer: number = 0;
  slot: number = 0;
  x: number = 0;
  y: number = 0;
  w: number = 128;
  h: number = 42;
}

class FlowEdge {
  from: string = '';
  to: string = '';
  label: string = '';
  dashed: boolean = false;
  directed: boolean = true;
}

class SeqMessage {
  from: string = '';
  to: string = '';
  label: string = '';
  dashed: boolean = false;
}

class PieSlice {
  label: string = '';
  value: number = 0;
}

class MindNodeItem {
  depth: number = 0;
  label: string = '';
  parentIdx: number = -1;
  x: number = 0;
  y: number = 0;
}

class MermaidThemeColors {
  bg: string = '#FAF9FC';
  surface: string = '#FFFFFF';
  nodeBorder: string = '#7C65B8';
  nodeFill: string = '#F2EEFB';
  text: string = '#26222E';
  muted: string = '#6E667A';
  edge: string = '#7A6F8C';
  accentPalette: string[] = ['#7C65B8', '#3FA675', '#E88B4D', '#4A90E2', '#D95B82', '#9B7EDE', '#2CA6A4'];
}

/**
 * Zero-dependency offline Mermaid diagram parser & SVG renderer.
 *
 * Supports `flowchart` / `graph` (TD/TB/LR/RL/BT), `sequenceDiagram`, `pie`, `mindmap`,
 * and `stateDiagram` / `stateDiagram-v2`. Used in both preview cards and vector PDF export.
 */
export class LexiMermaidSvg {
  private static readonly base64: util.Base64Helper = new util.Base64Helper();

  static escapeXml(raw: string): string {
    return raw
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  private static theme(dark: boolean): MermaidThemeColors {
    const t = new MermaidThemeColors();
    if (dark) {
      t.bg = '#1E1C26';
      t.surface = '#272432';
      t.nodeBorder = '#A78BFA';
      t.nodeFill = '#302B42';
      t.text = '#F1EEF7';
      t.muted = '#ADA5BC';
      t.edge = '#A89EC0';
    }
    return t;
  }

  private static clipLabel(raw: string, maxLen: number = 22): string {
    const clean = raw.trim().replace(/^["']|["']$/g, '');
    return clean.length > maxLen ? `${clean.slice(0, maxLen - 1)}…` : clean;
  }

  static isMermaidLanguage(lang: string): boolean {
    return lang.trim().toLowerCase() === 'mermaid';
  }

  static renderDataUri(code: string, dark: boolean = false): string {
    const svg = LexiMermaidSvg.renderSvg(code, dark);
    const bytes = new util.TextEncoder().encodeInto(svg);
    return `data:image/svg+xml;base64,${LexiMermaidSvg.base64.encodeToStringSync(bytes)}`;
  }

  static renderSvg(code: string, dark: boolean = false): string {
    const lines = code.replace(/\r\n/g, '\n').split('\n')
      .map((l: string): string => l.trim())
      .filter((l: string): boolean => l.length > 0 && !l.startsWith('%%'));
    const t = LexiMermaidSvg.theme(dark);
    if (lines.length === 0) {
      return LexiMermaidSvg.emptySvg('空 Mermaid 图表', t);
    }
    const header = lines[0];
    const lower = header.toLowerCase();
    if (lower.startsWith('flowchart') || lower.startsWith('graph')) {
      return LexiMermaidSvg.renderFlowchart(lines, t);
    }
    if (lower.startsWith('sequencediagram')) {
      return LexiMermaidSvg.renderSequence(lines.slice(1), t);
    }
    if (lower.startsWith('pie')) {
      return LexiMermaidSvg.renderPie(lines, t);
    }
    if (lower.startsWith('mindmap')) {
      return LexiMermaidSvg.renderMindmap(code, t);
    }
    if (lower.startsWith('statediagram')) {
      return LexiMermaidSvg.renderStateDiagram(lines.slice(1), t);
    }
    return LexiMermaidSvg.renderFlowchart(['flowchart TD'].concat(lines), t);
  }

  private static emptySvg(msg: string, t: MermaidThemeColors): string {
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 80" width="360" height="80"><rect width="360" height="80" rx="10" fill="${t.bg}" stroke="${t.nodeBorder}" stroke-opacity="0.35"/><text x="180" y="45" text-anchor="middle" font-family="sans-serif" font-size="13" fill="${t.muted}">${LexiMermaidSvg.escapeXml(msg)}</text></svg>`;
  }

  private static parseFlowNodeToken(raw: string, map: Map<string, FlowNode>): FlowNode {
    const token = raw.trim();
    let id = token;
    let label = token;
    let shape = 'rect';
    const circleMatch = /^([A-Za-z0-9_.-]+)\(\((.+)\)\)$/.exec(token);
    const diamondMatch = /^([A-Za-z0-9_.-]+)\{(.+)\}$/.exec(token);
    const roundMatch = /^([A-Za-z0-9_.-]+)\((.+)\)$/.exec(token);
    const rectMatch = /^([A-Za-z0-9_.-]+)\[(.+)\]$/.exec(token);
    if (circleMatch) { id = circleMatch[1]; label = circleMatch[2]; shape = 'circle'; }
    else if (diamondMatch) { id = diamondMatch[1]; label = diamondMatch[2]; shape = 'diamond'; }
    else if (roundMatch) { id = roundMatch[1]; label = roundMatch[2]; shape = 'rounded'; }
    else if (rectMatch) { id = rectMatch[1]; label = rectMatch[2]; shape = 'rect'; }
    else { id = token.replace(/[^A-Za-z0-9_\u4e00-\u9fff.-]/g, '') || 'node'; label = id; }

    let existing = map.get(id);
    if (!existing) {
      existing = new FlowNode();
      existing.id = id;
      existing.label = LexiMermaidSvg.clipLabel(label);
      existing.shape = shape;
      map.set(id, existing);
    } else if (label !== id && existing.label === existing.id) {
      existing.label = LexiMermaidSvg.clipLabel(label);
      existing.shape = shape;
    }
    return existing;
  }

  private static renderFlowchart(lines: string[], t: MermaidThemeColors): string {
    const dirMatch = /^(?:flowchart|graph)\s+(TD|TB|LR|RL|BT)/i.exec(lines[0]);
    const dir = dirMatch ? dirMatch[1].toUpperCase() : 'TD';
    const horizontal = dir === 'LR' || dir === 'RL';
    const reversed = dir === 'RL' || dir === 'BT';

    const nodeMap = new Map<string, FlowNode>();
    const edges: FlowEdge[] = [];
    const opRe = /\s*(-->|-\.->|==>|---|--)\s*(?:\|([^|]+)\|\s*)?/g;

    for (let i = 1; i < lines.length; i++) {
      const line = lines[i].replace(/;$/, '').trim();
      if (line.length === 0 || /^(?:subgraph|end|style|classDef|class|click|linkStyle)\b/i.test(line)) { continue; }
      opRe.lastIndex = 0;
      const segs: string[] = [];
      const ops: string[] = [];
      const labels: string[] = [];
      let cursor = 0;
      let m: RegExpExecArray | null = opRe.exec(line);
      while (m !== null) {
        segs.push(line.slice(cursor, m.index).trim());
        ops.push(m[1]);
        labels.push(m[2] ? LexiMermaidSvg.clipLabel(m[2], 18) : '');
        cursor = m.index + m[0].length;
        m = opRe.exec(line);
      }
      if (ops.length > 0) {
        segs.push(line.slice(cursor).trim());
        for (let k = 0; k < ops.length; k++) {
          if (segs[k].length === 0 || segs[k + 1].length === 0) { continue; }
          const fromNode = LexiMermaidSvg.parseFlowNodeToken(segs[k], nodeMap);
          const toNode = LexiMermaidSvg.parseFlowNodeToken(segs[k + 1], nodeMap);
          const edge = new FlowEdge();
          edge.from = fromNode.id;
          edge.to = toNode.id;
          edge.label = labels[k];
          edge.dashed = ops[k].includes('.');
          edge.directed = ops[k].includes('>');
          edges.push(edge);
        }
      } else if (/^[A-Za-z0-9_.-]+[\[\(\{]/.test(line)) {
        LexiMermaidSvg.parseFlowNodeToken(line, nodeMap);
      }
    }

    const nodes = Array.from(nodeMap.values());
    if (nodes.length === 0) { return LexiMermaidSvg.emptySvg('未能解析流程图节点', t); }

    // Assign topological layers via BFS relaxation (bounded for cycles).
    const layerById = new Map<string, number>();
    for (let i = 0; i < nodes.length; i++) { layerById.set(nodes[i].id, 0); }
    for (let pass = 0; pass < Math.min(nodes.length, 16); pass++) {
      let changed = false;
      for (let e = 0; e < edges.length; e++) {
        const fl = layerById.get(edges[e].from) ?? 0;
        const tl = layerById.get(edges[e].to) ?? 0;
        if (tl <= fl && edges[e].from !== edges[e].to) {
          layerById.set(edges[e].to, fl + 1);
          changed = true;
        }
      }
      if (!changed) { break; }
    }
    let maxLayer = 0;
    const buckets = new Map<number, FlowNode[]>();
    for (let i = 0; i < nodes.length; i++) {
      const l = layerById.get(nodes[i].id) ?? 0;
      nodes[i].layer = l;
      if (l > maxLayer) { maxLayer = l; }
      let arr = buckets.get(l);
      if (!arr) { arr = []; buckets.set(l, arr); }
      arr.push(nodes[i]);
    }

    const padX = 36;
    const padY = 32;
    const gapPrimary = horizontal ? 185 : 92;
    const gapCross = horizontal ? 82 : 164;
    let maxCrossCount = 1;
    buckets.forEach((arr: FlowNode[]): void => {
      if (arr.length > maxCrossCount) { maxCrossCount = arr.length; }
    });

    const width = horizontal
      ? Math.max(360, padX * 2 + (maxLayer + 1) * gapPrimary)
      : Math.max(360, padX * 2 + maxCrossCount * gapCross);
    const height = horizontal
      ? Math.max(180, padY * 2 + maxCrossCount * gapCross)
      : Math.max(180, padY * 2 + (maxLayer + 1) * gapPrimary);

    buckets.forEach((arr: FlowNode[], layer: number): void => {
      const effectiveLayer = reversed ? (maxLayer - layer) : layer;
      for (let idx = 0; idx < arr.length; idx++) {
        const node = arr[idx];
        node.slot = idx;
        node.w = Math.max(106, Math.min(168, node.label.length * 10 + 34));
        node.h = node.shape === 'diamond' ? 54 : 42;
        if (horizontal) {
          node.x = padX + effectiveLayer * gapPrimary + 78;
          const totalSpan = arr.length * gapCross;
          const startY = (height - totalSpan) / 2 + gapCross / 2;
          node.y = startY + idx * gapCross;
        } else {
          const totalSpan = arr.length * gapCross;
          const startX = (width - totalSpan) / 2 + gapCross / 2;
          node.x = startX + idx * gapCross;
          node.y = padY + effectiveLayer * gapPrimary + 26;
        }
      }
    });

    const out: string[] = [];
    out.push(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${width} ${height}" width="${width}" height="${height}">`);
    out.push(`<defs><marker id="lx-arr" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M 0 1 L 10 5 L 0 9 z" fill="${t.edge}"/></marker></defs>`);
    out.push(`<rect width="${width}" height="${height}" rx="12" fill="${t.bg}"/>`);

    for (let e = 0; e < edges.length; e++) {
      const edge = edges[e];
      const a = nodeMap.get(edge.from);
      const b = nodeMap.get(edge.to);
      if (!a || !b) { continue; }
      const x1 = horizontal ? (a.x < b.x ? a.x + a.w / 2 : a.x - a.w / 2) : a.x;
      const y1 = horizontal ? a.y : (a.y < b.y ? a.y + a.h / 2 : a.y - a.h / 2);
      const x2 = horizontal ? (a.x < b.x ? b.x - b.w / 2 - 4 : b.x + b.w / 2 + 4) : b.x;
      const y2 = horizontal ? b.y : (a.y < b.y ? b.y - b.h / 2 - 4 : b.y + b.h / 2 + 4);
      const mx = (x1 + x2) / 2;
      const my = (y1 + y2) / 2;
      const dash = edge.dashed ? ' stroke-dasharray="5,4"' : '';
      const marker = edge.directed ? ' marker-end="url(#lx-arr)"' : '';
      const d = horizontal
        ? `M ${x1} ${y1} C ${mx} ${y1}, ${mx} ${y2}, ${x2} ${y2}`
        : `M ${x1} ${y1} C ${x1} ${my}, ${x2} ${my}, ${x2} ${y2}`;
      out.push(`<path d="${d}" fill="none" stroke="${t.edge}" stroke-width="1.6"${dash}${marker}/>`);
      if (edge.label.length > 0) {
        out.push(`<rect x="${mx - edge.label.length * 4.5 - 6}" y="${my - 10}" width="${edge.label.length * 9 + 12}" height="18" rx="4" fill="${t.surface}"/>`);
        out.push(`<text x="${mx}" y="${my + 3}" text-anchor="middle" font-family="sans-serif" font-size="11" fill="${t.muted}">${LexiMermaidSvg.escapeXml(edge.label)}</text>`);
      }
    }

    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      if (n.shape === 'diamond') {
        const hw = n.w / 2 + 6;
        const hh = n.h / 2;
        out.push(`<polygon points="${n.x},${n.y - hh} ${n.x + hw},${n.y} ${n.x},${n.y + hh} ${n.x - hw},${n.y}" fill="${t.nodeFill}" stroke="${t.nodeBorder}" stroke-width="1.6"/>`);
      } else if (n.shape === 'circle') {
        const r = Math.max(24, Math.min(36, n.w / 3));
        out.push(`<circle cx="${n.x}" cy="${n.y}" r="${r}" fill="${t.nodeFill}" stroke="${t.nodeBorder}" stroke-width="1.6"/>`);
      } else {
        const rx = n.shape === 'rounded' ? 18 : 8;
        out.push(`<rect x="${n.x - n.w / 2}" y="${n.y - n.h / 2}" width="${n.w}" height="${n.h}" rx="${rx}" fill="${t.nodeFill}" stroke="${t.nodeBorder}" stroke-width="1.6"/>`);
      }
      out.push(`<text x="${n.x}" y="${n.y + 4.5}" text-anchor="middle" font-family="sans-serif" font-size="12.5" font-weight="500" fill="${t.text}">${LexiMermaidSvg.escapeXml(n.label)}</text>`);
    }

    out.push('</svg>');
    return out.join('');
  }

  private static renderSequence(lines: string[], t: MermaidThemeColors): string {
    const actors: string[] = [];
    const actorSet = new Set<string>();
    const messages: SeqMessage[] = [];
    const addActor = (name: string): void => {
      const clean = name.trim();
      if (clean.length > 0 && !actorSet.has(clean)) {
        actorSet.add(clean);
        actors.push(clean);
      }
    };
    const msgRe = /^([^->:]+?)\s*(-->>|->>|-->|->)\s*([^:]+?)\s*:\s*(.*)$/;
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      const pMatch = /^(?:participant|actor)\s+([^\s]+)(?:\s+as\s+(.+))?$/i.exec(line);
      if (pMatch) { addActor(pMatch[1]); continue; }
      const m = msgRe.exec(line);
      if (m) {
        addActor(m[1]);
        addActor(m[3]);
        const msg = new SeqMessage();
        msg.from = m[1].trim();
        msg.to = m[3].trim();
        msg.label = LexiMermaidSvg.clipLabel(m[4], 30);
        msg.dashed = m[2].startsWith('--');
        messages.push(msg);
      }
    }
    if (actors.length === 0) { return LexiMermaidSvg.emptySvg('未能解析时序图参与者', t); }
    const colGap = 156;
    const width = Math.max(360, actors.length * colGap + 40);
    const height = Math.max(160, 96 + messages.length * 46);
    const xOf = (name: string): number => 20 + colGap / 2 + actors.indexOf(name) * colGap;

    const out: string[] = [];
    out.push(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${width} ${height}" width="${width}" height="${height}">`);
    out.push(`<defs><marker id="lx-seq" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse"><path d="M 0 1 L 10 5 L 0 9 z" fill="${t.nodeBorder}"/></marker></defs>`);
    out.push(`<rect width="${width}" height="${height}" rx="12" fill="${t.bg}"/>`);

    for (let i = 0; i < actors.length; i++) {
      const cx = xOf(actors[i]);
      out.push(`<line x1="${cx}" y1="54" x2="${cx}" y2="${height - 20}" stroke="${t.edge}" stroke-dasharray="4,4" stroke-opacity="0.5"/>`);
      out.push(`<rect x="${cx - 54}" y="18" width="108" height="34" rx="8" fill="${t.nodeFill}" stroke="${t.nodeBorder}" stroke-width="1.5"/>`);
      out.push(`<text x="${cx}" y="39" text-anchor="middle" font-family="sans-serif" font-size="12.5" font-weight="600" fill="${t.text}">${LexiMermaidSvg.escapeXml(LexiMermaidSvg.clipLabel(actors[i], 14))}</text>`);
    }

    for (let i = 0; i < messages.length; i++) {
      const m = messages[i];
      const y = 84 + i * 44;
      const x1 = xOf(m.from);
      const x2 = xOf(m.to);
      const dash = m.dashed ? ' stroke-dasharray="5,4"' : '';
      out.push(`<line x1="${x1}" y1="${y}" x2="${x2}" y2="${y}" stroke="${t.nodeBorder}" stroke-width="1.6"${dash} marker-end="url(#lx-seq)"/>`);
      out.push(`<text x="${(x1 + x2) / 2}" y="${y - 7}" text-anchor="middle" font-family="sans-serif" font-size="11.5" fill="${t.text}">${LexiMermaidSvg.escapeXml(m.label)}</text>`);
    }

    out.push('</svg>');
    return out.join('');
  }

  private static renderPie(lines: string[], t: MermaidThemeColors): string {
    let title = '';
    const slices: PieSlice[] = [];
    const titleMatch = /^pie\s+(?:showData\s+)?title\s+(.+)$/i.exec(lines[0]);
    if (titleMatch) { title = titleMatch[1].trim(); }
    for (let i = 1; i < lines.length; i++) {
      const tm = /^title\s+(.+)$/i.exec(lines[i]);
      if (tm) { title = tm[1].trim(); continue; }
      const sm = /^"([^"]+)"\s*:\s*([0-9]+(?:\.[0-9]+)?)$/.exec(lines[i]);
      if (sm) {
        const s = new PieSlice();
        s.label = LexiMermaidSvg.clipLabel(sm[1], 18);
        s.value = parseFloat(sm[2]);
        if (s.value > 0) { slices.push(s); }
      }
    }
    if (slices.length === 0) { return LexiMermaidSvg.emptySvg('未能解析饼图数据', t); }
    let total = 0;
    for (let i = 0; i < slices.length; i++) { total += slices[i].value; }

    const width = 440;
    const height = Math.max(210, 60 + slices.length * 26);
    const cx = 115;
    const cy = height / 2 + (title.length > 0 ? 10 : 0);
    const r = 74;

    const out: string[] = [];
    out.push(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${width} ${height}" width="${width}" height="${height}">`);
    out.push(`<rect width="${width}" height="${height}" rx="12" fill="${t.bg}"/>`);
    if (title.length > 0) {
      out.push(`<text x="${width / 2}" y="26" text-anchor="middle" font-family="sans-serif" font-size="14" font-weight="600" fill="${t.text}">${LexiMermaidSvg.escapeXml(title)}</text>`);
    }

    let angle = -Math.PI / 2;
    for (let i = 0; i < slices.length; i++) {
      const s = slices[i];
      const frac = s.value / total;
      const sweep = frac * Math.PI * 2;
      const color = t.accentPalette[i % t.accentPalette.length];
      if (slices.length === 1) {
        out.push(`<circle cx="${cx}" cy="${cy}" r="${r}" fill="${color}"/>`);
      } else {
        const x1 = cx + r * Math.cos(angle);
        const y1 = cy + r * Math.sin(angle);
        const x2 = cx + r * Math.cos(angle + sweep);
        const y2 = cy + r * Math.sin(angle + sweep);
        const large = sweep > Math.PI ? 1 : 0;
        out.push(`<path d="M ${cx} ${cy} L ${x1.toFixed(1)} ${y1.toFixed(1)} A ${r} ${r} 0 ${large} 1 ${x2.toFixed(1)} ${y2.toFixed(1)} Z" fill="${color}" stroke="${t.bg}" stroke-width="1.5"/>`);
      }
      angle += sweep;
      const ly = 54 + i * 24;
      const pct = Math.round(frac * 100);
      out.push(`<rect x="224" y="${ly - 10}" width="12" height="12" rx="3" fill="${color}"/>`);
      out.push(`<text x="242" y="${ly}" font-family="sans-serif" font-size="12" fill="${t.text}">${LexiMermaidSvg.escapeXml(s.label)} (${pct}%)</text>`);
    }
    out.push('</svg>');
    return out.join('');
  }

  private static renderMindmap(rawCode: string, t: MermaidThemeColors): string {
    const rawLines = rawCode.replace(/\r\n/g, '\n').split('\n');
    const items: MindNodeItem[] = [];
    const stack: number[] = [];
    for (let i = 1; i < rawLines.length; i++) {
      const line = rawLines[i];
      const trimmed = line.trim();
      if (trimmed.length === 0 || trimmed.startsWith('%%')) { continue; }
      const indent = line.length - line.trimStart().length;
      const depth = Math.floor(indent / 2);
      const label = LexiMermaidSvg.clipLabel(trimmed.replace(/^(?:root)?\(\(|\)\)$|^[\[\(]+|[\]\)]+$/g, ''), 20);
      const item = new MindNodeItem();
      item.depth = depth;
      item.label = label;
      while (stack.length > 0 && items[stack[stack.length - 1]].depth >= depth) {
        stack.pop();
      }
      item.parentIdx = stack.length > 0 ? stack[stack.length - 1] : -1;
      const idx = items.length;
      items.push(item);
      stack.push(idx);
    }
    if (items.length === 0) { return LexiMermaidSvg.emptySvg('未能解析思维导图节点', t); }
    let maxDepth = 0;
    for (let i = 0; i < items.length; i++) {
      if (items[i].depth > maxDepth) { maxDepth = items[i].depth; }
      items[i].x = 40 + items[i].depth * 145;
      items[i].y = 38 + i * 44;
    }
    const width = Math.max(380, 180 + maxDepth * 145);
    const height = Math.max(140, 48 + items.length * 44);
    const out: string[] = [];
    out.push(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${width} ${height}" width="${width}" height="${height}">`);
    out.push(`<rect width="${width}" height="${height}" rx="12" fill="${t.bg}"/>`);
    for (let i = 0; i < items.length; i++) {
      const it = items[i];
      if (it.parentIdx >= 0) {
        const p = items[it.parentIdx];
        const mx = (p.x + 100 + it.x) / 2;
        out.push(`<path d="M ${p.x + 96} ${p.y} C ${mx} ${p.y}, ${mx} ${it.y}, ${it.x} ${it.y}" fill="none" stroke="${t.edge}" stroke-width="1.5"/>`);
      }
    }
    for (let i = 0; i < items.length; i++) {
      const it = items[i];
      const color = t.accentPalette[it.depth % t.accentPalette.length];
      out.push(`<rect x="${it.x}" y="${it.y - 16}" width="118" height="32" rx="16" fill="${t.nodeFill}" stroke="${color}" stroke-width="1.6"/>`);
      out.push(`<text x="${it.x + 59}" y="${it.y + 4}" text-anchor="middle" font-family="sans-serif" font-size="12" fill="${t.text}">${LexiMermaidSvg.escapeXml(it.label)}</text>`);
    }
    out.push('</svg>');
    return out.join('');
  }

  private static renderStateDiagram(lines: string[], t: MermaidThemeColors): string {
    const converted: string[] = ['flowchart LR'];
    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      const m = /^(\[\*\]|[A-Za-z0-9_.-]+)\s*-->\s*(\[\*\]|[A-Za-z0-9_.-]+)(?:\s*:\s*(.+))?$/.exec(line);
      if (m) {
        const from = m[1] === '[*]' ? 'Start((开始))' : `${m[1]}(${m[1]})`;
        const to = m[2] === '[*]' ? 'End((结束))' : `${m[2]}(${m[2]})`;
        const lbl = m[3] ? `|${m[3].trim()}|` : '';
        converted.push(`${from} --> ${lbl} ${to}`);
      }
    }
    return LexiMermaidSvg.renderFlowchart(converted, t);
  }
}
