import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { declareClientCapabilities } from './Capabilities';
import { nextHolderId, openStructuredSession, StructuredItem } from './structuredChat';
import { parsePairingInput } from '../protocol/pairing';
import { OrcaRpcClient, RpcEnvelope } from '../protocol/rpc';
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
import { runSelfTests } from '../core/selftest';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const CLIENT_ID: string = 'orca-native';
const VIEWPORT_COLS: number = 96;
const VIEWPORT_ROWS: number = 40;

interface StatusResult {
  runtimeId?: string;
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

interface AgentRow {
  conversationName?: string;
  displayName?: string;
  agentType?: string;
  state?: string;
  orcaSessionId?: string;
  address?: string;
}

interface TabRecord {
  type?: string;
  id?: string;
  title?: string;
  terminal?: string;
  agent?: string;
  sessionId?: string;
  launchAgent?: string;
  agentStatus?: AgentStatus;
  nativeChatIdentity?: NativeChatIdentity;
}

interface TabsResult {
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

interface PsRow {
  worktreeId?: string;
  repoId?: string;
  branch?: string;
  status?: string;
  displayName?: string;
  repo?: string;
  path?: string;
  agents?: AgentRow[];
}

interface PsResult {
  worktrees?: PsRow[];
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

export class AgentSession {
  agent: string = '';
  sessionId: string = '';
  transcriptPath: string = '';
  title: string = '';
  terminal: string = '';
  state: string = '';
}

export class TerminalInfo {
  handle: string = '';
  title: string = '';
  agent: string = '';
}

export class WorkspaceRow {
  id: string = '';
  repoId: string = '';
  branch: string = '';
  status: string = '';
  agents: AgentSession[] = [];
  name: string = '';
  repo: string = '';
  path: string = '';
  sessions: number = 0;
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
}

function randomBytes(length: number): Uint8Array {
  return cryptoFramework.createRandom().generateRandomSync(length).data;
}

/** Pair link -> E2EE handshake -> status.get/worktree.ps/repo.list, every stage logged to hilog. */
export class ConnectionService {
  private client: OrcaRpcClient | undefined = undefined;
  private linking: boolean = false;
  /** Fired once when a live socket drops; the page owns the retry policy. */
  onDrop: (() => void) | undefined = undefined;

  isConnected(): boolean {
    return this.client !== undefined;
  }

  /** Raw client for feature modules (files, chat streams) that build their own requests. */
  rpcClient(): OrcaRpcClient {
    return this.requireClient();
  }

  async connect(link: string): Promise<ConnectResult> {
    const selfTest = runSelfTests();
    for (let i = 0; i < selfTest.lines.length; i++) {
      hilog.info(DOMAIN, TAG, 'selftest %{public}s', selfTest.lines[i]);
    }
    if (!selfTest.ok) {
      throw new Error('crypto self-test failed, refusing to open the channel');
    }

    const offer = parsePairingInput(link);
    if (offer === null) {
      throw new Error('不是有效的 v2 配对链接');
    }
    hilog.info(DOMAIN, TAG, 'offer parsed: endpoint=%{public}s scope=%{public}s device=%{public}s',
      offer.endpoint, offer.scope === undefined ? '-' : offer.scope,
      offer.pairedDeviceId === undefined ? '-' : offer.pairedDeviceId);

    this.close();
    const client = new OrcaRpcClient({
      endpoint: offer.endpoint,
      deviceToken: offer.deviceToken,
      hostPublicKeyB64: offer.publicKeyB64,
      randomBytes: randomBytes,
      socket: new WsAdapter(),
      onLog: (level: string, message: string): void => {
        hilog.info(DOMAIN, TAG, 'rpc[%{public}s] %{public}s', level, message);
      },
      onClosed: (reason: string): void => {
        this.handleDrop(client, reason);
      }
    });
    this.client = client;
    this.linking = true;

    await client.connect();
    // Advertise before any read: the host decides structured-session access from this list.
    await declareClientCapabilities(client);
    hilog.info(DOMAIN, TAG, 'handshake done, transcript=%{public}s',
      client.transcriptHashBase64.substring(0, 12));

    const status = await client.call<StatusResult>('status.get');
    const runtimeId = status.meta !== undefined ? status.meta.runtimeId : '';
    hilog.info(DOMAIN, TAG, 'status.get ok, runtimeId=%{public}s', runtimeId);

    const out = new ConnectResult();
    out.runtimeId = runtimeId;
    out.endpoint = offer.endpoint;
    out.rows = await this.fetchRows(client);
    out.repos = await this.fetchRepos(client);
    this.linking = false;
    hilog.info(DOMAIN, TAG, 'worktree.ps ok, %{public}d workspaces', out.rows.length);
    return out;
  }

