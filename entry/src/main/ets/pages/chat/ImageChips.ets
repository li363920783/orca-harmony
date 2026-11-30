/** Selected-but-unsent images above the composer: local preview, tap × to drop one. */
import { PendingChatImage } from '../../orca/app/clipboardImageApi';
import { PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';

const CHIP_SIZE: number = 58;

@ComponentV2
export struct ImageChips {
  @Param images: PendingChatImage[] = [];
  @Param busy: boolean = false;
  @Event onRemove: (id: string) => void = (id: string): void => {};
  @Local pressedId: string = '';

  build() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.images, (image: PendingChatImage): void => {
          Stack({ alignContent: Alignment.TopEnd }) {
            Image(image.previewUri)
              .width(CHIP_SIZE)
              .height(CHIP_SIZE)
              .objectFit(ImageFit.Cover)
              .borderRadius(12)
              .backgroundColor($r('app.color.subtle'))
            Text('×')
              .fontSize(12)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.on_primary_action'))
              .textAlign(TextAlign.Center)
              .width(20)
              .height(20)
              .borderRadius(10)
              .backgroundColor($r('app.color.ink'))
              .margin({ top: 2, right: 2 })
              .onClick((): void => { this.onRemove(image.id); })
          }
          .scale({ x: this.pressedId === image.id ? PRESS_SCALE : 1,
            y: this.pressedId === image.id ? PRESS_SCALE : 1 })
          .animation({ curve: SPRING_SOFT })
          .onTouch((event: TouchEvent): void => {
            if (event.type === TouchType.Down) {
              this.pressedId = image.id;
            } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
              this.pressedId = '';
            }
          })
        }, (image: PendingChatImage): string => image.id)

        if (this.busy) {
          Stack() {
            LoadingProgress()
              .width(20)
              .height(20)
              .color($r('app.color.muted'))
          }
          .width(CHIP_SIZE)
          .height(CHIP_SIZE)
          .borderRadius(12)
          .backgroundColor($r('app.color.subtle'))
          .border({ width: 1, color: $r('app.color.card_border') })
        }
      }
      .padding({ right: 4 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
  }
}