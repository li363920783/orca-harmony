import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { declareClientCapabilities } from './Capabilities';
import { CONVERSATION_STOP_CAPABILITY, historyTimeoutMs, nextHolderId, openStructuredSession, QUEUED_FOLLOW_UP_CAPABILITY, StructuredItem } from './structuredChat';
import { parsePairingInput } from '../protocol/pairing';
import type { PairingOffer } from '../protocol/pairing';
import { OrcaRpcClient, RpcCallResult, RpcEnvelope } from '../protocol/rpc';
import { relayCredentialHash } from '../protocol/relay';
import type { PairingRelay, RelayCredential, RelayInstallationStore, RelayResumeRecord, RelayResumeStore } from '../protocol/relay';
import { encodeBase64Url, utf8Encode } from '../core/bytes';
import { sha256 } from '../core/sha256';
import {
  decodeTerminalStreamFrame,
  frameText,
  TERMINAL_OP_ERROR,
  TERMINAL_OP_OUTPUT,
  TERMINAL_OP_SNAPSHOT_CHUNK,
  TERMINAL_OP_SNAPSHOT_END,
  TERMINAL_OP_SNAPSHOT_START
} from '../protocol/terminalStream';
import { WsAdapter } from '../platform/WsAdapter';
import { AgentSession, BotGroupRow, BotsSnapshot, BotRow, BotRosterEntry, foldBotStatus, LinkedPRInfo, SessionTab, WorkspaceRow } from './WorkspaceModels';
import { runSelfTests } from '../core/selftest';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

/**
 * Prefix of every "no socket can carry this call" error. Pages match it to tell a dropped
 * connection (retry when the socket is back) from a real read failure (show the error).
 */
export const NOT_CONNECTED_PREFIX: string = '未连接：';

export function isNotConnectedError(err: Object): boolean {
  return err instanceof Error && err.message.startsWith(NOT_CONNECTED_PREFIX);
}
const CLIENT_ID: string = 'orca-native';
const VIEWPORT_COLS: number = 96;
const VIEWPORT_ROWS: number = 40;

interface StatusResult {
  runtimeId?: string;
  capabilities?: string[];
  machineName?: string;
  hostDescriptor?: HostDescriptorSource;
}

interface HostDescriptorSource {
  installationId?: string;
}

/** One `mobileRelay.hosts.list` entry: a server this desktop can relay the phone to. */
interface RelayHostSource {
  hostId?: string;
  label?: string;
  health?: string;
  relay?: string;
  installationId?: string;
}

interface RelayHostsResult {
  hosts?: RelayHostSource[];
}

interface ProviderSession {
  id?: string;
  transcriptPath?: string;
}

interface AgentStatus {
  agentType?: string;
  state?: string;
  providerSession?: ProviderSession;
}

interface NativeChatIdentity {
  agent?: string;
  sessionId?: string;
  transcriptPath?: string;
}

/** RuntimeWorktreeAgentRow; old hosts omit most of these. */
interface AgentRowSource {
  paneKey?: string;
  parentPaneKey?: string | null;
  address?: string;
  orcaSessionId?: string;
  agentType?: string | null;
  state?: string;
  conversationName?: string;
  conversationForked?: boolean;
  displayName?: string | null;
  taskTitle?: string | null;
  prompt?: string;
  lastAssistantMessage?: string | null;
  toolName?: string | null;
  toolInput?: string | null;
  interrupted?: boolean;
  mainAgent?: MainAgentSource | null;
  subagents?: AgentChildSource[];
  children?: AgentChildSource[];
  updatedAt?: number;
}

interface MainAgentSource {
  state?: string;
}

interface AgentChildSource {
  paneKey?: string;
}

interface LinkedPRSource {
  number?: number;
  state?: string;
  title?: string;
  checksStatus?: string;
}

interface TabRecord {
  type?: string;
  id?: string;
  title?: string;
  terminal?: string | null;
  agent?: string;
  sessionId?: string;
  isActive?: boolean;
  launchAgent?: string;
  agentStatus?: AgentStatus;
  nativeChatIdentity?: NativeChatIdentity;
}

interface TabsResult {
  type?: string;
  removed?: boolean;
  activeTabId?: string | null;
  tabs?: TabRecord[];
}

interface TerminalRecord {
  handle: string;
  title?: string;
  agent?: string;
}

interface TerminalInventory {
  terminals?: TerminalRecord[];
}

/** RuntimeWorktreePsSummary, fields the phone draws. */
interface PsRow {
  worktreeId?: string;
  repoId?: string;
  repo?: string;
  path?: string;
  branch?: string;
  displayName?: string;
  workspaceKind?: string;
  hostId?: string;
  status?: string;
  sidebarStatus?: string;
  workingMode?: string;
  unread?: boolean;
  isPinned?: boolean;
  isArchived?: boolean;
  isActive?: boolean;
  isMainWorktree?: boolean;
  bot?: string;
  botHome?: boolean;
  parentWorktreeId?: string | null;
  childWorktreeIds?: string[];
  lastActivityAt?: number;
  lastOutputAt?: number | null;
  preview?: string;
  comment?: string;
  liveTerminalCount?: number;
  linkedPR?: LinkedPRSource | null;
  linkedIssue?: number | null;
  agents?: AgentRowSource[];
  /** 真机上 parentWorktreeId 常为空，父子关系实际走这里。 */
  workspaceLineage?: WorkspaceLineageSource | null;
}

interface WorkspaceLineageSource {
  parentWorkspaceKey?: string;
  parentInstanceId?: string;
  childInstanceId?: string;
}

interface BotSource {
  id?: string;
  name?: string;
  agent?: string;
  avatar?: string | null;
  avatarColor?: string | null;
  paused?: boolean;
  folder?: string;
  folderWorkspaceId?: string;
  chatSessionId?: string | null;
  sidebarOrder?: number;
  createdAt?: number;
  /** The owner's read mark on this bot's items; absent on older hosts. */
  itemsSeen?: number;
}

interface BotsListResult {
  bots?: BotSource[];
  botsEnabled?: boolean;
  hideBotCreatedWorkspaces?: boolean;
  needsYou?: Record<string, number>;
  /** Newest others' event id on each bot's counted asks; absent on older hosts. */
  needsYouOthersLast?: Record<string, number>;
}

interface GroupRemoteMemberSource {
  botId?: string | null;
}

interface GroupMemberSource {
  botId?: string | null;
}

interface GroupLatestSource {
  authorName?: string | null;
  text?: string | null;
  at?: number | null;
}

interface GroupSource {
  id?: string | null;
  name?: string | null;
  revision?: number | null;
  createdAt?: number | null;
  folder?: string | null;
  folderWorkspaceId?: string | null;
  members?: GroupMemberSource[] | null;
  remoteMembers?: GroupRemoteMemberSource[] | null;
  sidebarOrder?: number | null;
  latest?: GroupLatestSource | null;
}

interface GroupListResult {
  groups?: GroupSource[] | null;
}

interface BotRosterSource {
  id?: string;
  name?: string;
  agent?: string;
  paused?: boolean;
  specialty?: string;
  linked?: boolean;
  self?: boolean;
}

interface BotRosterResult {
  bots?: BotRosterSource[];
}

interface BotAvatarResult {
  png?: string | null;
}

class BotRosterParams {
  withoutChats: boolean = true;
}

class BotAvatarParams {
  botId: string = '';
}

interface PsResult {
  worktrees?: PsRow[];
}

/** A server's own rows, fetched through the desktop's relay cache. */
interface RelayWorktreesResult {
  worktrees?: PsRow[] | null;
}

class RelayWorktreesParams {
  hostId: string = '';
}

interface RepoRecord {
  id: string;
  displayName?: string;
  path?: string;
  kind?: string;
}

interface RepoListResult {
  repos?: RepoRecord[];
}

interface ChatBlock {
  type?: string;
  text?: string;
}

interface ChatRow {
  id?: string;
  role?: string;
  blocks?: ChatBlock[];
}

interface ChatReadResult {
  messages?: ChatRow[];
  hasMore?: boolean;
  beforeOffset?: number;
}

interface SettingsPayload {
  defaultTuiAgent?: string;
  disabledTuiAgents?: string[];
}

interface SettingsResult {
  settings?: SettingsPayload;
}

class PsParams {
  limit: number = 10000;
}

class TerminalClient {
  id: string = CLIENT_ID;
  type: string = 'mobile';
}

class Viewport {
  cols: number = VIEWPORT_COLS;
  rows: number = VIEWPORT_ROWS;
}

class TerminalListRequest {
  worktree: string = '';
  includeVisualLayouts: boolean = false;
  includePreview: boolean = false;
}

class TerminalSendParams {
  terminal: string = '';
  client: TerminalClient = new TerminalClient();
  text: string = '';
  enter: boolean = true;
}

class TerminalCapabilities {
  terminalBinaryStream: number = 1;
}

class TerminalSubscribeParams {
  terminal: string = '';
  client: TerminalClient = new TerminalClient();
  viewport: Viewport = new Viewport();
  capabilities: TerminalCapabilities = new TerminalCapabilities();
}

class TerminalUnsubscribeParams {
  subscriptionId: string = '';
  client: TerminalClient = new TerminalClient();
}

class WorktreeSelector {
  worktree: string = '';
}

class TabActivateParams extends WorktreeSelector {
  tabId: string = '';
}

class TabCloseParams extends WorktreeSelector {
  tabId: string = '';
  terminal: string | undefined = undefined;
}

class TabsUnsubscribeParams extends WorktreeSelector {
  subscriptionId: string = '';
}

class ChatCapabilities {
  transcriptSourceOrder: number = 1;
}

class ChatReadParams {
  agent: string = '';
  sessionId: string = '';
  limit: number = 80;
  capabilities: ChatCapabilities = new ChatCapabilities();
  transcriptPath: string | undefined = undefined;
}

class WorktreeCreateParams {
  repo: string = '';
  name: string | undefined = undefined;
  displayName: string | undefined = undefined;
  setupDecision: string = 'skip';
  runHooks: boolean = false;
  activate: boolean = false;
  clientMutationId: string = '';
}

class WorktreeRemoveParams {
  worktree: string = '';
  runHooks: boolean = false;
  force: boolean = false;
}

class WorktreeSetParams {
  worktree: string = '';
  isUnread: boolean | undefined = undefined;
  isPinned: boolean | undefined = undefined;
}

// Row models live in WorkspaceModels.ets; re-exported so existing pages keep importing them here.
export { AgentSession, WorkspaceRow, BotRow, BotGroupRow, BotRosterEntry, BotsSnapshot, LinkedPRInfo, SessionTab };

export class TerminalInfo {
  handle: string = '';
  title: string = '';
  agent: string = '';
  /** Empty for the paired desktop; `runtime:…` for a relayed server. */
  hostId: string = '';
}

export class RepoInfo {
  id: string = '';
  name: string = '';
  path: string = '';
}

export class ChatLine {
  role: string = '';
  text: string = '';
}

export class ChatSnapshot {
  lines: ChatLine[] = [];
  hasMore: boolean = false;
  /** Structured sessions: journal rows keyed by itemId, plus the write fence. */
  items: StructuredItem[] = [];
  fence: number = 0;
}

