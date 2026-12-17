/**
 * Last-read chat snapshots on disk, keyed by executionHost + sessionId.
 * Payloads are HUKS-encrypted (AES-256-GCM) before touching the sandbox; legacy plaintext
 * `.json` files from earlier builds are migrated on startup and then unlinked.
 */
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { decryptText, encryptText } from '../platform/SecureStore';
import { ChatLine, ChatSnapshot } from './ConnectionService';
import { StructuredItem } from './structuredChat';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const DIR_NAME: string = 'chat-cache';
/** Sessions kept on disk; the least recently written file is dropped beyond this. */
const MAX_ENTRIES: number = 20;
/** Journal rows kept per session: the page shows the tail, the head is what makes a file huge. */
const MAX_ITEMS: number = 500;
/** Anything larger is not written at all rather than filling the sandbox. */
const MAX_BYTES: number = 4 * 1024 * 1024;
const UNSAFE_NAME: RegExp = new RegExp('[^A-Za-z0-9._-]', 'g');
const ENC_SUFFIX: string = '.enc';
const LEGACY_SUFFIX: string = '.json';

/** What one cache file holds; every field is optional because the file may be from an older build. */
interface CachedPayload {
  lines?: ChatLine[];
  hasMore?: boolean;
  fence?: number;
  items?: StructuredItem[];
}

function dirOf(context: common.Context): string {
  return context.filesDir + '/' + DIR_NAME;
}

function keyOf(executionHost: string, sessionId: string): string {
  const key = (executionHost.length > 0 ? executionHost : 'local') + '__' + sessionId;
  return key.replace(UNSAFE_NAME, '_');
}

function pathOf(context: common.Context, executionHost: string, sessionId: string): string {
  return dirOf(context) + '/' + keyOf(executionHost, sessionId) + ENC_SUFFIX;
}

function legacyPathOf(context: common.Context, executionHost: string, sessionId: string): string {
  return dirOf(context) + '/' + keyOf(executionHost, sessionId) + LEGACY_SUFFIX;
}

function aadOf(name: string): string {
  return 'chat-cache:' + name;
}

function ensureDir(dir: string): void {
  if (!fileIo.accessSync(dir)) {
    fileIo.mkdirSync(dir);
  }
}

/** Drops the oldest files once the directory holds more than MAX_ENTRIES. */
function prune(dir: string): void {
  const names: string[] = fileIo.listFileSync(dir);
  if (names.length <= MAX_ENTRIES) {
    return;
  }
  const rows: string[] = [];
  const times: Map<string, number> = new Map<string, number>();
  for (let i = 0; i < names.length; i++) {
    const path = dir + '/' + names[i];
    rows.push(path);
    times.set(path, fileIo.statSync(path).mtime);
  }
  rows.sort((a: string, b: string): number => (times.get(a) as number) - (times.get(b) as number));
  for (let i = 0; i < rows.length - MAX_ENTRIES; i++) {
    fileIo.unlinkSync(rows[i]);
  }
}

function parsePayload(rawText: string): CachedPayload {
  return JSON.parse(rawText) as CachedPayload;
}

function toSnapshot(raw: CachedPayload): ChatSnapshot {
  const out = new ChatSnapshot();
  out.lines = raw.lines !== undefined ? raw.lines : [];
  out.hasMore = raw.hasMore === true;
  out.fence = raw.fence !== undefined ? raw.fence : 0;
  out.items = raw.items !== undefined ? raw.items : [];
  return out;
}

