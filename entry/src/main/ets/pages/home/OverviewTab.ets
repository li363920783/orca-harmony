/** Overview feed: bots → active sessions → this computer → new workspace, with the only FAB. */
import { curves } from '@kit.ArkUI';
import { AgentSession, BotRow, botSubtitle, relativeTime, SessionRef, WorkspaceRow } from '../../orca/app/WorkspaceModels';
import { BotAvatar } from '../../orca/ui/BotAvatar';
import { CountBadge, StateMark } from '../../orca/ui/StatusDot';
import { HomeHeader } from '../../orca/ui/HomeHeader';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin } from '../../orca/ui/Chrome';

function topBots(bots: BotRow[]): BotRow[] {
  const out: BotRow[] = [];
  for (let i = 0; i < bots.length && out.length < 3; i++) {
    out.push(bots[i]);
  }
  return out;
}

function activeSessions(rows: WorkspaceRow[]): SessionRef[] {
  const out: SessionRef[] = [];
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    for (let j = 0; j < row.agents.length; j++) {
      const agent: AgentSession = row.agents[j];
      if (agent.state === 'working' || agent.state === 'waiting' || agent.state === 'blocked') {
        const ref = new SessionRef();
        ref.workspaceId = row.id;
        ref.workspaceName = row.displayName.length > 0 ? row.displayName : row.repo;
        ref.repo = row.repo;
        ref.agent = agent;
        out.push(ref);
      }
    }
  }
  out.sort((a: SessionRef, b: SessionRef): number => b.agent.updatedAt - a.agent.updatedAt);
  const capped: SessionRef[] = [];
  for (let i = 0; i < out.length && capped.length < 3; i++) {
    capped.push(out[i]);
  }
  return capped;
}

@ComponentV2
export struct OverviewTab {
  @Param bots: BotRow[] = [];
  @Param rows: WorkspaceRow[] = [];
  @Param refreshing: boolean = false;
  @Event onRefresh: () => void = (): void => {};
  @Event onSettings: () => void = (): void => {};
  @Event onOpenBot: (bot: BotRow) => void = (bot: BotRow): void => {};
  @Event onOpenSession: (ref: SessionRef) => void = (ref: SessionRef): void => {};
  @Event onOpenWorkspace: (row: WorkspaceRow) => void = (row: WorkspaceRow): void => {};
  @Event onNewWorkspace: () => void = (): void => {};
  @Event onOpenTasks: () => void = (): void => {};
  @Event onOpenHistory: () => void = (): void => {};
  @Event onScrollY: (offset: number) => void = (offset: number): void => {};
  /** Status-bar height in vp, handed down from the window insets. */
  @Param topInset: number = 0;

  @Local fabIn: boolean = false;
  @Local fabPressed: boolean = false;

  private activeCount(): number {
    let n = 0;
    for (let i = 0; i < this.rows.length; i++) {
      n += this.rows[i].agents.length;
    }
    return n;
  }

  aboutToAppear(): void {
    setTimeout((): void => { this.fabIn = true; }, 120);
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
    .padding({ left: 18, right: 18, top: 12, bottom: 4 })
  }

