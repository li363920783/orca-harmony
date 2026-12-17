/**
 * Overview feed. Each kind of thing gets its own card and its own row shape, so a bot never
 * reads like a session or a workspace: round face = bot, colour bar = live session, tinted
 * icon tile = shortcut. Cards enter on the native spring, staggered top to bottom.
 */
import { curves } from '@kit.ArkUI';
import {
  AgentSession, BotRow, botSubtitle, collectSessions, isRecentSession, relativeTime, SessionRef, sessionFacts,
  WorkspaceRow
} from '../../orca/app/WorkspaceModels';
import { HomeItemReplyInfo, HomeItemRow } from '../../orca/app/homeItems';
import { ITEM_STATUS_NEEDS_YOU, statusIcon, statusLabel } from '../../orca/app/botItemsApi';
import { BotAvatar } from '../../orca/ui/BotAvatar';
import { AgentMark } from '../../orca/ui/AgentMark';
import { CountBadge, StateMark } from '../../orca/ui/StatusDot';
import { HomeHeader } from '../../orca/ui/HomeHeader';
import {
  BACKDROP_ID, GLASS_BLUR, glassSurface, PRESS_SCALE, SPRING_SOFT
} from '../../orca/ui/Chrome';

const MAX_BOTS: number = 3;
const MAX_SESSIONS: number = 3;

function topBots(bots: BotRow[]): BotRow[] {
  const out: BotRow[] = [];
  for (let i = 0; i < bots.length && out.length < MAX_BOTS; i++) {
    out.push(bots[i]);
  }
  return out;
}

/**
 * Live sessions for the feed, built by the same collector the 会话 tab uses so the workspace
 * label is the row's own title and cannot repeat the conversation name. When nothing is running
 * it falls back to sessions active in the last 24h only; older ones stay behind 查看全部.
 */
function feedSessions(rows: WorkspaceRow[]): SessionRef[] {
  const all = collectSessions(rows);
  const live: SessionRef[] = [];
  for (let i = 0; i < all.length && live.length < MAX_SESSIONS; i++) {
    const state = all[i].agent.state;
    if (state === 'working' || state === 'waiting' || state === 'blocked' || state === 'permission') {
      live.push(all[i]);
    }
  }
  if (live.length > 0) {
    return live;
  }
  const now = Date.now();
  const recent: SessionRef[] = [];
  for (let i = 0; i < all.length && recent.length < MAX_SESSIONS; i++) {
    if (isRecentSession(all[i], now)) {
      recent.push(all[i]);
    }
  }
  return recent;
}

function agentTitle(agent: AgentSession): string {
  if (agent.title.length > 0) {
    return agent.title;
  }
  return agent.agentType.length > 0 ? agent.agentType : '会话';
}

/**
 * Session subtitle: where it runs and which agent, never a repeat of the line above it. The
 * workspace row is often named after the agent itself ("老五"), so the comparison is against the
 * title too, not just against the agent type.
 */
function sessionSubtitle(ref: SessionRef): string {
  return sessionFacts(ref, agentTitle(ref.agent));
}

function needsState(state: string): boolean {
  return state === 'blocked' || state === 'permission';
}

/** Readable state next to the mark, same words the bot hub and 会话 tab use. */
function stateLabel(state: string): string {
  if (state === 'working') {
    return '工作中';
  }
  if (state === 'waiting') {
    return '等待中';
  }
  if (needsState(state)) {
    return '需要你';
  }
  if (state === 'done') {
    return '已完成';
  }
  return '空闲';
}

