/**
 * Reorder one computer's bots and rooms, the order its Manual sidebar keeps.
 *
 * Android drags inside a sheet; this sheet moves one row at a time with arrows and writes the
 * same two RPCs per move — `bots.update {sidebarOrder}` and `bots.groups.reorder`.
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { BotUpdates, updateBot } from '../../orca/app/botApi';
import { BotGroupInfo, listBotGroups, reorderBotGroup } from '../../orca/app/botGroupsApi';
import { BotAvatar } from '../../orca/ui/BotAvatar';
import { GLASS_BLUR, glassSurface, SPRING_SOFT } from '../../orca/ui/Chrome';
import { BOT_CARD_RADIUS } from './BotPageHeader';
import { hostErrorText } from '../../orca/app/hostErrors';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

/** One row of the order: a bot or a room; both share the computer's single place numbering. */
class OrderEntry {
  key: string = '';
  id: string = '';
  isGroup: boolean = false;
  name: string = '';
  /** -1 when the host never placed this row. */
  sidebarOrder: number = -1;
  createdAt: number = 0;
  /** The bot this row draws; empty for a room. */
  bot: BotRow = new BotRow();
}

/** Host contract (`src/shared/bots/bot-homes.ts`): placed ascending, unplaced first, then newest made. */
function sortEntries(list: OrderEntry[]): OrderEntry[] {
  const out: OrderEntry[] = list.slice();
  out.sort((a: OrderEntry, b: OrderEntry): number => {
    if (a.sidebarOrder !== b.sidebarOrder) {
      return a.sidebarOrder - b.sidebarOrder;
    }
    if (a.createdAt !== b.createdAt) {
      return b.createdAt - a.createdAt;
    }
    return 0;
  });
  return out;
}

@ComponentV2
export struct BotReorderSheet {
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Param bots: BotRow[] = [];
  @Event onClose: () => void = (): void => {};

  @Local entries: OrderEntry[] = [];
  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  /** False when the room list could not be read; renaming places then would collide with rooms we cannot see. */
  @Local roomsLoaded: boolean = false;

  aboutToAppear(): void {
    this.load();
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.errorText = '';
    const list: OrderEntry[] = [];
    for (let i = 0; i < this.bots.length; i++) {
      const bot = this.bots[i];
      if (bot.hostId !== this.hostId) {
        continue;
      }
      const entry = new OrderEntry();
      entry.key = 'bot:' + bot.id;
      entry.id = bot.id;
      entry.name = bot.name;
      entry.sidebarOrder = bot.sidebarOrder;
      entry.createdAt = bot.createdAt;
      entry.bot = bot;
      list.push(entry);
    }
    try {
      const groups: BotGroupInfo[] = await listBotGroups(this.service, this.hostId);
      for (let i = 0; i < groups.length; i++) {
        const group = groups[i];
        const entry = new OrderEntry();
        entry.key = 'group:' + group.id;
        entry.id = group.id;
        entry.isGroup = true;
        entry.name = group.name;
        entry.sidebarOrder = group.sidebarOrder;
        entry.createdAt = group.createdAt;
        list.push(entry);
      }
      this.roomsLoaded = true;
    } catch (err) {
      // A host too old to answer groups still shows its bots, but no move is offered: renumbering
      // without the rooms would hand the host places that collide with rooms it still remembers.
      this.roomsLoaded = false;
      hilog.warn(DOMAIN, TAG, 'bots.groups.list failed: %{public}s',
        err instanceof Error ? err.message : 'unknown');
    }
    this.entries = sortEntries(list);
    this.loading = false;
  }

  /**
   * The places these rows take: the ones they already hold when each is unique, else 0..n-1 —
   * the same rule a drop uses, so a manual order is never renumbered needlessly.
   */
  private slots(): number[] {
    let allPlaced = true;
    const held: number[] = [];
    for (let i = 0; i < this.entries.length; i++) {
      const order = this.entries[i].sidebarOrder;
      if (order < 0) {
        allPlaced = false;
      } else {
        held.push(order);
      }
    }
    let unique = allPlaced;
    for (let i = 0; unique && i < held.length; i++) {
      for (let j = i + 1; j < held.length; j++) {
        if (held[i] === held[j]) {
          unique = false;
          break;
        }
      }
    }
    if (unique) {
      held.sort((a: number, b: number): number => a - b);
      return held;
    }
    const fromZero: number[] = [];
    for (let i = 0; i < this.entries.length; i++) {
      fromZero.push(i);
    }
    return fromZero;
  }

