/**
 * Bot module reads and writes that ConnectionService does not wrap yet.
 * Every call goes through the same host resolution the service uses: the primary
 * client when there is no host id, a directly paired host's own client when it has
 * one, and the primary client with `executionHost` for a relayed server.
 */
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient } from '../protocol/rpc';

const DEFAULT_AVATAR_COLOR: string = '#b3dbf4';
const MASCOT_PREFIX: string = 'mascot:';

export const BOT_NAME_MAX_LENGTH: number = 64;

/** One person allowed to ask the bot. */
export class BotMemberInfo {
  id: string = '';
  name: string = '';
  source: string = 'slack';
  workspaceId: string = '';
  avatarUrl: string = '';
  kind: string = '';
}

export class BotSlackLinkInfo {
  appId: string = '';
  teamId: string = '';
}

export class BotLinearLinkInfo {
  workspaceId: string = '';
  workspaceName: string = '';
  urlKey: string = '';
}

/** A bot as `bots.list` sends it, narrowed to the fields the phone pages draw and edit. */
export class BotConfig {
  id: string = '';
  name: string = '';
  agent: string = '';
  folder: string = '';
  folderWorkspaceId: string = '';
  avatar: string = '';
  avatarColor: string = DEFAULT_AVATAR_COLOR;
  avatarOutfit: string = '';
  paused: boolean = false;
  /** Empty means no override: the bot's chats follow the chat permission setting. */
  permissionMode: string = '';
  hasLaunch: boolean = false;
  launchModel: string = '';
  launchEffort: string = '';
  members: BotMemberInfo[] = [];
  slackApps: BotSlackLinkInfo[] = [];
  linearWorkspaces: BotLinearLinkInfo[] = [];
  githubLinked: boolean = false;
  google: boolean = false;
  googleAccounts: string[] = [];
  hostMcpServers: boolean = false;
  /** "3" | "5" | "7" | "14" | "never"; empty reads as the host default (5). */
  itemsStale: string = '';
  /** Look around, as saved; absent on the host reads as its defaults (on, 4h, weekdays). */
  lookAroundOn: boolean = true;
  lookAroundEvery: string = 'every-4h';
  lookAroundWeekdaysOnly: boolean = true;
  lookAroundFocus: string = '';
  /** Memory upkeep; absent reads as on, each night. */
  tidyUpOn: boolean = true;
  tidyUpEvery: string = 'night';
  /** Projects whose skills the bot loads. */
  skillProjects: string[] = [];
  /** Which of its three notifications reach the owner; absent reads as all on. */
  notifyNeedsPermission: boolean = true;
  notifyTaskComplete: boolean = true;
  notifyCouldNotFinish: boolean = true;
  updatedAt: number = 0;
}

export class BotToolInfo {
  name: string = '';
  detail: string = '';
  remote: boolean = false;
  signInState: string = '';
  signInProblem: string = '';
  inherited: boolean = false;
}

export class BotToolsSnapshot {
  own: BotToolInfo[] = [];
  inherited: BotToolInfo[] = [];
  hostMcpServers: boolean = false;
}

export class BotToolDetails {
  name: string = '';
  version: string = '';
  mode: string = '';
  address: string = '';
  command: string = '';
  args: string = '';
  secretNames: string[] = [];
}

export class OrcaAccountInfo {
  state: string = '';
  email: string = '';
}

export class AgentChoices {
  agents: string[] = [];
  defaultAgent: string = '';
}

export class ModelChoiceInfo {
  id: string = '';
  label: string = '';
  description: string = '';
  isDefault: boolean = false;
}

export class EffortChoiceInfo {
  value: string = '';
  label: string = '';
}

export class ModelCatalogInfo {
  models: ModelChoiceInfo[] = [];
  defaultModelId: string = '';
  /** The effort choices of the selected model; empty when the model has none. */
  efforts: EffortChoiceInfo[] = [];
  defaultEffort: string = '';
  /** Why the catalog could not be read, in the host's words. */
  errorText: string = '';
}

export class ConnectTrip {
  tripId: string = '';
  authorizeUrl: string = '';
  /** Empty when the trip started; the host's reason otherwise. */
  errorText: string = '';
}

class BotRpc {
  client: OrcaRpcClient | undefined = undefined;
  executionHost: string | undefined = undefined;
}

