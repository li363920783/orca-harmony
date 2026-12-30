/**
 * Rooms several bots share: `bots.groups.*` — list, read, create, send, stop, threads, rename,
 * delete, reorder. Answers are bare objects; a refusal throws.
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
  return typeof value === 'string' ? value : '';
}

function numOf(value: number | null | undefined): number {
  return typeof value === 'number' && isFinite(value) ? value : 0;
}

// ---- models ----

export class BotGroupMemberInfo {
  botId: string = '';
  sessionId: string = '';
}

/** A bot on another computer that answers the room over mail. */
export class BotGroupRemoteMemberInfo {
  botId: string = '';
  name: string = '';
  computer: string = '';
  agent: string = '';
}

export class BotGroupThreadInfo {
  id: string = '';
  createdAt: number = 0;
  title: string = '';
  members: BotGroupMemberInfo[] = [];
}

export class BotGroupInfo {
  id: string = '';
  name: string = '';
  /** The computer this room lives on; set by the caller that listed it. */
  hostId: string = '';
  hostLabel: string = '';
  revision: number = 0;
  createdAt: number = 0;
  folder: string = '';
  folderWorkspaceId: string = '';
  members: BotGroupMemberInfo[] = [];
  remoteMembers: BotGroupRemoteMemberInfo[] = [];
  threads: BotGroupThreadInfo[] = [];
  /** bot | all | mentions, plus the bot it names. */
  replyKind: string = 'all';
  replyBotId: string = '';
  /** -1 when the host never placed this room; the host reads a missing order as -Infinity. */
  sidebarOrder: number = -1;
  latestAuthor: string = '';
  latestText: string = '';
  latestAt: number = 0;
}

export class BotGroupTurnInfo {
  operationId: string = '';
  botId: string = '';
  botName: string = '';
  /** Empty until the turn ends with words. */
  reply: string = '';
  hasReply: boolean = false;
  error: string = '';
  running: boolean = true;
}

export class BotGroupRemoteAskInfo {
  requestId: string = '';
  botId: string = '';
  name: string = '';
  computer: string = '';
  /** sending | sent | failed | unknown */
  state: string = '';
  replyKind: string = '';
  replyText: string = '';
  truncated: boolean = false;
  error: string = '';
}

export class BotGroupMessageInfo {
  id: string = '';
  sequence: number = 0;
  /** owner | bot */
  authorKind: string = 'owner';
  authorId: string = '';
  authorName: string = '';
  text: string = '';
  createdAt: number = 0;
  turns: BotGroupTurnInfo[] = [];
  remoteAsks: BotGroupRemoteAskInfo[] = [];
}

export class BotGroupReading {
  group: BotGroupInfo = new BotGroupInfo();
  messages: BotGroupMessageInfo[] = [];
  hasEarlier: boolean = false;
}

export class BotGroupStopResult {
  ok: boolean = false;
  refusal: string = '';
}

// ---- source shapes (only the fields read below) ----

interface MemberSource {
  botId?: string | null;
  sessionId?: string | null;
}

interface RemoteMemberSource {
  botId?: string | null;
  name?: string | null;
  computer?: string | null;
  agent?: string | null;
}

interface ThreadSource {
  id?: string | null;
  createdAt?: number | null;
  title?: string | null;
  members?: MemberSource[] | null;
}

interface LatestSource {
  authorName?: string | null;
  text?: string | null;
  at?: number | null;
}

interface ReplyModeSource {
  kind?: string | null;
  botId?: string | null;
}

interface GroupSource {
  id?: string | null;
  name?: string | null;
  revision?: number | null;
  createdAt?: number | null;
  folder?: string | null;
  folderWorkspaceId?: string | null;
  members?: MemberSource[] | null;
  remoteMembers?: RemoteMemberSource[] | null;
  threads?: ThreadSource[] | null;
  replyMode?: ReplyModeSource | null;
  sidebarOrder?: number | null;
  latest?: LatestSource | null;
}

interface TurnSource {
  operationId?: string | null;
  botId?: string | null;
  botName?: string | null;
  reply?: string | null;
  error?: string | null;
}

interface RemoteReplySource {
  kind?: string | null;
  text?: string | null;
  truncated?: boolean | null;
}

interface RemoteAskSource {
  requestId?: string | null;
  botId?: string | null;
  name?: string | null;
  computer?: string | null;
  state?: string | null;
  error?: string | null;
  reply?: RemoteReplySource | null;
}

interface AuthorSource {
  kind?: string | null;
  id?: string | null;
  name?: string | null;
}

