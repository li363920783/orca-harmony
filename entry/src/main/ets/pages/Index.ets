import { common } from '@kit.AbilityKit';
import { curves, promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { scanPairingLink } from '../orca/platform/scanPairing';
import { parsePairingInput } from '../orca/protocol/pairing';
import { HdsNavigation, hdsMaterial, HdsTabs, HdsTabsController, SystemMaterialParams } from '@kit.UIDesignKit';
import { AgentSession, BotGroupRow, BotRow, BotsSnapshot, ConnectResult, ConnectionService, LinkStatus, RepoInfo, TerminalInfo, WorkspaceRow } from '../orca/app/ConnectionService';
import { SessionRef, SessionTab, projectLabel } from '../orca/app/WorkspaceModels';
import { openBotChat } from '../orca/app/botApi';
import { startNotifications, stopNotifications, takeNotificationTap, NotificationTap } from '../orca/app/notificationApi';
import { OfferStore } from '../orca/platform/OfferStore';
import { Haptics } from '../orca/platform/Haptics';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, OrcaBackdrop, SPRING_SOFT, BACKDROP_ID, CHAT_BACKDROP_ID } from '../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { TopProgressBar } from '../orca/ui/TopProgressBar';
import { setKeepScreenOn } from '../orca/platform/KeepScreen';
import { WorkspaceDetail } from './WorkspaceDetail';
import { TerminalPage } from './TerminalPage';
import { ChatPage } from './ChatPage';
import { FilesPage } from './FilesPage';
import { SourceControlPage } from './source-control/SourceControlPage';
import { FilePreviewPage } from './FilePreviewPage';
import { DecodeText } from './optics/DecodeText';
import { DotField } from './optics/DotField';
import { SettingsPage } from './SettingsPage';
import { AddLinkResult } from './SettingsPage';
import { loadAppearance } from './AppearancePrefs';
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
import { BotItemDetailPage } from './bots/BotItemDetailPage';
import { BotItemInfo, commentBotItem, isOpenStatus } from '../orca/app/botItemsApi';
import { HOME_ITEMS_LIMIT, HomeItemRow, homeReplyText, rankHomeItems, mergeBotHomeItems } from '../orca/app/homeItems';
import { homeRowFromItem, readBotHomeItems, readHomeItems, toBotItem } from '../orca/app/homeItemsApi';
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
import { AgentHistoryPage } from './history/AgentHistoryPage';
import { readAutomations } from '../orca/app/automationApi';
import { hostErrorText } from '../orca/app/hostErrors';
import { clearHomeCache, HomeSnapshot, readHomeSnapshot, writeHomeSnapshot } from '../orca/app/homeSnapshotCache';
import { clearChatCache, migrateLegacyChatCache } from '../orca/app/chatSnapshotCache';
import { DemoFlags, loadDemoFlags, saveDemoMode, saveGuideSeen } from '../orca/platform/DemoStore';
import {
  buildDemoBots, buildDemoItems, buildDemoRepos, buildDemoRows, DEMO_AUTOMATION_LINES, DEMO_HISTORY_LINES,
  DEMO_MCP_LINES, DEMO_TASKS_LINES, DEMO_USAGE_LINES
} from '../orca/app/demoData';
import { GuidePage } from './GuidePage';
import { DemoChatPage } from './DemoChatPage';
import { DemoWorkspacePage } from './DemoWorkspacePage';
import { DemoPlaceholderPage } from './DemoPlaceholderPage';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

const STATUS_IDLE: number = 0;
const STATUS_CONNECTING: number = 1;
const STATUS_CONNECTED: number = 2;
const STATUS_ERROR: number = 3;

/** Bounded exponential retry ladder: first failure waits 600ms, final wait 4.8s. */
const RETRY_DELAYS: number[] = [0, 600, 1200, 2400, 4800];
/** Home polls the host while it is the visible screen, so a badge answered elsewhere still clears. */
const HOME_POLL_MS: number = 15000;
/** Todos are refreshed on their own shorter timer, decoupled from the full workspace refresh. */
const HOME_ITEMS_POLL_MS: number = 4000;
/** Bots/overview live work changes fast; a 4s light poll keeps rows, previews and statuses current. */
const BOTS_POLL_MS: number = 4000;

function twoDigits(value: number): string {
  return value < 10 ? '0' + value : '' + value;
}

/** HH:mm:ss for the header's 已刷新/缓存数据 label. */
function syncClock(at: number): string {
  const date = new Date(at);
  return twoDigits(date.getHours()) + ':' + twoDigits(date.getMinutes()) + ':'
    + twoDigits(date.getSeconds());
}

/** Cheap change checks so a poll that returns the same snapshot does not rebuild the feed. */
function sameAgentRows(a: AgentSession[], b: AgentSession[]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    const x = a[i];
    const y = b[i];
    if (x.paneKey !== y.paneKey || x.parentPaneKey !== y.parentPaneKey
      || x.state !== y.state || x.updatedAt !== y.updatedAt
      || x.toolName !== y.toolName || x.toolInput !== y.toolInput
      || x.lastAssistantMessage !== y.lastAssistantMessage
      || x.conversationName !== y.conversationName || x.taskTitle !== y.taskTitle
      || x.agentType !== y.agentType || x.agent !== y.agent || x.structured !== y.structured
      || x.mainAgentState !== y.mainAgentState || x.childCount !== y.childCount) {
      return false;
    }
  }
  return true;
}

function sameWorkspaceRows(a: WorkspaceRow[], b: WorkspaceRow[]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    const x = a[i];
    const y = b[i];
    if (x.id !== y.id || x.hostId !== y.hostId || x.hostLabel !== y.hostLabel
      || x.repo !== y.repo || x.branch !== y.branch || x.path !== y.path
      || x.displayName !== y.displayName || x.bot !== y.bot
      || x.status !== y.status || x.sidebarStatus !== y.sidebarStatus
      || x.isActive !== y.isActive || x.unread !== y.unread || x.isPinned !== y.isPinned
      || x.isArchived !== y.isArchived || x.lastActivityAt !== y.lastActivityAt
      || x.preview !== y.preview || x.comment !== y.comment
      || x.liveTerminalCount !== y.liveTerminalCount
      || !sameAgentRows(x.agents, y.agents)) {
      return false;
    }
  }
  return true;
}

function sameBotRows(a: BotRow[], b: BotRow[]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    const x = a[i];
    const y = b[i];
    if (x.id !== y.id || x.hostId !== y.hostId || x.hostLabel !== y.hostLabel
      || x.name !== y.name || x.agent !== y.agent || x.avatar !== y.avatar
      || x.avatarColor !== y.avatarColor || x.paused !== y.paused
      || x.folder !== y.folder || x.homeId !== y.homeId || x.chatSessionId !== y.chatSessionId
      || x.specialty !== y.specialty || x.needsYou !== y.needsYou || x.needsYouNew !== y.needsYouNew
      || x.lastActivityAt !== y.lastActivityAt || x.preview !== y.preview
      || x.status !== y.status || x.sidebarOrder !== y.sidebarOrder
      || x.pngLoaded !== y.pngLoaded) {
      return false;
    }
  }
  return true;
}