/** The client for a bot's host, plus the relay argument the request needs. */
function resolveRpc(service: ConnectionService, hostId: string): BotRpc {
  const rpc = new BotRpc();
  if (hostId.length === 0) {
    rpc.client = service.rpcClient();
    return rpc;
  }
  // A relayed server is not a paired host: the primary client forwards for it.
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
  return value !== undefined && value !== null ? value : '';
}

function numOf(value: number | null | undefined): number {
  return value !== undefined && value !== null ? value : 0;
}

function boolOf(value: boolean | null | undefined): boolean {
  return value === true;
}

function stringArray(value: string[] | null | undefined): string[] {
  return value !== undefined && value !== null ? value : [];
}

// ---- result shapes (only the fields read below) ----

interface MemberSource {
  id?: string;
  name?: string;
  source?: string;
  workspaceId?: string;
  avatarUrl?: string;
  kind?: string;
}

interface SlackSource {
  appId?: string;
  teamId?: string;
}

interface LinearSource {
  workspaceId?: string;
  workspaceName?: string;
  urlKey?: string;
}

interface LaunchSource {
  model?: string;
  options?: Record<string, string>;
}

interface LookAroundSource {
  on?: boolean;
  every?: string;
  weekdaysOnly?: boolean;
  focus?: string;
}

interface TidyUpSource {
  on?: boolean;
  every?: string;
}

interface NotificationsSource {
  needsPermission?: boolean;
  taskComplete?: boolean;
  couldNotFinish?: boolean;
}

interface BotSource {
  id?: string;
  name?: string;
  agent?: string;
  folder?: string;
  folderWorkspaceId?: string;
  avatar?: string | null;
  avatarColor?: string | null;
  avatarOutfit?: string | null;
  paused?: boolean;
  permissionMode?: string;
  launch?: LaunchSource | null;
  members?: MemberSource[];
  slack?: SlackSource | null;
  slackApps?: SlackSource[];
  linear?: LinearSource | null;
  linearWorkspaces?: LinearSource[];
  github?: Object | null;
  google?: boolean;
  googleAccounts?: string[];
  hostMcpServers?: boolean;
  itemsStale?: number | string;
  lookAround?: LookAroundSource | null;
  tidyUp?: TidyUpSource | null;
  skillProjects?: string[];
  notifications?: NotificationsSource | null;
  updatedAt?: number;
}

interface BotsListSource {
  bots?: BotSource[];
  botsEnabled?: boolean;
}

interface BotReplySource {
  bot?: BotSource;
}

interface BotChatSource {
  sessionId?: string;
}

interface ToolSource {
  name?: string;
  detail?: string;
  remote?: boolean;
  signIn?: SignInSource;
}

interface SignInSource {
  state?: string;
  problem?: string;
}

interface ToolsListSource {
  own?: ToolSource[];
  inherited?: ToolSource[];
  hostMcpServers?: boolean;
}

interface ToolDetailsSource {
  name?: string;
  version?: string;
  server?: ToolServerSource;
}

interface ToolServerSource {
  name?: string;
  url?: string;
  transport?: string;
  command?: string;
  args?: string[];
  headers?: SecretSource[];
  env?: SecretSource[];
}

interface SecretSource {
  key?: string;
  configured?: boolean;
}

interface AgentChoicesSource {
  agents?: string[];
  defaultAgent?: string;
}

interface AccountSource {
  state?: string;
  email?: string;
}

interface EffortSource {
  value?: string;
  label?: string;
}

interface ModelSource {
  id?: string;
  label?: string;
  description?: string;
  isDefault?: boolean;
  efforts?: EffortSource[];
  defaultEffort?: string;
}

interface CatalogSource {
  models?: ModelSource[];
  defaultModelId?: string;
}

interface ConnectSource {
  ok?: boolean;
  value?: ConnectValueSource;
  error?: string;
}

interface ConnectValueSource {
  tripId?: string;
  authorizeUrl?: string;
}

// ---- parse helpers ----

function parseMember(source: MemberSource): BotMemberInfo {
  const member = new BotMemberInfo();
  member.id = textOf(source.id);
  member.name = textOf(source.name);
  member.source = textOf(source.source).length > 0 ? textOf(source.source) : 'slack';
  member.workspaceId = textOf(source.workspaceId);
  member.avatarUrl = textOf(source.avatarUrl);
  member.kind = textOf(source.kind);
  return member;
}

