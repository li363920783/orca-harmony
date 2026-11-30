/** Soul: the bot's own SOUL.md, read from its folder. Read-only; it is changed by asking the bot. */
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { readBot } from '../../orca/app/botApi';
import { readSoulText } from '../../orca/app/botSettingsApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';
import { hostErrorText } from '../../orca/app/hostErrors';

@ComponentV2
export struct BotSoulPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local text: string = '';
  @Local readable: boolean = true;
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
      } else if (config.folderWorkspaceId.length === 0) {
        this.readable = false;
      } else {
        this.text = await readSoulText(this.service, this.hostId, config.folderWorkspaceId);
        this.readable = true;
      }
    } catch (err) {
      this.readable = false;
      this.errorText = '读取灵魂失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '灵魂',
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

          if (this.loading) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取 SOUL.md…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (!this.readable) {
            Text('读不到它的 SOUL.md：这个机器人还没有自己的文件夹。')
              .fontSize(13)
              .fontColor($r('app.color.muted'))
              .width('100%')
              .padding(14)
              .borderRadius(14)
              .backgroundColor($r('app.color.subtle'))
          } else if (this.text.trim().length === 0) {
            Text('它的 SOUL.md 还是空的。')
              .fontSize(13)
              .fontColor($r('app.color.muted'))
              .width('100%')
              .padding(14)
              .borderRadius(14)
              .backgroundColor($r('app.color.subtle'))
          } else {
            Text(this.text)
              .fontSize(13)
              .fontColor($r('app.color.ink'))
              .lineHeight(20)
              .width('100%')
              .padding(16)
              .borderRadius(BOT_CARD_RADIUS)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
              .copyOption(CopyOptions.LocalDevice)
          }

          Text('它是什么样，写在这里。想改就跟它说，它自己会改。')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .padding({ left: 6, right: 6 })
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
