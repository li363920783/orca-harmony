/** Memory upkeep: when the bot tidies its own memory, the last run's summary, and Undo. */
import { promptAction } from '@kit.ArkUI';
import { BotRow, relativeTime } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  TIDY_UP_EVERY_CHOICES, TidyUpSummaryInfo, TidyUpViewInfo, readTidyUp, saveTidyUpSetting,
  tidyNow, tidyUpEveryLabel, undoTidy
} from '../../orca/app/botSettingsApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

/** What one tidy-up changed, in the owner's words, one line per kind. */
function summaryLines(summary: TidyUpSummaryInfo): string[] {
  const lines: string[] = [];
  if (summary.learned.length > 0) {
    lines.push('从你的对话里记下 ' + summary.learned.length + ' 条');
  }
  if (summary.replaced.length > 0) {
    lines.push('用新内容替换了 ' + summary.replaced.length + ' 条旧记忆');
  }
  if (summary.filed.length > 0) {
    let total = 0;
    const topics: string[] = [];
    for (let i = 0; i < summary.filed.length; i++) {
      total += summary.filed[i].count;
      topics.push(summary.filed[i].topic + ' ' + summary.filed[i].count);
    }
    lines.push('归档 ' + total + ' 条到 ' + topics.join('、'));
  }
  if (summary.moved > 0) {
    lines.push('移走 ' + summary.moved + ' 条旧记忆');
  }
  if (summary.merged > 0) {
    lines.push('合并了 ' + summary.merged + ' 条重复记忆');
  }
  return lines;
}

