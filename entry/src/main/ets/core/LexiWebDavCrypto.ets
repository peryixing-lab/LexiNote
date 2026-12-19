import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

export const WEBDAV_E2EE_PREFIX: string = 'LXE1:';
export const WEBDAV_E2EE_VERIFIER_TEXT: string = 'LEXINOTE-E2EE-V1-OK';
export const WEBDAV_E2EE_VERIFIER_AAD: string = 'lexinote-sync-verifier-v1';
export const WEBDAV_E2EE_MANIFEST_AAD: string = 'lexinote-sync-manifest-v1';
export const WEBDAV_PBKDF2_ITERATIONS: number = 100000;

export class LexiWebDavE2eeMeta {
  version: number = 1;
  kdf: string = 'PBKDF2-HMAC-SHA256';
  iterations: number = WEBDAV_PBKDF2_ITERATIONS;
  salt: string = '';
  verifier: string = '';
}

/**
 * Cross-platform E2EE cryptography for LexiSyncProtocol v1.
 *
 * Wire format (byte-identical with macOS CryptoKit + CommonCrypto):
 *  - Key derivation: PBKDF2-HMAC-SHA256 (100,000 iterations, 16-byte salt -> 32-byte key)
 *  - Authenticated encryption: AES-256-GCM (12-byte IV, UTF-8 AAD, 16-byte tag)
 *  - Wire envelope: `LXE1:` + Base64(iv12 || ciphertext || tag16)
 */
export class LexiWebDavCrypto {
  private static readonly base64: util.Base64Helper = new util.Base64Helper();

  static encodeUtf8(text: string): Uint8Array {
    return new util.TextEncoder().encodeInto(text);
  }

  static decodeUtf8(bytes: Uint8Array): string {
    if (bytes.byteLength === 0) { return ''; }
    return util.TextDecoder.create('utf-8', { ignoreBOM: true }).decodeToString(bytes);
  }

  static encodeBase64(bytes: Uint8Array): string {
    if (bytes.byteLength === 0) { return ''; }
    return LexiWebDavCrypto.base64.encodeToStringSync(bytes);
  }

  static decodeBase64(encoded: string): Uint8Array {
    const cleaned = encoded.trim();
    if (cleaned.length === 0) { return new Uint8Array(0); }
    return LexiWebDavCrypto.base64.decodeSync(cleaned);
  }

  static sha256Hex(text: string): string {
    const md = cryptoFramework.createMd('SHA256');
    const bytes = LexiWebDavCrypto.encodeUtf8(text);
    if (bytes.byteLength > 0) {
      md.updateSync({ data: bytes });
    }
    const digest = md.digestSync().data;
    let hex = '';
    for (let i = 0; i < digest.byteLength; i++) {
      const part = digest[i].toString(16);
      hex += part.length === 1 ? `0${part}` : part;
    }
    return hex;
  }

  static randomBytes(length: number): Uint8Array {
    const rand = cryptoFramework.createRandom();
    return rand.generateRandomSync(length).data;
  }

  static deriveKey(passphrase: string, salt: Uint8Array, iterations: number = WEBDAV_PBKDF2_ITERATIONS): Uint8Array {
    if (!passphrase || passphrase.length === 0) {
      throw new Error('E2EE 加密口令不能为空');
    }
    if (salt.byteLength < 8) {
      throw new Error('E2EE salt 长度非法');
    }
    const kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
    const spec: cryptoFramework.PBKDF2Spec = {
      algName: 'PBKDF2',
      password: LexiWebDavCrypto.encodeUtf8(passphrase),
      salt: salt,
      iterations: Math.max(10000, iterations),
      keySize: 32
    };
    return kdf.generateSecretSync(spec).data;
  }

  static encryptTextWithIv(plaintext: string, keyBytes: Uint8Array, aadText: string, ivBytes: Uint8Array): string {
    if (keyBytes.byteLength !== 32) {
      throw new Error('AES-256 密钥长度必须为 32 字节');
    }
    if (ivBytes.byteLength !== 12) {
      throw new Error('AES-GCM IV 长度必须为 12 字节');
    }
    const generator = cryptoFramework.createSymKeyGenerator('AES256');
    const symKey = generator.convertKeySync({ data: keyBytes });
    const cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
    const aadBytes = LexiWebDavCrypto.encodeUtf8(aadText);
    const params: cryptoFramework.GcmParamsSpec = {
      algName: 'GcmParamsSpec',
      iv: { data: ivBytes },
      aad: { data: aadBytes },
      authTag: { data: new Uint8Array(16) }
    };
    cipher.initSync(cryptoFramework.CryptoMode.ENCRYPT_MODE, symKey, params);
    const plainBytes = LexiWebDavCrypto.encodeUtf8(plaintext);
    const outBlob = plainBytes.byteLength > 0
      ? cipher.doFinalSync({ data: plainBytes })
      : cipher.doFinalSync(null);
    const cipherAndTag = outBlob && outBlob.data ? outBlob.data : new Uint8Array(0);
    if (cipherAndTag.byteLength < 16) {
      throw new Error('AES-GCM 加密输出缺少认证标签');
    }
    const combined = new Uint8Array(12 + cipherAndTag.byteLength);
    combined.set(ivBytes, 0);
    combined.set(cipherAndTag, 12);
    return `${WEBDAV_E2EE_PREFIX}${LexiWebDavCrypto.encodeBase64(combined)}`;
  }

