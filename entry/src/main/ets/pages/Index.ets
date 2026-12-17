import { common } from '@kit.AbilityKit';
import { curves, promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HdsNavigation, hdsMaterial, HdsTabs, SystemMaterialParams } from '@kit.UIDesignKit';
import { AgentSession, BotRow, BotsSnapshot, ConnectResult, ConnectionService, LinkStatus, RepoInfo, TerminalInfo, WorkspaceRow } from '../orca/app/ConnectionService';
import { SessionRef, SessionTab } from '../orca/app/WorkspaceModels';
import { openBotChat } from '../orca/app/botApi';
import { startNotifications, stopNotifications } from '../orca/app/notificationApi';
import { OfferStore } from '../orca/platform/OfferStore';
import { Haptics } from '../orca/platform/Haptics';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, OrcaBackdrop, SPRING_SOFT, BACKDROP_ID, CHAT_BACKDROP_ID } from '../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { WorkspaceDetail } from './WorkspaceDetail';
import { TerminalPage } from './TerminalPage';
import { ChatPage } from './ChatPage';
import { FilesPage } from './FilesPage';
import { SourceControlPage } from './source-control/SourceControlPage';
import { FilePreviewPage } from './FilePreviewPage';
import { DecodeText } from './optics/DecodeText';
import { DotField } from './optics/DotField';
import { SettingsPage } from './SettingsPage';
import { OverviewTab } from './home/OverviewTab';
import { BotsTab } from './home/BotsTab';
import { SessionsTab } from './home/SessionsTab';
import { WorkspacesTab } from './home/WorkspacesTab';
import { BotDetailPage } from './bots/BotDetailPage';
import { BotGroupsPage } from './bots/BotGroupsPage';
import { BotGroupInfo } from '../orca/app/botGroupsApi';
import { BotGroupRoomPage } from './bots/BotGroupRoomPage';
import { BotSharingPage } from './bots/BotSharingPage';
import { BotNewPage } from './bots/BotNewPage';
import { BotIdentityPage } from './bots/BotIdentityPage';
import { BotPermissionsPage } from './bots/BotPermissionsPage';
import { BotWhoCanAskPage } from './bots/BotWhoCanAskPage';
import { BotConnectorsPage } from './bots/BotConnectorsPage';
import { BotToolsPage } from './bots/BotToolsPage';
import { BotComputerPage } from './bots/BotComputerPage';
import { BotAgentPage } from './bots/BotAgentPage';
import { BotItemsPage } from './bots/BotItemsPage';
import { BotActivityPage } from './bots/BotActivityPage';
import { BotWebhooksPage } from './bots/BotWebhooksPage';
import { BotLookAroundPage } from './bots/BotLookAroundPage';
import { BotTidyUpPage } from './bots/BotTidyUpPage';
import { BotMemoryPage } from './bots/BotMemoryPage';
import { BotSoulPage } from './bots/BotSoulPage';
import { BotNotificationsPage } from './bots/BotNotificationsPage';
import { BotSkillsPage } from './bots/BotSkillsPage';
import { BotStalePage } from './bots/BotStalePage';
import { TasksPage } from './tasks/TasksPage';
import { TaskDetailPage } from './tasks/TaskDetailPage';
import { LinearIssueInfo } from '../orca/app/tasksApi';
import { AutomationsPage } from './automations/AutomationsPage';
import { UsageTab } from './stats/UsageTab';
import { McpServersPage } from './mcp/McpServersPage';
import { OpticsLabPage } from './optics/OpticsLabPage';
import { AgentHistoryPage } from './history/AgentHistoryPage';
import { readAutomations } from '../orca/app/automationApi';
import { hostErrorText } from '../orca/app/hostErrors';
import { clearHomeCache, HomeSnapshot, readHomeSnapshot, writeHomeSnapshot } from '../orca/app/homeSnapshotCache';
import { clearChatCache, migrateLegacyChatCache } from '../orca/app/chatSnapshotCache';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

const STATUS_IDLE: number = 0;
const STATUS_CONNECTING: number = 1;
const STATUS_CONNECTED: number = 2;
const STATUS_ERROR: number = 3;

/** Bounded exponential retry ladder: first failure waits 600ms, final wait 4.8s. */
const RETRY_DELAYS: number[] = [0, 600, 1200, 2400, 4800];

/** Immersive material for the floating bar, same pair the system glass uses. */
const GLASS_MATERIAL: SystemMaterialParams = {
  materialType: hdsMaterial.MaterialType.IMMERSIVE,
  materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
};

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout((): void => { resolve(); }, ms);
  });
}

@Entry
@ComponentV2
struct Index {
  @Local input: string = '';
  @Local status: number = STATUS_IDLE;
  @Local restoring: boolean = true;
  @Local errorText: string = '';
  @Local retryNote: string = '';
  @Local runtimeId: string = '';
  @Local endpoint: string = '';
  @Local rows: WorkspaceRow[] = [];
  @Local bots: BotRow[] = [];
  /** Automation rows on the paired desktop, for the settings entry's visibility. */
  @Local automationCount: number = 0;
  @Local repos: RepoInfo[] = [];
  @Local connectPressed: boolean = false;
  @Local activeTab: number = 0;
  @Local drift: number = 0;
  @Local refreshing: boolean = false;
  @Local showCreate: boolean = false;
  @Local newName: string = '';
  @Local repoIndex: number = 0;
  @Local creating: boolean = false;

