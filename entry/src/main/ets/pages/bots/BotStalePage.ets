/** Stale days: how long an untouched item stays open before it moves to 陈旧. */
import { promptAction } from '@kit.ArkUI';
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { readBot } from '../../orca/app/botApi';
import { STALE_DAY_CHOICES, saveStaleDays, staleDayLabel } from '../../orca/app/botSettingsApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';
import { hostErrorText } from '../../orca/app/hostErrors';

const STALE_ALL_CHOICES: string[] = ['3', '5', '7', '14', 'never'];

@ComponentV2
export struct BotStalePage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  /** Empty reads as the host default (5 days). */
  @Local stale: string = '';
  @Local insets: WindowInsets = windowInsets();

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
    this.errorText = '';
    try {
      const config = await readBot(this.service, this.hostId, this.bot.id);
      if (config === null) {
        this.errorText = '服务端没有这个机器人，可能需要更新服务端';
      } else {
        this.stale = config.itemsStale;
      }
    } catch (err) {
      this.errorText = '读取陈旧天数失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  private selectedValue(): string {
    if (this.stale.length === 0) {
      return '5';
    }
    return this.stale;
  }

  private async choose(value: string): Promise<void> {
    if (this.saving || this.selectedValue() === value) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    const previous = this.stale;
    this.stale = value;
    try {
      await saveStaleDays(this.service, this.hostId, this.bot.id, value);
      this.notice = '已保存';
    } catch (err) {
      const reason = hostErrorText(err);
      this.stale = previous;
      this.errorText = '保存失败：' + reason;
      promptAction.showToast({ message: '保存失败：' + reason });
    }
    this.saving = false;
  }

  @Builder
  choiceRow(value: string) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(staleDayLabel(value))
          .fontSize(15)
          .fontColor($r('app.color.ink'))
        Text(value === 'never' ? '一直留在列表里，不会自动收进陈旧。'
          : '超过 ' + value + ' 天没有动静的事，会收进折叠的「陈旧」分组。')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.selectedValue() === value) {
        SymbolGlyph($r('sys.symbol.checkmark'))
          .fontSize(17)
          .fontColor([$r('app.color.primary_action')])
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .onClick((): void => { this.choose(value); })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '陈旧天数',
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
              Text('正在读取陈旧天数…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else {
            Column({ space: 0 }) {
              ForEach(STALE_ALL_CHOICES, (value: string): void => {
                this.choiceRow(value)
                if (value !== 'never') {
                  Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 16 })
                }
              }, (value: string): string => 'stale|' + value)
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)

            Text('只影响「待你处理」里的分组，不会删掉任何事项。旧电脑上可能还是默认的 5 天。')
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
