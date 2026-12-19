/** Notifications: which of the bot's three pushes reach this phone's owner. */
import { promptAction } from '@kit.ArkUI';
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { BotConfig, readBot, saveNotifications } from '../../orca/app/botApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';
import { hostErrorText } from '../../orca/app/hostErrors';

@ComponentV2
export struct BotNotificationsPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local needsPermission: boolean = true;
  @Local taskComplete: boolean = true;
  @Local couldNotFinish: boolean = true;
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
        this.needsPermission = config.notifyNeedsPermission;
        this.taskComplete = config.notifyTaskComplete;
        this.couldNotFinish = config.notifyCouldNotFinish;
      }
    } catch (err) {
      this.errorText = '读取通知设置失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  private async save(needsPermission: boolean, taskComplete: boolean,
    couldNotFinish: boolean): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    let failure = '';
    try {
      const config: BotConfig = await saveNotifications(this.service, this.hostId, this.bot.id,
        needsPermission, taskComplete, couldNotFinish);
      this.needsPermission = config.notifyNeedsPermission;
      this.taskComplete = config.notifyTaskComplete;
      this.couldNotFinish = config.notifyCouldNotFinish;
    } catch (err) {
      failure = '保存失败：' + hostErrorText(err);
      promptAction.showToast({ message: failure });
    }
    if (failure.length > 0) {
      // Roll the switches back to the host's values, but keep the failure banner visible.
      await this.load();
      this.errorText = failure;
    }
    this.saving = false;
  }

  @Builder
  switchRow(title: string, detail: string, value: boolean, key: string) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(title)
          .fontSize(15)
          .fontColor($r('app.color.ink'))
        Text(detail)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: value })
        .enabled(!this.saving && !this.loading)
        .onChange((next: boolean): void => {
          if (key === 'needsPermission') {
            this.needsPermission = next;
            this.save(next, this.taskComplete, this.couldNotFinish);
          } else if (key === 'taskComplete') {
            this.taskComplete = next;
            this.save(this.needsPermission, next, this.couldNotFinish);
          } else {
            this.couldNotFinish = next;
            this.save(this.needsPermission, this.taskComplete, next);
          }
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({ title: '通知', topInset: this.topInset(), onBack: this.onBack })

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

          if (this.loading) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取通知设置…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else {
            Column({ space: 0 }) {
              this.switchRow('需要你批准', '它卡在权限确认时提醒你。', this.needsPermission,
                'needsPermission')
              Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 16 })
              this.switchRow('任务完成', '它做完了交代的事时提醒你。', this.taskComplete,
                'taskComplete')
              Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 16 })
              this.switchRow('没能完成', '它做不到、放弃或出错时提醒你。', this.couldNotFinish,
                'couldNotFinish')
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)

            Text('关掉的提醒，在它的事件里仍然看得到。')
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