function parseSlack(source: SlackSource): BotSlackLinkInfo {
  const link = new BotSlackLinkInfo();
  link.appId = textOf(source.appId);
  link.teamId = textOf(source.teamId);
  return link;
}

function parseLinear(source: LinearSource): BotLinearLinkInfo {
  const link = new BotLinearLinkInfo();
  link.workspaceId = textOf(source.workspaceId);
  link.workspaceName = textOf(source.workspaceName);
  link.urlKey = textOf(source.urlKey);
  return link;
}

/** A `bots.list` bot; missing fields keep their safe defaults. */
export function parseBot(source: BotSource | undefined): BotConfig {
  const bot = new BotConfig();
  if (source === undefined) {
    return bot;
  }
  bot.id = textOf(source.id);
  bot.name = textOf(source.name);
  bot.agent = textOf(source.agent);
  bot.folder = textOf(source.folder);
  bot.folderWorkspaceId = textOf(source.folderWorkspaceId);
  bot.avatar = textOf(source.avatar);
  bot.avatarColor = textOf(source.avatarColor).length > 0 ? textOf(source.avatarColor)
    : DEFAULT_AVATAR_COLOR;
  bot.avatarOutfit = textOf(source.avatarOutfit);
  bot.paused = boolOf(source.paused);
  bot.permissionMode = textOf(source.permissionMode);
  const launch = source.launch !== undefined && source.launch !== null ? source.launch : undefined;
  if (launch !== undefined) {
    bot.hasLaunch = true;
    bot.launchModel = textOf(launch.model);
    const options = launch.options;
    if (options !== undefined && options !== null) {
      bot.launchEffort = textOf(options['effort']);
    }
  }
  const members = source.members !== undefined && source.members !== null ? source.members : [];
  for (let i = 0; i < members.length; i++) {
    bot.members.push(parseMember(members[i]));
  }
  const slackApps = source.slackApps !== undefined && source.slackApps !== null
    ? source.slackApps : [];
  for (let i = 0; i < slackApps.length; i++) {
    bot.slackApps.push(parseSlack(slackApps[i]));
  }
  if (bot.slackApps.length === 0 && source.slack !== undefined && source.slack !== null) {
    bot.slackApps.push(parseSlack(source.slack));
  }
  const linear = source.linearWorkspaces !== undefined && source.linearWorkspaces !== null
    ? source.linearWorkspaces : [];
  for (let i = 0; i < linear.length; i++) {
    bot.linearWorkspaces.push(parseLinear(linear[i]));
  }
  if (bot.linearWorkspaces.length === 0 && source.linear !== undefined && source.linear !== null) {
    bot.linearWorkspaces.push(parseLinear(source.linear));
  }
  bot.githubLinked = source.github !== undefined && source.github !== null;
  bot.google = boolOf(source.google);
  bot.googleAccounts = stringArray(source.googleAccounts);
  bot.hostMcpServers = boolOf(source.hostMcpServers);
  const stale = source.itemsStale;
  bot.itemsStale = stale === undefined || stale === null ? ''
    : (typeof stale === 'string' ? stale : '' + stale);
  const look = source.lookAround !== undefined && source.lookAround !== null
    ? source.lookAround : undefined;
  if (look !== undefined) {
    bot.lookAroundOn = look.on !== false;
    bot.lookAroundEvery = textOf(look.every).length > 0 ? textOf(look.every) : 'every-4h';
    bot.lookAroundWeekdaysOnly = look.weekdaysOnly !== false;
    bot.lookAroundFocus = textOf(look.focus);
  }
  const tidy = source.tidyUp !== undefined && source.tidyUp !== null ? source.tidyUp : undefined;
  if (tidy !== undefined) {
    bot.tidyUpOn = tidy.on !== false;
    bot.tidyUpEvery = textOf(tidy.every).length > 0 ? textOf(tidy.every) : 'night';
  }
  bot.skillProjects = stringArray(source.skillProjects);
  const notify = source.notifications !== undefined && source.notifications !== null
    ? source.notifications : undefined;
  if (notify !== undefined) {
    bot.notifyNeedsPermission = notify.needsPermission !== false;
    bot.notifyTaskComplete = notify.taskComplete !== false;
    bot.notifyCouldNotFinish = notify.couldNotFinish !== false;
  }
  bot.updatedAt = numOf(source.updatedAt);
  return bot;
}

// ---- writes ----

