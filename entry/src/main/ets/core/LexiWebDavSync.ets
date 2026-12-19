import { common } from '@kit.AbilityKit';
import { http } from '@kit.NetworkKit';
import { CanvasBoard, CanvasCard, CanvasEdge, LexiProject, MindMapDoc, MindMapNode, NoteItem } from './LexiModels';
import { LexiStorageService } from './LexiStorageService';
import { PluginSecretVault } from '../plugin/ai/PluginSecretVault';
import {
  LexiWebDavCrypto,
  LexiWebDavE2eeMeta,
  WEBDAV_E2EE_MANIFEST_AAD
} from './LexiWebDavCrypto';

const CONFIG_SETTING_KEY: string = 'webdav.sync.config.v1';
const BASELINE_PREFIX: string = 'webdav.sync.baseline.v1:';
const PASSWORD_SECRET_SLOT: string = 'webdav.sync.password';
const PASSPHRASE_SECRET_SLOT: string = 'webdav.sync.e2eePassphrase';
const REMOTE_E2EE_FILE: string = 'lexinote-sync-e2ee.json';
const REMOTE_MANIFEST_PLAIN: string = 'lexinote-sync-manifest.json';
const REMOTE_MANIFEST_ENC: string = 'lexinote-sync-manifest.enc';

export class LexiWebDavConfig {
  url: string = '';
  username: string = '';
  enabled: boolean = false;
  e2eeEnabled: boolean = false;
  hasPassword: boolean = false;
  hasPassphrase: boolean = false;
  lastSyncAt: number = 0;
  lastStatus: string = '';
}

export class LexiWebDavTestResult {
  ok: boolean = false;
  statusCode: number = 0;
  message: string = '';
}

export class LexiWebDavConflictRecord {
  syncKey: string = '';
  title: string = '';
  conflictNoteId: string = '';
  conflictTitle: string = '';
}

export class LexiWebDavSyncReport {
  ok: boolean = false;
  uploaded: number = 0;
  downloaded: number = 0;
  deletedLocal: number = 0;
  deletedRemote: number = 0;
  conflicts: LexiWebDavConflictRecord[] = [];
  e2eeActive: boolean = false;
  message: string = '';
  syncedAt: number = 0;
}

class ManifestEntry {
  kind: string = 'note';
  id: string = '';
  title: string = '';
  folder: string = '';
  blobName: string = '';
  sha256: string = '';
  updatedAt: number = 0;
  deleted: boolean = false;
}

class SyncManifest {
  version: number = 1;
  updatedAt: number = 0;
  device: string = 'harmonyos';
  entries: Record<string, ManifestEntry> = {};
}

class BaselineEntry {
  sha256: string = '';
  updatedAt: number = 0;
  deleted: boolean = false;
  localId: string = '';
}

class LocalItemSnapshot {
  syncKey: string = '';
  kind: string = 'note';
  id: string = '';
  title: string = '';
  folder: string = '';
  blobName: string = '';
  payloadJson: string = '';
  sha256: string = '';
  updatedAt: number = 0;
}

class HttpReply {
  code: number = 0;
  body: string = '';
}

/**
 * Cross-platform WebDAV 3-way synchronization engine with optional PBKDF2 + AES-256-GCM E2EE.
 *
 * Wire compatible with `LexiNote-macOS/Sources/LexiNoteMac/Core/WebDavSyncService.swift`.
 * Secrets are stored in hardware-backed `PluginSecretVault` (`@kit.AssetStoreKit`) and never
 * placed in plaintext settings or sync manifests.
 */
export class LexiWebDavSync {
  static isPrivateOrLoopbackHost(host: string): boolean {
    const h = host.toLowerCase();
    if (h === 'localhost' || h === '127.0.0.1' || h === '::1' || h === '[::1]') { return true; }
    const parts = h.split('.');
    if (parts.length !== 4 || parts.some((part: string): boolean =>
      !/^(0|[1-9][0-9]{0,2})$/.test(part) || Number(part) > 255)) { return false; }
    const second = Number(parts[1]);
    return parts[0] === '10' || (parts[0] === '192' && second === 168) ||
      (parts[0] === '172' && second >= 16 && second <= 31);
  }

