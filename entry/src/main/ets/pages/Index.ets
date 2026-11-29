import { common } from '@kit.AbilityKit';
import { curves } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HdsNavigation, HdsNavigationTitleMode, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { ConnectionService, ConnectResult, WorkspaceRow } from '../orca/app/ConnectionService';
import { OfferStore } from '../orca/platform/OfferStore';
import { Haptics } from '../orca/platform/Haptics';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

const STATUS_IDLE: number = 0;
const STATUS_CONNECTING: number = 1;
const STATUS_CONNECTED: number = 2;
const STATUS_ERROR: number = 3;

/**
 * Orca native entry. HdsNavigation root (immersive title bar material), pairing page and
 * workspace list. Saved link is restored on launch; "更换连接" clears it.
 */
@Entry
@ComponentV2
struct Index {
  @Local input: string = '';
  @Local status: number = STATUS_IDLE;
  @Local restoring: boolean = true;
  @Local errorText: string = '';
  @Local runtimeId: string = '';
  @Local endpoint: string = '';
  @Local rows: WorkspaceRow[] = [];
  @Local revealed: boolean = false;
  @Local pressedIndex: number = -1;
  @Local connectPressed: boolean = false;

  private service: ConnectionService = new ConnectionService();
  private store: OfferStore | undefined = undefined;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.store = new OfferStore(ctx);
    this.restore();
  }

  aboutToDisappear(): void {
    this.service.close();
  }

  private async restore(): Promise<void> {
    let saved: string = '';
    if (this.store !== undefined) {
      saved = await this.store.load();
    }
    this.restoring = false;
    if (saved.length > 0) {
      this.input = saved;
      await this.connect(saved);
    }
  }

  private async connect(link: string): Promise<void> {
    const trimmed: string = link.trim();
    if (trimmed.length === 0) {
      this.errorText = '请粘贴 orca://pair?code=... 配对链接';
      this.status = STATUS_ERROR;
      return;
    }
    this.errorText = '';
    this.status = STATUS_CONNECTING;
    try {
      const result: ConnectResult = await this.service.connect(trimmed);
      this.runtimeId = result.runtimeId;
      this.endpoint = result.endpoint;
      this.rows = result.rows;
      this.revealed = false;
      this.status = STATUS_CONNECTED;
      setTimeout((): void => {
        this.revealed = true;
      }, 40);
      Haptics.success();
      if (this.store !== undefined) {
        await this.store.save(trimmed);
      }
      hilog.info(DOMAIN, TAG, 'render: %{public}d workspaces', result.rows.length);
    } catch (err) {
      const message: string = err instanceof Error ? err.message : JSON.stringify(err);
      hilog.error(DOMAIN, TAG, 'connect failed: %{public}s', message);
      this.errorText = message;
      this.status = STATUS_ERROR;
      this.service.close();
    }
  }

  private async disconnect(): Promise<void> {
    Haptics.soft();
    this.service.close();
    if (this.store !== undefined) {
      await this.store.clear();
    }
    this.revealed = false;
    this.rows = [];
    this.runtimeId = '';
    this.endpoint = '';
    this.input = '';
    this.errorText = '';
    this.status = STATUS_IDLE;
  }

  private statusText(): string {
    if (this.status === STATUS_CONNECTING) {
      return '正在连接…';
    }
    if (this.status === STATUS_CONNECTED) {
      return '已连接 · ' + this.rows.length + ' 个工作区';
    }
    if (this.status === STATUS_ERROR) {
      return '连接失败';
    }
    return '未连接';
  }

  private statusColor(): ResourceColor {
    if (this.status === STATUS_CONNECTED) {
      return $r('app.color.running');
    }
    if (this.status === STATUS_CONNECTING) {
      return $r('app.color.transitioning');
    }
    if (this.status === STATUS_ERROR) {
      return $r('app.color.danger');
    }
    return $r('app.color.faint');
  }

  @Builder
  statusPill() {
    Row({ space: 8 }) {
      Circle({ width: 10, height: 10 })
        .fill(this.statusColor())
        .scale({ x: this.status === STATUS_CONNECTING ? 1.5 : 1, y: this.status === STATUS_CONNECTING ? 1.5 : 1 })
        .animation({ curve: curves.springMotion(0.5, 0.6) })
      Text(this.statusText())
        .fontSize(13)
        .fontColor($r('app.color.ink_soft'))
    }
    .padding({ left: 12, right: 14, top: 7, bottom: 7 })
    .borderRadius(20)
    .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
    .animation({ curve: curves.springMotion(0.5, 0.8) })
  }

  @Builder
  pairView() {
    Column({ space: 16 }) {
      this.statusPill()
      Text('粘贴 Orca 桌面生成的配对链接')
        .fontSize(15)
        .fontColor($r('app.color.muted'))
      TextInput({ text: this.input, placeholder: 'orca://pair?code=...' })
        .width('100%')
        .height(52)
        .fontSize(14)
        .borderRadius(26)
        .onChange((value: string): void => {
          this.input = value;
        })
      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize(12)
          .fontColor($r('app.color.error_text'))
          .width('100%')
          .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: -8 }))
            .animation({ curve: curves.springMotion() }))
      }
      Button(this.status === STATUS_CONNECTING ? '连接中…' : '连接')
        .width('100%')
        .height(48)
        .enabled(this.status !== STATUS_CONNECTING)
        .backgroundColor($r('app.color.primary_action'))
        .fontColor($r('app.color.on_primary_action'))
        .scale({ x: this.connectPressed ? 0.96 : 1, y: this.connectPressed ? 0.96 : 1 })
        .animation({ curve: curves.responsiveSpringMotion(0.25, 0.7) })
        .onTouch((event: TouchEvent): void => {
          if (event.type === TouchType.Down) {
            this.connectPressed = true;
          } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
            this.connectPressed = false;
          }
        })
        .onClick((): void => {
          Haptics.soft();
          this.connect(this.input);
        })
      Text('在 Orca 桌面端运行 orca pair 获取链接（手机需能访问该主机地址）')
        .fontSize(12)
        .fontColor($r('app.color.faint'))
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding({ left: 24, right: 24 })
    .justifyContent(FlexAlign.Center)
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.96, y: 0.96 }))
      .animation({ curve: curves.springMotion(0.5, 0.85) }))
  }

  @Builder
  workspaceRow(row: WorkspaceRow, index: number) {
    Column({ space: 4 }) {
      Row() {
        Text(row.name)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(row.sessions + ' 个会话')
          .fontSize(12)
          .fontColor(row.sessions > 0 ? $r('app.color.running') : $r('app.color.faint'))
      }
      .width('100%')
      Text(row.path)
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (row.repo.length > 0) {
        Text(row.repo)
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .padding(14)
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.raised'))
    .borderRadius(16)
    .border({ width: 1, color: $r('app.color.card_border') })
    .scale({ x: this.pressedIndex === index ? 0.97 : 1, y: this.pressedIndex === index ? 0.97 : 1 })
    .animation({ curve: curves.responsiveSpringMotion(0.25, 0.7) })
    .opacity(this.revealed ? 1 : 0)
    .offset({ y: this.revealed ? 0 : 36 })
    .animation({ curve: curves.springMotion(0.55, 0.8), delay: index * 45 })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedIndex = index;
        Haptics.soft();
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedIndex = -1;
      }
    })
  }

  @Builder
  workspaceView() {
    Stack({ alignContent: Alignment.Bottom }) {
      if (this.rows.length === 0) {
        Text('桌面端还没有工作区')
          .fontSize(14)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .textAlign(TextAlign.Center)
          .height('100%')
      } else {
        List({ space: 10, scroller: this.scroller }) {
          ForEach(this.rows, (row: WorkspaceRow, index: number): void => {
            ListItem() {
              this.workspaceRow(row, index);
            }
          }, (row: WorkspaceRow, index: number): string => index + '|' + row.path + '|' + row.name)
        }
        .width('100%')
        .height('100%')
        .padding({ left: 16, right: 16, top: 140, bottom: 110 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
      Button('更换连接')
        .height(44)
        .padding({ left: 28, right: 28 })
        .fontSize(14)
        .fontColor($r('app.color.ink'))
        .backgroundColor(Color.Transparent)
        .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THICK)
        .border({ width: 1, color: $r('app.color.border') })
        .margin({ bottom: 40 })
        .onClick((): void => {
          this.disconnect();
        })
    }
    .width('100%')
    .height('100%')
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.translate({ y: 40 }))
      .animation({ curve: curves.springMotion(0.5, 0.85) }))
  }

  build() {
    HdsNavigation() {
      Stack() {
        if (this.restoring) {
          LoadingProgress()
            .width(40)
            .height(40)
            .color($r('app.color.ink'))
        } else if (this.status === STATUS_CONNECTED) {
          this.workspaceView()
        } else {
          this.pairView()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.canvas'))
    }
    .mode(NavigationMode.Stack)
    .titleBar({
      content: {
        title: {
          mainTitle: this.status === STATUS_CONNECTED ? '工作区' : 'Orca',
          subTitle: this.status === STATUS_CONNECTED ? this.endpoint : this.statusText()
        }
      },
      style: {
        scrollEffectOpts: {
          enableScrollEffect: true,
          scrollEffectType: ScrollEffectType.GRADIENT_BLUR
        },
        systemMaterialEffect: {
          materialType: hdsMaterial.MaterialType.ADAPTIVE,
          materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
        }
      },
      avoidLayoutSafeArea: false,
      enableComponentSafeArea: false
    })
    .bindToScrollable([this.scroller])
    .hideBackButton(true)
    .titleMode(HdsNavigationTitleMode.FREE)
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP, LayoutSafeAreaEdge.BOTTOM])
  }
}
