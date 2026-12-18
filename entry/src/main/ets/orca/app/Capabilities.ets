import { hilog } from '@kit.PerformanceAnalysisKit';
import { OrcaRpcClient } from '../protocol/rpc';

// What this client can read/write, advertised once right after the E2EE handshake.
// Names are copied from orca/src/shared capability constants; the host gates
// agentSession.* on `agent-session.structured.v1` (structured_agent_session_unsupported
// / clientCapabilityMissing), and projects unsupported chat tabs as "Update mobile".
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

export const ORCA_CLIENT_CAPABILITIES: string[] = [
  // Structured session read + send. `accepted-send` keeps the host from holding the
  // reply until the turn ends (our CALL_TIMEOUT_MS would fire first).
  'agent-session.structured.v1',
  'agent-session.structured.claude.v1',
  'agent-session.structured.registered-agents.v1',
  'agent-session.structured.hold.v1',
  'agent-session.current-requests.v1',
  'agent-session.turn-item.v1',
  'agent-session.snapshot-catch-up.v1',
  'agent-session.accepted-send.v1',
  'agent-session.pending-send-result.v1',
  'agent-session.commands-on-request.v1',
  'agent-session.coherent-model-catalog.v1',
  'agent-session.options.optional-model.v1',
  'agent-session.structured.pi-dialogs.v1',
  // The rest of the mobile list, so the host takes the same branches it does for the phone app.
  'session-tabs.split-group-placement.v1',
  'agent.launch.v2',
  'agent.launch.unstarted-tab.v1',
  'agent.launch.tab-closed.v1',
  'agent-status.restored-unconfirmed.v1',
  'agentSession.create.message.v1',
  'agent-session.queued-image-cards.v1',
  'terminal.host-pane-respawn.v1',
  // Without this the host folds waiting items into working for this client, so bot detail shows
  // "进行中" for items the desktop has in 等待中 (bots.items.owner.list -> z.dn / z.cn).
  'bots.item-waiting.v1',
  // Relay: the host may then route calls to its configured servers and keep its relay watches.
  'mobile.desktop-relay.v1',
  'mobile.relay-host-worktree-deltas.v1',
  'mobile.relay-hosts-changed-event.v1',
  'mobile.relay-host-rows-changed-event.v1'
  // Not declared: transport.compressed-frames.v1 (our socket adapter does not inflate gzip
  // frames), aiVault.chat-rows.v1 (no AI Vault surface here).
];

class CapabilitiesUpdateParams {
  clientCapabilities: string[] = [];
}

interface CapabilitiesUpdateResult {
  clientCapabilities?: string[];
}

/** Advisory: an unsupported or unanswered update must never fail the connection. */
export async function declareClientCapabilities(client: OrcaRpcClient): Promise<void> {
  const params = new CapabilitiesUpdateParams();
  params.clientCapabilities = ORCA_CLIENT_CAPABILITIES;
  try {
    const reply = await client.call<CapabilitiesUpdateResult>('runtime.clientCapabilities.update', params);
    const echoed = reply.result.clientCapabilities;
    const count = echoed !== undefined ? echoed.length : ORCA_CLIENT_CAPABILITIES.length;
    hilog.info(DOMAIN, TAG, 'clientCapabilities.update ok, %{public}d capabilities', count);
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'clientCapabilities.update ignored: %{public}s',
      err instanceof Error ? err.message : 'unknown');
  }
}