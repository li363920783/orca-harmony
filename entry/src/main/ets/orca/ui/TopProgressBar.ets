/**
 * Thin indeterminate bar pinned under the status bar while the app is connecting or re-dialing a
 * dropped socket. The moving segment runs on the compositor-friendly translate property and loops
 * across the full width; the parent positions this component at the top of the screen.
 */
@ComponentV2
export struct TopProgressBar {
  @Local shift: number = -140;

  aboutToAppear(): void {
    // Let the first frame land at the start position, then sweep to the far edge forever.
    setTimeout((): void => { this.shift = 460; }, 24);
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      Row()
        .width('100%')
        .height(4)
        .backgroundColor($r('app.color.divider'))
      Row()
        .width('40%')
        .height(4)
        .borderRadius(2)
        .backgroundColor($r('app.color.transitioning'))
        .translate({ x: this.shift })
        .animation({
          duration: 1100,
          curve: Curve.Linear,
          iterations: -1
        })
    }
    .width('100%')
    .height(4)
    .clip(true)
  }
}