  /** Re-reads the workspace list without redoing the handshake. */
  async refresh(): Promise<WorkspaceRow[]> {
    const client = this.requireClient();
    const rows = await this.fetchRows(client);
    hilog.info(DOMAIN, TAG, 'refresh ok, %{public}d workspaces', rows.length);
    return rows;
  }

  async listTerminals(id: string): Promise<TerminalInfo[]> {
    const client = this.requireClient();
    const params = new TerminalListRequest();
    params.worktree = 'id:' + id;
    const reply = await client.call<TerminalInventory>('terminal.list', params);
    const out: TerminalInfo[] = [];
    const terminals = reply.result.terminals !== undefined ? reply.result.terminals : [];
    for (let i = 0; i < terminals.length; i++) {
      const item = terminals[i];
      const info = new TerminalInfo();
      info.handle = item.handle;
      info.title = item.title !== undefined && item.title.length > 0 ? item.title : item.handle;
      info.agent = item.agent !== undefined ? item.agent : '';
      out.push(info);
    }
    return out;
  }

  /** Agent/chat sessions for a workspace, taken from the host's tab snapshot. */
  async listSessions(id: string): Promise<AgentSession[]> {
    const client = this.requireClient();
    const params = new WorktreeSelector();
    params.worktree = 'id:' + id;
    const reply = await client.call<TabsResult>('session.tabs.list', params);
    const out: AgentSession[] = [];
    const tabs = reply.result.tabs !== undefined ? reply.result.tabs : [];
    for (let i = 0; i < tabs.length; i++) {
      const tab = tabs[i];
      const info = new AgentSession();
      info.title = tab.title !== undefined ? tab.title : '';
      info.terminal = tab.terminal !== undefined && tab.terminal !== null ? tab.terminal : '';
      if (tab.type === 'agent-session') {
        info.agent = tab.agent !== undefined ? tab.agent : '';
        info.sessionId = tab.sessionId !== undefined ? tab.sessionId : '';
        info.state = 'structured';
        if (info.agent.length > 0 && info.sessionId.length > 0) {
          out.push(info);
        }
        continue;
      }
      if (tab.type !== 'terminal') {
        continue;
      }
      const live = tab.agentStatus !== undefined ? tab.agentStatus : undefined;
      const remembered = tab.nativeChatIdentity;
      info.agent = live !== undefined && live.agentType !== undefined
        ? live.agentType
        : (remembered !== undefined && remembered.agent !== undefined ? remembered.agent : '');
      if (info.agent.length === 0) {
        continue;
      }
      if (live !== undefined && live.providerSession !== undefined && live.providerSession.id !== undefined) {
        info.sessionId = live.providerSession.id;
        info.transcriptPath = live.providerSession.transcriptPath !== undefined
          ? live.providerSession.transcriptPath : '';
      } else if (remembered !== undefined && remembered.sessionId !== undefined) {
        info.sessionId = remembered.sessionId;
        info.transcriptPath = remembered.transcriptPath !== undefined ? remembered.transcriptPath : '';
      }
      info.state = live !== undefined && live.state !== undefined ? live.state : '';
      if (info.sessionId.length > 0) {
        out.push(info);
      }
    }
    return out;
  }

