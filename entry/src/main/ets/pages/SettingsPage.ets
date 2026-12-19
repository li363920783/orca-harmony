/** Settings page, reached from the 44pt gear in a tab header. */
import { common, bundleManager } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { IconButton } from '../orca/ui/HomeHeader';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, SPRING } from '../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { GlassChip } from './PageChips';
import { LinkStatus } from '../orca/app/ConnectionService';
import { Haptics } from '../orca/platform/Haptics';
import { scanPairingLink } from '../orca/platform/scanPairing';
import { parsePairingInput } from '../orca/protocol/pairing';
import {
  applyAppearanceMode, AppearancePrefs, appearanceStore, FONT_LARGE, FONT_NORMAL, FONT_SMALL, fontLabel,
  loadAppearance, MODE_DARK, MODE_LIGHT, MODE_SYSTEM, modeLabel, persistAppearance, scaled
} from './AppearancePrefs';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

/** What an add-and-connect attempt should show the user. */
export class AddLinkResult {
  ok: boolean = false;
  message: string = '';
}

@ComponentV2
export struct SettingsPage {
  @Param statusText: string = '';
  @Param endpoint: string = '';
  @Param runtimeId: string = '';
  @Param workspaceCount: number = 0;
  @Param botCount: number = 0;
  /** Display names of every computer in the current fleet. */
  @Param computers: string[] = [];
  /** Automation rows on this host; the entry stays hidden while it is 0. */
  @Param automationCount: number = 0;
  /** Demo mode shows sample data and hides every real-connection control. */
  @Param demoMode: boolean = false;
  /** Every saved pairing link and what the last connect did with it. */
  @Param links: LinkStatus[] = [];
  @Event onAddLink: (link: string) => Promise<AddLinkResult> =
    (link: string): Promise<AddLinkResult> => Promise.resolve(new AddLinkResult());
  @Event onRemoveLink: (index: number) => void = (index: number): void => {};
  @Event onBack: () => void = (): void => {};
  @Event onReconnect: () => void = (): void => {};
  @Event onDisconnectKeep: () => void = (): void => {};
  @Event onChangeLink: () => void = (): void => {};
  @Event onOpenTasks: () => void = (): void => {};
  @Event onOpenAutomations: () => void = (): void => {};
  @Event onOpenMcp: () => void = (): void => {};
  @Event onExitDemo: () => void = (): void => {};
  @Event onReplayGuide: () => void = (): void => {};
  @Event onEnterDemo: () => void = (): void => {};

