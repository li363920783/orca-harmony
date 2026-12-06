import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import type { RelayInstallationStore, RelayResumeRecord, RelayResumeStore } from '../protocol/relay';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaOffer';
const PREFS_NAME: string = 'orca_native';
const OFFER_KEY: string = 'pairing_offer';
/** Every paired computer, in pairing order; the first one is the primary connection. */
const OFFERS_KEY: string = 'pairing_offers';
/** One relay resume credential per relay host, so a relay link survives an expired invite. */
const RESUME_KEY: string = 'relay_resume';
/** Which installation each relay link reaches, learned over its socket (the offer names none). */
const RELAY_INSTALL_KEY: string = 'relay_installation';

class RelayInstallationRecord {
  relayHostId: string = '';
  installationId: string = '';
}

/**
 * Persists the raw pairing link (it carries the device token) in preferences.
 * Phase 1 only; HUKS-wrapped storage is the next step.
 */
export class OfferStore implements RelayResumeStore, RelayInstallationStore {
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
    const all = await this.loadAll();
    return all.length > 0 ? all[0] : '';
  }

  /** All pairing links; a legacy single-link install migrates on first read. */
  async loadAll(): Promise<string[]> {
    try {
      const p = await this.open();
      const raw = await p.get(OFFERS_KEY, '') as string;
      if (raw.length > 0) {
        const parsed = JSON.parse(raw) as string[];
        const out: string[] = [];
        for (let i = 0; i < parsed.length; i++) {
          if (typeof parsed[i] === 'string' && parsed[i].length > 0) {
            out.push(parsed[i]);
          }
        }
        return out;
      }
      const legacy = await p.get(OFFER_KEY, '') as string;
      return legacy.length > 0 ? [legacy] : [];
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'loadAll failed: %{public}s', JSON.stringify(err));
      return [];
    }
  }

  async save(link: string): Promise<void> {
    await this.saveAll([link]);
  }

  async saveAll(links: string[]): Promise<void> {
    const p = await this.open();
    await p.put(OFFERS_KEY, JSON.stringify(links));
    await p.delete(OFFER_KEY);
    await p.flush();
  }

  async clear(): Promise<void> {
    try {
      const p = await this.open();
      await p.delete(OFFERS_KEY);
      await p.delete(OFFER_KEY);
      await p.flush();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'clear failed: %{public}s', JSON.stringify(err));
    }
  }

  /** The resume credential saved for one relay host, or undefined when this phone has none. */
  async loadResume(relayHostId: string): Promise<RelayResumeRecord | undefined> {
    const all = await this.loadRelayResumes();
    for (let i = 0; i < all.length; i++) {
      if (all[i].relayHostId === relayHostId) {
        return all[i];
      }
    }
    return undefined;
  }

  /** Replaces this relay host's record and leaves every other host's alone. */
  async saveResume(record: RelayResumeRecord): Promise<void> {
    const kept: RelayResumeRecord[] = [];
    const all = await this.loadRelayResumes();
    for (let i = 0; i < all.length; i++) {
      if (all[i].relayHostId !== record.relayHostId) {
        kept.push(all[i]);
      }
    }
    kept.push(record);
    const p = await this.open();
    await p.put(RESUME_KEY, JSON.stringify(kept));
    await p.flush();
  }

  async removeResume(relayHostId: string): Promise<void> {
    const kept: RelayResumeRecord[] = [];
    const all = await this.loadRelayResumes();
    for (let i = 0; i < all.length; i++) {
      if (all[i].relayHostId !== relayHostId) {
        kept.push(all[i]);
      }
    }
    const p = await this.open();
    await p.put(RESUME_KEY, JSON.stringify(kept));
    await p.flush();
  }

  /** This relay link's installation, or '' until its socket has reported one. */
  async loadRelayInstallation(relayHostId: string): Promise<string> {
    const all = await this.loadRelayInstallations();
    for (let i = 0; i < all.length; i++) {
      if (all[i].relayHostId === relayHostId) {
        return all[i].installationId;
      }
    }
    return '';
  }

  /** Replaces this relay link's installation and leaves every other link's alone. */
  async saveRelayInstallation(relayHostId: string, installationId: string): Promise<void> {
    if (installationId.length === 0) {
      return;
    }
    const all = await this.loadRelayInstallations();
    const next: RelayInstallationRecord[] = [];
    for (let i = 0; i < all.length; i++) {
      if (all[i].relayHostId !== relayHostId) {
        next.push(all[i]);
      }
    }
    const record = new RelayInstallationRecord();
    record.relayHostId = relayHostId;
    record.installationId = installationId;
    next.push(record);
    const p = await this.open();
    await p.put(RELAY_INSTALL_KEY, JSON.stringify(next));
    await p.flush();
  }

  private async loadRelayInstallations(): Promise<RelayInstallationRecord[]> {
    try {
      const p = await this.open();
      const raw = await p.get(RELAY_INSTALL_KEY, '') as string;
      if (raw.length === 0) {
        return [];
      }
      const parsed = JSON.parse(raw) as RelayInstallationRecord[];
      const out: RelayInstallationRecord[] = [];
      for (let i = 0; i < parsed.length; i++) {
        const item = parsed[i];
        if (typeof item.relayHostId === 'string' && typeof item.installationId === 'string') {
          const record = new RelayInstallationRecord();
          record.relayHostId = item.relayHostId;
          record.installationId = item.installationId;
          out.push(record);
        }
      }
      return out;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'loadRelayInstallations failed: %{public}s', JSON.stringify(err));
      return [];
    }
  }

  private async loadRelayResumes(): Promise<RelayResumeRecord[]> {
    try {
      const p = await this.open();
      const raw = await p.get(RESUME_KEY, '') as string;
      if (raw.length === 0) {
        return [];
      }
      const parsed = JSON.parse(raw) as RelayResumeRecord[];
      const out: RelayResumeRecord[] = [];
      for (let i = 0; i < parsed.length; i++) {
        if (typeof parsed[i].relayHostId === 'string' && typeof parsed[i].token === 'string') {
          out.push(parsed[i]);
        }
      }
      return out;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'loadRelayResumes failed: %{public}s', JSON.stringify(err));
      return [];
    }
  }
}
