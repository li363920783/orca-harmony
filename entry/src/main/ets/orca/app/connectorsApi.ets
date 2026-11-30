/**
 * Connectors (`bots.slack.*`, `bots.linear.*`, `bots.github.*`, `google.*`, `bots.composio.*`).
 * Every `bots.*` connector answer is the cloud's `BotSlackResult`: `{ok, value}` or `{ok, error}`,
 * never a thrown error. Same host resolution as `botApi`.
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

function textOf(value: string | null | undefined): string {
  return value !== undefined && value !== null ? value : '';
}

function numOf(value: number | null | undefined): number {
  return value !== undefined && value !== null ? value : 0;
}

function boolOf(value: boolean | null | undefined): boolean {
  return value === true;
}

// ---- wire shapes (only the fields read below) ----

interface SlackStateSource {
  ok?: boolean;
  error?: string;
  value?: SlackStateValue;
  state?: string;
  teamId?: string;
  appId?: string;
  teamName?: string;
  installerName?: string;
  oauthFailure?: string;
  updateNeeded?: boolean;
  updateAvailable?: boolean;
  postAs?: string;
  postAsPending?: string;
  poster?: SlackPosterSource | null;
  computerName?: string;
  teams?: SlackStateValue[];
}

interface SlackPosterSource {
  name?: string;
  avatarUrl?: string | null;
}

interface SlackStateValue {
  state?: string;
  teamId?: string;
  appId?: string;
  teamName?: string;
  installerName?: string;
  oauthFailure?: string;
  updateNeeded?: boolean;
  updateAvailable?: boolean;
  postAs?: string;
  postAsPending?: string;
  poster?: SlackPosterSource | null;
  computerName?: string;
}

interface SlackAppSource {
  ok?: boolean;
  error?: string;
  value?: SlackAppValue;
  appId?: string;
  authorizeUrl?: string;
  expiresAt?: number;
}

interface SlackAppValue {
  appId?: string;
  authorizeUrl?: string;
  expiresAt?: number;
}

interface SlackGrantSource {
  ok?: boolean;
  error?: string;
  value?: SlackGrantValue;
}

interface SlackGrantValue { teamId?: string }

interface LinearStateSource {
  ok?: boolean;
  error?: string;
  value?: LinearStateValue;
}

interface LinearStateValue {
  installUrl?: string;
  workspaces?: LinearWorkspaceSource[];
}

interface LinearWorkspaceSource {
  workspaceId?: string;
  name?: string;
  urlKey?: string;
  installed?: boolean;
  userId?: string;
  userName?: string;
  defaultBotId?: string | null;
}

interface GitHubStateSource {
  ok?: boolean;
  error?: string;
  value?: GitHubStateValue;
}

interface GitHubUserSource {
  userId?: string;
  login?: string;
  defaultBotId?: string | null;
}

interface GitHubInstallSource {
  installationId?: string;
  accountLogin?: string;
  repositories?: GitHubRepoSource[] | null;
}

interface GitHubRepoSource { fullName?: string }

interface GitHubStateValue {
  installUrl?: string;
  account?: GitHubUserSource | null;
  accounts?: GitHubUserSource[];
  installations?: GitHubInstallSource[];
  defaultBotId?: string | null;
  gh?: string;
}

interface GoogleServiceSource { service?: string; state?: string; detail?: string }

interface GoogleAccountSource {
  email?: string;
  status?: string;
  reason?: string;
  services?: GoogleServiceSource[];
}

interface GoogleStatusSource {
  client?: Object | null;
  clientKey?: string;
  accounts?: GoogleAccountSource[];
  defaultAccount?: string | null;
}

interface GoogleSignInPromptSource { authorizeUrl?: string; expiresAt?: number }

interface GoogleSignInSource {
  flowId?: string;
  revision?: number;
  phase?: string;
  prompt?: GoogleSignInPromptSource | null;
  error?: string;
  account?: GoogleAccountSource | null;
}

interface GoogleBotSource {
  id?: string;
  name?: string;
  google?: boolean;
  accounts?: string[];
}

interface GoogleBotSetSource {
  bot?: GoogleBotSource | null;
  warning?: string;
}

interface GoogleDefaultSource { defaultAccount?: string | null }

interface ComposioKeySource {
  key?: string;
  limit?: ComposioLimitSource | null;
  added?: boolean;
}

interface ComposioLimitSource { retryAt?: number | null }

interface ComposioConnectionSource {
  id?: string;
  app?: string;
  name?: string;
  status?: string;
  label?: string | null;
}

interface ComposioPendingSource { app?: string; url?: string; startedAt?: number }

interface ComposioConnectionsSource {
  connections?: ComposioConnectionSource[];
  pending?: ComposioPendingSource[];
}

interface ComposioConnectSource { url?: string }

interface ComposioAppSource {
  slug?: string;
  name?: string;
  description?: string;
  logo?: string | null;
  signIn?: string;
}

interface ComposioAppPageSource {
  apps?: ComposioAppSource[];
  nextCursor?: string | null;
}

interface ChatErrorSource { ok?: boolean; error?: string }

/** `bots.connect.wait`: the trip still running, or its end. */
interface ConnectIdentitySource { name?: string; handle?: string }

