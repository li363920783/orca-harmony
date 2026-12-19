/**
 * Local-only sample conversation for demo mode. It holds no ConnectionService and never issues
 * an RPC: messages, the approval card and the composer all resolve on-device.
 */
import { promptAction } from '@kit.ArkUI';
import { AgentSession } from '../orca/app/WorkspaceModels';
import { buildDemoChatThread, DemoApproval, DemoChatMessage } from '../orca/app/demoData';
import { Haptics } from '../orca/platform/Haptics';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import {
  GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, PRESS_SCALE, SPRING_SOFT, OrcaBackdrop
} from '../orca/ui/Chrome';
import { IconButton } from '../orca/ui/HomeHeader';
import { AgentMark } from '../orca/ui/AgentMark';
import { StateMark } from '../orca/ui/StatusDot';

@ComponentV2
export struct DemoChatPage {
  @Param session: AgentSession = new AgentSession();
  @Param project: string = '';
  @Event onBack: () => void = (): void => {};

  @Local messages: DemoChatMessage[] = [];
  @Local input: string = '';
  @Local sending: boolean = false;
  @Local approvalState: string = '';
  @Local approvalFeedback: string = '';
  @Local sendPressed: boolean = false;
  @Local allowPressed: boolean = false;
  @Local denyPressed: boolean = false;
  @Local expandedNote: number = -1;
  private approval: DemoApproval = new DemoApproval();
  private insets: WindowInsets = windowInsets();
  private replyTimer: number = -1;

  aboutToAppear(): void {
    const thread = buildDemoChatThread(this.session);
    this.messages = thread.messages.slice();
    this.approval = thread.approval;
  }

  aboutToDisappear(): void {
    if (this.replyTimer !== -1) {
      clearTimeout(this.replyTimer);
      this.replyTimer = -1;
    }
  }

