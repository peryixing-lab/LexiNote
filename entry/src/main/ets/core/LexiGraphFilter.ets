import { GraphEdge, GraphNode } from './LexiModels';
import { LexiVisualExport } from './LexiVisualExport';

export class LexiGraphFilterOptions {
  query: string = '';
  selectedId: string = '';
  maxHops: number = 0; // 0 = all, 1 = 1-hop ego, 2 = 2-hop ego
  orphansOnly: boolean = false;
  tagFilter: string = '';
}

export class LexiGraphFilterResult {
  nodes: GraphNode[] = [];
  edges: GraphEdge[] = [];
  highlightedIds: string[] = [];
}

/**
 * Pure graph filtering engine supporting 1-hop / 2-hop ego neighborhood BFS,
 * orphan-only filtering, keyword search, tag filtering, and filtered SVG export.
 */
export class LexiGraphFilter {
  static egoNeighborhood(selectedId: string, edges: GraphEdge[], maxHops: number): Set<string> {
    const visited = new Set<string>();
    const focus = selectedId.trim();
    if (focus.length === 0) {
      return visited;
    }
    visited.add(focus);
    if (maxHops <= 0) {
      return visited;
    }

    const adj = new Map<string, string[]>();
    for (let i = 0; i < edges.length; i++) {
      const e = edges[i];
      let listA = adj.get(e.sourceId);
      if (!listA) {
        listA = [];
        adj.set(e.sourceId, listA);
      }
      listA.push(e.targetId);

      let listB = adj.get(e.targetId);
      if (!listB) {
        listB = [];
        adj.set(e.targetId, listB);
      }
      listB.push(e.sourceId);
    }

    let frontier: string[] = [focus];
    for (let hop = 0; hop < maxHops && frontier.length > 0; hop++) {
      const nextFrontier: string[] = [];
      for (let i = 0; i < frontier.length; i++) {
        const current = frontier[i];
        const neighbors = adj.get(current);
        if (!neighbors) {
          continue;
        }
        for (let j = 0; j < neighbors.length; j++) {
          const nb = neighbors[j];
          if (!visited.has(nb)) {
            visited.add(nb);
            nextFrontier.push(nb);
          }
        }
      }
      frontier = nextFrontier;
    }
    return visited;
  }

  static filter(nodes: GraphNode[], edges: GraphEdge[], options: LexiGraphFilterOptions): LexiGraphFilterResult {
    const result = new LexiGraphFilterResult();
    const q = options.query.trim().toLowerCase();
    const tag = options.tagFilter.trim().toLowerCase();
    const focus = options.selectedId.trim();

    let egoSet: Set<string> | undefined = undefined;
    if (focus.length > 0 && options.maxHops > 0) {
      egoSet = LexiGraphFilter.egoNeighborhood(focus, edges, options.maxHops);
    } else if (focus.length > 0) {
      const oneHop = LexiGraphFilter.egoNeighborhood(focus, edges, 1);
      oneHop.forEach((id: string): void => {
        result.highlightedIds.push(id);
      });
    }

    if (egoSet) {
      egoSet.forEach((id: string): void => {
        result.highlightedIds.push(id);
      });
    }

    const degreeMap = new Map<string, number>();
    for (let i = 0; i < edges.length; i++) {
      const e = edges[i];
      degreeMap.set(e.sourceId, (degreeMap.get(e.sourceId) ?? 0) + 1);
      degreeMap.set(e.targetId, (degreeMap.get(e.targetId) ?? 0) + 1);
    }

    const keptIds = new Set<string>();
    for (let i = 0; i < nodes.length; i++) {
      const n = nodes[i];
      if (options.orphansOnly) {
        const deg = Math.max(n.degree, degreeMap.get(n.id) ?? 0);
        if (deg > 0) {
          continue;
        }
      }
      if (egoSet && !egoSet.has(n.id)) {
        continue;
      }
      if (tag.length > 0) {
        let matchedTag = false;
        for (let t = 0; t < n.tags.length; t++) {
          if (n.tags[t].toLowerCase() === tag) {
            matchedTag = true;
            break;
          }
        }
        if (!matchedTag) {
          continue;
        }
      }
      if (q.length > 0) {
        const inLabel = n.label.toLowerCase().includes(q);
        const inSnippet = n.snippet.toLowerCase().includes(q);
        let inTags = false;
        for (let t = 0; t < n.tags.length; t++) {
          if (n.tags[t].toLowerCase().includes(q)) {
            inTags = true;
            break;
          }
        }
        if (!inLabel && !inSnippet && !inTags) {
          continue;
        }
      }
      keptIds.add(n.id);
      result.nodes.push(n);
    }

    if (!options.orphansOnly) {
      for (let i = 0; i < edges.length; i++) {
        const e = edges[i];
        if (keptIds.has(e.sourceId) && keptIds.has(e.targetId)) {
          result.edges.push(e);
        }
      }
    }
    return result;
  }

  static exportFilteredSvg(
    nodes: GraphNode[],
    edges: GraphEdge[],
    options: LexiGraphFilterOptions,
    dark: boolean = false
  ): string {
    const filtered = LexiGraphFilter.filter(nodes, edges, options);
    return LexiVisualExport.exportGraphToSvg(filtered.nodes, filtered.edges, dark);
  }
}
