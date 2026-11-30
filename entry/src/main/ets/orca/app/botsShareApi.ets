/**
 * Sharing a bot by link: `bots.share.status|prepare|publish|stop`.
 * Every answer is a SkillCloudOperation — `{status:'ok',value}` | `{status:'unconfigured',message}` |
 * `{status:'reconnect-required'}` — so a refusal is one of those, not a throw.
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

/** The bot's one live link, or nothing. */
export class BotShareLink {
  shared: boolean = false;
  shareId: string = '';
  url: string = '';
  versionId: string = '';
  createdAt: string = '';
  updatedAt: string = '';
  /** Null when the cloud couldn't be read, which reads as changed. */
  digest: string = '';
  hasDigest: boolean = false;
  /** Other live links from older builds; nothing is stopped silently. */
  olderLinks: number = 0;
}

/** What a prepare built, before it is published. */
export class BotShareCandidate {
  candidateId: string = '';
  versionId: string = '';
  fileCount: number = 0;
  totalBytes: number = 0;
  compressedBytes: number = 0;
  /** Set when a secret was found: publishing is refused until it is removed. */
  blocked: boolean = false;
  /** Parts the owner has that the link will not carry. */
  leftOut: string[] = [];
  /** Picked files whose shared text differs from the home's. */
  rewritten: string[] = [];
  /** What the bot has, so the owner sees the size of what would go out. */
  skillCount: number = 0;
  toolCount: number = 0;
  scheduleCount: number = 0;
  eventCount: number = 0;
  memoryCount: number = 0;
  soulLines: number = 0;
}

/** A refusal or a finished operation, in the caller's words. */
export class BotShareOutcome {
  ok: boolean = false;
  /** unconfigured | reconnect-required, or the host's own message. */
  problem: string = '';
  url: string = '';
  shareId: string = '';
  versionId: string = '';
}

// ---- source shapes ----

interface CloudOperationSource<T> {
  status?: string | null;
  message?: string | null;
  value?: T | null;
}

interface OwnedShareSource {
  id?: string | null;
  url?: string | null;
  packageId?: string | null;
  name?: string | null;
  createdAt?: string | null;
  canonical?: boolean | null;
  pinnedVersionId?: string | null;
  displayName?: string | null;
  pinnedPublishedAt?: string | null;
  pinnedDigest?: string | null;
}

interface NamedSource {
  name?: string | null;
}

interface AvailableSource {
  soulLines?: number | null;
  skills?: Object[] | null;
  tools?: Object[] | null;
  schedules?: Object[] | null;
  eventSuggestions?: Object[] | null;
  memory?: Object[] | null;
}

interface CandidateSummarySource {
  candidateId?: string | null;
  versionId?: string | null;
  fileCount?: number | null;
  totalBytes?: number | null;
  compressedBytes?: number | null;
  blocked?: boolean | null;
  leftOut?: NamedSource[] | null;
  rewritten?: string[] | null;
  available?: AvailableSource | null;
}

interface PreparedSource {
  candidate?: CandidateSummarySource | null;
}

interface ShareSource {
  id?: string | null;
  url?: string | null;
  pinnedVersionId?: string | null;
}

interface PublishedSource {
  share?: ShareSource | null;
  version?: Object | null;
}

// ---- request bodies ----

class ShareStatusRequest {
  botId: string = '';
}

class SharePrepareRequest {
  botId: string = '';
  /** Build without waiting for the cloud package lookup. */
  localOnly: boolean = false;
  purpose: string = 'mobile';
}

class SharePublishRequest {
  botId: string = '';
  candidateId: string = '';
  setupNote: string = '';
}

class ShareUpdateLink {
  shareId: string = '';
  expectedVersionId: string = '';
}

class SharePublishUpdateRequest {
  botId: string = '';
  candidateId: string = '';
  setupNote: string = '';
  link: ShareUpdateLink = new ShareUpdateLink();
}

class ShareStopRequest {
  shareId: string = '';
  botId: string = '';
}

// ---- parse ----

function problemOf<T>(reply: CloudOperationSource<T>): string {
  const status = textOf(reply.status);
  if (status === 'unconfigured') {
    const message = textOf(reply.message);
    return message.length > 0 ? message : '这台电脑还没登录 Orca Cloud';
  }
  if (status === 'reconnect-required') {
    return 'Orca Cloud 需要重新登录';
  }
  return status === 'ok' ? '' : (status.length > 0 ? status : '分享服务没有回应');
}

function countOf(listed: Object[] | null | undefined): number {
  return listed !== undefined && listed !== null ? listed.length : 0;
}

/**
 * `bots.share.status`: the host answers *every* live link the owner has, so the bot's canonical
 * one is picked out here the way the host's own `botShareStatusOf` does — name `bot-<id>`, the
 * canonical entry, and only when it pins a version.
 */
