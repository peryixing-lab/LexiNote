import { intelligence } from '@kit.ArkData';
import { NoteItem } from './LexiModels';
import { MarkdownEngine } from './MarkdownEngine';
import { LexiStorageService } from './LexiStorageService';
import { LexiSearchIndex } from './LexiSearchIndex';
import { LexiPathRegistry } from '../plugin/adapters/LexiPathRegistry';

const VECTOR_CACHE_PREFIX: string = 'semantic.vectors.v1:';
const MAX_INDEXED_NOTES: number = 600;
const ARKDATA_BATCH_SIZE: number = 24;

export class LexiSemanticHit {
  fileId: string = '';
  path: string = '';
  title: string = '';
  score: number = 0;
  snippet: string = '';
  tags: string[] = [];
  engine: string = 'tfidf-bigram';
}

class CachedVectorEntry {
  hash: string = '';
  vec: number[] = [];
  updatedAt: number = 0;
}

/**
 * Persistent content-hash local semantic vector index (HarmonyOS M2).
 *
 * Breaks the 24-note ceiling of on-the-fly ArkData `BASIC_MODEL` embeddings by persisting
 * quantized normalized vectors per `(noteId, contentHash)` in RDB `kv_store` (up to 600 notes),
 * incrementing only changed notes, and combining ArkData embeddings with a fast CJK bi-gram
 * TF-IDF cosine engine so semantic search & RAG work reliably across every device.
 */
export class LexiSemanticIndex {
  private static memoryCache: Map<string, Map<string, CachedVectorEntry>> = new Map<string, Map<string, CachedVectorEntry>>();

  static isArkDataSupported(): boolean {
    try {
      return canIUse('SystemCapability.DistributedDataManager.DataIntelligence.Core');
    } catch (_error) {
      return false;
    }
  }

