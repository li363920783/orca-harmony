/**
 * The bot's chats, one row each, with their workers under the ones opened: `bots.chatTree`
 * for the read, `bots.chat.reset` for a fresh Home Chat, `bots.chats.seen` on open.
 */
import { promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AgentSession, BotRow, relativeTime, SessionRef } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  BotChatHit, BotChatNode, BotChatSearchResult, BotWorker, chatDeleteRefusalText, chatRunningCount,
  chatSessionId, chatWaitingCount, deleteBotChat, markBotChatsSeen, orderBotChats,
  paneKeySessionId, readBotChatTree, resetBotHomeChat, searchBotChats, startBotSideChat
} from '../../orca/app/botChatTreeApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { StateMark } from '../../orca/ui/StatusDot';
import { AgentStatusMark } from '../../orca/ui/AgentMark';
import { GLASS_BLUR, glassSurface, PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';
import { BOT_CARD_RADIUS } from './BotPageHeader';

/** How many finished workers a chat shows before 查看更多. */
const FINISHED_SHOWN: number = 2;
/** The host's own step for one more page. */
const FINISHED_STEP: number = 8;
/** Hosts before this refuse agentSession.delete from a paired phone. */
const DELETE_PHONE_CAPABILITY: string = 'agent-session.delete.phone.v1';
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
/** Chat live state and running workers change quickly; poll quietly while this panel is open. */
const CHAT_POLL_MS: number = 4000;

function sameWorkers(a: BotWorker[], b: BotWorker[]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    const x = a[i];
    const y = b[i];
    if (x.key !== y.key || x.state !== y.state || x.title !== y.title
      || x.startedAt !== y.startedAt || x.settledAt !== y.settledAt
      || x.summary !== y.summary || x.branch !== y.branch) {
      return false;
    }
  }
  return true;
}

function sameChats(a: BotChatNode[], b: BotChatNode[]): boolean {
  if (a.length !== b.length) {
    return false;
  }
  for (let i = 0; i < a.length; i++) {
    const x = a[i];
    const y = b[i];
    if (x.chatId !== y.chatId || x.title !== y.title || x.live !== y.live
      || x.lastActiveAt !== y.lastActiveAt || x.unread !== y.unread || x.unseen !== y.unseen
      || x.closed !== y.closed || x.preview !== y.preview
      || x.runningTotal !== y.runningTotal || x.finishedTotal !== y.finishedTotal
      || x.failedTotal !== y.failedTotal || x.running.length !== y.running.length
      || x.finished.length !== y.finished.length
      || !sameWorkers(x.running, y.running) || !sameWorkers(x.finished, y.finished)) {
      return false;
    }
  }
  return true;
}

/** The mark a worker's host state draws: working / permission / done, hollow otherwise. */
function workerMarkState(state: string): string {
  if (state === 'running' || state === 'asking-bot') {
    return 'working';
  }
  if (state === 'needs-you') {
    return 'permission';
  }
  if (state === 'done') {
    return 'done';
  }
  return '';
}

function workerStateLabel(state: string): string {
  if (state === 'running') {
    return '在跑';
  }
  if (state === 'needs-you') {
    return '需要你';
  }
  if (state === 'asking-bot') {
    return '询问中';
  }
  if (state === 'unreachable') {
    return '状态未知';
  }
  if (state === 'failed') {
    return '失败';
  }
  return '已完成';
}

/** How long a worker has run, or how long it took. */
function workerSpan(worker: BotWorker): string {
  if (worker.startedAt <= 0) {
    return '';
  }
  const end = worker.settledAt > 0 ? worker.settledAt : Date.now();
  const minutes = Math.floor((end - worker.startedAt) / 60000);
  if (minutes < 1) {
    return '不到 1 分钟';
  }
  if (minutes < 60) {
    return minutes + ' 分钟';
  }
  const hours = Math.floor(minutes / 60);
  if (hours < 24) {
    return hours + ' 小时';
  }
  return Math.floor(hours / 24) + ' 天';
}

