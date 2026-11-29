/**
 * Agent history (AI Vault) reads for the phone.
 *
 * Every call goes through `service.rpcClient(executionHost)`: the host that owns the
 * transcripts answers, whether it is the paired desktop (`''`), a directly paired computer,
 * or a relayed server reached through the primary socket's top-level `executionHost`.
 *
 * Wire shapes: orca/src/shared/rpc-contract/ai-vault/ai-vault-params.ts and
 * src/shared/ai-vault/search/ai-vault-search-contract.ts.
 */
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient } from '../protocol/rpc';

/** A host scans on demand; mobile gives a busy host 150 s, far past the default call budget. */
const LIST_TIMEOUT_MS: number = 150000;
const SEARCH_TIMEOUT_MS: number = 60000;

const SEARCH_UNAVAILABLE_DISABLED: string = '索引未开启';
const UNTITLED: string = '未命名会话';

export const HISTORY_PHASE_IDLE: string = 'idle';
export const HISTORY_PHASE_INDEXING: string = 'indexing';
export const HISTORY_PHASE_CURRENT: string = 'current';
export const HISTORY_PHASE_DEGRADED: string = 'degraded';
export const HISTORY_PHASE_CLOSED: string = 'closed';

export const SEARCH_KIND_RESULTS: string = 'results';
export const SEARCH_KIND_UNAVAILABLE: string = 'unavailable';

// ---- row models ----

export class HistoryPreviewMessage {
  role: string = '';
  text: string = '';
}

export class HistorySessionInfo {
  agent: string = '';
  sessionId: string = '';
  title: string = '';
  branch: string = '';
  cwd: string = '';
  /** Empty on a full-text-only hit: the host does not send a transcript path with search. */
  filePath: string = '';
  codexHome: string = '';
  /** Epoch ms from `updatedAt`, else `modifiedAt`; 0 when neither parses. */
  updatedAt: number = 0;
  messageCount: number = 0;
  /** The host's own resume line for this session; empty when it could not build one. */
  resumeCommand: string = '';
  lastUserPrompt: string = '';
  previewMessages: HistoryPreviewMessage[] = [];
  /** A search hit that no loaded row matched, so it has no file path and cannot resume. */
  fromSearchOnly: boolean = false;
}

export class HistoryStatusInfo {
  enabled: boolean = false;
  /** idle | indexing | current | degraded | closed */
  phase: string = HISTORY_PHASE_IDLE;
  filesIndexed: number = 0;
  filesDue: number = 0;
  filesFailed: number = 0;
  messagesIndexed: number = 0;
}

export class HistorySearchResult {
  /** results | stale-cursor | malformed-cursor | unavailable */
  kind: string = '';
  hits: HistorySessionInfo[] = [];
  hasMore: boolean = false;
  /** disabled | not-ready | no-service | scope-unknown | unsupported-agent */
  reason: string = '';
}

export class HistoryResumeInfo {
  useRealCodexHome: boolean = false;
  substituteCodexHome: string = '';
  forkedAgent: string = '';
}

export class HistoryHandoffInfo {
  focused: string = '';
  full: string = '';
}

// ---- wire shapes ----

interface WirePreviewMessage {
  role?: string;
  text?: string;
}

interface WireSession {
  agent?: string;
  sessionId?: string;
  title?: string;
  branch?: string | null;
  cwd?: string | null;
  filePath?: string;
  codexHome?: string | null;
  updatedAt?: string | null;
  modifiedAt?: string;
  messageCount?: number;
  resumeCommand?: string;
  lastUserPrompt?: string | null;
  previewMessages?: WirePreviewMessage[];
}

interface WireListResult {
  sessions?: WireSession[];
  unchanged?: boolean;
}

interface WireStatus {
  enabled?: boolean;
  phase?: string;
  filesIndexed?: number;
  filesDue?: number;
  filesFailed?: number;
  messagesIndexed?: number;
}

interface WireSearchEvidence {
  snippet?: string;
}

interface WireHit {
  agent?: string;
  sessionId?: string;
  title?: string;
  branch?: string | null;
  cwd?: string | null;
  updatedAt?: string | null;
  messageCount?: number;
  resumeCommand?: string;
  evidence?: WireSearchEvidence | null;
}

interface WireSearchPage {
  hasMore?: boolean;
}

interface WireSearchResponse {
  kind?: string;
  hits?: WireHit[];
  page?: WireSearchPage;
  reason?: string;
}

