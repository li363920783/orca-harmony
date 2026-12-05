/** Small glass chip shared by the sort/filter bars and settings segments. */
import { GLASS_BLUR_THIN, glassThin, PRESS_SCALE, SPRING_SOFT } from '../orca/ui/Chrome';
import { LensGlass } from '../orca/ui/LensGlass';

@ComponentV2
export struct GlassChip {
  @Param label: string = '';
  @Param active: boolean = false;
  /** 长虹压纹玻璃的取景源（玻璃下面那层的组件 id）；留空就还是 blur + material。 */
  @Param glassSrcId: string = '';
  /** 变了才重新抓图。 */
  @Param glassKey: number = 0;
  @Event onTap: () => void = (): void => {};

  @Local pressed: boolean = false;

  /** 长虹压纹玻璃当背景铺在胶囊底下；background(builder) 不参与排版，不会把胶囊撑开。 */
  @Builder
  reedUnderlay() {
    LensGlass({
      srcId: this.glassSrcId,
      radius: 16,
      mode: 'reed',
      refreshKey: this.glassKey,
      tint: '#1AFFFFFF'
    })
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
  }

  build() {
    Text(this.label)
      .fontSize(12)
      .fontWeight(this.active ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.active ? $r('app.color.on_primary_action') : $r('app.color.ink_soft'))
      .height(32)
      .padding({ left: 12, right: 12 })
      .borderRadius(16)
      .textAlign(TextAlign.Center)
      .backgroundColor(this.active ? $r('app.color.primary_action') : Color.Transparent)
      // 铺了压纹玻璃就不再叠 blur，否则压纹会被洗平。
      .backgroundBlurStyle(this.active || this.glassSrcId.length > 0 ? BlurStyle.NONE : GLASS_BLUR_THIN)
      .background(this.glassSrcId.length > 0 && !this.active ? (): void => { this.reedUnderlay(); } : undefined)
      .systemMaterial(glassThin())
      .border({
        width: this.active ? 0 : 1,
        color: $r('app.color.card_border')
      })
      .scale({ x: this.pressed ? PRESS_SCALE : 1, y: this.pressed ? PRESS_SCALE : 1 })
      .animation({ curve: SPRING_SOFT })
      .onTouch((event: TouchEvent): void => {
        if (event.type === TouchType.Down) {
          this.pressed = true;
        } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
          this.pressed = false;
        }
      })
      .onClick((): void => { this.onTap(); })
  }
}

/** One action tile in the workspace detail grid. */
@ComponentV2
export struct ActionTile {
  @Param glyph: string = '';
  @Param label: string = '';
  @Param caption: string = '';
  @Param tint: ResourceColor = $r('app.color.ink_soft');
  @Event onTap: () => void = (): void => {};

  @Local pressed: boolean = false;

  build() {
    Row({ space: 9 }) {
      Text(this.glyph)
        .fontSize(14)
        .fontColor(this.tint)
        .width(30)
        .height(30)
        .textAlign(TextAlign.Center)
        .borderRadius(10)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .border({ width: 1, color: $r('app.color.card_border') })
      Column({ space: 2 }) {
        Text(this.label)
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.tint)
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.caption)
          .fontSize(10)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding(11)
    .borderRadius(16)
    .backgroundBlurStyle(GLASS_BLUR_THIN)
    .systemMaterial(glassThin())
    .border({ width: 1, color: $r('app.color.card_border') })
    .scale({ x: this.pressed ? PRESS_SCALE : 1, y: this.pressed ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressed = true;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick((): void => { this.onTap(); })
  }
}