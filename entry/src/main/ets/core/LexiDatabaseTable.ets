import { NoteItem } from './LexiModels';
import { MarkdownEngine } from './MarkdownEngine';

export class LexiDatabaseRow {
  noteId: string = '';
  title: string = '';
  notebook: string = '';
  noteType: string = 'quick';
  tags: string[] = [];
  properties: Map<string, string> = new Map<string, string>();
  wordCount: number = 0;
  updatedAt: number = 0;
  pinned: boolean = false;
  favorite: boolean = false;
}

export class LexiDatabaseQuery {
  search: string = '';
  notebook: string = '';
  tag: string = '';
  propertyKey: string = '';
  propertyValue: string = '';
  sortBy: string = 'updatedAt'; // 'updatedAt' | 'title' | 'notebook' | 'wordCount' | 'prop:<key>'
  ascending: boolean = false;
}

/**
 * Structured Frontmatter/Properties & Tags database table engine for HarmonyOS vaults.
 * Supports dynamic property column discovery, multi-criteria filtering/sorting, and RFC-4180 CSV export.
 */
export class LexiDatabaseTable {
  private static stripWrappingQuotes(raw: string): string {
    const trimmed = raw.trim();
    if (trimmed.length >= 2) {
      const first = trimmed.charAt(0);
      const last = trimmed.charAt(trimmed.length - 1);
      if ((first === '"' && last === '"') || (first === '\'' && last === '\'')) {
        return trimmed.slice(1, trimmed.length - 1);
      }
    }
    return trimmed;
  }

  static extractPropertyMap(note: NoteItem): Map<string, string> {
    const map = new Map<string, string>();
    // Parse inline YAML frontmatter first as fallback
    const content = note.content || '';
    if (content.startsWith('---\n') || content.startsWith('---\r\n')) {
      const lines = content.replace(/\r\n/g, '\n').split('\n');
      let endIndex = -1;
      for (let i = 1; i < lines.length; i++) {
        if (lines[i].trim() === '---') {
          endIndex = i;
          break;
        }
      }
      if (endIndex > 1) {
        for (let i = 1; i < endIndex; i++) {
          const line = lines[i];
          const colon = line.indexOf(':');
          if (colon <= 0) {
            continue;
          }
          const key = line.slice(0, colon).trim();
          const val = LexiDatabaseTable.stripWrappingQuotes(line.slice(colon + 1));
          if (key.length > 0 && key !== 'id' && key !== 'title' && key !== 'tags' && val.length > 0) {
            map.set(key, val);
          }
        }
      }
    }
    // Explicit structured properties override fallback frontmatter
    if (note.properties) {
      for (let i = 0; i < note.properties.length; i++) {
        const p = note.properties[i];
        const key = (p.key || '').trim();
        if (key.length > 0) {
          map.set(key, (p.propValue || '').trim());
        }
      }
    }
    return map;
  }

  static discoverPropertyColumns(notes: NoteItem[], maxColumns: number = 12): string[] {
    const counts = new Map<string, number>();
    for (let i = 0; i < notes.length; i++) {
      const note = notes[i];
      if (note.trashedAt > 0) {
        continue;
      }
      const props = LexiDatabaseTable.extractPropertyMap(note);
      props.forEach((_val: string, key: string): void => {
        counts.set(key, (counts.get(key) ?? 0) + 1);
      });
    }
    const keys: string[] = [];
    counts.forEach((_count: number, key: string): void => {
      keys.push(key);
    });
    keys.sort((a: string, b: string): number => {
      const diff = (counts.get(b) ?? 0) - (counts.get(a) ?? 0);
      if (diff !== 0) {
        return diff;
      }
      return a.localeCompare(b);
    });
    return keys.slice(0, Math.max(1, maxColumns));
  }