export class BotMemberKey {
  id: string = '';
  source: string = '';
  workspaceId?: string;
}

export class BotLaunchUpdate {
  model?: string;
  options?: Record<string, string>;
}

/** Only the fields an update sets are serialised; `undefined` clears nothing. */
/** Look around is set through its own RPC; these are the fields `bots.update` would carry. */
export class BotLookAroundUpdate {
  on?: boolean;
  every?: string;
  weekdaysOnly?: boolean;
  focus?: string;
}

/** Memory upkeep, as `bots.update` takes it. */
export class BotTidyUpUpdate {
  on?: boolean;
  every?: string;
}

/** The three switches, all sent together because the schema requires the whole object. */
export class BotNotificationsUpdate {
  needsPermission: boolean = true;
  taskComplete: boolean = true;
  couldNotFinish: boolean = true;
}

export class BotUpdates {
  name?: string;
  agent?: string;
  avatar?: string;
  avatarColor?: string;
  avatarOutfit?: string;
  paused?: boolean;
  permissionMode?: string | null;
  launch?: BotLaunchUpdate | null;
  members?: BotMemberInfo[];
  addMembers?: BotMemberInfo[];
  removeMember?: BotMemberKey;
  removeMembers?: BotMemberKey[];
  slack?: BotSlackLinkInfo | null;
  slackApps?: BotSlackLinkInfo[];
  linear?: BotLinearLinkInfo | null;
  linearWorkspaces?: BotLinearLinkInfo[];
  github?: Object | null;
  google?: boolean;
  skillProjects?: string[];
  notifications?: BotNotificationsUpdate;
  lookAround?: BotLookAroundUpdate;
  tidyUp?: BotTidyUpUpdate;
  /** 3 | 5 | 7 | 14, or 'never'. */
  itemsStale?: number | string;
}

class BotUpdateRequest {
  botId: string = '';
  updates: BotUpdates = new BotUpdates();
}

export class BotIdentityInput {
  name: string = '';
  /** Only a settable avatar (mascot or emoji); an upload is written by `bots.avatar.upload`. */
  avatar: string = '';
  avatarColor: string = '';
  avatarChanged: boolean = false;
  colorChanged: boolean = false;
}

/** Reads one bot through `bots.list` (there is no per-id read). Null when it is gone. */
export async function readBot(service: ConnectionService, hostId: string,
  botId: string): Promise<BotConfig | null> {
  const result = await botCall<BotsListSource>(service, hostId, 'bots.list');
  const bots = result.bots !== undefined && result.bots !== null ? result.bots : [];
  for (let i = 0; i < bots.length; i++) {
    if (textOf(bots[i].id) === botId) {
      return parseBot(bots[i]);
    }
  }
  return null;
}

class BotCreateRequest {
  name: string = '';
  agent: string = '';
  avatar: string = '';
}

/** The owner's New bot: the computer picks the folder, then the bot speaks first in its Home chat. */
export async function createBot(service: ConnectionService, hostId: string,
  name: string, agent: string, avatar: string): Promise<BotConfig> {
  const request = new BotCreateRequest();
  request.name = name;
  request.agent = agent;
  request.avatar = avatar;
  const reply = await botCall<BotReplySource>(service, hostId, 'bots.create', request);
  return parseBot(reply.bot);
}

export async function updateBot(service: ConnectionService, hostId: string,
  botId: string, updates: BotUpdates): Promise<BotConfig> {
  const request = new BotUpdateRequest();
  request.botId = botId;
  request.updates = updates;
  const reply = await botCall<BotReplySource>(service, hostId, 'bots.update', request);
  return parseBot(reply.bot);
}

export async function saveIdentity(service: ConnectionService, hostId: string, botId: string,
  input: BotIdentityInput): Promise<BotConfig> {
  const updates = new BotUpdates();
  if (input.name.length > 0) {
    updates.name = input.name;
  }
  if (input.avatarChanged) {
    updates.avatar = input.avatar;
  }
  if (input.colorChanged) {
    updates.avatarColor = input.avatarColor;
  }
  return await updateBot(service, hostId, botId, updates);
}

export async function savePermissionMode(service: ConnectionService, hostId: string,
  botId: string, mode: string): Promise<BotConfig> {
  const updates = new BotUpdates();
  updates.permissionMode = mode.length > 0 ? mode : null;
  return await updateBot(service, hostId, botId, updates);
}

