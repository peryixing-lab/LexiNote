import { common } from '@kit.AbilityKit';
import { NoteItem } from './LexiModels';
import { LexiStorageService } from './LexiStorageService';

export class LexiSearchHit {
  noteId: string = '';
  title: string = '';
  score: number = 0;
  snippet: string = '';
  matchedTerms: string[] = [];
}

export class LexiFindReplaceOptions {
  useRegex: boolean = false;
  caseSensitive: boolean = false;
  dryRun: boolean = false;
  noteIds: string[] = [];
}

export class LexiFindMatchLine {
  lineNumber: number = 0;
  preview: string = '';
}

export class LexiFindNoteResult {
  noteId: string = '';
  title: string = '';
  matchCount: number = 0;
  lines: LexiFindMatchLine[] = [];
}

export class LexiReplaceReport {
  matchedNotes: number = 0;
  modifiedNotes: number = 0;
  totalReplacements: number = 0;
  results: LexiFindNoteResult[] = [];
}

class IndexedDoc {
  noteId: string = '';
  signature: string = '';
  title: string = '';
  content: string = '';
  tagsText: string = '';
  length: number = 0;
  titleTf: Map<string, number> = new Map<string, number>();
  bodyTf: Map<string, number> = new Map<string, number>();
}

/**
 * Incremental CJK bi-gram + Latin word BM25 inverted search index & cross-note Find/Replace engine.
 *
 * Designed so Chinese/Japanese/Korean substrings match without requiring external ICU/FTS5 tokenizers,
 * while incrementally re-indexing only notes whose `(updatedAt, title, length, hash)` changed.
 */
export class LexiSearchIndex {
  private docs: Map<string, IndexedDoc> = new Map<string, IndexedDoc>();
  private postings: Map<string, Set<string>> = new Map<string, Set<string>>();
  private totalLength: number = 0;

  static tokenize(text: string): string[] {
    const tokens: string[] = [];
    const lower = text.toLowerCase();
    const words = lower.match(/[a-z0-9_]{2,}/g);
    if (words) {
      for (let i = 0; i < words.length; i++) {
        tokens.push(words[i]);
      }
    }
    const cjkRuns = lower.match(/[\u4e00-\u9fff]+/g);
    if (cjkRuns) {
      for (let r = 0; r < cjkRuns.length; r++) {
        const run = cjkRuns[r];
        if (run.length === 1) {
          tokens.push(run);
        } else {
          for (let i = 0; i < run.length - 1; i++) {
            tokens.push(run.slice(i, i + 2));
          }
        }
      }
    }
    return tokens;
  }

  private static quickHash(text: string): string {
    let h = 2166136261;
    const cap = Math.min(text.length, 16000);
    for (let i = 0; i < cap; i++) {
      h ^= text.charCodeAt(i);
      h = Math.imul(h, 16777619);
    }
    return `${text.length}:${(h >>> 0).toString(16)}`;
  }

  private static signatureOf(note: NoteItem): string {
    return `${note.updatedAt}:${LexiSearchIndex.quickHash(note.title)}:${LexiSearchIndex.quickHash(note.content)}:${note.tags.join(',')}`;
  }

  size(): number {
    return this.docs.size;
  }

  clear(): void {
    this.docs.clear();
    this.postings.clear();
    this.totalLength = 0;
  }

  remove(noteId: string): void {
    const existing = this.docs.get(noteId);
    if (!existing) { return; }
    this.totalLength = Math.max(0, this.totalLength - existing.length);
    existing.titleTf.forEach((_v: number, term: string): void => {
      const set = this.postings.get(term);
      if (set) {
        set.delete(noteId);
        if (set.size === 0) { this.postings.delete(term); }
      }
    });
    existing.bodyTf.forEach((_v: number, term: string): void => {
      const set = this.postings.get(term);
      if (set) {
        set.delete(noteId);
        if (set.size === 0) { this.postings.delete(term); }
      }
    });
    this.docs.delete(noteId);
  }

