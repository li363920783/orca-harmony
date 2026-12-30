import { hilog } from '@kit.PerformanceAnalysisKit';
import { sha256 } from '../core/sha256';
import { utf8Encode } from '../core/bytes';
import { OrcaRpcClient, RpcEnvelope } from '../protocol/rpc';
import { hostErrorText } from './hostErrors';
import { flattenLine, toolCommandSummary } from './androidLayout';

// Callers: ChatPage (to be extended). Wire shapes follow native-chat mobile sources:
// nativeChat.readSession -> {messages:[{id,role,timestamp,blocks[{type,text,name,input,output}]}],hasMore,beforeOffset}
// nativeChat.subscribe frames -> {type:'snapshot'|'replacement'|'appended'|'end'|'error',messages,hasMore,pending}
// agentSession.subscribe snapshot -> {type:'snapshot',fence}
// agentSession.send -> {envelope:{sessionId,clientOperationId,expectedRuntimeFence,payloadFingerprint},body:{kind,role,blocks}}

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const MAX_TOOL_SUMMARY: number = 160;
const FENCE_TIMEOUT_MS: number = 6000;
/** `agentSession.send#delivery`: queue the message as a follow-up if a turn is active. */
export const QUEUE_IF_ACTIVE_DELIVERY: string = 'queue-if-active';

export class ChatMessageView {
  id: string = '';
  role: string = '';
  text: string = '';
  toolName: string = '';
  toolSummary: string = '';
  isTool: boolean = false;
  timeMs: number = 0;
  /** Host status rows only: 'error' | 'warning' | 'notice' (journal status body `tone`). */
  tone: string = '';
  /** Display-only: a provider-retry row; only the newest of a run is drawn (host parity). */
  isRetry: boolean = false;
  /** Display-only: reasoning duration derived from the next timed row, 0 when unknown. */
  thinkMs: number = 0;
  /** Display-only: members of a collapsed consecutive tool run; empty on ordinary rows. */
  groupMembers: ChatMessageView[] = [];
  /** Display-only: the collapsed run's one-line summary. */
  groupLabel: string = '';
  /** Host image paths from sent image-ref blocks; mapped to phone previews by ChatPage. */
  imagePaths: string[] = [];
  /** Display-only: local URIs for those images, resolved by ChatPage from sent previews. */
  images: string[] = [];
  /** Display-only: the full text behind an expandable card (diff patch or tool output). */
  detail: string = '';
  /** Display-only: detail is a unified diff, drawn with additions/deletions coloured. */
  isDiff: boolean = false;
  /** Full tool output attached to its call; only drawn when the row is expanded. */
  toolOutput: string = '';
  /** Settled tool call failed (error result or journal state=failed). */
  toolFailed: boolean = false;
  /** Tool call timing from the host wire (journal/native-chat metadata); 0 when unknown. */
  durationMs: number = 0;
  /** Process exit code when the host reported one; only non-zero draws in the collapsed row. */
  exitCode: number = 0;
  hasExitCode: boolean = false;
  /** Tool call id used to pair a call with its result across messages. */
  callId: string = '';
}

export class ChatFrame {
  type: string = '';
  messages: ChatMessageView[] = [];
  hasMore: boolean = false;
  pending: boolean = false;
  error: string = '';
}

export interface WireBlock {
  type?: string;
  text?: string;
  name?: string;
  input?: Object;
  output?: string;
  isError?: boolean;
  /** image-ref blocks carry a host path (or an inline url on peers that render it). */
  path?: string;
  url?: string;
  callId?: string;
  durationMs?: number;
  duration_ms?: number;
  exitCode?: number;
  state?: string;
}

export interface WireMessage {
  id?: string;
  role?: string;
  timestamp?: number | null;
  blocks?: WireBlock[];
}

interface WireFrame {
  type?: string;
  messages?: WireMessage[];
  hasMore?: boolean;
  pending?: boolean;
  message?: string;
}

interface WireSnapshot {
  fence?: number;
}

class ChatSubscribeParams {
  agent: string = '';
  sessionId: string = '';
  limit: number = 80;
  subscriptionId: string = '';
  transcriptPath: string | undefined = undefined;
}

class ChatCapabilities {
  transcriptPending: number = 1;
  transcriptSourceOrder: number = 1;
}

class ChatSubscribeWithCaps extends ChatSubscribeParams {
  capabilities: ChatCapabilities = new ChatCapabilities();
}

class ChatUnsubscribeParams {
  subscriptionId: string = '';
}