export async function savePaused(service: ConnectionService, hostId: string,
  botId: string, paused: boolean): Promise<BotConfig> {
  const updates = new BotUpdates();
  updates.paused = paused;
  return await updateBot(service, hostId, botId, updates);
}

export async function saveLaunch(service: ConnectionService, hostId: string, botId: string,
  modelId: string, effort: string, clear: boolean): Promise<BotConfig> {
  const updates = new BotUpdates();
  if (clear) {
    updates.launch = null;
  } else {
    const launch = new BotLaunchUpdate();
    if (modelId.length > 0) {
      launch.model = modelId;
    }
    if (effort.length > 0) {
      const options: Record<string, string> = {};
      options['effort'] = effort;
      launch.options = options;
    }
    updates.launch = launch;
  }
  return await updateBot(service, hostId, botId, updates);
}

export async function saveAgent(service: ConnectionService, hostId: string, botId: string,
  agent: string): Promise<BotConfig> {
  const updates = new BotUpdates();
  updates.agent = agent;
  return await updateBot(service, hostId, botId, updates);
}

export async function saveNotifications(service: ConnectionService, hostId: string,
  botId: string, needsPermission: boolean, taskComplete: boolean,
  couldNotFinish: boolean): Promise<BotConfig> {
  const notifications = new BotNotificationsUpdate();
  notifications.needsPermission = needsPermission;
  notifications.taskComplete = taskComplete;
  notifications.couldNotFinish = couldNotFinish;
  const updates = new BotUpdates();
  updates.notifications = notifications;
  return await updateBot(service, hostId, botId, updates);
}

/** Deletes the bot only: its folder, soul and memory stay, exactly as the phone does it. */
export async function deleteBot(service: ConnectionService, hostId: string,
  botId: string): Promise<void> {
  const request = new BotIdRequest();
  request.botId = botId;
  await botCall<Object>(service, hostId, 'bots.delete', request);
}

/** Opens (creating on first use) the bot's Home Chat; resolves to that chat's session id. */
export async function openBotChat(service: ConnectionService, hostId: string,
  botId: string): Promise<string> {
  const request = new BotIdRequest();
  request.botId = botId;
  const result = await botCall<BotChatSource>(service, hostId, 'bots.chat.open', request);
  return textOf(result.sessionId);
}

export async function removeMember(service: ConnectionService, hostId: string,
  botId: string, member: BotMemberInfo): Promise<BotConfig> {
  const key = new BotMemberKey();
  key.id = member.id;
  key.source = member.source;
  if (member.workspaceId.length > 0) {
    key.workspaceId = member.workspaceId;
  }
  const updates = new BotUpdates();
  updates.removeMember = key;
  return await updateBot(service, hostId, botId, updates);
}

export async function addMembers(service: ConnectionService, hostId: string, botId: string,
  members: BotMemberInfo[]): Promise<BotConfig> {
  const updates = new BotUpdates();
  updates.addMembers = members;
  return await updateBot(service, hostId, botId, updates);
}

class AvatarUploadRequest {
  botId: string = '';
  png: string = '';
}

export async function uploadBotAvatar(service: ConnectionService, hostId: string,
  botId: string, png: string): Promise<BotConfig> {
  const request = new AvatarUploadRequest();
  request.botId = botId;
  request.png = png;
  const reply = await botCall<BotReplySource>(service, hostId, 'bots.avatar.upload', request);
  return parseBot(reply.bot);
}

// ---- tools ----

class BotIdRequest {
  botId: string = '';
}

class ToolNameRequest {
  botId: string = '';
  name: string = '';
}

class ToolAddRequest {
  botId: string = '';
  source: string = '';
}

function parseTool(source: ToolSource): BotToolInfo {
  const tool = new BotToolInfo();
  tool.name = textOf(source.name);
  tool.detail = textOf(source.detail);
  tool.remote = boolOf(source.remote);
  if (source.signIn !== undefined && source.signIn !== null) {
    tool.signInState = textOf(source.signIn.state);
    tool.signInProblem = textOf(source.signIn.problem);
  }
  return tool;
}

