/** Tasks: Linear connection, team chips, and issues grouped by workflow state. */
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  connectLinear, epochOf, groupTitle, GROUP_CANCELED, GROUP_DONE, GROUP_PROGRESS, GROUP_TODO,
  GROUP_UNKNOWN, issueGroup, LinearIssueInfo, LinearIssueList, LinearStatusInfo, LinearTeamInfo,
  listLinearIssues, listLinearTeams, priorityLabel, readLinearStatus, stateTint, LINEAR_PRIORITY_HIGH,
  LINEAR_PRIORITY_URGENT
} from '../../orca/app/tasksApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { relativeTime } from '../../orca/app/WorkspaceModels';
import { common } from '@kit.AbilityKit';
import { colorOf, Rgb } from '../../orca/ui/CanvasInk';
import {
  AppearancePrefs, appearanceStore, scaled
} from '../AppearancePrefs';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { GlassChip } from '../PageChips';
import { BotPageHeader, BOT_CARD_RADIUS } from '../bots/BotPageHeader';

const GROUP_ORDER: string[] = [GROUP_TODO, GROUP_PROGRESS, GROUP_DONE, GROUP_CANCELED, GROUP_UNKNOWN];
const ISSUE_LIMIT: number = 100;
/** 完成率圆环外径与描边，44 是能塞进 chip 行又不压字的尺寸。 */
const RING_SIZE: number = 44;
const RING_STROKE: number = 3.5;

class IssueGroup {
  key: string = '';
  title: string = '';
  issues: LinearIssueInfo[] = [];
}

