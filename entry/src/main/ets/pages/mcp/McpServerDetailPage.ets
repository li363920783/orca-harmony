/** One MCP server: copyable address, secrets, per-agent switches, problems, sign-in, and removal. */
import { common } from '@kit.AbilityKit';
import { curves, promptAction } from '@kit.ArkUI';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { agentLabel } from '../../orca/app/botApi';
import {
  McpDetailsInfo, McpProblemInfo, McpServerInfo, McpSignInResult, McpSignInStart, finishMcpSignIn,
  problemText, readMcpProblems, readMcpServerDetails, readMcpServers, removeMcpServer,
  setMcpAgentEnabled, signInText, signOutMcpServer, startMcpSignIn, transportLabel
} from '../../orca/app/mcpApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from '../bots/BotPageHeader';

@ComponentV2
export struct McpServerDetailPage {
  @Param server: McpServerInfo = new McpServerInfo();
  @Param agents: string[] = [];
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local info: McpServerInfo = new McpServerInfo();
  @Local details: McpDetailsInfo | undefined = undefined;
  @Local problem: McpProblemInfo | undefined = undefined;
  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local signInFlowId: string = '';
  @Local signInRedirect: string = '';
  @Local pastedQuery: string = '';
  @Local insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    this.info = this.server;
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
      const list = await readMcpServers(this.service, this.hostId);
      for (let i = 0; i < list.servers.length; i++) {
        if (list.servers[i].id === this.info.id) {
          this.info = list.servers[i];
          break;
        }
      }
    } catch (err) {
      this.errorText = '读取服务器失败：' + hostErrorText(err);
    }
    try {
      this.details = await readMcpServerDetails(this.service, this.hostId, this.info.id);
    } catch (err) {
      this.errorText = '读取配置失败：' + hostErrorText(err);
    }
    try {
      const problems = await readMcpProblems(this.service, this.hostId);
      this.problem = problems[this.info.id];
    } catch (err) {
      this.problem = undefined;
    }
    this.loading = false;
  }

  private agentOn(agent: string): boolean {
    return this.info.agentsOff.indexOf(agent) < 0;
  }

  private async toggleAgent(agent: string, on: boolean): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    let failure = '';
    try {
      await setMcpAgentEnabled(this.service, this.hostId, this.info.id, agent, on);
    } catch (err) {
      failure = '保存失败：' + hostErrorText(err);
    }
    if (failure.length > 0) {
      this.errorText = failure;
      promptAction.showToast({ message: failure });
      await this.load();
      this.errorText = failure;
      this.saving = false;
      return;
    }
    // Saved on the host; refresh separately so a read failure is not called 保存失败.
    promptAction.showToast({ message: on ? '已为 ' + agentLabel(agent) + ' 启用' : '已停用 ' + agentLabel(agent) });
    await this.load();
    if (this.errorText.length > 0) {
      this.errorText = '已保存，但刷新配置失败：' + this.errorText;
    }
    this.saving = false;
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

  private async signIn(): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    try {
      const start: McpSignInStart = await startMcpSignIn(this.service, this.hostId, this.info.id);
      if (start.errorText.length > 0) {
        this.errorText = '登录失败：' + start.errorText;
      } else if (start.authorizationUrl.length > 0) {
        this.signInFlowId = start.flowId;
        this.signInRedirect = start.redirectUri;
        this.pastedQuery = '';
        this.openUrl(start.authorizationUrl);
        this.notice = '已打开登录页面。完成后把浏览器地址栏里的整段地址粘贴到下面。';
      } else {
        this.notice = '登录已开始，请在电脑上完成。';
      }
    } catch (err) {
      this.errorText = '登录失败：' + hostErrorText(err);
    }
    this.saving = false;
  }

  private async finishSignIn(): Promise<void> {
    const query = this.pastedQuery.trim();
    if (query.length === 0 || this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    try {
      const result: McpSignInResult = await finishMcpSignIn(this.service, this.hostId,
        this.signInFlowId, query);
      if (result.errorText.length > 0) {
        this.errorText = '登录失败：' + result.errorText;
      } else if (result.state === 'done') {
        this.signInFlowId = '';
        this.signInRedirect = '';
        this.pastedQuery = '';
        this.notice = '登录完成。';
        promptAction.showToast({ message: '登录完成' });
        await this.load();
      } else {
        this.notice = '登录还在进行，稍后再刷新。';
      }
    } catch (err) {
      this.errorText = '登录失败：' + hostErrorText(err);
    }
    this.saving = false;
  }

  private async signOut(): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    try {
      await signOutMcpServer(this.service, this.hostId, this.info.id);
      this.signInFlowId = '';
      this.signInRedirect = '';
      this.notice = '已登出。';
      promptAction.showToast({ message: '已登出' });
      await this.load();
    } catch (err) {
      this.errorText = '登出失败：' + hostErrorText(err);
    }
    this.saving = false;
  }

  private confirmRemove(): void {
    AlertDialog.show({
      title: '删除服务器',
      message: '删除「' + this.info.name + '」？正在用它的 Agent 会话会失去这个服务器。',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: (): void => {}
      },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.danger'),
        action: (): void => { this.remove(); }
      }
    });
  }

  private async remove(): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    try {
      await removeMcpServer(this.service, this.hostId, this.info.id);
      promptAction.showToast({ message: '已删除' });
      this.onBack();
    } catch (err) {
      this.errorText = '删除失败：' + hostErrorText(err);
    }
    this.saving = false;
  }

  @Builder
  metaRow(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.faint'))
        .width(72)
      Text(value.length > 0 ? value : '—')
        .fontSize(12)
        .fontColor($r('app.color.ink_soft'))
        .layoutWeight(1)
        .copyOption(CopyOptions.LocalDevice)
        .maxLines(4)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  connectionCard() {
    Column({ space: 8 }) {
      Text('连接')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      this.metaRow('传输', transportLabel(this.info.transport))
      if (this.info.remote) {
        this.metaRow('远程', '使用 Agent 自己的登录')
      }
      if (this.details !== undefined) {
        this.metaRow(this.info.transport === 'http' ? 'URL' : '命令', this.details.addressLine)
        if (this.details.envKeys.length > 0) {
          Text('环境变量')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
          ForEach(this.details.envKeys, (key: string): void => {
            Text(key)
              .fontSize(12)
              .fontColor($r('app.color.ink_soft'))
              .width('100%')
              .padding({ left: 10 })
          }, (key: string): string => 'env|' + key)
        }
        if (this.details.headerKeys.length > 0) {
          Text('请求头（由 Orca 保存）')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
          ForEach(this.details.headerKeys, (key: string): void => {
            Text(key)
              .fontSize(12)
              .fontColor($r('app.color.ink_soft'))
              .width('100%')
              .padding({ left: 10 })
          }, (key: string): string => 'header|' + key)
        }
      }
      if (this.info.pluginName.length > 0) {
        this.metaRow('来源', '插件 · ' + this.info.pluginName)
      }
      if (this.info.sharedProcess) {
        this.metaRow('进程', '所有 Agent 共用一个进程')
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
  agentRow(agent: string) {
    Row({ space: 10 }) {
      Text(agentLabel(agent))
        .fontSize(13)
        .fontColor($r('app.color.ink_soft'))
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.agentOn(agent) })
        .enabled(!this.saving)
        .onChange((on: boolean): void => { this.toggleAgent(agent, on); })
    }
    .width('100%')
    .padding({ top: 7, bottom: 7 })
  }

  @Builder
  agentsCard() {
    Column({ space: 4 }) {
      Text('启用的 Agent')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      if (this.agents.length === 0) {
        Text('电脑没有报告可用的 Agent 列表；这里只能看到当前状态。')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
      } else {
        ForEach(this.agents, (agent: string): void => {
          this.agentRow(agent)
        }, (agent: string): string => 'agent|' + agent)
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
  signInCard() {
    Column({ space: 10 }) {
      Row() {
        Text('登录')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
        Text(signInText(this.info))
          .fontSize(12)
          .fontColor(this.info.signInState === 'signed-in' ? $r('app.color.notice_success')
            : $r('app.color.notice_warning'))
      }
      .width('100%')

      if (this.signInFlowId.length > 0) {
        if (this.signInRedirect.length > 0) {
          Text('回跳地址')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
          Text(this.signInRedirect)
            .fontSize(11)
            .fontColor($r('app.color.ink_soft'))
            .width('100%')
            .copyOption(CopyOptions.LocalDevice)
        }
        TextInput({ text: this.pastedQuery, placeholder: '粘贴浏览器最后打开的整段地址' })
          .height(44)
          .fontSize(12)
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(12)
          .onChange((value: string): void => { this.pastedQuery = value; })
        Button(this.saving ? '完成中…' : '完成登录')
          .width('100%')
          .height(42)
          .fontSize(13)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(12)
          .enabled(!this.saving && this.pastedQuery.trim().length > 0)
          .onClick((): void => { this.finishSignIn(); })
      } else if (this.info.signInState === 'signed-in') {
        Button(this.saving ? '登出中…' : '登出')
          .width('100%')
          .height(42)
          .fontSize(13)
          .fontColor($r('app.color.ink'))
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: $r('app.color.card_border') })
          .borderRadius(12)
          .enabled(!this.saving)
          .onClick((): void => { this.signOut(); })
      } else {
        Button(this.saving ? '准备登录…' : (this.info.signInState === 'lost' ? '重新登录' : '登录'))
          .width('100%')
          .height(42)
          .fontSize(13)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(12)
          .enabled(!this.saving)
          .onClick((): void => { this.signIn(); })
      }
      Text('手机在浏览器里完成登录后，把地址栏的整段地址粘回来；Orca 只读取其中的授权参数。')
        .fontSize(10)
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

  @Builder
  problemsCard() {
    Column({ space: 8 }) {
      Text('问题')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      if (this.problem !== undefined) {
        Row({ space: 8 }) {
          Text('!')
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
          Text(problemText(this.problem.kind, this.problem.detail))
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .layoutWeight(1)
        }
        .width('100%')
        .padding(12)
        .borderRadius(12)
        .backgroundColor($r('app.color.error_surface'))
        .border({ width: 1, color: $r('app.color.error_border') })
      } else {
        Text('没有发现问题。')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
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

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: this.info.name.length > 0 ? this.info.name : 'MCP 服务器',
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
          this.connectionCard()
          this.agentsCard()
          if (this.info.signInState.length > 0) {
            this.signInCard()
          }
          this.problemsCard()
          Button(this.saving ? '处理中…' : '删除服务器')
            .width('100%')
            .height(46)
            .fontSize(14)
            .fontColor($r('app.color.danger'))
            .backgroundColor(Color.Transparent)
            .border({ width: 1, color: $r('app.color.danger') })
            .borderRadius(16)
            .enabled(!this.saving)
            .onClick((): void => { this.confirmRemove(); })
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
    .animation({ curve: curves.springMotion(0.4, 0.9) })
  }
}