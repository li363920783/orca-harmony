/** Bot tab: one 64pt row per bot — face, name, specialty line, needs-you count, relative age. */
import { BotRow, botSubtitle, relativeTime } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { BotAvatar } from '../../orca/ui/BotAvatar';
import { CountBadge } from '../../orca/ui/StatusDot';
import { HomeHeader } from '../../orca/ui/HomeHeader';
import { GLASS_BLUR_THIN, glassThin, PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';
import { LensGlass } from '../../orca/ui/LensGlass';
import { curves } from '@kit.ArkUI';
import { BotReorderSheet } from '../bots/BotReorderSheet';

/** 卡片回正比按下更软：松手后带一点回弹，而不是直线弹回。 */
const TILT_SPRING: ICurve = curves.springMotion(0.4, 0.8);
/** 最大倾角，以及手指拖多远打满。 */
const TILT_MAX: number = 8;
const TILT_RANGE: number = 64;
const CARD_RADIUS: number = 18;
/** 机器人列表的组件 id；悬浮按钮的透镜要抓它下面那一层列表内容。 */
const BOTS_LIST_ID: string = 'bots_content';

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
  /** Demo mode hides the reorder sheet, which talks to the real host. */
  @Param demoMode: boolean = false;
  @Param service: ConnectionService = new ConnectionService();
  @Event onRefresh: () => void = (): void => {};
  @Event onSettings: () => void = (): void => {};
  @Event onNewBot: () => void = (): void => {};
  @Event onOpenBot: (bot: BotRow) => void = (bot: BotRow): void => {};
  @Event onScrollY: (offset: number) => void = (offset: number): void => {};
  /** Status-bar height in vp, handed down from the window insets. */
  @Param topInset: number = 0;

  @Local pressedId: string = '';
  /** 当前被按压卡的倾角（deg），松手归零；同一时刻只有一张卡在动。 */
  @Local tiltX: number = 0;
  @Local tiltY: number = 0;
  private touchDownX: number = 0;
  private touchDownY: number = 0;
  @Local fabPressed: boolean = false;
  /** 透镜重抓的触发计数；只在列表滚完之后 +1，避免滚动中逐帧抓图。 */
  @Local lensKey: number = 0;
  private lensTimer: number = -1;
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

  aboutToDisappear(): void {
    if (this.lensTimer >= 0) {
      clearTimeout(this.lensTimer);
      this.lensTimer = -1;
    }
  }

  /** 列表停下来之后再让透镜重抓一次；滚动过程中不碰 getSync。 */
  private scheduleLens(): void {
    if (this.lensTimer >= 0) {
      clearTimeout(this.lensTimer);
    }
    this.lensTimer = setTimeout((): void => {
      this.lensTimer = -1;
      this.lensKey += 1;
    }, 180);
  }

  /** Opens the order sheet for the computer a group of rows belongs to. */
  private openOrder(rows: BotRow[]): void {
    if (this.demoMode || rows.length === 0) {
      return;
    }
    this.orderHostId = rows[0].hostId;
    this.showOrder = true;
  }

  /** Segment head, drawn only when the list spans more than one computer. */
  @Builder
  hostHeader(label: string, rows: BotRow[]) {
    Row({ space: 8 }) {
      Text(label)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
        .maxLines(1)
      if (rows.length > 1 && !this.demoMode) {
        // Android keeps its reorder sheet behind the sidebar's Manual mode; this is its only door.
        Text('排序')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .padding({ left: 8, right: 2, top: 4, bottom: 4 })
          .onClick((): void => { this.openOrder(rows); })
      }
      Text('' + rows.length)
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
      // 没有 preserve-3d，卡片倾斜时这层自己往 z 上浮 24vp，近大远小由 perspective 算。
      .translate({ z: this.pressedId === bot.id ? 24 : 0 })
      .scale({
        x: this.pressedId === bot.id ? 1.02 : 1,
        y: this.pressedId === bot.id ? 1.02 : 1
      })
      .animation({ curve: TILT_SPRING })

      Column({ space: 6 }) {
        CountBadge({ count: bot.needsYou, fresh: bot.needsYouNew })
        Text(relativeTime(bot.lastActivityAt))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .constraintSize({ minHeight: 64 })
    .margin({ top: 4, bottom: 4 })
    .padding({ left: 14, right: 14, top: 8, bottom: 8 })
    .borderRadius(CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR_THIN)
    .systemMaterial(glassThin())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
    // 手指按在哪边，卡就往哪边压；松手倾角归零，弹簧把卡送回平面。
    .rotate({
      x: this.pressedId === bot.id ? this.tiltX : 0,
      y: this.pressedId === bot.id ? this.tiltY : 0,
      z: 0,
      perspective: 900
    })
    // 光源在上方，投影被倾角甩到反方向，卡片才像真的抬起来。
    .shadow({
      radius: this.pressedId === bot.id ? 26 : 12,
      color: $r('app.color.shadow'),
      offsetX: this.pressedId === bot.id ? -this.tiltY * 0.6 : 0,
      offsetY: (this.pressedId === bot.id ? 10 : 4) - this.tiltX * 0.6
    })
    .opacity(bot.paused ? 0.6 : (this.pressedId === bot.id ? 0.92 : 1))
    .scale({ x: this.pressedId === bot.id ? PRESS_SCALE : 1, y: this.pressedId === bot.id ? PRESS_SCALE : 1 })
    .animation({ curve: TILT_SPRING })
    .onClick((): void => { this.onOpenBot(bot); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedId = bot.id;
        this.tiltX = 0;
        this.tiltY = 0;
        this.touchDownX = event.touches[0] !== undefined ? event.touches[0].x : 0;
        this.touchDownY = event.touches[0] !== undefined ? event.touches[0].y : 0;
      } else if (event.type === TouchType.Move) {
        if (this.pressedId !== bot.id || event.touches[0] === undefined) {
          return;
        }
        // 拖出 ±TILT_RANGE 打满 ±TILT_MAX；y 轴倾角与手指方向相反才像「按下去」。
        const dx = Math.max(-1, Math.min(1, (event.touches[0].x - this.touchDownX) / TILT_RANGE));
        const dy = Math.max(-1, Math.min(1, (event.touches[0].y - this.touchDownY) / TILT_RANGE));
        this.tiltY = dx * TILT_MAX;
        this.tiltX = -dy * TILT_MAX;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedId = '';
        this.tiltX = 0;
        this.tiltY = 0;
      }
    })
  }

  /** The tab's one action: a floating 新建 that opens the New bot form. */
  @Builder
  newButton() {
    Stack() {
      // 真折射玻璃：把列表那一片抓下来，圆片边缘把卡片和字往外推，
      // 红绿蓝三通道各偏一档，边缘就裂出彩边。
      LensGlass({ srcId: BOTS_LIST_ID, radius: 28, mode: 'lens', refreshKey: this.lensKey, tint: '#1AFFFFFF' })
        .width('100%')
        .height('100%')
      SymbolGlyph($r('sys.symbol.plus'))
        .fontSize(24)
        .fontColor([$r('app.color.on_primary_action')])
    }
    .width(56)
    .height(56)
    .borderRadius(28)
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
        HomeHeader({          topInset: this.topInset,
          title: '机器人',
          subtitle: this.bots.length > 0 ? this.bots.length + ' 个机器人' : '',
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
          List() {
            if (hostLabels(this.bots).length > 1) {
              ForEach(hostLabels(this.bots), (label: string): void => {
                ListItem() {
                  this.hostHeader(label, botsOf(this.bots, label));
                }
                ForEach(sortBots(botsOf(this.bots, label)), (bot: BotRow): void => {
                  ListItem() {
                    this.botRow(bot);
                  }
                }, (bot: BotRow): string => label + '|' + bot.id + '|' + bot.needsYou + '|' + bot.needsYouNew)
              }, (label: string): string => 'host|' + label)
            } else {
              ForEach(sortBots(this.bots), (bot: BotRow, index: number): void => {
                ListItem() {
                  this.botRow(bot);
                }
              }, (bot: BotRow): string => bot.id + '|' + bot.needsYou + '|' + bot.needsYouNew + '|' + bot.lastActivityAt)
            }
          }
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .onScroll((offset: number): void => {
            this.onScrollY(offset);
            this.scheduleLens();
          })
          // 每张卡自带玻璃面和圆角，列表只留缝，不再套一层大玻璃。
          .padding({ left: 12, right: 12, bottom: 150 })
          .opacity(this.appear ? 1 : 0)
          .translate({ y: this.appear ? 0 : 14 })
          .animation({ duration: 320, curve: SPRING_SOFT })
        }
      }
      .width('100%')
      .height('100%')
      .id(BOTS_LIST_ID)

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