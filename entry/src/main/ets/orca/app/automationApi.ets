/**
 * Automation reads and writes for the phone pages.
 * Every call resolves the same way botApi does: the primary client for the paired desktop,
 * a directly paired host's own client when it has one, and the primary client with
 * `executionHost` for a relayed server.
 */
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient } from '../protocol/rpc';

export const GROUP_SCHEDULED: string = 'scheduled';
export const GROUP_EVENT: string = 'event';
export const GROUP_ONCE: string = 'once';

/** One automation as `automation.list` sends it, narrowed to what the phone shows. */
export class AutomationInfo {
  id: string = '';
  name: string = '';
  prompt: string = '';
  enabled: boolean = false;
  /** Epoch ms; 0 when nothing is scheduled. */
  nextRunAt: number = 0;
  lastRunAt: number = 0;
  rrule: string = '';
  dtstart: number = 0;
  timezone: string = '';
  agentId: string = '';
  workspaceMode: string = '';
  workspaceId: string = '';
  baseBranch: string = '';
  /** scheduled | event | once */
  group: string = GROUP_SCHEDULED;
  hasOnce: boolean = false;
  onceBy: number = 0;
  /** "slack:mentioned", "github:pr_opened"... */
  events: string[] = [];
  botId: string = '';
  botRunsIn: string = '';
  botChatTitle: string = '';
  botResultsTo: string = '';
  workspacePath: string = '';
}

export class AutomationListInfo {
  automations: AutomationInfo[] = [];
  firedWaits: string[] = [];
}

export class AutomationRunInfo {
  id: string = '';
  status: string = '';
  trigger: string = '';
  /** When the run is listed: its scheduled slot, or a folded run's latest occurrence. */
  at: number = 0;
  /** Measured run duration when the host reports one; -1 when it does not. */
  durationMs: number = -1;
  error: string = '';
  runNumber: number = 0;
}

// ---- result shapes ----

interface EventSource {
  source?: string;
  event?: string;
}

interface OnceSource {
  by?: number;
}

interface ChatSource {
  sessionId?: string;
  title?: string;
}

interface ResultsPlaceSource {
  channel?: string;
  linearIssue?: string;
  label?: string;
}

interface BotTargetSource {
  botId?: string;
  runsIn?: string;
  chat?: ChatSource | null;
  resultsTo?: string | ResultsPlaceSource;
}

interface RunContextSource {
  kind?: string;
  projectId?: string;
  repoId?: string;
  path?: string;
}

interface AutomationSource {
  id?: string;
  name?: string;
  prompt?: string;
  enabled?: boolean;
  nextRunAt?: number;
  lastRunAt?: number;
  rrule?: string;
  dtstart?: number;
  timezone?: string;
  agentId?: string;
  workspaceMode?: string;
  workspaceId?: string | null;
  baseBranch?: string | null;
  on?: EventSource[];
  once?: OnceSource | null;
  bot?: BotTargetSource | null;
  runContext?: RunContextSource | null;
}

interface AutomationListSource {
  automations?: AutomationSource[];
  firedWaits?: string[];
}

interface AutomationReplySource {
  automation?: AutomationSource;
}

interface PrecheckSource {
  durationMs?: number;
}

interface OutputSnapshotSource {
  capturedAt?: number;
}

interface RunSource {
  id?: string;
  status?: string;
  trigger?: string;
  scheduledFor?: number;
  occurrenceCount?: number;
  lastOccurrenceAt?: number;
  startedAt?: number | null;
  dispatchedAt?: number | null;
  createdAt?: number;
  runNumber?: number;
  error?: string | null;
  precheckResult?: PrecheckSource | null;
  outputSnapshot?: OutputSnapshotSource | null;
}

interface RunsSource {
  runs?: RunSource[];
}

interface RunNowSource {
  run?: RunSource;
}

interface BotNameSource {
  id?: string;
  name?: string;
  agent?: string;
}

interface BotsListSource {
  bots?: BotNameSource[];
}

// ---- rpc plumbing ----

class AutomationRpc {
  client: OrcaRpcClient | undefined = undefined;
  executionHost: string | undefined = undefined;
}

