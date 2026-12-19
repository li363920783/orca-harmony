/** One Linear issue: description, editable state/assignee/priority, and comments. */
import { KeyboardAvoidMode, promptAction } from '@kit.ArkUI';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  addLinearIssueComment, epochOf, getLinearIssue, LinearCommentInfo, LinearIssueInfo,
  LinearIssueUpdates, LinearMemberInfo, LinearStateInfo, listTeamMembers, listTeamStates,
  priorityLabel, readIssueComments, stateTint, updateLinearIssue
} from '../../orca/app/tasksApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { relativeTime } from '../../orca/app/WorkspaceModels';
import { AppearancePrefs, appearanceStore, scaled } from '../AppearancePrefs';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from '../bots/BotPageHeader';
import { MarkdownView } from '../chat/Markdown';

const PRIORITY_LABELS: string[] = ['无优先级', '紧急', '高', '中', '低'];

@ComponentV2
export struct TaskDetailPage {
  /** The list row; the page reads the full issue itself. */
  @Param issue: LinearIssueInfo = new LinearIssueInfo();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local refreshing: boolean = false;
  @Local saving: boolean = false;
  @Local sending: boolean = false;
  @Local errorText: string = '';
  @Local detail: LinearIssueInfo | undefined = undefined;
  @Local states: LinearStateInfo[] = [];
  @Local members: LinearMemberInfo[] = [];
  @Local comments: LinearCommentInfo[] = [];
  @Local draft: string = '';
  @Local prefs: AppearancePrefs = appearanceStore();
  @Local insets: WindowInsets = windowInsets();
  /** Only the newest load may write detail/options/comments. */
  private loadSeq: number = 0;
  /** A restore arrived while a load/refresh was in flight; replay it when that pass ends. */
  private restorePending: boolean = false;
  private restoredListener: () => void = (): void => {};

