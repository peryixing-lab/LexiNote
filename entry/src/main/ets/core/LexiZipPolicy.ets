/**
 * Pure ZIP archive structural and safety scanner shared by workspace import
 * and the plugin installer. Zero `@kit` or feature-layer dependencies.
 */
export class LexiZipEntry {
  name: string = '';
  compressedSize: number = 0;
  uncompressedSize: number = 0;
  method: number = 0;
  isDirectory: boolean = false;
  isSymlink: boolean = false;
  localHeaderOffset: number = 0;
}

export class LexiZipScan {
  entries: LexiZipEntry[] = [];
  totalUncompressed: number = 0;
  problems: string[] = [];
  ok: boolean = false;
}

export class LexiZipPolicy {
  static readonly DEFAULT_MAX_PATH_LENGTH: number = 256;
  private static readonly EOCD_SIGNATURE: number = 0x06054b50;
  private static readonly CENTRAL_SIGNATURE: number = 0x02014b50;
  private static readonly LOCAL_SIGNATURE: number = 0x04034b50;
  private static readonly MAX_COMMENT: number = 65535;
  private static readonly ZIP64_SENTINEL: number = 0xFFFFFFFF;
  private static readonly MAX_BOMB_RATIO: number = 200;

  static decodeUtf8(view: DataView, start: number, byteLength: number): string {
    const chars: string[] = [];
    let index = 0;
    while (index < byteLength) {
      const b0 = view.getUint8(start + index);
      if (b0 < 0x80) {
        chars.push(String.fromCharCode(b0));
        index += 1;
      } else if ((b0 & 0xE0) === 0xC0 && index + 1 < byteLength) {
        const b1 = view.getUint8(start + index + 1);
        const cp = ((b0 & 0x1F) << 6) | (b1 & 0x3F);
        chars.push(String.fromCharCode(cp));
        index += 2;
      } else if ((b0 & 0xF0) === 0xE0 && index + 2 < byteLength) {
        const b1 = view.getUint8(start + index + 1);
        const b2 = view.getUint8(start + index + 2);
        const cp = ((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F);
        chars.push(String.fromCharCode(cp));
        index += 3;
      } else if ((b0 & 0xF8) === 0xF0 && index + 3 < byteLength) {
        const b1 = view.getUint8(start + index + 1);
        const b2 = view.getUint8(start + index + 2);
        const b3 = view.getUint8(start + index + 3);
        const cp = (((b0 & 0x07) << 18) | ((b1 & 0x3F) << 12) | ((b2 & 0x3F) << 6) | (b3 & 0x3F)) - 0x10000;
        chars.push(String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF)));
        index += 4;
      } else {
        chars.push('\uFFFD');
        index += 1;
      }
    }
    return chars.join('');
  }

  static findEocd(view: DataView, length: number): number {
    const limit = Math.max(0, length - LexiZipPolicy.MAX_COMMENT - 22);
    for (let offset = length - 22; offset >= limit; offset--) {
      if (view.getUint32(offset, true) === LexiZipPolicy.EOCD_SIGNATURE) {
        const commentLength = view.getUint16(offset + 20, true);
        if (offset + 22 + commentLength === length) {
          return offset;
        }
      }
    }
    return -1;
  }

  static checkName(name: string, maxPathLength: number = LexiZipPolicy.DEFAULT_MAX_PATH_LENGTH): string {
    if (name.length === 0) { return '空文件名'; }
    if (name.length > maxPathLength) { return '文件名过长'; }
    if (name.startsWith('/')) { return '不允许绝对路径'; }
    if (name.includes('\\')) { return '不允许反斜杠路径'; }
    if (name.includes(':')) { return '不允许驱动器或 URI'; }
    if (/[\u0000-\u001f\u007f]/.test(name)) { return '文件名含控制字符'; }
    for (const part of name.split('/')) {
      if (part === '.' || part === '..') { return '包含路径穿越'; }
      if (part.length === 0) { return '包含空路径段'; }
    }
    return '';
  }

  /** Parses EOCD, Central Directory, and Local File Headers and checks entry-level security invariants. */
  static scanRaw(
    bytes: Uint8Array,
    maxBytes: number,
    maxEntries: number,
    maxPathLength: number = LexiZipPolicy.DEFAULT_MAX_PATH_LENGTH
  ): LexiZipScan {
    const scan = new LexiZipScan();
    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const length = bytes.byteLength;
    if (length < 22) {
      scan.problems.push('不是有效的 ZIP 文件');
      return scan;
    }
    const eocd = LexiZipPolicy.findEocd(view, length);
    if (eocd < 0) {
      scan.problems.push('未找到 ZIP 中央目录');
      return scan;
    }
    const diskEntries = view.getUint16(eocd + 8, true);
    const entryCount = view.getUint16(eocd + 10, true);
    const directorySize = view.getUint32(eocd + 12, true);
    const directoryOffset = view.getUint32(eocd + 16, true);
    if (diskEntries !== entryCount) {
      scan.problems.push('不支持分卷 ZIP 归档');
      return scan;
    }
    if (entryCount === 0) { scan.problems.push('插件包为空'); }
    if (entryCount > maxEntries) {
      scan.problems.push(`文件数量超过上限（${maxEntries}）`);
      return scan;
    }
    if (directoryOffset + directorySize > eocd) {
      scan.problems.push('中央目录越界');
      return scan;
    }
    if (directorySize > maxBytes) {
      scan.problems.push('目录体积异常');
      return scan;
    }

    let cursor = directoryOffset;
    for (let index = 0; index < entryCount; index++) {
      if (cursor + 46 > directoryOffset + directorySize ||
        view.getUint32(cursor, true) !== LexiZipPolicy.CENTRAL_SIGNATURE) {
        scan.problems.push('中央目录条目损坏');
        return scan;
      }
      const method = view.getUint16(cursor + 10, true);
      const compressedSize = view.getUint32(cursor + 20, true);
      const uncompressedSize = view.getUint32(cursor + 24, true);
      const nameLength = view.getUint16(cursor + 28, true);
      const extraLength = view.getUint16(cursor + 30, true);
      const commentLength = view.getUint16(cursor + 32, true);
      const externalAttributes = view.getUint32(cursor + 38, true);
      const localHeaderOffset = view.getUint32(cursor + 42, true);
      if (nameLength === 0 || cursor + 46 + nameLength + extraLength + commentLength > directoryOffset + directorySize) {
        scan.problems.push('条目名越界');
        return scan;
      }
      const name = LexiZipPolicy.decodeUtf8(view, cursor + 46, nameLength);
      if (compressedSize === LexiZipPolicy.ZIP64_SENTINEL || uncompressedSize === LexiZipPolicy.ZIP64_SENTINEL ||
        localHeaderOffset === LexiZipPolicy.ZIP64_SENTINEL) {
        scan.problems.push(`不支持 ZIP64 标记：${name}`);
        return scan;
      }
      if (localHeaderOffset + 30 > directoryOffset ||
        view.getUint32(localHeaderOffset, true) !== LexiZipPolicy.LOCAL_SIGNATURE) {
        scan.problems.push(`ZIP 本地文件头损坏：${name}`);
        return scan;
      }
      const lfhMethod = view.getUint16(localHeaderOffset + 8, true);
      const lfhNameLength = view.getUint16(localHeaderOffset + 26, true);
      const lfhExtraLength = view.getUint16(localHeaderOffset + 28, true);
      if (localHeaderOffset + 30 + lfhNameLength > directoryOffset) {
        scan.problems.push(`ZIP 本地文件名越界：${name}`);
        return scan;
      }
      const lfhName = LexiZipPolicy.decodeUtf8(view, localHeaderOffset + 30, lfhNameLength);
      if (lfhName !== name || lfhMethod !== method) {
        scan.problems.push(`ZIP 目录条目与本地头不一致：${name}`);
        return scan;
      }
      if (localHeaderOffset + 30 + lfhNameLength + lfhExtraLength + compressedSize > directoryOffset) {
        scan.problems.push(`ZIP 条目载荷越界：${name}`);
        return scan;
      }
      if (uncompressedSize > 1024 * 1024 && compressedSize > 0 &&
        (uncompressedSize / compressedSize) > LexiZipPolicy.MAX_BOMB_RATIO) {
        scan.problems.push(`ZIP 压缩比异常：${name}`);
        return scan;
      }
      const entry = new LexiZipEntry();
      entry.name = name;
      entry.method = method;
      entry.compressedSize = compressedSize;
      entry.uncompressedSize = uncompressedSize;
      entry.localHeaderOffset = localHeaderOffset;
      entry.isDirectory = name.endsWith('/');
      const mode = externalAttributes >>> 16;
      entry.isSymlink = (mode & 0xF000) === 0xA000;
      scan.entries.push(entry);
      scan.totalUncompressed += uncompressedSize;
      cursor += 46 + nameLength + extraLength + commentLength;
    }

    if (scan.entries.length === 0) { scan.problems.push('压缩包没有文件'); }
    if (scan.totalUncompressed > maxBytes) {
      scan.problems.push(`解压后体积超过上限（${maxBytes} 字节）`);
    }
    const seen: Set<string> = new Set<string>();
    for (const entry of scan.entries) {
      const name = entry.name.replace(/\/+$/, '');
      const issue = LexiZipPolicy.checkName(name, maxPathLength);
      if (issue.length > 0) {
        scan.problems.push(`${entry.name}: ${issue}`);
        continue;
      }
      const key = name.toLowerCase();
      if (seen.has(key)) { scan.problems.push(`重复路径：${entry.name}`); }
      seen.add(key);
      if (entry.isSymlink) { scan.problems.push(`不允许符号链接：${entry.name}`); }
      if (entry.method !== 0 && entry.method !== 8) {
        scan.problems.push(`不支持的压缩方式 ${entry.method}：${entry.name}`);
      }
      if (entry.uncompressedSize > 0 && entry.compressedSize === 0) {
        scan.problems.push(`压缩体积异常：${entry.name}`);
      }
    }
    scan.ok = scan.problems.length === 0;
    return scan;
  }

  static scanWorkspaceZip(
    bytes: Uint8Array,
    maxBytes: number = 128 * 1024 * 1024,
    maxEntries: number = 5000
  ): LexiZipScan {
    return LexiZipPolicy.scanRaw(bytes, maxBytes, maxEntries, 512);
  }
}