  static plainExcerpt(title: string, content: string): string {
    const body = MarkdownEngine.parseFrontmatter(content.slice(0, 12000)).body
      .replace(/```[\s\S]*?(?:```|$)/g, '')
      .replace(/!\[[^\]]*\]\([^)]*\)/g, '')
      .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
      .replace(/\[\[([^\]|]+)\|([^\]]+)\]\]/g, '$2')
      .replace(/!?\[\[([^\]]+)\]\]/g, '$1')
      .replace(/^[#>\s]+/gm, '')
      .replace(/(?:\*\*|__|==|~~|`)/g, '')
      .replace(/\s+/g, ' ')
      .trim();
    const combined = `${title.trim()} ${body}`.trim();
    if (combined.length <= 512) { return combined; }
    const end = combined.charCodeAt(511);
    return combined.slice(0, end >= 0xD800 && end <= 0xDBFF ? 511 : 512);
  }

  static contentHash(title: string, tags: string[], content: string): string {
    let h = 2166136261;
    const text = `${title}\n${tags.join(',')}\n${content.slice(0, 12000)}`;
    for (let i = 0; i < text.length; i++) {
      h ^= text.charCodeAt(i);
      h = Math.imul(h, 16777619);
    }
    return `${text.length}:${(h >>> 0).toString(16)}`;
  }

  private static normalizeVector(raw: number[]): number[] | undefined {
    if (!Array.isArray(raw) || raw.length === 0 || raw.length > 4096) { return undefined; }
    let normSq = 0;
    for (let i = 0; i < raw.length; i++) {
      const v = raw[i];
      if (!Number.isFinite(v)) { return undefined; }
      normSq += v * v;
    }
    if (normSq <= 0) { return undefined; }
    const inv = 1 / Math.sqrt(normSq);
    const out: number[] = [];
    for (let i = 0; i < raw.length; i++) {
      // Quantize to 4 decimals so 600 vectors stay compact in RDB kv_store.
      out.push(Math.round(raw[i] * inv * 10000) / 10000);
    }
    return out;
  }

  static cosine(a: number[], b: number[]): number {
    if (a.length === 0 || a.length !== b.length) { return 0; }
    let dot = 0;
    for (let i = 0; i < a.length; i++) {
      dot += a[i] * b[i];
    }
    return Math.min(1, Math.max(-1, dot));
  }

  private static async loadCache(vaultId: string): Promise<Map<string, CachedVectorEntry>> {
    const existing = LexiSemanticIndex.memoryCache.get(vaultId);
    if (existing) { return existing; }
    const map = new Map<string, CachedVectorEntry>();
    try {
      const raw = await LexiStorageService.getRawValue(`${VECTOR_CACHE_PREFIX}${vaultId}`, '');
      if (raw.length > 0) {
        const parsed = JSON.parse(raw) as Record<string, Object>;
        const keys = Object.keys(parsed);
        for (let i = 0; i < keys.length; i++) {
          const k = keys[i];
          const obj = parsed[k] as Record<string, Object>;
          if (!obj || typeof obj !== 'object') { continue; }
          const entry = new CachedVectorEntry();
          if (typeof obj['hash'] === 'string') { entry.hash = obj['hash'] as string; }
          if (Array.isArray(obj['vec'])) { entry.vec = obj['vec'] as number[]; }
          if (typeof obj['updatedAt'] === 'number') { entry.updatedAt = obj['updatedAt'] as number; }
          if (entry.hash.length > 0 && entry.vec.length > 0) {
            map.set(k, entry);
          }
        }
      }
    } catch (_error) {}
    LexiSemanticIndex.memoryCache.set(vaultId, map);
    return map;
  }

  private static async saveCache(vaultId: string, cache: Map<string, CachedVectorEntry>): Promise<void> {
    LexiSemanticIndex.memoryCache.set(vaultId, cache);
    const out: Record<string, Object> = {};
    let count = 0;
    cache.forEach((entry: CachedVectorEntry, id: string): void => {
      if (count >= MAX_INDEXED_NOTES) { return; }
      const row: Record<string, Object> = {
        'hash': entry.hash,
        'vec': entry.vec,
        'updatedAt': entry.updatedAt
      };
      out[id] = row;
      count += 1;
    });
    try {
      await LexiStorageService.setRawValue(`${VECTOR_CACHE_PREFIX}${vaultId}`, JSON.stringify(out));
    } catch (_error) {}
  }

  static resetMemoryCache(): void {
    LexiSemanticIndex.memoryCache.clear();
  }

  /** Incrementally embeds changed notes using ArkData BASIC_MODEL when available; returns query vector + doc vectors. */
  private static async computeArkDataVectors(
    vaultId: string,
    queryText: string,
    notes: NoteItem[]
  ): Promise<Map<string, number[]> | undefined> {
    if (!LexiSemanticIndex.isArkDataSupported()) { return undefined; }
    const cache = await LexiSemanticIndex.loadCache(vaultId);
    const activeIds = new Set<string>();
    const missingNotes: NoteItem[] = [];
    const hashes = new Map<string, string>();
    for (let i = 0; i < notes.length; i++) {
      const n = notes[i];
      activeIds.add(n.id);
      const h = LexiSemanticIndex.contentHash(n.title, n.tags, n.content);
      hashes.set(n.id, h);
      const cached = cache.get(n.id);
      if (!cached || cached.hash !== h || cached.vec.length === 0) {
        missingNotes.push(n);
      }
    }
    // Prune deleted notes from cache.
    const cacheKeys = Array.from(cache.keys());
    let dirty = false;
    for (let i = 0; i < cacheKeys.length; i++) {
      if (!activeIds.has(cacheKeys[i])) {
        cache.delete(cacheKeys[i]);
        dirty = true;
      }
    }

    let model: intelligence.TextEmbedding | undefined = undefined;
    try {
      const config: intelligence.ModelConfig = {
        version: intelligence.ModelVersion.BASIC_MODEL,
        isNpuAvailable: false
      };
      model = await intelligence.getTextEmbeddingModel(config);
      await model.loadModel();
      const queryRaw = await model.getEmbedding([queryText]);
      const queryVec = queryRaw && queryRaw.length > 0 ? LexiSemanticIndex.normalizeVector(queryRaw[0]) : undefined;
      if (!queryVec) { return undefined; }

      // Embed missing/changed notes in bounded chunks of 24 (up to 72 newly changed notes per query).
      const toEmbed = missingNotes.slice(0, ARKDATA_BATCH_SIZE * 3);
      for (let offset = 0; offset < toEmbed.length; offset += ARKDATA_BATCH_SIZE) {
        const chunk = toEmbed.slice(offset, offset + ARKDATA_BATCH_SIZE);
        const texts = chunk.map((n: NoteItem): string => LexiSemanticIndex.plainExcerpt(n.title, n.content));
        const vecs = await model.getEmbedding(texts);
        for (let j = 0; j < chunk.length && j < vecs.length; j++) {
          const norm = LexiSemanticIndex.normalizeVector(vecs[j]);
          if (norm) {
            const entry = new CachedVectorEntry();
            entry.hash = hashes.get(chunk[j].id) ?? '';
            entry.vec = norm;
            entry.updatedAt = Date.now();
            cache.set(chunk[j].id, entry);
            dirty = true;
          }
        }
      }
      if (dirty) {
        await LexiSemanticIndex.saveCache(vaultId, cache);
      }
      const result = new Map<string, number[]>();
      result.set('__query__', queryVec);
      for (let i = 0; i < notes.length; i++) {
        const cached = cache.get(notes[i].id);
        if (cached && cached.vec.length === queryVec.length) {
          result.set(notes[i].id, cached.vec);
        }
      }
      return result;
    } catch (_error) {
      return undefined;
    } finally {
      if (model) {
        try { await model.releaseModel(); } catch (_err) {}
      }
    }
  }

  /** Hybrid semantic search over up to 600 notes in a vault (ArkData persistent vectors + CJK bi-gram TF-IDF). */
  static async searchVault(vaultId: string, query: string, limit: number = 8, excludeNoteId: string = ''): Promise<LexiSemanticHit[]> {
    const cleaned = query.trim();
    if (cleaned.length === 0) { return []; }
    const allNotes = await LexiStorageService.getNotes(vaultId);
    const active = allNotes
      .filter((n: NoteItem): boolean => n.trashedAt === 0 && !n.sourceMissing && n.id !== excludeNoteId)
      .sort((a: NoteItem, b: NoteItem): number => b.updatedAt - a.updatedAt)
      .slice(0, MAX_INDEXED_NOTES);
    if (active.length === 0) { return []; }

    const queryExcerpt = cleaned.length > 512 ? cleaned.slice(0, 512) : cleaned;
    const arkVectors = await LexiSemanticIndex.computeArkDataVectors(vaultId, queryExcerpt, active);
    const queryVec = arkVectors?.get('__query__');

    // Compute CJK bi-gram + word TF-IDF scores across ALL active notes (up to 600).
    const qTokens = LexiSearchIndex.tokenize(cleaned);
    const qSet = new Set<string>(qTokens);
    const df = new Map<string, number>();
    const docFreqs: Map<string, number>[] = [];
    for (let i = 0; i < active.length; i++) {
      const n = active[i];
      const toks = LexiSearchIndex.tokenize(`${n.title} ${n.tags.join(' ')} ${n.content.slice(0, 8000)}`);
      const tf = new Map<string, number>();
      for (let j = 0; j < toks.length; j++) {
        const t = toks[j];
        tf.set(t, (tf.get(t) ?? 0) + 1);
      }
      docFreqs.push(tf);
      tf.forEach((_c: number, term: string): void => {
        if (qSet.has(term)) { df.set(term, (df.get(term) ?? 0) + 1); }
      });
    }

    const totalDocs = active.length;
    const qLower = cleaned.toLowerCase();
    const hits: LexiSemanticHit[] = [];
    const engineName = queryVec ? 'arkdata-hybrid' : 'tfidf-bigram';

    for (let i = 0; i < active.length; i++) {
      const n = active[i];
      const tf = docFreqs[i];
      let lexRaw = 0;
      qSet.forEach((term: string): void => {
        const freq = tf.get(term) ?? 0;
        if (freq > 0) {
          const idf = Math.log((totalDocs + 1) / ((df.get(term) ?? 0) + 1)) + 1;
          lexRaw += (1 + Math.log(freq)) * idf;
        }
      });
      if (n.title.toLowerCase().includes(qLower)) { lexRaw += 4.5; }
      else if (n.content.toLowerCase().includes(qLower)) { lexRaw += 2.0; }
      const lexScore = lexRaw > 0 ? lexRaw / (lexRaw + 4.5) : 0;

      let vecScore = 0;
      if (queryVec && arkVectors) {
        const docVec = arkVectors.get(n.id);
        if (docVec) {
          vecScore = Math.max(0, LexiSemanticIndex.cosine(queryVec, docVec));
        }
      }

      const finalScore = queryVec
        ? (vecScore * 0.68 + lexScore * 0.32)
        : lexScore;
      const threshold = queryVec ? 0.35 : 0.12;
      if (finalScore < threshold) { continue; }

      const entry = LexiPathRegistry.entry(vaultId, n.id);
      const path = entry ? entry.logicalPath : `${n.title}.md`;
      const flat = n.content.replace(/\s+/g, ' ').trim();
      const idx = flat.toLowerCase().indexOf(qLower);
      const start = idx >= 0 ? Math.max(0, idx - 36) : 0;

      const hit = new LexiSemanticHit();
      hit.fileId = n.id;
      hit.path = path;
      hit.title = n.title;
      hit.score = Math.min(0.99, Math.round(finalScore * 1000) / 1000);
      hit.snippet = flat.slice(start, start + 140);
      hit.tags = n.tags.slice(0, 12);
      hit.engine = engineName;
      hits.push(hit);
    }

    hits.sort((a: LexiSemanticHit, b: LexiSemanticHit): number =>
      (b.score - a.score) || a.fileId.localeCompare(b.fileId)
    );
    return hits.slice(0, Math.max(1, Math.min(20, limit)));
  }
}
