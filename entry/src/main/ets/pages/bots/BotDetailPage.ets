/** Bot hub: face, name, specialty, run state, agent, computer, and every settings page. */
import { promptAction } from '@kit.ArkUI';
import { BotRow, SessionRef, WorkspaceRow, botWorkspaces, relativeTime, AgentSession } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  BotConfig, deleteBot, openBotChat, readBot, agentLabel, permissionModeLabel, savePaused
} from '../../orca/app/botApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { lookAroundEveryLabel, staleDayLabel, tidyUpEveryLabel } from '../../orca/app/botSettingsApi';
import {
  BotItemInfo, BotItemsOptions, GROUP_NEEDS_YOU, readBotItems, statusLabel
} from '../../orca/app/botItemsApi';
import { BotAvatar } from '../../orca/ui/BotAvatar';
import { StateMark } from '../../orca/ui/StatusDot';
import { GLASS_BLUR, glassSurface, glassThin, PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS, BOT_ROW_ICON_BG } from './BotPageHeader';
import { BotChatsSection } from './BotChatsSection';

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

function runStateLabel(status: string, paused: boolean): string {
  if (paused) {
    return '已暂停';
  }
  if (status === 'working') {
    return '工作中';
  }
  if (status === 'waiting' || status === 'active') {
    return '空闲';
  }
  if (status === 'permission' || status === 'blocked') {
    return '需要你批准';
  }
  if (status === 'done') {
    return '已完成';
  }
  return '空闲';
}

