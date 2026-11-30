/**
 * Bot settings the other modules don't cover: Look around, Tidy-up, stale days, Memory, and Skills.
 * Calls resolve the same way botApi does: the primary client, a directly paired host's own client,
 * or the primary client with `executionHost` for a relayed server.
 */
import { ConnectionService } from './ConnectionService';
import { OrcaRpcClient } from '../protocol/rpc';
import { BotTidyUpUpdate, BotUpdates, updateBot } from './botApi';

export const LOOK_AROUND_EVERY_CHOICES: string[] = ['every-4h', 'every-2h', 'twice-daily', 'mornings'];
export const LOOK_AROUND_FOCUS_MAX_LENGTH: number = 500;

export const TIDY_UP_EVERY_CHOICES: string[] = ['night', 'week'];

/** The stale-day choices `bots.update` accepts; 'never' turns the sweep off. */
export const STALE_DAY_CHOICES: string[] = ['3', '5', '7', '14'];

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

async function settingsCall<T>(service: ConnectionService, hostId: string,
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

function stringArray(value: string[] | null | undefined): string[] {
  return value !== undefined && value !== null ? value : [];
}

export function lookAroundEveryLabel(value: string): string {
  if (value === 'every-2h') {
    return '每 2 小时，8:00–20:00';
  }
  if (value === 'twice-daily') {
    return '每天两次，8:00 和 13:00';
  }
  if (value === 'mornings') {
    return '每天早上 8:00';
  }
  return '每 4 小时，8:00–20:00';
}

export function tidyUpEveryLabel(value: string): string {
  return value === 'week' ? '每周一次，凌晨 3 点后' : '每晚凌晨 3 点后';
}

export function staleDayLabel(value: string): string {
  if (value === 'never') {
    return '永不';
  }
  return (value.length > 0 ? value : '5') + ' 天';
}

// ---- Look around ----

class LookAroundSetRequest {
  botId: string = '';
  on: boolean = true;
  every: string = 'every-4h';
  weekdaysOnly: boolean = true;
  focus: string = '';
}

class BotIdRequest {
  botId: string = '';
}

/** `bots.lookAround.set` takes each field whole here, so an owner's edit never leaves one out. */
export async function setLookAround(service: ConnectionService, hostId: string, botId: string,
  on: boolean, every: string, weekdaysOnly: boolean, focus: string): Promise<void> {
  const request = new LookAroundSetRequest();
  request.botId = botId;
  request.on = on;
  request.every = every;
  request.weekdaysOnly = weekdaysOnly;
  request.focus = focus.length > LOOK_AROUND_FOCUS_MAX_LENGTH
    ? focus.substring(0, LOOK_AROUND_FOCUS_MAX_LENGTH) : focus;
  await settingsCall<Object>(service, hostId, 'bots.lookAround.set', request);
}

export async function lookNow(service: ConnectionService, hostId: string, botId: string): Promise<void> {
  const request = new BotIdRequest();
  request.botId = botId;
  await settingsCall<Object>(service, hostId, 'bots.lookAround.lookNow', request);
}

// ---- Tidy-up ----

/** One topic a tidy-up filed lines into. */
export class TidyUpFiledInfo {
  topic: string = '';
  count: number = 0;
}

/** One tidy-up's summary, as `bots.tidyUp.get` sends it. */
export class TidyUpSummaryInfo {
  at: number = 0;
  tookMs: number = 0;
  chats: number = 0;
  /** Its History row, which Undo reverts; empty when only memory/ files changed. */
  rowId: string = '';
  learned: string[] = [];
  replaced: string[] = [];
  filed: TidyUpFiledInfo[] = [];
  moved: number = 0;
  merged: number = 0;
  undone: boolean = false;
}

export class TidyUpViewInfo {
  on: boolean = true;
  every: string = 'night';
  last: TidyUpSummaryInfo | undefined = undefined;
  running: boolean = false;
  /** Why it turned itself off after failing too often. */
  turnedOff: string = '';
  /** The last run's failure. */
  error: string = '';
}

interface TidyUpFiledSource {
  topic?: string;
  count?: number;
}

interface TidyUpSummarySource {
  at?: number;
  tookMs?: number;
  chats?: number;
  rowId?: string | null;
  learned?: string[];
  replaced?: string[];
  filed?: TidyUpFiledSource[];
  moved?: number;
  merged?: number;
  undone?: boolean;
}

interface TidyUpSettingSource {
  on?: boolean;
  every?: string;
}

interface TidyUpSource {
  setting?: TidyUpSettingSource;
  last?: TidyUpSummarySource | null;
  running?: boolean;
  turnedOff?: string | null;
  error?: string | null;
}

interface TidyUpReply {
  tidyUp?: TidyUpSource;
}

interface TidyUpUndoReply {
  undone?: boolean;
  tidyUp?: TidyUpSource;
}

export class TidyUpUndoResult {
  undone: boolean = false;
  view: TidyUpViewInfo = new TidyUpViewInfo();
}

function parseTidyUp(source: TidyUpSource | undefined): TidyUpViewInfo {
  const view = new TidyUpViewInfo();
  if (source === undefined) {
    return view;
  }
  const setting = source.setting;
  view.on = setting === undefined || setting.on !== false;
  view.every = setting !== undefined && textOf(setting.every).length > 0 ? textOf(setting.every) : 'night';
  view.running = boolOf(source.running);
  view.turnedOff = textOf(source.turnedOff);
  view.error = textOf(source.error);
  if (source.last !== undefined && source.last !== null) {
    const summary = new TidyUpSummaryInfo();
    const last = source.last;
    summary.at = numOf(last.at);
    summary.tookMs = numOf(last.tookMs);
    summary.chats = numOf(last.chats);
    summary.rowId = textOf(last.rowId);
    summary.learned = stringArray(last.learned);
    summary.replaced = stringArray(last.replaced);
    const filed = last.filed !== undefined && last.filed !== null ? last.filed : [];
    for (let i = 0; i < filed.length; i++) {
      const entry = new TidyUpFiledInfo();
      entry.topic = textOf(filed[i].topic);
      entry.count = numOf(filed[i].count);
      summary.filed.push(entry);
    }
    summary.moved = numOf(last.moved);
    summary.merged = numOf(last.merged);
    summary.undone = boolOf(last.undone);
    view.last = summary;
  }
  return view;
}

export async function readTidyUp(service: ConnectionService, hostId: string,
  botId: string): Promise<TidyUpViewInfo> {
  const request = new BotIdRequest();
  request.botId = botId;
  const reply = await settingsCall<TidyUpReply>(service, hostId, 'bots.tidyUp.get', request);
  return parseTidyUp(reply.tidyUp);
}

export async function tidyNow(service: ConnectionService, hostId: string, botId: string): Promise<void> {
  const request = new BotIdRequest();
  request.botId = botId;
  await settingsCall<Object>(service, hostId, 'bots.tidyUp.now', request);
}

class TidyUpUndoRequest {
  botId: string = '';
  rowId: string = '';
}

export async function undoTidy(service: ConnectionService, hostId: string, botId: string,
  rowId: string): Promise<TidyUpUndoResult> {
  const request = new TidyUpUndoRequest();
  request.botId = botId;
  request.rowId = rowId;
  const reply = await settingsCall<TidyUpUndoReply>(service, hostId, 'bots.tidyUp.undo', request);
  const result = new TidyUpUndoResult();
  result.undone = boolOf(reply.undone);
  result.view = parseTidyUp(reply.tidyUp);
  return result;
}

/** The setting is saved with the rest of the bot, so one write carries it. */
export async function saveTidyUpSetting(service: ConnectionService, hostId: string, botId: string,
  on: boolean, every: string): Promise<void> {
  const updates = new BotUpdates();
  const tidyUp = new BotTidyUpUpdate();
  tidyUp.on = on;
  tidyUp.every = every;
  updates.tidyUp = tidyUp;
  await updateBot(service, hostId, botId, updates);
}

// ---- Stale days ----

/** `itemsStale` is a number for the day choices and 'never' to turn the sweep off. */
export async function saveStaleDays(service: ConnectionService, hostId: string, botId: string,
  value: string): Promise<void> {
  const updates = new BotUpdates();
  updates.itemsStale = value === 'never' ? 'never' : Number(value);
  await updateBot(service, hostId, botId, updates);
}

// ---- Memory ----

export class MemoryLineInfo {
  line: string = '';
  /** The line as it reads after the change. */
  after: string = '';
}

export class MemoryRowInfo {
  id: string = '';
  at: number = 0;
  /** chat | kept | owner | bot | undo | tidy-up */
  byKind: string = '';
  /** Who outside spoke, for a chat row. */
  bySource: string = '';
  /** The chat it came from, when the host names it. */
  chat: string = '';
  added: MemoryLineInfo[] = [];
  removed: MemoryLineInfo[] = [];
  undoable: boolean = false;
}

export class MemoryEditResult {
  /** The fact was already there, word for word. */
  alreadyInMemory: boolean = false;
}

interface MemoryLineSource {
  line?: string;
  after?: string | null;
}

interface MemoryAuthorSource {
  kind?: string;
  source?: string | null;
}

interface MemoryChangeSource {
  added?: MemoryLineSource[];
  removed?: MemoryLineSource[];
}

interface MemoryRowSource {
  id?: string;
  at?: number;
  by?: MemoryAuthorSource;
  change?: MemoryChangeSource;
  undoable?: boolean;
  chat?: string | null;
}

interface MemoryHistoryReply {
  rows?: MemoryRowSource[];
}

interface MemoryEditReply {
  alreadyInMemory?: boolean;
}

function parseMemoryLines(list: MemoryLineSource[] | undefined): MemoryLineInfo[] {
  const out: MemoryLineInfo[] = [];
  const rows = list !== undefined && list !== null ? list : [];
  for (let i = 0; i < rows.length; i++) {
    const info = new MemoryLineInfo();
    info.line = textOf(rows[i].line);
    info.after = textOf(rows[i].after);
    out.push(info);
  }
  return out;
}

export async function readMemoryHistory(service: ConnectionService, hostId: string,
  botId: string): Promise<MemoryRowInfo[]> {
  const request = new BotIdRequest();
  request.botId = botId;
  const reply = await settingsCall<MemoryHistoryReply>(service, hostId, 'bots.memory.history', request);
  const rows = reply.rows !== undefined && reply.rows !== null ? reply.rows : [];
  const out: MemoryRowInfo[] = [];
  for (let i = 0; i < rows.length; i++) {
    const info = new MemoryRowInfo();
    const source = rows[i];
    info.id = textOf(source.id);
    info.at = numOf(source.at);
    info.byKind = source.by !== undefined && source.by !== null ? textOf(source.by.kind) : '';
    info.bySource = source.by !== undefined && source.by !== null ? textOf(source.by.source) : '';
    info.chat = textOf(source.chat);
    info.added = parseMemoryLines(source.change !== undefined && source.change !== null
      ? source.change.added : undefined);
    info.removed = parseMemoryLines(source.change !== undefined && source.change !== null
      ? source.change.removed : undefined);
    info.undoable = boolOf(source.undoable);
    out.push(info);
  }
  return out;
}

class MemoryEditRequest {
  botId: string = '';
  fact?: string;
  text: string = '';
}

/** Adds `text`, or rewords the fact whose words are `fact`. */
export async function editMemory(service: ConnectionService, hostId: string, botId: string,
  fact: string, text: string): Promise<MemoryEditResult> {
  const request = new MemoryEditRequest();
  request.botId = botId;
  request.text = text;
  if (fact.length > 0) {
    request.fact = fact;
  }
  const reply = await settingsCall<MemoryEditReply>(service, hostId, 'bots.memory.edit', request);
  const result = new MemoryEditResult();
  result.alreadyInMemory = boolOf(reply !== undefined && reply !== null ? reply.alreadyInMemory : false);
  return result;
}

class MemoryForgetRequest {
  botId: string = '';
  fact: string = '';
}

export async function forgetMemory(service: ConnectionService, hostId: string, botId: string,
  fact: string): Promise<void> {
  const request = new MemoryForgetRequest();
  request.botId = botId;
  request.fact = fact;
  await settingsCall<Object>(service, hostId, 'bots.memory.forget', request);
}

class MemoryUndoRequest {
  botId: string = '';
  id: string = '';
}

export async function undoMemory(service: ConnectionService, hostId: string, botId: string,
  id: string): Promise<void> {
  const request = new MemoryUndoRequest();
  request.botId = botId;
  request.id = id;
  await settingsCall<Object>(service, hostId, 'bots.memory.undo', request);
}

/** One fact of MEMORY.md, as the owner edits it. */
export class MemoryFactInfo {
  /** Its words, as `bots.memory.edit`/`forget` name it. */
  text: string = '';
  /** `YYYY-MM-DD`, when the line starts with one. */
  date: string = '';
  source: string = '';
}

const FACT_LINE: RegExp = new RegExp('^(\\s*[-*]\\s+)(.*)$');
const DATED_TEXT: RegExp = new RegExp('^(\\d{4}-\\d{2}-\\d{2})(?:\\s*[:\\u2013\\u2014-]\\s*|\\s+)(.*)$');
const NOT_A_FACT: RegExp = new RegExp('^(?:#{1,6}(?:\\s|$)|\\||<!--|[\\s*_=:-]+$)');
const SEED_INTRO: string = 'One line per fact, newest first. Longer notes go in memory/<topic>.md.';
const SOURCE_SEPARATOR: string = ' · from: ';

/** One fact per line of MEMORY.md, as the host reads it; code-fenced lines are never facts. */
export function parseMemoryFacts(text: string): MemoryFactInfo[] {
  const facts: MemoryFactInfo[] = [];
  const lines = text.split('\n');
  let inFence = false;
  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i];
    if (raw.trim().startsWith('```')) {
      inFence = !inFence;
      continue;
    }
    if (inFence) {
      continue;
    }
    const plain = raw.trim();
    if (plain.length === 0 || plain === SEED_INTRO || NOT_A_FACT.test(plain)) {
      continue;
    }
    const listed = FACT_LINE.exec(raw);
    let body = '';
    if (listed !== null) {
      body = listed[2] !== undefined ? listed[2].trim() : '';
    } else {
      body = plain;
    }
    if (body.length === 0) {
      continue;
    }
    const fact = new MemoryFactInfo();
    const dated = DATED_TEXT.exec(body);
    if (dated !== null) {
      fact.date = dated[1] !== undefined ? dated[1] : '';
      body = dated[2] !== undefined ? dated[2].trim() : body;
    }
    const at = body.lastIndexOf(SOURCE_SEPARATOR);
    if (at > 0) {
      fact.text = body.substring(0, at).trim();
      fact.source = body.substring(at + SOURCE_SEPARATOR.length).trim();
    } else {
      fact.text = body;
    }
    if (fact.text.length > 0) {
      facts.push(fact);
    }
  }
  return facts;
}