interface WireForkedSession {
  agent?: string;
}

interface WireResumeResult {
  useRealCodexHome?: boolean;
  substituteCodexHome?: string;
  forkedSession?: WireForkedSession;
}

interface WireHandoffPrompts {
  focused?: string;
  full?: string;
}

// ---- request shapes ----

class ListParams {
  limit: number = 200;
  /** IDE transcripts continue in a new CLI conversation, same as desktop History. */
  includeAntigravityIdeSessions: boolean = true;
}

class SearchParams {
  query: string = '';
  limit: number = 50;
  freshness: string = 'indexed';
}

class ResumeParams {
  agent: string = '';
  filePath: string = '';
  codexHome: string | null = null;
  sessionId?: string;
}

class HandoffPreviewParam {
  role: string = '';
  text: string = '';
}

class HandoffPromptParams {
  agent: string = '';
  filePath: string = '';
  title: string = '';
  cwd: string | null = null;
  lastUserPrompt?: string | null;
  previewMessages: HandoffPreviewParam[] = [];
  sessionId?: string;
}

class NoParams {
}

// ---- plumbing ----

async function historyCall<T>(service: ConnectionService, hostId: string, method: string,
  params?: Object, timeoutMs?: number): Promise<T> {
  const client = connectedClient(service, hostId);
  const reply = await client.call<T>(method, params, hostId, timeoutMs);
  return reply.result;
}

function connectedClient(service: ConnectionService, hostId: string): OrcaRpcClient {
  try {
    return service.rpcClient(hostId);
  } catch (err) {
    throw new Error('未连接到电脑');
  }
}

function textOf(value: string | null | undefined): string {
  return value !== undefined && value !== null ? value : '';
}

function numOf(value: number | null | undefined): number {
  return value !== undefined && value !== null ? value : 0;
}

function timeOf(value: string | null | undefined): number {
  if (value === undefined || value === null || value.length === 0) {
    return 0;
  }
  const ms = Date.parse(value);
  return Number.isFinite(ms) ? ms : 0;
}

/** First conversational line in the previews, used when the host sent no title. */
function firstPromptLine(previews: WirePreviewMessage[]): string {
  for (let i = 0; i < previews.length; i++) {
    const role = textOf(previews[i].role);
    const text = textOf(previews[i].text).trim();
    if (text.length > 0 && (role === 'user' || role === 'assistant')) {
      return text;
    }
  }
  return '';
}

function lastTurnLine(previews: WirePreviewMessage[]): string {
  for (let i = previews.length - 1; i >= 0; i--) {
    const role = textOf(previews[i].role);
    const text = textOf(previews[i].text).trim();
    if (text.length > 0 && (role === 'user' || role === 'assistant')) {
      return text;
    }
  }
  return '';
}

function parseSession(source: WireSession): HistorySessionInfo {
  const info = new HistorySessionInfo();
  info.agent = textOf(source.agent);
  info.sessionId = textOf(source.sessionId);
  info.title = textOf(source.title);
  info.branch = textOf(source.branch);
  info.cwd = textOf(source.cwd);
  info.filePath = textOf(source.filePath);
  info.codexHome = textOf(source.codexHome);
  const updated = timeOf(source.updatedAt);
  info.updatedAt = updated > 0 ? updated : timeOf(source.modifiedAt);
  info.messageCount = numOf(source.messageCount);
  info.resumeCommand = textOf(source.resumeCommand);
  info.lastUserPrompt = textOf(source.lastUserPrompt);

  const previews = source.previewMessages !== undefined && source.previewMessages !== null
    ? source.previewMessages : [];
  for (let i = 0; i < previews.length; i++) {
    const message = new HistoryPreviewMessage();
    message.role = textOf(previews[i].role);
    message.text = textOf(previews[i].text);
    info.previewMessages.push(message);
  }
  return info;
}

function parseHit(source: WireHit): HistorySessionInfo {
  const info = new HistorySessionInfo();
  info.agent = textOf(source.agent);
  info.sessionId = textOf(source.sessionId);
  info.title = textOf(source.title);
  info.branch = textOf(source.branch);
  info.cwd = textOf(source.cwd);
  info.updatedAt = timeOf(source.updatedAt);
  info.messageCount = numOf(source.messageCount);
  info.resumeCommand = textOf(source.resumeCommand);
  info.fromSearchOnly = true;
  const evidence = source.evidence !== undefined && source.evidence !== null
    ? source.evidence : undefined;
  if (evidence !== undefined) {
    const snippet = textOf(evidence.snippet);
    if (snippet.length > 0) {
      const message = new HistoryPreviewMessage();
      message.role = 'assistant';
      message.text = snippet;
      info.previewMessages.push(message);
    }
  }
  return info;
}

