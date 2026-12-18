/**
 * Pure token-usage aggregation for the phone's 使用情况 tab, plus its Node check.
 *
 * Definitions follow the host `usage.call` reply seen on host 1.4.313:
 * - Claude sends components only (no `totalTokens`): its total is input + output +
 *   cacheRead + cacheWrite, on both summary and breakdown rows.
 * - Codex, OpenCode and Muse send `totalTokens`; it wins over component sums.
 * - Host 1.4.313 maps only `7d`/`30d` to calendar windows; `1d` falls through to
 *   the host's 90-day default (`usage-calendar-range.ts`). "今天" therefore reads
 *   `getDaily` with `7d` and sums only the local today row; per-day model rows are
 *   not exposed by that host, so today carries a models gap note instead of 7d data.
 */

export const RANGE_TODAY: string = 'today';
export const RANGE_7D: string = '7d';
export const RANGE_30D: string = '30d';

export const PROVIDER_CLAUDE: string = 'claude';
export const PROVIDER_CODEX: string = 'codex';
export const PROVIDER_OPENCODE: string = 'opencode';
export const PROVIDER_MUSE: string = 'muse';

export const UNKNOWN_MODEL: string = '未知模型';

export class UsageProviderRef {
  id: string = '';
  prefix: string = '';
  label: string = '';

  constructor(id: string, prefix: string, label: string) {
    this.id = id;
    this.prefix = prefix;
    this.label = label;
  }
}

/** The four usage providers the host registers in `createUsageService`. */
export function usageProviders(): UsageProviderRef[] {
  return [
    new UsageProviderRef(PROVIDER_CLAUDE, 'claudeUsage', 'Claude'),
    new UsageProviderRef(PROVIDER_CODEX, 'codexUsage', 'Codex'),
    new UsageProviderRef(PROVIDER_OPENCODE, 'openCodeUsage', 'OpenCode'),
    new UsageProviderRef(PROVIDER_MUSE, 'museUsage', 'Muse')
  ];
}

export interface UsageSummarySource {
  inputTokens?: number | null;
  outputTokens?: number | null;
  cacheReadTokens?: number | null;
  cacheWriteTokens?: number | null;
  totalTokens?: number | null;
}

export interface UsageBreakdownSource {
  key?: string | null;
  label?: string | null;
  sessions?: number | null;
  turns?: number | null;
  events?: number | null;
  inputTokens?: number | null;
  outputTokens?: number | null;
  cacheReadTokens?: number | null;
  cacheWriteTokens?: number | null;
  totalTokens?: number | null;
}

/** One `getDaily` row: Claude sends four components, the other providers send totalTokens. */
export interface DailyUsageSource {
  day?: string | null;
  inputTokens?: number | null;
  cachedInputTokens?: number | null;
  outputTokens?: number | null;
  cacheReadTokens?: number | null;
  cacheWriteTokens?: number | null;
  reasoningOutputTokens?: number | null;
  totalTokens?: number | null;
}

export class ModelUsageRow {
  model: string = '';
  tokens: number = 0;
  sessions: number = 0;
}

export class UsageReport {
  rangeKey: string = RANGE_TODAY;
  totalTokens: number = 0;
  /** True when at least one provider answered the total query (0 is a valid answer). */
  answered: boolean = false;
  modelRows: ModelUsageRow[] = [];
  /** Non-empty only when nothing answered; the card shows this instead of a number. */
  problem: string = '';
  /** Non-empty when every model breakdown failed while the total still answered. */
  modelsProblem: string = '';
  /** Partial failures, per provider, while the rest of the report still answered. */
  warnings: string[] = [];
}

/** One provider's answers to `usage.call`, ready for assembly. */
export class ProviderUsageInput {
  id: string = '';
  label: string = '';
  totalAnswered: boolean = false;
  totalTokens: number = 0;
  totalError: string = '';
  breakdownAnswered: boolean = false;
  breakdownRows: UsageBreakdownSource[] = [];
  breakdownError: string = '';
  /** Known host gap (not a failure): shown once under models, never as a provider warning. */
  breakdownNote: string = '';
}