class SessionSubscribeParams {
  sessionId: string = '';
}

class SessionUnsubscribeParams {
  sessionId: string = '';
  subscriptionId: string = '';
}

/** The host validates blocks strictly, so text and image-ref carry only their own fields. */
class SendBodyBlock {
  type: string = 'text';

  constructor(type: string) {
    this.type = type;
  }
}

class SendTextBlock extends SendBodyBlock {
  text: string = '';

  constructor(text: string) {
    super('text');
    this.text = text;
  }
}

class SendImageRefBlock extends SendBodyBlock {
  /** The host path returned by clipboard image upload. */
  path: string = '';

  constructor(path: string) {
    super('image-ref');
    this.path = path;
  }
}

class SendBody {
  kind: string = 'message';
  role: string = 'user';
  blocks: SendBodyBlock[] = [];
}

class SendEnvelope {
  sessionId: string = '';
  clientOperationId: string = '';
  expectedRuntimeFence: number = 0;
  payloadFingerprint: string = '';
}

class SendParams {
  envelope: SendEnvelope = new SendEnvelope();
  selection: SelectionPayload | undefined = undefined;
  /** `queue-if-active`: deliver as a follow-up when a turn is already running. */
  delivery: string | undefined = undefined;
  body: SendBody = new SendBody();
}

class FingerprintInput {
  method: string = 'agentSession.send';
  sessionId: string = '';
  fields: Object = {};
}

class SendFields {
  body: SendBody = new SendBody();
  selection: SelectionPayload | undefined = undefined;
  delivery: string | undefined = undefined;
}

/** Android holds a structured model pick and sends it with the next message (`agentSession.send#selection`). */
class SelectionPayload {
  model: string = '';
}

interface SendReply {
  ok?: boolean;
  refusal?: Object;
  cursor?: Object;
}

export class SendOutcome {
  ok: boolean = false;
  message: string = '';
}

/** One row per message; tool blocks become their own compact row instead of drowning the prose. */
export function toMessageViews(rows: WireMessage[]): ChatMessageView[] {
  const out: ChatMessageView[] = [];
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    const blocks = row.blocks !== undefined ? row.blocks : [];
    let prose: string = '';
    const imagePaths: string[] = [];
    for (let j = 0; j < blocks.length; j++) {
      const block = blocks[j];
      if (block.type === 'text' && block.text !== undefined && block.text !== null && block.text.length > 0) {
        prose += (prose.length > 0 ? '\n' : '') + block.text;
      } else if (block.type === 'image-ref') {
        const path = block.path !== undefined && block.path !== null ? block.path : '';
        if (path.length > 0) {
          imagePaths.push(path);
        }
      }
    }
    if (prose.length > 0 || imagePaths.length > 0) {
      const view = new ChatMessageView();
      view.id = row.id !== undefined ? row.id : 'm' + i;
      view.role = row.role !== undefined ? row.role : 'unknown';
      view.text = prose;
      view.imagePaths = imagePaths;
      view.timeMs = row.timestamp !== undefined && row.timestamp !== null ? row.timestamp : 0;
      out.push(view);
    }
    for (let j = 0; j < blocks.length; j++) {
      const block = blocks[j];
      if (block.type === 'tool-call') {
        const call = new ChatMessageView();
        call.id = (row.id !== undefined ? row.id : 'm' + i) + '-call-' + j;
        call.role = 'tool-call';
        call.isTool = true;
        call.toolName = block.name !== undefined ? block.name : 'tool';
        call.detail = fullInput(block.input);
        call.toolSummary = summarizeInput(block.input);
        call.timeMs = row.timestamp !== undefined && row.timestamp !== null ? row.timestamp : 0;
        call.callId = block.callId !== undefined ? block.callId : '';
        call.durationMs = metadataDuration(block);
        if (block.exitCode !== undefined) {
          call.exitCode = block.exitCode;
          call.hasExitCode = true;
        }
        if (block.state === 'failed') {
          call.toolFailed = true;
        }
        if (block.state === 'failed' && call.role === 'tool-call') {
          call.role = 'tool-call';
        }
        out.push(call);
      } else if (block.type === 'tool-result') {
        const result = new ChatMessageView();
        result.id = (row.id !== undefined ? row.id : 'm' + i) + '-result-' + j;
        result.role = block.isError === true ? 'tool-error' : 'tool-result';
        result.isTool = true;
        result.toolName = block.isError === true ? '错误结果' : '结果';
        const output = block.output !== undefined ? block.output : '';
        result.toolSummary = truncate(output);
        result.detail = output;
        result.toolOutput = output;
        result.callId = block.callId !== undefined ? block.callId : '';
        result.durationMs = metadataDuration(block);
        if (block.exitCode !== undefined) {
          result.exitCode = block.exitCode;
          result.hasExitCode = true;
        }
        result.timeMs = row.timestamp !== undefined && row.timestamp !== null ? row.timestamp : 0;
        out.push(result);
      }
    }
  }
  return out;
}

