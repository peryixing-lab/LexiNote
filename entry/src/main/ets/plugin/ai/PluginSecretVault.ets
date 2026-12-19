import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';

const ALIAS_PREFIX: string = 'lexinote.plugin.secret:';
const ASSET_NOT_FOUND: number = 24000002;
const MAX_SECRET_BYTES: number = 1024;

export class PluginSecretLookup {
  available: boolean = false;
  found: boolean = false;
  value: string = '';
}

/**
 * Hardware-backed secret storage using HarmonyOS Asset Store Kit (`@kit.AssetStoreKit`).
 *
 * Each plugin API key is stored under its own alias with `DEVICE_FIRST_UNLOCKED`
 * accessibility and `SyncType.NEVER`, keeping credentials encrypted at rest by TEE/HUKS
 * rather than in plaintext Preferences. When the Asset service is unavailable on a given
 * environment, callers observe `available === false` and fall back gracefully.
 */
export class PluginSecretVault {
  static isAvailable(): boolean {
    try {
      return canIUse('SystemCapability.Security.Asset');
    } catch (_error) {
      return false;
    }
  }

  private static aliasBytes(slotKey: string): Uint8Array {
    return new util.TextEncoder().encodeInto(`${ALIAS_PREFIX}${slotKey}`);
  }

  private static encodeUtf8(text: string): Uint8Array {
    return new util.TextEncoder().encodeInto(text);
  }

  private static decodeUtf8(bytes: Uint8Array): string {
    return new util.TextDecoder('utf-8').decodeToString(bytes);
  }

  private static errorCode(error: Object | undefined): number {
    if (!error || typeof error !== 'object') { return 0; }
    const code = (error as BusinessError).code;
    return typeof code === 'number' ? code : 0;
  }

  static get(slotKey: string): PluginSecretLookup {
    const result = new PluginSecretLookup();
    if (!slotKey || !PluginSecretVault.isAvailable()) {
      return result;
    }
    try {
      const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      query.set(asset.Tag.ALIAS, PluginSecretVault.aliasBytes(slotKey));
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const list = asset.querySync(query);
      result.available = true;
      if (Array.isArray(list) && list.length > 0) {
        const rawSecret = list[0].get(asset.Tag.SECRET);
        if (rawSecret instanceof Uint8Array) {
          result.found = true;
          result.value = PluginSecretVault.decodeUtf8(rawSecret);
        }
      }
      return result;
    } catch (error) {
      const code = PluginSecretVault.errorCode(error as Object);
      if (code === ASSET_NOT_FOUND) {
        result.available = true;
        result.found = false;
        return result;
      }
      result.available = false;
      return result;
    }
  }

  static set(slotKey: string, value: string): boolean {
    if (!slotKey || !value || !PluginSecretVault.isAvailable()) {
      return false;
    }
    const secretBytes = PluginSecretVault.encodeUtf8(value);
    if (secretBytes.byteLength === 0 || secretBytes.byteLength > MAX_SECRET_BYTES) {
      return false;
    }
    try {
      const attr: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      attr.set(asset.Tag.ALIAS, PluginSecretVault.aliasBytes(slotKey));
      attr.set(asset.Tag.SECRET, secretBytes);
      attr.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
      attr.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
      attr.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
      asset.addSync(attr);
      return true;
    } catch (_error) {
      return false;
    }
  }

  static remove(slotKey: string): boolean {
    if (!slotKey || !PluginSecretVault.isAvailable()) {
      return false;
    }
    try {
      const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      query.set(asset.Tag.ALIAS, PluginSecretVault.aliasBytes(slotKey));
      asset.removeSync(query);
      return true;
    } catch (error) {
      return PluginSecretVault.errorCode(error as Object) === ASSET_NOT_FOUND;
    }
  }
}