interface ConnectWorkspaceSource { name?: string; urlKey?: string }

interface ConnectRedeemSource {
  identity?: ConnectIdentitySource;
  workspace?: ConnectWorkspaceSource;
  install?: string;
}

interface ConnectWaitResult { ok?: boolean; error?: string; value?: ConnectRedeemSource | null }

interface ConnectWaitSource { state?: string; result?: ConnectWaitResult }

// ---- request bodies ----

class SlackBotRequest {
  botId: string = '';
}

class SlackTeamRequest {
  teamId: string = '';
}

class SlackBotTeamRequest {
  botId: string = '';
  teamId: string = '';
}

class SlackGrantRequest { refreshToken: string = '' }

class SlackPostAsRequest {
  botId: string = '';
  teamId: string = '';
  postAs: string = '';
}

class LinearWorkspaceRequest { workspaceId: string = '' }

class LinearDefaultRequest {
  workspaceId: string = '';
  botId: string | null = null;
}

class GitHubUnlinkRequest { userId: string = '' }

class GitHubDefaultRequest {
  botId: string | null = null;
  userId: string = '';
}

class GoogleStatusRequest { check: boolean = false }

class GoogleBotSetRequest {
  botId: string = '';
  on: boolean = false;
}

class GoogleDisconnectRequest {
  account: string = '';
  revoke: boolean = false;
}

class GoogleDefaultRequest { account: string = '' }

class GoogleSignInStartRequest { account: string = '' }

class GoogleSignInFlowRequest {
  flowId: string = '';
  afterRevision: number = 0;
}

class ComposioBotRequest { botId: string = '' }

class ComposioAppRequest {
  botId: string = '';
  app: string = '';
}

class ComposioSetKeyRequest {
  key: string = '';
  botId: string = '';
}

class ComposioAppsRequest {
  botId: string = '';
  search?: string;
  cursor?: string;
}

class ConnectWaitRequest {
  tripId: string = '';
}

class ConnectCancelRequest {
  source: string = '';
}

class ComposioDisconnectRequest {
  botId: string = '';
  accountId: string = '';
}

// ---- results ----

export class SlackTeam {
  /** not_created | uncertain | grant_expired | created | installed */
  state: string = 'not_created';
  teamId: string = '';
  appId: string = '';
  teamName: string = '';
  installerName: string = '';
  /** `other_user` when a Slack account other than the token's approved the install. */
  oauthFailure: string = '';
  updateNeeded: boolean = false;
  updateAvailable: boolean = false;
  /** person | computer; empty when the cloud predates the choice. */
  postAs: string = '';
  postAsPending: string = '';
  posterName: string = '';
  computerName: string = '';
}

export class SlackReading {
  ok: boolean = false;
  error: string = '';
  teams: SlackTeam[] = [];
}

export class SlackAppLink {
  ok: boolean = false;
  error: string = '';
  appId: string = '';
  authorizeUrl: string = '';
}

export class SlackTeamAnswer {
  ok: boolean = false;
  error: string = '';
  teamId: string = '';
}

