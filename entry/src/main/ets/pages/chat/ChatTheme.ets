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

/**
 * ForEach key. Non-tool rows carry the text length so a streamed reply rebuilds
 * its row; tool rows are final, so a stable key keeps their expand state.
 */
export function rowKey(m: ChatMessageView): string {
  if (m.isTool) {
    return m.id + '|t|' + m.role;
  }
  return m.id + '|' + m.role + '|' + m.text.length;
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