export async function readBotTools(service: ConnectionService, hostId: string,
  botId: string): Promise<BotToolsSnapshot> {
  const request = new BotIdRequest();
  request.botId = botId;
  const result = await botCall<ToolsListSource>(service, hostId, 'bots.tools.list', request);
  const snapshot = new BotToolsSnapshot();
  const own = result.own !== undefined && result.own !== null ? result.own : [];
  for (let i = 0; i < own.length; i++) {
    snapshot.own.push(parseTool(own[i]));
  }
  const inherited = result.inherited !== undefined && result.inherited !== null
    ? result.inherited : [];
  for (let i = 0; i < inherited.length; i++) {
    const tool = new BotToolInfo();
    tool.name = textOf(inherited[i].name);
    tool.inherited = true;
    snapshot.inherited.push(tool);
  }
  snapshot.hostMcpServers = boolOf(result.hostMcpServers);
  return snapshot;
}

export async function readToolDetails(service: ConnectionService, hostId: string,
  botId: string, name: string): Promise<BotToolDetails> {
  const request = new ToolNameRequest();
  request.botId = botId;
  request.name = name;
  const result = await botCall<ToolDetailsSource>(service, hostId, 'bots.tools.details', request);
  const details = new BotToolDetails();
  details.name = textOf(result.name).length > 0 ? textOf(result.name) : name;
  details.version = textOf(result.version);
  const server = result.server;
  if (server !== undefined && server !== null) {
    details.mode = textOf(server.url).length > 0 ? 'HTTP' : 'stdio';
    details.address = textOf(server.url);
    details.command = textOf(server.command);
    const args = server.args !== undefined && server.args !== null ? server.args : [];
    for (let i = 0; i < args.length; i++) {
      details.args += (details.args.length > 0 ? ' ' : '') + args[i];
    }
    const headers = server.headers !== undefined && server.headers !== null ? server.headers : [];
    const env = server.env !== undefined && server.env !== null ? server.env : [];
    for (let i = 0; i < headers.length; i++) {
      if (boolOf(headers[i].configured)) {
        details.secretNames.push(textOf(headers[i].key));
      }
    }
    for (let i = 0; i < env.length; i++) {
      if (boolOf(env[i].configured)) {
        details.secretNames.push(textOf(env[i].key));
      }
    }
  }
  return details;
}

export async function addBotTool(service: ConnectionService, hostId: string,
  botId: string, source: string): Promise<void> {
  const request = new ToolAddRequest();
  request.botId = botId;
  request.source = source;
  await botCall<Object>(service, hostId, 'bots.tools.add', request);
}

class ToolSignInRequest {
  botId: string = '';
  name: string = '';
  mode: string = 'routed';
}

export class ToolSignInStart {
  authorizationUrl: string = '';
  flowId: string = '';
  state: string = '';
  errorText: string = '';
}

interface AttemptSource {
  flowId?: string;
  state?: string;
  authorizationUrl?: string;
  error?: string;
}

/** Starts an Orca-owned sign-in; the caller opens `authorizationUrl`. */
export async function startToolSignIn(service: ConnectionService, hostId: string,
  botId: string, name: string): Promise<ToolSignInStart> {
  const request = new ToolSignInRequest();
  request.botId = botId;
  request.name = name;
  const start = new ToolSignInStart();
  try {
    const attempt = await botCall<AttemptSource>(service, hostId, 'bots.tools.signIn.start', request);
    start.flowId = textOf(attempt.flowId);
    start.state = textOf(attempt.state);
    start.authorizationUrl = textOf(attempt.authorizationUrl);
  } catch (err) {
    start.errorText = err instanceof Error ? err.message : '登录失败';
  }
  return start;
}

class HostMcpRequest {
  botId: string = '';
  enabled: boolean = false;
}

export async function setHostMcpServers(service: ConnectionService, hostId: string,
  botId: string, enabled: boolean): Promise<void> {
  const request = new HostMcpRequest();
  request.botId = botId;
  request.enabled = enabled;
  await botCall<Object>(service, hostId, 'bots.tools.setHostMcpServers', request);
}

// ---- agent / model ----

export async function readAgentChoices(service: ConnectionService,
  hostId: string): Promise<AgentChoices> {
  const choices = new AgentChoices();
  const result = await botCall<AgentChoicesSource>(service, hostId, 'bots.agentChoices');
  choices.agents = stringArray(result.agents);
  choices.defaultAgent = textOf(result.defaultAgent);
  return choices;
}

