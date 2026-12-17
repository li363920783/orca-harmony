import assert from 'node:assert/strict';
import {
  HOME_ITEMS_LIMIT,
  HomeItemDecisionInfo,
  HomeItemReplyInfo,
  HomeItemRow,
  homeItemSummary,
  homeReplyText,
  mergeBotHomeItems,
  rankHomeItems
} from '../entry/src/main/ets/orca/app/homeItems.ts';

function row(uid, botId, status, lastActivityAt, extra = {}) {
  const r = new HomeItemRow();
  r.uid = uid;
  r.botId = botId;
  r.title = uid;
  r.status = status;
  r.lastActivityAt = lastActivityAt;
  Object.assign(r, extra);
  return r;
}

const NOW = 1_000_000;

// Closed and snoozed rows never show on home.
const ranked = rankHomeItems([
  row('done', 'b1', 'done', NOW),
  row('canceled', 'b1', 'canceled', NOW),
  row('snoozed', 'b1', 'working', NOW + 5000, { snoozedUntil: NOW + 5000 }),
  row('working-old', 'b2', 'working', NOW - 100),
  row('working-new', 'b1', 'working', NOW - 10, { unseen: true }),
  row('needs', 'b1', 'needs_you', NOW - 1000)
], NOW);
assert.deepEqual(ranked.map((r) => r.uid), ['needs', 'working-new', 'working-old']);

// Limit is applied after ranking.
const many = [];
for (let i = 0; i < HOME_ITEMS_LIMIT + 4; i++) {
  many.push(row('i' + i, 'b1', 'working', NOW - i));
}
const limited = rankHomeItems(many, NOW);
assert.equal(limited.length, HOME_ITEMS_LIMIT);
assert.equal(limited[0].uid, 'i0');

// Targeted bot merge replaces only that bot's rows and re-ranks.
const merged = mergeBotHomeItems([
  row('a1', 'b1', 'working', NOW - 1),
  row('a2', 'b2', 'working', NOW - 2)
], 'b1', [row('a1-new', 'b1', 'needs_you', NOW - 50)], NOW);
assert.deepEqual(merged.map((r) => r.uid), ['a1-new', 'a2']);

// Summary prefers the live ask, then wait text, then description, with one-line truncation.
assert.equal(homeItemSummary('第一行\n第二行', '长问句', '等待', '描述', 'needs_you'), '第一行');
assert.equal(homeItemSummary('', '问句\n第二行', '等待', '描述', 'needs_you'), '问句');
assert.equal(homeItemSummary('', '', '等待', '描述', 'waiting'), '等待');
assert.equal(homeItemSummary('', '', '', '描述'.repeat(60), 'working').length, 81);
assert.equal(homeItemSummary('', '', '', '', 'planned'), '计划中');

// Quick reply wording matches the detail page.
const ask = row('q', 'b1', 'needs_you', NOW);
const d1 = new HomeItemDecisionInfo();
d1.question = '间距？';
const r1 = new HomeItemReplyInfo();
r1.label = '保持 12';
d1.replies.push(r1);
ask.decisions.push(d1);
assert.equal(homeReplyText(ask, 0, 0), '保持 12');
const d2 = new HomeItemDecisionInfo();
d2.question = '颜色？';
const r2 = new HomeItemReplyInfo();
r2.label = '深色';
d2.replies.push(r2);
ask.decisions.push(d2);
assert.equal(homeReplyText(ask, 0, 0), '间距？ → 保持 12');
assert.equal(homeReplyText(ask, 5, 0), '');

console.log('verify-home-items: ok');