function resolveRpc(service: ConnectionService, hostId: string): AutomationRpc {
  const rpc = new AutomationRpc();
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

/** Serializes to `{}`: the params object Android sends for a call that takes none. */
class EmptyParams {}

async function automationCall<T>(service: ConnectionService, hostId: string,
  method: string, params?: Object): Promise<T> {
  const rpc = resolveRpc(service, hostId);
  const client = rpc.client;
  if (client === undefined) {
    throw new Error('未连接到电脑');
  }
  // Android sends `{}` for a paramless automation call; an absent params object can stall the
  // host's reply, so match it. Host-scoped reads can queue behind a busy runtime.
  const send: Object = params !== undefined ? params : new EmptyParams();
  const reply = await client.call<T>(method, send, rpc.executionHost, 25000);
  return reply.result;
}

function textOf(value: string | null | undefined): string {
  return value !== undefined && value !== null ? value : '';
}

function numOf(value: number | null | undefined): number {
  return value !== undefined && value !== null ? value : 0;
}

// ---- parsing ----

function resultsPlaceText(value: string | ResultsPlaceSource | undefined): string {
  if (value === undefined) {
    return '';
  }
  if (typeof value === 'string') {
    return value;
  }
  return textOf(value.label).length > 0
    ? textOf(value.label)
    : (textOf(value.channel).length > 0 ? textOf(value.channel) : textOf(value.linearIssue));
}

/** A `automation.list`/`show` record; missing fields keep their safe defaults. */
export function parseAutomation(source: AutomationSource | undefined): AutomationInfo {
  const info = new AutomationInfo();
  if (source === undefined) {
    return info;
  }
  info.id = textOf(source.id);
  info.name = textOf(source.name);
  info.prompt = textOf(source.prompt);
  info.enabled = source.enabled === true;
  info.nextRunAt = numOf(source.nextRunAt);
  info.lastRunAt = numOf(source.lastRunAt);
  info.rrule = textOf(source.rrule);
  info.dtstart = numOf(source.dtstart);
  info.timezone = textOf(source.timezone);
  info.agentId = textOf(source.agentId);
  info.workspaceMode = textOf(source.workspaceMode);
  info.workspaceId = textOf(source.workspaceId);
  info.baseBranch = textOf(source.baseBranch);

  const events = source.on !== undefined && source.on !== null ? source.on : [];
  for (let i = 0; i < events.length; i++) {
    const sourceName = textOf(events[i].source);
    const eventName = textOf(events[i].event);
    if (sourceName.length > 0) {
      info.events.push(sourceName + ':' + eventName);
    }
  }

  const once = source.once !== undefined && source.once !== null ? source.once : undefined;
  if (once !== undefined) {
    info.hasOnce = true;
    info.onceBy = numOf(once.by);
  }
  if (info.hasOnce) {
    info.group = GROUP_ONCE;
  } else if (info.events.length > 0) {
    info.group = GROUP_EVENT;
  } else {
    info.group = GROUP_SCHEDULED;
  }

  const bot = source.bot !== undefined && source.bot !== null ? source.bot : undefined;
  if (bot !== undefined) {
    info.botId = textOf(bot.botId);
    info.botRunsIn = textOf(bot.runsIn);
    const chat = bot.chat !== undefined && bot.chat !== null ? bot.chat : undefined;
    if (chat !== undefined) {
      info.botChatTitle = textOf(chat.title).length > 0 ? textOf(chat.title)
        : textOf(chat.sessionId);
    }
    info.botResultsTo = resultsPlaceText(bot.resultsTo);
  }

  const runContext = source.runContext !== undefined && source.runContext !== null
    ? source.runContext : undefined;
  if (runContext !== undefined) {
    info.workspacePath = textOf(runContext.path);
  }
  return info;
}

function parseRun(source: RunSource): AutomationRunInfo {
  const run = new AutomationRunInfo();
  run.id = textOf(source.id);
  run.status = textOf(source.status);
  run.trigger = textOf(source.trigger);
  const occurrenceCount = numOf(source.occurrenceCount);
  const lastOccurrenceAt = numOf(source.lastOccurrenceAt);
  const scheduledFor = numOf(source.scheduledFor);
  run.at = occurrenceCount > 1 && lastOccurrenceAt > scheduledFor ? lastOccurrenceAt : scheduledFor;
  run.error = textOf(source.error);
  run.runNumber = numOf(source.runNumber);

  // The host records no finish time. A precheck's own duration is exact; a completed run is
  // measured from the start it recorded to the moment its output was captured.
  const precheck = source.precheckResult !== undefined && source.precheckResult !== null
    ? source.precheckResult : undefined;
  const snapshot = source.outputSnapshot !== undefined && source.outputSnapshot !== null
    ? source.outputSnapshot : undefined;
  const start = numOf(source.startedAt);
  const dispatched = numOf(source.dispatchedAt);
  const createdAt = numOf(source.createdAt);
  const from = start > 0 ? start : (dispatched > 0 ? dispatched : createdAt);
  if (precheck !== undefined) {
    run.durationMs = numOf(precheck.durationMs);
  } else if (snapshot !== undefined && from > 0 && numOf(snapshot.capturedAt) >= from) {
    run.durationMs = numOf(snapshot.capturedAt) - from;
  }
  return run;
}

// ---- requests ----

class AutomationIdRequest {
  id: string = '';
}

class AutomationUpdateFields {
  enabled?: boolean;
  name?: string;
  prompt?: string;
  agentId?: string;
  rrule?: string;
  dtstart?: number;
  on?: AutomationEventTriggerParam[];
  once?: AutomationOnceParam;
}

class AutomationUpdateRequest {
  id: string = '';
  updates: AutomationUpdateFields = new AutomationUpdateFields();
}

class AutomationRunsRequest {
  automationId: string = '';
  limit: number = 20;
}

class AutomationBotTargetParam {
  botId: string = '';
  runsIn: string = 'new';
  resultsTo: string = 'chat';
}

class AutomationEventTriggerParam {
  id: string = '';
  source: string = '';
  event: string = '';
}

class AutomationOnceParam {
  by: number = 0;
}

class AutomationCreateRequest {
  name: string = '';
  prompt: string = '';
  agentId: string = '';
  rrule: string = '';
  dtstart: number = 0;
  enabled: boolean = true;
  bot: AutomationBotTargetParam = new AutomationBotTargetParam();
  on?: AutomationEventTriggerParam[];
  once?: AutomationOnceParam;
}

/** A bot a new automation can run as, with the agent it starts. */
export class AutomationBotChoice {
  id: string = '';
  name: string = '';
  agent: string = '';
}

/** What the editor collects for a new automation. */
export class AutomationCreateInput {
  name: string = '';
  prompt: string = '';
  agentId: string = '';
  botId: string = '';
  runsIn: string = 'new';
  resultsTo: string = 'chat';
  rrule: string = '';
  /** Both set only for an event automation. */
  eventSource: string = '';
  eventName: string = '';
  /** Above 0 only for a one-shot wait. */
  onceBy: number = 0;
}

/** The fields an edit writes; untouched fields stay undefined and are never sent. */
export class AutomationUpdateInput {
  name?: string;
  prompt?: string;
  enabled?: boolean;
  rrule?: string;
  dtstart?: number;
}

// ---- reads ----

/** The host's automation list. An omitted list scope is the complete list of that host. */
export async function readAutomations(service: ConnectionService,
  hostId: string): Promise<AutomationListInfo> {
  const result = await automationCall<AutomationListSource>(service, hostId, 'automation.list');
  const info = new AutomationListInfo();
  const automations = result.automations !== undefined && result.automations !== null
    ? result.automations : [];
  for (let i = 0; i < automations.length; i++) {
    info.automations.push(parseAutomation(automations[i]));
  }
  const fired = result.firedWaits !== undefined && result.firedWaits !== null
    ? result.firedWaits : [];
  for (let i = 0; i < fired.length; i++) {
    info.firedWaits.push(fired[i]);
  }
  return info;
}

export async function readAutomation(service: ConnectionService, hostId: string,
  id: string): Promise<AutomationInfo> {
  const request = new AutomationIdRequest();
  request.id = id;
  const result = await automationCall<AutomationReplySource>(service, hostId,
    'automation.show', request);
  return parseAutomation(result.automation);
}

export async function readAutomationRuns(service: ConnectionService, hostId: string,
  automationId: string, limit: number): Promise<AutomationRunInfo[]> {
  const request = new AutomationRunsRequest();
  request.automationId = automationId;
  request.limit = limit;
  const result = await automationCall<RunsSource>(service, hostId, 'automation.runs', request);
  const out: AutomationRunInfo[] = [];
  const runs = result.runs !== undefined && result.runs !== null ? result.runs : [];
  for (let i = 0; i < runs.length; i++) {
    out.push(parseRun(runs[i]));
  }
  return out;
}

/** Bot id -> display name, so a detail page can name the bot an automation runs as. */
export async function readBotNames(service: ConnectionService,
  hostId: string): Promise<Record<string, string>> {
  const out: Record<string, string> = {};
  try {
    const result = await automationCall<BotsListSource>(service, hostId, 'bots.list');
    const bots = result.bots !== undefined && result.bots !== null ? result.bots : [];
    for (let i = 0; i < bots.length; i++) {
      const id = textOf(bots[i].id);
      if (id.length > 0) {
        out[id] = textOf(bots[i].name);
      }
    }
  } catch (err) {
    // A host without bot support leaves ids on screen; naming is best effort.
  }
  return out;
}

// ---- writes ----

/** Bots a new automation may run as, with the agent each one starts. */
export async function readBotChoices(service: ConnectionService,
  hostId: string): Promise<AutomationBotChoice[]> {
  const out: AutomationBotChoice[] = [];
  try {
    const result = await automationCall<BotsListSource>(service, hostId, 'bots.list');
    const bots = result.bots !== undefined && result.bots !== null ? result.bots : [];
    for (let i = 0; i < bots.length; i++) {
      const choice = new AutomationBotChoice();
      choice.id = textOf(bots[i].id);
      choice.name = textOf(bots[i].name);
      choice.agent = textOf(bots[i].agent);
      if (choice.id.length > 0) {
        out.push(choice);
      }
    }
  } catch (err) {
    // A host without bot support shows no choices; the editor asks the user to update.
  }
  return out;
}

export async function setAutomationEnabled(service: ConnectionService, hostId: string,
  id: string, enabled: boolean): Promise<AutomationInfo> {
  const request = new AutomationUpdateRequest();
  request.id = id;
  request.updates.enabled = enabled;
  const result = await automationCall<AutomationReplySource>(service, hostId,
    'automation.update', request);
  return parseAutomation(result.automation);
}

export async function runAutomationNow(service: ConnectionService, hostId: string,
  id: string): Promise<AutomationRunInfo | null> {
  const request = new AutomationIdRequest();
  request.id = id;
  const result = await automationCall<RunNowSource>(service, hostId, 'automation.runNow', request);
  return result.run !== undefined && result.run !== null ? parseRun(result.run) : null;
}

export async function deleteAutomation(service: ConnectionService, hostId: string,
  id: string): Promise<void> {
  const request = new AutomationIdRequest();
  request.id = id;
  await automationCall<Object>(service, hostId, 'automation.delete', request);
}

/** Creates a bot automation; only the fields the contract requires are sent. */
export async function createAutomation(service: ConnectionService, hostId: string,
  input: AutomationCreateInput): Promise<AutomationInfo> {
  const request = new AutomationCreateRequest();
  request.name = input.name;
  request.prompt = input.prompt;
  request.agentId = input.agentId;
  request.rrule = input.rrule;
  request.dtstart = Date.now();
  request.enabled = true;
  const bot = new AutomationBotTargetParam();
  bot.botId = input.botId;
  bot.runsIn = input.runsIn;
  bot.resultsTo = input.resultsTo;
  request.bot = bot;
  if (input.onceBy > 0) {
    const once = new AutomationOnceParam();
    once.by = input.onceBy;
    request.once = once;
  } else if (input.eventSource.length > 0 && input.eventName.length > 0) {
    const trigger = new AutomationEventTriggerParam();
    trigger.id = 'rule-' + Date.now();
    trigger.source = input.eventSource;
    trigger.event = input.eventName;
    request.on = [trigger];
  }
  const result = await automationCall<AutomationReplySource>(service, hostId,
    'automation.create', request);
  return parseAutomation(result.automation);
}

/** Writes only the fields `input` names; the rest keep their stored values. */
export async function updateAutomation(service: ConnectionService, hostId: string, id: string,
  input: AutomationUpdateInput): Promise<AutomationInfo> {
  const request = new AutomationUpdateRequest();
  request.id = id;
  const fields = new AutomationUpdateFields();
  if (input.name !== undefined) {
    fields.name = input.name;
  }
  if (input.prompt !== undefined) {
    fields.prompt = input.prompt;
  }
  if (input.enabled !== undefined) {
    fields.enabled = input.enabled;
  }
  if (input.rrule !== undefined) {
    fields.rrule = input.rrule;
  }
  if (input.dtstart !== undefined) {
    fields.dtstart = input.dtstart;
  }
  request.updates = fields;
  const result = await automationCall<AutomationReplySource>(service, hostId,
    'automation.update', request);
  return parseAutomation(result.automation);
}

// ---- display helpers ----

const WEEKDAY_NAMES: Record<string, string> = {
  'MO': '一',
  'TU': '二',
  'WE': '三',
  'TH': '四',
  'FR': '五',
  'SA': '六',
  'SU': '日'
};

const EVENT_SOURCE_LABELS: Record<string, string> = {
  'slack': 'Slack',
  'github': 'GitHub',
  'linear': 'Linear',
  'webhook': 'Webhook',
  'gmail': 'Gmail',
  'calendar': '日历'
};

const EVENT_WORDS: Record<string, string> = {
  'mentioned': '提到',
  'message': '消息',
  'reaction': '表情回应',
  'issue_opened': '新建 issue',
  'pr_opened': '新建 PR',
  'pr_pushed': 'PR 推送',
  'pr_merged': 'PR 合并',
  'comment': '评论',
  'review_comment': '评审评论',
  'review': '评审',
  'review_requested': '被请求评审',
  'assigned': '被指派',
  'ci_failed': 'CI 失败',
  'ci_passed': 'CI 通过',
  'ci_finished': 'CI 完成',
  'pr_conflicted': 'PR 冲突',
  'pr_closed': 'PR 关闭',
  'pr_ready': 'PR 就绪',
  'labeled': '加标签',
  'issue_closed': 'issue 关闭',
  'deploy_finished': '部署完成',
  'security_alert': '安全告警',
  'workflow_finished': '工作流完成',
  'issue_created': '新建 issue',
  'issue_moved': 'issue 移动',
  'call': '被调用',
  'new_email': '新邮件',
  'starting_soon': '即将开始'
};

function pad2(value: number): string {
  return value < 10 ? '0' + value : '' + value;
}

/** 24h hour -> the phone-facing 12h clock: 上午/下午, with 12 for noon and midnight. */
function clockOf(hour: number, minute: number): string {
  const suffix = hour < 12 ? '上午' : '下午';
  const bare = hour % 12;
  return suffix + (bare === 0 ? 12 : bare) + ':' + pad2(minute);
}

function intParam(expression: string, key: string): number {
  const match = new RegExp(key + '(\\d+)').exec(expression);
  return match !== null ? Number(match[1]) : -1;
}

/** RRULE -> a short Chinese line; an unrecognised rule keeps its own text. */
export function scheduleText(rrule: string): string {
  if (rrule.length === 0) {
    return '自定义规则';
  }
  const rule = rrule.toUpperCase();
  const hour = intParam(rule, 'BYHOUR=');
  const minute = intParam(rule, 'BYMINUTE=');
  const clock = hour >= 0 ? (minute >= 0 ? clockOf(hour, minute) : clockOf(hour, 0)) : '';
  if (rule.indexOf('FREQ=HOURLY') >= 0) {
    return '每小时' + (minute >= 0 ? ' :' + pad2(minute) : '');
  }
  if (rule.indexOf('FREQ=DAILY') >= 0) {
    return '每天' + (clock.length > 0 ? ' ' + clock : '');
  }
  if (rule.indexOf('FREQ=WEEKLY') >= 0) {
    const dayMatch = /BYDAY=([A-Z,]+)/.exec(rule);
    let days = '';
    if (dayMatch !== null) {
      const parts = dayMatch[1].split(',');
      for (let i = 0; i < parts.length; i++) {
        const name = WEEKDAY_NAMES[parts[i]];
        days += (days.length > 0 ? '、' : '') + (name !== undefined ? '周' + name : parts[i]);
      }
    }
    return '每' + (days.length > 0 ? days : '周') + (clock.length > 0 ? ' ' + clock : '');
  }
  if (rule.indexOf('FREQ=MONTHLY') >= 0) {
    return '每月' + (clock.length > 0 ? ' ' + clock : '');
  }
  if (rule.indexOf('FREQ=YEARLY') >= 0) {
    return '每年' + (clock.length > 0 ? ' ' + clock : '');
  }
  return rrule;
}

export function eventText(event: string): string {
  const parts = event.split(':');
  const source = EVENT_SOURCE_LABELS[parts[0]];
  const word = parts.length > 1 ? EVENT_WORDS[parts[1]] : undefined;
  const sourceText = source !== undefined ? source : parts[0];
  return word !== undefined ? sourceText + ' · ' + word : sourceText;
}

/** What starts the automation, in one line. */
export function triggerText(info: AutomationInfo): string {
  if (info.group === GROUP_ONCE) {
    return info.onceBy > 0 ? '一次性 · 截止 ' + formatClock(info.onceBy) : '一次性 · 首个事件触发';
  }
  if (info.group === GROUP_EVENT) {
    const out: string[] = [];
    for (let i = 0; i < info.events.length; i++) {
      out.push(eventText(info.events[i]));
    }
    return out.join(' / ');
  }
  return scheduleText(info.rrule) + (info.timezone.length > 0 ? ' · ' + info.timezone : '');
}

export function nextRunText(info: AutomationInfo): string {
  if (!info.enabled) {
    return '已停用';
  }
  if (info.nextRunAt <= 0) {
    return info.group === GROUP_EVENT ? '等待事件' : '未排期';
  }
  return '下次 ' + formatClock(info.nextRunAt);
}

/** `YYYY-MM-DD HH:mm`, empty for an unset timestamp. */
export function formatClock(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const date = new Date(ms);
  return date.getFullYear() + '-' + pad2(date.getMonth() + 1) + '-' + pad2(date.getDate()) +
    ' ' + pad2(date.getHours()) + ':' + pad2(date.getMinutes());
}

export function durationText(durationMs: number): string {
  if (durationMs < 0) {
    return '—';
  }
  if (durationMs < 1000) {
    return durationMs + ' ms';
  }
  if (durationMs < 60000) {
    return (durationMs / 1000).toFixed(1) + ' 秒';
  }
  return Math.floor(durationMs / 60000) + ' 分 ' + Math.floor((durationMs % 60000) / 1000) + ' 秒';
}

/** 成功 / 失败 / 运行中 / 跳过, from the run status. */
export function runResultText(status: string): string {
  if (status === 'completed') {
    return '成功';
  }
  if (status === 'dispatch_failed') {
    return '失败';
  }
  if (status === 'skipped_precheck' || status === 'skipped_missed'
    || status === 'skipped_unavailable' || status === 'skipped_needs_interactive_auth') {
    return '跳过';
  }
  if (status === 'pending' || status === 'dispatching' || status === 'dispatched') {
    return '运行中';
  }
  return status.length > 0 ? status : '未知';
}

export function runTriggerText(trigger: string): string {
  if (trigger === 'manual') {
    return '手动';
  }
  if (trigger === 'event') {
    return '事件';
  }
  if (trigger === 'scheduled') {
    return '定时';
  }
  return trigger;
}