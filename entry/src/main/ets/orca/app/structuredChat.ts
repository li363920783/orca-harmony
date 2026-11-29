import { hilog } from '@kit.PerformanceAnalysisKit';
import { toMessageViews, ChatMessageView, WireBlock, WireMessage } from './chatApi';
import { OrcaRpcClient, RpcEnvelope } from '../protocol/rpc';

// Structured agent sessions over agentSession.hold + agentSession.subscribe.
// Wire shapes: orca/src/shared/agent-session/agent-session-wire.ts (snapshot.page.items,
// batch.items, fence on snapshot/reset/batch) and journal/agent-session-journal-types.ts.
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const SNAPSHOT_TIMEOUT_MS: number = 10000;

export class StructuredItem {
  id: string = '';
  revision: number = 0;
  views: ChatMessageView[] = [];
  /** The pending approval this item holds, empty for every other item and once it is resolved. */
  approvalTitle: string = '';
  approvalDetail: string = '';
}

export class StructuredEvent {
  type: string = '';
  fence: number = 0;
  items: StructuredItem[] = [];
  error: string = '';
}

export class StructuredRead {
  ok: boolean = false;
  error: string = '';
  fence: number = 0;
  items: StructuredItem[] = [];
}

interface WireBounded {
  head?: string;
}

interface WireResolution {
  state?: string;
}

interface WireJournalBody {
  kind?: string;
  role?: string;
  blocks?: WireBlock[];
  name?: string;
  input?: Object;
  state?: string;
  output?: WireBounded;
  path?: string;
  title?: string;
  question?: string;
  description?: string;
  detail?: string | null;
  resolution?: WireResolution;
}

interface WireJournalItem {
  itemId?: string;
  revision?: number;
  observedAt?: number;
  body?: WireJournalBody;
}

interface WirePage {
  items?: WireJournalItem[];
}

interface WireBatch {
  items?: WireJournalItem[];
}

interface WireEvent {
  type?: string;
  fence?: number;
  page?: WirePage;
  batch?: WireBatch;
  message?: string;
}

class HoldParams {
  sessionId: string = '';
  holderId: string = '';
}

class StructuredSubscribeParams {
  sessionId: string = '';
}

class StructuredUnsubscribeParams {
  sessionId: string = '';
  subscriptionId: string = '';
}

let holderSeq: number = 0;

export function nextHolderId(): string {
  holderSeq++;
  return 'harmony:' + holderSeq;
}

/** Rows for one journal item; body kinds this client does not render yet collapse to nothing. */
function itemViews(item: WireJournalItem, index: number): ChatMessageView[] {
  const id = item.itemId !== undefined ? item.itemId : 'item-' + index;
  const body = item.body;
  const views: ChatMessageView[] = [];
  if (body === undefined) {
    return views;
  }
  const timeMs = item.observedAt !== undefined ? item.observedAt : 0;
  if (body.kind === 'message') {
    const message: WireMessage = { id: id, role: body.role, blocks: body.blocks, timestamp: timeMs };
    return toMessageViews([message]);
  }
  if (body.kind === 'tool-call') {
    const call: WireBlock = { type: 'tool-call', name: body.name, input: body.input };
    views.push(...toMessageViews([{ id: id, role: 'assistant', blocks: [call], timestamp: timeMs }]));
    const output = body.output !== undefined ? body.output.head : undefined;
    if (output !== undefined && output.length > 0) {
      const block: WireBlock = { type: 'tool-result', output: output, isError: body.state === 'failed' };
      views.push(...toMessageViews([{ id: id, role: 'assistant', blocks: [block], timestamp: timeMs }]));
    }
    return views;
  }
  const line = new ChatMessageView();
  line.id = id;
  line.isTool = true;
  line.timeMs = timeMs;
  if (body.kind === 'diff') {
    line.role = 'tool-result';
    line.toolName = '改动';
    line.toolSummary = body.path !== undefined ? body.path : '';
  } else if (body.kind === 'approval') {
    line.role = 'tool-call';
    line.toolName = '等待审批';
    line.toolSummary = body.title !== undefined ? body.title : (body.name !== undefined ? body.name : '');
  } else if (body.kind === 'question') {
    line.role = 'tool-call';
    line.toolName = '等待回答';
    line.toolSummary = body.question !== undefined ? body.question : '';
  } else {
    return views;
  }
  views.push(line);
  return views;
}

/** The pending approval's title and detail; empty for every other body and once resolved. */
class PendingApproval {
  title: string = '';
  detail: string = '';
}

function pendingApprovalOf(body: WireJournalBody | undefined): PendingApproval {
  const out = new PendingApproval();
  if (body === undefined || body.kind !== 'approval') {
    return out;
  }
  // An answered or cancelled prompt is transcript history, not something to answer now.
  if (body.resolution === undefined || body.resolution.state !== 'pending') {
    return out;
  }
  out.title = body.title !== undefined && body.title.length > 0 ? body.title : '等待审批';
  if (body.detail !== undefined && body.detail !== null && body.detail.length > 0) {
    out.detail = body.detail;
  } else if (body.description !== undefined) {
    out.detail = body.description;
  }
  return out;
}

