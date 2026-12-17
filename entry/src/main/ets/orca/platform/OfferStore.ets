import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { decryptText, encryptText } from './SecureStore';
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
const DIR_NAME: string = 'secure-offer';
const LINKS_FILE: string = 'links';
const RESUMES_FILE: string = 'relay_resume';
const INSTALLS_FILE: string = 'relay_installation';

class RelayInstallationRecord {
  relayHostId: string = '';
  installationId: string = '';
}

/**
 * Persists pairing links (they carry device tokens), relay resume credentials and relay
 * installation ids in HUKS-encrypted files. Legacy plaintext preferences are migrated on
 * first read and deleted; encryption failures never fall back to plaintext.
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

  private dir(): string {
    return this.context.filesDir + '/' + DIR_NAME;
  }

  private pathOf(name: string): string {
    return this.dir() + '/' + name + '.enc';
  }

  private hasEncrypted(name: string): boolean {
    try {
      return fileIo.accessSync(this.pathOf(name));
    } catch (err) {
      return false;
    }
  }

  private async readEncrypted(name: string): Promise<string | null> {
    try {
      const path = this.pathOf(name);
      if (!fileIo.accessSync(path)) {
        return null;
      }
      return await decryptText(fileIo.readTextSync(path), 'offer:' + name);
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'secure read failed (%{public}s): %{public}s', name,
        err instanceof Error ? err.message : 'unknown');
      return null;
    }
  }

  private async writeEncrypted(name: string, plainText: string): Promise<void> {
    const dir = this.dir();
    if (!fileIo.accessSync(dir)) {
      fileIo.mkdirSync(dir);
    }
    const sealed = await encryptText(plainText, 'offer:' + name);
    const file = fileIo.openSync(this.pathOf(name),
      fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
    fileIo.writeSync(file.fd, sealed);
    fileIo.closeSync(file);
  }

  private removeEncrypted(name: string): void {
    try {
      const path = this.pathOf(name);
      if (fileIo.accessSync(path)) {
        fileIo.unlinkSync(path);
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'secure unlink failed (%{public}s)', name);
    }
  }

  private async legacyValue(key: string): Promise<string> {
    try {
      const p = await this.open();
      const value = await p.get(key, '') as string;
      return value !== undefined && value !== null ? value : '';
    } catch (err) {
      return '';
    }
  }

  private async deleteLegacy(keys: string[]): Promise<void> {
    try {
      const p = await this.open();
      let changed = false;
      for (let i = 0; i < keys.length; i++) {
        const existing = await p.get(keys[i], '') as string;
        if (existing.length > 0) {
          await p.delete(keys[i]);
          changed = true;
        }
      }
      if (changed) {
        await p.flush();
      }
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'legacy cleanup failed');
    }
  }

  /** All pairing links; a legacy plaintext install migrates on first read. */
  async loadAll(): Promise<string[]> {
    if (this.hasEncrypted(LINKS_FILE)) {
      // Never fall back to legacy plaintext when an encrypted store exists but cannot open.
      const sealed = await this.readEncrypted(LINKS_FILE);
      return sealed !== null ? this.parseLinks(sealed) : [];
    }
    const modern = await this.legacyValue(OFFERS_KEY);
    const legacy = modern.length > 0 ? modern : await this.legacyValue(OFFER_KEY);
    if (legacy.length === 0) {
      return [];
    }
    const out = this.parseLinks(legacy);
    try {
      await this.writeEncrypted(LINKS_FILE, JSON.stringify(out));
      await this.deleteLegacy([OFFERS_KEY, OFFER_KEY]);
      hilog.info(DOMAIN, TAG, 'migrated legacy pairing links to HUKS storage');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'pairing link migration failed; plaintext left untouched');
    }
    return out;
  }

  private parseLinks(raw: string): string[] {
    try {
      const parsed = JSON.parse(raw) as string[];
      const out: string[] = [];
      for (let i = 0; i < parsed.length; i++) {
        if (typeof parsed[i] === 'string' && parsed[i].length > 0) {
          out.push(parsed[i]);
        }
      }
      return out;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'pairing links parse failed');
      return [];
    }
  }

  async load(): Promise<string> {
    const all = await this.loadAll();
    return all.length > 0 ? all[0] : '';
  }

  async save(link: string): Promise<void> {
    await this.saveAll([link]);
  }

  async saveAll(links: string[]): Promise<void> {
    await this.writeEncrypted(LINKS_FILE, JSON.stringify(links));
    await this.deleteLegacy([OFFERS_KEY, OFFER_KEY]);
  }

  async clear(): Promise<void> {
    try {
      this.removeEncrypted(LINKS_FILE);
      this.removeEncrypted(RESUMES_FILE);
      this.removeEncrypted(INSTALLS_FILE);
      const p = await this.open();
      await p.delete(OFFERS_KEY);
      await p.delete(OFFER_KEY);
      await p.delete(RESUME_KEY);
      await p.delete(RELAY_INSTALL_KEY);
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
    await this.writeEncrypted(RESUMES_FILE, JSON.stringify(kept));
  }

  async removeResume(relayHostId: string): Promise<void> {
    const kept: RelayResumeRecord[] = [];
    const all = await this.loadRelayResumes();
    for (let i = 0; i < all.length; i++) {
      if (all[i].relayHostId !== relayHostId) {
        kept.push(all[i]);
      }
    }
    await this.writeEncrypted(RESUMES_FILE, JSON.stringify(kept));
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
    await this.writeEncrypted(INSTALLS_FILE, JSON.stringify(next));
  }

  private async loadRelayInstallations(): Promise<RelayInstallationRecord[]> {
    if (this.hasEncrypted(INSTALLS_FILE)) {
      const stored = await this.readEncrypted(INSTALLS_FILE);
      return stored !== null ? this.parseInstallations(stored) : [];
    }
    const legacy = await this.legacyValue(RELAY_INSTALL_KEY);
    if (legacy.length === 0) {
      return [];
    }
    const out = this.parseInstallations(legacy);
    try {
      await this.writeEncrypted(INSTALLS_FILE, JSON.stringify(out));
      await this.deleteLegacy([RELAY_INSTALL_KEY]);
      hilog.info(DOMAIN, TAG, 'migrated legacy relay installations to HUKS storage');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'relay installation migration failed; plaintext left untouched');
    }
    return out;
  }

  private parseInstallations(raw: string): RelayInstallationRecord[] {
    try {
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
      hilog.error(DOMAIN, TAG, 'relay installations parse failed');
      return [];
    }
  }

  private async loadRelayResumes(): Promise<RelayResumeRecord[]> {
    if (this.hasEncrypted(RESUMES_FILE)) {
      const stored = await this.readEncrypted(RESUMES_FILE);
      return stored !== null ? this.parseResumes(stored) : [];
    }
    const legacy = await this.legacyValue(RESUME_KEY);
    if (legacy.length === 0) {
      return [];
    }
    const out = this.parseResumes(legacy);
    try {
      await this.writeEncrypted(RESUMES_FILE, JSON.stringify(out));
      await this.deleteLegacy([RESUME_KEY]);
      hilog.info(DOMAIN, TAG, 'migrated legacy relay resumes to HUKS storage');
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'relay resume migration failed; plaintext left untouched');
    }
    return out;
  }

  private parseResumes(raw: string): RelayResumeRecord[] {
    try {
      const parsed = JSON.parse(raw) as RelayResumeRecord[];
      const out: RelayResumeRecord[] = [];
      for (let i = 0; i < parsed.length; i++) {
        if (typeof parsed[i].relayHostId === 'string' && typeof parsed[i].token === 'string') {
          out.push(parsed[i]);
        }
      }
      return out;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'relay resumes parse failed');
      return [];
    }
  }
}