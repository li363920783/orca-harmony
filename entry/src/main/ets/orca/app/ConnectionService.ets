import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { parsePairingInput } from '../protocol/pairing';
import { OrcaRpcClient } from '../protocol/rpc';
import { WsAdapter } from '../platform/WsAdapter';
import { runSelfTests } from '../core/selftest';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

interface StatusResult {
  runtimeId?: string;
}

interface PsRow {
  displayName?: string;
  repo?: string;
  path?: string;
  agents?: Object[];
}

interface PsResult {
  worktrees?: PsRow[];
}

class PsParams {
  limit: number = 10000;
}

export class WorkspaceRow {
  name: string = '';
  repo: string = '';
  path: string = '';
  sessions: number = 0;
}

export class ConnectResult {
  runtimeId: string = '';
  endpoint: string = '';
  rows: WorkspaceRow[] = [];
}

function randomBytes(length: number): Uint8Array {
  return cryptoFramework.createRandom().generateRandomSync(length).data;
}

/** Pair link -> E2EE handshake -> status.get -> worktree.ps, with every stage logged to hilog. */
export class ConnectionService {
  private client: OrcaRpcClient | undefined = undefined;

  async connect(link: string): Promise<ConnectResult> {
    const selfTest = runSelfTests();
    for (let i = 0; i < selfTest.lines.length; i++) {
      hilog.info(DOMAIN, TAG, 'selftest %{public}s', selfTest.lines[i]);
    }
    if (!selfTest.ok) {
      throw new Error('crypto self-test failed, refusing to open the channel');
    }

    const offer = parsePairingInput(link);
    if (offer === null) {
      throw new Error('not a valid v2 pairing link');
    }
    hilog.info(DOMAIN, TAG, 'offer parsed: endpoint=%{public}s scope=%{public}s device=%{public}s',
      offer.endpoint, offer.scope === undefined ? '-' : offer.scope,
      offer.pairedDeviceId === undefined ? '-' : offer.pairedDeviceId);

    this.close();
    const client = new OrcaRpcClient({
      endpoint: offer.endpoint,
      deviceToken: offer.deviceToken,
      hostPublicKeyB64: offer.publicKeyB64,
      randomBytes: randomBytes,
      socket: new WsAdapter(),
      onLog: (level: string, message: string): void => {
        hilog.info(DOMAIN, TAG, 'rpc[%{public}s] %{public}s', level, message);
      }
    });
    this.client = client;

    await client.connect();
    hilog.info(DOMAIN, TAG, 'handshake done, transcript=%{public}s',
      client.transcriptHashBase64.substring(0, 12));

    const status = await client.call<StatusResult>('status.get');
    const runtimeId = status.meta !== undefined ? status.meta.runtimeId : '';
    hilog.info(DOMAIN, TAG, 'status.get ok, runtimeId=%{public}s', runtimeId);

    const ps = await client.call<PsResult>('worktree.ps', new PsParams());
    const out = new ConnectResult();
    out.runtimeId = runtimeId;
    out.endpoint = offer.endpoint;
    const worktrees = ps.result.worktrees !== undefined ? ps.result.worktrees : [];
    for (let i = 0; i < worktrees.length; i++) {
      const row = new WorkspaceRow();
      const src = worktrees[i];
      row.name = src.displayName !== undefined ? src.displayName : '(unnamed)';
      row.repo = src.repo !== undefined ? src.repo : '';
      row.path = src.path !== undefined ? src.path : '';
      row.sessions = src.agents !== undefined ? src.agents.length : 0;
      out.rows.push(row);
    }
    hilog.info(DOMAIN, TAG, 'worktree.ps ok, %{public}d workspaces', out.rows.length);
    return out;
  }

  close(): void {
    if (this.client !== undefined) {
      this.client.close();
      this.client = undefined;
    }
  }
}