@ComponentV2
export struct OverviewTab {
  @Param bots: BotRow[] = [];
  @Param rows: WorkspaceRow[] = [];
  @Param homeItems: HomeItemRow[] = [];
  @Param homeItemsLoading: boolean = false;
  @Param homeItemsError: string = '';
  @Param replyingUid: string = '';
  @Param refreshing: boolean = false;
  @Event onRefresh: () => void = (): void => {};
  @Event onSettings: () => void = (): void => {};
  @Event onOpenTodo: (row: HomeItemRow) => void = (row: HomeItemRow): void => {};
  @Event onQuickReply: (row: HomeItemRow, decisionIndex: number, replyIndex: number) => void =
    (row: HomeItemRow, decisionIndex: number, replyIndex: number): void => {};
  @Event onOpenBot: (bot: BotRow) => void = (bot: BotRow): void => {};
  @Event onOpenSession: (ref: SessionRef) => void = (ref: SessionRef): void => {};
  @Event onOpenWorkspace: (row: WorkspaceRow) => void = (row: WorkspaceRow): void => {};
  @Event onNewWorkspace: () => void = (): void => {};
  @Event onOpenTasks: () => void = (): void => {};
  @Event onOpenHistory: () => void = (): void => {};
  /** Tapping the 待你处理 number lands on the bots list, needs-you first. */
  @Event onOpenInbox: () => void = (): void => {};
  /** 查看全部 / 活跃 Agent lands on the 会话 list, 进行中 grouped like Android's Agents tab. */
  @Event onOpenSessions: () => void = (): void => {};
  @Event onScrollY: (offset: number) => void = (offset: number): void => {};
  /** Status-bar height in vp, handed down from the window insets. */
  @Param topInset: number = 0;

  @Local fabIn: boolean = false;
  @Local fabPressed: boolean = false;
  /** Flips once after first layout; every card's opacity/offset animates from it. */
  @Local appear: boolean = false;
  /** 滚动停下来就让顶部长虹玻璃重新抓一次下面的内容。 */
  @Local reedKey: number = 0;
  @Local pressedKey: string = '';

  /** Agents actually doing something, not every agent on the host. */
  private activeCount(): number {
    const all = collectSessions(this.rows);
    let n = 0;
    for (let i = 0; i < all.length; i++) {
      const state = all[i].agent.state;
      if (state === 'working' || state === 'waiting' || state === 'blocked' || state === 'permission') {
        n++;
      }
    }
    return n;
  }

  private needsYouCount(): number {
    let n = 0;
    for (let i = 0; i < this.bots.length; i++) {
      n += this.bots[i].needsYou;
    }
    return n;
  }

  /**
   * Red number = asks not yet opened. The number stays the honest count of unanswered asks (the
   * host drops one only when it is answered or goes stale), so reading the inbox clears the red,
   * not the to-do — the same rule the desktop dots follow.
   */
  private hasNewNeedsYou(): boolean {
    for (let i = 0; i < this.bots.length; i++) {
      if (this.bots[i].needsYouNew) {
        return true;
      }
    }
    return false;
  }

  aboutToAppear(): void {
    setTimeout((): void => { this.appear = true; }, 80);
    setTimeout((): void => { this.fabIn = true; }, 260);
  }

  private press(key: string): void {
    this.pressedKey = key;
  }

  private release(): void {
    this.pressedKey = '';
  }

  private isPressed(key: string): boolean {
    return this.pressedKey === key;
  }