export class OkAnswer {
  ok: boolean = false;
  error: string = '';
}

export class LinearWorkspace {
  workspaceId: string = '';
  name: string = '';
  urlKey: string = '';
  installed: boolean = false;
  userId: string = '';
  userName: string = '';
  defaultBotId: string = '';
}

export class LinearReading {
  ok: boolean = false;
  error: string = '';
  installUrl: string = '';
  workspaces: LinearWorkspace[] = [];
}

export class GitHubInstall {
  installationId: string = '';
  accountLogin: string = '';
  /** -1 when the app may use every repository of the account. */
  repoCount: number = -1;
}

export class GitHubLinkedUser {
  userId: string = '';
  login: string = '';
  defaultBotId: string = '';
}

export class GitHubReading {
  ok: boolean = false;
  error: string = '';
  installUrl: string = '';
  accountLogin: string = '';
  accounts: GitHubLinkedUser[] = [];
  installs: GitHubInstall[] = [];
  defaultBotId: string = '';
  /** gh's sign-in on the host: signed-in | signed-out | missing; empty from an older host. */
  gh: string = '';
}

export class GoogleAccount {
  email: string = '';
  /** connected | reconnect */
  status: string = '';
  reason: string = '';
  services: string[] = [];
  /** Services not `ready`, as `service：state`. */
  problems: string[] = [];
}

export class GoogleReading {
  ok: boolean = false;
  error: string = '';
  /** Whether this computer has a Google OAuth client at all. */
  hasClient: boolean = false;
  clientKey: string = '';
  accounts: GoogleAccount[] = [];
  defaultAccount: string = '';
}

export class GoogleBotAnswer {
  ok: boolean = false;
  error: string = '';
  on: boolean = false;
  accounts: string[] = [];
  warning: string = '';
}

export class GoogleSignIn {
  ok: boolean = false;
  error: string = '';
  flowId: string = '';
  revision: number = 0;
  /** starting | waiting | verifying | signedIn | failed | cancelled */
  phase: string = '';
  authorizeUrl: string = '';
  email: string = '';
}

export class ComposioKey {
  /** none | ok | rejected | unreadable */
  key: string = 'none';
  retryAt: number = 0;
  added: boolean = false;
}

export class ComposioConnection {
  id: string = '';
  app: string = '';
  name: string = '';
  status: string = '';
  label: string = '';
}

export class ComposioPendingConnect {
  app: string = '';
  url: string = '';
}

export class ComposioAppPage {
  ok: boolean = false;
  error: string = '';
  apps: ComposioAppInfo[] = [];
  nextCursor: string = '';
}

export class ComposioReading {
  ok: boolean = false;
  error: string = '';
  connections: ComposioConnection[] = [];
  pending: ComposioPendingConnect[] = [];
}

export class ComposioAppInfo {
  slug: string = '';
  name: string = '';
  description: string = '';
  /** composio | key | own | none */
  signIn: string = 'none';
}

export class ComposioLinkAnswer {
  ok: boolean = false;
  error: string = '';
  url: string = '';
}

// ---- Slack ----

function parseSlackTeam(source: SlackStateValue): SlackTeam {
  const team = new SlackTeam();
  team.state = textOf(source.state);
  if (team.state.length === 0) {
    team.state = 'not_created';
  }
  team.teamId = textOf(source.teamId);
  team.appId = textOf(source.appId);
  team.teamName = textOf(source.teamName);
  team.installerName = textOf(source.installerName);
  team.oauthFailure = textOf(source.oauthFailure);
  team.updateNeeded = boolOf(source.updateNeeded);
  team.updateAvailable = boolOf(source.updateAvailable);
  team.postAs = textOf(source.postAs);
  team.postAsPending = textOf(source.postAsPending);
  const poster = source.poster;
  team.posterName = poster !== undefined && poster !== null ? textOf(poster.name) : '';
  team.computerName = textOf(source.computerName);
  return team;
}

