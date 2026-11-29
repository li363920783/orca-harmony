/** App-wide appearance preference: colour mode, font scale, notification toggles. */
import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { AppStorageV2 } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const STORE_NAME: string = 'orca_appearance';

export const MODE_SYSTEM: string = 'system';
export const MODE_LIGHT: string = 'light';
export const MODE_DARK: string = 'dark';

export const FONT_SMALL: number = 0;
export const FONT_NORMAL: number = 1;
export const FONT_LARGE: number = 2;

@ObservedV2
export class AppearancePrefs {
  @Trace mode: string = MODE_SYSTEM;
  @Trace fontScale: number = FONT_NORMAL;
  /** Master switch; the two toggles below only matter while it is on. */
  @Trace notifyEnabled: boolean = true;
  @Trace notifyApprovals: boolean = true;
  @Trace notifyTasksDone: boolean = true;
}

export function appearanceStore(): AppearancePrefs {
  return AppStorageV2.connect(AppearancePrefs, () => new AppearancePrefs())!;
}

export function modeLabel(mode: string): string {
  if (mode === MODE_LIGHT) {
    return '浅色';
  }
  if (mode === MODE_DARK) {
    return '深色';
  }
  return '跟随系统';
}

export function fontLabel(scale: number): string {
  if (scale === FONT_SMALL) {
    return '小';
  }
  if (scale === FONT_LARGE) {
    return '大';
  }
  return '标准';
}

/** Font size in vp for a base size, honouring the chosen scale. */
export function scaled(base: number, scale: number): number {
  if (scale === FONT_SMALL) {
    return base - 1;
  }
  if (scale === FONT_LARGE) {
    return base + 2;
  }
  return base;
}

/** App-level colour mode: the resource framework then swaps base/dark palettes itself. */
export function applyAppearanceMode(context: common.Context, mode: string): void {
  let target: ConfigurationConstant.ColorMode = ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
  if (mode === MODE_LIGHT) {
    target = ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
  } else if (mode === MODE_DARK) {
    target = ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
  }
  try {
    context.getApplicationContext().setColorMode(target);
  } catch (err) {
    hilog.error(DOMAIN, TAG, 'setColorMode failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
  }
}

export function loadAppearance(context: common.Context): void {
  const store = appearanceStore();
  try {
    const options: preferences.Options = { name: STORE_NAME };
    const pref = preferences.getPreferencesSync(context, options);
    const mode = pref.getSync('appearance_mode', MODE_SYSTEM);
    if (typeof mode === 'string') {
      store.mode = mode;
    }
    const scale = pref.getSync('font_scale', FONT_NORMAL);
    if (typeof scale === 'number') {
      store.fontScale = scale;
    }
    const enabled = pref.getSync('notify_enabled', true);
    if (typeof enabled === 'boolean') {
      store.notifyEnabled = enabled;
    }
    const approvals = pref.getSync('notify_approvals', true);
    if (typeof approvals === 'boolean') {
      store.notifyApprovals = approvals;
    }
    const tasksDone = pref.getSync('notify_tasks_done', true);
    if (typeof tasksDone === 'boolean') {
      store.notifyTasksDone = tasksDone;
    }
    applyAppearanceMode(context, store.mode);
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'appearance prefs load failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
  }
}

export function persistAppearance(context: common.Context): void {
  const store = appearanceStore();
  try {
    const options: preferences.Options = { name: STORE_NAME };
    const pref = preferences.getPreferencesSync(context, options);
    pref.putSync('appearance_mode', store.mode);
    pref.putSync('font_scale', store.fontScale);
    pref.putSync('notify_enabled', store.notifyEnabled);
    pref.putSync('notify_approvals', store.notifyApprovals);
    pref.putSync('notify_tasks_done', store.notifyTasksDone);
    pref.flush();
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'appearance prefs save failed: %{public}s',
      err instanceof Error ? err.message : 'unknown');
  }
}