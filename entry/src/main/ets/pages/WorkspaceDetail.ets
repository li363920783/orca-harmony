import { curves } from '@kit.ArkUI';
import { AgentSession, TerminalInfo, WorkspaceRow } from '../orca/app/ConnectionService';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, SPRING } from '../orca/ui/Chrome';

@ComponentV2
export struct WorkspaceDetail {
  @Param workspace: WorkspaceRow = new WorkspaceRow();
  @Param sessions: AgentSession[] = [];
  @Param terminals: TerminalInfo[] = [];
  @Param loading: boolean = false;
  @Param errorText: string = '';
  @Event onOpenTerminal: (terminal: TerminalInfo) => void = (terminal: TerminalInfo): void => {};
  @Event onOpenChat: (session: AgentSession) => void = (session: AgentSession): void => {};
  @Event onRefresh: () => void = (): void => {};
  @Event onDelete: () => void = (): void => {};
  @Event onOpenFiles: () => void = (): void => {};
  @Event onBack: () => void = (): void => {};

  @Local deleteArmed: boolean = false;
  @Local pressed: string = '';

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
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(session.title.length > 0 ? session.title : (session.agent || 'Agent 会话'))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(session.agent + ' · ' + (session.state.length > 0 ? session.state : '已记录'))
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
    .scale({ x: this.pressed === 'c' + session.sessionId ? 0.98 : 1, y: this.pressed === 'c' + session.sessionId ? 0.98 : 1 })
    .animation({ curve: curves.responsiveSpringMotion(0.25, 0.7) })
    .onClick((): void => { this.onOpenChat(session); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) { this.pressed = 'c' + session.sessionId; }
      else if (event.type === TouchType.Up || event.type === TouchType.Cancel) { this.pressed = ''; }
    })
  }

  @Builder
  terminalRow(terminal: TerminalInfo) {
    Row({ space: 12 }) {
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
    .animation({ curve: curves.responsiveSpringMotion(0.25, 0.7) })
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
        Text(this.workspace.name)
          .fontSize(21)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          Circle({ width: 8, height: 8 })
            .fill($r('app.color.running'))
          Text(this.workspace.status.length > 0 ? this.workspace.status : 'active')
            .fontSize(11)
            .fontColor($r('app.color.ink_soft'))
        }
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .borderRadius(12)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
      }
      .width('100%')
      this.metaLine('仓库', this.workspace.repo)
      this.metaLine('路径', this.workspace.path)
      this.metaLine('分支', this.workspace.branch)
    }
    .width('100%')
    .padding(18)
    .borderRadius(24)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 24, color: $r('app.color.shadow'), offsetY: 10 })
  }

  build() {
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
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 62, bottom: 6 })

      Scroll() {
        Column({ space: 12 }) {
        this.headerCard()
        Row({ space: 12 }) {
          Text('📁')
            .fontSize(18)
          Column({ space: 3 }) {
            Text('浏览文件')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink'))
              .width('100%')
            Text('目录、文本预览与图片预览')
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
        .scale({ x: this.pressed === 'files' ? 0.98 : 1, y: this.pressed === 'files' ? 0.98 : 1 })
        .animation({ curve: curves.responsiveSpringMotion(0.25, 0.7) })
        .onClick((): void => { this.onOpenFiles(); })
        .onTouch((event: TouchEvent): void => {
          if (event.type === TouchType.Down) {
            this.pressed = 'files';
          } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
            this.pressed = '';
          }
        })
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
          Text('暂无 Agent 会话').fontSize(12).fontColor($r('app.color.faint')).padding({ left: 6 })
        }
        ForEach(this.sessions, (session: AgentSession): void => {
          this.chatRow(session);
        }, (session: AgentSession): string => session.agent + '|' + session.sessionId)
        this.sectionTitle('终端会话', false)
        if (this.terminals.length === 0) {
          Text('暂无终端会话').fontSize(12).fontColor($r('app.color.faint')).padding({ left: 6 })
        }
        ForEach(this.terminals, (terminal: TerminalInfo): void => {
          this.terminalRow(terminal);
        }, (terminal: TerminalInfo): string => terminal.handle)
        Button(this.deleteArmed ? '再次点击确认删除工作区' : '删除工作区')
          .width('100%')
          .height(46)
          .fontSize(14)
          .fontColor(this.deleteArmed ? Color.White : $r('app.color.danger'))
          .backgroundColor(this.deleteArmed ? $r('app.color.danger') : Color.Transparent)
          .border({ width: 1, color: $r('app.color.danger') })
          .borderRadius(18)
          .margin({ top: 8 })
          .backgroundBlurStyle(this.deleteArmed ? BlurStyle.NONE : GLASS_BLUR_THIN)
          .onClick((): void => {
            if (this.deleteArmed) {
              this.onDelete();
            } else {
              this.deleteArmed = true;
            }
          })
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
  }
}