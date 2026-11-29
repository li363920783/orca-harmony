import { AppStorageV2, window } from '@kit.ArkUI';

/**
 * Immersive layout leaves the window under the status bar and the gesture bar,
 * so pages must dodge them themselves. Measured in px, converted where used.
 */
@ObservedV2
export class WindowInsets {
  @Trace top: number = 0;
  @Trace bottom: number = 0;
}

export function windowInsets(): WindowInsets {
  return AppStorageV2.connect(WindowInsets, () => new WindowInsets())!;
}

/** Keep the shared insets in step with the window; call once from EntryAbility. */
export function observeWindowInsets(win: window.Window): void {
  const insets = windowInsets();
  const update = (): void => {
    insets.top = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM).topRect.height;
    insets.bottom = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR).bottomRect.height;
  };
  update();
  win.on('avoidAreaChange', update);
}