@ComponentV2
export struct BotTidyUpPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local view: TidyUpViewInfo = new TidyUpViewInfo();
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
      this.view = await readTidyUp(this.service, this.hostId, this.bot.id);
    } catch (err) {
      this.errorText = '读取整理记录失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  private async setSetting(on: boolean, every: string): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    const previous = this.view;
    const next = new TidyUpViewInfo();
    next.on = on;
    next.every = every;
    next.last = previous.last;
    next.running = previous.running;
    next.turnedOff = previous.turnedOff;
    next.error = previous.error;
    this.view = next;
    try {
      await saveTidyUpSetting(this.service, this.hostId, this.bot.id, on, every);
      this.notice = '已保存';
    } catch (err) {
      const reason = hostErrorText(err);
      this.view = previous;
      this.errorText = '保存失败：' + reason;
      promptAction.showToast({ message: '保存失败：' + reason });
    }
    this.saving = false;
  }

  private async startNow(): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    let failure = '';
    let success = '';
    try {
      await tidyNow(this.service, this.hostId, this.bot.id);
      success = '已开始整理，完成后这里会显示它做了什么。';
      promptAction.showToast({ message: '正在整理…' });
    } catch (err) {
      failure = '开始失败：' + hostErrorText(err);
      promptAction.showToast({ message: failure });
    }
    this.saving = false;
    await this.load();
    if (failure.length > 0) {
      this.errorText = failure;
    } else if (this.errorText.length > 0) {
      this.errorText = '已开始整理，但刷新状态失败：' + this.errorText;
    } else {
      this.notice = success;
    }
  }

  private async undo(): Promise<void> {
    const last = this.view.last;
    if (this.saving || last === undefined || last.rowId.length === 0) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    let failure = '';
    try {
      const result = await undoTidy(this.service, this.hostId, this.bot.id, last.rowId);
      this.view = result.view;
      this.notice = result.undone
        ? '已撤销这次整理，记忆恢复到整理前的样子。'
        : '整理之后记忆又变过，这次没有撤销。';
      promptAction.showToast({ message: this.notice });
    } catch (err) {
      failure = '撤销失败：' + hostErrorText(err);
      promptAction.showToast({ message: failure });
    }
    if (failure.length > 0) {
      await this.load();
      this.errorText = failure;
    }
    this.saving = false;
  }

  @Builder
  switchCard() {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text('自己整理记忆')
          .fontSize(15)
          .fontColor($r('app.color.ink'))
        Text('把零散的旧记忆归档、合并重复的，让 MEMORY.md 保持清爽。')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.view.on })
        .enabled(!this.saving)
        .onChange((value: boolean): void => { this.setSetting(value, this.view.every); })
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
      Text('多久整理一次')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 4 })
      ForEach(TIDY_UP_EVERY_CHOICES, (value: string): void => {
        Row({ space: 10 }) {
          Text(tidyUpEveryLabel(value))
            .fontSize(14)
            .fontColor($r('app.color.ink'))
            .layoutWeight(1)
          if (this.view.every === value) {
            SymbolGlyph($r('sys.symbol.checkmark'))
              .fontSize(16)
              .fontColor([$r('app.color.primary_action')])
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12, bottom: 12 })
        .onClick((): void => { this.setSetting(this.view.on, value); })
      }, (value: string): string => 'tidy|' + value)
    }
    .width('100%')
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  @Builder
  lastCard() {
    Column({ space: 8 }) {
      Row() {
        Text('上次整理')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
        if (this.view.last !== undefined) {
          Text(relativeTime(this.view.last.at))
            .fontSize(11)
            .fontColor($r('app.color.faint'))
        }
      }
      .width('100%')

      if (this.view.last === undefined) {
        Text('还没整理过。')
          .fontSize(13)
          .fontColor($r('app.color.muted'))
          .width('100%')
      } else {
        ForEach(summaryLines(this.view.last), (line: string): void => {
          Text('· ' + line)
            .fontSize(13)
            .fontColor($r('app.color.ink_soft'))
            .width('100%')
        }, (line: string): string => 'line|' + line)

        if (this.view.last.undone) {
          Text('这次整理已经撤销。')
            .fontSize(12)
            .fontColor($r('app.color.faint'))
            .width('100%')
        } else if (this.view.last.rowId.length > 0) {
          Button('撤销这次整理')
            .height(38)
            .margin({ top: 4 })
            .fontSize(13)
            .fontColor($r('app.color.danger'))
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(12)
            .enabled(!this.saving)
            .onClick((): void => { this.undo(); })
        }
        Text('撤销会把 MEMORY.md 一次性恢复到整理前；已归档的 topic 文件和副本不动。')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  stateBanners() {
    if (this.view.running) {
      Row({ space: 10 }) {
        LoadingProgress().width(20).height(20).color($r('app.color.muted'))
        Text('正在整理…').fontSize(12).fontColor($r('app.color.muted'))
      }
      .width('100%')
      .padding(12)
      .borderRadius(14)
      .backgroundColor($r('app.color.subtle'))
    }
    if (this.view.error.length > 0) {
      Text('上次整理没跑成：' + this.view.error)
        .fontSize(12)
        .fontColor($r('app.color.error_text'))
        .width('100%')
        .padding(12)
        .borderRadius(14)
        .backgroundColor($r('app.color.error_surface'))
    }
    if (this.view.turnedOff.length > 0) {
      Text('整理已自动关闭：' + this.view.turnedOff)
        .fontSize(12)
        .fontColor($r('app.color.error_text'))
        .width('100%')
        .padding(12)
        .borderRadius(14)
        .backgroundColor($r('app.color.error_surface'))
    }
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '整理记忆',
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
              Text('正在读取整理记录…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else {
            this.stateBanners()
            this.switchCard()
            if (this.view.on) {
              this.everyCard()
            }
            this.lastCard()
            if (this.view.on) {
              Button(this.view.running ? '正在整理…' : '现在整理一次')
                .width('100%')
                .height(46)
                .fontSize(15)
                .fontColor($r('app.color.on_primary_action'))
                .backgroundColor($r('app.color.primary_action'))
                .borderRadius(15)
                .enabled(!this.saving && !this.view.running)
                .opacity(this.saving || this.view.running ? 0.5 : 1)
                .onClick((): void => { this.startNow(); })
            }
            Text('整理在电脑上跑，跑的时候它照常聊天。')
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
