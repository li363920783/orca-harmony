/** One item: its words, the agent's ask as quick replies, its activity, and a comment box. */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  BotItemDecisionInfo, BotItemDetailInfo, BotItemEventInfo, BotItemInfo, BotItemReplyInfo,
  ITEM_STATUS_CANCELED, ITEM_STATUS_DONE, ITEM_STATUS_NEEDS_YOU, ITEM_STATUS_PLANNED,
  ITEM_STATUS_WAITING, ITEM_STATUS_WORKING, commentBotItem, isOpenStatus, readBotItem,
  setBotItemStatus, SNOOZE_LATER_TODAY, SNOOZE_MONDAY, SNOOZE_TOMORROW, snoozeBotItem, snoozeUntil,
  snoozeUntilLabel, statusLabel
} from '../../orca/app/botItemsApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { KeyboardAvoidMode, promptAction } from '@kit.ArkUI';
import { formatClock } from '../../orca/app/automationApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

const PHASE_IDLE: string = 'idle';
const PHASE_SENDING: string = 'sending';
const SHEET_STATUS: string = 'status';
const SHEET_SNOOZE: string = 'snooze';
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

function cloneReply(src: BotItemReplyInfo): BotItemReplyInfo {
  const reply = new BotItemReplyInfo();
  reply.label = src.label;
  reply.detail = src.detail;
  reply.recommended = src.recommended;
  return reply;
}

function cloneDecision(src: BotItemDecisionInfo): BotItemDecisionInfo {
  const decision = new BotItemDecisionInfo();
  decision.question = src.question;
  decision.multi = src.multi;
  for (let i = 0; i < src.replies.length; i++) {
    decision.replies.push(cloneReply(src.replies[i]));
  }
  return decision;
}

function cloneItem(src: BotItemInfo): BotItemInfo {
  const item = new BotItemInfo();
  item.uid = src.uid;
  item.number = src.number;
  item.title = src.title;
  item.description = src.description;
  item.doneMeans = src.doneMeans;
  item.closeNote = src.closeNote;
  item.status = src.status;
  item.questionId = src.questionId;
  item.questionText = src.questionText;
  item.questionGist = src.questionGist;
  item.waitText = src.waitText;
  item.snoozedUntil = src.snoozedUntil;
  item.lastActivityAt = src.lastActivityAt;
  item.othersLastEventId = src.othersLastEventId;
  item.hasLiveWorker = src.hasLiveWorker;
  for (let i = 0; i < src.decisions.length; i++) {
    item.decisions.push(cloneDecision(src.decisions[i]));
  }
  return item;
}

@ComponentV2
export struct BotItemDetailPage {
  @Param item: BotItemInfo = new BotItemInfo();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Param botName: string = '';
  @Param demoMode: boolean = false;
  @Event onBack: () => void = (): void => {};
  @Event onChanged: (item: BotItemInfo, closed: boolean) => void =
    (item: BotItemInfo, closed: boolean): void => {};

  @Local detail: BotItemDetailInfo | undefined = undefined;
  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local draft: string = '';
  @Local phase: string = PHASE_IDLE;
  /** One sheet, two contents: ArkUI binds only the last bindSheet on a component. */
  @Local sheetOpen: boolean = false;
  @Local sheetMode: string = SHEET_STATUS;
  @Local waitInputOpen: boolean = false;
  @Local waitDraft: string = '';
  @Local insets: WindowInsets = windowInsets();
  @Local actionBusy: boolean = false;
  private localEventSeq: number = 0;
  private scroller: Scroller = new Scroller();
  private restorePending: boolean = false;
  private restoredListener: () => void = (): void => {};

  aboutToAppear(): void {
    // Match ChatPage: resize above the keyboard instead of sliding the whole window up and
    // clipping the header/composer.
    try {
      this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    } catch (err) {
      // Older runtimes keep the default avoid mode.
    }
    this.restoredListener = (): void => { this.onRestored(); };
    this.service.onRestored(this.restoredListener);
    this.load(false);
  }

  aboutToDisappear(): void {
    this.service.offRestored(this.restoredListener);
  }

  private onRestored(): void {
    if (this.demoMode || !this.service.isConnected()) {
      return;
    }
    if (this.loading || this.actionBusy) {
      this.restorePending = true;
      return;
    }
    this.load(false);
  }

