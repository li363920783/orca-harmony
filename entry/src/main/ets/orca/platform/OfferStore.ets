import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaOffer';
const PREFS_NAME: string = 'orca_native';
const OFFER_KEY: string = 'pairing_offer';

/**
 * Persists the raw pairing link (it carries the device token) in preferences.
 * Phase 1 only; HUKS-wrapped storage is the next step.
 */
export class OfferStore {
  private prefs: preferences.Preferences | undefined = undefined;
  private readonly context: common.UIAbilityContext;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  private async open(): Promise<preferences.Preferences> {
    if (this.prefs === undefined) {
      this.prefs = await preferences.getPreferences(this.context, PREFS_NAME);
    }
    return this.prefs;
  }

  async load(): Promise<string> {
    try {
      const p = await this.open();
      return await p.get(OFFER_KEY, '') as string;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'load failed: %{public}s', JSON.stringify(err));
      return '';
    }
  }

  async save(link: string): Promise<void> {
    const p = await this.open();
    await p.put(OFFER_KEY, link);
    await p.flush();
  }

  async clear(): Promise<void> {
    try {
      const p = await this.open();
      await p.delete(OFFER_KEY);
      await p.flush();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'clear failed: %{public}s', JSON.stringify(err));
    }
  }
}
