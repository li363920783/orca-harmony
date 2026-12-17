/**
 * Chat detail design tokens and small helpers.
 *
 * Own palette lives here (color.json is shared and read-only for this page);
 * the main surfaces reuse the existing app.color resources so light/dark stay in step.
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { UIContext } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { ChatMessageView } from '../../orca/app/chatApi';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

/** Reading type: 15.5 / 23 is the 22–24 line-height the spec asks for. */
export const BODY_SIZE: number = 15.5;
export const BODY_LINE: number = 23;
export const REASON_SIZE: number = 13.5;
export const REASON_LINE: number = 20;
export const CODE_SIZE: number = 12.5;
export const CODE_LINE: number = 18;
export const META_SIZE: number = 10;
export const USER_MAX_WIDTH: string = '82%';
export const ROW_GAP: number = 9;

/** Synthetic role for a collapsed run of consecutive tool rows. */
export const TOOL_GROUP_ROLE: string = 'tool-group';

const CATEGORY_COMMAND: number = 0;
const CATEGORY_FILE: number = 1;
const CATEGORY_TOOL: number = 2;

/** Bash/terminal → commands, Read/Write/Edit → files, everything else → tools. */
function toolCategory(name: string): number {
  const lower = name.toLowerCase();
  if (lower.indexOf('bash') >= 0 || lower.indexOf('terminal') >= 0 || lower.indexOf('shell') >= 0
    || lower.indexOf('exec') >= 0 || lower.indexOf('command') >= 0 || lower.indexOf('run') >= 0) {
    return CATEGORY_COMMAND;
  }
  if (lower.indexOf('read') >= 0 || lower.indexOf('write') >= 0 || lower.indexOf('edit') >= 0
    || lower.indexOf('file') >= 0) {
    return CATEGORY_FILE;
  }
  return CATEGORY_TOOL;
}

/** One Chinese headline for a run: categories in first-use order, e.g. 已运行 5 条命令、已处理 2 个文件. */
function toolGroupLabel(members: ChatMessageView[]): string {
  const counts: number[] = [0, 0, 0];
  const order: number[] = [];
  let calls = 0;
  for (let i = 0; i < members.length; i++) {
    const member = members[i];
    if (member.role !== 'tool-call') {
      continue;
    }
    const category = toolCategory(member.toolName);
    if (counts[category] === 0) {
      order.push(category);
    }
    counts[category]++;
    calls++;
  }
  if (calls === 0) {
    return '已运行 ' + members.length + ' 条工具记录';
  }
  const parts: string[] = [];
  for (let i = 0; i < order.length; i++) {
    const category = order[i];
    const count = counts[category];
    if (category === CATEGORY_COMMAND) {
      parts.push('已运行 ' + count + ' 条命令');
    } else if (category === CATEGORY_FILE) {
      parts.push('已处理 ' + count + ' 个文件');
    } else {
      parts.push('已调用 ' + count + ' 个工具');
    }
  }
  return parts.join('、');
}

function copyReasoning(row: ChatMessageView, thinkMs: number): ChatMessageView {
  const copy = new ChatMessageView();
  copy.id = row.id;
  copy.role = row.role;
  copy.text = row.text;
  copy.timeMs = row.timeMs;
  copy.thinkMs = thinkMs;
  return copy;
}

/** Duration from this reasoning row to the next row with a later timestamp; 0 when unknown. */
function reasoningDuration(rows: ChatMessageView[], index: number): number {
  const start = rows[index].timeMs;
  if (start <= 0) {
    return 0;
  }
  for (let i = index + 1; i < rows.length; i++) {
    const next = rows[i].timeMs;
    if (next > start) {
      return next - start;
    }
  }
  return 0;
}

/**
 * Display transform: collapses runs of 2+ tool calls into one summary row and
 * stamps reasoning rows with a derived duration. Rows without either stay as-is.
 */
export function prepareChatRows(rows: ChatMessageView[]): ChatMessageView[] {
  const out: ChatMessageView[] = [];
  let i = 0;
  while (i < rows.length) {
    const row = rows[i];
    if (row.isRetry) {
      // Host parity: one run of retries draws only its newest row; anything else ends the run.
      let end = i;
      while (end < rows.length && rows[end].isRetry) {
        end++;
      }
      out.push(rows[end - 1]);
      i = end;
      continue;
    }
    if (row.isTool) {
      let end = i;
      while (end < rows.length && rows[end].isTool) {
        end++;
      }
      const members: ChatMessageView[] = [];
      let calls = 0;
      for (let k = i; k < end; k++) {
        members.push(rows[k]);
        if (rows[k].role === 'tool-call') {
          calls++;
        }
      }
      if (calls >= 2) {
        const group = new ChatMessageView();
        group.id = members[0].id + '-group';
        group.role = TOOL_GROUP_ROLE;
        group.isTool = true;
        group.groupMembers = members;
        group.groupLabel = toolGroupLabel(members);
        group.timeMs = members[0].timeMs;
        out.push(group);
      } else {
        for (let k = i; k < end; k++) {
          out.push(rows[k]);
        }
      }
      i = end;
      continue;
    }
    if (row.role === 'reasoning') {
      out.push(copyReasoning(row, reasoningDuration(rows, i)));
      i++;
      continue;
    }
    out.push(row);
    i++;
  }
  return out;
}