  private topPad(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private bottomPad(): number {
    return this.getUIContext().px2vp(this.insets.bottom) + 10;
  }

  private agentLabel(): string {
    const agent: string = this.session.agent.length > 0 ? this.session.agent : this.session.agentType;
    return agent.length > 0 ? agent : 'Agent';
  }

  private title(): string {
    if (this.session.conversationName.length > 0) {
      return this.session.conversationName;
    }
    if (this.session.title.length > 0) {
      return this.session.title;
    }
    return '示例会话';
  }

  private stateLabel(): string {
    const state = this.session.state;
    if (state === 'working') {
      return '工作中';
    }
    if (state === 'waiting') {
      return '等待中';
    }
    if (state === 'permission' || state === 'blocked') {
      return '需要你';
    }
    if (state === 'done') {
      return '已完成';
    }
    return '空闲';
  }

  private subtitle(): string {
    const parts: string[] = [];
    if (this.project.length > 0) {
      parts.push(this.project);
    }
    parts.push(this.agentLabel());
    parts.push(this.stateLabel());
    return parts.join(' · ');
  }

  private send(): void {
    const text: string = this.input.trim();
    if (text.length === 0 || this.sending) {
      return;
    }
    Haptics.soft();
    const outgoing = new DemoChatMessage();
    outgoing.role = 'user';
    outgoing.kind = 'text';
    outgoing.text = text;
    const next = this.messages.slice();
    next.push(outgoing);
    this.messages = next;
    this.input = '';
    this.sending = true;
    if (this.replyTimer !== -1) {
      clearTimeout(this.replyTimer);
    }
    this.replyTimer = setTimeout((): void => {
      this.replyTimer = -1;
      const reply = new DemoChatMessage();
      reply.role = 'assistant';
      reply.kind = 'text';
      reply.text = '（演示回复）收到，这条消息只在手机本地显示，没有发送到电脑。';
      const after = this.messages.slice();
      after.push(reply);
      this.messages = after;
      this.sending = false;
    }, 650);
  }

  private answer(decision: string): void {
    if (this.approvalState.length > 0) {
      return;
    }
    Haptics.soft();
    this.approvalState = decision;
    this.approvalFeedback = decision === 'allow'
      ? '演示反馈：已同意，Agent 会继续执行（仅在本机演示，未联网）。'
      : '演示反馈：已拒绝，Agent 会换一种做法（仅在本机演示，未联网）。';
  }

  @Builder
  messageRow(item: DemoChatMessage, index: number) {
    if (item.kind === 'note') {
      Column({ space: 0 }) {
        Row({ space: 8 }) {
          Stack() {
            SymbolGlyph($r('sys.symbol.gearshape'))
              .fontSize(12)
              .fontColor([$r('app.color.muted')])
          }
          .width(20)
          .height(24)
          .alignContent(Alignment.Center)
          Text(item.text)
            .fontSize(13)
            .fontColor($r('app.color.ink_soft'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          SymbolGlyph($r('sys.symbol.chevron_right'))
            .fontSize(12)
            .fontColor([$r('app.color.faint')])
            .rotate({ angle: this.expandedNote === index ? 90 : 0 })
        }
        .width('100%')
        .constraintSize({ minHeight: 32 })
        .padding({ left: 4, right: 4, top: 4, bottom: 4 })
        .alignItems(VerticalAlign.Center)
        .onClick((): void => {
          this.expandedNote = this.expandedNote === index ? -1 : index;
        })

        if (this.expandedNote === index && item.detail.length > 0) {
          Text(item.detail)
            .fontSize(12)
            .lineHeight(18)
            .fontFamily('monospace')
            .fontColor($r('app.color.ink_soft'))
            .width('100%')
            .padding(10)
            .borderRadius(10)
            .backgroundColor($r('app.color.subtle'))
            .margin({ top: 4 })
        }
      }
      .width('100%')
    } else if (item.role === 'user') {
      Row() {
        Text(item.text)
          .fontSize(14)
          .lineHeight(20)
          .fontColor($r('app.color.on_primary_action'))
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .borderRadius(18)
          .backgroundColor($r('app.color.primary_action'))
          .constraintSize({ maxWidth: 280 })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
    } else {
      Row({ space: 9 }) {
        AgentMark({ agent: this.agentLabel(), markSize: 18 })
        Text(item.text)
          .fontSize(14)
          .lineHeight(20)
          .fontColor($r('app.color.ink'))
          .padding({ left: 13, right: 13, top: 10, bottom: 10 })
          .borderRadius(18)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .systemMaterial(glassThin())
          .border({ width: 1, color: $r('app.color.card_border') })
          .constraintSize({ maxWidth: 280 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    }
  }

  @Builder
  approvalCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        StateMark({ state: 'permission', diameter: 9 })
        Text(this.approval.title)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
        Text('演示审批')
          .fontSize(10)
          .fontColor($r('app.color.notice_warning'))
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(8)
          .backgroundColor($r('app.color.subtle'))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text('Agent 想运行下面这条命令：')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')

      Text(this.approval.detail)
        .fontSize(12)
        .fontFamily('monospace')
        .fontColor($r('app.color.ink_soft'))
        .width('100%')
        .padding(10)
        .borderRadius(10)
        .backgroundColor($r('app.color.subtle'))

      if (this.approvalState.length === 0) {
        Text(this.approval.hint)
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .lineHeight(16)
          .width('100%')

        Row({ space: 10 }) {
          Button('拒绝')
            .layoutWeight(1)
            .height(42)
            .fontSize(13)
            .fontColor($r('app.color.danger'))
            .backgroundColor(Color.Transparent)
            .border({ width: 1, color: $r('app.color.danger') })
            .borderRadius(21)
            .scale({ x: this.denyPressed ? PRESS_SCALE : 1, y: this.denyPressed ? PRESS_SCALE : 1 })
            .animation({ curve: SPRING_SOFT })
            .onTouch((event: TouchEvent): void => {
              if (event.type === TouchType.Down) {
                this.denyPressed = true;
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.denyPressed = false;
              }
            })
            .onClick((): void => { this.answer('deny'); })

          Button('同意')
            .layoutWeight(1)
            .height(42)
            .fontSize(13)
            .fontColor($r('app.color.on_primary_action'))
            .backgroundColor($r('app.color.primary_action'))
            .borderRadius(21)
            .scale({ x: this.allowPressed ? PRESS_SCALE : 1, y: this.allowPressed ? PRESS_SCALE : 1 })
            .animation({ curve: SPRING_SOFT })
            .onTouch((event: TouchEvent): void => {
              if (event.type === TouchType.Down) {
                this.allowPressed = true;
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.allowPressed = false;
              }
            })
            .onClick((): void => { this.answer('allow'); })
        }
        .width('100%')
      } else {
        Row({ space: 8 }) {
          Circle({ width: 8, height: 8 })
            .fill(this.approvalState === 'allow' ? $r('app.color.notice_success') : $r('app.color.danger'))
          Text(this.approvalState === 'allow' ? '你已同意' : '你已拒绝')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.approvalState === 'allow'
              ? $r('app.color.notice_success') : $r('app.color.danger'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text(this.approvalFeedback)
          .fontSize(12)
          .fontColor($r('app.color.ink_soft'))
          .lineHeight(18)
          .width('100%')
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(20)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 18, color: $r('app.color.shadow'), offsetY: 8 })
  }

  build() {
    Stack() {
      OrcaBackdrop()
      Column() {
        Row({ space: 8 }) {
          IconButton({ icon: $r('sys.symbol.chevron_left'), label: '返回', onTap: this.onBack })
          Column({ space: 1 }) {
            Text(this.title())
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.subtitle())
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
            Row({ space: 6 }) {
              Circle({ width: 8, height: 8 })
                .fill($r('app.color.active_dot'))
              Text('示例对话 · 内容虚构，不会发送给任何电脑')
                .fontSize(11)
                .fontColor($r('app.color.muted'))
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 8, bottom: 8 })
            .borderRadius(12)
            .backgroundColor($r('app.color.subtle'))

            ForEach(this.messages, (item: DemoChatMessage, index: number): void => {
              this.messageRow(item, index);
            }, (item: DemoChatMessage, index: number): string => 'm' + index + '|' + item.role + '|'
              + item.text + '|' + this.expandedNote)

            this.approvalCard()
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 10, bottom: 18 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)

        Row({ space: 8 }) {
          Stack() {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(18)
              .fontColor([$r('app.color.ink_soft')])
          }
          .width(40)
          .height(40)
          .borderRadius(20)
          .backgroundColor($r('app.color.subtle'))
          .alignContent(Alignment.Center)
          .onClick((): void => {
            promptAction.showToast({ message: '演示模式不支持添加附件' });
          })
          TextInput({ text: this.input, placeholder: '输入演示消息（仅本地显示）' })
            .layoutWeight(1)
            .height(44)
            .fontSize(13)
            .borderRadius(22)
            .backgroundColor($r('app.color.subtle'))
            .padding({ left: 16, right: 16 })
            .onChange((value: string): void => {
              this.input = value;
            })
          if (this.input.trim().length === 0 && !this.sending) {
            Stack() {
              SymbolGlyph($r('sys.symbol.mic'))
                .fontSize(18)
                .fontColor([$r('app.color.ink_soft')])
            }
            .width(40)
            .height(40)
            .borderRadius(20)
            .backgroundColor($r('app.color.subtle'))
            .alignContent(Alignment.Center)
            .onClick((): void => {
              promptAction.showToast({ message: '语音输入暂不支持' });
            })
          }
          if (this.input.trim().length > 0 || this.sending) {
            Button(this.sending ? '…' : '发送')
              .height(40)
              .fontSize(13)
              .enabled(this.input.trim().length > 0 && !this.sending)
              .fontColor($r('app.color.on_primary_action'))
              .backgroundColor($r('app.color.primary_action'))
              .borderRadius(20)
              .scale({ x: this.sendPressed ? PRESS_SCALE : 1, y: this.sendPressed ? PRESS_SCALE : 1 })
              .animation({ curve: SPRING_SOFT })
              .onTouch((event: TouchEvent): void => {
                if (event.type === TouchType.Down) {
                  this.sendPressed = true;
                } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                  this.sendPressed = false;
                }
              })
              .onClick((): void => { this.send(); })
          }
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 8, bottom: this.bottomPad() })
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassThin())
        .border({ width: { top: 1 }, color: $r('app.color.header_border') })
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.canvas'))
  }
}