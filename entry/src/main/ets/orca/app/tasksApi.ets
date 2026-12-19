/**
 * Task tracker reads and writes (Linear today).
 *
 * Every call resolves its socket the same way the bot pages do: the primary
 * paired client when there is no host id, a directly paired host's own client
 * when it has one, and the primary client with `executionHost` for a relayed
 * server.
 *
 * Jira is deliberately not implemented: the phone whitelist has the jira.*
 * methods, but its setup needs a site URL, an account email and an API token,
 * and the detail payload differs (no shared state/priority model). Wiring it
 * with Linear's models would pretend it works, so it stays a TODO until the
 * Jira pages get their own models and setup flow.
 */
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient } from '../protocol/rpc';

export const LINEAR_PRIORITY_NONE: number = 0;
export const LINEAR_PRIORITY_URGENT: number = 1;
export const LINEAR_PRIORITY_HIGH: number = 2;
export const LINEAR_PRIORITY_MEDIUM: number = 3;
export const LINEAR_PRIORITY_LOW: number = 4;

export const GROUP_TODO: string = 'todo';
export const GROUP_PROGRESS: string = 'progress';
export const GROUP_DONE: string = 'done';
export const GROUP_CANCELED: string = 'canceled';
export const GROUP_UNKNOWN: string = 'unknown';

/** One Linear workspace's connection state, narrowed to what the pages draw. */
export class LinearStatusInfo {
  connected: boolean = false;
  viewerName: string = '';
  viewerEmail: string = '';
  /** The selection the host reports; may be 'all'. */
  workspaceId: string = '';
  activeWorkspaceId: string = '';
  workspaceName: string = '';
  /** Non-empty when a saved token can no longer be decrypted. */
  credentialError: string = '';
}

export class LinearTeamInfo {
  id: string = '';
  name: string = '';
  key: string = '';
  workspaceId: string = '';
  workspaceName: string = '';
}

export class LinearIssueInfo {
  id: string = '';
  identifier: string = '';
  title: string = '';
  description: string = '';
  url: string = '';
  /** Host state id; preferred over the localized name when matching a Select row. */
  stateId: string = '';
  stateName: string = '';
  stateType: string = '';
  stateColor: string = '';
  teamId: string = '';
  teamName: string = '';
  teamKey: string = '';
  assigneeId: string = '';
  assigneeName: string = '';
  priority: number = LINEAR_PRIORITY_NONE;
  updatedAt: string = '';
  workspaceId: string = '';
  workspaceName: string = '';
}

export class LinearCommentInfo {
  id: string = '';
  body: string = '';
  createdAt: string = '';
  authorName: string = '';
  avatarUrl: string = '';
}

export class LinearStateInfo {
  id: string = '';
  name: string = '';
  type: string = '';
  color: string = '';
  position: number = 0;
}

export class LinearMemberInfo {
  id: string = '';
  displayName: string = '';
  avatarUrl: string = '';
}

export class LinearIssueList {
  items: LinearIssueInfo[] = [];
  hasMore: boolean = false;
  /** Workspace read errors the host reported in-band; empty when everything loaded. */
  warnings: string[] = [];
}

export class LinearConnectResult {
  ok: boolean = false;
  errorText: string = '';
  workspaceName: string = '';
}

class TasksRpc {
  client: OrcaRpcClient | undefined = undefined;
  executionHost: string | undefined = undefined;
}