/** Collapsed-row target: command / path / query, never the whole JSON blob when avoidable. */
function summarizeInput(input: Object | undefined): string {
  const full = fullInput(input);
  const target = toolCommandSummary(full);
  return target.length > 0 ? truncate(target) : truncate(full);
}

function metadataDuration(block: WireBlock): number {
  if (block.durationMs !== undefined && block.durationMs !== null && block.durationMs > 0) {
    return block.durationMs;
  }
  if (block.duration_ms !== undefined && block.duration_ms !== null && block.duration_ms > 0) {
    return block.duration_ms;
  }
  return 0;
}

/** Untruncated input for the expanded row body; the one-line summary stays clipped. */
function fullInput(input: Object | undefined): string {
  if (input === undefined) {
    return '';
  }
  try {
    return JSON.stringify(input);
  } catch (err) {
    return '';
  }
}

function truncate(value: string): string {
  const flat = value.replace(/\s+/g, ' ').trim();
  return flat.length > MAX_TOOL_SUMMARY ? flat.substring(0, MAX_TOOL_SUMMARY) + '…' : flat;
}

function parseFrame(envelope: RpcEnvelope): ChatFrame {
  const frame = new ChatFrame();
  if (!envelope.ok) {
    frame.type = 'error';
    frame.error = envelope.error !== undefined ? envelope.error.message : '会话流已断开';
    return frame;
  }
  const wire = envelope.result as WireFrame;
  frame.type = wire !== undefined && wire.type !== undefined ? wire.type : '';
  if (wire !== undefined && wire.messages !== undefined) {
    frame.messages = toMessageViews(wire.messages);
  }
  if (wire !== undefined) {
    frame.hasMore = wire.hasMore === true;
    frame.pending = wire.pending === true;
    if (wire.type === 'error') {
      frame.error = wire.message !== undefined ? wire.message : '会话流错误';
    }
  }
  return frame;
}

/** Live transcript tail; the caller unsubscribes on leave. */
export function subscribeNativeChat(client: OrcaRpcClient, agent: string, sessionId: string,
  transcriptPath: string, subscriptionId: string,
  onFrame: (frame: ChatFrame) => void, executionHost?: string): string {
  const params = new ChatSubscribeWithCaps();
  params.agent = agent;
  params.sessionId = sessionId;
  params.subscriptionId = subscriptionId;
  if (transcriptPath.length > 0) {
    params.transcriptPath = transcriptPath;
  }
  return client.subscribe('nativeChat.subscribe', params, (envelope: RpcEnvelope): void => {
    const frame = parseFrame(envelope);
    if (frame.type.length === 0 && frame.messages.length === 0) {
      return;
    }
    onFrame(frame);
  }, executionHost);
}

export function unsubscribeNativeChat(client: OrcaRpcClient, subscriptionId: string,
  executionHost?: string): void {
  client.unsubscribeStream(subscriptionId);
  const params = new ChatUnsubscribeParams();
  params.subscriptionId = subscriptionId;
  client.call<Object>('nativeChat.unsubscribe', params, executionHost).then((): void => {}, (): void => {});
}

