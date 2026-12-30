import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  newOperationId,
  payloadFingerprint,
  readFence,
  toMessageViews,
  ChatMessageView,
  SendOutcome,
  WireBlock,
  WireMessage
} from './chatApi';
import { OrcaRpcClient, RpcEnvelope } from '../protocol/rpc';
import { hostErrorText, hostText } from './hostErrors';

// Structured agent sessions over agentSession.hold + agentSession.subscribe.
// Wire shapes: orca/src/shared/agent-session/agent-session-wire.ts (snapshot.page.items,
// batch.items, fence on snapshot/reset/batch) and journal/agent-session-journal-types.ts.
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
/**
 * Budget for the whole snapshot read, by host. The frame rides the subscribe stream, so no
 * call() budget covers it: this is the only ceiling.
 * - local: one hop to the desktop; only the journal scan is slow.
 * - relayed: phone -> desktop -> server, and the desktop forwards a whole page of rows in one
 *   frame. rpc.ts gives a plain relayed call 25s; a big snapshot on that path needs more, so
 *   the stream gets 3x the relay call budget.
 */
const LOCAL_SNAPSHOT_TIMEOUT_MS: number = 20000;
const RELAYED_SNAPSHOT_TIMEOUT_MS: number = 75000;

/** History reads answer slowly (a journal scan); a relayed one is two hops on top of that. */
export function historyTimeoutMs(executionHost?: string): number {
  return executionHost !== undefined && executionHost.length > 0
    ? RELAYED_SNAPSHOT_TIMEOUT_MS : LOCAL_SNAPSHOT_TIMEOUT_MS;
}

/** Only a host that takes a Stop naming no turn can cancel a chat whose turn this client cannot see. */
export const CONVERSATION_STOP_CAPABILITY: string = 'agent-session.conversation-stop.v1';

/** Host takes a message sent while a turn is running: agentSession.send delivery=queue-if-active. */
export const QUEUED_FOLLOW_UP_CAPABILITY: string = 'agent-session.queued-messages.v2';

/** One answer offered on an approval card. */
export class ApprovalOption {
  id: string = '';
  label: string = '';
  description: string = '';
  /** A block to compare before choosing; rendered as plain monospace text. */
  preview: string = '';
  /** allow_once / allow_always / reject_once / reject_always; empty for a non-granting option. */
  intent: string = '';
}

export class StructuredItem {
  id: string = '';
  revision: number = 0;
  views: ChatMessageView[] = [];
  /** The pending approval this item holds, empty for every other item and once it is resolved. */
  approvalTitle: string = '';
  approvalDetail: string = '';
  approvalOptions: ApprovalOption[] = [];
  /** The pending question this item asks; empty once answered or for every other kind. */
  questions: QuestionPrompt[] = [];
  /** The question arrived as a `questions[]` batch: answers must be sent as a batch too. */
  questionGrouped: boolean = false;
}

/** One question of a question item: a lone ask has one, providers like Claude batch up to four. */
export class QuestionPrompt {
  /** The id this answer is keyed by in `answers` (Codex ids are untrimmed model text). */
  id: string = '';
  header: string = '';
  question: string = '';
  multiSelect: boolean = false;
  options: ApprovalOption[] = [];
  /** Present when the provider takes an answer outside the offered options. */
  freeTextId: string = '';
  freePlaceholder: string = '';
  freeAllowEmpty: boolean = false;
  /** The provider accepts leaving this question blank. */
  skippable: boolean = false;
}

export class QuestionAnswer {
  questionId: string = '';
  optionIds: string[] = [];
  /** Typed answer; empty means the entry has none. */
  other: string = '';
}