export class ConnectResult {
  runtimeId: string = '';
  endpoint: string = '';
  rows: WorkspaceRow[] = [];
  repos: RepoInfo[] = [];
  bots: BotsSnapshot = new BotsSnapshot();
}

/** One saved pairing link and what the last connect did with it; settings lists these. */
export class LinkStatus {
  /** Position in the saved-link list. */
  index: number = 0;
  label: string = '';
  /** `direct` or `relay`. */
  kind: string = '';
  /** `connected`, `standby` (kept for failover, not dialed), `failed` or `pending`. */
  state: string = '';
  /** Why it failed, or what it is standing by for. */
  detail: string = '';
}

class ProvisionRelayParams {
  reqId: string = '';
  newResumeTokenHash: string = '';
}

class GetEndpointsParams {
  installReqId: string | undefined = undefined;
  resumeConfirmReqId: string | undefined = undefined;
}

interface CredentialInstalledSource {
  currentVersion?: number;
  resumeExpiresAt?: number;
}

interface RelayEndpointSource {
  cellUrl?: string;
  directorUrl?: string;
  assignmentEpoch?: number;
}

interface InstallStatusSource {
  state?: string;
  result?: CredentialInstalledSource;
}

interface ResumeConfirmationSource {
  currentVersion?: number;
  resumeExpiresAt?: number;
}

interface PairingEndpointsSource {
  relay?: RelayEndpointSource | null;
  installStatus?: InstallStatusSource;
  resumeConfirmation?: ResumeConfirmationSource;
}

/** How one relay link is dialed: which cell, and with which credential. */
interface RelayDial {
  relay: PairingRelay;
  credential: RelayCredential | undefined;
}

/** What one relayed server contributed: its bots plus the rows its status was folded from. */
export class ServerSnapshot {
  bots: BotRow[] = [];
  groups: BotGroupRow[] = [];
  rows: WorkspaceRow[] = [];
}

const DIRECT_HANDSHAKE_TIMEOUT_MS: number = 8000;
const RELAY_HANDSHAKE_TIMEOUT_MS: number = 6000;

/** One socket that finished its handshake, not yet registered into the pool. */
class DialResult {
  index: number = 0;
  client: OrcaRpcClient | undefined = undefined;
  runtimeId: string = '';
  caps: string[] = [];
  label: string = '';
  installation: string = '';
  endpoint: string = '';
  relay: PairingRelay | undefined = undefined;
  dial: RelayDial | undefined = undefined;
  error: string = '';
  key: string = '';
  registered: boolean = false;
}

class RelayInviteJob {
  index: number = 0;
  offer: PairingOffer | undefined = undefined;
  relay: PairingRelay | undefined = undefined;
  dial: RelayDial | undefined = undefined;
  installation: string = '';
}

/** One direct host's rows and bots, read in parallel with the other hosts and relayed servers. */
class HostSnapshot {
  key: string = '';
  rows: WorkspaceRow[] = [];
  bots: BotsSnapshot = new BotsSnapshot();
}

/** A pull-to-refresh answer: local + relayed workspace rows and every computer's bots. */
export class RefreshSnapshot {
  rows: WorkspaceRow[] = [];
  bots: BotsSnapshot = new BotsSnapshot();
}

/** One computer a read can be scoped to; `hostId` `''` is the paired desktop. */
export class HostOption {
  hostId: string = '';
  label: string = '';
}

function textOf(value: string | null | undefined): string {
  return value !== undefined && value !== null ? value : '';
}

/**
 * The desktop inbox dot's predicate: an ask is new when someone else moved it past the owner's
 * saw mark. A host that does not send `needsYouOthersLast` cannot say what is new, so its asks
 * count as new until answered (the desktop's own comment on `botHasNewNeedingYou`).
 */
function botHasNewNeedsYou(count: number, othersLast: number | undefined,
  itemsSeen: number | undefined): boolean {
  if (count <= 0) {
    return false;
  }
  if (othersLast === undefined) {
    return true;
  }
  return othersLast > (itemsSeen !== undefined ? itemsSeen : 0);
}

/** The paired desktop's own display name, for telling its rows from a server's. */
function labelOf(status: StatusResult): string {
  const name = status.machineName !== undefined ? status.machineName : '';
  return name.length > 0 ? name : '这台电脑';
}

/** The offer's relay with the cell the desktop last reported for this host. */
function relayAtCell(relay: PairingRelay, record: RelayResumeRecord): PairingRelay {
  const out: PairingRelay = {
    v: 1,
    directorUrl: record.directorUrl.length > 0 ? record.directorUrl : relay.directorUrl,
    cellUrl: record.cellUrl,
    assignmentEpoch: record.assignmentEpoch,
    relayHostId: relay.relayHostId,
    inviteToken: relay.inviteToken,
    e2eeFraming: 2
  };
  if (relay.inviteExpiresAt !== undefined) {
    out.inviteExpiresAt = relay.inviteExpiresAt;
  }
  return out;
}

function randomBytes(length: number): Uint8Array {
  return cryptoFramework.createRandom().generateRandomSync(length).data;
}

/** Pair link -> E2EE handshake -> status.get/worktree.ps/repo.list, every stage logged to hilog. */
export class ConnectionService {
  /** The first paired computer. Its rows carry hostId `''`, the shape every page already knows. */
  private client: OrcaRpcClient | undefined = undefined;
  /** Further directly paired computers, keyed by their `runtime:…` host id. */
  private hosts: Map<string, OrcaRpcClient> = new Map();
  private labels: Map<string, string> = new Map();
  /**
   * Each directly paired computer's store identity (`status.hostDescriptor.installationId`), by key.
   * A relay row's `hostId` is the desktop's environment id, never this runtimeId, so this is the
   * only field that tells the same server apart once the phone dials it directly. Empty when the
   * host reports none.
   */
  private installations: Map<string, string> = new Map();
  /** Servers the paired desktop relays, as of the last hosts.list; empty hostId is the desktop. */
  private relayLabels: Map<string, string> = new Map();
  private caps: Map<string, string[]> = new Map();
  private linking: boolean = false;
  /** Fired once when a live socket drops; the page owns the retry policy. */
  onDrop: (() => void) | undefined = undefined;
  /** Relay resume credentials; the page hands its OfferStore in so a relay link outlives its invite. */
  resumeStore: RelayResumeStore | undefined = undefined;
  /** Which installation each relay link reaches; learned over its socket, kept across reconnects. */
  installationStore: RelayInstallationStore | undefined = undefined;
  private statuses: LinkStatus[] = [];
  /** Streams that survive the drop re-read their fence and resubscribe when this fires. */
  private restoredListeners: Array<() => void> = [];
  /** Pages showing live connection state learn when a socket drops so their status stays truthful. */
  private dropListeners: Array<() => void> = [];

  /** Register a page that streams from the host; it must call offRestored when it leaves. */
  onRestored(listener: () => void): void {
    this.restoredListeners.push(listener);
  }

  offRestored(listener: () => void): void {
    const kept: Array<() => void> = [];
    for (let i = 0; i < this.restoredListeners.length; i++) {
      if (this.restoredListeners[i] !== listener) {
        kept.push(this.restoredListeners[i]);
      }
    }
    this.restoredListeners = kept;
  }

  onConnectionDrop(listener: () => void): void {
    this.dropListeners.push(listener);
  }

  offConnectionDrop(listener: () => void): void {
    const kept: Array<() => void> = [];
    for (let i = 0; i < this.dropListeners.length; i++) {
      if (this.dropListeners[i] !== listener) {
        kept.push(this.dropListeners[i]);
      }
    }
    this.dropListeners = kept;
  }

  /** Called by the page that owns the retry policy once the socket is back. */
  notifyRestored(): void {
    const listeners = this.restoredListeners.slice();
    for (let i = 0; i < listeners.length; i++) {
      listeners[i]();
    }
  }

  isConnected(): boolean {
    return this.client !== undefined;
  }

  /** Stable non-reversible hash of every directly paired installation id (cache scoping). */
  installationFingerprint(): string {
    const parts: string[] = [];
    this.installations.forEach((value: string, key: string): void => {
      if (value.length > 0) {
        parts.push(key + '=' + value);
      }
    });
    parts.sort();
    return encodeBase64Url(sha256(utf8Encode(parts.join('|')))).substring(0, 24);
  }

  /** The page calls this on foreground: a decisive probe on every direct socket.
   *  `onLive` fires once the primary answers the decisive probe, so the page can refresh
   *  the home data without waiting for a full reconnect. */
  probeNow(onLive?: () => void): void {
    if (this.client !== undefined) {
      this.client.probeNow(onLive);
    }
    this.hosts.forEach((client: OrcaRpcClient): void => {
      client.probeNow();
    });
  }

  /** What the last connect did with each saved link, in saved-link order. */
  linkStatuses(): LinkStatus[] {
    return this.statuses;
  }

  /** Raw client for feature modules; pass the host when the page lives on another computer. */
  rpcClient(executionHost?: string): OrcaRpcClient {
    return this.requireClient(executionHost);
  }

  /**
   * True when this host has its own socket. A relayed server does not: its calls
   * go over the primary client with `executionHost` as the top-level envelope.
   */
  hasDirectSocket(executionHost: string): boolean {
    return this.hosts.get(executionHost) !== undefined;
  }

  /** Every directly paired computer's key: the primary `''` first, then each extra host. */
  hostKeys(): string[] {
    const out: string[] = [''];
    this.hosts.forEach((client: OrcaRpcClient, key: string): void => {
      out.push(key);
    });
    return out;
  }

  /** A computer's display name by key; an unknown key still reads as the paired desktop. */
  hostLabel(hostKey: string): string {
    return this.labelOf(hostKey);
  }

  /**
   * Every computer a page may scope a read to: the paired desktop first, then each directly
   * paired computer, then each server the desktop relays. Without the relayed ones a page
   * wired to one host can only ever answer for the desktop.
   */
  readableHosts(): HostOption[] {
    const out: HostOption[] = [];
    const primary = new HostOption();
    primary.hostId = '';
    primary.label = this.labelOf('');
    out.push(primary);
    this.hosts.forEach((client: OrcaRpcClient, key: string): void => {
      const item = new HostOption();
      item.hostId = key;
      item.label = this.labelOf(key);
      out.push(item);
    });
    this.relayLabels.forEach((label: string, key: string): void => {
      const item = new HostOption();
      item.hostId = key;
      item.label = label;
      out.push(item);
    });
    return out;
  }

