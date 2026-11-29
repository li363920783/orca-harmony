import { curves, promptAction } from '@kit.ArkUI';
import { AgentSession, TerminalInfo, WorkspaceRow } from '../orca/app/ConnectionService';
import { ConnectionService } from '../orca/app/ConnectionService';
import { createTerminal, CreatedTerminal } from '../orca/app/terminalApi';
import { renameWorkspace } from '../orca/app/workspaceApi';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, SPRING, SPRING_SOFT } from '../orca/ui/Chrome';
import { StateMark } from '../orca/ui/StatusDot';
import { ActionTile } from './PageChips';
import { formatTime, relativeTimeOf } from './FileTypes';

@ComponentV2
export struct WorkspaceDetail {
  @Param workspace: WorkspaceRow = new WorkspaceRow();
  @Param sessions: AgentSession[] = [];
  @Param terminals: TerminalInfo[] = [];
  @Param loading: boolean = false;
  @Param errorText: string = '';
  /** Index owns the socket; rename/new-terminal go through this same service. */
  @Param service: ConnectionService = new ConnectionService();
  @Event onOpenTerminal: (terminal: TerminalInfo) => void = (terminal: TerminalInfo): void => {};
  @Event onOpenChat: (session: AgentSession) => void = (session: AgentSession): void => {};
  @Event onRefresh: () => void = (): void => {};
  @Event onDelete: () => void = (): void => {};
  @Event onOpenFiles: () => void = (): void => {};
  @Event onOpenSourceControl: () => void = (): void => {};
  @Event onBack: () => void = (): void => {};

