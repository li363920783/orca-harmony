/**
 * Usage tab: `stats.summary` totals for every connected computer. A swipeable row of
 * glass host chips picks the machine; local and relay servers all load in parallel,
 * and a host that answers `{}` or cannot be reached reads 暂无数据, never zeros.
 */
import { ConnectionService } from '../../orca/app/ConnectionService';
import { listUsageHosts, readStatsSummary, readUsageReport, StatsSummary, UsageHost } from '../../orca/app/statsApi';
import {
  formatExactTokens,
  formatTokenCount,
  ModelUsageRow,
  RANGE_30D,
  RANGE_7D,
  RANGE_TODAY,
  UsageReport
} from '../../orca/app/usageMath';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, PRESS_SCALE,
  SPRING_SOFT } from '../../orca/ui/Chrome';
import { HomeHeader } from '../../orca/ui/HomeHeader';

/** One range chip; `key` maps to the host range contract (`1d` / `7d` / `30d`). */
class RangeOption {
  key: string = '';
  label: string = '';

  constructor(key: string, label: string) {
    this.key = key;
    this.label = label;
  }
}

const RANGE_OPTIONS: RangeOption[] = [
  new RangeOption(RANGE_TODAY, '今天'),
  new RangeOption(RANGE_7D, '7 天'),
  new RangeOption(RANGE_30D, '一个月')
];

/** One computer plus the totals it answered with. */
class HostStats {
  hostId: string = '';
  label: string = '';
  relayed: boolean = false;
  stats: StatsSummary = new StatsSummary();
}

/**
 * Orca 1.4.x serves `stats.summary` in paired-desktop scope: the request is answered by
 * the paired desktop's own runtime, so a relayed host returns the desktop's totals rather
 * than its own. Identical relayed numbers are therefore a wrong attribution, not data.
 */
function sameTotals(a: StatsSummary, b: StatsSummary): boolean {
  return a.totalAgentsSpawned === b.totalAgentsSpawned
    && a.totalPRsCreated === b.totalPRsCreated
    && a.totalAgentTimeMs === b.totalAgentTimeMs;
}

/** Agent time in the two units that read naturally: 「X 天 X 小时」 or 「X 小时 X 分钟」. */
function formatAgentTime(ms: number): string {
  const minutes = Math.max(0, Math.floor(ms / 60000));
  const days = Math.floor(minutes / 1440);
  const hours = Math.floor((minutes % 1440) / 60);
  const mins = minutes % 60;
  if (days > 0) {
    return hours > 0 ? days + ' 天 ' + hours + ' 小时' : days + ' 天';
  }
  if (hours > 0) {
    return mins > 0 ? hours + ' 小时 ' + mins + ' 分钟' : hours + ' 小时';
  }
  return mins + ' 分钟';
}

/** Counts keep their thousands so a big lifetime total stays readable. */
function formatCount(value: number): string {
  const digits = '' + Math.max(0, Math.floor(value));
  let out = '';
  for (let i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 === 0) {
      out += ',';
    }
    out += digits.charAt(i);
  }
  return out;
}

@ComponentV2
export struct UsageTab {
  @Param service: ConnectionService = new ConnectionService();
  /** Status-bar height in vp, handed down from the window insets. */
  @Param topInset: number = 0;
  @Param syncLabel: string = '';
  @Param syncStale: boolean = false;
  /** Incremented by the dock on tab changes; re-read when the user comes back. */
  @Param refreshTick: number = 0;

  @Local entries: HostStats[] = [];
  @Local selected: number = 0;
  @Local loading: boolean = true;
  /** Pull gesture state, kept apart from `loading` so the header spinner and pull ring don't fight. */
  @Local refreshing: boolean = false;
  @Local rangeKey: string = RANGE_7D;
  @Local usage: UsageReport = new UsageReport();
  @Local usageLoading: boolean = false;
  /** Bumped per token request so a slow answer for an old host/range is dropped. */
  private usageRequest: number = 0;
  private restorePending: boolean = false;
  private restoredListener: () => void = (): void => {};

  aboutToAppear(): void {
    this.restoredListener = (): void => { this.onRestored(); };
    this.service.onRestored(this.restoredListener);
    this.reload(false);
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
    this.reload(false);
  }