  /** What the last connect did with each saved link; settings lists and deletes from this. */
  @Local linkStates: LinkStatus[] = [];
  @Local selected: WorkspaceRow = new WorkspaceRow();
  @Local selectedBot: BotRow = new BotRow();
  /** Which bot sub-page `bot-page` shows: identity | permissions | who-can-ask | … */
  @Local botPage: string = '';
  @Local botRoomId: string = '';
  @Local botRoomName: string = '';
  @Local detailSessions: AgentSession[] = [];
  @Local detailTerminals: TerminalInfo[] = [];
  @Local detailLoading: boolean = false;
  @Local detailError: string = '';
  @Local selectedTerminal: TerminalInfo = new TerminalInfo();
  /** Which computer the open chat/terminal lives on; empty means the paired desktop. */
  @Local chatHost: string = '';
  /** Workspace behind the chat page's tab strip; empty hides the strip. */
  @Local chatWorktreeId: string = '';
  /** Text the chat page opens with in its box; empty is no draft. */
  @Local chatDraft: string = '';
  @Local terminalHost: string = '';
  @Local selectedChat: AgentSession = new AgentSession();
  @Local previewPath: string = '';
  @Local previewName: string = '';
  @Local taskIssue: LinearIssueInfo = new LinearIssueInfo();

