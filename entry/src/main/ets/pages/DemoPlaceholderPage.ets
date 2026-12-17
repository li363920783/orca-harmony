/** Static demo placeholder for RPC-only pages (tasks, history, automations, usage, MCP...). */
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import {
  GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, SPRING_SOFT, OrcaBackdrop
} from '../orca/ui/Chrome';
import { HomeHeader, IconButton } from '../orca/ui/HomeHeader';

@ComponentV2
export struct DemoPlaceholderPage {
  @Param title: string = '';
  @Param subtitle: string = '';
  @Param lines: string[] = [];
  @Param note: string = '';
  @Param showBack: boolean = true;
  @Param topInset: number = 0;
  @Event onBack: () => void = (): void => {};

  @Local entered: boolean = false;
  private insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    setTimeout((): void => { this.entered = true; }, 50);
  }

  private topPad(): number {
    return this.showBack ? this.getUIContext().px2vp(this.insets.top) + 4 : this.topInset;
  }

  @Builder
  content() {
    Scroll() {
      Column({ space: 12 }) {
        Column({ space: 4 }) {
          Text('示例条目')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .width('100%')
          ForEach(this.lines, (line: string): void => {
            Row({ space: 9 }) {
              Circle({ width: 6, height: 6 })
                .fill($r('app.color.session_accent'))
              Text(line)
                .fontSize(13)
                .fontColor($r('app.color.ink_soft'))
                .layoutWeight(1)
                .lineHeight(19)
            }
            .width('100%')
            .padding({ top: 8, bottom: 8 })
            .alignItems(VerticalAlign.Top)
          }, (line: string): string => line)
        }
        .width('100%')
        .padding(18)
        .borderRadius(22)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .opacity(this.entered ? 1 : 0)
        .translate({ y: this.entered ? 0 : 12 })
        .animation({ duration: 300, curve: SPRING_SOFT })

        Row({ space: 8 }) {
          Circle({ width: 7, height: 7 })
            .fill($r('app.color.active_dot'))
          Text(this.note.length > 0 ? this.note : '演示模式不连接真实电脑，以上为虚构示例。')
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .lineHeight(17)
            .layoutWeight(1)
        }
        .width('100%')
        .padding(14)
        .borderRadius(16)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .systemMaterial(glassThin())
        .border({ width: 1, color: $r('app.color.card_border') })
        .alignItems(VerticalAlign.Top)
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 12, bottom: 34 })
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  build() {
    if (this.showBack) {
      Stack() {
        OrcaBackdrop()
        Column() {
          Row({ space: 8 }) {
            IconButton({ icon: $r('sys.symbol.chevron_left'), label: '返回', onTap: this.onBack })
            Column({ space: 1 }) {
              Text(this.title)
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.ink'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.subtitle.length > 0) {
                Text(this.subtitle)
                  .fontSize(11)
                  .fontColor($r('app.color.muted'))
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text('演示模式')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.notice_warning'))
              .padding({ left: 9, right: 9, top: 5, bottom: 5 })
              .borderRadius(12)
              .backgroundColor($r('app.color.subtle'))
          }
          .width('100%')
          .padding({ left: 12, right: 14, top: this.topPad(), bottom: 8 })
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassThin())
          .border({ width: { bottom: 1 }, color: $r('app.color.header_border') })
          .alignItems(VerticalAlign.Center)

          this.content()
        }
        .width('100%')
        .height('100%')
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.canvas'))
    } else {
      Column() {
        HomeHeader({
          topInset: this.topPad(),
          title: this.title,
          subtitle: this.subtitle,
          refreshing: false,
          showRefresh: false,
          showSettings: false
        })
        this.content()
      }
      .width('100%')
      .height('100%')
    }
  }
}