  @Builder
  sectionTitle(title: string, count: number, more: string = '') {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
      if (count > 0) {
        Text('' + count)
          .fontSize(10)
          .fontColor($r('app.color.faint'))
          .padding({ left: 6, right: 6, top: 1, bottom: 1 })
          .borderRadius(8)
          .backgroundColor($r('app.color.subtle'))
      }
      if (more.length > 0) {
        Text(more)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .padding({ left: 4, top: 4, bottom: 4 })
          .onClick((): void => { this.onOpenSessions(); })
      }
    }
    .width('100%')
    .padding({ left: 6, right: 6, top: 14, bottom: 6 })
  }

  /** Summary strip: the three numbers worth knowing at a glance, big enough to read standing. */
  @Builder
  summaryCard() {
    Row() {
      Column({ space: 2 }) {
        Text('' + this.rows.length)
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
        Text('工作区')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Divider()
        .vertical(true)
        .height(30)
        .color($r('app.color.divider'))

      Column({ space: 2 }) {
        Text('' + this.activeCount())
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.running'))
        Text('活跃 Agent')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 16 })
      .onClick((): void => { this.onOpenSessions(); })

      Divider()
        .vertical(true)
        .height(30)
        .color($r('app.color.divider'))

      Column({ space: 2 }) {
        Text('' + this.needsYouCount())
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.hasNewNeedsYou() ? $r('app.color.danger') : $r('app.color.faint'))
        Text('待你处理')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 16 })
      .onClick((): void => { this.onOpenInbox(); })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 16, bottom: 16 })
  }

  /** Bot rows: round face, two lines of its own words, the ask count on the right. */
  @Builder
  botLine(bot: BotRow) {
    Row({ space: 12 }) {
      BotAvatar({ bot: bot, diameter: 36, surface: $r('app.color.canvas') })
      Column({ space: 3 }) {
        Text(bot.name.length > 0 ? bot.name : '未命名机器人')
          .fontSize(16)
          .fontWeight(bot.needsYou > 0 ? FontWeight.Bold : FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(botSubtitle(bot))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .lineHeight(15)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Column({ space: 4 }) {
        CountBadge({ count: bot.needsYou, fresh: bot.needsYouNew })
        Text(relativeTime(bot.lastActivityAt))
          .fontSize(10)
          .fontColor($r('app.color.faint'))
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .constraintSize({ minHeight: 66 })
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .opacity(bot.paused ? 0.55 : (this.isPressed(bot.id) ? 0.75 : 1))
    .scale({
      x: this.isPressed(bot.id) ? PRESS_SCALE : 1,
      y: this.isPressed(bot.id) ? PRESS_SCALE : 1
    })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.press(bot.id);
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.release();
      }
    })
    .onClick((): void => { this.onOpenBot(bot); })
  }

  /**
   * Session rows: state mark on the left, then title and a footer line with the shared agent
   * mark (Android MobileAgentListRows: 13px icon before place text).
   */
  @Builder
  sessionLine(ref: SessionRef) {
    Row({ space: 11 }) {
      StateMark({ state: ref.agent.state, diameter: 9 })
      Column({ space: 3 }) {
        Text(agentTitle(ref.agent))
          .fontSize(15)
          .fontWeight(needsState(ref.agent.state) ? FontWeight.Medium : FontWeight.Normal)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 5 }) {
          AgentMark({
            agent: ref.agent.agentType.length > 0 ? ref.agent.agentType : ref.agent.agent,
            markSize: 13
          })
          Text(sessionSubtitle(ref))
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Column({ space: 4 }) {
        Text(stateLabel(ref.agent.state))
          .fontSize(10)
          .fontColor(needsState(ref.agent.state) ? $r('app.color.notice_warning')
            : $r('app.color.muted'))
        Text(relativeTime(ref.agent.updatedAt))
          .fontSize(10)
          .fontColor($r('app.color.faint'))
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .constraintSize({ minHeight: 58 })
    .padding({ left: 14, right: 14, top: 8, bottom: 8 })
    .opacity(this.isPressed(ref.agent.paneKey) ? 0.75 : 1)
    .scale({
      x: this.isPressed(ref.agent.paneKey) ? PRESS_SCALE : 1,
      y: this.isPressed(ref.agent.paneKey) ? PRESS_SCALE : 1
    })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.press(ref.agent.paneKey);
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.release();
      }
    })
    .onClick((): void => { this.onOpenSession(ref); })
  }

  private todoKey(row: HomeItemRow): string {
    return 'todo|' + row.uid + '|' + row.status + '|' + row.lastActivityAt + '|' + row.unseen
      + '|' + row.summary + '|' + row.decisions.length + '|' + row.questionText;
  }

  /** Todo rows: title, latest hint, bot/time, and inline quick replies for a pending ask. */
  @Builder
  todoLine(row: HomeItemRow) {
    Column({ space: 6 }) {
      Row({ space: 10 }) {
        Stack() {
          Text(statusIcon(row.status))
            .fontSize(14)
        }
        .width(30)
        .height(30)
        .borderRadius(10)
        .backgroundColor($r('app.color.subtle'))
        .margin({ top: 2 })

        Column({ space: 3 }) {
          Row({ space: 6 }) {
            if (row.unseen) {
              Circle()
                .width(6)
                .height(6)
                .fill($r('app.color.danger'))
            }
            Text(row.title)
              .fontSize(15)
              .fontWeight(row.status === ITEM_STATUS_NEEDS_YOU || row.unseen ? FontWeight.Bold
                : FontWeight.Medium)
              .fontColor($r('app.color.ink'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(row.summary)
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Row({ space: 6 }) {
            Text(row.botName)
              .fontSize(11)
              .fontColor($r('app.color.faint'))
            Text(statusLabel(row.status))
              .fontSize(11)
              .fontColor(row.status === ITEM_STATUS_NEEDS_YOU ? $r('app.color.notice_warning')
                : $r('app.color.muted'))
            Text(relativeTime(row.lastActivityAt))
              .fontSize(11)
              .fontColor($r('app.color.faint'))
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(13)
          .fontColor([$r('app.color.faint')])
          .margin({ top: 6 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      .onClick((): void => { this.onOpenTodo(row); })

      if (row.decisions.length > 0) {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(row.decisions[0].replies.slice(0, 4), (reply: HomeItemReplyInfo): void => {
            Button(reply.recommended ? reply.label + ' ✓' : reply.label)
              .height(30)
              .margin({ right: 8, top: 4 })
              .padding({ left: 12, right: 12 })
              .fontSize(12)
              .fontColor(reply.recommended ? $r('app.color.on_primary_action')
                : $r('app.color.primary_action'))
              .backgroundColor(reply.recommended ? $r('app.color.primary_action')
                : $r('app.color.subtle'))
              .borderRadius(15)
              .enabled(this.replyingUid.length === 0)
              .opacity(this.replyingUid.length === 0 || this.replyingUid === row.uid ? 1 : 0.5)
              .onClick((): void => {
                this.onQuickReply(row, 0, row.decisions[0].replies.indexOf(reply));
              })
          }, (reply: HomeItemReplyInfo): string => 'hr|' + reply.label + '|' + reply.recommended)
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
  }

  /** Shortcut row: tinted icon tile and one line of what it opens. A row with no tap does not
   *  dip under the finger, so a read-only line never pretends to be a button. */
  @Builder
  shortcutRow(key: string, icon: Resource, tint: ResourceColor, title: string, hint: string,
    onTap: (() => void) | null, chevron: boolean = true) {
    Row({ space: 12 }) {
      Stack() {
        SymbolGlyph(icon)
          .fontSize(18)
          .fontColor([tint])
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundColor($r('app.color.subtle'))
      .border({ width: 1, color: $r('app.color.card_border') })

      Column({ space: 2 }) {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
        Text(hint)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (chevron) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(13)
          .fontColor([$r('app.color.faint')])
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 60 })
    .padding({ left: 14, right: 14, top: 8, bottom: 8 })
    .opacity(this.isPressed(key) ? 0.75 : 1)
    .scale({
      x: this.isPressed(key) ? PRESS_SCALE : 1,
      y: this.isPressed(key) ? PRESS_SCALE : 1
    })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (onTap === null) {
        return;
      }
      if (event.type === TouchType.Down) {
        this.press(key);
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.release();
      }
    })
    .onClick((): void => {
      if (onTap !== null) {
        onTap();
      }
    })
  }

  @Builder
  cardDivider() {
    Divider()
      .color($r('app.color.divider'))
      .margin({ left: 14, right: 14 })
  }

  /** The one button on the feed: solid ink, full width, spring press and a short lift on entry. */
  @Builder
  newButton() {
    Row({ space: 10 }) {
      SymbolGlyph($r('sys.symbol.plus'))
        .fontSize(16)
        .fontColor([$r('app.color.on_primary_action')])
      Text('新建工作区')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.on_primary_action'))
    }
    .width('100%')
    .height(52)
    .justifyContent(FlexAlign.Center)
    .borderRadius(17)
    .backgroundColor($r('app.color.primary_action'))
    .shadow({ radius: 14, color: $r('app.color.shadow'), offsetY: 6 })
    .scale({
      x: (this.isPressed('new') ? 0.97 : 1) * (this.appear ? 1 : 0.94),
      y: (this.isPressed('new') ? 0.97 : 1) * (this.appear ? 1 : 0.94)
    })
    .opacity(this.appear ? 1 : 0)
    .animation({ duration: 320, delay: this.appear ? 380 : 0, curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.press('new');
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.release();
      }
    })
    .onClick((): void => { this.onNewWorkspace(); })
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        HomeHeader({
          topInset: this.topInset,
          title: '总览',
          subtitle: this.rows.length + ' 个工作区 · ' + this.bots.length + ' 个机器人',
          refreshing: this.refreshing,
          showRefresh: true,
          showSettings: true,
          reedSrcId: BACKDROP_ID,
          reedKey: this.reedKey,
          onRefresh: this.onRefresh,
          onSettings: this.onSettings
        })
        Scroll() {
          Column({ space: 0 }) {
            // 摘要
            Column() {
              this.summaryCard()
            }
            .width('100%')
            .borderRadius(20)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .shadow({ radius: 18, color: $r('app.color.shadow'), offsetY: 8 })
            .opacity(this.appear ? 1 : 0)
            .translate({ y: this.appear ? 0 : 16 })
            .animation({ duration: 340, delay: this.appear ? 0 : 0, curve: SPRING_SOFT })

            // 待办：首页直达，点进详情，支持快捷审批与改状态
            if (this.homeItems.length > 0 || this.homeItemsLoading || this.homeItemsError.length > 0
              || this.bots.length > 0) {
              this.sectionTitle('待办', this.homeItems.length)
              Column() {
                if (this.homeItems.length === 0 && this.homeItemsLoading) {
                  Row({ space: 8 }) {
                    LoadingProgress()
                      .width(18)
                      .height(18)
                      .color($r('app.color.muted'))
                    Text('正在读取待办…')
                      .fontSize(13)
                      .fontColor($r('app.color.muted'))
                  }
                  .width('100%')
                  .padding({ left: 14, right: 14, top: 14, bottom: 14 })
                } else if (this.homeItems.length === 0 && this.homeItemsError.length > 0) {
                  Text(this.homeItemsError)
                    .fontSize(12)
                    .fontColor($r('app.color.error_text'))
                    .width('100%')
                    .padding({ left: 14, right: 14, top: 14, bottom: 14 })
                } else if (this.homeItems.length === 0) {
                  Text('没有待办事项')
                    .fontSize(13)
                    .fontColor($r('app.color.muted'))
                    .width('100%')
                    .padding({ left: 14, right: 14, top: 14, bottom: 14 })
                } else {
                  ForEach(this.homeItems, (row: HomeItemRow, index: number): void => {
                    if (index > 0) {
                      this.cardDivider()
                    }
                    this.todoLine(row)
                  }, (row: HomeItemRow): string => this.todoKey(row))
                }
              }
              .width('100%')
              .borderRadius(20)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
              .clip(true)
              .opacity(this.appear ? 1 : 0)
              .translate({ y: this.appear ? 0 : 16 })
              .animation({ duration: 340, delay: this.appear ? 30 : 0, curve: SPRING_SOFT })
            }

            // 机器人：圆形头像
            if (this.bots.length > 0) {
              this.sectionTitle('机器人', this.bots.length)
              Column() {
                ForEach(topBots(this.bots), (bot: BotRow, index: number): void => {
                  if (index > 0) {
                    this.cardDivider()
                  }
                  this.botLine(bot)
                }, (bot: BotRow): string => 'b|' + bot.id + '|' + bot.needsYou + '|' + bot.needsYouNew
                  + '|' + bot.lastActivityAt)
              }
              .width('100%')
              .borderRadius(20)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
              .clip(true)
              .opacity(this.appear ? 1 : 0)
              .translate({ y: this.appear ? 0 : 16 })
              .animation({ duration: 340, delay: this.appear ? 60 : 0, curve: SPRING_SOFT })
            }

            // 进行中：进行中的任务置顶，红点/数量直接看得到；无进行中时退回 24h 内最近会话，过期的不再展示。
            if (collectSessions(this.rows).length > 0) {
              this.sectionTitle(this.activeCount() > 0 ? '进行中' : '最近会话',
                this.activeCount() > 0 ? this.activeCount() : feedSessions(this.rows).length, '查看全部')
              Column() {
                if (feedSessions(this.rows).length > 0) {
                  ForEach(feedSessions(this.rows), (ref: SessionRef, index: number): void => {
                    if (index > 0) {
                      this.cardDivider()
                    }
                    this.sessionLine(ref)
                  }, (ref: SessionRef): string => 's|' + ref.agent.paneKey + '|' + ref.agent.state)
                } else {
                  Text('最近 24 小时没有会话')
                    .fontSize(13)
                    .fontColor($r('app.color.muted'))
                    .width('100%')
                    .padding({ left: 18, right: 18, top: 14, bottom: 14 })
                }
              }
              .width('100%')
              .borderRadius(20)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
              .clip(true)
              .opacity(this.appear ? 1 : 0)
              .translate({ y: this.appear ? 0 : 16 })
              .animation({ duration: 340, delay: this.appear ? 120 : 0, curve: SPRING_SOFT })
            }

            // 更多：彩色图标块，和上面两类行明显不同
            this.sectionTitle('更多', 0)
            Column() {
              // Every other shortcut opens a page; this one pointed at nothing and swallowed taps.
              this.shortcutRow('computer', $r('sys.symbol.pc'), $r('app.color.transitioning'), '电脑与配对',
                this.rows.length + ' 个工作区 · ' + this.activeCount() + ' 个活跃', this.onSettings, true)
              this.cardDivider()
              this.shortcutRow('tasks', $r('sys.symbol.checkmark'), $r('app.color.running'), 'Linear 任务',
                '团队、问题列表、详情与评论', this.onOpenTasks)
              this.cardDivider()
              this.shortcutRow('history', $r('sys.symbol.clock'), $r('app.color.active_dot'), '历史会话',
                '最近会话、全文搜索、接续与交接', this.onOpenHistory)
            }
            .width('100%')
            .borderRadius(20)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)
            .opacity(this.appear ? 1 : 0)
            .translate({ y: this.appear ? 0 : 16 })
            .animation({ duration: 340, delay: this.appear ? 180 : 0, curve: SPRING_SOFT })

            Column() {
              this.newButton()
            }
            .width('100%')
            .margin({ top: 16 })
          }
          .width('100%')
          // FAB 的 margin bottom 160 + 自身 56 = 顶边离底 216；留白给到 236，滚到底时 FAB 不再压住「新建工作区」。
          .padding({ left: 14, right: 14, bottom: 236 })
        }
        .align(Alignment.Top)
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .onScroll((offset: number): void => { this.onScrollY(-offset); })
        .onScrollStop((): void => { this.reedKey++; })
      }
      .width('100%')
      .height('100%')

      Stack() {
        SymbolGlyph($r('sys.symbol.plus'))
          .fontSize(24)
          .fontColor([$r('app.color.on_primary_action')])
      }
      .width(56)
      .height(56)
      .borderRadius(28)
      .backgroundColor($r('app.color.primary_action'))
      // 深色实底上叠 systemMaterial / backgroundBlurStyle 都会被洗成中灰；这里两个都不叠。
      .shadow({ radius: 18, color: $r('app.color.shadow'), offsetY: 7 })
      .scale({
        x: (this.fabPressed ? 0.92 : 1) * (this.fabIn ? 1 : 0.6),
        y: (this.fabPressed ? 0.92 : 1) * (this.fabIn ? 1 : 0.6)
      })
      .opacity(this.fabIn ? 1 : 0)
      .animation({ duration: this.fabIn ? 220 : 140, curve: curves.springMotion(0.45, 0.8) })
      .margin({ right: 20, bottom: 160 })
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down) {
          this.fabPressed = true;
        } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          this.fabPressed = false;
        }
      })
      .onClick((): void => { this.onNewWorkspace(); })
    }
    .width('100%')
    .height('100%')
  }
}
