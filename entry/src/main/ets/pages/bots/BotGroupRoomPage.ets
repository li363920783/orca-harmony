/**
 * One bot room: its transcript, the owner's composer, stop, and thread switching.
 * Local members' turns carry the saved reply text, and remote members' asks carry the answer
 * that came back over mail; both render inline under the owner's message.
 */
import { KeyboardAvoidMode } from '@kit.ArkUI';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  BotGroupInfo, BotGroupMessageInfo, BotGroupReading, BotGroupRemoteAskInfo, BotGroupStopResult,
  BotGroupThreadInfo, BotGroupTurnInfo, newGroupMessageId, newGroupThread, readBotGroup,
  renameGroupThread, sendToBotGroup, stopBotGroup
} from '../../orca/app/botGroupsApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { relativeTime } from '../../orca/app/WorkspaceModels';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

@ComponentV2
export struct BotGroupRoomPage {
  @Param groupId: string = '';
  @Param groupName: string = '';
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local group: BotGroupInfo = new BotGroupInfo();
  @Local messages: BotGroupMessageInfo[] = [];
  @Local hasEarlier: boolean = false;
  @Local threadId: string = '';
  @Local draft: string = '';
  @Local sending: boolean = false;
  @Local stopping: boolean = false;
  @Local loadingEarlier: boolean = false;
  @Local busyThread: boolean = false;
  @Local renaming: boolean = false;
  @Local renameDraft: string = '';
  @Local insets: WindowInsets = windowInsets();
  private scroller: Scroller = new Scroller();
  /** The last room read failed: the revision may be stale, so refresh before sending. */
  private staleRevision: boolean = false;
  private restorePending: boolean = false;
  private restoredListener: () => void = (): void => {};

  aboutToAppear(): void {
    try {
      this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    } catch (err) {
      // Older runtimes keep the default avoid mode.
    }
    this.restoredListener = (): void => { this.onRestored(); };
    this.service.onRestored(this.restoredListener);
    this.load();
  }

  aboutToDisappear(): void {
    this.service.offRestored(this.restoredListener);
  }

  private onRestored(): void {
    if (!this.service.isConnected()) {
      return;
    }
    if (this.loading) {
      this.restorePending = true;
      return;
    }
    this.load();
  }

  private runPendingRestore(): void {
    if (!this.restorePending || this.loading || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
    this.load();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private bottomPad(): number {
    return this.getUIContext().px2vp(this.insets.bottom);
  }

  private async load(): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return;
    }
    this.loading = true;
    try {
      const reading = await readBotGroup(this.service, this.hostId, this.groupId, this.threadId, 0);
      this.apply(reading);
      this.staleRevision = false;
      this.errorText = '';
    } catch (err) {
      this.staleRevision = true;
      this.errorText = '读取房间失败：' + hostErrorText(err);
    }
    this.loading = false;
    this.runPendingRestore();
  }

  private apply(reading: BotGroupReading): void {
    this.group = reading.group;
    this.messages = reading.messages;
    this.hasEarlier = reading.hasEarlier;
  }

  private async earlier(): Promise<void> {
    if (this.loadingEarlier || this.messages.length === 0) {
      return;
    }
    this.loadingEarlier = true;
    try {
      const reading = await readBotGroup(this.service, this.hostId, this.groupId, this.threadId,
        this.messages[0].sequence);
      const older: BotGroupMessageInfo[] = reading.messages;
      for (let i = 0; i < this.messages.length; i++) {
        older.push(this.messages[i]);
      }
      this.messages = older;
      this.hasEarlier = reading.hasEarlier;
      this.group = reading.group;
    } catch (err) {
      this.errorText = '读取更早消息失败：' + hostErrorText(err);
    }
    this.loadingEarlier = false;
  }

  private async send(): Promise<void> {
    const text = this.draft.trim();
    if (this.sending || text.length === 0) {
      return;
    }
    this.sending = true;
    this.errorText = '';
    // If the revision may have moved (a refresh failed earlier), re-read it before sending so
    // the host does not reject the write as stale.
    if (this.staleRevision) {
      const refreshed = await this.refresh();
      if (!refreshed) {
        this.errorText = '无法刷新房间最新状态，请稍后再发送';
        this.sending = false;
        return;
      }
    }
    try {
      const posted = await sendToBotGroup(this.service, this.hostId, this.groupId,
        this.group.revision, this.threadId, newGroupMessageId(), text);
      this.messages.push(posted);
      this.messages = this.messages.slice();
      this.draft = '';
      this.scroller.scrollEdge(Edge.Bottom);
    } catch (err) {
      this.errorText = '发送失败：' + hostErrorText(err);
      this.sending = false;
      return;
    }
    // The message is on the host; a failed refresh leaves staleRevision set for the next send.
    const refreshed = await this.refresh();
    if (!refreshed) {
      this.errorText = '消息已发送，但刷新房间失败，下次发送前会自动重新读取';
    }
    this.sending = false;
  }

