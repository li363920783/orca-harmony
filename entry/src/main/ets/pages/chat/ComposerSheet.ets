/** Inline picker above the composer: files for @, slash commands for /, models for the chip. */
import { GLASS_BLUR_THIN, glassThin, PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';

const ROW_HEIGHT: number = 40;
const LIST_MAX_HEIGHT: number = 236;
/** 面板换级时从右侧推入的距离，和弹簧一起构成「钻进去」的方向感。 */
const DRILL_SHIFT: number = 22;

@ComponentV2
export struct ComposerSheet {
  @Param title: string = '';
  @Param showQuery: boolean = false;
  @Param query: string = '';
  @Param placeholder: string = '';
  @Param busy: boolean = false;
  @Param message: string = '';
  @Param ids: string[] = [];
  @Param titles: string[] = [];
  @Param subtitles: string[] = [];
  @Param selectedId: string = '';
  @Event onQuery: (value: string) => void = (value: string): void => {};
  @Event onPick: (id: string, label: string) => void = (id: string, label: string): void => {};
  @Event onClose: () => void = (): void => {};
  @Local pressed: string = '';
  /** 换面板时先从右侧偏移位推入，再落回原位——命令面板的二级钻取感。 */
  @Local entering: boolean = false;

  @Monitor('title')
  onPanelChange(): void {
    this.entering = true;
    // 下一帧再落位：首帧与终帧同值的话动画根本不会触发
    setTimeout((): void => { this.entering = false; }, 16);
  }

  @Builder
  row(id: string, index: number) {
    Row({ space: 8 }) {
      Column({ space: 1 }) {
        Text(index < this.titles.length ? this.titles[index] : id)
          .fontSize(13)
          .fontColor($r('app.color.ink'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (index < this.subtitles.length && this.subtitles[index].length > 0) {
          Text(this.subtitles[index])
            .fontSize(10.5)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (id === this.selectedId) {
        Text('✓')
          .fontSize(12)
          .fontColor($r('app.color.primary_action'))
      }
    }
    .width('100%')
    .height(ROW_HEIGHT)
    .padding({ left: 10, right: 10 })
    .borderRadius(12)
    .backgroundColor(id === this.selectedId ? $r('app.color.subtle') : Color.Transparent)
    .scale({ x: this.pressed === id ? PRESS_SCALE : 1, y: this.pressed === id ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressed = id;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = '';
      }
    })
    .onClick((): void => {
      this.onPick(id, index < this.titles.length ? this.titles[index] : id);
    })
  }

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(this.title)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        if (this.busy) {
          LoadingProgress()
            .width(14)
            .height(14)
            .color($r('app.color.muted'))
        }
        Blank()
        Text('关闭')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .onClick((): void => { this.onClose(); })
      }
      .width('100%')

      if (this.showQuery) {
        TextInput({ text: this.query, placeholder: this.placeholder })
          .height(36)
          .fontSize(13)
          .borderRadius(12)
          .backgroundColor($r('app.color.raised'))
          .border({ width: 1, color: $r('app.color.input_border') })
          .onChange((value: string): void => { this.onQuery(value); })
      }

      if (this.message.length > 0) {
        Text(this.message)
          .fontSize(11.5)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .padding({ top: 2, bottom: 2 })
      }

      if (this.ids.length > 0) {
        Scroll() {
          Column({ space: 2 }) {
            ForEach(this.ids, (id: string, index: number): void => {
              this.row(id, index)
            }, (id: string): string => id)
          }
          .width('100%')
        }
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .constraintSize({ maxHeight: LIST_MAX_HEIGHT })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .margin({ left: 12, right: 12, bottom: 8 })
    .borderRadius(18)
    .backgroundBlurStyle(GLASS_BLUR_THIN)
    .systemMaterial(glassThin())
    .border({ width: 1, color: $r('app.color.card_border') })
    .opacity(this.entering ? 0 : 1)
    .translate({ x: this.entering ? DRILL_SHIFT : 0 })
    .animation({ curve: SPRING_SOFT })
  }
}