  aboutToAppear(): void {
    try {
      this.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
    } catch (err) {
      // Older runtime: keep the default avoid mode.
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
    if (this.loading || this.refreshing) {
      this.restorePending = true;
      return;
    }
    this.errorText = '';
    this.refresh();
  }

  private runPendingRestore(): void {
    if (!this.restorePending || this.loading || this.refreshing || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
    this.refresh();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private fs(base: number): number {
    return scaled(base, this.prefs.fontScale);
  }

  /** Concrete workspace for this issue; detail calls must not pass 'all'. */
  private workspaceId(): string {
    if (this.detail !== undefined && this.detail.workspaceId.length > 0) {
      return this.detail.workspaceId;
    }
    return this.issue.workspaceId;
  }

  private async load(): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return;
    }
    const seq = ++this.loadSeq;
    this.loading = true;
    this.errorText = '';
    const warnings: string[] = [];
    let detail: LinearIssueInfo | undefined = undefined;
    try {
      const loaded = await getLinearIssue(this.service, this.hostId, this.issue.id,
        this.issue.workspaceId);
      if (seq !== this.loadSeq) {
        return;
      }
      if (loaded === null) {
        this.errorText = '桌面端找不到这个任务，可能已被删除或换了工作区。';
        this.loading = false;
        this.runPendingRestore();
        return;
      }
      detail = loaded;
      this.detail = loaded;
    } catch (err) {
      if (seq === this.loadSeq) {
        this.errorText = '读取任务失败：' + hostErrorText(err);
      }
    }
    if (detail !== undefined) {
      try {
        await this.loadOptions(detail);
      } catch (err) {
        if (seq === this.loadSeq) {
          warnings.push('状态/成员选项读取失败：' + hostErrorText(err));
        }
      }
      if (seq !== this.loadSeq) {
        return;
      }
      try {
        this.comments = await readIssueComments(this.service, this.hostId, detail.id,
          this.workspaceId());
      } catch (err) {
        if (seq === this.loadSeq) {
          warnings.push('评论读取失败：' + hostErrorText(err));
        }
      }
      if (seq === this.loadSeq && warnings.length > 0) {
        this.errorText = '部分数据读取失败：' + warnings.join('；');
      }
    }
    if (seq !== this.loadSeq) {
      return;
    }
    this.loading = false;
    this.runPendingRestore();
  }

  private async loadOptions(detail: LinearIssueInfo): Promise<void> {
    if (detail.teamId.length === 0) {
      return;
    }
    const workspace = this.workspaceId();
    const states = await listTeamStates(this.service, this.hostId, detail.teamId, workspace);
    const members = await listTeamMembers(this.service, this.hostId, detail.teamId, workspace);
    this.states = states;
    this.members = members;
  }

  private async refresh(): Promise<void> {
    if (this.refreshing) {
      return;
    }
    this.refreshing = true;
    await this.load();
    this.refreshing = false;
    this.runPendingRestore();
  }

  /** Apply the accepted write locally so the page is right even when the read-back fails. */
  private withUpdates(detail: LinearIssueInfo, updates: LinearIssueUpdates): LinearIssueInfo {
    const next = new LinearIssueInfo();
    next.id = detail.id;
    next.identifier = detail.identifier;
    next.title = detail.title;
    next.description = detail.description;
    next.url = detail.url;
    next.stateId = detail.stateId;
    next.stateName = detail.stateName;
    next.stateType = detail.stateType;
    next.stateColor = detail.stateColor;
    next.teamId = detail.teamId;
    next.teamName = detail.teamName;
    next.teamKey = detail.teamKey;
    next.assigneeId = detail.assigneeId;
    next.assigneeName = detail.assigneeName;
    next.priority = detail.priority;
    next.updatedAt = detail.updatedAt;
    next.workspaceId = detail.workspaceId;
    next.workspaceName = detail.workspaceName;
    if (updates.stateId !== undefined) {
      for (let i = 0; i < this.states.length; i++) {
        if (this.states[i].id === updates.stateId) {
          next.stateId = this.states[i].id;
          next.stateName = this.states[i].name;
          next.stateType = this.states[i].type;
          next.stateColor = this.states[i].color;
          break;
        }
      }
    }
    if (updates.assigneeId !== undefined) {
      const assigneeId = updates.assigneeId === null ? '' : updates.assigneeId;
      next.assigneeId = assigneeId;
      next.assigneeName = '';
      for (let i = 0; i < this.members.length; i++) {
        if (this.members[i].id === assigneeId) {
          next.assigneeName = this.members[i].displayName;
          break;
        }
      }
    }
    if (updates.priority !== undefined) {
      next.priority = updates.priority;
    }
    return next;
  }

  private async save(updates: LinearIssueUpdates): Promise<void> {
    const detail = this.detail;
    if (detail === undefined || this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    try {
      await updateLinearIssue(this.service, this.hostId, detail.id, this.workspaceId(), updates);
    } catch (err) {
      // The write itself failed: nothing changed on the host, keep the old detail.
      this.errorText = '保存失败：' + hostErrorText(err);
      this.saving = false;
      return;
    }
    const local = this.withUpdates(detail, updates);
    this.detail = local;
    promptAction.showToast({ message: '已保存' });
    try {
      const next = await getLinearIssue(this.service, this.hostId, detail.id, this.workspaceId());
      if (next !== null) {
        this.detail = next;
      } else {
        this.errorText = '已保存，但桌面端没有返回这个任务的最新数据';
      }
    } catch (err) {
      this.errorText = '已保存，但刷新失败：' + hostErrorText(err);
    }
    this.saving = false;
  }

  private async changeState(index: number): Promise<void> {
    if (index < 0 || index >= this.states.length) {
      return;
    }
    if (this.currentStateIndex() === index) {
      return;
    }
    const updates = new LinearIssueUpdates();
    updates.stateId = this.states[index].id;
    await this.save(updates);
  }

  private async changeAssignee(index: number): Promise<void> {
    if (this.currentAssigneeIndex() === index) {
      return;
    }
    const updates = new LinearIssueUpdates();
    if (index <= 0) {
      updates.assigneeId = null;
    } else if (index - 1 < this.members.length) {
      updates.assigneeId = this.members[index - 1].id;
    } else {
      return;
    }
    await this.save(updates);
  }

  private async changePriority(index: number): Promise<void> {
    if (index < 0 || index >= PRIORITY_LABELS.length || this.currentPriorityIndex() === index) {
      return;
    }
    const updates = new LinearIssueUpdates();
    updates.priority = index;
    await this.save(updates);
  }

  private async sendComment(): Promise<void> {
    const detail = this.detail;
    const body = this.draft.trim();
    if (detail === undefined || body.length === 0 || this.sending) {
      return;
    }
    this.sending = true;
    this.errorText = '';
    try {
      await addLinearIssueComment(this.service, this.hostId, detail.id, body, this.workspaceId());
    } catch (err) {
      // Write failed: keep the draft so it can be resent.
      this.errorText = '发送评论失败：' + hostErrorText(err);
      this.sending = false;
      return;
    }
    // Comment is posted: clear the draft now, before any read-back, so a refresh failure
    // cannot look like a send failure and trigger a duplicate comment.
    this.draft = '';
    promptAction.showToast({ message: '评论已发送' });
    try {
      this.comments = await readIssueComments(this.service, this.hostId, detail.id,
        this.workspaceId());
    } catch (err) {
      this.errorText = '评论已发送，但列表刷新失败：' + hostErrorText(err);
    }
    this.sending = false;
  }

  private currentStateIndex(): number {
    if (this.detail === undefined) {
      return -1;
    }
    if (this.detail.stateId.length > 0) {
      for (let i = 0; i < this.states.length; i++) {
        if (this.states[i].id === this.detail.stateId) {
          return i;
        }
      }
    }
    for (let i = 0; i < this.states.length; i++) {
      if (this.states[i].name === this.detail.stateName) {
        return i;
      }
    }
    return -1;
  }

  private currentAssigneeIndex(): number {
    if (this.detail === undefined || this.detail.assigneeId.length === 0) {
      return 0;
    }
    for (let i = 0; i < this.members.length; i++) {
      if (this.members[i].id === this.detail.assigneeId) {
        return i + 1;
      }
    }
    return 0;
  }

  private currentPriorityIndex(): number {
    if (this.detail === undefined) {
      return 0;
    }
    return this.detail.priority >= 0 && this.detail.priority < PRIORITY_LABELS.length
      ? this.detail.priority : 0;
  }

  private stateOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (let i = 0; i < this.states.length; i++) {
      const option: SelectOption = { value: this.states[i].name };
      options.push(option);
    }
    return options;
  }

  private assigneeOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    const none: SelectOption = { value: '未指派' };
    options.push(none);
    for (let i = 0; i < this.members.length; i++) {
      const option: SelectOption = { value: this.members[i].displayName };
      options.push(option);
    }
    return options;
  }

