import { CanvasBoard, CanvasCard, CanvasEdge, GraphEdge, GraphNode, MindMapDoc, MindMapNode } from './LexiModels';
import { LexiMermaidSvg } from './LexiMermaidSvg';

class MindMapPos {
  node: MindMapNode = new MindMapNode();
  depth: number = 0;
  x: number = 0;
  y: number = 0;
  w: number = 136;
  h: number = 38;
}

/**
 * Dual-platform visual interoperability & vector export engine (M3).
 *
 * - Obsidian JSON Canvas Spec 1.0 (`.canvas`) import/export for `CanvasBoard`
 * - Offline standalone vector SVG export for `CanvasBoard`, `MindMapDoc`, and Knowledge Graph
 * - Markdown outline export for `MindMapDoc`
 */
export class LexiVisualExport {
  private static colorHex(tag: string): string {
    if (tag === 'rose' || tag === '1') { return '#D95B82'; }
    if (tag === 'amber' || tag === '2' || tag === '3') { return '#E88B4D'; }
    if (tag === 'teal' || tag === '4') { return '#2CA6A4'; }
    if (tag === 'indigo' || tag === '5') { return '#4A90E2'; }
    return '#7C65B8';
  }

  private static toJsonCanvasColor(tag: string): string {
    if (tag === 'rose') { return '1'; }
    if (tag === 'amber') { return '2'; }
    if (tag === 'teal') { return '4'; }
    if (tag === 'indigo') { return '5'; }
    return '6';
  }

  private static fromJsonCanvasColor(raw: string): string {
    const clean = raw.trim().toLowerCase();
    if (clean === '1' || clean === 'red' || clean === 'rose') { return 'rose'; }
    if (clean === '2' || clean === '3' || clean === 'orange' || clean === 'yellow' || clean === 'amber') { return 'amber'; }
    if (clean === '4' || clean === 'green' || clean === 'teal') { return 'teal'; }
    if (clean === '5' || clean === 'cyan' || clean === 'blue' || clean === 'indigo') { return 'indigo'; }
    return 'purple';
  }

  /** Serializes a LexiNote CanvasBoard into standard JSON Canvas Spec 1.0 (`.canvas`). */
  static exportCanvasToJsonCanvas(board: CanvasBoard): string {
    const nodes: Record<string, Object>[] = [];
    for (let i = 0; i < board.cards.length; i++) {
      const card = board.cards[i];
      const titleLine = card.title.trim().length > 0 ? `# ${card.title.trim()}` : '';
      const body = card.content.trim();
      const text = titleLine.length > 0 && body.length > 0
        ? `${titleLine}\n\n${body}`
        : (titleLine.length > 0 ? titleLine : body);
      const nodeObj: Record<string, Object> = {
        'id': card.id || `card-${i + 1}`,
        'type': 'text',
        'x': Math.round(card.x),
        'y': Math.round(card.y),
        'width': 240,
        'height': 132,
        'color': LexiVisualExport.toJsonCanvasColor(card.colorTag),
        'text': text
      };
      if (card.noteRefTitle.trim().length > 0) {
        nodeObj['lexiNoteRefTitle'] = card.noteRefTitle.trim();
      }
      if (card.noteRefId.trim().length > 0) {
        nodeObj['lexiNoteRefId'] = card.noteRefId.trim();
      }
      nodes.push(nodeObj);
    }

    const edges: Record<string, Object>[] = [];
    for (let i = 0; i < board.edges.length; i++) {
      const e = board.edges[i];
      const edgeObj: Record<string, Object> = {
        'id': e.id || `edge-${i + 1}`,
        'fromNode': e.fromId,
        'toNode': e.toId
      };
      if (e.label.trim().length > 0) {
        edgeObj['label'] = e.label.trim();
      }
      edges.push(edgeObj);
    }

    const doc: Record<string, Object> = {
      'nodes': nodes,
      'edges': edges
    };
    return JSON.stringify(doc, null, 2);
  }

