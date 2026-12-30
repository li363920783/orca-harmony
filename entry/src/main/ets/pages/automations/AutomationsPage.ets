/** Automations: grouped list, enable switches, and a detail page with recent runs. */
import { curves, promptAction } from '@kit.ArkUI';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { agentLabel } from '../../orca/app/botApi';
import {
  AutomationInfo, AutomationRunInfo, formatClock, GROUP_EVENT, GROUP_ONCE,
  GROUP_SCHEDULED, readAutomationRuns, readAutomations, runResultText,
  scheduleText, setAutomationEnabled, triggerText
} from '../../orca/app/automationApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { relativeTime } from '../../orca/app/WorkspaceModels';
import { StateMark } from '../../orca/ui/StatusDot';
import { HomeHeader } from '../../orca/ui/HomeHeader';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from '../bots/BotPageHeader';
import { AutomationDetailPage } from './AutomationDetailPage';
import { AutomationEditorPage } from './AutomationEditorPage';

const RECENT_RUN_LIMIT: number = 5;
const RUNS_PER_AUTOMATION: number = 3;

/** One recent run plus the automation it belongs to, so a tap knows which detail to open. */
class RecentRun {
  automationId: string = '';
  name: string = '';
  run: AutomationRunInfo = new AutomationRunInfo();
}

/** The agent an automation runs as, in the one word the row has room for. */
function planAgent(agentId: string): string {
  if (agentId.length === 0) {
    return '';
  }
  return agentId === 'claude' ? 'Claude' : agentLabel(agentId);
}

/** The row's plan line: its schedule or trigger, then the agent. */
function planText(info: AutomationInfo): string {
  const base = info.group === GROUP_SCHEDULED ? scheduleText(info.rrule) : triggerText(info);
  const agent = planAgent(info.agentId);
  return agent.length > 0 ? base + ' · ' + agent : base;
}

/** Both lines always carry their label, so 「下次」 and 「上次」 never swap places. */
function nextLine(info: AutomationInfo): string {
  if (!info.enabled) {
    return '下次 已停用';
  }
  if (info.nextRunAt <= 0) {
    return info.group === GROUP_EVENT ? '下次 等待事件' : '下次 未排期';
  }
  return '下次 ' + formatClock(info.nextRunAt);
}

function lastLine(info: AutomationInfo): string {
  return info.lastRunAt > 0 ? '上次 ' + formatClock(info.lastRunAt) : '上次 从未运行';
}

/** Dot colour for a run: green done, amber for a failed dispatch, a spinner while running. */
function runState(status: string): string {
  if (status === 'completed') {
    return 'done';
  }
  if (status === 'dispatch_failed') {
    return 'blocked';
  }
  if (status === 'pending' || status === 'dispatching' || status === 'dispatched') {
    return 'working';
  }
  return '';
}

function runTitle(item: RecentRun): string {
  const name = item.name.length > 0 ? item.name : '运行';
  return item.run.runNumber > 0 ? name + ' run ' + item.run.runNumber : name;
}

@ComponentV2
export struct AutomationsPage {
  @Param service: ConnectionService = new ConnectionService();
  /** Empty for the paired desktop; `runtime:…` for a relayed server. */
  @Param hostId: string = '';
  /** True when the page is a bottom tab: no back chevron, and room for the floating bar. */
  @Param embedded: boolean = false;
  @Param syncLabel: string = '';
  @Param syncStale: boolean = false;
  @Param refreshTick: number = 0;
  /** Bumped by the host page's system-back handler to dismiss the top overlay. */
  @Param backTick: number = 0;
  @Event onBack: () => void = (): void => {};
  /** Tells the host page whether an editor/detail layer is covering the list. */
  @Event onOverlayChange: (open: boolean) => void = (open: boolean): void => {};

  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local automations: AutomationInfo[] = [];
  @Local recent: RecentRun[] = [];
  @Local savingId: string = '';
  @Local detail: AutomationInfo | undefined = undefined;
  @Local creating: boolean = false;
  @Local editing: AutomationInfo | undefined = undefined;
  @Local insets: WindowInsets = windowInsets();
  private loadInFlight: boolean = false;
  private restorePending: boolean = false;
  private restoredListener: () => void = (): void => {};
  private overlayNotified: boolean = false;