export async function readBotShare(service: ConnectionService, hostId: string,
  botId: string): Promise<BotShareLink> {
  const params = new ShareStatusRequest();
  params.botId = botId;
  const reply = await botCall<CloudOperationSource<OwnedShareSource[]>>(service, hostId,
    'bots.share.status', params);
  const problem = problemOf<OwnedShareSource[]>(reply);
  if (problem.length > 0) {
    throw new Error(problem);
  }
  const link = new BotShareLink();
  const own = reply.value !== undefined && reply.value !== null ? reply.value : [];
  const wanted = 'bot-' + botId.replace(/-/g, '').toLowerCase();
  let mine: OwnedShareSource | undefined = undefined;
  for (let i = 0; i < own.length; i++) {
    if (textOf(own[i].name) !== wanted) {
      continue;
    }
    link.olderLinks += 1;
    if (own[i].canonical === true && textOf(own[i].pinnedVersionId).length > 0
      && mine === undefined) {
      mine = own[i];
    }
  }
  if (mine === undefined) {
    link.olderLinks = 0;
    return link;
  }
  link.shared = true;
  link.olderLinks -= 1;
  link.shareId = textOf(mine.id);
  link.url = textOf(mine.url);
  link.versionId = textOf(mine.pinnedVersionId);
  link.createdAt = textOf(mine.createdAt);
  const publishedAt = textOf(mine.pinnedPublishedAt);
  link.updatedAt = publishedAt.length > 0 ? publishedAt : link.createdAt;
  link.hasDigest = typeof mine.pinnedDigest === 'string';
  link.digest = textOf(mine.pinnedDigest);
  return link;
}

/**
 * `bots.share.prepare`: build the candidate. Every pick list is left out, which the contract
 * reads as “all of that part”, except memory, which stays off unless named.
 */
export async function prepareBotShare(service: ConnectionService, hostId: string,
  botId: string, localOnly: boolean): Promise<BotShareCandidate> {
  const params = new SharePrepareRequest();
  params.botId = botId;
  params.localOnly = localOnly;
  const reply = await botCall<CloudOperationSource<PreparedSource>>(service, hostId,
    'bots.share.prepare', params);
  const problem = problemOf<PreparedSource>(reply);
  if (problem.length > 0) {
    throw new Error(problem);
  }
  const candidate = new BotShareCandidate();
  const prepared = reply.value;
  if (prepared === undefined || prepared === null) {
    return candidate;
  }
  const summary = prepared.candidate;
  if (summary === undefined || summary === null) {
    return candidate;
  }
  candidate.candidateId = textOf(summary.candidateId);
  candidate.versionId = textOf(summary.versionId);
  candidate.fileCount = numOf(summary.fileCount);
  candidate.totalBytes = numOf(summary.totalBytes);
  candidate.compressedBytes = numOf(summary.compressedBytes);
  candidate.blocked = summary.blocked === true;
  const out = summary.leftOut !== undefined && summary.leftOut !== null ? summary.leftOut : [];
  for (let i = 0; i < out.length; i++) {
    const name = textOf(out[i].name);
    if (name.length > 0) {
      candidate.leftOut.push(name);
    }
  }
  const rewritten = summary.rewritten !== undefined && summary.rewritten !== null
    ? summary.rewritten : [];
  for (let i = 0; i < rewritten.length; i++) {
    candidate.rewritten.push(rewritten[i]);
  }
  const available = summary.available;
  if (available !== undefined && available !== null) {
    candidate.soulLines = numOf(available.soulLines);
    candidate.skillCount = countOf(available.skills);
    candidate.toolCount = countOf(available.tools);
    candidate.scheduleCount = countOf(available.schedules);
    candidate.eventCount = countOf(available.eventSuggestions);
    candidate.memoryCount = countOf(available.memory);
  }
  return candidate;
}

/** `bots.share.publish`: make the first link, or move the existing one onto this candidate. */
export async function publishBotShare(service: ConnectionService, hostId: string, botId: string,
  candidateId: string, setupNote: string, link: BotShareLink): Promise<BotShareOutcome> {
  let reply: CloudOperationSource<PublishedSource>;
  if (link.shared && link.shareId.length > 0 && link.versionId.length > 0) {
    const params = new SharePublishUpdateRequest();
    params.botId = botId;
    params.candidateId = candidateId;
    params.setupNote = setupNote;
    params.link = new ShareUpdateLink();
    params.link.shareId = link.shareId;
    params.link.expectedVersionId = link.versionId;
    reply = await botCall<CloudOperationSource<PublishedSource>>(service, hostId,
      'bots.share.publish', params);
  } else {
    const params = new SharePublishRequest();
    params.botId = botId;
    params.candidateId = candidateId;
    params.setupNote = setupNote;
    reply = await botCall<CloudOperationSource<PublishedSource>>(service, hostId,
      'bots.share.publish', params);
  }
  const outcome = new BotShareOutcome();
  const problem = problemOf<PublishedSource>(reply);
  if (problem.length > 0) {
    outcome.problem = problem;
    return outcome;
  }
  outcome.ok = true;
  const value = reply.value;
  if (value !== undefined && value !== null && value.share !== undefined && value.share !== null) {
    outcome.url = textOf(value.share.url);
    outcome.shareId = textOf(value.share.id);
    outcome.versionId = textOf(value.share.pinnedVersionId);
  }
  return outcome;
}

/** `bots.share.stop`: the link stops serving the bot. */
export async function stopBotShare(service: ConnectionService, hostId: string, shareId: string,
  botId: string): Promise<BotShareOutcome> {
  const params = new ShareStopRequest();
  params.shareId = shareId;
  params.botId = botId;
  const reply = await botCall<CloudOperationSource<boolean>>(service, hostId, 'bots.share.stop',
    params);
  const outcome = new BotShareOutcome();
  const problem = problemOf<boolean>(reply);
  if (problem.length > 0) {
    outcome.problem = problem;
    return outcome;
  }
  outcome.ok = reply.value === true;
  if (!outcome.ok) {
    outcome.problem = '这条链接没能停掉，请重试';
  }
  return outcome;
}