export async function readOrcaAccount(service: ConnectionService,
  hostId: string): Promise<OrcaAccountInfo> {
  const info = new OrcaAccountInfo();
  try {
    const result = await botCall<AccountSource>(service, hostId, 'orcaAccount.status');
    info.state = textOf(result.state);
    info.email = textOf(result.email);
  } catch (err) {
    info.state = 'unreadable';
  }
  return info;
}

class CatalogRequest {
  agent: string = '';
  worktree: string = '';
}

export async function readModelCatalog(service: ConnectionService, hostId: string,
  agent: string, folderWorkspaceId: string): Promise<ModelCatalogInfo> {
  const info = new ModelCatalogInfo();
  const request = new CatalogRequest();
  request.agent = agent;
  request.worktree = 'id:folder:' + folderWorkspaceId;
  try {
    const result = await botCall<CatalogSource>(service, hostId, 'agentSession.modelCatalog', request);
    const models = result.models !== undefined && result.models !== null ? result.models : [];
    for (let i = 0; i < models.length; i++) {
      const model = new ModelChoiceInfo();
      model.id = textOf(models[i].id);
      model.label = textOf(models[i].label).length > 0 ? textOf(models[i].label) : model.id;
      model.description = textOf(models[i].description);
      model.isDefault = boolOf(models[i].isDefault);
      info.models.push(model);
    }
    info.defaultModelId = textOf(result.defaultModelId);
  } catch (err) {
    info.errorText = err instanceof Error ? err.message : '读取模型列表失败';
  }
  return info;
}

export async function readModelEfforts(service: ConnectionService, hostId: string,
  agent: string, folderWorkspaceId: string, modelId: string): Promise<ModelCatalogInfo> {
  const info = new ModelCatalogInfo();
  const request = new CatalogRequest();
  request.agent = agent;
  request.worktree = 'id:folder:' + folderWorkspaceId;
  try {
    const result = await botCall<CatalogSource>(service, hostId, 'agentSession.modelCatalog', request);
    const models = result.models !== undefined && result.models !== null ? result.models : [];
    for (let i = 0; i < models.length; i++) {
      const source = models[i];
      if (source.id === modelId) {
        const efforts = source.efforts !== undefined && source.efforts !== null ? source.efforts : [];
        for (let j = 0; j < efforts.length; j++) {
          const effort = new EffortChoiceInfo();
          effort.value = textOf(efforts[j].value);
          effort.label = textOf(efforts[j].label).length > 0 ? textOf(efforts[j].label) : effort.value;
          info.efforts.push(effort);
        }
        info.defaultEffort = textOf(source.defaultEffort);
        break;
      }
    }
  } catch (err) {
    info.errorText = err instanceof Error ? err.message : '读取选项失败';
  }
  return info;
}

// ---- connector connect ----

class ConnectStartRequest {
  source: string = '';
  switchAccount: boolean = false;
}

export async function startConnectorConnect(service: ConnectionService, hostId: string,
  source: string): Promise<ConnectTrip> {
  const trip = new ConnectTrip();
  const request = new ConnectStartRequest();
  request.source = source;
  try {
    const result = await botCall<ConnectSource>(service, hostId, 'bots.connect.start', request);
    if (boolOf(result.ok) && result.value !== undefined && result.value !== null) {
      trip.tripId = textOf(result.value.tripId);
      trip.authorizeUrl = textOf(result.value.authorizeUrl);
    } else {
      trip.errorText = textOf(result.error).length > 0 ? textOf(result.error) : '连接失败';
    }
  } catch (err) {
    trip.errorText = err instanceof Error ? err.message : '连接失败';
  }
  return trip;
}

// ---- display helpers ----

const AGENT_LABELS: Record<string, string> = {
  'claude': 'Claude Code',
  'codex': 'Codex',
  'antigravity': 'Antigravity',
  'grok': 'Grok',
  'opencode': 'OpenCode',
  'omp': 'Oh My Pi',
  'pi': 'Pi',
  'cursor': 'Cursor',
  'hermes': 'Hermes',
  'copilot': 'Copilot',
  'opencode2': 'OpenCode 2',
  'kimi': 'Kimi',
  'kiro': 'Kiro',
  'aug': 'Augment',
  'goose': 'Goose',
  'kilo': 'Kilo',
  'mimo-code': 'MiMo Code',
  'droid': 'Droid',
  'qwen-code': 'Qwen Code',
  'cline': 'Cline',
  'devin': 'Devin',
  'codebuddy': 'CodeBuddy'
};

