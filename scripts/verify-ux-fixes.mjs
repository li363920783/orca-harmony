import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const root = new URL('../', import.meta.url);
const read = (p) => readFileSync(new URL(p, root), 'utf8');
const has = (file, pattern, label) => {
  const text = read(file);
  const ok = pattern instanceof RegExp ? pattern.test(text) : text.includes(pattern);
  assert.equal(ok, true, `${file}: missing ${label}`);
};

// F-01..F-05 connection feedback chain and non-blocking global overlay.
for (const token of ['connectEpoch', 'retryRefresh', 'refreshError', 'globalStatusOverlay',
  'HitTestMode.Default', 'service.notifyRestored()', 'cachedAt']) {
  has('entry/src/main/ets/pages/Index.ets', token, token);
}
has('entry/src/main/ets/orca/app/ConnectionService.ets',
  /this\.onDrop\(\);[\s\S]*?return;/, 'secondary drop notifies listeners');

// F-06 / D-12 / D-16 restore replay and stale error clearing on every high-traffic page.
for (const file of [
  'entry/src/main/ets/pages/ChatPage.ets',
  'entry/src/main/ets/pages/FilesPage.ets',
  'entry/src/main/ets/pages/TerminalPage.ets',
  'entry/src/main/ets/pages/stats/UsageTab.ets',
  'entry/src/main/ets/pages/automations/AutomationsPage.ets',
  'entry/src/main/ets/pages/source-control/SourceControlPage.ets',
  'entry/src/main/ets/pages/tasks/TaskDetailPage.ets',
  'entry/src/main/ets/pages/mcp/McpServersPage.ets',
  'entry/src/main/ets/pages/bots/BotDetailPage.ets',
  'entry/src/main/ets/pages/bots/BotItemDetailPage.ets',
  'entry/src/main/ets/pages/bots/BotChatsSection.ets',
  'entry/src/main/ets/pages/bots/BotPermissionsPage.ets',
  'entry/src/main/ets/pages/bots/BotLookAroundPage.ets'
]) {
  has(file, 'onRestored(', 'restore listener');
  has(file, 'offRestored(', 'restore listener cleanup');
}

// D-01..D-10 split write confirmation from read-back failure.
for (const file of [
  'entry/src/main/ets/pages/tasks/TaskDetailPage.ets',
  'entry/src/main/ets/pages/automations/AutomationDetailPage.ets',
  'entry/src/main/ets/pages/automations/AutomationsPage.ets',
  'entry/src/main/ets/pages/mcp/McpServersPage.ets',
  'entry/src/main/ets/pages/mcp/McpServerDetailPage.ets',
  'entry/src/main/ets/pages/bots/BotMemoryPage.ets',
  'entry/src/main/ets/pages/bots/BotTidyUpPage.ets',
  'entry/src/main/ets/pages/bots/BotConnectorsPage.ets',
  'entry/src/main/ets/pages/bots/BotToolsPage.ets',
  'entry/src/main/ets/pages/bots/BotGroupRoomPage.ets',
  'entry/src/main/ets/pages/source-control/SourceControlPage.ets',
  'entry/src/main/ets/pages/bots/BotDetailPage.ets',
  'entry/src/main/ets/pages/bots/BotSharingPage.ets',
  'entry/src/main/ets/pages/bots/BotAgentPage.ets'
]) {
  has(file, /但.*(刷新|读取|界面刷新|刷新状态|刷新列表|刷新房间|刷新记忆|刷新配置|刷新连接器|刷新工具列表|刷新自动化)/, 'write/read-back split copy');
}

// D-13..D-16 in-flight guards and stale-response sequence checks.
for (const token of ["savingAutomationId", "actionBusy", "loadInFlight", "savingId"]) {
  const files = [
    'entry/src/main/ets/pages/bots/BotDetailPage.ets',
    'entry/src/main/ets/pages/bots/BotItemDetailPage.ets',
    'entry/src/main/ets/pages/automations/AutomationsPage.ets',
    'entry/src/main/ets/pages/mcp/McpServersPage.ets'
  ];
  assert.ok(files.some((f) => read(f).includes(token)), `missing in-flight guard ${token}`);
}
has('entry/src/main/ets/pages/bots/BotChatsSection.ets', 'searchSeq', 'search sequence');
has('entry/src/main/ets/pages/bots/BotWhoCanAskPage.ets', 'searchSeq', 'search sequence');
has('entry/src/main/ets/pages/ChatPage.ets', 'menuSeq', 'menu sequence');
has('entry/src/main/ets/pages/FilesPage.ets', 'loadSeq', 'directory load sequence');

// D-22..D-23 strict date/time/interval validation.
for (const token of ['parseDateTime', 'getFullYear()', 'intInRange', 'minute < 0 || minute > 59',
  'intInRange(this.interval, 1, 24)']) {
  has('entry/src/main/ets/pages/automations/AutomationEditorPage.ets', token, token);
}

// F-08 destructive actions require confirmation.
for (const token of ['confirmDisconnect', 'confirmRemoveLink', 'confirmChangeLink', 'AlertDialog.show']) {
  has('entry/src/main/ets/pages/SettingsPage.ets', token, token);
}

// D-30 saving visuals.
for (const file of [
  'entry/src/main/ets/pages/bots/BotPermissionsPage.ets',
  'entry/src/main/ets/pages/bots/BotLookAroundPage.ets',
  'entry/src/main/ets/pages/automations/AutomationEditorPage.ets'
]) {
  has(file, /this\.(saving|deleting) \? 0\.(4|5) : 1/, 'disabled opacity');
}

// V1 decorators must not appear in touched .ets files.
const changed = [
  'entry/src/main/ets/orca/app/ConnectionService.ets',
  'entry/src/main/ets/pages/Index.ets',
  'entry/src/main/ets/pages/SettingsPage.ets',
  'entry/src/main/ets/pages/TerminalPage.ets'
];
for (const file of changed) {
  const text = read(file);
  assert.equal(/@(State|Prop|Link|ObjectLink|Observed|Watch|Component)\b/.test(text), false,
    `${file}: V1 decorator`);
}

console.log('verify-ux-fixes: ok');