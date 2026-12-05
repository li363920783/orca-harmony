/**
 * Last-read chat snapshots on disk, keyed by executionHost + sessionId.
 * A detail page paints the cached copy first and only then asks the host, so a slow or failed
 * re-read leaves the previous content on screen instead of a red error page.
 */
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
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

function pathOf(context: common.Context, executionHost: string, sessionId: string): string {
  const key = (executionHost.length > 0 ? executionHost : 'local') + '__' + sessionId;
  return dirOf(context) + '/' + key.replace(UNSAFE_NAME, '_') + '.json';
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

export function readCachedSnapshot(context: common.Context, executionHost: string,
  sessionId: string): ChatSnapshot | null {
  try {
    const path = pathOf(context, executionHost, sessionId);
    if (!fileIo.accessSync(path)) {
      return null;
    }
    const raw = JSON.parse(fileIo.readTextSync(path)) as CachedPayload;
    const out = new ChatSnapshot();
    out.lines = raw.lines !== undefined ? raw.lines : [];
    out.hasMore = raw.hasMore === true;
    out.fence = raw.fence !== undefined ? raw.fence : 0;
    out.items = raw.items !== undefined ? raw.items : [];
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
    const dir = dirOf(context);
    if (!fileIo.accessSync(dir)) {
      fileIo.mkdirSync(dir);
    }
    const payload: CachedPayload = {
      lines: snapshot.lines,
      hasMore: snapshot.hasMore,
      fence: snapshot.fence,
      items: snapshot.items.length > MAX_ITEMS
        ? snapshot.items.slice(snapshot.items.length - MAX_ITEMS) : snapshot.items
    };
    const text = JSON.stringify(payload);
    if (text.length > MAX_BYTES) {
      hilog.warn(DOMAIN, TAG, 'chat cache skipped, %{public}d bytes', text.length);
      return;
    }
    const file = fileIo.openSync(pathOf(context, executionHost, sessionId),
      fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    fileIo.writeSync(file.fd, text);
    fileIo.closeSync(file);
    prune(dir);
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'chat cache write failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
  }
}
