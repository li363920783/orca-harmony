/**
 * Pure copy/layout helpers shared by the Android-aligned home, bot panel and chat tool rows.
 * No ArkUI imports so `node scripts/verify-android-layout.mjs` can run it directly.
 */

export class ToolRunEntry {
  name: string = '';
  failed: boolean = false;
}

const MAX_LINE: number = 120;

export function flattenLine(raw: string): string {
  const trimmed: string = raw.trim();
  if (trimmed.length === 0) {
    return '';
  }
  let out: string = '';
  for (let i = 0; i < trimmed.length; i++) {
    const c: string = trimmed.charAt(i);
    if (c === '\n' || c === '\r' || c === '\t') {
      if (out.length > 0 && out.charAt(out.length - 1) !== ' ') {
        out += ' ';
      }
      continue;
    }
    out += c;
  }
  out = out.replace(/\s+/g, ' ').trim();
  return out.length > MAX_LINE ? out.substring(0, MAX_LINE) + '…' : out;
}

/** `3 秒`, `1 分 5 秒`, `2 小时 3 分`; under one second is omitted (Android ToolLine parity). */
export function formatToolDuration(ms: number): string {
  if (ms <= 0 || ms < 1000) {
    return '';
  }
  const totalSeconds: number = Math.floor(ms / 1000);
  if (totalSeconds < 60) {
    return totalSeconds + ' 秒';
  }
  const minutes: number = Math.floor(totalSeconds / 60);
  const seconds: number = totalSeconds % 60;
  if (minutes < 60) {
    return seconds > 0 ? minutes + ' 分 ' + seconds + ' 秒' : minutes + ' 分';
  }
  const hours: number = Math.floor(minutes / 60);
  const rest: number = minutes % 60;
  return rest > 0 ? hours + ' 小时 ' + rest + ' 分' : hours + ' 小时';
}

const INPUT_KEYS: string[] = ['command', 'cmd', 'query', 'pattern', 'url', 'path', 'file_path', 'filePath',
  'title', 'description', 'prompt'];

/** Key command/path for the collapsed one-line tool row; `{}` / empty input reads empty. */
export function toolCommandSummary(inputJson: string): string {
  if (inputJson.length === 0) {
    return '';
  }
  try {
    const parsed: Object = JSON.parse(inputJson) as Object;
    if (parsed === null || parsed === undefined) {
      return '';
    }
    const rec: Record<string, Object> = parsed as Record<string, Object>;
    for (let i = 0; i < INPUT_KEYS.length; i++) {
      const value: Object | undefined = rec[INPUT_KEYS[i]];
      if (value !== undefined && value !== null && typeof value === 'string' && (value as string).length > 0) {
        return flattenLine(value as string);
      }
    }
    const keys: string[] = Object.keys(rec);
    if (keys.length === 0) {
      return '';
    }
    const first: Object | undefined = rec[keys[0]];
    if (first !== undefined && first !== null && typeof first === 'string') {
      return flattenLine(first as string);
    }
  } catch (err) {
    return flattenLine(inputJson);
  }
  return '';
}

export const TOOL_CAT_COMMAND: string = 'command';
export const TOOL_CAT_READ: string = 'read';
export const TOOL_CAT_SEARCH: string = 'search';
export const TOOL_CAT_LIST: string = 'list';
export const TOOL_CAT_EDIT: string = 'edit';
export const TOOL_CAT_WEB: string = 'web';
export const TOOL_CAT_BROWSER: string = 'browser';
export const TOOL_CAT_MCP: string = 'mcp';
export const TOOL_CAT_AGENT: string = 'agent';
export const TOOL_CAT_TODO: string = 'todo';
export const TOOL_CAT_OTHER: string = 'other';

export function toolCategoryOf(name: string): string {
  const lower: string = name.toLowerCase();
  if (lower.indexOf('bash') >= 0 || lower.indexOf('terminal') >= 0 || lower.indexOf('shell') >= 0
    || lower.indexOf('exec') >= 0 || lower.indexOf('command') >= 0 || lower === 'run') {
    return TOOL_CAT_COMMAND;
  }
  if (lower.indexOf('write') >= 0 || lower.indexOf('edit') >= 0 || lower.indexOf('patch') >= 0
    || lower.indexOf('apply_diff') >= 0) {
    return TOOL_CAT_EDIT;
  }
  if (lower.indexOf('webfetch') >= 0 || lower.indexOf('web_search') >= 0 || lower.indexOf('websearch') >= 0
    || lower.indexOf('fetch') >= 0) {
    return TOOL_CAT_WEB;
  }
  if (lower.indexOf('browser') >= 0 || lower.indexOf('playwright') >= 0) {
    return TOOL_CAT_BROWSER;
  }
  if (lower.indexOf('grep') >= 0 || lower.indexOf('glob') >= 0 || lower.indexOf('search') >= 0) {
    return TOOL_CAT_SEARCH;
  }
  if (lower.indexOf('ls') === 0 || lower.indexOf('list') >= 0 || lower.indexOf('dir') >= 0) {
    return TOOL_CAT_LIST;
  }
  if (lower.indexOf('read') >= 0 || lower.indexOf('view') >= 0) {
    return TOOL_CAT_READ;
  }
  if (lower.indexOf('mcp') >= 0) {
    return TOOL_CAT_MCP;
  }
  if (lower.indexOf('todo') >= 0 || lower.indexOf('plan') >= 0) {
    return TOOL_CAT_TODO;
  }
  if (lower.indexOf('agent') >= 0 || lower.indexOf('subagent') >= 0 || lower.indexOf('task') >= 0) {
    return TOOL_CAT_AGENT;
  }
  return TOOL_CAT_OTHER;
}