/** The send envelope is fenced: read the current lease fence from a status subscription first. */
export function readFence(client: OrcaRpcClient, sessionId: string, executionHost?: string): Promise<number> {
  return new Promise<number>((resolve: (fence: number) => void, reject: (error: Error) => void) => {
    const params = new SessionSubscribeParams();
    params.sessionId = sessionId;
    let settled: boolean = false;
    let streamId: string = '';
    let timer: number = -1;
    const dropSubscription = (): void => {
      if (streamId.length === 0) {
        return;
      }
      const closing = streamId;
      client.unsubscribeStream(closing);
      const out = new SessionUnsubscribeParams();
      out.sessionId = sessionId;
      out.subscriptionId = closing;
      client.call<Object>('agentSession.unsubscribe', out, executionHost).then((): void => {}, (): void => {});
      streamId = '';
    };
    const finish = (fence: number, error: Error | null): void => {
      if (settled) {
        return;
      }
      settled = true;
      if (timer >= 0) {
        clearTimeout(timer);
        timer = -1;
      }
      dropSubscription();
      if (error !== null) {
        reject(error);
      } else {
        resolve(fence);
      }
    };
    timer = setTimeout((): void => {
      finish(0, new Error('读取会话 fence 超时'));
    }, FENCE_TIMEOUT_MS);
    streamId = client.subscribe('agentSession.subscribe', params, (envelope: RpcEnvelope): void => {
      if (!envelope.ok) {
        finish(0, new Error(envelope.error !== undefined ? envelope.error.message : '结构化会话不可用'));
        return;
      }
      const frame = envelope.result as WireFrame;
      if (frame.type === 'snapshot' || frame.type === 'reset') {
        const snapshot = envelope.result as WireSnapshot;
        const fence = snapshot.fence;
        if (fence === undefined) {
          finish(0, new Error('快照未携带 fence'));
          return;
        }
        finish(fence, null);
      } else if (frame.type === 'end') {
        finish(0, new Error('结构化会话流已结束'));
      } else if (frame.type === 'error') {
        finish(0, new Error(frame.message !== undefined ? frame.message : '结构化会话不可用'));
      }
    }, executionHost);
  });
}

/** Recursive key-sorted JSON, matching the host's payload fingerprint input. */
function canonicalize(value: Object | null): string {
  if (value === null) {
    return 'null';
  }
  if (typeof value === 'string') {
    return JSON.stringify(value as string);
  }
  if (typeof value === 'number') {
    return (value as number).toString();
  }
  if (typeof value === 'boolean') {
    return (value as boolean) ? 'true' : 'false';
  }
  if (Array.isArray(value)) {
    const items = value as Object[];
    let out: string = '[';
    for (let i = 0; i < items.length; i++) {
      out += (i > 0 ? ',' : '') + canonicalize(items[i]);
    }
    return out + ']';
  }
  const record = value as Record<string, Object>;
  const all = Object.keys(record);
  const keys: string[] = [];
  for (let i = 0; i < all.length; i++) {
    if (record[all[i]] !== undefined) {
      keys.push(all[i]);
    }
  }
  keys.sort();
  let out: string = '{';
  for (let i = 0; i < keys.length; i++) {
    out += (i > 0 ? ',' : '') + JSON.stringify(keys[i]) + ':' + canonicalize(record[keys[i]]);
  }
  return out + '}';
}

/** Any structured mutation's digest: sha256 over key-sorted {method, sessionId, fields}. */
export function payloadFingerprint(sessionId: string, method: string, fields: Object): string {
  const input = new FingerprintInput();
  input.sessionId = sessionId;
  input.method = method;
  input.fields = fields;
  const digest = sha256(utf8Encode(canonicalize(input as Object)));
  let hex: string = '';
  for (let i = 0; i < digest.length; i++) {
    const byte = digest[i];
    hex += byte < 16 ? '0' + byte.toString(16) : byte.toString(16);
  }
  return hex;
}

function fingerprint(sessionId: string, body: SendBody, selectionModel: string,
  delivery: string): string {
  const fields = new SendFields();
  fields.body = body;
  if (selectionModel.length > 0) {
    const selection = new SelectionPayload();
    selection.model = selectionModel;
    fields.selection = selection;
  }
  if (delivery.length > 0) {
    fields.delivery = delivery;
  }
  return payloadFingerprint(sessionId, 'agentSession.send', fields);
}

/** Host format: /^(\d{13})-[0-9a-f]{32}$/ (agent-session-host-authority.ts); anything else is
 *  refused as agent_session_operation_invalid / operationIdInvalid before the send even runs. */
export function newOperationId(): string {
  let suffix: string = '';
  for (let i = 0; i < 4; i++) {
    let part = Math.floor(Math.random() * 0xffffffff).toString(16);
    while (part.length < 8) {
      part = '0' + part;
    }
    suffix += part;
  }
  return Date.now().toString() + '-' + suffix;
}