  upsert(note: NoteItem): boolean {
    if (note.trashedAt > 0 || note.sourceMissing) {
      this.remove(note.id);
      return false;
    }
    const sig = LexiSearchIndex.signatureOf(note);
    const existing = this.docs.get(note.id);
    if (existing && existing.signature === sig) {
      return false;
    }
    if (existing) {
      this.remove(note.id);
    }
    const doc = new IndexedDoc();
    doc.noteId = note.id;
    doc.signature = sig;
    doc.title = note.title;
    doc.content = note.content;
    doc.tagsText = note.tags.join(' ');
    const titleTokens = LexiSearchIndex.tokenize(`${note.title} ${doc.tagsText}`);
    for (let i = 0; i < titleTokens.length; i++) {
      const t = titleTokens[i];
      doc.titleTf.set(t, (doc.titleTf.get(t) ?? 0) + 1);
      let set = this.postings.get(t);
      if (!set) { set = new Set<string>(); this.postings.set(t, set); }
      set.add(note.id);
    }
    const bodyTokens = LexiSearchIndex.tokenize(note.content.slice(0, 32000));
    doc.length = Math.max(1, bodyTokens.length + titleTokens.length);
    for (let i = 0; i < bodyTokens.length; i++) {
      const t = bodyTokens[i];
      doc.bodyTf.set(t, (doc.bodyTf.get(t) ?? 0) + 1);
      let set = this.postings.get(t);
      if (!set) { set = new Set<string>(); this.postings.set(t, set); }
      set.add(note.id);
    }
    this.docs.set(note.id, doc);
    this.totalLength += doc.length;
    return true;
  }

  /** Incrementally synchronizes the index against a vault's note snapshot. Returns count of re-indexed notes. */
  syncNotes(notes: NoteItem[]): number {
    const activeIds = new Set<string>();
    let updated = 0;
    for (let i = 0; i < notes.length; i++) {
      const note = notes[i];
      if (note.trashedAt > 0 || note.sourceMissing) { continue; }
      activeIds.add(note.id);
      if (this.upsert(note)) {
        updated += 1;
      }
    }
    const existingIds = Array.from(this.docs.keys());
    for (let i = 0; i < existingIds.length; i++) {
      if (!activeIds.has(existingIds[i])) {
        this.remove(existingIds[i]);
      }
    }
    return updated;
  }

  search(query: string, limit: number = 30): LexiSearchHit[] {
    const cleaned = query.trim();
    if (cleaned.length === 0 || this.docs.size === 0) { return []; }
    const qTokens = LexiSearchIndex.tokenize(cleaned);
    const qSet = Array.from(new Set<string>(qTokens));
    const qLower = cleaned.toLowerCase();

    const candidates = new Set<string>();
    for (let i = 0; i < qSet.length; i++) {
      const post = this.postings.get(qSet[i]);
      if (post) {
        post.forEach((id: string): void => { candidates.add(id); });
      }
    }
    // Single-character or symbol fallback scan if tokenizer produced no postings.
    if (candidates.size === 0) {
      this.docs.forEach((doc: IndexedDoc, id: string): void => {
        if (doc.title.toLowerCase().includes(qLower) || doc.content.toLowerCase().includes(qLower)) {
          candidates.add(id);
        }
      });
    }

    const totalDocs = this.docs.size;
    const avgLen = Math.max(1, this.totalLength / totalDocs);
    const k1 = 1.5;
    const b = 0.75;
    const hits: LexiSearchHit[] = [];

    candidates.forEach((id: string): void => {
      const doc = this.docs.get(id);
      if (!doc) { return; }
      let score = 0;
      const matched: string[] = [];
      for (let i = 0; i < qSet.length; i++) {
        const term = qSet[i];
        const df = this.postings.get(term)?.size ?? 0;
        if (df === 0) { continue; }
        const idf = Math.log(1 + (totalDocs - df + 0.5) / (df + 0.5));
        const tfTitle = doc.titleTf.get(term) ?? 0;
        const tfBody = doc.bodyTf.get(term) ?? 0;
        const weightedTf = tfTitle * 3.0 + tfBody;
        if (weightedTf > 0) {
          matched.push(term);
          score += idf * ((weightedTf * (k1 + 1)) / (weightedTf + k1 * (1 - b + b * (doc.length / avgLen))));
        }
      }
      if (doc.title.toLowerCase().includes(qLower)) {
        score += 6.0;
      } else if (doc.content.toLowerCase().includes(qLower)) {
        score += 2.5;
      }
      if (score <= 0) { return; }
      const hit = new LexiSearchHit();
      hit.noteId = doc.noteId;
      hit.title = doc.title;
      hit.score = Math.round(score * 1000) / 1000;
      hit.matchedTerms = matched;
      hit.snippet = LexiSearchIndex.extractSnippet(doc.content, qLower);
      hits.push(hit);
    });

    hits.sort((a: LexiSearchHit, bHit: LexiSearchHit): number =>
      (bHit.score - a.score) || a.noteId.localeCompare(bHit.noteId)
    );
    return hits.slice(0, Math.max(1, limit));
  }

