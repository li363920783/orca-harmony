/** Computer: the machine that runs this bot, the Orca account it runs as, and its folder. */
import { pasteboard } from '@kit.BasicServicesKit';
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { BotConfig, OrcaAccountInfo, readBot, readOrcaAccount } from '../../orca/app/botApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';
import { hostErrorText } from '../../orca/app/hostErrors';

@ComponentV2
export struct BotComputerPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local accountError: string = '';
  @Local config: BotConfig | undefined = undefined;
  @Local account: OrcaAccountInfo | undefined = undefined;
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
    this.notice = '';
    this.accountError = '';
    // Bot config and Orca account are separate reads; one failure must not hide the other.
    try {
      const config = await readBot(this.service, this.hostId, this.bot.id);
      this.config = config === null ? undefined : config;
    } catch (err) {
      this.errorText = '读取机器人信息失败：' + hostErrorText(err);
    }
    try {
      this.account = await readOrcaAccount(this.service, this.hostId);
      this.accountError = '';
    } catch (err) {
      this.account = undefined;
      this.accountError = '读取 Orca 账号失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  private hostName(): string {
    return this.bot.hostLabel.length > 0 ? this.bot.hostLabel : '这台电脑';
  }

  private accountLine(): string {
    if (this.account === undefined) {
      if (this.loading) {
        return '读取中…';
      }
      return this.accountError.length > 0 ? '读取失败' : '未读取到账号信息';
    }
    if (this.account.state === 'signed-in') {
      return this.account.email.length > 0 ? this.account.email : '已登录';
    }
    if (this.account.state === 'signed-out') {
      return '未登录 Orca';
    }
    if (this.account.state === 'unconfigured') {
      return '未配置 Orca 账号';
    }
    return 'Orca 登录状态已变化';
  }

  private copyPath(path: string): void {
    this.notice = '';
    this.errorText = '';
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, path);
      pasteboard.getSystemPasteboard().setData(data).then((): void => {
        this.notice = '路径已复制';
      }, (err: Error): void => {
        this.errorText = '复制失败：' + err.message;
      });
    } catch (err) {
      this.errorText = '复制失败：' + hostErrorText(err);
    }
  }

  @Builder
  infoRow(icon: string, title: string, subtitle: string, trailing: string) {
    Row({ space: 12 }) {
      Stack() {
        Text(icon).fontSize(16)
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundColor('#12000000')

      Column({ space: 2 }) {
        Text(title)
          .fontSize(15)
          .fontColor($r('app.color.ink'))
        if (subtitle.length > 0) {
          Text(subtitle)
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (trailing.length > 0) {
        Text(trailing)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 150 })
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '电脑',
        topInset: this.topInset(),
        onBack: this.onBack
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
              Text('正在读取电脑信息…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else {
            Column({ space: 0 }) {
              this.infoRow('💻', this.hostName(), '运行这个机器人的会话、工具和自动化', '')
              Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 60 })
              this.infoRow('🪪', 'Orca 账号', '', this.accountLine())
              if (this.config !== undefined && this.config.folder.length > 0) {
                Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 60 })
                Row({ space: 12 }) {
                  Stack() {
                    Text('📁').fontSize(16)
                  }
                  .width(34)
                  .height(34)
                  .borderRadius(11)
                  .backgroundColor('#12000000')

                  Column({ space: 2 }) {
                    Text('目录')
                      .fontSize(15)
                      .fontColor($r('app.color.ink'))
                    Text(this.config.folder)
                      .fontSize(11)
                      .fontColor($r('app.color.muted'))
                      .maxLines(2)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Button('复制')
                    .height(30)
                    .fontSize(12)
                    .fontColor($r('app.color.muted'))
                    .backgroundColor($r('app.color.subtle'))
                    .borderRadius(15)
                    .onClick((): void => {
                      if (this.config !== undefined) {
                        this.copyPath(this.config.folder);
                      }
                    })
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 12, bottom: 12 })
              }
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })

            Text('它的连接器、工具和文件都住在 ' + this.hostName() + ' 上。')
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