  @Local newLink: string = '';
  @Local scanning: boolean = false;
  @Local adding: boolean = false;
  @Local feedback: string = '';
  @Local feedbackOk: boolean = false;
  @Local prefs: AppearancePrefs = appearanceStore();
  @Local versionName: string = '';
  @Local versionCode: number = 0;
  @Local isDebug: boolean = false;
  @Local private insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    loadAppearance(context);
    try {
      const info = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      this.versionName = info.versionName;
      this.versionCode = info.versionCode;
      this.isDebug = info.appInfo !== undefined && info.appInfo !== null && info.appInfo.debug;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'bundle info unavailable: %{public}s',
        err instanceof Error ? err.message : 'unknown');
      this.versionName = '未知';
      this.versionCode = 0;
      this.isDebug = false;
    }
  }

  private topPad(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private busy(): boolean {
    return this.scanning || this.adding;
  }

  private confirmDisconnect(): void {
    AlertDialog.show({
      title: '断开连接？',
      message: '会断开当前电脑。配对链接保留在本机，可随时重新连接。',
      autoCancel: true,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: {
        value: '断开',
        fontColor: $r('app.color.danger'),
        action: (): void => { this.onDisconnectKeep(); }
      }
    });
  }

  private confirmRemoveLink(link: LinkStatus): void {
    const last = this.links.length <= 1;
    AlertDialog.show({
      title: '删除这条配对链接？',
      message: '会移除「' + link.label + '」的配对' + (last
        ? '。这是最后一台，本机缓存的首页和聊天内容也会一并清除。' : '，不影响其他已保存的电脑。'),
      autoCancel: true,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.danger'),
        action: (): void => { this.onRemoveLink(link.index); }
      }
    });
  }

  private confirmChangeLink(): void {
    AlertDialog.show({
      title: '更换配对链接？',
      message: '会清除当前保存的配对和本机缓存的首页、聊天内容，然后回到配对页。',
      autoCancel: true,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: {
        value: '更换',
        fontColor: $r('app.color.danger'),
        action: (): void => { this.onChangeLink(); }
      }
    });
  }

  private async scanAndAdd(): Promise<void> {
    if (this.busy()) {
      return;
    }
    this.scanning = true;
    this.feedback = '';
    this.feedbackOk = false;
    let scanned: string = '';
    try {
      const result = await scanPairingLink(this.context());
      if (!result.ok) {
        this.feedback = result.message;
        return;
      }
      scanned = result.link;
      this.newLink = result.link;
    } catch (err) {
      this.feedback = '扫码失败，请重试或粘贴配对链接';
      return;
    } finally {
      this.scanning = false;
    }
    await this.submitLink(scanned);
  }

  /** Validate and hand a link to the parent; resolves with explicit success/failure feedback. */
  private async submitLink(raw: string): Promise<void> {
    if (this.adding) {
      return;
    }
    const link = raw.trim();
    if (link.length === 0) {
      this.feedback = '请先粘贴 orca://pair 配对链接，或点「扫码添加」';
      this.feedbackOk = false;
      return;
    }
    if (parsePairingInput(link) === null) {
      this.feedback = '不是有效的 Orca 配对链接，请重新扫码或粘贴完整链接';
      this.feedbackOk = false;
      return;
    }
    this.adding = true;
    this.feedback = '';
    this.feedbackOk = false;
    try {
      const result = await this.onAddLink(link);
      this.feedback = result.message;
      this.feedbackOk = result.ok;
      if (result.ok) {
        this.newLink = '';
        Haptics.success();
      }
    } catch (err) {
      this.feedback = '添加失败，请稍后重试';
      this.feedbackOk = false;
    } finally {
      this.adding = false;
    }
  }

  private chooseMode(mode: string): void {
    this.prefs.mode = mode;
    applyAppearanceMode(this.context(), mode);
    persistAppearance(this.context());
  }

  private chooseFont(scale: number): void {
    this.prefs.fontScale = scale;
    persistAppearance(this.context());
  }

  private setNotifyEnabled(on: boolean): void {
    this.prefs.notifyEnabled = on;
    persistAppearance(this.context());
  }

  private setNotifyApprovals(on: boolean): void {
    this.prefs.notifyApprovals = on;
    persistAppearance(this.context());
  }

  private setNotifyTasksDone(on: boolean): void {
    this.prefs.notifyTasksDone = on;
    persistAppearance(this.context());
  }

  private linkStateText(link: LinkStatus): string {
    if (link.state === 'connected') {
      return '已连接';
    }
    if (link.state === 'standby') {
      return '待命';
    }
    if (link.state === 'failed') {
      return '连接失败';
    }
    if (link.state === 'pending') {
      return '连接中';
    }
    return '未连接';
  }

  private linkStateColor(link: LinkStatus): ResourceColor {
    if (link.state === 'connected') {
      return $r('app.color.running');
    }
    if (link.state === 'failed') {
      return $r('app.color.danger');
    }
    return $r('app.color.faint');
  }

  private fs(base: number): number {
    return scaled(base, this.prefs.fontScale);
  }

  private fontPreviewSize(): number {
    if (this.prefs.fontScale === FONT_SMALL) {
      return 12;
    }
    if (this.prefs.fontScale === FONT_LARGE) {
      return 16;
    }
    return 14;
  }

  @Builder
  metaRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(this.fs(12))
        .fontColor($r('app.color.faint'))
        .width(70)
      Text(value.length > 0 ? value : '—')
        .fontSize(this.fs(12))
        .fontColor($r('app.color.ink_soft'))
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
  }

  @Builder
  cardTitle(title: string) {
    Text(title)
      .fontSize(this.fs(12))
      .fontColor($r('app.color.muted'))
      .width('100%')
  }

  @Builder
  entryRow(label: string, hint: string, onTap: () => void) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(label)
          .fontSize(this.fs(13))
          .fontColor($r('app.color.ink_soft'))
          .width('100%')
        Text(hint)
          .fontSize(this.fs(10))
          .fontColor($r('app.color.faint'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
        .fontColor([$r('app.color.faint')])
    }
    .width('100%')
    .padding({ top: 6, bottom: 6 })
    .onClick((): void => { onTap(); })
  }

  @Builder
  toggleRow(label: string, hint: string, value: boolean, enabled: boolean,
    onChanged: (on: boolean) => void) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(label)
          .fontSize(this.fs(13))
          .fontColor($r('app.color.ink_soft'))
          .width('100%')
        Text(hint)
          .fontSize(this.fs(10))
          .fontColor($r('app.color.faint'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: value })
        .enabled(enabled)
        .opacity(enabled ? 1 : 0.4)
        .onChange((isOn: boolean): void => { onChanged(isOn); })
    }
    .width('100%')
    .opacity(enabled ? 1 : 0.55)
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        IconButton({ icon: $r('sys.symbol.chevron_left'), label: '返回', onTap: this.onBack })
        Text('设置')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 12, right: 18, top: this.topPad() + 6, bottom: 6 })
      .backgroundBlurStyle(GLASS_BLUR)
      .systemMaterial(glassThin())
      .border({ width: { bottom: 1 }, color: $r('app.color.header_border') })

      Scroll() {
        Column({ space: 12 }) {
          if (this.demoMode) {
            Column({ space: 10 }) {
              this.cardTitle('演示模式')
              Text('当前展示的是虚构示例数据，不会连接或上传任何内容。退出后回到配对页。')
                .fontSize(this.fs(12))
                .fontColor($r('app.color.ink_soft'))
                .lineHeight(18)
                .width('100%')
              Button('再看一遍新手引导')
                .width('100%')
                .height(44)
                .fontSize(14)
                .fontColor($r('app.color.ink'))
                .backgroundColor(Color.Transparent)
                .backgroundBlurStyle(GLASS_BLUR_THIN)
                .systemMaterial(glassThin())
                .border({ width: 1, color: $r('app.color.card_border') })
                .borderRadius(16)
                .onClick((): void => { this.onReplayGuide(); })
              Button('退出演示模式')
                .width('100%')
                .height(46)
                .fontSize(14)
                .fontColor($r('app.color.on_primary_action'))
                .backgroundColor($r('app.color.primary_action'))
                .borderRadius(18)
                .onClick((): void => { this.onExitDemo(); })
            }
            .width('100%')
            .padding(18)
            .borderRadius(22)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.notice_warning') })
          }
          // 连接
          Column({ space: 10 }) {
            this.cardTitle('连接')
            this.metaRow('状态', this.statusText)
            if (!this.demoMode) {
              this.metaRow('服务器', this.endpoint)
              this.metaRow('运行时', this.runtimeId)
            }
            this.metaRow('工作区', this.workspaceCount + ' 个 · ' + this.botCount + ' 个机器人')
            this.metaRow('电脑', this.computers.length + ' 台')
            ForEach(this.computers, (name: string): void => {
              Row({ space: 8 }) {
                Circle({ width: 8, height: 8 })
                  .fill($r('app.color.running'))
                Text(name)
                  .fontSize(12)
                  .fontColor($r('app.color.ink_soft'))
                  .layoutWeight(1)
                  .maxLines(1)
              }
              .width('100%')
              .padding({ left: 70 })
            }, (name: string): string => 'host|' + name)
            Divider()
              .color($r('app.color.divider'))
              .margin({ top: 4 })
            // The entry stays visible even at 0 tasks: hiding it made automations look absent.
            this.entryRow('自动化',
              this.automationCount > 0 ? this.automationCount + ' 个任务 · 定时、事件与一次性' : '定时、事件与一次性任务',
              this.onOpenAutomations)
            this.entryRow('MCP 服务器', '命令、URL、Agent 开关与登录状态', this.onOpenMcp)
          }
          .width('100%')
          .padding(18)
          .borderRadius(22)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

          if (!this.demoMode) {
            Column({ space: 4 }) {
              this.cardTitle('引导与体验')
              this.entryRow('新手引导', '3 页快速了解 Orca 与首页', this.onReplayGuide)
              this.entryRow('演示模式', '用虚构示例数据体验，不需要配对电脑', this.onEnterDemo)
            }
            .width('100%')
            .padding(18)
            .borderRadius(22)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })

            Button('重新连接')
              .width('100%')
              .height(48)
              .fontSize(14)
              .fontColor($r('app.color.ink'))
              .backgroundColor(Color.Transparent)
              .backgroundBlurStyle(GLASS_BLUR_THIN)
              .systemMaterial(glassThin())
              .border({ width: 1, color: $r('app.color.card_border') })
              .borderRadius(18)
              .onClick((): void => { this.onReconnect(); })
            Button('断开连接（保留配对）')
              .width('100%')
              .height(48)
              .fontSize(14)
              .fontColor($r('app.color.ink'))
              .backgroundColor(Color.Transparent)
              .backgroundBlurStyle(GLASS_BLUR_THIN)
              .systemMaterial(glassThin())
              .border({ width: 1, color: $r('app.color.card_border') })
              .borderRadius(18)
              .onClick((): void => { this.confirmDisconnect(); })

            // 已保存的链接：每条一个删除入口
            Column({ space: 10 }) {
              this.cardTitle('已保存的链接')
              if (this.links.length === 0) {
                Text('还没有保存任何配对链接。')
                  .fontSize(this.fs(12))
                  .fontColor($r('app.color.faint'))
                  .width('100%')
              }
              ForEach(this.links, (link: LinkStatus): void => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Row({ space: 6 }) {
                      Circle({ width: 8, height: 8 })
                        .fill(this.linkStateColor(link))
                      Text(link.label)
                        .fontSize(this.fs(13))
                        .fontColor($r('app.color.ink_soft'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                    }
                    .width('100%')
                    Text(this.linkStateText(link) +
                      (link.kind.length > 0 ? ' · ' + (link.kind === 'relay' ? '中转' : '直连') : '') +
                      (link.detail.length > 0 ? ' · ' + link.detail : ''))
                      .fontSize(this.fs(10))
                      .fontColor(link.state === 'failed' ? $r('app.color.danger') : $r('app.color.faint'))
                      .width('100%')
                      .maxLines(3)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)

                  Button('删除这条链接')
                    .height(32)
                    .fontSize(11)
                    .fontColor($r('app.color.danger'))
                    .backgroundColor(Color.Transparent)
                    .border({ width: 1, color: $r('app.color.danger') })
                    .borderRadius(12)
                    .onClick((): void => { this.confirmRemoveLink(link); })
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              }, (link: LinkStatus): string => 'link|' + link.index + '|' + link.state + '|' + link.detail)
            }
            .width('100%')
            .padding(18)
            .borderRadius(22)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })

            // 再连一台电脑
            Column({ space: 10 }) {
              this.cardTitle('再连一台电脑')
              TextInput({ text: this.newLink, placeholder: '粘贴另一台机器的 orca://pair 链接' })
                .type(InputType.Password)
                .height(44)
                .fontSize(13)
                .onChange((value: string): void => { this.newLink = value; })
              Row({ space: 10 }) {
                Button(this.scanning ? '扫码中…' : '扫码添加')
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(14)
                  .fontColor($r('app.color.ink'))
                  .backgroundColor(Color.Transparent)
                  .backgroundBlurStyle(GLASS_BLUR_THIN)
                  .systemMaterial(glassThin())
                  .border({ width: 1, color: $r('app.color.card_border') })
                  .borderRadius(16)
                  .enabled(!this.busy())
                  .onClick((): void => {
                    Haptics.soft();
                    this.scanAndAdd();
                  })
                Button(this.adding ? '连接中…' : '添加并连接')
                  .layoutWeight(1)
                  .height(44)
                  .fontSize(14)
                  .fontColor($r('app.color.ink'))
                  .backgroundColor(Color.Transparent)
                  .backgroundBlurStyle(GLASS_BLUR_THIN)
                  .systemMaterial(glassThin())
                  .border({ width: 1, color: $r('app.color.card_border') })
                  .borderRadius(16)
                  .enabled(!this.busy())
                  .onClick((): void => {
                    Haptics.soft();
                    this.submitLink(this.newLink);
                  })
              }
              .width('100%')
              .opacity(this.busy() ? 0.55 : 1)
              if (this.busy()) {
                Row({ space: 8 }) {
                  LoadingProgress()
                    .width(18)
                    .height(18)
                    .color($r('app.color.ink_soft'))
                  Text(this.scanning ? '正在打开扫码…' : '正在添加并连接，请稍候…')
                    .fontSize(11)
                    .fontColor($r('app.color.ink_soft'))
                    .layoutWeight(1)
                }
                .width('100%')
              }
              if (this.feedback.length > 0) {
                Text(this.feedback)
                  .fontSize(11)
                  .fontColor(this.feedbackOk ? $r('app.color.running') : $r('app.color.error_text'))
                  .width('100%')
              }
              Text('每台电脑一条独立连接，列表按电脑分段；配对链接含 device token，不要外发。')
                .fontSize(11)
                .fontColor($r('app.color.faint'))
            }
            .width('100%')
            .padding(18)
            .borderRadius(22)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
          }

          // 任务
          Column({ space: 10 }) {
            this.cardTitle('任务')
            Row({ space: 12 }) {
              Stack() {
                Text('☑')
                  .fontSize(18)
                  .fontColor($r('app.color.ink_soft'))
              }
              .width(34)
              .height(34)
              .borderRadius(11)
              .backgroundColor($r('app.color.subtle'))
              Column({ space: 2 }) {
                Text('Linear 任务')
                  .fontSize(this.fs(14))
                  .fontColor($r('app.color.ink'))
                  .width('100%')
                Text('团队、问题列表、详情与评论')
                  .fontSize(this.fs(10))
                  .fontColor($r('app.color.faint'))
                  .width('100%')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.chevron_right'))
                .fontSize(14)
                .fontColor([$r('app.color.faint')])
            }
            .width('100%')
            .constraintSize({ minHeight: 52 })
            .onClick((): void => { this.onOpenTasks(); })
          }
          .width('100%')
          .padding(18)
          .borderRadius(22)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

          // 外观
          Column({ space: 12 }) {
            this.cardTitle('外观')
            Text('主题')
              .fontSize(this.fs(11))
              .fontColor($r('app.color.faint'))
              .width('100%')
            Row({ space: 8 }) {
              GlassChip({
                label: modeLabel(MODE_SYSTEM),
                active: this.prefs.mode === MODE_SYSTEM,
                onTap: (): void => { this.chooseMode(MODE_SYSTEM); }
              })
              GlassChip({
                label: modeLabel(MODE_LIGHT),
                active: this.prefs.mode === MODE_LIGHT,
                onTap: (): void => { this.chooseMode(MODE_LIGHT); }
              })
              GlassChip({
                label: modeLabel(MODE_DARK),
                active: this.prefs.mode === MODE_DARK,
                onTap: (): void => { this.chooseMode(MODE_DARK); }
              })
            }
            .width('100%')
            Text('字号')
              .fontSize(this.fs(11))
              .fontColor($r('app.color.faint'))
              .width('100%')
            Row({ space: 8 }) {
              GlassChip({
                label: fontLabel(FONT_SMALL),
                active: this.prefs.fontScale === FONT_SMALL,
                onTap: (): void => { this.chooseFont(FONT_SMALL); }
              })
              GlassChip({
                label: fontLabel(FONT_NORMAL),
                active: this.prefs.fontScale === FONT_NORMAL,
                onTap: (): void => { this.chooseFont(FONT_NORMAL); }
              })
              GlassChip({
                label: fontLabel(FONT_LARGE),
                active: this.prefs.fontScale === FONT_LARGE,
                onTap: (): void => { this.chooseFont(FONT_LARGE); }
              })
            }
            .width('100%')
            Text('预览：文件、终端与设置里的文字会按这个字号显示。')
              .fontSize(this.fontPreviewSize())
              .fontColor($r('app.color.ink_soft'))
              .width('100%')
              .padding(10)
              .borderRadius(12)
              .backgroundColor($r('app.color.subtle'))
          }
          .width('100%')
          .padding(18)
          .borderRadius(22)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

          // 通知
          Column({ space: 12 }) {
            this.cardTitle('通知')
            this.toggleRow('允许提醒', '总开关；关闭后下面两项都不再推送', this.prefs.notifyEnabled, true,
              (on: boolean): void => { this.setNotifyEnabled(on); })
            Divider().color($r('app.color.divider'))
            this.toggleRow('Agent 需要你批准时提醒', '桌面端收到批准请求时推送', this.prefs.notifyApprovals,
              this.prefs.notifyEnabled, (on: boolean): void => { this.setNotifyApprovals(on); })
            Divider().color($r('app.color.divider'))
            this.toggleRow('任务完成时提醒', 'Agent 会话或任务完成时推送', this.prefs.notifyTasksDone,
              this.prefs.notifyEnabled, (on: boolean): void => { this.setNotifyTasksDone(on); })
            Text('偏好保存在本机。开关只在已连接时生效，事件由桌面端推来，走后进系统通知中心。')
              .fontSize(this.fs(10))
              .fontColor($r('app.color.faint'))
              .width('100%')
          }
          .width('100%')
          .padding(18)
          .borderRadius(22)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

          // 关于
          Column({ space: 10 }) {
            this.cardTitle('关于')
            this.metaRow('应用', 'Orca')
            this.metaRow('版本', this.versionName.length > 0 ? this.versionName : '未知')
            this.metaRow('构建号', this.versionCode > 0 ? '' + this.versionCode : '未知')
            this.metaRow('构建类型', this.isDebug ? '调试' : '发布')
            this.metaRow('开源许可', 'MIT（Orca 仓库 LICENSE）')
            this.metaRow('客户端', '原生 ArkTS / ArkUI')
          }
          .width('100%')
          .padding(18)
          .borderRadius(22)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

          if (!this.demoMode) {
            Button('更换配对链接')
              .width('100%')
              .height(48)
              .fontSize(14)
              .fontColor($r('app.color.danger'))
              .backgroundColor(Color.Transparent)
              .backgroundBlurStyle(GLASS_BLUR_THIN)
              .systemMaterial(glassThin())
              .border({ width: 1, color: $r('app.color.danger') })
              .borderRadius(18)
              .onClick((): void => { this.confirmChangeLink(); })
          }
          Text('Orca')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 8 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 40 })
      }
      .align(Alignment.Top)
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .animation({ curve: SPRING })
  }
}