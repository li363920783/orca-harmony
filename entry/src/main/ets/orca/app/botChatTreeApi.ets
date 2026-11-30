/**
 * The bot's chats and their workers, read from its host: `bots.chatTree`, the new Home Chat
 * (`bots.chat.reset`), marking a thread seen (`bots.chats.seen`) and searching
 * (`bots.chats.search`). Same host resolution as `botApi`.
 */
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient } from '../protocol/rpc';

class BotRpc {
  client: OrcaRpcClient | undefined = undefined;
  executionHost: string | undefined = undefined;
}

function resolveRpc(service: ConnectionService, hostId: string): BotRpc {
  const rpc = new BotRpc();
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

async function botCall<T>(service: ConnectionService, hostId: string,
  method: string, params?: Object, timeoutMs?: number): Promise<T> {
  const rpc = resolveRpc(service, hostId);
  const client = rpc.client;
  if (client === undefined) {
    throw new Error('未连接到电脑');
  }
  const reply = await client.call<T>(method, params, rpc.executionHost, timeoutMs);
  return reply.result;
}

/** The pane address of a chat's conversation; mirrors the host's `chatPaneKey`. */
const CHAT_PANE_PREFIX: string = 'structured-agent-session-';

/** One worker a chat started. */
export class BotWorker {
  key: string = '';
  title: string = '';
  branch: string = '';
  /** running | needs-you | asking-bot | unreachable | done | failed */
  state: string = '';
  startedAt: number = 0;
  settledAt: number = 0;
  worktreeId: string = '';
  /** Where the worker landed when it was handed to another worktree. */
  placedWorktreeId: string = '';
  paneKey: string = '';
  note: string = '';
  dispatchId: string = '';
  hostId: string = '';
  agent: string = '';
  summary: string = '';
}

/** A terminal-only automation run a chat row opens instead of a conversation. */
export class BotChatRun {
  automationId: string = '';
  runId: string = '';
  worktreeId: string = '';
  paneKey: string = '';
}

export class BotChatNode {
  chatId: string = '';
  title: string = '';
  /** home | slack | linear | github | automation | side */
  origin: string = 'side';
  originLabel: string = '';
  /** replying | needs-you | idle */
  live: string = 'idle';
  /** Set when a /clear moved the chat past `chatId`; that session is the live one. */
  liveSessionId: string = '';
  lastActiveAt: number = 0;
  unread: boolean = false;
  closed: boolean = false;
  unseen: boolean = false;
  preview: string = '';
  run: BotChatRun | undefined = undefined;
  running: BotWorker[] = [];
  runningTotal: number = 0;
  finished: BotWorker[] = [];
  finishedTotal: number = 0;
  failedTotal: number = 0;
}

// ---- source shapes (only the fields read below) ----

interface RunSource {
  automationId?: string | null;
  runId?: string | null;
  worktreeId?: string | null;
  paneKey?: string | null;
}

interface WorkerSource {
  key?: string | null;
  title?: string | null;
  branch?: string | null;
  state?: string | null;
  startedAt?: number | null;
  settledAt?: number | null;
  worktreeId?: string | null;
  placedWorktreeId?: string | null;
  paneKey?: string | null;
  note?: string | null;
  dispatchId?: string | null;
  hostId?: string | null;
  agent?: string | null;
  summary?: string | null;
}

interface ChatSource {
  chatId?: string | null;
  title?: string | null;
  origin?: string | null;
  originLabel?: string | null;
  live?: string | null;
  liveSessionId?: string | null;
  lastActiveAt?: number | null;
  unread?: boolean | null;
  closed?: boolean | null;
  unseen?: boolean | null;
  preview?: string | null;
  run?: RunSource | null;
  running?: WorkerSource[] | null;
  runningTotal?: number | null;
  finished?: WorkerSource[] | null;
  finishedTotal?: number | null;
  failedTotal?: number | null;
}

interface TreeSource {
  chats?: ChatSource[] | null;
}

interface SearchMatchSource {
  chatId?: string | null;
  workerKeys?: string[] | null;
}

interface SearchSource {
  chats?: ChatSource[] | null;
  matches?: SearchMatchSource[] | null;
  more?: number | null;
}

interface ResetSource {
  sessionId?: string | null;
}

interface SeenReplySource {
  ok?: boolean | null;
}

function textOf(value: string | null | undefined): string {
  return value !== undefined && value !== null ? value : '';
}

function numOf(value: number | null | undefined): number {
  return value !== undefined && value !== null ? value : 0;
}

function hasText(value: string | null | undefined): boolean {
  return value !== undefined && value !== null && value.length > 0;
}

function parseWorker(source: WorkerSource): BotWorker {
  const worker = new BotWorker();
  worker.key = textOf(source.key);
  worker.title = textOf(source.title);
  worker.branch = textOf(source.branch);
  worker.state = hasText(source.state) ? textOf(source.state) : 'done';
  worker.startedAt = numOf(source.startedAt);
  worker.settledAt = numOf(source.settledAt);
  worker.worktreeId = textOf(source.worktreeId);
  worker.placedWorktreeId = textOf(source.placedWorktreeId);
  worker.paneKey = textOf(source.paneKey);
  worker.note = textOf(source.note);
  worker.dispatchId = textOf(source.dispatchId);
  worker.hostId = textOf(source.hostId);
  worker.agent = textOf(source.agent);
  worker.summary = textOf(source.summary);
  return worker;
}

function parseWorkers(list: WorkerSource[] | null | undefined): BotWorker[] {
  const out: BotWorker[] = [];
  const rows = list !== undefined && list !== null ? list : [];
  for (let i = 0; i < rows.length; i++) {
    out.push(parseWorker(rows[i]));
  }
  return out;
}

function parseChat(source: ChatSource): BotChatNode {
  const chat = new BotChatNode();
  chat.chatId = textOf(source.chatId);
  chat.title = textOf(source.title);
  chat.origin = hasText(source.origin) ? textOf(source.origin) : 'side';
  chat.originLabel = textOf(source.originLabel);
  chat.live = hasText(source.live) ? textOf(source.live) : 'idle';
  chat.liveSessionId = textOf(source.liveSessionId);
  chat.lastActiveAt = numOf(source.lastActiveAt);
  chat.unread = source.unread === true;
  chat.closed = source.closed === true;
  chat.unseen = source.unseen === true;
  chat.preview = textOf(source.preview);
  if (source.run !== undefined && source.run !== null) {
    const run = new BotChatRun();
    run.automationId = textOf(source.run.automationId);
    run.runId = textOf(source.run.runId);
    run.worktreeId = textOf(source.run.worktreeId);
    run.paneKey = textOf(source.run.paneKey);
    chat.run = run;
  }
  chat.running = parseWorkers(source.running);
  chat.runningTotal = numOf(source.runningTotal);
  chat.finished = parseWorkers(source.finished);
  chat.finishedTotal = numOf(source.finishedTotal);
  chat.failedTotal = numOf(source.failedTotal);
  return chat;
}

function parseChats(list: ChatSource[] | null | undefined): BotChatNode[] {
  const out: BotChatNode[] = [];
  const rows = list !== undefined && list !== null ? list : [];
  for (let i = 0; i < rows.length; i++) {
    out.push(parseChat(rows[i]));
  }
  return out;
}

/** The session a chat's pane key addresses, or '' for any other pane key. */
export function paneKeySessionId(paneKey: string): string {
  if (!paneKey.startsWith(CHAT_PANE_PREFIX)) {
    return '';
  }
  const separator = paneKey.lastIndexOf(':');
  if (separator <= CHAT_PANE_PREFIX.length) {
    return '';
  }
  return paneKey.substring(CHAT_PANE_PREFIX.length, separator);
}

function chatWaitsOnOwner(chat: BotChatNode): boolean {
  if (chat.live === 'needs-you') {
    return true;
  }
  for (let i = 0; i < chat.running.length; i++) {
    if (chat.running[i].state === 'needs-you') {
      return true;
    }
  }
  return false;
}

function chatRank(chat: BotChatNode): number {
  if (chat.origin === 'home' && !chat.closed) {
    return 0;
  }
  if (chat.closed) {
    return 4;
  }
  return chatWaitsOnOwner(chat) ? 1 : (chat.live === 'replying' ? 2 : 3);
}

/** Home pinned, then chats waiting on the owner, then replying, then newest; closed last. */
export function orderBotChats(chats: BotChatNode[]): BotChatNode[] {
  const out: BotChatNode[] = [];
  for (let i = 0; i < chats.length; i++) {
    out.push(chats[i]);
  }
  out.sort((a: BotChatNode, b: BotChatNode): number => {
    const rankA = chatRank(a);
    const rankB = chatRank(b);
    if (rankA !== rankB) {
      return rankA - rankB;
    }
    return b.lastActiveAt - a.lastActiveAt;
  });
  return out;
}

/** A chat's workers still running, not counting those waiting on the owner or out of sight. */
export function chatRunningCount(chat: BotChatNode): number {
  let notRunning = 0;
  for (let i = 0; i < chat.running.length; i++) {
    const state = chat.running[i].state;
    if (state === 'needs-you' || state === 'unreachable') {
      notRunning++;
    }
  }
  return chat.runningTotal - notRunning;
}

export function chatWaitingCount(chat: BotChatNode): number {
  let waiting = 0;
  for (let i = 0; i < chat.running.length; i++) {
    if (chat.running[i].state === 'needs-you') {
      waiting++;
    }
  }
  return waiting;
}

/** The session that runs a chat now: the live successor after a /clear, else the chat itself. */
export function chatSessionId(chat: BotChatNode): string {
  return chat.liveSessionId.length > 0 ? chat.liveSessionId : chat.chatId;
}

class FinishedCursor {
  at: number = 0;
  key: string = '';
}

class TreeRequest {
  botId: string = '';
  chatId: string | undefined = undefined;
  finishedAfter: FinishedCursor | undefined = undefined;
}

/** The bot's chats with their workers; a `chatId` reads that chat's next page of finished workers. */
export async function readBotChatTree(service: ConnectionService, hostId: string,
  botId: string, chatId: string, cursorAt: number, cursorKey: string): Promise<BotChatNode[]> {
  const request = new TreeRequest();
  request.botId = botId;
  if (chatId.length > 0) {
    request.chatId = chatId;
  }
  if (cursorKey.length > 0) {
    const cursor = new FinishedCursor();
    cursor.at = cursorAt;
    cursor.key = cursorKey;
    request.finishedAfter = cursor;
  }
  const result = await botCall<TreeSource>(service, hostId, 'bots.chatTree', request);
  return parseChats(result.chats);
}

class BotIdOnlyRequest {
  botId: string = '';
}

class StartRequest {
  botId: string = '';
  agent: string | undefined = undefined;
}

/** Starts a new Home Chat; the old conversation stays in the list as a closed chat. */
export async function resetBotHomeChat(service: ConnectionService, hostId: string,
  botId: string): Promise<string> {
  const request = new BotIdOnlyRequest();
  request.botId = botId;
  const result = await botCall<ResetSource>(service, hostId, 'bots.chat.reset', request);
  return textOf(result.sessionId);
}

/** Starts a new side chat with one of the bot's agents; the home chat is untouched. */
export async function startBotSideChat(service: ConnectionService, hostId: string,
  botId: string, agent: string): Promise<string> {
  const request = new StartRequest();
  request.botId = botId;
  if (agent.length > 0) {
    request.agent = agent;
  }
  const result = await botCall<ResetSource>(service, hostId, 'bots.session.start', request);
  return textOf(result.sessionId);
}

class SeenRequest {
  sessionIds: string[] = [];
}

/** A thread the owner opened on a client without a reveal stops being new. */
export async function markBotChatsSeen(service: ConnectionService, hostId: string,
  sessionIds: string[]): Promise<void> {
  if (sessionIds.length === 0) {
    return;
  }
  const request = new SeenRequest();
  request.sessionIds = sessionIds;
  await botCall<SeenReplySource>(service, hostId, 'bots.chats.seen', request);
}

/** The host stops a chat before it deletes it, so the call gets the desktop's 120 s. */
const DELETE_TIMEOUT_MS: number = 120000;

interface DeleteReplySource {
  outcome?: string | null;
  reason?: string | null;
}

class OptionsRequest {
  sessionId: string = '';
}

/** The host's refusal word in Chinese; '' when the chat is gone. */
export function chatDeleteRefusalText(reason: string): string {
  if (reason === 'workers') {
    return '还有派活等着这个会话，先等它跑完。';
  }
  if (reason === 'group') {
    return '群聊房间里的会话删不掉，请先解散房间。';
  }
  if (reason === 'home') {
    return '它的主页聊天删不掉，可以用「新的主页聊天」换一段。';
  }
  return '删不掉这个会话，请稍后再试。';
}

/**
 * Deletes a chat on its host for good (`agentSession.delete`). A refusal comes back as its reason,
 * not an exception; '' means the chat is gone, including when another delete got there first.
 */
export async function deleteBotChat(service: ConnectionService, hostId: string,
  sessionId: string): Promise<string> {
  const request = new OptionsRequest();
  request.sessionId = sessionId;
  const result = await botCall<DeleteReplySource>(service, hostId, 'agentSession.delete',
    request, DELETE_TIMEOUT_MS);
  const outcome = textOf(result.outcome);
  if (outcome === 'deleted') {
    return '';
  }
  const reason = textOf(result.reason);
  if (reason === 'not-found') {
    return '';
  }
  return reason.length > 0 ? reason : 'unavailable';
}

class SearchRequest {
  botId: string = '';
  query: string = '';
}

/** One chat a search found; `workerKeys` is empty when the chat itself matched. */
export class BotChatHit {
  chat: BotChatNode = new BotChatNode();
  workerKeys: string[] = [];
  chatMatched: boolean = false;
}

export class BotChatSearchResult {
  hits: BotChatHit[] = [];
  /** Matching chats past the answer's limit. */
  more: number = 0;
}

/** Every chat and worker of the bot the host matches on names, places, messages and threads. */
export async function searchBotChats(service: ConnectionService, hostId: string,
  botId: string, query: string): Promise<BotChatSearchResult> {
  const request = new SearchRequest();
  request.botId = botId;
  request.query = query;
  const result = await botCall<SearchSource>(service, hostId, 'bots.chats.search', request);
  const answer = new BotChatSearchResult();
  const chats = parseChats(result.chats);
  const matches = result.matches !== undefined && result.matches !== null ? result.matches : [];
  for (let i = 0; i < chats.length; i++) {
    const hit = new BotChatHit();
    hit.chat = chats[i];
    for (let j = 0; j < matches.length; j++) {
      if (textOf(matches[j].chatId) === chats[i].chatId) {
        const keys = matches[j].workerKeys;
        if (keys !== undefined && keys !== null) {
          hit.workerKeys = keys;
        } else {
          hit.chatMatched = true;
        }
        break;
      }
    }
    answer.hits.push(hit);
  }
  answer.more = numOf(result.more);
  return answer;
}