/** Continue the session: reuse the read path's snapshot fence, else read one before the mutation. */
export async function sendAgentMessage(client: OrcaRpcClient, sessionId: string,
  text: string, cachedFence: number = 0, executionHost?: string,
  selectionModel: string = '', imagePaths: string[] = [],
  delivery: string = ''): Promise<SendOutcome> {
  const outcome = new SendOutcome();
  let fence: number = cachedFence;
  if (fence <= 0) {
    try {
      fence = await readFence(client, sessionId, executionHost);
    } catch (err) {
      outcome.message = hostErrorText(err);
      hilog.error(DOMAIN, TAG, 'agentSession.send: fence unavailable: %{public}s', outcome.message);
      return outcome;
    }
  }
  const body = new SendBody();
  const trimmed = text.trimEnd();
  // Android's structuredAgentSessionSendBody: text first, then image-ref blocks; image-only sends omit text.
  if (trimmed.trim().length > 0) {
    body.blocks.push(new SendTextBlock(trimmed));
  }
  for (let i = 0; i < imagePaths.length; i++) {
    if (imagePaths[i].length > 0) {
      body.blocks.push(new SendImageRefBlock(imagePaths[i]));
    }
  }
  if (body.blocks.length === 0) {
    body.blocks.push(new SendTextBlock(''));
  }
  const params = new SendParams();
  params.envelope.sessionId = sessionId;
  params.envelope.clientOperationId = newOperationId();
  params.envelope.expectedRuntimeFence = fence;
  params.envelope.payloadFingerprint = fingerprint(sessionId, body, selectionModel, delivery);
  if (selectionModel.length > 0) {
    const selection = new SelectionPayload();
    selection.model = selectionModel;
    params.selection = selection;
  }
  if (delivery.length > 0) {
    params.delivery = delivery;
  }
  params.body = body;
  try {
    const reply = await client.call<SendReply>('agentSession.send', params, executionHost);
    if (reply.result.ok === false) {
      const refusal = reply.result.refusal;
      let message: string = '发送被拒绝';
      if (refusal !== undefined) {
        const text2 = (refusal as Record<string, Object>)['message'];
        if (typeof text2 === 'string') {
          message = text2 as string;
        }
      }
      outcome.message = message;
      hilog.warn(DOMAIN, TAG, 'agentSession.send refused: %{public}s', message);
      return outcome;
    }
    outcome.ok = true;
    hilog.info(DOMAIN, TAG, 'agentSession.send ok session=%{public}s fence=%{public}d delivery=%{public}s',
      sessionId, fence, delivery);
    return outcome;
  } catch (err) {
    outcome.message = hostErrorText(err);
    hilog.error(DOMAIN, TAG, 'agentSession.send failed: %{public}s', outcome.message);
    return outcome;
  }
}

// ---- composer: model catalog, structured model switch, slash commands ----

export class ModelChoice {
  id: string = '';
  label: string = '';
  isDefault: boolean = false;
}

export class ModelOptions {
  /** The running session's model; empty when the host has no live model report. */
  currentId: string = '';
  models: ModelChoice[] = [];
  /** Host verified this session takes image attachments; absent on older hosts. */
  acceptsImages: boolean = false;
}

export class SlashCommand {
  name: string = '';
  kind: string = 'command';
  description: string = '';
  argumentHint: string = '';
}

class SessionOnlyParams {
  sessionId: string = '';
}

class ModelCatalogParams {
  agent: string = '';
  worktree: string = '';
}

interface ModelSource {
  id?: string;
  label?: string;
  description?: string;
  isDefault?: boolean;
}

interface OptionsReply {
  current?: { model?: string; reportedModel?: string };
  models?: ModelSource[];
  acceptsImages?: boolean;
}

class SetOptionParams {
  envelope: SendEnvelope = new SendEnvelope();
  key: string = '';
  value: string = '';
}

class SetOptionFields {
  key: string = '';
  value: string = '';
}

interface CommandSource {
  name?: string;
  kind?: string;
  description?: string;
  argumentHint?: string;
}

interface CommandsReply {
  commands?: CommandSource[];
  commandsPending?: boolean;
}

class PreferencePick {
  modelId: string = '';
  optionId: string = 'model';
  value: string = '';
}

class PreferenceMutation {
  type: string = 'apply-picks';
  agent: string = '';
  picks: PreferencePick[] = [];
  sessionId: string = '';
}

export class CommandList {
  commands: SlashCommand[] = [];
  pending: boolean = false;
}

function toChoices(rows: ModelSource[] | undefined): ModelChoice[] {
  const out: ModelChoice[] = [];
  const list = rows !== undefined ? rows : [];
  for (let i = 0; i < list.length; i++) {
    const row = list[i];
    const id = row.id !== undefined && row.id !== null ? row.id : '';
    if (id.length === 0) {
      continue;
    }
    const choice = new ModelChoice();
    choice.id = id;
    choice.label = row.label !== undefined && row.label !== null && row.label.length > 0
      ? row.label : id;
    choice.isDefault = row.isDefault === true;
    out.push(choice);
  }
  return out;
}

