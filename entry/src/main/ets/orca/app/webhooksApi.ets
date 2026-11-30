/**
 * The bot's webhooks (`webhooks.*`): the hooks its automations expose, one hook's recent calls, and
 * the owner's actions on it — reveal the key-bearing URL, send a sample, pause, rotate, sign, delete.
 * Same host resolution as `botApi`.
 */
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient } from '../protocol/rpc';

class BotRpc {
  client: OrcaRpcClient | undefined = undefined;
  executionHost: string | undefined = undefined;
}

function resolveRpc(service: ConnectionService, hostId: string): BotRpc {
  const rpc = new BotRpc();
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

async function botCall<T>(service: ConnectionService, hostId: string,
  method: string, params?: Object): Promise<T> {
  const rpc = resolveRpc(service, hostId);
  const client = rpc.client;
  if (client === undefined) {
    throw new Error('未连接到电脑');
  }
  const reply = await client.call<T>(method, params, rpc.executionHost);
  return reply.result;
}

function textOf(value: string | null | undefined): string {
  return value !== undefined && value !== null ? value : '';
}

function numOf(value: number | null | undefined): number {
  return value !== undefined && value !== null ? value : 0;
}

function boolOf(value: boolean | null | undefined): boolean {
  return value === true;
}

// ---- wire shapes (only the fields read below) ----

interface WhereSource {
  path?: string;
  op?: string;
  values?: string[];
}

interface FiltersSource {
  where?: WhereSource[];
  textContains?: string;
  pick?: string[];
  subject?: string;
}

interface ResultsPlaceSource {
  channel?: string;
  linearIssue?: string;
  label?: string;
}

interface LastCallSource {
  at?: number;
  state?: string;
  signatureValid?: boolean;
}

interface WebhookSummarySource {
  hookId?: string;
  botId?: string;
  automationId?: string;
  state?: string;
  url?: string;
  adapter?: string | null;
  lastCall?: LastCallSource | null;
  host?: string;
  automationName?: string;
  deletesAutomation?: boolean;
  resultsTo?: string | ResultsPlaceSource;
  filters?: FiltersSource;
  pendingCalls?: number;
  keyGeneration?: number;
  previousKeyExpiresAt?: number | null;
}

interface HooksReplySource {
  hooks?: WebhookSummarySource[];
}

interface CallRowSource {
  kind?: string;
  callId?: string;
  receivedAt?: number;
  state?: string;
  sample?: boolean;
  runNumber?: number;
  reason?: string;
  minute?: number;
  count?: number;
}

interface CallsReplySource {
  calls?: CallRowSource[];
}

interface RevealReplySource {
  key?: string;
  url?: string;
}

interface RotateReplySource {
  cancelledCalls?: number;
}

interface SecretReplySource {
  secret?: string;
}

// ---- what the pages show ----

/** `webhooks.list` / `webhooks.card`. Nothing here is secret: the key lives in `reveal`. */
export class WebhookSummary {
  hookId: string = '';
  botId: string = '';
  automationId: string = '';
  /** pending | live | paused | orphaned */
  state: string = '';
  /** Without the key; the masked line the detail page shows. */
  url: string = '';
  /** standard | github | sentry | linear | pagerduty | stripe; empty while the hook is key-only. */
  adapter: string = '';
  lastCallAt: number = 0;
  lastCallState: string = '';
  lastCallSignatureValid: boolean = true;
  /** online | offline */
  host: string = '';
  automationName: string = '';
  deletesAutomation: boolean = false;
  /** chat | thread | none | the channel / Linear issue a result posts to. */
  resultsTo: string = '';
  where: WebhookWhere[] = [];
  textContains: string = '';
  pick: string[] = [];
  subject: string = '';
  pendingCalls: number = 0;
  keyGeneration: number = 0;
  previousKeyExpiresAt: number = 0;
}

export class WebhookWhere {
  path: string = '';
  op: string = '';
  values: string[] = [];
}

/** One Recent-calls line: a call, or a minute's refused / over-budget / duplicate requests. */
export class WebhookCall {
  /** call | refused | over_budget | duplicate */
  kind: string = 'call';
  callId: string = '';
  receivedAt: number = 0;
  state: string = '';
  isSample: boolean = false;
  runNumber: number = 0;
  reason: string = '';
  minute: number = 0;
  count: number = 0;

  key(): string {
    return this.kind === 'call' ? this.callId : this.kind + ':' + this.minute;
  }
}

function resultsToText(value: string | ResultsPlaceSource | undefined): string {
  if (value === undefined || value === null) {
    return '';
  }
  if (typeof value === 'string') {
    return value;
  }
  if (textOf(value.label).length > 0) {
    return textOf(value.label);
  }
  return textOf(value.channel).length > 0 ? textOf(value.channel) : textOf(value.linearIssue);
}

function parseHook(source: WebhookSummarySource): WebhookSummary {
  const hook = new WebhookSummary();
  hook.hookId = textOf(source.hookId);
  hook.botId = textOf(source.botId);
  hook.automationId = textOf(source.automationId);
  hook.state = textOf(source.state);
  hook.url = textOf(source.url);
  hook.adapter = textOf(source.adapter);
  hook.host = textOf(source.host);
  hook.automationName = textOf(source.automationName);
  hook.deletesAutomation = boolOf(source.deletesAutomation);
  hook.resultsTo = resultsToText(source.resultsTo);
  hook.pendingCalls = numOf(source.pendingCalls);
  hook.keyGeneration = numOf(source.keyGeneration);
  hook.previousKeyExpiresAt = numOf(source.previousKeyExpiresAt);
  const lastCall = source.lastCall;
  if (lastCall !== undefined && lastCall !== null) {
    hook.lastCallAt = numOf(lastCall.at);
    hook.lastCallState = textOf(lastCall.state);
    hook.lastCallSignatureValid = lastCall.signatureValid !== false;
  }
  const filters = source.filters;
  if (filters !== undefined && filters !== null) {
    hook.textContains = textOf(filters.textContains);
    hook.subject = textOf(filters.subject);
    const pick = filters.pick;
    hook.pick = pick !== undefined && pick !== null ? pick : [];
    const where = filters.where !== undefined && filters.where !== null ? filters.where : [];
    for (let i = 0; i < where.length; i++) {
      const row = new WebhookWhere();
      row.path = textOf(where[i].path);
      row.op = textOf(where[i].op);
      const values = where[i].values;
      row.values = values !== undefined && values !== null ? values : [];
      hook.where.push(row);
    }
  }
  return hook;
}

function parseCall(source: CallRowSource): WebhookCall {
  const call = new WebhookCall();
  call.kind = textOf(source.kind);
  call.isSample = boolOf(source.sample);
  if (call.kind === 'call') {
    call.callId = textOf(source.callId);
    call.receivedAt = numOf(source.receivedAt);
    call.state = textOf(source.state);
    call.runNumber = numOf(source.runNumber);
    call.reason = textOf(source.reason);
  } else {
    call.minute = numOf(source.minute);
    call.count = numOf(source.count);
  }
  return call;
}

// ---- requests ----

class HookRequest {
  hookId: string = '';
}

class HooksListRequest {
  botId: string = '';
}

class PauseRequest {
  hookId: string = '';
  paused: boolean = false;
}

class OnceRequest {
  hookId: string = '';
  operationId: string = '';
}

class RotateRequest {
  hookId: string = '';
  operationId: string = '';
  stopNow: boolean = false;
}

class SecretRequest {
  hookId: string = '';
  operationId: string = '';
  adapter: string = 'standard';
  secret: string = '';
  generate: boolean = false;
}

// ---- calls ----

/** The bot's hooks, for the Webhooks row and page. */
export async function listWebhooks(service: ConnectionService, hostId: string,
  botId: string): Promise<WebhookSummary[]> {
  const params = new HooksListRequest();
  params.botId = botId;
  const reply = await botCall<HooksReplySource>(service, hostId, 'webhooks.list', params);
  const out: WebhookSummary[] = [];
  const hooks = reply.hooks !== undefined && reply.hooks !== null ? reply.hooks : [];
  for (let i = 0; i < hooks.length; i++) {
    out.push(parseHook(hooks[i]));
  }
  return out;
}

/** The hook's recent calls, newest first. */
export async function readWebhookCalls(service: ConnectionService, hostId: string,
  hookId: string): Promise<WebhookCall[]> {
  const params = new HookRequest();
  params.hookId = hookId;
  const reply = await botCall<CallsReplySource>(service, hostId, 'webhooks.calls', params);
  const out: WebhookCall[] = [];
  const calls = reply.calls !== undefined && reply.calls !== null ? reply.calls : [];
  for (let i = 0; i < calls.length; i++) {
    out.push(parseCall(calls[i]));
  }
  return out;
}

/** The key-bearing URL, on the owner's copy. Never shown. */
export async function revealWebhookUrl(service: ConnectionService, hostId: string,
  hookId: string): Promise<string> {
  const params = new HookRequest();
  params.hookId = hookId;
  const reply = await botCall<RevealReplySource>(service, hostId, 'webhooks.reveal', params);
  const url = textOf(reply.url);
  return url.length > 0 ? url : textOf(reply.key);
}

/** A real run, flagged as a sample, that skips the sender's checks. One per click's operationId. */
export async function sendWebhookSample(service: ConnectionService, hostId: string,
  hookId: string, operationId: string): Promise<void> {
  const params = new OnceRequest();
  params.hookId = hookId;
  params.operationId = operationId;
  await botCall<Object>(service, hostId, 'webhooks.sample', params);
}

/** Pauses or resumes the hook's automation, and so the hook. */
export async function setWebhookPaused(service: ConnectionService, hostId: string,
  hookId: string, paused: boolean): Promise<void> {
  const params = new PauseRequest();
  params.hookId = hookId;
  params.paused = paused;
  await botCall<Object>(service, hostId, 'webhooks.pause', params);
}

/** Deletes the hook; its automation goes too when nothing else starts it. */
export async function deleteWebhook(service: ConnectionService, hostId: string,
  hookId: string): Promise<void> {
  const params = new HookRequest();
  params.hookId = hookId;
  await botCall<Object>(service, hostId, 'webhooks.delete', params);
}

/** A new key; `stopNow` fails the old one at once instead of after the overlap. Cancelled calls counted. */
export async function rotateWebhookKey(service: ConnectionService, hostId: string,
  hookId: string, operationId: string, stopNow: boolean): Promise<number> {
  const params = new RotateRequest();
  params.hookId = hookId;
  params.operationId = operationId;
  params.stopNow = stopNow;
  const reply = await botCall<RotateReplySource>(service, hostId, 'webhooks.rotate', params);
  return numOf(reply.cancelledCalls);
}

/**
 * Sets the hook's signing secret: `secret` pastes the provider's, `generate` asks Orca for one it
 * shows once. The generated secret comes back; a pasted one returns empty.
 */
export async function setWebhookSecret(service: ConnectionService, hostId: string, hookId: string,
  operationId: string, adapter: string, secret: string, generate: boolean): Promise<string> {
  const params = new SecretRequest();
  params.hookId = hookId;
  params.operationId = operationId;
  params.adapter = adapter;
  if (generate) {
    params.generate = true;
  } else {
    params.secret = secret;
  }
  const reply = await botCall<SecretReplySource>(service, hostId, 'webhooks.secret', params);
  return textOf(reply.secret);
}

/** A fresh operation id for one owner click: the host runs each operation once. */
export function newWebhookOperationId(): string {
  return 'op-' + Date.now().toString(36) + '-' + Math.floor(Math.random() * 1e9).toString(36);
}

// ---- words ----

export const WEBHOOK_ADAPTERS: string[] = [
  'standard', 'github', 'sentry', 'linear', 'pagerduty', 'stripe'
];

/** Adapters whose sender signs with a secret Orca generates for you. */
export function webhookAdapterGeneratesSecret(adapter: string): boolean {
  return adapter === 'github' || adapter === 'sentry' || adapter === 'pagerduty'
    || adapter === 'stripe';
}

export function webhookAdapterName(adapter: string): string {
  if (adapter === 'github') {
    return 'GitHub';
  }
  if (adapter === 'sentry') {
    return 'Sentry';
  }
  if (adapter === 'linear') {
    return 'Linear';
  }
  if (adapter === 'pagerduty') {
    return 'PagerDuty';
  }
  if (adapter === 'stripe') {
    return 'Stripe';
  }
  return '标准';
}

export function webhookStateLabel(state: string): string {
  if (state === 'live') {
    return '开着';
  }
  if (state === 'paused') {
    return '已暂停';
  }
  if (state === 'pending') {
    return '还在建';
  }
  if (state === 'orphaned') {
    return '自动化没了';
  }
  return state;
}

/** 「结果发到对话」, as the row's caption. */
export function webhookResultsToLabel(resultsTo: string): string {
  if (resultsTo === 'chat') {
    return '结果发到对话';
  }
  if (resultsTo === 'thread') {
    return '结果发回来源会话';
  }
  if (resultsTo === 'none') {
    return '结果不发';
  }
  return resultsTo.length > 0 ? '结果发到 ' + resultsTo : '';
}

/** "Checks": what a call must carry. */
export function webhookChecksLabel(adapter: string): string {
  if (adapter.length === 0) {
    return 'URL 或请求头里的密钥';
  }
  return webhookAdapterGeneratesSecret(adapter)
    ? webhookAdapterName(adapter) + ' 签名，用 Orca 生成的签名密钥'
    : webhookAdapterName(adapter) + ' 签名，用你的 ' + webhookAdapterName(adapter) + ' 密钥';
}

function whereValues(values: string[]): string {
  const parts: string[] = [];
  for (let i = 0; i < values.length; i++) {
    parts.push(values[i]);
  }
  return parts.join(' 或 ');
}

function whereLabel(row: WebhookWhere): string {
  const values = whereValues(row.values);
  if (row.op === '=' || row.op === 'in') {
    return '是 ' + values;
  }
  if (row.op === '!=') {
    return '不是 ' + values;
  }
  if (row.op === 'contains') {
    return '包含 ' + values;
  }
  if (row.op === 'exists') {
    return '有';
  }
  if (row.op === '!exists') {
    return '没有';
  }
  return row.op;
}

/** 「level 是 error 或 fatal，并且 正文包含「…」」, or 「每一次调用」. */
export function webhookOnlyWhenLabel(hook: WebhookSummary): string {
  const clauses: string[] = [];
  for (let i = 0; i < hook.where.length; i++) {
    clauses.push(hook.where[i].path + ' ' + whereLabel(hook.where[i]));
  }
  if (hook.textContains.length > 0) {
    clauses.push('正文包含「' + hook.textContains + '」');
  }
  if (hook.subject.length > 0) {
    clauses.push('讲的是 ' + hook.subject);
  }
  return clauses.length > 0 ? clauses.join('，并且 ') : '每一次调用';
}

/** One Recent-calls line: what happened, then why. */
export class WebhookCallLine {
  label: string = '';
  detail: string = '';
}

/** The host's error code out of the client's `code: message` text; empty when there is none. */
export function webhookErrorCode(err: Error): string {
  const text = err.message;
  const at = text.indexOf(':');
  return at > 0 ? text.substring(0, at) : text;
}

/** A host's refusal in Chinese; `method_not_found` means the host is too old. */
export function webhookErrorMessage(code: string): string {
  if (code === 'webhook_not_found') {
    return '这个 webhook 已经被删了。';
  }
  if (code === 'webhooks_unavailable') {
    return '现在用不了 webhook。';
  }
  if (code === 'host_offline') {
    return '它的电脑离线了。';
  }
  if (code === 'host_needs_update' || code === 'method_not_found') {
    return '你的 Orca 需要更新才能做这件事。';
  }
  return '出错了，再试一次。';
}

function runLine(runNumber: number, resultsTo: string): string {
  if (runNumber <= 0) {
    return '';
  }
  if (resultsTo === 'none' || resultsTo === 'thread') {
    return '第 ' + runNumber + ' 次运行';
  }
  const place = resultsTo === 'chat' ? '对话' : resultsTo;
  return '第 ' + runNumber + ' 次运行，在 ' + place;
}

function joinParts(parts: string[]): string {
  const kept: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    if (parts[i].length > 0) {
      kept.push(parts[i]);
    }
  }
  return kept.join(' · ');
}