/** The client for a host, plus the relay argument the request needs. */
function resolveRpc(service: ConnectionService, hostId: string): TasksRpc {
  const rpc = new TasksRpc();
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

async function trackerCall<T>(service: ConnectionService, hostId: string,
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

// ---- request payloads (classes: ArkTS forbids untyped object literals) ----

class WorkspaceParams {
  workspaceId?: string;
}

class ConnectParams {
  apiKey: string = '';
}

class ListIssuesParams {
  filter: string = 'all';
  limit: number = 100;
  workspaceId?: string;
}

class IssueIdParams {
  id: string = '';
  workspaceId?: string;
}

class IssueCommentsParams {
  issueId: string = '';
  workspaceId?: string;
}

class AddCommentParams {
  issueId: string = '';
  body: string = '';
  workspaceId?: string;
}

export class LinearIssueUpdates {
  stateId?: string;
  assigneeId?: string | null;
  priority?: number;
}

class UpdateIssueParams {
  id: string = '';
  workspaceId?: string;
  updates: LinearIssueUpdates = new LinearIssueUpdates();
}

class TeamIdParams {
  teamId: string = '';
  workspaceId?: string;
}

// ---- result sources ----

interface ViewerSource {
  displayName?: string;
  email?: string | null;
  organizationName?: string;
}

interface WorkspaceSource {
  id?: string;
  organizationName?: string;
}

interface StatusSource {
  connected?: boolean;
  viewer?: ViewerSource | null;
  workspaces?: WorkspaceSource[];
  activeWorkspaceId?: string | null;
  selectedWorkspaceId?: string | null;
  credentialError?: string;
}

interface TeamSource {
  id?: string;
  name?: string;
  key?: string;
  workspaceId?: string;
  workspaceName?: string;
}

interface IssueStateSource {
  id?: string;
  name?: string;
  type?: string;
  color?: string;
}

interface IssueTeamSource {
  id?: string;
  name?: string;
  key?: string;
}

interface IssueAssigneeSource {
  id?: string;
  displayName?: string;
  avatarUrl?: string;
}

interface IssueSource {
  id?: string;
  identifier?: string;
  title?: string;
  description?: string;
  url?: string;
  state?: IssueStateSource;
  team?: IssueTeamSource;
  assignee?: IssueAssigneeSource | null;
  priority?: number;
  updatedAt?: string;
  workspaceId?: string;
  workspaceName?: string;
}

interface WorkspaceErrorSource {
  workspaceName?: string;
  message?: string;
}

interface IssueListSource {
  items?: IssueSource[];
  hasMore?: boolean;
  errors?: WorkspaceErrorSource[];
}

interface CommentSource {
  id?: string;
  body?: string;
  createdAt?: string;
  user?: IssueAssigneeSource | null;
}

interface StateSource {
  id?: string;
  name?: string;
  type?: string;
  color?: string;
  position?: number;
}

interface MemberSource {
  id?: string;
  displayName?: string;
  avatarUrl?: string;
}

interface ConnectSource {
  ok?: boolean;
  error?: string;
  viewer?: ViewerSource | null;
  workspace?: WorkspaceSource | null;
}

interface MutationSource {
  ok?: boolean;
  error?: string;
}

// ---- parsers ----

function parseStatus(source: StatusSource | undefined): LinearStatusInfo {
  const status = new LinearStatusInfo();
  if (source === undefined || source === null) {
    return status;
  }
  status.connected = boolOf(source.connected);
  const viewer = source.viewer;
  if (viewer !== undefined && viewer !== null) {
    status.viewerName = textOf(viewer.displayName);
    status.viewerEmail = textOf(viewer.email);
    status.workspaceName = textOf(viewer.organizationName);
  }
  const workspaces = source.workspaces !== undefined && source.workspaces !== null
    ? source.workspaces : [];
  const active = textOf(source.activeWorkspaceId).length > 0
    ? textOf(source.activeWorkspaceId)
    : (workspaces.length > 0 ? textOf(workspaces[0].id) : '');
  status.activeWorkspaceId = active;
  const selected = textOf(source.selectedWorkspaceId);
  status.workspaceId = selected.length > 0 ? selected : active;
  if (status.workspaceName.length === 0) {
    for (let i = 0; i < workspaces.length; i++) {
      if (textOf(workspaces[i].id) === (selected.length > 0 ? selected : active)) {
        status.workspaceName = textOf(workspaces[i].organizationName);
        break;
      }
    }
  }
  status.credentialError = textOf(source.credentialError);
  return status;
}

function parseTeam(source: TeamSource): LinearTeamInfo {
  const team = new LinearTeamInfo();
  team.id = textOf(source.id);
  team.name = textOf(source.name);
  team.key = textOf(source.key);
  team.workspaceId = textOf(source.workspaceId);
  team.workspaceName = textOf(source.workspaceName);
  return team;
}

export function parseLinearIssue(source: IssueSource | undefined): LinearIssueInfo {
  const issue = new LinearIssueInfo();
  if (source === undefined || source === null) {
    return issue;
  }
  issue.id = textOf(source.id);
  issue.identifier = textOf(source.identifier);
  issue.title = textOf(source.title);
  issue.description = textOf(source.description);
  issue.url = textOf(source.url);
  const state = source.state;
  if (state !== undefined && state !== null) {
    issue.stateId = textOf(state.id);
    issue.stateName = textOf(state.name);
    issue.stateType = textOf(state.type);
    issue.stateColor = textOf(state.color);
  }
  const team = source.team;
  if (team !== undefined && team !== null) {
    issue.teamId = textOf(team.id);
    issue.teamName = textOf(team.name);
    issue.teamKey = textOf(team.key);
  }
  const assignee = source.assignee;
  if (assignee !== undefined && assignee !== null) {
    issue.assigneeId = textOf(assignee.id);
    issue.assigneeName = textOf(assignee.displayName);
  }
  issue.priority = numOf(source.priority);
  issue.updatedAt = textOf(source.updatedAt);
  issue.workspaceId = textOf(source.workspaceId);
  issue.workspaceName = textOf(source.workspaceName);
  return issue;
}

function parseComment(source: CommentSource): LinearCommentInfo {
  const comment = new LinearCommentInfo();
  comment.id = textOf(source.id);
  comment.body = textOf(source.body);
  comment.createdAt = textOf(source.createdAt);
  const user = source.user;
  if (user !== undefined && user !== null) {
    comment.authorName = textOf(user.displayName);
    comment.avatarUrl = textOf(user.avatarUrl);
  }
  return comment;
}

function parseState(source: StateSource): LinearStateInfo {
  const state = new LinearStateInfo();
  state.id = textOf(source.id);
  state.name = textOf(source.name);
  state.type = textOf(source.type);
  state.color = textOf(source.color);
  state.position = numOf(source.position);
  return state;
}

function parseMember(source: MemberSource): LinearMemberInfo {
  const member = new LinearMemberInfo();
  member.id = textOf(source.id);
  member.displayName = textOf(source.displayName);
  member.avatarUrl = textOf(source.avatarUrl);
  return member;
}

// ---- reads ----

export async function readLinearStatus(service: ConnectionService,
  hostId: string): Promise<LinearStatusInfo> {
  const source = await trackerCall<StatusSource>(service, hostId, 'linear.status');
  return parseStatus(source);
}

/** Validates `apiKey` on the host; an in-band failure is returned, not thrown. */
export async function connectLinear(service: ConnectionService, hostId: string,
  apiKey: string): Promise<LinearConnectResult> {
  const result = new LinearConnectResult();
  const params = new ConnectParams();
  params.apiKey = apiKey;
  const source = await trackerCall<ConnectSource>(service, hostId, 'linear.connect', params);
  if (boolOf(source.ok)) {
    result.ok = true;
    const workspace = source.workspace;
    if (workspace !== undefined && workspace !== null) {
      result.workspaceName = textOf(workspace.organizationName);
    }
  } else {
    result.errorText = textOf(source.error).length > 0 ? textOf(source.error) : '连接失败';
  }
  return result;
}

export async function listLinearTeams(service: ConnectionService, hostId: string,
  workspaceId: string): Promise<LinearTeamInfo[]> {
  const params = new WorkspaceParams();
  if (workspaceId.length > 0) {
    params.workspaceId = workspaceId;
  }
  const sources = await trackerCall<TeamSource[]>(service, hostId, 'linear.listTeams', params);
  const teams: LinearTeamInfo[] = [];
  if (sources !== undefined && sources !== null) {
    for (let i = 0; i < sources.length; i++) {
      teams.push(parseTeam(sources[i]));
    }
  }
  return teams;
}

/**
 * The legacy list shape: `{ items, hasMore, errors }`. Filtering by team is done
 * on the client because the team filter lives on the MCP request shape, whose
 * reply differs from this one.
 */
export async function listLinearIssues(service: ConnectionService, hostId: string,
  filter: string, limit: number, workspaceId: string): Promise<LinearIssueList> {
  const params = new ListIssuesParams();
  params.filter = filter;
  params.limit = limit;
  if (workspaceId.length > 0 && workspaceId !== 'all') {
    params.workspaceId = workspaceId;
  }
  const source = await trackerCall<IssueListSource>(service, hostId, 'linear.listIssues', params);
  const list = new LinearIssueList();
  const items = source !== undefined && source.items !== undefined && source.items !== null
    ? source.items : [];
  for (let i = 0; i < items.length; i++) {
    list.items.push(parseLinearIssue(items[i]));
  }
  list.hasMore = boolOf(source.hasMore);
  const errors = source !== undefined && source.errors !== undefined && source.errors !== null
    ? source.errors : [];
  for (let i = 0; i < errors.length; i++) {
    const where = textOf(errors[i].workspaceName);
    const message = textOf(errors[i].message);
    list.warnings.push((where.length > 0 ? where + '：' : '') + message);
  }
  return list;
}

/** Null when the host no longer knows this issue. */
export async function getLinearIssue(service: ConnectionService, hostId: string,
  id: string, workspaceId: string): Promise<LinearIssueInfo | null> {
  const params = new IssueIdParams();
  params.id = id;
  if (workspaceId.length > 0 && workspaceId !== 'all') {
    params.workspaceId = workspaceId;
  }
  const source = await trackerCall<IssueSource>(service, hostId, 'linear.getIssue', params);
  if (source === undefined || source === null || textOf(source.id).length === 0) {
    return null;
  }
  return parseLinearIssue(source);
}

export async function readIssueComments(service: ConnectionService, hostId: string,
  issueId: string, workspaceId: string): Promise<LinearCommentInfo[]> {
  const params = new IssueCommentsParams();
  params.issueId = issueId;
  if (workspaceId.length > 0 && workspaceId !== 'all') {
    params.workspaceId = workspaceId;
  }
  const sources = await trackerCall<CommentSource[]>(service, hostId, 'linear.issueComments', params);
  const comments: LinearCommentInfo[] = [];
  if (sources !== undefined && sources !== null) {
    for (let i = 0; i < sources.length; i++) {
      comments.push(parseComment(sources[i]));
    }
  }
  return comments;
}

export async function listTeamStates(service: ConnectionService, hostId: string,
  teamId: string, workspaceId: string): Promise<LinearStateInfo[]> {
  const params = new TeamIdParams();
  params.teamId = teamId;
  if (workspaceId.length > 0 && workspaceId !== 'all') {
    params.workspaceId = workspaceId;
  }
  const sources = await trackerCall<StateSource[]>(service, hostId, 'linear.teamStates', params);
  const states: LinearStateInfo[] = [];
  if (sources !== undefined && sources !== null) {
    for (let i = 0; i < sources.length; i++) {
      states.push(parseState(sources[i]));
    }
  }
  states.sort((a: LinearStateInfo, b: LinearStateInfo): number => a.position - b.position);
  return states;
}

export async function listTeamMembers(service: ConnectionService, hostId: string,
  teamId: string, workspaceId: string): Promise<LinearMemberInfo[]> {
  const params = new TeamIdParams();
  params.teamId = teamId;
  if (workspaceId.length > 0 && workspaceId !== 'all') {
    params.workspaceId = workspaceId;
  }
  const sources = await trackerCall<MemberSource[]>(service, hostId, 'linear.teamMembers', params);
  const members: LinearMemberInfo[] = [];
  if (sources !== undefined && sources !== null) {
    for (let i = 0; i < sources.length; i++) {
      members.push(parseMember(sources[i]));
    }
  }
  return members;
}

// ---- writes ----

async function requireOk(service: ConnectionService, hostId: string, method: string,
  params: Object): Promise<void> {
  const source = await trackerCall<MutationSource>(service, hostId, method, params);
  if (!boolOf(source.ok)) {
    const error = textOf(source.error);
    throw new Error(error.length > 0 ? error : '保存失败');
  }
}

export async function updateLinearIssue(service: ConnectionService, hostId: string,
  id: string, workspaceId: string, updates: LinearIssueUpdates): Promise<void> {
  const params = new UpdateIssueParams();
  params.id = id;
  params.updates = updates;
  if (workspaceId.length > 0 && workspaceId !== 'all') {
    params.workspaceId = workspaceId;
  }
  await requireOk(service, hostId, 'linear.updateIssue', params);
}

export async function addLinearIssueComment(service: ConnectionService, hostId: string,
  issueId: string, body: string, workspaceId: string): Promise<void> {
  const params = new AddCommentParams();
  params.issueId = issueId;
  params.body = body;
  if (workspaceId.length > 0 && workspaceId !== 'all') {
    params.workspaceId = workspaceId;
  }
  await requireOk(service, hostId, 'linear.addIssueComment', params);
}

// ---- display helpers ----

export function priorityLabel(priority: number): string {
  if (priority === LINEAR_PRIORITY_URGENT) {
    return '紧急';
  }
  if (priority === LINEAR_PRIORITY_HIGH) {
    return '高';
  }
  if (priority === LINEAR_PRIORITY_MEDIUM) {
    return '中';
  }
  if (priority === LINEAR_PRIORITY_LOW) {
    return '低';
  }
  return '无优先级';
}

/** The collapse section an issue belongs to. */
export function issueGroup(type: string): string {
  if (type === 'started') {
    return GROUP_PROGRESS;
  }
  if (type === 'completed') {
    return GROUP_DONE;
  }
  if (type === 'canceled') {
    return GROUP_CANCELED;
  }
  if (type === 'backlog' || type === 'unstarted') {
    return GROUP_TODO;
  }
  return GROUP_UNKNOWN;
}

export function groupTitle(group: string): string {
  if (group === GROUP_PROGRESS) {
    return '进行中';
  }
  if (group === GROUP_DONE) {
    return '已完成';
  }
  if (group === GROUP_CANCELED) {
    return '已取消';
  }
  if (group === GROUP_TODO) {
    return '待办';
  }
  return '其他';
}

/** Workflow-state type mapped onto the palette keys the app already ships. */
export function stateTint(type: string): ResourceColor {
  if (type === 'started') {
    return $r('app.color.transitioning');
  }
  if (type === 'completed') {
    return $r('app.color.running');
  }
  if (type === 'canceled') {
    return $r('app.color.danger');
  }
  if (type === 'backlog') {
    return $r('app.color.faint');
  }
  return $r('app.color.active_dot');
}

/** Epoch ms for a host ISO timestamp; 0 when it does not parse. */
export function epochOf(iso: string): number {
  if (iso.length === 0) {
    return 0;
  }
  const parsed = new Date(iso).getTime();
  return isNaN(parsed) ? 0 : parsed;
}