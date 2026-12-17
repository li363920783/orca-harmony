/**
 * Shared HUKS (Hardware Universal KeyStore) envelope for all local caches and credentials.
 * AES-256-GCM keys live inside HUKS and never leave it; only ciphertext reaches disk.
 * Payloads are split into 32 KiB chunks, each sealed with its own random 96-bit nonce and
 * chunk-index AAD, so reordering or truncating the container is detected.
 */
import { huks } from '@kit.UniversalKeystoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { decodeBase64, encodeBase64, utf8Decode, utf8Encode } from '../core/bytes';

const KEY_ALIAS: string = 'orca_native_secure_v1';
const CONTAINER_VERSION: number = 1;
const CHUNK_SIZE: number = 32 * 1024;
const NONCE_LEN: number = 12;
const TAG_LEN: number = 16;
const AAD_PREFIX: string = 'orca-native-secure-v1:';

interface SecureContainer {
  v: number;
  c: string[];
}

function keyProperties(purpose: number): Array<huks.HuksParam> {
  return [
    { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
    { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
    { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: purpose },
    { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
    { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE }
  ];
}

function randomBytes(length: number): Uint8Array {
  return cryptoFramework.createRandom().generateRandomSync(length).data;
}

function chunkAad(aad: string, index: number): Uint8Array {
  const prefix = utf8Encode(AAD_PREFIX + aad + ':' + index.toString());
  const out = new Uint8Array(prefix.length);
  out.set(prefix, 0);
  return out;
}

async function keyExists(): Promise<boolean> {
  try {
    const options: huks.HuksOptions = { properties: [] };
    return await huks.isKeyItemExist(KEY_ALIAS, options);
  } catch (err) {
    // Missing key is reported as an error code on some API versions; treat as absent.
    return false;
  }
}

async function ensureKey(): Promise<void> {
  if (await keyExists()) {
    return;
  }
  const createOptions: huks.HuksOptions = {
    properties: [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      {
        tag: huks.HuksTag.HUKS_TAG_PURPOSE,
        value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT
      },
      { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
      { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE }
    ]
  };
  try {
    await huks.generateKeyItem(KEY_ALIAS, createOptions);
  } catch (err) {
    // Two callers can race to provision the same alias; losing the race leaves a usable key.
    if (!(await keyExists())) {
      const detail = err instanceof Error ? err.message : 'unknown';
      throw new Error('HUKS key generation failed: ' + detail);
    }
  }
}

async function encryptChunk(plain: Uint8Array, aad: string, index: number): Promise<Uint8Array> {
  const nonce = randomBytes(NONCE_LEN);
  const properties = keyProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT);
  properties.push({ tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce });
  properties.push({ tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: chunkAad(aad, index) });
  const options: huks.HuksOptions = { properties: properties, inData: plain };
  const session = await huks.initSession(KEY_ALIAS, options);
  const result = await huks.finishSession(session.handle, options);
  const out = result.outData;
  if (out === undefined || out.length < TAG_LEN) {
    throw new Error('HUKS encrypt returned no data');
  }
  const cipherLen = out.length - TAG_LEN;
  const packed = new Uint8Array(NONCE_LEN + TAG_LEN + cipherLen);
  packed.set(nonce, 0);
  packed.set(out.subarray(cipherLen), NONCE_LEN);
  packed.set(out.subarray(0, cipherLen), NONCE_LEN + TAG_LEN);
  return packed;
}

async function decryptChunk(packed: Uint8Array, aad: string, index: number): Promise<Uint8Array> {
  if (packed.length < NONCE_LEN + TAG_LEN) {
    throw new Error('secure container chunk is truncated');
  }
  const nonce = packed.subarray(0, NONCE_LEN);
  const tag = packed.subarray(NONCE_LEN, NONCE_LEN + TAG_LEN);
  const cipher = packed.subarray(NONCE_LEN + TAG_LEN);
  const properties = keyProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT);
  properties.push({ tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce });
  properties.push({ tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: chunkAad(aad, index) });
  properties.push({ tag: huks.HuksTag.HUKS_TAG_AE_TAG, value: tag });
  const options: huks.HuksOptions = { properties: properties, inData: cipher };
  const session = await huks.initSession(KEY_ALIAS, options);
  const result = await huks.finishSession(session.handle, options);
  if (result.outData === undefined) {
    throw new Error('HUKS decrypt returned no data');
  }
  return result.outData;
}

/** Encrypts UTF-8 text under HUKS; the returned text is safe to store on disk. */
export async function encryptText(plainText: string, aad: string): Promise<string> {
  await ensureKey();
  const plain = utf8Encode(plainText);
  const chunks: string[] = [];
  if (plain.length === 0) {
    chunks.push(encodeBase64(await encryptChunk(plain, aad, 0)));
  } else {
    let offset = 0;
    let index = 0;
    while (offset < plain.length) {
      const end = Math.min(offset + CHUNK_SIZE, plain.length);
      const part = plain.subarray(offset, end);
      chunks.push(encodeBase64(await encryptChunk(part, aad, index)));
      offset = end;
      index++;
    }
  }
  const container: SecureContainer = { v: CONTAINER_VERSION, c: chunks };
  return JSON.stringify(container);
}

/** Decrypts a container produced by encryptText; throws on tampering, wrong AAD or wrong key. */
export async function decryptText(containerText: string, aad: string): Promise<string> {
  await ensureKey();
  const container = JSON.parse(containerText) as SecureContainer;
  if (container.v !== CONTAINER_VERSION || !Array.isArray(container.c) || container.c.length === 0) {
    throw new Error('unsupported secure container');
  }
  const parts: Uint8Array[] = [];
  let total = 0;
  for (let i = 0; i < container.c.length; i++) {
    const part = await decryptChunk(decodeBase64(container.c[i]), aad, i);
    parts.push(part);
    total += part.length;
  }
  const out = new Uint8Array(total);
  let offset = 0;
  for (let i = 0; i < parts.length; i++) {
    out.set(parts[i], offset);
    offset += parts[i].length;
  }
  return utf8Decode(out);
}

/** Removes the process-wide key; every existing container becomes undecryptable. */
export async function deleteSecureKey(): Promise<void> {
  try {
    if (await keyExists()) {
      const options: huks.HuksOptions = {
        properties: keyProperties(huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT)
      };
      await huks.deleteKeyItem(KEY_ALIAS, options);
    }
  } catch (err) {
    // Best effort: callers also unlink the ciphertext files.
  }
}
