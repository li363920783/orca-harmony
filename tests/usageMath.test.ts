/**
 * Node check for usageMath.ts (run: node tests/usageMath.test.ts).
 * Synthetic values only; covers token definitions, range mapping, merge/sort and assembly.
 */
import assert from 'node:assert/strict';
import {
  assembleUsageReport,
  dayKeyOf,
  formatExactTokens,
  formatTokenCount,
  hostRangeFor,
  mergeModelRows,
  ModelUsageRow,
  modelRowsFromBreakdown,
  PROVIDER_CLAUDE,
  PROVIDER_CODEX,
  ProviderUsageInput,
  providerBreakdownTokens,
  providerSummaryTokens,
  RANGE_30D,
  RANGE_7D,
  RANGE_TODAY,
  todayTokensFromDaily,
  UNKNOWN_MODEL
} from '../entry/src/main/ets/orca/app/usageMath.ts';

// ---- host range mapping: today reads `7d` daily rows and filters to the local today ----
assert.equal(hostRangeFor(RANGE_TODAY), '7d');
assert.equal(hostRangeFor(RANGE_7D), '7d');
assert.equal(hostRangeFor(RANGE_30D), '30d');
assert.equal(dayKeyOf(new Date(2026, 11, 18, 23, 59)), '2026-12-18');
assert.equal(dayKeyOf(new Date(2026, 0, 5)), '2026-01-05');

// ---- getDaily today aggregation (host 1.4.313 has no 1d range) ----
const claudeDaily = [
  { day: '2026-12-17', inputTokens: 10, outputTokens: 1, cacheReadTokens: 100, cacheWriteTokens: 0 },
  { day: '2026-12-18', inputTokens: 500, outputTokens: 20, cacheReadTokens: 2000, cacheWriteTokens: 3 }
];
assert.equal(todayTokensFromDaily(PROVIDER_CLAUDE, claudeDaily, '2026-12-18'), 2523);
assert.equal(todayTokensFromDaily(PROVIDER_CLAUDE, claudeDaily, '2026-12-16'), 0);
const codexDaily = [
  { day: '2026-12-18', inputTokens: 100, cachedInputTokens: 50, outputTokens: 20, totalTokens: 170 }
];
assert.equal(todayTokensFromDaily(PROVIDER_CODEX, codexDaily, '2026-12-18'), 170);
assert.equal(todayTokensFromDaily(PROVIDER_CODEX, codexDaily, '2026-12-17'), 0);

// ---- token definitions ----
// New host: every provider sends totalTokens; it wins over component sums.
const claudeSummary = {
  inputTokens: 100,
  outputTokens: 50,
  cacheReadTokens: 1000,
  cacheWriteTokens: 20,
  totalTokens: 1170
};
assert.equal(providerSummaryTokens(PROVIDER_CLAUDE, claudeSummary), 1170);
// Older Claude host without totalTokens: fall back to the four-field sum.
const legacyClaudeSummary = { inputTokens: 100, outputTokens: 50, cacheReadTokens: 1000, cacheWriteTokens: 20 };
assert.equal(providerSummaryTokens(PROVIDER_CLAUDE, legacyClaudeSummary), 1170);
// Claude totalTokens from the host includes cache; do not recompute it.
assert.equal(providerSummaryTokens(PROVIDER_CLAUDE, { totalTokens: 5000 }), 5000);
assert.equal(providerSummaryTokens(PROVIDER_CODEX, { totalTokens: 900, inputTokens: 1 }), 900);
assert.equal(providerSummaryTokens(PROVIDER_CODEX, {}), 0);

assert.equal(providerBreakdownTokens(PROVIDER_CLAUDE, claudeSummary), 1170);
assert.equal(providerBreakdownTokens(PROVIDER_CLAUDE, legacyClaudeSummary), 1170);
assert.equal(providerBreakdownTokens(PROVIDER_CODEX, { totalTokens: 900 }), 900);