export class StructuredEvent {
  type: string = '';
  fence: number = 0;
  items: StructuredItem[] = [];
  error: string = '';
  /** Host-projected "a turn is running"; absent frames (older hosts) leave the caller's value alone. */
  working: boolean = false;
  hasWorking: boolean = false;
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

interface WireOption {
  id?: string;
  label?: string;
  description?: string;
  preview?: string;
  intent?: string;
}

interface WireFreeText {
  allowEmpty?: boolean;
  multiline?: boolean;
  initialValue?: string;
  placeholder?: string;
}

interface WireQuestion {
  id?: string;
  question?: string;
  header?: string;
  multiSelect?: boolean;
  options?: WireOption[];
  freeTextQuestionId?: string;
  freeTextInput?: WireFreeText;
  skippable?: boolean;
}

interface WirePatch {
  head?: string;
  byteLength?: number;
  truncated?: boolean;
}

interface WireJournalBody {
  kind?: string;
  role?: string;
  blocks?: WireBlock[];
  name?: string;
  input?: Object;
  state?: string;
  output?: WireBounded;
  callId?: string;
  durationMs?: number;
  exitCode?: number;
  path?: string;
  paths?: string[];
  patch?: WirePatch;
  title?: string;
  question?: string;
  description?: string;
  detail?: string | null;
  options?: WireOption[];
  questions?: WireQuestion[];
  freeTextQuestionId?: string;
  freeTextInput?: WireFreeText;
  resolution?: WireResolution;
  /** status body: the one line the host wants said (errors, retries, memory notes). */
  text?: string;
  /** status body: 'error' | 'warning' | 'notice'; absent means neutral. */
  tone?: string;
  presentation?: string;
}

interface WireJournalItem {
  itemId?: string;
  revision?: number;
  observedAt?: number;
  body?: WireJournalBody;
}

interface WirePage {
  items?: WireJournalItem[];
  /** Host-projected work; rides the page on snapshot/reset. */
  working?: boolean;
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
  /** Host-projected work; rides the batch frame itself. */
  working?: boolean;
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
    const call: WireBlock = {
      type: 'tool-call', name: body.name, input: body.input, callId: body.callId,
      durationMs: body.durationMs, exitCode: body.exitCode, state: body.state
    };
    const calls = toMessageViews([{ id: id, role: 'assistant', blocks: [call], timestamp: timeMs }]);
    const output = body.output !== undefined ? body.output.head : undefined;
    if (calls.length > 0 && output !== undefined && output.length > 0) {
      calls[0].toolOutput = output;
    }
    if (calls.length > 0 && body.state === 'failed') {
      calls[0].toolFailed = true;
    }
    views.push(...calls);
    return views;
  }
  const line = new ChatMessageView();
  line.id = id;
  line.isTool = true;
  line.timeMs = timeMs;
  if (body.kind === 'diff') {
    line.role = 'tool-result';
    line.toolName = '改动';
    let label = body.path !== undefined ? body.path : '';
    if (body.paths !== undefined && body.paths.length > 1) {
      label = label + ' 等 ' + body.paths.length + ' 个文件';
    }
    line.toolSummary = label;
    line.isDiff = true;
    // The patch head is the first N bytes of a unified diff; +/- lines are enough to review it.
    if (body.patch !== undefined && body.patch.head !== undefined) {
      line.detail = body.patch.head;
      if (body.patch.truncated === true) {
        line.detail = line.detail + '\n… 改动较大，后面部分未下载';
      }
    }
  } else if (body.kind === 'approval') {
    // Approvals stay directly visible inline; never folded into a tool run.
    const title = body.title !== undefined && body.title.length > 0
      ? body.title : (body.name !== undefined ? body.name : '等待审批');
    line.role = 'system';
    line.isTool = false;
    line.tone = 'notice';
    line.text = '审批 · ' + title;
  } else if (body.kind === 'question') {
    const question = body.question !== undefined && body.question.length > 0 ? body.question : '等待回答';
    line.role = 'system';
    line.isTool = false;
    line.tone = 'notice';
    line.text = '提问 · ' + question;
  } else if (body.kind === 'status') {
    // Host explanations (errors, retries, memory notes). Dropping them leaves a send
    // that never answers with no reason on screen, which is the worst failure mode.
    const said = body.text !== undefined ? body.text.trim() : '';
    if (said.length === 0) {
      return views;
    }
    const note = new ChatMessageView();
    note.id = id;
    note.role = 'system';
    note.tone = body.tone !== undefined ? body.tone : '';
    // Item ids are URI-encoded on the wire: `orca:provider-retry%3Aclaude%3A2%3A7`.
    note.isRetry = id.indexOf('orca:provider-retry%3A') === 0 || id.indexOf('orca:provider-retry:') === 0;
    note.text = said;
    note.timeMs = timeMs;
    views.push(note);
    return views;
  } else {
    return views;
  }
  views.push(line);
  return views;
}