  private async refresh(): Promise<boolean> {
    try {
      const reading = await readBotGroup(this.service, this.hostId, this.groupId, this.threadId, 0);
      this.apply(reading);
      this.staleRevision = false;
      return true;
    } catch (err) {
      // A failed refresh leaves the transcript already on screen, but the revision is suspect.
      this.staleRevision = true;
      return false;
    }
  }

  private async stop(): Promise<void> {
    if (this.stopping) {
      return;
    }
    this.stopping = true;
    this.errorText = '';
    let failure = '';
    try {
      const results: BotGroupStopResult[] = await stopBotGroup(this.service, this.hostId,
        this.groupId, this.threadId, '');
      const refused: string[] = [];
      for (let i = 0; i < results.length; i++) {
        if (!results[i].ok && results[i].refusal.length > 0) {
          refused.push(results[i].refusal);
        }
      }
      if (refused.length > 0) {
        failure = '停止失败：' + refused.join('；');
      }
      await this.refresh();
    } catch (err) {
      failure = '停止失败：' + hostErrorText(err);
    }
    this.errorText = failure;
    this.stopping = false;
  }

  private async startThread(): Promise<void> {
    if (this.busyThread) {
      return;
    }
    this.busyThread = true;
    this.errorText = '';
    try {
      const thread: BotGroupThreadInfo = await newGroupThread(this.service, this.hostId,
        this.groupId);
      this.threadId = thread.id;
      await this.load();
    } catch (err) {
      this.errorText = '开新话题失败：' + hostErrorText(err);
    }
    this.busyThread = false;
  }

  private async rename(): Promise<void> {
    const title = this.renameDraft.trim();
    if (this.busyThread || title.length === 0) {
      return;
    }
    this.busyThread = true;
    try {
      await renameGroupThread(this.service, this.hostId, this.groupId, this.threadId, title);
      this.renaming = false;
      this.renameDraft = '';
      await this.refresh();
    } catch (err) {
      this.errorText = '改名失败：' + hostErrorText(err);
    }
    this.busyThread = false;
  }

  private threadTitle(): string {
    for (let i = 0; i < this.group.threads.length; i++) {
      if (this.group.threads[i].id === this.threadId && this.group.threads[i].title.length > 0) {
        return this.group.threads[i].title;
      }
    }
    return this.threadId.length > 0 ? '当前话题' : '主要话题';
  }

  @Builder
  turnChip(turn: BotGroupTurnInfo) {
    Row({ space: 6 }) {
      Text(turn.botName.length > 0 ? turn.botName : turn.botId)
        .fontSize(11)
        .fontColor($r('app.color.muted'))
      if (turn.error.length > 0) {
        Text('失败')
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
      } else if (turn.running) {
        Text('正在回复…')
          .fontSize(11)
          .fontColor($r('app.color.primary_action'))
      } else {
        Text('已回复')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
      }
    }
    .padding({ left: 8, right: 8, top: 4, bottom: 4 })
    .borderRadius(8)
    .backgroundColor($r('app.color.subtle'))
  }

