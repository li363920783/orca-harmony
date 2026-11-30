/** Connectors: Slack, Linear, GitHub and Google, their accounts, and the connect trip. */
import { common } from '@kit.AbilityKit';
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  BotConfig, ConnectTrip, readBot, startConnectorConnect
} from '../../orca/app/botApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS, BOT_ROW_ICON_BG } from './BotPageHeader';

const SOURCE_SLACK: string = 'slack';
const SOURCE_LINEAR: string = 'linear';
const SOURCE_GITHUB: string = 'github';
const SOURCE_GOOGLE: string = 'google';

@ComponentV2
export struct BotConnectorsPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local config: BotConfig | undefined = undefined;
  @Local expanded: string = '';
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
    try {
      const config = await readBot(this.service, this.hostId, this.bot.id);
      if (config === null) {
        this.errorText = '服务端没有这个机器人，可能需要更新服务端';
      } else {
        this.config = config;
      }
    } catch (err) {
      this.errorText = '读取失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.loading = false;
  }

  private openUrl(url: string): void {
    if (url.length === 0) {
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.openLink(url).then((): void => {}, (err: Error): void => {
        this.errorText = '打开浏览器失败，请复制链接后手动打开：' + url;
      });
    } catch (err) {
      this.errorText = '打开浏览器失败，请复制链接后手动打开：' + url;
    }
  }

  private async connect(source: string): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    try {
      const trip: ConnectTrip = await startConnectorConnect(this.service, this.hostId, source);
      if (trip.errorText.length > 0) {
        this.errorText = '连接失败：' + trip.errorText;
      } else {
        this.openUrl(trip.authorizeUrl);
        this.notice = '已打开浏览器；在浏览器里完成授权后，回到本页点刷新。';
      }
    } catch (err) {
      this.errorText = '连接失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.saving = false;
  }

  private slackCount(): number {
    return this.config !== undefined ? this.config.slackApps.length : 0;
  }

  private linearCount(): number {
    return this.config !== undefined ? this.config.linearWorkspaces.length : 0;
  }

  private githubOn(): boolean {
    return this.config !== undefined && this.config.githubLinked;
  }

  private googleOn(): boolean {
    return this.config !== undefined && this.config.google;
  }

  private slackAccount(): string {
    if (this.config === undefined || this.config.slackApps.length === 0) {
      return '未连接';
    }
    const teams: string[] = [];
    for (let i = 0; i < this.config.slackApps.length; i++) {
      teams.push(this.config.slackApps[i].teamId);
    }
    return '已连接 · ' + teams.join(', ');
  }

  private linearAccount(): string {
    if (this.config === undefined || this.config.linearWorkspaces.length === 0) {
      return '未连接';
    }
    const names: string[] = [];
    for (let i = 0; i < this.config.linearWorkspaces.length; i++) {
      const link = this.config.linearWorkspaces[i];
      names.push(link.workspaceName.length > 0 ? link.workspaceName
        : (link.urlKey.length > 0 ? link.urlKey : link.workspaceId));
    }
    return '已连接 · ' + names.join(', ');
  }

  private githubAccount(): string {
    return this.githubOn() ? '已连接 Orca 的 GitHub App' : '未连接';
  }

  private googleAccount(): string {
    if (!this.googleOn()) {
      return '未开启';
    }
    if (this.config === undefined || this.config.googleAccounts.length === 0) {
      return '已开启 · 本机全部账号';
    }
    return '已开启 · ' + this.config.googleAccounts.join(', ');
  }

  @Builder
  row(icon: string, title: string, account: string, source: string, connected: boolean) {
    Column({ space: 0 }) {
      Row({ space: 12 }) {
        Stack() {
          Text(icon).fontSize(18)
        }
        .width(38)
        .height(38)
        .borderRadius(12)
        .backgroundColor(BOT_ROW_ICON_BG)

        Column({ space: 2 }) {
          Text(title)
            .fontSize(15)
            .fontColor($r('app.color.ink'))
          Text(account)
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (connected) {
          Button(this.expanded === source ? '收起' : '查看')
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(15)
            .onClick((): void => {
              this.expanded = this.expanded === source ? '' : source;
            })
        } else if (source === SOURCE_GOOGLE) {
          Button('说明')
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(15)
            .onClick((): void => {
              this.errorText = 'Google 在桌面端的 Google 设置里开启，手机端暂不支持开启。';
            })
        } else {
          Button(this.saving ? '连接中' : '连接')
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.on_primary_action'))
            .backgroundColor($r('app.color.primary_action'))
            .borderRadius(15)
            .enabled(!this.saving)
            .onClick((): void => { this.connect(source); })
        }
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 11, bottom: 11 })

      if (this.expanded === source && connected) {
        this.detail(source)
      }
    }
    .width('100%')
  }

  @Builder
  detail(source: string) {
    Column({ space: 4 }) {
      if (source === SOURCE_SLACK) {
        Text('团队：' + this.slackAccount().replace('已连接 · ', ''))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
        Text('Slack 安装、发帖身份和频道在桌面端管理。')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
      } else if (source === SOURCE_LINEAR) {
        Text('工作区：' + this.linearAccount().replace('已连接 · ', ''))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
        Text('Linear 的默认机器人设置在桌面端管理。')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
      } else if (source === SOURCE_GITHUB) {
        Text('已连接 Orca 的共享 GitHub App。组织、仓库和移除的组织在桌面端查看。')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
      } else {
        Text(this.googleAccount())
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
        Text('Google 账号的授权范围在桌面端管理。')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 64, right: 14, bottom: 12 })
  }

  @Builder
  divider() {
    Divider()
      .strokeWidth(1)
      .color($r('app.color.divider'))
      .margin({ left: 64 })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '连接器',
        topInset: this.topInset(),
        actionLabel: '刷新',
        actionEnabled: !this.saving,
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
              Text('正在读取连接器…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.config !== undefined) {
            Column({ space: 0 }) {
              this.row('💬', 'Slack', this.slackAccount(), SOURCE_SLACK, this.slackCount() > 0)
              this.divider()
              this.row('📐', 'Linear', this.linearAccount(), SOURCE_LINEAR, this.linearCount() > 0)
              this.divider()
              this.row('🐙', 'GitHub', this.githubAccount(), SOURCE_GITHUB, this.githubOn())
              this.divider()
              this.row('🔎', 'Google', this.googleAccount(), SOURCE_GOOGLE, this.googleOn())
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)

            Text('连接器让机器人在 Slack、Linear、GitHub 和 Google 上替你收发消息、查代码和操作文件。')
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