  async readChat(agent: string, sessionId: string, transcriptPath: string,
    structured: boolean): Promise<ChatSnapshot> {
    if (structured) {
      return await this.readStructuredChat(sessionId);
    }
    const client = this.requireClient();
    const params = new ChatReadParams();
    params.agent = agent;
    params.sessionId = sessionId;
    if (transcriptPath.length > 0) {
      params.transcriptPath = transcriptPath;
    }
    const reply = await client.call<ChatReadResult>('nativeChat.readSession', params);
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
        if (block.text !== undefined && block.text.length > 0) {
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
  private async readStructuredChat(sessionId: string): Promise<ChatSnapshot> {
    const client = this.requireClient();
    const read = await openStructuredSession(client, sessionId, nextHolderId());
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

  subscribeTerminal(handle: string, onChunk: (text: string, snapshot: boolean) => void,
    onEnd: (reason: string) => void): string {
    const client = this.requireClient();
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
    });
  }

  closeTerminalStream(streamId: string, handle: string): void {
    const client = this.client;
    if (client === undefined) {
      return;
    }
    client.setBinaryHandler(undefined);
    client.unsubscribeStream(streamId);
    const params = new TerminalUnsubscribeParams();
    params.subscriptionId = handle + ':' + CLIENT_ID;
    client.call<Object>('terminal.unsubscribe', params).then((): void => {}, (): void => {});
  }

  async sendTerminal(handle: string, text: string, enter: boolean): Promise<void> {
    const client = this.requireClient();
    hilog.info(DOMAIN, TAG, 'terminal.send len=%{public}d enter=%{public}s', text.length, enter ? 'y' : 'n');
    const params = new TerminalSendParams();
    params.terminal = handle;
    params.text = text;
    params.enter = enter;
    await client.call<Object>('terminal.send', params);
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

  async deleteWorkspace(id: string): Promise<void> {
    const client = this.requireClient();
    const params = new WorktreeRemoveParams();
    params.worktree = 'id:' + id;
    await client.call<Object>('worktree.rm', params);
    hilog.info(DOMAIN, TAG, 'worktree.rm ok for %{public}s', id);
  }

  async defaultTuiAgent(): Promise<string> {
    const client = this.requireClient();
    const reply = await client.call<SettingsResult>('settings.get');
    const settings = reply.result.settings;
    return settings !== undefined && settings.defaultTuiAgent !== undefined ? settings.defaultTuiAgent : '';
  }

  close(): void {
    if (this.client !== undefined) {
      this.client.close();
      this.client = undefined;
    }
    this.linking = false;
  }

  private handleDrop(client: OrcaRpcClient, reason: string): void {
    if (this.linking || this.client !== client) {
      return;
    }
    hilog.warn(DOMAIN, TAG, 'socket dropped: %{public}s', reason);
    this.client = undefined;
    if (this.onDrop !== undefined) {
      this.onDrop();
    }
  }

  private requireClient(): OrcaRpcClient {
    if (this.client === undefined) {
      throw new Error('未连接：' + 'no active session');
    }
    return this.client;
  }

  private async fetchRows(client: OrcaRpcClient): Promise<WorkspaceRow[]> {
    const ps = await client.call<PsResult>('worktree.ps', new PsParams());
    const worktrees = ps.result.worktrees !== undefined ? ps.result.worktrees : [];
    const rows: WorkspaceRow[] = [];
    for (let i = 0; i < worktrees.length; i++) {
      rows.push(this.parseRow(worktrees[i]));
    }
    return rows;
  }

  private parseRow(src: PsRow): WorkspaceRow {
    const row = new WorkspaceRow();
    row.name = src.displayName !== undefined && src.displayName.length > 0 ? src.displayName : '(未命名)';
    row.repo = src.repo !== undefined ? src.repo : '';
    row.path = src.path !== undefined ? src.path : '';
    row.id = src.worktreeId !== undefined ? src.worktreeId : '';
    row.repoId = src.repoId !== undefined ? src.repoId : '';
    row.branch = src.branch !== undefined ? src.branch : '';
    row.status = src.status !== undefined ? src.status : '';
    const agents = src.agents !== undefined ? src.agents : [];
    for (let i = 0; i < agents.length; i++) {
      const source = agents[i];
      const agent = new AgentSession();
      agent.agent = source.agentType !== undefined ? source.agentType : '';
      agent.title = source.conversationName !== undefined && source.conversationName.length > 0
        ? source.conversationName
        : (source.displayName !== undefined && source.displayName.length > 0 ? source.displayName : agent.agent);
      agent.sessionId = source.orcaSessionId !== undefined ? source.orcaSessionId : '';
      agent.state = source.state !== undefined ? source.state : '';
      row.agents.push(agent);
    }
    row.sessions = row.agents.length;
    return row;
  }

  private async fetchRepos(client: OrcaRpcClient): Promise<RepoInfo[]> {
    try {
      const reply = await client.call<RepoListResult>('repo.list');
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