/** The pending approval's title, detail and answers; empty for every other body and once resolved. */
class PendingApproval {
  title: string = '';
  detail: string = '';
  options: ApprovalOption[] = [];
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
  const wire = body.options !== undefined ? body.options : [];
  for (let i = 0; i < wire.length; i++) {
    const option = wire[i];
    if (option.id === undefined || option.id.length === 0) {
      continue;
    }
    const target = new ApprovalOption();
    target.id = option.id;
    target.label = option.label !== undefined && option.label.length > 0 ? option.label : option.id;
    target.description = option.description !== undefined ? option.description : '';
    target.preview = option.preview !== undefined ? option.preview : '';
    target.intent = option.intent !== undefined ? option.intent : '';
    out.options.push(target);
  }
  return out;
}

function optionOf(wire: WireOption): ApprovalOption {
  const target = new ApprovalOption();
  target.id = wire.id !== undefined ? wire.id : '';
  target.label = wire.label !== undefined && wire.label.length > 0 ? wire.label : target.id;
  target.description = wire.description !== undefined ? wire.description : '';
  target.preview = wire.preview !== undefined ? wire.preview : '';
  target.intent = wire.intent !== undefined ? wire.intent : '';
  return target;
}

/** A single-question item has no question list; clients and host agree on this id. */
const SINGLE_QUESTION_ID: string = 'q1';

/** The pending question's asks; empty for every other body and once resolved. */
function pendingQuestionsOf(body: WireJournalBody | undefined): QuestionPrompt[] {
  const out: QuestionPrompt[] = [];
  if (body === undefined || body.kind !== 'question') {
    return out;
  }
  if (body.resolution === undefined || body.resolution.state !== 'pending') {
    return out;
  }
  const wire = body.questions;
  if (wire !== undefined && wire.length > 0) {
    for (let i = 0; i < wire.length; i++) {
      const prompt = questionOf(wire[i]);
      if (prompt.id.length > 0) {
        out.push(prompt);
      }
    }
    return out;
  }
  const single = new QuestionPrompt();
  single.question = body.question !== undefined ? body.question : '';
  single.id = body.freeTextQuestionId !== undefined && body.freeTextQuestionId.length > 0
    ? body.freeTextQuestionId : SINGLE_QUESTION_ID;
  const options = body.options !== undefined ? body.options : [];
  for (let i = 0; i < options.length; i++) {
    const option = optionOf(options[i]);
    if (option.id.length > 0) {
      single.options.push(option);
    }
  }
  single.freeTextId = body.freeTextQuestionId !== undefined ? body.freeTextQuestionId : '';
  if (body.freeTextInput !== undefined) {
    single.freePlaceholder = body.freeTextInput.placeholder !== undefined
      ? body.freeTextInput.placeholder : '';
    single.freeAllowEmpty = body.freeTextInput.allowEmpty === true;
  }
  out.push(single);
  return out;
}

