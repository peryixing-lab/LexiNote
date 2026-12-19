import collections from '@arkts.collections';
import { GraphEdge, GraphNode } from './LexiModels';
import { LexiGraphForce } from './LexiGraphForce';

/**
 * Sendable task-pool layout. Collections are shared with the worker instead of
 * being JSON-encoded, so large knowledge graphs avoid two extra full copies.
 */
@Concurrent
export function lexiGraphLayoutTask(payload: collections.Map<string, collections.Array<string>>): collections.Array<number> {
  const nodeIds = payload.get('nodeIds');
  const edgeSources = payload.get('edgeSources');
  const edgeTargets = payload.get('edgeTargets');
  const nodes: GraphNode[] = [];
  if (nodeIds) {
    for (let index = 0; index < nodeIds.length; index++) {
      const node = new GraphNode(); node.id = nodeIds[index]; nodes.push(node);
    }
  }
  const edges: GraphEdge[] = [];
  if (edgeSources && edgeTargets) {
    const count = Math.min(edgeSources.length, edgeTargets.length);
    for (let index = 0; index < count; index++) {
      const edge = new GraphEdge();
      edge.sourceId = edgeSources[index]; edge.targetId = edgeTargets[index];
      edges.push(edge);
    }
  }
  LexiGraphForce.layout(nodes, edges);
  const positions = collections.Array.create<number>(nodes.length * 2, 0);
  for (let index = 0; index < nodes.length; index++) {
    positions[index * 2] = nodes[index].x;
    positions[index * 2 + 1] = nodes[index].y;
  }
  return positions;
}