/** `agentSession.options`: the structured chat's live model and its picker catalog. */
export async function readModelOptions(client: OrcaRpcClient, sessionId: string,
  executionHost?: string): Promise<ModelOptions> {
  const params = new SessionOnlyParams();
  params.sessionId = sessionId;
  const reply = await client.call<OptionsReply>('agentSession.options', params, executionHost);
  const options = new ModelOptions();
  const current = reply.result.current;
  if (current !== undefined && current !== null) {
    if (current.model !== undefined && current.model !== null && current.model.length > 0) {
      options.currentId = current.model;
    } else if (current.reportedModel !== undefined && current.reportedModel !== null) {
      options.currentId = current.reportedModel;
    }
  }
  options.models = toChoices(reply.result.models);
  options.acceptsImages = reply.result.acceptsImages === true;
  return options;
}

/** `agentSession.modelCatalog`: a host's models without a live session (native-chat tabs). */
export async function readModelCatalog(client: OrcaRpcClient, agent: string, worktreeId: string,
  executionHost?: string): Promise<ModelChoice[]> {
  const params = new ModelCatalogParams();
  params.agent = agent;
  params.worktree = 'id:' + worktreeId;
  const reply = await client.call<OptionsReply>('agentSession.modelCatalog', params, executionHost);
  return toChoices(reply.result.models);
}

/** Per-session provider commands; older hosts answer method_not_found, callers keep an empty menu. */
export async function readSlashCommands(client: OrcaRpcClient, sessionId: string,
  executionHost?: string): Promise<CommandList> {
  const params = new SessionOnlyParams();
  params.sessionId = sessionId;
  const reply = await client.call<CommandsReply>('agentSession.commands', params, executionHost);
  const out = new CommandList();
  out.pending = reply.result.commandsPending === true;
  const rows = reply.result.commands !== undefined ? reply.result.commands : [];
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    const name = row.name !== undefined && row.name !== null ? row.name : '';
    if (name.length === 0) {
      continue;
    }
    const command = new SlashCommand();
    command.name = name;
    command.kind = row.kind !== undefined && row.kind !== null ? row.kind : 'command';
    command.description = row.description !== undefined && row.description !== null
      ? row.description : '';
    command.argumentHint = row.argumentHint !== undefined && row.argumentHint !== null
      ? row.argumentHint : '';
    out.commands.push(command);
  }
  return out;
}

/** Switch a structured chat's model now: `agentSession.setOption {key:'model', value}`. */
export async function setSessionModel(client: OrcaRpcClient, sessionId: string, fence: number,
  modelId: string, executionHost?: string): Promise<SendOutcome> {
  const outcome = new SendOutcome();
  const params = new SetOptionParams();
  params.envelope.sessionId = sessionId;
  params.envelope.clientOperationId = newOperationId();
  params.envelope.expectedRuntimeFence = fence;
  const fields = new SetOptionFields();
  fields.key = 'model';
  fields.value = modelId;
  params.envelope.payloadFingerprint = payloadFingerprint(sessionId, 'agentSession.setOption', fields);
  params.key = fields.key;
  params.value = fields.value;
  try {
    await client.call<Object>('agentSession.setOption', params, executionHost);
    outcome.ok = true;
    hilog.info(DOMAIN, TAG, 'agentSession.setOption model=%{public}s ok', modelId);
  } catch (err) {
    outcome.message = hostErrorText(err);
    hilog.warn(DOMAIN, TAG, 'agentSession.setOption failed: %{public}s', outcome.message);
  }
  return outcome;
}

/** Save a pick as the agent's launch default, as Android's session-option persistence does. */
export async function saveModelPreference(client: OrcaRpcClient, agent: string, sessionId: string,
  modelId: string, executionHost?: string): Promise<SendOutcome> {
  const outcome = new SendOutcome();
  const params = new PreferenceMutation();
  params.agent = agent;
  params.sessionId = sessionId;
  const pick = new PreferencePick();
  pick.modelId = modelId;
  pick.value = modelId;
  params.picks.push(pick);
  try {
    await client.call<Object>('settings.mutateNativeChatSessionOptions', params, executionHost);
    outcome.ok = true;
  } catch (err) {
    outcome.message = hostErrorText(err);
    hilog.warn(DOMAIN, TAG, 'mutateNativeChatSessionOptions failed: %{public}s', outcome.message);
  }
  return outcome;
}