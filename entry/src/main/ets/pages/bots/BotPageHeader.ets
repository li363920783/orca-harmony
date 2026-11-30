/** Shared bot settings header: back chevron, title, and an optional Done/action button. */
import { GLASS_BLUR, GLASS_BLUR_THIN, glassThin } from '../../orca/ui/Chrome';
import { IconButton } from '../../orca/ui/HomeHeader';

@ComponentV2
export struct BotPageHeader {
  @Param title: string = '';
  @Param topInset: number = 0;
  @Param actionLabel: string = '';
  /** A second, lighter action shown left of the primary one; hidden when empty. */
  @Param secondaryActionLabel: string = '';
  @Param actionBusy: boolean = false;
  @Param actionEnabled: boolean = true;
  @Event onBack: () => void = (): void => {};
  @Event onAction: () => void = (): void => {};
  @Event onSecondaryAction: () => void = (): void => {};

  build() {
    Row({ space: 8 }) {
      IconButton({ icon: $r('sys.symbol.chevron_left'), label: '返回', onTap: this.onBack })
      Text(this.title)
        .fontSize(20)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.secondaryActionLabel.length > 0) {
        Text(this.secondaryActionLabel)
          .fontSize(14)
          .fontColor($r('app.color.primary_action'))
          .padding({ left: 10, right: 10, top: 8, bottom: 8 })
          .onClick((): void => { this.onSecondaryAction(); })
      }
      if (this.actionBusy) {
        LoadingProgress()
          .width(24)
          .height(24)
          .color($r('app.color.muted'))
      } else if (this.actionLabel.length > 0) {
        Button(this.actionLabel)
          .height(36)
          .padding({ left: 15, right: 15 })
          .fontSize(14)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(18)
          .enabled(this.actionEnabled)
          .opacity(this.actionEnabled ? 1 : 0.4)
          .onClick((): void => { this.onAction(); })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 18, top: this.topInset + 6, bottom: 6 })
    .alignItems(VerticalAlign.Center)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassThin())
  }
}

/** A settings card: one glass column with the rows the caller lays inside. */
export const BOT_CARD_RADIUS: number = 22;
export const BOT_ROW_ICON_BG: string = '#12000000';