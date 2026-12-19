import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { formBindingData, formProvider } from '@kit.FormKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { NoteItem } from './LexiModels';
import { LexiFolderPolicy } from './LexiFolderPolicy';
import { LexiFormBinding, LexiFormData, LexiFormSnapshot } from './LexiFormData';
import { LexiStorageLock } from './LexiStorageLock';

class LexiResolvedCover {
  path: string = '';
  root: string = '';
}

class LexiFormBindingHandle {
  binding: LexiFormBinding;
  file: fs.File | undefined;

  constructor(binding: LexiFormBinding, file: fs.File | undefined = undefined) {
    this.binding = binding;
    this.file = file;
  }

  close(): void {
    const opened = this.file;
    this.file = undefined;
    if (!opened) { return; }
    try { fs.closeSync(opened); } catch {}
  }
}

// The app and native extensions share one atomic snapshot. The same OS lock as
// storage serializes preference flushes; native host calls run after releasing it.
export class LexiFormService {
  private static readonly preferenceName: string = 'lexinote_form_snapshot_v1';
  private static readonly imageKey: string = 'lexi_card_image';
  private static readonly maxSyncFiles: number = 4;
  private static pending: Promise<void> = Promise.resolve();
  private static syncFiles: fs.File[] = [];

  static releaseSyncImages(): void {
    while (LexiFormService.syncFiles.length > 0) {
      const file = LexiFormService.syncFiles.shift();
      if (file) { try { fs.closeSync(file); } catch {} }
    }
  }

  private static retainSyncFile(file: fs.File): void {
    LexiFormService.syncFiles.push(file);
    while (LexiFormService.syncFiles.length > LexiFormService.maxSyncFiles) {
      const oldest = LexiFormService.syncFiles.shift();
      if (oldest) { try { fs.closeSync(oldest); } catch {} }
    }
  }

  private static decodePath(raw: string): string {
    try { return decodeURIComponent(raw); } catch { return ''; }
  }

  private static normalizeAbsolute(path: string): string {
    const parts = path.split('/');
    const normalized: string[] = [];
    for (const part of parts) {
      if (!part || part === '.') { continue; }
      if (part === '..') { normalized.pop(); continue; }
      normalized.push(part);
    }
    return `/${normalized.join('/')}`;
  }

