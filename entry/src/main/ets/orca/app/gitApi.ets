/**
 * Source-control RPCs for the native phone page.
 *
 * Every method goes through `service.rpcClient(executionHost)` like filesApi/botApi: a
 * paired desktop uses the primary client, a relayed server passes the top-level
 * `executionHost`. Wire names and params mirror
 * src/shared/rpc-contract/source-control/git-params.ts; the host replies are parsed here
 * into explicit classes because ArkTS has no structural typing.
 *
 * Not wired: `git.discoverCommitMessageModels` — it requires an agent id and the commit
 * sheet has no model picker, so it would have nothing to show. `git.generateCommitMessage`
 * is called with just the worktree (host defaults), only from the sheet's 生成 button.
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient } from '../protocol/rpc';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
/** Cell cap for the LCS diff; beyond it the pair renders as delete-all + add-all. */
const MAX_DIFF_CELLS: number = 200000;
const MAX_DIFF_LINES: number = 20000;

export const LINE_CONTEXT: string = 'context';
export const LINE_ADD: string = 'add';
export const LINE_DELETE: string = 'delete';

/** One row of `git.status`. `area` is staged | unstaged | untracked. */
export class GitChange {
  path: string = '';
  status: string = 'modified';
  area: string = 'unstaged';
  oldPath: string = '';
  added: number = -1;
  removed: number = -1;
  conflict: boolean = false;
}

export class GitUpstream {
  hasUpstream: boolean = false;
  name: string = '';
  ahead: number = 0;
  behind: number = 0;
}

export class GitStatus {
  entries: GitChange[] = [];
  branch: string = '';
  head: string = '';
  upstream: GitUpstream | undefined = undefined;
  readError: string = '';
}

export class GitBranches {
  current: string = '';
  branches: string[] = [];
}

export class GitCommitInfo {
  sha: string = '';
  shortSha: string = '';
  subject: string = '';
  author: string = '';
  timestamp: number = 0;
}

export class GitDiffInfo {
  original: string = '';
  modified: string = '';
  binary: boolean = false;
  tooLarge: boolean = false;
  mimeType: string = '';
}

export class GitDiffLine {
  kind: string = LINE_CONTEXT;
  text: string = '';
}

export class GitCommitOutcome {
  success: boolean = false;
  error: string = '';
}

export class GitGeneratedMessage {
  success: boolean = false;
  message: string = '';
  error: string = '';
  canceled: boolean = false;
}

// ---- wire shapes ----

class WorktreeParams {
  worktree: string = '';
}

class DiffParams extends WorktreeParams {
  filePath: string = '';
  staged: boolean = false;
  oldPath?: string;
}

class FileParams extends WorktreeParams {
  filePath: string = '';
}

class HistoryParams extends WorktreeParams {
  limit: number = 50;
}

class CheckoutParams extends WorktreeParams {
  branch: string = '';
}

class CommitParams extends WorktreeParams {
  message: string = '';
}

class CommitIdParams extends WorktreeParams {
  commitId: string = '';
}

interface StatusEntrySource {
  path?: string;
  status?: string;
  area?: string;
  oldPath?: string;
  added?: number;
  removed?: number;
  conflictStatus?: string;
  conflictKind?: string;
}

interface UpstreamSource {
  hasUpstream?: boolean;
  upstreamName?: string;
  ahead?: number;
  behind?: number;
}

interface StatusSource {
  entries?: StatusEntrySource[];
  branch?: string;
  head?: string;
  upstreamStatus?: UpstreamSource;
  readError?: string;
}

interface BranchesSource {
  current?: string | null;
  branches?: string[];
}

interface HistoryItemSource {
  id?: string;
  displayId?: string;
  subject?: string;
  author?: string;
  timestamp?: number;
}

interface HistorySource {
  items?: HistoryItemSource[];
}

interface DiffSource {
  kind?: string;
  originalContent?: string;
  modifiedContent?: string;
  originalIsBinary?: boolean;
  modifiedIsBinary?: boolean;
  tooLarge?: boolean;
  tooLargeForConnection?: boolean;
  mimeType?: string;
}

interface CommitSource {
  success?: boolean;
  error?: string;
}

interface GeneratedSource {
  success?: boolean;
  message?: string;
  error?: string;
  canceled?: boolean;
}

interface CommitCompareSource {
  entries?: StatusEntrySource[];
}

// ---- rpc plumbing (same host routing as mcpApi/botApi) ----

class GitRpc {
  client: OrcaRpcClient | undefined = undefined;
  executionHost: string | undefined = undefined;
}

