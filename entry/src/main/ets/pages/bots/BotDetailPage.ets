/** Bot hub: face, name, specialty, run state, agent, computer, and every settings page. */
import { BotRow, SessionRef, WorkspaceRow, botWorkspaces, collectSessions, relativeTime } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { BotConfig, readBot, agentLabel, permissionModeLabel } from '../../orca/app/botApi';
import { lookAroundEveryLabel, staleDayLabel, tidyUpEveryLabel } from '../../orca/app/botSettingsApi';
import { BotAvatar } from '../../orca/ui/BotAvatar';
import { StateMark } from '../../orca/ui/StatusDot';
import { GLASS_BLUR, glassSurface, glassThin, PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS, BOT_ROW_ICON_BG } from './BotPageHeader';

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
const PAGE_SKILLS: string = 'skills';
const PAGE_STALE: string = 'stale';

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
  @Local insets: WindowInsets = windowInsets();
  @Local pressedKey: string = '';

  aboutToAppear(): void {
    this.load();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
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
      this.errorText = '读取机器人失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.loading = false;
  }

  private agentText(): string {
    const agent = this.config !== undefined ? this.config.agent : this.bot.agent;
    return agentLabel(agent);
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

  private botSessions(): SessionRef[] {
    return collectSessions(this.botRows());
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

  @Builder
  sessionLine(ref: SessionRef) {
    Row({ space: 10 }) {
      StateMark({ state: ref.agent.state, diameter: 9 })
      Column({ space: 2 }) {
        Text(ref.agent.title.length > 0 ? ref.agent.title : ref.agent.agentType)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
        Text(ref.workspaceName + ' · ' + relativeTime(ref.agent.updatedAt))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 16, right: 16, top: 6, bottom: 6 })
    .scale({ x: this.pressedKey === 's' + ref.agent.paneKey ? PRESS_SCALE : 1, y: this.pressedKey === 's' + ref.agent.paneKey ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedKey = 's' + ref.agent.paneKey;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedKey = '';
      }
    })
    .onClick((): void => { this.onOpenSession(ref); })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({ title: '机器人', topInset: this.topInset(), onBack: this.onBack })

      Scroll() {
        Column({ space: 12 }) {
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
            this.entry('🎭', '身份与头像', PAGE_IDENTITY)
            this.divider()
            this.entry('🛡️', '权限', PAGE_PERMISSIONS)
            this.divider()
            this.entry('👥', '谁可以问', PAGE_WHO_CAN_ASK)
            this.divider()
            this.entry('🔌', '连接器', PAGE_CONNECTORS)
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

          Column({ space: 0 }) {
            this.sectionTitle('它的工作区', this.botRows().length)
            ForEach(this.botRows(), (row: WorkspaceRow): void => {
              this.workspaceLine(row);
            }, (row: WorkspaceRow): string => row.id)
            this.sectionTitle('会话树', this.botSessions().length)
            ForEach(this.botSessions(), (ref: SessionRef): void => {
              this.sessionLine(ref);
            }, (ref: SessionRef): string => ref.agent.paneKey + '|' + ref.agent.state)
          }
          .width('100%')
          .padding({ bottom: 10 })
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })
          .clip(true)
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
    .width('100%')
    .height('100%')
  }
}