  private static resolveImage(source: string, base: string, vaultId: string, filesDir: string): LexiResolvedCover | undefined {
    const stripped = source.split(/[?#]/)[0].trim();
    if (!stripped || stripped.startsWith('/') || stripped.includes('\\') || /[\u0000-\u001f]/.test(stripped) ||
      /^[A-Za-z][A-Za-z0-9+.-]*:/.test(stripped)) {
      return undefined;
    }
    const decodedSource = LexiFormService.decodePath(stripped);
    if (!decodedSource || decodedSource.startsWith('/') || decodedSource.includes('\\') || /[\u0000-\u001f]/.test(decodedSource)) {
      return undefined;
    }
    if (!base) { return undefined; }
    let rawBase = base.trim();
    if (rawBase.startsWith('file://')) { rawBase = LexiFormService.decodePath(rawBase.substring(7)); }
    if (!rawBase.startsWith('/')) { return undefined; }
    const normalizedBase = LexiFormService.normalizeAbsolute(rawBase);
    const lastSlash = normalizedBase.lastIndexOf('/');
    if (lastSlash <= 0) { return undefined; }
    const baseDir = normalizedBase.substring(0, lastSlash);
    const resolved = LexiFormService.normalizeAbsolute(`${baseDir}/${decodedSource}`);

    const filesRoot = filesDir ? LexiFormService.normalizeAbsolute(filesDir) : '';
    const vaultRoot = filesRoot && vaultId ? `${filesRoot}/vaults/${vaultId}` : '';
    if (vaultRoot && LexiFolderPolicy.within(vaultRoot, normalizedBase)) {
      if (!LexiFolderPolicy.within(vaultRoot, resolved)) { return undefined; }
      const result = new LexiResolvedCover();
      result.path = resolved; result.root = vaultRoot;
      return result;
    }
    if (filesRoot && LexiFolderPolicy.within(filesRoot, normalizedBase)) {
      return undefined;
    }
    // External user-authorized folders: permit same-folder or single-parent (e.g. ../attachments)
    // relative links while blocking traversal into app sandbox or system roots.
    const parentSlash = baseDir.lastIndexOf('/');
    const externalRoot = parentSlash > 0 ? baseDir.substring(0, parentSlash) : baseDir;
    const upSteps = decodedSource.split('/').filter((part: string): boolean => part === '..').length;
    if (upSteps > 1 || !LexiFolderPolicy.within(externalRoot, resolved) ||
      (filesRoot && LexiFolderPolicy.within(filesRoot, resolved))) {
      return undefined;
    }
    const result = new LexiResolvedCover();
    result.path = resolved; result.root = externalRoot;
    return result;
  }

  private static hasSymlink(root: string, target: string): boolean {
    try {
      const base = root.replace(/\/+$/, '');
      if (base && target.startsWith(`${base}/`)) {
        let current = base;
        for (const part of target.substring(base.length + 1).split('/')) {
          if (!part) { continue; }
          current = `${current}/${part}`;
          if (fs.lstatSync(current).isSymbolicLink()) { return true; }
        }
        return false;
      }
      return fs.lstatSync(target).isSymbolicLink();
    } catch {
      return true;
    }
  }

  private static fingerprint(source: string, size: number, mtime: number): string {
    const input = `${source}|${size}|${mtime}`;
    let hash = 2166136261;
    for (let index = 0; index < input.length; index++) {
      hash ^= input.charCodeAt(index);
      hash = Math.imul(hash, 16777619) >>> 0;
    }
    return hash.toString(16).padStart(8, '0');
  }

  private static cleanupCovers(dir: string, keepName: string): void {
    try {
      if (!fs.accessSync(dir)) { return; }
      for (const name of fs.listFileSync(dir)) {
        if (name === keepName) { continue; }
        if (!name.startsWith('cover-') && !name.startsWith('card-cover')) { continue; }
        try { fs.unlinkSync(`${dir}/${name}`); } catch {}
      }
    } catch {}
  }

  /** Copies a verified note image into the app sandbox so the card extension can open a stable local file. */
  private static stageImage(context: common.Context, snapshot: LexiFormSnapshot): void {
    const dir = `${context.filesDir}/lexiform`;
    const resolved = LexiFormService.resolveImage(snapshot.imagePath, snapshot.imageBase, snapshot.vaultId, context.filesDir);
    snapshot.imageBase = '';
    if (!resolved) {
      snapshot.imagePath = ''; snapshot.imageAlt = '';
      LexiFormService.cleanupCovers(dir, '');
      return;
    }
    const source = resolved.path;
    try {
      if (!fs.accessSync(source) || LexiFormService.hasSymlink(resolved.root, source)) {
        snapshot.imagePath = ''; snapshot.imageAlt = '';
        LexiFormService.cleanupCovers(dir, '');
        return;
      }
      const stat = fs.statSync(source);
      if (!stat.isFile() || stat.size <= 0 || stat.size > 4 * 1024 * 1024) {
        snapshot.imagePath = ''; snapshot.imageAlt = '';
        LexiFormService.cleanupCovers(dir, '');
        return;
      }
      const dot = source.lastIndexOf('.');
      const extension = dot >= 0 ? source.substring(dot).toLowerCase() : '';
      if (!['.png', '.jpg', '.jpeg', '.webp', '.bmp', '.gif'].includes(extension)) {
        snapshot.imagePath = ''; snapshot.imageAlt = '';
        LexiFormService.cleanupCovers(dir, '');
        return;
      }
      if (!fs.accessSync(dir)) { fs.mkdirSync(dir, true); }
      const fileName = `cover-${LexiFormService.fingerprint(source, stat.size, stat.mtime)}${extension}`;
      const target = `${dir}/${fileName}`;
      let needsCopy = true;
      if (target === source) {
        needsCopy = false;
      } else {
        try {
          const targetStat = fs.statSync(target);
          needsCopy = !targetStat.isFile() || targetStat.size !== stat.size;
        } catch {}
      }
      if (needsCopy) {
        try { fs.copyFileSync(source, target); }
        catch {
          snapshot.imagePath = ''; snapshot.imageAlt = '';
          return;
        }
      }
      LexiFormService.cleanupCovers(dir, fileName);
      snapshot.imagePath = target;
    } catch {
      snapshot.imagePath = ''; snapshot.imageAlt = '';
    }
  }

  private static openBinding(context: common.Context): LexiFormBindingHandle {
    let snapshot = new LexiFormSnapshot();
    try {
      const appContext = context.getApplicationContext();
      preferences.removePreferencesFromCacheSync(appContext, LexiFormService.preferenceName);
      const store = preferences.getPreferencesSync(appContext, { name: LexiFormService.preferenceName });
      const raw = store.getSync('snapshot', '') as string;
      if (raw) { snapshot = LexiFormData.decode(raw); }
    } catch {
      hilog.warn(0x1050, 'LexiForm', 'No readable desktop snapshot; open the app to synchronize');
      snapshot = new LexiFormSnapshot();
    }
    const binding = LexiFormData.binding(snapshot);
    const coverDir = `${context.filesDir}/lexiform`;
    if (!binding.reviewNoteId || !snapshot.imagePath || !LexiFolderPolicy.within(coverDir, snapshot.imagePath)) {
      return new LexiFormBindingHandle(binding, undefined);
    }
    if (!fs.accessSync(snapshot.imagePath) || LexiFormService.hasSymlink(coverDir, snapshot.imagePath)) {
      return new LexiFormBindingHandle(binding, undefined);
    }
    try {
      const file = fs.openSync(snapshot.imagePath, fs.OpenMode.READ_ONLY);
      const images: Record<string, number> = {};
      images[LexiFormService.imageKey] = file.fd;
      binding.formImages = images;
      binding.reviewImageKey = LexiFormService.imageKey;
      return new LexiFormBindingHandle(binding, file);
    } catch {
      binding.formImages = {};
      binding.reviewImageKey = '';
      return new LexiFormBindingHandle(binding, undefined);
    }
  }

  static bindingData(data: LexiFormBinding): formBindingData.FormBindingData {
    return formBindingData.createFormBindingData(data);
  }

  static async sync(context: common.Context, notes: NoteItem[], vaultId: string): Promise<void> {
    const snapshot = LexiFormData.build(notes, vaultId);
    const operation = LexiFormService.pending.then(async (): Promise<void> => {
      await LexiStorageLock.run<void>(context, async (): Promise<void> => {
        const appContext = context.getApplicationContext();
        preferences.removePreferencesFromCacheSync(appContext, LexiFormService.preferenceName);
        const store = await preferences.getPreferences(appContext, LexiFormService.preferenceName);
        const previous = await store.get('snapshot', '') as string;
        if (previous) {
          try { if (LexiFormData.decode(previous).updatedAt > snapshot.updatedAt) { return; } } catch {}
        }
        LexiFormService.stageImage(context, snapshot);
        await store.put('snapshot', JSON.stringify(snapshot)); await store.flush();
      });
      if (!canIUse('SystemCapability.Ability.Form')) { return; }
      try {
        const forms = await formProvider.getPublishedRunningFormInfos();
        for (const info of forms) {
          if (info.abilityName !== 'LexiFormAbility') { continue; }
          try { await LexiFormService.update(context, info.formId); }
          catch { hilog.warn(0x1050, 'LexiForm', 'A desktop card could not be refreshed'); }
        }
      } catch { hilog.warn(0x1050, 'LexiForm', 'Desktop cards will read the saved snapshot when updated'); }
    });
    LexiFormService.pending = operation.catch((): void => {}); await operation;
  }

  static read(context: common.Context): LexiFormBinding {
    const handle = LexiFormService.openBinding(context);
    if (handle.file) { LexiFormService.retainSyncFile(handle.file); }
    return handle.binding;
  }

  static async update(context: common.Context, formId: string, message: string = ''): Promise<void> {
    const handle = LexiFormService.openBinding(context);
    try {
      if (message) { handle.binding.taskStatus = message; }
      await formProvider.updateForm(formId, LexiFormService.bindingData(handle.binding));
    } finally {
      handle.close();
    }
  }
}