function categoryClause(category: string, count: number, live: boolean): string {
  if (category === TOOL_CAT_COMMAND) {
    return (live ? '正在运行 ' : '已运行 ') + count + ' 条命令';
  }
  if (category === TOOL_CAT_READ) {
    return (live ? '正在读取 ' : '已读取 ') + count + ' 个文件';
  }
  if (category === TOOL_CAT_SEARCH) {
    return '已搜索 ' + count + ' 次';
  }
  if (category === TOOL_CAT_LIST) {
    return '已列出 ' + count + ' 个目录';
  }
  if (category === TOOL_CAT_EDIT) {
    return '已编辑 ' + count + ' 个文件';
  }
  if (category === TOOL_CAT_WEB) {
    return '已搜索网页 ' + count + ' 次';
  }
  if (category === TOOL_CAT_BROWSER) {
    return '已使用浏览器 ' + count + ' 次';
  }
  if (category === TOOL_CAT_MCP) {
    return '已使用 ' + count + ' 个集成';
  }
  if (category === TOOL_CAT_AGENT) {
    return '已运行 ' + count + ' 个子智能体';
  }
  if (category === TOOL_CAT_TODO) {
    return '已更新计划 ' + count + ' 次';
  }
  return '已使用 ' + count + ' 个工具';
}

/** Android ToolRun sentence: first-use categories, settled/live wording, duration and failure marks. */
export function toolRunSentence(entries: ToolRunEntry[], live: boolean, durationMs: number): string {
  const counts: Map<string, number> = new Map<string, number>();
  const order: string[] = [];
  let failed: number = 0;
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].failed) {
      failed++;
    }
    const category: string = toolCategoryOf(entries[i].name);
    const previous: number | undefined = counts.get(category);
    if (previous === undefined) {
      order.push(category);
      counts.set(category, 1);
    } else {
      counts.set(category, previous + 1);
    }
  }
  if (order.length === 0) {
    return '';
  }
  const parts: string[] = [];
  for (let i = 0; i < order.length; i++) {
    const count: number | undefined = counts.get(order[i]);
    parts.push(categoryClause(order[i], count === undefined ? 0 : count, live));
  }
  let label: string = parts.join('、');
  if (failed > 0) {
    label += ' · ' + failed + ' 个失败';
  }
  const duration: string = formatToolDuration(durationMs);
  if (duration.length > 0) {
    label += ' · ' + duration;
  }
  return label;
}

export const ITEM_GROUP_ORDER: string[] = ['needs_you', 'working', 'waiting', 'planned', 'snoozed', 'stale', 'closed'];

/** Android zh labels: 需要你 / 进行中 / 等待中 / 已计划 / 已暂缓 / 长期无活动 / 已关闭. */
export function itemGroupTitle(id: string): string {
  if (id === 'needs_you') {
    return '需要你';
  }
  if (id === 'working') {
    return '进行中';
  }
  if (id === 'waiting') {
    return '等待中';
  }
  if (id === 'planned') {
    return '已计划';
  }
  if (id === 'snoozed') {
    return '已暂缓';
  }
  if (id === 'stale') {
    return '长期无活动';
  }
  if (id === 'closed') {
    return '已关闭';
  }
  return id;
}

export function itemStatusText(status: string): string {
  if (status === 'planned') {
    return '已计划';
  }
  if (status === 'working') {
    return '进行中';
  }
  if (status === 'waiting') {
    return '等待中';
  }
  if (status === 'needs_you') {
    return '需要你';
  }
  if (status === 'done') {
    return '已完成';
  }
  if (status === 'canceled') {
    return '已取消';
  }
  return status;
}

/** Android panel folds planned/snoozed/stale/closed by default; live groups start open. */
export function itemGroupFoldedByDefault(id: string): boolean {
  return id === 'planned' || id === 'snoozed' || id === 'stale' || id === 'closed';
}

/** Agent list row preview: `toolName: toolInput` while working/needs-you, else the last reply. */
export function agentRowPreview(toolName: string, toolInput: string, lastAssistantMessage: string,
  prompt: string): string {
  if (toolName.length > 0) {
    const target: string = flattenLine(toolInput);
    return target.length > 0 ? toolName + ': ' + target : toolName;
  }
  const reply: string = flattenLine(lastAssistantMessage);
  if (reply.length > 0) {
    return reply;
  }
  return flattenLine(prompt);
}

/** Bot card activity line: live worker count, then open asks, then the latest preview. */
export function botActivityLine(workingCount: number, needsYou: number, preview: string,
  fallback: string): string {
  if (workingCount > 0) {
    return workingCount + ' 个工作中';
  }
  if (needsYou > 0) {
    return needsYou + ' 个需要你';
  }
  const line: string = flattenLine(preview);
  return line.length > 0 ? line : fallback;
}