export function numOrZero(value: number | null | undefined): number {
  if (value === undefined || value === null || Number.isNaN(value) || !Number.isFinite(value)) {
    return 0;
  }
  return value;
}

export function textOr(value: string | null | undefined, fallback: string): string {
  if (value === undefined || value === null) {
    return fallback;
  }
  const trimmed = value.trim();
  return trimmed.length > 0 ? trimmed : fallback;
}

function hasNumber(value: number | null | undefined): boolean {
  return value !== undefined && value !== null && !Number.isNaN(value) && Number.isFinite(value);
}

/**
 * Host `range` for a phone range chip. Today asks for `7d` daily rows and filters to
 * today client-side: host 1.4.313 treats `1d` as its 90-day default.
 */
export function hostRangeFor(rangeKey: string): string {
  if (rangeKey === RANGE_30D) {
    return '30d';
  }
  return '7d';
}

/** Local calendar day key (`YYYY-MM-DD`), matching the host's daily row `day`. */
export function dayKeyOf(date: Date): string {
  const year = '' + date.getFullYear();
  const monthValue = date.getMonth() + 1;
  const dayValue = date.getDate();
  const month = monthValue < 10 ? '0' + monthValue : '' + monthValue;
  const day = dayValue < 10 ? '0' + dayValue : '' + dayValue;
  return year + '-' + month + '-' + day;
}

/** Tokens on one `getDaily` row; mirrors `providerSummaryTokens` for legacy providers. */
export function providerDailyTokens(providerId: string,
  row: DailyUsageSource): number {
  if (hasNumber(row.totalTokens)) {
    return numOrZero(row.totalTokens);
  }
  if (isClaudeProvider(providerId)) {
    return numOrZero(row.inputTokens) + numOrZero(row.outputTokens)
      + numOrZero(row.cacheReadTokens) + numOrZero(row.cacheWriteTokens);
  }
  return 0;
}

/** Sum one provider's daily rows whose `day` is the requested local day. */
export function todayTokensFromDaily(providerId: string, rows: DailyUsageSource[],
  todayKey: string): number {
  let total = 0;
  for (let i = 0; i < rows.length; i++) {
    if (textOr(rows[i].day, '') === todayKey) {
      total += providerDailyTokens(providerId, rows[i]);
    }
  }
  return total;
}

export function isClaudeProvider(providerId: string): boolean {
  return providerId === PROVIDER_CLAUDE;
}

/** Summary total: prefer the host's `totalTokens`; old Claude hosts only send components. */
export function providerSummaryTokens(providerId: string,
  summary: UsageSummarySource): number {
  if (hasNumber(summary.totalTokens)) {
    return numOrZero(summary.totalTokens);
  }
  if (isClaudeProvider(providerId)) {
    return numOrZero(summary.inputTokens) + numOrZero(summary.outputTokens)
      + numOrZero(summary.cacheReadTokens) + numOrZero(summary.cacheWriteTokens);
  }
  return 0;
}

/** Model row tokens: prefer the host's `totalTokens`; legacy Claude rows sum all components. */
export function providerBreakdownTokens(providerId: string,
  row: UsageBreakdownSource): number {
  if (hasNumber(row.totalTokens)) {
    return numOrZero(row.totalTokens);
  }
  if (isClaudeProvider(providerId)) {
    return numOrZero(row.inputTokens) + numOrZero(row.outputTokens)
      + numOrZero(row.cacheReadTokens) + numOrZero(row.cacheWriteTokens);
  }
  return 0;
}

export function sanitizeModelName(label: string | null | undefined): string {
  return textOr(label, UNKNOWN_MODEL);
}

/** Raw host breakdown rows -> model rows for one provider. */
export function modelRowsFromBreakdown(providerId: string,
  rows: UsageBreakdownSource[]): ModelUsageRow[] {
  const out: ModelUsageRow[] = [];
  for (let i = 0; i < rows.length; i++) {
    const source = rows[i];
    const row = new ModelUsageRow();
    const label = textOr(source.label, '');
    row.model = sanitizeModelName(label.length > 0 ? label : textOr(source.key, ''));
    row.tokens = providerBreakdownTokens(providerId, source);
    row.sessions = numOrZero(source.sessions);
    out.push(row);
  }
  return out;
}