function resolveRpc(service: ConnectionService, hostId: string): GitRpc {
  const rpc = new GitRpc();
  if (hostId.length === 0) {
    rpc.client = service.rpcClient();
    return rpc;
  }
  if (service.hasDirectSocket(hostId)) {
    rpc.client = service.rpcClient(hostId);
    return rpc;
  }
  rpc.client = service.rpcClient();
  rpc.executionHost = hostId;
  return rpc;
}

async function gitCall<T>(service: ConnectionService, hostId: string,
  method: string, params?: Object): Promise<T> {
  const rpc = resolveRpc(service, hostId);
  const client = rpc.client;
  if (client === undefined) {
    throw new Error('未连接到电脑');
  }
  const reply = await client.call<T>(method, params, rpc.executionHost);
  return reply.result;
}

function textOf(value: string | null | undefined): string {
  return value !== undefined && value !== null ? value : '';
}

function parseEntry(source: StatusEntrySource): GitChange {
  const change = new GitChange();
  change.path = textOf(source.path);
  change.status = textOf(source.status).length > 0 ? textOf(source.status) : 'modified';
  change.area = textOf(source.area).length > 0 ? textOf(source.area) : 'unstaged';
  change.oldPath = textOf(source.oldPath);
  change.added = source.added !== undefined ? source.added : -1;
  change.removed = source.removed !== undefined ? source.removed : -1;
  change.conflict = textOf(source.conflictStatus) === 'unresolved';
  return change;
}

// ---- reads ----

/** `git.status` — the change list plus branch/upstream facts the header shows. */
export async function loadStatus(service: ConnectionService, hostId: string,
  worktreeId: string): Promise<GitStatus> {
  const params = new WorktreeParams();
  params.worktree = 'id:' + worktreeId;
  const source = await gitCall<StatusSource>(service, hostId, 'git.status', params);
  const status = new GitStatus();
  const rows = source.entries !== undefined ? source.entries : [];
  for (let i = 0; i < rows.length; i++) {
    const change = parseEntry(rows[i]);
    if (change.path.length > 0) {
      status.entries.push(change);
    }
  }
  status.branch = textOf(source.branch);
  status.head = textOf(source.head);
  status.readError = textOf(source.readError);
  const upstream = source.upstreamStatus;
  if (upstream !== undefined && upstream !== null) {
    const info = new GitUpstream();
    info.hasUpstream = upstream.hasUpstream === true;
    info.name = textOf(upstream.upstreamName);
    info.ahead = upstream.ahead !== undefined ? upstream.ahead : 0;
    info.behind = upstream.behind !== undefined ? upstream.behind : 0;
    status.upstream = info;
  }
  hilog.info(DOMAIN, TAG, 'git.status ok entries=%{public}d branch=%{public}s',
    status.entries.length, status.branch);
  return status;
}

/** `git.diff` — full file contents for both sides; the page builds the line diff itself. */
export async function loadDiff(service: ConnectionService, hostId: string, worktreeId: string,
  filePath: string, staged: boolean, oldPath?: string): Promise<GitDiffInfo> {
  const params = new DiffParams();
  params.worktree = 'id:' + worktreeId;
  params.filePath = filePath;
  params.staged = staged;
  if (oldPath !== undefined && oldPath.length > 0) {
    params.oldPath = oldPath;
  }
  const source = await gitCall<DiffSource>(service, hostId, 'git.diff', params);
  const diff = new GitDiffInfo();
  diff.original = textOf(source.originalContent);
  diff.modified = textOf(source.modifiedContent);
  diff.binary = source.kind === 'binary' || source.originalIsBinary === true ||
    source.modifiedIsBinary === true;
  diff.tooLarge = source.tooLarge === true || source.tooLargeForConnection === true;
  diff.mimeType = textOf(source.mimeType);
  return diff;
}

/** `git.localBranches` — current branch plus the local names. */
export async function loadBranches(service: ConnectionService, hostId: string,
  worktreeId: string): Promise<GitBranches> {
  const params = new WorktreeParams();
  params.worktree = 'id:' + worktreeId;
  const source = await gitCall<BranchesSource>(service, hostId, 'git.localBranches', params);
  const out = new GitBranches();
  out.current = textOf(source.current);
  out.branches = source.branches !== undefined ? source.branches : [];
  return out;
}

