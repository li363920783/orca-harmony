/**
 * Home todo list: pure helpers shared by the home API and the Node self-check.
 * No `.ets` imports so `node scripts/verify-home-items.mjs` can run it directly.
 */

export const HOME_ITEMS_LIMIT: number = 8;

export class HomeItemReplyInfo {
  label: string = '';
  detail: string = '';
  recommended: boolean = false;
}

export class HomeItemDecisionInfo {
  question: string = '';
  replies: HomeItemReplyInfo[] = [];
  multi: boolean = false;
}

export class HomeItemRow {
  uid: string = '';
  botId: string = '';
  botName: string = '';
  hostId: string = '';
  number: number = 0;
  title: string = '';
  status: string = '';
  questionId: string = '';
  questionText: string = '';
  questionGist: string = '';
  waitText: string = '';
  description: string = '';
  doneMeans: string = '';
  closeNote: string = '';
  snoozedUntil: number = 0;
  lastActivityAt: number = 0;
  unseen: boolean = false;
  decisions: HomeItemDecisionInfo[] = [];
  summary: string = '';
}

export function isHomeOpenStatus(status: string): boolean {
  return status === 'planned' || status === 'working' || status === 'waiting' || status === 'needs_you';
}

function homeStatusLabel(status: string): string {
  if (status === 'planned') {
    return '计划中';
  }
  if (status === 'working') {
    return '进行中';
  }
  if (status === 'waiting') {
    return '等待中';
  }
  if (status === 'needs_you') {
    return '待你处理';
  }
  if (status === 'done') {
    return '已完成';
  }
  if (status === 'canceled') {
    return '已取消';
  }
  return status;
}

function firstLine(text: string, max: number): string {
  const trimmed = text.trim();
  if (trimmed.length === 0) {
    return '';
  }
  const line = trimmed.split('\n')[0].trim();
  return line.length > max ? line.slice(0, max) + '…' : line;
}

/** One-line hint shown under a home todo: the live ask first, then wait text, then description. */
export function homeItemSummary(questionGist: string, questionText: string, waitText: string,
  description: string, status: string): string {
  const gist = firstLine(questionGist, 80);
  if (gist.length > 0) {
    return gist;
  }
  const question = firstLine(questionText, 80);
  if (question.length > 0) {
    return question;
  }
  const wait = firstLine(waitText, 80);
  if (wait.length > 0) {
    return wait;
  }
  const desc = firstLine(description, 80);
  if (desc.length > 0) {
    return desc;
  }
  return homeStatusLabel(status);
}

function homePriority(status: string, unseen: boolean): number {
  if (status === 'needs_you') {
    return 0;
  }
  if (unseen) {
    return 1;
  }
  if (isHomeOpenStatus(status)) {
    return 2;
  }
  return 3;
}

/** Open, non-snoozed todos: needs_you first, then unseen, then newest activity. */
export function rankHomeItems(rows: HomeItemRow[], now: number, limit: number = HOME_ITEMS_LIMIT): HomeItemRow[] {
  const kept: HomeItemRow[] = [];
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    if (!isHomeOpenStatus(row.status)) {
      continue;
    }
    if (row.snoozedUntil > now) {
      continue;
    }
    kept.push(row);
  }
  kept.sort((a: HomeItemRow, b: HomeItemRow): number => {
    const pa = homePriority(a.status, a.unseen);
    const pb = homePriority(b.status, b.unseen);
    if (pa !== pb) {
      return pa - pb;
    }
    if (a.lastActivityAt !== b.lastActivityAt) {
      return b.lastActivityAt - a.lastActivityAt;
    }
    return a.uid < b.uid ? -1 : (a.uid > b.uid ? 1 : 0);
  });
  return kept.slice(0, limit);
}

/** Replaces one bot's rows in the home list and re-ranks the rest. */
export function mergeBotHomeItems(existing: HomeItemRow[], botId: string, fresh: HomeItemRow[],
  now: number, limit: number = HOME_ITEMS_LIMIT): HomeItemRow[] {
  const combined: HomeItemRow[] = [];
  for (let i = 0; i < existing.length; i++) {
    if (existing[i].botId !== botId) {
      combined.push(existing[i]);
    }
  }
  for (let i = 0; i < fresh.length; i++) {
    combined.push(fresh[i]);
  }
  return rankHomeItems(combined, now, limit);
}

/** Same wording as the detail page's quick replies. */
export function homeReplyText(row: HomeItemRow, decisionIndex: number, replyIndex: number): string {
  if (decisionIndex < 0 || decisionIndex >= row.decisions.length) {
    return '';
  }
  const decision = row.decisions[decisionIndex];
  if (replyIndex < 0 || replyIndex >= decision.replies.length) {
    return '';
  }
  const label = decision.replies[replyIndex].label;
  return row.decisions.length > 1 ? decision.question + ' → ' + label : label;
}