// ---- breakdown rows + merge/sort ----
const claudeRows = modelRowsFromBreakdown(PROVIDER_CLAUDE, [
  { key: 'claude-sonnet-4-5', label: 'claude-sonnet-4-5', sessions: 2, inputTokens: 100, outputTokens: 50, cacheReadTokens: 9000, totalTokens: 9150 },
  { key: 'claude-haiku-4-5', label: '', sessions: 1, inputTokens: 30, outputTokens: 10 },
  { key: 'claude-zero', label: 'claude-zero', inputTokens: 0, outputTokens: 0 }
]);
assert.equal(claudeRows[0].tokens, 9150);
assert.equal(claudeRows[1].model, 'claude-haiku-4-5');
assert.equal(claudeRows[1].tokens, 40);

const codexRows = modelRowsFromBreakdown(PROVIDER_CODEX, [
  { key: 'gpt-5', label: 'gpt-5', sessions: 4, totalTokens: 150 },
  { key: 'o3', totalTokens: 200 },
  { key: '', label: '', totalTokens: 50 }
]);
const merged = mergeModelRows([claudeRows, codexRows]);
// zero-token row dropped; sorted descending by totalTokens; blank label falls back to
// key when present, else 未知模型.
assert.deepEqual(merged.map((r) => [r.model, r.tokens, r.sessions]), [
  ['claude-sonnet-4-5', 9150, 2],
  ['o3', 200, 0],
  ['gpt-5', 150, 4],
  [UNKNOWN_MODEL, 50, 0],
  ['claude-haiku-4-5', 40, 1]
]);

// duplicate model names merge across providers
const dup = mergeModelRows([
  [Object.assign(new ModelUsageRow(), { model: 'shared', tokens: 100, sessions: 1 })],
  [Object.assign(new ModelUsageRow(), { model: 'shared', tokens: 50, sessions: 2 })]
]);
assert.equal(dup.length, 1);
assert.equal(dup[0].tokens, 150);
assert.equal(dup[0].sessions, 3);

// tie-break alphabetical
const tie = mergeModelRows([
  [Object.assign(new ModelUsageRow(), { model: 'b-model', tokens: 100 })],
  [Object.assign(new ModelUsageRow(), { model: 'a-model', tokens: 100 })]
]);
assert.deepEqual(tie.map((r) => r.model), ['a-model', 'b-model']);

// ---- report assembly ----
function answeredInput(id: string, label: string, tokens: number, rows: object[]): ProviderUsageInput {
  const input = new ProviderUsageInput();
  input.id = id;
  input.label = label;
  input.totalAnswered = true;
  input.totalTokens = tokens;
  input.breakdownAnswered = true;
  input.breakdownRows = rows;
  return input;
}

const report7d = assembleUsageReport(RANGE_7D, [
  answeredInput(PROVIDER_CLAUDE, 'Claude', 150, [{ label: 'claude-sonnet-4-5', totalTokens: 150 }]),
  answeredInput(PROVIDER_CODEX, 'Codex', 200, [{ label: 'gpt-5', totalTokens: 200 }])
]);
assert.equal(report7d.answered, true);
assert.equal(report7d.totalTokens, 350);
assert.deepEqual(report7d.modelRows.map((r) => r.model), ['gpt-5', 'claude-sonnet-4-5']);
assert.equal(report7d.problem, '');
assert.equal(report7d.modelsProblem, '');

// today uses the same summary + breakdown path (`range: '1d'`), so model rows are present.
const reportToday = assembleUsageReport(RANGE_TODAY, [
  answeredInput(PROVIDER_CLAUDE, 'Claude', 9150, [{ label: 'claude-sonnet-4-5', totalTokens: 9150 }]),
  answeredInput(PROVIDER_CODEX, 'Codex', 200, [{ label: 'gpt-5', totalTokens: 200 }])
]);
assert.equal(reportToday.answered, true);
assert.equal(reportToday.totalTokens, 9350);
assert.deepEqual(reportToday.modelRows.map((r) => r.model), ['claude-sonnet-4-5', 'gpt-5']);
assert.equal(reportToday.modelRows[0].tokens, 9150);
assert.equal(reportToday.modelsProblem, '');

