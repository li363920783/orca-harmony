/** Settings page, reached from the 44pt gear in a tab header. */
import { common, bundleManager } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { IconButton } from '../orca/ui/HomeHeader';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, SPRING } from '../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { GlassChip } from './PageChips';
import {
  applyAppearanceMode, AppearancePrefs, appearanceStore, FONT_LARGE, FONT_NORMAL, FONT_SMALL, fontLabel,
  loadAppearance, MODE_DARK, MODE_LIGHT, MODE_SYSTEM, modeLabel, persistAppearance
} from './AppearancePrefs';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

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
  @Event onAddLink: (link: string) => void = (link: string): void => {};
  @Event onBack: () => void = (): void => {};
  @Event onReconnect: () => void = (): void => {};
  @Event onDisconnectKeep: () => void = (): void => {};
  @Event onChangeLink: () => void = (): void => {};
  @Event onOpenAutomations: () => void = (): void => {};
  @Event onOpenMcp: () => void = (): void => {};

  @Local newLink: string = '';
  @Local prefs: AppearancePrefs = appearanceStore();
  @Local versionName: string = '';
  @Local versionCode: number = 0;
  @Local private insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    loadAppearance(context);
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.versionName = info.versionName;
      this.versionCode = info.versionCode;
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'bundle info unavailable: %{public}s',
        err instanceof Error ? err.message : 'unknown');
      this.versionName = '未知';
      this.versionCode = 0;
    }
  }

  private topPad(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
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

  private setSessionsNotify(on: boolean): void {
    this.prefs.notifySessions = on;
    persistAppearance(this.context());
  }

  private setTerminalsNotify(on: boolean): void {
    this.prefs.notifyTerminals = on;
    persistAppearance(this.context());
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
        .fontSize(12)
        .fontColor($r('app.color.faint'))
        .width(70)
      Text(value.length > 0 ? value : '—')
        .fontSize(12)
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
      .fontSize(12)
      .fontColor($r('app.color.muted'))
      .width('100%')
  }

  @Builder
  entryRow(label: string, hint: string, onTap: () => void) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(label)
          .fontSize(13)
          .fontColor($r('app.color.ink_soft'))
          .width('100%')
        Text(hint)
          .fontSize(10)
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
  toggleRow(label: string, hint: string, value: boolean, onChanged: (on: boolean) => void) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(label)
          .fontSize(13)
          .fontColor($r('app.color.ink_soft'))
          .width('100%')
        Text(hint)
          .fontSize(10)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Toggle({ type: ToggleType.Switch, isOn: value })
        .onChange((isOn: boolean): void => { onChanged(isOn); })
    }
    .width('100%')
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

      Scroll() {
        Column({ space: 12 }) {
          // 连接
          Column({ space: 10 }) {
            this.cardTitle('连接')
            this.metaRow('状态', this.statusText)
            this.metaRow('服务器', this.endpoint)
            this.metaRow('运行时', this.runtimeId)
            this.metaRow('工作区', this.workspaceCount + ' 个 · ' + this.botCount + ' 个机器人')
            this.metaRow('电脑', this.computers.length + ' 台')
            ForEach(this.computers, (name: string): void => {
              Row({ space: 8 }) {
                Circle({ width: 7, height: 7 })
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
            if (this.automationCount > 0) {
              this.entryRow('自动化', this.automationCount + ' 个任务 · 定时、事件与一次性',
                this.onOpenAutomations)
            }
            this.entryRow('MCP 服务器', '命令、URL、Agent 开关与登录状态', this.onOpenMcp)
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
            .onClick((): void => { this.onDisconnectKeep(); })

          // 再连一台电脑
          Column({ space: 10 }) {
            this.cardTitle('再连一台电脑')
            TextInput({ text: this.newLink, placeholder: '粘贴另一台机器的 orca://pair 链接' })
              .type(InputType.Password)
              .height(44)
              .fontSize(13)
              .onChange((value: string): void => { this.newLink = value; })
            Button('添加并连接')
              .width('100%')
              .height(44)
              .fontSize(14)
              .fontColor($r('app.color.ink'))
              .backgroundColor(Color.Transparent)
              .backgroundBlurStyle(GLASS_BLUR_THIN)
              .systemMaterial(glassThin())
              .border({ width: 1, color: $r('app.color.card_border') })
              .borderRadius(16)
              .onClick((): void => {
                const link = this.newLink;
                this.newLink = '';
                this.onAddLink(link);
              })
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

          // 外观
          Column({ space: 12 }) {
            this.cardTitle('外观')
            Text('主题')
              .fontSize(11)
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
              .fontSize(11)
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
            this.toggleRow('会话完成提醒', 'Agent 会话结束时提醒', this.prefs.notifySessions,
              (on: boolean): void => { this.setSessionsNotify(on); })
            Divider().color($r('app.color.divider'))
            this.toggleRow('终端输出提醒', '后台终端产生新输出时提醒', this.prefs.notifyTerminals,
              (on: boolean): void => { this.setTerminalsNotify(on); })
            Text('偏好保存在本机；系统通知渠道由桌面端与手机系统决定。')
              .fontSize(10)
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
            this.metaRow('应用', 'Orca Native')
            this.metaRow('版本', this.versionName.length > 0 ? this.versionName : '未知')
            this.metaRow('构建号', this.versionCode > 0 ? '' + this.versionCode : '未知')
            this.metaRow('客户端', '原生 ArkTS / ArkUI')
          }
          .width('100%')
          .padding(18)
          .borderRadius(22)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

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
            .onClick((): void => { this.onChangeLink(); })
          Text('Orca Native · 原生鸿蒙客户端')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 8 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 40 })
      }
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