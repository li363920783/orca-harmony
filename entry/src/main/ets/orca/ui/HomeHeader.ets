/** Tab title row: 22pt title plus 44pt circular native symbol buttons on immersive glass. */
import { curves } from '@kit.ArkUI';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassThin, PRESS_SCALE, SPRING_SOFT } from './Chrome';
import { DecodeText } from '../../pages/optics/DecodeText';

@ComponentV2
export struct IconButton {
  @Param icon: Resource = $r('sys.symbol.gearshape');
  @Param label: string = '';
  @Param spinning: boolean = false;
  @Param tint: ResourceColor = $r('app.color.ink_soft');
  @Event onTap: () => void = (): void => {};

  @Local pressed: boolean = false;

  build() {
    Stack() {
      SymbolGlyph(this.icon)
        .fontSize(19)
        .fontColor([this.tint])
        .rotate({ angle: this.spinning ? 360 : 0 })
        .animation({
          duration: 900,
          curve: Curve.Linear,
          iterations: this.spinning ? -1 : 0
        })
    }
    .width(44)
    .height(44)
    .borderRadius(22)
    .backgroundBlurStyle(GLASS_BLUR_THIN)
    .systemMaterial(glassThin())
    .border({ width: 1, color: $r('app.color.card_border') })
    .scale({ x: this.pressed ? PRESS_SCALE : 1, y: this.pressed ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
    .accessibilityText(this.label)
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

/** Fixed 22pt/700 heading with 1–2 trailing 44pt buttons; sticky at the top of a tab. */
@ComponentV2
export struct HomeHeader {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param refreshing: boolean = false;
  @Param showRefresh: boolean = true;
  @Param showSettings: boolean = false;
  @Param showFilter: boolean = false;
  /** What that third button reads; not every page that reuses it filters. */
  @Param filterLabel: string = '筛选';
  /** Status-bar height in vp; the header pads itself so the title never sits under it. */
  @Param topInset: number = 0;
  @Event onRefresh: () => void = (): void => {};
  @Event onSettings: () => void = (): void => {};
  @Event onFilter: () => void = (): void => {};

  /** 标题只在首次出现时解码一次，之后换回正常字重的正文，排版不受等宽字体影响。 */
  @Local decoding: boolean = false;

  aboutToAppear(): void {
    this.decoding = true;
    setTimeout((): void => { this.decoding = false; }, 560);
  }

  build() {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        if (this.decoding) {
          DecodeText({
            text: this.title,
            active: true,
            textSize: 22,
            weight: FontWeight.Bold,
            settledColor: $r('app.color.ink')
          })
        } else {
          Text(this.title)
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
        }
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(11)
            .fontColor($r('app.color.muted'))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.showFilter) {
        IconButton({ icon: $r('sys.symbol.line_3_horizontal'), label: this.filterLabel, onTap: this.onFilter })
      }
      if (this.showRefresh) {
        IconButton({
          icon: $r('sys.symbol.arrow_clockwise'),
          label: '刷新',
          spinning: this.refreshing,
          onTap: this.onRefresh
        })
      }
      if (this.showSettings) {
        IconButton({ icon: $r('sys.symbol.gearshape'), label: '设置', onTap: this.onSettings })
      }
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: this.topInset + 6, bottom: 10 })
    .alignItems(VerticalAlign.Center)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassThin())
  }
}