@ComponentV2
export struct BotDetailPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  /** Empty for the paired desktop; `runtime:…` for a relayed server. */
  @Param hostId: string = '';
  /** Every workspace row, so its own computer's ones can be listed. */
  @Param rows: WorkspaceRow[] = [];
  @Event onBack: () => void = (): void => {};
  @Event onOpenWorkspace: (row: WorkspaceRow) => void = (row: WorkspaceRow): void => {};
  @Event onOpenSession: (ref: SessionRef) => void = (ref: SessionRef): void => {};
  /** One of identity | permissions | who-can-ask | connectors | tools | computer | agent. */
  @Event onOpenPage: (page: string) => void = (page: string): void => {};

  @Local config: BotConfig | undefined = undefined;
  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local openingChat: boolean = false;
  /** Active switch and Delete, the two writes this hub does itself. */
  @Local savingPaused: boolean = false;
  @Local deleting: boolean = false;
  /** Second level: every settings entry lives here, not on the bot's home screen. */
  @Local settingsOpen: boolean = false;
  /** The bot's Needs you items, shown on the home screen; the full inbox is one tap away. */
  @Local items: BotItemInfo[] = [];
  @Local itemsLoading: boolean = false;
  @Local itemsError: string = '';
  @Local insets: WindowInsets = windowInsets();
  @Local pressedKey: string = '';

  aboutToAppear(): void {
    this.load();
    this.loadItems();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private headerTitle(): string {
    if (this.settingsOpen) {
      return '设置';
    }
    return this.bot.name.length > 0 ? this.bot.name : '机器人';
  }

  /** The header's back arrow leaves settings first, then the page. */
  private goBack(): void {
    if (this.settingsOpen) {
      this.settingsOpen = false;
      return;
    }
    this.onBack();
  }

  private async load(): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return;
    }
    this.loading = true;
    try {
      const config = await readBot(this.service, this.hostId, this.bot.id);
      if (config === null) {
        this.errorText = '服务端没有这个机器人，可能需要更新服务端';
      } else {
        this.config = config;
      }
    } catch (err) {
      this.errorText = '读取机器人失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  /** The bot's Needs you items for the home screen; a failed read leaves the section quiet. */
  private async loadItems(): Promise<void> {
    if (!this.service.isConnected()) {
      this.itemsLoading = false;
      return;
    }
    this.itemsLoading = true;
    try {
      const options = new BotItemsOptions();
      options.now = Date.now();
      const page = await readBotItems(this.service, this.hostId, this.bot.id, options);
      const list: BotItemInfo[] = [];
      for (let i = 0; i < page.groups.length; i++) {
        if (page.groups[i].id !== GROUP_NEEDS_YOU) {
          continue;
        }
        for (let k = 0; k < page.groups[i].items.length; k++) {
          list.push(page.groups[i].items[k]);
        }
      }
      this.items = list;
      this.itemsError = '';
    } catch (err) {
      this.itemsError = '读取待办失败：' + hostErrorText(err);
    }
    this.itemsLoading = false;
  }

  private agentText(): string {
    const agent = this.config !== undefined ? this.config.agent : this.bot.agent;
    return agentLabel(agent);
  }

  /**
   * The bot's Home Chat, exactly as the desktop opens it: ask the host to open (or create)
   * the chat, then hand the returned session to the shared chat page. The workspace selector
   * is the bot's folder, so the tab strip and the composer land in its own Home.
   */
  private async openChat(): Promise<void> {
    await this.openChatWith('');
  }

  /** Opens its Home Chat; `draft` lands in the box (an Up-next suggestion's ask). */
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
        const folderId = this.config !== undefined ? this.config.folderWorkspaceId
          : this.bot.folderWorkspaceId;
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

  /** One line for the Notifications row: how many of the three are on. */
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

  /** Only its own computer's rows: same-named bots on another server are different bots. */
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

  /** The bot's own folder, which every one of its chats opens in. */
  private folderId(): string {
    return this.config !== undefined ? this.config.folderWorkspaceId : this.bot.folderWorkspaceId;
  }

  /** Subtitle is computed inside the builder: ArkUI never re-runs it for a changed String param. */
  private subtitleOf(page: string, title: string): string {
    if (page === PAGE_ITEMS) {
      return this.bot.needsYou > 0 ? this.bot.needsYou + ' 件待你处理' : '没有待你处理的事';
    }
    if (page === PAGE_LOOK_AROUND) {
      if (this.config === undefined) {
        return this.loading ? '读取中…' : '需要更新服务端';
      }
      return this.config.lookAroundOn
        ? lookAroundEveryLabel(this.config.lookAroundEvery)
        : '已关闭';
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
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  /** The desktop's own words: the folder, soul and memory stay. */
  private confirmDelete(): void {
    if (this.deleting) {
      return;
    }
    const folder = this.bot.folder.length > 0 ? this.bot.folder : '原处';
    AlertDialog.show({      title: '删除「' + this.bot.name + '」？',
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
    .scale({ x: this.pressedKey === 'w' + row.id ? PRESS_SCALE : 1, y: this.pressedKey === 'w' + row.id ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedKey = 'w' + row.id;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedKey = '';
      }
    })
    .onClick((): void => { this.onOpenWorkspace(row); })
  }

  /** Face, name, run state, computer: the bot's identity, not a settings row. */
  @Builder
  heroCard() {
    Row({ space: 14 }) {
      BotAvatar({ bot: this.bot, diameter: 64, surface: $r('app.color.canvas'), showStatus: true })
      Column({ space: 4 }) {
        Text(this.bot.name.length > 0 ? this.bot.name : '未命名机器人')
          .fontSize(19)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.bot.specialty.length > 0 ? this.bot.specialty
          : (this.bot.paused ? '已暂停' : '没有写 SOUL 简介'))
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          StateMark({ state: this.bot.paused ? 'inactive' : this.bot.status, diameter: 8 })
          Text(runStateLabel(this.bot.status, this.bot.paused) + ' · ' + this.agentText())
            .fontSize(11)
            .fontColor($r('app.color.muted'))
        }
        Text('在 ' + this.hostText())
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
    .systemMaterial(glassThin())
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 22, color: $r('app.color.shadow'), offsetY: 9 })
  }

  @Builder
  chatEntry() {
    Row({ space: 12 }) {
      Stack() {
        Text('💬')
          .fontSize(17)
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundColor(BOT_ROW_ICON_BG)

      Column({ space: 2 }) {
        Text('和它聊天')
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
        Text(this.bot.paused ? '已暂停：它不会回答，先在设置里「活跃」打开'
          : '它的主页对话，直接说事')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .maxLines(2)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.openingChat) {
        LoadingProgress()
          .width(22)
          .height(22)
          .color($r('app.color.muted'))
      } else {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(14)
          .fontColor([$r('app.color.faint')])
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .scale({
      x: this.pressedKey === 'chat' ? PRESS_SCALE : 1,
      y: this.pressedKey === 'chat' ? PRESS_SCALE : 1
    })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedKey = 'chat';
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedKey = '';
      }
    })
    .onClick((): void => { this.openChat(); })
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  /** Its Needs you items, the first screen's second block; the inbox page keeps the rest. */
  @Builder
  needsYouCard() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Text('📥')
          .fontSize(15)
        Text('待你处理')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
        if (this.itemsLoading) {
          LoadingProgress()
            .width(14)
            .height(14)
            .color($r('app.color.muted'))
        } else {
          Text('' + this.items.length)
            .fontSize(11)
            .fontColor($r('app.color.faint'))
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 6 })

      if (this.itemsError.length > 0) {
        Text(this.itemsError)
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 10 })
      } else if (!this.itemsLoading && this.items.length === 0) {
        Text('没有待你处理的事')
          .fontSize(12)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 12 })
      } else {
        ForEach(this.items.slice(0, 3), (item: BotItemInfo): void => {
          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(item.title.length > 0 ? item.title : item.description)
                .fontSize(14)
                .fontColor($r('app.color.ink'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(statusLabel(item.status)
                + (item.lastActivityAt > 0 ? ' · ' + relativeTime(item.lastActivityAt) : ''))
                .fontSize(11)
                .fontColor($r('app.color.muted'))
                .maxLines(1)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(13)
              .fontColor([$r('app.color.faint')])
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding({ left: 16, right: 16, top: 6, bottom: 6 })
          .onClick((): void => { this.onOpenPage(PAGE_ITEMS); })
        }, (item: BotItemInfo): string => item.uid)

        Row() {
          Text(this.items.length > 3 ? '查看全部 ' + this.items.length + ' 项' : '打开待办')
            .fontSize(12)
            .fontColor($r('app.color.primary_action'))
            .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: 10 })
        .onClick((): void => { this.onOpenPage(PAGE_ITEMS); })
      }
    }
    .width('100%')
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  /** The only door to the settings second level. */
  @Builder
  moreSettingsRow() {
    Row({ space: 12 }) {
      Stack() {
        Text('⚙️')
          .fontSize(17)
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundColor(BOT_ROW_ICON_BG)

      Column({ space: 2 }) {
        Text('更多设置')
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
        Text('身份、权限、连接器、记忆、通知…')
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
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .scale({
      x: this.pressedKey === 'more' ? PRESS_SCALE : 1,
      y: this.pressedKey === 'more' ? PRESS_SCALE : 1
    })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedKey = 'more';
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedKey = '';
      }
    })
    .onClick((): void => { this.settingsOpen = true; })
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  homeScreen() {
    Scroll() {
      Column({ space: 12 }) {
        this.heroCard()

        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor($r('app.color.error_surface'))
        }

        this.chatEntry()
        this.needsYouCard()

        BotChatsSection({
          bot: this.bot,
          service: this.service,
          hostId: this.hostId,
          folderWorkspaceId: this.folderId(),
          agent: this.config !== undefined ? this.config.agent : this.bot.agent,
          onOpenSession: (ref: SessionRef): void => { this.onOpenSession(ref); }
        })

        this.moreSettingsRow()
      }
      .width('100%')
      .padding({ left: 12, right: 12, bottom: 40 })
    }
    .align(Alignment.Top)
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  /** Second level: every settings row, the active switch, and the bot's workspaces. */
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
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .clip(true)

        this.activeAndDanger()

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
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })
          .clip(true)
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, bottom: 40 })
    }
    .align(Alignment.Top)
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: this.headerTitle(),
        topInset: this.topInset(),
        onBack: (): void => { this.goBack(); }
      })

      if (this.settingsOpen) {
        this.settingsScreen()
      } else {
        this.homeScreen()
      }
    }
    .width('100%')
    .height('100%')
  }
}