  /**
   * One socket per paired computer. Direct links dial concurrently first; only relays with a
   * saved resume credential dial in parallel, one-shot invite relays dial serially afterwards.
   * The first live direct link becomes primary; duplicate sockets for one desktop are closed.
   * Phase one delivers directly paired rows/bots/repos via `onPhase`; relayed servers merge later.
   */
  async connect(links: string[], onPhase?: (partial: ConnectResult) => void): Promise<ConnectResult> {
    const selfTest = runSelfTests();
    for (let i = 0; i < selfTest.lines.length; i++) {
      hilog.info(DOMAIN, TAG, 'selftest %{public}s', selfTest.lines[i]);
    }
    if (!selfTest.ok) {
      throw new Error('crypto self-test failed, refusing to open the channel');
    }
    if (links.length === 0) {
      throw new Error('没有配对链接');
    }

    this.close();
    const statuses: LinkStatus[] = [];
    for (let i = 0; i < links.length; i++) {
      const status = new LinkStatus();
      status.index = i;
      status.label = '链接 ' + (i + 1);
      status.state = 'pending';
      statuses.push(status);
    }
    const offers: Array<PairingOffer | null> = [];
    let firstError = '';
    for (let i = 0; i < links.length; i++) {
      const offer = parsePairingInput(links[i]);
      offers.push(offer);
      if (offer === null) {
        statuses[i].state = 'failed';
        statuses[i].detail = '不是有效的 v2 配对链接';
        firstError = firstError.length > 0 ? firstError : statuses[i].detail;
        hilog.error(DOMAIN, TAG, 'link %{public}d is not a v2 pairing offer', i);
        continue;
      }
      statuses[i].kind = offer.relay !== undefined ? 'relay' : 'direct';
      statuses[i].label = offer.relay !== undefined ? '中转 · ' + offer.relay.relayHostId : offer.endpoint;
    }
    const keys: string[] = [];
    let runtimeId = '';
    let endpoint = '';
    this.linking = true;
    try {
      // Direct links race each other; registration follows completion order so the first
      // successful direct link becomes primary.
      const directResults: DialResult[] = [];
      const directJobs: Array<Promise<void>> = [];
      for (let i = 0; i < offers.length; i++) {
        const offer = offers[i];
        if (offer === null || offer.relay !== undefined) {
          continue;
        }
        directJobs.push(this.dialLink(i, offer, undefined, undefined).then(
          (res: DialResult): void => { directResults.push(res); }));
      }
      await Promise.all(directJobs);
      for (let i = 0; i < directResults.length; i++) {
        const res = directResults[i];
        const status = statuses[res.index];
        if (res.client === undefined) {
          status.state = 'failed';
          status.detail = res.error.length > 0 ? res.error : '连接失败';
          firstError = firstError.length > 0 ? firstError : status.detail;
          hilog.error(DOMAIN, TAG, 'link %{public}d (direct) failed: %{public}s', res.index, status.detail);
          continue;
        }
        const key = await this.registerDialed(res, keys, status, runtimeId);
        if (key !== null && key.length === 0) {
          runtimeId = res.runtimeId;
          endpoint = res.endpoint;
        }
      }

      // Relays: standby when the same installation is already direct; resumes race, invites wait.
      const resumeResults: DialResult[] = [];
      const resumeJobs: Array<Promise<void>> = [];
      const inviteJobs: RelayInviteJob[] = [];
      for (let i = 0; i < offers.length; i++) {
        const offer = offers[i];
        if (offer === null || offer.relay === undefined) {
          continue;
        }
        const relay = offer.relay;
        const status = statuses[i];
        const offeredInstallation = offer.hostDescriptor !== undefined
          ? textOf(offer.hostDescriptor.installationId) : '';
        const installation = offeredInstallation.length === 0
          ? await this.savedInstallation(relay.relayHostId) : offeredInstallation;
        if (installation.length > 0 && this.connectedInstallation(installation)) {
          status.state = 'standby';
          status.detail = '已有直连；离开局域网后改走这条中转链接';
          hilog.info(DOMAIN, TAG, 'relay link %{public}d on standby: %{public}s is already paired directly',
            i, installation);
          continue;
        }
        const dial = await this.relayDialFor(relay);
        if (dial.credential !== undefined && dial.credential.kind === 'resume') {
          resumeJobs.push(this.dialLink(i, offer, relay, dial).then(
            (res: DialResult): void => { resumeResults.push(res); }));
        } else {
          const job = new RelayInviteJob();
          job.index = i;
          job.offer = offer;
          job.relay = relay;
          job.dial = dial;
          job.installation = installation;
          inviteJobs.push(job);
        }
      }
      await Promise.all(resumeJobs);
      for (let i = 0; i < resumeResults.length; i++) {
        const res = resumeResults[i];
        const status = statuses[res.index];
        if (res.client === undefined) {
          await this.recordDialFailure(res, status);
          firstError = firstError.length > 0 ? firstError : status.detail;
          continue;
        }
        const key = await this.registerDialed(res, keys, status, runtimeId);
        if (key !== null && key.length === 0) {
          runtimeId = res.runtimeId;
          endpoint = res.endpoint;
        }
      }
      for (let i = 0; i < inviteJobs.length; i++) {
        const job = inviteJobs[i];
        const status = statuses[job.index];
        if (job.installation.length > 0 && this.connectedInstallation(job.installation)) {
          status.state = 'standby';
          status.detail = '同一台电脑已由另一条链接连上';
          continue;
        }
        if (job.offer === undefined || job.relay === undefined) {
          continue;
        }
        const res = await this.dialLink(job.index, job.offer, job.relay, job.dial);
        if (res.client === undefined) {
          await this.recordDialFailure(res, status);
          firstError = firstError.length > 0 ? firstError : status.detail;
          continue;
        }
        const key = await this.registerDialed(res, keys, status, runtimeId);
        if (key !== null && key.length === 0) {
          runtimeId = res.runtimeId;
          endpoint = res.endpoint;
        }
      }
    } finally {
      this.linking = false;
    }
    this.statuses = statuses;
    if (keys.length === 0) {
      throw new Error(firstError.length > 0 ? firstError : '没有可用的配对链接');
    }

    // Phase 1: directly paired computers' rows/bots/repos, handed to the page before relay fetches.
    // Hosts, relayed servers and the repo list are independent reads: run them together.
    const fetchStartedAt = Date.now();
    const out = new ConnectResult();
    out.runtimeId = runtimeId;
    out.endpoint = endpoint;
    const hostJobs: Promise<HostSnapshot>[] = [];
    for (let i = 0; i < keys.length; i++) {
      hostJobs.push(this.fetchHost(keys[i]));
    }
    const serverJob: Promise<ServerSnapshot | undefined> = this.fetchServers(this.requireClient(), this.capsOf(''), keys)
      .catch((err: Error): undefined => {
        hilog.warn(DOMAIN, TAG, 'relay server phase failed: %{public}s',
          err instanceof Error ? err.message : 'unknown');
        return undefined;
      });
    const reposJob = this.fetchRepos('');
    const hostResults = await Promise.all(hostJobs);
    for (let i = 0; i < hostResults.length; i++) {
      out.rows = out.rows.concat(hostResults[i].rows);
      out.bots.bots = out.bots.bots.concat(hostResults[i].bots.bots);
      out.bots.groups = out.bots.groups.concat(hostResults[i].bots.groups);
      out.bots.botsEnabled = out.bots.botsEnabled || hostResults[i].bots.botsEnabled;
    }
    out.repos = await reposJob;
    if (onPhase !== undefined) {
      const partial = new ConnectResult();
      partial.runtimeId = out.runtimeId;
      partial.endpoint = out.endpoint;
      partial.rows = out.rows.slice();
      partial.repos = out.repos.slice();
      const partialBots = new BotsSnapshot();
      partialBots.bots = out.bots.bots.slice();
      partialBots.groups = out.bots.groups.slice();
      partialBots.botsEnabled = out.bots.botsEnabled;
      partial.bots = partialBots;
      onPhase(partial);
    }
    // Phase 2: relayed servers merge afterwards; a slow/failed relay never delays phase one.
    const server = await serverJob;
    if (server !== undefined) {
      out.bots.bots = out.bots.bots.concat(server.bots);
      out.bots.groups = out.bots.groups.concat(server.groups);
      out.rows = out.rows.concat(server.rows);
    }
    hilog.info(DOMAIN, TAG, 'worktree.ps ok, %{public}d workspaces across %{public}d computers',
      out.rows.length, keys.length + 1);
    hilog.info(DOMAIN, TAG, 'timing connect fetch_ms=%{public}d hosts=%{public}d rows=%{public}d bots=%{public}d',
      Date.now() - fetchStartedAt, keys.length, out.rows.length, out.bots.bots.length);
    return out;
  }

  /** Runs one E2EE handshake without touching the shared pool; safe to call concurrently. */
  private async dialLink(index: number, offer: PairingOffer, relay: PairingRelay | undefined,
    dial: RelayDial | undefined): Promise<DialResult> {
    const res = new DialResult();
    res.index = index;
    res.relay = relay;
    res.dial = dial;
    const effectiveRelay = dial !== undefined ? dial.relay : relay;
    res.endpoint = effectiveRelay !== undefined ? effectiveRelay.cellUrl : offer.endpoint;
    let clientRef: OrcaRpcClient | undefined = undefined;
    const client = new OrcaRpcClient({
      endpoint: offer.endpoint,
      deviceToken: offer.deviceToken,
      hostPublicKeyB64: offer.publicKeyB64,
      randomBytes: randomBytes,
      socket: new WsAdapter(),
      relay: effectiveRelay,
      relayCredential: dial !== undefined ? dial.credential : undefined,
      handshakeTimeoutMs: relay !== undefined ? RELAY_HANDSHAKE_TIMEOUT_MS : DIRECT_HANDSHAKE_TIMEOUT_MS,
      onLog: (level: string, message: string): void => {
        hilog.info(DOMAIN, TAG, 'rpc[%{public}s] %{public}s', level, message);
      },
      onClosed: (reason: string): void => {
        if (res.registered && clientRef !== undefined) {
          this.handleDrop(res.key, clientRef, reason);
        }
      }
    });
    clientRef = client;
    res.client = client;
    try {
      await client.connect();
      // Advertise before any read: the host decides structured-session access from this list.
      await declareClientCapabilities(client);
      const reply = await client.call<StatusResult>('status.get');
      res.runtimeId = reply.meta !== undefined ? reply.meta.runtimeId : '';
      res.caps = reply.result.capabilities !== undefined ? reply.result.capabilities : [];
      res.label = labelOf(reply.result);
      const descriptor = reply.result.hostDescriptor;
      res.installation = descriptor !== undefined ? textOf(descriptor.installationId) : '';
      return res;
    } catch (err) {
      const message = err instanceof Error ? err.message : '连接失败';
      client.close();
      res.client = undefined;
      clientRef = undefined;
      res.error = message;
      return res;
    }
  }

