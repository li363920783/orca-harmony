import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentSession, ChatLine, ChatSnapshot, ConnectionService } from '../orca/app/ConnectionService';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface } from '../orca/ui/Chrome';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

@ComponentV2
export struct ChatPage {
  @Param session: AgentSession = new AgentSession();
  @Param service: ConnectionService = new ConnectionService();
  @Event onBack: () => void = (): void => {};

  @Local lines: ChatLine[] = [];
  @Local statusText: string = '正在读取会话…';
  @Local errorText: string = '';

  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.load();
  }

  private async load(): Promise<void> {
    if (!this.service.isConnected()) {
      this.statusText = '';
      this.errorText = '连接已断开';
      return;
    }
    if (this.session.sessionId.length === 0) {
      this.statusText = '';
      this.errorText = '该会话没有可读取的 transcript';
      return;
    }
    this.statusText = '正在读取会话…';
    this.errorText = '';
    try {
      const snapshot: ChatSnapshot = await this.service.readChat(
        this.session.agent, this.session.sessionId, this.session.transcriptPath);
      this.lines = snapshot.lines;
      this.statusText = snapshot.lines.length > 0
        ? (snapshot.hasMore ? '仅显示最近 ' + snapshot.lines.length + ' 条' : '')
        : (this.session.state === 'structured'
          ? '该会话由桌面端结构化托管，手机端暂无可读 transcript'
          : '暂无消息');
      setTimeout((): void => {
        this.scroller.scrollEdge(Edge.Bottom);
      }, 60);
    } catch (err) {
      this.errorText = '读取会话失败：' + (err instanceof Error ? err.message : '未知错误');
      hilog.error(DOMAIN, TAG, 'nativeChat.readSession failed');
    }
  }

  private bubbleColor(role: string): ResourceColor {
    return role === 'user' ? $r('app.color.primary_action') : $r('app.color.raised');
  }

  private bubbleText(role: string): ResourceColor {
    return role === 'user' ? $r('app.color.on_primary_action') : $r('app.color.ink');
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
        Text(this.session.title.length > 0 ? this.session.title : 'Agent 会话')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 62, bottom: 4 })

      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize(13)
          .fontColor($r('app.color.error_text'))
          .width('100%')
          .padding(14)
          .borderRadius(16)
          .backgroundColor($r('app.color.error_surface'))
          .margin({ left: 16, right: 16 })
        Button('重试')
          .height(40)
          .margin({ top: 12 })
          .onClick((): void => { this.load(); })
      }

      Scroll(this.scroller) {
        Column({ space: 10 }) {
          if (this.statusText.length > 0) {
            Text(this.statusText)
              .fontSize(11)
              .fontColor($r('app.color.faint'))
              .width('100%')
              .textAlign(TextAlign.Center)
          }
          ForEach(this.lines, (line: ChatLine, index: number): void => {
            Row() {
              if (line.role === 'user') {
                Blank()
              }
              Column({ space: 4 }) {
                Text(line.role === 'user' ? '你' : (line.role === 'assistant' ? 'Agent' : line.role))
                  .fontSize(10)
                  .fontColor($r('app.color.faint'))
                  .width('100%')
                Text(line.text)
                  .fontSize(14)
                  .fontColor(this.bubbleText(line.role))
                  .lineHeight(21)
                  .width('100%')
                  .textAlign(TextAlign.Start)
              }
              .alignItems(HorizontalAlign.Start)
              .padding(12)
              .constraintSize({ maxWidth: '84%' })
              .borderRadius(18)
              .backgroundColor(this.bubbleColor(line.role))
              .backgroundBlurStyle(line.role === 'user' ? BlurStyle.NONE : GLASS_BLUR_THIN)
              .systemMaterial(line.role === 'user' ? undefined : glassSurface())
              .border({ width: line.role === 'user' ? 0 : 1, color: $r('app.color.card_border') })
              if (line.role !== 'user') {
                Blank()
              }
            }
            .width('100%')
          }, (line: ChatLine, index: number): string => line.role + ':' + index + ':' + line.text.length)
          if (this.lines.length === 0 && this.errorText.length === 0) {
            LoadingProgress().width(28).height(28).color($r('app.color.muted')).margin({ top: 40 })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6, bottom: 20 })
      }
      .layoutWeight(1)
      .width('100%')
      .margin({ left: 12, right: 12, bottom: 8 })
      .borderRadius(24)
      .backgroundBlurStyle(GLASS_BLUR)
      .systemMaterial(glassSurface())
      .border({ width: 1, color: $r('app.color.card_border') })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
  }
}