  static encryptText(plaintext: string, keyBytes: Uint8Array, aadText: string): string {
    const iv = LexiWebDavCrypto.randomBytes(12);
    return LexiWebDavCrypto.encryptTextWithIv(plaintext, keyBytes, aadText, iv);
  }

  static decryptText(envelope: string, keyBytes: Uint8Array, aadText: string): string {
    if (keyBytes.byteLength !== 32) {
      throw new Error('AES-256 密钥长度必须为 32 字节');
    }
    const trimmed = envelope.trim();
    if (!trimmed.startsWith(WEBDAV_E2EE_PREFIX)) {
      throw new Error('数据不是合法的 LexiNote E2EE 密文格式');
    }
    const combined = LexiWebDavCrypto.decodeBase64(trimmed.slice(WEBDAV_E2EE_PREFIX.length));
    if (combined.byteLength < 28) {
      throw new Error('E2EE 密文长度损坏');
    }
    const ivBytes = combined.slice(0, 12);
    const tagStart = combined.byteLength - 16;
    const cipherBytes = combined.slice(12, tagStart);
    const tagBytes = combined.slice(tagStart);

    const generator = cryptoFramework.createSymKeyGenerator('AES256');
    const symKey = generator.convertKeySync({ data: keyBytes });
    const cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
    const aadBytes = LexiWebDavCrypto.encodeUtf8(aadText);
    const params: cryptoFramework.GcmParamsSpec = {
      algName: 'GcmParamsSpec',
      iv: { data: ivBytes },
      aad: { data: aadBytes },
      authTag: { data: tagBytes }
    };
    cipher.initSync(cryptoFramework.CryptoMode.DECRYPT_MODE, symKey, params);
    const outBlob = cipherBytes.byteLength > 0
      ? cipher.doFinalSync({ data: cipherBytes })
      : cipher.doFinalSync(null);
    const plainBytes = outBlob && outBlob.data ? outBlob.data : new Uint8Array(0);
    return LexiWebDavCrypto.decodeUtf8(plainBytes);
  }

  static createE2eeMetadata(passphrase: string): LexiWebDavE2eeMeta {
    const salt = LexiWebDavCrypto.randomBytes(16);
    const key = LexiWebDavCrypto.deriveKey(passphrase, salt, WEBDAV_PBKDF2_ITERATIONS);
    const meta = new LexiWebDavE2eeMeta();
    meta.version = 1;
    meta.kdf = 'PBKDF2-HMAC-SHA256';
    meta.iterations = WEBDAV_PBKDF2_ITERATIONS;
    meta.salt = LexiWebDavCrypto.encodeBase64(salt);
    meta.verifier = LexiWebDavCrypto.encryptText(WEBDAV_E2EE_VERIFIER_TEXT, key, WEBDAV_E2EE_VERIFIER_AAD);
    return meta;
  }

  static verifyAndDeriveKey(passphrase: string, meta: LexiWebDavE2eeMeta): Uint8Array {
    if (!meta || meta.version !== 1 || !meta.salt || !meta.verifier) {
      throw new Error('远端 E2EE 元数据损坏或版本不受支持');
    }
    const salt = LexiWebDavCrypto.decodeBase64(meta.salt);
    const key = LexiWebDavCrypto.deriveKey(passphrase, salt, meta.iterations || WEBDAV_PBKDF2_ITERATIONS);
    let decrypted = '';
    try {
      decrypted = LexiWebDavCrypto.decryptText(meta.verifier, key, WEBDAV_E2EE_VERIFIER_AAD);
    } catch (_error) {
      throw new Error('端到端加密口令不正确，无法解密远端知识库');
    }
    if (decrypted !== WEBDAV_E2EE_VERIFIER_TEXT) {
      throw new Error('端到端加密口令校验失败');
    }
    return key;
  }
}
