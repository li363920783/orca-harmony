import { curves } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentSession, ChatLine, ChatSnapshot, ConnectionService } from '../orca/app/ConnectionService';
import { ChatFrame, ChatMessageView, SendOutcome, sendAgentMessage, subscribeNativeChat, unsubscribeNativeChat } from '../orca/app/chatApi';
import { closeStructuredSession, StructuredEvent, StructuredItem, subscribeStructuredSession } from '../orca/app/structuredChat';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, SPRING } from '../orca/ui/Chrome';

// Imported by Index.ets (destination 'chat'). History: nativeChat.readSession one-shot fast paint;
// live tail: nativeChat.subscribe snapshot/appended frames; continue: agentSession.send with a fenced envelope.
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

function clockText(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const date = new Date(ms);
  const pad = (value: number): string => value < 10 ? '0' + value : '' + value;
  return pad(date.getHours()) + ':' + pad(date.getMinutes());
}

function roleLabel(role: string): string {
  if (role === 'user') {
    return '你';
  }
  if (role === 'assistant') {
    return 'Agent';
  }
  if (role === 'reasoning') {
    return '思考';
  }
  if (role === 'system') {
    return '系统';
  }
  return role;
}

@ComponentV2
export struct ChatPage {
  @Param session: AgentSession = new AgentSession();
  @Param service: ConnectionService = new ConnectionService();
  /** Empty for the paired desktop; `runtime:…` routes every read and send to that server. */
  @Param executionHost: string = '';
  @Event onBack: () => void = (): void => {};

