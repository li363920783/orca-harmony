/**
 * The host's MCP server list, for the phone pages.
 * Host-level RPCs: the paired desktop uses the primary client; a relayed server goes through
 * the primary client with `executionHost`, exactly like botApi.
 */
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient } from '../protocol/rpc';

export const TRANSPORT_COMMAND: string = 'command';
export const TRANSPORT_HTTP: string = 'http';

/** One server as `mcpServers.list` sends it. */
export class McpServerInfo {
  id: string = '';
  name: string = '';
  /** The URL, or the command line that starts it. */
  detail: string = '';
  /** command (stdio) | http */
  transport: string = '';
  /** An HTTP server whose agents' CLIs sign in to it. */
  remote: boolean = false;
  /** Agents it is off for; on for every other agent. */
  agentsOff: string[] = [];
  /** 'signed-in' | 'signed-out' | 'lost' | '' when Orca has no sign-in for it. */
  signInState: string = '';
  signInLimited: boolean = false;
  signInProblem: string = '';
  signInUnreadable: boolean = false;
  sharedProcess: boolean = false;
  pluginName: string = '';
  /** The problem this host reported for it, when any. */
  problemKind: string = '';
  problemDetail: string = '';
}

export class McpListInfo {
  servers: McpServerInfo[] = [];
  /** Agents the host says cannot take any server at all. */
  agentProblems: string[] = [];
  /** Agent id -> whether Orca may keep servers in that agent's own file. */
  agentFiles: Record<string, boolean> = {};
}

export class McpDetailsInfo {
  id: string = '';
  version: string = '';
  name: string = '';
  transport: string = '';
  url: string = '';
  command: string = '';
  args: string[] = [];
  headerKeys: string[] = [];
  envKeys: string[] = [];
  /** One copyable line: the URL, or command plus arguments. */
  addressLine: string = '';
}

export class McpSignInStart {
  flowId: string = '';
  revision: number = 0;
  state: string = '';
  authorizationUrl: string = '';
  redirectUri: string = '';
  expiresAt: number = 0;
  errorText: string = '';
}

export class McpSignInResult {
  state: string = '';
  errorText: string = '';
}

/** What the host's health check found for one server. */
export class McpProblemInfo {
  kind: string = '';
  detail: string = '';
}

// ---- result shapes ----

interface SignInStatusSource {
  state?: string;
  limited?: boolean;
  problem?: string;
  unreadable?: boolean;
}

interface PluginSource {
  key?: string;
  name?: string;
}

interface McpServerSource {
  id?: string;
  name?: string;
  detail?: string;
  transport?: string;
  remote?: boolean;
  agentsOff?: string[];
  signIn?: SignInStatusSource | null;
  sharedProcess?: boolean;
  plugin?: PluginSource | null;
}

interface AgentProblemSource {
  kind?: string;
  detail?: string;
}

interface McpHostListSource {
  servers?: McpServerSource[];
  agentFiles?: Record<string, boolean>;
  agentProblems?: Record<string, AgentProblemSource>;
}

interface SecretSource {
  key?: string;
  configured?: boolean;
}

interface ServerValueSource {
  name?: string;
  url?: string;
  transport?: string;
  command?: string;
  args?: string[];
  headers?: SecretSource[];
  env?: SecretSource[];
}

interface DetailsSource {
  id?: string;
  version?: string;
  server?: ServerValueSource | null;
}

interface ProblemSource {
  kind?: string;
  detail?: string;
}

interface ProblemsSource {
  problems?: Record<string, ProblemSource>;
}

interface ServerReplySource {
  server?: McpServerSource;
}

interface SignInAttemptSource {
  flowId?: string;
  revision?: number;
  state?: string;
  authorizationUrl?: string;
  redirectUri?: string;
  expiresAt?: number;
  code?: string;
}

// ---- rpc plumbing ----

class McpRpc {
  client: OrcaRpcClient | undefined = undefined;
  executionHost: string | undefined = undefined;
}