  /** Imports a standard Obsidian `.canvas` (JSON Canvas 1.0) document into a LexiNote CanvasBoard. */
  static importCanvasFromJsonCanvas(rawJson: string, vaultId: string, title: string = '导入白板'): CanvasBoard {
    const parsed = JSON.parse(rawJson) as Record<string, Object>;
    const board = new CanvasBoard();
    board.id = `canvas-${Date.now()}`;
    board.vaultId = vaultId;
    board.title = title.trim().length > 0 ? title.trim() : '导入白板';
    board.createdAt = Date.now();
    board.updatedAt = board.createdAt;

    const rawNodes = Array.isArray(parsed['nodes']) ? (parsed['nodes'] as Record<string, Object>[]) : [];
    const seenCardIds = new Set<string>();
    for (let i = 0; i < rawNodes.length; i++) {
      const item = rawNodes[i];
      if (!item || typeof item !== 'object') { continue; }
      const card = new CanvasCard();
      card.id = typeof item['id'] === 'string' && (item['id'] as string).trim().length > 0
        ? (item['id'] as string).trim()
        : `card-${i + 1}`;
      seenCardIds.add(card.id);
      card.x = typeof item['x'] === 'number' && Number.isFinite(item['x'] as number) ? (item['x'] as number) : (80 + (i % 4) * 260);
      card.y = typeof item['y'] === 'number' && Number.isFinite(item['y'] as number) ? (item['y'] as number) : (80 + Math.floor(i / 4) * 160);
      card.colorTag = typeof item['color'] === 'string'
        ? LexiVisualExport.fromJsonCanvasColor(item['color'] as string)
        : 'purple';

      const nodeType = typeof item['type'] === 'string' ? (item['type'] as string).toLowerCase() : 'text';
      if (nodeType === 'file') {
        const filePath = typeof item['file'] === 'string' ? (item['file'] as string).trim() : '';
        const baseName = filePath.split('/').pop()?.replace(/\.md$/i, '') || '引用笔记';
        card.title = baseName;
        card.content = filePath.length > 0 ? `[[${baseName}]]` : '';
        card.noteRefTitle = baseName;
      } else if (nodeType === 'link') {
        const url = typeof item['url'] === 'string' ? (item['url'] as string).trim() : '';
        card.title = '外部链接';
        card.content = url;
      } else if (nodeType === 'group') {
        card.title = typeof item['label'] === 'string' ? (item['label'] as string).trim() : '分组';
        card.content = '';
      } else {
        const rawText = typeof item['text'] === 'string' ? (item['text'] as string).replace(/\r\n/g, '\n') : '';
        const lines = rawText.split('\n');
        const first = lines[0]?.trim() || '';
        if (first.startsWith('#')) {
          card.title = first.replace(/^#+\s*/, '').trim() || `卡片 ${i + 1}`;
          card.content = lines.slice(1).join('\n').trim();
        } else {
          card.title = first.slice(0, 32) || `卡片 ${i + 1}`;
          card.content = rawText.trim();
        }
      }
      if (typeof item['lexiNoteRefTitle'] === 'string') { card.noteRefTitle = item['lexiNoteRefTitle'] as string; }
      if (typeof item['lexiNoteRefId'] === 'string') { card.noteRefId = item['lexiNoteRefId'] as string; }
      board.cards.push(card);
    }

    const rawEdges = Array.isArray(parsed['edges']) ? (parsed['edges'] as Record<string, Object>[]) : [];
    for (let i = 0; i < rawEdges.length; i++) {
      const item = rawEdges[i];
      if (!item || typeof item !== 'object') { continue; }
      const fromId = typeof item['fromNode'] === 'string' ? (item['fromNode'] as string).trim() : '';
      const toId = typeof item['toNode'] === 'string' ? (item['toNode'] as string).trim() : '';
      if (fromId.length === 0 || toId.length === 0 || !seenCardIds.has(fromId) || !seenCardIds.has(toId)) {
        continue;
      }
      const edge = new CanvasEdge();
      edge.id = typeof item['id'] === 'string' && (item['id'] as string).trim().length > 0
        ? (item['id'] as string).trim()
        : `edge-${i + 1}`;
      edge.fromId = fromId;
      edge.toId = toId;
      edge.label = typeof item['label'] === 'string' ? (item['label'] as string).trim() : '';
      board.edges.push(edge);
    }
    return board;
  }

  /** Renders a CanvasBoard to standalone offline vector SVG. */
  static exportCanvasToSvg(board: CanvasBoard, dark: boolean = false): string {
    const bg = dark ? '#1C1A24' : '#FAF9FC';
    const cardBg = dark ? '#272433' : '#FFFFFF';
    const textCol = dark ? '#F2EFF8' : '#26222E';
    const muted = dark ? '#ACA5BA' : '#6E667A';
    const cardW = 224;
    const cardH = 114;

    if (board.cards.length === 0) {
      return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 120" width="400" height="120"><rect width="400" height="120" rx="12" fill="${bg}"/><text x="200" y="64" text-anchor="middle" font-family="sans-serif" font-size="14" fill="${muted}">${LexiMermaidSvg.escapeXml(board.title || '空白板')}</text></svg>`;
    }

    let minX = board.cards[0].x;
    let minY = board.cards[0].y;
    let maxX = board.cards[0].x + cardW;
    let maxY = board.cards[0].y + cardH;
    const byId = new Map<string, CanvasCard>();
    for (let i = 0; i < board.cards.length; i++) {
      const c = board.cards[i];
      byId.set(c.id, c);
      if (c.x < minX) { minX = c.x; }
      if (c.y < minY) { minY = c.y; }
      if (c.x + cardW > maxX) { maxX = c.x + cardW; }
      if (c.y + cardH > maxY) { maxY = c.y + cardH; }
    }
    const pad = 44;
    const ox = pad - minX;
    const oy = pad - minY;
    const width = Math.max(420, Math.round(maxX - minX + pad * 2));
    const height = Math.max(240, Math.round(maxY - minY + pad * 2));

    const out: string[] = [];
    out.push(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${width} ${height}" width="${width}" height="${height}">`);
    out.push(`<rect width="${width}" height="${height}" rx="14" fill="${bg}"/>`);

    for (let i = 0; i < board.edges.length; i++) {
      const e = board.edges[i];
      const a = byId.get(e.fromId);
      const b = byId.get(e.toId);
      if (!a || !b) { continue; }
      const x1 = a.x + ox + cardW / 2;
      const y1 = a.y + oy + cardH / 2;
      const x2 = b.x + ox + cardW / 2;
      const y2 = b.y + oy + cardH / 2;
      const my = (y1 + y2) / 2;
      out.push(`<path d="M ${x1} ${y1} C ${x1} ${my}, ${x2} ${my}, ${x2} ${y2}" fill="none" stroke="#8C7EAB" stroke-width="1.8" stroke-dasharray="5,4"/>`);
      if (e.label.trim().length > 0) {
        out.push(`<text x="${(x1 + x2) / 2}" y="${my - 4}" text-anchor="middle" font-family="sans-serif" font-size="11" fill="${muted}">${LexiMermaidSvg.escapeXml(e.label)}</text>`);
      }
    }

    for (let i = 0; i < board.cards.length; i++) {
      const c = board.cards[i];
      const x = c.x + ox;
      const y = c.y + oy;
      const accent = LexiVisualExport.colorHex(c.colorTag);
      const title = c.title.length > 22 ? `${c.title.slice(0, 21)}…` : (c.title || '无标题卡片');
      const snippet = c.content.replace(/\s+/g, ' ').trim();
      const body = snippet.length > 36 ? `${snippet.slice(0, 35)}…` : snippet;
      out.push(`<rect x="${x}" y="${y}" width="${cardW}" height="${cardH}" rx="12" fill="${cardBg}" stroke="${accent}" stroke-width="1.6"/>`);
      out.push(`<rect x="${x}" y="${y}" width="${cardW}" height="6" rx="3" fill="${accent}"/>`);
      out.push(`<text x="${x + 14}" y="${y + 34}" font-family="sans-serif" font-size="13.5" font-weight="600" fill="${textCol}">${LexiMermaidSvg.escapeXml(title)}</text>`);
      if (body.length > 0) {
        out.push(`<text x="${x + 14}" y="${y + 58}" font-family="sans-serif" font-size="11.5" fill="${muted}">${LexiMermaidSvg.escapeXml(body)}</text>`);
      }
    }

    out.push('</svg>');
    return out.join('');
  }

  /** Renders a MindMapDoc to standalone offline vector SVG. */
  static exportMindMapToSvg(doc: MindMapDoc, dark: boolean = false): string {
    const bg = dark ? '#1C1A24' : '#FAF9FC';
    const fill = dark ? '#2D2840' : '#F2EEFB';
    const textCol = dark ? '#F2EFF8' : '#26222E';
    const edgeCol = dark ? '#A499BE' : '#8C7EAB';

    const nodes = doc.nodes;
    if (nodes.length === 0) {
      return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 100" width="360" height="100"><rect width="360" height="100" rx="12" fill="${bg}"/><text x="180" y="54" text-anchor="middle" font-family="sans-serif" font-size="14" fill="${textCol}">${LexiMermaidSvg.escapeXml(doc.title || '空思维导图')}</text></svg>`;
    }

    const root = nodes.find((n: MindMapNode): boolean => n.id === doc.rootNodeId) || nodes[0];
    const childrenOf = (pid: string): MindMapNode[] =>
      nodes.filter((n: MindMapNode): boolean => n.parentId === pid)
        .sort((a: MindMapNode, b: MindMapNode): number => a.order - b.order);

    const placed: MindMapPos[] = [];
    const posById = new Map<string, MindMapPos>();
    const visited = new Set<string>();
    let rowCursor = 0;

    const layoutSubtree = (node: MindMapNode, depth: number): number => {
      if (visited.has(node.id)) { return rowCursor; }
      visited.add(node.id);
      const kids = childrenOf(node.id);
      let yCenter = 0;
      if (kids.length === 0) {
        yCenter = 48 + rowCursor * 56;
        rowCursor += 1;
      } else {
        const ys: number[] = [];
        for (let i = 0; i < kids.length; i++) {
          ys.push(layoutSubtree(kids[i], depth + 1));
        }
        yCenter = (ys[0] + ys[ys.length - 1]) / 2;
      }
      const p = new MindMapPos();
      p.node = node;
      p.depth = depth;
      p.w = Math.max(112, Math.min(184, node.text.length * 10 + 34));
      p.h = depth === 0 ? 44 : 36;
      p.x = 40 + depth * 210;
      p.y = yCenter;
      placed.push(p);
      posById.set(node.id, p);
      return yCenter;
    };

    layoutSubtree(root, 0);
    let maxX = 400;
    let maxY = 180;
    for (let i = 0; i < placed.length; i++) {
      if (placed[i].x + placed[i].w + 40 > maxX) { maxX = placed[i].x + placed[i].w + 40; }
      if (placed[i].y + placed[i].h + 40 > maxY) { maxY = placed[i].y + placed[i].h + 40; }
    }

    const out: string[] = [];
    out.push(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${Math.round(maxX)} ${Math.round(maxY)}" width="${Math.round(maxX)}" height="${Math.round(maxY)}">`);
    out.push(`<rect width="${Math.round(maxX)}" height="${Math.round(maxY)}" rx="14" fill="${bg}"/>`);

    for (let i = 0; i < placed.length; i++) {
      const p = placed[i];
      if (p.node.parentId.length > 0) {
        const parent = posById.get(p.node.parentId);
        if (parent) {
          const x1 = parent.x + parent.w;
          const y1 = parent.y;
          const x2 = p.x;
          const y2 = p.y;
          const mx = (x1 + x2) / 2;
          out.push(`<path d="M ${x1} ${y1} C ${mx} ${y1}, ${mx} ${y2}, ${x2} ${y2}" fill="none" stroke="${edgeCol}" stroke-width="1.6"/>`);
        }
      }
    }

    for (let i = 0; i < placed.length; i++) {
      const p = placed[i];
      const accent = LexiVisualExport.colorHex(p.node.colorTag);
      const label = p.node.text.length > 20 ? `${p.node.text.slice(0, 19)}…` : p.node.text;
      const rx = p.depth === 0 ? 12 : 16;
      const boxFill = p.depth === 0 ? accent : fill;
      const boxText = p.depth === 0 ? '#FFFFFF' : textCol;
      out.push(`<rect x="${p.x}" y="${p.y - p.h / 2}" width="${p.w}" height="${p.h}" rx="${rx}" fill="${boxFill}" stroke="${accent}" stroke-width="1.6"/>`);
      out.push(`<text x="${p.x + p.w / 2}" y="${p.y + 4.5}" text-anchor="middle" font-family="sans-serif" font-size="${p.depth === 0 ? 13.5 : 12}" font-weight="${p.depth === 0 ? 600 : 500}" fill="${boxText}">${LexiMermaidSvg.escapeXml(label)}</text>`);
    }

    out.push('</svg>');
    return out.join('');
  }

  /** Serializes a MindMapDoc into a clean Markdown heading + nested list outline. */
  static exportMindMapToMarkdown(doc: MindMapDoc): string {
    if (doc.nodes.length === 0) { return `# ${doc.title || '思维导图'}\n`; }
    const root = doc.nodes.find((n: MindMapNode): boolean => n.id === doc.rootNodeId) || doc.nodes[0];
    const lines: string[] = [];
    const visited = new Set<string>();
    const walk = (node: MindMapNode, depth: number): void => {
      if (visited.has(node.id)) { return; }
      visited.add(node.id);
      if (depth === 0) {
        lines.push(`# ${node.text}`);
      } else if (depth === 1) {
        lines.push(`\n## ${node.text}`);
      } else {
        const indent = '  '.repeat(Math.max(0, depth - 2));
        lines.push(`${indent}- ${node.text}`);
      }
      if (node.note.trim().length > 0) {
        const indent = depth <= 1 ? '' : '  '.repeat(Math.max(0, depth - 1));
        lines.push(`${indent}> ${node.note.trim()}`);
      }
      const kids = doc.nodes
        .filter((n: MindMapNode): boolean => n.parentId === node.id)
        .sort((a: MindMapNode, b: MindMapNode): number => a.order - b.order);
      for (let i = 0; i < kids.length; i++) {
        walk(kids[i], depth + 1);
      }
    };
    walk(root, 0);
    return lines.join('\n') + '\n';
  }

  /** Renders a normalized (0..1) Knowledge Graph to standalone vector SVG. */
  static exportGraphToSvg(nodes: GraphNode[], edges: GraphEdge[], dark: boolean = false): string {
    const bg = dark ? '#1C1A24' : '#FAF9FC';
    const textCol = dark ? '#F2EFF8' : '#26222E';
    const edgeCol = dark ? '#807696' : '#B4ABC6';
    const width = 920;
    const height = 560;
    const pad = 54;
    const byId = new Map<string, GraphNode>();
    for (let i = 0; i < nodes.length; i++) { byId.set(nodes[i].id, nodes[i]); }
    const px = (n: GraphNode): number => pad + n.x * (width - pad * 2);
    const py = (n: GraphNode): number => pad + n.y * (height - pad * 2);

    const out: string[] = [];
    out.push(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${width} ${height}" width="${width}" height="${height}">`);
    out.push(`<rect width="${width}" height="${height}" rx="14" fill="${bg}"/>`);
    for (let i = 0; i < edges.length; i++) {
      const a = byId.get(edges[i].sourceId);
      const b = byId.get(edges[i].targetId);
      if (!a || !b) { continue; }
      const dash = edges[i].kind === 'link' ? '' : ' stroke-dasharray="4,4"';
      out.push(`<line x1="${px(a).toFixed(1)}" y1="${py(a).toFixed(1)}" x2="${px(b).toFixed(1)}" y2="${py(b).toFixed(1)}" stroke="${edgeCol}" stroke-width="1.3"${dash}/>`);
    }
    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      const r = (n.kind === 'tag' ? 5 : 7) + Math.min(n.degree, 8) * 1.4;
      const color = n.kind === 'mindmap' ? '#4A90E2' : (n.kind === 'tag' ? '#8A8396' : '#7C65B8');
      const cx = px(n);
      const cy = py(n);
      const label = n.label.length > 14 ? `${n.label.slice(0, 13)}…` : n.label;
      out.push(`<circle cx="${cx.toFixed(1)}" cy="${cy.toFixed(1)}" r="${r.toFixed(1)}" fill="${color}"/>`);
      out.push(`<text x="${cx.toFixed(1)}" y="${(cy + r + 14).toFixed(1)}" text-anchor="middle" font-family="sans-serif" font-size="11" fill="${textCol}">${LexiMermaidSvg.escapeXml(label)}</text>`);
    }
    out.push('</svg>');
    return out.join('');
  }
}
