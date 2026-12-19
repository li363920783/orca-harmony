import { curves, KeyboardAvoidMode } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from '../orca/app/ConnectionService';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, SPRING } from '../orca/ui/Chrome';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const MAX_OUTPUT: number = 60000;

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
  @Local disconnected: boolean = false;
  @Local ctrlArmed: boolean = false;
  @Local atBottom: boolean = true;
  @Local private insets: WindowInsets = windowInsets();

  private streamId: string = '';
  private scroller: Scroller = new Scroller();
  private closed: boolean = false;
  private restoredListener: () => void = (): void => {};
  private dropListener: () => void = (): void => {};

  aboutToAppear(): void {
    try {
      this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    } catch (err) {
      // Older runtimes keep the default avoid mode.
    }
    this.restoredListener = (): void => { this.onRestored(); };
    this.service.onRestored(this.restoredListener);
    this.dropListener = (): void => { this.onConnectionDrop(); };
    this.service.onConnectionDrop(this.dropListener);
    this.open();
  }

  aboutToDisappear(): void {
    this.closed = true;
    this.service.offRestored(this.restoredListener);
    this.service.offConnectionDrop(this.dropListener);
    if (this.streamId.length > 0) {
      this.service.closeTerminalStream(this.streamId, this.handle, this.executionHost);
      this.streamId = '';
    }
  }

  /** A socket drop clears the stream map silently, so reflect the loss before the restore replay. */
  private onConnectionDrop(): void {
    if (this.closed || this.streamId.length === 0 || this.disconnected) {
      return;
    }
    if (this.service.isTerminalStreamActive(this.streamId, this.executionHost)) {
      return;
    }
    this.disconnected = true;
    this.statusText = '连接中断，恢复后会自动重连';
  }

  private onRestored(): void {
    if (this.closed || !this.service.isConnected() || this.handle.length === 0) {
      return;
    }
    // A socket drop clears the stream map without firing the end callback, so only skip
    // when this exact subscription is still registered on the live client (restore can fire twice).
    if (this.service.isTerminalStreamActive(this.streamId, this.executionHost)) {
      return;
    }
    this.reconnect();
  }

  private topPad(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private bottomPad(): number {
    return this.getUIContext().px2vp(this.insets.bottom);
  }

  private open(): void {
    if (!this.service.isConnected() || this.handle.length === 0) {
      this.statusText = '连接已断开';
      this.disconnected = true;
      return;
    }
    this.disconnected = false;
    this.statusText = '已订阅终端输出';
    try {
      this.streamId = this.service.subscribeTerminal(this.handle, (text: string, snapshot: boolean): void => {
        if (this.closed) {
          return;
        }
        const clean = plainText(text);
        if (snapshot) {
          this.output = clean.length > MAX_OUTPUT ? clean.substring(clean.length - MAX_OUTPUT) : clean;
          this.atBottom = true;
        } else {
          const merged = this.output + clean;
          this.output = merged.length > MAX_OUTPUT ? merged.substring(merged.length - MAX_OUTPUT) : merged;
        }
        if (this.atBottom) {
          setTimeout((): void => {
            this.scroller.scrollEdge(Edge.Bottom);
          }, 40);
        }
      }, (reason: string): void => {
        if (this.closed) {
          return;
        }
        this.disconnected = true;
        this.statusText = reason.length > 0 ? reason : '终端流已结束';
        hilog.warn(DOMAIN, TAG, 'terminal stream ended: %{public}s', reason);
      }, this.executionHost);
    } catch (err) {
      this.disconnected = true;
      this.statusText = '订阅终端失败';
      hilog.error(DOMAIN, TAG, 'terminal.subscribe failed');
    }
  }

  private reconnect(): void {
    if (this.streamId.length > 0) {
      this.service.closeTerminalStream(this.streamId, this.handle, this.executionHost);
      this.streamId = '';
    }
    this.open();
  }

  private ctrlPayload(text: string): string {
    if (!this.ctrlArmed || text.length === 0) {
      return text;
    }
    const head = text.charAt(0).toUpperCase().charCodeAt(0) & 0x1f;
    return String.fromCharCode(head) + text.substring(1);
  }

  private async send(text: string, enter: boolean, clearInput: boolean): Promise<void> {
    if (this.sending) {
      return;
    }
    if (!this.service.isConnected()) {
      this.disconnected = true;
      this.statusText = '连接中断，恢复后会自动重连';
      return;
    }
    this.sending = true;
    try {
      await this.service.sendTerminal(this.handle, this.ctrlPayload(text), enter, this.executionHost);
      this.ctrlArmed = false;
      if (clearInput) {
        this.input = '';
      }
    } catch (err) {
      this.disconnected = true;
      this.statusText = '发送失败：连接中断';
    }
    this.sending = false;
  }

  private pressKey(label: string, payload: string, enter: boolean): void {
    this.send(payload, enter, false);
  }

  @Builder
  keyChip(label: string, payload: string, enter: boolean) {
    Text(label)
      .fontSize(12)
      .fontColor($r('app.color.ink_soft'))
      .height(34)
      .padding({ left: 13, right: 13 })
      .borderRadius(17)
      .textAlign(TextAlign.Center)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassSurface())
      .border({ width: 1, color: $r('app.color.card_border') })
      .onClick((): void => { this.pressKey(label, payload, enter); })
  }

  @Builder
  ctrlChip() {
    Text('Ctrl')
      .fontSize(12)
      .fontColor(this.ctrlArmed ? $r('app.color.on_primary_action') : $r('app.color.ink_soft'))
      .height(34)
      .padding({ left: 13, right: 13 })
      .borderRadius(17)
      .textAlign(TextAlign.Center)
      .backgroundColor(this.ctrlArmed ? $r('app.color.primary_action') : Color.Transparent)
      .backgroundBlurStyle(this.ctrlArmed ? BlurStyle.NONE : GLASS_BLUR_THIN)
      .systemMaterial(glassSurface())
      .border({ width: this.ctrlArmed ? 0 : 1, color: $r('app.color.card_border') })
      .onClick((): void => { this.ctrlArmed = !this.ctrlArmed; })
  }

  @Builder
  header() {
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
      Column({ space: 1 }) {
        Text(this.title.length > 0 ? this.title : '终端')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          Circle({ width: 7, height: 7 })
            .fill(this.disconnected ? $r('app.color.danger') : $r('app.color.running'))
          Text(this.statusText)
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: this.topPad() + 6, bottom: 4 })
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassThin())
    .border({ width: { bottom: 1 }, color: $r('app.color.header_border') })
  }

  @Builder
  disconnectBanner() {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text('终端已断开')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.error_text'))
        Text(this.service.isConnected() ? '可重新订阅这个终端' : '连接中断，恢复后会自动重连这个终端')
          .fontSize(10)
          .fontColor($r('app.color.muted'))
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.service.isConnected()) {
        Button('重连')
          .height(30)
          .padding({ left: 12, right: 12 })
          .fontSize(11)
          .backgroundColor($r('app.color.primary_action'))
          .fontColor($r('app.color.on_primary_action'))
          .borderRadius(15)
          .onClick((): void => { this.reconnect(); })
      }
    }
    .width('100%')
    .padding(10)
    .borderRadius(14)
    .backgroundColor($r('app.color.error_surface'))
    .border({ width: 1, color: $r('app.color.error_border') })
    .margin({ left: 14, right: 14, top: 2, bottom: 4 })
  }

  @Builder
  outputArea() {
    Stack({ alignContent: Alignment.BottomEnd }) {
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
      .align(Alignment.Top)
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.None)
      .onReachEnd((): void => { this.atBottom = true; })
      .onScroll((): void => { this.atBottom = false; })

      if (!this.atBottom) {
        Text('↓ 回到底部')
          .fontSize(11)
          .fontColor($r('app.color.ink_soft'))
          .height(34)
          .padding({ left: 12, right: 12 })
          .borderRadius(17)
          .backgroundColor($r('app.color.raised'))
          .backgroundBlurStyle(GLASS_BLUR)
          .border({ width: 1, color: $r('app.color.card_border') })
          .margin({ right: 12, bottom: 12 })
          .onClick((): void => {
            this.atBottom = true;
            this.scroller.scrollEdge(Edge.Bottom);
          })
      }
    }
    .layoutWeight(1)
    .width('100%')
    .borderRadius(18)
    .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THICK)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .margin({ left: 14, right: 14 })
    .clip(true)
  }

  @Builder
  keyBar() {
    Scroll() {
      Row({ space: 7 }) {
        this.ctrlChip()
        this.keyChip('Esc', '\x1b', false)
        this.keyChip('Tab', '\t', false)
        this.keyChip('←', '\x1b[D', false)
        this.keyChip('→', '\x1b[C', false)
        this.keyChip('↑', '\x1b[A', false)
        this.keyChip('↓', '\x1b[B', false)
      }
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
  }

  build() {
    Column() {
      this.header()
      if (this.disconnected) {
        this.disconnectBanner()
      }
      this.outputArea()
      Text(this.ctrlArmed ? 'Ctrl 已按下 · 下一个键转换为控制字符' : '')
        .fontSize(10)
        .fontColor($r('app.color.notice_warning'))
        .width('100%')
        .maxLines(1)
        .padding({ left: 20, right: 20, top: 4 })
        .height(16)
        .visibility(this.ctrlArmed ? Visibility.Visible : Visibility.Hidden)
      this.keyBar()

      Column({ space: 6 }) {
        TextArea({ text: $$this.input, placeholder: '输入命令，可多行' })
          .height(76)
          .fontSize(12)
          .fontFamily('monospace')
          .borderRadius(14)
          .backgroundColor(Color.Transparent)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .border({ width: 1, color: $r('app.color.card_border') })
        Row({ space: 8 }) {
          Text(this.sending ? '发送中…' : '按钮发送并向终端追加回车')
            .fontSize(10)
            .fontColor($r('app.color.faint'))
            .layoutWeight(1)
            .maxLines(1)
          Button(this.sending ? '发送中…' : '发送')
            .height(40)
            .padding({ left: 18, right: 18 })
            .fontSize(13)
            .enabled(!this.sending)
            .backgroundColor($r('app.color.primary_action'))
            .fontColor($r('app.color.on_primary_action'))
            .borderRadius(20)
            .onClick((): void => {
              this.send(this.input, true, true);
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 6, bottom: 14 + this.bottomPad() })
      .animation({ curve: curves.responsiveSpringMotion(0.3, 0.8) })
    }
    .width('100%')
    .height('100%')
    .animation({ curve: SPRING })
  }
}