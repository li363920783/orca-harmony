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
  /private handleDrop\([\s\S]*?this\.notifyConnectionDrop\(\);[\s\S]*?return;[\s\S]*?this\.notifyConnectionDrop\(\);/,
  'primary and secondary drops notify listeners');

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

// N-01 demo mode bot routes show explicit demo placeholders, never host errors.
has('entry/src/main/ets/pages/Index.ets',
  /if \(this\.demoMode\) \{\s*DemoPlaceholderPage\(\{\s*title: '新建机器人'/,
  'bot-new demo placeholder gate');
has('entry/src/main/ets/pages/Index.ets',
  /if \(this\.demoMode\) \{\s*DemoPlaceholderPage\(\{\s*title: this\.botPageDemoTitle\(\)/,
  'bot-page demo placeholder gate');
has('entry/src/main/ets/pages/Index.ets',
  /if \(this\.demoMode\) \{\s*DemoPlaceholderPage\(\{\s*title: '群聊'/,
  'bot-room demo placeholder gate');
for (const page of ['items', 'activity', 'webhooks', 'identity', 'permissions',
  'who-can-ask', 'connectors', 'tools', 'computer', 'look-around', 'tidy-up', 'memory',
  'soul', 'notifications', 'skills', 'stale', 'groups', 'share']) {
  has('entry/src/main/ets/pages/Index.ets', `this.botPage === '${page}'`, `demo copy ${page}`);
}
has('entry/src/main/ets/pages/bots/BotDetailPage.ets',
  /if \(this\.demoMode\) \{[\s\S]*?演示模式[\s\S]*?虚构数据/, 'bot settings demo notice');
has('entry/src/main/ets/pages/bots/BotDetailPage.ets',
  /if \(!this\.demoMode\) \{\s*this\.activeAndDanger\(\)/, 'danger controls hidden in demo');

// N-02 connection wording is localised and demo permissions cannot write.
has('entry/src/main/ets/orca/app/hostErrors.ts',
  /message\.indexOf\('no active session'\) >= 0[\s\S]*?当前没有连接到电脑，请连接后再试。/,
  'no active session Chinese copy');
has('entry/src/main/ets/orca/app/hostErrors.ts',
  /message\.indexOf\('未连接'\) >= 0[\s\S]*?当前没有连接到电脑，请连接后再试。/,
  '未连接 Chinese copy');
{
  const hostErrors = read('entry/src/main/ets/orca/app/hostErrors.ts');
  const start = hostErrors.indexOf('function isNetwork');
  const end = hostErrors.indexOf('\n}', start);
  assert.equal(hostErrors.slice(start, end).includes("'not connected'"), false,
    'hostErrors: not connected must not be classified as unstable network');
}
has('entry/src/main/ets/pages/Index.ets',
  '演示模式不显示可保存选项，也不会发起写入。', 'demo permissions no-write copy');

// N-03 bot item detail follows ChatPage keyboard avoidance.
has('entry/src/main/ets/pages/bots/BotItemDetailPage.ets',
  /setKeyboardAvoidMode\(KeyboardAvoidMode\.RESIZE\)/, 'keyboard resize mode');
has('entry/src/main/ets/pages/bots/BotItemDetailPage.ets',
  /private revealComposer\(\): void \{[\s\S]*?scrollEdge\(Edge\.Bottom\)/,
  'composer reveal scroll');
has('entry/src/main/ets/pages/bots/BotItemDetailPage.ets',
  /\.onFocus\(\(\): void => \{ this\.revealComposer\(\); \}\)/, 'composer focus reveal');
has('entry/src/main/ets/pages/bots/BotItemDetailPage.ets',
  /bottom: 40 \+ this\.bottomInset\(\)/, 'composer bottom safe inset');

// N-04 failed writes keep their banner through rollback reloads.
has('entry/src/main/ets/pages/automations/AutomationsPage.ets',
  /private async load\(keepError: boolean = false\): Promise<void>/, 'automations keepError load');
has('entry/src/main/ets/pages/automations/AutomationsPage.ets',
  /this\.errorText = failure;\s*await this\.load\(true\);\s*this\.errorText = failure;/,
  'automations toggle keeps failure after reload');
has('entry/src/main/ets/pages/automations/AutomationsPage.ets',
  /this\.runPendingRestore\(this\.errorText\.length > 0\)/, 'automations restore keeps error');
has('entry/src/main/ets/pages/mcp/McpServersPage.ets',
  /this\.errorText = failure;\s*await this\.load\(true\);\s*this\.errorText = failure;/,
  'mcp toggle keeps failure after reload');
has('entry/src/main/ets/pages/bots/BotDetailPage.ets',
  /private async load\(keepError: boolean = false\): Promise<void>/, 'bot detail keepError load');
has('entry/src/main/ets/pages/bots/BotItemDetailPage.ets',
  /this\.load\(this\.errorText\.length > 0\)/, 'item detail restore keeps error');

// N-06 automation editor overlay: bottom clearance, pinned error banner, mode switch clears error, back layering.
has('entry/src/main/ets/pages/automations/AutomationEditorPage.ets',
  /@Param embedded: boolean = false;/, 'automation editor embedded param');
has('entry/src/main/ets/pages/automations/AutomationEditorPage.ets',
  /bottom: this\.embedded \? 150 : 40/, 'automation editor bottom clears floating tab');
has('entry/src/main/ets/pages/automations/AutomationEditorPage.ets',
  /BotPageHeader\([\s\S]*?\)\s*if \(this\.errorText\.length > 0\)[\s\S]*?this\.bodyView\(\)/,
  'automation editor error banner pinned above scroll');
has('entry/src/main/ets/pages/automations/AutomationEditorPage.ets',
  /private setMode\(next: string\): void \{[\s\S]*?this\.errorText = '';/, 'mode switch clears old error');
has('entry/src/main/ets/pages/automations/AutomationEditorPage.ets',
  /this\.setMode\(MODE_SCHEDULED\)[\s\S]*?this\.setMode\(MODE_EVENT\)[\s\S]*?this\.setMode\(MODE_ONCE\)/,
  'trigger chips clear stale error');
has('entry/src/main/ets/pages/automations/AutomationDetailPage.ets',
  /bottom: this\.embedded \? 150 : 40/, 'automation detail bottom clears floating tab');
for (const token of ['backTick', 'onOverlayChange', "@Monitor('backTick')", 'hasOverlay()',
  'syncOverlay()', 'embedded: this.embedded']) {
  has('entry/src/main/ets/pages/automations/AutomationsPage.ets', token, token);
}
has('entry/src/main/ets/pages/Index.ets',
  /onBackPress\(\): boolean \{[\s\S]*?embeddedAutoOverlay[\s\S]*?embeddedAutoBackTick\+\+[\s\S]*?return true;/,
  'embedded automation back interception');
has('entry/src/main/ets/pages/Index.ets',
  /\.onBackPressed\(\(\): boolean => \{[\s\S]*?routeAutoOverlay[\s\S]*?routeAutoBackTick\+\+[\s\S]*?return true;/,
  'automation route back interception');
has('entry/src/main/ets/pages/Index.ets',
  /backTick: this\.embeddedAutoBackTick,[\s\S]*?onOverlayChange: \(open: boolean\): void => \{ this\.embeddedAutoOverlay = open; \}/,
  'embedded overlay wiring');
has('entry/src/main/ets/pages/Index.ets',
  /backTick: this\.routeAutoBackTick,[\s\S]*?onOverlayChange: \(open: boolean\): void => \{ this\.routeAutoOverlay = open; \}/,
  'route overlay wiring');

// N-07 terminal resubscribes after restore only when the old stream is no longer live.
has('entry/src/main/ets/orca/protocol/rpc.ts',
  /hasStream\(id: string\): boolean \{\s*return this\.streams\.has\(id\)/, 'rpc hasStream');
has('entry/src/main/ets/orca/app/ConnectionService.ets',
  /isTerminalStreamActive\(streamId: string, executionHost\?: string\): boolean \{[\s\S]*?client\.hasStream\(streamId\)/,
  'terminal stream active check');
has('entry/src/main/ets/pages/TerminalPage.ets',
  /if \(this\.service\.isTerminalStreamActive\(this\.streamId, this\.executionHost\)\) \{\s*return;\s*\}\s*this\.reconnect\(\);/,
  'terminal resubscribes when old stream is gone');
assert.equal(read('entry/src/main/ets/pages/TerminalPage.ets').includes('this.disconnected || this.streamId.length === 0'),
  false, 'TerminalPage: restore must not depend on disconnected/streamId');
has('entry/src/main/ets/orca/app/ConnectionService.ets',
  /onConnectionDrop\(listener: \(\) => void\): void \{[\s\S]*?offConnectionDrop\(listener: \(\) => void\): void \{/,
  'connection drop listener API');
has('entry/src/main/ets/orca/app/ConnectionService.ets',
  /private notifyConnectionDrop\(\): void \{[\s\S]*?this\.onDrop\(\);[\s\S]*?this\.dropListeners\.slice\(\)/,
  'primary drop notifies drop listeners after owner handler');
has('entry/src/main/ets/pages/TerminalPage.ets',
  /this\.service\.onConnectionDrop\(this\.dropListener\);/, 'terminal listens for connection drop');
has('entry/src/main/ets/pages/TerminalPage.ets',
  /this\.service\.offConnectionDrop\(this\.dropListener\);/, 'terminal clears connection drop listener');
has('entry/src/main/ets/pages/TerminalPage.ets',
  /private onConnectionDrop\(\): void \{[\s\S]*?isTerminalStreamActive[\s\S]*?this\.disconnected = true;\s*this\.statusText = '连接中断，恢复后会自动重连';/,
  'terminal subtitle reflects lost subscription');
has('entry/src/main/ets/pages/TerminalPage.ets',
  /this\.disconnected = false;\s*this\.statusText = '已订阅终端输出';/, 'terminal subtitle returns to subscribed after resubscribe');

// V1 decorators must not appear in touched .ets files.
const changed = [
  'entry/src/main/ets/orca/app/ConnectionService.ets',
  'entry/src/main/ets/pages/Index.ets',
  'entry/src/main/ets/pages/SettingsPage.ets',
  'entry/src/main/ets/pages/TerminalPage.ets',
  'entry/src/main/ets/pages/automations/AutomationEditorPage.ets',
  'entry/src/main/ets/pages/automations/AutomationDetailPage.ets',
  'entry/src/main/ets/pages/automations/AutomationsPage.ets'
];
for (const file of changed) {
  const text = read(file);
  assert.equal(/@(State|Prop|Link|ObjectLink|Observed|Watch|Component)\b/.test(text), false,
    `${file}: V1 decorator`);
}

console.log('verify-ux-fixes: ok');