  static normalizeUrl(raw: string): string {
    const trimmed = raw.trim();
    if (trimmed.length === 0) {
      throw new Error('请填写 WebDAV 目录地址');
    }
    const match = trimmed.match(/^(https?):\/\/([^\/?#]+)(\/[^?#]*)?$/i);
    if (!match) {
      throw new Error('WebDAV 地址格式无效，请使用完整的 https:// 或局域网 http:// URL');
    }
    const scheme = match[1].toLowerCase();
    const authority = match[2];
    if (authority.includes('@') || /[\\\s]/.test(authority)) { throw new Error('WebDAV 地址不能包含凭据或空白字符'); }
    const host = authority.startsWith('[') ? authority.slice(0, authority.indexOf(']') + 1) : authority.split(':')[0];
    if (scheme === 'http' && !LexiWebDavSync.isPrivateOrLoopbackHost(host)) {
      throw new Error('公网 WebDAV 地址必须使用 HTTPS 协议（仅本机或局域网允许 HTTP）');
    }
    const pathPart = match[3] || '/';
    const normalizedPath = pathPart.endsWith('/') ? pathPart : `${pathPart}/`;
    return `${scheme}://${authority}${normalizedPath}`;
  }

  private static async readSecret(slot: string): Promise<string> {
    const lookup = PluginSecretVault.get(slot);
    if (lookup.available && lookup.found) {
      return lookup.value;
    }
    const fallback = await LexiStorageService.getPluginSecret(slot);
    if (fallback.length > 0 && lookup.available) {
      if (PluginSecretVault.set(slot, fallback)) {
        await LexiStorageService.deletePluginSecret(slot);
      }
    }
    return fallback;
  }

  private static async writeSecret(slot: string, value: string): Promise<void> {
    if (value.length === 0) {
      PluginSecretVault.remove(slot);
      await LexiStorageService.deletePluginSecret(slot);
      return;
    }
    if (PluginSecretVault.set(slot, value)) {
      await LexiStorageService.deletePluginSecret(slot);
    } else {
      await LexiStorageService.setPluginSecret(slot, value);
    }
  }

  static async loadConfig(): Promise<LexiWebDavConfig> {
    const cfg = new LexiWebDavConfig();
    try {
      const raw = await LexiStorageService.getSetting(CONFIG_SETTING_KEY, '');
      if (raw.length > 0) {
        const parsed = JSON.parse(raw) as Record<string, Object>;
        if (typeof parsed['url'] === 'string') { cfg.url = parsed['url'] as string; }
        if (typeof parsed['username'] === 'string') { cfg.username = parsed['username'] as string; }
        if (typeof parsed['enabled'] === 'boolean') { cfg.enabled = parsed['enabled'] as boolean; }
        if (typeof parsed['e2eeEnabled'] === 'boolean') { cfg.e2eeEnabled = parsed['e2eeEnabled'] as boolean; }
        if (typeof parsed['lastSyncAt'] === 'number') { cfg.lastSyncAt = parsed['lastSyncAt'] as number; }
        if (typeof parsed['lastStatus'] === 'string') { cfg.lastStatus = parsed['lastStatus'] as string; }
      }
    } catch (_error) {}
    cfg.hasPassword = (await LexiWebDavSync.readSecret(PASSWORD_SECRET_SLOT)).length > 0;
    cfg.hasPassphrase = (await LexiWebDavSync.readSecret(PASSPHRASE_SECRET_SLOT)).length > 0;
    return cfg;
  }

  static async saveConfig(
    url: string,
    username: string,
    password: string | undefined,
    e2eeEnabled: boolean,
    passphrase: string | undefined,
    enabled: boolean = true
  ): Promise<LexiWebDavConfig> {
    const cleanUrl = url.trim().length > 0 ? LexiWebDavSync.normalizeUrl(url) : '';
    const existing = await LexiWebDavSync.loadConfig();
    const changedAccount = existing.url !== cleanUrl || existing.username !== username.trim();
    if (changedAccount && cleanUrl && existing.hasPassword && password === undefined) {
      throw new Error('WebDAV 地址或用户名已更改，请重新输入应用密码');
    }
    existing.url = cleanUrl;
    existing.username = username.trim();
    existing.enabled = enabled && cleanUrl.length > 0;
    existing.e2eeEnabled = e2eeEnabled;
    if (changedAccount || password !== undefined) {
      await LexiWebDavSync.writeSecret(PASSWORD_SECRET_SLOT, password ?? '');
    }
    if (changedAccount || passphrase !== undefined) {
      await LexiWebDavSync.writeSecret(PASSPHRASE_SECRET_SLOT, passphrase ?? '');
    }
    const stored: Record<string, Object> = {
      'url': existing.url,
      'username': existing.username,
      'enabled': existing.enabled,
      'e2eeEnabled': existing.e2eeEnabled,
      'lastSyncAt': existing.lastSyncAt,
      'lastStatus': existing.lastStatus
    };
    await LexiStorageService.setSetting(CONFIG_SETTING_KEY, JSON.stringify(stored));
    return await LexiWebDavSync.loadConfig();
  }

  static async clearConfig(): Promise<void> {
    await LexiStorageService.deleteSetting(CONFIG_SETTING_KEY);
    await LexiWebDavSync.writeSecret(PASSWORD_SECRET_SLOT, '');
    await LexiWebDavSync.writeSecret(PASSPHRASE_SECRET_SLOT, '');
  }

  private static authHeaders(username: string, password: string, contentType: string = ''): Record<string, string> {
    const headers: Record<string, string> = {
      'User-Agent': 'LexiNote-HarmonyOS/2.1'
    };
    if (username.length > 0 || password.length > 0) {
      const token = LexiWebDavCrypto.encodeBase64(LexiWebDavCrypto.encodeUtf8(`${username}:${password}`));
      headers['Authorization'] = `Basic ${token}`;
    }
    if (contentType.length > 0) {
      headers['Content-Type'] = contentType;
    }
    return headers;
  }

  private static async sendHttp(
    url: string,
    method: http.RequestMethod,
    headers: Record<string, string>,
    body: string = ''
  ): Promise<HttpReply> {
    const client = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: method,
        header: headers,
        expectDataType: http.HttpDataType.STRING,
        connectTimeout: 20000,
        readTimeout: 45000,
        usingCache: false
      };
      if (body.length > 0 || method === http.RequestMethod.PUT || method === http.RequestMethod.POST) {
        options.extraData = body;
      }
      const res = await client.request(url, options);
      const reply = new HttpReply();
      reply.code = res.responseCode;
      reply.body = typeof res.result === 'string' ? res.result : (res.result !== undefined && res.result !== null ? JSON.stringify(res.result) : '');
      return reply;
    } finally {
      try { client.destroy(); } catch (_error) {}
    }
  }

  static async testConnection(url: string, username: string, passwordOverride?: string): Promise<LexiWebDavTestResult> {
    const result = new LexiWebDavTestResult();
    try {
      const baseUrl = LexiWebDavSync.normalizeUrl(url);
      const saved = await LexiWebDavSync.loadConfig();
      if (!passwordOverride && saved.hasPassword && (saved.url !== baseUrl || saved.username !== username.trim())) {
        throw new Error('WebDAV 地址或用户名已更改，请重新输入应用密码');
      }
      const sameAccount = saved.url === baseUrl && saved.username === username.trim();
      const password = passwordOverride || (sameAccount ? await LexiWebDavSync.readSecret(PASSWORD_SECRET_SLOT) : '');
      const headers = LexiWebDavSync.authHeaders(username.trim(), password);
      let reply = await LexiWebDavSync.sendHttp(baseUrl, http.RequestMethod.OPTIONS, headers);
      if (reply.code === 405 || reply.code === 501) {
        reply = await LexiWebDavSync.sendHttp(`${baseUrl}${REMOTE_MANIFEST_PLAIN}`, http.RequestMethod.GET, headers);
      }
      result.statusCode = reply.code;
      if ((reply.code >= 200 && reply.code < 300) || reply.code === 404) {
        result.ok = true;
        result.message = `连接成功（HTTP ${reply.code}）`;
      } else if (reply.code === 401 || reply.code === 403) {
        result.ok = false;
        result.message = `认证失败（HTTP ${reply.code}），请检查账号或应用密码`;
      } else {
        result.ok = false;
        result.message = `服务器返回 HTTP ${reply.code}`;
      }
      return result;
    } catch (error) {
      result.ok = false;
      result.message = (error as Error).message || '无法连接 WebDAV 服务器';
      return result;
    }
  }

  private static safeBlobName(syncKey: string): string {
    const safe = syncKey.replace(/[^A-Za-z0-9._-]/g, '_').slice(0, 80);
    return `lexinote-blob-${safe}.dat`;
  }

  private static itemAad(syncKey: string): string {
    return `lexinote-sync-v1:${syncKey}`;
  }

  private static parseManifest(raw: string): SyncManifest {
    const manifest = new SyncManifest();
    if (!raw || raw.trim().length === 0) { throw new Error('远端清单为空'); }
    const parsed = JSON.parse(raw) as Record<string, Object>;
    if (typeof parsed['version'] === 'number') { manifest.version = parsed['version'] as number; }
    if (typeof parsed['updatedAt'] === 'number') { manifest.updatedAt = parsed['updatedAt'] as number; }
    if (typeof parsed['device'] === 'string') { manifest.device = parsed['device'] as string; }
    const rawEntries = parsed['entries'] as Record<string, Object> | undefined;
    if (parsed['version'] !== 1 || !rawEntries || typeof rawEntries !== 'object' || Array.isArray(rawEntries)) {
      throw new Error('远端清单损坏或版本不支持');
    }
    const keys = Object.keys(rawEntries);
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i];
      const obj = rawEntries[k] as Record<string, Object>;
      if (!obj || typeof obj !== 'object') { throw new Error('远端清单条目损坏'); }
      const entry = new ManifestEntry();
      if (typeof obj['kind'] === 'string') { entry.kind = obj['kind'] as string; }
      if (typeof obj['id'] === 'string') { entry.id = obj['id'] as string; }
      if (typeof obj['title'] === 'string') { entry.title = obj['title'] as string; }
      if (typeof obj['folder'] === 'string') { entry.folder = obj['folder'] as string; }
      if (typeof obj['blobName'] === 'string') { entry.blobName = obj['blobName'] as string; }
      if (typeof obj['sha256'] === 'string') { entry.sha256 = obj['sha256'] as string; }
      if (typeof obj['updatedAt'] === 'number') { entry.updatedAt = obj['updatedAt'] as number; }
      entry.deleted = obj['deleted'] === true;
      const id = k.slice(entry.kind.length + 1);
      if (!['note', 'canvas', 'mindmap'].includes(entry.kind) || !k.startsWith(entry.kind + ':') ||
        !id || /[\\/]/.test(id) || typeof obj['deleted'] !== 'boolean' ||
        entry.blobName !== LexiWebDavSync.safeBlobName(k) ||
        (entry.deleted ? entry.sha256.length !== 0 : !/^[0-9a-f]{64}$/.test(entry.sha256))) {
        throw new Error('远端清单条目无效，已停止同步');
      }
      manifest.entries[k] = entry;
    }
    return manifest;
  }

  private static async loadBaseline(vaultId: string, baseUrl: string): Promise<Map<string, BaselineEntry>> {
    const map = new Map<string, BaselineEntry>();
    const key = `${BASELINE_PREFIX}${vaultId}:${LexiWebDavCrypto.sha256Hex(baseUrl).slice(0, 16)}`;
    try {
      const raw = await LexiStorageService.getRawValue(key, '');
      if (raw.length === 0) { return map; }
      const parsed = JSON.parse(raw) as Record<string, Object>;
      const keys = Object.keys(parsed);
      for (let i = 0; i < keys.length; i++) {
        const k = keys[i];
        const obj = parsed[k] as Record<string, Object>;
        if (!obj || typeof obj !== 'object') { continue; }
        const item = new BaselineEntry();
        if (typeof obj['sha256'] === 'string') { item.sha256 = obj['sha256'] as string; }
        if (typeof obj['updatedAt'] === 'number') { item.updatedAt = obj['updatedAt'] as number; }
        item.deleted = obj['deleted'] === true;
        if (typeof obj['localId'] === 'string') { item.localId = obj['localId'] as string; }
        map.set(k, item);
      }
    } catch (_error) {}
    return map;
  }

  private static async saveBaseline(vaultId: string, baseUrl: string, map: Map<string, BaselineEntry>): Promise<void> {
    const key = `${BASELINE_PREFIX}${vaultId}:${LexiWebDavCrypto.sha256Hex(baseUrl).slice(0, 16)}`;
    const out: Record<string, Object> = {};
    map.forEach((entry: BaselineEntry, k: string): void => {
      const row: Record<string, Object> = {
        'sha256': entry.sha256,
        'updatedAt': entry.updatedAt,
        'deleted': entry.deleted,
        'localId': entry.localId
      };
      out[k] = row;
    });
    await LexiStorageService.setRawValue(key, JSON.stringify(out));
  }

  // Match the macOS sorted-key wire format, omitting cached layout and empty optional strings.
  private static hashNode(n: MindMapNode): Record<string, Object> {
    const row: Record<string, Object> = { 'collapsed': !!n.collapsed, 'colorTag': n.colorTag || 'purple', 'id': n.id };
    if (n.note) { row['note'] = n.note; }
    if (n.noteRefId) { row['noteRefId'] = n.noteRefId; }
    if (n.noteRefTitle) { row['noteRefTitle'] = n.noteRefTitle; }
    row['order'] = n.order || 0;
    row['parentId'] = n.parentId || '';
    row['text'] = n.text;
    return row;
  }

  private static hashCard(c: CanvasCard): Record<string, Object> {
    const row: Record<string, Object> = { 'colorTag': c.colorTag || 'purple', 'content': c.content, 'id': c.id };
    if (c.noteRefId) { row['noteRefId'] = c.noteRefId; }
    if (c.noteRefTitle) { row['noteRefTitle'] = c.noteRefTitle; }
    row['title'] = c.title;
    row['x'] = c.x;
    row['y'] = c.y;
    return row;
  }

  private static async collectLocalSnapshots(vaultId: string, baseline: Map<string, BaselineEntry>): Promise<Map<string, LocalItemSnapshot>> {
    const map = new Map<string, LocalItemSnapshot>();
    const syncKeyByLocalId = new Map<string, string>();
    baseline.forEach((b: BaselineEntry, k: string): void => {
      if (b.localId.length > 0) { syncKeyByLocalId.set(k.split(':')[0] + ':' + b.localId, k); }
    });
    const projects = await LexiStorageService.getProjects(vaultId, false);
    const projectNameById = new Map<string, string>();
    for (let i = 0; i < projects.length; i++) {
      projectNameById.set(projects[i].id, projects[i].name);
    }
    const notes = await LexiStorageService.getNotes(vaultId, true);
    for (let i = 0; i < notes.length; i++) {
      const note = notes[i];
      if (note.trashedAt > 0) { continue; }
      if (note.sourceMissing) {
        if (syncKeyByLocalId.has('note:' + note.id)) { throw new Error('笔记源文件暂不可用，已停止同步'); }
        continue;
      }
      const folder = projectNameById.get(note.projectId) ?? '';
      const mappedKey = syncKeyByLocalId.get('note:' + note.id) ?? `note:${note.id}`;
      const remoteId = mappedKey.startsWith('note:') ? mappedKey.slice(5) : note.id;
      const payloadObj: Record<string, Object> = {
        'kind': 'note',
        'id': remoteId,
        'title': note.title,
        'folder': folder,
        'tags': note.tags.slice(),
        'content': note.content,
        'updatedAt': note.updatedAt
      };
      const hashable: Record<string, Object> = {
        'content': note.content,
        'folder': folder === '笔记' ? '' : folder,
        'kind': 'note',
        'tags': note.tags.slice().sort(),
        'title': note.title
      };
      const snap = new LocalItemSnapshot();
      snap.syncKey = mappedKey;
      snap.kind = 'note';
      snap.id = note.id;
      snap.title = note.title;
      snap.folder = folder;
      snap.blobName = LexiWebDavSync.safeBlobName(snap.syncKey);
      snap.payloadJson = JSON.stringify(payloadObj);
      snap.sha256 = LexiWebDavCrypto.sha256Hex(JSON.stringify(hashable));
      snap.updatedAt = note.updatedAt;
      map.set(snap.syncKey, snap);
    }

    const maps = await LexiStorageService.getMindMaps(vaultId, true);
    for (let i = 0; i < maps.length; i++) {
      const doc = maps[i];
      if (doc.trashedAt > 0) { continue; }
      const folder = projectNameById.get(doc.projectId) ?? '';
      const mappedKey = syncKeyByLocalId.get('mindmap:' + doc.id) ?? 'mindmap:' + doc.id;
      const payloadObj: Record<string, Object> = {
        'kind': 'mindmap',
        'id': mappedKey.slice(8),
        'title': doc.title,
        'folder': folder,
        'layoutKind': doc.layoutKind,
        'rootNodeId': doc.rootNodeId,
        'nodes': doc.nodes,
        'updatedAt': doc.updatedAt
      };
      const hashable: Record<string, Object> = {
        'kind': 'mindmap',
        'layoutKind': doc.layoutKind,
        'nodes': doc.nodes.map((n: MindMapNode): Record<string, Object> => LexiWebDavSync.hashNode(n)),
        'title': doc.title
      };
      const snap = new LocalItemSnapshot();
      snap.syncKey = mappedKey;
      snap.kind = 'mindmap';
      snap.id = doc.id;
      snap.title = doc.title;
      snap.folder = folder;
      snap.blobName = LexiWebDavSync.safeBlobName(snap.syncKey);
      snap.payloadJson = JSON.stringify(payloadObj);
      snap.sha256 = LexiWebDavCrypto.sha256Hex(JSON.stringify(hashable));
      snap.updatedAt = doc.updatedAt;
      map.set(snap.syncKey, snap);
    }

    const boards = await LexiStorageService.getCanvases(vaultId, true);
    for (let i = 0; i < boards.length; i++) {
      const board = boards[i];
      const folder = projectNameById.get(board.projectId) ?? '';
      const mappedKey = syncKeyByLocalId.get('canvas:' + board.id) ?? 'canvas:' + board.id;
      const payloadObj: Record<string, Object> = {
        'kind': 'canvas',
        'id': mappedKey.slice(7),
        'title': board.title,
        'folder': folder,
        'cards': board.cards,
        'edges': board.edges,
        'updatedAt': board.updatedAt
      };
      const hashable: Record<string, Object> = {
        'cards': board.cards.map((c: CanvasCard): Record<string, Object> => LexiWebDavSync.hashCard(c)),
        'edges': board.edges.map((e: CanvasEdge): Record<string, Object> => {
          const edge: Record<string, Object> = { 'fromId': e.fromId, 'id': e.id, 'label': e.label, 'toId': e.toId };
          return edge;
        }),
        'kind': 'canvas',
        'title': board.title
      };
      const snap = new LocalItemSnapshot();
      snap.syncKey = mappedKey;
      snap.kind = 'canvas';
      snap.id = board.id;
      snap.title = board.title;
      snap.folder = folder;
      snap.blobName = LexiWebDavSync.safeBlobName(snap.syncKey);
      snap.payloadJson = JSON.stringify(payloadObj);
      snap.sha256 = LexiWebDavCrypto.sha256Hex(JSON.stringify(hashable));
      snap.updatedAt = board.updatedAt;
      map.set(snap.syncKey, snap);
    }
    return map;
  }

  private static async resolveOrCreateProjectId(context: common.Context, vaultId: string, folderName: string): Promise<string> {
    const clean = folderName.trim();
    if (clean.length === 0) { return ''; }
    const projects = await LexiStorageService.getProjects(vaultId, false);
    const existing = projects.find((p: LexiProject): boolean => p.name.trim() === clean);
    if (existing) { return existing.id; }
    try {
      const created = await LexiStorageService.createInternalProject(context, vaultId, clean);
      return created.id;
    } catch (_error) {
      return '';
    }
  }

  private static conflictStamp(now: number): string {
    const d = new Date(now);
    const pad = (v: number): string => v < 10 ? `0${v}` : `${v}`;
    return `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}-${pad(d.getHours())}${pad(d.getMinutes())}`;
  }

  private static async applyRemotePayload(
    context: common.Context,
    vaultId: string,
    payloadJson: string,
    syncKey: string,
    asConflictCopy: boolean,
    now: number,
    preferredLocalId: string = ''
  ): Promise<Record<string, Object>> {
    const obj = JSON.parse(payloadJson) as Record<string, Object>;
    const kind = typeof obj['kind'] === 'string' ? (obj['kind'] as string) : 'note';
    const id = typeof obj['id'] === 'string' ? (obj['id'] as string) : '';
    const title = typeof obj['title'] === 'string' ? (obj['title'] as string) : '未命名';
    const folder = typeof obj['folder'] === 'string' ? (obj['folder'] as string) : '';
    if (kind + ':' + id !== syncKey || typeof obj['title'] !== 'string' ||
        (kind === 'note' && (typeof obj['content'] !== 'string' || !Array.isArray(obj['tags']))) ||
        (kind === 'mindmap' && !Array.isArray(obj['nodes'])) ||
        (kind === 'canvas' && (!Array.isArray(obj['cards']) || !Array.isArray(obj['edges'])))) {
      throw new Error('远端内容与清单不符，已停止同步');
    }
    const projectId = await LexiWebDavSync.resolveOrCreateProjectId(context, vaultId, folder);
    const out: Record<string, Object> = { 'localId': '' };

    if (kind === 'note') {
      const content = typeof obj['content'] === 'string' ? (obj['content'] as string) : '';
      const rawTags = Array.isArray(obj['tags']) ? (obj['tags'] as string[]) : [];
      if (asConflictCopy) {
        const copy = new NoteItem();
        copy.id = '';
        copy.vaultId = vaultId;
        copy.projectId = projectId;
        copy.title = `${title} (WebDAV冲突 ${LexiWebDavSync.conflictStamp(now)})`;
        copy.content = content;
        copy.tags = rawTags.filter((t: string): boolean => typeof t === 'string');
        copy.updatedAt = now;
        const saved = await LexiStorageService.saveNote(context, copy);
        const rec = new LexiWebDavConflictRecord();
        rec.syncKey = `note:${id}`;
        rec.title = title;
        rec.conflictNoteId = saved.id;
        rec.conflictTitle = saved.title;
        out['conflict'] = rec;
        return out;
      }
      const lookupId = preferredLocalId.length > 0 ? preferredLocalId : id;
      const existing = lookupId.length > 0 ? await LexiStorageService.getNoteById(lookupId) : undefined;
      const canReuse = existing !== undefined && existing.vaultId === vaultId;
      const idOccupiedElsewhere = existing !== undefined && existing.vaultId !== vaultId;
      const note = canReuse ? existing : new NoteItem();
      if (canReuse) {
        note.id = existing.id;
      } else if (id.length > 0 && !idOccupiedElsewhere) {
        note.id = id;
      } else {
        note.id = '';
      }
      note.vaultId = vaultId;
      note.projectId = projectId;
      note.title = title;
      note.content = content;
      note.tags = rawTags.filter((t: string): boolean => typeof t === 'string');
      note.trashedAt = 0;
      note.updatedAt = typeof obj['updatedAt'] === 'number' ? (obj['updatedAt'] as number) : now;
      const saved = await LexiStorageService.saveNote(context, note);
      out['localId'] = saved.id;
      return out;
    }

    if (kind === 'mindmap') {
      const doc = new MindMapDoc();
      const target = preferredLocalId || id;
      const existing = await LexiStorageService.getMindMapById(target);
      doc.id = asConflictCopy || (existing && existing.vaultId !== vaultId) ? '' : target;
      if (!asConflictCopy && existing && existing.vaultId === vaultId) {
        doc.createdAt = existing.createdAt;
      }
      doc.vaultId = vaultId;
      doc.projectId = projectId;
      doc.title = asConflictCopy ? `${title} (WebDAV冲突 ${LexiWebDavSync.conflictStamp(now)})` : title;
      doc.layoutKind = typeof obj['layoutKind'] === 'string' ? (obj['layoutKind'] as string) : 'right';
      doc.rootNodeId = typeof obj['rootNodeId'] === 'string' ? (obj['rootNodeId'] as string) : 'root';
      doc.nodes = obj['nodes'] as MindMapNode[];
      for (const node of doc.nodes) {
        node.note = node.note ?? '';
        node.noteRefId = node.noteRefId ?? '';
        node.noteRefTitle = node.noteRefTitle ?? '';
        node.offsetX = node.offsetX ?? 0;
        node.offsetY = node.offsetY ?? 0;
      }
      if (!doc.nodes.some((node: MindMapNode): boolean => node.id === doc.rootNodeId)) { throw new Error('导图根节点缺失'); }
      if (!asConflictCopy && existing && existing.vaultId === vaultId) { doc.favorite = existing.favorite; }
      doc.updatedAt = now;
      const savedMap = await LexiStorageService.saveMindMap(context, doc);
      out['localId'] = savedMap.id;
      if (asConflictCopy) {
        const rec = new LexiWebDavConflictRecord();
        rec.syncKey = `mindmap:${id}`;
        rec.title = title;
        rec.conflictNoteId = savedMap.id;
        rec.conflictTitle = savedMap.title;
        out['conflict'] = rec;
      }
      return out;
    }

    if (kind === 'canvas') {
      const board = new CanvasBoard();
      const target = preferredLocalId || id;
      const existing = await LexiStorageService.getCanvasById(target);
      board.id = asConflictCopy || (existing && existing.vaultId !== vaultId) ? '' : target;
      if (!asConflictCopy && existing && existing.vaultId === vaultId) {
        board.createdAt = existing.createdAt;
      }
      board.vaultId = vaultId;
      board.projectId = projectId;
      board.title = asConflictCopy ? `${title} (WebDAV冲突 ${LexiWebDavSync.conflictStamp(now)})` : title;
      board.cards = obj['cards'] as CanvasCard[];
      for (const card of board.cards) {
        card.noteRefId = card.noteRefId ?? '';
        card.noteRefTitle = card.noteRefTitle ?? '';
      }
      board.edges = Array.isArray(obj['edges']) ? (obj['edges'] as CanvasEdge[]) : [];
      board.updatedAt = now;
      const savedCanvas = await LexiStorageService.saveCanvas(context, board);
      out['localId'] = savedCanvas.id;
      if (asConflictCopy) {
        const rec = new LexiWebDavConflictRecord();
        rec.syncKey = `canvas:${id}`;
        rec.title = title;
        rec.conflictNoteId = savedCanvas.id;
        rec.conflictTitle = savedCanvas.title;
        out['conflict'] = rec;
      }
    }
    return out;
  }

  private static async updateSyncStatus(config: LexiWebDavConfig, statusText: string, now: number): Promise<void> {
    config.lastSyncAt = now;
    config.lastStatus = statusText;
    const stored: Record<string, Object> = {
      'url': config.url,
      'username': config.username,
      'enabled': config.enabled,
      'e2eeEnabled': config.e2eeEnabled,
      'lastSyncAt': config.lastSyncAt,
      'lastStatus': config.lastStatus
    };
    await LexiStorageService.setSetting(CONFIG_SETTING_KEY, JSON.stringify(stored));
  }

  static async syncVault(
    context: common.Context,
    vaultId: string,
    passwordOverride?: string,
    passphraseOverride?: string
  ): Promise<LexiWebDavSyncReport> {
    const report = new LexiWebDavSyncReport();
    const now = Date.now();
    const config = await LexiWebDavSync.loadConfig();
    try {
      const baseUrl = LexiWebDavSync.normalizeUrl(config.url);
      const password = passwordOverride !== undefined && passwordOverride.length > 0
        ? passwordOverride
        : await LexiWebDavSync.readSecret(PASSWORD_SECRET_SLOT);
      const auth = LexiWebDavSync.authHeaders(config.username, password);
      const authText = LexiWebDavSync.authHeaders(config.username, password, 'application/json; charset=utf-8');
      const authCipher = LexiWebDavSync.authHeaders(config.username, password, 'text/plain; charset=utf-8');

      const scope = baseUrl + '\n' + config.username + '\n' + String(config.e2eeEnabled);
      const baseline = await LexiWebDavSync.loadBaseline(vaultId, scope);
      const alternate = config.e2eeEnabled ? REMOTE_MANIFEST_PLAIN : REMOTE_MANIFEST_ENC;
      const other = await LexiWebDavSync.sendHttp(baseUrl + alternate, http.RequestMethod.GET, auth);
      if (other.code !== 404) {
        throw new Error('无法确认同步目录的加密模式，请使用原模式或新的空目录');
      }
      // 1. E2EE initialization & passphrase verification.
      let e2eeKey: Uint8Array | undefined = undefined;
      if (config.e2eeEnabled) {
        const passphrase = passphraseOverride !== undefined && passphraseOverride.length > 0
          ? passphraseOverride
          : await LexiWebDavSync.readSecret(PASSPHRASE_SECRET_SLOT);
        if (passphrase.length === 0) {
          throw new Error('已开启端到端加密（E2EE），请先设置加密口令');
        }
        const metaRes = await LexiWebDavSync.sendHttp(`${baseUrl}${REMOTE_E2EE_FILE}`, http.RequestMethod.GET, auth);
        if (metaRes.code === 404) {
          const encrypted = await LexiWebDavSync.sendHttp(baseUrl + REMOTE_MANIFEST_ENC, http.RequestMethod.GET, auth);
          if (baseline.size > 0 || encrypted.code !== 404) { throw new Error('远端加密元数据缺失，已停止同步'); }
          const freshMeta = LexiWebDavCrypto.createE2eeMetadata(passphrase);
          const putMeta = await LexiWebDavSync.sendHttp(
            `${baseUrl}${REMOTE_E2EE_FILE}`,
            http.RequestMethod.PUT,
            authText,
            JSON.stringify(freshMeta)
          );
          if (putMeta.code < 200 || putMeta.code >= 300) {
            throw new Error(`上传 E2EE 元数据失败（HTTP ${putMeta.code}）`);
          }
          e2eeKey = LexiWebDavCrypto.verifyAndDeriveKey(passphrase, freshMeta);
        } else if (metaRes.code >= 200 && metaRes.code < 300) {
          const parsedMeta = JSON.parse(metaRes.body) as LexiWebDavE2eeMeta;
          e2eeKey = LexiWebDavCrypto.verifyAndDeriveKey(passphrase, parsedMeta);
        } else {
          throw new Error(`读取远端 E2EE 元数据失败（HTTP ${metaRes.code}）`);
        }
        report.e2eeActive = true;
      }

      // 2. Fetch remote manifest (encrypted or plaintext).
      const manifestFile = e2eeKey ? REMOTE_MANIFEST_ENC : REMOTE_MANIFEST_PLAIN;
      const manifestRes = await LexiWebDavSync.sendHttp(`${baseUrl}${manifestFile}`, http.RequestMethod.GET, auth);
      let remoteManifest = new SyncManifest();
      if (manifestRes.code >= 200 && manifestRes.code < 300 && manifestRes.body.trim().length > 0) {
        const rawManifest = e2eeKey
          ? LexiWebDavCrypto.decryptText(manifestRes.body, e2eeKey, WEBDAV_E2EE_MANIFEST_AAD)
          : manifestRes.body;
        remoteManifest = LexiWebDavSync.parseManifest(rawManifest);
      } else if (manifestRes.code !== 404) {
        throw new Error(`读取远端清单失败（HTTP ${manifestRes.code}）`);
      }

      // 3. Collect local snapshots & load last synced baseline.
      baseline.forEach((entry: BaselineEntry, key: string): void => {
        if (!entry.deleted && !remoteManifest.entries[key]) { throw new Error('远端清单缺失或不完整，已保留本地数据'); }
      });
      await LexiStorageService.flushRegisteredDrafts();
      const localMap = await LexiWebDavSync.collectLocalSnapshots(vaultId, baseline);
      const allKeys = new Set<string>();
      localMap.forEach((_v: LocalItemSnapshot, k: string): void => { allKeys.add(k); });
      const remoteKeys = Object.keys(remoteManifest.entries);
      for (let i = 0; i < remoteKeys.length; i++) { allKeys.add(remoteKeys[i]); }
      baseline.forEach((_v: BaselineEntry, k: string): void => { allKeys.add(k); });

      const nextBaseline = new Map<string, BaselineEntry>();
      let remoteManifestDirty = false;

      const keyList = Array.from(allKeys);
      for (let i = 0; i < keyList.length; i++) {
        const syncKey = keyList[i];
        const local = localMap.get(syncKey);
        const remote = remoteManifest.entries[syncKey];
        const base = baseline.get(syncKey);

        const localHash = local ? local.sha256 : '';
        const remoteHash = remote && !remote.deleted ? remote.sha256 : '';
        const baseHash = base && !base.deleted ? base.sha256 : '';

        const localChanged = localHash !== baseHash;
        const remoteChanged = remoteHash !== baseHash;

        if (!localChanged && !remoteChanged) {
          if (base) { nextBaseline.set(syncKey, base); }
          continue;
        }

        if (localHash === remoteHash) {
          const synced = new BaselineEntry();
          synced.sha256 = localHash;
          synced.updatedAt = now;
          synced.deleted = localHash.length === 0;
          synced.localId = local ? local.id : (base ? base.localId : '');
          nextBaseline.set(syncKey, synced);
          continue;
        }

        // Case A: Local changed only -> push to WebDAV.
        if (localChanged && !remoteChanged) {
          if (local) {
            const wireBody = e2eeKey
              ? LexiWebDavCrypto.encryptText(local.payloadJson, e2eeKey, LexiWebDavSync.itemAad(syncKey))
              : local.payloadJson;
            const putRes = await LexiWebDavSync.sendHttp(
              `${baseUrl}${local.blobName}`,
              http.RequestMethod.PUT,
              e2eeKey ? authCipher : authText,
              wireBody
            );
            if (putRes.code < 200 || putRes.code >= 300) {
              throw new Error(`上传「${local.title}」失败（HTTP ${putRes.code}）`);
            }
            const entry = new ManifestEntry();
            entry.kind = local.kind;
            entry.id = syncKey.slice(local.kind.length + 1);
            entry.title = local.title;
            entry.folder = local.folder;
            entry.blobName = local.blobName;
            entry.sha256 = local.sha256;
            entry.updatedAt = local.updatedAt;
            entry.deleted = false;
            remoteManifest.entries[syncKey] = entry;
            remoteManifestDirty = true;
            report.uploaded += 1;

            const nextBase = new BaselineEntry();
            nextBase.sha256 = local.sha256;
            nextBase.updatedAt = now;
            nextBase.deleted = false;
            nextBase.localId = local.id;
            nextBaseline.set(syncKey, nextBase);
          } else if (remote && !remote.deleted) {
            const deletion = await LexiWebDavSync.sendHttp(baseUrl + remote.blobName, http.RequestMethod.DELETE, auth);
            if (deletion.code !== 404 && (deletion.code < 200 || deletion.code >= 300)) { throw new Error('远端删除失败'); }
            remote.deleted = true;
            remote.sha256 = '';
            remote.updatedAt = now;
            remoteManifestDirty = true;
            report.deletedRemote += 1;

            const nextBase = new BaselineEntry();
            nextBase.sha256 = '';
            nextBase.updatedAt = now;
            nextBase.deleted = true;
            nextBaseline.set(syncKey, nextBase);
          }
          continue;
        }

        // Case B: Remote changed only -> pull to local vault.
        if (!localChanged && remoteChanged) {
          if (remote && !remote.deleted) {
            const getRes = await LexiWebDavSync.sendHttp(`${baseUrl}${remote.blobName}`, http.RequestMethod.GET, auth);
            if (getRes.code < 200 || getRes.code >= 300) {
              throw new Error(`下载「${remote.title}」失败（HTTP ${getRes.code}）`);
            }
            const plainJson = e2eeKey
              ? LexiWebDavCrypto.decryptText(getRes.body, e2eeKey, LexiWebDavSync.itemAad(syncKey))
              : getRes.body;
            const applied = await LexiWebDavSync.applyRemotePayload(context, vaultId, plainJson, syncKey, false, now, base ? base.localId : '');
            report.downloaded += 1;

            const nextBase = new BaselineEntry();
            nextBase.sha256 = remote.sha256;
            nextBase.updatedAt = now;
            nextBase.deleted = false;
            nextBase.localId = typeof applied['localId'] === 'string' ? (applied['localId'] as string) : '';
            nextBaseline.set(syncKey, nextBase);
          } else if (remote && remote.deleted && local) {
            if (local.kind === 'note') {
              await LexiStorageService.setNoteTrash(context, local.id, true);
            } else if (local.kind === 'mindmap') {
              const doc = await LexiStorageService.getMindMapById(local.id);
              if (!doc || doc.vaultId !== vaultId) { throw new Error('未找到要移入回收站的导图'); }
              doc.trashedAt = now;
              await LexiStorageService.saveMindMap(context, doc);
            } else {
              throw new Error('远端已删除白板，已保留本地副本，请手动确认');
            }
            report.deletedLocal += 1;

            const nextBase = new BaselineEntry();
            nextBase.sha256 = '';
            nextBase.updatedAt = now;
            nextBase.deleted = true;
            nextBaseline.set(syncKey, nextBase);
          }
          continue;
        }

        // Case C: Both local and remote changed -> preserve local and save conflict copy!
        if (remote && !remote.deleted) {
          const getRes = await LexiWebDavSync.sendHttp(`${baseUrl}${remote.blobName}`, http.RequestMethod.GET, auth);
          if (getRes.code >= 200 && getRes.code < 300) {
            const plainJson = e2eeKey
              ? LexiWebDavCrypto.decryptText(getRes.body, e2eeKey, LexiWebDavSync.itemAad(syncKey))
              : getRes.body;
            const applied = await LexiWebDavSync.applyRemotePayload(context, vaultId, plainJson, syncKey, true, now);
            const conflict = applied['conflict'] as LexiWebDavConflictRecord | undefined;
            if (!conflict) { throw new Error('保存冲突副本失败'); }
            report.conflicts.push(conflict);
            // The incoming version is durable as a separate copy. Keep the original as a local edit.
            const captured = new BaselineEntry();
            captured.sha256 = remote.sha256;
            captured.updatedAt = now;
            captured.localId = local ? local.id : (base ? base.localId : '');
            nextBaseline.set(syncKey, captured);
          } else { throw new Error('读取冲突版本失败'); }
        } else {
          throw new Error('本地有修改但远端已删除，已保留本地版本，请手动确认');
        }
      }

      // 4. Upload updated manifest if dirty.
      if (remoteManifestDirty || manifestRes.code === 404) {
        remoteManifest.updatedAt = now;
        remoteManifest.device = 'harmonyos';
        const manifestJson = JSON.stringify(remoteManifest);
        const manifestBody = e2eeKey
          ? LexiWebDavCrypto.encryptText(manifestJson, e2eeKey, WEBDAV_E2EE_MANIFEST_AAD)
          : manifestJson;
        const putManifest = await LexiWebDavSync.sendHttp(
          `${baseUrl}${manifestFile}`,
          http.RequestMethod.PUT,
          e2eeKey ? authCipher : authText,
          manifestBody
        );
        if (putManifest.code < 200 || putManifest.code >= 300) {
          throw new Error(`保存远端同步清单失败（HTTP ${putManifest.code}）`);
        }
      }

      await LexiWebDavSync.saveBaseline(vaultId, scope, nextBaseline);
      report.ok = true;
      report.syncedAt = now;
      const summaryParts: string[] = [];
      summaryParts.push(`上传 ${report.uploaded}`);
      summaryParts.push(`下载 ${report.downloaded}`);
      if (report.deletedLocal > 0 || report.deletedRemote > 0) {
        summaryParts.push(`删除 ${report.deletedLocal + report.deletedRemote}`);
      }
      if (report.conflicts.length > 0) {
        summaryParts.push(`冲突副本 ${report.conflicts.length}`);
      }
      report.message = `${report.e2eeActive ? 'E2EE 加密' : '明文'}同步完成：${summaryParts.join(' · ')}`;
      await LexiWebDavSync.updateSyncStatus(config, report.message, now);
      return report;
    } catch (error) {
      report.ok = false;
      report.syncedAt = now;
      report.message = (error as Error).message || 'WebDAV 同步失败';
      await LexiWebDavSync.updateSyncStatus(config, `失败：${report.message}`, now).catch((): void => {});
      return report;
    }
  }
}