export function webhookCallLine(row: WebhookCall, resultsTo: string): WebhookCallLine {
  const line = new WebhookCallLine();
  if (row.kind !== 'call') {
    if (row.kind === 'refused') {
      line.label = '拒收 ×' + row.count;
      line.detail = '密钥或签名不对 · 没留内容';
    } else if (row.kind === 'over_budget') {
      line.label = '超量 ×' + row.count;
      line.detail = '调用太多 · 没留内容';
    } else {
      line.label = '重复 ×' + row.count;
      line.detail = '已经收过了';
    }
    return line;
  }
  const sample = row.isSample ? '样本' : '';
  const state = row.state;
  if (state === 'queued') {
    line.label = '排队中';
    line.detail = joinParts(['等它的电脑', sample]);
  } else if (state === 'delivered') {
    line.label = '已送达';
    line.detail = joinParts(['在它的电脑上', sample]);
  } else if (state === 'ignored') {
    line.label = '忽略了';
    line.detail = joinParts(['没匹配「什么时候才跑」', sample]);
  } else if (state === 'paused') {
    line.label = '暂停了';
    line.detail = joinParts(['什么都没跑', sample]);
  } else if (state === 'cancelled') {
    line.label = '取消了';
    line.detail = joinParts(['先被暂停、换密钥或删掉了', sample]);
  } else if (state === 'waiting_capacity') {
    line.label = '等着';
    line.detail = joinParts(['等每小时次数', sample]);
  } else if (state === 'started') {
    line.label = '跑了';
    line.detail = joinParts([runLine(row.runNumber, resultsTo), sample]);
  } else if (state === 'folded') {
    line.label = '合并了';
    line.detail = joinParts(['算进次数，没给这次的运行看', sample]);
  } else if (state === 'refused') {
    line.label = '拒收';
    line.detail = joinParts([row.reason, sample]);
  } else if (state === 'missed') {
    line.label = '跳过了';
    line.detail = joinParts(['超过了自动化的补跑宽限', sample]);
  } else if (state === 'unavailable') {
    line.label = '没法收';
    line.detail = joinParts([row.reason, sample]);
  } else if (state === 'completed') {
    line.label = '完成';
    line.detail = joinParts([sample]);
  } else if (state === 'failed') {
    line.label = '失败';
    line.detail = joinParts([row.reason, sample]);
  } else if (state === 'unverifiable') {
    line.label = '没法确认';
    line.detail = joinParts(['联系不上它的电脑', sample]);
  } else {
    line.label = state;
    line.detail = joinParts([row.reason, sample]);
  }
  return line;
}
