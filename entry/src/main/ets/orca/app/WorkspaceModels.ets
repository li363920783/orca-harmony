/** Host rows as the phone keeps them: every field `worktree.ps` / `bots.*` sends, not a filtered subset. */
import { isWithinRecentWindow, sessionRecencyMs } from './sessionWindow';

/** `linkedPR` from RuntimeWorktreePsSummary. */
export class LinkedPRInfo {
  number: number = 0;
  state: string = '';
  title: string = '';
  checksStatus: string = '';
}

/**
 * One agent / sub-session row (RuntimeWorktreeAgentRow). `state` is the host's
 * AGENT_STATUS_STATES value, kept verbatim: working | blocked | waiting | done.
 */
export class AgentSession {
  paneKey: string = '';
  parentPaneKey: string = '';
  address: string = '';
  orcaSessionId: string = '';
  agent: string = '';
  agentType: string = '';
  state: string = '';
  conversationName: string = '';
  displayName: string = '';
  conversationForked: boolean = false;
  taskTitle: string = '';
  prompt: string = '';
  lastAssistantMessage: string = '';
  toolName: string = '';
  toolInput: string = '';
  mainAgentState: string = '';
  interrupted: boolean = false;
  childCount: number = 0;
  subagentCount: number = 0;
  updatedAt: number = 0;
  // Legacy fields other pages read.
  sessionId: string = '';
  transcriptPath: string = '';
  title: string = '';
  terminal: string = '';
  /** True for ps agent rows: the chat is read through the structured journal, not `state`. */
  structured: boolean = false;
}

/** One row of the host's session tab strip (`session.tabs.list`). */
export class SessionTab {
  id: string = '';
  /** terminal | agent-session | browser | file | markdown */
  type: string = 'terminal';
  title: string = '';
  /** The terminal handle for terminal tabs; empty otherwise. */
  terminal: string = '';
  agent: string = '';
  sessionId: string = '';
  isActive: boolean = false;
}

/** RuntimeWorktreePsSummary, flattened with the facts a phone row draws. */
export class WorkspaceRow {
  id: string = '';
  repoId: string = '';
  repo: string = '';
  path: string = '';
  branch: string = '';
  displayName: string = '';
  workspaceKind: string = '';
  hostId: string = '';
  /** Display name of the computer this row lives on; empty reads as the paired desktop. */
  hostLabel: string = '';
  bot: string = '';
  botHome: boolean = false;
  isMainWorktree: boolean = false;
  isPinned: boolean = false;
  isArchived: boolean = false;
  isActive: boolean = false;
  unread: boolean = false;
  parentWorktreeId: string = '';
  childWorktreeIds: string[] = [];
  /** 主机在 lineage 里给的原始父级 key，可能是 `folder:xxx` / `identity:…`，父行不一定在列表里。 */
  parentKey: string = '';
  lastActivityAt: number = 0;
  lastOutputAt: number = 0;
  preview: string = '';
  comment: string = '';
  status: string = '';
  sidebarStatus: string = '';
  workingMode: string = '';
  liveTerminalCount: number = 0;
  linkedPR: LinkedPRInfo | null = null;
  linkedIssue: number = 0;
  agents: AgentSession[] = [];
  // Legacy fields (detail page, file browser, chat navigation).
  name: string = '';
  sessions: number = 0;
}

/** One bot as `bots.list` sends it, plus roster facts merged by the service. */
export class BotRow {
  id: string = '';
  /** The computer this bot lives on: empty is the paired desktop, `runtime:` is a relayed server. */
  hostId: string = '';
  hostLabel: string = '';
  name: string = '';
  agent: string = '';
  avatar: string = '';
  avatarColor: string = '#b3dbf4';
  paused: boolean = false;
  folder: string = '';
  folderWorkspaceId: string = '';
  specialty: string = '';
  homeId: string = '';
  needsYou: number = 0;
  /**
   * Whether those asks hold anything the owner has not looked at yet: the newest others' event
   * on them is past this bot's seen mark. A host too old to say counts as new, so its asks still
   * show. Same predicate as the desktop inbox dot.
   */
  needsYouNew: boolean = false;
  lastActivityAt: number = 0;
  /** Place in the computer's Manual bot order; -1 when the host never placed this bot. */
  sidebarOrder: number = -1;
  createdAt: number = 0;
  preview: string = '';
  /** Its Home Chat's session id: the row whose last message is the bot's own line. */
  chatSessionId: string = '';
  status: string = '';
  /** Base64 PNG for `upload:<revision>` avatars, fetched lazily. */
  png: string = '';
  pngLoaded: boolean = false;
}