/** Encrypts and writes one payload; unlinks any legacy plaintext file for the same key. */
async function writeEncrypted(context: common.Context, name: string, payload: CachedPayload,
  legacyPath: string): Promise<void> {
  const dir = dirOf(context);
  ensureDir(dir);
  const text = JSON.stringify(payload);
  if (text.length > MAX_BYTES) {
    hilog.warn(DOMAIN, TAG, 'chat cache skipped, %{public}d bytes', text.length);
    return;
  }
  const sealed = await encryptText(text, aadOf(name));
  const target = dir + '/' + name + ENC_SUFFIX;
  const file = fileIo.openSync(target,
    fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
  fileIo.writeSync(file.fd, sealed);
  fileIo.closeSync(file);
  if (fileIo.accessSync(legacyPath)) {
    fileIo.unlinkSync(legacyPath);
  }
  prune(dir);
}

function writeEncryptedSafe(context: common.Context, name: string, payload: CachedPayload,
  legacyPath: string): void {
  writeEncrypted(context, name, payload, legacyPath).catch((err: Error): void => {
    hilog.warn(DOMAIN, TAG, 'chat cache write failed: %{public}s', err.message);
  });
}

/**
 * Encrypts every legacy plaintext `.json` cache left by older builds and removes the original.
 * Called once during startup restore; a file that cannot be encrypted stays untouched and is
 * never treated as a cache hit by the encrypted reader.
 */
export async function migrateLegacyChatCache(context: common.Context): Promise<void> {
  try {
    const dir = dirOf(context);
    if (!fileIo.accessSync(dir)) {
      return;
    }
    const names: string[] = fileIo.listFileSync(dir);
    for (let i = 0; i < names.length; i++) {
      const name = names[i];
      if (!name.endsWith(LEGACY_SUFFIX)) {
        continue;
      }
      const legacyPath = dir + '/' + name;
      const base = name.substring(0, name.length - LEGACY_SUFFIX.length);
      const target = dir + '/' + base + ENC_SUFFIX;
      if (fileIo.accessSync(target)) {
        fileIo.unlinkSync(legacyPath);
        continue;
      }
      const raw = parsePayload(fileIo.readTextSync(legacyPath));
      await writeEncrypted(context, base, raw, legacyPath);
    }
    hilog.info(DOMAIN, TAG, 'chat cache legacy migration done');
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'chat cache legacy migration failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
  }
}

export async function readCachedSnapshot(context: common.Context, executionHost: string,
  sessionId: string): Promise<ChatSnapshot | null> {
  const startedAt = Date.now();
  const name = keyOf(executionHost, sessionId);
  try {
    const path = pathOf(context, executionHost, sessionId);
    const legacyPath = legacyPathOf(context, executionHost, sessionId);
    if (!fileIo.accessSync(path)) {
      if (!fileIo.accessSync(legacyPath)) {
        hilog.info(DOMAIN, TAG, 'chat cache miss (%{public}dms)', Date.now() - startedAt);
        return null;
      }
      const raw = parsePayload(fileIo.readTextSync(legacyPath));
      await writeEncrypted(context, name, raw, legacyPath);
      const migrated = toSnapshot(raw);
      hilog.info(DOMAIN, TAG, 'chat cache hit (legacy migrated) items=%{public}d in %{public}dms',
        migrated.items.length + migrated.lines.length, Date.now() - startedAt);
      return migrated;
    }
    const sealed = fileIo.readTextSync(path);
    const plain = await decryptText(sealed, aadOf(name));
    const raw = parsePayload(plain);
    const out = toSnapshot(raw);
    hilog.info(DOMAIN, TAG, 'chat cache hit items=%{public}d in %{public}dms',
      out.items.length + out.lines.length, Date.now() - startedAt);
    return out;
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'chat cache read failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
    return null;
  }
}

export function writeCachedSnapshot(context: common.Context, executionHost: string, sessionId: string,
  snapshot: ChatSnapshot): void {
  try {
    const payload: CachedPayload = {
      lines: snapshot.lines,
      hasMore: snapshot.hasMore,
      fence: snapshot.fence,
      items: snapshot.items.length > MAX_ITEMS
        ? snapshot.items.slice(snapshot.items.length - MAX_ITEMS) : snapshot.items
    };
    writeEncryptedSafe(context, keyOf(executionHost, sessionId), payload,
      legacyPathOf(context, executionHost, sessionId));
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'chat cache write failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
  }
}

/** Clears every cached chat snapshot (encrypted and legacy plaintext); used on unbind. */
export function clearChatCache(context: common.Context): void {
  try {
    const dir = dirOf(context);
    if (!fileIo.accessSync(dir)) {
      return;
    }
    const names: string[] = fileIo.listFileSync(dir);
    for (let i = 0; i < names.length; i++) {
      fileIo.unlinkSync(dir + '/' + names[i]);
    }
    hilog.info(DOMAIN, TAG, 'chat cache cleared: %{public}d files', names.length);
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'chat cache clear failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
  }
}