  aboutToAppear(): void {
    this.restoredListener = (): void => { this.onRestored(); };
    this.service.onRestored(this.restoredListener);
    this.load();
  }

  aboutToDisappear(): void {
    this.service.offRestored(this.restoredListener);
    if (this.overlayNotified) {
      this.overlayNotified = false;
      this.onOverlayChange(false);
    }
  }

  private onRestored(): void {
    if (!this.service.isConnected()) {
      return;
    }
    if (this.loadInFlight || this.savingId.length > 0) {
      this.restorePending = true;
      return;
    }
    this.load();
  }

  private runPendingRestore(keepError: boolean = false): void {
    if (!this.restorePending || this.loadInFlight || this.savingId.length > 0
      || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
    this.load(keepError);
  }

  @Monitor('backTick') onBackTick(): void {
    if (this.creating || this.editing !== undefined) {
      this.closeEditor();
    } else if (this.detail !== undefined) {
      this.closeDetail();
    }
  }

  @Monitor('refreshTick') onRefreshTick(): void {
    if (!this.service.isConnected()) {
      return;
    }
    if (this.loadInFlight || this.savingId.length > 0) {
      this.restorePending = true;
      return;
    }
    this.load();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private async load(keepError: boolean = false): Promise<void> {
    if (this.loadInFlight) {
      return;
    }
    if (!this.service.isConnected()) {
      this.loading = false;
      if (!keepError) {
        this.errorText = '连接已断开';
      }
      return;
    }
    this.loadInFlight = true;
    this.loading = true;
    if (!keepError) {
      this.errorText = '';
    }
    try {
      const info = await readAutomations(this.service, this.hostId);
      this.automations = info.automations;
      await this.loadRuns();
    } catch (err) {
      if (!keepError || this.errorText.length === 0) {
        this.errorText = '读取自动化失败：' + hostErrorText(err);
      }
    }
    this.loading = false;
    this.loadInFlight = false;
    this.runPendingRestore(keepError);
  }

  /** Recent runs across every automation, newest first; one failed read leaves the rest visible. */
  private async loadRuns(): Promise<void> {
    const all: RecentRun[] = [];
    for (let i = 0; i < this.automations.length; i++) {
      const automation = this.automations[i];
      try {
        const runs = await readAutomationRuns(this.service, this.hostId, automation.id,
          RUNS_PER_AUTOMATION);
        for (let j = 0; j < runs.length; j++) {
          const item = new RecentRun();
          item.automationId = automation.id;
          item.name = automation.name;
          item.run = runs[j];
          all.push(item);
        }
      } catch (err) {
        // The list still stands; a history read is best effort.
      }
    }
    all.sort((a: RecentRun, b: RecentRun): number => b.run.at - a.run.at);
    this.recent = all.length > RECENT_RUN_LIMIT ? all.slice(0, RECENT_RUN_LIMIT) : all;
  }

  private openRun(item: RecentRun): void {
    for (let i = 0; i < this.automations.length; i++) {
      if (this.automations[i].id === item.automationId) {
        this.openDetail(this.automations[i]);
        return;
      }
    }
  }

  private async toggle(automation: AutomationInfo, enabled: boolean): Promise<void> {
    if (this.savingId.length > 0) {
      return;
    }
    this.savingId = automation.id;
    this.errorText = '';
    try {
      const updated = await setAutomationEnabled(this.service, this.hostId, automation.id, enabled);
      if (updated.id.length === 0) {
        await this.load();
        if (this.errorText.length > 0) {
          this.errorText = '已保存，但刷新列表失败：' + this.errorText;
        } else {
          promptAction.showToast({ message: enabled ? '已启用' : '已停用' });
        }
      } else {
        this.applyUpdate(updated);
        promptAction.showToast({ message: enabled ? '已启用' : '已停用' });
      }
    } catch (err) {
      const reason = hostErrorText(err);
      const failure = '保存失败：' + reason;
      // The switch reads the model, so re-reading the list is the rollback. The write failure
      // owns the banner: load(true) and a queued restore must not clear it (D-11).
      promptAction.showToast({ message: failure });
      this.errorText = failure;
      await this.load(true);
      this.errorText = failure;
    }
    this.savingId = '';
    this.runPendingRestore(this.errorText.length > 0);
  }

  private applyUpdate(updated: AutomationInfo): void {
    if (updated.id.length === 0) {
      this.load();
      return;
    }
    const next: AutomationInfo[] = [];
    for (let i = 0; i < this.automations.length; i++) {
      next.push(this.automations[i].id === updated.id ? updated : this.automations[i]);
    }
    this.automations = next;
    if (this.detail !== undefined && this.detail.id === updated.id) {
      this.detail = updated;
    }
  }

  private groupItems(group: string): AutomationInfo[] {
    const out: AutomationInfo[] = [];
    for (let i = 0; i < this.automations.length; i++) {
      if (this.automations[i].group === group) {
        out.push(this.automations[i]);
      }
    }
    return out;
  }

  private groupTitle(group: string): string {
    if (group === GROUP_EVENT) {
      return '事件';
    }
    if (group === GROUP_ONCE) {
      return '一次性';
    }
    return '定时';
  }

  private hasOverlay(): boolean {
    return this.creating || this.editing !== undefined || this.detail !== undefined;
  }

  private syncOverlay(): void {
    const open = this.hasOverlay();
    if (open === this.overlayNotified) {
      return;
    }
    this.overlayNotified = open;
    this.onOverlayChange(open);
  }

  private openDetail(automation: AutomationInfo): void {
    animateTo({ curve: curves.springMotion(0.35, 0.9) }, (): void => {
      this.detail = automation;
      this.syncOverlay();
    });
  }

  private closeDetail(): void {
    animateTo({ curve: curves.springMotion(0.35, 0.9) }, (): void => {
      this.detail = undefined;
      this.syncOverlay();
      this.load();
    });
  }

  private openCreate(): void {
    this.creating = true;
    this.syncOverlay();
  }

  private openEdit(info: AutomationInfo): void {
    this.editing = info;
    this.syncOverlay();
  }

  private closeEditor(): void {
    this.creating = false;
    this.editing = undefined;
    this.syncOverlay();
    this.load();
  }

  @Builder
  automationRow(automation: AutomationInfo) {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(automation.name)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(planText(automation))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(nextLine(automation))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .maxLines(1)
        Text(lastLine(automation))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick((): void => { this.openDetail(automation); })

      Toggle({ type: ToggleType.Switch, isOn: automation.enabled })
        .enabled(this.savingId.length === 0)
        .onChange((on: boolean): void => { this.toggle(automation, on); })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
  }

  /** One recent run: status dot, its name and run number, outcome, and how long ago. */
  @Builder
  runRow(item: RecentRun) {
    Row({ space: 10 }) {
      StateMark({ state: runState(item.run.status), diameter: 9 })
      Column({ space: 2 }) {
        Text(runTitle(item))
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(runResultText(item.run.status))
          .fontSize(11)
          .fontColor(item.run.status === 'dispatch_failed' ? $r('app.color.error_text')
            : $r('app.color.muted'))
          .width('100%')
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(relativeTime(item.run.at))
        .fontSize(10)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
    .onClick((): void => { this.openRun(item); })
  }

  @Builder
  recentSection() {
    if (this.recent.length > 0) {
      Column({ space: 8 }) {
        Text('最近运行')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .padding({ left: 4 })
        Column() {
          ForEach(this.recent, (item: RecentRun): void => {
            this.runRow(item)
          }, (item: RecentRun): string => 'run|' + item.run.id)
        }
        .width('100%')
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .clip(true)
      }
      .width('100%')
    }
  }

  @Builder
  divider() {
    Divider()
      .strokeWidth(1)
      .color($r('app.color.divider'))
      .margin({ left: 16 })
  }

  @Builder
  groupSection(group: string) {
    if (this.groupItems(group).length > 0) {
      Column({ space: 8 }) {
        Text(this.groupTitle(group) + ' · ' + this.groupItems(group).length)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .padding({ left: 4 })
        Column({ space: 0 }) {
          ForEach(this.groupItems(group), (automation: AutomationInfo): void => {
            this.automationRow(automation)
            this.divider()
          }, (automation: AutomationInfo): string => 'row|' + automation.id)
        }
        .width('100%')
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .clip(true)
      }
      .width('100%')
    }
  }

  @Builder
  listView() {
    Column({ space: 0 }) {
      if (this.embedded) {
        HomeHeader({
          topInset: this.topInset(),
          title: '自动化',
          subtitle: this.automations.length + ' 个自动化',
          syncLabel: this.syncLabel,
          syncStale: this.syncStale,
          refreshing: this.loading,
          showRefresh: true,
          onRefresh: (): void => { this.load(); }
        })
      } else {
        BotPageHeader({
          title: '自动化',
          topInset: this.topInset(),
          actionLabel: '刷新',
          secondaryActionLabel: '＋ 新建',
          actionBusy: this.loading,
          actionEnabled: !this.loading,
          onBack: this.onBack,
          onAction: (): void => { this.load(); },
          onSecondaryAction: (): void => { this.openCreate(); }
        })
      }
      Refresh({ refreshing: this.loading }) {
        Scroll() {
          Column({ space: 12 }) {
          if (this.embedded) {
            Row() {
              Blank()
              Text('＋ 新建')
                .fontSize(14)
                .fontColor($r('app.color.primary_action'))
                .padding({ left: 10, right: 4, top: 6, bottom: 6 })
                .onClick((): void => { this.openCreate(); })
            }
            .width('100%')
          }
          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .fontColor($r('app.color.error_text'))
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.error_surface'))
          }
          if (this.loading && this.automations.length === 0) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取自动化…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.automations.length === 0) {
            Column({ space: 6 }) {
              Text('还没有自动化')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
              Text('在电脑上的 Orca 里新建定时任务、事件触发或一次性等待；这里会显示它们。')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
              Button('新建自动化')
                .height(38)
                .margin({ top: 6 })
                .padding({ left: 18, right: 18 })
                .fontSize(14)
                .fontColor($r('app.color.on_primary_action'))
                .backgroundColor($r('app.color.primary_action'))
                .borderRadius(19)
                .onClick((): void => { this.openCreate(); })
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
            .padding(18)
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
          } else {
            this.groupSection(GROUP_SCHEDULED)
            this.groupSection(GROUP_EVENT)
            this.groupSection(GROUP_ONCE)
          }
          this.recentSection()
          Text('开关立即写回电脑；稍后生效的下次运行时间会随列表刷新。')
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
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .onRefreshing((): void => { this.load(); })
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      if (this.creating) {
        AutomationEditorPage({
          service: this.service,
          hostId: this.hostId,
          embedded: this.embedded,
          onBack: (): void => { this.closeEditor(); },
          onSaved: (): void => { this.closeEditor(); },
          onDeleted: (): void => { this.closeEditor(); }
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: 40 })))
      } else if (this.editing !== undefined) {
        AutomationEditorPage({
          editing: this.editing,
          service: this.service,
          hostId: this.hostId,
          embedded: this.embedded,
          onBack: (): void => { this.closeEditor(); },
          onSaved: (): void => { this.closeEditor(); },
          onDeleted: (): void => { this.closeEditor(); }
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: 40 })))
      } else if (this.detail !== undefined) {
        AutomationDetailPage({
          automation: this.detail,
          service: this.service,
          hostId: this.hostId,
          embedded: this.embedded,
          onBack: (): void => { this.closeDetail(); },
          onEdit: (info: AutomationInfo): void => { this.openEdit(info); }
        })
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: 40 })))
      } else {
        Column() {
          this.listView()
        }
        .width('100%')
        .height('100%')
        .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: -24 })))
      }
    }
    .width('100%')
    .height('100%')
  }
}