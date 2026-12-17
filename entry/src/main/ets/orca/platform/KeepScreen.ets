/**
 * Keeps the screen awake while the phone is showing live orca state, and lets the system lock it
 * again the moment the app is not in front of the user. EntryAbility hands over the main window
 * once; nothing else needs a window reference.
 */
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaKeepScreen';

let mainWindow: window.Window | undefined = undefined;
/** The value last pushed to the system, so repeated calls stay free. */
let applied: boolean = false;

/** Called once from EntryAbility, the only place that holds the WindowStage. */
export function rememberMainWindow(win: window.Window): void {
  mainWindow = win;
}

/**
 * `true` while a live connection is on screen. Idempotent: a silent rebind re-announces CONNECTED
 * every ~180 s and must not re-issue the system call each time.
 */
export async function setKeepScreenOn(on: boolean): Promise<void> {
  if (applied === on) {
    return;
  }
  applied = on;
  const win = mainWindow;
  if (win === undefined) {
    return;
  }
  try {
    await win.setWindowKeepScreenOn(on);
    hilog.info(DOMAIN, TAG, 'screen stays on: %{public}s', '' + on);
  } catch (err) {
    // A refused call must not take the connection down; the screen simply locks as usual.
    hilog.warn(DOMAIN, TAG, 'setWindowKeepScreenOn(%{public}s) failed: %{public}s',
      '' + on, JSON.stringify(err));
  }
}
