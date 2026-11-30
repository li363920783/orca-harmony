/**
 * The bot's activity (`bots.activity`): what it is doing now, what it finished, its automations,
 * what it is waiting on, and what 「四处看看」 put in Up next. Plus marking Up next seen.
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

interface OriginSource {
  kind?: string;
  source?: string;
  name?: string;
  label?: string;
}

interface WorkerFactsSource {
  state?: string;
  summary?: string | null;
  progressNote?: string | null;
}

interface ActivityRowSource {
  kind?: string;
  key?: string;
  title?: string;
  dot?: string | null;
  origin?: OriginSource;
  at?: number;
  /** worker rows */
  dispatchId?: string;
  worker?: WorkerFactsSource | null;
  /** run rows */
  automationName?: string;
  status?: string;
}

interface LastRunSource {
  status?: string;
  at?: number;
}

interface AutomationFactsSource {
  name?: string;
  enabled?: boolean;
  nextRunAt?: number;
}

interface AutomationRowSource {
  key?: string;
  automation?: AutomationFactsSource;
  failing?: boolean;
  needsSignIn?: boolean;
  lastRun?: LastRunSource;
}

interface UpNextStateSource {
  running?: boolean;
  nextAt?: number;
  error?: string;
}

interface SuggestionSource {
  id?: string;
  title?: string;
  why?: string;
  ask?: string;
  link?: string;
  source?: string;
}

interface UpNextSource {
  state?: UpNextStateSource;
  items?: SuggestionSource[];
}

interface ActivitySource {
  inProgress?: ActivityRowSource[];
  completed?: ActivityRowSource[];
  automations?: AutomationRowSource[];
  waits?: AutomationRowSource[];
  upNext?: UpNextSource;
  readAt?: number;
}

interface ActivityReplySource {
  activity?: ActivitySource;
}

interface UnseenReplySource {
  unseen?: Record<string, number>;
}

class ActivityRequest {
  botId: string = '';
}

class UpNextSeenRequest {
  botId: string = '';
}

class SuggestionActRequest {
  botId: string = '';
  suggestionId: string = '';
}

interface SuggestionStartReply {
  ask?: string;
}

// ---- what the page shows ----

/** One line of "now" or "finished": a worker, an automation run, or a connector thread. */
export class ActivityRow {
  key: string = '';
  title: string = '';
  /** worker | run | thread */
  kind: string = '';
  /** The row's own state word: a dot state for workers, an AutomationRunStatus for runs. */
  state: string = '';
  /** Where it came from: 对话 / slack / 自动化「名字」/ a session's label. */
  origin: string = '';
  detail: string = '';
  at: number = 0;
  dispatchId: string = '';
}

export class AutomationRow {
  key: string = '';
  name: string = '';
  enabled: boolean = true;
  failing: boolean = false;
  needsSignIn: boolean = false;
  nextRunAt: number = 0;
  lastRunState: string = '';
  lastRunAt: number = 0;
}

export class UpNextItem {
  id: string = '';
  title: string = '';
  why: string = '';
  ask: string = '';
  link: string = '';
  source: string = '';
}

export class BotActivityView {
  inProgress: ActivityRow[] = [];
  completed: ActivityRow[] = [];
  automations: AutomationRow[] = [];
  waits: AutomationRow[] = [];
  upNext: UpNextItem[] = [];
  upNextRunning: boolean = false;
  upNextError: string = '';
  upNextNextAt: number = 0;
  readAt: number = 0;
}

function originOf(origin: OriginSource | undefined): string {
  if (origin === undefined || origin === null) {
    return '';
  }
  const kind = textOf(origin.kind);
  if (kind === 'chat') {
    return '对话';
  }
  if (kind === 'thread') {
    return textOf(origin.source);
  }
  if (kind === 'automation') {
    return '自动化「' + textOf(origin.name) + '」';
  }
  if (kind === 'session') {
    return textOf(origin.label);
  }
  return '';
}

function rowOf(source: ActivityRowSource): ActivityRow {
  const row = new ActivityRow();
  const kind = textOf(source.kind);
  row.kind = kind;
  row.key = textOf(source.key);
  row.at = numOf(source.at);
  row.origin = originOf(source.origin);
  if (kind === 'run') {
    row.title = textOf(source.automationName);
    row.state = textOf(source.status);
    return row;
  }
  row.title = textOf(source.title);
  if (kind === 'worker') {
    row.dispatchId = textOf(source.dispatchId);
    const worker = source.worker;
    if (worker !== undefined && worker !== null) {
      row.state = textOf(worker.state);
      const note = textOf(worker.progressNote);
      row.detail = note.length > 0 ? note : textOf(worker.summary);
    } else {
      row.state = textOf(source.dot);
    }
  } else {
    row.state = textOf(source.dot);
  }
  return row;
}

function rowsOf(list: ActivityRowSource[] | undefined): ActivityRow[] {
  const out: ActivityRow[] = [];
  const rows = list !== undefined && list !== null ? list : [];
  for (let i = 0; i < rows.length; i++) {
    out.push(rowOf(rows[i]));
  }
  return out;
}

