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
/** files.readChatImage's default mobile budget (LOCAL_PREVIEWABLE_BINARY_MAX_BYTES). */
const CHAT_IMAGE_MAX_BYTES: number = 10 * 1024 * 1024;
/** files.readChunk's per-request ceiling is 512KB; Android reads 384KB slices. */
const CHUNK_BYTES: number = 384 * 1024;
const CHAT_IMAGE_MAX_BASE64_CHARS: number = Math.floor(CHAT_IMAGE_MAX_BYTES / 3) * 4 + 4;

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

interface ChunkReply {
  contentBase64?: string;
  bytesRead?: number;
  eof?: boolean;
}

class ChatImageParams {
  worktree: string = '';
  path: string = '';
}

class ChunkParams {
  worktree: string = '';
  relativePath: string = '';
  offset: number = 0;
  length: number = 0;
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

/**
 * A chat image re-read by its host path: `files.readChatImage` first (the path is absolute, as
 * clipboard uploads return it), then `files.readChunk` for hosts that predate the chat method.
 * Returns a data URI, or null so the caller keeps its text-only row without surfacing an error.
 */
export async function readChatImageDataUri(client: OrcaRpcClient, worktreeId: string,
  path: string, executionHost?: string): Promise<string | null> {
  if (worktreeId.length === 0 || path.length === 0) {
    return null;
  }
  const params = new ChatImageParams();
  params.worktree = 'id:' + worktreeId;
  params.path = path;
  try {
    const reply = await client.call<ImageReply>('files.readChatImage', params, executionHost);
    const content = reply.result.content;
    const mime = reply.result.mimeType;
    const isImage = reply.result.isImage === true ||
      (mime !== undefined && mime.indexOf('image/') === 0);
    if (isImage && content !== undefined && content.length > 0 &&
      content.length <= CHAT_IMAGE_MAX_BASE64_CHARS) {
      return dataUri(mime !== undefined && mime.length > 0 ? mime : imageMimeForPath(path), content);
    }
  } catch (err) {
    const message = err instanceof Error ? err.message : 'unknown';
    hilog.info(DOMAIN, TAG, 'files.readChatImage failed %{public}s', message);
  }
  return readChunkImageDataUri(client, worktreeId, path, executionHost);
}

/** Older hosts: stat-free 384KB range reads concatenated into one base64 payload. */
async function readChunkImageDataUri(client: OrcaRpcClient, worktreeId: string,
  relativePath: string, executionHost?: string): Promise<string | null> {
  const params = new ChunkParams();
  params.worktree = 'id:' + worktreeId;
  params.relativePath = relativePath;
  let offset: number = 0;
  let content: string = '';
  try {
    while (offset < CHAT_IMAGE_MAX_BYTES && content.length < CHAT_IMAGE_MAX_BASE64_CHARS) {
      const length = Math.min(CHUNK_BYTES, CHAT_IMAGE_MAX_BYTES - offset);
      params.offset = offset;
      params.length = length;
      const reply = await client.call<ChunkReply>('files.readChunk', params, executionHost);
      const chunk = reply.result.contentBase64;
      const bytes = reply.result.bytesRead;
      if (chunk === undefined || bytes === undefined || bytes <= 0 || bytes > length) {
        return null;
      }
      content += chunk;
      offset += bytes;
      if (reply.result.eof === true || bytes < length) {
        break;
      }
    }
  } catch (err) {
    const message = err instanceof Error ? err.message : 'unknown';
    hilog.info(DOMAIN, TAG, 'files.readChunk image fallback failed %{public}s', message);
    return null;
  }
  if (content.length === 0 || content.length > CHAT_IMAGE_MAX_BASE64_CHARS) {
    return null;
  }
  return dataUri(imageMimeForPath(relativePath), content);
}

function dataUri(mimeType: string, base64: string): string {
  return 'data:' + mimeType + ';base64,' + base64;
}

function imageMimeForPath(path: string): string {
  const slash = path.lastIndexOf('/');
  const name = (slash >= 0 ? path.substring(slash + 1) : path).toLowerCase();
  const dot = name.lastIndexOf('.');
  const ext = dot >= 0 ? name.substring(dot + 1) : '';
  if (ext === 'jpg' || ext === 'jpeg') {
    return 'image/jpeg';
  }
  if (ext === 'gif') {
    return 'image/gif';
  }
  if (ext === 'webp') {
    return 'image/webp';
  }
  if (ext === 'bmp') {
    return 'image/bmp';
  }
  if (ext === 'heic' || ext === 'heif') {
    return 'image/heic';
  }
  if (ext === 'svg') {
    return 'image/svg+xml';
  }
  return 'image/png';
}

/** Directories a file picker should never offer: build output, dependencies, VCS metadata. */
const SKIP_SEGMENTS: string[] = ['.git', '.hvigor', 'build', 'node_modules', 'oh_modules', '.idea', '.ohpm'];
/** Source files first; the composer's `@` list should lead with code, not config. */
const SOURCE_RANK: string[] = ['ets', 'ts', 'tsx', 'js', 'json', 'md', 'css', 'html'];
const OTHER_RANK: number = SOURCE_RANK.length;
/** The host caps `files.list` around 5000 rows; keep the picker's inventory under that. */
const INVENTORY_LIMIT: number = 5000;

function pathSegments(path: string): string[] {
  return path.split('/');
}

/** True for hidden entries (`.gitignore`) and build/dependency directories at any depth. */
function isNoisePath(path: string): boolean {
  const segments = pathSegments(path);
  for (let i = 0; i < segments.length; i++) {
    const segment = segments[i];
    if (segment.length === 0) {
      continue;
    }
    if (segment.charAt(0) === '.') {
      return true;
    }
    if (SKIP_SEGMENTS.indexOf(segment) >= 0) {
      return true;
    }
  }
  return false;
}

function extensionRank(path: string): number {
  const slash = path.lastIndexOf('/');
  const name = slash >= 0 ? path.substring(slash + 1) : path;
  const dot = name.lastIndexOf('.');
  if (dot <= 0) {
    return OTHER_RANK;
  }
  const rank = SOURCE_RANK.indexOf(name.substring(dot + 1).toLowerCase());
  return rank >= 0 ? rank : OTHER_RANK;
}

/** Drops build noise, then source extensions first and shallower paths before deeper ones. */
function cleanPaths(paths: string[], limit: number): string[] {
  const kept: string[] = [];
  const seen: string[] = [];
  for (let i = 0; i < paths.length; i++) {
    const path = paths[i];
    if (path.length === 0 || isNoisePath(path) || seen.indexOf(path) >= 0) {
      continue;
    }
    seen.push(path);
    kept.push(path);
  }
  kept.sort((a: string, b: string): number => {
    const byRank = extensionRank(a) - extensionRank(b);
    if (byRank !== 0) {
      return byRank;
    }
    const depth = pathSegments(a).length - pathSegments(b).length;
    if (depth !== 0) {
      return depth;
    }
    return a.localeCompare(b);
  });
  return kept.length > limit ? kept.slice(0, limit) : kept;
}

/**
 * The whole workspace's paths for the composer's `@` menu, hidden/build noise already dropped and
 * source extensions first. The host's `files.searchPaths` ranks its own capped slice alphabetically,
 * so an empty query leads with `AppScope/…` and `.hvigor`; one inventory read ranks locally instead.
 */
export async function listWorkspaceFilePaths(client: OrcaRpcClient, worktreeId: string,
  executionHost?: string): Promise<string[]> {
  const params = new WorktreeOnlyParams();
  params.worktree = 'id:' + worktreeId;
  const reply = await client.call<LegacyListReply>('files.list', params, executionHost);
  const files = reply.result.files !== undefined ? reply.result.files : [];
  const raw: string[] = [];
  for (let i = 0; i < files.length; i++) {
    const path = files[i].relativePath !== undefined ? files[i].relativePath : '';
    if (path.length > 0) {
      raw.push(path);
    }
  }
  return cleanPaths(raw, INVENTORY_LIMIT);
}

/** Case-insensitive substring match over the cleaned inventory, keeping its source-first order. */
export function filterFilePaths(paths: string[], query: string, limit: number): string[] {
  const needle = query.trim().toLowerCase();
  if (needle.length === 0) {
    return paths.length > limit ? paths.slice(0, limit) : paths;
  }
  const out: string[] = [];
  for (let i = 0; i < paths.length && out.length < limit; i++) {
    if (paths[i].toLowerCase().indexOf(needle) >= 0) {
      out.push(paths[i]);
    }
  }
  return out;
}