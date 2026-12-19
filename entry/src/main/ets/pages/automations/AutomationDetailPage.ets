/** One automation: its full rule, target, and last 20 runs, with a run-now button. */
import { curves, promptAction } from '@kit.ArkUI';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { agentLabel } from '../../orca/app/botApi';
import {
  AutomationInfo, AutomationRunInfo, durationText, formatClock, nextRunText, readAutomation,
  readAutomationRuns, readBotNames, runAutomationNow, runResultText, runTriggerText, scheduleText,
  triggerText
} from '../../orca/app/automationApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from '../bots/BotPageHeader';

const RUN_LIMIT: number = 20;

function runColor(status: string): ResourceColor {
  if (status === 'completed') {
    return $r('app.color.notice_success');
  }
  if (status === 'dispatch_failed') {
    return $r('app.color.error_text');
  }
  if (status === 'pending' || status === 'dispatching' || status === 'dispatched') {
    return $r('app.color.transitioning');
  }
  return $r('app.color.notice_warning');
}

@ComponentV2
export struct AutomationDetailPage {
  @Param automation: AutomationInfo = new AutomationInfo();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  /** True when the page sits inside the bottom tab and must clear the floating bar. */
  @Param embedded: boolean = false;
  @Event onBack: () => void = (): void => {};
  @Event onEdit: (info: AutomationInfo) => void = (info: AutomationInfo): void => {};

