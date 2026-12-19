/** Bot panel aligned with Android: header + 事项/聊天/文件 segmented tabs; settings stays behind the gear. */
import { promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BotRow, SessionRef, WorkspaceRow, botWorkspaces, relativeTime, AgentSession } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  BotConfig, deleteBot, openBotChat, readBot, agentLabel, permissionModeLabel, savePaused
} from '../../orca/app/botApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { lookAroundEveryLabel, staleDayLabel, tidyUpEveryLabel } from '../../orca/app/botSettingsApi';
import {
  BotItemGroupInfo, BotItemInfo, BotItemsOptions, BotItemsPageInfo, isItemUnseen, markBotItemsOpened,
  readBotItems
} from '../../orca/app/botItemsApi';
import { AutomationRow, readBotActivity } from '../../orca/app/botActivityApi';
import { setAutomationEnabled } from '../../orca/app/automationApi';
import { buildDemoBotItems } from '../../orca/app/demoData';
import { itemGroupFoldedByDefault, itemGroupTitle, itemStatusText } from '../../orca/app/androidLayout';
import { BotAvatar } from '../../orca/ui/BotAvatar';
import { StateMark, ItemStatusGlyph } from '../../orca/ui/StatusDot';
import { GLASS_BLUR, glassSurface, OrcaBackdrop, PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BOT_CARD_RADIUS, BOT_ROW_ICON_BG } from './BotPageHeader';
import { BotChatsSection } from './BotChatsSection';
import { BotItemDetailPage } from './BotItemDetailPage';
import { FilesPage } from '../FilesPage';

const PAGE_IDENTITY: string = 'identity';
const PAGE_PERMISSIONS: string = 'permissions';
const PAGE_WHO_CAN_ASK: string = 'who-can-ask';
const PAGE_CONNECTORS: string = 'connectors';
const PAGE_TOOLS: string = 'tools';
const PAGE_COMPUTER: string = 'computer';
const PAGE_AGENT: string = 'agent';
const PAGE_ITEMS: string = 'items';
const PAGE_LOOK_AROUND: string = 'look-around';
const PAGE_TIDY_UP: string = 'tidy-up';
const PAGE_MEMORY: string = 'memory';
const PAGE_SOUL: string = 'soul';
const PAGE_NOTIFICATIONS: string = 'notifications';
const PAGE_SKILLS: string = 'skills';
const PAGE_STALE: string = 'stale';
const PAGE_ACTIVITY: string = 'activity';
const PAGE_WEBHOOKS: string = 'webhooks';
const PAGE_GROUPS: string = 'groups';
const PAGE_SHARE: string = 'share';

const TAB_ITEMS: string = 'items';
const TAB_CHATS: string = 'chats';
const TAB_FILES: string = 'files';
const GROUP_ROWS_LIMIT: number = 5;
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
/** Working items move quickly; the open items tab polls quietly so spinners/status stay live. */
const ITEMS_POLL_MS: number = 4000;

function sameItem(a: BotItemInfo, b: BotItemInfo): boolean {
  return a.uid === b.uid && a.number === b.number && a.title === b.title
    && a.description === b.description && a.status === b.status && a.questionId === b.questionId
    && a.questionText === b.questionText && a.questionGist === b.questionGist
    && a.waitText === b.waitText && a.snoozedUntil === b.snoozedUntil
    && a.lastActivityAt === b.lastActivityAt && a.othersLastEventId === b.othersLastEventId
    && a.hasLiveWorker === b.hasLiveWorker && a.decisions.length === b.decisions.length;
}

function sameItemsPage(a: BotItemsPageInfo | undefined, b: BotItemsPageInfo): boolean {
  if (a === undefined) {
    return false;
  }
  if (a.seenEventId !== b.seenEventId || a.needsYou !== b.needsYou || a.total !== b.total
    || a.groups.length !== b.groups.length) {
    return false;
  }
  for (let g = 0; g < a.groups.length; g++) {
    const ga = a.groups[g];
    const gb = b.groups[g];
    if (ga.id !== gb.id || ga.title !== gb.title || ga.collapsed !== gb.collapsed
      || ga.items.length !== gb.items.length) {
      return false;
    }
    for (let i = 0; i < ga.items.length; i++) {
      if (!sameItem(ga.items[i], gb.items[i])) {
        return false;
      }
    }
  }
  return true;
}