  /** One local member's turn: its state line plus the reply text the host stored on the turn. */
  @Builder
  turnBlock(turn: BotGroupTurnInfo) {
    Column({ space: 6 }) {
      this.turnChip(turn)
      if (turn.reply.length > 0) {
        Text(turn.reply)
          .fontSize(14)
          .lineHeight(20)
          .fontColor($r('app.color.ink'))
          .width('100%')
      }
      if (turn.error.length > 0) {
        Text(turn.error)
          .fontSize(12)
          .fontColor($r('app.color.error_text'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(10)
    .borderRadius(12)
    .backgroundColor($r('app.color.subtle'))
    .alignItems(HorizontalAlign.Start)
  }

  /** One bot on another computer: its remote ask and the answer that came back over mail. */
  @Builder
  remoteAskBlock(ask: BotGroupRemoteAskInfo) {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        Text(ask.name.length > 0 ? ask.name : ask.botId)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
        if (ask.computer.length > 0) {
          Text(ask.computer)
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        if (ask.state === 'failed' || ask.error.length > 0) {
          Text('失败')
            .fontSize(11)
            .fontColor($r('app.color.error_text'))
        } else if (ask.replyKind === 'answer') {
          Text('已回复')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
        } else if (ask.state === 'sent') {
          Text('已送达')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
        } else {
          Text('正在等待回复…')
            .fontSize(11)
            .fontColor($r('app.color.primary_action'))
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      if (ask.replyKind === 'answer' && ask.replyText.length > 0) {
        Text(ask.replyText)
          .fontSize(14)
          .lineHeight(20)
          .fontColor($r('app.color.ink'))
          .width('100%')
      }
      if (ask.error.length > 0) {
        Text(ask.error)
          .fontSize(12)
          .fontColor($r('app.color.error_text'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(10)
    .borderRadius(12)
    .backgroundColor($r('app.color.subtle'))
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  messageCard(message: BotGroupMessageInfo) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(message.authorKind === 'owner' ? '我'
          : (message.authorName.length > 0 ? message.authorName : '机器人'))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Text(relativeTime(message.createdAt))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
      }
      .width('100%')

      Text(message.text)
        .fontSize(14)
        .fontColor($r('app.color.ink'))
        .width('100%')

      if (message.turns.length > 0) {
        Column({ space: 6 }) {
          ForEach(message.turns, (turn: BotGroupTurnInfo): void => {
            this.turnBlock(turn)
          }, (turn: BotGroupTurnInfo): string => 't|' + message.id + '|' + turn.operationId
            + '|' + turn.running + '|' + turn.hasReply + '|' + turn.reply.length + '|' + turn.error)
        }
        .width('100%')
      }

      if (message.remoteAsks.length > 0) {
        Column({ space: 6 }) {
          ForEach(message.remoteAsks, (ask: BotGroupRemoteAskInfo): void => {
            this.remoteAskBlock(ask)
          }, (ask: BotGroupRemoteAskInfo): string => 'r|' + message.id + '|' + ask.requestId
            + '|' + ask.state + '|' + ask.replyKind + '|' + ask.replyText.length + '|' + ask.error)
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  composer() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.threadTitle())
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.busyThread ? '正在开新话题…' : '开新话题')
          .fontSize(12)
          .fontColor($r('app.color.primary_action'))
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .opacity(this.busyThread ? 0.4 : 1)
          .onClick((): void => { this.startThread(); })
        if (this.threadId.length > 0) {
          Text('改名')
            .fontSize(12)
            .fontColor($r('app.color.primary_action'))
            .padding({ left: 8, right: 8, top: 4, bottom: 4 })
            .opacity(this.busyThread ? 0.4 : 1)
            .onClick((): void => {
              if (this.busyThread) {
                return;
              }
              this.renameDraft = this.threadTitle();
              this.renaming = true;
            })
        }
      }
      .width('100%')

      if (this.renaming) {
        Row({ space: 8 }) {
          TextInput({ text: this.renameDraft, placeholder: '话题名字' })
            .height(38)
            .fontSize(13)
            .layoutWeight(1)
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(10)
            .onChange((value: string): void => { this.renameDraft = value; })
          Button(this.busyThread ? '保存中' : '保存')
            .height(38)
            .fontSize(13)
            .backgroundColor($r('app.color.primary_action'))
            .fontColor($r('app.color.on_primary_action'))
            .borderRadius(10)
            .enabled(!this.busyThread && this.renameDraft.trim().length > 0)
            .onClick((): void => { this.rename(); })
          Button('取消')
            .height(38)
            .fontSize(13)
            .backgroundColor($r('app.color.subtle'))
            .fontColor($r('app.color.ink'))
            .borderRadius(10)
            .onClick((): void => {
              this.renaming = false;
              this.errorText = '';
            })
        }
        .width('100%')
      }

      Row({ space: 8 }) {
        TextInput({ text: this.draft, placeholder: '说点什么…' })
          .height(42)
          .fontSize(14)
          .layoutWeight(1)
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(12)
          .onChange((value: string): void => { this.draft = value; })
          .onSubmit((): void => { this.send(); })
        Button(this.sending ? '发送中' : '发送')
          .height(42)
          .fontSize(13)
          .padding({ left: 16, right: 16 })
          .backgroundColor($r('app.color.primary_action'))
          .fontColor($r('app.color.on_primary_action'))
          .borderRadius(12)
          .enabled(!this.sending && this.draft.trim().length > 0)
          .onClick((): void => { this.send(); })
        Button(this.stopping ? '停止中' : '停止')
          .height(42)
          .fontSize(13)
          .padding({ left: 12, right: 12 })
          .backgroundColor($r('app.color.subtle'))
          .fontColor($r('app.color.ink'))
          .borderRadius(12)
          .enabled(!this.stopping)
          .onClick((): void => { this.stop(); })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 8, bottom: 12 + this.bottomPad() })
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: this.group.name.length > 0 ? this.group.name : this.groupName,
        topInset: this.topInset(),
        actionLabel: '',
        onBack: this.onBack
      })

      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize(12)
          .fontColor($r('app.color.error_text'))
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.error_surface'))
      }

      List({ scroller: this.scroller, space: 10 }) {
        if (this.hasEarlier) {
          ListItem() {
            Row({ space: 8 }) {
              LoadingProgress().width(18).height(18).color($r('app.color.muted'))
              Text(this.loadingEarlier ? '读取中…' : '读取更早的消息')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)
            .padding(8)
            .onClick((): void => { this.earlier(); })
          }
        }
        if (this.loading) {
          ListItem() {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取房间…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .padding(16)
          }
        } else if (this.messages.length === 0) {
          ListItem() {
            Text('还没有发言。先在下面说一句，房间里的机器人都会看到。')
              .fontSize(13)
              .fontColor($r('app.color.muted'))
              .width('100%')
              .padding(16)
              .borderRadius(BOT_CARD_RADIUS)
              .backgroundColor($r('app.color.subtle'))
          }
        } else {
          ForEach(this.messages, (message: BotGroupMessageInfo): void => {
            ListItem() {
              this.messageCard(message)
            }
          }, (message: BotGroupMessageInfo): string => 'm|' + message.id)
        }
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: 12, right: 12, top: 8 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      this.composer()
    }
    .width('100%')
    .height('100%')
  }
}
