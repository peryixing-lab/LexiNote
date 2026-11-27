import { PluginLimits } from '../model/PluginModels';
import { LexiZipEntry, LexiZipPolicy, LexiZipScan } from '../../core/LexiZipPolicy';

export class PluginZipEntry {
  name: string = '';
  compressedSize: number = 0;
  uncompressedSize: number = 0;
  method: number = 0;
  isDirectory: boolean = false;
  isSymlink: boolean = false;
  localHeaderOffset: number = 0;
}

export class PluginZipScan {
  entries: PluginZipEntry[] = [];
  totalUncompressed: number = 0;
  commonRoot: string = '';
  problems: string[] = [];
  ok: boolean = false;
}

/**
 * ZIP central-directory reader used before any extraction happens.
 *
 * Nothing here writes to disk: it decides whether the archive may be unpacked at all.
 * The checks mirror the install checklist in docs/plugin-system/04-security.md —
 * entry count, total uncompressed size, compressed method, absolute paths, `..` segments,
 * backslashes, drive letters, symbolic links and a single shared root folder.
 */
export class PluginZip {
  /**
   * macOS/Windows 归档工具会写入同步元数据（`__MACOSX/` 资源叉、`._*`、`.DS_Store`、
   * `Thumbs.db`）。它们不是插件内容，却会把"单一共享根目录"拆成两个根，让合法插件被判
   * "根目录缺少 manifest.json"——macOS 上右键"压缩"生成的包几乎必然带 `__MACOSX/`。
   * 这些路径仍参与路径安全校验，但不参与根目录推导与 manifest 存在性判断。
   */
  static isArchiveMetadata(name: string): boolean {
    const trimmed = name.replace(/\/+$/, '');
    if (trimmed.length === 0) { return false; }
    const parts = trimmed.split('/');
    const base = parts[parts.length - 1];
    if (parts[0] === '__MACOSX') { return true; }
    if (base === '.DS_Store' || base === 'Thumbs.db' || base === 'desktop.ini') { return true; }
    return base.startsWith('._');
  }

  static scan(bytes: Uint8Array): PluginZipScan {
    return PluginZip.scanArchive(bytes, PluginLimits.MAX_ZIP_BYTES, PluginLimits.MAX_ZIP_ENTRIES, true);
  }

  static scanWorkspaceZip(
    bytes: Uint8Array,
    maxBytes: number = 128 * 1024 * 1024,
    maxEntries: number = 5000
  ): PluginZipScan {
    return PluginZip.scanArchive(bytes, maxBytes, maxEntries, false);
  }

  static scanArchive(
    bytes: Uint8Array,
    maxBytes: number,
    maxEntries: number,
    requireManifest: boolean
  ): PluginZipScan {
    const maxPathLength = requireManifest ? PluginLimits.MAX_PATH_LENGTH : 512;
    const raw: LexiZipScan = LexiZipPolicy.scanRaw(bytes, maxBytes, maxEntries, maxPathLength);
    const scan = new PluginZipScan();
    scan.totalUncompressed = raw.totalUncompressed;
    for (const item of raw.entries) {
      const entry = new PluginZipEntry();
      entry.name = item.name;
      entry.method = item.method;
      entry.compressedSize = item.compressedSize;
      entry.uncompressedSize = item.uncompressedSize;
      entry.localHeaderOffset = item.localHeaderOffset;
      entry.isDirectory = item.isDirectory;
      entry.isSymlink = item.isSymlink;
      scan.entries.push(entry);
    }
    scan.commonRoot = requireManifest ? PluginZip.detectCommonRoot(scan.entries) : '';
    scan.problems = raw.problems.slice(0);
    if (scan.entries.length > 0) {
      scan.problems = scan.problems.concat(PluginZip.validatePluginLayout(scan, requireManifest));
    }
    scan.ok = scan.problems.length === 0;
    return scan;
  }

  /**
   * The plugin folder inside the archive.
   *
   * Two shapes are accepted:
   *   1. everything shares one first segment (GitHub "Download ZIP");
   *   2. exactly one top-level folder *contains* `manifest.json`, with stray top-level
   *      files tolerated — Finder/`zip` on macOS likes to add sibling junk (AppleDouble
   *      files without the `._` prefix, `.DS_Store`, resource forks). Picking that folder
   *      is unambiguous because there is only one candidate and it is a real plugin.
   * Flat archives (no folder) keep returning ''.
   */
  private static detectCommonRoot(entries: PluginZipEntry[]): string {
    if (entries.length === 0) { return ''; }
    const firstName = entries[0].name.replace(/\/+$/, '');
    const slash = firstName.indexOf('/');
    // 第一个条目可能是根上的散落文件（macOS 归档常见），此时共享根不成立，
    // 但"唯一包含 manifest.json 的顶层目录"仍然可能是插件目录。
    if (slash > 0) {
      const candidate = firstName.substring(0, slash);
      const prefix = `${candidate}/`;
      let shared = true;
      for (const entry of entries) {
        const trimmed = entry.name.replace(/\/+$/, '');
        // 归档元数据不参与根目录推导：`__MACOSX/…` 与插件目录并列时不应把根判成"无共享根"。
        if (PluginZip.isArchiveMetadata(trimmed)) { continue; }
        if (!trimmed.startsWith(prefix)) { shared = false; break; }
      }
      if (shared) { return candidate; }
    }
    return PluginZip.detectSinglePluginFolder(entries);
  }