// zero is a valid answer
const reportZero = assembleUsageReport(RANGE_7D, [
  answeredInput(PROVIDER_CLAUDE, 'Claude', 0, [])
]);
assert.equal(reportZero.answered, true);
assert.equal(reportZero.totalTokens, 0);
assert.equal(reportZero.problem, '');
assert.equal(reportZero.modelRows.length, 0);

// partial failure keeps answered totals and surfaces a warning
const partial = new ProviderUsageInput();
partial.id = PROVIDER_CODEX;
partial.label = 'Codex';
partial.totalError = '连接不稳定，请稍后重试。';
partial.breakdownError = '连接不稳定，请稍后重试。';
const reportPartial = assembleUsageReport(RANGE_7D, [
  answeredInput(PROVIDER_CLAUDE, 'Claude', 150, [{ label: 'claude-sonnet-4-5', totalTokens: 150 }]),
  partial
]);
assert.equal(reportPartial.answered, true);
assert.equal(reportPartial.totalTokens, 150);
assert.deepEqual(reportPartial.warnings, ['Codex：连接不稳定，请稍后重试。']);
assert.equal(reportPartial.modelRows.length, 1);

// all failed
const failed = new ProviderUsageInput();
failed.id = PROVIDER_CLAUDE;
failed.label = 'Claude';
failed.totalError = '这台电脑上的 Orca 版本还不支持 token 用量统计。';
const reportFailed = assembleUsageReport(RANGE_7D, [failed]);
assert.equal(reportFailed.answered, false);
assert.equal(reportFailed.problem, '这台电脑上的 Orca 版本还不支持 token 用量统计。');

// totals answered, every breakdown failed
const noBreakdown = answeredInput(PROVIDER_CLAUDE, 'Claude', 150, []);
noBreakdown.breakdownAnswered = false;
noBreakdown.breakdownRows = [];
noBreakdown.breakdownError = '返回数据为空。';
const reportNoBreakdown = assembleUsageReport(RANGE_7D, [noBreakdown]);
assert.equal(reportNoBreakdown.answered, true);
assert.equal(reportNoBreakdown.totalTokens, 150);
assert.equal(reportNoBreakdown.modelsProblem, '返回数据为空。');

// today gap note: shown once as modelsProblem, never as repeated provider warnings
function todayGapInput(id: string, label: string, tokens: number): ProviderUsageInput {
  const input = new ProviderUsageInput();
  input.id = id;
  input.label = label;
  input.totalAnswered = true;
  input.totalTokens = tokens;
  input.breakdownNote = '该版本宿主未提供按天的模型分布，切换到 7 天或一个月可查看。';
  return input;
}
const reportTodayGap = assembleUsageReport(RANGE_TODAY, [
  todayGapInput(PROVIDER_CLAUDE, 'Claude', 189249430),
  todayGapInput(PROVIDER_CODEX, 'Codex', 0)
]);
assert.equal(reportTodayGap.totalTokens, 189249430);
assert.deepEqual(reportTodayGap.warnings, []);
assert.equal(reportTodayGap.modelsProblem, '该版本宿主未提供按天的模型分布，切换到 7 天或一个月可查看。');

// ---- formatting ----
assert.equal(formatTokenCount(0), '0');
assert.equal(formatTokenCount(999), '999');
assert.equal(formatTokenCount(1000), '1.0k');
assert.equal(formatTokenCount(1500), '1.5k');
assert.equal(formatTokenCount(2500000), '2.5M');
assert.equal(formatTokenCount(1200000000), '1.2B');
assert.equal(formatExactTokens(1234567), '1,234,567');

console.log('usageMath.test.ts: all assertions passed');