export async function readSlack(service: ConnectionService, hostId: string,
  botId: string): Promise<SlackReading> {
  const reading = new SlackReading();
  const request = new SlackBotRequest();
  request.botId = botId;
  try {
    const result = await botCall<SlackStateSource>(service, hostId, 'bots.slack.state', request,
      45000);
    reading.ok = boolOf(result.ok);
    if (!reading.ok) {
      reading.error = textOf(result.error);
      return reading;
    }
    const listed = result.teams;
    if (listed !== undefined && listed !== null && listed.length > 0) {
      for (let i = 0; i < listed.length; i++) {
        reading.teams.push(parseSlackTeam(listed[i]));
      }
      return reading;
    }
    const value = result.value;
    if (value !== undefined && value !== null) {
      reading.teams.push(parseSlackTeam(value));
    }
  } catch (err) {
    reading.ok = false;
    reading.error = err instanceof Error ? err.message : '读取失败';
  }
  return reading;
}

export async function setUpSlackApp(service: ConnectionService, hostId: string,
  botId: string, teamId: string): Promise<SlackAppLink> {
  const answer = new SlackAppLink();
  const request = new SlackBotTeamRequest();
  request.botId = botId;
  request.teamId = teamId;
  try {
    const result = await botCall<SlackAppSource>(service, hostId, 'bots.slack.setUpApp',
      request, 60000);
    answer.ok = boolOf(result.ok);
    if (!answer.ok) {
      answer.error = textOf(result.error);
      return answer;
    }
    const value = result.value;
    if (value !== undefined && value !== null) {
      answer.appId = textOf(value.appId);
      answer.authorizeUrl = textOf(value.authorizeUrl);
    }
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '连接失败';
  }
  return answer;
}

export async function saveSlackGrant(service: ConnectionService, hostId: string,
  refreshToken: string): Promise<SlackTeamAnswer> {
  const answer = new SlackTeamAnswer();
  const request = new SlackGrantRequest();
  request.refreshToken = refreshToken;
  try {
    const result = await botCall<SlackGrantSource>(service, hostId, 'bots.slack.saveGrant',
      request, 60000);
    answer.ok = boolOf(result.ok);
    if (!answer.ok) {
      answer.error = textOf(result.error);
      return answer;
    }
    const value = result.value;
    if (value !== undefined && value !== null) {
      answer.teamId = textOf(value.teamId);
    }
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '保存失败';
  }
  return answer;
}

export async function removeSlack(service: ConnectionService, hostId: string,
  botId: string, teamId: string): Promise<OkAnswer> {
  const answer = new OkAnswer();
  const request = new SlackBotTeamRequest();
  request.botId = botId;
  request.teamId = teamId;
  try {
    const result = await botCall<ChatErrorSource>(service, hostId, 'bots.slack.remove', request,
      60000);
    answer.ok = boolOf(result.ok);
    answer.error = answer.ok ? '' : textOf(result.error);
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '移除失败';
  }
  return answer;
}

export async function setSlackPostAs(service: ConnectionService, hostId: string, botId: string,
  teamId: string, postAs: string): Promise<SlackAppLink> {
  const answer = new SlackAppLink();
  const request = new SlackPostAsRequest();
  request.botId = botId;
  request.teamId = teamId;
  request.postAs = postAs;
  try {
    const result = await botCall<SlackAppSource>(service, hostId, 'bots.slack.setPostAs',
      request, 60000);
    answer.ok = boolOf(result.ok);
    if (!answer.ok) {
      answer.error = textOf(result.error);
      return answer;
    }
    const value = result.value;
    if (value !== undefined && value !== null) {
      answer.appId = textOf(value.appId);
      answer.authorizeUrl = textOf(value.authorizeUrl);
    }
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '设置失败';
  }
  return answer;
}

// ---- Linear ----