  /**
   * Unique top-level folder that contains manifest.json.
   *
   * Sibling noise tolerated here is deliberately narrow: archiver artifacts whose name is
   * exactly a top-level folder name and that carry no extension (macOS `zip`/AppleDouble
   * leftovers). A sibling file with a real name/extension still makes the archive ambiguous
   * and is rejected as a structural problem.
   */
  private static detectSinglePluginFolder(entries: PluginZipEntry[]): string {
    const folders: Set<string> = new Set<string>();
    for (const entry of entries) {
      const trimmed = entry.name.replace(/\/+$/, '');
      if (PluginZip.isArchiveMetadata(trimmed)) { continue; }
      const slash = trimmed.indexOf('/');
      if (slash > 0) { folders.add(trimmed.substring(0, slash)); }
    }
    if (folders.size === 0) { return ''; }
    for (const entry of entries) {
      const trimmed = entry.name.replace(/\/+$/, '');
      if (trimmed.length === 0 || trimmed.indexOf('/') > 0) { continue; }
      if (PluginZip.isArchiveMetadata(trimmed)) { continue; }
      // 与候选目录同名的根级条目 = 同一目录的另一种写法（有的工具不带结尾斜杠），
      // 不能用"有没有扩展名"判断：插件目录名常含版本点号（…-1.4.0）。
      const looksLikeFolderArtifact = folders.has(trimmed);
      if (!looksLikeFolderArtifact) { return ''; }
    }
    for (const folder of Array.from(folders)) {
      const manifest = `${folder}/manifest.json`;
      for (const entry of entries) {
        if (entry.name.replace(/\/+$/, '') === manifest) { return folder; }
      }
    }
    return '';
  }

  private static validatePluginLayout(scan: PluginZipScan, requireManifest: boolean): string[] {
    const problems: string[] = [];
    if (!requireManifest) { return problems; }
    let hasManifest = false;
    for (const entry of scan.entries) {
      const name = entry.name.replace(/\/+$/, '');
      if (PluginZip.isArchiveMetadata(name)) { continue; }
      const relative = scan.commonRoot.length > 0 ? name.substring(scan.commonRoot.length + 1) : name;
      if (relative === 'manifest.json') { hasManifest = true; }
    }
    if (!hasManifest) {
      problems.push('插件包根目录缺少 manifest.json（包内顶层：' + PluginZip.topLevelSummary(scan) + '）');
    }
    if (scan.commonRoot.length > 0) {
      const prefix = `${scan.commonRoot}/`;
      for (const entry of scan.entries) {
        const name = entry.name.replace(/\/+$/, '');
        if (name.length === 0 || PluginZip.isArchiveMetadata(name)) { continue; }
        if (name === scan.commonRoot) { continue; }
        if (!name.startsWith(prefix)) {
          problems.push(`插件包结构异常：${entry.name} 不在插件文件夹 ${scan.commonRoot}/ 内`);
          break;
        }
      }
    }
    return problems;
  }

  /** Structural and path policy checks. Returns an empty list when the archive is acceptable. */
  static validate(
    scan: PluginZipScan,
    maxBytes: number = PluginLimits.MAX_ZIP_BYTES,
    requireManifest: boolean = true
  ): string[] {
    const problems: string[] = [];
    if (scan.entries.length === 0) { problems.push('插件包没有文件'); }
    if (scan.totalUncompressed > maxBytes) {
      problems.push(`解压后体积超过上限（${maxBytes} 字节）`);
    }
    const seen: Set<string> = new Set<string>();
    for (const entry of scan.entries) {
      const name = entry.name.replace(/\/+$/, '');
      const issue = PluginZip.checkName(name);
      if (issue.length > 0) {
        problems.push(`${entry.name}: ${issue}`);
        continue;
      }
      const key = name.toLowerCase();
      if (seen.has(key)) { problems.push(`重复路径：${entry.name}`); }
      seen.add(key);
      if (entry.isSymlink) { problems.push(`不允许符号链接：${entry.name}`); }
      if (entry.method !== 0 && entry.method !== 8) {
        problems.push(`不支持的压缩方式 ${entry.method}：${entry.name}`);
      }
      if (entry.uncompressedSize > 0 && entry.compressedSize === 0) {
        problems.push(`压缩体积异常：${entry.name}`);
      }
    }
    return problems.concat(PluginZip.validatePluginLayout(scan, requireManifest));
  }

  /** 顶层条目摘要（最多 6 项），让"根目录缺 manifest"这条错误自己说明包结构。 */
  static topLevelSummary(scan: PluginZipScan): string {
    const names: Set<string> = new Set<string>();
    for (const entry of scan.entries) {
      if (PluginZip.isArchiveMetadata(entry.name)) { continue; }
      const trimmed = entry.name.replace(/\/+$/, '');
      const slash = trimmed.indexOf('/');
      names.add(slash > 0 ? trimmed.substring(0, slash) + '/' : trimmed);
      if (names.size >= 6) { break; }
    }
    if (names.size === 0) { return scan.entries.length === 0 ? '空包' : '仅含归档元数据'; }
    return Array.from(names).join(', ');
  }

  static checkName(name: string): string {
    return LexiZipPolicy.checkName(name, PluginLimits.MAX_PATH_LENGTH);
  }

  /** Maps an archive entry to its path inside the plugin folder. */
  static relativeName(scan: PluginZipScan, entry: PluginZipEntry): string {
    const name = entry.name.replace(/\/+$/, '');
    if (scan.commonRoot.length > 0 && name.startsWith(`${scan.commonRoot}/`)) {
      return name.substring(scan.commonRoot.length + 1);
    }
    return name;
  }
}