interface MessageSource {
  id?: string | null;
  sequence?: number | null;
  author?: AuthorSource | null;
  text?: string | null;
  createdAt?: number | null;
  turns?: TurnSource[] | null;
  remoteAsks?: RemoteAskSource[] | null;
}

interface GroupListSource {
  groups?: GroupSource[] | null;
}

interface GroupOneSource {
  group?: GroupSource | null;
}

interface GroupSendSource {
  message?: MessageSource | null;
}

interface GroupReadSource {
  group?: GroupSource | null;
  messages?: MessageSource[] | null;
  hasEarlier?: boolean | null;
}

interface GroupThreadSource {
  group?: GroupSource | null;
  threadId?: string | null;
}

interface RefusalSource {
  message?: string | null;
}

interface StopResultSource {
  ok?: boolean | null;
  refusal?: RefusalSource | null;
}

interface GroupStopSource {
  results?: StopResultSource[] | null;
}

// ---- request bodies ----

class GroupReadRequest {
  groupId: string = '';
  threadId?: string;
  beforeSequence?: number;
}

class GroupCreateRequest {
  name: string = '';
  botIds: string[] = [];
}

class GroupUpdateRequest {
  groupId: string = '';
  revision: number = 0;
  name: string = '';
  botIds: string[] = [];
}

class GroupIdRequest {
  groupId: string = '';
}

class GroupSendRequest {
  groupId: string = '';
  revision: number = 0;
  threadId?: string;
  messageId: string = '';
  text: string = '';
}

class GroupStopRequest {
  groupId: string = '';
  threadId?: string;
  botId?: string;
}

class GroupRenameThreadRequest {
  groupId: string = '';
  threadId: string = '';
  title: string = '';
}

class GroupReorderRequest {
  groupId: string = '';
  sidebarOrder: number = 0;
}

// ---- parse ----

function parseMember(source: MemberSource): BotGroupMemberInfo {
  const member = new BotGroupMemberInfo();
  member.botId = textOf(source.botId);
  member.sessionId = textOf(source.sessionId);
  return member;
}

function parseMembers(listed: MemberSource[] | null | undefined): BotGroupMemberInfo[] {
  const out: BotGroupMemberInfo[] = [];
  const rows = listed !== undefined && listed !== null ? listed : [];
  for (let i = 0; i < rows.length; i++) {
    out.push(parseMember(rows[i]));
  }
  return out;
}

function parseRemoteMembers(listed: RemoteMemberSource[] | null | undefined): BotGroupRemoteMemberInfo[] {
  const out: BotGroupRemoteMemberInfo[] = [];
  const rows = listed !== undefined && listed !== null ? listed : [];
  for (let i = 0; i < rows.length; i++) {
    const member = new BotGroupRemoteMemberInfo();
    member.botId = textOf(rows[i].botId);
    member.name = textOf(rows[i].name);
    member.computer = textOf(rows[i].computer);
    member.agent = textOf(rows[i].agent);
    out.push(member);
  }
  return out;
}

export function parseBotGroup(source: GroupSource): BotGroupInfo {
  const group = new BotGroupInfo();
  group.id = textOf(source.id);
  group.name = textOf(source.name);
  group.revision = numOf(source.revision);
  group.createdAt = numOf(source.createdAt);
  group.folder = textOf(source.folder);
  group.folderWorkspaceId = textOf(source.folderWorkspaceId);
  group.members = parseMembers(source.members);
  group.remoteMembers = parseRemoteMembers(source.remoteMembers);
  const threads = source.threads !== undefined && source.threads !== null ? source.threads : [];
  for (let i = 0; i < threads.length; i++) {
    const row = threads[i];
    const thread = new BotGroupThreadInfo();
    thread.id = textOf(row.id);
    thread.createdAt = numOf(row.createdAt);
    thread.title = textOf(row.title);
    thread.members = parseMembers(row.members);
    group.threads.push(thread);
  }
  const mode = source.replyMode;
  if (mode !== undefined && mode !== null) {
    group.replyKind = textOf(mode.kind).length > 0 ? textOf(mode.kind) : 'all';
    group.replyBotId = textOf(mode.botId);
  }
  group.sidebarOrder = typeof source.sidebarOrder === 'number' && isFinite(source.sidebarOrder)
    ? source.sidebarOrder : -1;
  const latest = source.latest;
  if (latest !== undefined && latest !== null) {
    group.latestAuthor = textOf(latest.authorName);
    group.latestText = textOf(latest.text);
    group.latestAt = numOf(latest.at);
  }
  return group;
}