class MemoryFileRequest {
  worktree: string = '';
  relativePath: string = '';
}

interface MemoryTextReply {
  content?: string;
}

/** MEMORY.md itself, read from the bot's folder workspace. */
export async function readMemoryText(service: ConnectionService, hostId: string,
  folderWorkspaceId: string): Promise<string> {
  return await readHomeFile(service, hostId, folderWorkspaceId, 'MEMORY.md');
}

/** SOUL.md itself: the bot's character, as its own folder holds it. */
export async function readSoulText(service: ConnectionService, hostId: string,
  folderWorkspaceId: string): Promise<string> {
  return await readHomeFile(service, hostId, folderWorkspaceId, 'SOUL.md');
}

async function readHomeFile(service: ConnectionService, hostId: string,
  folderWorkspaceId: string, name: string): Promise<string> {
  const rpc = resolveRpc(service, hostId);
  const client = rpc.client;
  if (client === undefined) {
    throw new Error('未连接到电脑');
  }
  const request = new MemoryFileRequest();
  request.worktree = 'id:folder:' + folderWorkspaceId;
  request.relativePath = name;
  const reply = await client.call<MemoryTextReply>('files.read', request, rpc.executionHost);
  return textOf(reply.result.content);
}

// ---- Skills ----

export class SkillInfo {
  name: string = '';
  description: string = '';
  /** The agent folders that load it; empty when unknown. */
  loadedBy: string[] = [];
}