export async function readLinear(service: ConnectionService, hostId: string): Promise<LinearReading> {
  const reading = new LinearReading();
  try {
    const result = await botCall<LinearStateSource>(service, hostId, 'bots.linear.state', undefined,
      45000);
    reading.ok = boolOf(result.ok);
    if (!reading.ok) {
      reading.error = textOf(result.error);
      return reading;
    }
    const value = result.value;
    if (value === undefined || value === null) {
      return reading;
    }
    reading.installUrl = textOf(value.installUrl);
    const rows = value.workspaces;
    if (rows !== undefined && rows !== null) {
      for (let i = 0; i < rows.length; i++) {
        const row = new LinearWorkspace();
        const source = rows[i];
        row.workspaceId = textOf(source.workspaceId);
        row.name = textOf(source.name);
        row.urlKey = textOf(source.urlKey);
        row.installed = boolOf(source.installed);
        row.userId = textOf(source.userId);
        row.userName = textOf(source.userName);
        row.defaultBotId = textOf(source.defaultBotId);
        reading.workspaces.push(row);
      }
    }
  } catch (err) {
    reading.ok = false;
    reading.error = err instanceof Error ? err.message : '读取失败';
  }
  return reading;
}

export async function unlinkLinear(service: ConnectionService, hostId: string,
  workspaceId: string): Promise<OkAnswer> {
  const answer = new OkAnswer();
  const request = new LinearWorkspaceRequest();
  request.workspaceId = workspaceId;
  try {
    const result = await botCall<ChatErrorSource>(service, hostId, 'bots.linear.unlink', request,
      60000);
    answer.ok = boolOf(result.ok);
    answer.error = answer.ok ? '' : textOf(result.error);
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '解除关联失败';
  }
  return answer;
}

export async function setLinearDefaultBot(service: ConnectionService, hostId: string,
  workspaceId: string, botId: string): Promise<OkAnswer> {
  const answer = new OkAnswer();
  const request = new LinearDefaultRequest();
  request.workspaceId = workspaceId;
  request.botId = botId.length > 0 ? botId : null;
  try {
    const result = await botCall<ChatErrorSource>(service, hostId, 'bots.linear.setDefaultBot',
      request, 60000);
    answer.ok = boolOf(result.ok);
    answer.error = answer.ok ? '' : textOf(result.error);
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '设置失败';
  }
  return answer;
}

// ---- GitHub ----

export async function readGitHub(service: ConnectionService, hostId: string): Promise<GitHubReading> {
  const reading = new GitHubReading();
  try {
    const result = await botCall<GitHubStateSource>(service, hostId, 'bots.github.state', undefined,
      45000);
    reading.ok = boolOf(result.ok);
    if (!reading.ok) {
      reading.error = textOf(result.error);
      return reading;
    }
    const value = result.value;
    if (value === undefined || value === null) {
      return reading;
    }
    reading.installUrl = textOf(value.installUrl);
    const account = value.account;
    if (account !== undefined && account !== null) {
      reading.accountLogin = textOf(account.login);
    }
    const accounts = value.accounts;
    if (accounts !== undefined && accounts !== null) {
      for (let i = 0; i < accounts.length; i++) {
        const user = new GitHubLinkedUser();
        user.userId = textOf(accounts[i].userId);
        user.login = textOf(accounts[i].login);
        user.defaultBotId = textOf(accounts[i].defaultBotId);
        reading.accounts.push(user);
      }
    }
    const installs = value.installations;
    if (installs !== undefined && installs !== null) {
      for (let i = 0; i < installs.length; i++) {
        const install = new GitHubInstall();
        install.installationId = textOf(installs[i].installationId);
        install.accountLogin = textOf(installs[i].accountLogin);
        const repositories = installs[i].repositories;
        install.repoCount = repositories === undefined || repositories === null
          ? -1 : repositories.length;
        reading.installs.push(install);
      }
    }
    reading.defaultBotId = textOf(value.defaultBotId);
    reading.gh = textOf(value.gh);
  } catch (err) {
    reading.ok = false;
    reading.error = err instanceof Error ? err.message : '读取失败';
  }
  return reading;
}

export async function unlinkGitHub(service: ConnectionService, hostId: string,
  userId: string): Promise<OkAnswer> {
  const answer = new OkAnswer();
  const request = new GitHubUnlinkRequest();
  request.userId = userId;
  try {
    const result = await botCall<ChatErrorSource>(service, hostId, 'bots.github.unlink', request,
      60000);
    answer.ok = boolOf(result.ok);
    answer.error = answer.ok ? '' : textOf(result.error);
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '解除关联失败';
  }
  return answer;
}

