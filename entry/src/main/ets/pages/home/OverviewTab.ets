/**
 * Android-aligned 动态 feed: Bots / 活跃 / 电脑 grouped flat cards, then 待办 and a small 更多 card.
 * Every line of copy comes from existing host/local fields; missing desktop-only stats stay absent.
 */
import { curves } from '@kit.ArkUI';
import {
  AgentSession, BotRow, botSubtitle, botWorkspaces, collectSessions, isRecentSession, relativeTime, SessionRef,
  sessionFacts, WorkspaceRow
} from '../../orca/app/WorkspaceModels';
import { agentRowPreview, botActivityLine } from '../../orca/app/androidLayout';
import { HomeItemReplyInfo, HomeItemRow } from '../../orca/app/homeItems';
import { ITEM_STATUS_NEEDS_YOU, statusLabel } from '../../orca/app/botItemsApi';
import { BotAvatar } from '../../orca/ui/BotAvatar';
import { AgentStatusMark } from '../../orca/ui/AgentMark';
import { CountBadge, ItemStatusMark } from '../../orca/ui/StatusDot';
import { HomeHeader } from '../../orca/ui/HomeHeader';
import { BACKDROP_ID, SPRING_SOFT } from '../../orca/ui/Chrome';

const MAX_BOTS: number = 3;
const MAX_SESSIONS: number = 3;

class HostCard {
  key: string = '';
  label: string = '';
  workspaces: number = 0;
  active: number = 0;
  needsYou: number = 0;
}

function workingAgentsOf(bot: BotRow, rows: WorkspaceRow[]): number {
  const ws = botWorkspaces(rows, bot);
  let n = 0;
  for (let i = 0; i < ws.length; i++) {
    for (let j = 0; j < ws[i].agents.length; j++) {
      const state = ws[i].agents[j].state;
      if (state === 'working' || state === 'active') {
        n++;
      }
    }
  }
  if (n === 0 && bot.status === 'working') {
    return 1;
  }
  return n;
}

/** A bot needs the front row when it asks something or has a live turn. */
function botHasWork(bot: BotRow, rows: WorkspaceRow[]): boolean {
  return bot.needsYou > 0 || bot.status === 'working' || bot.status === 'permission'
    || workingAgentsOf(bot, rows) > 0;
}

function compareActiveBots(a: BotRow, b: BotRow): number {
  const rankA = (a.needsYou > 0 ? 2 : 0) + (a.status === 'permission' ? 1 : 0);
  const rankB = (b.needsYou > 0 ? 2 : 0) + (b.status === 'permission' ? 1 : 0);
  if (rankA !== rankB) {
    return rankB - rankA;
  }
  if (a.lastActivityAt !== b.lastActivityAt) {
    return b.lastActivityAt - a.lastActivityAt;
  }
  return a.name.localeCompare(b.name);
}

function compareRecentBots(a: BotRow, b: BotRow): number {
  if (a.lastActivityAt !== b.lastActivityAt) {
    return b.lastActivityAt - a.lastActivityAt;
  }
  return a.name.localeCompare(b.name);
}

/**
 * Feed Bots card: bots with work first (needs you / working), then by newest activity. When any
 * bot has work, only those show so idle bots never fill the front row; otherwise show recent bots.
 */
function topBots(bots: BotRow[], rows: WorkspaceRow[]): BotRow[] {
  const active: BotRow[] = [];
  const idle: BotRow[] = [];
  for (let i = 0; i < bots.length; i++) {
    if (botHasWork(bots[i], rows)) {
      active.push(bots[i]);
    } else {
      idle.push(bots[i]);
    }
  }
  if (active.length > 0) {
    active.sort(compareActiveBots);
    return active.slice(0, MAX_BOTS);
  }
  idle.sort(compareRecentBots);
  return idle.slice(0, MAX_BOTS);
}

function botFeedKey(bot: BotRow, rows: WorkspaceRow[]): string {
  return 'b|' + bot.id + '|' + bot.needsYou + '|' + bot.needsYouNew + '|' + bot.lastActivityAt
    + '|' + bot.preview + '|' + bot.status + '|' + workingAgentsOf(bot, rows);
}