/** One display line of a structured mail body; quoted lines came from a `<<< >>>` block. */
export class MailLine {
  text: string = '';
  quoted: boolean = false;
  /** Bracketed host guidance ([Payload], [Reply], [Supported action]) renders lighter. */
  meta: boolean = false;
}

/** A parsed orchestration mail banner (host `formatMessageBanner`: From / Subject / body / Payload). */
export class ItemMail {
  source: string = '';
  handle: string = '';
  kind: string = '';
  subject: string = '';
  /** Item title from `Subject: … (item N "title")`, else the subject itself. */
  headline: string = '';
  /** Event summary before `(item N …)`, e.g. "Your owner canceled it". */
  eventLabel: string = '';
  itemNumber: string = '';
  lines: MailLine[] = [];
  payload: string = '';
}

/** Cheap check before parsing every row; the real parse still validates the structure. */
export function looksLikeMail(text: string): boolean {
  return text.indexOf('──── From:') >= 0 && text.indexOf('Subject: ') >= 0;
}

function parseFromField(field: string, mail: ItemMail): void {
  let rest = field.trim();
  const kindMatch = /\(([^()]+)\)\s*$/.exec(rest);
  if (kindMatch !== null) {
    mail.kind = kindMatch[1].trim();
    rest = rest.substring(0, kindMatch.index).trim();
  }
  const handleMatch = /\(([^()]+)\)\s*$/.exec(rest);
  if (handleMatch !== null) {
    mail.handle = handleMatch[1].trim();
    rest = rest.substring(0, handleMatch.index).trim();
  }
  const tag = rest.indexOf(' [');
  if (tag > 0) {
    rest = rest.substring(0, tag).trim();
  }
  mail.source = rest.length > 0 ? rest : 'MAIL';
}

function parseSubject(subject: string, mail: ItemMail): void {
  mail.subject = subject;
  const item = /^(.*?)\s*\(item\s+(\d+)\s+"([\s\S]*)"\)\s*$/.exec(subject);
  if (item !== null) {
    mail.eventLabel = item[1].trim();
    mail.itemNumber = item[2];
    mail.headline = item[3];
    return;
  }
  mail.headline = subject;
}

function pushLine(lines: MailLine[], text: string, quoted: boolean, meta: boolean): void {
  const line = new MailLine();
  line.text = text;
  line.quoted = quoted;
  line.meta = meta;
  lines.push(line);
}

/** Parse a host mail banner; null when the text is not one (ordinary chat text). */
export function parseItemMail(text: string): ItemMail | null {
  const rawLines = text.split('\n');
  let start = -1;
  for (let i = 0; i < rawLines.length; i++) {
    if (rawLines[i].trim().length > 0) {
      start = i;
      break;
    }
  }
  if (start < 0) {
    return null;
  }
  const header = rawLines[start].trim();
  if (header.indexOf('──── From:') !== 0) {
    return null;
  }
  let subjectIndex = -1;
  for (let i = start + 1; i < rawLines.length; i++) {
    const probe = rawLines[i].trim();
    if (probe.indexOf('────') === 0) {
      break;
    }
    if (probe.indexOf('Subject: ') === 0) {
      subjectIndex = i;
      break;
    }
  }
  if (subjectIndex < 0) {
    return null;
  }
  const mail = new ItemMail();
  const fromField = header.replace(/^─+\s*From:\s*/, '').replace(/\s*─+$/, '');
  parseFromField(fromField, mail);
  parseSubject(rawLines[subjectIndex].trim().substring('Subject: '.length).trim(), mail);

  let inQuote = false;
  for (let i = subjectIndex + 1; i < rawLines.length; i++) {
    const raw = rawLines[i];
    const trimmed = raw.trim();
    if (trimmed.indexOf('────') === 0) {
      break;
    }
    if (trimmed.indexOf('[Payload: ') === 0 && trimmed.endsWith(']')) {
      mail.payload = trimmed.substring('[Payload: '.length, trimmed.length - 1);
      continue;
    }
    if (inQuote) {
      const close = trimmed.indexOf('>>>');
      if (close >= 0) {
        const content = trimmed.substring(0, close).trim();
        if (content.length > 0) {
          pushLine(mail.lines, content, true, false);
        }
        inQuote = false;
      } else {
        pushLine(mail.lines, raw, true, false);
      }
      continue;
    }
    if (trimmed.indexOf('<<<') === 0) {
      const openEnd = trimmed.indexOf('<<<') + 3;
      const rest = trimmed.substring(openEnd);
      const close = rest.indexOf('>>>');
      if (close >= 0) {
        pushLine(mail.lines, rest.substring(0, close).trim(), true, false);
      } else {
        inQuote = true;
        const content = rest.trim();
        if (content.length > 0) {
          pushLine(mail.lines, content, true, false);
        }
      }
      continue;
    }
    const meta = trimmed.indexOf('[') === 0 && trimmed.endsWith(']');
    pushLine(mail.lines, raw, false, meta);
  }
  while (mail.lines.length > 0 && mail.lines[0].text.trim().length === 0) {
    mail.lines.shift();
  }
  while (mail.lines.length > 0 && mail.lines[mail.lines.length - 1].text.trim().length === 0) {
    mail.lines.pop();
  }
  return mail;
}