export async function setGitHubDefaultBot(service: ConnectionService, hostId: string,
  botId: string, userId: string): Promise<OkAnswer> {
  const answer = new OkAnswer();
  const request = new GitHubDefaultRequest();
  request.botId = botId.length > 0 ? botId : null;
  request.userId = userId;
  try {
    const result = await botCall<ChatErrorSource>(service, hostId, 'bots.github.setDefaultBot',
      request, 60000);
    answer.ok = boolOf(result.ok);
    answer.error = answer.ok ? '' : textOf(result.error);
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '设置失败';
  }
  return answer;
}

// ---- Google ----

function parseGoogleAccount(source: GoogleAccountSource): GoogleAccount {
  const account = new GoogleAccount();
  account.email = textOf(source.email);
  account.status = textOf(source.status);
  account.reason = textOf(source.reason);
  const services = source.services;
  if (services !== undefined && services !== null) {
    for (let i = 0; i < services.length; i++) {
      const name = textOf(services[i].service);
      const state = textOf(services[i].state);
      if (name.length === 0) {
        continue;
      }
      account.services.push(name);
      if (state !== 'ready') {
        account.problems.push(name + '：' + (state.length > 0 ? state : '未知'));
      }
    }
  }
  return account;
}

export async function readGoogle(service: ConnectionService, hostId: string,
  check: boolean): Promise<GoogleReading> {
  const reading = new GoogleReading();
  const request = new GoogleStatusRequest();
  request.check = check;
  try {
    const result = await botCall<GoogleStatusSource>(service, hostId, 'google.status', request,
      45000);
    const client = result.client;
    reading.hasClient = client !== undefined && client !== null;
    reading.clientKey = textOf(result.clientKey);
    reading.defaultAccount = textOf(result.defaultAccount);
    const accounts = result.accounts;
    if (accounts !== undefined && accounts !== null) {
      for (let i = 0; i < accounts.length; i++) {
        reading.accounts.push(parseGoogleAccount(accounts[i]));
      }
    }
    reading.ok = true;
  } catch (err) {
    reading.error = err instanceof Error ? err.message : '读取失败';
  }
  return reading;
}

export async function setGoogleForBot(service: ConnectionService, hostId: string,
  botId: string, on: boolean): Promise<GoogleBotAnswer> {
  const answer = new GoogleBotAnswer();
  const request = new GoogleBotSetRequest();
  request.botId = botId;
  request.on = on;
  try {
    const result = await botCall<GoogleBotSetSource>(service, hostId, 'google.bot.set', request);
    answer.ok = true;
    answer.on = on;
    answer.warning = textOf(result.warning);
    const bot = result.bot;
    if (bot !== undefined && bot !== null) {
      answer.on = boolOf(bot.google);
      const accounts = bot.accounts;
      if (accounts !== undefined && accounts !== null) {
        answer.accounts = accounts;
      }
    }
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '设置失败';
  }
  return answer;
}

function applyGoogleSignIn(trip: GoogleSignIn, source: GoogleSignInSource): void {
  trip.flowId = textOf(source.flowId);
  trip.revision = numOf(source.revision);
  trip.phase = textOf(source.phase);
  trip.error = textOf(source.error);
  const prompt = source.prompt;
  trip.authorizeUrl = prompt !== undefined && prompt !== null ? textOf(prompt.authorizeUrl) : '';
  const account = source.account;
  trip.email = account !== undefined && account !== null ? textOf(account.email) : '';
}

export async function startGoogleSignIn(service: ConnectionService, hostId: string,
  account: string): Promise<GoogleSignIn> {
  const trip = new GoogleSignIn();
  const request = new GoogleSignInStartRequest();
  request.account = account;
  try {
    const result = await botCall<GoogleSignInSource>(service, hostId, 'google.signIn.start',
      request, 45000);
    applyGoogleSignIn(trip, result);
    trip.ok = true;
  } catch (err) {
    trip.ok = false;
    trip.error = err instanceof Error ? err.message : '登录失败';
  }
  return trip;
}

