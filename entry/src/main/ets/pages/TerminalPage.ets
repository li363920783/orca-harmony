import { curves } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from '../orca/app/ConnectionService';
import { GLASS_BLUR, glassSurface, SPRING } from '../orca/ui/Chrome';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const MAX_OUTPUT: number = 24000;

/** Strip ANSI/OSC control sequences so a raw PTY stream stays readable without xterm. */
function plainText(raw: string): string {
  let text = raw.replace(/\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)/g, '');
  text = text.replace(/\x1b\[[0-9;?]*[ -\/]*[@-~]/g, '');
  text = text.replace(/\x1b[()][A-Za-z0-9]/g, '');
  text = text.replace(/\r\n/g, '\n');
  text = text.replace(/\r/g, '\n');
  return text;
}

@ComponentV2
export struct TerminalPage {
  @Param handle: string = '';
  @Param title: string = '';
  /** Empty for the paired desktop; `runtime:…` runs the terminal on that server. */
  @Param executionHost: string = '';
  @Param service: ConnectionService = new ConnectionService();
  @Event onBack: () => void = (): void => {};

  @Local output: string = '';
  @Local input: string = '';
  @Local statusText: string = '正在连接终端…';
  @Local sending: boolean = false;

  private streamId: string = '';
  private scroller: Scroller = new Scroller();
  private closed: boolean = false;

  aboutToAppear(): void {
    this.open();
  }

  aboutToDisappear(): void {
    this.closed = true;
    if (this.streamId.length > 0) {
      this.service.closeTerminalStream(this.streamId, this.handle, this.executionHost);
      this.streamId = '';
    }
  }

  private open(): void {
    if (!this.service.isConnected() || this.handle.length === 0) {
      this.statusText = '连接已断开';
      return;
    }
    this.statusText = '已订阅终端输出';
    try {
      this.streamId = this.service.subscribeTerminal(this.handle, (text: string, snapshot: boolean): void => {
        if (this.closed) {
          return;
        }
        const clean = plainText(text);
        if (snapshot) {
          this.output = clean.length > MAX_OUTPUT ? clean.substring(clean.length - MAX_OUTPUT) : clean;
        } else {
          const merged = this.output + clean;
          this.output = merged.length > MAX_OUTPUT ? merged.substring(merged.length - MAX_OUTPUT) : merged;
        }
        setTimeout((): void => {
          this.scroller.scrollEdge(Edge.Bottom);
        }, 40);
      }, (reason: string): void => {
        if (this.closed) {
          return;
        }
        this.statusText = reason.length > 0 ? reason : '终端流已结束';
        hilog.warn(DOMAIN, TAG, 'terminal stream ended: %{public}s', reason);
      }, this.executionHost);
    } catch (err) {
      this.statusText = '订阅终端失败';
      hilog.error(DOMAIN, TAG, 'terminal.subscribe failed');
    }
  }

  private async send(text: string, enter: boolean, clearInput: boolean): Promise<void> {
    if (this.sending || !this.service.isConnected()) {
      return;
    }
    this.sending = true;
    try {
      await this.service.sendTerminal(this.handle, text, enter, this.executionHost);
      if (clearInput) {
        this.input = '';
      }
    } catch (err) {
      this.statusText = '发送失败：连接中断';
    }
    this.sending = false;
  }

  @Builder
  keyChip(label: string, payload: string, enter: boolean) {
    Button(label)
      .height(34)
      .padding({ left: 14, right: 14 })
      .fontSize(12)
      .fontColor($r('app.color.ink'))
      .backgroundColor(Color.Transparent)
      .borderRadius(17)
      .backgroundBlurStyle(GLASS_BLUR)
      .systemMaterial(glassSurface())
      .border({ width: 1, color: $r('app.color.card_border') })
      .onClick((): void => {
        this.send(payload, enter, false);
      })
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
          .backgroundBlurStyle(GLASS_BLUR)
          .border({ width: 1, color: $r('app.color.card_border') })
          .onClick((): void => {
            this.onBack();
          })
        Text(this.title.length > 0 ? this.title : '终端')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 62, bottom: 2 })

      Row({ space: 8 }) {
        Circle({ width: 8, height: 8 }).fill($r('app.color.running'))
        Text(this.statusText)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 4, bottom: 6 })

      Scroll(this.scroller) {
        Text(this.output.length > 0 ? this.output : '等待终端输出…')
          .fontSize(11)
          .fontFamily('monospace')
          .fontColor($r('app.color.ink_soft'))
          .lineHeight(15)
          .width('100%')
          .textAlign(TextAlign.Start)
          .padding(14)
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.None)
      .borderRadius(18)
      .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THICK)
      .systemMaterial(glassSurface())
      .border({ width: 1, color: $r('app.color.card_border') })
      .margin({ left: 14, right: 14 })

      Row({ space: 8 }) {
        this.keyChip('Tab', '\t', false)
        this.keyChip('Esc', '\x1b', false)
        this.keyChip('↑', '\x1b[A', false)
        this.keyChip('↓', '\x1b[B', false)
        this.keyChip('Ctrl-C', '\x03', false)
        this.keyChip('Enter', '', true)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10 })
      .justifyContent(FlexAlign.SpaceBetween)

      Row({ space: 8 }) {
        TextInput({ text: $$this.input, placeholder: '发送命令到该终端' })
          .layoutWeight(1)
          .height(44)
          .fontSize(13)
          .borderRadius(22)
          .onSubmit((): void => {
            this.send(this.input, true, true);
          })
        Button('发送')
          .height(44)
          .padding({ left: 18, right: 18 })
          .fontSize(13)
          .enabled(!this.sending)
          .backgroundColor($r('app.color.primary_action'))
          .fontColor($r('app.color.on_primary_action'))
          .borderRadius(22)
          .onClick((): void => {
            this.send(this.input, true, true);
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 14 })
      .animation({ curve: curves.responsiveSpringMotion(0.3, 0.8) })
    }
    .width('100%')
    .height('100%')
    .animation({ curve: SPRING })
  }
}