export function clockText(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const date = new Date(ms);
  const pad = (value: number): string => value < 10 ? '0' + value : '' + value;
  return pad(date.getHours()) + ':' + pad(date.getMinutes());
}

/** Host agent state → a short Chinese word for the header; empty state reads idle. */
export function stateLabel(state: string): string {
  if (state === 'working' || state === 'active') {
    return '运行中';
  }
  if (state === 'blocked' || state === 'permission') {
    return '等待审批';
  }
  if (state === 'waiting') {
    return '等待中';
  }
  if (state === 'done') {
    return '已完成';
  }
  return '空闲';
}

/** Tool summaries arrive with whitespace; one compact line is all the card shows. */
export function flattenText(value: string): string {
  const lines = value.split('\n');
  let out: string = '';
  for (let i = 0; i < lines.length; i++) {
    const part = lines[i].split('\r').join(' ').split('\t').join(' ').trim();
    if (part.length === 0) {
      continue;
    }
    out += (out.length > 0 ? ' ' : '') + part;
  }
  return out;
}

/** First non-empty line, tail-clipped for a collapsed headline. */
export function previewLine(value: string, max: number): string {
  const lines = value.split('\n');
  for (let i = 0; i < lines.length; i++) {
    const part = lines[i].trim();
    if (part.length === 0) {
      continue;
    }
    return part.length > max ? part.substring(0, max) + '…' : part;
  }
  return '';
}

export function sameMessageText(a: string, b: string): boolean {
  return a.trim() === b.trim();
}

/** Android's native quote: every non-empty line prefixed `> `, blank lines `>`, block ends `\n\n`. */
export function quoteBlock(text: string): string {
  const lines = text.split('\n');
  let out: string = '';
  for (let i = 0; i < lines.length; i++) {
    out += (lines[i].length > 0 ? '> ' + lines[i] : '>') + '\n';
  }
  return out + '\n';
}

/** Append a quote under whatever the draft already holds. */
export function withQuote(draft: string, text: string): string {
  const kept = draft.trimEnd();
  const quote = quoteBlock(text);
  return kept.length > 0 ? kept + '\n\n' + quote : quote;
}

/**
 * ForEach key. Non-tool rows carry the text length so a streamed reply rebuilds
 * its row; tool rows are final, so a stable key keeps their expand state.
 */
export function rowKey(m: ChatMessageView): string {
  if (m.role === TOOL_GROUP_ROLE) {
    return m.id + '|g|' + m.groupMembers.length + '|' + m.groupLabel;
  }
  if (m.isTool) {
    return m.id + '|t|' + m.role;
  }
  return m.id + '|' + m.role + '|' + m.text.length + '|' + m.thinkMs + '|i|' + m.images.length;
}

/** One glyph per tool outcome; keeps the compact card readable without a symbol font. */
export function toolGlyph(m: ChatMessageView): string {
  if (m.role === 'tool-error') {
    return '!';
  }
  if (m.toolName.indexOf('审批') >= 0 || m.toolName.indexOf('回答') >= 0) {
    return '?';
  }
  if (m.role === 'tool-result') {
    return '✓';
  }
  return '⚙';
}

export function copyText(value: string, ui: UIContext): void {
  const trimmed = value.trim();
  if (trimmed.length === 0) {
    return;
  }
  const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, trimmed);
  pasteboard.getSystemPasteboard().setData(data).then((): void => {
    ui.getPromptAction().showToast({ message: '已复制', duration: 1500 });
  }).catch((err: Error): void => {
    hilog.warn(DOMAIN, TAG, 'clipboard write failed: %{public}s', JSON.stringify(err));
  });
}