@ComponentV2
export struct TasksPage {
  @Param service: ConnectionService = new ConnectionService();
  /** Empty for the paired desktop; `runtime:…` for a relayed server. */
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};
  @Event onOpenIssue: (issue: LinearIssueInfo) => void = (issue: LinearIssueInfo): void => {};

  @Local loading: boolean = true;
  @Local refreshing: boolean = false;
  @Local connecting: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local statusLoaded: boolean = false;
  @Local status: LinearStatusInfo = new LinearStatusInfo();
  @Local teams: LinearTeamInfo[] = [];
  @Local issues: LinearIssueInfo[] = [];
  @Local warnings: string[] = [];
  @Local hasMore: boolean = false;
  @Local selectedTeamId: string = '';
  @Local collapsedKeys: string[] = [];
  @Local token: string = '';
  @Local prefs: AppearancePrefs = appearanceStore();
  @Local insets: WindowInsets = windowInsets();

  private ringCtx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private track: Rgb = new Rgb();
  private progress: Rgb = new Rgb();

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.track = colorOf(context, $r('app.color.faint'));
    this.progress = colorOf(context, $r('app.color.running'));
    this.loadStatus();
  }

  /** 数据或团队切换后重画；Canvas 没测出尺寸时 drawRing 自己会返回，首帧交给 onAppear。 */
  @Monitor('issues', 'selectedTeamId')
  onIssuesChanged(): void {
    this.drawRing();
  }

  /** 底圈 + 从 12 点顺时针的进度弧；圆环尺寸变化时重画。 */
  private drawRing(): void {
    const ctx = this.ringCtx;
    const w = ctx.width;
    const h = ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    ctx.clearRect(0, 0, w, h);
    const r = Math.min(w, h) / 2 - RING_STROKE;
    const cx = w / 2;
    const cy = h / 2;

    ctx.lineWidth = RING_STROKE;
    ctx.strokeStyle = 'rgba(' + this.track.r + ',' + this.track.g + ',' + this.track.b + ',0.55)';
    ctx.beginPath();
    ctx.arc(cx, cy, r, 0, Math.PI * 2);
    ctx.stroke();

    const ratio = this.doneRatio();
    if (ratio <= 0) {
      return;
    }
    ctx.strokeStyle = 'rgba(' + this.progress.r + ',' + this.progress.g + ',' + this.progress.b + ',0.95)';
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.arc(cx, cy, r, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * ratio);
    ctx.stroke();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private fs(base: number): number {
    return scaled(base, this.prefs.fontScale);
  }

  private async loadStatus(): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return;
    }
    this.loading = true;
    this.errorText = '';
    try {
      this.status = await readLinearStatus(this.service, this.hostId);
      this.statusLoaded = true;
      if (this.status.connected) {
        await this.loadIssues();
      } else if (this.status.credentialError.length > 0) {
        this.errorText = 'Linear 凭据无法读取：' + this.status.credentialError;
      }
    } catch (err) {
      this.errorText = '读取 Linear 状态失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  private async loadIssues(): Promise<void> {
    this.teams = await listLinearTeams(this.service, this.hostId, this.status.workspaceId);
    const list: LinearIssueList = await listLinearIssues(this.service, this.hostId,
      'all', ISSUE_LIMIT, this.status.workspaceId);
    this.issues = list.items;
    this.warnings = list.warnings;
    this.hasMore = list.hasMore;
  }

  private async refresh(): Promise<void> {
    this.refreshing = true;
    this.errorText = '';
    try {
      await this.loadStatus();
    } catch (err) {
      this.errorText = '刷新失败：' + hostErrorText(err);
    }
    this.refreshing = false;
  }

  private async connect(): Promise<void> {
    const token = this.token.trim();
    if (token.length === 0 || this.connecting) {
      return;
    }
    this.connecting = true;
    this.errorText = '';
    this.notice = '';
    try {
      const result = await connectLinear(this.service, this.hostId, token);
      if (result.ok) {
        this.token = '';
        this.notice = result.workspaceName.length > 0
          ? '已连接 ' + result.workspaceName : 'Linear 已连接。';
        await this.loadStatus();
      } else {
        this.errorText = '连接失败：' + result.errorText;
      }
    } catch (err) {
      this.errorText = '连接失败：' + hostErrorText(err);
    }
    this.connecting = false;
  }

  private visibleIssues(): LinearIssueInfo[] {
    if (this.selectedTeamId.length === 0) {
      return this.issues;
    }
    const out: LinearIssueInfo[] = [];
    for (let i = 0; i < this.issues.length; i++) {
      if (this.issues[i].teamId === this.selectedTeamId) {
        out.push(this.issues[i]);
      }
    }
    return out;
  }

  private groups(): IssueGroup[] {
    const issues = this.visibleIssues();
    const out: IssueGroup[] = [];
    for (let g = 0; g < GROUP_ORDER.length; g++) {
      const key = GROUP_ORDER[g];
      const group = new IssueGroup();
      group.key = key;
      group.title = groupTitle(key);
      for (let i = 0; i < issues.length; i++) {
        if (issueGroup(issues[i].stateType) === key) {
          group.issues.push(issues[i]);
        }
      }
      if (group.issues.length > 0) {
        out.push(group);
      }
    }
    return out;
  }

  private isCollapsed(key: string): boolean {
    return this.collapsedKeys.indexOf(key) >= 0;
  }

  private toggleGroup(key: string): void {
    if (this.isCollapsed(key)) {
      this.collapsedKeys = this.collapsedKeys.filter((item: string): boolean => item !== key);
    } else {
      this.collapsedKeys = this.collapsedKeys.concat([key]);
    }
  }

  private priorityTint(priority: number): ResourceColor {
    if (priority === LINEAR_PRIORITY_URGENT) {
      return $r('app.color.danger');
    }
    if (priority === LINEAR_PRIORITY_HIGH) {
      return $r('app.color.notice_warning');
    }
    return $r('app.color.faint');
  }

  private connectionLine(): string {
    if (!this.status.connected) {
      return '未连接';
    }
    const who = this.status.viewerName.length > 0 ? this.status.viewerName : '已连接';
    const workspace = this.status.workspaceName;
    return workspace.length > 0 ? workspace + ' · ' + who : who;
  }

  private doneCount(): number {
    const issues = this.visibleIssues();
    let done = 0;
    for (let i = 0; i < issues.length; i++) {
      if (issueGroup(issues[i].stateType) === GROUP_DONE) {
        done++;
      }
    }
    return done;
  }

  private totalCount(): number {
    return this.visibleIssues().length;
  }

  /** 0..1，没有任务时按 0 画，避免除零。 */
  private doneRatio(): number {
    const total = this.totalCount();
    return total > 0 ? this.doneCount() / total : 0;
  }

  /**
   * 同心活动圆环：底圈走 faint，进度圈走 running 并带端点圆头。
   * 用 Canvas 手画而不是 Progress 组件，是因为要在环心写字且两层环粗细不同。
   */
  @Builder
  doneRing() {
    Stack() {
      Canvas(this.ringCtx)
        .width(RING_SIZE)
        .height(RING_SIZE)
        .onReady((): void => { this.drawRing(); })
      Column({ space: 0 }) {
        Text('' + Math.round(this.doneRatio() * 100) + '%')
          .fontSize(this.fs(11))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
      }
    }
    .width(RING_SIZE)
    .height(RING_SIZE)
    .onAppear((): void => { this.drawRing(); })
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
  noticeBanner() {
    if (this.notice.length > 0) {
      Text(this.notice)
        .fontSize(this.fs(12))
        .fontColor($r('app.color.notice_success'))
        .width('100%')
        .padding(12)
        .borderRadius(14)
        .backgroundColor($r('app.color.subtle'))
    }
  }

  @Builder
  connectCard() {
    Column({ space: 10 }) {
      Text('连接 Linear')
        .fontSize(this.fs(15))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .width('100%')
      Text('在 Linear 设置 → 安全与访问 → 个人 API 密钥中生成 Token，粘贴到这里。Token 保存在桌面端，手机上不落盘。')
        .fontSize(this.fs(11))
        .fontColor($r('app.color.muted'))
        .width('100%')
        .lineHeight(this.fs(17))
      TextInput({ text: this.token, placeholder: 'lin_api_...' })
        .type(InputType.Password)
        .height(44)
        .fontSize(this.fs(13))
        .backgroundColor($r('app.color.subtle'))
        .borderRadius(12)
        .onChange((value: string): void => { this.token = value; })
      Button(this.connecting ? '连接中…' : '连接')
        .width('100%')
        .height(44)
        .fontSize(this.fs(14))
        .fontColor($r('app.color.on_primary_action'))
        .backgroundColor($r('app.color.primary_action'))
        .borderRadius(12)
        .enabled(!this.connecting && this.token.trim().length > 0)
        .onClick((): void => { this.connect(); })
      Text('也可以先在桌面端连接 Linear，回来后刷新本页。')
        .fontSize(this.fs(10))
        .fontColor($r('app.color.faint'))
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
  teamChips() {
    Scroll() {
      Row({ space: 8 }) {
        GlassChip({
          label: '全部',
          active: this.selectedTeamId.length === 0,
          onTap: (): void => { this.selectedTeamId = ''; }
        })
        ForEach(this.teams, (team: LinearTeamInfo): void => {
          GlassChip({
            label: team.name.length > 0 ? team.name : team.key,
            active: this.selectedTeamId === team.id,
            onTap: (): void => { this.selectedTeamId = team.id; }
          })
        }, (team: LinearTeamInfo): string => 'team|' + team.id)
      }
      .padding({ left: 2, right: 2 })
    }
    .width('100%')
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  issueRow(issue: LinearIssueInfo) {
    Row({ space: 10 }) {
      Circle({ width: 8, height: 8 })
        .fill(stateTint(issue.stateType))
        .margin({ top: 5 })
      Column({ space: 3 }) {
        Text(issue.title.length > 0 ? issue.title : '(无标题)')
          .fontSize(this.fs(14))
          .fontColor($r('app.color.ink'))
          .width('100%')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 8 }) {
          Text(issue.identifier)
            .fontSize(this.fs(10))
            .fontColor($r('app.color.muted_alt'))
            .fontFamily('monospace')
          Text(issue.stateName.length > 0 ? issue.stateName : '无状态')
            .fontSize(this.fs(10))
            .fontColor($r('app.color.muted'))
            .maxLines(1)
          Text(issue.assigneeName.length > 0 ? issue.assigneeName : '未指派')
            .fontSize(this.fs(10))
            .fontColor($r('app.color.faint'))
            .maxLines(1)
          Blank()
          Text(priorityLabel(issue.priority))
            .fontSize(this.fs(10))
            .fontColor(this.priorityTint(issue.priority))
          Text(relativeTime(epochOf(issue.updatedAt)))
            .fontSize(this.fs(10))
            .fontColor($r('app.color.faint'))
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(13)
        .fontColor([$r('app.color.faint')])
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    .onClick((): void => { this.onOpenIssue(issue); })
  }

  @Builder
  divider() {
    Divider()
      .strokeWidth(1)
      .color($r('app.color.divider'))
      .margin({ left: 14 })
  }

  @Builder
  groupCard(group: IssueGroup) {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Text(group.title)
          .fontSize(this.fs(12))
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.muted'))
        Text('' + group.issues.length)
          .fontSize(this.fs(10))
          .fontColor($r('app.color.faint'))
        Blank()
        SymbolGlyph(this.isCollapsed(group.key) ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_down'))
          .fontSize(12)
          .fontColor([$r('app.color.faint')])
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 10, bottom: 6 })
      .onClick((): void => { this.toggleGroup(group.key); })

      if (!this.isCollapsed(group.key)) {
        ForEach(group.issues, (issue: LinearIssueInfo): void => {
          this.divider()
          this.issueRow(issue)
        }, (issue: LinearIssueInfo): string => 'issue|' + issue.id + '|' + issue.stateName)
      }
    }
    .width('100%')
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  @Builder
  emptyCard(text: string) {
    Text(text)
      .fontSize(this.fs(13))
      .fontColor($r('app.color.muted'))
      .width('100%')
      .padding(18)
      .borderRadius(BOT_CARD_RADIUS)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      .border({ width: 1, color: $r('app.color.card_border') })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '任务',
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
            this.noticeBanner()

            if (this.loading) {
              Row({ space: 10 }) {
                LoadingProgress().width(22).height(22).color($r('app.color.muted'))
                Text('正在读取 Linear…').fontSize(this.fs(13)).fontColor($r('app.color.muted'))
              }
              .width('100%')
              .padding(16)
            } else if (this.statusLoaded) {
              if (!this.status.connected) {
                this.connectCard()
              } else {
                Column({ space: 10 }) {
                  Row({ space: 8 }) {
                    Circle({ width: 8, height: 8 })
                      .fill($r('app.color.running'))
                    Text(this.connectionLine())
                      .fontSize(this.fs(13))
                      .fontColor($r('app.color.ink_soft'))
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (this.totalCount() > 0) {
                      this.doneRing()
                    }
                  }
                  .width('100%')
                  this.teamChips()
                  if (this.warnings.length > 0) {
                    Text(this.warnings.join('\n'))
                      .fontSize(this.fs(10))
                      .fontColor($r('app.color.notice_warning'))
                      .width('100%')
                  }
                }
                .width('100%')
                .padding(14)
                .borderRadius(BOT_CARD_RADIUS)
                .backgroundBlurStyle(GLASS_BLUR)
                .systemMaterial(glassSurface())
                .border({ width: 1, color: $r('app.color.card_border') })

                if (this.groups().length === 0) {
                  this.emptyCard(this.issues.length === 0
                    ? '这个工作区还没有任务。桌面端连接 Linear 后，这里会显示问题。'
                    : '这个团队没有可显示的任务。')
                } else {
                  ForEach(this.groups(), (group: IssueGroup): void => {
                    this.groupCard(group)
                  }, (group: IssueGroup): string => 'group|' + group.key + '|' + group.issues.length)
                  if (this.hasMore) {
                    Text('只读取了最近 ' + ISSUE_LIMIT + ' 条；缩小团队或到桌面端查看更多。')
                      .fontSize(this.fs(10))
                      .fontColor($r('app.color.faint'))
                      .width('100%')
                  }
                }
              }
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