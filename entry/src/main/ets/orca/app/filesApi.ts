import { hilog } from '@kit.PerformanceAnalysisKit';
import { OrcaRpcClient } from '../protocol/rpc';

// Callers: FilesPage / FilePreviewPage (to be added) reach these through ConnectionService.client().
// Wire shapes are the mobile goldens' files.* contracts: readDir -> {entries[{name,isDirectory,isSymlink}],total,hasMore},
// files.list -> {files[{basename,relativePath,kind}],totalCount,truncated}, files.stat -> {size,isDirectory,mtime},
// files.read -> {content,truncated,byteLength,isBinary}, files.readPreview -> {content,isBinary,isImage,mimeType}.

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
/** One stat round trip per row is expensive; stop enriching after this many files. */
const STAT_ENRICH_LIMIT: number = 40;

export class FileEntry {
  name: string = '';
  isDirectory: boolean = false;
  isSymlink: boolean = false;
  size: number = -1;
  mtimeMs: number = 0;
  relativePath: string = '';
}

export class FileListing {
  entries: FileEntry[] = [];
  total: number = 0;
  hasMore: boolean = false;
  /** Older hosts answer files.list instead of files.readDir; the tree is then flat and capped. */
  legacy: boolean = false;
}

export class FileText {
  content: string = '';
  truncated: boolean = false;
  byteLength: number = 0;
  isBinary: boolean = false;
}

export class FileImage {
  base64: string = '';
  mimeType: string = '';
}

export class FileStat {
  size: number = -1;
  mtimeMs: number = 0;
  isDirectory: boolean = false;
}

class WorktreePathParams {
  worktree: string = '';
  relativePath: string = '';
}

class DirReadParams {
  worktree: string = '';
  relativePath: string = '';
  limit: number = 200;
}

class WorktreeOnlyParams {
  worktree: string = '';
}

interface DirEntryRow {
  name?: string;
  isDirectory?: boolean;
  isSymlink?: boolean;
}

interface DirPageReply {
  entries?: DirEntryRow[];
  total?: number;
  hasMore?: boolean;
}

interface LegacyFileRow {
  basename?: string;
  relativePath?: string;
  kind?: string;
}

interface LegacyListReply {
  files?: LegacyFileRow[];
  totalCount?: number;
  truncated?: boolean;
}

interface StatReply {
  size?: number;
  isDirectory?: boolean;
  mtime?: number;
}

interface TextReply {
  content?: string;
  truncated?: boolean;
  byteLength?: number;
  isBinary?: boolean;
}

interface ImageReply {
  content?: string;
  isBinary?: boolean;
  isImage?: boolean;
  mimeType?: string;
}

function joinPath(parent: string, name: string): string {
  return parent.length === 0 ? name : parent + '/' + name;
}

function isMethodMissing(message: string): boolean {
  return message.indexOf('method_not_found') >= 0 || message.indexOf('Unknown method') >= 0;
}

function mtimeToMs(raw: number): number {
  // Hosts report epoch ms; an older seconds value is scaled so the row still formats.
  return raw > 0 && raw < 100000000000 ? raw * 1000 : raw;
}

/** files.readDir, falling back to the capped files.list older hosts answer. `executionHost` is top-level routing. */
export async function listDirectory(client: OrcaRpcClient, worktreeId: string,
  relativePath: string, limit: number, executionHost?: string): Promise<FileListing> {
  const params = new DirReadParams();
  params.worktree = 'id:' + worktreeId;
  params.relativePath = relativePath;
  params.limit = limit;
  const listing = new FileListing();
  try {
    const reply = await client.call<DirPageReply>('files.readDir', params, executionHost);
    const rows = reply.result.entries !== undefined ? reply.result.entries : [];
    for (let i = 0; i < rows.length; i++) {
      listing.entries.push(toEntry(rows[i], relativePath));
    }
    listing.total = reply.result.total !== undefined ? reply.result.total : rows.length;
    listing.hasMore = reply.result.hasMore === true;
    await enrichStats(client, worktreeId, listing.entries, executionHost);
    hilog.info(DOMAIN, TAG, 'files.readDir ok %{public}s count=%{public}d total=%{public}d',
      relativePath.length > 0 ? relativePath : '/', listing.entries.length, listing.total);
    return listing;
  } catch (err) {
    const message = err instanceof Error ? err.message : 'unknown';
    if (relativePath.length > 0 || !isMethodMissing(message)) {
      throw new Error(message);
    }
  }
  const legacyParams = new WorktreeOnlyParams();
  legacyParams.worktree = 'id:' + worktreeId;
  const reply = await client.call<LegacyListReply>('files.list', legacyParams, executionHost);
  const files = reply.result.files !== undefined ? reply.result.files : [];
  const dirs: FileEntry[] = [];
  const leaves: FileEntry[] = [];
  const seen: string[] = [];
  for (let i = 0; i < files.length; i++) {
    const row = files[i];
    const path = row.relativePath !== undefined ? row.relativePath : '';
    if (path.length === 0) {
      continue;
    }
    const slash = path.indexOf('/');
    if (slash >= 0) {
      const dirName = path.substring(0, slash);
      if (seen.indexOf(dirName) >= 0) {
        continue;
      }
      seen.push(dirName);
      const dir = new FileEntry();
      dir.name = dirName;
      dir.isDirectory = true;
      dir.relativePath = joinPath(relativePath, dirName);
      dirs.push(dir);
      continue;
    }
    leaves.push(toEntry({ name: path, isDirectory: false }, relativePath));
  }
  listing.entries = dirs.concat(leaves);
  listing.legacy = true;
  listing.total = listing.entries.length;
  listing.hasMore = false;
  hilog.info(DOMAIN, TAG, 'files.list fallback count=%{public}d truncated=%{public}s',
    listing.entries.length, reply.result.truncated === true ? 'y' : 'n');
  return listing;
}

