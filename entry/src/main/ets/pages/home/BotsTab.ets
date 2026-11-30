/** Bot tab: one 64pt row per bot — face, name, specialty line, needs-you count, relative age. */
import { BotRow, botSubtitle, relativeTime } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { BotAvatar } from '../../orca/ui/BotAvatar';
import { CountBadge } from '../../orca/ui/StatusDot';
import { HomeHeader } from '../../orca/ui/HomeHeader';
import { GLASS_BLUR_THIN, glassThin, PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';
import { BotReorderSheet } from '../bots/BotReorderSheet';

/** needs-you first, then newest activity, then name. */
function sortBots(list: BotRow[]): BotRow[] {
  const out: BotRow[] = [];
  for (let i = 0; i < list.length; i++) {
    out.push(list[i]);
  }
  out.sort((a: BotRow, b: BotRow): number => {
    if (a.needsYou !== b.needsYou) {
      return b.needsYou - a.needsYou;
    }
    if (a.lastActivityAt !== b.lastActivityAt) {
      return b.lastActivityAt - a.lastActivityAt;
    }
    return a.name.localeCompare(b.name);
  });
  return out;
}

/** Distinct computers, in the order their first bot arrived; empty label reads as the paired desktop. */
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
  @Param service: ConnectionService = new ConnectionService();
  @Event onRefresh: () => void = (): void => {};
  @Event onSettings: () => void = (): void => {};
  @Event onNewBot: () => void = (): void => {};
  @Event onOpenBot: (bot: BotRow) => void = (bot: BotRow): void => {};
  @Event onScrollY: (offset: number) => void = (offset: number): void => {};
  /** Status-bar height in vp, handed down from the window insets. */
  @Param topInset: number = 0;

  @Local pressedId: string = '';
  @Local fabPressed: boolean = false;
  @Local showOrder: boolean = false;
  /** The computer whose order the sheet edits: the 排序 button in a group head, or the header filter icon. */
  @Local orderHostId: string = '';
  /** Flips once after first layout so the card lifts into place instead of snapping. */
  @Local appear: boolean = false;
  @Local fabIn: boolean = false;

  aboutToAppear(): void {
    setTimeout((): void => { this.appear = true; }, 80);
    setTimeout((): void => { this.fabIn = true; }, 220);
  }

  /** Opens the order sheet for the computer a group of rows belongs to. */
  private openOrder(rows: BotRow[]): void {
    if (rows.length === 0) {
      return;
    }
    this.orderHostId = rows[0].hostId;
    this.showOrder = true;
  }

  /** Segment head, drawn only when the list spans more than one computer. */
  @Builder
  hostHeader(label: string, count: number, rows: BotRow[]) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
        .maxLines(1)
      if (rows.length > 1) {
        // Android keeps its reorder sheet behind the sidebar's Manual mode; this is its only door.
        Text('排序')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .padding({ left: 8, right: 2, top: 4, bottom: 4 })
          .onClick((): void => { this.openOrder(rows); })
      }
      Text('' + count)
        .fontSize(11)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 10, bottom: 2 })
  }

  @Builder
  botRow(bot: BotRow) {
    Row({ space: 12 }) {
      BotAvatar({ bot: bot, diameter: 32, surface: $r('app.color.canvas'), showStatus: true })
      Column({ space: 3 }) {
        Text(bot.name.length > 0 ? bot.name : '未命名机器人')
          .fontSize(15)
          .fontWeight(bot.needsYou > 0 ? FontWeight.Bold : FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(botSubtitle(bot))
          .fontSize(13)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Column({ space: 6 }) {
        CountBadge({ count: bot.needsYou })
        Text(relativeTime(bot.lastActivityAt))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .padding({ left: 18, right: 18, top: 8, bottom: 8 })
    .opacity(bot.paused ? 0.6 : (this.pressedId === bot.id ? 0.7 : 1))
    .scale({ x: this.pressedId === bot.id ? PRESS_SCALE : 1, y: this.pressedId === bot.id ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
    .onClick((): void => { this.onOpenBot(bot); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedId = bot.id;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedId = '';
      }
    })
  }

  /** The tab's one action: a floating 新建 that opens the New bot form. */
  @Builder
  newButton() {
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
    .animation({ duration: this.fabIn ? 220 : 140, curve: SPRING_SOFT })
    .margin({ right: 20, bottom: 108 })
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
          title: '机器人',
          subtitle: this.bots.length > 0 ? this.bots.length + ' 个机器人' : '',
          refreshing: this.refreshing,
          showRefresh: true,
          showSettings: true,
          showFilter: hostLabels(this.bots).length <= 1 && this.bots.length > 1,
          onRefresh: this.onRefresh,
          onSettings: this.onSettings,
          onFilter: (): void => { this.openOrder(this.bots); }
        })
        if (this.bots.length === 0) {
          this.emptyState()
        } else {
          List() {
            if (hostLabels(this.bots).length > 1) {
              ForEach(hostLabels(this.bots), (label: string): void => {
                ListItem() {
                  this.hostHeader(label, botsOf(this.bots, label).length, botsOf(this.bots, label));
                }
                ForEach(sortBots(botsOf(this.bots, label)), (bot: BotRow): void => {
                  ListItem() {
                    this.botRow(bot);
                  }
                }, (bot: BotRow): string => label + '|' + bot.id + '|' + bot.needsYou)
              }, (label: string): string => 'host|' + label)
            } else {
              ForEach(sortBots(this.bots), (bot: BotRow, index: number): void => {
                ListItem() {
                  this.botRow(bot);
                }
              }, (bot: BotRow): string => bot.id + '|' + bot.needsYou + '|' + bot.lastActivityAt)
            }
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .onScroll((offset: number): void => { this.onScrollY(offset); })
          .divider({
            strokeWidth: 1,
            color: $r('app.color.divider'),
            startMargin: 62,
            endMargin: 18
          })
          .padding({ bottom: 150 })
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .systemMaterial(glassThin())
          .margin({ left: 12, right: 12, bottom: 8 })
          .borderRadius(22)
          .opacity(this.appear ? 1 : 0)
          .translate({ y: this.appear ? 0 : 14 })
          .animation({ duration: 320, curve: SPRING_SOFT })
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