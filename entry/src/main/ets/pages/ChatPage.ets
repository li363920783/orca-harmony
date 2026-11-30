import { curves, LengthMetrics } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentSession, ChatLine, ChatSnapshot, ConnectionService } from '../orca/app/ConnectionService';
import { ChatFrame, ChatMessageView, SendOutcome, sendAgentMessage, subscribeNativeChat, unsubscribeNativeChat } from '../orca/app/chatApi';
import {
  ApprovalOption, cancelSession, closeStructuredSession, respondToApproval, StructuredEvent,
  StructuredItem, subscribeStructuredSession
} from '../orca/app/structuredChat';
import {
  answerWorkerApproval, closeWorkerApprovals, DECISION_ALLOW, DECISION_DENY,
  subscribeWorkerApprovals, WorkerApprovalInfo, workerApprovalParty
} from '../orca/app/approvalApi';
import { Haptics } from '../orca/platform/Haptics';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin } from '../orca/ui/Chrome';
import { IconButton } from '../orca/ui/HomeHeader';
import { stateColor } from '../orca/ui/StatusDot';
import { AgentRow, ReasoningRow, SystemRow, ToolGroupRow, ToolRow, UserRow } from './chat/ChatRows';
import {
  prepareChatRows,
  previewLine,
  ROW_GAP,
  rowKey,
  sameMessageText,
  stateLabel,
  TOOL_GROUP_ROLE
} from './chat/ChatTheme';

// Imported by Index.ets (destination 'chat'). History: nativeChat.readSession one-shot fast paint;
// live tail: nativeChat.subscribe snapshot/appended frames; continue: agentSession.send with a fenced envelope.
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const BANNER_RETRY: string = '重试';
const FADE_STOPS: Array<[ResourceColor, number]> = [
  [Color.Transparent, 0.0], [$r('app.color.canvas'), 1.0]
];

@ComponentV2
export struct ChatPage {
  @Param session: AgentSession = new AgentSession();
  @Param service: ConnectionService = new ConnectionService();
  /** Empty for the paired desktop; `runtime:…` routes every read and send to that server. */
  @Param executionHost: string = '';
  @Event onBack: () => void = (): void => {};

  @Local messages: ChatMessageView[] = [];
  /** Optimistic sends not yet echoed by the host; rendered after server rows. */
  @Local pending: ChatMessageView[] = [];
  @Local statusText: string = '';
  @Local errorText: string = '';
  @Local sendError: string = '';
  @Local input: string = '';
  @Local sending: boolean = false;
  @Local live: boolean = false;
  @Local loading: boolean = true;
  @Local refreshing: boolean = false;
  /** The coordinator's open worker prompts, oldest first; the card answers the first. */
  @Local workerApprovals: WorkerApprovalInfo[] = [];
  @Local approvalBusy: boolean = false;
  @Local approvalError: string = '';
  @Local approvalExpanded: boolean = false;
  /** This chat's own agent waiting on a permission prompt, with the answers it offers. */
  @Local structuredApprovalTitle: string = '';
  @Local structuredApprovalDetail: string = '';
  @Local structuredApprovalMuted: string = '';
  @Local structuredApprovalItemId: string = '';
  @Local structuredApprovalRevision: number = 0;
  @Local structuredApprovalOptions: ApprovalOption[] = [];
  @Local structuredBusy: boolean = false;
  @Local structuredError: string = '';
  @Local stopping: boolean = false;
  @Local private insets: WindowInsets = windowInsets();

