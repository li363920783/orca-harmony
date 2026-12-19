/** Bots tab aligned with Android: flat grouped cards per computer, 64pt rows, blue + FAB. */
import { BotRow, botSubtitle, relativeTime } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { botActivityLine } from '../../orca/app/androidLayout';
import { BotAvatar } from '../../orca/ui/BotAvatar';
import { CountBadge } from '../../orca/ui/StatusDot';
import { HomeHeader } from '../../orca/ui/HomeHeader';
import { curves } from '@kit.ArkUI';
import { SPRING_SOFT } from '../../orca/ui/Chrome';
import { BotReorderSheet } from '../bots/BotReorderSheet';

/** needs-you first, then working, then newest activity, then name. */
function sortBots(list: BotRow[]): BotRow[] {
  const out: BotRow[] = [];
  for (let i = 0; i < list.length; i++) {
    out.push(list[i]);
  }
  out.sort((a: BotRow, b: BotRow): number => {
    if (a.needsYou !== b.needsYou) {
      return b.needsYou - a.needsYou;
    }
    const workA = a.status === 'working' || a.status === 'permission' ? 1 : 0;
    const workB = b.status === 'working' || b.status === 'permission' ? 1 : 0;
    if (workA !== workB) {
      return workB - workA;
    }
    if (a.lastActivityAt !== b.lastActivityAt) {
      return b.lastActivityAt - a.lastActivityAt;
    }
    return a.name.localeCompare(b.name);
  });
  return out;
}

function hostLabels(bots: BotRow[]): string[] {
  const out: string[] = [];
  for (let i = 0; i < bots.length; i++) {
    const label = bots[i].hostLabel.length > 0 ? bots[i].hostLabel : '这台电脑';
    if (out.indexOf(label) < 0) {
      out.push(label);
    }
  }
  return out;
}

function botsOf(bots: BotRow[], label: string): BotRow[] {
  const out: BotRow[] = [];
  for (let i = 0; i < bots.length; i++) {
    if ((bots[i].hostLabel.length > 0 ? bots[i].hostLabel : '这台电脑') === label) {
      out.push(bots[i]);
    }
  }
  return out;
}

@ComponentV2
export struct BotsTab {
  @Param bots: BotRow[] = [];
  @Param refreshing: boolean = false;
  @Param syncLabel: string = '';
  @Param syncStale: boolean = false;
  @Param demoMode: boolean = false;
  @Param service: ConnectionService = new ConnectionService();
  @Param topInset: number = 0;
  @Event onRefresh: () => void = (): void => {};
  @Event onSettings: () => void = (): void => {};
  @Event onNewBot: () => void = (): void => {};
  @Event onOpenBot: (bot: BotRow) => void = (bot: BotRow): void => {};
  @Event onScrollY: (offset: number) => void = (offset: number): void => {};

  @Local pressedId: string = '';
  @Local fabPressed: boolean = false;
  @Local showOrder: boolean = false;
  @Local orderHostId: string = '';
  @Local appear: boolean = false;
  @Local fabIn: boolean = false;

  aboutToAppear(): void {
    setTimeout((): void => { this.appear = true; }, 60);
    setTimeout((): void => { this.fabIn = true; }, 200);
  }

  private openOrder(rows: BotRow[]): void {
    if (this.demoMode || rows.length === 0) {
      return;
    }
    this.orderHostId = rows[0].hostId;
    this.showOrder = true;
  }

  @Builder
  hostHeading(label: string, rows: BotRow[]) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .layoutWeight(1)
        .maxLines(1)
      Text('' + rows.length)
        .fontSize(13)
        .fontColor($r('app.color.muted'))
      if (rows.length > 1 && !this.demoMode) {
        Text('排序')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.accent_blue_text'))
          .padding({ left: 8, top: 4, bottom: 4 })
          .onClick((): void => { this.openOrder(rows); })
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  botRow(bot: BotRow) {
    Row({ space: 12 }) {
      BotAvatar({ bot: bot, diameter: 32, surface: $r('app.color.raised'), showStatus: true })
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
          Text(botActivityLine(bot.status === 'working' ? 1 : 0, bot.needsYou, botSubtitle(bot),
            '暂无动态'))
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
    .opacity(bot.paused ? 0.55 : (this.pressedId === bot.id ? 0.75 : 1))
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedId = bot.id;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedId = '';
      }
    })
    .onClick((): void => { this.onOpenBot(bot); })
  }

  @Builder
  botsCard(label: string, rows: BotRow[]) {
    Column() {
      ForEach(sortBots(rows), (bot: BotRow, index: number): void => {
        if (index > 0) {
          Divider()
            .color($r('app.color.divider'))
            .margin({ left: 60, right: 0 })
        }
        this.botRow(bot)
      }, (bot: BotRow): string => label + '|' + bot.id + '|' + bot.needsYou + '|' + bot.needsYouNew
        + '|' + bot.lastActivityAt + '|' + bot.preview + '|' + bot.status + '|' + bot.paused
        + '|' + bot.name)
    }
    .width('100%')
    .backgroundColor($r('app.color.raised'))
    .borderRadius(16)
    .clip(true)
    .border({ width: 1, color: $r('app.color.divider') })
    .padding({ left: 16, right: 16 })
  }

  @Builder
  newButton() {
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
    .onClick((): void => { this.onNewBot(); })
  }

  @Builder
  emptyState() {
    Column({ space: 8 }) {
      Text('还没有机器人')
        .fontSize(15)
        .fontColor($r('app.color.muted'))
      Text('点右下角的 + 新建一个，它会先在自己的聊天里跟你打招呼')
        .fontSize(12)
        .fontColor($r('app.color.faint'))
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 42, right: 42 })
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        HomeHeader({
          topInset: this.topInset,
          title: 'Bots',
          subtitle: this.bots.length > 0 ? this.bots.length + ' 个机器人' : '',
          syncLabel: this.syncLabel,
          syncStale: this.syncStale,
          refreshing: this.refreshing,
          showRefresh: true,
          showSettings: true,
          showFilter: !this.demoMode && hostLabels(this.bots).length <= 1 && this.bots.length > 1,
          filterLabel: '排序',
          onRefresh: this.onRefresh,
          onSettings: this.onSettings,
          onFilter: (): void => { this.openOrder(this.bots); }
        })
        if (this.bots.length === 0) {
          this.emptyState()
        } else {
          Scroll() {
            Column({ space: 0 }) {
              ForEach(hostLabels(this.bots), (label: string): void => {
                if (hostLabels(this.bots).length > 1) {
                  this.hostHeading(label, botsOf(this.bots, label))
                }
                this.botsCard(label, botsOf(this.bots, label))
                Blank().height(12)
              }, (label: string): string => 'host|' + label + '|' + this.bots.length)
            }
            .width('100%')
            .padding({ top: hostLabels(this.bots).length > 1 ? 0 : 8, bottom: 200 })
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .onScroll((offset: number): void => { this.onScrollY(offset); })
          .opacity(this.appear ? 1 : 0)
          .translate({ y: this.appear ? 0 : 12 })
          .animation({ duration: 260, curve: SPRING_SOFT })
        }
      }
      .width('100%')
      .height('100%')

      this.newButton()
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showOrder, this.orderSheet(), {
      height: 560,
      dragBar: true,
      showClose: false,
      backgroundColor: $r('app.color.dialog'),
      onDisappear: (): void => { this.showOrder = false; }
    })
  }

  @Builder
  orderSheet() {
    BotReorderSheet({
      service: this.service,
      hostId: this.orderHostId,
      bots: this.bots,
      onClose: (): void => { this.showOrder = false; }
    })
  }
}