function sameBotGroups(a: BotGroupRow[], b: BotGroupRow[]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    const x = a[i];
    const y = b[i];
    if (x.id !== y.id || x.hostId !== y.hostId || x.hostLabel !== y.hostLabel
      || x.name !== y.name || x.revision !== y.revision || x.sidebarOrder !== y.sidebarOrder
      || x.latestAuthor !== y.latestAuthor || x.latestText !== y.latestText
      || x.latestAt !== y.latestAt || x.needsYou !== y.needsYou
      || x.needsYouNew !== y.needsYouNew
      || x.memberBotIds.length !== y.memberBotIds.length
      || x.remoteMemberCount !== y.remoteMemberCount) {
      return false;
    }
    for (let j = 0; j < x.memberBotIds.length; j++) {
      if (x.memberBotIds[j] !== y.memberBotIds[j]) {
        return false;
      }
    }
  }
  return true;
}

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
  /** Local sample mode for app-market review: no socket, no real storage writes. */
  @Local demoMode: boolean = false;
  /** Full-screen onboarding guide overlay, above navigation destinations. */
  @Local showGuide: boolean = false;
  @Local demoTitle: string = '';
  @Local demoSubtitle: string = '';
  @Local demoLines: string[] = [];
  @Local demoNote: string = '';
  /** True when the guide was opened before pairing: 开始体验 enters demo, 跳过 stays on pairing. */
  private guideFirstRun: boolean = false;
  @Local errorText: string = '';
  @Local retryNote: string = '';
  /** Visible, retryable banner for a manual refresh/write refresh that could not complete. */
  @Local refreshError: string = '';
  /** Incremented when the dock switches tabs, so embedded tabs re-read on return. */
  @Local tabRefreshTick: number = 0;
  /** Whether the embedded Automations tab has an editor/detail layer over its list. */
  @Local embeddedAutoOverlay: boolean = false;
  @Local embeddedAutoBackTick: number = 0;
  /** Same overlay state for the pushed `automations` route, kept separate from the tab. */
  @Local routeAutoOverlay: boolean = false;
  @Local routeAutoBackTick: number = 0;
  @Local runtimeId: string = '';
  @Local endpoint: string = '';
  @Local rows: WorkspaceRow[] = [];
  @Local bots: BotRow[] = [];
  /** Shared bot rooms across every connected computer; tap opens one on its host. */
  @Local groups: BotGroupRow[] = [];
  /** Automation rows on the paired desktop, for the settings entry's visibility. */
  @Local automationCount: number = 0;
  @Local repos: RepoInfo[] = [];
  @Local connectPressed: boolean = false;
  /** System scan UI is open; blocks a second scan tap and the connect button. */
  @Local scanning: boolean = false;
  @Local activeTab: number = 0;
  /** Lets the 待你处理 number on 总览 jump to the bot list it counts. */
  private tabsController: HdsTabsController = new HdsTabsController();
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
  /** Home todos across bots, shown directly on the overview tab. */
  @Local homeItems: HomeItemRow[] = [];
  @Local homeItemsTotal: number = 0;
  @Local homeItemsLoading: boolean = true;
  @Local homeItemsError: string = '';
  @Local replyingUid: string = '';
  @Local selectedHomeItem: BotItemInfo = new BotItemInfo();
  @Local selectedHomeBot: BotRow = new BotRow();
  /** Which bot sub-page `bot-page` shows: identity | permissions | who-can-ask | … */
  @Local botPage: string = '';
  @Local botRoomId: string = '';
  @Local botRoomName: string = '';
  /** The computer the open room lives on; a tapped notification opens a room without a selected bot. */
  @Local botRoomHost: string = '';
  @Local detailSessions: AgentSession[] = [];
  @Local detailTerminals: TerminalInfo[] = [];
  @Local detailLoading: boolean = false;
  @Local detailError: string = '';
  @Local selectedTerminal: TerminalInfo = new TerminalInfo();
  /** Which computer the open chat/terminal lives on; empty means the paired desktop. */
  @Local chatHost: string = '';
  /** Workspace behind the chat page's tab strip; empty hides the strip. */
  @Local chatWorktreeId: string = '';
  /** Project name or directory basename shown in the chat header; empty hides it. */
  @Local chatProject: string = '';
  /** Text the chat page opens with in its box; empty is no draft. */
  @Local chatDraft: string = '';
  @Local terminalHost: string = '';
  @Local selectedChat: AgentSession = new AgentSession();
  @Local previewWorktreeId: string = '';
  @Local previewHostId: string = '';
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
  /** One connect at a time: a silent rebind no longer parks `status` on CONNECTING. */
  private connecting: boolean = false;
  /** A manual retry/drop arrived while connecting: interrupt the backoff and dial again. */
  private connectEpoch: number = 0;
  private connectQueued: boolean = false;
  private connectQueuedSilent: boolean = false;
  private connectQueuedLinks: string[] = [];
  private deletingSelected: boolean = false;
  /** Wakes a Settings "add link" request waiting for the connect already in flight. */
  private connectWaiter: (() => void) | undefined = undefined;
  private foregroundHandler: () => void = (): void => {};
  private tapHandler: () => void = (): void => {};
  /** A silent rebind is in flight: the pill says the link is being re-dialed, not that it hung. */
  @Local rebinding: boolean = false;
  /** Last time fresh host data landed (connect/refresh), shown as 已刷新 HH:mm:ss. */
  @Local freshAt: number = 0;
  /** Snapshot write time while offline/reconnecting, shown as 缓存数据 HH:mm:ss. */
  @Local cachedAt: number = 0;
  private refreshInFlight: boolean = false;
  private refreshQueued: boolean = false;
  private pollTimer: number = -1;
  private homeItemsTimer: number = -1;
  private botsTimer: number = -1;
  /** Last tab index reported by HdsTabs onChange (after the switch animation settles). */
  private settledTab: number = 0;
  private tabClickAt: number = 0;
  private lastAutoRefreshAt: number = 0;
  /** Debounces home-visible reloads so a pop firing didShow + popHome only refreshes once. */
  private homeVisibleAt: number = 0;
  /** Guards the todo fetch against overlap; writes bump `homeItemsEpoch` to drop stale answers. */
  private homeItemsInFlight: boolean = false;
  private homeItemsQueued: boolean = false;
  private homeItemsEpoch: number = 0;
  /** Page start, for the cold-start timing log. */
  private appearedAt: number = 0;

  aboutToAppear(): void {
    this.appearedAt = Date.now();
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.context = ctx;
    this.store = new OfferStore(ctx);
    // Apply the saved colour mode and text scale before any page paints, not only in Settings.
    loadAppearance(ctx);
    this.service.resumeStore = this.store;
    this.service.installationStore = this.store;
    this.service.onDrop = (): void => { this.handleDrop(); };
    this.foregroundHandler = (): void => { this.handleForeground(); };
    ctx.eventHub.on('orca.foreground', this.foregroundHandler);
    // A tapped notification while the app is up lands here; a cold-start tap is read after connect.
    this.tapHandler = (): void => { this.openPendingTap(); };
    ctx.eventHub.on('orca.notificationTap', this.tapHandler);
    this.installHomeReturnRefresh();
    this.restore();
  }

  /**
   * Returning to the home tabs — header back arrow, system back gesture, or a pop from any
   * destination — must land on fresh counts instead of waiting for the 4s poll.
   */
  private installHomeReturnRefresh(): void {
    this.paths.setInterception({
      didShow: (from: NavDestinationContext | NavBar, to: NavDestinationContext | NavBar,
        operation: NavigationOperation, isAnimated: boolean): void => {
        if (typeof to === 'string' && to === 'navBar') {
          this.onHomeRouteShown();
        }
      }
    });
  }

  private onHomeRouteShown(): void {
    if (this.demoMode) {
      return;
    }
    this.refreshHomeAfterReturn();
  }

  /** Page re-shown (app foreground resume or returning to the tabs): re-read home data. */
  onPageShow(): void {
    if (this.demoMode || this.status !== STATUS_CONNECTED) {
      return;
    }
    this.refreshHomeAfterReturn();
  }

  /** Restart the home timers after a background pause without stacking a second interval. */
  private ensureHomeTimers(): void {
    this.startHomePoll();
    this.startHomeItemsPoll();
    this.startHomeBotsPoll();
  }

  /** Backgrounding may leave interval ids alive with their callbacks suspended; rebuild them. */
  private restartHomeTimers(): void {
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
    if (this.homeItemsTimer !== -1) {
      clearInterval(this.homeItemsTimer);
      this.homeItemsTimer = -1;
    }
    if (this.botsTimer !== -1) {
      clearInterval(this.botsTimer);
      this.botsTimer = -1;
    }
    this.ensureHomeTimers();
  }

  /**
   * Tries once as the destination closes, then once after the pop settles. The quiet-refresh
   * throttle skips the retry when the first attempt already fired.
   */
  private refreshHomeAfterReturn(): void {
    this.ensureHomeTimers();
    const now = Date.now();
    if (this.activeTab >= 3 && now - this.homeVisibleAt >= 500) {
      this.homeVisibleAt = now;
      this.tabRefreshTick++;
    }
    this.lastAutoRefreshAt = 0;
    this.refreshHome(true);
    setTimeout((): void => {
      if (Date.now() - this.lastAutoRefreshAt >= 1500) {
        this.lastAutoRefreshAt = 0;
        this.refreshHome(true);
      }
    }, 180);
  }

  /** System back: dismiss an automation editor/detail before leaving the app or tab. */
  onBackPress(): boolean {
    if (this.paths.size() === 0 && this.activeTab === 4 && !this.showGuide
      && this.embeddedAutoOverlay) {
      this.embeddedAutoBackTick++;
      return true;
    }
    return false;
  }

  aboutToDisappear(): void {
    this.wantConnection = false;
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
    if (this.homeItemsTimer !== -1) {
      clearInterval(this.homeItemsTimer);
      this.homeItemsTimer = -1;
    }
    if (this.botsTimer !== -1) {
      clearInterval(this.botsTimer);
      this.botsTimer = -1;
    }
    setKeepScreenOn(false);
    stopNotifications(this.service);
    if (this.context !== undefined) {
      this.context.eventHub.off('orca.foreground', this.foregroundHandler);
      this.context.eventHub.off('orca.notificationTap', this.tapHandler);
    }
    this.service.close();
  }

  private async restore(): Promise<void> {
    const startedAt = Date.now();
    const restoreAt = Date.now();
    let saved: string[] = [];
    if (this.context !== undefined) {
      await migrateLegacyChatCache(this.context);
    }
    if (this.store !== undefined) {
      saved = await this.store.loadAll();
    }
    let flags: DemoFlags = new DemoFlags();
    if (this.context !== undefined) {
      flags = await loadDemoFlags(this.context);
    }
    hilog.info(DOMAIN, TAG, 'timing restore store_ms=%{public}d links=%{public}d',
      Date.now() - restoreAt, saved.length);
    if (saved.length === 0) {
      if (this.context !== undefined && !flags.guideSeen) {
        // First unpaired launch: onboarding guide comes before anything else.
        this.guideFirstRun = true;
        this.showGuide = true;
        this.restoring = false;
        hilog.info(DOMAIN, TAG, 'restore: first unpaired launch, showing guide');
        return;
      }
      if (flags.demoMode) {
        this.enterDemo(false);
        hilog.info(DOMAIN, TAG, 'restore: entering demo mode from saved flag');
        return;
      }
      this.restoring = false;
      return;
    }
    // A real pairing always wins over any leftover demo flag.
    if (flags.demoMode && this.context !== undefined) {
      saveDemoMode(this.context, false);
    }
    if (saved.length > 0 && this.context !== undefined) {
      const cached = await readHomeSnapshot(this.context, saved);
      if (cached !== null) {
        this.input = saved[0];
        this.savedLinks = saved;
        this.wantConnection = true;
        this.applyHomeSnapshot(cached);
        this.freshAt = 0;
        this.cachedAt = cached.savedAt > 0 ? cached.savedAt : Date.now();
        this.status = STATUS_CONNECTING;
        this.retryNote = '已显示上次内容，正在后台连接…';
        this.restoring = false;
        hilog.info(DOMAIN, TAG, 'restore cache hit rows=%{public}d in %{public}dms',
          this.rows.length, Date.now() - startedAt);
        hilog.info(DOMAIN, TAG, 'sync state=cached at=%{public}d source=restore_cache',
          this.cachedAt);
        // Background connect: the home snapshot is already usable (read-only until connected).
        this.connectWithRetry(saved);
        return;
      }
    }
    if (saved.length === 0) {
      this.restoring = false;
      return;
    }
    // Hold the loading state across the whole first connect: a paired phone must never be sent
    // back to the pairing page just because the dial is still in flight. The page only falls
    // through to pairView when every retry has failed (status becomes STATUS_ERROR).
    this.savedLinks = saved;
    this.wantConnection = true;
    await this.connectWithRetry(saved);
    if (this.status !== STATUS_CONNECTED && saved.length > 0) {
      // Every retry failed: the pairing page comes back, with the last link pre-filled so the
      // 连接 button is one tap instead of a re-paste.
      this.input = saved[0];
    }
    this.restoring = false;
    hilog.info(DOMAIN, TAG, 'timing restore done total_ms=%{public}d since_page_ms=%{public}d status=%{public}d',
      Date.now() - restoreAt, Date.now() - this.appearedAt, this.status);
  }

  private applyHomeSnapshot(snapshot: HomeSnapshot): void {
    this.runtimeId = snapshot.runtimeId;
    this.endpoint = snapshot.endpoint;
    this.rows = snapshot.rows;
    this.repos = snapshot.repos;
    this.bots = this.mergeBotFacts(snapshot.bots);
    this.groups = snapshot.bots.groups !== undefined ? snapshot.bots.groups : [];
  }

  private saveHomeCache(): void {
    if (this.demoMode || this.context === undefined || this.savedLinks.length === 0) {
      return;
    }
    const bots = new BotsSnapshot();
    bots.bots = this.bots.slice();
    bots.groups = this.groups.slice();
    writeHomeSnapshot(this.context, this.savedLinks, this.service.installationFingerprint(),
      this.runtimeId, this.endpoint, this.rows.slice(), this.repos.slice(), bots)
      .then((): void => {}, (): void => {});
  }

  /** Enter local demo mode: fictional rows/bots, no socket, never written to the home cache. */
  private enterDemo(persist: boolean = true): void {
    this.wantConnection = false;
    this.homeItemsEpoch++;
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
    if (this.homeItemsTimer !== -1) {
      clearInterval(this.homeItemsTimer);
      this.homeItemsTimer = -1;
    }
    if (this.botsTimer !== -1) {
      clearInterval(this.botsTimer);
      this.botsTimer = -1;
    }
    stopNotifications(this.service);
    this.service.close();
    this.demoMode = true;
    if (persist && this.context !== undefined) {
      saveDemoMode(this.context, true);
      saveGuideSeen(this.context, true);
    }
    const now = Date.now();
    this.rows = buildDemoRows(now);
    this.repos = buildDemoRepos();
    this.bots = buildDemoBots(now);
    this.groups = [];
    this.homeItems = rankHomeItems(buildDemoItems(now), now, HOME_ITEMS_LIMIT);
    this.homeItemsTotal = this.homeItems.length;
    this.homeItemsLoading = false;
    this.homeItemsError = '';
    this.replyingUid = '';
    this.runtimeId = '';
    this.endpoint = '';
    this.linkStates = [];
    this.errorText = '';
    this.retryNote = '';
    this.status = STATUS_IDLE;
    this.rebinding = false;
    this.refreshing = false;
    this.creating = false;
    this.showCreate = false;
    this.showGuide = false;
    this.paths.clear();
    this.activeTab = 0;
    this.settledTab = 0;
    this.drift = 0;
    this.restoring = false;
    this.detailLoading = false;
    this.automationCount = 0;
    hilog.info(DOMAIN, TAG, 'demo mode entered rows=%{public}d bots=%{public}d',
      this.rows.length, this.bots.length);
  }

  /** Leave demo: clear every sample row and return to pairing (or reconnect a real pairing). */
  private async exitDemo(): Promise<void> {
    this.demoMode = false;
    this.homeItemsEpoch++;
    if (this.context !== undefined) {
      await saveDemoMode(this.context, false);
    }
    this.rows = [];
    this.bots = [];
    this.groups = [];
    this.repos = [];
    this.homeItems = [];
    this.homeItemsTotal = 0;
    this.homeItemsLoading = true;
    this.homeItemsError = '';
    this.replyingUid = '';
    this.runtimeId = '';
    this.endpoint = '';
    this.linkStates = [];
    this.errorText = '';
    this.retryNote = '';
    this.status = STATUS_IDLE;
    this.showGuide = false;
    this.showCreate = false;
    this.paths.clear();
    this.activeTab = 0;
    this.settledTab = 0;
    this.drift = 0;
    this.detailLoading = false;
    this.restoring = true;
    hilog.info(DOMAIN, TAG, 'demo mode exited');
    await this.restore();
  }

  /** Guide finished: first-run enters demo; a replay closes back to where it was opened. */
  private finishGuide(): void {
    this.showGuide = false;
    if (this.context !== undefined) {
      saveGuideSeen(this.context, true);
    }
    if (this.guideFirstRun) {
      this.guideFirstRun = false;
      this.enterDemo(true);
    }
  }

  /** Guide skipped: stays on the pairing page (or returns to the screen that opened it). */
  private skipGuide(): void {
    this.showGuide = false;
    if (this.context !== undefined) {
      saveGuideSeen(this.context, true);
    }
    this.guideFirstRun = false;
  }

  private replayGuide(): void {
    this.guideFirstRun = false;
    this.showGuide = true;
  }

  private openGuideFromPair(): void {
    Haptics.soft();
    this.guideFirstRun = true;
    this.showGuide = true;
  }

  private refresher(): void {
    if (this.demoMode) {
      promptAction.showToast({ message: '演示模式使用固定示例数据' });
      return;
    }
    this.doRefresh();
  }

  private openDemoPlaceholder(title: string, subtitle: string, lines: string[], note: string): void {
    this.demoTitle = title;
    this.demoSubtitle = subtitle;
    this.demoLines = lines;
    this.demoNote = note;
    this.paths.pushPath({ name: 'demo-placeholder' });
  }

  private openDemoBotChat(bot: BotRow): void {
    const agent = new AgentSession();
    agent.paneKey = 'demo-bot-pane-' + bot.id;
    agent.sessionId = 'demo-bot-' + bot.id;
    agent.agent = bot.agent;
    agent.agentType = bot.agent;
    agent.state = bot.status.length > 0 ? bot.status : 'done';
    agent.title = bot.name;
    agent.conversationName = bot.name;
    agent.lastAssistantMessage = bot.preview;
    agent.updatedAt = bot.lastActivityAt;
    agent.structured = true;
    const ref = new SessionRef();
    ref.workspaceId = '';
    ref.workspaceName = bot.name;
    ref.repo = '';
    ref.path = '';
    ref.hostId = bot.hostId;
    ref.agent = agent;
    this.openSession(ref);
  }

  /**
   * Bounded backoff; a drop or a cold start both land here.
   *
   * `silent` is the drop path: on this phone the TCP under the socket is torn every ~180 s by the
   * system VPN app retaking its tun, with no WebSocket close frame (`lws reason 75` → `code 0`).
   * That is an expected transport fault, not a user-visible outage, so the rebind runs under the
   * existing CONNECTED state — no status change, no note, no haptic, no timer. Status only leaves
   * CONNECTED if every attempt fails, because then the link really is down.
   *
   * A silent rebind no longer flips `status`, so it cannot rely on STATUS_CONNECTING to keep a
   * second caller (foreground probe, manual retry) from starting a racing connect; this flag does.
   */
  private async connectWithRetry(links: string[], silent: boolean = false): Promise<void> {
    if (this.connecting) {
      // A manual retry or another drop while connecting: stop the old backoff at the next slice
      // and run one fresh pass once the current attempt finishes.
      this.connectQueued = true;
      this.connectQueuedSilent = silent;
      this.connectQueuedLinks = links;
      this.connectEpoch++;
      return;
    }
    this.connecting = true;
    let nextLinks: string[] = links;
    let nextSilent: boolean = silent;
    try {
      while (true) {
        this.connectQueued = false;
        this.connectQueuedSilent = false;
        this.connectQueuedLinks = [];
        await this.runConnect(nextLinks, nextSilent);
        if (!this.connectQueued || !this.wantConnection) {
          break;
        }
        if (this.status === STATUS_CONNECTED && !this.rebinding && this.service.isConnected()) {
          this.connectQueued = false;
          break;
        }
        nextLinks = this.connectQueuedLinks.length > 0 ? this.connectQueuedLinks : this.savedLinks;
        nextSilent = this.connectQueuedSilent;
      }
    } finally {
      this.connecting = false;
      const waiter = this.connectWaiter;
      this.connectWaiter = undefined;
      if (waiter !== undefined) {
        waiter();
      }
    }
  }

  private async runConnect(links: string[], silent: boolean): Promise<void> {
    const epoch = this.connectEpoch;
    this.savedLinks = links;
    let lastError: string = '';
    for (let attempt = 0; attempt < RETRY_DELAYS.length; attempt++) {
      if (!this.wantConnection || this.connectEpoch !== epoch) {
        return;
      }
      if (RETRY_DELAYS[attempt] > 0) {
        if (!silent) {
          this.retryNote = '第 ' + attempt + ' 次连接失败，' + Math.round(RETRY_DELAYS[attempt] / 1000) + ' 秒后自动重试…';
          this.status = STATUS_CONNECTING;
        } else {
          this.retryNote = '连接中断，第 ' + attempt + ' 次自动重连失败，正在重试…';
        }
        const delay = RETRY_DELAYS[attempt];
        let waited = 0;
        while (waited < delay) {
          if (!this.wantConnection || this.connectEpoch !== epoch) {
            return;
          }
          const step = Math.min(100, delay - waited);
          await sleep(step);
          waited += step;
        }
        if (!this.wantConnection || this.connectEpoch !== epoch) {
          return;
        }
      }
      if (!silent) {
        this.status = STATUS_CONNECTING;
      } else {
        this.retryNote = '连接中断，正在重新连接…';
      }
      const attemptStartedAt = Date.now();
      try {
        const result: ConnectResult = await this.service.connect(links,
          (partial: ConnectResult): void => {
            // Primary computer rows/bots/repos land first; relay servers merge when ready.
            this.linkStates = this.service.linkStatuses();
            this.applyResult(partial);
            this.freshAt = Date.now();
            this.cachedAt = 0;
            this.retryNote = '';
            this.rebinding = false;
            this.refreshError = '';
            this.status = STATUS_CONNECTED;
            this.saveHomeCache();
            this.loadHomeItems(true);
            // Pages on the primary can resubscribe now instead of waiting for relays.
            this.service.notifyRestored();
            hilog.info(DOMAIN, TAG, 'connect phase1 applied rows=%{public}d in %{public}dms',
              partial.rows.length, Date.now() - attemptStartedAt);
          });
        const connectMs = Date.now() - attemptStartedAt;
        this.linkStates = this.service.linkStatuses();
        this.applyResult(result);
        this.freshAt = Date.now();
        this.cachedAt = 0;
        this.saveHomeCache();
        this.retryNote = '';
        this.rebinding = false;
        this.refreshError = '';
        this.connectQueued = false;
        this.status = STATUS_CONNECTED;
        hilog.info(DOMAIN, TAG, 'sync state=fresh at=%{public}d source=%{public}s',
          this.freshAt, silent ? 'silent_rebind' : 'connect');
        // The phone is showing live state now; the point of this screen is to be readable at a glance.
        setKeepScreenOn(true);
        // Pages that streamed before the drop re-read their fence and resubscribe.
        this.service.notifyRestored();
        if (!silent) {
          Haptics.success();
        }
        startNotifications(this.service, this.getUIContext().getHostContext() as common.UIAbilityContext);
        // A tap that launched (or woke) the app can only be opened once rows and the link are here.
        this.openPendingTap();
        hilog.info(DOMAIN, TAG, silent ? 'silent rebind: %{public}d workspaces, %{public}d bots'
          : 'render: %{public}d workspaces, %{public}d bots',
          result.rows.length, result.bots.bots.length);
        hilog.info(DOMAIN, TAG, 'timing connect_ms=%{public}d since_page_ms=%{public}d rows=%{public}d bots=%{public}d',
          connectMs, Date.now() - this.appearedAt, result.rows.length, result.bots.bots.length);
        this.ensureHomeTimers();
        this.loadHomeItems(false);
        this.loadAvatars();
        this.loadAutomationCount();
        return;
      } catch (err) {
        lastError = err instanceof Error ? err.message : '连接失败';
        this.linkStates = this.service.linkStatuses();
        hilog.error(DOMAIN, TAG, 'connect attempt %{public}d failed: %{public}s', attempt + 1, lastError);
        this.errorText = hostErrorText(err);
        if (!this.wantConnection || this.connectEpoch !== epoch) {
          return;
        }
      }
    }
    this.status = STATUS_ERROR;
    this.rebinding = false;
    if (this.cachedAt <= 0 && this.freshAt > 0) {
      this.cachedAt = this.freshAt;
    }
    this.retryNote = '多次自动重连失败，请检查桌面端是否在运行';
    // The link really is gone: nothing on this screen is live, so let the system lock again.
    setKeepScreenOn(false);
  }

  private applyResult(result: ConnectResult): void {
    this.runtimeId = result.runtimeId;
    this.endpoint = result.endpoint;
    this.rows = result.rows;
    this.repos = result.repos;
    this.bots = this.mergeBotFacts(result.bots);
    this.groups = result.bots.groups !== undefined ? result.bots.groups : [];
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

  /** Uploaded faces read in parallel, only for rows that need one; one failure keeps the row face-less. */
  private async loadAvatars(): Promise<void> {
    const jobs: Promise<void>[] = [];
    for (let i = 0; i < this.bots.length; i++) {
      const bot = this.bots[i];
      if (bot.avatar.indexOf('upload:') === 0 && !bot.pngLoaded) {
        jobs.push(this.loadAvatar(bot));
      }
    }
    await Promise.all(jobs);
    if (jobs.length > 0) {
      this.bots = this.bots.slice();
    }
  }

  private async loadAvatar(bot: BotRow): Promise<void> {
    try {
      bot.png = await this.service.readBotAvatar(bot.id, bot.hostId);
      bot.pngLoaded = true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'bots.avatar.read failed for %{public}s', bot.id);
    }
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

  /**
   * A socket died. The tear is expected on this platform (VPN app retaking its tun every ~180 s,
   * no close frame), so rebind silently: the UI stays CONNECTED, pages resubscribe off the
   * restore notification, and only a rebound failure escalates to CONNECTING/ERROR.
   */
  private handleDrop(): void {
    if (this.demoMode || !this.wantConnection) {
      return;
    }
    this.dropCount++;
    hilog.warn(DOMAIN, TAG, 'connection dropped, silent rebind (%{public}d)', this.dropCount);
    this.detailLoading = false;
    // The rebind keeps `status` on CONNECTED, so this pill is the only thing saying it is re-dialing.
    this.rebinding = true;
    // The shown data last matched the host at freshAt; that is the cache timestamp while offline.
    if (this.cachedAt <= 0) {
      this.cachedAt = this.freshAt > 0 ? this.freshAt : Date.now();
    }
    this.retryNote = '连接中断，正在重新连接…';
    hilog.info(DOMAIN, TAG, 'sync state=cached at=%{public}d source=rebind', this.cachedAt);
    this.connectWithRetry(this.savedLinks, true);
  }

  /**
   * Back in the foreground: probe the live socket. A link the OS froze while backgrounded is
   * already gone, so reconnect now instead of letting every call time out one by one.
   */
  private handleForeground(): void {
    if (this.demoMode || !this.wantConnection) {
      return;
    }
    this.restartHomeTimers();
    if (this.service.isConnected()) {
      // onBackground released the wake lock; the live screen gets it back.
      setKeepScreenOn(true);
      // Refresh immediately on resume instead of waiting for the liveness probe's reply:
      // the home must not keep a pre-background active list if a frozen socket must rebind.
      this.refreshHomeAfterReturn();
      const probeStartedAt = Date.now();
      this.service.probeNow((): void => {
        hilog.info(DOMAIN, TAG, 'foreground decisive probe ok in %{public}dms',
          Date.now() - probeStartedAt);
        this.refreshHomeAfterReturn();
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

  /**
   * Scan the desktop pairing QR with the system scan UI. The scanned text is the same
   * `orca://pair?code=...` link the desktop copies, so it goes through manualConnect.
   */
  private async scanPairingCode(): Promise<void> {
    if (this.scanning || this.status === STATUS_CONNECTING) {
      return;
    }
    if (this.context === undefined) {
      this.errorText = '无法启动扫码：应用上下文不可用';
      return;
    }
    this.scanning = true;
    this.errorText = '';
    const result = await scanPairingLink(this.context);
    this.scanning = false;
    if (!result.ok) {
      this.errorText = result.message;
      return;
    }
    this.input = result.link;
    await this.manualConnect();
  }

  private async retryNow(): Promise<void> {
    if (this.savedLinks.length === 0) {
      return;
    }
    this.wantConnection = true;
    this.errorText = '';
    this.refreshError = '';
    this.retryNote = '正在重新连接…';
    await this.connectWithRetry(this.savedLinks);
  }

  private retryRefresh(): void {
    Haptics.soft();
    if (!this.service.isConnected() || this.status !== STATUS_CONNECTED) {
      this.retryNow();
      return;
    }
    this.refresher();
  }

  /** Settings' add-box: one more computer, saved with the others and connected in the same fleet. */
  private async addHostLink(link: string): Promise<AddLinkResult> {
    const result = new AddLinkResult();
    const trimmed: string = link.trim();
    if (trimmed.length === 0) {
      result.message = '请先粘贴配对链接';
      return result;
    }
    const offer = parsePairingInput(trimmed);
    if (offer === null) {
      result.message = '不是有效的 Orca 配对链接';
      return result;
    }
    hilog.info(DOMAIN, TAG, 'addHostLink accepted endpoint=%{public}s kind=%{public}s',
      offer.endpoint, offer.relay !== undefined ? 'relay' : 'direct');
    const existed: boolean = this.savedLinks.indexOf(trimmed) >= 0;
    this.wantConnection = true;
    const next: string[] = existed ? this.savedLinks.slice() : this.savedLinks.concat([trimmed]);
    let saveFailed: boolean = false;
    if (!existed && this.store !== undefined) {
      try {
        await this.store.saveAll(next);
      } catch (err) {
        // Keystore failure must not block using the link in this session.
        saveFailed = true;
        hilog.warn(DOMAIN, TAG, 'addHostLink save failed, continuing in memory: %{public}s',
          err instanceof Error ? err.message : 'unknown');
      }
    }
    if (this.connecting) {
      await new Promise<void>((resolve: () => void): void => {
        this.connectWaiter = resolve;
      });
    }
    await this.connectWithRetry(next);
    const index: number = next.indexOf(trimmed);
    const statuses: LinkStatus[] = this.service.linkStatuses();
    let matched: LinkStatus | undefined = undefined;
    for (let i = 0; i < statuses.length; i++) {
      if (statuses[i].index === index) {
        matched = statuses[i];
      }
    }
    if (matched !== undefined && matched.state === 'connected') {
      result.ok = true;
      result.message = (existed ? '已重新连接：' : '已添加并连接：') + matched.label;
    } else if (matched !== undefined && matched.state === 'standby') {
      result.ok = true;
      result.message = '已添加：' + matched.detail;
    } else if (matched !== undefined && matched.state === 'failed') {
      result.ok = false;
      result.message = '已添加，但连接失败：' + this.linkFailureText(matched.detail);
    } else if (this.status === STATUS_ERROR) {
      result.ok = false;
      result.message = '连接失败：' + (this.errorText.length > 0 ? this.errorText : '请检查网络后重试');
    } else {
      result.ok = false;
      result.message = '连接未完成，请稍后重试';
    }
    if (saveFailed) {
      result.message = result.message + '（链接未能保存到本机，重启后需重新配对）';
    }
    return result;
  }

  /** Plain Chinese for the link-level dial failures a user can actually act on. */
  private linkFailureText(detail: string): string {
    if (detail.indexOf('handshake timed out') >= 0) {
      return '握手超时，请检查网络后重试';
    }
    if (detail.indexOf('relay refused') >= 0) {
      return '中转配对凭证被拒绝，请重新扫码配对';
    }
    if (detail.indexOf('device authentication rejected') >= 0) {
      return '配对凭证已失效，请重新扫码配对';
    }
    if (detail.indexOf('socket closed') >= 0 || detail.indexOf('socket error') >= 0 ||
      detail.indexOf('websocket') >= 0) {
      return '无法连接服务器，请检查网络后重试';
    }
    return hostErrorText(new Error(detail));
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
      this.groups = [];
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

  /**
   * Re-read every host. `quiet` skips the spinner and haptic for background refreshes (poll,
   * returning to home, answering a prompt); concurrent quiet calls collapse into one follow-up
   * pass so a refresh that raced a write cannot land stale.
   */
  private async doRefresh(quiet: boolean = false): Promise<void> {
    if (this.demoMode) {
      this.refreshing = false;
      return;
    }
    if (!this.service.isConnected()) {
      this.refreshing = false;
      if (!quiet) {
        this.refreshError = '连接已断开，暂时无法刷新';
        promptAction.showToast({ message: this.refreshError });
      }
      return;
    }
    if (this.refreshInFlight) {
      if (quiet) {
        this.refreshQueued = true;
      } else {
        this.refreshError = '正在刷新，请稍候…';
      }
      return;
    }
    this.refreshInFlight = true;
    if (!quiet) {
      this.refreshing = true;
      this.refreshError = '';
    }
    const startedAt = Date.now();
    try {
      const snapshot = await this.service.refreshAll();
      this.freshAt = Date.now();
      this.cachedAt = 0;
      this.refreshError = '';
      const rowsChanged = !sameWorkspaceRows(this.rows, snapshot.rows);
      if (rowsChanged) {
        this.rows = snapshot.rows;
      }
      const nextBots = this.mergeBotFacts(snapshot.bots);
      const botsChanged = !sameBotRows(this.bots, nextBots);
      if (botsChanged) {
        this.bots = nextBots;
      }
      const nextGroups = snapshot.bots.groups !== undefined ? snapshot.bots.groups : [];
      const groupsChanged = !sameBotGroups(this.groups, nextGroups);
      if (groupsChanged) {
        this.groups = nextGroups;
      }
      if (rowsChanged || botsChanged || groupsChanged) {
        this.saveHomeCache();
      }
      // Todos ride their own cheap call; they must not wait on the full workspace refresh.
      this.loadHomeItems(true);
      if (botsChanged) {
        this.loadAvatars();
      }
      this.loadAutomationCount();
      if (!quiet) {
        Haptics.soft();
      }
      hilog.info(DOMAIN, TAG,
        'timing refresh_ms=%{public}d quiet=%{public}s rows=%{public}d bots=%{public}d rows_changed=%{public}s bots_changed=%{public}s',
        Date.now() - startedAt, quiet ? 'true' : 'false', snapshot.rows.length, snapshot.bots.bots.length,
        rowsChanged ? 'true' : 'false', botsChanged ? 'true' : 'false');
    } catch (err) {
      if (!quiet) {
        this.errorText = '刷新失败';
        this.refreshError = '刷新失败：' + hostErrorText(err);
        promptAction.showToast({ message: this.refreshError });
      }
      hilog.warn(DOMAIN, TAG, 'refresh failed: %{public}s', err instanceof Error ? err.message : 'unknown');
    }
    this.refreshInFlight = false;
    if (!quiet) {
      this.refreshing = false;
    }
    if (this.refreshQueued) {
      this.refreshQueued = false;
      this.doRefresh(true);
    }
  }

  /** Poll only while home is the visible screen; the timer starts once a link is live. */
  private startHomePoll(): void {
    if (this.pollTimer !== -1) {
      return;
    }
    this.pollTimer = setInterval((): void => {
      if (this.wantConnection && this.status === STATUS_CONNECTED && !this.restoring
        && this.paths.size() === 0) {
        this.doRefresh(true);
      }
    }, HOME_POLL_MS);
  }

  /** Todos poll cheaply on their own 4s timer while the overview tab is visible. */
  private startHomeItemsPoll(): void {
    if (this.homeItemsTimer !== -1) {
      return;
    }
    this.homeItemsTimer = setInterval((): void => {
      if (!this.demoMode && this.wantConnection && this.status === STATUS_CONNECTED && !this.restoring
        && this.activeTab === 0 && this.paths.size() === 0) {
        this.loadHomeItems(true);
      }
    }, HOME_ITEMS_POLL_MS);
  }

  /**
   * Short poll for 动态/Bots/智能体 tabs: working/needsYou bots, active agents and previews
   * change fast. Skipped while a refresh is already in flight, so a slow host never stacks
   * overlapping refreshAll calls.
   */
  private startHomeBotsPoll(): void {
    if (this.botsTimer !== -1) {
      return;
    }
    this.botsTimer = setInterval((): void => {
      if (this.demoMode || !this.wantConnection || this.status !== STATUS_CONNECTED || this.restoring
        || this.paths.size() > 0 || this.activeTab > 2) {
        return;
      }
      if (this.refreshInFlight) {
        return;
      }
      hilog.info(DOMAIN, TAG, 'timing bots_poll_tick tab=%{public}d rows=%{public}d bots=%{public}d',
        this.activeTab, this.rows.length, this.bots.length);
      this.doRefresh(true);
    }, BOTS_POLL_MS);
  }

  /**
   * Reads open todos across bots. Independent of `doRefresh`: no worktree/bot ps payload, so it
   * stays fast even when the full home refresh takes seconds. Writes bump the epoch so an answer
   * that started before the write cannot overwrite the optimistic state.
   */
  private async loadHomeItems(quiet: boolean = true): Promise<void> {
    if (this.demoMode) {
      this.homeItems = rankHomeItems(buildDemoItems(Date.now()), Date.now(), HOME_ITEMS_LIMIT);
      this.homeItemsTotal = this.homeItems.length;
      this.homeItemsLoading = false;
      this.homeItemsError = '';
      return;
    }
    if (!this.service.isConnected()) {
      if (!quiet) {
        this.homeItemsLoading = false;
      }
      return;
    }
    if (this.homeItemsInFlight) {
      // A manual refresh waits for one follow-up pass; a 4s quiet tick just skips, so a slow host
      // is not asked for another full todo sweep the instant the previous one finishes.
      if (!quiet) {
        this.homeItemsQueued = true;
      }
      return;
    }
    this.homeItemsInFlight = true;
    if (!quiet) {
      this.homeItemsLoading = true;
    }
    const startedAt = Date.now();
    const epoch = this.homeItemsEpoch;
    try {
      const page = await readHomeItems(this.service, this.bots);
      if (epoch !== this.homeItemsEpoch) {
        hilog.info(DOMAIN, TAG, 'timing home_items_stale ms=%{public}d epoch=%{public}d',
          Date.now() - startedAt, epoch);
        return;
      }
      this.homeItems = page.rows;
      this.homeItemsTotal = page.total;
      this.homeItemsLoading = false;
      this.homeItemsError = page.botsFailed > 0 && page.botsOk === 0 ? '读取待办失败，下拉重试' : '';
      hilog.info(DOMAIN, TAG, 'timing home_items_ui_ms=%{public}d rows=%{public}d total=%{public}d',
        Date.now() - startedAt, page.rows.length, page.total);
    } catch (err) {
      if (epoch === this.homeItemsEpoch) {
        this.homeItemsError = '读取待办失败：' + hostErrorText(err);
        this.homeItemsLoading = false;
      }
      hilog.warn(DOMAIN, TAG, 'home items load failed: %{public}s',
        err instanceof Error ? err.message : 'unknown');
    } finally {
      this.homeItemsInFlight = false;
      this.homeItemsLoading = false;
      if (this.homeItemsQueued) {
        this.homeItemsQueued = false;
        this.loadHomeItems(true);
      }
    }
  }

  private botForRow(row: HomeItemRow): BotRow {
    for (let i = 0; i < this.bots.length; i++) {
      if (this.bots[i].id === row.botId && this.bots[i].hostId === row.hostId) {
        return this.bots[i];
      }
    }
    const bot = new BotRow();
    bot.id = row.botId;
    bot.name = row.botName;
    bot.hostId = row.hostId;
    return bot;
  }

  /** One tap from the home todo row opens its detail page directly. */
  private openHomeItem(row: HomeItemRow): void {
    this.selectedHomeItem = toBotItem(row);
    this.selectedHomeBot = this.botForRow(row);
    Haptics.soft();
    this.paths.pushPath({ name: 'home-item' });
  }

  /** Detail page pushed a local change (reply/status/snooze): update the home list immediately. */
  private applyHomeItemChange(item: BotItemInfo, closed: boolean): void {
    const startedAt = Date.now();
    this.selectedHomeItem = item;
    this.homeItemsEpoch++;
    const now = Date.now();
    const bot = this.selectedHomeBot;
    const remaining: HomeItemRow[] = [];
    let had = false;
    for (let i = 0; i < this.homeItems.length; i++) {
      if (this.homeItems[i].uid === item.uid) {
        had = true;
      } else {
        remaining.push(this.homeItems[i]);
      }
    }
    const stillOpen = !closed && isOpenStatus(item.status) && !(item.snoozedUntil > now);
    if (stillOpen) {
      remaining.push(homeRowFromItem(bot.id, bot.name, bot.hostId, item, false));
    } else if (had && this.homeItemsTotal > 0) {
      this.homeItemsTotal--;
    }
    this.homeItems = rankHomeItems(remaining, now, HOME_ITEMS_LIMIT);
    this.homeItemsLoading = false;
    hilog.info(DOMAIN, TAG, 'timing home_item_apply_ms=%{public}d status=%{public}s closed=%{public}s uid=%{public}s rows=%{public}d',
      Date.now() - startedAt, item.status, closed ? 'true' : 'false', item.uid, this.homeItems.length);
  }

  /** Targeted single-bot todo refresh right after an action; other bots' rows stay put. */
  private async refreshHomeItemsForBot(bot: BotRow): Promise<void> {
    if (this.demoMode || !this.service.isConnected() || bot.id.length === 0) {
      return;
    }
    const startedAt = Date.now();
    const epoch = this.homeItemsEpoch;
    try {
      const rows = await readBotHomeItems(this.service, bot);
      if (epoch !== this.homeItemsEpoch) {
        return;
      }
      this.homeItems = mergeBotHomeItems(this.homeItems, bot.id, rows, Date.now(), HOME_ITEMS_LIMIT);
      hilog.info(DOMAIN, TAG, 'timing home_items_bot_refresh_ms=%{public}d bot=%{public}s rows=%{public}d',
        Date.now() - startedAt, bot.name, rows.length);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'home items bot refresh failed bot=%{public}s err=%{public}s',
        bot.name, String(err));
    }
  }

  /** Inline quick reply from the home row: optimistic local update, then targeted refresh. */
  private async quickReplyFromHome(row: HomeItemRow, decisionIndex: number,
    replyIndex: number): Promise<void> {
    const startedAt = Date.now();
    const text = homeReplyText(row, decisionIndex, replyIndex);
    if (text.length === 0 || this.replyingUid.length > 0) {
      return;
    }
    Haptics.soft();
    if (this.demoMode) {
      this.applyLocalReply(row, text, startedAt, 0);
      return;
    }
    if (!this.service.isConnected()) {
      promptAction.showToast({ message: '连接已断开，请稍后重试' });
      return;
    }
    this.replyingUid = row.uid;
    const writeStartedAt = Date.now();
    try {
      await commentBotItem(this.service, row.hostId, row.uid, text, row.questionId);
      const writeMs = Date.now() - writeStartedAt;
      this.homeItemsEpoch++;
      this.applyLocalReply(row, text, startedAt, writeMs);
      this.replyingUid = '';
      promptAction.showToast({ message: '已回复' });
      this.refreshHomeItemsForBot(this.botForRow(row));
    } catch (err) {
      this.replyingUid = '';
      promptAction.showToast({ message: '发送失败：' + hostErrorText(err) });
      hilog.warn(DOMAIN, TAG, 'home quick reply failed uid=%{public}s err=%{public}s',
        row.uid, err instanceof Error ? err.message : 'unknown');
    }
  }

  private applyLocalReply(row: HomeItemRow, text: string, startedAt: number, writeMs: number): void {
    const uiStartedAt = Date.now();
    const updated = new HomeItemRow();
    updated.uid = row.uid;
    updated.botId = row.botId;
    updated.botName = row.botName;
    updated.hostId = row.hostId;
    updated.number = row.number;
    updated.title = row.title;
    updated.status = row.status === 'needs_you' ? 'working' : row.status;
    updated.waitText = row.waitText;
    updated.description = row.description;
    updated.doneMeans = row.doneMeans;
    updated.closeNote = row.closeNote;
    updated.snoozedUntil = row.snoozedUntil;
    updated.lastActivityAt = Date.now();
    updated.unseen = false;
    updated.summary = '已回复：' + text;
    const next: HomeItemRow[] = [];
    for (let i = 0; i < this.homeItems.length; i++) {
      if (this.homeItems[i].uid !== row.uid) {
        next.push(this.homeItems[i]);
      }
    }
    next.push(updated);
    this.homeItems = rankHomeItems(next, Date.now(), HOME_ITEMS_LIMIT);
    hilog.info(DOMAIN, TAG, 'timing action_ms kind=home_reply write_ms=%{public}d ui_ms=%{public}d total_ms=%{public}d uid=%{public}s',
      writeMs, Date.now() - uiStartedAt, Date.now() - startedAt, row.uid);
  }

  /** Refresh only when home is the visible screen; quiet refreshes are throttled for tab churn. */
  private refreshHome(quiet: boolean = true): void {
    if (this.demoMode) {
      return;
    }
    if (this.status !== STATUS_CONNECTED || this.paths.size() > 0) {
      return;
    }
    const now = Date.now();
    if (quiet && now - this.lastAutoRefreshAt < 1500) {
      return;
    }
    this.lastAutoRefreshAt = now;
    this.doRefresh(quiet);
  }

  /** Every destination's back arrow lands here: pop, and refresh once the home tabs are exposed. */
  private popHome(): void {
    this.paths.pop();
    this.refreshHomeAfterReturn();
  }

  private async openWorkspace(row: WorkspaceRow): Promise<void> {
    this.selected = row;
    this.detailSessions = [];
    this.detailTerminals = [];
    this.detailError = '';
    if (this.demoMode) {
      this.paths.pushPath({ name: 'demo-workspace' });
      return;
    }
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
    Haptics.soft();
    this.paths.pushPath({ name: 'bot' });
  }

  /** Computer card / 工作区 shortcut opens the old Workspaces list as a pushed page. */
  private openWorkspaces(): void {
    Haptics.soft();
    this.paths.pushPath({ name: 'workspaces' });
  }

  private openBotFile(bot: BotRow, relativePath: string, fileName: string): void {
    this.previewWorktreeId = bot.folderWorkspaceId;
    this.previewHostId = bot.hostId;
    this.previewPath = relativePath;
    this.previewName = fileName;
    this.paths.pushPath({ name: 'preview' });
  }

  private openBotPage(page: string): void {
    this.botPage = page;
    this.paths.pushPath({ name: 'bot-page' });
  }

  /** Demo mode never calls the host, so each bot settings route shows a clear sample state. */
  private botPageDemoTitle(): string {
    if (this.botPage === 'items') {
      return '待你处理';
    }
    if (this.botPage === 'activity') {
      return '活动';
    }
    if (this.botPage === 'webhooks') {
      return 'Webhooks';
    }
    if (this.botPage === 'identity') {
      return '身份与头像';
    }
    if (this.botPage === 'permissions') {
      return '权限';
    }
    if (this.botPage === 'who-can-ask') {
      return '谁可以问';
    }
    if (this.botPage === 'connectors') {
      return '连接器';
    }
    if (this.botPage === 'tools') {
      return 'MCP 工具';
    }
    if (this.botPage === 'computer') {
      return '电脑';
    }
    if (this.botPage === 'look-around') {
      return '四处看看';
    }
    if (this.botPage === 'tidy-up') {
      return '整理记忆';
    }
    if (this.botPage === 'memory') {
      return '记忆';
    }
    if (this.botPage === 'soul') {
      return '灵魂';
    }
    if (this.botPage === 'notifications') {
      return '通知';
    }
    if (this.botPage === 'skills') {
      return '技能';
    }
    if (this.botPage === 'stale') {
      return '陈旧天数';
    }
    if (this.botPage === 'groups') {
      return '群聊';
    }
    if (this.botPage === 'share') {
      return '分享';
    }
    return 'Agent 配置';
  }

  private botPageDemoLines(): string[] {
    if (this.botPage === 'items') {
      return ['演示模式可在机器人详情查看示例待办事项。', '真实事项需连接电脑后读取。'];
    }
    if (this.botPage === 'activity') {
      return ['活动记录来自电脑上的会话与事项变更。', '演示模式不加载真实活动记录。'];
    }
    if (this.botPage === 'identity') {
      return ['演示机器人使用虚构名称、头像和底色。', '连接电脑后可修改；演示模式不发起保存。'];
    }
    if (this.botPage === 'permissions') {
      return ['新会话的起始权限保存在电脑端。', '演示模式不显示可保存选项，也不会发起写入。'];
    }
    if (this.botPage === 'who-can-ask') {
      return ['谁可以问与审批规则保存在电脑端。', '演示模式不加载规则，也不修改审批设置。'];
    }
    if (this.botPage === 'connectors') {
      return ['Slack、Linear、GitHub 等连接器保存在电脑端。', '演示模式不发起授权、登录或保存。'];
    }
    if (this.botPage === 'webhooks') {
      return ['Webhook 地址和触发记录保存在电脑端。', '演示模式不创建、测试或删除 Webhook。'];
    }
    if (this.botPage === 'groups') {
      return ['群聊和话题保存在电脑端。', '演示模式不读取真实消息，也不发送新消息。'];
    }
    if (this.botPage === 'share') {
      return ['分享链接由电脑端生成和管理。', '演示模式不发布或停止分享。'];
    }
    if (this.botPage === 'tools') {
      return ['MCP 工具列表与启用状态保存在电脑端。', '演示模式不切换开关，也不添加工具。'];
    }
    if (this.botPage === 'computer') {
      return ['电脑账号与本地目录信息由电脑端提供。', '演示模式不读取真实账号或执行环境。'];
    }
    if (this.botPage === 'look-around') {
      return ['四处看看的开关、频率和关注内容保存在电脑端。', '演示模式不保存设置，也不会触发后台查看。'];
    }
    if (this.botPage === 'tidy-up') {
      return ['整理记忆按计划在电脑端执行。', '演示模式不触发整理或撤销。'];
    }
    if (this.botPage === 'memory') {
      return ['记忆文件保存在电脑端。', '演示模式不读取、编辑或忘记真实记忆。'];
    }
    if (this.botPage === 'soul') {
      return ['灵魂说明是电脑端保存的只读设定。', '演示模式不读取真实文件。'];
    }
    if (this.botPage === 'notifications') {
      return ['通知设置保存在电脑端。', '演示模式不修改通知开关。'];
    }
    if (this.botPage === 'skills') {
      return ['技能列表由电脑端提供。', '演示模式不启用或停用真实技能。'];
    }
    if (this.botPage === 'stale') {
      return ['陈旧天数决定事项何时进入陈旧分组。', '演示模式不保存这项设置。'];
    }
    return ['Agent 配置保存在电脑端。', '演示模式不切换模型、强度或权限。'];
  }

  /** A room pushes on top of the rooms list, so back returns to the list. */
  private openBotRoom(groupId: string, groupName: string, hostId: string = ''): void {
    this.botRoomId = groupId;
    this.botRoomName = groupName;
    this.botRoomHost = hostId;
    this.paths.pushPath({ name: 'bot-room' });
  }

  /**
   * A tapped notification names the chat or bot room it came from. Cold start parks the target in
   * `notificationApi` until the first connect lands; a warm tap arrives after rows are already here.
   */
  private openPendingTap(): void {
    if (!this.service.isConnected()) {
      return;
    }
    const tap: NotificationTap | undefined = takeNotificationTap();
    if (tap === undefined) {
      return;
    }
    const roomPrefix = 'bot-group-room:';
    if (tap.paneKey.startsWith(roomPrefix)) {
      const groupId = tap.paneKey.substring(roomPrefix.length);
      if (groupId.length > 0) {
        this.openBotRoom(groupId, '', tap.executionHost);
        return;
      }
    }
    const chatPrefix = 'structured-agent-session-';
    if (tap.paneKey.startsWith(chatPrefix)) {
      // `<sessionId>:<leaf>` — the id is everything between the prefix and the last colon.
      const rest = tap.paneKey.substring(chatPrefix.length);
      const cut = rest.lastIndexOf(':');
      const sessionId = cut > 0 ? rest.substring(0, cut) : rest;
      if (sessionId.length > 0) {
        const agent = new AgentSession();
        agent.sessionId = sessionId;
        agent.state = 'structured';
        agent.structured = true;
        this.selectedChat = agent;
        this.chatHost = tap.executionHost;
        this.chatWorktreeId = tap.worktreeId;
        this.chatProject = '';
        for (let i = 0; i < this.rows.length; i++) {
          if (this.rows[i].id === tap.worktreeId) {
            this.chatProject = projectLabel(this.rows[i].repo, this.rows[i].path);
            break;
          }
        }
        this.chatDraft = '';
        this.paths.pushPath({ name: 'chat' });
        return;
      }
    }
    // Any other alert names a workspace: open its detail when the row is here.
    for (let i = 0; i < this.rows.length; i++) {
      if (this.rows[i].id === tap.worktreeId) {
        this.openWorkspace(this.rows[i]);
        return;
      }
    }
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
    this.chatProject = projectLabel(ref.repo, ref.path);
    this.chatDraft = ref.draft;
    if (this.demoMode) {
      this.chatHost = '';
      this.chatDraft = '';
      this.paths.pushPath({ name: 'demo-chat' });
      return;
    }
    this.paths.pushPath({ name: 'chat' });
  }

  /** From Activity's Up next: opens the bot's Home Chat with the ask already in the box. */
  private async openBotChatWith(ask: string): Promise<void> {
    await this.openBotHome(this.selectedBot, ask);
  }

  /**
   * Home bot row: opens the bot's Home Chat session directly, like Android's feed opens
   * openBotHome. Bot settings stay one tap away from the 机器人 tab instead.
   */
  private async openBotHome(bot: BotRow, ask: string = ''): Promise<void> {
    if (this.demoMode) {
      Haptics.soft();
      this.openDemoBotChat(bot);
      return;
    }
    if (!this.service.isConnected()) {
      return;
    }
    try {
      const sessionId = await openBotChat(this.service, bot.hostId, bot.id);
      if (sessionId.length === 0) {
        return;
      }
      const agent = new AgentSession();
      agent.agent = bot.agent;
      agent.agentType = agent.agent;
      agent.sessionId = sessionId;
      agent.title = bot.name;
      agent.state = 'structured';
      agent.structured = true;
      const ref = new SessionRef();
      const folderId = bot.folderWorkspaceId;
      ref.workspaceId = folderId.length > 0 ? 'folder:' + folderId : '';
      ref.workspaceName = bot.name;
      ref.path = bot.folder;
      ref.hostId = bot.hostId;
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
    this.chatProject = projectLabel(this.selected.repo, this.selected.path);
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
    // 每个会话用独立 destination 名，切会话重新挂载 ChatPage，不沿用上一会话的本地状态。
    this.paths.replacePath({ name: 'chat:' + session.sessionId });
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
    this.previewWorktreeId = this.selected.id;
    this.previewHostId = this.selected.hostId;
    this.previewPath = relativePath;
    this.previewName = name;
    this.paths.pushPath({ name: 'preview' });
  }

  private openSettings(): void {
    this.paths.pushPath({ name: 'settings' });
  }

  private openTasks(): void {
    if (this.demoMode) {
      this.openDemoPlaceholder('Linear 任务', '示例任务 · 演示模式', DEMO_TASKS_LINES,
        '演示模式不连接真实电脑，任务列表为虚构示例。');
      return;
    }
    this.paths.pushPath({ name: 'tasks' });
  }

  private openTaskDetail(issue: LinearIssueInfo): void {
    this.taskIssue = issue;
    this.paths.pushPath({ name: 'task-detail' });
  }

  private openAutomations(): void {
    if (this.demoMode) {
      this.openDemoPlaceholder('自动化', '示例任务 · 演示模式', DEMO_AUTOMATION_LINES,
        '演示模式不连接真实电脑，自动化列表为虚构示例。');
      return;
    }
    this.routeAutoOverlay = false;
    this.routeAutoBackTick = 0;
    this.paths.pushPath({ name: 'automations' });
  }

  private openMcp(): void {
    if (this.demoMode) {
      this.openDemoPlaceholder('MCP 服务器', '示例列表 · 演示模式', DEMO_MCP_LINES,
        '演示模式不连接真实电脑，MCP 服务器列表为虚构示例。');
      return;
    }
    this.paths.pushPath({ name: 'mcp' });
  }

  private openHistory(): void {
    if (this.demoMode) {
      this.openDemoPlaceholder('历史会话', '示例会话 · 演示模式', DEMO_HISTORY_LINES,
        '演示模式不连接真实电脑，历史会话为虚构示例。');
      return;
    }
    this.paths.pushPath({ name: 'agent-history' });
  }

  /** Swipe/menu pin and read marks go to the host, then the list is re-read from it. */
  private async setFlags(row: WorkspaceRow, isUnread: boolean | undefined,
    isPinned: boolean | undefined): Promise<void> {
    if (this.demoMode) {
      promptAction.showToast({ message: '演示模式使用固定示例数据' });
      return;
    }
    if (!this.service.isConnected()) {
      const message = '连接已断开，暂时无法修改置顶/未读';
      this.refreshError = message;
      promptAction.showToast({ message: message });
      return;
    }
    try {
      await this.service.setWorkspaceFlags(row.id, isUnread, isPinned, row.hostId);
    } catch (err) {
      const message = '操作失败：' + hostErrorText(err);
      this.refreshError = message;
      promptAction.showToast({ message: message });
      hilog.warn(DOMAIN, TAG, 'worktree.set failed');
      return;
    }
    // The flag write is confirmed; a failed list refresh must not read as a failed write.
    try {
      const snapshot = await this.service.refreshAll();
      this.rows = snapshot.rows;
      this.bots = this.mergeBotFacts(snapshot.bots);
      this.groups = snapshot.bots.groups !== undefined ? snapshot.bots.groups : [];
      this.freshAt = Date.now();
      this.cachedAt = 0;
      this.refreshError = '';
      this.saveHomeCache();
    } catch (err) {
      const message = '已更新，但刷新列表失败：' + hostErrorText(err);
      this.refreshError = message;
      promptAction.showToast({ message: message });
    }
  }

  private async deleteSelected(): Promise<void> {
    if (!this.service.isConnected()) {
      this.detailError = '连接恢复后才能删除';
      return;
    }
    if (this.deletingSelected) {
      return;
    }
    this.deletingSelected = true;
    try {
      await this.service.deleteWorkspace(this.selected.id, this.selected.hostId);
    } catch (err) {
      this.detailError = '删除失败：' + hostErrorText(err);
      hilog.error(DOMAIN, TAG, 'worktree.rm failed');
      this.deletingSelected = false;
      return;
    }
    Haptics.success();
    this.paths.pop();
    // Deleted on the host; refresh the home list separately so a read failure is not called a delete failure.
    try {
      const snapshot = await this.service.refreshAll();
      this.rows = snapshot.rows;
      this.bots = this.mergeBotFacts(snapshot.bots);
      this.groups = snapshot.bots.groups !== undefined ? snapshot.bots.groups : [];
      this.freshAt = Date.now();
      this.cachedAt = 0;
      this.refreshError = '';
      this.saveHomeCache();
    } catch (err) {
      const message = '已删除，但刷新列表失败：' + hostErrorText(err);
      this.refreshError = message;
      promptAction.showToast({ message: message });
    }
    this.deletingSelected = false;
  }

  private async createWorkspace(): Promise<void> {
    if (!this.service.isConnected()) {
      this.errorText = '连接恢复后才能新建工作区';
      this.refreshError = this.errorText;
      promptAction.showToast({ message: this.errorText });
      return;
    }
    if (this.creating || this.repos.length === 0) {
      return;
    }
    this.creating = true;
    const repo = this.repos[this.repoIndex];
    try {
      await this.service.createWorkspace(repo.id, this.newName.trim());
    } catch (err) {
      this.errorText = '新建失败：' + hostErrorText(err);
      this.refreshError = this.errorText;
      promptAction.showToast({ message: this.errorText });
      hilog.error(DOMAIN, TAG, 'worktree.create failed');
      this.creating = false;
      return;
    }
    this.showCreate = false;
    this.newName = '';
    promptAction.showToast({ message: '已创建工作区' });
    Haptics.success();
    // Created on the host; refresh separately so a read failure is not shown as 新建失败.
    try {
      const snapshot = await this.service.refreshAll();
      this.rows = snapshot.rows;
      this.bots = this.mergeBotFacts(snapshot.bots);
      this.groups = snapshot.bots.groups !== undefined ? snapshot.bots.groups : [];
      this.freshAt = Date.now();
      this.cachedAt = 0;
      this.refreshError = '';
      this.saveHomeCache();
    } catch (err) {
      const message = '工作区已创建，但刷新列表失败：' + hostErrorText(err);
      this.refreshError = message;
      promptAction.showToast({ message: message });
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
    this.groups = [];
    this.repos = [];
    this.runtimeId = '';
    this.endpoint = '';
    this.errorText = '';
    this.retryNote = '';
    this.status = STATUS_IDLE;
    this.paths.clear();
    this.detailLoading = false;
  }

  /** The pill only exists once there is content behind it; a first connect has its own screen. */
  private linkPillVisible(): boolean {
    return (this.status === STATUS_CONNECTED || this.rows.length > 0)
      && (this.rebinding || this.status === STATUS_ERROR || this.status === STATUS_CONNECTING);
  }

  private linkPillText(): string {
    if (this.status === STATUS_ERROR) {
      return '连接已断开，点此重试';
    }
    if (this.status === STATUS_CONNECTING && !this.rebinding) {
      return this.retryNote.length > 0 ? this.retryNote + ' 当前为缓存数据'
        : '正在连接… 当前为缓存数据';
    }
    if (this.rebinding && this.retryNote.length > 0) {
      return this.retryNote + ' 当前为缓存数据';
    }
    return '重新连接… 当前为缓存数据';
  }

  /** Indeterminate top bar while dialing or re-dialing; hidden once live or on error. */
  private topProgressVisible(): boolean {
    if (this.demoMode || this.restoring) {
      return false;
    }
    return this.status === STATUS_CONNECTING || this.rebinding;
  }

  /** 已刷新 HH:mm:ss only while live; otherwise 缓存数据 with the shown data's real timestamp. */
  private syncLabel(): string {
    if (this.demoMode) {
      return '';
    }
    const live = this.status === STATUS_CONNECTED && !this.rebinding && this.freshAt > 0;
    if (live) {
      return '已刷新 ' + syncClock(this.freshAt);
    }
    const at = this.cachedAt > 0 ? this.cachedAt : this.freshAt;
    if (at > 0) {
      return '缓存数据 ' + syncClock(at);
    }
    return '';
  }

  private syncStale(): boolean {
    return !this.demoMode && this.syncLabel().indexOf('已刷新') !== 0;
  }

  private statusText(): string {
    if (this.demoMode) {
      return '演示模式 · 本地示例数据';
    }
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
    if (name === 'demo-workspace') {
      NavDestination() {
        Stack() {
          OrcaBackdrop({ parallax: this.drift })
          DemoWorkspacePage({
            row: this.selected,
            onOpenSession: (ref: SessionRef): void => { this.openSession(ref); },
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'demo-chat') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          DemoChatPage({
            session: this.selectedChat,
            project: this.chatProject,
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor($r('app.color.canvas'))
      .systemTransition(NavigationSystemTransitionType.NONE)
    } else if (name === 'demo-placeholder') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          DemoPlaceholderPage({
            title: this.demoTitle,
            subtitle: this.demoSubtitle,
            lines: this.demoLines,
            note: this.demoNote,
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'workspaces') {
      NavDestination() {
        Stack() {
          OrcaBackdrop({ parallax: this.drift })
          WorkspacesTab({
            topInset: this.topInset(),
            rows: this.rows,
            refreshing: this.refreshing,
            showBack: true,
            onBack: (): void => { this.popHome(); },
            onRefresh: (): void => { this.refresher(); },
            onSettings: (): void => { this.openSettings(); },
            onOpenWorkspace: (row: WorkspaceRow): void => { this.openWorkspace(row); },
            onTogglePin: (row: WorkspaceRow): void => { this.setFlags(row, undefined, !row.isPinned); },
            onToggleRead: (row: WorkspaceRow): void => { this.setFlags(row, !row.unread, undefined); },
            onScrollY: (offset: number): void => { this.drift = offset; }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'workspace') {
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
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'home-item') {
      NavDestination() {
        Stack() {
          OrcaBackdrop({ parallax: this.drift })
          BotItemDetailPage({
            item: this.selectedHomeItem,
            botName: this.selectedHomeBot.name,
            service: this.service,
            hostId: this.selectedHomeBot.hostId,
            demoMode: this.demoMode,
            onChanged: (item: BotItemInfo, closed: boolean): void => {
              this.applyHomeItemChange(item, closed);
            },
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'bot') {
      NavDestination() {
        Stack() {
          OrcaBackdrop({ parallax: this.drift })
          BotDetailPage({
            bot: this.selectedBot,
            service: this.service,
            hostId: this.selectedBot.hostId,
            rows: this.rows,
            demoMode: this.demoMode,
            onOpenWorkspace: (row: WorkspaceRow): void => { this.openWorkspace(row); },
            onOpenSession: (ref: SessionRef): void => { this.openSession(ref); },
            onOpenPage: (page: string): void => { this.openBotPage(page); },
            onOpenAutomations: (): void => { this.openAutomations(); },
            onOpenFile: (relativePath: string, fileName: string): void => {
              this.openBotFile(this.selectedBot, relativePath, fileName);
            },
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'bot-new') {
      NavDestination() {
        Stack() {
          if (this.demoMode) {
            DemoPlaceholderPage({
              title: '新建机器人',
              subtitle: '演示模式',
              lines: ['新建机器人会提交到电脑端。', '演示模式不创建真实机器人。'],
              note: '演示模式使用虚构数据，不连接电脑，不会发起真实读写。',
              onBack: (): void => { this.popHome(); }
            })
          } else {
            OrcaBackdrop({ parallax: this.drift })
            BotNewPage({
              service: this.service,
              hostId: '',
              onBack: (): void => { this.popHome(); },
              onCreated: (bot: BotRow): void => { this.onBotCreated(bot); }
            })
          }
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'bot-page') {
      NavDestination() {
        Stack() {
          if (this.demoMode) {
            DemoPlaceholderPage({
              title: this.botPageDemoTitle(),
              subtitle: this.selectedBot.name.length > 0
                ? '演示机器人 · ' + this.selectedBot.name : '演示机器人',
              lines: this.botPageDemoLines(),
              note: '演示模式使用虚构数据，不连接电脑，这项设置不会发起真实读写；连接电脑后可查看和修改。',
              onBack: (): void => { this.popHome(); }
            })
          } else {
          OrcaBackdrop({ parallax: this.drift })
          if (this.botPage === 'items') {
            BotItemsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              // BotItemsPage already waited for its seen-mark RPC before calling this.
              onBack: (): void => {
                this.popHome();
              }
            })
          } else if (this.botPage === 'activity') {
            BotActivityPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); },
              onAsk: (ask: string): void => { this.openBotChatWith(ask); }
            })
          } else if (this.botPage === 'webhooks') {
            BotWebhooksPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); },
              onAsk: (ask: string): void => { this.openBotChatWith(ask); }
            })
          } else if (this.botPage === 'identity') {
            BotIdentityPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'permissions') {
            BotPermissionsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'who-can-ask') {
            BotWhoCanAskPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'connectors') {
            BotConnectorsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'tools') {
            BotToolsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'computer') {
            BotComputerPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'look-around') {
            BotLookAroundPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'tidy-up') {
            BotTidyUpPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'memory') {
            BotMemoryPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'soul') {
            BotSoulPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'notifications') {
            BotNotificationsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'skills') {
            BotSkillsPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'stale') {
            BotStalePage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else if (this.botPage === 'groups') {
            BotGroupsPage({
              bots: this.bots, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); },
              onOpenGroup: (group: BotGroupInfo): void => {
                this.openBotRoom(group.id, group.name, this.selectedBot.hostId);
              }
            })
          } else if (this.botPage === 'share') {
            BotSharingPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          } else {
            BotAgentPage({
              bot: this.selectedBot, service: this.service, hostId: this.selectedBot.hostId,
              onBack: (): void => { this.popHome(); }
            })
          }
          }
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'bot-room') {
      NavDestination() {
        Stack() {
          if (this.demoMode) {
            DemoPlaceholderPage({
              title: '群聊',
              subtitle: this.botRoomName.length > 0 ? this.botRoomName : '演示群聊',
              lines: ['群聊和话题保存在电脑端。', '演示模式不读取真实消息，也不发送新消息。'],
              note: '演示模式使用虚构数据，不连接电脑，不会发起真实读写。',
              onBack: (): void => { this.popHome(); }
            })
          } else {
            OrcaBackdrop({ parallax: this.drift })
            BotGroupRoomPage({
              groupId: this.botRoomId,
              groupName: this.botRoomName,
              service: this.service,
              hostId: this.botRoomHost,
              onBack: (): void => { this.popHome(); }
            })
          }
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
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
            demoMode: this.demoMode,
            onAddLink: (link: string): Promise<AddLinkResult> => this.addHostLink(link),
            onRemoveLink: (index: number): void => { this.removeLink(index); },
            onReconnect: (): void => { this.retryNow(); },
            onDisconnectKeep: (): void => { this.disconnect(false); },
            onChangeLink: (): void => { this.disconnect(true); },
            onOpenTasks: (): void => { this.openTasks(); },
            onOpenAutomations: (): void => { this.openAutomations(); },
            onOpenMcp: (): void => { this.openMcp(); },
            onExitDemo: (): void => { Haptics.soft(); this.exitDemo(); },
            onReplayGuide: (): void => { Haptics.soft(); this.replayGuide(); },
            onEnterDemo: (): void => { Haptics.soft(); this.enterDemo(true); },
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'automations') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          AutomationsPage({
            service: this.service,
            hostId: '',
            backTick: this.routeAutoBackTick,
            onBack: (): void => { this.popHome(); },
            onOverlayChange: (open: boolean): void => { this.routeAutoOverlay = open; }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .onBackPressed((): boolean => {
        if (this.routeAutoOverlay) {
          this.routeAutoBackTick++;
          return true;
        }
        return false;
      })
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'mcp') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          McpServersPage({
            service: this.service,
            hostId: '',
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'agent-history') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          AgentHistoryPage({
            service: this.service,
            hostId: '',
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'terminal') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          TerminalPage({
            handle: this.selectedTerminal.handle,
            title: this.selectedTerminal.title,
            executionHost: this.terminalHost,
            service: this.service,
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'chat' || name.indexOf('chat:') === 0) {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
            .id(CHAT_BACKDROP_ID)
          ChatPage({
            session: this.selectedChat,
            executionHost: this.chatHost,
            worktreeId: this.chatWorktreeId,
            project: this.chatProject,
            draft: this.chatDraft,
            service: this.service,
            onBack: (): void => { this.popHome(); },
            onAnswered: (): void => { this.doRefresh(true); },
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
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
      // 进场交给 ChatPage 自己（弹簧滑入 + 淡入）；系统整页平移在这里显得生硬。
      .systemTransition(NavigationSystemTransitionType.NONE)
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
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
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
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'preview') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          FilePreviewPage({
            worktreeId: this.previewWorktreeId.length > 0 ? this.previewWorktreeId : this.selected.id,
            relativePath: this.previewPath,
            fileName: this.previewName,
            executionHost: this.selected.hostId,
            service: this.service,
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'tasks') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          TasksPage({
            service: this.service,
            hostId: '',
            onOpenIssue: (issue: LinearIssueInfo): void => { this.openTaskDetail(issue); },
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
    } else if (name === 'task-detail') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          TaskDetailPage({
            issue: this.taskIssue,
            service: this.service,
            hostId: '',
            onBack: (): void => { this.popHome(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      // Android host-stack keeps an opaque contentStyle backgroundColor (bgBase) per screen so a
      // slide/fade cannot reveal the outgoing screen underneath; match it with the canvas base.
      .backgroundColor($r('app.color.canvas'))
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
        Text('Orca')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .width('100%')
        Text('粘贴或扫描桌面端生成的配对二维码')
          .fontSize(13)
          .fontColor($r('app.color.muted'))
          .width('100%')
        TextInput({ text: this.input, placeholder: 'orca://pair?code=...' })
          .type(InputType.Password)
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
          .enabled(this.status !== STATUS_CONNECTING && !this.scanning)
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
        Button(this.scanning ? '扫码中…' : '扫码配对')
          .width('100%')
          .height(48)
          .enabled(!this.scanning && this.status !== STATUS_CONNECTING)
          .backgroundColor($r('app.color.subtle'))
          .fontColor($r('app.color.ink'))
          .onClick((): void => {
            Haptics.soft();
            this.scanPairingCode();
          })
        Button('先体验演示模式')
          .width('100%')
          .height(48)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .backgroundColor($r('app.color.subtle'))
          .border({ width: 1, color: $r('app.color.card_border') })
          .borderRadius(24)
          .onClick((): void => {
            Haptics.soft();
            this.enterDemo(true);
          })
        Row({ space: 10 }) {
          Text('没有桌面端？演示模式使用虚构示例数据，不会连接或上传任何内容。')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .lineHeight(16)
            .layoutWeight(1)
          Text('查看引导')
            .fontSize(12)
            .fontColor($r('app.color.primary_action'))
            .padding({ left: 4, top: 4, bottom: 4 })
            .onClick((): void => { this.openGuideFromPair(); })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        Text('桌面端运行 orca pair 获取链接或二维码；手机需能访问该主机地址。链接保存在本机，下次启动自动重连。')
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

  /** Tab headers sit under the demo banner, which already absorbs the status-bar inset. */
  private tabTopInset(): number {
    return this.demoMode ? 2 : this.topInset();
  }

  /**
   * 高斯波浪 Dock：离激活项越近抬得越高，衰减按 exp(-d²/2σ²)，σ=1.15。
   * 相邻项只抬一点，隔两项以上几乎不动——这样滑动切换时整条 bar 有起伏但不散架。
   */
  private dockLift(index: number): number {
    const d = index - this.activeTab;
    return Math.exp(-(d * d) / (2 * 1.15 * 1.15));
  }

  /** Set the selected index as soon as the bar is tapped/selected, before onChange settles. */
  private selectTab(index: number): void {
    if (this.activeTab !== index) {
      const prev = this.activeTab;
      this.activeTab = index;
      if (this.tabClickAt === 0) {
        this.tabClickAt = Date.now();
      }
      hilog.info(DOMAIN, TAG, 'timing tab_select index=%{public}d prev=%{public}d',
        index, prev);
    }
  }

  /** Floating glass dock item: filled symbol + ink label when active, light capsule and spring pop. */
  @Builder
  tabItem(index: number, label: string, icon: Resource, activeIcon: Resource) {
    Column({ space: 2 }) {
      SymbolGlyph(this.activeTab === index ? activeIcon : icon)
        .fontSize(20)
        .fontColor([this.activeTab === index ? $r('app.color.ink') : $r('app.color.muted')])
      Text(label)
        .fontSize(9)
        .fontWeight(this.activeTab === index ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.activeTab === index ? $r('app.color.ink') : $r('app.color.muted'))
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
    // Explicit duration: implicit .animation default is 1000ms, which made the tap feel laggy.
    .animation({ duration: 280, curve: SPRING_SOFT })
  }

  @Builder
  tabsView() {
    HdsTabs({ barPosition: BarPosition.End, controller: this.tabsController }) {
      TabContent() {
        OverviewTab({
          topInset: this.tabTopInset(),
          bots: this.bots,
          rows: this.rows,
          homeItems: this.homeItems,
          homeItemsLoading: this.homeItemsLoading,
          homeItemsError: this.homeItemsError,
          replyingUid: this.replyingUid,
          onOpenTodo: (row: HomeItemRow): void => { this.openHomeItem(row); },
          onQuickReply: (row: HomeItemRow, decisionIndex: number, replyIndex: number): void => {
            this.quickReplyFromHome(row, decisionIndex, replyIndex);
          },
          refreshing: this.refreshing,
          syncLabel: this.syncLabel(),
          syncStale: this.syncStale(),
          onRefresh: (): void => { this.refresher(); },
          onSettings: (): void => { this.openSettings(); },
          onOpenBot: (bot: BotRow): void => { this.openBot(bot); },
          onOpenSession: (ref: SessionRef): void => { this.openSession(ref); },
          onOpenWorkspace: (row: WorkspaceRow): void => { this.openWorkspace(row); },
          onNewWorkspace: (): void => {
            Haptics.soft();
            if (this.demoMode) {
              promptAction.showToast({ message: '演示模式不支持新建工作区' });
              return;
            }
            this.showCreate = true;
          },
          onOpenTasks: (): void => { this.openTasks(); },
          onOpenHistory: (): void => { this.openHistory(); },
          onOpenInbox: (): void => {
            Haptics.soft();
            this.tabsController.changeIndex(1);
            this.doRefresh();
          },
          onOpenSessions: (): void => {
            Haptics.soft();
            this.tabsController.changeIndex(2);
            this.doRefresh();
          },
          onOpenWorkspaces: (): void => { this.openWorkspaces(); },
          onScrollY: (offset: number): void => { this.drift = offset; }
        })
      }
      .tabBar(this.tabItem(0, '动态', $r('sys.symbol.house'), $r('sys.symbol.house_fill')))
      TabContent() {
        BotsTab({
          topInset: this.tabTopInset(),
          bots: this.bots,
          groups: this.groups,
          service: this.service,
          demoMode: this.demoMode,
          refreshing: this.refreshing,
          syncLabel: this.syncLabel(),
          syncStale: this.syncStale(),
          onRefresh: (): void => { this.refresher(); },
          onSettings: (): void => { this.openSettings(); },
          onNewBot: (): void => {
            Haptics.soft();
            if (this.demoMode) {
              promptAction.showToast({ message: '演示模式不支持新建机器人' });
              return;
            }
            this.openNewBot();
          },
          onOpenBot: (bot: BotRow): void => { this.openBot(bot); },
          onOpenGroup: (group: BotGroupRow): void => {
            this.openBotRoom(group.id, group.name, group.hostId);
          },
          onScrollY: (offset: number): void => { this.drift = offset; }
        })
      }
      .tabBar(this.tabItem(1, 'Bots', $r('sys.symbol.person_2'), $r('sys.symbol.person_2_fill')))
      TabContent() {
        SessionsTab({
          topInset: this.tabTopInset(),
          rows: this.rows,
          refreshing: this.refreshing,
          syncLabel: this.syncLabel(),
          syncStale: this.syncStale(),
          onRefresh: (): void => { this.refresher(); },
          onSettings: (): void => { this.openSettings(); },
          onOpenSession: (ref: SessionRef): void => { this.openSession(ref); },
          onScrollY: (offset: number): void => { this.drift = offset; }
        })
      }
      .tabBar(this.tabItem(2, '智能体', $r('sys.symbol.text_bubble_left_2'),
        $r('sys.symbol.text_bubble_left_2')))
      TabContent() {
        if (this.demoMode) {
          DemoPlaceholderPage({
            title: '使用情况',
            subtitle: '示例统计 · 演示模式',
            lines: DEMO_USAGE_LINES,
            note: '演示模式不连接真实电脑，以上为虚构示例数据。',
            showBack: false,
            topInset: this.tabTopInset()
          })
        } else {
          UsageTab({
            service: this.service,
            topInset: this.topInset(),
            syncLabel: this.syncLabel(),
            syncStale: this.syncStale(),
            refreshTick: this.tabRefreshTick
          })
        }
      }
      .tabBar(this.tabItem(3, '使用情况', $r('sys.symbol.gauge_with_dots_needle_33percent'),
        $r('sys.symbol.gauge_with_dots_needle_33percent')))
      TabContent() {
        if (this.demoMode) {
          DemoPlaceholderPage({
            title: '自动化',
            subtitle: '示例任务 · 演示模式',
            lines: DEMO_AUTOMATION_LINES,
            note: '演示模式不连接真实电脑，自动化列表为虚构示例。',
            showBack: false,
            topInset: this.tabTopInset()
          })
        } else {
          AutomationsPage({
            service: this.service,
            hostId: '',
            embedded: true,
            syncLabel: this.syncLabel(),
            syncStale: this.syncStale(),
            refreshTick: this.tabRefreshTick,
            backTick: this.embeddedAutoBackTick,
            onBack: (): void => {},
            onOverlayChange: (open: boolean): void => { this.embeddedAutoOverlay = open; }
          })
        }
      }
      .tabBar(this.tabItem(4, '自动化', $r('sys.symbol.calendar_badge_clock'),
        $r('sys.symbol.calendar_badge_clock')))
    }
    .vertical(false)
    .animationDuration(200)
    .barOverlap(true)
    .barBackgroundColor(Color.Transparent)
    .barFloatingStyle({
      barBottomMargin: 28,
      adaptToHandedness: true,
      systemMaterialEffect: GLASS_MATERIAL
    })
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
    .safeAreaPadding({ bottom: 0 })
    // Tap/selected fire at the start of the switch, so the capsule/wave react on touch, not after it.
    .onTabBarClick((index: number): void => { this.selectTab(index); })
    .onSelected((index: number): void => { this.selectTab(index); })
    .onChange((index: number): void => {
      const changed = this.settledTab !== index;
      this.settledTab = index;
      if (this.activeTab !== index) {
        this.activeTab = index;
      }
      this.tabRefreshTick++;
      if (changed) {
        hilog.info(DOMAIN, TAG, 'timing tab_settle index=%{public}d since_click_ms=%{public}d',
          index, this.tabClickAt > 0 ? Date.now() - this.tabClickAt : 0);
        this.tabClickAt = 0;
        this.lastAutoRefreshAt = 0;
        this.refreshHome(true);
      }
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

  @Builder
  demoBanner() {
    Row({ space: 8 }) {
      Row({ space: 6 }) {
        Circle({ width: 8, height: 8 })
          .fill($r('app.color.active_dot'))
        Text('演示模式 · 虚构示例数据')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
      }
      .layoutWeight(1)
      .alignItems(VerticalAlign.Center)

      Text('引导')
        .fontSize(11)
        .fontColor($r('app.color.ink_soft'))
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .borderRadius(12)
        .backgroundColor($r('app.color.subtle'))
        .onClick((): void => {
          Haptics.soft();
          this.replayGuide();
        })
      Text('退出演示')
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.on_primary_action'))
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .borderRadius(12)
        .backgroundColor($r('app.color.primary_action'))
        .onClick((): void => {
          Haptics.soft();
          this.exitDemo();
        })
    }
    .width('100%')
    .padding({ left: 16, right: 14, top: this.topInset() + 6, bottom: 8 })
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassThin())
    .border({ width: { bottom: 1 }, color: $r('app.color.header_border') })
    .alignItems(VerticalAlign.Center)
  }

  /**
   * Connection state lives above the whole navigation stack: the top progress bar, the
   * reconnect pill (always tappable) and a retryable failure banner stay visible on subpages.
   */
  @Builder
  globalStatusOverlay() {
    Stack({ alignContent: Alignment.Top }) {
      Column({ space: 6 }) {
        if (this.topProgressVisible()) {
          TopProgressBar()
        }
        if (this.linkPillVisible()) {
          Row({ space: 7 }) {
            if (this.status === STATUS_ERROR) {
              Circle({ width: 8, height: 8 })
                .fill($r('app.color.danger'))
            } else {
              LoadingProgress()
                .width(13)
                .height(13)
                .color($r('app.color.muted'))
            }
            Text(this.linkPillText())
              .fontSize(11)
              .fontColor($r('app.color.ink_soft'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .constraintSize({ minHeight: 36 })
          .padding({ left: 12, right: 14, top: 6, bottom: 6 })
          .borderRadius(20)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .systemMaterial(glassThin())
          .border({ width: 1, color: $r('app.color.card_border') })
          .hitTestBehavior(HitTestMode.Default)
          .onClick((): void => {
            Haptics.soft();
            this.retryNow();
          })
          .transition(TransitionEffect.OPACITY.animation({ duration: 180 }))
        }
        if (this.refreshError.length > 0) {
          Row({ space: 8 }) {
            Text(this.refreshError)
              .fontSize(12)
              .fontColor($r('app.color.error_text'))
              .layoutWeight(1)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text('重试')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.primary_action'))
              .padding({ left: 8, right: 8, top: 6, bottom: 6 })
              .onClick((): void => { this.retryRefresh(); })
            Text('关闭')
              .fontSize(12)
              .fontColor($r('app.color.muted'))
              .padding({ left: 6, right: 6, top: 6, bottom: 6 })
              .onClick((): void => { this.refreshError = ''; })
          }
          .width('100%')
          .padding({ left: 12, right: 8, top: 8, bottom: 8 })
          .borderRadius(14)
          .backgroundColor($r('app.color.error_surface'))
          .border({ width: 1, color: $r('app.color.card_border') })
        }
      }
      .width('100%')
      .padding({ top: this.topInset() + 4, left: 12, right: 12 })
      .alignItems(HorizontalAlign.Center)
      .hitTestBehavior(HitTestMode.Transparent)
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }

  build() {
    Stack() {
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
            // 有保存的链接就只停留在加载态：绝不能在中转/直连还没回来时把人拽回配对页。
            Column({ space: 12 }) {
              LoadingProgress()
                .width(40)
                .height(40)
                .color($r('app.color.ink'))
              Text(this.retryNote.length > 0 ? this.retryNote : '正在连接已保存的电脑…')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .textAlign(TextAlign.Center)
                .padding({ left: 32, right: 32 })
            }
          } else if (this.status === STATUS_CONNECTED || this.rows.length > 0) {
            if (this.demoMode) {
              Column() {
                this.demoBanner()
                Stack() {
                  this.tabsView()
                }
                .width('100%')
                .layoutWeight(1)
              }
              .width('100%')
              .height('100%')
            } else {
              this.tabsView()
            }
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
      .width('100%')
      .height('100%')

      this.globalStatusOverlay()

      if (this.showGuide) {
        GuidePage({
          onFinish: (): void => { this.finishGuide(); },
          onSkip: (): void => { this.skipGuide(); }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}