/** One shared room as the home list keeps it; the room page re-reads the full group. */
export class BotGroupRow {
  id: string = '';
  /** The computer this room lives on: empty is the paired desktop, `runtime:` is a relayed server. */
  hostId: string = '';
  hostLabel: string = '';
  name: string = '';
  revision: number = 0;
  createdAt: number = 0;
  folder: string = '';
  folderWorkspaceId: string = '';
  memberBotIds: string[] = [];
  remoteMemberCount: number = 0;
  /** -1 when the host never placed this room; the host reads a missing order as -Infinity. */
  sidebarOrder: number = -1;
  latestAuthor: string = '';
  latestText: string = '';
  latestAt: number = 0;
  /** Asked items across this room's local member bots, folded from `bots.list`'s needsYou. */
  needsYou: number = 0;
  /** True when any counted ask on a member bot has not been seen yet. */
  needsYouNew: boolean = false;
}

/** The `bots.list` + `bots.groups.list` answer as the phone keeps it. */
export class BotsSnapshot {
  bots: BotRow[] = [];
  groups: BotGroupRow[] = [];
  botsEnabled: boolean = false;
  hideBotCreatedWorkspaces: boolean = false;
}

/** One roster entry (`bots.roster {withoutChats:true}`). */
export class BotRosterEntry {
  id: string = '';
  name: string = '';
  agent: string = '';
  paused: boolean = false;
  specialty: string = '';
  linked: boolean = false;
  self: boolean = false;
}

/** Workspaces of one repo; the project header draws the count, not the rows. */
export class ProjectGroup {
  repo: string = '';
  repoId: string = '';
  rows: WorkspaceRow[] = [];
  children: WorkspaceRow[] = [];
}

const KNOWN_MAIN: string = '(main)';

/** `refs/heads/feature/x` reads `feature/x`; a plain branch is returned untouched. */
export function shortBranch(branch: string): string {
  if (branch.indexOf('refs/heads/') === 0) {
    return branch.substring('refs/heads/'.length);
  }
  return branch;
}

/** A row's title: display name, else the branch, else the repo. */
export function rowTitle(row: WorkspaceRow): string {
  if (row.displayName.length > 0 && row.displayName !== KNOWN_MAIN) {
    return row.displayName;
  }
  if (row.displayName === KNOWN_MAIN) {
    return 'main';
  }
  return shortBranch(row.branch).length > 0 ? shortBranch(row.branch) : row.repo;
}

export function rowSubtitle(row: WorkspaceRow): string {
  if (row.workspaceKind === 'folder-workspace') {
    return row.path;
  }
  return shortBranch(row.branch);
}

/** Chinese relative clock for list rows; 0 reads empty. */
export function relativeTime(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const diff = Date.now() - ms;
  if (diff < 60000) {
    return '刚刚';
  }
  const minutes = Math.floor(diff / 60000);
  if (minutes < 60) {
    return minutes + ' 分钟前';
  }
  const hours = Math.floor(minutes / 60);
  if (hours < 24) {
    return hours + ' 小时前';
  }
  const days = Math.floor(hours / 24);
  if (days < 30) {
    return days + ' 天前';
  }
  return Math.floor(days / 30) + ' 个月前';
}

/** Working rule shared by every status dot: only live work animates. */
export function isBusyState(state: string): boolean {
  return state === 'working' || state === 'waiting';
}

/** Low to high; unknown states never win a fold. */
const BOT_STATUS_ORDER: string[] = ['inactive', 'done', 'active', 'working', 'permission'];

/** Highest-priority run state among the rows a bot owns; `bots.list` has no status of its own. */
export function foldBotStatus(rows: WorkspaceRow[], name: string): string {
  if (name.length === 0) {
    return '';
  }
  let best: string = '';
  let bestRank: number = -1;
  for (let i = 0; i < rows.length; i++) {
    if (rows[i].bot !== name) {
      continue;
    }
    const rank = BOT_STATUS_ORDER.indexOf(rows[i].status);
    if (rank > bestRank) {
      bestRank = rank;
      best = rows[i].status;
    }
  }
  return best;
}

export function isEmptyId(id: string): boolean {
  return id.length === 0;
}

/** Last path segment; a trailing slash is ignored. */
export function dirBasename(path: string): string {
  if (path.length === 0) {
    return '';
  }
  const trimmed: string = path.charAt(path.length - 1) === '/' ? path.substring(0, path.length - 1) : path;
  const slash: number = trimmed.lastIndexOf('/');
  return slash >= 0 ? trimmed.substring(slash + 1) : trimmed;
}

/** Project label for session rows: repo name first, else the directory's basename. */
export function projectLabel(repo: string, path: string): string {
  return repo.length > 0 ? repo : dirBasename(path);
}