/** `git.history` — newest commits first, no file lists (those come from commitCompare). */
export async function loadHistory(service: ConnectionService, hostId: string, worktreeId: string,
  limit: number): Promise<GitCommitInfo[]> {
  const params = new HistoryParams();
  params.worktree = 'id:' + worktreeId;
  params.limit = limit;
  const source = await gitCall<HistorySource>(service, hostId, 'git.history', params);
  const items = source.items !== undefined ? source.items : [];
  const out: GitCommitInfo[] = [];
  for (let i = 0; i < items.length; i++) {
    const row = items[i];
    const commit = new GitCommitInfo();
    commit.sha = textOf(row.id);
    const display = textOf(row.displayId);
    commit.shortSha = display.length > 0 ? display
      : (commit.sha.length > 7 ? commit.sha.substring(0, 7) : commit.sha);
    commit.subject = textOf(row.subject);
    commit.author = textOf(row.author);
    commit.timestamp = row.timestamp !== undefined ? row.timestamp : 0;
    out.push(commit);
  }
  return out;
}

/** `git.commitCompare` — the files one commit touched. */
export async function loadCommitFiles(service: ConnectionService, hostId: string,
  worktreeId: string, commitId: string): Promise<GitChange[]> {
  const params = new CommitIdParams();
  params.worktree = 'id:' + worktreeId;
  params.commitId = commitId;
  const source = await gitCall<CommitCompareSource>(service, hostId, 'git.commitCompare', params);
  const rows = source.entries !== undefined ? source.entries : [];
  const out: GitChange[] = [];
  for (let i = 0; i < rows.length; i++) {
    const change = parseEntry(rows[i]);
    change.area = 'staged';
    if (change.path.length > 0) {
      out.push(change);
    }
  }
  return out;
}

/** `git.upstreamStatus` — ahead/behind after a fetch or when status omits it. */
export async function loadUpstream(service: ConnectionService, hostId: string,
  worktreeId: string): Promise<GitUpstream> {
  const params = new WorktreeParams();
  params.worktree = 'id:' + worktreeId;
  const source = await gitCall<UpstreamSource>(service, hostId, 'git.upstreamStatus', params);
  const info = new GitUpstream();
  info.hasUpstream = source.hasUpstream === true;
  info.name = textOf(source.upstreamName);
  info.ahead = source.ahead !== undefined ? source.ahead : 0;
  info.behind = source.behind !== undefined ? source.behind : 0;
  return info;
}

// ---- writes ----

export async function stagePath(service: ConnectionService, hostId: string, worktreeId: string,
  filePath: string): Promise<void> {
  const params = new FileParams();
  params.worktree = 'id:' + worktreeId;
  params.filePath = filePath;
  await gitCall<Object>(service, hostId, 'git.stage', params);
}

export async function unstagePath(service: ConnectionService, hostId: string, worktreeId: string,
  filePath: string): Promise<void> {
  const params = new FileParams();
  params.worktree = 'id:' + worktreeId;
  params.filePath = filePath;
  await gitCall<Object>(service, hostId, 'git.unstage', params);
}

class BulkPathsParams extends WorktreeParams {
  filePaths: string[] = [];
}

export async function bulkStage(service: ConnectionService, hostId: string, worktreeId: string,
  filePaths: string[]): Promise<void> {
  const params = new BulkPathsParams();
  params.worktree = 'id:' + worktreeId;
  params.filePaths = filePaths;
  await gitCall<Object>(service, hostId, 'git.bulkStage', params);
}

export async function bulkUnstage(service: ConnectionService, hostId: string, worktreeId: string,
  filePaths: string[]): Promise<void> {
  const params = new BulkPathsParams();
  params.worktree = 'id:' + worktreeId;
  params.filePaths = filePaths;
  await gitCall<Object>(service, hostId, 'git.bulkUnstage', params);
}

/** Discards working-tree edits for one path; the page must confirm first. */
export async function discardPath(service: ConnectionService, hostId: string, worktreeId: string,
  filePath: string): Promise<void> {
  const params = new FileParams();
  params.worktree = 'id:' + worktreeId;
  params.filePath = filePath;
  await gitCall<Object>(service, hostId, 'git.discard', params);
}

/** `git.commit` replies in-band: success false carries the host's refusal text. */
export async function commitStaged(service: ConnectionService, hostId: string, worktreeId: string,
  message: string): Promise<GitCommitOutcome> {
  const params = new CommitParams();
  params.worktree = 'id:' + worktreeId;
  params.message = message;
  const source = await gitCall<CommitSource>(service, hostId, 'git.commit', params);
  const outcome = new GitCommitOutcome();
  outcome.success = source.success === true;
  outcome.error = textOf(source.error);
  return outcome;
}