  private runPendingRestore(): void {
    if (!this.restorePending || this.loading || this.actionBusy || this.demoMode
      || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
    this.load(this.errorText.length > 0);
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private bottomInset(): number {
    return this.getUIContext().px2vp(this.insets.bottom);
  }

  private revealComposer(): void {
    // Keyboard resize finishes in two frames; pin the comment box above it both times.
    setTimeout((): void => { this.scroller.scrollEdge(Edge.Bottom); }, 120);
    setTimeout((): void => { this.scroller.scrollEdge(Edge.Bottom); }, 320);
  }

  private makeEvent(kind: string, actorName: string, text: string, from: string, to: string,
    at: number): BotItemEventInfo {
    this.localEventSeq++;
    const event = new BotItemEventInfo();
    event.id = 'local-' + this.localEventSeq;
    event.kind = kind;
    event.actorName = actorName;
    event.text = text;
    event.from = from;
    event.to = to;
    event.at = at;
    return event;
  }

  private async load(quiet: boolean): Promise<void> {
    const startedAt = Date.now();
    if (this.demoMode) {
      this.loading = false;
      this.errorText = '';
      if (this.detail === undefined) {
        const demoDetail = new BotItemDetailInfo();
        demoDetail.item = cloneItem(this.item);
        const at = demoDetail.item.lastActivityAt > 0 ? demoDetail.item.lastActivityAt : startedAt;
        const made = this.makeEvent('made', 'Orca', '', '', '', at - 60 * 1000);
        demoDetail.events.push(made);
        if (demoDetail.item.questionText.length > 0) {
          demoDetail.events.push(this.makeEvent('commented', 'Orca',
            demoDetail.item.questionText, '', '', at));
        } else if (demoDetail.item.waitText.length > 0) {
          demoDetail.events.push(this.makeEvent('commented', 'Orca',
            demoDetail.item.waitText, '', '', at));
        }
        this.detail = demoDetail;
      }
      if (!quiet) {
        hilog.info(DOMAIN, TAG, 'timing detail_open_ms=%{public}d item=%{public}s demo=true',
          Date.now() - startedAt, this.item.uid);
      }
      return;
    }
    if (!quiet) {
      this.loading = true;
      this.errorText = '';
    }
    try {
      const next = await readBotItem(this.service, this.hostId, this.item.uid, true);
      this.detail = next;
      if (!quiet) {
        hilog.info(DOMAIN, TAG, 'timing detail_open_ms=%{public}d item=%{public}s events=%{public}d',
          Date.now() - startedAt, this.item.uid, next.events.length);
      } else {
        hilog.info(DOMAIN, TAG, 'timing detail_refresh_ms=%{public}d item=%{public}s events=%{public}d',
          Date.now() - startedAt, this.item.uid, next.events.length);
      }
      this.emitChanged();
    } catch (err) {
      if (!quiet) {
        this.errorText = '读取事项失败：' + hostErrorText(err);
      } else {
        hilog.warn(DOMAIN, TAG, 'detail quiet refresh failed item=%{public}s err=%{public}s',
          this.item.uid, String(err));
      }
    }
    if (!quiet) {
      this.loading = false;
    }
    this.runPendingRestore();
  }

  private current(): BotItemInfo {
    return this.detail !== undefined ? this.detail.item : this.item;
  }

  private emitChanged(): void {
    const item = this.current();
    this.onChanged(item, !isOpenStatus(item.status));
  }

  private commitLocal(nextItem: BotItemInfo, event: BotItemEventInfo): void {
    const detail = new BotItemDetailInfo();
    detail.item = nextItem;
    if (this.detail !== undefined) {
      for (let i = 0; i < this.detail.events.length; i++) {
        detail.events.push(this.detail.events[i]);
      }
    }
    detail.events.push(event);
    this.detail = detail;
    this.emitChanged();
  }

  private canSend(): boolean {
    return this.phase === PHASE_IDLE && this.draft.trim().length > 0;
  }

  private async send(text: string, questionId: string): Promise<void> {
    if (this.phase !== PHASE_IDLE || this.actionBusy || text.trim().length === 0) {
      return;
    }
    this.phase = PHASE_SENDING;
    this.errorText = '';
    const now = Date.now();
    if (this.demoMode) {
      const prev = this.current();
      const next = cloneItem(prev);
      if (questionId.length > 0 && prev.status === ITEM_STATUS_NEEDS_YOU) {
        next.status = ITEM_STATUS_WORKING;
      }
      next.decisions = [];
      next.questionId = '';
      next.questionText = '';
      next.questionGist = '';
      next.lastActivityAt = now;
      this.draft = '';
      this.phase = PHASE_IDLE;
      this.commitLocal(next, this.makeEvent('commented', '你', text, '', '', now));
      promptAction.showToast({ message: '已回复' });
      return;
    }
    const startedAt = Date.now();
    try {
      await commentBotItem(this.service, this.hostId, this.item.uid, text, questionId);
      const writeMs = Date.now() - startedAt;
      const prev = this.current();
      const next = cloneItem(prev);
      if (questionId.length > 0 && prev.status === ITEM_STATUS_NEEDS_YOU) {
        next.status = ITEM_STATUS_WORKING;
      }
      next.decisions = [];
      next.questionId = '';
      next.questionText = '';
      next.questionGist = '';
      next.lastActivityAt = Date.now();
      this.draft = '';
      const emitStarted = Date.now();
      this.commitLocal(next, this.makeEvent('commented', '你', text, '', '', next.lastActivityAt));
      hilog.info(DOMAIN, TAG, 'timing action_ms kind=comment write_ms=%{public}d emit_ms=%{public}d item=%{public}s',
        writeMs, Date.now() - emitStarted, this.item.uid);
      this.phase = PHASE_IDLE;
      promptAction.showToast({ message: '已发送' });
      this.load(true);
    } catch (err) {
      this.errorText = '发送失败：' + hostErrorText(err);
      this.phase = PHASE_IDLE;
    }
  }

  /** A quick reply answers the ask by its questionId; several questions prefix the line with its prompt. */
  private replyText(decision: BotItemDecisionInfo, reply: BotItemReplyInfo): string {
    return this.current().decisions.length > 1 ? decision.question + ' → ' + reply.label : reply.label;
  }

  private async changeStatus(status: string, note: string = ''): Promise<void> {
    if (this.actionBusy || this.phase !== PHASE_IDLE) {
      return;
    }
    this.actionBusy = true;
    this.sheetOpen = false;
    this.waitInputOpen = false;
    this.waitDraft = '';
    this.errorText = '';
    const now = Date.now();
    if (this.demoMode) {
      const prev = this.current();
      const next = cloneItem(prev);
      next.status = status;
      next.waitText = status === ITEM_STATUS_WAITING ? note : '';
      next.lastActivityAt = now;
      this.commitLocal(next, this.makeEvent('status', '你', note, prev.status, status, now));
      promptAction.showToast({ message: '状态已改为' + statusLabel(status) });
      this.actionBusy = false;
      return;
    }
    const startedAt = Date.now();
    try {
      await setBotItemStatus(this.service, this.hostId, [this.item.uid], status, note);
      const writeMs = Date.now() - startedAt;
      const prev = this.current();
      const next = cloneItem(prev);
      next.status = status;
      next.waitText = status === ITEM_STATUS_WAITING ? note : '';
      next.lastActivityAt = Date.now();
      const emitStarted = Date.now();
      this.commitLocal(next, this.makeEvent('status', '你', note, prev.status, status, next.lastActivityAt));
      hilog.info(DOMAIN, TAG, 'timing action_ms kind=status write_ms=%{public}d emit_ms=%{public}d item=%{public}s status=%{public}s',
        writeMs, Date.now() - emitStarted, this.item.uid, status);
      promptAction.showToast({ message: '状态已改为' + statusLabel(status) });
      this.actionBusy = false;
      const loadStartedAt = Date.now();
      this.load(true).then((): void => { this.runPendingRestore(); },
        (): void => { this.runPendingRestore(); });
      return;
    } catch (err) {
      this.errorText = '改状态失败：' + hostErrorText(err);
    }
    this.actionBusy = false;
    this.runPendingRestore();
  }

  /** `until` null brings a snoozed item back now; the desktop's three presets mean their next hour. */
  private async snooze(preset: string): Promise<void> {
    if (this.actionBusy || this.phase !== PHASE_IDLE) {
      return;
    }
    this.actionBusy = true;
    this.sheetOpen = false;
    this.errorText = '';
    const now = Date.now();
    const until = preset.length === 0 ? null : snoozeUntil(preset, now);
    const untilMs = until === null ? 0 : until;
    if (this.demoMode) {
      const next = cloneItem(this.current());
      next.snoozedUntil = untilMs;
      this.commitLocal(next, this.makeEvent(preset.length === 0 ? 'unsnoozed' : 'snoozed',
        '你', '', '', '', now));
      promptAction.showToast({ message: until === null ? '已取消延后'
        : '延后到 ' + snoozeUntilLabel(until, now) });
      this.actionBusy = false;
      return;
    }
    const startedAt = Date.now();
    try {
      await snoozeBotItem(this.service, this.hostId, this.current(), until);
      const writeMs = Date.now() - startedAt;
      const next = cloneItem(this.current());
      next.snoozedUntil = untilMs;
      const emitStarted = Date.now();
      this.commitLocal(next, this.makeEvent(preset.length === 0 ? 'unsnoozed' : 'snoozed',
        '你', '', '', '', Date.now()));
      hilog.info(DOMAIN, TAG, 'timing action_ms kind=snooze write_ms=%{public}d emit_ms=%{public}d item=%{public}s',
        writeMs, Date.now() - emitStarted, this.item.uid);
      promptAction.showToast({ message: until === null ? '已取消延后'
        : '延后到 ' + snoozeUntilLabel(until, now) });
      this.actionBusy = false;
      this.load(true).then((): void => { this.runPendingRestore(); },
        (): void => { this.runPendingRestore(); });
      return;
    } catch (err) {
      this.errorText = '延后失败：' + hostErrorText(err);
    }
    this.actionBusy = false;
    this.runPendingRestore();
  }

  private openSheet(mode: string): void {
    if (this.actionBusy) {
      return;
    }
    this.waitInputOpen = false;
    this.sheetMode = mode;
    this.sheetOpen = true;
  }

  private snoozed(): boolean {
    return isOpenStatus(this.current().status) && this.current().snoozedUntil > Date.now();
  }

  /** Newest activity first; the show RPC returns events oldest first. */
  private newestEvents(): BotItemEventInfo[] {
    const out: BotItemEventInfo[] = [];
    if (this.detail === undefined) {
      return out;
    }
    for (let i = this.detail.events.length - 1; i >= 0; i--) {
      out.push(this.detail.events[i]);
    }
    return out;
  }

  private eventLine(event: BotItemEventInfo): string {
    const at = event.at > 0 ? formatClock(event.at) : '';
    let body = '';
    if (event.kind === 'made') {
      body = event.actorName + ' 创建了此事项';
    } else if (event.kind === 'edited') {
      const field = event.field === 'doneMeans' ? '完成标准'
        : (event.field === 'description' ? '描述' : '标题');
      body = event.actorName + ' 修改了' + field;
    } else if (event.kind === 'status') {
      body = event.actorName + ' 把状态从「' + statusLabel(event.from) + '」改为「'
        + statusLabel(event.to) + '」';
      if (event.text.length > 0) {
        body += '：' + event.text;
      }
    } else if (event.kind === 'linked') {
      body = event.actorName + ' 关联了内容';
    } else if (event.kind === 'snoozed') {
      body = event.actorName + ' 延后了此事项';
    } else if (event.kind === 'unsnoozed') {
      body = event.actorName + ' 取消了延后';
    } else {
      body = event.actorName + ' 更新了此事项';
    }
    return at.length > 0 ? body + ' · ' + at : body;
  }

  @Builder
  sectionLabel(text: string) {
    Text(text)
      .fontSize(11)
      .fontColor($r('app.color.faint'))
      .width('100%')
      .margin({ bottom: 4 })
  }

  @Builder
  decisionCard(decision: BotItemDecisionInfo) {
    Column({ space: 8 }) {
      Text(decision.question)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .width('100%')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(decision.replies, (reply: BotItemReplyInfo): void => {
          Button(reply.recommended ? reply.label + ' ✓' : reply.label)
            .height(34)
            .margin({ right: 8, bottom: 8 })
            .padding({ left: 14, right: 14 })
            .fontSize(13)
            .fontColor(reply.recommended ? $r('app.color.on_primary_action')
              : $r('app.color.primary_action'))
            .backgroundColor(reply.recommended ? $r('app.color.primary_action')
              : $r('app.color.subtle'))
            .borderRadius(17)
            .enabled(this.phase === PHASE_IDLE && !this.actionBusy)
            .onClick((): void => {
              this.send(this.replyText(decision, reply), this.current().questionId);
            })
        }, (reply: BotItemReplyInfo): string => 'reply|' + reply.label)
      }
      .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(12)
    .borderRadius(14)
    .backgroundColor($r('app.color.subtle'))
  }

  @Builder
  statusOption(label: string, status: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(15)
        .fontColor(status === this.current().status ? $r('app.color.primary_action')
          : $r('app.color.ink'))
        .layoutWeight(1)
      if (status === this.current().status) {
        Text('✓')
          .fontSize(15)
          .fontColor($r('app.color.primary_action'))
      }
    }
    .width('100%')
    .height(46)
    .padding({ left: 4, right: 4 })
    .opacity(this.actionBusy ? 0.4 : 1)
    .onClick((): void => {
      if (status === ITEM_STATUS_WAITING && this.current().status !== ITEM_STATUS_WAITING) {
        this.waitInputOpen = true;
        this.waitDraft = this.current().waitText;
        return;
      }
      this.changeStatus(status);
    })
  }

  @Builder
  sheetBody() {
    if (this.sheetMode === SHEET_SNOOZE) {
      this.snoozeSheet()
    } else {
      this.statusSheet()
    }
  }

  @Builder
  statusSheet() {
    Column({ space: 8 }) {
      Text('更改状态')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .width('100%')
        .margin({ bottom: 4 })
      this.statusOption('计划中', ITEM_STATUS_PLANNED)
      this.statusOption('进行中', ITEM_STATUS_WORKING)
      this.statusOption('等待中', ITEM_STATUS_WAITING)
      this.statusOption('待你处理', ITEM_STATUS_NEEDS_YOU)
      this.statusOption('已完成', ITEM_STATUS_DONE)
      this.statusOption('已取消', ITEM_STATUS_CANCELED)
      if (this.waitInputOpen) {
        Text('在等什么？（必填，一行）')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .margin({ top: 6 })
        TextInput({ text: this.waitDraft, placeholder: '例如：等 CI 跑完 / 等账号绑定' })
          .fontSize(14)
          .height(42)
          .width('100%')
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(12)
          .onChange((value: string): void => { this.waitDraft = value; })
        Button('设为等待中')
          .width('100%')
          .height(42)
          .fontSize(14)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(12)
          .enabled(this.waitDraft.trim().length > 0)
          .opacity(this.waitDraft.trim().length > 0 ? 1 : 0.4)
          .onClick((): void => { this.changeStatus(ITEM_STATUS_WAITING, this.waitDraft.trim()); })
      }
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 16, bottom: 24 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  snoozeOption(label: string, preset: string) {
    Text(label)
      .fontSize(15)
      .fontColor($r('app.color.ink'))
      .width('100%')
      .height(46)
      .padding({ left: 4, right: 4 })
      .opacity(this.actionBusy ? 0.4 : 1)
      .onClick((): void => {
        if (this.actionBusy) {
          return;
        }
        this.snooze(preset);
      })
  }

  @Builder
  snoozeSheet() {
    Column({ space: 8 }) {
      Text('延后到什么时候')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .width('100%')
        .margin({ bottom: 4 })
      if (this.snoozed()) {
        this.snoozeOption('取消延后，现在就处理', '')
      }
      this.snoozeOption('稍后（' + snoozeUntilLabel(snoozeUntil(SNOOZE_LATER_TODAY, Date.now()),
        Date.now()) + '）', SNOOZE_LATER_TODAY)
      this.snoozeOption('明天（' + snoozeUntilLabel(snoozeUntil(SNOOZE_TOMORROW, Date.now()),
        Date.now()) + '）', SNOOZE_TOMORROW)
      this.snoozeOption('周一（' + snoozeUntilLabel(snoozeUntil(SNOOZE_MONDAY, Date.now()),
        Date.now()) + '）', SNOOZE_MONDAY)
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 16, bottom: 24 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  bodyView() {
    Scroll(this.scroller) {
      Column({ space: 14 }) {
        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor($r('app.color.error_surface'))
        }
        if (this.loading && this.detail === undefined) {
          Row({ space: 10 }) {
            LoadingProgress().width(22).height(22).color($r('app.color.muted'))
            Text('正在读取…').fontSize(13).fontColor($r('app.color.muted'))
          }
          .width('100%')
          .padding(16)
        }

        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text(this.botName.length > 0 ? '#' + this.current().number + ' · ' + this.botName
              : '#' + this.current().number)
              .fontSize(12)
              .fontColor($r('app.color.faint'))
            Blank()
            if (this.snoozed()) {
              Text('延后到 ' + snoozeUntilLabel(this.current().snoozedUntil, Date.now()))
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(11)
                .backgroundColor($r('app.color.subtle'))
                .onClick((): void => { this.openSheet(SHEET_SNOOZE); })
            } else if (isOpenStatus(this.current().status)) {
              Text('延后')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .padding({ left: 10, right: 10, top: 4, bottom: 4 })
                .borderRadius(11)
                .backgroundColor($r('app.color.subtle'))
                .onClick((): void => { this.openSheet(SHEET_SNOOZE); })
            }
            Text(statusLabel(this.current().status))
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.primary_action'))
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .borderRadius(11)
              .backgroundColor($r('app.color.subtle'))
              .onClick((): void => { this.openSheet(SHEET_STATUS); })
          }
          .width('100%')
          Text(this.current().title)
            .fontSize(19)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .width('100%')
          if (this.current().description.length > 0) {
            this.sectionLabel('描述')
            Text(this.current().description)
              .fontSize(13)
              .fontColor($r('app.color.ink_soft'))
              .width('100%')
          }
          if (this.current().doneMeans.length > 0) {
            this.sectionLabel('完成标准')
            Text(this.current().doneMeans)
              .fontSize(13)
              .fontColor($r('app.color.ink_soft'))
              .width('100%')
          }
          if (this.current().waitText.length > 0) {
            this.sectionLabel('等待')
            Text(this.current().waitText)
              .fontSize(13)
              .fontColor($r('app.color.muted'))
              .width('100%')
          }
          if (this.current().closeNote.length > 0) {
            this.sectionLabel('关闭说明')
            Text(this.current().closeNote)
              .fontSize(13)
              .fontColor($r('app.color.muted'))
              .width('100%')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding(16)
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })

        if (this.current().decisions.length > 0) {
          Column({ space: 10 }) {
            this.sectionLabel('机器人在等你答复')
            if (this.current().questionText.length > 0) {
              Text(this.current().questionText)
                .fontSize(13)
                .fontColor($r('app.color.ink_soft'))
                .width('100%')
            }
            ForEach(this.current().decisions, (decision: BotItemDecisionInfo): void => {
              this.decisionCard(decision)
            }, (decision: BotItemDecisionInfo): string => 'decision|' + decision.question)
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(16)
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })
        }

        Column({ space: 8 }) {
          this.sectionLabel('动态 · 最新在上')
          if (this.detail !== undefined && this.detail.events.length > 0) {
            ForEach(this.newestEvents(), (event: BotItemEventInfo): void => {
              Row({ space: 8 }) {
                Circle().width(6).height(6).fill($r('app.color.faint'))
                Text(event.kind === 'commented' && event.text.length > 0
                  ? event.actorName + '：' + event.text : this.eventLine(event))
                  .fontSize(12)
                  .fontColor($r('app.color.muted'))
                  .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
              .padding({ top: 3, bottom: 3 })
            }, (event: BotItemEventInfo): string => 'event|' + event.id)
          } else {
            Text('还没有动态')
              .fontSize(12)
              .fontColor($r('app.color.faint'))
              .width('100%')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding(16)
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })

        Column({ space: 0 }) {
          TextArea({ text: this.draft, placeholder: '写评论…' })
            .height(80)
            .fontSize(13)
            .width('100%')
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(12)
            .onFocus((): void => { this.revealComposer(); })
            .onChange((value: string): void => { this.draft = value; })
          Button(this.phase === PHASE_SENDING ? '发送中…' : '发送')
            .width('100%')
            .height(42)
            .fontSize(14)
            .fontColor($r('app.color.on_primary_action'))
            .backgroundColor($r('app.color.primary_action'))
            .borderRadius(12)
            .margin({ top: 8 })
            .enabled(this.canSend())
            .opacity(this.canSend() ? 1 : 0.4)
            .onClick((): void => { this.send(this.draft.trim(), ''); })
        }
        .width('100%')
        .padding(16)
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
      }
      .width('100%')
      .padding({ left: 12, right: 12, bottom: 40 + this.bottomInset() })
    }
    .align(Alignment.Top)
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '事项',
        topInset: this.topInset(),
        actionLabel: '刷新',
        actionBusy: this.loading,
        actionEnabled: !this.loading,
        onBack: this.onBack,
        onAction: (): void => { this.load(false); }
      })
      this.bodyView()
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.sheetOpen, this.sheetBody(), {
      height: this.sheetMode === SHEET_SNOOZE ? 320 : (this.waitInputOpen ? 620 : 420),
      dragBar: true,
      backgroundColor: $r('app.color.dialog')
    })
  }
}