/** One agent row and the workspace it lives in, for the sessions tab. */
export class SessionRef {
  workspaceId: string = '';
  workspaceName: string = '';
  hostId: string = '';
  repo: string = '';
  /** Workspace directory; only read when repo is empty, to fall back to its basename. */
  path: string = '';
  /** Own row's lastActivityAt, used with agent.updatedAt to decide the 24h recent window. */
  lastActivityAt: number = 0;
  agent: AgentSession = new AgentSession();
  /** Text the chat opens with in its box (an Up-next suggestion's ask); empty is no draft. */
  draft: string = '';
}

/** Projects are headers, workspaces rows: same `repo` groups together, `parentWorktreeId` nests. */
export function groupProjects(rows: WorkspaceRow[]): ProjectGroup[] {
  const groups: ProjectGroup[] = [];
  const byRepo: Map<string, number> = new Map<string, number>();
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    if (row.botHome) {
      continue;
    }
    let at = byRepo.get(row.repo);
    if (at === undefined) {
      const group = new ProjectGroup();
      group.repo = row.repo.length > 0 ? row.repo : '(无仓库)';
      group.repoId = row.repoId;
      byRepo.set(row.repo, groups.length);
      groups.push(group);
      at = groups.length - 1;
    }
    if (row.parentWorktreeId.length > 0) {
      groups[at].children.push(row);
    } else {
      groups[at].rows.push(row);
    }
  }
  return groups;
}

/** Row facts under the title: project, workspace, agent — deduped and never the title again. */
export function sessionFacts(ref: SessionRef, title: string): string {
  const parts: string[] = [];
  const candidates: string[] = [projectLabel(ref.repo, ref.path), ref.workspaceName, ref.agent.agentType];
  for (let i = 0; i < candidates.length; i++) {
    const value = candidates[i];
    if (value.length > 0 && value !== title && parts.indexOf(value) < 0) {
      parts.push(value);
    }
  }
  return parts.join(' · ');
}

/** Every agent row once, newest first; empty sessions filtered. */
export function collectSessions(rows: WorkspaceRow[]): SessionRef[] {
  const out: SessionRef[] = [];
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    for (let j = 0; j < row.agents.length; j++) {
      const agent = row.agents[j];
      if (agent.sessionId.length === 0 && agent.paneKey.length === 0) {
        continue;
      }
      const ref = new SessionRef();
      ref.workspaceId = row.id;
      ref.workspaceName = rowTitle(row);
      ref.hostId = row.hostId;
      ref.repo = row.repo;
      ref.path = row.path;
      ref.lastActivityAt = row.lastActivityAt;
      ref.agent = agent;
      out.push(ref);
    }
  }
  out.sort((a: SessionRef, b: SessionRef): number => b.agent.updatedAt - a.agent.updatedAt);
  return out;
}

/** True when the session itself or its workspace row was active inside the trailing 24h. */
export function isRecentSession(ref: SessionRef, now: number): boolean {
  return isWithinRecentWindow(sessionRecencyMs(ref.agent.updatedAt, ref.lastActivityAt), now);
}

/** Row subtitle: never fall back to the agent name, it reads as a summary it is not. */
/** Bot previews are markdown; a one-line row wants the first line with the markers taken off. */
function firstPlainLine(raw: string): string {
  let line: string = '';
  const trimmed: string = raw.trim();
  for (let i = 0; i < trimmed.length; i++) {
    const c: string = trimmed.charAt(i);
    if (c === '\n' || c === '\r') {
      break;
    }
    line += c;
  }
  line = line.replace(/^[#>\-*\s]+/, '').replace(/[*_`#>]/g, '').replace(/\s+/g, ' ').trim();
  return line.length > 80 ? line.substring(0, 80) + '…' : line;
}

/** The row's second line: the latest session excerpt, and only without one its persona. */
export function botSubtitle(bot: BotRow): string {
  // A preview is the bot's last message: newlines would break the one-line row.
  const latest = firstPlainLine(bot.preview);
  if (latest.length > 0) {
    return latest;
  }
  if (bot.specialty.length > 0) {
    return bot.specialty;
  }
  if (bot.paused) {
    return '已暂停';
  }
  if (bot.folder.length > 0) {
    const slash = bot.folder.lastIndexOf('/');
    return slash >= 0 ? bot.folder.substring(slash + 1) : bot.folder;
  }
  return bot.agent;
}

/** Agents of one workspace the bot owns, and its child chats. ps rows name the bot, never its id. */
export function botWorkspaces(rows: WorkspaceRow[], bot: BotRow): WorkspaceRow[] {
  const out: WorkspaceRow[] = [];
  for (let i = 0; i < rows.length; i++) {
    if ((bot.name.length > 0 && rows[i].bot === bot.name)
      || (bot.homeId.length > 0 && rows[i].id === bot.homeId)) {
      out.push(rows[i]);
    }
  }
  return out;
}