  @Local deleteArmed: boolean = false;
  @Local pressed: string = '';
  @Local localName: string = '';
  @Local renameOpen: boolean = false;
  @Local renameText: string = '';
  @Local renaming: boolean = false;
  @Local creating: boolean = false;
  @Local actionError: string = '';
  @Local private insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    this.localName = this.workspaceName();
    this.renameText = this.localName;
  }

  private topPad(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private workspaceName(): string {
    if (this.localName.length > 0) {
      return this.localName;
    }
    if (this.workspace.displayName.length > 0) {
      return this.workspace.displayName;
    }
    if (this.workspace.name.length > 0) {
      return this.workspace.name;
    }
    return this.workspace.id.length > 0 ? this.workspace.id : '工作区';
  }

  private hostText(): string {
    return this.workspace.hostLabel.length > 0 ? this.workspace.hostLabel : '这台电脑';
  }

  private stateText(): string {
    if (this.workspace.status.length > 0) {
      return this.workspace.status;
    }
    return this.workspace.isActive ? 'active' : 'idle';
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message });
  }

  private openRename(): void {
    this.renameText = this.workspaceName();
    this.actionError = '';
    this.renameOpen = true;
  }

  private async doRename(): Promise<void> {
    const name = this.renameText.trim();
    if (name.length === 0 || this.renaming) {
      return;
    }
    if (!this.service.isConnected()) {
      this.actionError = '连接已断开，无法重命名';
      return;
    }
    this.renaming = true;
    this.actionError = '';
    try {
      await renameWorkspace(this.service.rpcClient(this.workspace.hostId), this.workspace.id,
        name, this.workspace.hostId);
      this.localName = name;
      this.renameOpen = false;
      this.toast('已重命名为 ' + name);
      this.onRefresh();
    } catch (err) {
      this.actionError = '重命名失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.renaming = false;
  }

  private async newSession(): Promise<void> {
    if (this.creating) {
      return;
    }
    if (!this.service.isConnected()) {
      this.actionError = '连接已断开，无法创建终端';
      return;
    }
    this.creating = true;
    this.actionError = '';
    try {
      const created: CreatedTerminal = await createTerminal(
        this.service.rpcClient(this.workspace.hostId), this.workspace.id, this.workspace.hostId);
      const terminal = new TerminalInfo();
      terminal.handle = created.handle;
      terminal.title = created.title;
      terminal.agent = created.agent;
      terminal.hostId = this.workspace.hostId;
      this.onOpenTerminal(terminal);
      this.onRefresh();
    } catch (err) {
      this.actionError = '开新会话失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.creating = false;
  }

  @Builder
  metaLine(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.faint'))
        .width(52)
      Text(value.length > 0 ? value : '未提供')
        .fontSize(13)
        .fontColor($r('app.color.ink_soft'))
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
  }

  /** Count read inside the builder: ArkUI does not re-run a @Builder for a changed primitive param. */
  @Builder
  sectionTitle(title: string, countAgents: boolean) {
    Row() {
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
      Text((countAgents ? this.sessions.length : this.terminals.length) + '')
        .fontSize(12)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 6 })
  }

  @Builder
  chatRow(session: AgentSession) {
    Row({ space: 10 }) {
      StateMark({ state: session.state, diameter: 8 })
      Column({ space: 3 }) {
        Text(session.title.length > 0 ? session.title : (session.agent.length > 0 ? session.agent : 'Agent 会话'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text((session.agent.length > 0 ? session.agent : 'agent') + ' · ' +
          (session.state.length > 0 ? session.state : '已记录') +
          (session.updatedAt > 0 ? ' · ' + relativeTimeOf(session.updatedAt) : ''))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('›')
        .fontSize(20)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding(14)
    .borderRadius(18)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .scale({ x: this.pressed === 'c' + session.sessionId ? 0.98 : 1, y: this.pressed === 'c' + session.sessionId ? 0.98 : 1 })
    .animation({ curve: SPRING_SOFT })
    .onClick((): void => { this.onOpenChat(session); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressed = 'c' + session.sessionId; }
      else if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = ''; }
    })
  }

  @Builder
  terminalRow(terminal: TerminalInfo) {
    Row({ space: 10 }) {
      Text('>_')
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor($r('app.color.ink_soft'))
        .width(30)
        .height(30)
        .textAlign(TextAlign.Center)
        .borderRadius(9)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .border({ width: 1, color: $r('app.color.card_border') })
      Column({ space: 3 }) {
        Text(terminal.title.length > 0 ? terminal.title : terminal.handle)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(terminal.agent.length > 0 ? 'agent · ' + terminal.agent : '终端 PTY')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('›')
        .fontSize(20)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding(14)
    .borderRadius(18)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .scale({ x: this.pressed === 't' + terminal.handle ? 0.98 : 1, y: this.pressed === 't' + terminal.handle ? 0.98 : 1 })
    .animation({ curve: SPRING_SOFT })
    .onClick((): void => { this.onOpenTerminal(terminal); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressed = 't' + terminal.handle; }
      else if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = ''; }
    })
  }

  @Builder
  headerCard() {
    Column({ space: 10 }) {
      Row() {
        Text(this.workspaceName())
          .fontSize(21)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          Circle({ width: 8, height: 8 })
            .fill($r('app.color.running'))
          Text(this.stateText())
            .fontSize(11)
            .fontColor($r('app.color.ink_soft'))
        }
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .borderRadius(12)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
      }
      .width('100%')
      this.metaLine('电脑', this.hostText())
      this.metaLine('仓库', this.workspace.repo)
      this.metaLine('路径', this.workspace.path)
      this.metaLine('分支', this.workspace.branch)
      if (this.workspace.lastActivityAt > 0) {
        this.metaLine('活跃', relativeTimeOf(this.workspace.lastActivityAt) +
          '（' + formatTime(this.workspace.lastActivityAt) + '）')
      }
      if (this.actionError.length > 0) {
        Text(this.actionError)
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
          .padding(9)
          .borderRadius(10)
          .backgroundColor($r('app.color.error_surface'))
      }
    }
    .width('100%')
    .padding(18)
    .borderRadius(24)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 24, color: $r('app.color.shadow'), offsetY: 10 })
  }

  /** Full-width entry into the native git page: changes, commit, history, branches. */
  @Builder
  sourceControlRow() {
    Row({ space: 11 }) {
      Text('⑂')
        .fontSize(16)
        .fontColor($r('app.color.session_accent'))
        .width(34)
        .height(34)
        .textAlign(TextAlign.Center)
        .borderRadius(11)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .border({ width: 1, color: $r('app.color.card_border') })
      Column({ space: 2 }) {
        Text('源码管理')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .width('100%')
        Text('变更、提交、历史与分支')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('›')
        .fontSize(20)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding(14)
    .borderRadius(18)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .onClick((): void => { this.onOpenSourceControl(); })
  }

  @Builder
  actionGrid() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Column() {
          ActionTile({
            glyph: '▤',
            label: '浏览文件',
            caption: '目录、代码与图片预览',
            onTap: (): void => { this.onOpenFiles(); }
          })
        }
        .layoutWeight(1)
        Column() {
          ActionTile({
            glyph: '＋',
            label: this.creating ? '正在创建…' : '开新会话',
            caption: '在该工作区起一个终端',
            tint: this.creating ? $r('app.color.faint') : $r('app.color.transitioning'),
            onTap: (): void => { this.newSession(); }
          })
        }
        .layoutWeight(1)
      }
      .width('100%')
      Row({ space: 8 }) {
        Column() {
          ActionTile({
            glyph: '✎',
            label: '重命名',
            caption: '改显示名称',
            onTap: (): void => { this.openRename(); }
          })
        }
        .layoutWeight(1)
        Column() {
          ActionTile({
            glyph: '✕',
            label: '删除工作区',
            caption: '需二次确认',
            tint: $r('app.color.danger'),
            onTap: (): void => {
              this.actionError = '';
              this.deleteArmed = true;
            }
          })
        }
        .layoutWeight(1)
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  renameSheet() {
    Column({ space: 12 }) {
      Text('重命名工作区')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .width('100%')
      TextInput({ text: $$this.renameText, placeholder: '新的显示名称' })
        .height(44)
        .fontSize(14)
        .onSubmit((): void => { this.doRename(); })
      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(42)
          .fontSize(13)
          .fontColor($r('app.color.ink_soft'))
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: $r('app.color.card_border') })
          .borderRadius(16)
          .onClick((): void => { this.renameOpen = false; })
        Button(this.renaming ? '保存中…' : '保存')
          .layoutWeight(1)
          .height(42)
          .fontSize(13)
          .enabled(!this.renaming)
          .backgroundColor($r('app.color.primary_action'))
          .fontColor($r('app.color.on_primary_action'))
          .borderRadius(16)
          .onClick((): void => { this.doRename(); })
      }
      .width('100%')
    }
    .width('86%')
    .padding(18)
    .borderRadius(24)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 30, color: $r('app.color.shadow'), offsetY: 14 })
  }

  @Builder
  deleteSheet() {
    Column({ space: 12 }) {
      Text('删除这个工作区？')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .width('100%')
      Text('会删除 ' + this.workspaceName() + '（' + this.workspace.path + '），此操作不可撤销。')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(42)
          .fontSize(13)
          .fontColor($r('app.color.ink_soft'))
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: $r('app.color.card_border') })
          .borderRadius(16)
          .onClick((): void => { this.deleteArmed = false; })
        Button('确认删除')
          .layoutWeight(1)
          .height(42)
          .fontSize(13)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.danger'))
          .borderRadius(16)
          .onClick((): void => {
            this.deleteArmed = false;
            this.onDelete();
          })
      }
      .width('100%')
    }
    .width('86%')
    .padding(18)
    .borderRadius(24)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 30, color: $r('app.color.shadow'), offsetY: 14 })
  }

  @Builder
  content() {
    Column() {
      Row({ space: 10 }) {
        Button('‹')
          .width(38)
          .height(38)
          .fontSize(22)
          .fontColor($r('app.color.ink'))
          .backgroundColor(Color.Transparent)
          .borderRadius(19)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .border({ width: 1, color: $r('app.color.card_border') })
          .onClick((): void => {
            this.onBack();
          })
        Text('工作区详情')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
        Text('↻')
          .fontSize(17)
          .fontColor($r('app.color.ink_soft'))
          .width(38)
          .height(38)
          .textAlign(TextAlign.Center)
          .borderRadius(19)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .border({ width: 1, color: $r('app.color.card_border') })
          .onClick((): void => { this.onRefresh(); })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topPad() + 6, bottom: 6 })

      Scroll() {
        Column({ space: 12 }) {
          this.headerCard()
          this.sourceControlRow()
          this.actionGrid()
          if (this.loading) {
            Row({ space: 8 }) {
              LoadingProgress().width(18).height(18).color($r('app.color.muted'))
              Text('正在同步会话…').fontSize(12).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding({ left: 6 })
          }
          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .fontColor($r('app.color.error_text'))
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.error_surface'))
          }
          this.sectionTitle('Agent 会话', true)
          if (this.sessions.length === 0) {
            Text('暂无 Agent 会话；开新会话可在该工作区起一个终端。')
              .fontSize(12)
              .fontColor($r('app.color.faint'))
              .padding({ left: 6 })
          }
          ForEach(this.sessions, (session: AgentSession): void => {
            this.chatRow(session);
          }, (session: AgentSession): string => session.agent + '|' + session.sessionId + '|' + session.state)
          this.sectionTitle('终端会话', false)
          if (this.terminals.length === 0) {
            Text('暂无终端会话').fontSize(12).fontColor($r('app.color.faint')).padding({ left: 6 })
          }
          ForEach(this.terminals, (terminal: TerminalInfo): void => {
            this.terminalRow(terminal);
          }, (terminal: TerminalInfo): string => terminal.handle)
          Text('下拉主列表可刷新工作区状态')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 6, bottom: 24 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8 })
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .animation({ curve: SPRING })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      this.content()
      if (this.renameOpen) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#66000000')
          .onClick((): void => { this.renameOpen = false; })
        this.renameSheet()
      }
      if (this.deleteArmed) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#66000000')
          .onClick((): void => { this.deleteArmed = false; })
        this.deleteSheet()
      }
    }
    .width('100%')
    .height('100%')
    .animation({ curve: curves.responsiveSpringMotion(0.3, 0.8) })
  }
}