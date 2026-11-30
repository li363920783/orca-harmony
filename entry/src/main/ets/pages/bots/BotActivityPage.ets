/**
 * The bot's Activity page: what it is doing now, what it finished, its automations, what it waits
 * on, and Up next (「四处看看」's suggestions), which this page marks seen when opened.
 */
import { common } from '@kit.AbilityKit';
import { BotRow, relativeTime } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  ActivityRow, AutomationRow, BotActivityView, UpNextItem, activityStateLabel,
  dismissBotSuggestion, markBotUpNextSeen, readBotActivity, startBotSuggestion
} from '../../orca/app/botActivityApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS, BOT_ROW_ICON_BG } from './BotPageHeader';

@ComponentV2
export struct BotActivityPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};
  /** Hands a suggestion's ask to the chat box. */
  @Event onAsk: (ask: string) => void = (ask: string): void => {};

  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local view: BotActivityView | undefined = undefined;
  @Local busy: boolean = false;
  @Local insets: WindowInsets = windowInsets();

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
    try {
      this.view = await readBotActivity(this.service, this.hostId, this.bot.id);
      this.errorText = '';
      if (this.view.upNext.length > 0) {
        markBotUpNextSeen(this.service, this.hostId, this.bot.id).then((): void => {},
          (): void => {});
      }
    } catch (err) {
      this.errorText = '读取活动失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.loading = false;
  }

  private openUrl(url: string): void {
    if (url.length === 0) {
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.openLink(url).then((): void => {}, (): void => {
        this.errorText = '打开链接失败，请复制后手动打开：' + url;
      });
    } catch (err) {
      this.errorText = '打开链接失败，请复制后手动打开：' + url;
    }
  }

  private async startSuggestion(item: UpNextItem): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      const ask = await startBotSuggestion(this.service, this.hostId, this.bot.id, item.id);
      this.onAsk(ask.length > 0 ? ask : item.ask);
      await this.load();
    } catch (err) {
      this.errorText = '启动失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.busy = false;
  }

  private async dismissSuggestion(item: UpNextItem): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      await dismissBotSuggestion(this.service, this.hostId, this.bot.id, item.id);
      await this.load();
    } catch (err) {
      this.errorText = '忽略失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.busy = false;
  }

  private hasAny(): boolean {    const view = this.view;
    if (view === undefined) {
      return false;
    }
    return view.inProgress.length > 0 || view.completed.length > 0
      || view.automations.length > 0 || view.waits.length > 0 || view.upNext.length > 0;
  }

  @Builder
  sectionTitle(title: string, count: number) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
      if (count > 0) {
        Text('' + count)
          .fontSize(11)
          .fontColor($r('app.color.faint'))
      }
    }
    .width('100%')
    .padding({ left: 6, right: 6 })
  }

  @Builder
  stateChip(state: string) {
    Text(activityStateLabel(state))
      .fontSize(10)
      .fontColor($r('app.color.ink_soft'))
      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
      .borderRadius(9)
      .backgroundColor($r('app.color.pill_neutral'))
  }

  @Builder
  activityLine(row: ActivityRow) {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(row.title.length > 0 ? row.title : '（没有标题）')
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          if (row.state.length > 0) {
            this.stateChip(row.state)
          }
          if (row.origin.length > 0) {
            Text(row.origin)
              .fontSize(11)
              .fontColor($r('app.color.muted'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          Text(relativeTime(row.at))
            .fontSize(11)
            .fontColor($r('app.color.faint'))
        }
        if (row.detail.length > 0) {
          Text(row.detail)
            .fontSize(11)
            .fontColor($r('app.color.ink_soft'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  automationLine(row: AutomationRow) {
    Row({ space: 12 }) {
      Column({ space: 3 }) {
        Text(row.name.length > 0 ? row.name : '没名字的自动化')
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          if (!row.enabled) {
            Text('已停用')
              .fontSize(10)
              .fontColor($r('app.color.muted'))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(9)
              .backgroundColor($r('app.color.pill_neutral'))
          }
          if (row.failing) {
            Text('上次失败')
              .fontSize(10)
              .fontColor($r('app.color.error_text'))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(9)
              .backgroundColor($r('app.color.error_surface'))
          }
          if (row.needsSignIn) {
            Text('需要登录')
              .fontSize(10)
              .fontColor($r('app.color.error_text'))
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(9)
              .backgroundColor($r('app.color.error_surface'))
          }
          Text(row.nextRunAt > 0 ? '下次 ' + relativeTime(row.nextRunAt) : '不再自动跑')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
        }
        if (row.lastRunState.length > 0) {
          Text('上次：' + activityStateLabel(row.lastRunState) + ' · ' + relativeTime(row.lastRunAt))
            .fontSize(11)
            .fontColor($r('app.color.muted'))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
  }

  @Builder
  upNextLine(item: UpNextItem) {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        Text(item.title)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (item.source.length > 0) {
          Text(item.source)
            .fontSize(10)
            .fontColor($r('app.color.muted'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(9)
            .backgroundColor($r('app.color.pill_neutral'))
        }
      }
      .width('100%')
      if (item.why.length > 0) {
        Text(item.why)
          .fontSize(12)
          .fontColor($r('app.color.ink_soft'))
          .width('100%')
      }
      Row({ space: 8 }) {
        if (item.ask.length > 0) {
          Button(this.busy ? '…' : '让它做')
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.on_primary_action'))
            .backgroundColor($r('app.color.primary_action'))
            .borderRadius(15)
            .enabled(!this.busy)
            .onClick((): void => { this.startSuggestion(item); })
        }
        Button('忽略')
          .height(30)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(15)
          .enabled(!this.busy)
          .onClick((): void => { this.dismissSuggestion(item); })
        if (item.link.length > 0) {
          Button('打开链接')
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(15)
            .onClick((): void => { this.openUrl(item.link); })
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
  }

  @Builder
  card(rows: ActivityRow[]) {
    Column({ space: 0 }) {
      ForEach(rows, (row: ActivityRow): void => {
        this.activityLine(row)
        Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 14 })
      }, (row: ActivityRow): string => row.key)
    }
    .width('100%')
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  @Builder
  automationCard(rows: AutomationRow[]) {
    Column({ space: 0 }) {
      ForEach(rows, (row: AutomationRow): void => {
        this.automationLine(row)
        Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 14 })
      }, (row: AutomationRow): string => row.key)
    }
    .width('100%')
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '活动',
        topInset: this.topInset(),
        actionLabel: '刷新',
        onBack: this.onBack,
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

          if (this.loading) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取活动…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.view !== undefined) {
            if (this.view.upNextRunning) {
              Row({ space: 8 }) {
                LoadingProgress().width(16).height(16).color($r('app.color.muted'))
                Text('它正在四处看看…').fontSize(12).fontColor($r('app.color.muted'))
              }
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.subtle'))
            }
            if (this.view.upNextError.length > 0) {
              Text('上次四处看看出错：' + this.view.upNextError)
                .fontSize(12)
                .fontColor($r('app.color.error_text'))
                .width('100%')
                .padding(12)
                .borderRadius(14)
                .backgroundColor($r('app.color.error_surface'))
            }

            if (this.view.upNext.length > 0) {
              this.sectionTitle('接下来', this.view.upNext.length)
              Column({ space: 0 }) {
                ForEach(this.view.upNext, (item: UpNextItem): void => {
                  this.upNextLine(item)
                  Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 14 })
                }, (item: UpNextItem): string => item.id)
              }
              .width('100%')
              .borderRadius(BOT_CARD_RADIUS)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
              .clip(true)
            }

            if (this.view.inProgress.length > 0) {
              this.sectionTitle('正在做', this.view.inProgress.length)
              this.card(this.view.inProgress)
            }
            if (this.view.waits.length > 0) {
              this.sectionTitle('等你或等条件', this.view.waits.length)
              this.automationCard(this.view.waits)
            }
            if (this.view.automations.length > 0) {
              this.sectionTitle('自动化', this.view.automations.length)
              this.automationCard(this.view.automations)
            }
            if (this.view.completed.length > 0) {
              this.sectionTitle('最近做完', this.view.completed.length)
              this.card(this.view.completed)
            }

            if (!this.hasAny()) {
              Column({ space: 8 }) {
                Stack() {
                  Text('🌤️').fontSize(22)
                }
                .width(44)
                .height(44)
                .borderRadius(14)
                .backgroundColor(BOT_ROW_ICON_BG)
                Text('现在没有活动')
                  .fontSize(14)
                  .fontColor($r('app.color.ink'))
                Text('它派出去的活、自动化和四处看看的结果都会出现在这里。')
                  .fontSize(12)
                  .fontColor($r('app.color.muted'))
                  .textAlign(TextAlign.Center)
              }
              .width('100%')
              .padding(24)
              .borderRadius(BOT_CARD_RADIUS)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
            }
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
}
