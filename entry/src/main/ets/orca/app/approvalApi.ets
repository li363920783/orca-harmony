/**
 * Worker permission prompts in a coordinator chat.
 *
 * `orchestration.workerApprovalsSubscribe` is a long stream keyed by the chat's own
 * `orca_session_id:<id>` address: the host re-emits `begin → approval* → complete`
 * whenever one of the coordinator's workers asks, is answered, or closes. The phone
 * answers with `orchestration.approvalAnswer`, which proves the caller is a person
 * from its paired-device transport.
 *
 * Wire shapes: orca/src/shared/orchestration/orchestration-crew.ts (params + frames)
 * and src/shared/orchestration/approvals/worker-approval-payload.ts (payload).
 */
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient, RpcEnvelope } from '../protocol/rpc';

export const DECISION_ALLOW: string = 'allow';
export const DECISION_DENY: string = 'deny';

// The person's own Deny: the worker gets this word for word where its agent takes a message.
const OWNER_DENY_REASON: string = 'Denied by the owner.';

/** One open worker prompt, narrowed to what the card draws. */
export class WorkerApprovalInfo {
  approvalId: string = '';
  dispatchId: string = '';
  taskId: string = '';
  workerHandle: string = '';
  /** The worker's own label, when the host's crew row carries one. */
  workerLabel: string = '';
  /** open | answered | expired */
  state: string = '';
  title: string = '';
  tool: string = '';
  detail: string = '';
  reason: string = '';
  /** Decisions the host still accepts; empty once the prompt closed. */
  allowedActions: string[] = [];
  /** Epoch ms the agent's own countdown ends; 0 when none is shown. */
  expiresAt: number = 0;
}

// ---- wire shapes ----

interface WireSummary {
  title?: string;
  tool?: string;
  detail?: string | null;
  reason?: string | null;
}

interface WireWorker {
  handle?: string;
  dispatchId?: string;
  taskId?: string;
}

interface WireApproval {
  approvalId?: string;
  state?: string;
  worker?: WireWorker;
  summary?: WireSummary;
  allowedActions?: string[];
  expiresAt?: string;
}

interface WireCrewWorker {
  label?: string;
}

interface WireEntry {
  approval?: WireApproval;
  worker?: WireCrewWorker;
}

interface WireFrame {
  type?: string;
  entry?: WireEntry;
}

interface AnswerReply {
  approvalId?: string;
}

// ---- request shapes ----

class SubscribeParams {
  party: string = '';
}

class UnsubscribeParams {
  subscriptionId: string = '';
}

class AnswerParams {
  dispatch: string = '';
  prompt: string = '';
  decision: string = '';
  reason?: string;
}

// ---- parsing ----

function textOf(value: string | null | undefined): string {
  return value !== undefined && value !== null ? value : '';
}

function timeOf(value: string | null | undefined): number {
  if (value === undefined || value === null || value.length === 0) {
    return 0;
  }
  const ms = Date.parse(value);
  return Number.isFinite(ms) ? ms : 0;
}

function parseEntry(entry: WireEntry | undefined): WorkerApprovalInfo | undefined {
  if (entry === undefined || entry.approval === undefined || entry.approval === null) {
    return undefined;
  }
  const approval = entry.approval;
  const info = new WorkerApprovalInfo();
  info.approvalId = textOf(approval.approvalId);
  if (info.approvalId.length === 0) {
    return undefined;
  }
  info.state = textOf(approval.state);
  const worker = approval.worker;
  if (worker !== undefined && worker !== null) {
    info.dispatchId = textOf(worker.dispatchId);
    info.taskId = textOf(worker.taskId);
    info.workerHandle = textOf(worker.handle);
  }
  const crew = entry.worker;
  if (crew !== undefined && crew !== null) {
    info.workerLabel = textOf(crew.label);
  }
  const summary = approval.summary;
  if (summary !== undefined && summary !== null) {
    info.title = textOf(summary.title);
    info.tool = textOf(summary.tool);
    info.detail = textOf(summary.detail).length > 0
      ? textOf(summary.detail) : textOf(summary.reason);
    info.reason = textOf(summary.reason);
  }
  const actions = approval.allowedActions !== undefined && approval.allowedActions !== null
    ? approval.allowedActions : [];
  for (let i = 0; i < actions.length; i++) {
    info.allowedActions.push(actions[i]);
  }
  info.expiresAt = timeOf(approval.expiresAt);
  return info;
}