export async function checkoutBranch(service: ConnectionService, hostId: string,
  worktreeId: string, branch: string): Promise<void> {
  const params = new CheckoutParams();
  params.worktree = 'id:' + worktreeId;
  params.branch = branch;
  await gitCall<Object>(service, hostId, 'git.checkout', params);
}

export async function pull(service: ConnectionService, hostId: string,
  worktreeId: string): Promise<void> {
  const params = new WorktreeParams();
  params.worktree = 'id:' + worktreeId;
  await gitCall<Object>(service, hostId, 'git.pull', params);
}

export async function push(service: ConnectionService, hostId: string,
  worktreeId: string): Promise<void> {
  const params = new WorktreeParams();
  params.worktree = 'id:' + worktreeId;
  await gitCall<Object>(service, hostId, 'git.push', params);
}

export async function fetchRemote(service: ConnectionService, hostId: string,
  worktreeId: string): Promise<void> {
  const params = new WorktreeParams();
  params.worktree = 'id:' + worktreeId;
  await gitCall<Object>(service, hostId, 'git.fetch', params);
}

/** `git.generateCommitMessage` — the host's configured agent writes the message. */
export async function generateCommitMessage(service: ConnectionService, hostId: string,
  worktreeId: string): Promise<GitGeneratedMessage> {
  const params = new WorktreeParams();
  params.worktree = 'id:' + worktreeId;
  const source = await gitCall<GeneratedSource>(service, hostId, 'git.generateCommitMessage',
    params);
  const out = new GitGeneratedMessage();
  out.success = source.success === true;
  out.message = textOf(source.message);
  out.error = textOf(source.error);
  out.canceled = source.canceled === true;
  return out;
}

// ---- local diff ----

function splitLines(content: string): string[] {
  if (content.length === 0) {
    return [];
  }
  const raw = content.split('\n');
  if (content.endsWith('\n')) {
    raw.pop();
  }
  for (let i = 0; i < raw.length; i++) {
    if (raw[i].endsWith('\r')) {
      raw[i] = raw[i].substring(0, raw[i].length - 1);
    }
  }
  return raw;
}

function pushLine(lines: GitDiffLine[], kind: string, text: string): boolean {
  const line = new GitDiffLine();
  line.kind = kind;
  line.text = text;
  lines.push(line);
  return lines.length > MAX_DIFF_LINES;
}

/**
 * LCS line diff over the two full texts, capped so a huge file cannot stall the UI.
 * Past the cell cap it degrades to delete-all + add-all, which is still readable.
 */
export function buildDiffLines(original: string, modified: string): GitDiffLine[] {
  const oldLines = splitLines(original);
  const newLines = splitLines(modified);
  const lines: GitDiffLine[] = [];
  const cells = (oldLines.length + 1) * (newLines.length + 1);
  if (cells > MAX_DIFF_CELLS) {
    for (let i = 0; i < oldLines.length; i++) {
      if (pushLine(lines, LINE_DELETE, oldLines[i])) {
        return lines;
      }
    }
    for (let j = 0; j < newLines.length; j++) {
      if (pushLine(lines, LINE_ADD, newLines[j])) {
        return lines;
      }
    }
    return lines;
  }
  const width = newLines.length + 1;
  const dp = new Uint32Array(cells);
  for (let i = oldLines.length - 1; i >= 0; i--) {
    for (let j = newLines.length - 1; j >= 0; j--) {
      dp[i * width + j] = oldLines[i] === newLines[j]
        ? dp[(i + 1) * width + j + 1] + 1
        : Math.max(dp[(i + 1) * width + j], dp[i * width + j + 1]);
    }
  }
  let i: number = 0;
  let j: number = 0;
  while (i < oldLines.length && j < newLines.length) {
    if (oldLines[i] === newLines[j]) {
      if (pushLine(lines, LINE_CONTEXT, oldLines[i])) {
        return lines;
      }
      i++;
      j++;
    } else if (dp[(i + 1) * width + j] >= dp[i * width + j + 1]) {
      if (pushLine(lines, LINE_DELETE, oldLines[i])) {
        return lines;
      }
      i++;
    } else {
      if (pushLine(lines, LINE_ADD, newLines[j])) {
        return lines;
      }
      j++;
    }
  }
  while (i < oldLines.length) {
    if (pushLine(lines, LINE_DELETE, oldLines[i])) {
      return lines;
    }
    i++;
  }
  while (j < newLines.length) {
    if (pushLine(lines, LINE_ADD, newLines[j])) {
      return lines;
    }
    j++;
  }
  return lines;
}