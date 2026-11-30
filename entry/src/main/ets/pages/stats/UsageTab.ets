/**
 * Usage tab: `stats.summary` totals for each paired computer. One row of three big numbers,
 * an explicit empty state when the host has no account data, and host chips when more than
 * one computer answered.
 */
import { ConnectionService } from '../../orca/app/ConnectionService';
import { readStatsSummary, StatsSummary } from '../../orca/app/statsApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { HomeHeader } from '../../orca/ui/HomeHeader';

/** One computer plus the totals it answered with. */
class HostStats {
  hostId: string = '';
  label: string = '';
  stats: StatsSummary = new StatsSummary();
  errorText: string = '';
}

/** Agent time in the biggest whole unit that still reads naturally. */
function formatAgentTime(ms: number): string {
  const minutes = Math.max(0, Math.floor(ms / 60000));
  const hours = Math.floor(minutes / 60);
  const days = Math.floor(hours / 24);
  if (days > 0) {
    return days + ' 天';
  }
  if (hours > 0) {
    return hours + ' 小时';
  }
  return minutes + ' 分钟';
}

@ComponentV2
export struct UsageTab {
  @Param service: ConnectionService = new ConnectionService();
  /** Status-bar height in vp, handed down from the window insets. */
  @Param topInset: number = 0;

  @Local entries: HostStats[] = [];
  @Local selected: number = 0;
  @Local loading: boolean = true;

  aboutToAppear(): void {
    this.load();
  }

  private async load(): Promise<void> {
    this.loading = true;
    const keys = this.service.hostKeys();
    const next: HostStats[] = [];
    for (let i = 0; i < keys.length; i++) {
      const entry = new HostStats();
      entry.hostId = keys[i];
      entry.label = this.service.hostLabel(keys[i]);
      try {
        entry.stats = await readStatsSummary(this.service, keys[i]);
      } catch (err) {
        entry.errorText = '读取使用情况失败：' + (err instanceof Error ? err.message : '未知错误');
      }
      next.push(entry);
    }
    this.entries = next;
    if (this.selected >= this.entries.length) {
      this.selected = 0;
    }
    this.loading = false;
  }

  private current(): HostStats {
    return this.selected >= 0 && this.selected < this.entries.length
      ? this.entries[this.selected] : new HostStats();
  }

  private hasData(): boolean {
    return this.current().stats.answered;
  }

  private currentError(): string {
    return this.current().errorText;
  }

  private subtitle(): string {
    if (this.entries.length === 0) {
      return '';
    }
    const entry = this.current();
    return entry.stats.answered ? entry.label : entry.label + ' · 暂无数据';
  }

  /** One number cell; the row divider is drawn by the caller. */
  @Builder
  statCell(value: string, label: string) {
    Column({ space: 2 }) {
      Text(value)
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.muted'))
        .maxLines(2)
    }
    .layoutWeight(1)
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
      this.statCell('' + this.current().stats.totalAgentsSpawned, '已启动智能体')
      this.cellDivider()
      this.statCell(formatAgentTime(this.current().stats.totalAgentTimeMs), '智能体时间')
      this.cellDivider()
      this.statCell('' + this.current().stats.totalPRsCreated, '已创建 PR')
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 18, bottom: 16 })
  }

  @Builder
  hostChips() {
    Flex({ wrap: FlexWrap.Wrap }) {
      ForEach(this.entries, (entry: HostStats, index: number): void => {
        Button(entry.label)
          .height(32)
          .padding({ left: 14, right: 14 })
          .fontSize(12)
          .fontColor(index === this.selected ? $r('app.color.on_primary_action') : $r('app.color.ink'))
          .backgroundColor(index === this.selected ? $r('app.color.primary_action')
            : $r('app.color.subtle'))
          .borderRadius(16)
          .margin({ right: 8, bottom: 8 })
          .onClick((): void => { this.selected = index; })
      }, (entry: HostStats): string => 'host|' + entry.hostId)
    }
    .width('100%')
  }

  @Builder
  emptyCard() {
    Column({ space: 6 }) {
      Text('暂无使用情况')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
      Text('请在桌面端的设置 → 账户中添加账户。')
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
        refreshing: this.loading,
        showRefresh: true,
        onRefresh: (): void => { this.load(); }
      })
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
            if (this.currentError().length > 0) {
              Text(this.currentError())
                .fontSize(12)
                .fontColor($r('app.color.error_text'))
                .width('100%')
                .padding(12)
                .borderRadius(14)
                .backgroundColor($r('app.color.error_surface'))
            }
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
          }
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 4, bottom: 150 })
      }
      .align(Alignment.Top)
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
  }
}