function questionOf(wire: WireQuestion): QuestionPrompt {
  const prompt = new QuestionPrompt();
  prompt.id = wire.id !== undefined ? wire.id : '';
  prompt.header = wire.header !== undefined ? wire.header : '';
  prompt.question = wire.question !== undefined ? wire.question : '';
  prompt.multiSelect = wire.multiSelect === true;
  prompt.skippable = wire.skippable === true;
  prompt.freeTextId = wire.freeTextQuestionId !== undefined ? wire.freeTextQuestionId : '';
  if (wire.freeTextInput !== undefined) {
    prompt.freePlaceholder = wire.freeTextInput.placeholder !== undefined
      ? wire.freeTextInput.placeholder : '';
    prompt.freeAllowEmpty = wire.freeTextInput.allowEmpty === true;
  }
  const options = wire.options !== undefined ? wire.options : [];
  for (let i = 0; i < options.length; i++) {
    const option = optionOf(options[i]);
    if (option.id.length > 0) {
      prompt.options.push(option);
    }
  }
  return prompt;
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
  // `working` rides the page on snapshot/reset and the frame itself on batch; either way a
  // frame without it is an older host, so the caller keeps whatever it already had.
  const working = wire.page !== undefined && wire.page.working !== undefined
    ? wire.page.working : wire.working;
  if (working !== undefined) {
    event.working = working;
    event.hasWorking = true;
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
    entry.approvalOptions = pending.options;
    entry.questions = pendingQuestionsOf(source.body);
    entry.questionGrouped = source.body !== undefined && source.body.questions !== undefined;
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
    out.error = hostErrorText(err);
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
    const startedAt: number = Date.now();
    const budget: number = historyTimeoutMs(executionHost);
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
      hilog.info(DOMAIN, TAG, 'snapshot read %{public}s in %{public}d ms (budget %{public}d)',
        error.length === 0 ? 'ok' : 'failed: ' + error, Date.now() - startedAt, budget);
      resolve(out);
    };
    timer = setTimeout((): void => { finish('读取会话超时'); }, budget);
    try {
      streamId = client.subscribe('agentSession.subscribe', params, (envelope: RpcEnvelope): void => {
        if (!envelope.ok) {
          finish(envelope.error !== undefined ? hostText(envelope.error.code + ': ' + envelope.error.message) : '结构化会话不可用');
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
      finish(hostErrorText(err));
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
      failed.error = envelope.error !== undefined ? hostText(envelope.error.code + ': ' + envelope.error.message) : '会话流已断开';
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

class MutationEnvelope {
  sessionId: string = '';
  clientOperationId: string = '';
  expectedRuntimeFence: number = 0;
  payloadFingerprint: string = '';
}

class CancelFields {
}

class CancelParams {
  envelope: MutationEnvelope = new MutationEnvelope();
}

class RespondFields {
  itemId: string = '';
  expectedRevision: number = 0;
  optionId: string = '';
}

class RespondParams {
  envelope: MutationEnvelope = new MutationEnvelope();
  itemId: string = '';
  expectedRevision: number = 0;
  optionId: string = '';
}

interface MutationReply {
  ok?: boolean;
  replayed?: boolean;
  refusal?: Object;
  value?: Object;
}

function envelopeOf(sessionId: string, fence: number, method: string, fields: Object): MutationEnvelope {
  const envelope = new MutationEnvelope();
  envelope.sessionId = sessionId;
  envelope.clientOperationId = newOperationId();
  envelope.expectedRuntimeFence = fence;
  envelope.payloadFingerprint = payloadFingerprint(sessionId, method, fields);
  return envelope;
}

/** A refusal's own words, else the fallback; the host writes refusals for a person to read. */
function refusalText(refusal: Object | undefined, fallback: string): string {
  if (refusal === undefined) {
    return fallback;
  }
  const record = refusal as Record<string, Object>;
  const message = record['message'];
  return typeof message === 'string' && (message as string).length > 0 ? message as string : fallback;
}

/**
 * Stop what this conversation has in flight. `stopsWholeConversation` is the host's
 * agent-session.conversation-stop.v1: without it the host needs a turnId this client cannot see,
 * so the press is refused here instead of being sent as a no-op.
 */
export async function cancelSession(client: OrcaRpcClient, sessionId: string, fence: number,
  stopsWholeConversation: boolean, executionHost?: string): Promise<SendOutcome> {
  const outcome = new SendOutcome();
  if (!stopsWholeConversation) {
    outcome.message = '这台电脑的版本不支持从这里停止，请在电脑上操作';
    return outcome;
  }
  let usableFence: number = fence;
  if (usableFence <= 0) {
    try {
      usableFence = await readFence(client, sessionId, executionHost);
    } catch (err) {
      outcome.message = hostErrorText(err);
      return outcome;
    }
  }
  const params = new CancelParams();
  params.envelope = envelopeOf(sessionId, usableFence, 'agentSession.cancel', new CancelFields());
  try {
    const reply = await client.call<MutationReply>('agentSession.cancel', params, executionHost);
    if (reply.result.ok === true) {
      outcome.ok = true;
      hilog.info(DOMAIN, TAG, 'agentSession.cancel ok session=%{public}s', sessionId);
      return outcome;
    }
    outcome.message = refusalText(reply.result.refusal, '停止被拒绝');
    hilog.warn(DOMAIN, TAG, 'agentSession.cancel refused: %{public}s', outcome.message);
    return outcome;
  } catch (err) {
    // Never claim it did not run; the caller re-reads the transcript to find out.
    outcome.message = hostErrorText(err);
    hilog.error(DOMAIN, TAG, 'agentSession.cancel failed: %{public}s', outcome.message);
    return outcome;
  }
}

/** Host's strict answer entry: `other` must be absent, not empty (RespondToQuestionParams). */
class QuestionAnswerWire {
  questionId: string = '';
  optionIds: string[] = [];
  other?: string = undefined;
}

class QuestionFields {
  itemId: string = '';
  expectedRevision: number = 0;
  optionId?: string = undefined;
  answers?: QuestionAnswerWire[] = undefined;
}

class QuestionParams {
  envelope: MutationEnvelope = new MutationEnvelope();
  itemId: string = '';
  expectedRevision: number = 0;
  optionId?: string = undefined;
  answers?: QuestionAnswerWire[] = undefined;
}

/** Longest option id the host takes; an answer packed into one must fit it. */
const RESPONSE_OPTION_ID_MAX_LENGTH: number = 1024;
const GROUP_ANSWER_PREFIX: string = 'question-group:';

function wireAnswers(answers: QuestionAnswer[]): QuestionAnswerWire[] {
  const out: QuestionAnswerWire[] = [];
  for (let i = 0; i < answers.length; i++) {
    const wire = new QuestionAnswerWire();
    wire.questionId = answers[i].questionId;
    wire.optionIds = answers[i].optionIds.slice();
    if (answers[i].other.length > 0) {
      wire.other = answers[i].other;
    }
    out.push(wire);
  }
  return out;
}

/** Pack answers into one option id for hosts that predate `answers` (agent-session-question-answer.ts). */
function legacyOptionId(answers: QuestionAnswer[], grouped: boolean): string {
  if (grouped) {
    return GROUP_ANSWER_PREFIX + JSON.stringify(wireAnswers(answers)).split('%').join('%25');
  }
  if (answers.length !== 1) {
    return '';
  }
  const answer = answers[0];
  if (answer.optionIds.length > 0) {
    return answer.optionIds[0];
  }
  if (answer.other.length > 0) {
    return encodeURIComponent(answer.questionId) + ':' + encodeURIComponent(answer.other);
  }
  return '';
}

/**
 * Answer this chat's own agent's question. `answersSupported` is the host's
 * agent-session.question-answers.v1: without it the answers are packed into one option id,
 * which only works while it fits the host's 1024-character option ceiling.
 */
export async function respondToQuestion(client: OrcaRpcClient, sessionId: string, fence: number,
  itemId: string, expectedRevision: number, answers: QuestionAnswer[], grouped: boolean,
  answersSupported: boolean, executionHost?: string): Promise<SendOutcome> {
  const outcome = new SendOutcome();
  let usableFence: number = fence;
  if (usableFence <= 0) {
    try {
      usableFence = await readFence(client, sessionId, executionHost);
    } catch (err) {
      outcome.message = hostErrorText(err);
      return outcome;
    }
  }
  const packed = answersSupported ? '' : legacyOptionId(answers, grouped);
  if (!answersSupported && packed.length === 0) {
    outcome.message = '还有问题没有回答';
    return outcome;
  }
  const fields = new QuestionFields();
  fields.itemId = itemId;
  fields.expectedRevision = expectedRevision;
  if (answersSupported || packed.length > RESPONSE_OPTION_ID_MAX_LENGTH) {
    fields.answers = wireAnswers(answers);
  } else {
    fields.optionId = packed;
  }
  const params = new QuestionParams();
  params.envelope = envelopeOf(sessionId, usableFence, 'agentSession.respondTo:question', fields);
  params.itemId = fields.itemId;
  params.expectedRevision = fields.expectedRevision;
  if (fields.answers !== undefined) {
    params.answers = fields.answers;
  } else if (fields.optionId !== undefined) {
    params.optionId = fields.optionId;
  }
  try {
    const reply = await client.call<MutationReply>('agentSession.respondToQuestion', params, executionHost);
    if (reply.result.ok === true) {
      outcome.ok = true;
      hilog.info(DOMAIN, TAG, 'respondToQuestion ok item=%{public}s', itemId);
      return outcome;
    }
    outcome.message = refusalText(reply.result.refusal, '应答被拒绝');
    hilog.warn(DOMAIN, TAG, 'respondToQuestion refused: %{public}s', outcome.message);
    return outcome;
  } catch (err) {
    outcome.message = hostErrorText(err);
    hilog.error(DOMAIN, TAG, 'respondToQuestion failed: %{public}s', outcome.message);
    return outcome;
  }
}

/** Answer this chat's own agent; a stale `expectedRevision` is refused by the host, not retried here. */
export async function respondToApproval(client: OrcaRpcClient, sessionId: string, fence: number,
  itemId: string, expectedRevision: number, optionId: string,
  executionHost?: string): Promise<SendOutcome> {
  const outcome = new SendOutcome();
  let usableFence: number = fence;
  if (usableFence <= 0) {
    try {
      usableFence = await readFence(client, sessionId, executionHost);
    } catch (err) {
      outcome.message = hostErrorText(err);
      return outcome;
    }
  }
  const fields = new RespondFields();
  fields.itemId = itemId;
  fields.expectedRevision = expectedRevision;
  fields.optionId = optionId;
  const params = new RespondParams();
  params.envelope = envelopeOf(sessionId, usableFence, 'agentSession.respondTo:approval', fields);
  params.itemId = fields.itemId;
  params.expectedRevision = fields.expectedRevision;
  params.optionId = fields.optionId;
  try {
    const reply = await client.call<MutationReply>('agentSession.respondToApproval', params, executionHost);
    if (reply.result.ok === true) {
      outcome.ok = true;
      hilog.info(DOMAIN, TAG, 'respondToApproval ok item=%{public}s option=%{public}s', itemId, optionId);
      return outcome;
    }
    outcome.message = refusalText(reply.result.refusal, '应答被拒绝');
    hilog.warn(DOMAIN, TAG, 'respondToApproval refused: %{public}s', outcome.message);
    return outcome;
  } catch (err) {
    outcome.message = hostErrorText(err);
    hilog.error(DOMAIN, TAG, 'respondToApproval failed: %{public}s', outcome.message);
    return outcome;
  }
}