@ComponentV2
export struct BotDetailPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Param rows: WorkspaceRow[] = [];
  @Param demoMode: boolean = false;
  @Event onBack: () => void = (): void => {};
  @Event onOpenWorkspace: (row: WorkspaceRow) => void = (row: WorkspaceRow): void => {};
  @Event onOpenSession: (ref: SessionRef) => void = (ref: SessionRef): void => {};
  @Event onOpenPage: (page: string) => void = (page: string): void => {};
  @Event onOpenAutomations: () => void = (): void => {};
  @Event onOpenFile: (relativePath: string, fileName: string) => void =
    (relativePath: string, fileName: string): void => {};

  @Local config: BotConfig | undefined = undefined;
  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local itemsError: string = '';
  @Local page: BotItemsPageInfo | undefined = undefined;
  @Local expanded: string[] = [];
  @Local showAllGroups: string[] = [];
  @Local automations: AutomationRow[] = [];
  @Local panelTab: string = TAB_ITEMS;
  @Local onlyNeedsYou: boolean = false;
  @Local settingsOpen: boolean = false;
  @Local detail: BotItemInfo | undefined = undefined;
  @Local openingChat: boolean = false;
  @Local savingPaused: boolean = false;
  @Local savingAutomationId: string = '';
  @Local deleting: boolean = false;
  @Local insets: WindowInsets = windowInsets();
  @Local pressedKey: string = '';
  private markedOpened: boolean = false;
  private itemsTimer: number = -1;
  private itemsInFlight: boolean = false;
  private restorePending: boolean = false;
  private restoredListener: () => void = (): void => {};
  /** Group ids present on the last items load, used to open newly appearing groups on poll. */
  private knownGroups: string[] = [];

  aboutToAppear(): void {
    if (this.demoMode) {
      this.page = buildDemoBotItems(this.bot.id, Date.now());
      this.initializeGroups();
      this.automations = this.demoAutomations();
      this.loading = false;
      return;
    }
    this.restoredListener = (): void => { this.onRestored(); };
    this.service.onRestored(this.restoredListener);
    this.load();
    this.startItemsPoll();
  }

  aboutToDisappear(): void {
    this.service.offRestored(this.restoredListener);
    if (this.itemsTimer !== -1) {
      clearInterval(this.itemsTimer);
      this.itemsTimer = -1;
    }
  }

  private onRestored(): void {
    if (!this.service.isConnected()) {
      return;
    }
    if (this.loading || this.savingPaused || this.savingAutomationId.length > 0 || this.deleting) {
      this.restorePending = true;
      return;
    }
    this.load();
  }

  private runPendingRestore(keepError: boolean = false): void {
    if (!this.restorePending || this.loading || this.savingPaused
      || this.savingAutomationId.length > 0 || this.deleting || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
    this.load(keepError);
  }

  private startItemsPoll(): void {
    if (this.itemsTimer !== -1) {
      return;
    }
    this.itemsTimer = setInterval((): void => {
      if (!this.service.isConnected() || this.panelTab !== TAB_ITEMS || this.settingsOpen
        || this.detail !== undefined || this.deleting || this.savingPaused) {
        return;
      }
      this.loadItems(true);
    }, ITEMS_POLL_MS);
  }

  private demoAutomations(): AutomationRow[] {
    const names: string[] = ['每日站会摘要', 'PR 检查提醒'];
    const out: AutomationRow[] = [];
    for (let i = 0; i < names.length; i++) {
      const row = new AutomationRow();
      row.key = 'demo-auto-' + i;
      row.name = names[i];
      row.enabled = true;
      out.push(row);
    }
    return out;
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private async load(keepError: boolean = false): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      if (!keepError) {
        this.errorText = '连接已断开';
      }
      return;
    }
    this.loading = true;
    if (!keepError) {
      this.errorText = '';
    }
    try {
      const config = await readBot(this.service, this.hostId, this.bot.id);
      if (config === null) {
        this.errorText = '服务端没有这个机器人，可能需要更新服务端';
      } else {
        this.config = config;
      }
    } catch (err) {
      if (!keepError || this.errorText.length === 0) {
        this.errorText = '读取机器人失败：' + hostErrorText(err);
      }
    }
    await this.loadItems();
    await this.loadAutomations();
    this.loading = false;
    this.runPendingRestore(keepError);
  }

  private staleDays(): number | null {
    if (this.config === undefined) {
      return 5;
    }
    if (this.config.itemsStale === 'never') {
      return null;
    }
    return this.config.itemsStale.length > 0 ? Number(this.config.itemsStale) : 5;
  }

  /** Groups that actually had items on the last load; an empty group must still count as new
   *  when an item later lands in it, so the poll can expand it. */
  private groupIds(page: BotItemsPageInfo): string[] {
    const ids: string[] = [];
    for (let i = 0; i < page.groups.length; i++) {
      if (page.groups[i].items.length > 0) {
        ids.push(page.groups[i].id);
      }
    }
    return ids;
  }

  private groupCount(page: BotItemsPageInfo, id: string): number {
    for (let i = 0; i < page.groups.length; i++) {
      if (page.groups[i].id === id) {
        return page.groups[i].items.length;
      }
    }
    return 0;
  }

  /** Opens default-open groups on first load and preserves the owner's collapse choices on polls. */
  private applyPolledItems(page: BotItemsPageInfo): void {
    const next: string[] = [];
    for (let i = 0; i < this.expanded.length; i++) {
      next.push(this.expanded[i]);
    }
    for (let g = 0; g < page.groups.length; g++) {
      const group = page.groups[g];
      if (group.items.length > 0 && !itemGroupFoldedByDefault(group.id) && !group.collapsed
        && this.knownGroups.indexOf(group.id) < 0 && next.indexOf(group.id) < 0) {
        next.push(group.id);
      }
    }
    this.knownGroups = this.groupIds(page);
    if (next.length !== this.expanded.length) {
      this.expanded = next;
    }
    this.page = page;
  }

  private async loadItems(silent: boolean = false): Promise<void> {
    if (this.demoMode) {
      this.page = buildDemoBotItems(this.bot.id, Date.now());
      this.initializeGroups();
      return;
    }
    if (!this.service.isConnected()) {
      if (!silent) {
        this.itemsError = '连接已断开';
      }
      return;
    }
    if (this.itemsInFlight) {
      return;
    }
    this.itemsInFlight = true;
    if (!silent) {
      this.itemsError = '';
    }
    const startedAt = Date.now();
    try {
      const options = new BotItemsOptions();
      options.staleDays = this.staleDays();
      options.now = Date.now();
      const page = await readBotItems(this.service, this.hostId, this.bot.id, options);
      if (silent) {
        const changed = !sameItemsPage(this.page, page);
        if (changed) {
          this.applyPolledItems(page);
        }
        hilog.info(DOMAIN, TAG,
          'timing bot_items_poll changed=%{public}s ui_ms=%{public}d needs=%{public}d total=%{public}d',
          changed ? 'true' : 'false', Date.now() - startedAt, page.needsYou, page.total);
      } else {
        this.page = page;
        this.knownGroups = this.groupIds(page);
        this.initializeGroups();
        if (!this.markedOpened && page.seenEventId.length > 0) {
          this.markedOpened = true;
          markBotItemsOpened(this.service, this.hostId, this.bot.id, page.seenEventId).catch((): void => {});
        }
        hilog.info(DOMAIN, TAG,
          'timing bot_items_load ms=%{public}d needs=%{public}d working=%{public}d waiting=%{public}d planned=%{public}d stale=%{public}d total=%{public}d',
          Date.now() - startedAt, page.needsYou, this.groupCount(page, 'working'),
          this.groupCount(page, 'waiting'), this.groupCount(page, 'planned'),
          this.groupCount(page, 'stale'), page.total);
      }
    } catch (err) {
      if (!silent) {
        this.itemsError = '无法加载事项：' + hostErrorText(err);
      } else {
        hilog.warn(DOMAIN, TAG, 'bot items poll failed: %{public}s',
          err instanceof Error ? err.message : 'unknown');
      }
    }
    this.itemsInFlight = false;
  }

  private async loadAutomations(): Promise<void> {
    if (this.demoMode || !this.service.isConnected()) {
      return;
    }
    try {
      const view = await readBotActivity(this.service, this.hostId, this.bot.id);
      this.automations = view.automations;
    } catch (err) {
      // Activity/automations are a secondary block; keep the items panel usable.
    }
  }

  private initializeGroups(): void {
    const open: string[] = [];
    const page = this.page;
    if (page !== undefined) {
      for (let i = 0; i < page.groups.length; i++) {
        const group = page.groups[i];
        if (group.items.length > 0 && !itemGroupFoldedByDefault(group.id) && !group.collapsed) {
          open.push(group.id);
        }
      }
      this.knownGroups = this.groupIds(page);
    }
    this.expanded = open;
  }

  /** ForEach key carries the group's item states, so a status flip redraws the row. */
  private groupKey(group: BotItemGroupInfo): string {
    let key = 'g|' + group.id + '|' + group.items.length + '|' + this.groupOpen(group) + '|'
      + this.showAll(group) + '|' + this.freshClosedCount(group) + '|';
    for (let i = 0; i < group.items.length; i++) {
      const item = group.items[i];
      key += item.uid + ':' + item.status + ':' + item.lastActivityAt + ':'
        + (this.itemUnread(item) ? '1' : '0') + ':' + item.hasLiveWorker + ':'
        + item.title + ':' + item.questionText + ':' + item.waitText + ';';
    }
    return key;
  }

  private goBack(): void {
    if (this.detail !== undefined) {
      this.detail = undefined;
      this.loadItems();
      return;
    }
    if (this.settingsOpen) {
      this.settingsOpen = false;
      return;
    }
    this.onBack();
  }

  private agentText(): string {
    const agent = this.config !== undefined ? this.config.agent : this.bot.agent;
    return agentLabel(agent);
  }

  private async openChatWith(draft: string): Promise<void> {
    if (this.openingChat || !this.service.isConnected()) {
      return;
    }
    this.openingChat = true;
    this.errorText = '';
    try {
      const sessionId = await openBotChat(this.service, this.hostId, this.bot.id);
      if (sessionId.length === 0) {
        this.errorText = '电脑没有返回它的聊天，可能需要更新服务端';
      } else {
        const folderId = this.folderId();
        const agent = new AgentSession();
        agent.agent = this.config !== undefined ? this.config.agent : this.bot.agent;
        agent.agentType = agent.agent;
        agent.sessionId = sessionId;
        agent.title = this.bot.name;
        agent.state = 'structured';
        agent.structured = true;
        const ref = new SessionRef();
        ref.workspaceId = folderId.length > 0 ? 'folder:' + folderId : '';
        ref.workspaceName = this.bot.name;
        ref.hostId = this.bot.hostId;
        ref.agent = agent;
        ref.draft = draft;
        this.onOpenSession(ref);
      }
    } catch (err) {
      this.errorText = '打开聊天失败：' + hostErrorText(err);
    }
    this.openingChat = false;
  }

  private openDemoChat(): void {
    const agent = new AgentSession();
    agent.agent = this.bot.agent;
    agent.agentType = this.bot.agent;
    agent.sessionId = this.bot.chatSessionId;
    agent.conversationName = this.bot.name;
    agent.title = this.bot.name;
    agent.state = this.bot.status.length > 0 ? this.bot.status : 'working';
    agent.structured = true;
    agent.lastAssistantMessage = this.bot.preview;
    const ref = new SessionRef();
    ref.workspaceName = this.bot.name;
    ref.hostId = this.bot.hostId;
    ref.agent = agent;
    this.onOpenSession(ref);
  }

  private permissionText(): string {
    if (this.config === undefined || this.config.permissionMode.length === 0) {
      return '跟随聊天设置';
    }
    return permissionModeLabel(this.config.permissionMode);
  }

  private memberText(): string {
    if (this.config === undefined) {
      return this.loading ? '读取中…' : '需要更新服务端';
    }
    return this.config.members.length === 0 ? '只有你' : this.config.members.length + ' 个人可以问';
  }

  private connectorText(): string {
    if (this.config === undefined) {
      return this.loading ? '读取中…' : '需要更新服务端';
    }
    const names: string[] = [];
    if (this.config.slackApps.length > 0) {
      names.push('Slack');
    }
    if (this.config.linearWorkspaces.length > 0) {
      names.push('Linear');
    }
    if (this.config.githubLinked) {
      names.push('GitHub');
    }
    if (this.config.google) {
      names.push('Google');
    }
    return names.length > 0 ? names.join(' · ') : '未连接';
  }

  private modelText(): string {
    if (this.config === undefined) {
      return '聊天默认';
    }
    return this.config.launchModel.length > 0 ? this.config.launchModel : '聊天默认';
  }

  private hostText(): string {
    return this.bot.hostLabel.length > 0 ? this.bot.hostLabel : '这台电脑';
  }

  private notificationsText(): string {
    if (this.config === undefined) {
      return this.loading ? '读取中…' : '需要更新服务端';
    }
    const on: number = (this.config.notifyNeedsPermission ? 1 : 0) +
      (this.config.notifyTaskComplete ? 1 : 0) + (this.config.notifyCouldNotFinish ? 1 : 0);
    if (on === 3) {
      return '全部三类提醒';
    }
    if (on === 0) {
      return '全部关闭';
    }
    return '开着 ' + on + ' 类提醒';
  }

  private hostRows(): WorkspaceRow[] {
    const out: WorkspaceRow[] = [];
    for (let i = 0; i < this.rows.length; i++) {
      if (this.rows[i].hostId === this.bot.hostId) {
        out.push(this.rows[i]);
      }
    }
    return out;
  }

  private botRows(): WorkspaceRow[] {
    return botWorkspaces(this.hostRows(), this.bot);
  }

  private folderId(): string {
    return this.config !== undefined ? this.config.folderWorkspaceId : this.bot.folderWorkspaceId;
  }

  private subtitleOf(page: string, title: string): string {
    if (page === PAGE_ITEMS) {
      return this.bot.needsYou > 0 ? this.bot.needsYou + ' 件事需要你' : '没有需要你的事';
    }
    if (page === PAGE_LOOK_AROUND) {
      if (this.config === undefined) {
        return this.loading ? '读取中…' : '需要更新服务端';
      }
      return this.config.lookAroundOn ? lookAroundEveryLabel(this.config.lookAroundEvery) : '已关闭';
    }
    if (page === PAGE_TIDY_UP) {
      if (this.config === undefined) {
        return this.loading ? '读取中…' : '需要更新服务端';
      }
      return this.config.tidyUpOn ? tidyUpEveryLabel(this.config.tidyUpEvery) : '已关闭';
    }
    if (page === PAGE_MEMORY) {
      return '它记得的事，以及每次改动';
    }
    if (page === PAGE_SOUL) {
      return '它的性格，写在 SOUL.md 里';
    }
    if (page === PAGE_NOTIFICATIONS) {
      return this.notificationsText();
    }
    if (page === PAGE_SKILLS) {
      return this.config === undefined
        ? (this.loading ? '读取中…' : '需要更新服务端')
        : (this.config.skillProjects.length + ' 个关联项目');
    }
    if (page === PAGE_STALE) {
      return this.config === undefined
        ? (this.loading ? '读取中…' : '需要更新服务端')
        : staleDayLabel(this.config.itemsStale);
    }
    if (page === PAGE_IDENTITY) {
      return this.bot.name + ' · ' + this.agentText();
    }
    if (page === PAGE_PERMISSIONS) {
      return this.permissionText();
    }
    if (page === PAGE_WHO_CAN_ASK) {
      return this.memberText();
    }
    if (page === PAGE_CONNECTORS) {
      return this.connectorText();
    }
    if (page === PAGE_TOOLS) {
      return '查看、添加、查看工具值和登录';
    }
    if (page === PAGE_ACTIVITY) {
      return '正在做、做完的、自动化和接下来';
    }
    if (page === PAGE_WEBHOOKS) {
      return '外面调它自动化的地址';
    }
    if (page === PAGE_GROUPS) {
      return '和别的机器人同处一室';
    }
    if (page === PAGE_SHARE) {
      return '发一条链接给别人用';
    }
    if (page === PAGE_COMPUTER) {
      return this.hostText();
    }
    return this.agentText() + ' · ' + this.modelText();
  }

  private needsYouCount(): number {
    const page = this.page;
    if (page !== undefined) {
      return page.needsYou;
    }
    return this.bot.needsYou;
  }

  private visibleGroups(): BotItemGroupInfo[] {
    const out: BotItemGroupInfo[] = [];
    const page = this.page;
    if (page === undefined) {
      return out;
    }
    for (let i = 0; i < page.groups.length; i++) {
      const group = page.groups[i];
      if (group.items.length === 0) {
        continue;
      }
      if (this.onlyNeedsYou && group.id !== 'needs_you') {
        continue;
      }
      out.push(group);
    }
    return out;
  }

  private groupOpen(group: BotItemGroupInfo): boolean {
    return this.expanded.indexOf(group.id) >= 0;
  }

  private toggleGroup(group: BotItemGroupInfo): void {
    const next: string[] = [];
    let found = false;
    for (let i = 0; i < this.expanded.length; i++) {
      if (this.expanded[i] === group.id) {
        found = true;
      } else {
        next.push(this.expanded[i]);
      }
    }
    if (!found) {
      next.push(group.id);
    }
    this.expanded = next;
  }

  private showAll(group: BotItemGroupInfo): boolean {
    return this.showAllGroups.indexOf(group.id) >= 0;
  }

  private revealAll(group: BotItemGroupInfo): void {
    if (this.showAll(group)) {
      return;
    }
    const next: string[] = [];
    for (let i = 0; i < this.showAllGroups.length; i++) {
      next.push(this.showAllGroups[i]);
    }
    next.push(group.id);
    this.showAllGroups = next;
  }

  private groupItems(group: BotItemGroupInfo): BotItemInfo[] {
    return this.showAll(group) ? group.items : group.items.slice(0, GROUP_ROWS_LIMIT);
  }

  private freshClosedCount(group: BotItemGroupInfo): number {
    if (group.id !== 'closed') {
      return 0;
    }
    const page = this.page;
    if (page === undefined) {
      return 0;
    }
    let fresh = 0;
    for (let i = 0; i < group.items.length; i++) {
      if (isItemUnseen(group.items[i], page.seenEventId)) {
        fresh++;
      }
    }
    return fresh;
  }

  private itemUnread(item: BotItemInfo): boolean {
    const page = this.page;
    return page !== undefined && isItemUnseen(item, page.seenEventId);
  }

  private itemSubtitle(group: BotItemGroupInfo, item: BotItemInfo): string {
    if (group.id === 'needs_you') {
      if (item.questionGist.length > 0) {
        return item.questionGist;
      }
      return item.questionText;
    }
    if (group.id === 'waiting') {
      return item.waitText;
    }
    if (group.id === 'snoozed' && item.snoozedUntil > 0) {
      return '暂缓到 ' + relativeTime(item.snoozedUntil);
    }
    return '';
  }

  private isGreyGroup(groupId: string): boolean {
    return groupId === 'stale' || groupId === 'snoozed';
  }

  private async setPaused(paused: boolean): Promise<void> {
    if (this.savingPaused) {
      return;
    }
    this.savingPaused = true;
    this.errorText = '';
    try {
      this.config = await savePaused(this.service, this.hostId, this.bot.id, paused);
      promptAction.showToast({ message: paused ? '已暂停：它不再回答消息' : '已启用' });
    } catch (err) {
      this.errorText = '保存失败：' + hostErrorText(err);
    }
    this.savingPaused = false;
  }

  private async removeBot(): Promise<void> {
    if (this.deleting) {
      return;
    }
    this.deleting = true;
    this.errorText = '';
    try {
      await deleteBot(this.service, this.hostId, this.bot.id);
      promptAction.showToast({ message: '已删除「' + this.bot.name + '」' });
      this.onBack();
    } catch (err) {
      this.errorText = '删除失败：' + hostErrorText(err);
    }
    this.deleting = false;
  }

  private async toggleAutomation(row: AutomationRow, enabled: boolean): Promise<void> {
    if (this.demoMode || this.savingAutomationId.length > 0) {
      return;
    }
    this.savingAutomationId = row.key;
    this.errorText = '';
    let failure = '';
    try {
      await setAutomationEnabled(this.service, this.hostId, row.key, enabled);
    } catch (err) {
      failure = '切换自动化失败：' + hostErrorText(err);
    }
    await this.loadAutomations();
    if (failure.length > 0) {
      promptAction.showToast({ message: failure });
      this.errorText = failure;
    } else if (this.errorText.length > 0) {
      this.errorText = '已切换，但刷新自动化失败：' + this.errorText;
    }
    this.savingAutomationId = '';
    this.runPendingRestore(this.errorText.length > 0);
  }

  @Builder
  headerButton(icon: Resource, tint: ResourceColor, label: string, onTap: () => void) {
    Stack() {
      SymbolGlyph(icon)
        .fontSize(21)
        .fontColor([tint])
    }
    .width(42)
    .height(42)
    .borderRadius(21)
    .alignContent(Alignment.Center)
    .accessibilityText(label)
    .onClick((): void => { onTap(); })
  }

  @Builder
  panelHeader() {
    Row({ space: 2 }) {
      this.headerButton($r('sys.symbol.chevron_left'), $r('app.color.ink'), '返回',
        (): void => { this.goBack(); })
      Column({ space: 1 }) {
        Text(this.settingsOpen ? '设置' : (this.bot.name.length > 0 ? this.bot.name : '机器人'))
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.settingsOpen ? '身份、权限、连接器与开关' : (this.agentText() + ' · ' + this.hostText()))
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (!this.settingsOpen && this.panelTab === TAB_ITEMS) {
        this.headerButton($r('sys.symbol.line_3_horizontal'),
          this.onlyNeedsYou ? $r('app.color.accent_blue_text') : $r('app.color.ink_soft'), '只看需要你',
          (): void => { this.onlyNeedsYou = !this.onlyNeedsYou; })
      }
      if (!this.settingsOpen) {
        this.headerButton($r('sys.symbol.gearshape'), $r('app.color.ink_soft'), '设置',
          (): void => { this.settingsOpen = true; })
      }
    }
    .width('100%')
    .padding({ left: 6, right: 6, top: this.topInset() + 4, bottom: 4 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  segmentedControl() {
    Column() {
      Row({ space: 0 }) {
        this.segmentButton(TAB_ITEMS, '事项' + (this.needsYouCount() > 0 ? ' ' + this.needsYouCount() : ''))
        this.segmentButton(TAB_CHATS, '聊天')
        this.segmentButton(TAB_FILES, '文件')
      }
      .width('100%')
      .height(36)
      .padding(2)
      .backgroundColor($r('app.color.subtle'))
      .borderRadius(11)
    }
    .width('100%')
    .padding({ left: 16, right: 16, bottom: 8 })
  }

  @Builder
  segmentButton(tab: string, label: string) {
    Row() {
      Text(label)
        .fontSize(13.5)
        .fontWeight(this.panelTab === tab ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.panelTab === tab ? $r('app.color.ink') : $r('app.color.muted'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .height(32)
    .justifyContent(FlexAlign.Center)
    .borderRadius(9)
    .backgroundColor(this.panelTab === tab ? $r('app.color.raised') : Color.Transparent)
    .onClick((): void => {
      if (this.panelTab === tab) {
        return;
      }
      this.panelTab = tab;
      if (tab === TAB_ITEMS && !this.demoMode) {
        this.loadItems();
      }
    })
  }

  @Builder
  itemRow(group: BotItemGroupInfo, item: BotItemInfo) {
    Row({ space: 12 }) {
      Stack() {
        ItemStatusGlyph({
          status: item.status,
          glyphSize: 18,
          muted: this.isGreyGroup(group.id)
        })
      }
      .width(24)
      .height(24)
      .alignContent(Alignment.Center)

      Column({ space: 2 }) {
        Row({ space: 6 }) {
          Text('#')
            .fontSize(14)
            .fontColor($r('app.color.faint'))
          Text(item.title.length > 0 ? item.title : item.description)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.itemUnread(item)) {
            Circle()
              .width(8)
              .height(8)
              .fill($r('app.color.ink'))
          }
          Text(relativeTime(item.lastActivityAt))
            .fontSize(12)
            .fontColor($r('app.color.muted'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        if (this.itemSubtitle(group, item).length > 0) {
          Text(this.itemSubtitle(group, item))
            .fontSize(13)
            .lineHeight(18)
            .fontColor(group.id === 'needs_you' ? $r('app.color.notice_warning')
              : $r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 54 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .onClick((): void => { this.detail = item; })
  }

  @Builder
  groupSection(group: BotItemGroupInfo) {
    Column({ space: 0 }) {
      Row({ space: 6 }) {
        Text(itemGroupTitle(group.id))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Text('' + group.items.length)
          .fontSize(13)
          .fontColor($r('app.color.muted'))
        if (!this.groupOpen(group) && this.freshClosedCount(group) > 0) {
          Circle()
            .width(8)
            .height(8)
            .fill($r('app.color.notice_warning'))
            .margin({ left: 4 })
          Text('新增 ' + this.freshClosedCount(group) + ' 项')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.notice_warning'))
        }
        Blank()
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(13)
          .fontColor([$r('app.color.faint')])
          .rotate({ angle: this.groupOpen(group) ? 90 : 0 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 8 })
      .alignItems(VerticalAlign.Center)
      .onClick((): void => { this.toggleGroup(group); })

      if (this.groupOpen(group)) {
        Column() {
          ForEach(this.groupItems(group), (item: BotItemInfo, index: number): void => {
            if (index > 0) {
              Divider()
                .color($r('app.color.divider'))
                .margin({ left: 52, right: 0 })
            }
            this.itemRow(group, item)
          }, (item: BotItemInfo): string => 'i|' + item.uid + '|' + item.status + '|'
            + item.lastActivityAt + '|' + (this.itemUnread(item) ? '1' : '0') + '|'
            + item.hasLiveWorker + '|' + item.title + '|' + item.questionText + '|' + item.waitText)
          if (!this.showAll(group) && group.items.length > GROUP_ROWS_LIMIT) {
            Text('再显示 ' + (group.items.length - GROUP_ROWS_LIMIT) + ' 项')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent_blue_text'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 12, bottom: 12 })
              .onClick((): void => { this.revealAll(group); })
          }
        }
        .width('100%')
        .backgroundColor($r('app.color.raised'))
        .borderRadius(16)
        .clip(true)
        .border({ width: 1, color: $r('app.color.divider') })
      }
    }
    .width('100%')
  }

  @Builder
  automationRow(row: AutomationRow) {
    Row({ space: 12 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.clock'))
          .fontSize(18)
          .fontColor([$r('app.color.muted')])
      }
      .width(24)
      .height(24)
      .alignContent(Alignment.Center)
      Column({ space: 2 }) {
        Text(row.name.length > 0 ? row.name : '自动化')
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(row.failing ? '上次运行失败' : (row.needsSignIn ? '需要登录'
          : (row.enabled ? '已启用' : '已暂停')))
          .fontSize(13)
          .lineHeight(18)
          .fontColor(row.failing ? $r('app.color.danger') : $r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: row.enabled })
        .enabled(!this.demoMode && this.savingAutomationId.length === 0)
        .onChange((value: boolean): void => { this.toggleAutomation(row, value); })
    }
    .width('100%')
    .constraintSize({ minHeight: 58 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  newAutomationRow() {
    Row({ space: 12 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.plus'))
          .fontSize(18)
          .fontColor([$r('app.color.accent_blue_text')])
      }
      .width(24)
      .height(24)
      .alignContent(Alignment.Center)
      Text('新建自动化')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.accent_blue_text'))
        .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 54 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
    .onClick((): void => { this.onOpenAutomations(); })
  }

  @Builder
  itemsTab() {
    Scroll() {
      Column({ space: 0 }) {
        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor($r('app.color.error_surface'))
            .margin({ left: 16, right: 16, bottom: 8 })
        }
        if (this.itemsError.length > 0) {
          Column({ space: 8 }) {
            Text('无法加载事项')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink'))
            Text(this.itemsError)
              .fontSize(13)
              .fontColor($r('app.color.muted'))
              .textAlign(TextAlign.Center)
            Button('重试')
              .height(34)
              .fontSize(13)
              .fontColor($r('app.color.accent_blue_text'))
              .backgroundColor($r('app.color.subtle'))
              .borderRadius(17)
              .onClick((): void => { this.loadItems(); })
          }
          .width('100%')
          .padding({ left: 24, right: 24, top: 32, bottom: 24 })
          .alignItems(HorizontalAlign.Center)
        } else if (this.loading && this.page === undefined) {
          Row({ space: 8 }) {
            LoadingProgress()
              .width(18)
              .height(18)
              .color($r('app.color.muted'))
            Text('正在加载事项…')
              .fontSize(13)
              .fontColor($r('app.color.muted'))
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .padding({ top: 40, bottom: 40 })
        } else if (this.visibleGroups().length === 0) {
          Column({ space: 8 }) {
            Text(this.onlyNeedsYou ? '暂无事项需要你' : '还没有事项')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink'))
            if (!this.onlyNeedsYou) {
              Text('当 ' + (this.bot.name.length > 0 ? this.bot.name : '机器人')
                + ' 为你接手任务时，会在这里显示它正在做什么，以及需要你做什么')
                .fontSize(13)
                .lineHeight(19)
                .fontColor($r('app.color.muted'))
                .textAlign(TextAlign.Center)
            }
          }
          .width('100%')
          .padding({ left: 32, right: 32, top: 40, bottom: 24 })
          .alignItems(HorizontalAlign.Center)
        } else {
          Column({ space: 0 }) {
            ForEach(this.visibleGroups(), (group: BotItemGroupInfo): void => {
              this.groupSection(group)
            }, (group: BotItemGroupInfo): string => this.groupKey(group))
          }
          .width('100%')
          .padding({ left: 16, right: 16 })
        }

        if (this.panelTab === TAB_ITEMS && !this.onlyNeedsYou) {
          Row({ space: 6 }) {
            Text('自动化')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink'))
            if (this.automations.length > 0) {
              Text('' + this.automations.length)
                .fontSize(13)
                .fontColor($r('app.color.muted'))
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 18, bottom: 8 })

          Column() {
            ForEach(this.automations, (row: AutomationRow, index: number): void => {
              if (index > 0) {
                Divider().color($r('app.color.divider')).margin({ left: 52 })
              }
              this.automationRow(row)
            }, (row: AutomationRow): string => 'a|' + row.key + '|' + row.name + '|' + row.enabled
              + '|' + row.failing + '|' + row.needsSignIn)
            if (this.automations.length > 0) {
              Divider().color($r('app.color.divider')).margin({ left: 52 })
            }
            this.newAutomationRow()
          }
          .width('100%')
          .backgroundColor($r('app.color.raised'))
          .borderRadius(16)
          .clip(true)
          .border({ width: 1, color: $r('app.color.divider') })
          .margin({ left: 16, right: 16 })
        }
        Blank().height(32)
      }
      .width('100%')
      .padding({ bottom: 32 })
    }
    .align(Alignment.Top)
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  chatsTab() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.demoMode) {
          Row({ space: 12 }) {
            BotAvatar({ bot: this.bot, diameter: 32, surface: $r('app.color.raised') })
            Column({ space: 2 }) {
              Text('和 ' + (this.bot.name.length > 0 ? this.bot.name : '机器人') + ' 的示例聊天')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
              Text('演示模式不连接真实电脑，打开后只在本机显示虚构消息')
                .fontSize(13)
                .fontColor($r('app.color.muted'))
                .maxLines(2)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(15)
              .fontColor([$r('app.color.faint')])
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('app.color.raised'))
          .borderRadius(16)
          .border({ width: 1, color: $r('app.color.divider') })
          .onClick((): void => { this.openDemoChat(); })
        } else {
          BotChatsSection({
            bot: this.bot,
            service: this.service,
            hostId: this.hostId,
            folderWorkspaceId: this.folderId(),
            agent: this.config !== undefined ? this.config.agent : this.bot.agent,
            onOpenSession: (ref: SessionRef): void => { this.onOpenSession(ref); }
          })
        }
        Blank().height(24)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 32 })
    }
    .align(Alignment.Top)
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  filesTab() {
    Column() {
      if (this.demoMode) {
        Column({ space: 8 }) {
          Text('文件')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
          Text('演示模式不连接真实电脑，文件浏览为示例占位')
            .fontSize(13)
            .fontColor($r('app.color.muted'))
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .padding({ left: 32, right: 32, top: 48, bottom: 24 })
        .alignItems(HorizontalAlign.Center)
      } else if (this.folderId().length === 0) {
        Column({ space: 8 }) {
          Text('文件')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
          Text('这个机器人还没有文件夹工作区')
            .fontSize(13)
            .fontColor($r('app.color.muted'))
        }
        .width('100%')
        .padding({ left: 32, right: 32, top: 48, bottom: 24 })
        .alignItems(HorizontalAlign.Center)
      } else {
        FilesPage({
          worktreeId: this.folderId(),
          workspaceName: this.bot.name,
          executionHost: this.hostId,
          service: this.service,
          embedded: true,
          onOpenFile: (relativePath: string, fileName: string): void => {
            this.onOpenFile(relativePath, fileName);
          }
        })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  panelScreen() {
    Column({ space: 0 }) {
      this.panelHeader()
      this.segmentedControl()
      if (this.panelTab === TAB_ITEMS) {
        this.itemsTab()
      } else if (this.panelTab === TAB_CHATS) {
        this.chatsTab()
      } else {
        this.filesTab()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  entry(icon: string, title: string, page: string) {
    Row({ space: 12 }) {
      Stack() {
        Text(icon)
          .fontSize(17)
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundColor(BOT_ROW_ICON_BG)

      Column({ space: 2 }) {
        Text(title)
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
        Text(this.subtitleOf(page, title))
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
        .fontColor([$r('app.color.faint')])
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .scale({ x: this.pressedKey === page ? PRESS_SCALE : 1, y: this.pressedKey === page ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedKey = page;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedKey = '';
      }
    })
    .onClick((): void => { this.onOpenPage(page); })
  }

  @Builder
  activeAndDanger() {
    Column({ space: 0 }) {
      Row({ space: 12 }) {
        Column({ space: 2 }) {
          Text('活跃')
            .fontSize(15)
            .fontColor($r('app.color.ink'))
          Text('打开时它会回答消息、跑自动化。')
            .fontSize(11)
            .fontColor($r('app.color.muted'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: !this.bot.paused })
          .enabled(!this.savingPaused && this.config !== undefined)
          .onChange((value: boolean): void => { this.setPaused(!value); })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 12 })

      Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 16 })

      Row({ space: 8 }) {
        Text(this.deleting ? '正在删除…' : '删除机器人')
          .fontSize(15)
          .fontColor($r('app.color.danger'))
          .layoutWeight(1)
        if (this.deleting) {
          LoadingProgress().width(20).height(20).color($r('app.color.muted'))
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 14, bottom: 14 })
      .enabled(!this.deleting)
      .onClick((): void => { this.confirmDelete(); })
    }
    .width('100%')
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundColor($r('app.color.raised'))
    .border({ width: 1, color: $r('app.color.divider') })
    .clip(true)
  }

  private confirmDelete(): void {
    if (this.deleting) {
      return;
    }
    const folder = this.bot.folder.length > 0 ? this.bot.folder : '原处';
    AlertDialog.show({
      title: '删除「' + this.bot.name + '」？',
      message: '它的文件夹留在 ' + folder + '，灵魂和记忆都还在。',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: (): void => {}
      },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.danger'),
        action: (): void => { this.removeBot(); }
      }
    });
  }

  @Builder
  divider() {
    Divider()
      .strokeWidth(1)
      .color($r('app.color.divider'))
      .margin({ left: 60 })
  }

  @Builder
  sectionTitle(title: string, count: number) {
    Row() {
      Text(title)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
      Text('' + count)
        .fontSize(11)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 2 })
  }

  @Builder
  workspaceLine(row: WorkspaceRow) {
    Row({ space: 10 }) {
      StateMark({ state: row.sidebarStatus.length > 0 ? row.sidebarStatus : row.status, diameter: 9 })
      Column({ space: 2 }) {
        Text(row.displayName.length > 0 ? row.displayName : row.repo)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
        Text(row.botHome ? '机器人主页' : (row.branch.length > 0 ? row.branch : row.path))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(relativeTime(row.lastActivityAt))
        .fontSize(10)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 16, right: 16, top: 6, bottom: 6 })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedKey = 'w' + row.id;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedKey = '';
      }
    })
    .onClick((): void => { this.onOpenWorkspace(row); })
  }

  @Builder
  settingsScreen() {
    Scroll() {
      Column({ space: 12 }) {
        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor($r('app.color.error_surface'))
        }

        if (this.demoMode) {
          Row({ space: 8 }) {
            Text('演示模式')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.notice_warning'))
              .padding({ left: 9, right: 9, top: 4, bottom: 4 })
              .borderRadius(11)
              .backgroundColor($r('app.color.subtle'))
            Text('以下入口使用虚构数据，不会连接或修改真实电脑；连接电脑后可查看和保存真实设置。')
              .fontSize(12)
              .fontColor($r('app.color.muted'))
              .lineHeight(18)
              .layoutWeight(1)
          }
          .width('100%')
          .padding(12)
          .borderRadius(14)
          .backgroundColor($r('app.color.raised'))
          .border({ width: 1, color: $r('app.color.card_border') })
          .alignItems(VerticalAlign.Top)
        }

        Column({ space: 0 }) {
          this.entry('📥', this.bot.needsYou > 0 ? '待你处理 · ' + this.bot.needsYou : '待你处理',
            PAGE_ITEMS)
          this.divider()
          this.entry('📈', '活动', PAGE_ACTIVITY)
          this.divider()
          this.entry('🎭', '身份与头像', PAGE_IDENTITY)
          this.divider()
          this.entry('🛡️', '权限', PAGE_PERMISSIONS)
          this.divider()
          this.entry('👥', '谁可以问', PAGE_WHO_CAN_ASK)
          this.divider()
          this.entry('🔌', '连接器', PAGE_CONNECTORS)
          this.divider()
          this.entry('🪝', 'Webhooks', PAGE_WEBHOOKS)
          this.divider()
          this.entry('💬', '群聊', PAGE_GROUPS)
          this.divider()
          this.entry('🔗', '分享', PAGE_SHARE)
          this.divider()
          this.entry('🧰', 'MCP 工具', PAGE_TOOLS)
          this.divider()
          this.entry('💻', '电脑', PAGE_COMPUTER)
          this.divider()
          this.entry('🌤️', '四处看看', PAGE_LOOK_AROUND)
          this.divider()
          this.entry('🧹', '整理记忆', PAGE_TIDY_UP)
          this.divider()
          this.entry('🧠', '记忆', PAGE_MEMORY)
          this.divider()
          this.entry('🫀', '灵魂', PAGE_SOUL)
          this.divider()
          this.entry('🔔', '通知', PAGE_NOTIFICATIONS)
          this.divider()
          this.entry('🧩', '技能', PAGE_SKILLS)
          this.divider()
          this.entry('🗓️', '陈旧天数', PAGE_STALE)
          this.divider()
          this.entry('⚙️', 'Agent 配置', PAGE_AGENT)
        }
        .width('100%')
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundColor($r('app.color.raised'))
        .border({ width: 1, color: $r('app.color.divider') })
        .clip(true)

        if (!this.demoMode) {
          this.activeAndDanger()
        }

        if (this.botRows().length > 0) {
          Column({ space: 0 }) {
            this.sectionTitle('它的工作区', this.botRows().length)
            ForEach(this.botRows(), (row: WorkspaceRow): void => {
              this.workspaceLine(row);
            }, (row: WorkspaceRow): string => row.id)
          }
          .width('100%')
          .padding({ bottom: 10 })
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundColor($r('app.color.raised'))
          .border({ width: 1, color: $r('app.color.divider') })
          .clip(true)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 40 })
    }
    .align(Alignment.Top)
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  build() {
    Stack() {
      Column({ space: 0 }) {
        if (this.settingsOpen) {
          this.panelHeader()
          this.settingsScreen()
        } else {
          this.panelScreen()
        }
      }
      .width('100%')
      .height('100%')

      if (this.detail !== undefined) {
        Stack() {
          OrcaBackdrop()
          BotItemDetailPage({
            item: this.detail,
            botName: this.bot.name,
            service: this.service,
            hostId: this.hostId,
            demoMode: this.demoMode,
            onChanged: (item: BotItemInfo, closed: boolean): void => {
              this.loadItems();
            },
            onBack: (): void => {
              this.detail = undefined;
              this.loadItems();
            }
          })
        }
        .width('100%')
        .height('100%')
        .backgroundColor($r('app.color.canvas'))
      }
    }
    .width('100%')
    .height('100%')
  }
}