export function agentLabel(agent: string): string {
  const label = AGENT_LABELS[agent];
  return label !== undefined ? label : (agent.length > 0 ? agent : '未知 Agent');
}

const ALL_MODES: string[] = ['ask', 'accept-edits', 'auto', 'full-access'];
const ASK_AUTO_FULL: string[] = ['ask', 'auto', 'full-access'];
const ASK_FULL: string[] = ['ask', 'full-access'];
const ASK_EDIT_FULL: string[] = ['ask', 'accept-edits', 'full-access'];

/** The modes one agent's chats offer; empty when it asks no approvals (fixed full access). */
export function permissionModesFor(agent: string): string[] {
  if (agent === 'claude' || agent === 'qwen-code' || agent === 'devin' || agent === 'codebuddy') {
    return ALL_MODES;
  }
  if (agent === 'codex' || agent === 'kimi' || agent === 'goose' || agent === 'droid') {
    return ASK_AUTO_FULL;
  }
  if (agent === 'antigravity' || agent === 'hermes') {
    return ASK_EDIT_FULL;
  }
  if (agent === 'pi' || agent === 'aug') {
    return [];
  }
  return ASK_FULL;
}

export function permissionModeLabel(mode: string): string {
  if (mode === 'ask') {
    return '每次询问';
  }
  if (mode === 'accept-edits') {
    return '接受编辑';
  }
  if (mode === 'auto') {
    return '替我审批';
  }
  if (mode === 'full-access') {
    return '完全访问';
  }
  return mode;
}

export function permissionModeDetail(mode: string, agent: string): string {
  if (mode === 'ask') {
    return agent === 'claude'
      ? '在设置未放行的编辑和命令前询问'
      : '在尚未放行的编辑或命令前询问';
  }
  if (mode === 'accept-edits') {
    return agent === 'antigravity'
      ? '批准文件编辑，其余仍会询问'
      : '批准文件编辑和文件命令，其余仍会询问';
  }
  if (mode === 'auto') {
    return '自动审阅批准请求';
  }
  if (mode === 'full-access') {
    return agent === 'codex'
      ? '不再询问，可编辑任意文件并使用网络'
      : '编辑和命令前不再询问';
  }
  return '';
}

/** `mascot:A1` -> `A1`, anything else -> ''. */
export function mascotIdOf(avatar: string): string {
  if (avatar.indexOf(MASCOT_PREFIX) === 0) {
    return avatar.substring(MASCOT_PREFIX.length);
  }
  return '';
}

export function mascotAvatar(id: string): string {
  return MASCOT_PREFIX + id;
}
// ---- who can ask: member search ----

class SlackMemberSearchRequest {
  botId: string = '';
  query: string = '';
  teamId?: string;
}

class LinearMemberSearchRequest {
  workspaceId: string = '';
  query: string = '';
}

interface MemberSearchSource {
  members?: MemberSource[];
  complete?: boolean;
}

export class MemberSearchResult {
  members: BotMemberInfo[] = [];
  complete: boolean = true;
}

export async function searchSlackMembers(service: ConnectionService, hostId: string,
  botId: string, teamId: string, query: string): Promise<MemberSearchResult> {
  const request = new SlackMemberSearchRequest();
  request.botId = botId;
  request.query = query;
  if (teamId.length > 0) {
    request.teamId = teamId;
  }
  const result = await botCall<MemberSearchSource>(service, hostId, 'bots.slack.members', request);
  return parseMemberSearch(result, 'slack', teamId);
}

export async function searchLinearMembers(service: ConnectionService, hostId: string,
  workspaceId: string, query: string): Promise<MemberSearchResult> {
  const request = new LinearMemberSearchRequest();
  request.workspaceId = workspaceId;
  request.query = query;
  const result = await botCall<MemberSearchSource>(service, hostId, 'bots.linear.members', request);
  return parseMemberSearch(result, 'linear', workspaceId);
}

function parseMemberSearch(source: MemberSearchSource, kind: string,
  workspaceId: string): MemberSearchResult {
  const out = new MemberSearchResult();
  out.complete = boolOf(source.complete);
  const members = source.members !== undefined && source.members !== null ? source.members : [];
  for (let i = 0; i < members.length; i++) {
    const member = parseMember(members[i]);
    member.source = kind;
    if (member.workspaceId.length === 0) {
      member.workspaceId = workspaceId;
    }
    out.members.push(member);
  }
  return out;
}
