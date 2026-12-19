/** Starting permission for the bot's new sessions: inherit the chat setting or one mode. */
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  BotConfig, agentLabel, permissionModesFor, permissionModeLabel, permissionModeDetail,
  readBot, savePermissionMode
} from '../../orca/app/botApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

@ComponentV2
export struct BotPermissionsPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local config: BotConfig | undefined = undefined;
  @Local selected: string = '';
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
        this.config = config;
        this.selected = config.permissionMode;
      }
    } catch (err) {
      this.errorText = '读取失败：' + hostErrorText(err);
    }
    this.loading = false;
    this.runPendingRestore();
  }

  private modes(): string[] {
    const agent = this.config !== undefined ? this.config.agent : this.bot.agent;
    return permissionModesFor(agent);
  }

  private async pick(mode: string): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    const previous = this.selected;
    this.selected = mode;
    try {
      const config = await savePermissionMode(this.service, this.hostId, this.bot.id, mode);
      this.config = config;
      this.selected = config.permissionMode;
    } catch (err) {
      this.selected = previous;
      this.errorText = '保存失败：' + hostErrorText(err);
    }
    this.saving = false;
    this.runPendingRestore();
  }

  @Builder
  choice(mode: string, label: string, detail: string) {
    Row({ space: 12 }) {
      Stack() {
        Circle({ width: 22, height: 22 })
          .fill(Color.Transparent)
          .stroke(this.selected === mode ? $r('app.color.ink') : $r('app.color.faint'))
          .strokeWidth(1.5)
        if (this.selected === mode) {
          Circle({ width: 12, height: 12 })
            .fill($r('app.color.ink'))
        }
      }
      .width(24)
      .height(24)

      Column({ space: 3 }) {
        Text(label)
          .fontSize(15)
          .fontWeight(this.selected === mode ? FontWeight.Medium : FontWeight.Normal)
          .fontColor($r('app.color.ink'))
          .width('100%')
        if (detail.length > 0) {
          Text(detail)
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .opacity(this.saving ? 0.5 : 1)
    .onClick((): void => { this.pick(mode); })
  }

  @Builder
  divider() {
    Divider()
      .strokeWidth(1)
      .color($r('app.color.divider'))
      .margin({ left: 50 })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({ title: '权限', topInset: this.topInset(), onBack: this.onBack })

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
              Text('正在读取权限…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.modes().length === 0) {
            Column({ space: 6 }) {
              Text('无需选择')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
              Text(agentLabel(this.config !== undefined ? this.config.agent : this.bot.agent)
                + ' 不询问审批，始终以完全访问运行。')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(18)
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
          } else {
            Column({ space: 0 }) {
              this.choice('', '跟随聊天设置', '使用你在聊天里的权限设置。')
              this.divider()
              ForEach(this.modes(), (mode: string): void => {
                this.choice(mode, permissionModeLabel(mode),
                  permissionModeDetail(mode, this.config !== undefined ? this.config.agent : this.bot.agent))
                this.divider()
              }, (mode: string): string => mode)
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)
          }

          Text('这是新会话的起始权限；更宽的权限只会在会话里被询问。')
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
