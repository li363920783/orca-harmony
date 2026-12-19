/** Look around: the bot reads what it can a few times a day and suggests next steps. */
import { promptAction } from '@kit.ArkUI';
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { readBot } from '../../orca/app/botApi';
import {
  LOOK_AROUND_EVERY_CHOICES, LOOK_AROUND_FOCUS_MAX_LENGTH, lookAroundEveryLabel, lookNow,
  setLookAround
} from '../../orca/app/botSettingsApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

@ComponentV2
export struct BotLookAroundPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local on: boolean = true;
  @Local every: string = 'every-4h';
  @Local weekdaysOnly: boolean = true;
  @Local focus: string = '';
  @Local insets: WindowInsets = windowInsets();
  private restorePending: boolean = false;
  private restoredListener: () => void = (): void => {};

  aboutToAppear(): void {
    this.restoredListener = (): void => { this.onRestored(); };
    this.service.onRestored(this.restoredListener);
    this.load();
  }

  aboutToDisappear(): void {
    this.service.offRestored(this.restoredListener);
  }

  private onRestored(): void {
    if (!this.service.isConnected()) {
      return;
    }
    if (this.loading || this.saving) {
      this.restorePending = true;
      return;
    }
    this.load();
  }

  private runPendingRestore(): void {
    if (!this.restorePending || this.loading || this.saving || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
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
    this.errorText = '';
    try {
      const config = await readBot(this.service, this.hostId, this.bot.id);
      if (config === null) {
        this.errorText = '服务端没有这个机器人，可能需要更新服务端';
      } else {
        this.on = config.lookAroundOn;
        this.every = config.lookAroundEvery;
        this.weekdaysOnly = config.lookAroundWeekdaysOnly;
        this.focus = config.lookAroundFocus;
      }
    } catch (err) {
      this.errorText = '读取四处看看失败：' + hostErrorText(err);
    }
    this.loading = false;
    this.runPendingRestore();
  }

  /** Saves the whole setting, so a quick pair of edits can't leave one field behind. */
  private async save(on: boolean, every: string, weekdaysOnly: boolean, focus: string): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    const previousOn = this.on;
    const previousEvery = this.every;
    const previousWeekdays = this.weekdaysOnly;
    const previousFocus = this.focus;
    this.on = on;
    this.every = every;
    this.weekdaysOnly = weekdaysOnly;
    this.focus = focus;
    try {
      await setLookAround(this.service, this.hostId, this.bot.id, on, every, weekdaysOnly, focus);
      this.notice = '已保存';
    } catch (err) {
      const reason = hostErrorText(err);
      this.on = previousOn;
      this.every = previousEvery;
      this.weekdaysOnly = previousWeekdays;
      this.focus = previousFocus;
      this.errorText = '保存失败：' + reason;
      promptAction.showToast({ message: '保存失败：' + reason });
    }
    this.saving = false;
    this.runPendingRestore();
  }

  private async startLook(): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    try {
      await lookNow(this.service, this.hostId, this.bot.id);
      this.notice = '已让它在后台看一次，结果会出现在电脑上的「接下来」里。';
      promptAction.showToast({ message: '正在看…' });
    } catch (err) {
      const reason = hostErrorText(err);
      this.errorText = '开始失败：' + reason;
    }
    this.saving = false;
    this.runPendingRestore();
  }

  @Builder
  switchCard() {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text('建议下一步')
          .fontSize(15)
          .fontColor($r('app.color.ink'))
        Text('让它隔一段时间看看有什么在等你，列在「接下来」里。')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.on })
        .enabled(!this.saving)
        .onChange((value: boolean): void => {
          this.save(value, this.every, this.weekdaysOnly, this.focus);
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  everyCard() {
    Column({ space: 0 }) {
      Text('多久看一次')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 4 })
      ForEach(LOOK_AROUND_EVERY_CHOICES, (value: string): void => {
        Row({ space: 10 }) {
          Text(lookAroundEveryLabel(value))
            .fontSize(14)
            .fontColor($r('app.color.ink'))
            .layoutWeight(1)
          if (this.every === value) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(16)
              .fontColor([$r('app.color.primary_action')])
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        .opacity(this.saving ? 0.5 : 1)
        .onClick((): void => { this.save(this.on, value, this.weekdaysOnly, this.focus); })
      }, (value: string): string => 'every|' + value)

      Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 16 })
      Row({ space: 12 }) {
        Column({ space: 2 }) {
          Text('只看工作日')
            .fontSize(14)
            .fontColor($r('app.color.ink'))
          Text('周末不打扰你。')
            .fontSize(11)
            .fontColor($r('app.color.muted'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.weekdaysOnly })
          .enabled(!this.saving)
          .onChange((value: boolean): void => {
            this.save(this.on, this.every, value, this.focus);
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    }
    .width('100%')
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  @Builder
  focusCard() {
    Column({ space: 10 }) {
      Text('关注什么')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      TextArea({
        text: this.focus,
        placeholder: '例如：等我审的 PR、#工程 里没回的问题、这周到期的 issue'
      })
        .width('100%')
        .constraintSize({ minHeight: 84 })
        .maxLength(LOOK_AROUND_FOCUS_MAX_LENGTH)
        .fontSize(14)
        .backgroundColor($r('app.color.subtle'))
        .borderRadius(12)
        .onChange((value: string): void => { this.focus = value; })
      Button('保存「关注什么」')
        .width('100%')
        .height(42)
        .fontSize(14)
        .fontColor($r('app.color.on_primary_action'))
        .backgroundColor($r('app.color.primary_action'))
        .borderRadius(14)
        .enabled(!this.saving)
        .opacity(this.saving ? 0.5 : 1)
        .onClick((): void => { this.save(this.on, this.every, this.weekdaysOnly, this.focus); })
      Text('留空就是不限内容，什么都替你看一眼。')
        .fontSize(11)
        .fontColor($r('app.color.faint'))
        .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '四处看看',
        topInset: this.topInset(),
        actionLabel: '刷新',
        actionBusy: this.loading,
        actionEnabled: !this.loading,
        onBack: this.onBack,
        onAction: (): void => { this.load(); }
      })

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
          if (this.notice.length > 0) {
            Text(this.notice)
              .fontSize(12)
              .fontColor($r('app.color.notice_success'))
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.subtle'))
          }

          if (this.loading) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取四处看看…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else {
            this.switchCard()
            if (this.on) {
              this.everyCard()
              this.focusCard()
              Button(this.saving ? '正在开始…' : '现在看一次')
                .width('100%')
                .height(46)
                .fontSize(15)
                .fontColor($r('app.color.on_primary_action'))
                .backgroundColor($r('app.color.primary_action'))
                .borderRadius(15)
                .enabled(!this.saving)
                .opacity(this.saving ? 0.5 : 1)
                .onClick((): void => { this.startLook(); })
            }
            Text('只读：它只看看，不会替你改任何东西。每次查看会用掉你的 agent 额度。')
              .fontSize(11)
              .fontColor($r('app.color.faint'))
              .width('100%')
              .padding({ left: 6, right: 6 })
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
    .width('100%')
    .height('100%')
  }
}