  private scroller: Scroller = new Scroller();
  private streamId: string = '';
  private subscriptionId: string = '';
  private approvalStreamId: string = '';
  /** Structured sessions: write fence from the read snapshot, refreshed by live frames. */
  private fence: number = 0;
  private itemOrder: string[] = [];
  private items: Map<string, StructuredItem> = new Map();

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    this.closeStream();
    this.closeApprovals();
  }

  private isStructured(): boolean {
    return this.session.structured || this.session.state === 'structured';
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private bottomInset(): number {
    return this.getUIContext().px2vp(this.insets.bottom);
  }

  private agentLabel(): string {
    const agent = this.session.agent.length > 0 ? this.session.agent : this.session.agentType;
    return agent.length > 0 ? agent : 'Agent';
  }

  private title(): string {
    if (this.session.title.length > 0) {
      return this.session.title;
    }
    if (this.session.conversationName.length > 0) {
      return this.session.conversationName;
    }
    return 'Agent 会话';
  }

  private subtitle(): string {
    const host = this.executionHost.length > 0 ? ' · 服务器' : '';
    return this.agentLabel() + ' · ' + (this.live ? '实时' : '快照') + ' · '
      + stateLabel(this.session.state) + host;
  }

  private headerDot(): string {
    if (!this.live && !this.loading) {
      return '#AAA8A2';
    }
    return stateColor(this.session.state);
  }

  private connected(): boolean {
    return this.service.isConnected();
  }

  private canType(): boolean {
    return this.connected() && this.session.sessionId.length > 0;
  }

  private canSend(): boolean {
    return this.input.trim().length > 0 && !this.sending && this.canType();
  }

  private placeholder(): string {
    if (!this.connected()) {
      return '连接已断开';
    }
    if (this.session.sessionId.length === 0) {
      return '该会话不可发送';
    }
    if (this.sending) {
      return '等待 Agent 回应…';
    }
    return '继续这个会话…';
  }

  private closeStream(): void {
    this.live = false;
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

  private async load(): Promise<void> {
    this.loading = true;
    if (!this.service.isConnected()) {
      this.errorText = '连接已断开，无法读取这个会话';
      this.loading = false;
      return;
    }
    if (this.session.sessionId.length === 0) {
      this.errorText = '该会话没有可读取的 transcript';
      this.loading = false;
      return;
    }
    await this.readHistory();
    this.subscribe();
    this.subscribeApprovals();
    this.loading = false;
  }

  private async refresh(): Promise<void> {
    if (this.refreshing) {
      return;
    }
    this.refreshing = true;
    this.closeStream();
    this.closeApprovals();
    this.errorText = '';
    this.sendError = '';
    this.statusText = '正在刷新…';
    this.loading = true;
    await this.readHistory();
    this.subscribe();
    this.subscribeApprovals();
    this.loading = false;
    this.refreshing = false;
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
        this.items = new Map();
        for (let i = 0; i < snapshot.items.length; i++) {
          this.upsertItem(snapshot.items[i]);
        }
        this.rebuildMessages();
        this.absorbEchoes(this.messages);
        this.statusText = '';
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
      this.absorbEchoes(rows);
      this.statusText = rows.length > 0
        ? (snapshot.hasMore ? '仅显示最近 ' + rows.length + ' 条' : '')
        : '';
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

  /** This chat's address for the host's worker-approval stream; empty for rows without one. */
  private approvalsParty(): string {
    const id = this.session.orcaSessionId.length > 0
      ? this.session.orcaSessionId : this.session.sessionId;
    return workerApprovalParty(id);
  }

  /**
   * Worker prompts live on the host that runs them. A refusal or an older host ends the
   * stream; the structured card below still names a prompt this client cannot answer.
   */
  private subscribeApprovals(): void {
    const party = this.approvalsParty();
    if (party.length === 0 || !this.service.isConnected()) {
      return;
    }
    try {
      const client = this.service.rpcClient(this.executionHost);
      this.approvalStreamId = subscribeWorkerApprovals(client, party,
        (open: WorkerApprovalInfo[]): void => {
          this.workerApprovals = open;
        },
        (message: string): void => {
          this.approvalStreamId = '';
          this.workerApprovals = [];
          hilog.info(DOMAIN, TAG, 'worker approvals stream closed: %{public}s', message);
        }, this.executionHost);
      hilog.info(DOMAIN, TAG, 'workerApprovals.subscribe opened for %{public}s', party);
    } catch (err) {
      this.approvalStreamId = '';
      hilog.warn(DOMAIN, TAG, 'worker approvals subscribe unavailable');
    }
  }

  private closeApprovals(): void {
    this.workerApprovals = [];
    this.approvalError = '';
    if (this.approvalStreamId.length === 0) {
      return;
    }
    const id = this.approvalStreamId;
    this.approvalStreamId = '';
    if (!this.service.isConnected()) {
      return;
    }
    closeWorkerApprovals(this.service.rpcClient(this.executionHost), id, this.executionHost);
  }

  private allows(approval: WorkerApprovalInfo, decision: string): boolean {
    return approval.allowedActions.indexOf(decision) >= 0;
  }

  private approvalMeta(approval: WorkerApprovalInfo): string {
    const parts: string[] = [];
    if (approval.workerLabel.length > 0) {
      parts.push(approval.workerLabel);
    } else if (approval.workerHandle.length > 0) {
      parts.push(approval.workerHandle);
    }
    if (approval.tool.length > 0) {
      parts.push(approval.tool);
    }
    return parts.join(' · ');
  }

  private async answerApproval(approval: WorkerApprovalInfo, decision: string): Promise<void> {
    if (this.approvalBusy) {
      return;
    }
    this.approvalBusy = true;
    this.approvalError = '';
    try {
      await answerWorkerApproval(this.service, this.executionHost, approval, decision);
      const kept: WorkerApprovalInfo[] = [];
      for (let i = 0; i < this.workerApprovals.length; i++) {
        if (this.workerApprovals[i].approvalId !== approval.approvalId) {
          kept.push(this.workerApprovals[i]);
        }
      }
      this.workerApprovals = kept;
      this.approvalExpanded = false;
      this.getUIContext().getPromptAction().showToast({
        message: decision === DECISION_ALLOW ? '已允许' : '已拒绝'
      });
      Haptics.success();
    } catch (err) {
      const reason = err instanceof Error ? err.message : '未知错误';
      this.approvalError = '应答失败：' + reason;
      this.getUIContext().getPromptAction().showToast({ message: '应答失败：' + reason });
      hilog.error(DOMAIN, TAG, 'orchestration.approvalAnswer failed: %{public}s', reason);
    }
    this.approvalBusy = false;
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
      this.items = new Map();
      this.statusText = '';
    }
    for (let i = 0; i < event.items.length; i++) {
      this.upsertItem(event.items[i]);
    }
    this.rebuildMessages();
    this.absorbEchoes(this.messages);
    this.scrollToBottom();
  }

  private upsertItem(item: StructuredItem): void {
    if (!this.items.has(item.id)) {
      this.itemOrder.push(item.id);
    }
    this.items.set(item.id, item);
  }

  private rebuildMessages(): void {
    const merged: ChatMessageView[] = [];
    let approvalTitle: string = '';
    let approvalDetail: string = '';
    let approvalItemId: string = '';
    let approvalRevision: number = 0;
    let approvalOptions: ApprovalOption[] = [];
    for (let i = 0; i < this.itemOrder.length; i++) {
      const item = this.items.get(this.itemOrder[i]);
      if (item !== undefined) {
        merged.push(...item.views);
        // The newest pending approval wins; a resolved revision clears it.
        if (item.approvalTitle.length > 0) {
          approvalTitle = item.approvalTitle;
          approvalDetail = item.approvalDetail;
          approvalItemId = item.id;
          approvalRevision = item.revision;
          approvalOptions = item.approvalOptions;
        }
      }
    }
    this.messages = merged;
    this.structuredApprovalTitle = approvalTitle;
    this.structuredApprovalDetail = approvalDetail;
    this.structuredApprovalItemId = approvalItemId;
    this.structuredApprovalRevision = approvalRevision;
    this.structuredApprovalOptions = approvalOptions;
  }

  private approvalMuteKey(): string {
    return this.structuredApprovalItemId + ':' + this.structuredApprovalRevision;
  }

  private async answerStructured(option: ApprovalOption): Promise<void> {
    if (this.structuredBusy || this.structuredApprovalItemId.length === 0) {
      return;
    }
    this.structuredBusy = true;
    this.structuredError = '';
    const outcome = await respondToApproval(this.service.rpcClient(this.executionHost),
      this.session.sessionId, this.fence, this.structuredApprovalItemId,
      this.structuredApprovalRevision, option.id, this.executionHost);
    this.structuredBusy = false;
    if (!outcome.ok) {
      this.structuredError = outcome.message;
      Haptics.soft();
      return;
    }
    Haptics.success();
    this.refresh();
  }

  private async stopSession(): Promise<void> {
    if (this.stopping) {
      return;
    }
    this.stopping = true;
    this.sendError = '';
    const outcome = await cancelSession(this.service.rpcClient(this.executionHost),
      this.session.sessionId, this.fence,
      this.service.stopsWholeConversation(this.executionHost), this.executionHost);
    this.stopping = false;
    if (!outcome.ok) {
      this.sendError = outcome.message;
      Haptics.soft();
      return;
    }
    Haptics.success();
    this.refresh();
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
      this.absorbEchoes(this.messages);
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
      this.absorbEchoes(merged);
    }
    this.scrollToBottom();
  }

  /** A server row with the same user text retires our optimistic copy. */
  private absorbEchoes(incoming: ChatMessageView[]): void {
    if (this.pending.length === 0) {
      return;
    }
    const kept: ChatMessageView[] = [];
    for (let i = 0; i < this.pending.length; i++) {
      const pending = this.pending[i];
      let matched = false;
      for (let j = 0; j < incoming.length; j++) {
        const row = incoming[j];
        if (row.role === 'user' && !row.isTool && sameMessageText(row.text, pending.text)) {
          matched = true;
          break;
        }
      }
      if (!matched) {
        kept.push(pending);
      }
    }
    if (kept.length !== this.pending.length) {
      this.pending = kept;
    }
  }

  private displayMessages(): ChatMessageView[] {
    if (this.pending.length === 0) {
      return this.messages;
    }
    const out: ChatMessageView[] = this.messages.slice();
    for (let i = 0; i < this.pending.length; i++) {
      out.push(this.pending[i]);
    }
    return out;
  }

  /** Collapses consecutive tool calls and stamps reasoning durations for the transcript. */
  private groupedMessages(): ChatMessageView[] {
    return prepareChatRows(this.displayMessages());
  }

  private scrollToBottom(): void {
    setTimeout((): void => {
      this.scroller.scrollEdge(Edge.Bottom);
    }, 60);
  }

  private async send(): Promise<void> {
    const text = this.input.trim();
    if (text.length === 0 || this.sending || !this.canType()) {
      return;
    }
    const local = new ChatMessageView();
    local.id = 'local-' + Date.now() + '-' + Math.floor(Math.random() * 1000);
    local.role = 'user';
    local.text = text;
    local.timeMs = Date.now();
    this.pending = this.pending.concat([local]);
    this.input = '';
    this.sending = true;
    this.sendError = '';
    this.scrollToBottom();
    Haptics.soft();

    const outcome: SendOutcome = await sendAgentMessage(this.service.rpcClient(this.executionHost),
      this.session.sessionId, text, this.fence, this.executionHost);
    this.sending = false;
    if (outcome.ok) {
      const next: ChatMessageView[] = [];
      for (let i = 0; i < this.pending.length; i++) {
        const row = this.pending[i];
        if (row.id === local.id) {
          row.id = 'sent-' + local.timeMs + '-' + i;
        }
        next.push(row);
      }
      this.pending = next;
      this.scrollToBottom();
      return;
    }
    const kept: ChatMessageView[] = [];
    for (let i = 0; i < this.pending.length; i++) {
      if (this.pending[i].id !== local.id) {
        kept.push(this.pending[i]);
      }
    }
    this.pending = kept;
    this.input = text;
    this.sendError = '发送失败：' + outcome.message;
  }

  @Builder
  header() {
    Row({ space: 10 }) {
      IconButton({
        icon: $r('sys.symbol.chevron_left'),
        label: '返回',
        onTap: this.onBack
      })
      Column({ space: 2 }) {
        Text(this.title())
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 5 }) {
          Circle({ width: 7, height: 7 })
            .fill(this.headerDot())
          Text(this.subtitle())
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

      IconButton({
        icon: $r('sys.symbol.arrow_clockwise'),
        label: '刷新',
        spinning: this.refreshing,
        onTap: (): void => { this.refresh(); }
      })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: this.topInset() + 8, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassThin())
    .border({ width: { bottom: 1 }, color: $r('app.color.header_border') })
  }

  @Builder
  loadingState() {
    Column({ space: 14 }) {
      LoadingProgress()
        .width(30)
        .height(30)
        .color($r('app.color.session_accent'))
      Text('正在读取会话…')
        .fontSize(13)
        .fontColor($r('app.color.muted'))
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  emptyState() {
    Column() {
      Stack() {
        Text('✳')
          .fontSize(30)
          .fontColor($r('app.color.session_accent_text'))
      }
      .width(64)
      .height(64)
      .borderRadius(20)
      .backgroundColor($r('app.color.subtle'))
      .border({ width: 1, color: $r('app.color.card_border') })

      Text('还没有消息')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .margin({ top: 18 })
      Text('发一句话，Agent 会在这里回复。')
        .fontSize(13)
        .lineHeight(20)
        .fontColor($r('app.color.muted'))
        .textAlign(TextAlign.Center)
        .margin({ top: 8 })
      Text('桌面端这个会话的后续也会实时同步过来。')
        .fontSize(12)
        .lineHeight(18)
        .fontColor($r('app.color.faint'))
        .textAlign(TextAlign.Center)
        .margin({ top: 4 })
      if (this.session.state === 'structured') {
        Text('结构化会话：手机端只读查看，发送会走 Agent 的插话通道。')
          .fontSize(11.5)
          .lineHeight(17)
          .fontColor($r('app.color.faint'))
          .textAlign(TextAlign.Center)
          .margin({ top: 14 })
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ left: 40, right: 40 })
  }

  @Builder
  errorState() {
    Column() {
      Stack() {
        Text('!')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.error_icon'))
      }
      .width(64)
      .height(64)
      .borderRadius(20)
      .backgroundColor($r('app.color.error_surface'))
      .border({ width: 1, color: $r('app.color.error_border') })

      Text('读取会话失败')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .margin({ top: 18 })
      Text(this.errorText)
        .fontSize(12.5)
        .lineHeight(19)
        .fontColor($r('app.color.muted'))
        .textAlign(TextAlign.Center)
        .margin({ top: 8 })
      Button('重新读取')
        .height(40)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.on_primary_action'))
        .backgroundColor($r('app.color.primary_action'))
        .borderRadius(20)
        .padding({ left: 22, right: 22 })
        .margin({ top: 18 })
        .onClick((): void => { this.refresh(); })
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ left: 40, right: 40 })
  }

  @Builder
  transcript() {
    Scroll(this.scroller) {
      Column({ space: ROW_GAP }) {
        if (this.statusText.length > 0) {
          Row() {
            Text(this.statusText)
              .fontSize(11)
              .fontColor($r('app.color.faint'))
              .textAlign(TextAlign.Center)
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(10)
              .backgroundColor($r('app.color.subtle'))
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
        }
        ForEach(this.groupedMessages(), (row: ChatMessageView): void => {
          if (row.role === TOOL_GROUP_ROLE) {
            ToolGroupRow({ message: row })
          } else if (row.isTool) {
            ToolRow({ message: row })
          } else if (row.role === 'reasoning') {
            ReasoningRow({ message: row, thinkMs: row.thinkMs })
          } else if (row.role === 'user') {
            UserRow({ message: row })
          } else if (row.role === 'system') {
            SystemRow({ message: row })
          } else {
            AgentRow({ message: row, agentLabel: this.agentLabel() })
          }
        }, (row: ChatMessageView): string => rowKey(row))
        Row().height(4)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 64 })
    }
    .align(Alignment.Top)
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  /** Above the composer: an answerable worker prompt first, else this chat's own agent prompt. */
  @Builder
  approvalCard() {
    if (this.workerApprovals.length > 0) {
      this.workerApprovalCard(this.workerApprovals[0])
    } else if (this.structuredApprovalTitle.length > 0
      && this.approvalMuteKey() !== this.structuredApprovalMuted) {
      this.structuredApprovalCard()
    }
  }

  @Builder
  workerApprovalCard(approval: WorkerApprovalInfo) {
    Column({ space: 8 }) {
      Row({ space: 7 }) {
        Text('⚠')
          .fontSize(13)
          .fontColor($r('app.color.notice_warning'))
        Text('审批请求')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.notice_warning'))
        Text(this.approvalMeta(approval))
          .fontSize(10)
          .fontColor($r('app.color.faint'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.workerApprovals.length > 1) {
          Text('另有 ' + (this.workerApprovals.length - 1) + ' 条')
            .fontSize(10)
            .fontColor($r('app.color.faint'))
        }
      }
      .width('100%')

      Text(approval.title.length > 0 ? approval.title : 'Agent 请求继续')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .width('100%')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      if (approval.detail.length > 0) {
        Row({ space: 6 }) {
          Text(this.approvalExpanded ? approval.detail : previewLine(approval.detail, 120))
            .fontSize(11.5)
            .lineHeight(17)
            .fontColor($r('app.color.muted'))
            .layoutWeight(1)
            .maxLines(this.approvalExpanded ? 12 : 1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (approval.detail.length > 120) {
            Text(this.approvalExpanded ? '收起' : '展开')
              .fontSize(11)
              .fontColor($r('app.color.session_accent_text'))
              .onClick((): void => { this.approvalExpanded = !this.approvalExpanded; })
          }
        }
        .width('100%')
      }

      if (this.approvalError.length > 0) {
        Text(this.approvalError)
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
      }

      Row({ space: 10 }) {
        Button(this.approvalBusy ? '处理中…' : '拒绝')
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .fontColor($r('app.color.error_text'))
          .backgroundColor($r('app.color.subtle'))
          .border({ width: 1, color: $r('app.color.card_border') })
          .borderRadius(19)
          .enabled(!this.approvalBusy && this.allows(approval, DECISION_DENY))
          .opacity(this.allows(approval, DECISION_DENY) ? 1 : 0.4)
          .onClick((): void => { this.answerApproval(approval, DECISION_DENY); })
        Button(this.approvalBusy ? '处理中…' : '允许')
          .layoutWeight(1)
          .height(38)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(19)
          .enabled(!this.approvalBusy && this.allows(approval, DECISION_ALLOW))
          .opacity(this.allows(approval, DECISION_ALLOW) ? 1 : 0.4)
          .onClick((): void => { this.answerApproval(approval, DECISION_ALLOW); })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .margin({ left: 14, right: 14, top: 6, bottom: 2 })
    .borderRadius(16)
    .backgroundColor($r('app.color.raised'))
    .border({ width: 1, color: $r('app.color.notice_warning') })
  }

  /** This chat's own agent prompt: one button per answer the host offers. */
  @Builder
  structuredApprovalCard() {
    Column({ space: 7 }) {
      Row({ space: 7 }) {
        Text('⚠')
          .fontSize(13)
          .fontColor($r('app.color.notice_warning'))
        Text('Agent 在等待审批')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.notice_warning'))
        Blank()
        Text('待应答')
          .fontSize(10)
          .fontColor($r('app.color.faint'))
      }
      .width('100%')

      Text(this.structuredApprovalTitle)
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .width('100%')
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })

      if (this.structuredApprovalDetail.length > 0) {
        Text(previewLine(this.structuredApprovalDetail, 200))
          .fontSize(11.5)
          .lineHeight(17)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }

      if (this.structuredError.length > 0) {
        Text(this.structuredError)
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
      }

      if (this.structuredApprovalOptions.length > 0) {
        Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
          ForEach(this.structuredApprovalOptions, (option: ApprovalOption): void => {
            Button(this.structuredBusy ? '处理中…' : option.label)
              .height(38)
              .fontSize(13)
              .fontWeight(option.intent.indexOf('allow') === 0 ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(option.intent.indexOf('allow') === 0
                ? $r('app.color.on_primary_action') : $r('app.color.error_text'))
              .backgroundColor(option.intent.indexOf('allow') === 0
                ? $r('app.color.primary_action') : $r('app.color.subtle'))
              .border({ width: option.intent.indexOf('allow') === 0 ? 0 : 1, color: $r('app.color.card_border') })
              .borderRadius(19)
              .padding({ left: 18, right: 18 })
              .enabled(!this.structuredBusy)
              .opacity(this.structuredBusy ? 0.5 : 1)
              .onClick((): void => { this.answerStructured(option); })
          }, (option: ApprovalOption): string => option.id)
        }
        .width('100%')
      } else {
        Row({ space: 8 }) {
          Text('这台电脑没有给出可选项，请到电脑上的 Orca 处理。')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .layoutWeight(1)
          Text('知道了')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .onClick((): void => { this.structuredApprovalMuted = this.approvalMuteKey(); })
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .margin({ left: 14, right: 14, top: 6, bottom: 2 })
    .borderRadius(16)
    .backgroundColor($r('app.color.raised'))
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  composer() {
    Column() {
      if (this.sendError.length > 0) {
        Row({ space: 8 }) {
          Text('!')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.error_icon'))
          Text(this.sendError)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 7, bottom: 7 })
        .margin({ bottom: 8 })
        .borderRadius(12)
        .backgroundColor($r('app.color.error_surface'))
        .border({ width: 1, color: $r('app.color.error_border') })
      }

      Row({ space: 10 }) {
        Column() {
          TextArea({ text: $$this.input, placeholder: this.placeholder() })
            .fontSize(15)
            .lineHeight(21)
            .fontColor($r('app.color.ink'))
            .placeholderColor($r('app.color.faint'))
            .backgroundColor(Color.Transparent)
            .borderRadius(0)
            .padding({ left: 14, right: 14, top: 9, bottom: 9 })
            .maxLines(5)
            .constraintSize({ minHeight: 42, maxHeight: 126 })
            .enabled(this.canType())
        }
        .layoutWeight(1)
        .backgroundColor($r('app.color.raised'))
        .borderRadius(20)
        .border({ width: 1, color: $r('app.color.input_border') })

        if (this.isStructured() && this.session.sessionId.length > 0) {
          Stack() {
            if (this.stopping) {
              LoadingProgress()
                .width(18)
                .height(18)
                .color($r('app.color.error_text'))
            } else {
              Text('■')
                .fontSize(15)
                .fontColor($r('app.color.error_text'))
            }
          }
          .width(42)
          .height(42)
          .borderRadius(21)
          .backgroundColor($r('app.color.subtle'))
          .border({ width: 1, color: $r('app.color.card_border') })
          .scale({ x: this.stopping ? 0.94 : 1, y: this.stopping ? 0.94 : 1 })
          .animation({ curve: curves.responsiveSpringMotion(0.3, 0.8) })
          .enabled(!this.stopping && this.canType())
          .onClick((): void => { this.stopSession(); })
        }

        Stack() {
          if (this.sending) {
            LoadingProgress()
              .width(20)
              .height(20)
              .color($r('app.color.primary_action'))
          } else {
            Text('↑')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.canSend() ? $r('app.color.on_primary_action') : $r('app.color.faint'))
          }
        }
        .width(42)
        .height(42)
        .borderRadius(21)
        .backgroundColor(this.canSend() ? $r('app.color.primary_action') : $r('app.color.subtle'))
        .border({ width: this.canSend() ? 0 : 1, color: $r('app.color.input_border') })
        .scale({ x: this.sending ? 0.94 : 1, y: this.sending ? 0.94 : 1 })
        .animation({ curve: curves.responsiveSpringMotion(0.3, 0.8) })
        .enabled(this.canType())
        .onClick((): void => { this.send(); })
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 8, bottom: this.bottomInset() + 10 })
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: { top: 1 }, color: $r('app.color.card_border') })
  }

  build() {
    Column() {
      this.header()

      if (this.errorText.length > 0 && this.displayMessages().length > 0) {
        Row({ space: 8 }) {
          Text('!')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.error_icon'))
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(BANNER_RETRY)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .onClick((): void => { this.refresh(); })
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
        .margin({ left: 14, right: 14, top: 6 })
        .borderRadius(12)
        .backgroundColor($r('app.color.error_surface'))
        .border({ width: 1, color: $r('app.color.error_border') })
      }

      Stack({ alignContent: Alignment.Bottom }) {
        if (this.loading && this.displayMessages().length === 0) {
          this.loadingState()
        } else if (this.errorText.length > 0 && this.displayMessages().length === 0) {
          this.errorState()
        } else if (this.displayMessages().length === 0) {
          this.emptyState()
        } else {
          this.transcript()
          Column()
            .width('100%')
            .height(56)
            .linearGradient({ angle: 180, colors: FADE_STOPS })
            .hitTestBehavior(HitTestMode.None)
        }
      }
      .width('100%')
      .layoutWeight(1)

      this.approvalCard()
      this.composer()
    }
    .width('100%')
    .height('100%')
    .animation({ curve: curves.springMotion(0.5, 0.85) })
  }
}