  private priorityOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (let i = 0; i < PRIORITY_LABELS.length; i++) {
      const option: SelectOption = { value: PRIORITY_LABELS[i] };
      options.push(option);
    }
    return options;
  }

  @Builder
  errorBanner() {
    if (this.errorText.length > 0) {
      Text(this.errorText)
        .fontSize(this.fs(12))
        .fontColor($r('app.color.error_text'))
        .width('100%')
        .padding(12)
        .borderRadius(14)
        .backgroundColor($r('app.color.error_surface'))
    }
  }

  @Builder
  cardTitle(title: string) {
    Text(title)
      .fontSize(this.fs(12))
      .fontColor($r('app.color.muted'))
      .width('100%')
  }

  @Builder
  fieldRow(label: string, index: number, options: SelectOption[], onPick: (index: number) => void) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(this.fs(13))
        .fontColor($r('app.color.ink_soft'))
        .width(64)
      Select(options)
        .selected(index)
        .value(index >= 0 && index < options.length ? options[index].value : '—')
        .font({ size: this.fs(13) })
        .fontColor($r('app.color.ink'))
        .selectedOptionFont({ size: this.fs(13) })
        .optionFont({ size: this.fs(13) })
        .layoutWeight(1)
        .enabled(!this.saving)
        .onSelect((picked: number): void => { onPick(picked); })
    }
    .width('100%')
    .constraintSize({ minHeight: 44 })
  }

  @Builder
  headerCard(detail: LinearIssueInfo) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Circle({ width: 9, height: 9 })
          .fill(stateTint(detail.stateType))
        Text(detail.identifier)
          .fontSize(this.fs(11))
          .fontColor($r('app.color.muted_alt'))
          .fontFamily('monospace')
        Text(detail.teamName.length > 0 ? detail.teamName : detail.teamKey)
          .fontSize(this.fs(11))
          .fontColor($r('app.color.faint'))
        Blank()
        if (this.saving) {
          LoadingProgress().width(18).height(18).color($r('app.color.muted'))
        }
      }
      .width('100%')
      Text(detail.title.length > 0 ? detail.title : '(无标题)')
        .fontSize(this.fs(19))
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .width('100%')
      Text(detail.stateName + ' · ' + priorityLabel(detail.priority)
        + (detail.updatedAt.length > 0 ? ' · 更新于 ' + relativeTime(epochOf(detail.updatedAt)) : ''))
        .fontSize(this.fs(11))
        .fontColor($r('app.color.muted'))
        .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  descriptionCard(detail: LinearIssueInfo) {
    Column({ space: 8 }) {
      this.cardTitle('描述')
      if (detail.description.length === 0) {
        Text('没有描述。')
          .fontSize(this.fs(13))
          .fontColor($r('app.color.faint'))
          .width('100%')
      } else {
        MarkdownView({
          text: detail.description,
          baseSize: this.fs(14),
          lineHeightVp: this.fs(21),
          ink: $r('app.color.ink')
        })
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  editCard(detail: LinearIssueInfo) {
    Column({ space: 0 }) {
      this.cardTitle('状态')
      if (detail.teamId.length === 0) {
        Text('这个任务没有关联团队，无法修改状态。')
          .fontSize(this.fs(12))
          .fontColor($r('app.color.faint'))
          .width('100%')
          .padding({ top: 6 })
      } else {
        this.fieldRow('状态', this.currentStateIndex(), this.stateOptions(),
          (index: number): void => { this.changeState(index); })
        Divider().color($r('app.color.divider'))
        this.fieldRow('指派人', this.currentAssigneeIndex(), this.assigneeOptions(),
          (index: number): void => { this.changeAssignee(index); })
        Divider().color($r('app.color.divider'))
        this.fieldRow('优先级', this.currentPriorityIndex(), this.priorityOptions(),
          (index: number): void => { this.changePriority(index); })
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  commentRow(comment: LinearCommentInfo) {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        Text(comment.authorName.length > 0 ? comment.authorName : '未知成员')
          .fontSize(this.fs(11))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_soft'))
        Blank()
        Text(relativeTime(epochOf(comment.createdAt)))
          .fontSize(this.fs(10))
          .fontColor($r('app.color.faint'))
      }
      .width('100%')
      MarkdownView({
        text: comment.body,
        baseSize: this.fs(13),
        lineHeightVp: this.fs(20),
        ink: $r('app.color.ink_soft')
      })
        .width('100%')
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
  }

  @Builder
  commentsCard() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        this.cardTitle('评论')
        Text('' + this.comments.length)
          .fontSize(this.fs(10))
          .fontColor($r('app.color.faint'))
        Blank()
      }
      .width('100%')
      .padding({ bottom: 4 })
      if (this.comments.length === 0) {
        Text('还没有评论。')
          .fontSize(this.fs(12))
          .fontColor($r('app.color.faint'))
          .width('100%')
          .padding({ top: 6, bottom: 6 })
      } else {
        ForEach(this.comments, (comment: LinearCommentInfo): void => {
          Divider().color($r('app.color.divider'))
          this.commentRow(comment)
        }, (comment: LinearCommentInfo): string => 'c|' + comment.id)
      }
      Divider().color($r('app.color.divider'))
      TextArea({ text: this.draft, placeholder: '写评论…' })
        .height(88)
        .fontSize(this.fs(13))
        .width('100%')
        .backgroundColor($r('app.color.subtle'))
        .borderRadius(12)
        .margin({ top: 10 })
        .onChange((value: string): void => { this.draft = value; })
      Button(this.sending ? '发送中…' : '发送评论')
        .width('100%')
        .height(42)
        .fontSize(this.fs(14))
        .fontColor($r('app.color.on_primary_action'))
        .backgroundColor($r('app.color.primary_action'))
        .borderRadius(12)
        .margin({ top: 8 })
        .enabled(!this.sending && this.draft.trim().length > 0)
        .onClick((): void => { this.sendComment(); })
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: this.issue.identifier.length > 0 ? this.issue.identifier : '任务',
        topInset: this.topInset(),
        actionLabel: '刷新',
        actionBusy: this.refreshing,
        onBack: this.onBack,
        onAction: (): void => { this.refresh(); }
      })

      Refresh({ refreshing: this.refreshing }) {
        Scroll() {
          Column({ space: 12 }) {
            this.errorBanner()

            if (this.loading) {
              Row({ space: 10 }) {
                LoadingProgress().width(22).height(22).color($r('app.color.muted'))
                Text('正在读取任务…').fontSize(this.fs(13)).fontColor($r('app.color.muted'))
              }
              .width('100%')
              .padding(16)
            } else if (this.detail !== undefined) {
              this.headerCard(this.detail)
              this.editCard(this.detail)
              this.descriptionCard(this.detail)
              this.commentsCard()
            }
          }
          .width('100%')
          .padding({ left: 12, right: 12, top: 8, bottom: 40 })
        }
        .align(Alignment.Top)
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .onRefreshing((): void => { this.refresh(); })
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }
}