  @Builder
  botLine(bot: BotRow) {
    Row({ space: 12 }) {
      BotAvatar({ bot: bot, diameter: 30, surface: $r('app.color.canvas') })
      Column({ space: 2 }) {
        Text(bot.name.length > 0 ? bot.name : '未命名机器人')
          .fontSize(15)
          .fontWeight(bot.needsYou > 0 ? FontWeight.Bold : FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
        Text(botSubtitle(bot))
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      CountBadge({ count: bot.needsYou })
      Text(relativeTime(bot.lastActivityAt))
        .fontSize(10)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .constraintSize({ minHeight: 58 })
    .padding({ left: 18, right: 18, top: 8, bottom: 8 })
    .opacity(bot.paused ? 0.6 : 1)
    .onClick((): void => { this.onOpenBot(bot); })
  }

  @Builder
  sessionLine(ref: SessionRef) {
    Row({ space: 10 }) {
      StateMark({ state: ref.agent.state, diameter: 9 })
      Column({ space: 2 }) {
        Text(ref.agent.title.length > 0 ? ref.agent.title : ref.agent.agentType)
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(ref.workspaceName)
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(relativeTime(ref.agent.updatedAt))
        .fontSize(10)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 18, right: 18, top: 7, bottom: 7 })
    .onClick((): void => { this.onOpenSession(ref); })
  }

  @Builder
  computerLine() {
    Row({ space: 12 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.pc'))
          .fontSize(19)
          .fontColor([$r('app.color.ink_soft')])
      }
      .width(34)
      .height(34)
      .borderRadius(10)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      Column({ space: 2 }) {
        Text('本机')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Text(this.rows.length + ' 个工作区 · ' + this.activeCount() + ' 个活跃')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(13)
        .fontColor([$r('app.color.faint')])
    }
    .width('100%')
    .constraintSize({ minHeight: 62 })
    .padding({ left: 18, right: 18, top: 8, bottom: 8 })
  }

  @Builder
  taskLine() {
    Row({ space: 12 }) {
      Stack() {
        Text('☑')
          .fontSize(17)
          .fontColor($r('app.color.ink_soft'))
      }
      .width(34)
      .height(34)
      .borderRadius(10)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      Column({ space: 2 }) {
        Text('Linear 任务')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Text('团队、问题列表、详情与评论')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(13)
        .fontColor([$r('app.color.faint')])
    }
    .width('100%')
    .constraintSize({ minHeight: 62 })
    .padding({ left: 18, right: 18, top: 8, bottom: 8 })
    .onClick((): void => { this.onOpenTasks(); })
  }

  @Builder
  historyLine() {
    Row({ space: 12 }) {
      Stack() {
        Text('🕘')
          .fontSize(16)
      }
      .width(34)
      .height(34)
      .borderRadius(10)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      Column({ space: 2 }) {
        Text('历史会话')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Text('最近会话、全文搜索、接续命令与交接提示词')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(13)
        .fontColor([$r('app.color.faint')])
    }
    .width('100%')
    .constraintSize({ minHeight: 62 })
    .padding({ left: 18, right: 18, top: 8, bottom: 8 })
    .onClick((): void => { this.onOpenHistory(); })
  }

  @Builder
  newRow() {
    Row({ space: 10 }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.plus'))
          .fontSize(16)
          .fontColor([$r('app.color.on_primary_action')])
      }
      .width(30)
      .height(30)
      .borderRadius(15)
      .backgroundColor($r('app.color.primary_action'))
      Text('新建工作区')
        .fontSize(15)
        .fontColor($r('app.color.ink'))
      Blank()
    }
    .width('100%')
    .constraintSize({ minHeight: 60 })
    .padding({ left: 18, right: 18 })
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
          onRefresh: this.onRefresh,
          onSettings: this.onSettings
        })
        Scroll() {
          Column() {
            if (this.bots.length > 0) {
              this.sectionTitle('机器人', this.bots.length)
              ForEach(topBots(this.bots), (bot: BotRow): void => {
                this.botLine(bot);
              }, (bot: BotRow): string => 'b|' + bot.id + '|' + bot.needsYou)
            }
            if (activeSessions(this.rows).length > 0) {
              this.sectionTitle('活跃会话', activeSessions(this.rows).length)
              ForEach(activeSessions(this.rows), (ref: SessionRef): void => {
                this.sessionLine(ref);
              }, (ref: SessionRef): string => 's|' + ref.agent.paneKey)
            }
            this.sectionTitle('电脑', 1)
            this.computerLine()
            this.sectionTitle('任务', 1)
            this.taskLine()
            this.sectionTitle('历史', 1)
            this.historyLine()
            this.newRow()
          }
          .width('100%')
          .padding({ bottom: 150 })
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .systemMaterial(glassThin())
          .margin({ left: 12, right: 12 })
          .borderRadius(22)
        }
        .align(Alignment.Top)
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .onScroll((offset: number): void => { this.onScrollY(-offset); })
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
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      .shadow({ radius: 18, color: $r('app.color.shadow'), offsetY: 7 })
      .scale({
        x: (this.fabPressed ? 0.92 : 1) * (this.fabIn ? 1 : 0.6),
        y: (this.fabPressed ? 0.92 : 1) * (this.fabIn ? 1 : 0.6)
      })
      .opacity(this.fabIn ? 1 : 0)
      .animation({ duration: this.fabIn ? 220 : 140, curve: curves.springMotion(0.45, 0.8) })
      .margin({ right: 20, bottom: 108 })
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