  @Local info: AutomationInfo = new AutomationInfo();
  @Local runs: AutomationRunInfo[] = [];
  @Local botNames: Record<string, string> = {};
  @Local loading: boolean = true;
  @Local running: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    this.info = this.automation;
    this.load();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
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
      this.info = await readAutomation(this.service, this.hostId, this.info.id);
    } catch (err) {
      this.errorText = '读取自动化失败：' + hostErrorText(err);
    }
    try {
      this.botNames = await readBotNames(this.service, this.hostId);
    } catch (err) {
      // Bot names are cosmetic; the id still shows.
    }
    try {
      this.runs = await readAutomationRuns(this.service, this.hostId, this.info.id, RUN_LIMIT);
    } catch (err) {
      this.errorText = '读取运行记录失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  private async runNow(): Promise<void> {
    if (this.running) {
      return;
    }
    this.running = true;
    this.errorText = '';
    this.notice = '';
    let run: AutomationRunInfo | null = null;
    try {
      run = await runAutomationNow(this.service, this.hostId, this.info.id);
    } catch (err) {
      const reason = hostErrorText(err);
      this.errorText = '运行失败：' + reason;
      promptAction.showToast({ message: '运行失败：' + reason });
      this.running = false;
      return;
    }
    // The run is created on the host; only the run-list refresh below can fail from here.
    this.notice = run === null
      ? '已开始运行。'
      : '已开始运行：' + runResultText(run.status) + '。';
    promptAction.showToast({ message: this.notice });
    try {
      this.runs = await readAutomationRuns(this.service, this.hostId, this.info.id, RUN_LIMIT);
    } catch (err) {
      this.errorText = '已开始运行，但刷新运行记录失败：' + hostErrorText(err);
    }
    this.running = false;
  }

  private botName(): string {
    if (this.info.botId.length === 0) {
      return '不是机器人任务';
    }
    const name = this.botNames[this.info.botId];
    return name !== undefined && name.length > 0 ? name : this.info.botId;
  }

  private runsInText(): string {
    if (this.info.botId.length === 0) {
      return this.info.workspacePath.length > 0 ? this.info.workspacePath
        : (this.info.workspaceMode === 'new_per_run' ? '每次新建工作区' : '已有工作区');
    }
    if (this.info.botChatTitle.length > 0) {
      return '会话 · ' + this.info.botChatTitle;
    }
    if (this.info.botRunsIn === 'new') {
      return '每次新会话';
    }
    if (this.info.botRunsIn === 'chat') {
      return 'Bot 的会话';
    }
    return this.info.workspaceMode === 'new_per_run' ? '每次新建工作区' : '已有工作区';
  }

  @Builder
  metaRow(label: string, value: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.faint'))
        .width(72)
      Text(value.length > 0 ? value : '—')
        .fontSize(12)
        .fontColor($r('app.color.ink_soft'))
        .layoutWeight(1)
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  card(title: string) {
    Column({ space: 8 }) {
      Text(title)
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      this.metaRow('触发', triggerText(this.info))
      if (this.info.group !== 'scheduled' && this.info.rrule.length > 0) {
        this.metaRow('规则', scheduleText(this.info.rrule))
      }
      this.metaRow('下次', nextRunText(this.info))
      this.metaRow('上次', this.info.lastRunAt > 0 ? formatClock(this.info.lastRunAt) : '还没运行过')
      if (this.info.timezone.length > 0) {
        this.metaRow('时区', this.info.timezone)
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
  targetCard() {
    Column({ space: 8 }) {
      Text('运行对象')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      this.metaRow('Bot', this.botName())
      this.metaRow('目标', this.runsInText())
      this.metaRow('Agent', agentLabel(this.info.agentId))
      if (this.info.botResultsTo.length > 0) {
        this.metaRow('结果发到', this.info.botResultsTo)
      }
      if (this.info.baseBranch.length > 0) {
        this.metaRow('基线分支', this.info.baseBranch)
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
  promptCard() {
    Column({ space: 8 }) {
      Text('内容')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      Text(this.info.prompt.length > 0 ? this.info.prompt : '（没有任务内容）')
        .fontSize(13)
        .fontColor($r('app.color.ink_soft'))
        .width('100%')
        .copyOption(CopyOptions.LocalDevice)
      Button(this.running ? '正在运行…' : '立即运行')
        .width('100%')
        .height(44)
        .fontSize(14)
        .fontColor($r('app.color.on_primary_action'))
        .backgroundColor($r('app.color.primary_action'))
        .borderRadius(14)
        .enabled(!this.running)
        .opacity(this.running ? 0.6 : 1)
        .onClick((): void => { this.runNow(); })
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  runRow(run: AutomationRunInfo) {
    Row({ space: 10 }) {
      Circle({ width: 7, height: 7 })
        .fill(runColor(run.status))
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(formatClock(run.at))
            .fontSize(12)
            .fontColor($r('app.color.ink_soft'))
          Text(runTriggerText(run.trigger))
            .fontSize(10)
            .fontColor($r('app.color.faint'))
        }
        if (run.error.length > 0) {
          Text(run.error)
            .fontSize(10)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Column({ space: 2 }) {
        Text(runResultText(run.status))
          .fontSize(12)
          .fontColor(runColor(run.status))
        Text(durationText(run.durationMs))
          .fontSize(10)
          .fontColor($r('app.color.faint'))
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  runsCard() {
    Column({ space: 8 }) {
      Row() {
        Text('最近运行')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
        Text(this.loading ? '读取中…' : this.runs.length + ' 次')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
      }
      .width('100%')

      if (this.runs.length === 0) {
        Text(this.loading ? '正在读取运行记录…' : '还没有运行记录。')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .padding({ top: 6, bottom: 6 })
      } else {
        Column({ space: 0 }) {
          ForEach(this.runs, (run: AutomationRunInfo): void => {
            this.runRow(run)
            Divider()
              .strokeWidth(1)
              .color($r('app.color.divider'))
              .margin({ left: 39 })
          }, (run: AutomationRunInfo): string => 'run|' + run.id)
        }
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

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: this.info.name.length > 0 ? this.info.name : '自动化',
        topInset: this.topInset(),
        actionLabel: '刷新',
        secondaryActionLabel: '编辑',
        actionBusy: this.loading,
        actionEnabled: !this.loading,
        onBack: this.onBack,
        onAction: (): void => { this.load(); },
        onSecondaryAction: (): void => { this.onEdit(this.info); }
      })
      Scroll() {
        Column({ space: 12 }) {
          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .fontColor($r('app.color.error_text'))
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.error_surface'))
          }
          if (this.notice.length > 0) {
            Text(this.notice)
              .fontSize(12)
              .fontColor($r('app.color.notice_success'))
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.subtle'))
          }
          this.card('规则')
          this.targetCard()
          this.promptCard()
          this.runsCard()
          Text('运行记录只保留最近的；更早的记录请在电脑上的 Orca 查看。')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .padding({ left: 4 })
        }
        .width('100%')
        .padding({ left: 12, right: 12, bottom: this.embedded ? 150 : 40 })
      }
      .align(Alignment.Top)
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .animation({ curve: curves.springMotion(0.4, 0.9) })
  }
}