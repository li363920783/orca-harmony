/** Automations: grouped list, enable switches, and a detail page with recent runs. */
import { curves, promptAction } from '@kit.ArkUI';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  AutomationInfo, GROUP_EVENT, GROUP_ONCE, GROUP_SCHEDULED, nextRunText, readAutomations,
  setAutomationEnabled, triggerText
} from '../../orca/app/automationApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from '../bots/BotPageHeader';
import { AutomationDetailPage } from './AutomationDetailPage';

@ComponentV2
export struct AutomationsPage {
  @Param service: ConnectionService = new ConnectionService();
  /** Empty for the paired desktop; `runtime:…` for a relayed server. */
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local automations: AutomationInfo[] = [];
  @Local savingId: string = '';
  @Local detail: AutomationInfo | undefined = undefined;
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
    this.errorText = '';
    try {
      const info = await readAutomations(this.service, this.hostId);
      this.automations = info.automations;
    } catch (err) {
      this.errorText = '读取自动化失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.loading = false;
  }

  private async toggle(automation: AutomationInfo, enabled: boolean): Promise<void> {
    if (this.savingId.length > 0) {
      return;
    }
    this.savingId = automation.id;
    this.errorText = '';
    try {
      const updated = await setAutomationEnabled(this.service, this.hostId, automation.id, enabled);
      this.applyUpdate(updated);
      promptAction.showToast({ message: enabled ? '已启用' : '已停用' });
    } catch (err) {
      const reason = err instanceof Error ? err.message : '未知错误';
      // The switch reads the model, so re-reading the list is the rollback.
      promptAction.showToast({ message: '保存失败：' + reason });
      this.errorText = '保存失败：' + reason;
      await this.load();
    }
    this.savingId = '';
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

  private openDetail(automation: AutomationInfo): void {
    animateTo({ curve: curves.springMotion(0.35, 0.9) }, (): void => {
      this.detail = automation;
    });
  }

  private closeDetail(): void {
    animateTo({ curve: curves.springMotion(0.35, 0.9) }, (): void => {
      this.detail = undefined;
      this.load();
    });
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
        Text(triggerText(automation))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(nextRunText(automation))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick((): void => { this.openDetail(automation); })

      Toggle({ type: ToggleType.Switch, isOn: automation.enabled })
        .enabled(this.savingId.length === 0 || this.savingId === automation.id)
        .onChange((on: boolean): void => { this.toggle(automation, on); })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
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
      BotPageHeader({
        title: '自动化',
        topInset: this.topInset(),
        actionLabel: '刷新',
        actionBusy: this.loading,
        actionEnabled: !this.loading,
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
          Text('开关立即写回电脑；稍后生效的下次运行时间会随列表刷新。')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .padding({ left: 4 })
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
        AutomationDetailPage({
          automation: this.detail,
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