/** Picked files uploaded to the host: desktop-style attachment chips above the composer. */
import { PendingChatFile } from '../../orca/app/clipboardImageApi';
import { PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';

@ComponentV2
export struct FileChips {
  @Param files: PendingChatFile[] = [];
  /** Tap the file body to switch it to an inline `@path` reference in the input. */
  @Event onTap: (id: string) => void = (id: string): void => {};
  @Event onRemove: (id: string) => void = (id: string): void => {};
  @Local pressedId: string = '';

  build() {
    Scroll() {
      Row({ space: 8 }) {
        ForEach(this.files, (file: PendingChatFile): void => {
          Row() {
            Row({ space: 6 }) {
              SymbolGlyph($r('sys.symbol.paperclip'))
                .fontSize(16)
                .fontColor([$r('app.color.muted')])
              Text(file.name.length > 0 ? file.name : file.path)
                .fontSize(12)
                .fontColor($r('app.color.ink'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 168 })
            }
            .height(40)
            .padding({ left: 10, right: 6 })
            .scale({ x: this.pressedId === file.id ? PRESS_SCALE : 1,
              y: this.pressedId === file.id ? PRESS_SCALE : 1 })
            .animation({ curve: SPRING_SOFT })
            .onTouch((event: TouchEvent): void => {
              if (event.type === TouchType.Down) {
                this.pressedId = file.id;
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.pressedId = '';
              }
            })
            .onClick((): void => { this.onTap(file.id); })

            Stack() {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(12)
                .fontColor([$r('app.color.muted')])
            }
            .width(30)
            .height(40)
            .alignContent(Alignment.Center)
            .onClick((): void => { this.onRemove(file.id); })
          }
          .height(40)
          .borderRadius(12)
          .backgroundColor($r('app.color.raised'))
          .border({ width: 1, color: $r('app.color.card_border') })
          .clip(true)
        }, (file: PendingChatFile): string => file.id + '|' + file.name)
      }
      .padding({ right: 4 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .width('100%')
  }
}