  /** Moves one row and writes only the places that changed, as one drop does on the phone. */
  private async move(index: number, delta: number): Promise<void> {
    const to = index + delta;
    if (this.saving || !this.roomsLoaded || to < 0 || to >= this.entries.length) {
      return;
    }
    const next: OrderEntry[] = this.entries.slice();
    const moved = next[index];
    next[index] = next[to];
    next[to] = moved;
    this.entries = next;
    this.saving = true;
    this.errorText = '';
    const places = this.slots();
    const jobs: Promise<void>[] = [];
    for (let i = 0; i < next.length; i++) {
      const entry = next[i];
      const place = places[i];
      if (entry.sidebarOrder === place) {
        continue;
      }
      entry.sidebarOrder = place;
      if (entry.isGroup) {
        jobs.push(reorderBotGroup(this.service, this.hostId, entry.id, place));
      } else {
        // The sheet reads bot order back from the parent on reopen, so the parent must learn it too.
        entry.bot.sidebarOrder = place;
        const updates = new BotUpdates();
        updates.sidebarOrder = place;
        jobs.push(updateBot(this.service, this.hostId, entry.id, updates).then((): void => {}));
      }
    }
    try {
      await Promise.all(jobs);
    } catch (err) {
      // Some writes may have landed; the host is the only truth. Say so rather than show a guess.
      this.errorText = '保存顺序失败：' + hostErrorText(err);
      hilog.warn(DOMAIN, TAG, 'reorder write failed: %{public}s', this.errorText);
      this.saving = false;
      return;
    }
    this.saving = false;
  }

  @Builder
  row(entry: OrderEntry, index: number) {
    Row({ space: 12 }) {
      if (entry.isGroup) {
        Stack() {
          Text(entry.name.length > 0 ? entry.name.substring(0, 1).toUpperCase() : '群')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
        }
        .width(32)
        .height(32)
        .borderRadius(11)
        .backgroundColor($r('app.color.subtle'))
      } else {
        BotAvatar({ bot: entry.bot, diameter: 32, surface: $r('app.color.canvas'), showStatus: false })
      }
      Column({ space: 2 }) {
        Text(entry.name.length > 0 ? entry.name : (entry.isGroup ? '未命名房间' : '未命名机器人'))
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (entry.isGroup) {
          Text('房间')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      SymbolGlyph($r('sys.symbol.chevron_up'))
        .fontSize(18)
        .fontColor([index === 0 || this.saving ? $r('app.color.faint') : $r('app.color.muted')])
        .opacity(index === 0 ? 0.35 : 1)
        .padding(6)
        .onClick((): void => { this.move(index, -1); })
      SymbolGlyph($r('sys.symbol.chevron_down'))
        .fontSize(18)
        .fontColor([index === this.entries.length - 1 || this.saving
          ? $r('app.color.faint') : $r('app.color.muted')])
        .opacity(index === this.entries.length - 1 ? 0.35 : 1)
        .padding(6)
        .onClick((): void => { this.move(index, 1); })
    }
    .width('100%')
    .padding({ left: 14, right: 8, top: 8, bottom: 8 })
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        Text('调整顺序')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
        Text('完成')
          .fontSize(15)
          .fontColor($r('app.color.primary_action'))
          .opacity(this.saving ? 0.4 : 1)
          .padding({ left: 10, top: 6, bottom: 6 })
          .onClick((): void => {
            if (!this.saving) {
              this.onClose();
            }
          })
      }
      .width('100%')
      .padding({ left: 18, right: 18, top: 4, bottom: 10 })
      .alignItems(VerticalAlign.Center)

      Scroll() {
        Column({ space: 12 }) {
          Text('这里的顺序就是电脑侧栏的顺序。每移动一次立即保存。')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .padding({ left: 4 })
          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .fontColor($r('app.color.error_text'))
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.error_surface'))
          }
          if (this.loading) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.entries.length === 0) {
            Text('这台电脑还没有机器人。')
              .fontSize(13)
              .fontColor($r('app.color.muted'))
              .width('100%')
              .padding(16)
          } else {
            Column({ space: 0 }) {
              ForEach(this.entries, (entry: OrderEntry, index: number): void => {
                this.row(entry, index)
                Divider()
                  .strokeWidth(1)
                  .color($r('app.color.divider'))
                  .margin({ left: 58 })
              }, (entry: OrderEntry): string => entry.key)
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)
            .animation({ curve: SPRING_SOFT })
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, bottom: 32 })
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
