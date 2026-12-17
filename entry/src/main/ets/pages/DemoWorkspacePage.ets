/** Demo workspace detail: local sample sessions only; RPC-backed files/terminal/git are shown disabled. */
import {
  collectSessions, relativeTime, rowSubtitle, rowTitle, SessionRef, WorkspaceRow
} from '../orca/app/WorkspaceModels';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import {
  GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, PRESS_SCALE, SPRING_SOFT, OrcaBackdrop
} from '../orca/ui/Chrome';
import { IconButton } from '../orca/ui/HomeHeader';
import { StateMark } from '../orca/ui/StatusDot';
import { AgentMark } from '../orca/ui/AgentMark';

@ComponentV2
export struct DemoWorkspacePage {
  @Param row: WorkspaceRow = new WorkspaceRow();
  @Event onOpenSession: (ref: SessionRef) => void = (ref: SessionRef): void => {};
  @Event onBack: () => void = (): void => {};

  @Local pressedKey: string = '';
  @Local entered: boolean = false;
  private insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    setTimeout((): void => { this.entered = true; }, 50);
  }

  private topPad(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private sessions(): SessionRef[] {
    return collectSessions([this.row]);
  }

  private hostLabel(): string {
    return this.row.hostLabel.length > 0 ? this.row.hostLabel : '这台电脑';
  }

  private stateLabel(): string {
    const state = this.row.sidebarStatus.length > 0 ? this.row.sidebarStatus : this.row.status;
    if (state === 'working') {
      return '进行中';
    }
    if (state === 'waiting') {
      return '等待中';
    }
    if (state === 'permission' || state === 'blocked') {
      return '需要你处理';
    }
    if (state === 'done') {
      return '已完成';
    }
    return '空闲';
  }

  private titleOf(ref: SessionRef): string {
    if (ref.agent.conversationName.length > 0) {
      return ref.agent.conversationName;
    }
    if (ref.agent.title.length > 0) {
      return ref.agent.title;
    }
    return ref.agent.agentType.length > 0 ? ref.agent.agentType : '会话';
  }

  @Builder
  metaRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.faint'))
        .width(72)
      Text(value.length > 0 ? value : '—')
        .fontSize(12)
        .fontColor($r('app.color.ink_soft'))
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
  }

  @Builder
  sessionRow(ref: SessionRef) {
    Row({ space: 11 }) {
      StateMark({ state: ref.agent.state, diameter: 9 })
      Column({ space: 2 }) {
        Text(this.titleOf(ref))
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 5 }) {
          AgentMark({ agent: ref.agent.agentType.length > 0 ? ref.agent.agentType : ref.agent.agent, markSize: 13 })
          Text(ref.agent.state)
            .fontSize(11)
            .fontColor($r('app.color.faint'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(relativeTime(ref.agent.updatedAt))
        .fontSize(11)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .constraintSize({ minHeight: 58 })
    .padding({ left: 12, right: 12, top: 8, bottom: 8 })
    .borderRadius(16)
    .opacity(this.pressedKey === ref.agent.paneKey ? 0.7 : 1)
    .scale({
      x: this.pressedKey === ref.agent.paneKey ? PRESS_SCALE : 1,
      y: this.pressedKey === ref.agent.paneKey ? PRESS_SCALE : 1
    })
    .animation({ curve: SPRING_SOFT })
    .onClick((): void => { this.onOpenSession(ref); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedKey = ref.agent.paneKey;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedKey = '';
      }
    })
  }

  @Builder
  disabledRow(label: string) {
    Row({ space: 8 }) {
      Circle({ width: 6, height: 6 })
        .fill($r('app.color.faint'))
      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
      Text('演示模式已停用')
        .fontSize(10)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
  }

  build() {
    Stack() {
      OrcaBackdrop()
      Column() {
        Row({ space: 8 }) {
          IconButton({ icon: $r('sys.symbol.chevron_left'), label: '返回', onTap: this.onBack })
          Column({ space: 1 }) {
            Text(rowTitle(this.row))
              .fontSize(19)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.hostLabel() + ' · ' + this.row.repo)
              .fontSize(11)
              .fontColor($r('app.color.muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('演示模式')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.notice_warning'))
            .padding({ left: 9, right: 9, top: 5, bottom: 5 })
            .borderRadius(12)
            .backgroundColor($r('app.color.subtle'))
        }
        .width('100%')
        .padding({ left: 12, right: 14, top: this.topPad() + 4, bottom: 8 })
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassThin())
        .border({ width: { bottom: 1 }, color: $r('app.color.header_border') })
        .alignItems(VerticalAlign.Center)

        Scroll() {
          Column({ space: 12 }) {
            Column({ space: 9 }) {
              Text('工作区信息')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
              this.metaRow('项目', this.row.repo)
              this.metaRow('主机', this.hostLabel())
              this.metaRow('分支', rowSubtitle(this.row))
              this.metaRow('状态', this.stateLabel())
              this.metaRow('最近活动', relativeTime(this.row.lastActivityAt))
              this.metaRow('预览', this.row.preview)
            }
            .width('100%')
            .padding(18)
            .borderRadius(22)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .opacity(this.entered ? 1 : 0)
            .translate({ y: this.entered ? 0 : 12 })
            .animation({ duration: 300, curve: SPRING_SOFT })

            Column({ space: 8 }) {
              Text('会话（示例）')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
              if (this.sessions().length === 0) {
                Text('这个示例工作区没有会话')
                  .fontSize(12)
                  .fontColor($r('app.color.faint'))
                  .width('100%')
              }
              ForEach(this.sessions(), (ref: SessionRef): void => {
                this.sessionRow(ref);
              }, (ref: SessionRef): string => ref.agent.paneKey + '|' + ref.agent.state)
            }
            .width('100%')
            .padding(14)
            .borderRadius(22)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .opacity(this.entered ? 1 : 0)
            .translate({ y: this.entered ? 0 : 14 })
            .animation({ duration: 320, delay: this.entered ? 60 : 0, curve: SPRING_SOFT })

            Column({ space: 6 }) {
              Text('演示模式说明')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
              this.disabledRow('文件与文件预览')
              this.disabledRow('终端')
              this.disabledRow('源代码管理')
              Text('这些入口需要连接真实桌面端；演示模式只展示本机虚构示例，不会发起连接或读取文件。')
                .fontSize(11)
                .fontColor($r('app.color.faint'))
                .lineHeight(16)
                .width('100%')
                .margin({ top: 4 })
            }
            .width('100%')
            .padding(18)
            .borderRadius(22)
            .backgroundBlurStyle(GLASS_BLUR_THIN)
            .systemMaterial(glassThin())
            .border({ width: 1, color: $r('app.color.card_border') })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 34 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.canvas'))
  }
}