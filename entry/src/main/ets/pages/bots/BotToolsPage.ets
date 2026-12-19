/** MCP tools: own and inherited lists, server value, add by URL or command, and sign-in. */
import { common } from '@kit.AbilityKit';
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  BotToolInfo, BotToolsSnapshot, ToolSignInStart, addBotTool, readBotTools,
  setHostMcpServers, startToolSignIn
} from '../../orca/app/botApi';
import { hostErrorCode, hostErrorText, isSwitchedOff } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';
import { BotToolPage } from './BotToolPage';

@ComponentV2
export struct BotToolsPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local snapshot: BotToolsSnapshot | undefined = undefined;
  /** The tool whose own page is open; undefined shows the list. */
  @Local openedTool: BotToolInfo | undefined = undefined;
  @Local newSource: string = '';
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
      this.snapshot = await readBotTools(this.service, this.hostId, this.bot.id);
      this.errorText = '';
    } catch (err) {
      this.errorText = '读取工具失败：' + hostErrorText(err);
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

  private async toggleHostMcp(enabled: boolean): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    let failure = '';
    let hint = '';
    try {
      await setHostMcpServers(this.service, this.hostId, this.bot.id, enabled);
    } catch (err) {
      // MCP switched off on that computer is a state, not a failed save: say it as a hint and let
      // the reload put the switch back, rather than painting a red error.
      if (isSwitchedOff(hostErrorCode(err))) {
        hint = '这台电脑还没开 MCP 服务器，先在电脑上开启。';
      } else {
        failure = '保存失败：' + hostErrorText(err);
      }
    }
    // The switch already moved; re-read so it shows what the host actually kept.
    await this.load();
    if (failure.length > 0) {
      this.errorText = failure;
    } else if (this.errorText.length > 0) {
      this.errorText = '已保存，但刷新工具列表失败：' + this.errorText;
    } else if (hint.length > 0) {
      this.notice = hint;
    }
    this.saving = false;
  }

  private async add(): Promise<void> {
    const source = this.newSource.trim();
    if (source.length === 0 || this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    let failure = '';
    try {
      await addBotTool(this.service, this.hostId, this.bot.id, source);
      this.newSource = '';
    } catch (err) {
      failure = '添加失败：' + hostErrorText(err);
    }
    if (failure.length > 0) {
      this.errorText = failure;
      this.saving = false;
      return;
    }
    this.notice = '工具已添加。';
    await this.load();
    if (this.errorText.length > 0) {
      this.errorText = '工具已添加，但刷新列表失败：' + this.errorText;
    }
    this.saving = false;
  }

  private async signIn(tool: BotToolInfo): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    try {
      const start: ToolSignInStart = await startToolSignIn(this.service,
        this.hostId, this.bot.id, tool.name, 'paste');
      if (start.errorText.length > 0) {
        this.errorText = '登录失败：' + start.errorText;
      } else {
        this.openUrl(start.authorizationUrl);
        this.notice = '已打开登录页面；完成后回到本页刷新工具。';
      }
    } catch (err) {
      this.errorText = '登录失败：' + hostErrorText(err);
    }
    this.saving = false;
  }

  private toolLine(tool: BotToolInfo): string {
    if (tool.signInState === 'signed-in') {
      return '已登录';
    }
    if (tool.signInState === 'signed-out') {
      return '需要登录';
    }
    if (tool.signInState.length > 0) {
      return '登录失效';
    }
    return tool.detail.length > 0 ? tool.detail : 'MCP 服务器';
  }

  @Builder
  toolRow(tool: BotToolInfo) {
    Row({ space: 12 }) {
      Stack() {
        Text('🧰').fontSize(16)
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundColor('#12000000')

      Column({ space: 2 }) {
        Text(tool.name)
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.toolLine(tool))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (!tool.inherited && tool.signInState === 'signed-out') {
        Button(this.saving ? '…' : '登录')
          .height(30)
          .fontSize(12)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(15)
          .enabled(!this.saving)
          .onClick((): void => { this.signIn(tool); })
      }
      if (tool.inherited) {
        Text('只读')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
      } else {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(14)
          .fontColor([$r('app.color.faint')])
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .onClick((): void => {
      // Inherited tools live in the agent's own config; the host can't read them from here.
      if (!tool.inherited) {
        this.openedTool = tool;
      }
    })
  }

  @Builder
  divider() {
    Divider()
      .strokeWidth(1)
      .color($r('app.color.divider'))
      .margin({ left: 60 })
  }

  build() {
    if (this.openedTool !== undefined) {
      BotToolPage({
        service: this.service,
        hostId: this.hostId,
        botId: this.bot.id,
        tool: this.openedTool,
        onBack: (): void => { this.openedTool = undefined; },
        onChanged: (): void => { this.load(); }
      })
    } else {
    Column({ space: 0 }) {
      BotPageHeader({
        title: 'MCP 工具',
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
              Text('正在读取工具…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.snapshot !== undefined) {
            Row({ space: 12 }) {
              Column({ space: 2 }) {
                Text('也使用这台电脑的 MCP 服务器')
                  .fontSize(14)
                  .fontColor($r('app.color.ink'))
                Text('开启后，机器人的会话还会带上电脑自己的 MCP 服务器和登录。')
                  .fontSize(11)
                  .fontColor($r('app.color.muted'))
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.snapshot.hostMcpServers })
                .enabled(!this.saving)
                .onChange((on: boolean): void => { this.toggleHostMcp(on); })
            }
            .width('100%')
            .padding(16)
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })

            Column({ space: 0 }) {
              if (this.snapshot.own.length === 0) {
                Text('还没有自己的工具。点下面的「添加」，粘贴 MCP 服务器的 URL 或启动命令。')
                  .fontSize(13)
                  .fontColor($r('app.color.muted'))
                  .width('100%')
                  .padding(16)
              } else {
                ForEach(this.snapshot.own, (tool: BotToolInfo): void => {
                  this.toolRow(tool)
                  this.divider()
                }, (tool: BotToolInfo): string => 'own|' + tool.name)
              }
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)

            if (this.snapshot.inherited.length > 0) {
              Column({ space: 0 }) {
                ForEach(this.snapshot.inherited, (tool: BotToolInfo): void => {
                  this.toolRow(tool)
                  this.divider()
                }, (tool: BotToolInfo): string => 'in|' + tool.name)
              }
              .width('100%')
              .borderRadius(BOT_CARD_RADIUS)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
              .clip(true)
              Text('这些只读。要改请在' + (this.bot.agent.length > 0 ? this.bot.agent : '电脑') + '里改。')
                .fontSize(11)
                .fontColor($r('app.color.faint'))
                .width('100%')
                .padding({ left: 4, top: 6 })
            }

            Column({ space: 8 }) {
              Text('添加工具')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
              TextInput({ text: this.newSource, placeholder: 'MCP 服务器 URL，或启动命令' })
                .height(44)
                .fontSize(14)
                .backgroundColor($r('app.color.subtle'))
                .borderRadius(12)
                .onChange((value: string): void => { this.newSource = value; })
              Button(this.saving ? '添加中…' : '添加')
                .width('100%')
                .height(42)
                .fontSize(14)
                .fontColor($r('app.color.on_primary_action'))
                .backgroundColor($r('app.color.primary_action'))
                .borderRadius(12)
                .enabled(!this.saving && this.newSource.trim().length > 0)
                .onClick((): void => { this.add(); })
            }
            .width('100%')
            .padding(16)
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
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
}
