import { curves, KeyboardAvoidMode, LengthMetrics } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentSession, ChatLine, ChatSnapshot, ConnectionService, isNotConnectedError, SessionTab } from '../orca/app/ConnectionService';
import { readCachedSnapshot, writeCachedSnapshot } from '../orca/app/chatSnapshotCache';
import {
  ChatFrame, ChatMessageView, ModelChoice, QUEUE_IF_ACTIVE_DELIVERY, readModelCatalog, readModelOptions,
  readSlashCommands, saveModelPreference, SendOutcome, sendAgentMessage, setSessionModel,
  SlashCommand, subscribeNativeChat, unsubscribeNativeChat
} from '../orca/app/chatApi';
import { hostErrorText } from '../orca/app/hostErrors';
import { filterFilePaths, listWorkspaceFilePaths, readChatImageDataUri } from '../orca/app/filesApi';
import {
  PickedDocument, PendingChatFile, PendingChatImage, pickCameraPhotoUri, pickDocuments, pickPhotoUris,
  readUriBase64, uploadClipboardImage
} from '../orca/app/clipboardImageApi';
import {
  ApprovalOption, cancelSession, closeStructuredSession, QuestionAnswer, QuestionPrompt,
  respondToApproval, respondToQuestion, StructuredEvent, StructuredItem, subscribeStructuredSession
} from '../orca/app/structuredChat';
import {
  answerWorkerApproval, closeWorkerApprovals, DECISION_ALLOW, DECISION_DENY,
  subscribeWorkerApprovals, WorkerApprovalInfo, workerApprovalParty
} from '../orca/app/approvalApi';
import { Haptics } from '../orca/platform/Haptics';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { CHAT_BACKDROP_ID, GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, PRESS_SCALE, SPRING, SPRING_SOFT } from '../orca/ui/Chrome';
import { ComposerSheet } from './chat/ComposerSheet';
import { FileChips } from './chat/FileChips';
import { ImageChips } from './chat/ImageChips';
import { SessionTabsBar } from './chat/SessionTabsBar';
import { IconButton } from '../orca/ui/HomeHeader';
import { AgentMark } from '../orca/ui/AgentMark';
import { stateColor } from '../orca/ui/StatusDot';
import { AgentRow, ProcessGroupRow, ReasoningRow, SystemRow, ToolGroupRow, ToolRow, UserRow } from './chat/ChatRows';
import {
  prepareChatRows,
  previewLine,
  PROCESS_GROUP_ROLE,
  ROW_GAP,
  rowKey,
  sameMessageText,
  stateLabel,
  TOOL_GROUP_ROLE,
  withQuote
} from './chat/ChatTheme';

// Imported by Index.ets (destination 'chat'). History: nativeChat.readSession one-shot fast paint;
// live tail: nativeChat.subscribe snapshot/appended frames; continue: agentSession.send with a fenced envelope.
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const BANNER_RETRY: string = '重试';
/** Transcript images re-read from the host: keep at most this many base64 payloads in memory. */
const HISTORY_IMAGE_LIMIT: number = 24;
/** Android's image-preview semaphore: two reads in flight, older ones queued. */
const HISTORY_IMAGE_PARALLEL: number = 2;
const FADE_STOPS: Array<[ResourceColor, number]> = [
  [Color.Transparent, 0.0], [$r('app.color.canvas'), 1.0]
];
/** Collapsed approval detail: wide enough for one shell command, short enough for three lines. */
const APPROVAL_PREVIEW_MAX: number = 220;
/**
 * A warm host answers the snapshot in ~120ms — faster than the page slide-in finishes, which
 * made content pop in mid-flight. Hold the centered loading until the transition has landed.
 */
const SKELETON_HOLD_MS: number = 260;

/**
 * An approval detail is usually a JSON object, so its first line is just `{` and a
 * line-based preview shows nothing useful. Flatten it and drop the outer braces
 * so the command the agent wants to run stays readable.
 */
function approvalDetailPreview(detail: string): string {
  const compact = detail.replace(/\s+/g, ' ').trim();
  const inner = compact.length > 1 && compact.charAt(0) === '{' && compact.endsWith('}')
    ? compact.substring(1, compact.length - 1).trim()
    : compact;
  return inner.length > APPROVAL_PREVIEW_MAX ? inner.substring(0, APPROVAL_PREVIEW_MAX) + '…' : inner;
}

@ComponentV2
export struct ChatPage {
  @Param session: AgentSession = new AgentSession();
  @Param service: ConnectionService = new ConnectionService();
  /** Empty for the paired desktop; `runtime:…` routes every read and send to that server. */
  @Param executionHost: string = '';
  /** The workspace whose tab strip sits under the header; empty hides the strip. */
  @Param worktreeId: string = '';
  /** Project name or directory basename behind the session; empty hides it. */
  @Param project: string = '';
  /** Text the page opens with in its box (an Up-next suggestion's ask); empty is no draft. */
  @Param draft: string = '';
  @Event onBack: () => void = (): void => {};
  /** A terminal tab was picked: the host already activated it, so the phone opens its screen. */
  @Event onOpenTerminal: (terminal: string, title: string, agent: string) => void =
    (terminal: string, title: string, agent: string): void => {};
  /** A chat tab was picked: the page is replaced with that session's chat. */
  @Event onOpenChatTab: (tab: SessionTab) => void = (tab: SessionTab): void => {};
  /** A prompt was answered or changed state: the home badge/list should re-read. */
  @Event onAnswered: () => void = (): void => {};

  @Local messages: ChatMessageView[] = [];
  /** Optimistic sends not yet echoed by the host; rendered after server rows. */
  @Local pending: ChatMessageView[] = [];
  @Local statusText: string = '';
  @Local errorText: string = '';
  /** The last read failed because no socket could carry it; the restore handler retries it. */
  @Local disconnected: boolean = false;
  @Local sendError: string = '';
  @Local input: string = '';
  @Local sending: boolean = false;
  @Local live: boolean = false;
  @Local loading: boolean = true;
  /** Drives the placeholder branch: on until the slide-in lands and the transcript is in. */
  @Local skeletonVisible: boolean = true;
  /** The composer is focused: it grows and rounds under SPRING_SOFT. */
  @Local composerFocused: boolean = false;
  @Local refreshing: boolean = false;
  /** The coordinator's open worker prompts, oldest first; the card answers the first. */
  @Local workerApprovals: WorkerApprovalInfo[] = [];
  @Local approvalBusy: boolean = false;
  @Local approvalError: string = '';
  @Local approvalExpanded: boolean = false;
  /** Which decision button is in flight: DECISION_ALLOW / DECISION_DENY / ''. */
  @Local approvalPending: string = '';
  /** The answered approval stays locked on screen until its host retires it (Android parity). */
  @Local approvalAnsweredId: string = '';
  @Local approvalAnsweredLabel: string = '';
  /** Ticks the expiry countdown on the approval card. */
  @Local approvalNow: number = Date.now();
  /** This chat's own agent waiting on a permission prompt, with the answers it offers. */
  @Local structuredApprovalTitle: string = '';
  @Local structuredApprovalDetail: string = '';
  @Local structuredApprovalMuted: string = '';
  @Local structuredApprovalItemId: string = '';
  @Local structuredApprovalRevision: number = 0;
  @Local structuredApprovalOptions: ApprovalOption[] = [];
  @Local structuredApprovalExpanded: boolean = false;
  @Local structuredBusy: boolean = false;
  @Local structuredError: string = '';
  /** The structured option currently in flight; other options stay disabled meanwhile. */
  @Local structuredPendingId: string = '';
  /** The pending question card: prompts, the picks (`index|optionId`) and typed answers. */
  @Local structuredQuestions: QuestionPrompt[] = [];
  @Local structuredQuestionItemId: string = '';
  @Local structuredQuestionRevision: number = 0;
  @Local structuredQuestionGrouped: boolean = false;
  @Local questionPicks: string[] = [];
  @Local questionTexts: string[] = [];
  @Local questionBusy: boolean = false;
  @Local stopping: boolean = false;
  /** The host says a turn is running; structured sessions never move session.state off 'structured'. */
  @Local turnActive: boolean = false;
  @Local private insets: WindowInsets = windowInsets();

  /** The workspace's tabs; a single tab keeps the header as quiet as before. */
  @Local tabs: SessionTab[] = [];
  @Local activeTabId: string = '';
  @Local tabBusy: boolean = false;
  /** files | commands | models; empty means no composer sheet. */
  @Local menuMode: string = '';
  @Local menuQuery: string = '';
  @Local menuBusy: boolean = false;
  @Local menuMessage: string = '';
  @Local menuIds: string[] = [];
  @Local menuTitles: string[] = [];
  @Local menuSubtitles: string[] = [];
  /** Cleaned workspace inventory behind the `@` sheet; queries filter it locally. */
  @Local filePaths: string[] = [];
  @Local models: ModelChoice[] = [];
  @Local modelId: string = '';
  @Local modelLabel: string = '';
  @Local pressedAction: string = '';
  /** Uploaded images waiting inside the composer; cleared on a successful send. */
  @Local images: PendingChatImage[] = [];
  /** Uploaded files waiting as attachment chips; sent as `@path` tokens. */
  @Local files: PendingChatFile[] = [];
  @Local imageBusy: boolean = false;
  /** agentSession.options verified image blocks; false makes sends fall back to path text. */
  @Local acceptsImages: boolean = false;
  /** 会话 tab 胶囊的透镜抓图键；滚动停下来时 +1。 */
  @Local lensKey: number = 0;
  /** 进场进度：0 在屏外，1 就位。挂载后弹到 1，走根 Column 上的 SPRING 隐式动画。 */
  @Local enterT: number = 0;
  /** 列表是否贴着最新一行。用户往上翻历史后为 false，新消息就不再抢走滚动位置。 */
  @Local atBottom: boolean = true;

  private scroller: Scroller = new Scroller();
  private streamId: string = '';
  private subscriptionId: string = '';
  private approvalStreamId: string = '';
  /** Structured sessions: write fence from the read snapshot, refreshed by live frames. */
  private fence: number = 0;
  private itemOrder: string[] = [];
  private items: Map<string, StructuredItem> = new Map();
  private tabStreamId: string = '';
  private fileSearchSeq: number = 0;
  private menuSeq: number = 0;
  /** A restore event that arrived mid-load/mid-refresh; replayed once the read settles. */
  private restorePending: boolean = false;
  private imageSeq: number = 0;
  private fileSeq: number = 0;
  /** Host image path → phone preview URI, so an echoed transcript image still renders locally. */
  private imagePreviews: Map<string, string> = new Map();
  /** Host image path → data URI fetched back from the host after a restart; oldest evicted first. */
  private historyImages: Map<string, string> = new Map();
  private historyOrder: string[] = [];
  /** loading | done | failed — one attempt per path, so failed rows stay plain text. */
  private historyState: Map<string, string> = new Map();
  private historyQueue: string[] = [];
  private historyActive: number = 0;
  /** The question item the drafts belong to; a new prompt starts with empty picks. */
  private questionDraftItemId: string = '';
  /** ConnectionService's restore hook; kept so the page can unregister on leave. */
  private restoredListener: () => void = (): void => {};
  /** Set when the page is left, so a queued skeleton tick cannot repaint a dead page. */
  private skeletonStopped: boolean = false;
  /** The transcript is in; the skeleton lifts once the slide-in has landed. */
  private transcriptReady: boolean = false;
  private skeletonHoldTimer: number = -1;
  private approvalClock: number = -1;
  private approvalDoneTimer: number = -1;
  /** When the page was pushed; the skeleton hold is measured from here. */
  private appearedAt: number = 0;

