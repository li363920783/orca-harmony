/**
 * Usage totals for the phone's 使用情况 tab: `stats.summary` per paired computer.
 * A host without account data answers `{}`; that is "no data yet", not a row of zeros.
 */
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient } from '../protocol/rpc';

/** `stats.summary` reply; every field is optional because an account-less host sends `{}`. */
interface SummarySource {
  totalAgentsSpawned?: number | null;
  totalPRsCreated?: number | null;
  totalAgentTimeMs?: number | null;
}

/** One computer's totals. `answered` is false when the host sent no numbers at all. */
export class StatsSummary {
  totalAgentsSpawned: number = 0;
  totalPRsCreated: number = 0;
  totalAgentTimeMs: number = 0;
  answered: boolean = false;
}

class StatsRpc {
  client: OrcaRpcClient | undefined = undefined;
  executionHost: string | undefined = undefined;
}

/** Same routing as automationApi: own socket for a direct host, primary client for a relay. */
function resolveRpc(service: ConnectionService, hostId: string): StatsRpc {
  const rpc = new StatsRpc();
  if (hostId.length === 0) {
    rpc.client = service.rpcClient();
    return rpc;
  }
  if (service.hasDirectSocket(hostId)) {
    rpc.client = service.rpcClient(hostId);
    return rpc;
  }
  rpc.client = service.rpcClient();
  rpc.executionHost = hostId;
  return rpc;
}

function numOf(value: number | null | undefined): number {
  return value !== undefined && value !== null ? value : 0;
}

export async function readStatsSummary(service: ConnectionService,
  hostId: string): Promise<StatsSummary> {
  const rpc = resolveRpc(service, hostId);
  const client = rpc.client;
  const out = new StatsSummary();
  if (client === undefined) {
    return out;
  }
  const reply = await client.call<SummarySource>('stats.summary', undefined, rpc.executionHost, 20000);
  const result = reply.result;
  if (result === undefined || result === null) {
    return out;
  }
  out.totalAgentsSpawned = numOf(result.totalAgentsSpawned);
  out.totalPRsCreated = numOf(result.totalPRsCreated);
  out.totalAgentTimeMs = numOf(result.totalAgentTimeMs);
  out.answered = (result.totalAgentsSpawned !== undefined && result.totalAgentsSpawned !== null)
    || (result.totalPRsCreated !== undefined && result.totalPRsCreated !== null)
    || (result.totalAgentTimeMs !== undefined && result.totalAgentTimeMs !== null);
  return out;
}