  /** Registers a completed dial; null means duplicate runtime (the extra socket is closed). */
  private async registerDialed(res: DialResult, keys: string[], status: LinkStatus,
    currentRuntimeId: string): Promise<string | null> {
    const client = res.client;
    if (client === undefined) {
      return null;
    }
    const hostRuntime = res.runtimeId;
    if (hostRuntime.length > 0 && (hostRuntime === currentRuntimeId ||
      keys.indexOf('runtime:' + hostRuntime) >= 0)) {
      client.close();
      status.state = 'standby';
      status.detail = '同一台电脑已由另一条链接连上';
      res.client = undefined;
      hilog.info(DOMAIN, TAG, 'link %{public}d on standby: %{public}s is already connected',
        res.index, hostRuntime);
      return null;
    }
    const key = keys.length === 0 ? '' : 'runtime:' + hostRuntime;
    client.ownHostKey = key;
    this.installations.set(key, res.installation);
    if (res.relay !== undefined && res.installation.length > 0) {
      this.rememberInstallation(res.relay.relayHostId, res.installation).then(
        (): void => {}, (): void => {});
    }
    this.labels.set(key, res.label);
    this.caps.set(key, res.caps);
    if (keys.length === 0) {
      this.client = client;
    } else {
      this.hosts.set(key, client);
    }
    res.key = key;
    res.registered = true;
    keys.push(key);
    status.state = 'connected';
    status.label = res.label;
    status.detail = res.relay !== undefined ? '经 Orca Cloud 中转' : res.endpoint;
    hilog.info(DOMAIN, TAG, 'connected to %{public}s (%{public}s), %{public}d capabilities',
      res.label, key.length > 0 ? key : 'primary', res.caps.length);
    // Credential provisioning/confirmation is not on the connect critical path.
    if (res.dial !== undefined) {
      this.maintainRelayCredential(client, res.dial).then((): void => {}, (): void => {});
    }
    return key;
  }

  private async recordDialFailure(res: DialResult, status: LinkStatus): Promise<void> {
    const message = res.error.length > 0 ? res.error : '连接失败';
    status.state = 'failed';
    status.detail = message;
    hilog.error(DOMAIN, TAG, 'link %{public}d (%{public}s) failed: %{public}s', res.index,
      status.kind, message);
    if (res.dial !== undefined && res.dial.credential !== undefined && message.indexOf('4401') >= 0) {
      await this.dropResume(res.dial.relay.relayHostId, 'relay refused the resume credential');
    }
  }

  /** Re-reads the workspace list without redoing the handshake. */
  async refresh(): Promise<WorkspaceRow[]> {
    const rows = await this.fetchRows('');
    hilog.info(DOMAIN, TAG, 'refresh ok, %{public}d workspaces', rows.length);
    return rows;
  }

  /** Re-reads bots and their roster facts; a host without bots answers `botsEnabled:false`. */
  async refreshBots(rows: WorkspaceRow[]): Promise<BotsSnapshot> {
    return await this.fetchBots('', rows, this.labelOf(''));
  }

  /** One refresh for every computer: each direct host, then the primary's relayed servers. */
  async refreshAll(): Promise<RefreshSnapshot> {
    this.requireClient();
    const startedAt = Date.now();
    const out = new RefreshSnapshot();
    const keys: string[] = [''];
    this.hosts.forEach((client: OrcaRpcClient, key: string): void => {
      keys.push(key);
    });
    const hostJobs: Promise<HostSnapshot | undefined>[] = [];
    for (let i = 0; i < keys.length; i++) {
      hostJobs.push(this.fetchHostSafe(keys[i]));
    }
    const serverJob = this.fetchServers(this.requireClient(), this.capsOf(''), keys);
    const hostResults = await Promise.all(hostJobs);
    for (let i = 0; i < hostResults.length; i++) {
      const host = hostResults[i];
      if (host === undefined) {
        continue;
      }
      out.rows = out.rows.concat(host.rows);
      out.bots.bots = out.bots.bots.concat(host.bots.bots);
      out.bots.groups = out.bots.groups.concat(host.bots.groups);
      out.bots.botsEnabled = out.bots.botsEnabled || host.bots.botsEnabled;
    }
    const server = await serverJob;
    out.bots.bots = out.bots.bots.concat(server.bots);
    out.bots.groups = out.bots.groups.concat(server.groups);
    out.rows = out.rows.concat(server.rows);
    hilog.info(DOMAIN, TAG, 'refreshAll ok, %{public}d workspaces, %{public}d bots, %{public}d groups',
      out.rows.length, out.bots.bots.length, out.bots.groups.length);
    hilog.info(DOMAIN, TAG, 'timing refreshAll total_ms=%{public}d rows=%{public}d bots=%{public}d',
      Date.now() - startedAt, out.rows.length, out.bots.bots.length);
    return out;
  }

  /** Rows then bots for one direct host key, with per-stage timing. */
  private async fetchHost(key: string): Promise<HostSnapshot> {
    const startedAt = Date.now();
    const out = new HostSnapshot();
    out.key = key;
    const rowsAt = Date.now();
    out.rows = await this.fetchRows(key);
    const rowsMs = Date.now() - rowsAt;
    const botsAt = Date.now();
    out.bots = await this.fetchBots(key, out.rows, this.labelOf(key));
    hilog.info(DOMAIN, TAG,
      'timing host=%{public}s rows_ms=%{public}d bots_ms=%{public}d total_ms=%{public}d rows=%{public}d bots=%{public}d',
      key.length > 0 ? key : 'primary', rowsMs, Date.now() - botsAt, Date.now() - startedAt,
      out.rows.length, out.bots.bots.length);
    return out;
  }