  aboutToAppear(): void {
    // The page resizes above the keyboard instead of the whole window sliding up (the old
    // OFFSET mode clipped the composer). The transcript shrinks, the composer stays put.
    try {
      this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'setKeyboardAvoidMode failed: %{public}s', JSON.stringify(err));
    }
    if (this.draft.length > 0) {
      this.input = this.draft;
    }
    this.load();
    this.loadTabs();
    this.loadModel();
    this.startSkeletonPulse();
    this.restoredListener = (): void => { this.handleRestored(); };
    this.service.onRestored(this.restoredListener);
    this.approvalClock = setInterval((): void => {
      if (this.workerApprovals.length > 0 || this.approvalAnsweredId.length > 0) {
        this.approvalNow = Date.now();
      }
    }, 1000);
    // 挂载后一帧再弹进场，让首帧先落在屏外，根 Column 上的隐式 SPRING 才有起点。
    setTimeout((): void => { this.enterT = 1; }, 16);
  }

  aboutToDisappear(): void {
    this.skeletonStopped = true;
    if (this.skeletonHoldTimer !== -1) {
      clearTimeout(this.skeletonHoldTimer);
      this.skeletonHoldTimer = -1;
    }
    if (this.approvalClock !== -1) {
      clearInterval(this.approvalClock);
      this.approvalClock = -1;
    }
    if (this.approvalDoneTimer !== -1) {
      clearTimeout(this.approvalDoneTimer);
      this.approvalDoneTimer = -1;
    }
    this.service.offRestored(this.restoredListener);
    this.closeStream();
    this.closeApprovals();
    this.closeTabs();
  }

  /** The socket is back: the old stream and its fence died with it, so re-read and resubscribe. */
  private handleRestored(): void {
    if (!this.service.isConnected()) {
      return;
    }
    if (this.loading || this.refreshing) {
      this.restorePending = true;
      return;
    }
    this.restorePending = false;
    hilog.info(DOMAIN, TAG, 'chat reconnected, refetching fence and resubscribing');
    this.toast('已重新连接，正在同步会话');
    // A read that died with the socket (relayed servers have none of their own) is retried
    // here instead of leaving the page on 「读取会话失败」 until the user taps 重新读取.
    this.disconnected = false;
    this.loadTabs();
    this.refresh();
  }

  private runPendingRestore(): void {
    if (!this.restorePending || this.loading || this.refreshing || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
    this.handleRestored();
  }

  private isStructured(): boolean {
    return this.session.structured || this.session.state === 'structured';
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private bottomInset(): number {
    return this.getUIContext().px2vp(this.insets.bottom);
  }

  private agentLabel(): string {
    const agent = this.session.agent.length > 0 ? this.session.agent : this.session.agentType;
    return agent.length > 0 ? agent : 'Agent';
  }

  private title(): string {
    if (this.session.title.length > 0) {
      return this.session.title;
    }
    if (this.session.conversationName.length > 0) {
      return this.session.conversationName;
    }
    return 'Agent 会话';
  }

  private subtitle(): string {
    const project = this.project.length > 0 ? ' · ' + this.project : '';
    return this.agentLabel() + ' · ' + stateLabel(this.session.state) + project;
  }

  private headerDot(): ResourceColor {
    if (!this.live && !this.loading) {
      return $r('app.color.faint');
    }
    return stateColor(this.session.state);
  }

  private connected(): boolean {
    return this.service.isConnected();
  }

  private canType(): boolean {
    return this.connected() && this.session.sessionId.length > 0;
  }

  private hasDraft(): boolean {
    return this.input.trim().length > 0 || this.images.length > 0 || this.files.length > 0;
  }

  private canSend(): boolean {
    return this.hasDraft() && !this.sending && !this.imageBusy && this.canType();
  }

  /** The agent is mid-turn, so Stop stays reachable beside any typed follow-up. */
  private showStop(): boolean {
    return this.isStructured() && this.session.sessionId.length > 0 && this.isWorking();
  }

  /** Send button state: idle with something to send, or a follow-up while stopped. */
  private sendReady(): boolean {
    return this.canSend();
  }

  private placeholder(): string {
    if (!this.connected()) {
      return '连接已断开';
    }
    if (this.session.sessionId.length === 0) {
      return '该会话不可发送';
    }
    if (this.sending) {
      return '等待 Agent 回应…';
    }
    if (this.isWorking()) {
      return '任务进行中，可继续发消息…';
    }
    return '继续这个会话…';
  }

  private closeStream(): void {
    this.live = false;
    if (this.streamId.length === 0) {
      return;
    }
    const id = this.streamId;
    this.streamId = '';
    if (!this.service.isConnected()) {
      return;
    }
    if (this.isStructured()) {
      closeStructuredSession(this.service.rpcClient(this.executionHost), this.session.sessionId, id, this.executionHost);
    } else {
      unsubscribeNativeChat(this.service.rpcClient(this.executionHost), id, this.executionHost);
    }
  }

  private async load(): Promise<void> {
    this.loading = true;
    // Before any connectivity check: an offline phone must still show the last snapshot.
    const cacheHit = await this.paintCache();
    if (cacheHit) {
      // Cache is on screen: schedule skeleton removal right after the entry animation.
      if (!this.service.isConnected()) {
        this.disconnected = true;
        this.errorText = '连接中断，正在重连…';
        this.loading = false;
        this.runPendingRestore();
        return;
      }
      if (this.session.sessionId.length === 0) {
        this.loading = false;
        this.runPendingRestore();
        return;
      }
      this.backgroundReadHistory();
      return;
    }
    if (!this.service.isConnected()) {
      this.disconnected = true;
      this.errorText = '连接中断，正在重连…';
      this.loading = false;
      this.settleSkeleton();
      this.runPendingRestore();
      return;
    }
    if (this.session.sessionId.length === 0) {
      this.errorText = '该会话没有可读取的 transcript';
      this.loading = false;
      this.settleSkeleton();
      this.runPendingRestore();
      return;
    }
    await this.readHistory();
    this.subscribe();
    this.subscribeApprovals();
    this.loading = false;
    this.settleSkeleton();
    this.runPendingRestore();
  }

  /** Cache is already on screen; fetch the fresh transcript without blocking the skeleton. */
  private backgroundReadHistory(): void {
    this.statusText = '正在同步最新内容…';
    this.readHistory().then((): void => {
      this.subscribe();
      this.subscribeApprovals();
      this.loading = false;
      this.runPendingRestore();
    }, (): void => {
      this.loading = false;
      this.runPendingRestore();
    });
  }

  /** Paint the last snapshot read for this session, so the page opens with content instead of a skeleton. */
  private async paintCache(): Promise<boolean> {
    if (this.session.sessionId.length === 0) {
      return false;
    }
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return false;
    }
    try {
      const cached = await readCachedSnapshot(context, this.executionHost, this.session.sessionId);
      if (cached === null) {
        return false;
      }
      // Schedule the removal before applying the (possibly large) cached snapshot so the
      // 260ms animation budget is not spent inside the synchronous state update.
      this.settleSkeleton();
      this.applySnapshot(cached, this.isStructured());
      this.statusText = '正在同步最新内容…';
      hilog.info(DOMAIN, TAG, 'chat cache painted, items=%{public}d',
        cached.items.length + cached.lines.length);
      return true;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'chat cache paint failed: %{public}s', hostErrorText(err));
      return false;
    }
  }

  private saveCache(snapshot: ChatSnapshot): void {
    const context = this.getUIContext().getHostContext();
    if (context === undefined || this.session.sessionId.length === 0) {
      return;
    }
    writeCachedSnapshot(context, this.executionHost, this.session.sessionId, snapshot);
  }

  private async refresh(): Promise<void> {
    if (this.refreshing) {
      return;
    }
    this.refreshing = true;
    this.closeStream();
    this.closeApprovals();
    this.errorText = '';
    this.sendError = '';
    this.statusText = '正在刷新…';
    this.loading = true;
    await this.readHistory();
    this.subscribe();
    this.subscribeApprovals();
    this.loading = false;
    this.refreshing = false;
    this.runPendingRestore();
  }

  private toast(message: string): void {
    if (message.length === 0) {
      return;
    }
    this.getUIContext().getPromptAction().showToast({ message: message, duration: 2200 });
  }

  // ---- loading ----

  /** 开始计时：加载态至少留到进场动画落地，避免一份快照就闪一下。 */
  private startSkeletonPulse(): void {
    this.skeletonStopped = false;
    this.appearedAt = Date.now();
  }

  /**
   * The transcript is in. 收起居中 loading 只在进场动画落地之后，避免内容在半途弹出；
   * 慢快照就让 loading 一直挂着直到它落地。
   */
  private settleSkeleton(): void {
    if (this.transcriptReady) {
      return;
    }
    this.transcriptReady = true;
    const wait: number = Math.max(0, SKELETON_HOLD_MS - (Date.now() - this.appearedAt));
    this.skeletonHoldTimer = setTimeout((): void => {
      this.skeletonHoldTimer = -1;
      if (this.skeletonStopped) {
        return;
      }
      this.skeletonVisible = false;
      this.loading = false;
      hilog.info(DOMAIN, TAG, 'chat skeleton removed in %{public}dms since entry',
        Date.now() - this.appearedAt);
    }, wait);
  }

  // ---- workspace tab strip ----

  private hasTerminalTab(): boolean {
    for (let i = 0; i < this.tabs.length; i++) {
      if (this.tabs[i].type === 'terminal') {
        return true;
      }
    }
    return false;
  }

  /**
   * The strip earns its space once there is a terminal to reach: a lone terminal tab, or any
   * second tab. Only an agent-only workspace keeps the old header and gets a `终端` entry.
   */
  private showsTabs(): boolean {
    return this.tabs.length > 1 || this.hasTerminalTab();
  }

  private applyTabs(tabs: SessionTab[], activeId: string = ''): void {
    this.tabs = tabs;
    let active = activeId;
    if (active.length === 0) {
      for (let i = 0; i < tabs.length; i++) {
        if (tabs[i].isActive) {
          active = tabs[i].id;
          break;
        }
      }
    }
    this.activeTabId = active;
  }

  private async loadTabs(): Promise<void> {
    if (this.worktreeId.length === 0 || !this.service.isConnected()) {
      return;
    }
    try {
      this.applyTabs(await this.service.listTabs(this.worktreeId, this.executionHost));
      this.tabStreamId = this.service.subscribeTabs(this.worktreeId,
        (tabs: SessionTab[], activeId: string): void => { this.applyTabs(tabs, activeId); },
        this.executionHost);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'session.tabs unavailable: %{public}s',
        err instanceof Error ? err.message : 'unknown');
    }
  }

  private closeTabs(): void {
    if (this.tabStreamId.length === 0) {
      return;
    }
    const id = this.tabStreamId;
    this.tabStreamId = '';
    if (!this.service.isConnected()) {
      return;
    }
    this.service.unsubscribeTabs(this.worktreeId, id, this.executionHost);
  }

  private async pickTab(tab: SessionTab): Promise<void> {
    // Don't skip on tab.id === activeTabId: the host's active tab can differ from the session
    // this page was opened with, and then picking the host-active tab must still switch over.
    if (this.tabBusy || !this.service.isConnected()) {
      return;
    }
    this.tabBusy = true;
    Haptics.soft();
    try {
      this.applyTabs(await this.service.activateTab(this.worktreeId, tab.id, this.executionHost));
    } catch (err) {
      this.tabBusy = false;
      this.getUIContext().getPromptAction().showToast({
        message: '切换标签失败：' + hostErrorText(err)
      });
      return;
    }
    this.tabBusy = false;
    if (tab.type === 'terminal' && tab.terminal.length > 0) {
      this.onOpenTerminal(tab.terminal, tab.title, tab.agent);
    } else if (tab.type === 'agent-session' && tab.sessionId.length > 0 &&
      tab.sessionId !== this.session.sessionId) {
      this.onOpenChatTab(tab);
    }
  }

  private async closeTab(tab: SessionTab): Promise<void> {
    if (this.tabBusy || !this.service.isConnected()) {
      return;
    }
    this.tabBusy = true;
    try {
      this.applyTabs(await this.service.closeTab(this.worktreeId, tab.id, tab.terminal, this.executionHost));
      Haptics.soft();
    } catch (err) {
      this.getUIContext().getPromptAction().showToast({
        message: '关闭标签失败：' + hostErrorText(err)
      });
    }
    this.tabBusy = false;
  }

  private async createTab(): Promise<void> {
    if (this.tabBusy || !this.service.isConnected()) {
      return;
    }
    this.tabBusy = true;
    try {
      const tabs = await this.service.createTerminalTab(this.worktreeId, this.executionHost);
      this.applyTabs(tabs);
      Haptics.success();
    } catch (err) {
      this.getUIContext().getPromptAction().showToast({
        message: '新建终端失败：' + hostErrorText(err)
      });
    }
    this.tabBusy = false;
  }

  // ---- composer sheet: @ files, / commands, model chip ----

  private closeMenu(): void {
    this.menuMode = '';
    this.menuQuery = '';
    this.menuMessage = '';
    this.menuIds = [];
    this.menuTitles = [];
    this.menuSubtitles = [];
    this.fileSearchSeq++;
    this.menuSeq++;
    this.menuBusy = false;
  }

  private menuTitle(): string {
    if (this.menuMode === 'files') {
      return '@ 引用工作区文件';
    }
    if (this.menuMode === 'commands') {
      return '/ 斜杠命令';
    }
    return '选择模型';
  }

  private menuPlaceholder(): string {
    return '搜索文件名或路径';
  }

  private pickMenu(id: string, label: string): void {
    if (this.menuMode === 'files') {
      this.insertToken(this.fileToken(id));
      this.closeMenu();
      return;
    }
    if (this.menuMode === 'commands') {
      this.insertToken('/' + id);
      this.closeMenu();
      return;
    }
    this.pickModel(id, label);
  }

  /** Android's `formatNativeChatFileReference`: `@path`, quoted only when the path needs it. */
  private fileToken(path: string): string {
    if (path.indexOf(' ') < 0 && path.indexOf('@') < 0 && path.indexOf('\t') < 0) {
      return '@' + path;
    }
    return '@"' + path.replace('"', '\\"') + '"';
  }

  /** No caret tracking in ArkUI TextInput; the pick appends at the end like Android's menu tap. */
  private insertToken(token: string): void {
    const base = this.withoutTrigger(this.input);
    const lead = base.length === 0 || base.slice(-1) === ' ' || base.slice(-1) === '\n' ? '' : ' ';
    this.input = base + lead + token + ' ';
  }

  /** Drops the bare `@` / `/` that auto-opened the panel; a real typed token is left alone. */
  private withoutTrigger(base: string): string {
    const last = base.slice(-1);
    if (last !== '@' && last !== '/') {
      return base;
    }
    const before = base.length > 1 ? base.slice(-2, -1) : '';
    return before.length === 0 || before === ' ' || before === '\n' ? base.slice(0, -1) : base;
  }

  /** Typing `@` or `/` keeps its button-less capability: the matching panel opens by itself. */
  private onComposerChange(value: string): void {
    if (!this.canType() || this.menuMode.length > 0 || value.length === 0) {
      return;
    }
    const typed = value.slice(-1);
    if (typed === '@') {
      this.openFilesMenu();
    } else if (typed === '/') {
      this.openCommandsMenu();
    }
  }

  /** 拍照 / 相册 / 文件：one attachment button, three doors. */
  @Builder
  attachMenu() {
    Menu() {
      MenuItem({ content: '拍照' })
        .onClick((): void => { this.pickCamera(); })
      MenuItem({ content: '相册' })
        .onClick((): void => { this.pickImages(); })
      MenuItem({ content: '文件' })
        .onClick((): void => { this.pickFiles(); })
    }
  }

  private openFilesMenu(): void {
    if (this.menuMode === 'files') {
      this.closeMenu();
      return;
    }
    this.menuMode = 'files';
    this.menuQuery = '';
    this.menuMessage = '';
    this.menuIds = [];
    this.menuTitles = [];
    this.menuSubtitles = [];
    if (this.worktreeId.length === 0) {
      this.menuMessage = '这个会话没有可搜索的工作区';
      return;
    }
    Haptics.soft();
    this.loadFilePaths();
  }

  private async loadFilePaths(): Promise<void> {
    const seq = ++this.fileSearchSeq;
    this.menuBusy = true;
    this.menuMessage = '';
    try {
      const paths = await listWorkspaceFilePaths(this.service.rpcClient(this.executionHost),
        this.worktreeId, this.executionHost);
      if (seq !== this.fileSearchSeq || this.menuMode !== 'files') {
        this.menuBusy = false;
        return;
      }
      this.filePaths = paths;
      this.menuBusy = false;
      this.showFileMatches();
    } catch (err) {
      if (seq !== this.fileSearchSeq || this.menuMode !== 'files') {
        this.menuBusy = false;
        return;
      }
      this.menuBusy = false;
      this.menuMessage = '读取文件列表失败：' + hostErrorText(err);
    }
  }

  /** The inventory already drops build noise and leads with source; the query narrows it. */
  private showFileMatches(): void {
    const paths = filterFilePaths(this.filePaths, this.menuQuery, 20);
    const subtitles: string[] = [];
    for (let i = 0; i < paths.length; i++) {
      subtitles.push('');
    }
    this.menuIds = paths;
    this.menuTitles = paths;
    this.menuSubtitles = subtitles;
    if (paths.length === 0 && !this.menuBusy) {
      this.menuMessage = this.menuQuery.trim().length > 0
        ? '没有匹配的文件' : '工作区里没有可引用的文件';
    } else if (paths.length > 0) {
      this.menuMessage = '';
    }
  }

  private onFileQuery(value: string): void {
    this.menuQuery = value;
    this.showFileMatches();
  }

  private async openCommandsMenu(): Promise<void> {
    if (this.menuMode === 'commands') {
      this.closeMenu();
      return;
    }
    this.menuMode = 'commands';
    this.menuQuery = '';
    this.menuMessage = '';
    this.menuIds = [];
    this.menuTitles = [];
    this.menuSubtitles = [];
    if (this.session.sessionId.length === 0) {
      this.menuMessage = '这个会话没有可用的命令';
      return;
    }
    Haptics.soft();
    const seq = ++this.menuSeq;
    this.menuBusy = true;
    try {
      const list = await readSlashCommands(this.service.rpcClient(this.executionHost),
        this.session.sessionId, this.executionHost);
      if (seq !== this.menuSeq || this.menuMode !== 'commands') {
        this.menuBusy = false;
        return;
      }
      const ids: string[] = [];
      const titles: string[] = [];
      const subtitles: string[] = [];
      for (let i = 0; i < list.commands.length; i++) {
        const command: SlashCommand = list.commands[i];
        ids.push(command.name);
        titles.push('/' + command.name);
        const hint = command.description.length > 0
          ? command.description : command.argumentHint;
        subtitles.push(hint);
      }
      this.menuIds = ids;
      this.menuTitles = titles;
      this.menuSubtitles = subtitles;
      if (ids.length === 0) {
        this.menuMessage = list.pending ? '桌面端正在整理命令，稍后重试' : '桌面端没有返回命令列表';
      }
    } catch (err) {
      if (this.menuMode === 'commands') {
        this.menuMessage = '这个会话读不到命令：' + hostErrorText(err);
      }
    }
    this.menuBusy = false;
  }

  private async openModelsMenu(): Promise<void> {
    if (this.menuMode === 'models') {
      this.closeMenu();
      return;
    }
    this.menuMode = 'models';
    this.menuQuery = '';
    this.menuMessage = '';
    this.menuIds = [];
    this.menuTitles = [];
    this.menuSubtitles = [];
    Haptics.soft();
    const seq = ++this.menuSeq;
    this.menuBusy = true;
    try {
      let choices: ModelChoice[] = [];
      let current = this.modelId;
      if (this.isStructured() && this.session.sessionId.length > 0) {
        const options = await readModelOptions(this.service.rpcClient(this.executionHost),
          this.session.sessionId, this.executionHost);
        choices = options.models;
        if (current.length === 0) {
          current = options.currentId;
        }
      } else {
        choices = await readModelCatalog(this.service.rpcClient(this.executionHost),
          this.agentLabel().toLowerCase(), this.worktreeId, this.executionHost);
      }
      if (seq !== this.menuSeq || this.menuMode !== 'models') {
        this.menuBusy = false;
        return;
      }
      this.models = choices;
      if (this.modelId.length === 0 && current.length > 0) {
        this.modelId = current;
      }
      const ids: string[] = [];
      const titles: string[] = [];
      const subtitles: string[] = [];
      for (let i = 0; i < choices.length; i++) {
        ids.push(choices[i].id);
        titles.push(choices[i].label);
        subtitles.push(choices[i].isDefault ? '默认模型' : '');
      }
      this.menuIds = ids;
      this.menuTitles = titles;
      this.menuSubtitles = subtitles;
      if (ids.length === 0) {
        this.menuMessage = '桌面端没有返回模型列表';
      }
    } catch (err) {
      if (this.menuMode === 'models') {
        this.menuMessage = '读取模型失败：' + hostErrorText(err);
      }
    }
    this.menuBusy = false;
  }

  private async pickModel(id: string, label: string): Promise<void> {
    if (this.menuBusy) {
      this.toast('正在处理，请稍候');
      return;
    }
    if (id === this.modelId) {
      this.closeMenu();
      return;
    }
    this.menuBusy = true;
    const client = this.service.rpcClient(this.executionHost);
    let changed = false;
    let message = '';
    try {
      if (this.isStructured() && this.session.sessionId.length > 0) {
        // Android switches a structured chat's model now; the pick also rides the next send.
        const outcome = await setSessionModel(client, this.session.sessionId, this.fence,
          id, this.executionHost);
        changed = outcome.ok;
        message = outcome.ok ? '模型已切换' : '切换失败：' + outcome.message;
      }
      if (!changed) {
        const saved = await saveModelPreference(client, this.agentLabel().toLowerCase(),
          this.session.sessionId, id, this.executionHost);
        changed = saved.ok;
        message = saved.ok ? '已设为默认模型，下一次启动生效' : '保存模型失败：' + saved.message;
      }
    } catch (err) {
      changed = false;
      message = '切换模型失败：' + hostErrorText(err);
    }
    this.menuBusy = false;
    if (changed) {
      this.modelId = id;
      this.modelLabel = label;
      this.closeMenu();
      Haptics.success();
    }
    this.getUIContext().getPromptAction().showToast({ message: message });
  }

  private hostTakesSelection(): boolean {
    return this.service.hostCapabilities(this.executionHost)
      .indexOf('agent-session.send-selection.v1') >= 0;
  }

  /** The model that rides this send; empty keeps the host's current model. */
  private sendSelection(): string {
    return this.modelId.length > 0 && this.hostTakesSelection() ? this.modelId : '';
  }

  private async loadModel(): Promise<void> {
    if (!this.isStructured() || this.session.sessionId.length === 0 ||
      !this.service.isConnected()) {
      return;
    }
    try {
      const options = await readModelOptions(this.service.rpcClient(this.executionHost),
        this.session.sessionId, this.executionHost);
      this.acceptsImages = options.acceptsImages;
      if (options.currentId.length === 0) {
        return;
      }
      this.modelId = options.currentId;
      for (let i = 0; i < options.models.length; i++) {
        if (options.models[i].id === options.currentId) {
          this.modelLabel = options.models[i].label;
          break;
        }
      }
      if (this.modelLabel.length === 0) {
        this.modelLabel = options.currentId;
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'agentSession.options unavailable');
    }
  }

  private async readHistory(): Promise<void> {
    const structured = this.isStructured();
    try {
      const snapshot: ChatSnapshot = await this.service.readChat(
        this.session.agent, this.session.sessionId, this.session.transcriptPath, structured,
        this.executionHost);
      this.applySnapshot(snapshot, structured);
      this.saveCache(snapshot);
    } catch (err) {
      if (isNotConnectedError(err)) {
        // No socket can carry this read (a relayed server rides the primary one): not a bad
        // session, just a gap. handleRestored() retries once the connection is back.
        this.disconnected = true;
        this.errorText = '连接中断，正在重连…';
      } else {
        this.disconnected = false;
        this.errorText = '读取会话失败：' + hostErrorText(err);
      }
      hilog.error(DOMAIN, TAG, 'nativeChat.readSession failed');
      // A cached copy already on screen stays; the banner above it carries the reason.
      this.statusText = '';
    }
  }

  /** Puts a snapshot on screen; shared by the cached copy and the fresh read. */
  private applySnapshot(snapshot: ChatSnapshot, structured: boolean): void {
    if (structured) {
      this.fence = snapshot.fence;
      this.itemOrder = [];
      this.items = new Map();
      for (let i = 0; i < snapshot.items.length; i++) {
        this.upsertItem(snapshot.items[i]);
      }
      this.rebuildMessages();
      this.absorbEchoes(this.messages);
      this.statusText = '';
      this.followNewRows();
      return;
    }
    const lines: ChatLine[] = snapshot.lines;
    const rows: ChatMessageView[] = [];
    for (let i = 0; i < lines.length; i++) {
      const view = new ChatMessageView();
      view.id = 'history-' + i;
      view.role = lines[i].role;
      view.text = lines[i].text;
      rows.push(view);
    }
    this.messages = rows;
    this.absorbEchoes(rows);
    this.statusText = rows.length > 0
      ? (snapshot.hasMore ? '仅显示最近 ' + rows.length + ' 条' : '')
      : '';
    this.followNewRows();
  }

  private subscribe(): void {
    if (!this.service.isConnected()) {
      return;
    }
    const client = this.service.rpcClient(this.executionHost);
    try {
      if (this.isStructured()) {
        this.streamId = subscribeStructuredSession(client, this.session.sessionId,
          (event: StructuredEvent): void => { this.onStructuredEvent(event); }, this.executionHost);
        this.live = true;
        hilog.info(DOMAIN, TAG, 'agentSession.subscribe opened for %{public}s', this.session.sessionId);
        return;
      }
      this.subscriptionId = 'native-chat-' + Date.now() + '-' + Math.floor(Math.random() * 100000);
      this.streamId = subscribeNativeChat(client, this.session.agent, this.session.sessionId,
        this.session.transcriptPath, this.subscriptionId,
        (frame: ChatFrame): void => { this.onFrame(frame); }, this.executionHost);
      this.live = true;
      hilog.info(DOMAIN, TAG, 'nativeChat.subscribe opened %{public}s', this.subscriptionId);
    } catch (err) {
      this.live = false;
      hilog.warn(DOMAIN, TAG, 'session subscribe unavailable');
    }
  }

  /** This chat's address for the host's worker-approval stream; empty for rows without one. */
  private approvalsParty(): string {
    const id = this.session.orcaSessionId.length > 0
      ? this.session.orcaSessionId : this.session.sessionId;
    return workerApprovalParty(id);
  }

  /**
   * Worker prompts live on the host that runs them. A refusal or an older host ends the
   * stream; the structured card below still names a prompt this client cannot answer.
   */
  private subscribeApprovals(): void {
    const party = this.approvalsParty();
    if (party.length === 0 || !this.service.isConnected()) {
      return;
    }
    try {
      const client = this.service.rpcClient(this.executionHost);
      this.approvalStreamId = subscribeWorkerApprovals(client, party,
        (open: WorkerApprovalInfo[]): void => {
          if (this.approvalAnsweredId.length === 0) {
            this.workerApprovals = open;
            return;
          }
          // Hold the answered card locked until the host retires it, like the Android client.
          const kept: WorkerApprovalInfo[] = [];
          let stillOpen = false;
          for (let i = 0; i < open.length; i++) {
            if (open[i].approvalId === this.approvalAnsweredId) {
              stillOpen = true;
            }
            kept.push(open[i]);
          }
          this.workerApprovals = kept;
          if (!stillOpen) {
            this.clearAnsweredApproval();
          }
        },
        (message: string): void => {
          this.approvalStreamId = '';
          this.workerApprovals = [];
          hilog.info(DOMAIN, TAG, 'worker approvals stream closed: %{public}s', message);
        }, this.executionHost);
      hilog.info(DOMAIN, TAG, 'workerApprovals.subscribe opened for %{public}s', party);
    } catch (err) {
      this.approvalStreamId = '';
      hilog.warn(DOMAIN, TAG, 'worker approvals subscribe unavailable');
    }
  }

  private closeApprovals(): void {
    this.workerApprovals = [];
    this.approvalError = '';
    this.approvalPending = '';
    this.structuredPendingId = '';
    this.clearAnsweredApproval();
    if (this.approvalStreamId.length === 0) {
      return;
    }
    const id = this.approvalStreamId;
    this.approvalStreamId = '';
    if (!this.service.isConnected()) {
      return;
    }
    closeWorkerApprovals(this.service.rpcClient(this.executionHost), id, this.executionHost);
  }

  private allows(approval: WorkerApprovalInfo, decision: string): boolean {
    return approval.allowedActions.indexOf(decision) >= 0;
  }

  private clearAnsweredApproval(): void {
    this.approvalAnsweredId = '';
    this.approvalAnsweredLabel = '';
    if (this.approvalDoneTimer !== -1) {
      clearTimeout(this.approvalDoneTimer);
      this.approvalDoneTimer = -1;
    }
  }

  /** Android wording: what is being allowed, for which worker; host title is the fallback. */
  private approvalHeadline(approval: WorkerApprovalInfo): string {
    const worker = approval.workerLabel.length > 0 ? approval.workerLabel : approval.workerHandle;
    if (approval.tool.length > 0 && worker.length > 0) {
      return '允许 ' + worker + ' 使用 ' + approval.tool + '？';
    }
    if (approval.title.length > 0) {
      return approval.title;
    }
    return 'Agent 请求继续';
  }

  private approvalCountdown(approval: WorkerApprovalInfo): string {
    if (approval.expiresAt <= 0) {
      return '';
    }
    const left = Math.floor((approval.expiresAt - this.approvalNow) / 1000);
    if (left <= 0) {
      return '已过期';
    }
    const minutes = Math.floor(left / 60);
    const seconds = left % 60;
    return '剩余 ' + minutes + ':' + (seconds < 10 ? '0' : '') + seconds;
  }

  private approvalMeta(approval: WorkerApprovalInfo): string {
    const parts: string[] = [];
    if (approval.workerLabel.length > 0) {
      parts.push(approval.workerLabel);
    } else if (approval.workerHandle.length > 0) {
      parts.push(approval.workerHandle);
    }
    if (approval.tool.length > 0) {
      parts.push(approval.tool);
    }
    return parts.join(' · ');
  }

  private async answerApproval(approval: WorkerApprovalInfo, decision: string): Promise<void> {
    if (this.approvalBusy || this.approvalAnsweredId.length > 0 || !this.service.isConnected()) {
      return;
    }
    this.approvalBusy = true;
    this.approvalPending = decision;
    this.approvalError = '';
    try {
      await answerWorkerApproval(this.service, this.executionHost, approval, decision);
      const label = decision === DECISION_ALLOW ? '已允许' : '已拒绝';
      this.approvalExpanded = false;
      this.approvalPending = '';
      this.approvalAnsweredId = approval.approvalId;
      this.approvalAnsweredLabel = label;
      // Fallback retire in case the host stream does not emit the removal.
      if (this.approvalDoneTimer !== -1) {
        clearTimeout(this.approvalDoneTimer);
      }
      this.approvalDoneTimer = setTimeout((): void => {
        this.approvalDoneTimer = -1;
        if (this.approvalAnsweredId !== approval.approvalId) {
          return;
        }
        const kept: WorkerApprovalInfo[] = [];
        for (let i = 0; i < this.workerApprovals.length; i++) {
          if (this.workerApprovals[i].approvalId !== approval.approvalId) {
            kept.push(this.workerApprovals[i]);
          }
        }
        this.workerApprovals = kept;
        this.approvalAnsweredId = '';
        this.approvalAnsweredLabel = '';
      }, 2500);
      this.getUIContext().getPromptAction().showToast({ message: label });
      Haptics.success();
      this.onAnswered();
    } catch (err) {
      const reason = hostErrorText(err);
      this.approvalPending = '';
      this.approvalError = '应答失败：' + reason;
      this.getUIContext().getPromptAction().showToast({ message: '应答失败：' + reason });
      hilog.error(DOMAIN, TAG, 'orchestration.approvalAnswer failed: %{public}s', reason);
    }
    this.approvalBusy = false;
  }

  /** Structured stream: snapshot/reset replace the page; batches upsert rows by itemId. */
  private onStructuredEvent(event: StructuredEvent): void {
    if (event.type === 'error') {
      this.live = false;
      this.statusText = '';
      this.errorText = '实时推送中断：' + (event.error.length > 0 ? event.error : '未知错误');
      return;
    }
    if (event.type === 'end') {
      this.live = false;
      this.statusText = '实时推送已结束';
      return;
    }
    if (event.fence > 0) {
      this.fence = event.fence;
    }
    if (event.hasWorking) {
      this.turnActive = event.working;
    }
    const replacing = event.type === 'snapshot' || event.type === 'reset';
    if (replacing) {
      this.itemOrder = [];
      this.items = new Map();
      this.statusText = '';
    }
    for (let i = 0; i < event.items.length; i++) {
      this.upsertItem(event.items[i]);
    }
    this.rebuildMessages();
    this.absorbEchoes(this.messages);
    this.followNewRows();
  }

  private upsertItem(item: StructuredItem): void {
    if (!this.items.has(item.id)) {
      this.itemOrder.push(item.id);
    }
    this.items.set(item.id, item);
  }

  private rebuildMessages(): void {
    const merged: ChatMessageView[] = [];
    let approvalTitle: string = '';
    let approvalDetail: string = '';
    let approvalItemId: string = '';
    let approvalRevision: number = 0;
    let approvalOptions: ApprovalOption[] = [];
    let questions: QuestionPrompt[] = [];
    let questionItemId: string = '';
    let questionRevision: number = 0;
    let questionGrouped: boolean = false;
    for (let i = 0; i < this.itemOrder.length; i++) {
      const item = this.items.get(this.itemOrder[i]);
      if (item !== undefined) {
        merged.push(...item.views);
        // The newest pending approval wins; a resolved revision clears it.
        if (item.approvalTitle.length > 0) {
          approvalTitle = item.approvalTitle;
          approvalDetail = item.approvalDetail;
          approvalItemId = item.id;
          approvalRevision = item.revision;
          approvalOptions = item.approvalOptions;
        }
        if (item.questions.length > 0) {
          questions = item.questions;
          questionItemId = item.id;
          questionRevision = item.revision;
          questionGrouped = item.questionGrouped;
        }
      }
    }
    this.messages = merged;
    this.attachPreviews(this.messages);
    this.structuredApprovalTitle = approvalTitle;
    this.structuredApprovalDetail = approvalDetail;
    this.structuredApprovalItemId = approvalItemId;
    this.structuredApprovalRevision = approvalRevision;
    this.structuredApprovalOptions = approvalOptions;
    this.structuredQuestions = questions;
    this.structuredQuestionItemId = questionItemId;
    this.structuredQuestionRevision = questionRevision;
    this.structuredQuestionGrouped = questionGrouped;
    if (questionItemId !== this.questionDraftItemId) {
      this.questionDraftItemId = questionItemId;
      this.questionPicks = [];
      this.questionTexts = [];
      this.structuredError = '';
    }
  }

  private approvalMuteKey(): string {
    return this.structuredApprovalItemId + ':' + this.structuredApprovalRevision;
  }

  private async answerStructured(option: ApprovalOption): Promise<void> {
    if (this.structuredBusy || this.structuredApprovalItemId.length === 0
      || !this.service.isConnected()) {
      return;
    }
    this.structuredBusy = true;
    this.structuredPendingId = option.id;
    this.structuredError = '';
    const outcome = await respondToApproval(this.service.rpcClient(this.executionHost),
      this.session.sessionId, this.fence, this.structuredApprovalItemId,
      this.structuredApprovalRevision, option.id, this.executionHost);
    this.structuredBusy = false;
    this.structuredPendingId = '';
    if (!outcome.ok) {
      this.structuredError = outcome.message;
      Haptics.soft();
      return;
    }
    Haptics.success();
    this.onAnswered();
    this.refresh();
  }

  // ---- question card: pick options (and optionally type), then answer the host ----

  private pickedOptions(index: number): string[] {
    const prefix = index + '|';
    const out: string[] = [];
    for (let i = 0; i < this.questionPicks.length; i++) {
      const pick = this.questionPicks[i];
      if (pick.indexOf(prefix) === 0) {
        out.push(pick.substring(prefix.length));
      }
    }
    return out;
  }

  private questionPicked(index: number, optionId: string): boolean {
    return this.questionPicks.indexOf(index + '|' + optionId) >= 0;
  }

  private toggleQuestionOption(index: number, optionId: string, multi: boolean): void {
    const key = index + '|' + optionId;
    if (this.questionPicks.indexOf(key) >= 0) {
      this.questionPicks = this.questionPicks.filter((pick: string): boolean => pick !== key);
    } else if (multi) {
      this.questionPicks = this.questionPicks.concat([key]);
    } else {
      this.questionPicks = this.questionPicks
        .filter((pick: string): boolean => pick.indexOf(index + '|') !== 0)
        .concat([key]);
    }
    Haptics.soft();
  }

  private questionText(index: number): string {
    return index < this.questionTexts.length ? this.questionTexts[index] : '';
  }

  private setQuestionText(index: number, value: string): void {
    const next: string[] = this.questionTexts.slice();
    while (next.length <= index) {
      next.push('');
    }
    next[index] = value;
    this.questionTexts = next;
  }

  private groupedAnswersSupported(): boolean {
    return this.service.hostCapabilities(this.executionHost)
      .indexOf('agent-session.question-answers.v1') >= 0;
  }

  private async answerQuestion(): Promise<void> {
    if (this.questionBusy || this.structuredQuestionItemId.length === 0
      || !this.service.isConnected()) {
      return;
    }
    this.structuredError = '';
    const answers: QuestionAnswer[] = [];
    let answered = 0;
    for (let i = 0; i < this.structuredQuestions.length; i++) {
      const prompt = this.structuredQuestions[i];
      const answer = new QuestionAnswer();
      answer.questionId = prompt.id;
      answer.optionIds = this.pickedOptions(i);
      const typed = this.questionText(i).trim();
      if (typed.length > 0) {
        if (prompt.freeTextId.length === 0) {
          this.structuredError = '这个问题只能从选项里选';
          return;
        }
        answer.other = typed;
      }
      const count = answer.optionIds.length + (answer.other.length > 0 ? 1 : 0);
      if (count === 0) {
        if (!prompt.skippable) {
          this.structuredError = '还有问题没有回答';
          return;
        }
      } else if (!prompt.multiSelect && count > 1) {
        this.structuredError = '这个问题只能选一个答案';
        return;
      } else {
        answered++;
      }
      answers.push(answer);
    }
    if (answered === 0) {
      this.structuredError = '先选一个答案';
      return;
    }
    this.questionBusy = true;
    const outcome = await respondToQuestion(this.service.rpcClient(this.executionHost),
      this.session.sessionId, this.fence, this.structuredQuestionItemId,
      this.structuredQuestionRevision, answers, this.structuredQuestionGrouped,
      this.groupedAnswersSupported(), this.executionHost);
    this.questionBusy = false;
    if (!outcome.ok) {
      this.structuredError = outcome.message;
      Haptics.soft();
      return;
    }
    Haptics.success();
    this.onAnswered();
    this.refresh();
  }

  private async stopSession(): Promise<void> {
    if (this.stopping || !this.service.isConnected()) {
      return;
    }
    this.stopping = true;
    this.sendError = '';
    const outcome = await cancelSession(this.service.rpcClient(this.executionHost),
      this.session.sessionId, this.fence,
      this.service.stopsWholeConversation(this.executionHost), this.executionHost);
    this.stopping = false;
    if (!outcome.ok) {
      this.sendError = outcome.message;
      Haptics.soft();
      return;
    }
    Haptics.success();
    this.refresh();
  }

  private onFrame(frame: ChatFrame): void {
    if (frame.type === 'error') {
      this.live = false;
      this.statusText = '';
      this.errorText = '实时推送中断：' + (frame.error.length > 0 ? frame.error : '未知错误');
      return;
    }
    if (frame.type === 'end') {
      this.live = false;
      this.statusText = '实时推送已结束';
      return;
    }
    if (frame.messages.length === 0) {
      return;
    }
    if (frame.type === 'snapshot' || frame.type === 'replacement') {
      this.messages = frame.messages;
      this.attachPreviews(this.messages);
      this.statusText = frame.pending ? '会话正在准备中…' : '';
      this.absorbEchoes(this.messages);
    } else {
      const merged: ChatMessageView[] = this.messages.slice();
      const known: string[] = [];
      for (let i = 0; i < merged.length; i++) {
        known.push(merged[i].id);
      }
      for (let i = 0; i < frame.messages.length; i++) {
        if (known.indexOf(frame.messages[i].id) < 0) {
          merged.push(frame.messages[i]);
        }
      }
      this.messages = merged;
      this.attachPreviews(this.messages);
      this.statusText = '';
      this.absorbEchoes(merged);
    }
    this.followNewRows();
  }

  /** A server row with the same user text retires our optimistic copy. */
  private absorbEchoes(incoming: ChatMessageView[]): void {
    if (this.pending.length === 0) {
      return;
    }
    const kept: ChatMessageView[] = [];
    for (let i = 0; i < this.pending.length; i++) {
      const pending = this.pending[i];
      let matched = false;
      for (let j = 0; j < incoming.length; j++) {
        const row = incoming[j];
        if (row.role !== 'user' || row.isTool || !sameMessageText(row.text, pending.text)) {
          continue;
        }
        // An image-only send has empty text, so the echoed image-ref block is its receipt.
        if (pending.imagePaths.length > 0 && row.imagePaths.length === 0) {
          continue;
        }
        matched = true;
        break;
      }
      if (!matched) {
        kept.push(pending);
      }
    }
    if (kept.length !== this.pending.length) {
      this.pending = kept;
    }
  }

  private displayMessages(): ChatMessageView[] {
    if (this.pending.length === 0) {
      return this.messages;
    }
    const out: ChatMessageView[] = this.messages.slice();
    for (let i = 0; i < this.pending.length; i++) {
      out.push(this.pending[i]);
    }
    return out;
  }

  /** Collapses consecutive tool calls and stamps reasoning durations for the transcript. */
  private groupedMessages(): ChatMessageView[] {
    return prepareChatRows(this.displayMessages());
  }

  /** The agent is mid-turn: spinner/state reads as working. */
  private isWorking(): boolean {
    return this.sending || this.turnActive ||
      this.session.state === 'working' || this.session.state === 'active';
  }

  /** Mid-turn sends are queued as follow-ups when the host advertises the capability. */
  private supportsQueuedFollowUp(): boolean {
    return this.service.supportsQueuedFollowUps(this.executionHost);
  }

  /** The newest assistant prose row: retrying anything older would re-ask a stale prompt. */
  private retryRowId(): string {
    const rows = this.groupedMessages();
    for (let i = rows.length - 1; i >= 0; i--) {
      const row = rows[i];
      if (row.isTool || row.role === 'user' || row.role === 'system' || row.role === 'reasoning') {
        continue;
      }
      return row.text.length > 0 ? row.id : '';
    }
    return '';
  }

  private quoteInto(text: string): void {
    if (text.trim().length === 0) {
      return;
    }
    this.input = withQuote(this.input, text);
    Haptics.soft();
  }

  /**
   * Opening a chat needs no jump: the list rests on the newest row (`stackFromEnd`). This is for
   * landing on a row appended after the list is already up (a send, a live frame).
   */
  private scrollToBottom(): void {
    setTimeout((): void => {
      this.scroller.scrollEdge(Edge.Bottom);
    }, 60);
  }

  /**
   * 新行到达：贴着底部才跟随；用户往上翻过历史就原地不动，绝不把正在看的位置抢走。
   * 判断用 `atBottom`（由 onDidScroll 依 `scroller.isAtEnd()` 维护），不是 appending 后临时算的。
   */
  private followNewRows(): void {
    if (this.atBottom) {
      this.scrollToBottom();
    }
  }

  /** 「回到底部」：scrollEdge 的初速让回落是滑下去而不是瞬移；落底后 onDidScroll 把 atBottom 翻回 true。 */
  private returnToNewest(): void {
    this.scroller.scrollEdge(Edge.Bottom, { velocity: 1800 });
    Haptics.soft();
  }

  private async send(): Promise<void> {
    const text = this.input.trim();
    const attached = this.images;
    const attachedFiles = this.files;
    if ((text.length === 0 && attached.length === 0 && attachedFiles.length === 0)
      || this.sending || this.imageBusy || !this.canType()) {
      return;
    }
    const paths: string[] = [];
    const previews: string[] = [];
    for (let i = 0; i < attached.length; i++) {
      paths.push(attached[i].path);
      previews.push(attached[i].previewUri);
    }
    this.input = '';
    this.images = [];
    this.files = [];
    await this.emit(text, paths, previews, text, attached, attachedFiles, attachedFiles);
  }

  /** Resend a prompt (retry): the draft stays put and comes back untouched if the host refuses. */
  private async retryFrom(row: ChatMessageView): Promise<void> {
    if (this.sending || this.imageBusy || !this.canType()) {
      return;
    }
    const rows = this.displayMessages();
    let index = -1;
    for (let i = 0; i < rows.length; i++) {
      if (rows[i].id === row.id) {
        index = i;
        break;
      }
    }
    if (index < 0) {
      return;
    }
    let prompt: string = '';
    for (let i = index - 1; i >= 0; i--) {
      const prev = rows[i];
      if (prev.role === 'user' && !prev.isTool) {
        prompt = prev.text;
        break;
      }
    }
    if (prompt.trim().length === 0) {
      this.toast('找不到可重发的提问');
      return;
    }
    await this.emit(prompt, [], [], this.input, this.images, [], this.files);
  }

  /** The one send path: optimistic row, fenced send, rollback on refusal. */
  private async emit(text: string, paths: string[], previews: string[],
    failText: string, failImages: PendingChatImage[], files: PendingChatFile[],
    failFiles: PendingChatFile[]): Promise<void> {
    // Older/incapable hosts take no image blocks; the path still reaches the agent as text.
    const withFiles = this.withFileTokens(text, files);
    const usesBlocks = this.acceptsImages || paths.length === 0;
    const wireText = usesBlocks ? withFiles : this.withImagePaths(withFiles, paths);
    const local = new ChatMessageView();
    local.id = 'local-' + Date.now() + '-' + Math.floor(Math.random() * 1000);
    local.role = 'user';
    local.text = wireText;
    local.imagePaths = usesBlocks ? paths : [];
    local.images = previews;
    local.timeMs = Date.now();
    this.pending = this.pending.concat([local]);
    this.sending = true;
    this.sendError = '';
    // 自己发出去的消息一定要看到：无论之前翻到哪，都贴回最新。
    this.atBottom = true;
    this.scrollToBottom();
    Haptics.soft();

    const outcome: SendOutcome = await sendAgentMessage(this.service.rpcClient(this.executionHost),
      this.session.sessionId, wireText, this.fence, this.executionHost, this.sendSelection(),
      usesBlocks ? paths : [], this.supportsQueuedFollowUp() ? QUEUE_IF_ACTIVE_DELIVERY : '');
    this.sending = false;
    if (outcome.ok) {
      const next: ChatMessageView[] = [];
      for (let i = 0; i < this.pending.length; i++) {
        const row = this.pending[i];
        if (row.id === local.id) {
          row.id = 'sent-' + local.timeMs + '-' + i;
        }
        next.push(row);
      }
      this.pending = next;
      this.atBottom = true;
      this.scrollToBottom();
      if (!usesBlocks) {
        this.getUIContext().getPromptAction().showToast({
          message: '当前会话不支持图片消息，已把 ' + paths.length + ' 个图片路径发进正文'
        });
      }
      return;
    }
    const kept: ChatMessageView[] = [];
    for (let i = 0; i < this.pending.length; i++) {
      if (this.pending[i].id !== local.id) {
        kept.push(this.pending[i]);
      }
    }
    this.pending = kept;
    this.input = failText;
    this.images = failImages;
    this.files = failFiles;
    this.sendError = '发送失败：' + outcome.message;
  }

  /** Attaches pending files to the outgoing body as the desktop's `@path` references. */
  private withFileTokens(text: string, files: PendingChatFile[]): string {
    let out = text;
    for (let i = 0; i < files.length; i++) {
      const token = this.fileToken(files[i].path);
      const tail = out.slice(-1);
      const lead = out.length === 0 || tail === ' ' || tail === '\n' ? '' : ' ';
      out = out + lead + token;
    }
    return out;
  }

  /** Fallback body for hosts without image blocks: one raw path per line after the prompt. */
  private withImagePaths(text: string, paths: string[]): string {
    const lines: string[] = text.length > 0 ? [text] : [];
    for (let i = 0; i < paths.length; i++) {
      lines.push(paths[i]);
    }
    return lines.join('\n');
  }

  private async pickImages(): Promise<void> {
    if (this.imageBusy || this.sending || !this.canType() || this.images.length >= 9) {
      return;
    }
    this.imageBusy = true;
    this.sendError = '';
    try {
      const room = 9 - this.images.length;
      const uris = await pickPhotoUris(room > 0 ? room : 1);
      const client = this.service.rpcClient(this.executionHost);
      for (let i = 0; i < uris.length; i++) {
        const uri = uris[i];
        const path = await uploadClipboardImage(client, readUriBase64(uri), this.executionHost);
        const image = new PendingChatImage();
        this.imageSeq++;
        image.id = 'img-' + this.imageSeq;
        image.path = path;
        image.previewUri = uri;
        this.imagePreviews.set(path, uri);
        this.images = this.images.concat([image]);
      }
      Haptics.soft();
    } catch (err) {
      this.sendError = '图片上传失败：' + hostErrorText(err);
      hilog.error(DOMAIN, TAG, 'composer image upload failed');
    }
    this.imageBusy = false;
  }

  /** 拍照：the system camera UI returns one media URI, then the same upload path as the album. */
  private async pickCamera(): Promise<void> {
    if (this.imageBusy || this.sending || !this.canType() || this.images.length >= 9) {
      return;
    }
    this.imageBusy = true;
    this.sendError = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const uri = await pickCameraPhotoUri(context);
      if (uri === undefined) {
        this.imageBusy = false;
        return;
      }
      const client = this.service.rpcClient(this.executionHost);
      const path = await uploadClipboardImage(client, readUriBase64(uri), this.executionHost);
      const image = new PendingChatImage();
      this.imageSeq++;
      image.id = 'img-' + this.imageSeq;
      image.path = path;
      image.previewUri = uri;
      this.imagePreviews.set(path, uri);
      this.images = this.images.concat([image]);
      Haptics.soft();
    } catch (err) {
      this.sendError = '照片上传失败：' + hostErrorText(err);
      hilog.error(DOMAIN, TAG, 'composer camera upload failed');
    }
    this.imageBusy = false;
  }

  /**
   * 文件：the picked document goes through the same clipboard temp-file RPC (which keeps the
   * picked name) and waits as a desktop-style attachment chip. Sending turns each chip into an
   * `@path` token in the body; tapping a chip moves that reference into the text field instead.
   */
  private async pickFiles(): Promise<void> {
    if (this.imageBusy || this.sending || !this.canType()) {
      return;
    }
    this.imageBusy = true;
    this.sendError = '';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const picked = await pickDocuments(context, 5);
      const client = this.service.rpcClient(this.executionHost);
      const added: PendingChatFile[] = [];
      for (let i = 0; i < picked.length; i++) {
        const doc: PickedDocument = picked[i];
        const path = await uploadClipboardImage(client, doc.base64, this.executionHost, doc.name);
        const file = new PendingChatFile();
        this.fileSeq++;
        file.id = 'file-' + this.fileSeq;
        file.name = doc.name.length > 0 ? doc.name : this.fileNameFromPath(path);
        file.path = path;
        added.push(file);
      }
      if (added.length > 0) {
        this.files = this.files.concat(added);
        Haptics.soft();
      }
    } catch (err) {
      this.sendError = '文件上传失败：' + hostErrorText(err);
      hilog.error(DOMAIN, TAG, 'composer file upload failed');
    }
    this.imageBusy = false;
  }

  private fileNameFromPath(path: string): string {
    const slash = Math.max(path.lastIndexOf('/'), path.lastIndexOf('\\'));
    return slash >= 0 && slash < path.length - 1 ? path.substring(slash + 1) : path;
  }

  private removeFile(id: string): void {
    const kept: PendingChatFile[] = [];
    for (let i = 0; i < this.files.length; i++) {
      if (this.files[i].id !== id) {
        kept.push(this.files[i]);
      }
    }
    this.files = kept;
  }

  /** Tap on a chip: drop it and put its `@path` reference in the text field for editing. */
  private attachFileToken(id: string): void {
    if (this.imageBusy || this.sending) {
      return;
    }
    let picked: PendingChatFile | undefined = undefined;
    const kept: PendingChatFile[] = [];
    for (let i = 0; i < this.files.length; i++) {
      if (this.files[i].id === id) {
        picked = this.files[i];
      } else {
        kept.push(this.files[i]);
      }
    }
    if (picked === undefined) {
      return;
    }
    this.files = kept;
    this.insertToken(this.fileToken(picked.path));
    Haptics.soft();
  }

  private removeImage(id: string): void {
    const kept: PendingChatImage[] = [];
    for (let i = 0; i < this.images.length; i++) {
      if (this.images[i].id !== id) {
        kept.push(this.images[i]);
      }
    }
    this.images = kept;
  }

  /**
   * Maps host image paths on transcript rows to something Image can render. A just-sent image
   * hits the in-memory preview first; after an app restart only the host path remains, so it is
   * queued for a lazy re-read and the row keeps its text until (unless) that succeeds.
   */
  private attachPreviews(rows: ChatMessageView[]): void {
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      if (row.imagePaths.length === 0) {
        continue;
      }
      const uris: string[] = [];
      for (let j = 0; j < row.imagePaths.length; j++) {
        const path = row.imagePaths[j];
        const local = this.imagePreviews.get(path);
        const uri = local !== undefined ? local : this.historyImages.get(path);
        if (uri !== undefined) {
          uris.push(uri);
        } else {
          this.requestHistoryImage(path);
        }
      }
      row.images = uris;
    }
  }

  private requestHistoryImage(path: string): void {
    if (this.historyState.get(path) !== undefined) {
      return;
    }
    this.historyState.set(path, 'loading');
    this.historyQueue.push(path);
    this.pumpHistoryImages();
  }

  private pumpHistoryImages(): void {
    while (this.historyActive < HISTORY_IMAGE_PARALLEL && this.historyQueue.length > 0) {
      const path = this.historyQueue.shift();
      if (path === undefined) {
        return;
      }
      this.historyActive++;
      this.loadHistoryImage(path);
    }
  }

  private async loadHistoryImage(path: string): Promise<void> {
    const uri = await readChatImageDataUri(this.service.rpcClient(this.executionHost),
      this.worktreeId, path, this.executionHost);
    this.historyActive--;
    if (uri === null) {
      // Older host or a vanished temp file: keep the row's prose, just never ask again.
      this.historyState.set(path, 'failed');
      this.pumpHistoryImages();
      return;
    }
    this.rememberHistoryImage(path, uri);
    this.historyState.set(path, 'done');
    this.attachPreviews(this.messages);
    // Fresh URIs live on plain row fields; re-assigning the array makes ForEach see the new keys.
    this.messages = this.messages.slice();
    this.pumpHistoryImages();
  }

  private rememberHistoryImage(path: string, uri: string): void {
    if (this.historyImages.get(path) === undefined) {
      this.historyOrder.push(path);
    }
    this.historyImages.set(path, uri);
    while (this.historyOrder.length > HISTORY_IMAGE_LIMIT) {
      const oldest = this.historyOrder.shift();
      if (oldest === undefined) {
        return;
      }
      this.historyImages.delete(oldest);
    }
  }

  @Builder
  header() {
    Row({ space: 10 }) {
      IconButton({
        icon: $r('sys.symbol.chevron_left'),
        label: '返回',
        onTap: this.onBack
      })
      Column({ space: 2 }) {
        Row({ space: 6 }) {
          AgentMark({ agent: this.agentLabel(), markSize: 16 })
          Text(this.title())
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        Row({ space: 5 }) {
          Circle({ width: 8, height: 8 })
            .fill(this.headerDot())
          Text(this.subtitle())
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      // 与会话列表行共用 id：推入时标题块从行位置长上来，返回时收回。
      .geometryTransition(this.session.paneKey.length > 0 ? 'chat-head-' + this.session.paneKey : '')

      if (this.tabs.length > 0 && !this.showsTabs()) {
        Text('终端')
          .fontSize(11)
          .fontColor($r('app.color.ink_soft'))
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(14)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .systemMaterial(glassThin())
          .border({ width: 1, color: $r('app.color.card_border') })
          .enabled(!this.tabBusy)
          .onClick((): void => { this.createTab(); })
      }

      IconButton({
        icon: $r('sys.symbol.arrow_clockwise'),
        label: '刷新',
        spinning: this.refreshing,
        onTap: (): void => { this.refresh(); }
      })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: this.topInset() + 8, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassThin())
    .border({ width: { bottom: 1 }, color: $r('app.color.header_border') })
  }

  /**
   * 加载态与首页一致：渐变底上居中一个 LoadingProgress + 一行文案，替代原先的骨架屏。
   * 快照到达（settleSkeleton 的 hold 结束后）平滑切到消息列表。
   */
  @Builder
  loadingState() {
    Column({ space: 12 }) {
      LoadingProgress()
        .width(40)
        .height(40)
        .color($r('app.color.ink'))
      Text('正在加载会话…')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  emptyState() {
    Column() {
      Stack() {
        AgentMark({ agent: this.agentLabel(), markSize: 34 })
      }
      .width(64)
      .height(64)
      .borderRadius(20)
      .backgroundColor($r('app.color.subtle'))
      .border({ width: 1, color: $r('app.color.card_border') })

      Text('还没有消息')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .margin({ top: 18 })
      Text('发一句话，Agent 会在这里回复。')
        .fontSize(13)
        .lineHeight(20)
        .fontColor($r('app.color.muted'))
        .textAlign(TextAlign.Center)
        .margin({ top: 8 })
      Text('桌面端这个会话的后续也会实时同步过来。')
        .fontSize(12)
        .lineHeight(18)
        .fontColor($r('app.color.faint'))
        .textAlign(TextAlign.Center)
        .margin({ top: 4 })
      if (this.session.state === 'structured') {
        Text('结构化会话：手机端只读查看，发送会走 Agent 的插话通道。')
          .fontSize(11.5)
          .lineHeight(17)
          .fontColor($r('app.color.faint'))
          .textAlign(TextAlign.Center)
          .margin({ top: 14 })
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ left: 40, right: 40 })
  }

  @Builder
  errorState() {
    Column() {
      Stack() {
        Text('!')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.error_icon'))
      }
      .width(64)
      .height(64)
      .borderRadius(20)
      .backgroundColor($r('app.color.error_surface'))
      .border({ width: 1, color: $r('app.color.error_border') })

      Text(this.disconnected ? '连接中断' : '读取会话失败')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .margin({ top: 18 })
      Text(this.errorText)
        .fontSize(12.5)
        .lineHeight(19)
        .fontColor($r('app.color.muted'))
        .textAlign(TextAlign.Center)
        .margin({ top: 8 })
      Button('重新读取')
        .height(40)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.on_primary_action'))
        .backgroundColor($r('app.color.primary_action'))
        .borderRadius(20)
        .padding({ left: 22, right: 22 })
        .margin({ top: 18 })
        .onClick((): void => { this.refresh(); })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ left: 40, right: 40 })
  }

  /**
   * `stackFromEnd` is the whole point: the newest row is the first frame, so opening a long chat
   * never paints from the top and then jolts down to the bottom.
   */
  @Builder
  transcript() {
    List({ scroller: this.scroller, space: ROW_GAP }) {
      if (this.statusText.length > 0) {
        ListItem() {
          Row() {
            Text(this.statusText)
              .fontSize(11)
              .fontColor($r('app.color.faint'))
              .textAlign(TextAlign.Center)
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(10)
              .backgroundColor($r('app.color.subtle'))
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
        }
      }
      // 列表钉在最新一行：真行一落就在眼前，下方不再留占位；空会话的骨架走 build 里的单独分支。
      ForEach(this.groupedMessages(), (row: ChatMessageView, index: number): void => {
        ListItem() {
          if (row.role === PROCESS_GROUP_ROLE) {
            ProcessGroupRow({ message: row })
          } else if (row.role === TOOL_GROUP_ROLE) {
            ToolGroupRow({ message: row })
          } else if (row.isTool) {
            ToolRow({ message: row })
          } else if (row.role === 'reasoning') {
            ReasoningRow({ message: row, thinkMs: row.thinkMs })
          } else if (row.role === 'user') {
            UserRow({
              message: row,
              onQuote: (text: string): void => { this.quoteInto(text); }
            })
          } else if (row.role === 'system') {
            SystemRow({ message: row })
          } else {
            AgentRow({
              message: row,
              agentLabel: this.agentLabel(),
              canRetry: row.id === this.retryRowId(),
              onQuote: (text: string): void => { this.quoteInto(text); },
              onRetry: (): void => { this.retryFrom(row); }
            })
          }
        }
      }, (row: ChatMessageView): string => rowKey(row))
      // Bottom air is a tail spacer, not List padding, so it scrolls with the rows like before.
      ListItem() {
        Row().height(64)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 14, right: 14, top: 10 })
    .stackFromEnd(true)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    // 滚动停下来才让透镜重抓一次底纹；滚动中不抓，避免逐帧 getSync。
    .onScrollStop((): void => { this.lensKey++; })
    // 贴底与否只在这里翻转，新消息到达时据此决定跟不跟随，避免抢走用户正在看的历史。
    .onDidScroll((): void => {
      const at: boolean = this.scroller.isAtEnd();
      if (at !== this.atBottom) {
        this.atBottom = at;
      }
    })
  }

  /** Above the composer: an answerable worker prompt first, else this chat's own agent prompt. */
  @Builder
  approvalCard() {
    if (this.workerApprovals.length > 0) {
      this.workerApprovalCard(this.workerApprovals[0])
    } else if (this.structuredApprovalTitle.length > 0
      && this.approvalMuteKey() !== this.structuredApprovalMuted) {
      this.structuredApprovalCard()
    }
  }

  @Builder
  workerApprovalCard(approval: WorkerApprovalInfo) {
    Column({ space: 8 }) {
      Row({ space: 7 }) {
        Text('⚠')
          .fontSize(13)
          .fontColor($r('app.color.notice_warning'))
        Text('审批请求')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.notice_warning'))
        if (this.workerApprovals.length > 1) {
          Text('共 ' + this.workerApprovals.length + ' 条待处理')
            .fontSize(10)
            .fontColor($r('app.color.faint'))
        }
        Blank()
        if (this.approvalCountdown(approval).length > 0) {
          Text(this.approvalCountdown(approval))
            .fontSize(10)
            .fontColor(this.approvalCountdown(approval) === '已过期'
              ? $r('app.color.error_text') : $r('app.color.faint'))
        }
      }
      .width('100%')

      Text(this.approvalHeadline(approval))
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .width('100%')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      if (this.approvalMeta(approval).length > 0) {
        Text(this.approvalMeta(approval))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      if (approval.reason.length > 0) {
        Text(approval.reason)
          .fontSize(11.5)
          .lineHeight(17)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      if (approval.detail.length > 0) {
        Row({ space: 6 }) {
          Text(this.approvalExpanded ? approval.detail : previewLine(approval.detail, 120))
            .fontSize(11.5)
            .lineHeight(17)
            .fontColor($r('app.color.faint'))
            .layoutWeight(1)
            .maxLines(this.approvalExpanded ? 12 : 1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (approval.detail.length > 120) {
            Text(this.approvalExpanded ? '收起' : '展开')
              .fontSize(11)
              .fontColor($r('app.color.session_accent_text'))
              .onClick((): void => { this.approvalExpanded = !this.approvalExpanded; })
          }
        }
        .width('100%')
      }

      if (this.approvalError.length > 0) {
        Text(this.approvalError)
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
      }

      if (this.approvalAnsweredId === approval.approvalId) {
        Row({ space: 8 }) {
          LoadingProgress()
            .width(16)
            .height(16)
            .color($r('app.color.muted'))
          Text(this.approvalAnsweredLabel + '，等待电脑端确认…')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ top: 2, bottom: 2 })
      } else {
        Row({ space: 10 }) {
          Button() {
            Row({ space: 6 }) {
              if (this.approvalPending === DECISION_DENY) {
                LoadingProgress()
                  .width(14)
                  .height(14)
                  .color($r('app.color.error_text'))
              }
              Text(this.approvalPending === DECISION_DENY ? '拒绝中…' : '拒绝')
                .fontSize(13)
                .fontColor($r('app.color.error_text'))
            }
          }
          .layoutWeight(1)
          .height(38)
          .backgroundColor($r('app.color.subtle'))
          .border({ width: 1, color: $r('app.color.card_border') })
          .borderRadius(19)
          .enabled(!this.approvalBusy && this.allows(approval, DECISION_DENY))
          .opacity(this.allows(approval, DECISION_DENY) ? 1 : 0.4)
          .onClick((): void => { this.answerApproval(approval, DECISION_DENY); })
          Button() {
            Row({ space: 6 }) {
              if (this.approvalPending === DECISION_ALLOW) {
                LoadingProgress()
                  .width(14)
                  .height(14)
                  .color($r('app.color.on_primary_action'))
              }
              Text(this.approvalPending === DECISION_ALLOW ? '允许中…' : '允许')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.on_primary_action'))
            }
          }
          .layoutWeight(1)
          .height(38)
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(19)
          .enabled(!this.approvalBusy && this.allows(approval, DECISION_ALLOW))
          .opacity(this.allows(approval, DECISION_ALLOW) ? 1 : 0.4)
          .onClick((): void => { this.answerApproval(approval, DECISION_ALLOW); })
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .margin({ left: 14, right: 14, top: 6, bottom: 2 })
    .borderRadius(16)
    .backgroundColor($r('app.color.raised'))
    .border({ width: 1, color: $r('app.color.notice_warning') })
  }

  /** The agent's question: options and, when offered, a typed answer, answered in place. */
  @Builder
  questionCard() {
    if (this.structuredQuestions.length > 0) {
      Column({ space: 8 }) {
        Row({ space: 7 }) {
          Text('?')
            .fontSize(11)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.on_primary_action'))
            .textAlign(TextAlign.Center)
            .width(18)
            .height(18)
            .borderRadius(6)
            .backgroundColor($r('app.color.active_dot'))
          Text(this.structuredQuestions.length > 1
            ? 'Agent 问了 ' + this.structuredQuestions.length + ' 个问题'
            : 'Agent 在等你回答')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.muted'))
          Blank()
          if (this.questionBusy) {
            LoadingProgress()
              .width(14)
              .height(14)
              .color($r('app.color.muted'))
          }
        }
        .width('100%')

        ForEach(this.structuredQuestions, (prompt: QuestionPrompt, index: number): void => {
          Column({ space: 5 }) {
            if (prompt.header.length > 0) {
              Text(prompt.header)
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.faint'))
                .width('100%')
            }
            Text(prompt.question)
              .fontSize(13.5)
              .lineHeight(19)
              .fontColor($r('app.color.ink'))
              .width('100%')
            if (prompt.options.length > 0) {
              Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
                ForEach(prompt.options, (option: ApprovalOption): void => {
                  Text(option.label)
                    .fontSize(12)
                    .fontWeight(this.questionPicked(index, option.id) ? FontWeight.Medium : FontWeight.Normal)
                    .fontColor(this.questionPicked(index, option.id)
                      ? $r('app.color.on_primary_action') : $r('app.color.ink_soft'))
                    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                    .borderRadius(13)
                    .backgroundColor(this.questionPicked(index, option.id)
                      ? $r('app.color.primary_action') : $r('app.color.subtle'))
                    .border({ width: this.questionPicked(index, option.id) ? 0 : 1,
                      color: $r('app.color.card_border') })
                    .onClick((): void => {
                      this.toggleQuestionOption(index, option.id, prompt.multiSelect);
                    })
                }, (option: ApprovalOption): string => option.id)
              }
              .width('100%')
            }
            if (prompt.freeTextId.length > 0) {
              TextInput({
                text: this.questionText(index),
                placeholder: prompt.freePlaceholder.length > 0 ? prompt.freePlaceholder : '也可以直接输入回答'
              })
                .fontSize(12)
                .fontColor($r('app.color.ink'))
                .placeholderColor($r('app.color.faint'))
                .backgroundColor($r('app.color.subtle'))
                .borderRadius(10)
                .padding({ left: 10, right: 10 })
                .height(34)
                .width('100%')
                .enabled(!this.questionBusy)
                .onChange((value: string): void => { this.setQuestionText(index, value); })
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }, (prompt: QuestionPrompt, index: number): string => index + '|' + prompt.id)

        if (this.structuredError.length > 0) {
          Text(this.structuredError)
            .fontSize(11)
            .fontColor($r('app.color.error_text'))
            .width('100%')
        }

        Row({ space: 8 }) {
          Blank()
          Text(this.questionBusy ? '提交中…' : '提交回答')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.on_primary_action'))
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(12)
            .backgroundColor($r('app.color.primary_action'))
            .opacity(this.questionBusy ? 0.5 : 1)
            .enabled(!this.questionBusy)
            .onClick((): void => { this.answerQuestion(); })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })
      .margin({ left: 14, right: 14, top: 6, bottom: 2 })
      .borderRadius(16)
      .backgroundColor($r('app.color.raised'))
      .border({ width: 1, color: $r('app.color.active_dot') })
      .shadow({ radius: 14, color: $r('app.color.shadow'), offsetY: 3 })
    }
  }

  /** This chat's own agent prompt: one button per answer the host offers. */
  @Builder
  structuredApprovalCard() {
    Column({ space: 7 }) {
      Row({ space: 7 }) {
        Text('⚠')
          .fontSize(13)
          .fontColor($r('app.color.notice_warning'))
        Text('Agent 在等待审批')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.notice_warning'))
        Blank()
        Text('待应答')
          .fontSize(10)
          .fontColor($r('app.color.faint'))
        if (this.structuredApprovalDetail.length > 0) {
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(12)
            .fontColor([$r('app.color.faint')])
            .rotate({ angle: this.structuredApprovalExpanded ? 90 : 0 })
            .animation({ curve: SPRING_SOFT })
        }
      }
      .width('100%')
      .onClick((): void => {
        if (this.structuredApprovalDetail.length === 0) {
          return;
        }
        Haptics.soft();
        this.structuredApprovalExpanded = !this.structuredApprovalExpanded;
      })

      Text(this.structuredApprovalTitle)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .width('100%')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      if (this.structuredApprovalDetail.length > 0) {
        Text(this.structuredApprovalExpanded
          ? this.structuredApprovalDetail : approvalDetailPreview(this.structuredApprovalDetail))
          .fontSize(11.5)
          .lineHeight(17)
          .fontColor($r('app.color.muted'))
          .fontFamily(this.structuredApprovalExpanded ? 'monospace' : '')
          .width('100%')
          .maxLines(this.structuredApprovalExpanded ? 200 : 3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .copyOption(CopyOptions.LocalDevice)
      }

      if (this.structuredError.length > 0) {
        Text(this.structuredError)
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
      }

      if (this.structuredApprovalOptions.length > 0) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          ForEach(this.structuredApprovalOptions, (option: ApprovalOption): void => {
            Button() {
              Row({ space: 6 }) {
                if (this.structuredPendingId === option.id) {
                  LoadingProgress()
                    .width(14)
                    .height(14)
                    .color(option.intent.indexOf('allow') === 0
                      ? $r('app.color.on_primary_action') : $r('app.color.error_text'))
                }
                Text(this.structuredPendingId === option.id ? '处理中…' : option.label)
                  .fontSize(13)
                  .fontWeight(option.intent.indexOf('allow') === 0 ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(option.intent.indexOf('allow') === 0
                    ? $r('app.color.on_primary_action') : $r('app.color.error_text'))
              }
            }
              .height(38)
              .backgroundColor(option.intent.indexOf('allow') === 0
                ? $r('app.color.primary_action') : $r('app.color.subtle'))
              .border({ width: option.intent.indexOf('allow') === 0 ? 0 : 1, color: $r('app.color.card_border') })
              .borderRadius(19)
              .padding({ left: 18, right: 18 })
              .enabled(!this.structuredBusy)
              .opacity(this.structuredBusy ? (this.structuredPendingId === option.id ? 0.85 : 0.5) : 1)
              .onClick((): void => { this.answerStructured(option); })
          }, (option: ApprovalOption): string => option.id + '|' + this.structuredPendingId)
        }
        .width('100%')
      } else {
        Row({ space: 8 }) {
          Text('这台电脑没有给出可选项，请到电脑上的 Orca 处理。')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .layoutWeight(1)
          Text('知道了')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .onClick((): void => { this.structuredApprovalMuted = this.approvalMuteKey(); })
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .margin({ left: 14, right: 14, top: 6, bottom: 2 })
    .borderRadius(16)
    .backgroundColor($r('app.color.raised'))
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  /** Send button: outline when empty, filled when ready; spinner while the send RPC runs. */
  @Builder
  sendButton() {
    Stack() {
      SymbolGlyph($r('sys.symbol.arrow_up'))
        .fontSize(20)
        .fontColor([this.sendReady() ? $r('app.color.on_primary_action') : $r('app.color.faint')])
        .opacity(this.sending ? 0 : 1)
        .scale({ x: this.sending ? 0.55 : 1, y: this.sending ? 0.55 : 1 })

      if (this.sending) {
        LoadingProgress()
          .width(20)
          .height(20)
          .color(this.sendReady()
            ? $r('app.color.on_primary_action') : $r('app.color.primary_action'))
      }
    }
    .width(44)
    .height(44)
    .borderRadius(22)
    // 空心圆 → 实心发送：只靠底色和描边交接，形状本身在 SPRING 里保持连续。
    .backgroundColor(this.sendReady() ? $r('app.color.primary_action') : Color.Transparent)
    .border({ width: this.sendReady() ? 0 : 1.5, color: $r('app.color.input_border') })
    .scale({ x: this.sendReady() ? 1.04 : 1, y: this.sendReady() ? 1.04 : 1 })
    .animation({ curve: SPRING })
    .enabled(this.sendReady())
    .onClick((): void => {
      this.send();
    })
  }

  /** Stop button: always reachable while the agent works, also when a follow-up is typed. */
  @Builder
  stopButton() {
    Stack() {
      SymbolGlyph($r('sys.symbol.stop_circle_fill'))
        .fontSize(18)
        .fontColor([$r('app.color.on_primary_action')])
        .opacity(this.stopping ? 0 : 1)
        .scale({ x: this.stopping ? 0.55 : 1, y: this.stopping ? 0.55 : 1 })

      if (this.stopping) {
        LoadingProgress()
          .width(20)
          .height(20)
          .color($r('app.color.on_primary_action'))
      }
    }
    .width(44)
    .height(44)
    .borderRadius(22)
    .backgroundColor($r('app.color.primary_action'))
    .scale({ x: this.stopping ? 0.94 : 1, y: this.stopping ? 0.94 : 1 })
    .animation({ curve: SPRING })
    .enabled(!this.stopping && this.canType())
    .onClick((): void => {
      this.stopSession();
    })
  }

  @Builder
  composer() {
    Column() {
      if (this.sendError.length > 0) {
        Row({ space: 8 }) {
          Text('!')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.error_icon'))
          Text(this.sendError)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 7, bottom: 7 })
        .margin({ bottom: 8 })
        .borderRadius(12)
        .backgroundColor($r('app.color.error_surface'))
        .border({ width: 1, color: $r('app.color.error_border') })
      }

      if (this.menuMode.length > 0) {
        ComposerSheet({
          title: this.menuTitle(),
          showQuery: this.menuMode === 'files',
          query: this.menuQuery,
          placeholder: this.menuPlaceholder(),
          busy: this.menuBusy,
          message: this.menuMessage,
          ids: this.menuIds,
          titles: this.menuTitles,
          subtitles: this.menuSubtitles,
          selectedId: this.menuMode === 'models' ? this.modelId : '',
          onQuery: (value: string): void => { this.onFileQuery(value); },
          onPick: (id: string, label: string): void => { this.pickMenu(id, label); },
          onClose: (): void => { this.closeMenu(); }
        })
      }

      if (this.files.length > 0 || this.images.length > 0 || this.imageBusy) {
        Column({ space: 8 }) {
          if (this.files.length > 0) {
            FileChips({
              files: this.files,
              onTap: (id: string): void => { this.attachFileToken(id); },
              onRemove: (id: string): void => { this.removeFile(id); }
            })
          }
          if (this.images.length > 0 || this.imageBusy) {
            ImageChips({
              images: this.images,
              busy: this.imageBusy,
              onRemove: (id: string): void => { this.removeImage(id); }
            })
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 780 })
        .padding({ left: 14, right: 14, bottom: 8 })
      }

      Column() {
        TextArea({ text: $$this.input, placeholder: this.placeholder() })
          .width('100%')
          .fontSize(15)
          .lineHeight(21)
          .fontColor($r('app.color.ink'))
          .placeholderColor($r('app.color.faint'))
          .backgroundColor(Color.Transparent)
          .borderRadius(0)
          .padding({ left: 14, right: 14, top: 9, bottom: 2 })
          .maxLines(5)
          .constraintSize({ minHeight: this.composerFocused ? 54 : 40, maxHeight: 126 })
          .enabled(this.canType())
          .animation({ curve: SPRING_SOFT })
          .onFocus((): void => { this.composerFocused = true; })
          .onBlur((): void => { this.composerFocused = false; })
          .onChange((value: string): void => { this.onComposerChange(value); })

        Row({ space: 6 }) {
          // One attachment button for 拍照 / 相册 / 文件; @ and / open their panels from the text field.
          Stack() {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(19)
              .fontColor([this.imageBusy ? $r('app.color.faint') : $r('app.color.ink_soft')])
          }
          .width(44)
          .height(44)
          .borderRadius(22)
          .backgroundColor($r('app.color.subtle'))
          .alignContent(Alignment.Center)
          .scale({ x: this.pressedAction === 'attach' ? PRESS_SCALE : 1,
            y: this.pressedAction === 'attach' ? PRESS_SCALE : 1 })
          .animation({ curve: SPRING_SOFT })
          .enabled(this.canType() && !this.imageBusy)
          .onTouch((event: TouchEvent): void => {
            if (event.type === TouchType.Down) {
              this.pressedAction = 'attach';
            } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
              this.pressedAction = '';
            }
          })
          .bindMenu(this.attachMenu())
            // The chip keeps to the tool row; the send/stop button owns the right edge.
            Text(this.modelLabel.length > 0 ? this.modelLabel : '模型')
              .fontSize(11)
              .fontColor(this.modelLabel.length > 0
                ? $r('app.color.ink_soft') : $r('app.color.faint'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: 132 })
              .height(32)
              .padding({ left: 8, right: 8 })
              .borderRadius(10)
              .backgroundColor(this.menuMode === 'models'
                ? $r('app.color.subtle') : Color.Transparent)
              .border({ width: 1, color: $r('app.color.card_border') })
              .scale({ x: this.pressedAction === 'models' ? PRESS_SCALE : 1,
                y: this.pressedAction === 'models' ? PRESS_SCALE : 1 })
              .animation({ curve: SPRING_SOFT })
              .onTouch((event: TouchEvent): void => {
                if (event.type === TouchType.Down) {
                  this.pressedAction = 'models';
                } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                  this.pressedAction = '';
                }
              })
              .onClick((): void => { this.openModelsMenu(); })

            Blank()

            // While the agent works, Stop stays rightmost and a typed follow-up
            // slides in beside it as a send button — mid-turn sends are queued
            // by the host instead of replacing the stop control.
            if (this.showStop()) {
              if (this.hasDraft()) {
                this.sendButton()
              }
              this.stopButton()
            } else if (this.hasDraft() || this.sending) {
              this.sendButton()
            } else {
              Stack() {
                SymbolGlyph($r('sys.symbol.mic'))
                  .fontSize(19)
                  .fontColor([$r('app.color.ink_soft')])
              }
              .width(44)
              .height(44)
              .borderRadius(22)
              .backgroundColor($r('app.color.subtle'))
              .alignContent(Alignment.Center)
              .onClick((): void => { this.toast('语音输入暂不支持'); })
            }
          }
          .width('100%')
          .padding({ left: 8, right: 8, top: 2, bottom: 8 })
          .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .constraintSize({ maxWidth: 780 })
      .backgroundColor($r('app.color.raised'))
      // 空态是细边横条；聚焦时弹性变圆，并换上半透明玻璃边。
      .borderRadius(this.composerFocused ? 24 : 20)
      .border({ width: 1, color: this.composerFocused
        ? $r('app.color.card_border') : $r('app.color.input_border') })
      .shadow(this.composerFocused
        ? { radius: 18, color: $r('app.color.shadow'), offsetY: 4 } : { radius: 0, color: Color.Transparent })
      .clip(true)
      .animation({ curve: SPRING_SOFT })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
    .padding({ left: 16, right: 16, top: 8, bottom: this.bottomInset() + 10 })
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: { top: 1 }, color: $r('app.color.card_border') })
  }

  build() {
    Column() {
      this.header()

      if (this.showsTabs()) {
        Column() {
          SessionTabsBar({
            tabs: this.tabs,
            activeId: this.activeTabId,
            glassSrcId: CHAT_BACKDROP_ID,
            glassKey: this.lensKey,
            onPick: (tab: SessionTab): void => { this.pickTab(tab); },
            onClose: (tab: SessionTab): void => { this.closeTab(tab); },
            onCreate: (): void => { this.createTab(); }
          })
        }
        .width('100%')
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassThin())
        .border({ width: { bottom: 1 }, color: $r('app.color.header_border') })
      }

      if (this.errorText.length > 0 && this.displayMessages().length > 0) {
        Row({ space: 8 }) {
          Text('!')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.error_icon'))
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(BANNER_RETRY)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .onClick((): void => { this.refresh(); })
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .margin({ left: 14, right: 14, top: 6 })
        .borderRadius(12)
        .backgroundColor($r('app.color.error_surface'))
        .border({ width: 1, color: $r('app.color.error_border') })
      }

      Stack({ alignContent: Alignment.Bottom }) {
        if (this.errorText.length > 0 && this.displayMessages().length === 0) {
          this.errorState()
        } else if (this.displayMessages().length === 0 && this.skeletonVisible) {
          this.loadingState()
        } else if (this.displayMessages().length === 0) {
          this.emptyState()
        } else {
          this.transcript()
          Column()
            .width('100%')
            .height(56)
            .linearGradient({ angle: 180, colors: FADE_STOPS })
            .hitTestBehavior(HitTestMode.None)
          // 用户往上翻历史、不在底部时的「回到底部」：轻量玻璃icon按钮，点了才回去。
          if (!this.atBottom) {
            Column() {
              Row() {
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(18)
                  .fontColor([$r('app.color.ink')])
              }
              .width(40)
              .height(40)
              .justifyContent(FlexAlign.Center)
              .borderRadius(20)
              .backgroundBlurStyle(GLASS_BLUR_THIN)
              .systemMaterial(glassThin())
              .border({ width: 1, color: $r('app.color.card_border') })
              .shadow({ radius: 14, color: $r('app.color.shadow'), offsetY: 6 })
              .onClick((): void => { this.returnToNewest(); })
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.End)
            .alignItems(HorizontalAlign.End)
            .padding({ right: 16, bottom: 18 })
            .hitTestBehavior(HitTestMode.None)
            .transition(TransitionEffect.OPACITY.animation({ duration: 180 }))
          }
        }
      }
      .width('100%')
      .layoutWeight(1)

      this.questionCard()
      this.approvalCard()
      this.composer()
    }
    .width('100%')
    .height('100%')
    // 进场：从右侧一点滑入 + 淡入，走 SPRING 隐式动画；替代系统整页平移那种硬切感。
    .opacity(this.enterT)
    .translate({ x: (1 - this.enterT) * 56 })
    .animation({ curve: curves.springMotion(0.5, 0.85) })
  }
}