  @Local messages: ChatMessageView[] = [];
  @Local statusText: string = '正在读取会话…';
  @Local errorText: string = '';
  @Local input: string = '';
  @Local sending: boolean = false;
  @Local live: boolean = false;
  private scroller: Scroller = new Scroller();
  private streamId: string = '';
  private subscriptionId: string = '';
  /** Structured sessions: write fence from the read snapshot, refreshed by live frames. */
  private fence: number = 0;
  private itemOrder: string[] = [];
  private itemViews: Map<string, ChatMessageView[]> = new Map();

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    if (this.streamId.length === 0) {
      return;
    }
    const id = this.streamId;
    this.streamId = '';
    if (!this.service.isConnected()) {
      return;
    }
    if (this.isStructured()) {
      closeStructuredSession(this.service.rpcClient(this.executionHost), this.session.sessionId, id, this.executionHost);
    } else {
      unsubscribeNativeChat(this.service.rpcClient(this.executionHost), id, this.executionHost);
    }
  }

  private isStructured(): boolean {
    return this.session.structured || this.session.state === 'structured';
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
    await this.readHistory();
    this.subscribe();
  }

  private async readHistory(): Promise<void> {
    const structured = this.isStructured();
    try {
      const snapshot: ChatSnapshot = await this.service.readChat(
        this.session.agent, this.session.sessionId, this.session.transcriptPath, structured,
        this.executionHost);
      if (structured) {
        this.fence = snapshot.fence;
        this.itemOrder = [];
        this.itemViews = new Map();
        for (let i = 0; i < snapshot.items.length; i++) {
          this.upsertItem(snapshot.items[i]);
        }
        this.rebuildMessages();
        this.statusText = this.messages.length > 0 ? '' : '暂无消息';
        this.scrollToBottom();
        return;
      }
      const lines: ChatLine[] = snapshot.lines;
      const rows: ChatMessageView[] = [];
      for (let i = 0; i < lines.length; i++) {
        const view = new ChatMessageView();
        view.id = 'history-' + i;
        view.role = lines[i].role;
        view.text = lines[i].text;
        rows.push(view);
      }
      this.messages = rows;
      this.statusText = rows.length > 0
        ? (snapshot.hasMore ? '仅显示最近 ' + rows.length + ' 条' : '')
        : (this.session.state === 'structured'
          ? '该会话由桌面端结构化托管，手机端暂无可读 transcript'
          : '暂无消息');
      this.scrollToBottom();
    } catch (err) {
      this.errorText = '读取会话失败：' + (err instanceof Error ? err.message : '未知错误');
      hilog.error(DOMAIN, TAG, 'nativeChat.readSession failed');
    }
  }

  private subscribe(): void {
    if (!this.service.isConnected()) {
      return;
    }
    const client = this.service.rpcClient(this.executionHost);
    try {
      if (this.isStructured()) {
        this.streamId = subscribeStructuredSession(client, this.session.sessionId,
          (event: StructuredEvent): void => { this.onStructuredEvent(event); }, this.executionHost);
        this.live = true;
        hilog.info(DOMAIN, TAG, 'agentSession.subscribe opened for %{public}s', this.session.sessionId);
        return;
      }
      this.subscriptionId = 'native-chat-' + Date.now() + '-' + Math.floor(Math.random() * 100000);
      this.streamId = subscribeNativeChat(client, this.session.agent, this.session.sessionId,
        this.session.transcriptPath, this.subscriptionId,
        (frame: ChatFrame): void => { this.onFrame(frame); }, this.executionHost);
      this.live = true;
      hilog.info(DOMAIN, TAG, 'nativeChat.subscribe opened %{public}s', this.subscriptionId);
    } catch (err) {
      this.live = false;
      hilog.warn(DOMAIN, TAG, 'session subscribe unavailable');
    }
  }

  /** Structured stream: snapshot/reset replace the page; batches upsert rows by itemId. */
  private onStructuredEvent(event: StructuredEvent): void {
    if (event.type === 'error') {
      this.live = false;
      this.statusText = '';
      this.errorText = '实时推送中断：' + (event.error.length > 0 ? event.error : '未知错误');
      return;
    }
    if (event.type === 'end') {
      this.live = false;
      this.statusText = '实时推送已结束';
      return;
    }
    if (event.fence > 0) {
      this.fence = event.fence;
    }
    const replacing = event.type === 'snapshot' || event.type === 'reset';
    if (replacing) {
      this.itemOrder = [];
      this.itemViews = new Map();
      this.statusText = '';
    }
    for (let i = 0; i < event.items.length; i++) {
      this.upsertItem(event.items[i]);
    }
    this.rebuildMessages();
    this.scrollToBottom();
  }

  private upsertItem(item: StructuredItem): void {
    if (!this.itemViews.has(item.id)) {
      this.itemOrder.push(item.id);
    }
    this.itemViews.set(item.id, item.views);
  }

  private rebuildMessages(): void {
    const merged: ChatMessageView[] = [];
    for (let i = 0; i < this.itemOrder.length; i++) {
      const rows = this.itemViews.get(this.itemOrder[i]);
      if (rows !== undefined) {
        merged.push(...rows);
      }
    }
    this.messages = merged;
  }

  private onFrame(frame: ChatFrame): void {
    if (frame.type === 'error') {
      this.live = false;
      this.statusText = '';
      this.errorText = '实时推送中断：' + (frame.error.length > 0 ? frame.error : '未知错误');
      return;
    }
    if (frame.type === 'end') {
      this.live = false;
      this.statusText = '实时推送已结束';
      return;
    }
    if (frame.messages.length === 0) {
      return;
    }
    if (frame.type === 'snapshot' || frame.type === 'replacement') {
      this.messages = frame.messages;
      this.statusText = frame.pending ? '会话正在准备中…' : '';
    } else {
      const merged: ChatMessageView[] = this.messages.slice();
      const known: string[] = [];
      for (let i = 0; i < merged.length; i++) {
        known.push(merged[i].id);
      }
      for (let i = 0; i < frame.messages.length; i++) {
        if (known.indexOf(frame.messages[i].id) < 0) {
          merged.push(frame.messages[i]);
        }
      }
      this.messages = merged;
      this.statusText = '';
    }
    this.scrollToBottom();
  }

  private scrollToBottom(): void {
    setTimeout((): void => {
      this.scroller.scrollEdge(Edge.Bottom);
    }, 60);
  }

  private async send(): Promise<void> {
    const text = this.input.trim();
    if (text.length === 0 || this.sending || !this.service.isConnected()) {
      return;
    }
    this.sending = true;
    this.errorText = '';
    const outcome: SendOutcome = await sendAgentMessage(this.service.rpcClient(this.executionHost),
      this.session.sessionId, text, this.fence, this.executionHost);
    this.sending = false;
    if (outcome.ok) {
      this.input = '';
      this.statusText = '已发送，等待 Agent 回复…';
      return;
    }
    this.errorText = '发送失败：' + outcome.message;
  }

  private bubbleColor(role: string): ResourceColor {
    return role === 'user' ? $r('app.color.primary_action') : $r('app.color.raised');
  }

  private bubbleText(role: string): ResourceColor {
    return role === 'user' ? $r('app.color.on_primary_action') : $r('app.color.ink');
  }

  @Builder
  messageRow(line: ChatMessageView) {
    if (line.isTool) {
      Row({ space: 8 }) {
        Text(line.role === 'tool-call' ? '⚙' : (line.role === 'tool-error' ? '⚠' : '↳'))
          .fontSize(11)
          .fontColor(line.role === 'tool-error' ? $r('app.color.danger') : $r('app.color.muted'))
        Text(line.toolName + (line.toolSummary.length > 0 ? ' · ' + line.toolSummary : ''))
          .fontSize(10)
          .fontFamily('monospace')
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(clockText(line.timeMs))
          .fontSize(9)
          .fontColor($r('app.color.faint'))
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .borderRadius(10)
      .backgroundColor($r('app.color.subtle'))
    } else {
      Row() {
        if (line.role === 'user') {
          Blank()
        }
        Column({ space: 4 }) {
          Row({ space: 6 }) {
            Text(roleLabel(line.role))
              .fontSize(10)
              .fontColor($r('app.color.faint'))
            Text(clockText(line.timeMs))
              .fontSize(9)
              .fontColor($r('app.color.faint'))
          }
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
    }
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
          .onClick((): void => { this.onBack(); })
        Column({ space: 1 }) {
          Text(this.session.title.length > 0 ? this.session.title : 'Agent 会话')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.session.agent + (this.live ? ' · 实时' : ' · 快照'))
            .fontSize(10)
            .fontColor(this.live ? $r('app.color.running') : $r('app.color.faint'))
            .width('100%')
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 62, bottom: 4 })

      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize(12)
          .fontColor($r('app.color.error_text'))
          .width('100%')
          .padding(12)
          .borderRadius(16)
          .backgroundColor($r('app.color.error_surface'))
          .margin({ left: 16, right: 16 })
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
          ForEach(this.messages, (line: ChatMessageView): void => {
            this.messageRow(line)
          }, (line: ChatMessageView): string => line.id)
          if (this.messages.length === 0 && this.errorText.length === 0) {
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

      Row({ space: 8 }) {
        TextInput({ text: $$this.input, placeholder: '继续这个会话…' })
          .layoutWeight(1)
          .height(44)
          .fontSize(13)
          .borderRadius(22)
          .onSubmit((): void => { this.send(); })
        Button(this.sending ? '…' : '发送')
          .height(44)
          .padding({ left: 18, right: 18 })
          .fontSize(13)
          .enabled(!this.sending)
          .backgroundColor($r('app.color.primary_action'))
          .fontColor($r('app.color.on_primary_action'))
          .borderRadius(22)
          .onClick((): void => { this.send(); })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 16 })
      .animation({ curve: curves.responsiveSpringMotion(0.3, 0.8) })
    }
    .width('100%')
    .height('100%')
    .animation({ curve: SPRING })
  }
}