export async function waitGoogleSignIn(service: ConnectionService, hostId: string,
  flowId: string, afterRevision: number): Promise<GoogleSignIn> {
  const trip = new GoogleSignIn();
  const request = new GoogleSignInFlowRequest();
  request.flowId = flowId;
  request.afterRevision = afterRevision;
  try {
    const result = await botCall<GoogleSignInSource>(service, hostId, 'google.signIn.wait',
      request, 45000);
    applyGoogleSignIn(trip, result);
    trip.ok = true;
  } catch (err) {
    trip.ok = false;
    trip.error = err instanceof Error ? err.message : '等待失败';
  }
  return trip;
}

export async function cancelGoogleSignIn(service: ConnectionService, hostId: string,
  flowId: string): Promise<OkAnswer> {
  const answer = new OkAnswer();
  const request = new GoogleSignInFlowRequest();
  request.flowId = flowId;
  try {
    await botCall<Object>(service, hostId, 'google.signIn.cancel', request);
    answer.ok = true;
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '取消失败';
  }
  return answer;
}

export async function disconnectGoogle(service: ConnectionService, hostId: string,
  account: string): Promise<OkAnswer> {
  const answer = new OkAnswer();
  const request = new GoogleDisconnectRequest();
  request.account = account;
  request.revoke = true;
  try {
    await botCall<Object>(service, hostId, 'google.disconnect', request, 45000);
    answer.ok = true;
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '断开失败';
  }
  return answer;
}

export async function setGoogleDefault(service: ConnectionService, hostId: string,
  account: string): Promise<OkAnswer> {
  const answer = new OkAnswer();
  const request = new GoogleDefaultRequest();
  request.account = account;
  try {
    await botCall<GoogleDefaultSource>(service, hostId, 'google.default.set', request);
    answer.ok = true;
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '设置失败';
  }
  return answer;
}

// ---- Composio ----

export async function readComposioKey(service: ConnectionService, hostId: string): Promise<ComposioKey> {
  const key = new ComposioKey();
  try {
    const result = await botCall<ComposioKeySource>(service, hostId, 'bots.composio.key');
    const state = textOf(result.key);
    key.key = state.length > 0 ? state : 'none';
    const limit = result.limit;
    key.retryAt = limit !== undefined && limit !== null ? numOf(limit.retryAt) : 0;
    key.added = boolOf(result.added);
  } catch (err) {
    key.key = 'none';
  }
  return key;
}

export async function readComposioApps(service: ConnectionService, hostId: string, botId: string,
  search: string, cursor: string): Promise<ComposioAppPage> {
  const page = new ComposioAppPage();
  const request = new ComposioAppsRequest();
  request.botId = botId;
  if (search.length > 0) {
    request.search = search;
  }
  if (cursor.length > 0) {
    request.cursor = cursor;
  }
  try {
    const result = await botCall<ComposioAppPageSource>(service, hostId, 'bots.composio.apps',
      request, 45000);
    const rows = result.apps;
    if (rows !== undefined && rows !== null) {
      for (let i = 0; i < rows.length; i++) {
        const app = new ComposioAppInfo();
        app.slug = textOf(rows[i].slug);
        app.name = textOf(rows[i].name);
        app.description = textOf(rows[i].description);
        const signIn = textOf(rows[i].signIn);
        app.signIn = signIn.length > 0 ? signIn : 'none';
        page.apps.push(app);
      }
    }
    page.nextCursor = textOf(result.nextCursor);
    page.ok = true;
  } catch (err) {
    page.error = err instanceof Error ? err.message : '读取应用列表失败';
  }
  return page;
}

export async function saveComposioKey(service: ConnectionService, hostId: string, botId: string,
  value: string): Promise<ComposioKey> {
  const key = new ComposioKey();
  const request = new ComposioSetKeyRequest();
  request.key = value;
  request.botId = botId;
  try {
    const result = await botCall<ComposioKeySource>(service, hostId, 'bots.composio.setKey',
      request, 60000);
    const state = textOf(result.key);
    key.key = state.length > 0 ? state : 'ok';
  } catch (err) {
    key.key = 'rejected';
  }
  return key;
}