function toEntry(row: DirEntryRow, parent: string): FileEntry {
  const entry = new FileEntry();
  const name = row.name !== undefined ? row.name : '';
  entry.name = name;
  entry.isDirectory = row.isDirectory === true;
  entry.isSymlink = row.isSymlink === true;
  entry.relativePath = joinPath(parent, name);
  return entry;
}

/** Size and mtime come from files.stat; the listing protocol itself carries neither. */
async function enrichStats(client: OrcaRpcClient, worktreeId: string, entries: FileEntry[],
  executionHost?: string): Promise<void> {
  let done: number = 0;
  for (let i = 0; i < entries.length && done < STAT_ENRICH_LIMIT; i++) {
    const entry = entries[i];
    if (entry.isDirectory) {
      continue;
    }
    done++;
    try {
      const info = await statPath(client, worktreeId, entry.relativePath, executionHost);
      entry.size = info.size;
      entry.mtimeMs = info.mtimeMs;
    } catch (err) {
      // A vanished or unreadable file keeps the row; only its metadata is missing.
    }
  }
}

export async function statPath(client: OrcaRpcClient, worktreeId: string,
  relativePath: string, executionHost?: string): Promise<FileStat> {
  const params = new WorktreePathParams();
  params.worktree = 'id:' + worktreeId;
  params.relativePath = relativePath;
  const reply = await client.call<StatReply>('files.stat', params, executionHost);
  const info = new FileStat();
  info.size = reply.result.size !== undefined ? reply.result.size : -1;
  info.isDirectory = reply.result.isDirectory === true;
  info.mtimeMs = mtimeToMs(reply.result.mtime !== undefined ? reply.result.mtime : 0);
  return info;
}

export async function readTextFile(client: OrcaRpcClient, worktreeId: string,
  relativePath: string, executionHost?: string): Promise<FileText> {
  const params = new WorktreePathParams();
  params.worktree = 'id:' + worktreeId;
  params.relativePath = relativePath;
  const reply = await client.call<TextReply>('files.read', params, executionHost);
  const text = new FileText();
  text.content = reply.result.content !== undefined ? reply.result.content : '';
  text.truncated = reply.result.truncated === true;
  text.byteLength = reply.result.byteLength !== undefined ? reply.result.byteLength : text.content.length;
  text.isBinary = reply.result.isBinary === true;
  hilog.info(DOMAIN, TAG, 'files.read ok %{public}d bytes truncated=%{public}s binary=%{public}s',
    text.byteLength, text.truncated ? 'y' : 'n', text.isBinary ? 'y' : 'n');
  return text;
}

export async function readImagePreview(client: OrcaRpcClient, worktreeId: string,
  relativePath: string, executionHost?: string): Promise<FileImage> {
  const params = new WorktreePathParams();
  params.worktree = 'id:' + worktreeId;
  params.relativePath = relativePath;
  const reply = await client.call<ImageReply>('files.readPreview', params, executionHost);
  const image = new FileImage();
  const content = reply.result.content;
  const mime = reply.result.mimeType;
  if (reply.result.isImage !== true || content === undefined || mime === undefined) {
    throw new Error('该文件不是可预览的图片');
  }
  image.base64 = content;
  image.mimeType = mime;
  return image;
}

class PathSearchParams {
  worktree: string = '';
  query: string = '';
  limit: number = 20;
}

interface PathSearchReply {
  files?: LegacyFileRow[];
}

/**
 * Workspace-relative paths for the composer's `@` menu. `files.searchPaths` ranks them on the
 * host; an older host only answers the flat `files.list`, which this filters itself.
 */
export async function searchFilePaths(client: OrcaRpcClient, worktreeId: string,
  query: string, limit: number, executionHost?: string): Promise<string[]> {
  const params = new PathSearchParams();
  params.worktree = 'id:' + worktreeId;
  params.query = query;
  params.limit = limit;
  try {
    const reply = await client.call<PathSearchReply>('files.searchPaths', params, executionHost);
    const files = reply.result.files !== undefined ? reply.result.files : [];
    const out: string[] = [];
    for (let i = 0; i < files.length; i++) {
      const path = files[i].relativePath !== undefined ? files[i].relativePath : '';
      if (path.length > 0) {
        out.push(path);
      }
    }
    return out;
  } catch (err) {
    const message = err instanceof Error ? err.message : 'unknown';
    if (!isMethodMissing(message)) {
      throw new Error(message);
    }
  }
  const legacy = new WorktreeOnlyParams();
  legacy.worktree = 'id:' + worktreeId;
  const reply = await client.call<LegacyListReply>('files.list', legacy, executionHost);
  const files = reply.result.files !== undefined ? reply.result.files : [];
  const needle = query.trim().toLowerCase();
  const out: string[] = [];
  for (let i = 0; i < files.length && out.length < limit; i++) {
    const path = files[i].relativePath !== undefined ? files[i].relativePath : '';
    if (path.length > 0 && (needle.length === 0 || path.toLowerCase().indexOf(needle) >= 0)) {
      out.push(path);
    }
  }
  return out;
}