/** Live sessions first; when nothing is running fall back to the last 24h only. */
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
  if (agent.conversationName.length > 0) {
    return agent.conversationName;
  }
  if (agent.title.length > 0) {
    return agent.title;
  }
  if (agent.taskTitle.length > 0) {
    return agent.taskTitle;
  }
  return agent.agentType.length > 0 ? agent.agentType : '会话';
}

function needsState(state: string): boolean {
  return state === 'blocked' || state === 'permission';
}

function liveState(state: string): boolean {
  return state === 'working' || state === 'waiting' || needsState(state);
}

/**
 * Live agents on one workspace row. Host `isActive` also marks unread/recent idle rows,
 * so a host card must count real agent states instead (older hosts without agents fall back
 * to the row's own status).
 */
function liveAgentsOf(row: WorkspaceRow): number {
  if (row.agents.length === 0) {
    return liveState(row.status) ? 1 : 0;
  }
  let live = 0;
  for (let i = 0; i < row.agents.length; i++) {
    if (liveState(row.agents[i].state)) {
      live++;
    }
  }
  return live;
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
  @Param syncLabel: string = '';
  @Param syncStale: boolean = false;
  @Param topInset: number = 0;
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
  @Event onOpenInbox: () => void = (): void => {};
  @Event onOpenSessions: () => void = (): void => {};
  @Event onOpenWorkspaces: () => void = (): void => {};
  @Event onScrollY: (offset: number) => void = (offset: number): void => {};

  @Local fabIn: boolean = false;
  @Local fabPressed: boolean = false;
  @Local appear: boolean = false;
  @Local reedKey: number = 0;
  @Local pressedKey: string = '';

  aboutToAppear(): void {
    setTimeout((): void => { this.appear = true; }, 60);
    setTimeout((): void => { this.fabIn = true; }, 220);
  }

  private activeCount(): number {
    const all = collectSessions(this.rows);
    let n = 0;
    for (let i = 0; i < all.length; i++) {
      if (liveState(all[i].agent.state)) {
        n++;
      }
    }
    return n;
  }

  private botWorkingCount(bot: BotRow): number {
    const ws = botWorkspaces(this.rows, bot);
    let n = 0;
    for (let i = 0; i < ws.length; i++) {
      for (let j = 0; j < ws[i].agents.length; j++) {
        const state = ws[i].agents[j].state;
        if (state === 'working' || state === 'active') {
          n++;
        }
      }
    }
    if (n === 0 && bot.status === 'working') {
      return 1;
    }
    return n;
  }

  private feedBots(): BotRow[] {
    return topBots(this.bots, this.rows);
  }

  private hostCards(): HostCard[] {
    const out: HostCard[] = [];
    for (let i = 0; i < this.rows.length; i++) {
      const row = this.rows[i];
      const key = row.hostId.length > 0 ? row.hostId : 'local';
      const label = row.hostLabel.length > 0 ? row.hostLabel : '这台电脑';
      let card: HostCard | undefined = undefined;
      for (let j = 0; j < out.length; j++) {
        if (out[j].key === key) {
          card = out[j];
          break;
        }
      }
      if (card === undefined) {
        card = new HostCard();
        card.key = key;
        card.label = label;
        out.push(card);
      }
      card.workspaces++;
      card.active += liveAgentsOf(row);
    }
    for (let i = 0; i < this.bots.length; i++) {
      const bot = this.bots[i];
      const key = bot.hostId.length > 0 ? bot.hostId : 'local';
      const label = bot.hostLabel.length > 0 ? bot.hostLabel : '这台电脑';
      let card: HostCard | undefined = undefined;
      for (let j = 0; j < out.length; j++) {
        if (out[j].key === key) {
          card = out[j];
          break;
        }
      }
      if (card === undefined) {
        card = new HostCard();
        card.key = key;
        card.label = label;
        out.push(card);
      }
      card.needsYou += bot.needsYou;
    }
    return out;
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
  sectionHeading(title: string, count: number, showCount: boolean, aside: string,
    onAside: () => void) {
    Row({ space: 6 }) {
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
      if (showCount) {
        Text('' + count)
          .fontSize(13)
          .fontColor($r('app.color.muted'))
      }
      Blank()
      if (aside.length > 0) {
        Text(aside)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.accent_blue_text'))
          .padding({ left: 6, top: 4, bottom: 4 })
          .onClick((): void => { onAside(); })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 16, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  cardDivider(leftInset: number) {
    Divider()
      .color($r('app.color.divider'))
      .margin({ left: leftInset, right: 0 })
  }

  /** Bot row: 32 avatar + name / activity line with trailing age (Android MobileBotRowView). */
  @Builder
  botLine(bot: BotRow) {
    Row({ space: 12 }) {
      BotAvatar({ bot: bot, diameter: 32, surface: $r('app.color.raised') })
      Column({ space: 2 }) {
        Row({ space: 6 }) {
          Text(bot.name.length > 0 ? bot.name : '未命名机器人')
            .fontSize(15)
            .fontWeight(bot.needsYou > 0 ? FontWeight.Bold : FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          CountBadge({ count: bot.needsYou, fresh: bot.needsYouNew })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Row({ space: 8 }) {
          Text(botActivityLine(this.botWorkingCount(bot), bot.needsYou, botSubtitle(bot),
            bot.name.length > 0 ? bot.name : '暂无动态'))
            .fontSize(13)
            .lineHeight(18)
            .fontColor(bot.needsYou > 0 ? $r('app.color.notice_warning') : $r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(relativeTime(bot.lastActivityAt))
            .fontSize(12)
            .fontColor($r('app.color.faint'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .opacity(bot.paused ? 0.55 : (this.isPressed(bot.id) ? 0.75 : 1))
    .onClick((): void => { this.onOpenBot(bot); })
  }

  /** Agent row: ring state glyph 24, title+time, preview, then 13px agent mark + place. */
  @Builder
  agentLine(ref: SessionRef) {
    Row({ space: 12 }) {
      Stack() {
        AgentStatusMark({
          agent: ref.agent.agentType.length > 0 ? ref.agent.agentType : ref.agent.agent,
          state: ref.agent.state,
          markSize: 20
        })
      }
      .width(26)
      .height(26)
      .alignContent(Alignment.Top)

      Column({ space: 2 }) {
        Row({ space: 8 }) {
          Text(agentTitle(ref.agent))
            .fontSize(15)
            .fontWeight(needsState(ref.agent.state) ? FontWeight.Medium : FontWeight.Normal)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(relativeTime(ref.agent.updatedAt))
            .fontSize(12)
            .fontColor($r('app.color.faint'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text((needsState(ref.agent.state) ? '需要你 · ' : '')
          + agentRowPreview(ref.agent.toolName, ref.agent.toolInput, ref.agent.lastAssistantMessage,
            ref.agent.prompt))
          .fontSize(13)
          .lineHeight(18)
          .fontColor(needsState(ref.agent.state) ? $r('app.color.notice_warning')
            : $r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row({ space: 6 }) {
          Text(sessionFacts(ref, agentTitle(ref.agent)))
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 68 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .opacity(this.isPressed(ref.agent.paneKey) ? 0.75 : 1)
    .onClick((): void => { this.onOpenSession(ref); })
  }

  @Builder
  hostLine(card: HostCard) {
    Row({ space: 12 }) {
      Stack() {
        Circle({ width: 8, height: 8 })
          .fill($r('app.color.running'))
      }
      .width(24)
      .height(24)
      .alignContent(Alignment.Center)

      Column({ space: 2 }) {
        Text(card.label)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(card.workspaces + ' 个工作区 · ' + card.active + ' 个活跃'
          + (card.needsYou > 0 ? ' · ' + card.needsYou + ' 个需要你' : ''))
          .fontSize(13)
          .lineHeight(18)
          .fontColor(card.needsYou > 0 ? $r('app.color.notice_warning') : $r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      CountBadge({ count: card.needsYou, fresh: true })
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(15)
        .fontColor([$r('app.color.faint')])
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
    .opacity(this.isPressed('host-' + card.key) ? 0.75 : 1)
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.press('host-' + card.key);
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.release();
      }
    })
    .onClick((): void => { this.onOpenWorkspaces(); })
  }

  @Builder
  pairRow() {
    Row({ space: 12 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.plus'))
          .fontSize(17)
          .fontColor([$r('app.color.accent_blue_text')])
      }
      .width(24)
      .height(24)
      .alignContent(Alignment.Center)

      Text('配对电脑')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.accent_blue_text'))
        .layoutWeight(1)

      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(15)
        .fontColor([$r('app.color.accent_blue_text')])
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
    .onClick((): void => { this.onSettings(); })
  }

  private todoKey(row: HomeItemRow): string {
    return 'todo|' + row.uid + '|' + row.status + '|' + row.lastActivityAt + '|' + row.unseen
      + '|' + row.summary + '|' + row.decisions.length + '|' + row.questionText;
  }

  @Builder
  todoLine(row: HomeItemRow) {
    Column({ space: 6 }) {
      Row({ space: 10 }) {
        ItemStatusMark({ status: row.status, tileSize: 28, glyphSize: 16 })
          .margin({ top: 2 })
        Column({ space: 3 }) {
          Row({ space: 6 }) {
            Text(row.title)
              .fontSize(15)
              .fontWeight(row.status === ITEM_STATUS_NEEDS_YOU || row.unseen ? FontWeight.Bold
                : FontWeight.Medium)
              .fontColor($r('app.color.ink'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (row.unseen) {
              Circle()
                .width(8)
                .height(8)
                .fill($r('app.color.ink'))
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)

          Text(row.summary)
            .fontSize(13)
            .lineHeight(18)
            .fontColor(row.status === ITEM_STATUS_NEEDS_YOU ? $r('app.color.notice_warning')
              : $r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Row({ space: 6 }) {
            Text(row.botName.length > 0 ? row.botName + ' · ' + statusLabel(row.status)
              : statusLabel(row.status))
              .fontSize(12)
              .fontColor($r('app.color.muted'))
            Blank()
            Text(relativeTime(row.lastActivityAt))
              .fontSize(12)
              .fontColor($r('app.color.faint'))
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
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
                : $r('app.color.accent_blue_text'))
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
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
  }

  @Builder
  shortcutRow(key: string, icon: Resource, title: string, onTap: () => void) {
    Row({ space: 12 }) {
      Stack() {
        SymbolGlyph(icon)
          .fontSize(17)
          .fontColor([$r('app.color.muted')])
      }
      .width(24)
      .height(24)
      .alignContent(Alignment.Center)
      Text(title)
        .fontSize(15)
        .fontColor($r('app.color.ink'))
        .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(15)
        .fontColor([$r('app.color.faint')])
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .alignItems(VerticalAlign.Center)
    .opacity(this.isPressed(key) ? 0.75 : 1)
    .onClick((): void => { onTap(); })
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        HomeHeader({
          topInset: this.topInset,
          title: '动态',
          syncLabel: this.syncLabel,
          syncStale: this.syncStale,
          refreshing: this.refreshing,
          showRefresh: true,
          showSettings: true,
          reedSrcId: BACKDROP_ID,
          reedKey: this.reedKey,
          onRefresh: this.onRefresh,
          onSettings: this.onSettings
        })
        Refresh({ refreshing: this.refreshing }) {
          Scroll() {
          Column({ space: 0 }) {
            if (this.bots.length > 0) {
              this.sectionHeading('Bots', this.bots.length, true, '查看全部 bots', this.onOpenInbox)
              Column() {
                ForEach(this.feedBots(), (bot: BotRow, index: number): void => {
                  if (index > 0) {
                    this.cardDivider(60)
                  }
                  this.botLine(bot)
                }, (bot: BotRow): string => botFeedKey(bot, this.rows))
              }
              .width('100%')
              .backgroundColor($r('app.color.raised'))
              .borderRadius(16)
              .clip(true)
              .border({ width: 1, color: $r('app.color.divider') })
            }

            if (collectSessions(this.rows).length > 0) {
              this.sectionHeading('活跃', this.activeCount() > 0 ? this.activeCount()
                : feedSessions(this.rows).length, this.activeCount() > 0, '查看所有智能体', this.onOpenSessions)
              Column() {
                if (feedSessions(this.rows).length > 0) {
                  ForEach(feedSessions(this.rows), (ref: SessionRef, index: number): void => {
                    if (index > 0) {
                      this.cardDivider(52)
                    }
                    this.agentLine(ref)
                  }, (ref: SessionRef): string => 's|' + ref.agent.paneKey + '|' + ref.agent.state
                    + '|' + ref.agent.updatedAt + '|' + ref.agent.toolName + '|' + ref.agent.lastAssistantMessage)
                } else {
                  Text('最近 24 小时没有会话')
                    .fontSize(13)
                    .fontColor($r('app.color.muted'))
                    .width('100%')
                    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
                }
              }
              .width('100%')
              .backgroundColor($r('app.color.raised'))
              .borderRadius(16)
              .clip(true)
              .border({ width: 1, color: $r('app.color.divider') })
            }

            this.sectionHeading('电脑', 0, false, '', this.onOpenWorkspaces)
            Column() {
              ForEach(this.hostCards(), (card: HostCard, index: number): void => {
                if (index > 0) {
                  this.cardDivider(52)
                }
                this.hostLine(card)
              }, (card: HostCard): string => 'h|' + card.key + '|' + card.workspaces + '|' + card.active
                + '|' + card.needsYou)
              if (this.hostCards().length > 0) {
                this.cardDivider(52)
              }
              this.pairRow()
            }
            .width('100%')
            .backgroundColor($r('app.color.raised'))
            .borderRadius(16)
            .clip(true)
            .border({ width: 1, color: $r('app.color.divider') })

            if (this.homeItems.length > 0 || this.homeItemsLoading || this.homeItemsError.length > 0) {
              this.sectionHeading('待办', this.homeItems.length, this.homeItems.length > 0, '', this.onOpenInbox)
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
                  .padding({ left: 16, right: 16, top: 14, bottom: 14 })
                } else if (this.homeItems.length === 0 && this.homeItemsError.length > 0) {
                  Text(this.homeItemsError)
                    .fontSize(13)
                    .fontColor($r('app.color.error_text'))
                    .width('100%')
                    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
                } else if (this.homeItems.length === 0) {
                  Text('没有待办事项')
                    .fontSize(13)
                    .fontColor($r('app.color.muted'))
                    .width('100%')
                    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
                } else {
                  ForEach(this.homeItems, (row: HomeItemRow, index: number): void => {
                    if (index > 0) {
                      this.cardDivider(54)
                    }
                    this.todoLine(row)
                  }, (row: HomeItemRow): string => this.todoKey(row))
                }
              }
              .width('100%')
              .backgroundColor($r('app.color.raised'))
              .borderRadius(16)
              .clip(true)
              .border({ width: 1, color: $r('app.color.divider') })
            }

            this.sectionHeading('更多', 0, false, '', this.onOpenWorkspaces)
            Column() {
              this.shortcutRow('workspaces', $r('sys.symbol.folder'), '工作区', this.onOpenWorkspaces)
              this.cardDivider(52)
              this.shortcutRow('tasks', $r('sys.symbol.checkmark'), 'Linear 任务', this.onOpenTasks)
              this.cardDivider(52)
              this.shortcutRow('history', $r('sys.symbol.clock'), '历史会话', this.onOpenHistory)
            }
            .width('100%')
            .backgroundColor($r('app.color.raised'))
            .borderRadius(16)
            .clip(true)
            .border({ width: 1, color: $r('app.color.divider') })

            Blank().height(12)
          }
          .width('100%')
          .padding({ left: 0, right: 0, bottom: 190 })
          .opacity(this.appear ? 1 : 0)
          .translate({ y: this.appear ? 0 : 12 })
          .animation({ duration: 240, curve: SPRING_SOFT })
          }
          .align(Alignment.Top)
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .onScroll((offset: number): void => { this.onScrollY(-offset); })
          .onScrollStop((): void => { this.reedKey++; })
        }
        .onRefreshing((): void => { this.onRefresh(); })
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')

      Stack() {
        SymbolGlyph($r('sys.symbol.plus'))
          .fontSize(24)
          .fontColor([Color.White])
      }
      .width(56)
      .height(56)
      .borderRadius(28)
      .backgroundColor($r('app.color.accent_blue'))
      .shadow({ radius: 16, color: $r('app.color.shadow'), offsetY: 6 })
      .scale({
        x: (this.fabPressed ? 0.92 : 1) * (this.fabIn ? 1 : 0.6),
        y: (this.fabPressed ? 0.92 : 1) * (this.fabIn ? 1 : 0.6)
      })
      .opacity(this.fabIn ? 1 : 0)
      .animation({ duration: this.fabIn ? 220 : 140, curve: curves.springMotion(0.45, 0.8) })
      .margin({ right: 18, bottom: 120 })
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