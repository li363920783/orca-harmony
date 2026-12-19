/** MCP servers: transport icons, whole-server switch, problem badges, and a detail page. */
import { curves, promptAction } from '@kit.ArkUI';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { AgentChoices, readAgentChoices } from '../../orca/app/botApi';
import {
  McpListInfo, McpProblemInfo, McpServerInfo, TRANSPORT_HTTP, problemText, readMcpProblems,
  readMcpServers, setMcpAgentEnabled, transportLabel
} from '../../orca/app/mcpApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from '../bots/BotPageHeader';
import { McpServerDetailPage } from './McpServerDetailPage';

const MCP_SERVERS_CAPABILITY: string = 'mcp-servers.v1';

/** Old hosts reject the call with a typed code instead of omitting the capability. */
function isMcpUnavailable(message: string): boolean {
  return message.indexOf('mcp_servers_off') >= 0
    || message.indexOf('mcp_servers_not_yet') >= 0
    || message.indexOf('mcp-servers.v1') >= 0
    || message.indexOf('clientCapabilityMissing') >= 0;
}

@ComponentV2
export struct McpServersPage {
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local errorText: string = '';
  /** The host does not advertise mcp-servers.v1, or its servers switch is off. */
  @Local unsupported: boolean = false;
  @Local servers: McpServerInfo[] = [];
  @Local agents: string[] = [];
  @Local savingId: string = '';
  @Local detail: McpServerInfo | undefined = undefined;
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
    if (this.loading || this.savingId.length > 0) {
      this.restorePending = true;
      return;
    }
    this.load();
  }

  private runPendingRestore(keepError: boolean = false): void {
    if (!this.restorePending || this.loading || this.savingId.length > 0
      || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
    this.load(keepError);
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private async load(keepError: boolean = false): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      if (!keepError) {
        this.errorText = '连接已断开';
      }
      return;
    }
    this.loading = true;
    if (!keepError) {
      this.errorText = '';
    }
    this.unsupported = false;
    if (this.service.hostCapabilities(this.hostId).indexOf(MCP_SERVERS_CAPABILITY) < 0) {
      this.unsupported = true;
      this.loading = false;
      return;
    }
    try {
      const choices: AgentChoices = await readAgentChoices(this.service, this.hostId);
      this.agents = choices.agents;
    } catch (err) {
      this.agents = [];
    }
    try {
      const info: McpListInfo = await readMcpServers(this.service, this.hostId);
      this.servers = info.servers;
      await this.loadProblems();
    } catch (err) {
      // Capability present but the host still refuses (old host, switch off) reads as unavailable,
      // never as a raw English code.
      if (isMcpUnavailable(err instanceof Error ? err.message : '')) {
        this.unsupported = true;
      } else if (!keepError || this.errorText.length === 0) {
        this.errorText = '读取 MCP 服务器失败：' + hostErrorText(err);
      }
    }
    this.loading = false;
    this.runPendingRestore(keepError);
  }

  /** Health checks spawn agent CLIs; a failure only removes the badges. */
  private async loadProblems(): Promise<void> {
    try {
      const problems = await readMcpProblems(this.service, this.hostId);
      for (let i = 0; i < this.servers.length; i++) {
        const problem: McpProblemInfo | undefined = problems[this.servers[i].id];
        if (problem !== undefined) {
          this.servers[i].problemKind = problem.kind;
          this.servers[i].problemDetail = problem.detail;
        }
      }
      this.servers = this.servers.slice();
    } catch (err) {
      // No badges rather than an error banner for a best-effort check.
    }
  }

  private agentsToToggle(): string[] {
    return this.agents.length > 0 ? this.agents : ['claude'];
  }

  private isOn(server: McpServerInfo): boolean {
    return server.agentsOff.length === 0;
  }

  private async toggle(server: McpServerInfo, on: boolean): Promise<void> {
    if (this.savingId.length > 0) {
      return;
    }
    this.savingId = server.id;
    this.errorText = '';
    let failure = '';
    try {
      const agents = this.agentsToToggle();
      for (let i = 0; i < agents.length; i++) {
        await setMcpAgentEnabled(this.service, this.hostId, server.id, agents[i], on);
      }
    } catch (err) {
      // MCP turned off between opening this page and the tap is a state, not a failure: `load`
      // below turns it into the same empty state, so do not also paint a red error.
      if (!isMcpUnavailable(err instanceof Error ? err.message : '')) {
        failure = '保存失败：' + hostErrorText(err);
      }
    }
    if (failure.length > 0) {
      promptAction.showToast({ message: failure });
      this.errorText = failure;
      await this.load(true);
      this.errorText = failure;
      this.savingId = '';
      this.runPendingRestore(true);
      return;
    }
    // The switch is confirmed; a failed read-back must not be reported as a failed save.
    promptAction.showToast({ message: on ? '已为所有 Agent 启用' : '已为所有 Agent 停用' });
    await this.load();
    if (this.errorText.length > 0) {
      this.errorText = '已保存，但刷新列表失败：' + this.errorText;
    }
    this.savingId = '';
    this.runPendingRestore();
  }

  private openDetail(server: McpServerInfo): void {
    animateTo({ curve: curves.springMotion(0.35, 0.9) }, (): void => {
      this.detail = server;
    });
  }

  private closeDetail(): void {
    animateTo({ curve: curves.springMotion(0.35, 0.9) }, (): void => {
      this.detail = undefined;
      this.load();
    });
  }

  @Builder
  transportIcon(server: McpServerInfo) {
    Stack() {
      Text(server.transport === TRANSPORT_HTTP ? '🌐' : '⌨')
        .fontSize(16)
    }
    .width(34)
    .height(34)
    .borderRadius(11)
    .backgroundColor(server.problemKind.length > 0 ? $r('app.color.error_surface')
      : $r('app.color.subtle'))
  }

  @Builder
  problemBadge(server: McpServerInfo) {
    if (server.problemKind.length > 0) {
      Stack() {
        Text('1')
          .fontSize(9)
          .fontColor($r('app.color.on_primary_action'))
      }
      .width(16)
      .height(16)
      .borderRadius(8)
      .backgroundColor($r('app.color.danger_fill'))
    }
  }

  @Builder
  serverRow(server: McpServerInfo) {
    Row({ space: 12 }) {
      this.transportIcon(server)
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(server.name)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          this.problemBadge(server)
        }
        Text(transportLabel(server.transport) + (server.detail.length > 0
          ? ' · ' + server.detail : ''))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (server.problemKind.length > 0) {
          Text(problemText(server.problemKind, server.problemDetail))
            .fontSize(10)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick((): void => { this.openDetail(server); })

      Toggle({ type: ToggleType.Switch, isOn: this.isOn(server) })
        .enabled(this.savingId.length === 0)
        .onChange((on: boolean): void => { this.toggle(server, on); })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    .backgroundColor(server.problemKind.length > 0 ? $r('app.color.error_surface')
      : Color.Transparent)
    .border(server.problemKind.length > 0
      ? { width: 1, color: $r('app.color.error_border') } : { width: 0 })
  }

  @Builder
  divider() {
    Divider()
      .strokeWidth(1)
      .color($r('app.color.divider'))
      .margin({ left: 60 })
  }

  @Builder
  listView() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: 'MCP 服务器',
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
          if (this.unsupported) {
            Column({ space: 6 }) {
              Text('此电脑未开启 MCP 服务器')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
              Text('在电脑上的 Orca 设置里开启 MCP 服务器后，这里会显示服务器列表和启停状态。')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
            .padding(18)
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
          } else if (this.loading && this.servers.length === 0) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取 MCP 服务器…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.servers.length === 0) {
            Column({ space: 6 }) {
              Text('还没有 MCP 服务器')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
              Text('在电脑上的 Orca 设置里添加 MCP 服务器；这里会显示命令或 URL、启停状态和问题。')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
            .padding(18)
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
          } else {
            Column({ space: 0 }) {
              ForEach(this.servers, (server: McpServerInfo): void => {
                this.serverRow(server)
                this.divider()
              }, (server: McpServerInfo): string => 'server|' + server.id)
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)
            Text('开关对全部 Agent 生效；单独开关某个 Agent 请进入详情。有问题的服务器会标红。')
              .fontSize(11)
              .fontColor($r('app.color.faint'))
              .width('100%')
              .padding({ left: 4 })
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

  build() {
    Stack() {
      if (this.detail !== undefined) {
        McpServerDetailPage({
          server: this.detail,
          agents: this.agents,
          service: this.service,
          hostId: this.hostId,
          onBack: (): void => { this.closeDetail(); }
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: 40 })))
      } else {
        Column() {
          this.listView()
        }
        .width('100%')
        .height('100%')
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: -24 })))
      }
    }
    .width('100%')
    .height('100%')
  }
}