export class SkillProjectInfo {
  repoId: string = '';
  name: string = '';
  /** local | remote | missing */
  status: string = '';
  skillsDir: string = '';
  skills: SkillInfo[] = [];
}

export class SkillsScanInfo {
  projects: SkillProjectInfo[] = [];
  /** The bot's own skills, under skills/ in its home. */
  own: SkillInfo[] = [];
  ownDir: string = '';
  /** Skills kept in the agents' own folders instead. */
  agentOnly: SkillInfo[] = [];
}

class SkillsScanRequest {
  repoIds: string[] = [];
  botId: string = '';
}

interface SkillSource {
  name?: string;
  description?: string | null;
  loadedBy?: string[];
}

interface SkillProjectSource {
  repoId?: string;
  name?: string;
  status?: string;
  skillsDir?: string | null;
  skills?: SkillSource[];
}

interface OwnSkillsSource {
  skillsDir?: string;
  skills?: SkillSource[];
  agentOnly?: SkillSource[];
}

interface SkillsScanReply {
  projects?: SkillProjectSource[];
  own?: OwnSkillsSource;
}

function parseSkills(list: SkillSource[] | undefined): SkillInfo[] {
  const out: SkillInfo[] = [];
  const rows = list !== undefined && list !== null ? list : [];
  for (let i = 0; i < rows.length; i++) {
    const info = new SkillInfo();
    info.name = textOf(rows[i].name);
    info.description = textOf(rows[i].description);
    info.loadedBy = stringArray(rows[i].loadedBy);
    out.push(info);
  }
  return out;
}

/** Which projects' skills the bot loads, and its own; `repoIds` are the bot's linked projects. */
export async function scanSkills(service: ConnectionService, hostId: string, botId: string,
  repoIds: string[]): Promise<SkillsScanInfo> {
  const request = new SkillsScanRequest();
  request.repoIds = repoIds;
  request.botId = botId;
  const reply = await settingsCall<SkillsScanReply>(service, hostId, 'bots.skillProjects.scan', request);
  const scan = new SkillsScanInfo();
  const projects = reply.projects !== undefined && reply.projects !== null ? reply.projects : [];
  for (let i = 0; i < projects.length; i++) {
    const info = new SkillProjectInfo();
    info.repoId = textOf(projects[i].repoId);
    info.name = textOf(projects[i].name);
    info.status = textOf(projects[i].status);
    info.skillsDir = textOf(projects[i].skillsDir);
    info.skills = parseSkills(projects[i].skills);
    scan.projects.push(info);
  }
  if (reply.own !== undefined && reply.own !== null) {
    scan.ownDir = textOf(reply.own.skillsDir);
    scan.own = parseSkills(reply.own.skills);
    scan.agentOnly = parseSkills(reply.own.agentOnly);
  }
  return scan;
}