function parseTurn(source: TurnSource): BotGroupTurnInfo {
  const turn = new BotGroupTurnInfo();
  turn.operationId = textOf(source.operationId);
  turn.botId = textOf(source.botId);
  turn.botName = textOf(source.botName);
  turn.error = textOf(source.error);
  turn.hasReply = typeof source.reply === 'string';
  turn.reply = textOf(source.reply);
  turn.running = !turn.hasReply && turn.error.length === 0;
  return turn;
}

function parseMessage(source: MessageSource): BotGroupMessageInfo {
  const message = new BotGroupMessageInfo();
  message.id = textOf(source.id);
  message.sequence = numOf(source.sequence);
  message.text = textOf(source.text);
  message.createdAt = numOf(source.createdAt);
  const author = source.author;
  if (author !== undefined && author !== null) {
    message.authorKind = textOf(author.kind).length > 0 ? textOf(author.kind) : 'owner';
    message.authorId = textOf(author.id);
    message.authorName = textOf(author.name);
  }
  const turns = source.turns !== undefined && source.turns !== null ? source.turns : [];
  for (let i = 0; i < turns.length; i++) {
    message.turns.push(parseTurn(turns[i]));
  }
  const asks = source.remoteAsks !== undefined && source.remoteAsks !== null ? source.remoteAsks : [];
  for (let i = 0; i < asks.length; i++) {
    const ask = new BotGroupRemoteAskInfo();
    ask.requestId = textOf(asks[i].requestId);
    ask.botId = textOf(asks[i].botId);
    ask.name = textOf(asks[i].name);
    ask.computer = textOf(asks[i].computer);
    ask.state = textOf(asks[i].state);
    ask.error = textOf(asks[i].error);
    const reply = asks[i].reply;
    if (reply !== undefined && reply !== null) {
      ask.replyKind = textOf(reply.kind);
      ask.replyText = textOf(reply.text);
      ask.truncated = reply.truncated === true;
    }
    message.remoteAsks.push(ask);
  }
  return message;
}

// ---- reads ----

/** `bots.groups.list`: every room on this computer, in sidebar order. */
export async function listBotGroups(service: ConnectionService,
  hostId: string): Promise<BotGroupInfo[]> {
  const reply = await botCall<GroupListSource>(service, hostId, 'bots.groups.list', undefined);
  const listed = reply.groups !== undefined && reply.groups !== null ? reply.groups : [];
  const out: BotGroupInfo[] = [];
  for (let i = 0; i < listed.length; i++) {
    const group = parseBotGroup(listed[i]);
    group.hostId = hostId;
    out.push(group);
  }
  out.sort((a: BotGroupInfo, b: BotGroupInfo): number => {
    if (a.sidebarOrder !== b.sidebarOrder) {
      return a.sidebarOrder - b.sidebarOrder;
    }
    return b.latestAt - a.latestAt;
  });
  return out;
}

/** `bots.groups.read`: one room's (or thread's) newest page. */
export async function readBotGroup(service: ConnectionService, hostId: string, groupId: string,
  threadId: string, beforeSequence: number): Promise<BotGroupReading> {
  const params = new GroupReadRequest();
  params.groupId = groupId;
  if (threadId.length > 0) {
    params.threadId = threadId;
  }
  if (beforeSequence > 0) {
    params.beforeSequence = beforeSequence;
  }
  const reply = await botCall<GroupReadSource>(service, hostId, 'bots.groups.read', params);
  const reading = new BotGroupReading();
  if (reply.group !== undefined && reply.group !== null) {
    reading.group = parseBotGroup(reply.group);
  }
  reading.hasEarlier = reply.hasEarlier === true;
  const rows = reply.messages !== undefined && reply.messages !== null ? reply.messages : [];
  for (let i = 0; i < rows.length; i++) {
    reading.messages.push(parseMessage(rows[i]));
  }
  return reading;
}

// ---- writes ----

export async function createBotGroup(service: ConnectionService, hostId: string, name: string,
  botIds: string[]): Promise<BotGroupInfo> {
  const params = new GroupCreateRequest();
  params.name = name;
  params.botIds = botIds;
  const reply = await botCall<GroupOneSource>(service, hostId, 'bots.groups.create', params);
  return reply.group !== undefined && reply.group !== null ? parseBotGroup(reply.group)
    : new BotGroupInfo();
}