/** Merge same-named models across providers, drop zero-token rows, sort high -> low. */
export function mergeModelRows(parts: ModelUsageRow[][]): ModelUsageRow[] {
  const merged: ModelUsageRow[] = [];
  for (let p = 0; p < parts.length; p++) {
    const rows = parts[p];
    for (let i = 0; i < rows.length; i++) {
      const row = rows[i];
      if (!(row.tokens > 0)) {
        continue;
      }
      const model = sanitizeModelName(row.model);
      let existing: ModelUsageRow | undefined = undefined;
      for (let j = 0; j < merged.length; j++) {
        if (merged[j].model === model) {
          existing = merged[j];
          break;
        }
      }
      if (existing !== undefined) {
        existing.tokens += row.tokens;
        existing.sessions += row.sessions;
      } else {
        const next = new ModelUsageRow();
        next.model = model;
        next.tokens = row.tokens;
        next.sessions = row.sessions;
        merged.push(next);
      }
    }
  }
  merged.sort((a: ModelUsageRow, b: ModelUsageRow): number => {
    if (b.tokens !== a.tokens) {
      return b.tokens - a.tokens;
    }
    return a.model < b.model ? -1 : (a.model > b.model ? 1 : 0);
  });
  return merged;
}

function pushUnique(list: string[], value: string): void {
  if (value.length === 0 || list.indexOf(value) >= 0) {
    return;
  }
  list.push(value);
}

/** Combine provider answers into the card's report, keeping partial failures visible. */
export function assembleUsageReport(rangeKey: string,
  inputs: ProviderUsageInput[]): UsageReport {
  const report = new UsageReport();
  report.rangeKey = rangeKey;
  let answeredCount = 0;
  const totalErrors: string[] = [];
  const breakdownErrors: string[] = [];
  const breakdownNotes: string[] = [];
  const parts: ModelUsageRow[][] = [];
  let breakdownAnsweredCount = 0;

  for (let i = 0; i < inputs.length; i++) {
    const input = inputs[i];
    if (input.totalAnswered) {
      answeredCount++;
      report.totalTokens += Math.max(0, numOrZero(input.totalTokens));
    } else if (input.totalError.length > 0) {
      pushUnique(totalErrors, input.totalError);
      pushUnique(report.warnings, input.label + '：' + input.totalError);
    }
    if (input.breakdownAnswered) {
      breakdownAnsweredCount++;
      parts.push(modelRowsFromBreakdown(input.id, input.breakdownRows));
    } else if (input.breakdownError.length > 0) {
      pushUnique(breakdownErrors, input.breakdownError);
      if (input.breakdownError !== input.totalError) {
        pushUnique(report.warnings, input.label + '：' + input.breakdownError);
      }
    } else if (input.breakdownNote.length > 0) {
      pushUnique(breakdownNotes, input.breakdownNote);
    }
  }

  report.answered = answeredCount > 0;
  if (!report.answered) {
    report.problem = totalErrors.length > 0
      ? totalErrors.join('；')
      : '没有可读取的 token 用量数据。';
    return report;
  }
  if (breakdownAnsweredCount > 0) {
    report.modelRows = mergeModelRows(parts);
  } else {
    const problems = breakdownErrors.concat(breakdownNotes);
    if (problems.length > 0) {
      report.modelsProblem = problems.join('；');
    }
  }
  return report;
}

function formatExactCount(value: number): string {
  const digits = '' + Math.max(0, Math.floor(value));
  let out = '';
  for (let i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 === 0) {
      out += ',';
    }
    out += digits.charAt(i);
  }
  return out;
}

/** Compact token count, same thresholds as desktop `formatUsageTokens`. */
export function formatTokenCount(value: number): string {
  const safe = Math.max(0, Math.floor(value));
  if (safe >= 1000000000) {
    return (safe / 1000000000).toFixed(1) + 'B';
  }
  if (safe >= 1000000) {
    return (safe / 1000000).toFixed(1) + 'M';
  }
  if (safe >= 1000) {
    return (safe / 1000).toFixed(1) + 'k';
  }
  return formatExactCount(safe);
}

export function formatExactTokens(value: number): string {
  return formatExactCount(value);
}
