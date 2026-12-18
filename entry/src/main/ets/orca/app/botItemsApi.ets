/**
 * A bot's Items inbox: the owner's panel (bots.items.owner.*), plus the item detail and its events.
 * Calls resolve the same way botApi does: primary client, a directly paired host's own client, or
 * the primary client with `executionHost` for a relayed server.
 */
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient } from '../protocol/rpc';

export const ITEM_STATUS_PLANNED: string = 'planned';
export const ITEM_STATUS_WORKING: string = 'working';
export const ITEM_STATUS_WAITING: string = 'waiting';
export const ITEM_STATUS_NEEDS_YOU: string = 'needs_you';
export const ITEM_STATUS_DONE: string = 'done';
export const ITEM_STATUS_CANCELED: string = 'canceled';

export const GROUP_NEEDS_YOU: string = 'needs_you';
export const GROUP_WORKING: string = 'working';
export const GROUP_WAITING: string = 'waiting';
export const GROUP_PLANNED: string = 'planned';
export const GROUP_SNOOZED: string = 'snoozed';
export const GROUP_STALE: string = 'stale';
export const GROUP_CLOSED: string = 'closed';

const DAY_MS: number = 24 * 60 * 60 * 1000;

/** One quick reply of an ask's question line. */
export class BotItemReplyInfo {
  label: string = '';
  detail: string = '';
  recommended: boolean = false;
}

/** One question line of a Needs you ask, with its quick replies. */
export class BotItemDecisionInfo {
  question: string = '';
  replies: BotItemReplyInfo[] = [];
  multi: boolean = false;
}

/** One event of an item's activity. */
export class BotItemEventInfo {
  id: string = '';
  kind: string = '';
  actorKind: string = '';
  actorName: string = '';
  text: string = '';
  from: string = '';
  to: string = '';
  field: string = '';
  at: number = 0;
}

/** One item as the owner panel and the item read send it. */
export class BotItemInfo {
  uid: string = '';
  number: number = 0;
  title: string = '';
  description: string = '';
  doneMeans: string = '';
  closeNote: string = '';
  status: string = '';
  /** The agent's ask: event id (questionId), words, first line, and its question lines. */
  questionId: string = '';
  questionText: string = '';
  questionGist: string = '';
  decisions: BotItemDecisionInfo[] = [];
  waitText: string = '';
  snoozedUntil: number = 0;
  lastActivityAt: number = 0;
  othersLastEventId: string = '';
  hasLiveWorker: boolean = false;
}

/** One group of the inbox; `collapsed` starts true for the later groups. */
export class BotItemGroupInfo {
  id: string = '';
  title: string = '';
  collapsed: boolean = false;
  items: BotItemInfo[] = [];
}

export class BotItemsPageInfo {
  groups: BotItemGroupInfo[] = [];
  needsYou: number = 0;
  total: number = 0;
  /** The owner's read mark; a row with a newer othersLastEventId is new to them. */
  seenEventId: string = '';
}

export class BotItemDetailInfo {
  item: BotItemInfo = new BotItemInfo();
  events: BotItemEventInfo[] = [];
}

/** Options for a list read: the bot's stale setting in days (null: never) and the current time. */
export class BotItemsOptions {
  staleDays: number | null = 5;
  now: number = Date.now();
}

// ---- result shapes ----

interface OwnerSource {
  botId?: string;
  name?: string | null;
}

interface ChatSource {
  id?: string;
  kind?: string;
  title?: string | null;
  gone?: boolean;
}

interface ReplySource {
  label?: string;
  detail?: string;
  recommended?: boolean;
}

interface DecisionSource {
  question?: string;
  replies?: ReplySource[];
  multi?: boolean;
}

interface QuestionSource {
  eventId?: string;
  text?: string;
  gist?: string;
  decisions?: DecisionSource[];
}

interface WaitSource {
  text?: string;
  at?: number;
}

interface PrLinkSource {
  shown?: boolean;
  state?: string;
}

interface LinkSource {
  kind?: string;
  state?: string;
  active?: boolean;
  pr?: PrLinkSource | null;
}

interface ItemSource {
  uid?: string;
  number?: number;
  owner?: OwnerSource | null;
  title?: string;
  description?: string | null;
  doneMeans?: string | null;
  status?: string;
  chat?: ChatSource | null;
  question?: QuestionSource | null;
  closeNote?: string | null;
  wait?: WaitSource | null;
  links?: LinkSource[];
  version?: number;
  lastEventId?: string;
  othersLastEventId?: string;
  snoozedUntil?: number | null;
  lastActivityAt?: number;
  createdAt?: number;
  updatedAt?: number;
  closedAt?: number | null;
}