  private runPendingRestore(): void {
    if (!this.restorePending || this.loading || this.refreshing || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
    this.reload(false);
  }

  @Monitor('refreshTick') onRefreshTick(): void {
    if (!this.service.isConnected()) {
      return;
    }
    if (this.loading || this.refreshing) {
      this.restorePending = true;
      return;
    }
    this.reload(false);
  }

  private async loadOne(host: UsageHost): Promise<HostStats> {
    const entry = new HostStats();
    entry.hostId = host.key;
    entry.label = host.label;
    entry.relayed = host.relayed;
    entry.stats = await readStatsSummary(this.service, host.key);
    return entry;
  }

  /** Drop relayed copies of the desktop's own totals; leaving them would be a wrong attribution. */
  private dropRelayedCopies(entries: HostStats[]): void {
    let local: HostStats | undefined = undefined;
    for (let i = 0; i < entries.length; i++) {
      if (entries[i].hostId.length === 0) {
        local = entries[i];
      }
    }
    if (local === undefined || !local.stats.answered) {
      return;
    }
    for (let i = 0; i < entries.length; i++) {
      const entry = entries[i];
      if (!entry.relayed || !entry.stats.answered || !sameTotals(entry.stats, local.stats)) {
        continue;
      }
      entry.stats.answered = false;
      entry.stats.problem = '桌面端暂不支持读取这台电脑的使用情况。';
    }
  }

  /**
   * Keep every computer we saw last time. `mobileRelay.hosts.list` is answered by the
   * paired desktop, so a busy desktop can fail the discovery while the hosts are still
   * reachable; dropping them from the chips would hide whole computers on a refresh.
   */
  private mergeKnownHosts(found: UsageHost[]): UsageHost[] {
    const out: UsageHost[] = found.slice(0);
    for (let i = 0; i < this.entries.length; i++) {
      const old = this.entries[i];
      let seen = false;
      for (let j = 0; j < out.length; j++) {
        if (out[j].key === old.hostId) {
          seen = true;
          break;
        }
      }
      if (seen) {
        continue;
      }
      const host = new UsageHost();
      host.key = old.hostId;
      host.label = old.label;
      host.relayed = old.relayed;
      out.push(host);
    }
    return out;
  }

  /** One refresh for every computer in parallel; each host carries its own failure. */
  private async reload(byPull: boolean): Promise<void> {
    this.loading = true;
    if (byPull) {
      this.refreshing = true;
    }
    const keep = this.currentKey();
    const hosts = this.mergeKnownHosts(await listUsageHosts(this.service));
    const jobs: Promise<HostStats>[] = [];
    for (let i = 0; i < hosts.length; i++) {
      jobs.push(this.loadOne(hosts[i]));
    }
    const next = await Promise.all(jobs);
    this.dropRelayedCopies(next);
    this.entries = next;
    let index = 0;
    for (let i = 0; i < next.length; i++) {
      if (next[i].hostId === keep) {
        index = i;
        break;
      }
    }
    this.selected = index;
    if (this.selected >= this.entries.length) {
      this.selected = 0;
    }
    this.loading = false;
    this.refreshing = false;
    await this.loadUsageForCurrent();
    this.runPendingRestore();
  }

  private rangeLabel(key: string): string {
    if (key === RANGE_TODAY) {
      return '今天';
    }
    if (key === RANGE_30D) {
      return '近 30 天';
    }
    return '近 7 天';
  }

  /** Read token usage for the selected host and range, ignoring stale answers. */
  private async loadUsageForCurrent(): Promise<void> {
    this.usageRequest = this.usageRequest + 1;
    const token = this.usageRequest;
    this.usageLoading = true;
    this.usage = new UsageReport();
    if (this.entries.length === 0) {
      this.usageLoading = false;
      return;
    }
    const hostId = this.current().hostId;
    const range = this.rangeKey;
    const report = await readUsageReport(this.service, hostId, range);
    if (token !== this.usageRequest || range !== this.rangeKey || hostId !== this.currentKey()) {
      return;
    }
    this.usage = report;
    this.usageLoading = false;
  }

  private currentKey(): string {
    return this.selected >= 0 && this.selected < this.entries.length
      ? this.entries[this.selected].hostId : '';
  }

  private current(): HostStats {
    return this.selected >= 0 && this.selected < this.entries.length
      ? this.entries[this.selected] : new HostStats();
  }

  private hasData(): boolean {
    return this.current().stats.answered;
  }

  private subtitle(): string {
    if (this.entries.length === 0) {
      return '';
    }
    const entry = this.current();
    return entry.stats.answered ? entry.label : entry.label + ' · 暂无数据';
  }

  private emptyTitle(): string {
    return this.entries.length === 0 ? '暂无已连接的电脑' : '暂无数据';
  }

  private emptyHint(): string {
    const entry = this.current();
    if (entry.stats.problem.length > 0) {
      return entry.stats.problem;
    }
    return this.entries.length === 0
      ? '还没有连接电脑，请先配对。'
      : '这台电脑还没有账户使用数据，请在桌面端的设置 → 账户中添加账户。';
  }

  /** One number cell; the row divider is drawn by the caller. Time gets extra room. */
  @Builder
  statCell(value: string, label: string, weight: number) {
    Column({ space: 2 }) {
      Text(value)
        .fontSize(value.length >= 8 ? 18 : 24)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.muted'))
        .maxLines(2)
    }
    .layoutWeight(weight)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  cellDivider() {
    Divider()
      .vertical(true)
      .height(30)
      .color($r('app.color.divider'))
  }

  @Builder
  statsCard() {
    Row() {
      this.statCell(formatCount(this.current().stats.totalAgentsSpawned), '已启动智能体', 1)
      this.cellDivider()
      this.statCell(formatAgentTime(this.current().stats.totalAgentTimeMs), '智能体时间', 1.6)
      this.cellDivider()
      this.statCell(formatCount(this.current().stats.totalPRsCreated), '已创建 PR', 0.9)
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 18, bottom: 16 })
  }

  /** Horizontal glass chips; the selection change settles on the shared soft spring. */
  @Builder
  hostChips() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.entries, (entry: HostStats, index: number): void => {
          Text(entry.label)
            .fontSize(12)
            .fontWeight(index === this.selected ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(index === this.selected
              ? $r('app.color.on_primary_action') : $r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .height(34)
            .padding({ left: 14, right: 14 })
            .borderRadius(17)
            .backgroundBlurStyle(index === this.selected ? BlurStyle.NONE : GLASS_BLUR_THIN)
            .systemMaterial(glassThin())
            .backgroundColor(index === this.selected
              ? $r('app.color.primary_action') : Color.Transparent)
            .border({ width: 1, color: $r('app.color.card_border') })
            .animation({ curve: SPRING_SOFT })
            .onClick((): void => {
              if (this.selected !== index) {
                this.selected = index;
                this.loadUsageForCurrent();
              }
            })
        }, (entry: HostStats): string => 'host|' + entry.hostId)
      }
      .padding({ left: 14, right: 14 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  private barWidth(tokens: number, maxTokens: number): string {
    if (!(maxTokens > 0) || !(tokens > 0)) {
      return '0%';
    }
    const percent = Math.min(100, Math.max(4, Math.round(tokens / maxTokens * 100)));
    return percent + '%';
  }

  @Builder
  rangeChips() {
    Row({ space: 8 }) {
      ForEach(RANGE_OPTIONS, (option: RangeOption): void => {
        Text(option.label)
          .fontSize(12)
          .fontWeight(option.key === this.rangeKey ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(option.key === this.rangeKey
            ? $r('app.color.on_primary_action') : $r('app.color.ink'))
          .maxLines(1)
          .height(34)
          .padding({ left: 14, right: 14 })
          .borderRadius(17)
          .backgroundBlurStyle(option.key === this.rangeKey ? BlurStyle.NONE : GLASS_BLUR_THIN)
          .systemMaterial(glassThin())
          .backgroundColor(option.key === this.rangeKey
            ? $r('app.color.primary_action') : Color.Transparent)
          .border({ width: 1, color: $r('app.color.card_border') })
          .animation({ curve: SPRING_SOFT })
          .onClick((): void => {
            if (this.rangeKey !== option.key) {
              this.rangeKey = option.key;
              this.loadUsageForCurrent();
            }
          })
      }, (option: RangeOption): string => 'range|' + option.key)
    }
    .width('100%')
    .padding({ left: 2, right: 2 })
  }

  @Builder
  modelRow(row: ModelUsageRow, rank: number, maxTokens: number) {
    Column({ space: 5 }) {
      Row({ space: 6 }) {
        Text('' + rank)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width(16)
        Text(row.model)
          .fontSize(13)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(formatTokenCount(row.tokens))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      Row() {
        Row()
          .width(this.barWidth(row.tokens, maxTokens))
          .height(4)
          .borderRadius(2)
          .backgroundColor($r('app.color.primary_action'))
      }
      .width('100%')
      .height(4)
      .borderRadius(2)
      .backgroundColor($r('app.color.divider'))
    }
    .width('100%')
  }

  @Builder
  tokenCard() {
    Column({ space: 8 }) {
      Row() {
        Text('Token 用量')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Blank()
        Text(this.rangeLabel(this.rangeKey))
          .fontSize(12)
          .fontColor($r('app.color.muted'))
      }
      .width('100%')
      if (this.usageLoading) {
        Row({ space: 10 }) {
          LoadingProgress().width(20).height(20).color($r('app.color.muted'))
          Text('正在读取 token 用量…').fontSize(13).fontColor($r('app.color.muted'))
        }
        .width('100%')
        .padding({ top: 6, bottom: 6 })
      } else if (this.usage.problem.length > 0) {
        Text('暂无法读取')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .width('100%')
        Text(this.usage.problem)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
      } else {
        Column({ space: 2 }) {
          Text(formatTokenCount(this.usage.totalTokens))
            .fontSize(30)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('消耗的总 token · ' + this.rangeLabel(this.rangeKey))
            .fontSize(11)
            .fontColor($r('app.color.muted'))
          if (formatExactTokens(this.usage.totalTokens) !== formatTokenCount(this.usage.totalTokens)) {
            Text('精确值 ' + formatExactTokens(this.usage.totalTokens))
              .fontSize(11)
              .fontColor($r('app.color.faint'))
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        if (this.usage.warnings.length > 0) {
          ForEach(this.usage.warnings, (warning: string): void => {
            Text(warning)
              .fontSize(11)
              .fontColor($r('app.color.muted'))
              .width('100%')
          }, (warning: string): string => 'warn|' + warning)
        }
        Divider()
          .color($r('app.color.divider'))
          .margin({ top: 4, bottom: 2 })
        Text('按使用的模型')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .width('100%')
        if (this.usage.modelsProblem.length > 0) {
          Text(this.usage.modelsProblem)
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .width('100%')
        } else if (this.usage.modelRows.length === 0) {
          Text('所选时间段内没有模型用量记录。')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .width('100%')
        } else {
          ForEach(this.usage.modelRows, (row: ModelUsageRow, index: number): void => {
            this.modelRow(row, index + 1, this.usage.modelRows[0].tokens)
          }, (row: ModelUsageRow): string => 'model|' + row.model + '|' + row.tokens)
        }
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(18)
    .borderRadius(20)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 18, color: $r('app.color.shadow'), offsetY: 8 })
  }

  @Builder
  emptyCard() {
    Column({ space: 6 }) {
      Text(this.emptyTitle())
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
      Text(this.emptyHint())
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(18)
    .borderRadius(20)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  build() {
    Column() {
      HomeHeader({
        topInset: this.topInset,
        title: '使用情况',
        subtitle: this.subtitle(),
        syncLabel: this.syncLabel,
        syncStale: this.syncStale,
        refreshing: this.loading,
        showRefresh: true,
        onRefresh: (): void => { this.reload(false); }
      })
      Refresh({ refreshing: this.refreshing }) {
        Scroll() {
          Column({ space: 12 }) {
            if (this.entries.length > 1) {
              this.hostChips()
            }
            if (this.loading) {
              Row({ space: 10 }) {
                LoadingProgress().width(22).height(22).color($r('app.color.muted'))
                Text('正在读取使用情况…').fontSize(13).fontColor($r('app.color.muted'))
              }
              .width('100%')
              .padding(16)
            } else {
              if (this.hasData()) {
                Column() {
                  this.statsCard()
                }
                .width('100%')
                .borderRadius(20)
                .backgroundBlurStyle(GLASS_BLUR)
                .systemMaterial(glassSurface())
                .border({ width: 1, color: $r('app.color.card_border') })
                .shadow({ radius: 18, color: $r('app.color.shadow'), offsetY: 8 })
              } else {
                this.emptyCard()
              }
              if (this.entries.length > 0) {
                this.rangeChips()
                this.tokenCard()
              }
            }
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 4, bottom: 150 })
        }
        .align(Alignment.Top)
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      .onRefreshing((): void => { this.reload(true); })
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }
}