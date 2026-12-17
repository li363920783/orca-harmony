/** A bot's Items inbox: 待你处理 first, then the work in progress and the rest, grouped like the desktop. */
import { BotRow, relativeTime } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { BotConfig, readBot } from '../../orca/app/botApi';
import {
  BotItemGroupInfo, BotItemInfo, BotItemsOptions, BotItemsPageInfo, GROUP_NEEDS_YOU,
  isItemUnseen, markBotItemsOpened, readBotItems, statusIcon, statusLabel
} from '../../orca/app/botItemsApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';
import { BotItemDetailPage } from './BotItemDetailPage';

@ComponentV2
export struct BotItemsPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local page: BotItemsPageInfo | undefined = undefined;
  @Local expanded: string[] = [];
  @Local detail: BotItemInfo | undefined = undefined;
  @Local staleDays: number | null = 5;
  @Local insets: WindowInsets = windowInsets();
  /** The inbox marks itself read once per visit; the dots stay until the next refresh. */
  private markedOpened: boolean = false;
  /** The seen-mark call in flight; leaving the page waits for it so the home refresh sees it. */
  private markPromise: Promise<void> | undefined = undefined;

  aboutToAppear(): void {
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
      try {
        const config: BotConfig | null = await readBot(this.service, this.hostId, this.bot.id);
        if (config !== null) {
          this.staleDays = config.itemsStale === 'never' ? null
            : (config.itemsStale.length > 0 ? Number(config.itemsStale) : 5);
        }
      } catch (err) {
        // The stale setting is a refinement: its failure keeps the default days.
      }
      const options = new BotItemsOptions();
      options.staleDays = this.staleDays;
      options.now = Date.now();
      const page = await readBotItems(this.service, this.hostId, this.bot.id, options);
      this.page = page;
      const open: string[] = [];
      for (let i = 0; i < page.groups.length; i++) {
        if (!page.groups[i].collapsed) {
          open.push(page.groups[i].id);
        }
      }
      this.expanded = open;
      if (!this.markedOpened && page.seenEventId.length > 0) {
        this.markedOpened = true;
        // Best effort, like the desktop: a failed mark only leaves the dots for next time.
        this.markPromise = markBotItemsOpened(this.service, this.hostId, this.bot.id, page.seenEventId)
          .catch((): void => {});
      }
    } catch (err) {
      this.errorText = '读取待办失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  private isExpanded(group: BotItemGroupInfo): boolean {
    return this.expanded.indexOf(group.id) >= 0;
  }

  private toggle(group: BotItemGroupInfo): void {
    const next: string[] = [];
    let found = false;
    for (let i = 0; i < this.expanded.length; i++) {
      if (this.expanded[i] === group.id) {
        found = true;
      } else {
        next.push(this.expanded[i]);
      }
    }
    if (!found) {
      next.push(group.id);
    }
    this.expanded = next;
  }

  private rowSummary(item: BotItemInfo): string {
    if (item.questionGist.length > 0) {
      return item.questionGist;
    }
    if (item.waitText.length > 0) {
      return item.waitText;
    }
    if (item.description.length > 0) {
      const firstLine = item.description.split('\n')[0];
      return firstLine.length > 80 ? firstLine.substring(0, 80) + '…' : firstLine;
    }
    return statusLabel(item.status);
  }

  private isUnread(item: BotItemInfo): boolean {
    const page = this.page;
    return page !== undefined && isItemUnseen(item, page.seenEventId);
  }

  private openItem(item: BotItemInfo): void {
    this.detail = item;
  }

  private closeDetail(): void {
    this.detail = undefined;
    this.load();
  }

  /** Back out only after the seen-mark RPC lands: the caller refreshes the home badge on pop. */
  private async leave(): Promise<void> {
    const pending = this.markPromise;
    if (pending !== undefined) {
      this.markPromise = undefined;
      try {
        await pending;
      } catch (err) {
        // Best effort: the dots clear on the next visit.
      }
    }
    this.onBack();
  }

  @Builder
  itemRow(item: BotItemInfo) {
    Row({ space: 12 }) {
      Stack() {
        Text(statusIcon(item.status))
          .fontSize(17)
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundColor(item.status === GROUP_NEEDS_YOU ? $r('app.color.error_surface')
        : $r('app.color.subtle'))
      Column({ space: 3 }) {
        Row({ space: 6 }) {
          Text(item.title)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (this.isUnread(item)) {
            Circle()
              .width(7)
              .height(7)
              .fill($r('app.color.session_accent'))
          }
        }
        Text(this.rowSummary(item))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(statusLabel(item.status) + ' · ' + relativeTime(item.lastActivityAt))
          .fontSize(10)
          .fontColor($r('app.color.faint'))
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('›')
        .fontSize(18)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    .onClick((): void => { this.openItem(item); })
  }

  @Builder
  groupSection(group: BotItemGroupInfo) {
    if (group.items.length > 0) {
      Column({ space: 0 }) {
        Row({ space: 8 }) {
          Text(group.title)
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(group.id === GROUP_NEEDS_YOU ? $r('app.color.error_text')
              : $r('app.color.muted'))
          Text('' + group.items.length)
            .fontSize(11)
            .fontColor($r('app.color.faint'))
          Blank()
          Text(this.isExpanded(group) ? '收起' : '展开')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 8 })
        .onClick((): void => { this.toggle(group); })

        if (this.isExpanded(group)) {
          ForEach(group.items, (item: BotItemInfo): void => {
            Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 60 })
            this.itemRow(item)
          }, (item: BotItemInfo): string => 'item|' + item.uid)
        }
      }
      .width('100%')
      .borderRadius(BOT_CARD_RADIUS)
      .backgroundBlurStyle(GLASS_BLUR)
      .systemMaterial(glassSurface())
      .border({ width: 1, color: $r('app.color.card_border') })
      .clip(true)
    }
  }

  @Builder
  listView() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '待你处理',
        topInset: this.topInset(),
        actionLabel: '刷新',
        actionBusy: this.loading,
        actionEnabled: !this.loading,
        onBack: (): void => { this.leave(); },
        onAction: (): void => { this.load(); }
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
          if (this.loading && this.page === undefined) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取待办…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.page !== undefined && this.page.total === 0) {
            Column({ space: 6 }) {
              Text('干干净净，没有待你处理的事')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.ink'))
              Text('机器人需要你时会在这里列出来。')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
            .padding(18)
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
          } else if (this.page !== undefined) {
            ForEach(this.page.groups, (group: BotItemGroupInfo): void => {
              this.groupSection(group)
            }, (group: BotItemGroupInfo): string => 'group|' + group.id)
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, bottom: 40 })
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

  build() {
    Stack() {
      if (this.detail !== undefined) {
        BotItemDetailPage({
          item: this.detail,
          service: this.service,
          hostId: this.hostId,
          onBack: (): void => { this.closeDetail(); }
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