function workerNoteLabel(note: string): string {
  if (note === 'handed-over') {
    return '已交接';
  }
  if (note === 'from-closed-chat') {
    return '来自已关闭会话';
  }
  if (note === 'automation-terminal') {
    return '自动化终端';
  }
  return '';
}

function chatName(chat: BotChatNode, botName: string): string {
  if (chat.origin === 'home') {
    return botName;
  }
  if (chat.title.length > 0) {
    return chat.title;
  }
  if (chat.originLabel.length > 0) {
    return chat.originLabel;
  }
  return chat.origin;
}

/** The one line under a chat's name: what it is doing, how much waits, or what it last said. */
function chatLine(chat: BotChatNode): string {
  if (chat.closed) {
    return '已关闭';
  }
  if (chat.live === 'replying') {
    return '正在回复';
  }
  const waiting = chatWaitingCount(chat);
  const running = chatRunningCount(chat);
  if (waiting > 0 && running > 0) {
    return waiting + ' 需要你 · ' + running + ' 在跑';
  }
  if (waiting > 0) {
    return waiting + ' 需要你';
  }
  if (running > 0) {
    return running + ' 在跑';
  }
  if (chat.preview.length > 0) {
    return chat.preview;
  }
  if (chat.live === 'needs-you') {
    return '需要你';
  }
  return chat.originLabel.length > 0 ? chat.originLabel : '';
}

@ComponentV2
export struct BotChatsSection {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  /** The bot's own folder: the workspace each chat opens in. */
  @Param folderWorkspaceId: string = '';
  @Param agent: string = '';
  @Event onOpenSession: (ref: SessionRef) => void = (ref: SessionRef): void => {};

  @Local chats: BotChatNode[] = [];
  @Local loading: boolean = true;
  @Local errorText: string = '';
  /** Chats whose workers are shown; every other chat is a single row. */
  @Local expanded: string[] = [];
  /** How many finished workers each chat shows, grown by one page at a time. */
  @Local shownFinished: Map<string, number> = new Map<string, number>();
  @Local pagingChatId: string = '';
  @Local resetting: boolean = false;
  @Local deletingChatId: string = '';
  @Local pressedKey: string = '';
  /** Non-empty switches the card from the tree to what the host matched. */
  @Local query: string = '';
  @Local hits: BotChatHit[] = [];
  @Local moreHits: number = 0;
  @Local searching: boolean = false;
  private pollTimer: number = -1;
  private polling: boolean = false;
  private searchSeq: number = 0;
  private restorePending: boolean = false;
  private restoredListener: () => void = (): void => {};

  aboutToAppear(): void {
    this.restoredListener = (): void => { this.onRestored(); };
    this.service.onRestored(this.restoredListener);
    this.load();
    this.startChatPoll();
  }