  /** Same as fetchHost, but one host failing never blocks the others. */
  private async fetchHostSafe(key: string): Promise<HostSnapshot | undefined> {
    try {
      return await this.fetchHost(key);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'refresh host=%{public}s failed: %{public}s', key,
        err instanceof Error ? err.message : 'unknown');
      return undefined;
    }
  }

  /** Direct links first (saved order kept), then relay links: a computer's relay link is its failover. */
  private dialOrder(links: string[]): number[] {
    const direct: number[] = [];
    const relay: number[] = [];
    for (let i = 0; i < links.length; i++) {
      const offer = parsePairingInput(links[i]);
      if (offer !== null && offer.relay !== undefined) {
        relay.push(i);
      } else {
        direct.push(i);
      }
    }
    return direct.concat(relay);
  }

  /** True when a computer with this store identity already has a live socket in this fleet. */
  private connectedInstallation(installationId: string): boolean {
    let found = false;
    this.installations.forEach((value: string): void => {
      if (value.length > 0 && value === installationId) {
        found = true;
      }
    });
    return found;
  }

  /** This relay link's installation as last learned over its socket; '' when unknown or unreadable. */
  private async savedInstallation(relayHostId: string): Promise<string> {
    const store = this.installationStore;
    if (store === undefined) {
      return '';
    }
    try {
      return await store.loadRelayInstallation(relayHostId);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'relay installation unreadable: %{public}s',
        err instanceof Error ? err.message : 'unknown');
      return '';
    }
  }

  /** Best effort: the link is already up, so a storage failure only costs one more dial. */
  private async rememberInstallation(relayHostId: string, installationId: string): Promise<void> {
    const store = this.installationStore;
    if (store === undefined) {
      return;
    }
    try {
      await store.saveRelayInstallation(relayHostId, installationId);
      hilog.info(DOMAIN, TAG, 'relay link %{public}s belongs to installation %{public}s',
        relayHostId, installationId);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'relay installation not saved: %{public}s',
        err instanceof Error ? err.message : 'unknown');
    }
  }

  /**
   * Which cell to dial and with which credential. A saved resume credential replaces the offer's
   * one-shot invite, and carries the cell the desktop last reported (a host can move cells).
   */
  private async relayDialFor(relay: PairingRelay): Promise<RelayDial> {
    const dial: RelayDial = { relay: relay, credential: undefined };
    if (this.resumeStore === undefined) {
      return dial;
    }
    let record: RelayResumeRecord | undefined = undefined;
    try {
      record = await this.resumeStore.loadResume(relay.relayHostId);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'relay resume credential unreadable: %{public}s',
        err instanceof Error ? err.message : 'unknown');
      return dial;
    }
    if (record === undefined) {
      return dial;
    }
    if (record.expiresAt > 0 && record.expiresAt <= Date.now()) {
      hilog.warn(DOMAIN, TAG, 'relay resume credential expired at %{public}d, using the invite',
        record.expiresAt);
      return dial;
    }
    if (record.cellUrl.length > 0) {
      dial.relay = relayAtCell(relay, record);
    }
    const credential: RelayCredential = { kind: 'resume', token: record.token, version: record.version };
    dial.credential = credential;
    hilog.info(DOMAIN, TAG, 'relay link uses the saved resume credential (version %{public}d)',
      record.version);
    return dial;
  }

  /**
   * Keeps the relay host's resume credential current on the socket that just authenticated. An invite
   * socket installs one (`pairing.provisionRelay` + `pairing.getEndpoints`); a resume socket confirms
   * it. Best effort: the link is already usable, so a failure is logged and left visible in the status.
   */
  private async maintainRelayCredential(client: OrcaRpcClient, dial: RelayDial): Promise<void> {
    const store = this.resumeStore;
    if (store === undefined) {
      return;
    }
    const relay = dial.relay;
    try {
      if (dial.credential !== undefined) {
        const params = new GetEndpointsParams();
        params.resumeConfirmReqId = 'confirm-' + encodeBase64Url(randomBytes(16));
        const reply = await client.call<PairingEndpointsSource>('pairing.getEndpoints', params);
        const confirmed = reply.result.resumeConfirmation;
        if (confirmed === undefined) {
          hilog.warn(DOMAIN, TAG, 'relay resume confirmation missing for %{public}s', relay.relayHostId);
          return;
        }
        const record: RelayResumeRecord = {
          relayHostId: relay.relayHostId,
          token: dial.credential.token,
          version: confirmed.currentVersion === undefined ? dial.credential.version : confirmed.currentVersion,
          expiresAt: confirmed.resumeExpiresAt === undefined ? 0 : confirmed.resumeExpiresAt,
          reqId: params.resumeConfirmReqId,
          cellUrl: relay.cellUrl,
          directorUrl: relay.directorUrl,
          assignmentEpoch: relay.assignmentEpoch
        };
        await store.saveResume(record);
        hilog.info(DOMAIN, TAG, 'relay resume credential confirmed, version %{public}d expires %{public}d',
          record.version, record.expiresAt);
        return;
      }
      // An invite is one-shot, so install a resume credential before this socket goes away.
      const token = encodeBase64Url(randomBytes(32));
      const reqId = 'install-' + encodeBase64Url(randomBytes(16));
      const pending: RelayResumeRecord = {
        relayHostId: relay.relayHostId,
        token: token,
        version: 0,
        expiresAt: 0,
        reqId: reqId,
        cellUrl: relay.cellUrl,
        directorUrl: relay.directorUrl,
        assignmentEpoch: relay.assignmentEpoch
      };
      // Written before the install: a lost reply must not leave the relay holding a token this phone forgot.
      await store.saveResume(pending);
      const provision = new ProvisionRelayParams();
      provision.reqId = reqId;
      provision.newResumeTokenHash = relayCredentialHash(token);
      const installed = await client.call<CredentialInstalledSource>('pairing.provisionRelay', provision);
      const statusParams = new GetEndpointsParams();
      statusParams.installReqId = reqId;
      const endpoints = await client.call<PairingEndpointsSource>('pairing.getEndpoints', statusParams);
      const installStatus = endpoints.result.installStatus;
      if (installStatus === undefined || installStatus.state !== 'committed') {
        hilog.warn(DOMAIN, TAG, 'relay credential install for %{public}s is not committed yet',
          relay.relayHostId);
        return;
      }
      const committed: RelayResumeRecord = {
        relayHostId: relay.relayHostId,
        token: token,
        version: installed.result.currentVersion === undefined ? 0 : installed.result.currentVersion,
        expiresAt: installed.result.resumeExpiresAt === undefined ? 0 : installed.result.resumeExpiresAt,
        reqId: reqId,
        cellUrl: relay.cellUrl,
        directorUrl: relay.directorUrl,
        assignmentEpoch: relay.assignmentEpoch
      };
      const endpoint = endpoints.result.relay;
      if (endpoint !== undefined && endpoint !== null) {
        if (endpoint.cellUrl !== undefined) {
          committed.cellUrl = endpoint.cellUrl;
        }
        if (endpoint.directorUrl !== undefined) {
          committed.directorUrl = endpoint.directorUrl;
        }
        if (endpoint.assignmentEpoch !== undefined) {
          committed.assignmentEpoch = endpoint.assignmentEpoch;
        }
      }
      await store.saveResume(committed);
      hilog.info(DOMAIN, TAG, 'relay resume credential installed, version %{public}d expires %{public}d',
        committed.version, committed.expiresAt);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'relay credential maintenance failed for %{public}s: %{public}s',
        relay.relayHostId, err instanceof Error ? err.message : 'unknown');
    }
  }

  private async dropResume(relayHostId: string, why: string): Promise<void> {
    if (this.resumeStore === undefined) {
      return;
    }
    try {
      await this.resumeStore.removeResume(relayHostId);
      hilog.warn(DOMAIN, TAG, 'dropped the resume credential for %{public}s: %{public}s', relayHostId, why);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'could not drop the resume credential for %{public}s', relayHostId);
    }
  }

  /** A computer's display name; a missing entry still reads as the primary. */
  private labelOf(hostKey: string): string {
    const label = this.labels.get(hostKey);
    return label !== undefined ? label : '这台电脑';
  }

  private capsOf(hostKey: string): string[] {
    const caps = this.caps.get(hostKey);
    return caps !== undefined ? caps : [];
  }

  /** The host's advertised capabilities, from its status.get; pages gate newer methods on these. */
  hostCapabilities(executionHost?: string): string[] {
    return this.capsOf(executionHost !== undefined ? executionHost : '');
  }

  /** True when the host takes a Stop naming no turn, so a chat can be stopped from here. */
  stopsWholeConversation(executionHost?: string): boolean {
    return this.hostCapabilities(executionHost).indexOf(CONVERSATION_STOP_CAPABILITY) >= 0;
  }

  /** True when the host queues a follow-up sent mid-turn instead of refusing it. */
  supportsQueuedFollowUps(executionHost?: string): boolean {
    return this.hostCapabilities(executionHost).indexOf(QUEUED_FOLLOW_UP_CAPABILITY) >= 0;
  }

  /** A `upload:<revision>` avatar's PNG bytes, base64; empty when the host has none. */
  async readBotAvatar(botId: string, executionHost?: string): Promise<string> {
    const client = this.requireClient(executionHost);
    const params = new BotAvatarParams();
    params.botId = botId;
    const reply = await client.call<BotAvatarResult>('bots.avatar.read', params, executionHost);
    const png = reply.result.png;
    return png !== undefined && png !== null ? png : '';
  }

  async listTerminals(id: string, executionHost?: string): Promise<TerminalInfo[]> {
    const client = this.requireClient(executionHost);
    const params = new TerminalListRequest();
    params.worktree = 'id:' + id;
    const reply = await client.call<TerminalInventory>('terminal.list', params, executionHost);
    const out: TerminalInfo[] = [];
    const hostId = executionHost !== undefined ? executionHost : '';
    const terminals = reply.result.terminals !== undefined ? reply.result.terminals : [];
    for (let i = 0; i < terminals.length; i++) {
      const item = terminals[i];
      const info = new TerminalInfo();
      info.handle = item.handle !== undefined && item.handle !== null ? item.handle : '';
      info.title = item.title !== undefined && item.title !== null && item.title.length > 0
        ? item.title : info.handle;
      info.agent = item.agent !== undefined && item.agent !== null ? item.agent : '';
      info.hostId = hostId;
      out.push(info);
    }
    return out;
  }

  /** Agent/chat sessions for a workspace, taken from the host's tab snapshot. */
  async listSessions(id: string, executionHost?: string): Promise<AgentSession[]> {
    const client = this.requireClient(executionHost);
    const params = new WorktreeSelector();
    params.worktree = 'id:' + id;
    const reply = await client.call<TabsResult>('session.tabs.list', params, executionHost);
    const out: AgentSession[] = [];
    const tabs = reply.result.tabs !== undefined ? reply.result.tabs : [];
    for (let i = 0; i < tabs.length; i++) {
      const tab = tabs[i];
      const info = new AgentSession();
      info.title = tab.title !== undefined && tab.title !== null ? tab.title : '';
      info.terminal = tab.terminal !== undefined && tab.terminal !== null ? tab.terminal : '';
      if (tab.type === 'agent-session') {
        info.agent = tab.agent !== undefined && tab.agent !== null ? tab.agent : '';
        info.sessionId = tab.sessionId !== undefined && tab.sessionId !== null ? tab.sessionId : '';
        info.state = 'structured';
        if (info.agent.length > 0 && info.sessionId.length > 0) {
          out.push(info);
        }
        continue;
      }
      if (tab.type !== 'terminal') {
        continue;
      }
      const live = tab.agentStatus !== undefined && tab.agentStatus !== null ? tab.agentStatus : undefined;
      const remembered = tab.nativeChatIdentity;
      // Host rows routinely carry null for absent strings; dereferencing them aborts the whole list.
      const liveAgent = live !== undefined && live.agentType !== undefined && live.agentType !== null
        ? live.agentType : '';
      const rememberedAgent = remembered !== undefined && remembered.agent !== undefined &&
        remembered.agent !== null ? remembered.agent : '';
      info.agent = liveAgent.length > 0 ? liveAgent : rememberedAgent;
      if (info.agent.length === 0) {
        continue;
      }
      if (live !== undefined && live.providerSession !== undefined && live.providerSession !== null &&
        live.providerSession.id !== undefined && live.providerSession.id !== null) {
        info.sessionId = live.providerSession.id;
        info.transcriptPath = live.providerSession.transcriptPath !== undefined &&
          live.providerSession.transcriptPath !== null ? live.providerSession.transcriptPath : '';
      } else if (remembered !== undefined && remembered.sessionId !== undefined &&
        remembered.sessionId !== null) {
        info.sessionId = remembered.sessionId;
        info.transcriptPath = remembered.transcriptPath !== undefined &&
          remembered.transcriptPath !== null ? remembered.transcriptPath : '';
      }
      info.state = live !== undefined && live.state !== undefined && live.state !== null ? live.state : '';
      if (info.sessionId.length > 0) {
        out.push(info);
      }
    }
    return out;
  }

  /** Every tab of a workspace's session strip, in host order. */
  async listTabs(id: string, executionHost?: string): Promise<SessionTab[]> {
    const client = this.requireClient(executionHost);
    const params = new WorktreeSelector();
    params.worktree = 'id:' + id;
    const reply = await client.call<TabsResult>('session.tabs.list', params, executionHost);
    return parseTabs(reply.result);
  }

  /** Makes a tab the desktop's active one; the reply carries the full strip. */
  async activateTab(id: string, tabId: string, executionHost?: string): Promise<SessionTab[]> {
    const client = this.requireClient(executionHost);
    const params = new TabActivateParams();
    params.worktree = 'id:' + id;
    params.tabId = tabId;
    const reply = await client.call<TabsResult>('session.tabs.activate', params, executionHost);
    return parseTabs(reply.result);
  }

  async closeTab(id: string, tabId: string, terminal: string, executionHost?: string): Promise<SessionTab[]> {
    const client = this.requireClient(executionHost);
    const params = new TabCloseParams();
    params.worktree = 'id:' + id;
    params.tabId = tabId;
    if (terminal.length > 0) {
      params.terminal = terminal;
    }
    const reply = await client.call<TabsResult>('session.tabs.close', params, executionHost);
    return parseTabs(reply.result);
  }

  async createTerminalTab(id: string, executionHost?: string): Promise<SessionTab[]> {
    const client = this.requireClient(executionHost);
    const params = new WorktreeSelector();
    params.worktree = 'id:' + id;
    const reply = await client.call<TabsResult>('session.tabs.createTerminal', params, executionHost);
    return parseTabs(reply.result);
  }

  /** Live tab strip; the host counts a held stream as this phone viewing the workspace. */
  subscribeTabs(id: string, onTabs: (tabs: SessionTab[], activeId: string) => void,
    executionHost?: string): string {
    const client = this.requireClient(executionHost);
    const params = new WorktreeSelector();
    params.worktree = 'id:' + id;
    return client.subscribe('session.tabs.subscribe', params, (envelope: RpcEnvelope): void => {
      if (!envelope.ok) {
        return;
      }
      const frame = envelope.result as TabsResult;
      if (frame.type === 'end') {
        return;
      }
      const activeId = frame.activeTabId !== undefined && frame.activeTabId !== null ? frame.activeTabId : '';
      onTabs(parseTabs(frame), activeId);
    }, executionHost);
  }

  unsubscribeTabs(id: string, subscriptionId: string, executionHost?: string): void {
    const client = this.requireClient(executionHost);
    client.unsubscribeStream(subscriptionId);
    const params = new TabsUnsubscribeParams();
    params.worktree = 'id:' + id;
    params.subscriptionId = subscriptionId;
    client.call<Object>('session.tabs.unsubscribe', params, executionHost).then((): void => {}, (): void => {});
  }

  async readChat(agent: string, sessionId: string, transcriptPath: string,
    structured: boolean, executionHost?: string): Promise<ChatSnapshot> {
    if (structured) {
      return await this.readStructuredChat(sessionId, executionHost);
    }
    const client = this.requireClient(executionHost);
    const params = new ChatReadParams();
    params.agent = agent;
    params.sessionId = sessionId;
    if (transcriptPath.length > 0) {
      params.transcriptPath = transcriptPath;
    }
    const reply = await client.call<ChatReadResult>('nativeChat.readSession', params, executionHost,
      historyTimeoutMs(executionHost));
    const snapshot = new ChatSnapshot();
    snapshot.hasMore = reply.result.hasMore === true;
    const messages = reply.result.messages !== undefined ? reply.result.messages : [];
    for (let i = 0; i < messages.length; i++) {
      const message = messages[i];
      const line = new ChatLine();
      line.role = message.role !== undefined ? message.role : 'unknown';
      const blocks = message.blocks !== undefined ? message.blocks : [];
      let text = '';
      for (let j = 0; j < blocks.length; j++) {
        const block = blocks[j];
        if (block.text !== undefined && block.text !== null && block.text.length > 0) {
          text += (text.length > 0 ? '\n' : '') + block.text;
        }
      }
      line.text = text;
      if (line.text.length > 0) {
        snapshot.lines.push(line);
      }
    }
    hilog.info(DOMAIN, TAG, 'nativeChat.readSession ok, %{public}d messages', snapshot.lines.length);
    return snapshot;
  }

  /** Structured sessions read through a host-journal snapshot (hold + subscribe), not a transcript file. */
  private async readStructuredChat(sessionId: string, executionHost?: string): Promise<ChatSnapshot> {
    const client = this.requireClient(executionHost);
    const read = await openStructuredSession(client, sessionId, nextHolderId(), executionHost);
    if (!read.ok) {
      throw new Error(read.error);
    }
    const snapshot = new ChatSnapshot();
    snapshot.fence = read.fence;
    snapshot.items = read.items;
    hilog.info(DOMAIN, TAG, 'agentSession snapshot ok, %{public}d items fence=%{public}d',
      read.items.length, read.fence);
    return snapshot;
  }

  /** True while this stream id is still registered on the socket that would carry it. */
  isTerminalStreamActive(streamId: string, executionHost?: string): boolean {
    if (streamId.length === 0) {
      return false;
    }
    const client = this.clientFor(executionHost);
    return client !== undefined && client.hasStream(streamId);
  }

  subscribeTerminal(handle: string, onChunk: (text: string, snapshot: boolean) => void,
    onEnd: (reason: string) => void, executionHost?: string): string {
    const client = this.requireClient(executionHost);
    const params = new TerminalSubscribeParams();
    params.terminal = handle;
    let inSnapshot: boolean = false;
    // Mobile terminal output is binary; the stream header carries the opcode.
    client.setBinaryHandler((bytes: Uint8Array): void => {
      const frame = decodeTerminalStreamFrame(bytes);
      if (frame === null) {
        return;
      }
      if (frame.opcode === TERMINAL_OP_SNAPSHOT_START) {
        inSnapshot = true;
        onChunk('', true);
        return;
      }
      if (frame.opcode === TERMINAL_OP_SNAPSHOT_CHUNK) {
        if (inSnapshot) {
          onChunk(frameText(frame), false);
        }
        return;
      }
      if (frame.opcode === TERMINAL_OP_SNAPSHOT_END) {
        inSnapshot = false;
        return;
      }
      if (frame.opcode === TERMINAL_OP_OUTPUT) {
        onChunk(frameText(frame), false);
        return;
      }
      if (frame.opcode === TERMINAL_OP_ERROR) {
        client.setBinaryHandler(undefined);
        onEnd(frameText(frame));
      }
    });
    return client.subscribe('terminal.subscribe', params, (envelope: RpcEnvelope): void => {
      if (envelope.ok) {
        // JSON control reply ("subscribed"); frames arrive on the binary path.
        return;
      }
      client.setBinaryHandler(undefined);
      onEnd(envelope.error !== undefined ? envelope.error.message : '终端流已断开');
    }, executionHost);
  }

  closeTerminalStream(streamId: string, handle: string, executionHost?: string): void {
    const client = this.clientFor(executionHost);
    if (client === undefined) {
      return;
    }
    client.setBinaryHandler(undefined);
    client.unsubscribeStream(streamId);
    const params = new TerminalUnsubscribeParams();
    params.subscriptionId = handle + ':' + CLIENT_ID;
    client.call<Object>('terminal.unsubscribe', params, executionHost).then((): void => {}, (): void => {});
  }

  async sendTerminal(handle: string, text: string, enter: boolean,
    executionHost?: string): Promise<void> {
    const client = this.requireClient(executionHost);
    hilog.info(DOMAIN, TAG, 'terminal.send len=%{public}d enter=%{public}s', text.length, enter ? 'y' : 'n');
    const params = new TerminalSendParams();
    params.terminal = handle;
    params.text = text;
    params.enter = enter;
    await client.call<Object>('terminal.send', params, executionHost);
  }

  async createWorkspace(repoId: string, name: string): Promise<void> {
    const client = this.requireClient();
    const params = new WorktreeCreateParams();
    // The host resolves repos by selector, not by bare id (mobile goldens send `id:<repo>`).
    params.repo = 'id:' + repoId;
    params.clientMutationId = 'native-' + Date.now() + '-' + Math.floor(Math.random() * 100000);
    if (name.length > 0) {
      params.name = name;
      params.displayName = name;
    } else {
      // The host rejects an empty name; the desktop generator is not reachable over this RPC.
      params.name = 'phone-' + Date.now().toString().slice(-6);
      params.displayName = params.name;
    }
    try {
      await client.call<Object>('worktree.create', params);
    } catch (err) {
      const message = err instanceof Error ? err.message : 'unknown';
      hilog.error(DOMAIN, TAG, 'worktree.create failed: %{public}s', message);
      throw new Error(message);
    }
    hilog.info(DOMAIN, TAG, 'worktree.create ok for %{public}s', repoId);
  }

  async deleteWorkspace(id: string, executionHost?: string): Promise<void> {
    const client = this.requireClient(executionHost);
    const params = new WorktreeRemoveParams();
    params.worktree = 'id:' + id;
    await client.call<Object>('worktree.rm', params, executionHost);
    hilog.info(DOMAIN, TAG, 'worktree.rm ok for %{public}s', id);
  }

  /** Pin or read marks; `worktree.set` takes only the fields the phone changed. */
  async setWorkspaceFlags(id: string, isUnread: boolean | undefined,
    isPinned: boolean | undefined, executionHost?: string): Promise<void> {
    const client = this.requireClient(executionHost);
    const params = new WorktreeSetParams();
    params.worktree = 'id:' + id;
    params.isUnread = isUnread;
    params.isPinned = isPinned;
    await client.call<Object>('worktree.set', params, executionHost);
    hilog.info(DOMAIN, TAG, 'worktree.set ok for %{public}s', id);
  }

  async defaultTuiAgent(): Promise<string> {
    const client = this.requireClient();
    const reply = await client.call<SettingsResult>('settings.get');
    const settings = reply.result.settings;
    return settings !== undefined && settings.defaultTuiAgent !== undefined ? settings.defaultTuiAgent : '';
  }

  close(): void {
    const client = this.client;
    if (client !== undefined) {
      if (this.capsOf('').indexOf('mobile.desktop-relay.v1') >= 0) {
        // The desktop holds server-row watches for this connection; release them with it.
        client.call<Object>('mobileRelay.hosts.unwatchRows').then((): void => {}, (): void => {});
      }
      client.close();
      this.client = undefined;
    }
    this.hosts.forEach((host: OrcaRpcClient): void => {
      host.close();
    });
    this.hosts.clear();
    this.labels.clear();
    this.installations.clear();
    this.relayLabels.clear();
    this.caps.clear();
    this.statuses = [];
    this.linking = false;
  }

  /** A host drop costs its own socket; the whole fleet is re-paired by the page (keep it simple). */
  private handleDrop(hostKey: string, client: OrcaRpcClient, reason: string): void {
    if (this.linking) {
      return;
    }
    if (hostKey.length === 0 ? this.client !== client : this.hosts.get(hostKey) !== client) {
      return;
    }
    hilog.warn(DOMAIN, TAG, 'socket dropped host=%{public}s: %{public}s',
      hostKey.length > 0 ? hostKey : 'primary', reason);
    if (hostKey.length === 0) {
      this.client = undefined;
      this.notifyConnectionDrop();
      return;
    }
    // A secondary computer's socket costs only that computer; tell the owner page so it can
    // surface the reconnect state and re-dial the fleet instead of failing silently.
    this.hosts.delete(hostKey);
    this.labels.delete(hostKey);
    this.caps.delete(hostKey);
    this.installations.delete(hostKey);
    this.notifyConnectionDrop();
  }

  private notifyConnectionDrop(): void {
    if (this.onDrop !== undefined) {
      this.onDrop();
    }
    const listeners = this.dropListeners.slice();
    for (let i = 0; i < listeners.length; i++) {
      listeners[i]();
    }
  }

  private requireClient(executionHost?: string): OrcaRpcClient {
    if (executionHost !== undefined && executionHost.length > 0) {
      const host = this.hosts.get(executionHost);
      if (host !== undefined) {
        return host;
      }
      // Relayed servers have no socket of their own: the paired desktop forwards any
      // request whose top-level executionHost is a `runtime:` id. Use the primary
      // client and let the envelope do the routing.
      if (this.client !== undefined) {
        return this.client;
      }
      throw new Error(NOT_CONNECTED_PREFIX + executionHost);
    }
    if (this.client === undefined) {
      throw new Error(NOT_CONNECTED_PREFIX + 'no active session');
    }
    return this.client;
  }

  /** Socket carrying a host's traffic, or undefined when nothing can carry it. */
  private clientFor(executionHost?: string): OrcaRpcClient | undefined {
    if (executionHost !== undefined && executionHost.length > 0) {
      const host = this.hosts.get(executionHost);
      return host !== undefined ? host : this.client;
    }
    return this.client;
  }

  private async fetchRows(hostKey: string): Promise<WorkspaceRow[]> {
    const params = new PsParams();
    const ps = await this.requireClient(hostKey).call<PsResult>('worktree.ps', params,
      hostKey.length > 0 ? hostKey : undefined);
    const worktrees = ps.result.worktrees !== undefined ? ps.result.worktrees : [];
    const label = this.labelOf(hostKey);
    const rows: WorkspaceRow[] = [];
    for (let i = 0; i < worktrees.length; i++) {
      rows.push(this.parseRow(worktrees[i], hostKey, label));
    }
    return rows;
  }

  private parseRow(src: PsRow, hostId: string, hostLabel: string): WorkspaceRow {
    const row = new WorkspaceRow();
    row.id = textOf(src.worktreeId);
    row.repoId = textOf(src.repoId);
    row.repo = textOf(src.repo);
    row.path = textOf(src.path);
    row.branch = textOf(src.branch);
    row.displayName = textOf(src.displayName);
    row.workspaceKind = textOf(src.workspaceKind);
    // The service's own key, not the host-sent 'local': bots and pages join rows by it.
    row.hostId = hostId;
    row.hostLabel = hostLabel;
    row.bot = textOf(src.bot);
    row.botHome = src.botHome === true;
    row.isMainWorktree = src.isMainWorktree === true;
    row.isPinned = src.isPinned === true;
    row.isArchived = src.isArchived === true;
    row.isActive = src.isActive === true;
    row.unread = src.unread === true;
    row.parentWorktreeId = textOf(src.parentWorktreeId);
    // lineage 的父级 key 可能是 `folder:xxx`，那不是列表里的一行：只用作拓扑父节点，不能塞进 parentWorktreeId，
    // 否则这行会被 groupProjects 当成「子行」藏到 folder 组下，工作区列表里直接消失。
    row.parentKey = src.workspaceLineage !== undefined && src.workspaceLineage !== null
      ? textOf(src.workspaceLineage.parentWorkspaceKey) : '';
    row.childWorktreeIds = src.childWorktreeIds !== undefined ? src.childWorktreeIds : [];
    row.lastActivityAt = src.lastActivityAt !== undefined ? src.lastActivityAt : 0;
    row.lastOutputAt = src.lastOutputAt !== undefined && src.lastOutputAt !== null ? src.lastOutputAt : 0;
    row.preview = textOf(src.preview);
    row.comment = textOf(src.comment);
    row.status = textOf(src.status);
    row.sidebarStatus = textOf(src.sidebarStatus);
    row.workingMode = textOf(src.workingMode);
    row.liveTerminalCount = src.liveTerminalCount !== undefined ? src.liveTerminalCount : 0;
    row.linkedIssue = src.linkedIssue !== undefined && src.linkedIssue !== null ? src.linkedIssue : 0;
    if (src.linkedPR !== undefined && src.linkedPR !== null) {
      const pr = new LinkedPRInfo();
      pr.number = src.linkedPR.number !== undefined ? src.linkedPR.number : 0;
      pr.state = textOf(src.linkedPR.state);
      pr.title = textOf(src.linkedPR.title);
      pr.checksStatus = textOf(src.linkedPR.checksStatus);
      row.linkedPR = pr;
    }
    const agents = src.agents !== undefined ? src.agents : [];
    for (let i = 0; i < agents.length; i++) {
      row.agents.push(this.parseAgent(agents[i]));
    }
    row.sessions = row.agents.length;
    row.name = row.displayName.length > 0 ? row.displayName : '(未命名)';
    return row;
  }

  private parseAgent(source: AgentRowSource): AgentSession {
    const agent = new AgentSession();
    agent.paneKey = textOf(source.paneKey);
    agent.parentPaneKey = textOf(source.parentPaneKey);
    agent.address = textOf(source.address);
    agent.orcaSessionId = textOf(source.orcaSessionId);
    agent.agentType = textOf(source.agentType);
    agent.agent = agent.agentType;
    agent.state = textOf(source.state);
    agent.conversationName = textOf(source.conversationName);
    agent.displayName = textOf(source.displayName);
    agent.conversationForked = source.conversationForked === true;
    agent.taskTitle = textOf(source.taskTitle);
    agent.prompt = textOf(source.prompt);
    agent.lastAssistantMessage = textOf(source.lastAssistantMessage);
    agent.toolName = textOf(source.toolName);
    agent.toolInput = textOf(source.toolInput);
    agent.interrupted = source.interrupted === true;
    agent.mainAgentState = source.mainAgent !== undefined && source.mainAgent !== null
      ? textOf(source.mainAgent.state) : '';
    agent.childCount = source.children !== undefined ? source.children.length : 0;
    agent.subagentCount = source.subagents !== undefined ? source.subagents.length : 0;
    agent.updatedAt = source.updatedAt !== undefined ? source.updatedAt : 0;
    agent.sessionId = agent.orcaSessionId;
    agent.title = agent.conversationName.length > 0
      ? agent.conversationName
      : (agent.displayName.length > 0 ? agent.displayName
        : (agent.taskTitle.length > 0 ? agent.taskTitle : agent.agentType));
    agent.structured = true;
    return agent;
  }

  private async fetchBots(hostKey: string, rows: WorkspaceRow[],
    hostLabel: string): Promise<BotsSnapshot> {
    const client = this.requireClient(hostKey);
    const hostArg = hostKey.length > 0 ? hostKey : undefined;
    const snapshot = new BotsSnapshot();
    // Roster is independent of the list; fetch it alongside so the two round trips overlap.
    const rosterJob = this.fetchRoster(client, hostKey);
    // Rooms are a newer RPC: an older host failing it keeps its bots and simply shows no rooms.
    const groupsJob = this.fetchGroups(client, hostKey, hostLabel, hostArg);
    try {
      const reply = await client.call<BotsListResult>('bots.list', undefined, hostArg);
      snapshot.botsEnabled = reply.result.botsEnabled === true;
      snapshot.hideBotCreatedWorkspaces = reply.result.hideBotCreatedWorkspaces === true;
      const needs = reply.result.needsYou;
      const othersLast = reply.result.needsYouOthersLast;
      const list = reply.result.bots !== undefined ? reply.result.bots : [];
      for (let i = 0; i < list.length; i++) {
        const src = list[i];
        const bot = new BotRow();
        bot.id = textOf(src.id);
        bot.hostId = hostKey;
        bot.hostLabel = hostLabel;
        bot.name = textOf(src.name);
        bot.agent = textOf(src.agent);
        bot.avatar = textOf(src.avatar);
        bot.avatarColor = src.avatarColor !== undefined && src.avatarColor !== null
          ? src.avatarColor : '#b3dbf4';
        bot.paused = src.paused === true;
        bot.folder = textOf(src.folder);
        bot.folderWorkspaceId = textOf(src.folderWorkspaceId);
        // worktree.ps prefixes folder workspaces: the raw id never matches a ps row.
        bot.homeId = bot.folderWorkspaceId.length > 0 ? 'folder:' + bot.folderWorkspaceId : '';
        bot.chatSessionId = textOf(src.chatSessionId);
        bot.sidebarOrder = src.sidebarOrder !== undefined ? src.sidebarOrder : -1;
        bot.createdAt = src.createdAt !== undefined ? src.createdAt : 0;
        if (needs !== undefined && needs[bot.id] !== undefined) {
          bot.needsYou = needs[bot.id];
        }
        bot.needsYouNew = botHasNewNeedsYou(bot.needsYou,
          othersLast !== undefined ? othersLast[bot.id] : undefined, src.itemsSeen);
        snapshot.bots.push(bot);
      }
      hilog.info(DOMAIN, TAG, 'bots.list ok host=%{public}s, %{public}d bots, needs=%{public}s, others=%{public}s',
        hostLabel, snapshot.bots.length,
        needs !== undefined ? JSON.stringify(needs) : 'undefined',
        othersLast !== undefined ? JSON.stringify(othersLast) : 'undefined');
    } catch (err) {
      const message = err instanceof Error ? err.message : 'unknown';
      hilog.warn(DOMAIN, TAG, 'bots.list host=%{public}s failed: %{public}s', hostLabel, message);
      snapshot.groups = await groupsJob;
      return snapshot;
    }
    snapshot.groups = await groupsJob;
    const roster = await rosterJob;
    if (roster !== undefined) {
      const entries = roster.result.bots !== undefined ? roster.result.bots : [];
      for (let i = 0; i < entries.length; i++) {
        const entry = entries[i];
        for (let j = 0; j < snapshot.bots.length; j++) {
          if (snapshot.bots[j].id === textOf(entry.id)) {
            snapshot.bots[j].specialty = textOf(entry.specialty);
            snapshot.bots[j].paused = snapshot.bots[j].paused || entry.paused === true;
            break;
          }
        }
      }
      hilog.info(DOMAIN, TAG, 'bots.roster ok, %{public}d entries', entries.length);
    }
    // bots.list carries no run state: fold it from the ps rows named after the bot.
    for (let i = 0; i < snapshot.bots.length; i++) {
      snapshot.bots[i].status = foldBotStatus(rows, snapshot.bots[i].name);
    }
    this.attachGroupNeedsYou(snapshot.bots, snapshot.groups);
    // Recent activity and preview come from the bot's home workspace, when the ps list carries it.
    return snapshot;
  }

  /**
   * Rooms report no ask count of their own; fold the member bots' `bots.list` asks onto the
   * room so the home row shows a badge and drops it as soon as the next refresh clears the bot.
   */
  private attachGroupNeedsYou(bots: BotRow[], groups: BotGroupRow[]): void {
    for (let g = 0; g < groups.length; g++) {
      const group = groups[g];
      let count = 0;
      let fresh = false;
      for (let i = 0; i < bots.length; i++) {
        const bot = bots[i];
        if (bot.hostId !== group.hostId || bot.needsYou <= 0) {
          continue;
        }
        if (group.memberBotIds.indexOf(bot.id) < 0) {
          continue;
        }
        count += bot.needsYou;
        if (bot.needsYouNew) {
          fresh = true;
        }
      }
      group.needsYou = count;
      group.needsYouNew = count > 0 && fresh;
    }
  }

  /** `bots.groups.list` for one host; a failure only loses the room rows, never the bot list. */
  private async fetchGroups(client: OrcaRpcClient, hostId: string, hostLabel: string,
    executionHost: string | undefined): Promise<BotGroupRow[]> {
    const out: BotGroupRow[] = [];
    try {
      const reply = await client.call<GroupListResult>('bots.groups.list', undefined, executionHost);
      const list = reply.result.groups !== undefined && reply.result.groups !== null ? reply.result.groups : [];
      for (let i = 0; i < list.length; i++) {
        const src = list[i];
        const group = new BotGroupRow();
        group.id = textOf(src.id);
        if (group.id.length === 0) {
          continue;
        }
        group.hostId = hostId;
        group.hostLabel = hostLabel;
        group.name = textOf(src.name);
        group.revision = typeof src.revision === 'number' && isFinite(src.revision) ? src.revision : 0;
        group.createdAt = typeof src.createdAt === 'number' && isFinite(src.createdAt) ? src.createdAt : 0;
        group.folder = textOf(src.folder);
        group.folderWorkspaceId = textOf(src.folderWorkspaceId);
        const members = src.members !== undefined && src.members !== null ? src.members : [];
        for (let j = 0; j < members.length; j++) {
          const botId = textOf(members[j].botId);
          if (botId.length > 0) {
            group.memberBotIds.push(botId);
          }
        }
        const remote = src.remoteMembers !== undefined && src.remoteMembers !== null ? src.remoteMembers : [];
        group.remoteMemberCount = remote.length;
        group.sidebarOrder = typeof src.sidebarOrder === 'number' && isFinite(src.sidebarOrder)
          ? src.sidebarOrder : -1;
        const latest = src.latest;
        if (latest !== undefined && latest !== null) {
          group.latestAuthor = textOf(latest.authorName);
          group.latestText = textOf(latest.text);
          group.latestAt = typeof latest.at === 'number' && isFinite(latest.at) ? latest.at : 0;
        }
        out.push(group);
      }
      out.sort((a: BotGroupRow, b: BotGroupRow): number => {
        if (a.sidebarOrder !== b.sidebarOrder) {
          return a.sidebarOrder - b.sidebarOrder;
        }
        return b.latestAt - a.latestAt;
      });
      hilog.info(DOMAIN, TAG, 'bots.groups.list ok host=%{public}s, %{public}d groups',
        hostLabel, out.length);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'bots.groups.list host=%{public}s failed: %{public}s', hostLabel,
        err instanceof Error ? err.message : 'unknown');
    }
    return out;
  }

  /** Roster entries for one host; a failure only loses specialties and leaves the list intact. */
  private async fetchRoster(client: OrcaRpcClient, hostKey: string): Promise<RpcCallResult<BotRosterResult> | undefined> {
    const hostArg = hostKey.length > 0 ? hostKey : undefined;
    try {
      const params = new BotRosterParams();
      return await client.call<BotRosterResult>('bots.roster', params, hostArg);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'bots.roster failed: %{public}s',
        err instanceof Error ? err.message : 'unknown');
      return undefined;
    }
  }

  /** Asks the paired desktop which servers it relays, then reads every ready one in parallel. */
  private async fetchServers(client: OrcaRpcClient, capabilities: string[],
    direct: string[] = []): Promise<ServerSnapshot> {
    const out = new ServerSnapshot();
    if (capabilities.indexOf('mobile.desktop-relay.v1') < 0) {
      hilog.info(DOMAIN, TAG, 'desktop does not advertise mobile.desktop-relay.v1, skipping servers');
      return out;
    }
    let hosts: RelayHostSource[] = [];
    try {
      const reply = await client.call<RelayHostsResult>('mobileRelay.hosts.list');
      hosts = reply.result.hosts !== undefined ? reply.result.hosts : [];
      hilog.info(DOMAIN, TAG, 'mobileRelay.hosts.list ok, %{public}d hosts', hosts.length);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'mobileRelay.hosts.list failed: %{public}s',
        err instanceof Error ? err.message : 'unknown');
      return out;
    }
    const ready: RelayHostSource[] = [];
    this.relayLabels.clear();
    for (let i = 0; i < hosts.length; i++) {
      const host = hosts[i];
      const hostId = textOf(host.hostId);
      const label = textOf(host.label);
      // Learn the relay host's installation id for future standby decisions.
      const hostInstallation = textOf(host.installationId);
      if (hostId.length > 0 && hostInstallation.length > 0) {
        this.rememberInstallation(hostId, hostInstallation).then((): void => {}, (): void => {});
      }
      if (hostId.length > 0 && host.relay === 'ready') {
        // The row's hostId is the desktop's environment id (`runtime:<environmentId>`); a direct
        // key is `runtime:<runtimeId>`, so hostId alone never matches. The store identity does.
        let matchedBy = direct.indexOf(hostId) >= 0 ? 'hostId' : '';
        if (matchedBy.length === 0) {
          const installation = hostInstallation;
          if (installation.length > 0) {
            for (let j = 0; j < direct.length; j++) {
              if (this.installations.get(direct[j]) === installation) {
                matchedBy = 'installationId';
                break;
              }
            }
          }
        }
        if (matchedBy.length > 0) {
          hilog.info(DOMAIN, TAG, 'relay host %{public}s skipped, already paired directly (%{public}s)',
            label, matchedBy);
          continue;
        }
        this.relayLabels.set(hostId, label.length > 0 ? label : hostId);
        ready.push(host);
      } else {
        hilog.info(DOMAIN, TAG, 'relay host %{public}s skipped (%{public}s)',
          label.length > 0 ? label : hostId, textOf(host.relay));
      }
    }
    const jobs: Promise<ServerSnapshot>[] = [];
    for (let i = 0; i < ready.length; i++) {
      jobs.push(this.fetchServer(client, ready[i]));
    }
    // Each fetchServer swallows its own failures, so one server can never block the others.
    const results = await Promise.all(jobs);
    for (let i = 0; i < results.length; i++) {
      out.bots = out.bots.concat(results[i].bots);
      out.groups = out.groups.concat(results[i].groups);
      out.rows = out.rows.concat(results[i].rows);
    }
    hilog.info(DOMAIN, TAG, 'relay servers merged: %{public}d bots, %{public}d groups, %{public}d rows',
      out.bots.length, out.groups.length, out.rows.length);
    return out;
  }

  /** One server: capability check, its bots + roster, and the rows that fold their run status. */
  private async fetchServer(client: OrcaRpcClient, host: RelayHostSource): Promise<ServerSnapshot> {
    const out = new ServerSnapshot();
    const hostId = textOf(host.hostId);
    const label = textOf(host.label).length > 0 ? textOf(host.label) : hostId;
    if (hostId.length === 0) {
      return out;
    }
    let capabilities: string[] = [];
    try {
      const status = await client.call<StatusResult>('status.get', undefined, hostId);
      capabilities = status.result.capabilities !== undefined ? status.result.capabilities : [];
      const descriptor = status.result.hostDescriptor;
      const installation = descriptor !== undefined ? textOf(descriptor.installationId) : '';
      if (installation.length > 0) {
        this.rememberInstallation(hostId, installation).then((): void => {}, (): void => {});
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'status.get host=%{public}s failed: %{public}s', label,
        err instanceof Error ? err.message : 'unknown');
      return out;
    }
    if (capabilities.indexOf('bots.mobile.v1') < 0) {
      hilog.info(DOMAIN, TAG, 'no bots.mobile.v1 host=%{public}s', label);
      return out;
    }
    // Rows, bots, roster and rooms are independent reads: overlap them so one slow RPC does not chain.
    const rowsJob = this.fetchServerRows(client, hostId, label, out);
    const listJob = this.fetchServerBots(client, hostId, label);
    const rosterJob = this.fetchServerRoster(client, hostId, label);
    const groupsJob = this.fetchGroups(client, hostId, label, hostId);
    const listed = await listJob;
    if (listed === undefined) {
      await rowsJob;
      out.groups = await groupsJob;
      return out;
    }
    const sources = listed.result.bots !== undefined ? listed.result.bots : [];
    const needsYou = listed.result.needsYou;
    const needsYouOthersLast = listed.result.needsYouOthersLast;
    for (let i = 0; i < sources.length; i++) {
      const src = sources[i];
      const bot = new BotRow();
      bot.id = textOf(src.id);
      bot.hostId = hostId;
      bot.hostLabel = label;
      bot.name = textOf(src.name);
      bot.agent = textOf(src.agent);
      bot.avatar = textOf(src.avatar);
      bot.avatarColor = src.avatarColor !== undefined && src.avatarColor !== null
        ? src.avatarColor : '#b3dbf4';
      bot.paused = src.paused === true;
      bot.folder = textOf(src.folder);
      bot.folderWorkspaceId = textOf(src.folderWorkspaceId);
      bot.homeId = bot.folderWorkspaceId.length > 0 ? 'folder:' + bot.folderWorkspaceId : '';
      bot.sidebarOrder = src.sidebarOrder !== undefined ? src.sidebarOrder : -1;
      bot.createdAt = src.createdAt !== undefined ? src.createdAt : 0;
      if (needsYou !== undefined && needsYou[bot.id] !== undefined) {
        bot.needsYou = needsYou[bot.id];
      }
      bot.needsYouNew = botHasNewNeedsYou(bot.needsYou,
        needsYouOthersLast !== undefined ? needsYouOthersLast[bot.id] : undefined, src.itemsSeen);
      out.bots.push(bot);
    }
    await rowsJob;
    out.groups = await groupsJob;
    const roster = await rosterJob;
    if (roster !== undefined) {
      const entries = roster.result.bots !== undefined ? roster.result.bots : [];
      for (let i = 0; i < entries.length; i++) {
        for (let j = 0; j < out.bots.length; j++) {
          if (out.bots[j].id === textOf(entries[i].id)) {
            out.bots[j].specialty = textOf(entries[i].specialty);
            out.bots[j].paused = out.bots[j].paused || entries[i].paused === true;
            break;
          }
        }
      }
      hilog.info(DOMAIN, TAG, 'bots.roster ok host=%{public}s %{public}d entries',
        label, entries.length);
    }
    for (let i = 0; i < out.bots.length; i++) {
      out.bots[i].status = foldBotStatus(out.rows, out.bots[i].name);
    }
    this.attachGroupNeedsYou(out.bots, out.groups);
    return out;
  }

  /** Rows for one relayed server; optional, so its failure never drops the bot list. */
  private async fetchServerRows(client: OrcaRpcClient, hostId: string, label: string,
    out: ServerSnapshot): Promise<void> {
    try {
      const params = new RelayWorktreesParams();
      params.hostId = hostId;
      const reply = await client.call<RelayWorktreesResult>('mobileRelay.hosts.worktrees', params);
      const list = reply.result.worktrees;
      if (list !== undefined && list !== null) {
        for (let i = 0; i < list.length; i++) {
          out.rows.push(this.parseRow(list[i], hostId, label));
        }
      }
      hilog.info(DOMAIN, TAG, 'mobileRelay.hosts.worktrees ok host=%{public}s %{public}d rows',
        label, out.rows.length);
    } catch (err) {
      // Optional: missing rows lose only the avatar run state, never the bot list.
      hilog.warn(DOMAIN, TAG, 'mobileRelay.hosts.worktrees host=%{public}s failed: %{public}s', label,
        err instanceof Error ? err.message : 'unknown');
    }
  }

  private async fetchServerBots(client: OrcaRpcClient, hostId: string,
    label: string): Promise<RpcCallResult<BotsListResult> | undefined> {
    try {
      const reply = await client.call<BotsListResult>('bots.list', undefined, hostId);
      const count = reply.result.bots !== undefined ? reply.result.bots.length : 0;
      hilog.info(DOMAIN, TAG, 'bots.list ok host=%{public}s %{public}d bots', label, count);
      return reply;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'bots.list host=%{public}s failed: %{public}s', label,
        err instanceof Error ? err.message : 'unknown');
      return undefined;
    }
  }

  private async fetchServerRoster(client: OrcaRpcClient, hostId: string,
    label: string): Promise<RpcCallResult<BotRosterResult> | undefined> {
    try {
      const params = new BotRosterParams();
      return await client.call<BotRosterResult>('bots.roster', params, hostId);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'bots.roster host=%{public}s failed: %{public}s', label,
        err instanceof Error ? err.message : 'unknown');
      return undefined;
    }
  }

  private async fetchRepos(hostKey: string): Promise<RepoInfo[]> {
    try {
      const reply = await this.requireClient(hostKey).call<RepoListResult>('repo.list', undefined,
        hostKey.length > 0 ? hostKey : undefined);
      const repos = reply.result.repos !== undefined ? reply.result.repos : [];
      const out: RepoInfo[] = [];
      for (let i = 0; i < repos.length; i++) {
        const item = repos[i];
        const info = new RepoInfo();
        info.id = item.id;
        info.name = item.displayName !== undefined ? item.displayName : item.id;
        info.path = item.path !== undefined ? item.path : '';
        out.push(info);
      }
      return out;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'repo.list failed, workspace creation unavailable');
      return [];
    }
  }
}