// ---- reads ----

/** Whether the host's index is built and usable; a host without search leaves it `idle`. */
export async function readHistoryStatus(service: ConnectionService,
  hostId: string): Promise<HistoryStatusInfo> {
  const result = await historyCall<WireStatus>(service, hostId, 'aiVault.searchStatus', new NoParams());
  const info = new HistoryStatusInfo();
  info.enabled = result.enabled === true;
  info.phase = textOf(result.phase).length > 0 ? textOf(result.phase) : HISTORY_PHASE_IDLE;
  info.filesIndexed = numOf(result.filesIndexed);
  info.filesDue = numOf(result.filesDue);
  info.filesFailed = numOf(result.filesFailed);
  info.messagesIndexed = numOf(result.messagesIndexed);
  return info;
}

/** Recent sessions; the host's own recency cap decides which rows survive. */
export async function readHistorySessions(service: ConnectionService,
  hostId: string): Promise<HistorySessionInfo[]> {
  const result = await historyCall<WireListResult>(service, hostId, 'aiVault.listSessions',
    new ListParams(), LIST_TIMEOUT_MS);
  const out: HistorySessionInfo[] = [];
  const sessions = result.sessions !== undefined && result.sessions !== null ? result.sessions : [];
  for (let i = 0; i < sessions.length; i++) {
    out.push(parseSession(sessions[i]));
  }
  return out;
}

/** Full-text search over the host's index; hits carry no transcript path. */
export async function searchHistorySessions(service: ConnectionService, hostId: string,
  query: string): Promise<HistorySearchResult> {
  const request = new SearchParams();
  request.query = query;
  const result = await historyCall<WireSearchResponse>(service, hostId, 'aiVault.searchSessions',
    request, SEARCH_TIMEOUT_MS);
  const out = new HistorySearchResult();
  out.kind = textOf(result.kind);
  out.reason = textOf(result.reason);
  const page = result.page !== undefined && result.page !== null ? result.page : undefined;
  out.hasMore = page !== undefined && page.hasMore === true;
  const hits = result.hits !== undefined && result.hits !== null ? result.hits : [];
  for (let i = 0; i < hits.length; i++) {
    out.hits.push(parseHit(hits[i]));
  }
  return out;
}

/** Prepares a session for a terminal resume; the row's own `resumeCommand` is what the user copies. */
export async function prepareHistoryResume(service: ConnectionService, hostId: string,
  session: HistorySessionInfo): Promise<HistoryResumeInfo> {
  const request = new ResumeParams();
  request.agent = session.agent;
  request.filePath = session.filePath;
  request.codexHome = session.codexHome.length > 0 ? session.codexHome : null;
  if (session.sessionId.length > 0) {
    request.sessionId = session.sessionId;
  }
  const result = await historyCall<WireResumeResult>(service, hostId,
    'aiVault.prepareSessionResume', request);
  const info = new HistoryResumeInfo();
  info.useRealCodexHome = result.useRealCodexHome === true;
  info.substituteCodexHome = textOf(result.substituteCodexHome);
  const forked = result.forkedSession !== undefined && result.forkedSession !== null
    ? result.forkedSession : undefined;
  info.forkedAgent = forked !== undefined ? textOf(forked.agent) : '';
  return info;
}

/** The host builds desktop's hand-off prompt from the row the phone shows. */
export async function prepareHistoryHandoff(service: ConnectionService, hostId: string,
  session: HistorySessionInfo): Promise<HistoryHandoffInfo> {
  const request = new HandoffPromptParams();
  request.agent = session.agent;
  request.filePath = session.filePath;
  request.title = session.title.length > 0 ? session.title : displayTitle(session);
  request.cwd = session.cwd.length > 0 ? session.cwd : null;
  if (session.lastUserPrompt.length > 0) {
    request.lastUserPrompt = session.lastUserPrompt;
  }
  if (session.sessionId.length > 0) {
    request.sessionId = session.sessionId;
  }
  for (let i = 0; i < session.previewMessages.length; i++) {
    const preview = new HandoffPreviewParam();
    preview.role = session.previewMessages[i].role.length > 0
      ? session.previewMessages[i].role : 'unknown';
    preview.text = session.previewMessages[i].text;
    request.previewMessages.push(preview);
  }
  const result = await historyCall<WireHandoffPrompts>(service, hostId,
    'aiVault.prepareSessionHandoffPrompt', request);
  const info = new HistoryHandoffInfo();
  info.focused = textOf(result.focused);
  info.full = textOf(result.full);
  return info;
}