  private static extractSnippet(content: string, queryLower: string): string {
    const flat = content.replace(/\s+/g, ' ').trim();
    if (flat.length === 0) { return ''; }
    const idx = flat.toLowerCase().indexOf(queryLower);
    const start = idx >= 0 ? Math.max(0, idx - 32) : 0;
    const slice = flat.slice(start, start + 140);
    return `${start > 0 ? '…' : ''}${slice}${start + 140 < flat.length ? '…' : ''}`;
  }

  private static buildPatternRegex(pattern: string, options: LexiFindReplaceOptions): RegExp {
    if (pattern.length === 0) {
      throw new Error('查找内容不能为空');
    }
    const flags = options.caseSensitive ? 'g' : 'gi';
    if (options.useRegex) {
      try {
        return new RegExp(pattern, flags);
      } catch (_error) {
        throw new Error(`正则表达式无效：${pattern}`);
      }
    }
    const escaped = pattern.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    return new RegExp(escaped, flags);
  }

  static findInNotes(notes: NoteItem[], pattern: string, options: LexiFindReplaceOptions = new LexiFindReplaceOptions()): LexiFindNoteResult[] {
    const regex = LexiSearchIndex.buildPatternRegex(pattern, options);
    const scope = options.noteIds.length > 0 ? new Set<string>(options.noteIds) : undefined;
    const results: LexiFindNoteResult[] = [];
    for (let i = 0; i < notes.length; i++) {
      const note = notes[i];
      if (note.trashedAt > 0 || note.sourceMissing) { continue; }
      if (scope && !scope.has(note.id)) { continue; }
      const lines = note.content.split('\n');
      let count = 0;
      const lineHits: LexiFindMatchLine[] = [];
      for (let ln = 0; ln < lines.length; ln++) {
        regex.lastIndex = 0;
        const m = lines[ln].match(regex);
        if (m && m.length > 0) {
          count += m.length;
          if (lineHits.length < 6) {
            const hit = new LexiFindMatchLine();
            hit.lineNumber = ln + 1;
            hit.preview = lines[ln].trim().slice(0, 120);
            lineHits.push(hit);
          }
        }
      }
      if (count > 0) {
        const nr = new LexiFindNoteResult();
        nr.noteId = note.id;
        nr.title = note.title;
        nr.matchCount = count;
        nr.lines = lineHits;
        results.push(nr);
      }
    }
    return results;
  }

  static async replaceInVault(
    context: common.Context,
    notes: NoteItem[],
    pattern: string,
    replacement: string,
    options: LexiFindReplaceOptions = new LexiFindReplaceOptions()
  ): Promise<LexiReplaceReport> {
    const regex = LexiSearchIndex.buildPatternRegex(pattern, options);
    const report = new LexiReplaceReport();
    const preview = LexiSearchIndex.findInNotes(notes, pattern, options);
    report.results = preview;
    report.matchedNotes = preview.length;
    if (options.dryRun) {
      for (let i = 0; i < preview.length; i++) { report.totalReplacements += preview[i].matchCount; }
      return report;
    }
    const matchedIds = new Set<string>(preview.map((item: LexiFindNoteResult): string => item.noteId));
    for (let i = 0; i < notes.length; i++) {
      const note = notes[i];
      if (!matchedIds.has(note.id)) { continue; }
      let localCount = 0;
      regex.lastIndex = 0;
      const nextContent = note.content.replace(regex, (matched: string): string => {
        localCount += 1;
        return options.useRegex ? matched.replace(new RegExp(pattern, options.caseSensitive ? '' : 'i'), replacement) : replacement;
      });
      if (localCount > 0 && nextContent !== note.content) {
        note.content = nextContent;
        note.updatedAt = Date.now();
        await LexiStorageService.saveNote(context, note);
        report.modifiedNotes += 1;
        report.totalReplacements += localCount;
      }
    }
    return report;
  }
}
