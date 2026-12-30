/**
 * Home snapshot cache (stale-while-revalidate). Stores the last successfully fetched
 * rows/bots/repos for one pairing-link set, HUKS-encrypted, keyed by a hash of the links.
 */
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { encodeBase64Url, utf8Encode } from '../core/bytes';
import { sha256 } from '../core/sha256';
import { decryptText, encryptText } from '../platform/SecureStore';
import { BotsSnapshot, RepoInfo, WorkspaceRow } from './ConnectionService';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const DIR_NAME: string = 'home-cache';
/** Bump when the persisted shape changes; older snapshots are ignored rather than misread. */
export const HOME_SNAPSHOT_SCHEMA_VERSION: number = 3;
/** Stale-while-revalidate window; a snapshot older than this is not painted on cold start. */
export const HOME_SNAPSHOT_TTL_MS: number = 24 * 60 * 60 * 1000;

export class HomeSnapshot {
  schemaVersion: number = HOME_SNAPSHOT_SCHEMA_VERSION;
  savedAt: number = 0;
  fingerprint: string = '';
  installationFingerprint: string = '';
  runtimeId: string = '';
  endpoint: string = '';
  rows: WorkspaceRow[] = [];
  repos: RepoInfo[] = [];
  bots: BotsSnapshot = new BotsSnapshot();
}

interface HomePayload {
  schemaVersion?: number;
  savedAt?: number;
  fingerprint?: string;
  installationFingerprint?: string;
  runtimeId?: string;
  endpoint?: string;
  rows?: WorkspaceRow[];
  repos?: RepoInfo[];
  bots?: BotsSnapshot;
}

function dirOf(context: common.Context): string {
  return context.filesDir + '/' + DIR_NAME;
}

/** Stable, non-reversible fingerprint of the saved pairing links (the links carry tokens). */
export function homeLinkFingerprint(links: string[]): string {
  return encodeBase64Url(sha256(utf8Encode(links.join('\n')))).substring(0, 24);
}

function pathOf(context: common.Context, fingerprint: string): string {
  return dirOf(context) + '/home-' + fingerprint + '.enc';
}

/** Reads the snapshot for this link set; returns null when missing, expired or mismatched. */
export async function readHomeSnapshot(context: common.Context, links: string[],
  ttlMs: number = HOME_SNAPSHOT_TTL_MS): Promise<HomeSnapshot | null> {
  const startedAt = Date.now();
  if (links.length === 0) {
    return null;
  }
  const fingerprint = homeLinkFingerprint(links);
  try {
    const path = pathOf(context, fingerprint);
    if (!fileIo.accessSync(path)) {
      hilog.info(DOMAIN, TAG, 'home cache miss (%{public}dms)', Date.now() - startedAt);
      return null;
    }
    const sealed = fileIo.readTextSync(path);
    const plain = await decryptText(sealed, 'home-cache:' + fingerprint);
    const payload = JSON.parse(plain) as HomePayload;
    if (payload.schemaVersion !== HOME_SNAPSHOT_SCHEMA_VERSION || payload.fingerprint !== fingerprint
      || payload.savedAt === undefined || Date.now() - payload.savedAt > ttlMs) {
      hilog.info(DOMAIN, TAG, 'home cache stale/incompatible, ignored');
      return null;
    }
    const out = new HomeSnapshot();
    out.schemaVersion = payload.schemaVersion;
    out.savedAt = payload.savedAt;
    out.fingerprint = fingerprint;
    out.installationFingerprint = payload.installationFingerprint !== undefined
      ? payload.installationFingerprint : '';
    out.runtimeId = payload.runtimeId !== undefined ? payload.runtimeId : '';
    out.endpoint = payload.endpoint !== undefined ? payload.endpoint : '';
    out.rows = payload.rows !== undefined ? payload.rows : [];
    out.repos = payload.repos !== undefined ? payload.repos : [];
    out.bots = payload.bots !== undefined ? payload.bots : new BotsSnapshot();
    hilog.info(DOMAIN, TAG, 'home cache hit rows=%{public}d bots=%{public}d age=%{public}dms read=%{public}dms',
      out.rows.length, out.bots.bots.length, Date.now() - payload.savedAt, Date.now() - startedAt);
    return out;
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'home cache read failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
    return null;
  }
}

/** Encrypts and overwrites the snapshot for this link set; never writes plaintext. */
export async function writeHomeSnapshot(context: common.Context, links: string[],
  installationFingerprint: string, runtimeId: string, endpoint: string, rows: WorkspaceRow[],
  repos: RepoInfo[], bots: BotsSnapshot): Promise<void> {
  if (links.length === 0) {
    return;
  }
  const fingerprint = homeLinkFingerprint(links);
  try {
    const dir = dirOf(context);
    if (!fileIo.accessSync(dir)) {
      fileIo.mkdirSync(dir);
    }
    const payload: HomePayload = {
      schemaVersion: HOME_SNAPSHOT_SCHEMA_VERSION,
      savedAt: Date.now(),
      fingerprint: fingerprint,
      installationFingerprint: installationFingerprint,
      runtimeId: runtimeId,
      endpoint: endpoint,
      rows: rows,
      repos: repos,
      bots: bots
    };
    const sealed = await encryptText(JSON.stringify(payload), 'home-cache:' + fingerprint);
    const file = fileIo.openSync(pathOf(context, fingerprint),
      fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    fileIo.writeSync(file.fd, sealed);
    fileIo.closeSync(file);
    pruneHomeCache(context, fingerprint);
    hilog.info(DOMAIN, TAG, 'home cache saved rows=%{public}d bots=%{public}d',
      rows.length, bots.bots.length);
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'home cache write failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
  }
}

/** Removes snapshots for other link sets, keeping the directory bounded to one file. */
export function pruneHomeCache(context: common.Context, keepFingerprint: string): void {
  try {
    const dir = dirOf(context);
    if (!fileIo.accessSync(dir)) {
      return;
    }
    const names: string[] = fileIo.listFileSync(dir);
    const keep = 'home-' + keepFingerprint + '.enc';
    for (let i = 0; i < names.length; i++) {
      if (names[i] !== keep) {
        fileIo.unlinkSync(dir + '/' + names[i]);
      }
    }
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'home cache prune failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
  }
}

/** Clears every home snapshot; called on unbind / clear pairing. */
export function clearHomeCache(context: common.Context): void {
  try {
    const dir = dirOf(context);
    if (!fileIo.accessSync(dir)) {
      return;
    }
    const names: string[] = fileIo.listFileSync(dir);
    for (let i = 0; i < names.length; i++) {
      fileIo.unlinkSync(dir + '/' + names[i]);
    }
    hilog.info(DOMAIN, TAG, 'home cache cleared: %{public}d files', names.length);
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'home cache clear failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
  }
}