function toStructuredEvent(payload: Object | undefined): StructuredEvent {
  const event = new StructuredEvent();
  if (payload === undefined) {
    return event;
  }
  const wire = payload as WireEvent;
  event.type = wire.type !== undefined ? wire.type : '';
  if (wire.fence !== undefined) {
    event.fence = wire.fence;
  }
  let items: WireJournalItem[] = [];
  if (wire.page !== undefined && wire.page.items !== undefined) {
    items = wire.page.items;
  } else if (wire.batch !== undefined && wire.batch.items !== undefined) {
    items = wire.batch.items;
  }
  for (let i = 0; i < items.length; i++) {
    const source = items[i];
    const views = itemViews(source, i);
    if (views.length === 0) {
      continue;
    }
    const entry = new StructuredItem();
    entry.id = source.itemId !== undefined ? source.itemId : 'item-' + i;
    entry.revision = source.revision !== undefined ? source.revision : 0;
    entry.views = views;
    const pending = pendingApprovalOf(source.body);
    entry.approvalTitle = pending.title;
    entry.approvalDetail = pending.detail;
    event.items.push(entry);
  }
  if (event.type === 'error' && wire.message !== undefined) {
    event.error = wire.message;
  }
  return event;
}

function closeStream(client: OrcaRpcClient, sessionId: string, streamId: string,
  executionHost?: string): void {
  client.unsubscribeStream(streamId);
  const params = new StructuredUnsubscribeParams();
  params.sessionId = sessionId;
  params.subscriptionId = streamId;
  client.call<Object>('agentSession.unsubscribe', params, executionHost).then((): void => {}, (): void => {});
}

/** Hold installs the host for session reads, so it must land before the stream opens. */
export async function openStructuredSession(client: OrcaRpcClient, sessionId: string,
  holderId: string, executionHost?: string): Promise<StructuredRead> {
  const out = new StructuredRead();
  const hold = new HoldParams();
  hold.sessionId = sessionId;
  hold.holderId = holderId;
  try {
    await client.call<Object>('agentSession.hold', hold, executionHost);
  } catch (err) {
    out.error = err instanceof Error ? err.message : '结构化会话不可用';
    hilog.error(DOMAIN, TAG, 'agentSession.hold failed: %{public}s', out.error);
    return out;
  }
  return await readSnapshot(client, sessionId, out, executionHost);
}

function readSnapshot(client: OrcaRpcClient, sessionId: string,
  out: StructuredRead, executionHost?: string): Promise<StructuredRead> {
  return new Promise<StructuredRead>((resolve: (value: StructuredRead) => void): void => {
    const params = new StructuredSubscribeParams();
    params.sessionId = sessionId;
    let streamId: string = '';
    let settled: boolean = false;
    let timer: number = -1;
    const finish = (error: string): void => {
      if (settled) {
        return;
      }
      settled = true;
      if (timer >= 0) {
        clearTimeout(timer);
        timer = -1;
      }
      if (streamId.length > 0) {
        closeStream(client, sessionId, streamId, executionHost);
      }
      out.error = error;
      out.ok = error.length === 0;
      resolve(out);
    };
    timer = setTimeout((): void => { finish('读取会话超时'); }, SNAPSHOT_TIMEOUT_MS);
    try {
      streamId = client.subscribe('agentSession.subscribe', params, (envelope: RpcEnvelope): void => {
        if (!envelope.ok) {
          finish(envelope.error !== undefined ? envelope.error.message : '结构化会话不可用');
          return;
        }
        const event = toStructuredEvent(envelope.result);
        if (event.type === 'snapshot' || event.type === 'reset') {
          out.fence = event.fence;
          out.items = event.items;
          finish('');
        } else if (event.type === 'end') {
          finish('结构化会话流已结束');
        } else if (event.type === 'error') {
          finish(event.error.length > 0 ? event.error : '结构化会话不可用');
        }
      }, executionHost);
    } catch (err) {
      finish(err instanceof Error ? err.message : '订阅失败');
    }
  });
}

/** Live tail; the caller closes it with closeStructuredSession on leave. */
export function subscribeStructuredSession(client: OrcaRpcClient, sessionId: string,
  onEvent: (event: StructuredEvent) => void, executionHost?: string): string {
  const params = new StructuredSubscribeParams();
  params.sessionId = sessionId;
  return client.subscribe('agentSession.subscribe', params, (envelope: RpcEnvelope): void => {
    if (!envelope.ok) {
      const failed = new StructuredEvent();
      failed.type = 'error';
      failed.error = envelope.error !== undefined ? envelope.error.message : '会话流已断开';
      onEvent(failed);
      return;
    }
    const event = toStructuredEvent(envelope.result);
    if (event.type.length === 0) {
      return;
    }
    onEvent(event);
  }, executionHost);
}

export function closeStructuredSession(client: OrcaRpcClient, sessionId: string, streamId: string,
  executionHost?: string): void {
  if (streamId.length === 0) {
    return;
  }
  closeStream(client, sessionId, streamId, executionHost);
}