function resolveRpc(service: ConnectionService, hostId: string): McpRpc {
  const rpc = new McpRpc();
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

async function mcpCall<T>(service: ConnectionService, hostId: string,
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

function boolOf(value: boolean | null | undefined): boolean {
  return value === true;
}

function stringArray(value: string[] | null | undefined): string[] {
  return value !== undefined && value !== null ? value : [];
}

// ---- parsing ----

function parseServer(source: McpServerSource, problem: ProblemSource | undefined): McpServerInfo {
  const server = new McpServerInfo();
  server.id = textOf(source.id);
  server.name = textOf(source.name);
  server.detail = textOf(source.detail);
  server.transport = textOf(source.transport).length > 0 ? textOf(source.transport)
    : TRANSPORT_COMMAND;
  server.remote = boolOf(source.remote);
  server.agentsOff = stringArray(source.agentsOff);
  server.sharedProcess = boolOf(source.sharedProcess);
  const signIn = source.signIn !== undefined && source.signIn !== null ? source.signIn : undefined;
  if (signIn !== undefined) {
    server.signInState = textOf(signIn.state);
    server.signInLimited = boolOf(signIn.limited);
    server.signInProblem = textOf(signIn.problem);
    server.signInUnreadable = boolOf(signIn.unreadable);
  }
  const plugin = source.plugin !== undefined && source.plugin !== null ? source.plugin : undefined;
  if (plugin !== undefined) {
    server.pluginName = textOf(plugin.name).length > 0 ? textOf(plugin.name) : textOf(plugin.key);
  }
  if (problem !== undefined) {
    server.problemKind = textOf(problem.kind);
    server.problemDetail = textOf(problem.detail);
  }
  return server;
}

// ---- requests ----

class ServerIdRequest {
  id: string = '';
}

class SetAgentEnabledRequest {
  id: string = '';
  agent: string = '';
  enabled: boolean = false;
}

class ProblemsRequest {
  ids?: string[];
  requestId?: string;
}

class SignInStartRequest {
  id: string = '';
  mode: string = 'paste';
}

class SignInWaitRequest {
  flowId: string = '';
  afterRevision: number = 0;
}

class SignInFinishRequest {
  flowId: string = '';
  query: string = '';
}

// ---- reads ----

export async function readMcpServers(service: ConnectionService,
  hostId: string): Promise<McpListInfo> {
  const result = await mcpCall<McpHostListSource>(service, hostId, 'mcpServers.list');
  const info = new McpListInfo();
  const servers = result.servers !== undefined && result.servers !== null
    ? result.servers : [];
  for (let i = 0; i < servers.length; i++) {
    info.servers.push(parseServer(servers[i], undefined));
  }
  const files = result.agentFiles;
  if (files !== undefined && files !== null) {
    info.agentFiles = files;
  }
  const agentProblems = result.agentProblems;
  if (agentProblems !== undefined && agentProblems !== null) {
    const names = Object.keys(agentProblems);
    for (let i = 0; i < names.length; i++) {
      info.agentProblems.push(names[i]);
    }
  }
  return info;
}

/** The editor's view of one server: masked secret names and the version a save must send. */
export async function readMcpServerDetails(service: ConnectionService, hostId: string,
  id: string): Promise<McpDetailsInfo> {
  const request = new ServerIdRequest();
  request.id = id;
  const result = await mcpCall<DetailsSource>(service, hostId, 'mcpServers.details', request);
  const details = new McpDetailsInfo();
  details.id = textOf(result.id).length > 0 ? textOf(result.id) : id;
  details.version = textOf(result.version);
  const server = result.server !== undefined && result.server !== null ? result.server : undefined;
  if (server !== undefined) {
    details.name = textOf(server.name);
    details.transport = textOf(server.transport).length > 0 ? textOf(server.transport)
      : TRANSPORT_COMMAND;
    details.url = textOf(server.url);
    details.command = textOf(server.command);
    details.args = stringArray(server.args);
    const headers = server.headers !== undefined && server.headers !== null ? server.headers : [];
    for (let i = 0; i < headers.length; i++) {
      details.headerKeys.push(textOf(headers[i].key));
    }
    const env = server.env !== undefined && server.env !== null ? server.env : [];
    for (let i = 0; i < env.length; i++) {
      details.envKeys.push(textOf(env[i].key));
    }
    if (details.url.length > 0) {
      details.addressLine = details.url;
    } else {
      details.addressLine = details.command;
      for (let i = 0; i < details.args.length; i++) {
        details.addressLine += (details.addressLine.length > 0 ? ' ' : '') + details.args[i];
      }
    }
  }
  return details;
}

/** One problem per server id, from the host's health check. */
export async function readMcpProblems(service: ConnectionService,
  hostId: string): Promise<Record<string, McpProblemInfo>> {
  const request = new ProblemsRequest();
  request.requestId = 'mobile-mcp-' + Date.now();
  const result = await mcpCall<ProblemsSource>(service, hostId, 'mcpServers.problems', request);
  const out: Record<string, McpProblemInfo> = {};
  const problems = result.problems;
  if (problems !== undefined && problems !== null) {
    const ids = Object.keys(problems);
    for (let i = 0; i < ids.length; i++) {
      const source = problems[ids[i]];
      if (source !== undefined && source !== null) {
        const info = new McpProblemInfo();
        info.kind = textOf(source.kind);
        info.detail = textOf(source.detail);
        out[ids[i]] = info;
      }
    }
  }
  return out;
}

// ---- writes ----

function emptyServer(): McpServerInfo {
  return new McpServerInfo();
}

export async function setMcpAgentEnabled(service: ConnectionService, hostId: string,
  id: string, agent: string, enabled: boolean): Promise<McpServerInfo> {
  const request = new SetAgentEnabledRequest();
  request.id = id;
  request.agent = agent;
  request.enabled = enabled;
  const result = await mcpCall<ServerReplySource>(service, hostId, 'mcpServers.setAgentEnabled',
    request);
  return result.server !== undefined && result.server !== null
    ? parseServer(result.server, undefined) : emptyServer();
}

export async function signOutMcpServer(service: ConnectionService, hostId: string,
  id: string): Promise<McpServerInfo> {
  const request = new ServerIdRequest();
  request.id = id;
  const result = await mcpCall<ServerReplySource>(service, hostId, 'mcpServers.signOut', request);
  return result.server !== undefined && result.server !== null
    ? parseServer(result.server, undefined) : emptyServer();
}

export async function removeMcpServer(service: ConnectionService, hostId: string,
  id: string): Promise<void> {
  const request = new ServerIdRequest();
  request.id = id;
  await mcpCall<Object>(service, hostId, 'mcpServers.remove', request);
}

/** Starts Orca's own sign-in; the phone opens the URL and pastes the query its browser returned. */
export async function startMcpSignIn(service: ConnectionService, hostId: string,
  id: string): Promise<McpSignInStart> {
  const start = new McpSignInStart();
  const request = new SignInStartRequest();
  request.id = id;
  request.mode = 'paste';
  try {
    const attempt = await mcpCall<SignInAttemptSource>(service, hostId,
      'mcpServers.signIn.start', request);
    start.flowId = textOf(attempt.flowId);
    start.revision = attempt.revision !== undefined && attempt.revision !== null
      ? attempt.revision : 0;
    start.state = textOf(attempt.state);
    start.authorizationUrl = textOf(attempt.authorizationUrl);
    start.redirectUri = textOf(attempt.redirectUri);
    start.expiresAt = attempt.expiresAt !== undefined && attempt.expiresAt !== null
      ? attempt.expiresAt : 0;
    if (start.state === 'failed') {
      start.errorText = signInFailureText(textOf(attempt.code));
    }
  } catch (err) {
    start.errorText = err instanceof Error ? err.message : '登录失败';
  }
  return start;
}

export async function finishMcpSignIn(service: ConnectionService, hostId: string,
  flowId: string, query: string): Promise<McpSignInResult> {
  const result = new McpSignInResult();
  const request = new SignInFinishRequest();
  request.flowId = flowId;
  request.query = query;
  try {
    const attempt = await mcpCall<SignInAttemptSource>(service, hostId,
      'mcpServers.signIn.finish', request);
    result.state = textOf(attempt.state);
    if (result.state === 'failed') {
      result.errorText = signInFailureText(textOf(attempt.code));
    }
  } catch (err) {
    result.errorText = err instanceof Error ? err.message : '登录失败';
  }
  return result;
}

/** Waits for the next change of a sign-in attempt; used when a routed return lands on the host. */
export async function waitMcpSignIn(service: ConnectionService, hostId: string,
  flowId: string, afterRevision: number): Promise<McpSignInResult> {
  const result = new McpSignInResult();
  const request = new SignInWaitRequest();
  request.flowId = flowId;
  request.afterRevision = afterRevision;
  try {
    const attempt = await mcpCall<SignInAttemptSource>(service, hostId,
      'mcpServers.signIn.wait', request);
    result.state = textOf(attempt.state);
    if (result.state === 'failed') {
      result.errorText = signInFailureText(textOf(attempt.code));
    }
  } catch (err) {
    result.errorText = err instanceof Error ? err.message : '登录失败';
  }
  return result;
}

// ---- display helpers ----

function signInFailureText(code: string): string {
  if (code === 'unsupported') {
    return '这个服务器暂不支持 Orca 登录。';
  }
  if (code === 'unavailable') {
    return '连不上这个服务器，请检查地址后重试。';
  }
  if (code === 'expired') {
    return '登录已过期，请重试。';
  }
  if (code === 'denied') {
    return '授权被拒绝。';
  }
  if (code === 'desktop-only') {
    return '请在电脑上的 Orca 里登录。';
  }
  if (code.length > 0) {
    return '登录失败（' + code + '）。';
  }
  return '登录失败。';
}

/** stdio for a command server, HTTP for a URL one. */
export function transportLabel(transport: string): string {
  return transport === TRANSPORT_HTTP ? 'HTTP' : 'stdio';
}

export function signInText(server: McpServerInfo): string {
  if (server.signInState === 'signed-in') {
    return server.signInLimited ? '已登录（无刷新令牌）' : '已登录';
  }
  if (server.signInState === 'signed-out') {
    if (server.signInProblem === 'unreachable') {
      return '未登录（连不上）';
    }
    return '未登录';
  }
  if (server.signInState === 'lost') {
    if (server.signInUnreadable) {
      return '登录失效，需要重新输入';
    }
    return server.signInProblem === 'unreachable' ? '登录失效（连不上）' : '登录失效';
  }
  return '';
}

export function problemText(kind: string, detail: string): string {
  const label = kind === 'sign-in' ? '需要登录'
    : (kind === 'failed' ? '连接失败' : (kind === 'unconfirmed' ? '未确认' : kind));
  return detail.length > 0 ? label + '：' + detail : label;
}