export async function updateBotGroup(service: ConnectionService, hostId: string, groupId: string,
  revision: number, name: string, botIds: string[]): Promise<BotGroupInfo> {
  const params = new GroupUpdateRequest();
  params.groupId = groupId;
  params.revision = revision;
  if (name.length > 0) {
    params.name = name;
  }
  if (botIds.length > 0) {
    params.botIds = botIds;
  }
  const reply = await botCall<GroupOneSource>(service, hostId, 'bots.groups.update', params);
  return reply.group !== undefined && reply.group !== null ? parseBotGroup(reply.group)
    : new BotGroupInfo();
}

/** A fresh room in the group, every member on a new session. */
export async function newGroupThread(service: ConnectionService, hostId: string,
  groupId: string): Promise<BotGroupThreadInfo> {
  const params = new GroupIdRequest();
  params.groupId = groupId;
  const reply = await botCall<GroupThreadSource>(service, hostId, 'bots.groups.newThread', params);
  const thread = new BotGroupThreadInfo();
  thread.id = textOf(reply.threadId);
  if (reply.group !== undefined && reply.group !== null) {
    const group = parseBotGroup(reply.group);
    for (let i = 0; i < group.threads.length; i++) {
      if (group.threads[i].id === thread.id) {
        thread.title = group.threads[i].title;
        thread.members = group.threads[i].members;
        thread.createdAt = group.threads[i].createdAt;
      }
    }
  }
  return thread;
}

export async function renameGroupThread(service: ConnectionService, hostId: string, groupId: string,
  threadId: string, title: string): Promise<void> {
  const params = new GroupRenameThreadRequest();
  params.groupId = groupId;
  params.threadId = threadId;
  params.title = title;
  await botCall<GroupOneSource>(service, hostId, 'bots.groups.renameThread', params);
}

export async function deleteBotGroup(service: ConnectionService, hostId: string,
  groupId: string): Promise<void> {
  const params = new GroupIdRequest();
  params.groupId = groupId;
  await botCall<Object>(service, hostId, 'bots.groups.delete', params);
}

export async function reorderBotGroup(service: ConnectionService, hostId: string, groupId: string,
  sidebarOrder: number): Promise<void> {
  const params = new GroupReorderRequest();
  params.groupId = groupId;
  params.sidebarOrder = sidebarOrder;
  await botCall<Object>(service, hostId, 'bots.groups.reorder', params);
}

/** Posts the owner's words; `messageId` is the host's uuid, reused when the same post is retried. */
export async function sendToBotGroup(service: ConnectionService, hostId: string, groupId: string,
  revision: number, threadId: string, messageId: string,
  text: string): Promise<BotGroupMessageInfo> {
  const params = new GroupSendRequest();
  params.groupId = groupId;
  params.revision = revision;
  if (threadId.length > 0) {
    params.threadId = threadId;
  }
  params.messageId = messageId;
  params.text = text;
  const reply = await botCall<GroupSendSource>(service, hostId, 'bots.groups.send', params);
  const message = reply.message;
  return message !== undefined && message !== null ? parseMessage(message)
    : new BotGroupMessageInfo();
}

/** Stops every member's turn in the room, or one member's. */
export async function stopBotGroup(service: ConnectionService, hostId: string, groupId: string,
  threadId: string, botId: string): Promise<BotGroupStopResult[]> {
  const params = new GroupStopRequest();
  params.groupId = groupId;
  if (threadId.length > 0) {
    params.threadId = threadId;
  }
  if (botId.length > 0) {
    params.botId = botId;
  }
  const reply = await botCall<GroupStopSource>(service, hostId, 'bots.groups.stop', params);
  const rows = reply.results !== undefined && reply.results !== null ? reply.results : [];
  const out: BotGroupStopResult[] = [];
  for (let i = 0; i < rows.length; i++) {
    const result = new BotGroupStopResult();
    result.ok = rows[i].ok === true;
    const refusal = rows[i].refusal;
    if (refusal !== undefined && refusal !== null) {
      result.refusal = textOf(refusal.message);
    }
    out.push(result);
  }
  return out;
}

/** A v4 uuid for `bots.groups.send`; the host refuses anything else in `messageId`. */
export function newGroupMessageId(): string {
  let out: string = '';
  for (let i = 0; i < 32; i++) {
    let digit = Math.floor(Math.random() * 16);
    if (i === 12) {
      digit = 4;
    } else if (i === 16) {
      digit = 8 + Math.floor(Math.random() * 4);
    }
    out += digit.toString(16);
    if (i === 7 || i === 11 || i === 15 || i === 19) {
      out += '-';
    }
  }
  return out;
}