  private paths: NavPathStack = new NavPathStack();
  @Local private insets: WindowInsets = windowInsets();
  private service: ConnectionService = new ConnectionService();
  private store: OfferStore | undefined = undefined;
  private context: common.UIAbilityContext | undefined = undefined;
  private savedLinks: string[] = [];
  private wantConnection: boolean = false;
  private dropCount: number = 0;
  private foregroundHandler: () => void = (): void => {};

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.context = ctx;
    this.store = new OfferStore(ctx);
    this.service.resumeStore = this.store;
    this.service.installationStore = this.store;
    this.service.onDrop = (): void => { this.handleDrop(); };
    this.foregroundHandler = (): void => { this.handleForeground(); };
    ctx.eventHub.on('orca.foreground', this.foregroundHandler);
    this.restore();
  }

  aboutToDisappear(): void {
    this.wantConnection = false;
    stopNotifications(this.service);
    if (this.context !== undefined) {
      this.context.eventHub.off('orca.foreground', this.foregroundHandler);
    }
    this.service.close();
  }

  private async restore(): Promise<void> {
    const startedAt = Date.now();
    let saved: string[] = [];
    if (this.context !== undefined) {
      await migrateLegacyChatCache(this.context);
    }
    if (this.store !== undefined) {
      saved = await this.store.loadAll();
    }
    if (saved.length > 0 && this.context !== undefined) {
      const cached = await readHomeSnapshot(this.context, saved);
      if (cached !== null) {
        this.input = saved[0];
        this.savedLinks = saved;
        this.wantConnection = true;
        this.applyHomeSnapshot(cached);
        this.status = STATUS_CONNECTING;
        this.retryNote = '已显示上次内容，正在后台连接…';
        this.restoring = false;
        hilog.info(DOMAIN, TAG, 'restore cache hit rows=%{public}d in %{public}dms',
          this.rows.length, Date.now() - startedAt);
        // Background connect: the home snapshot is already usable (read-only until connected).
        this.connectWithRetry(saved);
        return;
      }
    }
    this.restoring = false;
    if (saved.length > 0) {
      this.input = saved[0];
      this.savedLinks = saved;
      this.wantConnection = true;
      await this.connectWithRetry(saved);
    }
  }

  private applyHomeSnapshot(snapshot: HomeSnapshot): void {
    this.runtimeId = snapshot.runtimeId;
    this.endpoint = snapshot.endpoint;
    this.rows = snapshot.rows;
    this.repos = snapshot.repos;
    this.bots = this.mergeBotFacts(snapshot.bots);
  }

  private saveHomeCache(): void {
    if (this.context === undefined || this.savedLinks.length === 0) {
      return;
    }
    const bots = new BotsSnapshot();
    bots.bots = this.bots.slice();
    writeHomeSnapshot(this.context, this.savedLinks, this.service.installationFingerprint(),
      this.runtimeId, this.endpoint, this.rows.slice(), this.repos.slice(), bots)
      .then((): void => {}, (): void => {});
  }

  /** Bounded backoff; a drop or a cold start both land here. */
  private async connectWithRetry(links: string[]): Promise<void> {
    this.savedLinks = links;
    let lastError: string = '';
    for (let attempt = 0; attempt < RETRY_DELAYS.length; attempt++) {
      if (!this.wantConnection) {
        return;
      }
      if (RETRY_DELAYS[attempt] > 0) {
        this.retryNote = '第 ' + attempt + ' 次连接失败，' + Math.round(RETRY_DELAYS[attempt] / 1000) + ' 秒后自动重试…';
        this.status = STATUS_CONNECTING;
        await sleep(RETRY_DELAYS[attempt]);
        if (!this.wantConnection) {
          return;
        }
      }
      this.status = STATUS_CONNECTING;
      const attemptStartedAt = Date.now();
      try {
        const result: ConnectResult = await this.service.connect(links,
          (partial: ConnectResult): void => {
            // Primary computer rows/bots/repos land first; relay servers merge when ready.
            this.linkStates = this.service.linkStatuses();
            this.applyResult(partial);
            this.retryNote = '';
            this.status = STATUS_CONNECTED;
            this.saveHomeCache();
            hilog.info(DOMAIN, TAG, 'connect phase1 applied rows=%{public}d in %{public}dms',
              partial.rows.length, Date.now() - attemptStartedAt);
          });
        this.linkStates = this.service.linkStatuses();
        this.applyResult(result);
        this.saveHomeCache();
        this.retryNote = '';
        this.status = STATUS_CONNECTED;
        // Pages that streamed before the drop re-read their fence and resubscribe.
        this.service.notifyRestored();
        Haptics.success();
        startNotifications(this.service, this.getUIContext().getHostContext() as common.UIAbilityContext);
        hilog.info(DOMAIN, TAG, 'render: %{public}d workspaces, %{public}d bots, full connect in %{public}dms',
          result.rows.length, result.bots.bots.length, Date.now() - attemptStartedAt);
        this.loadAvatars();
        this.loadAutomationCount();
        return;
      } catch (err) {
        lastError = err instanceof Error ? err.message : '连接失败';
        this.linkStates = this.service.linkStatuses();
        hilog.error(DOMAIN, TAG, 'connect attempt %{public}d failed: %{public}s', attempt + 1, lastError);
        this.errorText = hostErrorText(err);
      }
    }
    this.status = STATUS_ERROR;
    this.retryNote = '多次自动重连失败，请检查桌面端是否在运行';
  }

  private applyResult(result: ConnectResult): void {
    this.runtimeId = result.runtimeId;
    this.endpoint = result.endpoint;
    this.rows = result.rows;
    this.repos = result.repos;
    this.bots = this.mergeBotFacts(result.bots);
    this.errorText = '';
  }

  /**
   * Bots draw their line and clock from their home workspace, when worktree.ps carries it.
   * The desktop's row line is the newest agent's last assistant message, so read the same
   * `lastAssistantMessage` off the ps rows before falling back to the row's own preview.
   */
  private mergeBotFacts(snapshot: BotsSnapshot): BotRow[] {
    const out: BotRow[] = [];
    for (let i = 0; i < snapshot.bots.length; i++) {
      const bot = snapshot.bots[i];
      let best: WorkspaceRow = new WorkspaceRow();
      let bestAt: number = -1;
      let homeLatest: string = '';
      let latest: string = '';
      let latestAt: number = -1;
      for (let j = 0; j < this.rows.length; j++) {
        const row = this.rows[j];
        // A bot's facts come from its own computer's rows; a same-named bot elsewhere is another bot.
        if (row.hostId !== bot.hostId) {
          continue;
        }
        const owned = (bot.name.length > 0 && row.bot === bot.name)
          || (bot.homeId.length > 0 && row.id === bot.homeId);
        if (!owned) {
          continue;
        }
        if (row.lastActivityAt >= bestAt) {
          bestAt = row.lastActivityAt;
          best = row;
        }
        for (let k = 0; k < row.agents.length; k++) {
          const agent = row.agents[k];
          const said = agent.lastAssistantMessage.trim();
          if (said.length === 0) {
            continue;
          }
          // The Home Chat speaks for the bot; worker rows must not become its line.
          if (bot.chatSessionId.length > 0 && homeLatest.length === 0
            && (agent.orcaSessionId === bot.chatSessionId || agent.sessionId === bot.chatSessionId
              || agent.paneKey.indexOf(bot.chatSessionId) >= 0)) {
            homeLatest = said;
          }
          if (agent.updatedAt >= latestAt) {
            latestAt = agent.updatedAt;
            latest = said;
          }
        }
      }
      if (bestAt >= 0) {
        bot.lastActivityAt = best.lastActivityAt;
        bot.preview = homeLatest.length > 0 ? homeLatest
          : (latest.length > 0 ? latest : best.preview);
      }
      out.push(bot);
    }
    return out;
  }

  /** Uploaded faces are read one RPC at a time, only when the row needs one. */
  private async loadAvatars(): Promise<void> {
    for (let i = 0; i < this.bots.length; i++) {
      const bot = this.bots[i];
      if (bot.avatar.indexOf('upload:') === 0 && !bot.pngLoaded) {
        try {
          bot.png = await this.service.readBotAvatar(bot.id, bot.hostId);
          bot.pngLoaded = true;
        } catch (err) {
          hilog.warn(DOMAIN, TAG, 'bots.avatar.read failed for %{public}s', bot.id);
        }
      }
    }
    this.bots = this.bots.slice();
  }

  /** The settings entry only appears when the paired desktop has automations. */
  private async loadAutomationCount(): Promise<void> {
    try {
      const info = await readAutomations(this.service, '');
      this.automationCount = info.automations.length;
    } catch (err) {
      // No entry rather than a stale one; the page itself shows its own error.
    }
  }

  private handleDrop(): void {
    if (!this.wantConnection) {
      return;
    }
    this.dropCount++;
    hilog.warn(DOMAIN, TAG, 'connection dropped, reconnecting (%{public}d)', this.dropCount);
    // Open pages stay put: their streams die with the socket, and the restore notification
    // makes the chat re-read its fence and resubscribe once the retry succeeds.
    this.status = STATUS_CONNECTING;
    this.retryNote = '连接中断，正在自动重连…';
    this.detailLoading = false;
    Haptics.soft();
    this.connectWithRetry(this.savedLinks);
  }

  /**
   * Back in the foreground: probe the live socket. A link the OS froze while backgrounded is
   * already gone, so reconnect now instead of letting every call time out one by one.
   */
  private handleForeground(): void {
    if (!this.wantConnection) {
      return;
    }
    if (this.service.isConnected()) {
      const probeStartedAt = Date.now();
      this.service.probeNow((): void => {
        hilog.info(DOMAIN, TAG, 'foreground decisive probe ok in %{public}dms',
          Date.now() - probeStartedAt);
        this.doRefresh();
      });
      return;
    }
    if (this.status !== STATUS_CONNECTING) {
      hilog.warn(DOMAIN, TAG, 'foreground with no live socket, reconnecting');
      this.retryNow();
    }
  }

  private async manualConnect(): Promise<void> {
    const trimmed: string = this.input.trim();
    if (trimmed.length === 0) {
      this.errorText = '请粘贴 orca://pair?code=... 配对链接';
      this.status = STATUS_ERROR;
      return;
    }
    this.wantConnection = true;
    this.errorText = '';
    await this.connectWithRetry([trimmed]);
    if (this.status === STATUS_CONNECTED && this.store !== undefined) {
      this.savedLinks = [trimmed];
      await this.store.saveAll(this.savedLinks);
    }
  }

  private async retryNow(): Promise<void> {
    if (this.savedLinks.length === 0) {
      return;
    }
    this.wantConnection = true;
    this.errorText = '';
    await this.connectWithRetry(this.savedLinks);
  }

  /** Settings' add-box: one more computer, saved with the others and connected in the same fleet. */
  private async addHostLink(link: string): Promise<void> {
    const trimmed: string = link.trim();
    if (trimmed.length === 0 || this.savedLinks.indexOf(trimmed) >= 0) {
      return;
    }
    this.wantConnection = true;
    const next = this.savedLinks.concat([trimmed]);
    if (this.store !== undefined) {
      await this.store.saveAll(next);
    }
    await this.connectWithRetry(next);
  }

  /** Settings' per-link delete: drops exactly this saved link, then reconnects with the rest. */
  private async removeLink(index: number): Promise<void> {
    if (index < 0 || index >= this.savedLinks.length) {
      return;
    }
    const next: string[] = this.savedLinks.slice();
    next.splice(index, 1);
    this.savedLinks = next;
    this.input = next.length > 0 ? next[0] : '';
    if (this.store !== undefined) {
      await this.store.saveAll(next);
    }
    hilog.info(DOMAIN, TAG, 'removed saved link %{public}d, %{public}d left', index, next.length);
    if (next.length === 0) {
      this.wantConnection = false;
      stopNotifications(this.service);
      this.service.close();
      if (this.context !== undefined) {
        clearHomeCache(this.context);
        clearChatCache(this.context);
      }
      this.linkStates = [];
      this.rows = [];
      this.bots = [];
      this.repos = [];
      this.runtimeId = '';
      this.endpoint = '';
      this.errorText = '';
      this.retryNote = '';
      this.status = STATUS_IDLE;
      return;
    }
    this.wantConnection = true;
    await this.connectWithRetry(next);
  }

  /** Distinct computer names among the rows, for the settings host list. */
  private computerLabels(): string[] {
    const out: string[] = [];
    for (let i = 0; i < this.rows.length; i++) {
      const label = this.rows[i].hostLabel.length > 0 ? this.rows[i].hostLabel : '这台电脑';
      if (out.indexOf(label) < 0) {
        out.push(label);
      }
    }
    return out;
  }

  private async doRefresh(): Promise<void> {
    if (!this.service.isConnected()) {
      this.refreshing = false;
      return;
    }
    this.refreshing = true;
    try {
      const snapshot = await this.service.refreshAll();
      this.rows = snapshot.rows;
      this.bots = this.mergeBotFacts(snapshot.bots);
      this.saveHomeCache();
      this.loadAvatars();
      this.loadAutomationCount();
      Haptics.soft();
    } catch (err) {
      this.errorText = '刷新失败';
    }
    this.refreshing = false;
  }

  private async openWorkspace(row: WorkspaceRow): Promise<void> {
    this.selected = row;
    this.detailSessions = [];
    this.detailTerminals = [];
    this.detailError = '';
    this.paths.pushPath({ name: 'workspace' });
    await this.reloadDetail();
  }

  /** Re-read the open workspace in place. Pushing from here would stack a second detail page. */
  private async reloadDetail(): Promise<void> {
    this.detailLoading = true;
    try {
      const sessionsPromise = this.service.listSessions(this.selected.id, this.selected.hostId);
      const terminalsPromise = this.service.listTerminals(this.selected.id, this.selected.hostId);
      this.detailSessions = await sessionsPromise;
      this.detailTerminals = await terminalsPromise;
      this.detailError = '';
    } catch (err) {
      this.detailError = '读取会话失败：' + hostErrorText(err);
    }
    this.detailLoading = false;
  }

  private openBot(bot: BotRow): void {
    this.selectedBot = bot;
    this.paths.pushPath({ name: 'bot' });
  }

  private openBotPage(page: string): void {
    this.botPage = page;
    this.paths.pushPath({ name: 'bot-page' });
  }

  /** A room pushes on top of the rooms list, so back returns to the list. */
  private openBotRoom(groupId: string, groupName: string): void {
    this.botRoomId = groupId;
    this.botRoomName = groupName;
    this.paths.pushPath({ name: 'bot-room' });
  }

  /** New bot lives off the Bots tab, not under one bot; the created row opens its hub. */
  private openNewBot(): void {
    this.paths.pushPath({ name: 'bot-new' });
  }

  /** The form becomes the new bot's hub: back from there returns to the tabs, not the form. */
  private async onBotCreated(bot: BotRow): Promise<void> {
    this.selectedBot = bot;
    await this.doRefresh();
    this.paths.replacePath({ name: 'bot' });
  }

  private openSession(ref: SessionRef): void {
    this.selectedChat = ref.agent;
    this.chatHost = ref.hostId;
    this.chatWorktreeId = ref.workspaceId;
    this.chatDraft = ref.draft;
    this.paths.pushPath({ name: 'chat' });
  }

  /** From Activity's Up next: opens the bot's Home Chat with the ask already in the box. */
  private async openBotChatWith(ask: string): Promise<void> {
    if (!this.service.isConnected()) {
      return;
    }
    try {
      const sessionId = await openBotChat(this.service, this.selectedBot.hostId, this.selectedBot.id);
      if (sessionId.length === 0) {
        return;
      }
      const agent = new AgentSession();
      agent.agent = this.selectedBot.agent;
      agent.agentType = agent.agent;
      agent.sessionId = sessionId;
      agent.title = this.selectedBot.name;
      agent.state = 'structured';
      agent.structured = true;
      const ref = new SessionRef();
      const folderId = this.selectedBot.folderWorkspaceId;
      ref.workspaceId = folderId.length > 0 ? 'folder:' + folderId : '';
      ref.workspaceName = this.selectedBot.name;
      ref.hostId = this.selectedBot.hostId;
      ref.agent = agent;
      ref.draft = ask;
      this.openSession(ref);
    } catch (err) {
      promptAction.showToast({ message: '打开聊天失败' });
    }
  }

  private openTerminal(terminal: TerminalInfo): void {
    this.selectedTerminal = terminal;
    this.terminalHost = terminal.hostId;
    this.paths.pushPath({ name: 'terminal' });
  }

  private openChat(session: AgentSession): void {
    this.selectedChat = session;
    // Sessions come from the workspace's host; without this the chat reads the
    // paired desktop and a server session looks empty.
    this.chatHost = this.selected.hostId;
    this.chatWorktreeId = this.selected.id;
    this.chatDraft = '';
    this.paths.pushPath({ name: 'chat' });
  }

  /** A tab strip tap lands on this workspace's pane, one level under the chat. */
  private openChatTab(tab: SessionTab): void {
    const session = new AgentSession();
    session.agent = tab.agent;
    session.sessionId = tab.sessionId;
    session.title = tab.title;
    session.state = 'structured';
    session.structured = true;
    this.selectedChat = session;
    this.paths.replacePath({ name: 'chat' });
  }

  private openChatTerminal(terminal: string, title: string, agent: string): void {
    const info = new TerminalInfo();
    info.handle = terminal;
    info.title = title;
    info.agent = agent;
    info.hostId = this.chatHost;
    this.selectedTerminal = info;
    this.terminalHost = this.chatHost;
    this.paths.replacePath({ name: 'terminal' });
  }

  private openFiles(): void {
    this.paths.pushPath({ name: 'files' });
  }

  private openSourceControl(): void {
    this.paths.pushPath({ name: 'source-control' });
  }

  private openFile(relativePath: string, name: string): void {
    this.previewPath = relativePath;
    this.previewName = name;
    this.paths.pushPath({ name: 'preview' });
  }

  private openSettings(): void {
    this.paths.pushPath({ name: 'settings' });
  }

  private openTasks(): void {
    this.paths.pushPath({ name: 'tasks' });
  }

  private openTaskDetail(issue: LinearIssueInfo): void {
    this.taskIssue = issue;
    this.paths.pushPath({ name: 'task-detail' });
  }

  private openAutomations(): void {
    this.paths.pushPath({ name: 'automations' });
  }

  private openMcp(): void {
    this.paths.pushPath({ name: 'mcp' });
  }

  private openOptics(): void {
    this.paths.pushPath({ name: 'optics' });
  }

  private openHistory(): void {
    this.paths.pushPath({ name: 'agent-history' });
  }

  /** Swipe/menu pin and read marks go to the host, then the list is re-read from it. */
  private async setFlags(row: WorkspaceRow, isUnread: boolean | undefined,
    isPinned: boolean | undefined): Promise<void> {
    if (!this.service.isConnected()) {
      return;
    }
    try {
      await this.service.setWorkspaceFlags(row.id, isUnread, isPinned, row.hostId);
      const snapshot = await this.service.refreshAll();
      this.rows = snapshot.rows;
      this.bots = this.mergeBotFacts(snapshot.bots);
      this.saveHomeCache();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'worktree.set failed');
    }
  }

  private async deleteSelected(): Promise<void> {
    if (!this.service.isConnected()) {
      this.detailError = '连接恢复后才能删除';
      return;
    }
    try {
      await this.service.deleteWorkspace(this.selected.id, this.selected.hostId);
      Haptics.success();
      this.paths.pop();
      const snapshot = await this.service.refreshAll();
      this.rows = snapshot.rows;
      this.bots = this.mergeBotFacts(snapshot.bots);
      this.saveHomeCache();
    } catch (err) {
      this.detailError = '删除失败：' + hostErrorText(err);
      hilog.error(DOMAIN, TAG, 'worktree.rm failed');
    }
  }

  private async createWorkspace(): Promise<void> {
    if (!this.service.isConnected()) {
      this.errorText = '连接恢复后才能新建工作区';
      return;
    }
    if (this.creating || this.repos.length === 0) {
      return;
    }
    this.creating = true;
    try {
      const repo = this.repos[this.repoIndex];
      await this.service.createWorkspace(repo.id, this.newName.trim());
      this.showCreate = false;
      this.newName = '';
      const snapshot = await this.service.refreshAll();
      this.rows = snapshot.rows;
      this.bots = this.mergeBotFacts(snapshot.bots);
      this.saveHomeCache();
      Haptics.success();
    } catch (err) {
      this.errorText = '新建失败：' + hostErrorText(err);
      hilog.error(DOMAIN, TAG, 'worktree.create failed');
    }
    this.creating = false;
  }

  private async disconnect(clearSaved: boolean): Promise<void> {
    Haptics.soft();
    this.wantConnection = false;
    stopNotifications(this.service);
    this.service.close();
    if (clearSaved && this.store !== undefined) {
      await this.store.clear();
    }
    if (clearSaved && this.context !== undefined) {
      clearHomeCache(this.context);
      clearChatCache(this.context);
    }
    if (clearSaved) {
      this.input = '';
      this.savedLinks = [];
    } else {
      this.input = this.savedLinks.length > 0 ? this.savedLinks[0] : '';
    }
    this.rows = [];
    this.bots = [];
    this.repos = [];
    this.runtimeId = '';
    this.endpoint = '';
    this.errorText = '';
    this.retryNote = '';
    this.status = STATUS_IDLE;
    this.paths.clear();
    this.detailLoading = false;
  }

  private statusText(): string {
    if (this.status === STATUS_CONNECTING) {
      return this.retryNote.length > 0 ? this.retryNote : '正在连接…';
    }
    if (this.status === STATUS_CONNECTED) {
      return '已连接 · ' + this.rows.length + ' 个工作区';
    }
    if (this.status === STATUS_ERROR) {
      return '连接失败';
    }
    return '未连接';
  }

  private statusColor(): ResourceColor {
    if (this.status === STATUS_CONNECTED) {
      return $r('app.color.running');
    }
    if (this.status === STATUS_CONNECTING) {
      return $r('app.color.transitioning');
    }
    if (this.status === STATUS_ERROR) {
      return $r('app.color.danger');
    }
    return $r('app.color.faint');
  }

  @Builder
  destination(name: string) {
    if (name === 'workspace') {
      NavDestination() {
        Stack() {
          OrcaBackdrop({ parallax: this.drift })
          WorkspaceDetail({
            workspace: this.selected,
            rows: this.rows,
            sessions: this.detailSessions,
            terminals: this.detailTerminals,
            loading: this.detailLoading,
            errorText: this.detailError,
            service: this.service,
            onOpenTerminal: (terminal: TerminalInfo): void => { this.openTerminal(terminal); },
            onOpenChat: (session: AgentSession): void => { this.openChat(session); },
            onRefresh: (): void => { this.reloadDetail(); },
            onOpenFiles: (): void => { this.openFiles(); },
            onOpenSourceControl: (): void => { this.openSourceControl(); },
            onDelete: (): void => { this.deleteSelected(); },
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'bot') {
      NavDestination() {
        Stack() {
          OrcaBackdrop({ parallax: this.drift })
          BotDetailPage({
            bot: this.selectedBot,
            service: this.service,
            hostId: this.selectedBot.hostId,
            rows: this.rows,
            onOpenWorkspace: (row: WorkspaceRow): void => { this.openWorkspace(row); },
            onOpenSession: (ref: SessionRef): void => { this.openSession(ref); },
            onOpenPage: (page: string): void => { this.openBotPage(page); },
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'bot-new') {
      NavDestination() {
        Stack() {
          OrcaBackdrop({ parallax: this.drift })
          BotNewPage({
            service: this.service,
            hostId: '',
            onBack: (): void => { this.paths.pop(); },
            onCreated: (bot: BotRow): void => { this.onBotCreated(bot); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'bot-page') {
      NavDestination() {
        Stack() {
          OrcaBackdrop({ parallax: this.drift })
          if (this.botPage === 'items') {
            BotItemsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'activity') {
            BotActivityPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); },
              onAsk: (ask: string): void => { this.openBotChatWith(ask); }
            })
          } else if (this.botPage === 'webhooks') {
            BotWebhooksPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); },
              onAsk: (ask: string): void => { this.openBotChatWith(ask); }
            })
          } else if (this.botPage === 'identity') {
            BotIdentityPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'permissions') {
            BotPermissionsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'who-can-ask') {
            BotWhoCanAskPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'connectors') {
            BotConnectorsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'tools') {
            BotToolsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'computer') {
            BotComputerPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'look-around') {
            BotLookAroundPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'tidy-up') {
            BotTidyUpPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'memory') {
            BotMemoryPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'soul') {
            BotSoulPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'notifications') {
            BotNotificationsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'skills') {
            BotSkillsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'stale') {
            BotStalePage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else if (this.botPage === 'groups') {
            BotGroupsPage({
              bots: this.bots, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); },
              onOpenGroup: (group: BotGroupInfo): void => {
                this.openBotRoom(group.id, group.name);
              }
            })
          } else if (this.botPage === 'share') {
            BotSharingPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          } else {
            BotAgentPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.paths.pop(); }
            })
          }
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'bot-room') {
      NavDestination() {
        Stack() {
          OrcaBackdrop({ parallax: this.drift })
          BotGroupRoomPage({
            groupId: this.botRoomId,
            groupName: this.botRoomName,
            service: this.service,
            hostId: this.selectedBot.hostId,
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'settings') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          SettingsPage({
            statusText: this.statusText(),
            endpoint: this.endpoint,
            runtimeId: this.runtimeId,
            workspaceCount: this.rows.length,
            botCount: this.bots.length,
            computers: this.computerLabels(),
            links: this.linkStates,
            automationCount: this.automationCount,
            onAddLink: (link: string): void => { this.addHostLink(link); },
            onRemoveLink: (index: number): void => { this.removeLink(index); },
            onReconnect: (): void => { this.retryNow(); },
            onDisconnectKeep: (): void => { this.disconnect(false); },
            onChangeLink: (): void => { this.disconnect(true); },
            onOpenTasks: (): void => { this.openTasks(); },
            onOpenAutomations: (): void => { this.openAutomations(); },
            onOpenMcp: (): void => { this.openMcp(); },
            onOpenOptics: (): void => { this.openOptics(); },
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'automations') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          AutomationsPage({
            service: this.service,
            hostId: '',
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'mcp') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          McpServersPage({
            service: this.service,
            hostId: '',
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'optics') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          OpticsLabPage({ onBack: (): void => { this.paths.pop(); } })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'agent-history') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          AgentHistoryPage({
            service: this.service,
            hostId: '',
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'terminal') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          TerminalPage({
            handle: this.selectedTerminal.handle,
            title: this.selectedTerminal.title,
            executionHost: this.terminalHost,
            service: this.service,
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'chat') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
            .id(CHAT_BACKDROP_ID)
          ChatPage({
            session: this.selectedChat,
            executionHost: this.chatHost,
            worktreeId: this.chatWorktreeId,
            draft: this.chatDraft,
            service: this.service,
            onBack: (): void => { this.paths.pop(); },
            onOpenChatTab: (tab: SessionTab): void => { this.openChatTab(tab); },
            onOpenTerminal: (terminal: string, title: string, agent: string): void => {
              this.openChatTerminal(terminal, title, agent);
            }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
      // The transcript takes ~1s to arrive; slide the page in so the wait reads as motion, not a stall.
      .systemTransition(NavigationSystemTransitionType.SLIDE_RIGHT)
    } else if (name === 'files') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          FilesPage({
            worktreeId: this.selected.id,
            workspaceName: this.selected.name,
            executionHost: this.selected.hostId,
            service: this.service,
            onOpenFile: (relativePath: string, fileName: string): void => {
              this.openFile(relativePath, fileName);
            },
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'source-control') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          SourceControlPage({
            worktreeId: this.selected.id,
            workspaceName: this.selected.displayName.length > 0 ? this.selected.displayName :
              this.selected.name,
            executionHost: this.selected.hostId,
            service: this.service,
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'preview') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          FilePreviewPage({
            worktreeId: this.selected.id,
            relativePath: this.previewPath,
            fileName: this.previewName,
            executionHost: this.selected.hostId,
            service: this.service,
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'tasks') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          TasksPage({
            service: this.service,
            hostId: '',
            onOpenIssue: (issue: LinearIssueInfo): void => { this.openTaskDetail(issue); },
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'task-detail') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          TaskDetailPage({
            issue: this.taskIssue,
            service: this.service,
            hostId: '',
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    }
  }

  @Builder
  pairView() {
    Stack({ alignContent: Alignment.Center }) {
      DotField()
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.Transparent)
      Column({ space: 14 }) {
        Row({ space: 8 }) {
          Circle({ width: 9, height: 9 })
            .fill(this.statusColor())
          if (this.status === STATUS_CONNECTING) {
            DecodeText({ text: this.statusText(), active: true, textSize: 12 })
          } else {
            Text(this.statusText())
              .fontSize(12)
              .fontColor($r('app.color.ink_soft'))
          }
        }
      .padding({ left: 12, right: 14, top: 7, bottom: 7 })
      .borderRadius(20)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      .border({ width: 1, color: $r('app.color.card_border') })

      Column({ space: 14 }) {
        Text('Orca 原生客户端')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .width('100%')
        Text('粘贴桌面端生成的配对链接')
          .fontSize(13)
          .fontColor($r('app.color.muted'))
          .width('100%')
        TextInput({ text: this.input, placeholder: 'orca://pair?code=...' })
          .width('100%')
          .height(50)
          .fontSize(13)
          .borderRadius(25)
          .backgroundColor($r('app.color.subtle'))
          .padding({ left: 18, right: 18 })
          .onChange((value: string): void => {
            this.input = value;
          })
        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .width('100%')
        }
        if (this.retryNote.length > 0) {
          Text(this.retryNote)
            .fontSize(12)
            .fontColor($r('app.color.notice_warning'))
            .width('100%')
        }
        Button(this.status === STATUS_CONNECTING ? '连接中…' : '连接')
          .width('100%')
          .height(48)
          .enabled(this.status !== STATUS_CONNECTING)
          .backgroundColor($r('app.color.primary_action'))
          .fontColor($r('app.color.on_primary_action'))
          .scale({ x: this.connectPressed ? 0.96 : 1, y: this.connectPressed ? 0.96 : 1 })
          .animation({ curve: curves.responsiveSpringMotion(0.25, 0.7) })
          .onTouch((event: TouchEvent): void => {
            if (event.type === TouchType.Down) {
              this.connectPressed = true;
            } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
              this.connectPressed = false;
            }
          })
          .onClick((): void => {
            Haptics.soft();
            this.manualConnect();
          })
        Text('桌面端运行 orca pair 获取链接；手机需能访问该主机地址。链接保存在本机，下次启动自动重连。')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .lineHeight(16)
      }
      .width('100%')
      .padding(20)
      .borderRadius(26)
      .backgroundBlurStyle(GLASS_BLUR)
      .systemMaterial(glassSurface())
      .border({ width: 1, color: $r('app.color.card_border') })
      .shadow({ radius: 30, color: $r('app.color.shadow'), offsetY: 14 })
      }
      .width('100%')
      .padding({ left: 22, right: 22 })
      .justifyContent(FlexAlign.Center)
    }
    .width('100%')
    .height('100%')
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  /**
   * 高斯波浪 Dock：离激活项越近抬得越高，衰减按 exp(-d²/2σ²)，σ=1.15。
   * 相邻项只抬一点，隔两项以上几乎不动——这样滑动切换时整条 bar 有起伏但不散架。
   */
  private dockLift(index: number): number {
    const d = index - this.activeTab;
    return Math.exp(-(d * d) / (2 * 1.15 * 1.15));
  }

  /** Floating bar item: filled symbol + ink label when active, with a short spring pop. */
  @Builder
  tabItem(index: number, label: string, icon: Resource, activeIcon: Resource) {
    Column({ space: 2 }) {
      SymbolGlyph(this.activeTab === index ? activeIcon : icon)
        .fontSize(20)
        .fontColor([this.activeTab === index ? $r('app.color.ink') : $r('app.color.muted')])
      Text(label)
        .fontSize(9)
        .fontWeight(this.activeTab === index ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.activeTab === index
          ? $r('app.color.ink') : $r('app.color.muted'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .height(46)
    .justifyContent(FlexAlign.Center)
    .borderRadius(23)
    // 激活态是浅色胶囊 + 细边：和玻璃面一致，不是一颗近黑实心圆。
    .backgroundColor(this.activeTab === index ? $r('app.color.tab_selected') : Color.Transparent)
    .border({ width: 1, color: this.activeTab === index ? $r('app.color.card_border') : Color.Transparent })
    .scale({
      x: 1 + 0.06 * this.dockLift(index),
      y: 1 + 0.06 * this.dockLift(index)
    })
    // 邻居被抬起来一点点，越远越平；translateY 让波浪是「顶上去」而不是「放大」
    .translate({ y: -3.2 * this.dockLift(index) })
    .animation({ curve: SPRING_SOFT })
  }

  @Builder
  tabsView() {
    HdsTabs({ barPosition: BarPosition.End }) {
      TabContent() {
        OverviewTab({
          topInset: this.topInset(),
          bots: this.bots,
          rows: this.rows,
          refreshing: this.refreshing,
          onRefresh: (): void => { this.doRefresh(); },
          onSettings: (): void => { this.openSettings(); },
          onOpenBot: (bot: BotRow): void => { this.openBot(bot); },
          onOpenSession: (ref: SessionRef): void => { this.openSession(ref); },
          onOpenWorkspace: (row: WorkspaceRow): void => { this.openWorkspace(row); },
          onNewWorkspace: (): void => {
            Haptics.soft();
            this.showCreate = true;
          },
          onOpenTasks: (): void => { this.openTasks(); },
          onOpenHistory: (): void => { this.openHistory(); },
          onScrollY: (offset: number): void => { this.drift = offset; }
        })
      }
      .tabBar(this.tabItem(0, '总览', $r('sys.symbol.house'), $r('sys.symbol.house_fill')))
      TabContent() {
        BotsTab({
          topInset: this.topInset(),
          bots: this.bots,
          service: this.service,
          refreshing: this.refreshing,
          onRefresh: (): void => { this.doRefresh(); },
          onSettings: (): void => { this.openSettings(); },
          onNewBot: (): void => {
            Haptics.soft();
            this.openNewBot();
          },
          onOpenBot: (bot: BotRow): void => { this.openBot(bot); },
          onScrollY: (offset: number): void => { this.drift = offset; }
        })
      }
      .tabBar(this.tabItem(1, '机器人', $r('sys.symbol.person_2'), $r('sys.symbol.person_2_fill')))
      TabContent() {
        SessionsTab({
          topInset: this.topInset(),
          rows: this.rows,
          refreshing: this.refreshing,
          onRefresh: (): void => { this.doRefresh(); },
          onSettings: (): void => { this.openSettings(); },
          onOpenSession: (ref: SessionRef): void => { this.openSession(ref); },
          onScrollY: (offset: number): void => { this.drift = offset; }
        })
      }
      .tabBar(this.tabItem(2, '会话', $r('sys.symbol.text_bubble_left_2'), $r('sys.symbol.text_bubble_left_2')))
      TabContent() {
        WorkspacesTab({
          topInset: this.topInset(),
          rows: this.rows,
          refreshing: this.refreshing,
          onRefresh: (): void => { this.doRefresh(); },
          onSettings: (): void => { this.openSettings(); },
          onOpenWorkspace: (row: WorkspaceRow): void => { this.openWorkspace(row); },
          onTogglePin: (row: WorkspaceRow): void => { this.setFlags(row, undefined, !row.isPinned); },
          onToggleRead: (row: WorkspaceRow): void => { this.setFlags(row, !row.unread, undefined); },
          onScrollY: (offset: number): void => { this.drift = offset; }
        })
      }
      .tabBar(this.tabItem(3, '工作区', $r('sys.symbol.folder'), $r('sys.symbol.folder_fill')))
      TabContent() {
        AutomationsPage({
          service: this.service,
          hostId: '',
          embedded: true,
          onBack: (): void => {}
        })
      }
      .tabBar(this.tabItem(4, '自动化', $r('sys.symbol.calendar_badge_clock'),
        $r('sys.symbol.calendar_badge_clock')))
      TabContent() {
        UsageTab({
          service: this.service,
          topInset: this.topInset()
        })
      }
      .tabBar(this.tabItem(5, '使用情况', $r('sys.symbol.gauge_with_dots_needle_33percent'),
        $r('sys.symbol.gauge_with_dots_needle_33percent')))
    }
    .vertical(false)
    .barOverlap(true)
    .barBackgroundColor(Color.Transparent)
    .barFloatingStyle({
      barBottomMargin: 28,
      adaptToHandedness: true,
      systemMaterialEffect: GLASS_MATERIAL
    })
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    .safeAreaPadding({ bottom: 0 })
    .onChange((index: number): void => {
      this.activeTab = index;
    })
    .width('100%')
    .height('100%')
  }

  @Builder
  createSheet() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#55000000')
        .onClick((): void => { this.showCreate = false; })
      Column({ space: 12 }) {
        Text('新建工作区')
          .fontSize(19)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .width('100%')
        Text('选择仓库')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
        if (this.repos.length === 0) {
          Text('桌面端没有可用仓库').fontSize(12).fontColor($r('app.color.faint')).width('100%')
        }
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.repos, (repo: RepoInfo, index: number): void => {
            Button(repo.name)
              .height(34)
              .padding({ left: 12, right: 12 })
              .fontSize(12)
              .fontColor(index === this.repoIndex ? $r('app.color.on_primary_action') : $r('app.color.ink'))
              .backgroundColor(index === this.repoIndex ? $r('app.color.primary_action') : $r('app.color.subtle'))
              .borderRadius(17)
              .margin({ right: 8, bottom: 8 })
              .onClick((): void => { this.repoIndex = index; })
          }, (repo: RepoInfo): string => repo.id)
        }
        .width('100%')
        .margin({ bottom: 4 })
        TextInput({ text: this.newName, placeholder: '工作区名称（留空则自动生成）' })
          .width('100%')
          .height(46)
          .fontSize(13)
          .borderRadius(23)
          .backgroundColor($r('app.color.subtle'))
          .padding({ left: 16, right: 16 })
          .onChange((value: string): void => {
            this.newName = value;
          })
        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(44)
            .fontSize(14)
            .fontColor($r('app.color.ink'))
            .backgroundColor(Color.Transparent)
            .border({ width: 1, color: $r('app.color.card_border') })
            .borderRadius(22)
            .onClick((): void => { this.showCreate = false; })
          Button(this.creating ? '创建中…' : '创建')
            .layoutWeight(1)
            .height(44)
            .fontSize(14)
            .enabled(!this.creating && this.repos.length > 0)
            .backgroundColor($r('app.color.primary_action'))
            .fontColor($r('app.color.on_primary_action'))
            .borderRadius(22)
            .onClick((): void => { this.createWorkspace(); })
        }
        .width('100%')
      }
      .width('88%')
      .padding(20)
      .borderRadius(28)
      .backgroundBlurStyle(GLASS_BLUR)
      .systemMaterial(glassSurface())
      .border({ width: 1, color: $r('app.color.card_border') })
      .shadow({ radius: 40, color: $r('app.color.shadow'), offsetY: 18 })
    }
    .width('100%')
    .height('100%')
  }

  build() {
    HdsNavigation(this.paths) {
      Stack() {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.canvas'))
        // 底纹和点阵合成一层，给透镜当「玻璃下面那层」抓。
        Stack() {
          OrcaBackdrop()
          // 首页点阵：叠在底纹之上、卡片之下，跟着滚动起伏；透明度压到 0.25 只做气氛。
          if (this.status === STATUS_CONNECTED || this.rows.length > 0) {
            DotField({ gap: 34, frameMs: 33, drift: this.drift, alphaBase: 0.25 })
              .width('100%')
              .height('100%')
              .hitTestBehavior(HitTestMode.Transparent)
          }
        }
        .width('100%')
        .height('100%')
        .id(BACKDROP_ID)
        if (this.restoring) {
          LoadingProgress()
            .width(40)
            .height(40)
            .color($r('app.color.ink'))
        } else if (this.status === STATUS_CONNECTED || this.rows.length > 0) {
          this.tabsView()
        } else {
          this.pairView()
        }
        if (this.showCreate) {
          this.createSheet()
        }
      }
      .width('100%')
      .height('100%')
    }
    .navDestination(this.destination)
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .hideBackButton(true)
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
  }
}