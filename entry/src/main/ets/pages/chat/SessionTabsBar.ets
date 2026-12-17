/** The workspace's open tabs on the chat header: swipe sideways, tap to activate, × to close. */
import { SessionTab } from '../../orca/app/WorkspaceModels';
import { GLASS_BLUR_THIN, glassThin, PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';
import { LensGlass } from '../../orca/ui/LensGlass';
import { AgentMark } from '../../orca/ui/AgentMark';

const TAB_HEIGHT: number = 32;
const ADD_WIDTH: number = 34;

@ComponentV2
export struct SessionTabsBar {
  @Param tabs: SessionTab[] = [];
  @Param activeId: string = '';
  /** 胶囊透镜的取景源（玻璃下面那层的组件 id）；留空就还是 blur + material。 */
  @Param glassSrcId: string = '';
  /** 变了才重新抓图；聊天滚动停下来时父组件 +1。 */
  @Param glassKey: number = 0;
  @Event onPick: (tab: SessionTab) => void = (tab: SessionTab): void => {};
  @Event onClose: (tab: SessionTab) => void = (tab: SessionTab): void => {};
  @Event onCreate: () => void = (): void => {};
  @Local pressedId: string = '';

  private glyph(tab: SessionTab): string {
    if (tab.type === 'agent-session') {
      return '›_';
    }
    if (tab.type === 'browser') {
      return '◎';
    }
    if (tab.type === 'file' || tab.type === 'markdown') {
      return '▤';
    }
    return '›_';
  }

  private showsAgent(tab: SessionTab): boolean {
    return tab.type === 'agent-session' || tab.agent.length > 0;
  }

  /** `session.tabs.activate` may answer only `activeTabId`, so the explicit id wins over the row flag. */
  private isActive(tab: SessionTab): boolean {
    return this.activeId.length > 0 ? tab.id === this.activeId : tab.isActive;
  }

  /** 未激活的胶囊：铺真折射玻璃（不再叠 blur，会把折射洗平）。background(builder) 不参与排版。 */
  @Builder
  glassUnderlay() {
    LensGlass({
      srcId: this.glassSrcId,
      radius: 16,
      mode: 'lens',
      refreshKey: this.glassKey,
      tint: '#26FFFFFF'
    })
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  tabChip(tab: SessionTab) {
    Row({ space: 6 }) {
      if (this.showsAgent(tab)) {
        AgentMark({ agent: tab.agent, markSize: 12 })
      } else {
        Text(this.glyph(tab))
          .fontSize(10)
          .fontColor(this.isActive(tab) ? $r('app.color.on_primary_action') : $r('app.color.faint'))
      }
      Text(tab.title.length > 0 ? tab.title : tab.type)
        .fontSize(12)
        .fontWeight(this.isActive(tab) ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.isActive(tab) ? $r('app.color.on_primary_action') : $r('app.color.ink_soft'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 132 })
      if (!this.isActive(tab) && tab.type === 'terminal') {
        Text('×')
          .fontSize(13)
          .fontColor($r('app.color.faint'))
          .padding({ left: 2 })
          .onClick((): void => { this.onClose(tab); })
      }
    }
    .height(TAB_HEIGHT)
    .padding({ left: 10, right: 10 })
    .borderRadius(16)
    .backgroundColor(this.isActive(tab) ? $r('app.color.ink') : Color.Transparent)
    .backgroundBlurStyle(this.isActive(tab) || this.glassSrcId.length > 0 ? BlurStyle.NONE : GLASS_BLUR_THIN)
    .background(!this.isActive(tab) && this.glassSrcId.length > 0 ? (): void => { this.glassUnderlay(); } : undefined)
    .systemMaterial(this.isActive(tab) ? undefined : glassThin())
    .border({ width: this.isActive(tab) ? 0 : 1, color: $r('app.color.card_border') })
    .scale({ x: this.pressedId === tab.id ? PRESS_SCALE : 1, y: this.pressedId === tab.id ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedId = tab.id;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedId = '';
      }
    })
    .onClick((): void => { this.onPick(tab); })
  }

  build() {
    Row({ space: 8 }) {
      Scroll() {
        Row({ space: 6 }) {
          ForEach(this.tabs, (tab: SessionTab): void => {
            this.tabChip(tab)
          }, (tab: SessionTab): string => tab.id)
        }
        .padding({ right: 2 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .layoutWeight(1)

      Text('+')
        .fontSize(19)
        .fontColor($r('app.color.ink_soft'))
        .width(ADD_WIDTH)
        .height(TAB_HEIGHT)
        .textAlign(TextAlign.Center)
        .borderRadius(16)
        .backgroundBlurStyle(this.glassSrcId.length > 0 ? BlurStyle.NONE : GLASS_BLUR_THIN)
        .background(this.glassSrcId.length > 0 ? (): void => { this.glassUnderlay(); } : undefined)
        .systemMaterial(glassThin())
        .border({ width: 1, color: $r('app.color.card_border') })
      .scale({ x: this.pressedId === '+' ? PRESS_SCALE : 1, y: this.pressedId === '+' ? PRESS_SCALE : 1 })
      .animation({ curve: SPRING_SOFT })
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down) {
          this.pressedId = '+';
        } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          this.pressedId = '';
        }
      })
      .onClick((): void => { this.onCreate(); })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 2, bottom: 8 })
    .alignItems(VerticalAlign.Center)
  }
}