// ---- display helpers ----

const AGENT_LABELS: Record<string, string> = {
  'claude': 'Claude',
  'codebuddy': 'CodeBuddy',
  'qoder': 'Qoder',
  'codex': 'Codex',
  'hermes': 'Hermes',
  'pi': 'Pi',
  'omp': 'OMP',
  'prime-agent': 'Prime Agent',
  'cursor': 'Cursor',
  'antigravity': 'Antigravity',
  'rovo': 'Rovo Dev',
  'copilot': 'GitHub Copilot',
  'opencode': 'OpenCode',
  'opencode2': 'OpenCode 2',
  'zcode': 'ZCode',
  'grok': 'Grok',
  'openclaw': 'OpenClaw',
  'devin': 'Devin',
  'droid': 'Droid',
  'cline': 'Cline',
  'kimi': 'Kimi',
  'muse': 'Muse',
  'jcode': 'Jcode',
  'kiro': 'Kiro'
};

export function historyAgentLabel(agent: string): string {
  const label = AGENT_LABELS[agent];
  return label !== undefined ? label : (agent.length > 0 ? agent : 'Agent');
}

/** The title the row shows: the host's own, else the session's opening ask. */
export function displayTitle(session: HistorySessionInfo): string {
  if (session.title.length > 0) {
    return session.title;
  }
  const first = firstPromptLine(session.previewMessages);
  if (first.length > 0) {
    return first;
  }
  if (session.lastUserPrompt.length > 0) {
    return session.lastUserPrompt;
  }
  return UNTITLED;
}

/** The detail sheet's body: the newest conversational line. */
export function displaySummary(session: HistorySessionInfo): string {
  const last = lastTurnLine(session.previewMessages);
  if (last.length > 0) {
    return last;
  }
  if (session.lastUserPrompt.length > 0) {
    return session.lastUserPrompt;
  }
  return '';
}

/** Second line under a row: the worktree branch, else the directory. */
export function displayWhere(session: HistorySessionInfo): string {
  if (session.branch.length > 0) {
    return session.branch;
  }
  if (session.cwd.length > 0) {
    const slash = session.cwd.lastIndexOf('/');
    const name = slash >= 0 ? session.cwd.substring(slash + 1) : session.cwd;
    return name.length > 0 ? name : session.cwd;
  }
  return '';
}

export function historyStatusText(status: HistoryStatusInfo): string {
  if (!status.enabled && status.phase === HISTORY_PHASE_IDLE) {
    return '历史索引未开启：在电脑上的 Orca 设置里开启会话搜索后，这里可以全文搜索。';
  }
  if (status.phase === HISTORY_PHASE_IDLE) {
    return '索引尚未建立：电脑端打开一次历史记录后即可搜索。';
  }
  if (status.phase === HISTORY_PHASE_INDEXING) {
    return '正在建立索引，还有 ' + status.filesDue + ' 个文件待处理；可以先浏览最近会话。';
  }
  if (status.phase === HISTORY_PHASE_DEGRADED) {
    return '索引部分不可用（' + status.filesFailed + ' 个文件失败），搜索结果可能不全。';
  }
  if (status.phase === HISTORY_PHASE_CLOSED) {
    return '索引服务已关闭；最近会话仍可浏览。';
  }
  return '已索引 ' + status.filesIndexed + ' 个文件'
    + (status.messagesIndexed > 0 ? ' / ' + status.messagesIndexed + ' 条消息' : '') + '。';
}

export function searchUnavailableText(reason: string): string {
  if (reason === 'not-ready') {
    return '索引还在构建，稍后再试。';
  }
  if (reason === 'no-service') {
    return '这台电脑没有搜索服务。';
  }
  if (reason === 'scope-unknown') {
    return '找不到搜索范围。';
  }
  if (reason === 'unsupported-agent') {
    return '这台电脑不支持该 Agent 的搜索。';
  }
  if (reason === 'disabled') {
    return SEARCH_UNAVAILABLE_DISABLED;
  }
  return '搜索暂不可用。';
}