export async function readComposio(service: ConnectionService, hostId: string,
  botId: string): Promise<ComposioReading> {
  const reading = new ComposioReading();
  const request = new ComposioBotRequest();
  request.botId = botId;
  try {
    const result = await botCall<ComposioConnectionsSource>(service, hostId,
      'bots.composio.connections', request, 45000);
    const rows = result.connections;
    if (rows !== undefined && rows !== null) {
      for (let i = 0; i < rows.length; i++) {
        const row = new ComposioConnection();
        row.id = textOf(rows[i].id);
        row.app = textOf(rows[i].app);
        row.name = textOf(rows[i].name);
        row.status = textOf(rows[i].status);
        row.label = textOf(rows[i].label);
        reading.connections.push(row);
      }
    }
    const pending = result.pending;
    if (pending !== undefined && pending !== null) {
      for (let i = 0; i < pending.length; i++) {
        const wait = new ComposioPendingConnect();
        wait.app = textOf(pending[i].app);
        wait.url = textOf(pending[i].url);
        reading.pending.push(wait);
      }
    }
    reading.ok = true;
  } catch (err) {
    reading.error = err instanceof Error ? err.message : '读取失败';
  }
  return reading;
}

export async function connectComposioApp(service: ConnectionService, hostId: string,
  botId: string, app: string): Promise<ComposioLinkAnswer> {
  const answer = new ComposioLinkAnswer();
  const request = new ComposioAppRequest();
  request.botId = botId;
  request.app = app;
  try {
    const result = await botCall<ComposioConnectSource>(service, hostId, 'bots.composio.connect',
      request, 60000);
    answer.url = textOf(result.url);
    answer.ok = answer.url.length > 0;
    if (!answer.ok) {
      answer.error = '没有拿到授权地址';
    }
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '连接失败';
  }
  return answer;
}

export async function disconnectComposioApp(service: ConnectionService, hostId: string,
  botId: string, accountId: string): Promise<OkAnswer> {
  const answer = new OkAnswer();
  const request = new ComposioDisconnectRequest();
  request.botId = botId;
  request.accountId = accountId;
  try {
    await botCall<Object>(service, hostId, 'bots.composio.disconnect', request, 45000);
    answer.ok = true;
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '断开失败';
  }
  return answer;
}

// ---- connect trips (Linear, GitHub, Slack) ----

export class ConnectEnd {
  /** waiting | done */
  state: string = 'waiting';
  ok: boolean = false;
  error: string = '';
  /** Who signed in at the service, for "已登录为…". */
  signedInAs: string = '';
  workspaceName: string = '';
}

/** One `bots.connect.wait`: the host holds the call up to 45 s, so the client asks again. */
export async function waitConnect(service: ConnectionService, hostId: string,
  tripId: string): Promise<ConnectEnd> {
  const end = new ConnectEnd();
  const request = new ConnectWaitRequest();
  request.tripId = tripId;
  try {
    const result = await botCall<ConnectWaitSource>(service, hostId, 'bots.connect.wait', request,
      60000);
    end.state = textOf(result.state);
    if (end.state === 'waiting') {
      return end;
    }
    const answer = result.result;
    if (answer === undefined || answer === null) {
      end.state = 'done';
      end.error = '连接没有返回结果';
      return end;
    }
    end.ok = boolOf(answer.ok);
    end.error = textOf(answer.error);
    const value = answer.value;
    if (value !== undefined && value !== null) {
      const identity = value.identity;
      if (identity !== undefined && identity !== null) {
        const handle = textOf(identity.handle);
        const name = textOf(identity.name);
        end.signedInAs = handle.length > 0 ? handle : name;
      }
      const workspace = value.workspace;
      if (workspace !== undefined && workspace !== null) {
        end.workspaceName = textOf(workspace.name);
      }
    }
  } catch (err) {
    end.state = 'done';
    end.error = err instanceof Error ? err.message : '等待失败';
  }
  return end;
}

export async function cancelConnect(service: ConnectionService, hostId: string,
  source: string): Promise<OkAnswer> {
  const answer = new OkAnswer();
  const request = new ConnectCancelRequest();
  request.source = source;
  try {
    await botCall<Object>(service, hostId, 'bots.connect.cancel', request);
    answer.ok = true;
  } catch (err) {
    answer.error = err instanceof Error ? err.message : '取消失败';
  }
  return answer;
}