/** Host tab rows drop null strings; a missing id is not a row the strip can act on. */
function parseTabs(reply: TabsResult): SessionTab[] {
  const out: SessionTab[] = [];
  const rows = reply.tabs !== undefined ? reply.tabs : [];
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    const id = row.id !== undefined && row.id !== null ? row.id : '';
    if (id.length === 0) {
      continue;
    }
    const tab = new SessionTab();
    tab.id = id;
    tab.type = row.type !== undefined && row.type !== null ? row.type : 'terminal';
    tab.title = row.title !== undefined && row.title !== null && row.title.length > 0
      ? row.title : tab.type;
    tab.terminal = row.terminal !== undefined && row.terminal !== null ? row.terminal : '';
    const direct = row.agent !== undefined && row.agent !== null ? row.agent : '';
    const live = row.agentStatus !== undefined && row.agentStatus !== null ? row.agentStatus : undefined;
    const liveAgent = live !== undefined && live.agentType !== undefined && live.agentType !== null
      ? live.agentType : '';
    const remembered = row.nativeChatIdentity;
    const rememberedAgent = remembered !== undefined && remembered.agent !== undefined &&
      remembered.agent !== null ? remembered.agent : '';
    const launched = row.launchAgent !== undefined && row.launchAgent !== null ? row.launchAgent : '';
    tab.agent = direct.length > 0 ? direct : liveAgent.length > 0 ? liveAgent
      : rememberedAgent.length > 0 ? rememberedAgent : launched;
    tab.sessionId = row.sessionId !== undefined && row.sessionId !== null ? row.sessionId : '';
    tab.isActive = row.isActive === true;
    out.push(tab);
  }
  return out;
}