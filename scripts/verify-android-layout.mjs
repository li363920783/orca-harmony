import assert from 'node:assert/strict';
import {
  ToolRunEntry,
  agentRowPreview,
  botActivityLine,
  formatToolDuration,
  itemGroupFoldedByDefault,
  itemGroupTitle,
  itemStatusText,
  toolCommandSummary,
  toolRunSentence
} from '../entry/src/main/ets/orca/app/androidLayout.ts';

assert.equal(formatToolDuration(400), '');
assert.equal(formatToolDuration(16000), '16 秒');
assert.equal(formatToolDuration(65000), '1 分 5 秒');
assert.equal(formatToolDuration(3 * 3600 * 1000 + 2 * 60 * 1000), '3 小时 2 分');

assert.equal(toolCommandSummary('{"command":"npm test -- --filter session-window"}'),
  'npm test -- --filter session-window');
assert.equal(toolCommandSummary('{"path":"src/a.ts","content":"long\\nbody"}'), 'src/a.ts');
assert.equal(toolCommandSummary('{}'), '');
assert.equal(toolCommandSummary(''), '');

function entry(name, failed = false) {
  const e = new ToolRunEntry();
  e.name = name;
  e.failed = failed;
  return e;
}
assert.equal(toolRunSentence([entry('Bash'), entry('Bash'), entry('Bash')], false, 16000),
  '已运行 3 条命令 · 16 秒');
assert.equal(toolRunSentence([entry('Read'), entry('Bash'), entry('Read')], false, 0),
  '已读取 2 个文件、已运行 1 条命令');
assert.equal(toolRunSentence([entry('Edit'), entry('Bash', true), entry('Bash')], true, 0),
  '已编辑 1 个文件、正在运行 2 条命令 · 1 个失败');

assert.equal(itemGroupTitle('needs_you'), '需要你');
assert.equal(itemGroupTitle('working'), '进行中');
assert.equal(itemGroupTitle('snoozed'), '已暂缓');
assert.equal(itemGroupTitle('stale'), '长期无活动');
assert.equal(itemStatusText('planned'), '已计划');
assert.equal(itemStatusText('needs_you'), '需要你');
assert.equal(itemGroupFoldedByDefault('needs_you'), false);
assert.equal(itemGroupFoldedByDefault('working'), false);
assert.equal(itemGroupFoldedByDefault('planned'), true);
assert.equal(itemGroupFoldedByDefault('closed'), true);

assert.equal(agentRowPreview('Bash', 'npm test', 'reply', 'prompt'), 'Bash: npm test');
assert.equal(agentRowPreview('', '', '第一行\n第二行', 'prompt'), '第一行 第二行');
assert.equal(agentRowPreview('', '', '', '任务'), '任务');
assert.equal(botActivityLine(1, 2, 'preview', 'fallback'), '1 个工作中');
assert.equal(botActivityLine(0, 2, 'preview', 'fallback'), '2 个需要你');
assert.equal(botActivityLine(0, 0, '最新回复', 'fallback'), '最新回复');
assert.equal(botActivityLine(0, 0, '', 'fallback'), 'fallback');

console.log('verify-android-layout: ok');