interface ActorSource {
  kind?: string;
  botId?: string;
  chatId?: string;
  device?: string;
  why?: string;
}

interface EventDataSource {
  text?: string;
  from?: string;
  to?: string;
  field?: string;
  note?: string;
  reason?: string;
  title?: string;
}

interface EventSource {
  id?: string;
  kind?: string;
  actor?: ActorSource | null;
  data?: EventDataSource | null;
  at?: number;
}

interface ListSource {
  items?: ItemSource[];
  counts?: Record<string, number>;
  seenEventId?: string;
  nextClosedCursor?: string;
}

interface ShowSource {
  item?: ItemSource;
  events?: EventSource[];
}

interface StatusReplySource {
  items?: ItemSource[];
}

// ---- rpc plumbing ----

class BotItemsRpc {
  client: OrcaRpcClient | undefined = undefined;
  executionHost: string | undefined = undefined;
}

function resolveRpc(service: ConnectionService, hostId: string): BotItemsRpc {
  const rpc = new BotItemsRpc();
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

async function itemsCall<T>(service: ConnectionService, hostId: string,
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

// ---- parsing ----

function parseReply(source: ReplySource): BotItemReplyInfo {
  const reply = new BotItemReplyInfo();
  reply.label = textOf(source.label);
  reply.detail = textOf(source.detail);
  reply.recommended = source.recommended === true;
  return reply;
}

function parseDecision(source: DecisionSource): BotItemDecisionInfo {
  const decision = new BotItemDecisionInfo();
  decision.question = textOf(source.question);
  decision.multi = source.multi === true;
  const replies = source.replies !== undefined && source.replies !== null ? source.replies : [];
  for (let i = 0; i < replies.length; i++) {
    decision.replies.push(parseReply(replies[i]));
  }
  return decision;
}

/**
 * Host shared stale rule's active check (`fn` in node-workers-zod-light): a linked worker that
 * may still run (working/unknown), an active automation, or an open/draft linked PR keeps the
 * item out of 长期无活动.
 */
function hasLiveWorker(links: LinkSource[]): boolean {
  for (let i = 0; i < links.length; i++) {
    const link = links[i];
    if (link.kind === 'dispatch') {
      const state = textOf(link.state);
      if (state === 'working' || state === 'unknown') {
        return true;
      }
    }
    if (link.kind === 'automation' && link.active === true) {
      return true;
    }
    if (link.kind === 'pr' || link.kind === 'dispatch') {
      const pr = link.pr !== undefined && link.pr !== null ? link.pr : undefined;
      if (pr !== undefined && pr.shown === true) {
        const state = textOf(pr.state);
        if (state === 'open' || state === 'draft') {
          return true;
        }
      }
    }
  }
  return false;
}

export function parseBotItem(source: ItemSource | undefined): BotItemInfo {
  const item = new BotItemInfo();
  if (source === undefined) {
    return item;
  }
  item.uid = textOf(source.uid);
  item.number = numOf(source.number);
  item.title = textOf(source.title);
  item.description = textOf(source.description);
  item.doneMeans = textOf(source.doneMeans);
  item.closeNote = textOf(source.closeNote);
  item.status = textOf(source.status);
  item.snoozedUntil = numOf(source.snoozedUntil);
  item.lastActivityAt = numOf(source.lastActivityAt);
  item.othersLastEventId = textOf(source.othersLastEventId);
  const wait = source.wait !== undefined && source.wait !== null ? source.wait : undefined;
  if (wait !== undefined) {
    item.waitText = textOf(wait.text);
  }
  const question = source.question !== undefined && source.question !== null
    ? source.question : undefined;
  if (question !== undefined) {
    item.questionId = textOf(question.eventId);
    item.questionText = textOf(question.text);
    item.questionGist = textOf(question.gist);
    const decisions = question.decisions !== undefined && question.decisions !== null
      ? question.decisions : [];
    for (let i = 0; i < decisions.length; i++) {
      item.decisions.push(parseDecision(decisions[i]));
    }
  }
  const links = source.links !== undefined && source.links !== null ? source.links : [];
  item.hasLiveWorker = hasLiveWorker(links);
  return item;
}

function parseEvent(source: EventSource): BotItemEventInfo {
  const event = new BotItemEventInfo();
  event.id = textOf(source.id);
  event.kind = textOf(source.kind);
  event.at = numOf(source.at);
  const actor = source.actor !== undefined && source.actor !== null ? source.actor : undefined;
  if (actor !== undefined) {
    event.actorKind = textOf(actor.kind);
    if (event.actorKind === 'owner') {
      event.actorName = textOf(actor.device).length > 0 ? textOf(actor.device) : '你';
    } else if (event.actorKind === 'orca') {
      event.actorName = 'Orca';
    } else {
      event.actorName = '机器人';
    }
  }
  const data = source.data !== undefined && source.data !== null ? source.data : undefined;
  if (data !== undefined) {
    event.text = textOf(data.text);
    event.from = textOf(data.from);
    event.to = textOf(data.to);
    event.field = textOf(data.field);
  }
  return event;
}

// ---- display helpers ----

export function statusLabel(status: string): string {
  if (status === ITEM_STATUS_PLANNED) {
    return '已计划';
  }
  if (status === ITEM_STATUS_WORKING) {
    return '进行中';
  }
  if (status === ITEM_STATUS_WAITING) {
    return '等待中';
  }
  if (status === ITEM_STATUS_NEEDS_YOU) {
    return '需要你';
  }
  if (status === ITEM_STATUS_DONE) {
    return '已完成';
  }
  if (status === ITEM_STATUS_CANCELED) {
    return '已取消';
  }
  return status;
}

export function statusIcon(status: string): string {
  if (status === ITEM_STATUS_NEEDS_YOU) {
    return '❗';
  }
  if (status === ITEM_STATUS_WORKING) {
    return '⏳';
  }
  if (status === ITEM_STATUS_WAITING) {
    return '⏸';
  }
  if (status === ITEM_STATUS_PLANNED) {
    return '🗒';
  }
  if (status === ITEM_STATUS_DONE) {
    return '✅';
  }
  if (status === ITEM_STATUS_CANCELED) {
    return '🚫';
  }
  return '•';
}

export function isOpenStatus(status: string): boolean {
  return status === ITEM_STATUS_PLANNED || status === ITEM_STATUS_WORKING
    || status === ITEM_STATUS_WAITING || status === ITEM_STATUS_NEEDS_YOU;
}

function isSnoozed(item: BotItemInfo, now: number): boolean {
  return isOpenStatus(item.status) && item.snoozedUntil > now;
}

/** `e41`/`41` -> 41; -1 for anything else. */
function eventIdNumber(value: string): number {
  const trimmed = value.trim();
  const match = new RegExp('^e?(\\d+)$').exec(trimmed);
  return match !== null ? Number(match[1]) : -1;
}

export function isItemUnseen(item: BotItemInfo, seenEventId: string): boolean {
  return eventIdNumber(item.othersLastEventId) > eventIdNumber(seenEventId);
}

function activityAt(item: BotItemInfo, now: number): number {
  return item.snoozedUntil > 0 && item.snoozedUntil <= now
    ? Math.max(item.lastActivityAt, item.snoozedUntil) : item.lastActivityAt;
}

/**
 * Stale is derived, never a status: host shared rule `Dn` applies the same `staleDays` to
 * planned/working/waiting only (needs_you never goes stale) and keeps items with a live worker,
 * an active automation or an open/draft PR out of it.
 */
function isStale(item: BotItemInfo, staleDays: number | null, now: number): boolean {
  if (staleDays === null || isSnoozed(item, now)) {
    return false;
  }
  if (item.status !== ITEM_STATUS_PLANNED && item.status !== ITEM_STATUS_WORKING
    && item.status !== ITEM_STATUS_WAITING) {
    return false;
  }
  return now - activityAt(item, now) >= staleDays * DAY_MS && !item.hasLiveWorker;
}

export function groupOf(item: BotItemInfo, staleDays: number | null, now: number): string {
  if (item.status === ITEM_STATUS_DONE || item.status === ITEM_STATUS_CANCELED) {
    return GROUP_CLOSED;
  }
  if (isSnoozed(item, now)) {
    return GROUP_SNOOZED;
  }
  return isStale(item, staleDays, now) ? GROUP_STALE : item.status;
}

function groupTitle(id: string): string {
  if (id === GROUP_SNOOZED) {
    return '已暂缓';
  }
  if (id === GROUP_STALE) {
    return '长期无活动';
  }
  if (id === GROUP_CLOSED) {
    return '已关闭';
  }
  return statusLabel(id);
}

function groupCollapsed(id: string): boolean {
  const folded = id === GROUP_SNOOZED || id === GROUP_STALE || id === GROUP_CLOSED || id === 'planned';
  return folded;
}

// ---- requests ----

class OwnerListRequest {
  botId: string = '';
}

class OwnerShowRequest {
  item: string = '';
  newest?: boolean;
}

class OwnerCommentRequest {
  item: string = '';
  text: string = '';
  questionId?: string;
  plain?: boolean;
}

class OwnerStatusRequest {
  items: string[] = [];
  status: string = '';
  comment?: string;
  note?: string;
}

// ---- reads ----

/** One bot's inbox: every open item, one Closed page, grouped the way the desktop groups them. */
export async function readBotItems(service: ConnectionService, hostId: string, botId: string,
  options: BotItemsOptions): Promise<BotItemsPageInfo> {
  const request = new OwnerListRequest();
  request.botId = botId;
  const result = await itemsCall<ListSource>(service, hostId, 'bots.items.owner.list', request);
  const page = new BotItemsPageInfo();
  const sources = result.items !== undefined && result.items !== null ? result.items : [];
  const groups: BotItemGroupInfo[] = [];
  const ids: string[] = [GROUP_NEEDS_YOU, GROUP_WORKING, GROUP_WAITING, GROUP_PLANNED,
    GROUP_SNOOZED, GROUP_STALE, GROUP_CLOSED];
  for (let i = 0; i < ids.length; i++) {
    const group = new BotItemGroupInfo();
    group.id = ids[i];
    group.title = groupTitle(ids[i]);
    group.collapsed = groupCollapsed(ids[i]);
    groups.push(group);
  }
  const seenEventId = textOf(result.seenEventId);
  page.seenEventId = seenEventId;
  for (let i = 0; i < sources.length; i++) {
    const item = parseBotItem(sources[i]);
    const groupId = groupOf(item, options.staleDays, options.now);
    let target = groups[groups.length - 1];
    for (let g = 0; g < groups.length; g++) {
      if (groups[g].id === groupId) {
        target = groups[g];
      }
    }
    target.items.push(item);
    page.total++;
    if (groupId === GROUP_NEEDS_YOU) {
      page.needsYou++;
    }
  }
  for (let g = 0; g < groups.length; g++) {
    const rows = groups[g].items;
    const snoozedGroup = groups[g].id === GROUP_SNOOZED;
    rows.sort((a: BotItemInfo, b: BotItemInfo): number => {
      if (snoozedGroup) {
        return a.snoozedUntil - b.snoozedUntil;
      }
      const unseenA = isItemUnseen(a, seenEventId) ? 1 : 0;
      const unseenB = isItemUnseen(b, seenEventId) ? 1 : 0;
      if (unseenA !== unseenB) {
        return unseenB - unseenA;
      }
      return activityAt(b, options.now) - activityAt(a, options.now);
    });
    groups[g].items = rows;
    if (rows.length === 0) {
      groups[g].collapsed = true;
    }
  }
  page.groups = groups;
  return page;
}

/** One item and its event page (oldest first). */
export async function readBotItem(service: ConnectionService, hostId: string,
  itemUid: string, newest: boolean = false): Promise<BotItemDetailInfo> {
  const request = new OwnerShowRequest();
  request.item = itemUid;
  if (newest) {
    request.newest = true;
  }
  const result = await itemsCall<ShowSource>(service, hostId, 'bots.items.owner.show', request);
  const detail = new BotItemDetailInfo();
  detail.item = parseBotItem(result.item);
  const events = result.events !== undefined && result.events !== null ? result.events : [];
  for (let i = 0; i < events.length; i++) {
    detail.events.push(parseEvent(events[i]));
  }
  return detail;
}

// ---- writes ----

/** Changes one or many items' status; a Cancel needs a reason, Needs you may carry a comment. */
export async function setBotItemStatus(service: ConnectionService, hostId: string,
  uids: string[], status: string, note: string): Promise<void> {
  const request = new OwnerStatusRequest();
  request.items = uids;
  request.status = status;
  if (note.length > 0) {
    request.note = note;
  }
  await itemsCall<StatusReplySource>(service, hostId, 'bots.items.owner.status', request);
}

/** Posts a comment, or answers the agent's ask when `questionId` is set. */
export async function commentBotItem(service: ConnectionService, hostId: string, itemUid: string,
  text: string, questionId: string): Promise<void> {
  const request = new OwnerCommentRequest();
  request.item = itemUid;
  request.text = text;
  if (questionId.length > 0) {
    request.questionId = questionId;
  } else {
    request.plain = true;
  }
  await itemsCall<Object>(service, hostId, 'bots.items.owner.comment', request);
}

class OwnerSnoozeEntry {
  item: string = '';
  othersLastEventId: string = '';
}

class OwnerSnoozeRequest {
  items: OwnerSnoozeEntry[] = [];
  until: number | null = null;
}

/** `until` is a Unix ms instant, or null to bring a snoozed item back now. */
export async function snoozeBotItem(service: ConnectionService, hostId: string,
  item: BotItemInfo, until: number | null): Promise<void> {
  const entry = new OwnerSnoozeEntry();
  entry.item = item.uid;
  entry.othersLastEventId = item.othersLastEventId;
  const request = new OwnerSnoozeRequest();
  request.items = [entry];
  request.until = until;
  await itemsCall<Object>(service, hostId, 'bots.items.owner.snooze', request);
}

class OwnerOpenedRequest {
  botId: string = '';
  seenEventId?: string;
}

/** Marks the bot's items read up to `seenEventId`; a version before it would mark all read. */
export async function markBotItemsOpened(service: ConnectionService, hostId: string,
  botId: string, seenEventId: string): Promise<void> {
  if (seenEventId.length === 0) {
    return;
  }
  const request = new OwnerOpenedRequest();
  request.botId = botId;
  request.seenEventId = seenEventId;
  await itemsCall<Object>(service, hostId, 'bots.items.owner.opened', request);
}

// ---- snooze presets (the desktop's own: Later today / Tomorrow / Monday) ----

export const SNOOZE_LATER_TODAY: string = 'later';
export const SNOOZE_TOMORROW: string = 'tomorrow';
export const SNOOZE_MONDAY: string = 'monday';

const SNOOZE_MAX_MS: number = 366 * DAY_MS;
const SNOOZE_EVENING_HOUR: number = 17;
const SNOOZE_LATER_HOUR: number = 18;
const SNOOZE_MORNING_HOUR: number = 9;

function atHour(day: Date, hour: number): number {
  const copy = new Date(day.getTime());
  copy.setHours(hour, 0, 0, 0);
  return copy.getTime();
}

function addDays(day: Date, days: number): Date {
  const copy = new Date(day.getTime());
  copy.setDate(copy.getDate() + days);
  return copy;
}

/** The instant a preset means, from now. Later today is 18:00, or three hours on past 17:00. */
export function snoozeUntil(preset: string, now: number): number {
  const today = new Date(now);
  if (preset === SNOOZE_TOMORROW) {
    return atHour(addDays(today, 1), SNOOZE_MORNING_HOUR);
  }
  if (preset === SNOOZE_MONDAY) {
    // getDay: 0 Sunday … 6 Saturday; a Monday snooze on a Monday means next Monday.
    const delta = ((8 - today.getDay()) % 7) || 7;
    return atHour(addDays(today, delta), SNOOZE_MORNING_HOUR);
  }
  if (today.getHours() < SNOOZE_EVENING_HOUR) {
    return atHour(today, SNOOZE_LATER_HOUR);
  }
  return Math.min(now + 3 * 60 * 60 * 1000, now + SNOOZE_MAX_MS);
}

const MONTHS: string[] = ['1月', '2月', '3月', '4月', '5月', '6月', '7月', '8月', '9月', '10月',
  '11月', '12月'];
const WEEKDAYS: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];

function clockText(at: number): string {
  const date = new Date(at);
  const minutes = date.getMinutes();
  const mm = minutes < 10 ? '0' + minutes : '' + minutes;
  return date.getHours() + ':' + mm;
}

function sameDay(a: Date, b: Date): boolean {
  return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth()
    && a.getDate() === b.getDate();
}

/** "18:00" today, "明天 9:00", "周四 9:00" within a week, "12月3日 9:00" after. */
export function snoozeUntilLabel(at: number, now: number): string {
  const date = new Date(at);
  const today = new Date(now);
  if (sameDay(date, today)) {
    return clockText(at);
  }
  if (sameDay(date, addDays(today, 1))) {
    return '明天 ' + clockText(at);
  }
  const days = Math.round((atHour(date, 0) - atHour(today, 0)) / DAY_MS);
  if (days > 0 && days < 7) {
    return WEEKDAYS[date.getDay()] + ' ' + clockText(at);
  }
  return MONTHS[date.getMonth()] + date.getDate() + '日 ' + clockText(at);
}