// ---- stream ----

/**
 * Opens the coordinator's approval stream. `onList` receives the open prompts after
 * every `complete` frame; the host repeats the whole list, so the caller replaces its
 * own. `onStreamError` ends the card until the page subscribes again.
 */
export function subscribeWorkerApprovals(client: OrcaRpcClient, party: string,
  onList: (open: WorkerApprovalInfo[]) => void,
  onStreamError: (message: string) => void,
  executionHost?: string): string {
  const params = new SubscribeParams();
  params.party = party;
  let pending: WorkerApprovalInfo[] = [];
  return client.subscribe('orchestration.workerApprovalsSubscribe', params,
    (envelope: RpcEnvelope): void => {
      if (!envelope.ok) {
        onStreamError(envelope.error !== undefined ? envelope.error.message : '审批订阅不可用');
        return;
      }
      if (envelope.result === undefined) {
        return;
      }
      const frame = envelope.result as WireFrame;
      const type = textOf(frame.type);
      if (type === 'begin') {
        pending = [];
        return;
      }
      if (type === 'approval') {
        const info = parseEntry(frame.entry);
        if (info !== undefined) {
          pending.push(info);
        }
        return;
      }
      if (type === 'complete') {
        const open: WorkerApprovalInfo[] = [];
        for (let i = 0; i < pending.length; i++) {
          // A prompt Orca cannot answer would hold the card and hide the ones behind it.
          if (pending[i].state === 'open' && pending[i].allowedActions.length > 0) {
            open.push(pending[i]);
          }
        }
        pending = [];
        onList(open);
        return;
      }
      if (type === 'end') {
        onStreamError('审批订阅已结束');
      }
    }, executionHost);
}

/** Closes one stream by its subscribe request id, as the host names it. */
export function closeWorkerApprovals(client: OrcaRpcClient, streamId: string,
  executionHost?: string): void {
  if (streamId.length === 0) {
    return;
  }
  client.unsubscribeStream(streamId);
  const params = new UnsubscribeParams();
  params.subscriptionId = streamId;
  client.call<Object>('orchestration.workerApprovalsUnsubscribe', params, executionHost)
    .then((): void => {}, (): void => {});
}

/** Answers one prompt as the person; deny carries Orca's own reason. */
export async function answerWorkerApproval(service: ConnectionService, hostId: string,
  approval: WorkerApprovalInfo, decision: string): Promise<void> {
  if (approval.dispatchId.length === 0 || approval.approvalId.length === 0) {
    throw new Error('审批信息不完整');
  }
  const client = service.rpcClient(hostId);
  const params = new AnswerParams();
  params.dispatch = approval.dispatchId;
  params.prompt = approval.approvalId;
  params.decision = decision;
  if (decision === DECISION_DENY) {
    params.reason = OWNER_DENY_REASON;
  }
  await client.call<AnswerReply>('orchestration.approvalAnswer', params, hostId);
}

/** A chat's party address when its row is an Orca-minted session id, else empty. */
export function workerApprovalParty(orcaSessionId: string): string {
  if (!new RegExp('^[A-Za-z0-9_-]{8,128}$').test(orcaSessionId)) {
    return '';
  }
  if (orcaSessionId.indexOf('term_') === 0) {
    return '';
  }
  return 'orca_session_id:' + orcaSessionId;
}