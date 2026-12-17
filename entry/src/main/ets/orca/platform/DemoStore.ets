import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaDemo';
/** Separate store from OfferStore so demo flags never touch real pairing credentials. */
const PREFS_NAME: string = 'orca_demo';
const DEMO_MODE_KEY: string = 'demo_mode';
const GUIDE_SEEN_KEY: string = 'guide_seen';

/** Local demo-mode and onboarding flags; both default off. */
export class DemoFlags {
  demoMode: boolean = false;
  guideSeen: boolean = false;
}

async function openPrefs(context: common.UIAbilityContext): Promise<preferences.Preferences> {
  return await preferences.getPreferences(context, PREFS_NAME);
}

async function readFlag(context: common.UIAbilityContext, key: string): Promise<boolean> {
  try {
    const store = await openPrefs(context);
    const value = await store.get(key, '0') as string;
    return value === '1';
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'read flag %{public}s failed: %{public}s', key,
      err instanceof Error ? err.message : 'unknown');
    return false;
  }
}

async function writeFlag(context: common.UIAbilityContext, key: string, on: boolean): Promise<void> {
  try {
    const store = await openPrefs(context);
    await store.put(key, on ? '1' : '0');
    await store.flush();
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'write flag %{public}s failed: %{public}s', key,
      err instanceof Error ? err.message : 'unknown');
  }
}

export async function loadDemoFlags(context: common.UIAbilityContext): Promise<DemoFlags> {
  const flags = new DemoFlags();
  flags.demoMode = await readFlag(context, DEMO_MODE_KEY);
  flags.guideSeen = await readFlag(context, GUIDE_SEEN_KEY);
  return flags;
}

export function saveDemoMode(context: common.UIAbilityContext, on: boolean): void {
  writeFlag(context, DEMO_MODE_KEY, on).then((): void => {}, (): void => {});
}

export function saveGuideSeen(context: common.UIAbilityContext, seen: boolean): void {
  writeFlag(context, GUIDE_SEEN_KEY, seen).then((): void => {}, (): void => {});
}