  static queryRows(notes: NoteItem[], query: LexiDatabaseQuery): LexiDatabaseRow[] {
    const search = query.search.trim().toLowerCase();
    const notebook = query.notebook.trim();
    const tag = query.tag.trim().toLowerCase();
    const propKey = query.propertyKey.trim();
    const propVal = query.propertyValue.trim().toLowerCase();

    const rows: LexiDatabaseRow[] = [];
    for (let i = 0; i < notes.length; i++) {
      const note = notes[i];
      if (note.trashedAt > 0) {
        continue;
      }
      if (notebook.length > 0 && note.notebook !== notebook) {
        continue;
      }
      const props = LexiDatabaseTable.extractPropertyMap(note);
      if (tag.length > 0) {
        let hasTag = false;
        for (let t = 0; t < note.tags.length; t++) {
          if (note.tags[t].toLowerCase() === tag) {
            hasTag = true;
            break;
          }
        }
        if (!hasTag) {
          continue;
        }
      }
      if (propKey.length > 0) {
        const actual = (props.get(propKey) ?? '').toLowerCase();
        if (actual.length === 0) {
          continue;
        }
        if (propVal.length > 0 && !actual.includes(propVal)) {
          continue;
        }
      }

      const displayTitle = MarkdownEngine.displayTitle(note);
      if (search.length > 0) {
        let hit = displayTitle.toLowerCase().includes(search) ||
          note.notebook.toLowerCase().includes(search);
        if (!hit) {
          for (let t = 0; t < note.tags.length; t++) {
            if (note.tags[t].toLowerCase().includes(search)) {
              hit = true;
              break;
            }
          }
        }
        if (!hit) {
          props.forEach((v: string, k: string): void => {
            if (k.toLowerCase().includes(search) || v.toLowerCase().includes(search)) {
              hit = true;
            }
          });
        }
        if (!hit) {
          continue;
        }
      }

      const row = new LexiDatabaseRow();
      row.noteId = note.id;
      row.title = displayTitle;
      row.notebook = note.notebook;
      row.noteType = note.noteType;
      row.tags = note.tags.slice();
      row.properties = props;
      row.wordCount = (note.content || '').replace(/\s+/g, '').length;
      row.updatedAt = note.updatedAt;
      row.pinned = note.pinned;
      row.favorite = note.favorite;
      rows.push(row);
    }

    const dir = query.ascending ? 1 : -1;
    const sortBy = query.sortBy || 'updatedAt';
    rows.sort((a: LexiDatabaseRow, b: LexiDatabaseRow): number => {
      if (sortBy === 'title') {
        return a.title.localeCompare(b.title) * dir;
      }
      if (sortBy === 'notebook') {
        const cmp = a.notebook.localeCompare(b.notebook);
        return (cmp !== 0 ? cmp : a.title.localeCompare(b.title)) * dir;
      }
      if (sortBy === 'wordCount') {
        return (a.wordCount - b.wordCount) * dir;
      }
      if (sortBy.startsWith('prop:')) {
        const key = sortBy.slice(5);
        const va = a.properties.get(key) ?? '';
        const vb = b.properties.get(key) ?? '';
        return va.localeCompare(vb) * dir;
      }
      return (a.updatedAt - b.updatedAt) * dir;
    });

    return rows;
  }

  static escapeCsvCell(value: string): string {
    if (value.includes(',') || value.includes('"') || value.includes('\n') || value.includes('\r')) {
      return `"${value.replace(/"/g, '""')}"`;
    }
    return value;
  }

  private static formatIsoDate(ms: number): string {
    if (!ms || ms <= 0) {
      return '';
    }
    const d = new Date(ms);
    const yyyy = d.getUTCFullYear().toString().padStart(4, '0');
    const mm = (d.getUTCMonth() + 1).toString().padStart(2, '0');
    const dd = d.getUTCDate().toString().padStart(2, '0');
    const hh = d.getUTCHours().toString().padStart(2, '0');
    const mi = d.getUTCMinutes().toString().padStart(2, '0');
    return `${yyyy}-${mm}-${dd} ${hh}:${mi}Z`;
  }

  static exportCsv(rows: LexiDatabaseRow[], propertyColumns: string[]): string {
    const header: string[] = ['标题', '笔记本', '类型', '标签', '字数', '置顶', '收藏', '更新时间'];
    for (let i = 0; i < propertyColumns.length; i++) {
      header.push(propertyColumns[i]);
    }
    const lines: string[] = [];
    lines.push(header.map((c: string): string => LexiDatabaseTable.escapeCsvCell(c)).join(','));

    for (let i = 0; i < rows.length; i++) {
      const r = rows[i];
      const cells: string[] = [
        r.title,
        r.notebook,
        r.noteType,
        r.tags.join('; '),
        r.wordCount.toString(),
        r.pinned ? '是' : '否',
        r.favorite ? '是' : '否',
        LexiDatabaseTable.formatIsoDate(r.updatedAt)
      ];
      for (let p = 0; p < propertyColumns.length; p++) {
        cells.push(r.properties.get(propertyColumns[p]) ?? '');
      }
      lines.push(cells.map((c: string): string => LexiDatabaseTable.escapeCsvCell(c)).join(','));
    }
    // Prepend UTF-8 BOM for Excel/Numbers compatibility with CJK headers
    return `\uFEFF${lines.join('\r\n')}\r\n`;
  }
}
