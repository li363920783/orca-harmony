/** Tab title row: 22pt title plus 44pt circular native symbol buttons on immersive glass. */
import { AnimatorResult, curves } from '@kit.ArkUI';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassThin, PRESS_SCALE, SPRING_SOFT } from './Chrome';
import { LensGlass } from './LensGlass';
import { DecodeText } from '../../pages/optics/DecodeText';

@ComponentV2
export struct IconButton {
  @Param icon: Resource = $r('sys.symbol.gearshape');
  @Param label: string = '';
  @Param spinning: boolean = false;
  @Param tint: ResourceColor = $r('app.color.ink_soft');
  @Event onTap: () => void = (): void => {};

  @Local pressed: boolean = false;
  @Local spinAngle: number = 0;
  private spinner: AnimatorResult | undefined = undefined;

  aboutToAppear(): void {
    this.syncSpinner();
  }

  aboutToDisappear(): void {
    this.stopSpinner();
  }

  @Monitor('spinning')
  onSpinningChange(): void {
    this.syncSpinner();
  }

  private syncSpinner(): void {
    if (this.spinning) {
      this.startSpinner();
    } else {
      this.stopSpinner();
    }
  }

  /**
   * One explicit animator per spin. Implicit `.animation({iterations: -1})` stacked a fresh
   * loop on every state churn, so repeated taps kept accelerating and never reset.
   */
  private startSpinner(): void {
    if (this.spinner !== undefined) {
      return;
    }
    try {
      const animator = this.getUIContext().createAnimator({
        duration: 900,
        easing: 'linear',
        delay: 0,
        fill: 'forwards',
        direction: 'normal',
        iterations: -1,
        begin: 0,
        end: 360
      });
      animator.onFrame = (value: number): void => {
        if (this.spinner === animator) {
          this.spinAngle = value;
        }
      };
      this.spinner = animator;
      this.spinAngle = 0;
      animator.play();
    } catch (err) {
      this.spinner = undefined;
      this.spinAngle = 0;
    }
  }

  private stopSpinner(): void {
    const animator = this.spinner;
    this.spinner = undefined;
    if (animator !== undefined) {
      try {
        animator.cancel();
      } catch (err) {
        // The host may already have released the animation.
      }
    }
    this.spinAngle = 0;
  }

  build() {
    Stack() {
      SymbolGlyph(this.icon)
        .fontSize(19)
        .fontColor([this.tint])
        .rotate({ angle: this.spinAngle })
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
    .onClick((): void => {
      if (this.spinning) {
        return;
      }
      this.onTap();
    })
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
  /** 数据新鲜度标签：已刷新 HH:mm:ss 或 缓存数据 HH:mm:ss。空串不显示。 */
  @Param syncLabel: string = '';
  /** 正在连接/重连/离线时为 true：标签用警示色，表示当前展示的不是最新数据。 */
  @Param syncStale: boolean = false;
  /** Status-bar height in vp; the header pads itself so the title never sits under it. */
  @Param topInset: number = 0;
  /** 长虹压纹玻璃的取景源（玻璃下面那层的组件 id）；留空就还是 blur + material。 */
  @Param reedSrcId: string = '';
  /** 变了才重新抓图；滚动停下来时父组件 +1。 */
  @Param reedKey: number = 0;
  @Event onRefresh: () => void = (): void => {};
  @Event onSettings: () => void = (): void => {};
  @Event onFilter: () => void = (): void => {};

  /** 标题只在首次出现时解码一次，之后换回正常字重的正文，排版不受等宽字体影响。 */
  @Local decoding: boolean = false;

  aboutToAppear(): void {
    this.decoding = true;
    setTimeout((): void => { this.decoding = false; }, 560);
  }

  @Builder
  headerRow() {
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
        if (this.subtitle.length > 0 || this.syncLabel.length > 0) {
          Text() {
            if (this.subtitle.length > 0) {
              Span(this.subtitle)
                .fontColor($r('app.color.muted'))
            }
            if (this.subtitle.length > 0 && this.syncLabel.length > 0) {
              Span('  ')
            }
            if (this.syncLabel.length > 0) {
              Span(this.syncLabel)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.syncStale
                  ? $r('app.color.notice_warning') : $r('app.color.session_accent_text'))
            }
          }
          .fontSize(11)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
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
  }

  build() {
    if (this.reedSrcId.length > 0) {
      // 长虹压纹：玻璃本身就是材质，不再叠 blur + material，否则压纹会被洗平。
      Stack() {
        LensGlass({
          srcId: this.reedSrcId,
          radius: 0,
          mode: 'reed',
          refreshKey: this.reedKey,
          tint: '#33FFFFFF'
        })
          .width('100%')
          .height('100%')
        this.headerRow()
      }
      // 标题条高度写死：玻璃是 100% 高的子节点，让它参与尺寸计算会把整页撑满。
      .width('100%')
      .height(this.topInset + 62)
    } else {
      Stack() {
        this.headerRow()
      }
      .width('100%')
      .backgroundBlurStyle(GLASS_BLUR)
      .systemMaterial(glassThin())
    }
  }
}