function automationOf(source: AutomationRowSource): AutomationRow {
  const row = new AutomationRow();
  row.key = textOf(source.key);
  const facts = source.automation;
  if (facts !== undefined && facts !== null) {
    row.name = textOf(facts.name);
    row.enabled = boolOf(facts.enabled);
    row.nextRunAt = numOf(facts.nextRunAt);
  }
  row.failing = boolOf(source.failing);
  row.needsSignIn = boolOf(source.needsSignIn);
  const lastRun = source.lastRun;
  if (lastRun !== undefined && lastRun !== null) {
    row.lastRunState = textOf(lastRun.status);
    row.lastRunAt = numOf(lastRun.at);
  }
  return row;
}

function automationsOf(list: AutomationRowSource[] | undefined): AutomationRow[] {
  const out: AutomationRow[] = [];
  const rows = list !== undefined && list !== null ? list : [];
  for (let i = 0; i < rows.length; i++) {
    out.push(automationOf(rows[i]));
  }
  return out;
}

function upNextOf(source: UpNextSource | undefined): UpNextItem[] {
  const out: UpNextItem[] = [];
  if (source === undefined || source === null) {
    return out;
  }
  const items = source.items !== undefined && source.items !== null ? source.items : [];
  for (let i = 0; i < items.length; i++) {
    const item = new UpNextItem();
    item.id = textOf(items[i].id);
    item.title = textOf(items[i].title);
    item.why = textOf(items[i].why);
    item.ask = textOf(items[i].ask);
    item.link = textOf(items[i].link);
    item.source = textOf(items[i].source);
    out.push(item);
  }
  return out;
}

export async function readBotActivity(service: ConnectionService, hostId: string,
  botId: string): Promise<BotActivityView> {
  const params = new ActivityRequest();
  params.botId = botId;
  const reply = await botCall<ActivityReplySource>(service, hostId, 'bots.activity', params);
  const view = new BotActivityView();
  const activity = reply.activity;
  if (activity === undefined || activity === null) {
    return view;
  }
  view.inProgress = rowsOf(activity.inProgress);
  view.completed = rowsOf(activity.completed);
  view.automations = automationsOf(activity.automations);
  view.waits = automationsOf(activity.waits);
  view.upNext = upNextOf(activity.upNext);
  view.readAt = numOf(activity.readAt);
  const upNext = activity.upNext;
  if (upNext !== undefined && upNext !== null) {
    const state = upNext.state;
    if (state !== undefined && state !== null) {
      view.upNextRunning = boolOf(state.running);
      view.upNextError = textOf(state.error);
      view.upNextNextAt = numOf(state.nextAt);
    }
  }
  return view;
}

/** Starts a suggestion: the host answers the ask to put in the bot's message box. */
export async function startBotSuggestion(service: ConnectionService, hostId: string,
  botId: string, suggestionId: string): Promise<string> {
  const params = new SuggestionActRequest();
  params.botId = botId;
  params.suggestionId = suggestionId;
  const reply = await botCall<SuggestionStartReply>(service, hostId,
    'bots.suggestions.start', params);
  return textOf(reply.ask);
}

/** Drops a suggestion from Up next. */
export async function dismissBotSuggestion(service: ConnectionService, hostId: string,
  botId: string, suggestionId: string): Promise<void> {
  const params = new SuggestionActRequest();
  params.botId = botId;
  params.suggestionId = suggestionId;
  await botCall<Object>(service, hostId, 'bots.suggestions.dismiss', params);
}

/** Marks the bot's Up next as seen, so its badge clears. */
export async function markBotUpNextSeen(service: ConnectionService, hostId: string,
  botId: string): Promise<void> {
  const params = new UpNextSeenRequest();
  params.botId = botId;
  await botCall<Object>(service, hostId, 'bots.upNext.seen', params);
}

/** How many unseen Up-next items each bot has, keyed by bot id. */export async function readUpNextUnseen(service: ConnectionService,
  hostId: string): Promise<Record<string, number>> {
  const reply = await botCall<UnseenReplySource>(service, hostId, 'bots.upNext.unseen');
  const unseen = reply.unseen;
  return unseen !== undefined && unseen !== null ? unseen : {};
}

/** The state word in Chinese, for the words the host sends. */
export function activityStateLabel(state: string): string {
  if (state === 'working') {
    return '在做事';
  }
  if (state === 'monitoring') {
    return '在盯着';
  }
  if (state === 'blocked') {
    return '被挡住';
  }
  if (state === 'waiting') {
    return '等你';
  }
  if (state === 'interrupted') {
    return '被打断';
  }
  if (state === 'failed') {
    return '失败';
  }
  if (state === 'done' || state === 'completed') {
    return '完成';
  }
  if (state === 'idle') {
    return '空闲';
  }
  if (state === 'unverifiable') {
    return '没法确认';
  }
  if (state === 'permission') {
    return '等权限';
  }
  if (state === 'unconfirmed') {
    return '没确认';
  }
  if (state === 'stopped') {
    return '已停';
  }
  if (state === 'running') {
    return '在跑';
  }
  if (state === 'queued') {
    return '排队中';
  }
  if (state === 'skipped_missed') {
    return '错过了';
  }
  if (state === 'skipped_unavailable') {
    return '当时不可用';
  }
  if (state === 'skipped_needs_interactive_auth') {
    return '需要你登录';
  }
  if (state === 'skipped_precheck') {
    return '前置条件没过';
  }
  if (state === 'dispatch_failed') {
    return '派活失败';
  }
  if (state === 'dispatching' || state === 'dispatched') {
    return '已派出去';
  }
  if (state === 'pending') {
    return '还没开始';
  }
  return state;
}