  aboutToDisappear(): void {
    this.service.offRestored(this.restoredListener);
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private onRestored(): void {
    if (!this.service.isConnected()) {
      return;
    }
    if (this.loading || this.deletingChatId.length > 0 || this.resetting) {
      this.restorePending = true;
      return;
    }
    this.load();
  }

  private runPendingRestore(): void {
    if (!this.restorePending || this.loading || this.deletingChatId.length > 0 || this.resetting
      || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
    this.load();
  }

  private startChatPoll(): void {
    if (this.pollTimer !== -1) {
      return;
    }
    this.pollTimer = setInterval((): void => {
      if (!this.service.isConnected() || this.polling || this.loading
        || this.query.trim().length > 0 || this.deletingChatId.length > 0 || this.resetting) {
        return;
      }
      this.pollChats();
    }, CHAT_POLL_MS);
  }

  /** Quiet refresh: keeps expanded chats and paging, only reassigns when the tree changed. */
  private chatKey(chat: BotChatNode): string {
    let key = 'c|' + chat.chatId + '|' + chat.unread + '|' + chat.closed + '|' + chat.live
      + '|' + chat.runningTotal + '|' + chat.finished.length + '|' + chat.failedTotal
      + '|' + chat.preview + '|' + (chat.unseen ? '1' : '0') + '|'
      + (this.isExpanded(chat.chatId) ? '1' : '0') + '|';
    for (let i = 0; i < chat.running.length; i++) {
      key += chat.running[i].key + ':' + chat.running[i].state + ';';
    }
    return key;
  }

  private async pollChats(): Promise<void> {
    if (this.polling) {
      return;
    }
    this.polling = true;
    const startedAt = Date.now();
    try {
      const next = await readBotChatTree(this.service, this.hostId, this.bot.id, '', 0, '');
      const changed = !sameChats(this.chats, next);
      if (changed) {
        this.chats = next;
      }
      hilog.info(DOMAIN, TAG,
        'timing bot_chats_poll changed=%{public}s ui_ms=%{public}d chats=%{public}d',
        changed ? 'true' : 'false', Date.now() - startedAt, next.length);
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'bot chats poll failed: %{public}s',
        err instanceof Error ? err.message : 'unknown');
    }
    this.polling = false;
  }

  private async load(): Promise<void> {
    this.loading = true;
    try {
      this.chats = await readBotChatTree(this.service, this.hostId, this.bot.id, '', 0, '');
      const home = this.homeChat();
      if (home !== undefined) {
        this.expanded = [home.chatId];
      }
      this.errorText = '';
      this.loading = false;
      this.runPendingRestore();
    } catch (err) {
      // A cold start mounts this card before the socket is up; one retry covers it.
      setTimeout((): void => { this.retry(); }, 1200);
    }
  }

  private async retry(): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      return;
    }
    try {
      this.chats = await readBotChatTree(this.service, this.hostId, this.bot.id, '', 0, '');
      const home = this.homeChat();
      if (home !== undefined) {
        this.expanded = [home.chatId];
      }
      this.errorText = '';
    } catch (err) {
      // An older host has no `bots.chatTree`; the rest of the hub still works without it.
      this.errorText = '';
    }
    this.loading = false;
  }

  private homeChat(): BotChatNode | undefined {
    for (let i = 0; i < this.chats.length; i++) {
      if (this.chats[i].origin === 'home' && !this.chats[i].closed) {
        return this.chats[i];
      }
    }
    return undefined;
  }

  private isExpanded(chatId: string): boolean {
    return this.expanded.indexOf(chatId) >= 0;
  }

  private toggleExpanded(chatId: string): void {
    const next: string[] = [];
    const remove = this.isExpanded(chatId);
    for (let i = 0; i < this.expanded.length; i++) {
      if (this.expanded[i] !== chatId) {
        next.push(this.expanded[i]);
      }
    }
    if (!remove) {
      next.push(chatId);
    }
    this.expanded = next;
  }

  private shownCount(chat: BotChatNode): number {
    const count = this.shownFinished.get(chat.chatId);
    return count !== undefined ? count : FINISHED_SHOWN;
  }

  /** The host pages finished workers by their settle time, resuming after the last one shown. */
  private async showMoreFinished(chat: BotChatNode): Promise<void> {
    if (this.pagingChatId.length > 0) {
      return;
    }
    const last = chat.finished[chat.finished.length - 1];
    if (last === undefined) {
      return;
    }
    this.pagingChatId = chat.chatId;
    try {
      const at = last.settledAt > 0 ? last.settledAt : last.startedAt;
      const page = await readBotChatTree(this.service, this.hostId, this.bot.id, chat.chatId, at, last.key);
      if (page.length > 0 && page[0].chatId === chat.chatId) {
        this.chats = this.grownChats(chat.chatId, page[0].finished);
        const shown = new Map<string, number>(this.shownFinished);
        shown.set(chat.chatId, this.shownCount(chat) + FINISHED_STEP);
        this.shownFinished = shown;
      }
    } catch (err) {
      this.errorText = '读取更多失败：' + hostErrorText(err);
    }
    this.pagingChatId = '';
  }

  /** This chat with the page's workers appended; every other chat unchanged. */
  private grownChats(chatId: string, more: BotWorker[]): BotChatNode[] {
    const next: BotChatNode[] = [];
    for (let i = 0; i < this.chats.length; i++) {
      const chat = this.chats[i];
      if (chat.chatId !== chatId) {
        next.push(chat);
        continue;
      }
      const finished: BotWorker[] = [];
      for (let j = 0; j < chat.finished.length; j++) {
        finished.push(chat.finished[j]);
      }
      for (let j = 0; j < more.length; j++) {
        finished.push(more[j]);
      }
      const grown = new BotChatNode();
      grown.chatId = chat.chatId;
      grown.title = chat.title;
      grown.origin = chat.origin;
      grown.originLabel = chat.originLabel;
      grown.live = chat.live;
      grown.liveSessionId = chat.liveSessionId;
      grown.lastActiveAt = chat.lastActiveAt;
      grown.unread = chat.unread;
      grown.closed = chat.closed;
      grown.unseen = chat.unseen;
      grown.preview = chat.preview;
      grown.run = chat.run;
      grown.running = chat.running;
      grown.runningTotal = chat.runningTotal;
      grown.finished = finished;
      grown.finishedTotal = chat.finishedTotal;
      grown.failedTotal = chat.failedTotal;
      next.push(grown);
    }
    return next;
  }

  private refFor(sessionId: string, title: string, workspaceId: string, agentName: string): SessionRef {
    const agent = new AgentSession();
    agent.agent = agentName;
    agent.agentType = agentName;
    agent.sessionId = sessionId;
    agent.title = title;
    agent.state = 'structured';
    agent.structured = true;
    const ref = new SessionRef();
    ref.workspaceId = workspaceId;
    ref.workspaceName = this.bot.name;
    ref.hostId = this.bot.hostId;
    ref.agent = agent;
    return ref;
  }

  /** One chat's conversation, opened in the bot's own folder workspace. */
  private openChatSession(chat: BotChatNode): void {
    const ref = this.refFor(chatSessionId(chat), chatName(chat, this.bot.name),
      this.folderWorkspaceId.length > 0 ? 'folder:' + this.folderWorkspaceId : '', this.agent);
    // No reveal on this client: opening the thread is what marks it seen.
    markBotChatsSeen(this.service, this.hostId, [chatSessionId(chat)]).catch((): void => {});
    this.onOpenSession(ref);
  }

  private canOpenWorker(worker: BotWorker): boolean {
    return paneKeySessionId(worker.paneKey).length > 0 &&
      (worker.placedWorktreeId.length > 0 || worker.worktreeId.length > 0);
  }

  /**
   * A worker opens only when the host gave the pane key the phone needs. The desktop finds
   * a worker by dispatchId through `agentSession.reveal`, which this client does not call,
   * so such a row stays plain.
   */
  private openWorker(worker: BotWorker): void {
    if (!this.canOpenWorker(worker)) {
      return;
    }
    const worktreeId = worker.placedWorktreeId.length > 0 ? worker.placedWorktreeId : worker.worktreeId;
    const agentName = worker.agent.length > 0 ? worker.agent : this.agent;
    this.onOpenSession(this.refFor(paneKeySessionId(worker.paneKey), worker.title, worktreeId, agentName));
  }

  /** A fresh side chat with the bot's own agent; the home chat keeps its own thread. */
  private async startSideChat(): Promise<void> {
    if (this.resetting) {
      return;
    }
    this.resetting = true;
    this.errorText = '';
    try {
      const sessionId = await startBotSideChat(this.service, this.hostId, this.bot.id, this.agent);
      await this.load();
      if (sessionId.length > 0) {
        const chat = new BotChatNode();
        chat.chatId = sessionId;
        chat.origin = 'side';
        chat.title = this.bot.name;
        this.openChatSession(chat);
      }
    } catch (err) {
      this.errorText = '开始新对话失败：' + hostErrorText(err);
    }
    this.resetting = false;
  }

  private confirmReset(): void {
    if (this.resetting) {
      return;
    }
    AlertDialog.show({
      title: '开始新的主页聊天？',
      message: this.bot.name + '的灵魂和记忆都还在，只是不再保留这段对话。',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: (): void => {}
      },
      secondaryButton: {
        value: '开始新的',
        action: (): void => { this.reset(); }
      }
    });
  }

  private async reset(): Promise<void> {
    if (this.resetting) {
      return;
    }
    this.resetting = true;
    this.errorText = '';
    try {
      const sessionId = await resetBotHomeChat(this.service, this.hostId, this.bot.id);
      await this.load();
      promptAction.showToast({ message: '已开始新的主页聊天' });
      const home = this.homeChat();
      if (home !== undefined) {
        this.openChatSession(home);
      } else if (sessionId.length > 0) {
        const chat = new BotChatNode();
        chat.chatId = sessionId;
        chat.origin = 'home';
        chat.title = this.bot.name;
        this.openChatSession(chat);
      }
    } catch (err) {
      this.errorText = '开始新聊天失败：' + hostErrorText(err);
    }
    this.resetting = false;
  }

  private async search(text: string): Promise<void> {
    this.query = text;
    const seq = ++this.searchSeq;
    const trimmed = text.trim();
    if (trimmed.length === 0) {
      this.hits = [];
      this.moreHits = 0;
      this.searching = false;
      return;
    }
    this.searching = true;
    try {
      const found: BotChatSearchResult =
        await searchBotChats(this.service, this.hostId, this.bot.id, trimmed);
      if (seq !== this.searchSeq || trimmed !== this.query.trim()) {
        return;
      }
      this.hits = found.hits;
      this.moreHits = found.more;
      this.errorText = '';
    } catch (err) {
      if (seq !== this.searchSeq || trimmed !== this.query.trim()) {
        return;
      }
      this.hits = [];
      this.moreHits = 0;
      this.errorText = '搜索失败：' + hostErrorText(err);
    }
    if (seq === this.searchSeq) {
      this.searching = false;
    }
  }

  /** The host takes a phone's delete, and this chat is one the host will delete. */
  private canDeleteChat(chat: BotChatNode): boolean {
    const caps = this.service.hostCapabilities(this.hostId);
    if (caps.indexOf(DELETE_PHONE_CAPABILITY) < 0) {
      return false;
    }
    return chat.run === undefined && !(chat.origin === 'home' && !chat.closed);
  }

  private confirmDeleteChat(chat: BotChatNode): void {
    if (!this.canDeleteChat(chat) || this.deletingChatId.length > 0) {
      return;
    }
    AlertDialog.show({
      title: '删除这个会话？',
      message: '它会在电脑上被永久删除，没办法恢复。',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: (): void => {}
      },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.danger'),
        action: (): void => { this.deleteChat(chat); }
      }
    });
  }

  private async deleteChat(chat: BotChatNode): Promise<void> {
    if (this.deletingChatId.length > 0) {
      return;
    }
    this.deletingChatId = chat.chatId;
    this.errorText = '';
    // The host stops a long turn before it deletes, so the wait is the host's, not a bug.
    promptAction.showToast({ message: '正在删除会话…' });
    let refusal = '';
    let failure = '';
    try {
      refusal = await deleteBotChat(this.service, this.hostId, chat.chatId);
    } catch (err) {
      failure = '删除会话失败：' + hostErrorText(err);
    }
    if (failure.length > 0) {
      this.deletingChatId = '';
      this.errorText = failure;
      promptAction.showToast({ message: failure });
      this.runPendingRestore();
      return;
    }
    if (refusal.length > 0) {
      promptAction.showToast({ message: chatDeleteRefusalText(refusal), duration: 2400 });
      this.deletingChatId = '';
      this.runPendingRestore();
      return;
    }
    promptAction.showToast({ message: '会话已删除' });
    await this.load();
    if (this.errorText.length > 0) {
      this.errorText = '会话已删除，但刷新列表失败：' + this.errorText;
    }
    this.deletingChatId = '';
    this.runPendingRestore();
  }

  /** The desktop's chat row menu: open, and delete where the host takes a phone's delete. */
  @Builder
  chatMenu(chat: BotChatNode) {
    Menu() {
      MenuItem({ content: '打开' })
        .onClick((): void => { this.openChatSession(chat); })
      if (this.canDeleteChat(chat)) {
        MenuItem({ content: this.deletingChatId === chat.chatId ? '正在删除…' : '删除会话' })
          .enabled(this.deletingChatId.length === 0)
          .onClick((): void => { this.confirmDeleteChat(chat); })
      }
    }
  }

  @Builder
  workerLine(worker: BotWorker) {
    Row({ space: 9 }) {
      StateMark({ state: workerMarkState(worker.state), diameter: 7 })
      Column({ space: 1 }) {
        Row({ space: 6 }) {
          Text(worker.title.length > 0 ? worker.title : worker.key)
            .fontSize(13)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(workerSpan(worker))
            .fontSize(10)
            .fontColor($r('app.color.faint'))
        }
        .width('100%')
        Text(workerStateLabel(worker.state) +
          (workerNoteLabel(worker.note).length > 0 ? ' · ' + workerNoteLabel(worker.note) : '') +
          (worker.branch.length > 0 ? ' · ' + worker.branch : ''))
          .fontSize(10)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 42, right: 16, top: 5, bottom: 5 })
    .opacity(this.canOpenWorker(worker) ? 1 : 0.75)
    .onClick((): void => { this.openWorker(worker); })
  }

  @Builder
  chatRow(chat: BotChatNode) {
    Column({ space: 0 }) {
      Row({ space: 10 }) {
        Stack() {
          AgentStatusMark({
            agent: this.agent.length > 0 ? this.agent : this.bot.agent,
            state: chat.live === 'replying' ? 'working' : (chat.live === 'needs-you' ? 'permission' : ''),
            markSize: 18
          })
        }
        .width(24)
        .height(24)
        .alignContent(Alignment.Top)
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(chatName(chat, this.bot.name))
              .fontSize(14)
              .fontWeight(chat.unread ? FontWeight.Bold : FontWeight.Normal)
              .fontColor($r('app.color.ink'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            if (chat.unseen) {
              Text('New')
                .fontSize(9)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.on_primary_action'))
                .padding({ left: 5, right: 5, top: 1, bottom: 1 })
                .borderRadius(6)
                .backgroundColor($r('app.color.primary_action'))
            }
          }
          .width('100%')
          Text(chatLine(chat))
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(relativeTime(chat.lastActiveAt))
          .fontSize(10)
          .fontColor($r('app.color.faint'))
        SymbolGlyph(this.isExpanded(chat.chatId)
          ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
          .fontSize(12)
          .fontColor([$r('app.color.faint')])
          .padding(6)
          .onClick((): void => { this.toggleExpanded(chat.chatId); })
      }
      .width('100%')
      .constraintSize({ minHeight: 52 })
      .padding({ left: 16, right: 16, top: 6, bottom: 6 })
      .scale({
        x: this.pressedKey === 'c' + chat.chatId ? PRESS_SCALE : 1,
        y: this.pressedKey === 'c' + chat.chatId ? PRESS_SCALE : 1
      })
      .animation({ curve: SPRING_SOFT })
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down) {
          this.pressedKey = 'c' + chat.chatId;
        } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          this.pressedKey = '';
        }
      })
      .onClick((): void => { this.openChatSession(chat); })
      .bindContextMenu(this.chatMenu(chat), ResponseType.LongPress)

      if (this.isExpanded(chat.chatId)) {
        ForEach(chat.running, (worker: BotWorker): void => {
          this.workerLine(worker);
        }, (worker: BotWorker): string => chat.chatId + '|r|' + worker.key + '|' + worker.state)
        ForEach(chat.finished.slice(0, Math.min(this.shownCount(chat), chat.finished.length)),
          (worker: BotWorker): void => {
            this.workerLine(worker);
          }, (worker: BotWorker): string => chat.chatId + '|f|' + worker.key + '|' + worker.state)
        if (chat.running.length === 0 && chat.finished.length === 0 && !chat.closed) {
          Text(chat.run !== undefined && chat.run.worktreeId.length === 0
            ? '这次自动化没有留工作区，去电脑上的「自动化」里看'
            : '还没有派过活')
            .fontSize(10)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .padding({ left: 42, right: 16, top: 4, bottom: 6 })
        } else if (chat.finished.length < chat.finishedTotal) {
          Text(this.pagingChatId === chat.chatId
            ? '读取中…'
            : '查看更多（还有 ' + (chat.finishedTotal - chat.finished.length) + ' 个）')
            .fontSize(11)
            .fontColor($r('app.color.primary_action'))
            .width('100%')
            .padding({ left: 42, right: 16, top: 4, bottom: 8 })
            .onClick((): void => { this.showMoreFinished(chat); })
        }
      }
    }
    .width('100%')
  }

  build() {
    Column({ space: 0 }) {
      Row() {
        Text('会话')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
        if (this.resetting) {
          LoadingProgress().width(18).height(18).color($r('app.color.muted'))
        } else {
          Text('新对话')
            .fontSize(11)
            .fontColor($r('app.color.primary_action'))
            .padding({ right: 12 })
            .onClick((): void => { this.startSideChat(); })
          Text('新的主页聊天')
            .fontSize(11)
            .fontColor($r('app.color.primary_action'))
            .onClick((): void => { this.confirmReset(); })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 4 })

      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
          .padding({ left: 16, right: 16, top: 4, bottom: 4 })
      }

      Row({ space: 8 }) {
        TextInput({ text: this.query, placeholder: '搜索会话与派活' })
          .height(36)
          .fontSize(13)
          .layoutWeight(1)
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(12)
          .padding({ left: 12, right: 12 })
          .onChange((value: string): void => { this.search(value); })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 2, bottom: 8 })

      if (this.query.trim().length > 0) {
        if (this.searching) {
          Row({ space: 8 }) {
            LoadingProgress().width(18).height(18).color($r('app.color.muted'))
            Text('正在搜索…').fontSize(12).fontColor($r('app.color.muted'))
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 12 })
        } else if (this.hits.length === 0) {
          Text('没有匹配的会话')
            .fontSize(12)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .padding({ left: 16, right: 16, top: 8, bottom: 12 })
        } else {
          ForEach(this.hits, (hit: BotChatHit): void => {
            this.chatRow(hit.chat);
            if (!hit.chatMatched && hit.workerKeys.length > 0) {
              Text('派活命中 ' + hit.workerKeys.length + ' 个')
                .fontSize(11)
                .fontColor($r('app.color.faint'))
                .width('100%')
                .padding({ left: 42, right: 16, bottom: 6 })
            }
          }, (hit: BotChatHit): string => 'h|' + hit.chat.chatId + '|' + hit.workerKeys.length)
          if (this.moreHits > 0) {
            Text('还有 ' + this.moreHits + ' 个更早的匹配')
              .fontSize(11)
              .fontColor($r('app.color.faint'))
              .width('100%')
              .padding({ left: 16, right: 16, top: 4, bottom: 8 })
          }
        }
      } else if (this.loading) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color($r('app.color.muted'))
          Text('正在读取会话…').fontSize(12).fontColor($r('app.color.muted'))
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 12 })
      } else if (this.chats.length === 0) {
        Text('还没有会话。点「和它聊天」开始第一段。')
          .fontSize(12)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 12 })
      } else {
        ForEach(orderBotChats(this.chats), (chat: BotChatNode): void => {
          this.chatRow(chat);
        }, (chat: BotChatNode): string => this.chatKey(chat))
      }
    }
    .width('100%')
    .padding({ bottom: 10 })
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }
}
