/** One Linear issue: description, editable state/assignee/priority, and comments. */
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  addLinearIssueComment, epochOf, getLinearIssue, LinearCommentInfo, LinearIssueInfo,
  LinearIssueUpdates, LinearMemberInfo, LinearStateInfo, listTeamMembers, listTeamStates,
  priorityLabel, readIssueComments, stateTint, updateLinearIssue
} from '../../orca/app/tasksApi';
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

  aboutToAppear(): void {
    this.load();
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
    this.loading = true;
    this.errorText = '';
    try {
      const detail = await getLinearIssue(this.service, this.hostId, this.issue.id,
        this.issue.workspaceId);
      if (detail === null) {
        this.errorText = '桌面端找不到这个任务，可能已被删除或换了工作区。';
      } else {
        this.detail = detail;
        await this.loadOptions(detail);
        this.comments = await readIssueComments(this.service, this.hostId, detail.id,
          this.workspaceId());
      }
    } catch (err) {
      this.errorText = '读取任务失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.loading = false;
  }

  private async loadOptions(detail: LinearIssueInfo): Promise<void> {
    if (detail.teamId.length === 0) {
      return;
    }
    const workspace = this.workspaceId();
    this.states = await listTeamStates(this.service, this.hostId, detail.teamId, workspace);
    this.members = await listTeamMembers(this.service, this.hostId, detail.teamId, workspace);
  }

  private async refresh(): Promise<void> {
    this.refreshing = true;
    await this.load();
    this.refreshing = false;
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
      const next = await getLinearIssue(this.service, this.hostId, detail.id, this.workspaceId());
      if (next !== null) {
        this.detail = next;
      }
    } catch (err) {
      this.errorText = '保存失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.saving = false;
  }

  private async changeState(index: number): Promise<void> {
    if (index < 0 || index >= this.states.length) {
      return;
    }
    const updates = new LinearIssueUpdates();
    updates.stateId = this.states[index].id;
    await this.save(updates);
  }

  private async changeAssignee(index: number): Promise<void> {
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
    if (index < 0 || index >= PRIORITY_LABELS.length) {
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
      this.draft = '';
      this.comments = await readIssueComments(this.service, this.hostId, detail.id,
        this.workspaceId());
    } catch (err) {
      this.errorText = '发送评论失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.sending = false;
  }

  private currentStateIndex(): number {
    if (this.detail === undefined) {
      return -1;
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