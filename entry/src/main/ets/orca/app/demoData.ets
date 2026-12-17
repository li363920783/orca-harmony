/**
 * Fictional sample data for demo mode (app-market review).
 * Everything here is invented at runtime relative to Date.now(); nothing is read from or written
 * to the real pairing store, home snapshot cache, or any network socket.
 */
import { AgentSession, BotRow, LinkedPRInfo, WorkspaceRow } from './WorkspaceModels';
import { RepoInfo } from './ConnectionService';
import { HomeItemDecisionInfo, HomeItemReplyInfo, HomeItemRow, homeItemSummary } from './homeItems';

const MINUTE: number = 60 * 1000;
const HOUR: number = 60 * MINUTE;

export class DemoChatMessage {
  role: string = 'assistant';
  text: string = '';
  /** `text` for chat bubbles; `note` for a tool/status line. */
  kind: string = 'text';
}

export class DemoApproval {
  title: string = '';
  detail: string = '';
  hint: string = '';
}

export class DemoThread {
  messages: DemoChatMessage[] = [];
  approval: DemoApproval = new DemoApproval();
}

function msg(role: string, text: string, kind: string = 'text'): DemoChatMessage {
  const item = new DemoChatMessage();
  item.role = role;
  item.text = text;
  item.kind = kind;
  return item;
}

function makeAgent(id: number, state: string, title: string, agentType: string, summary: string,
  updatedAt: number): AgentSession {
  const agent = new AgentSession();
  agent.paneKey = 'demo-pane-' + id;
  agent.sessionId = 'demo-session-' + id;
  agent.orcaSessionId = 'demo-orca-' + id;
  agent.agent = agentType;
  agent.agentType = agentType;
  agent.state = state;
  agent.conversationName = title;
  agent.title = title;
  agent.taskTitle = title;
  agent.lastAssistantMessage = summary;
  agent.updatedAt = updatedAt;
  agent.structured = true;
  return agent;
}

function makeRow(id: string, repoId: string, repo: string, branch: string, displayName: string,
  hostId: string, hostLabel: string, bot: string, status: string, lastActivityAt: number,
  agent: AgentSession): WorkspaceRow {
  const row = new WorkspaceRow();
  row.id = id;
  row.repoId = repoId;
  row.repo = repo;
  row.path = '~/Projects/' + repo;
  row.branch = branch;
  row.displayName = displayName;
  row.workspaceKind = 'worktree';
  row.hostId = hostId;
  row.hostLabel = hostLabel;
  row.bot = bot;
  row.status = status;
  row.sidebarStatus = status;
  row.isActive = status === 'working' || status === 'waiting';
  row.lastActivityAt = lastActivityAt;
  row.lastOutputAt = lastActivityAt;
  row.preview = agent.lastAssistantMessage;
  row.agents = [agent];
  row.name = displayName === '(main)' ? repo : displayName;
  row.sessions = 1;
  return row;
}

/** Three fictional projects, five workspaces across two computers, with old sessions for 加载更多. */
export function buildDemoRows(now: number): WorkspaceRow[] {
  const hostA: string = 'demo-host-yunshan';
  const labelA: string = '云杉 MacBook';
  const hostB: string = 'demo-host-songguo';
  const labelB: string = '松果工作站';

  const working = makeAgent(1, 'working', '引导页动效打磨', 'claude',
    '三段引导页已接入弹簧转场，正在微调卡片间距，预计 10 分钟内完成。', now - 3 * MINUTE);
  const row1 = makeRow('demo-ws-1', 'demo-repo-mobile', 'orca-mobile', 'feature/onboarding', '新手引导页',
    hostA, labelA, '小橘', 'working', now - 3 * MINUTE, working);
  row1.isPinned = true;

  const asking = makeAgent(2, 'permission', '修复 24h 窗口边界', 'claude',
    '修复方案已写好，有一条测试命令需要你批准后才会执行。', now - 12 * MINUTE);
  const row2 = makeRow('demo-ws-2', 'demo-repo-mobile', 'orca-mobile', 'fix/session-window', '会话窗口修复',
    hostA, labelA, '小橘', 'permission', now - 12 * MINUTE, asking);
  row2.unread = true;
  const pr = new LinkedPRInfo();
  pr.number = 128;
  pr.state = 'open';
  pr.title = 'fix: session window boundary';
  pr.checksStatus = 'pending';
  row2.linkedPR = pr;

  const doneDesign = makeAgent(3, 'done', '整理图标规范', 'codex',
    '图标规范文档已更新，共 18 个组件，等待你过目。', now - 2 * HOUR);
  const row3 = makeRow('demo-ws-3', 'demo-repo-design', 'design-system', 'main', '(main)',
    hostA, labelA, '墨点', 'done', now - 2 * HOUR, doneDesign);

  const idleOlder = makeAgent(4, 'idle', '演示模式示例数据', 'claude',
    '示例数据草稿已整理好：3 个项目、5 个工作区、3 个机器人。', now - 28 * HOUR);
  const row4 = makeRow('demo-ws-4', 'demo-repo-mobile', 'orca-mobile', 'feature/demo-data', '演示数据整理',
    hostB, labelB, '星图', '', now - 28 * HOUR, idleOlder);

  const doneOlder = makeAgent(5, 'done', '文档校对', 'claude',
    '校对完成，修正了 6 处错别字和 2 处示例链接。', now - 50 * HOUR);
  const row5 = makeRow('demo-ws-5', 'demo-repo-notes', 'notes-site', 'main', '(main)',
    hostB, labelB, '星图', 'done', now - 50 * HOUR, doneOlder);

  return [row1, row2, row3, row4, row5];
}

export function buildDemoRepos(): RepoInfo[] {
  const mobile = new RepoInfo();
  mobile.id = 'demo-repo-mobile';
  mobile.name = 'orca-mobile';
  mobile.path = '~/Projects/orca-mobile';
  const design = new RepoInfo();
  design.id = 'demo-repo-design';
  design.name = 'design-system';
  design.path = '~/Projects/design-system';
  const notes = new RepoInfo();
  notes.id = 'demo-repo-notes';
  notes.name = 'notes-site';
  notes.path = '~/Projects/notes-site';
  return [mobile, design, notes];
}

function makeBot(id: string, hostId: string, hostLabel: string, name: string, agent: string,
  avatar: string, color: string, needsYou: number, needsYouNew: boolean, lastActivityAt: number,
  preview: string, specialty: string, status: string, folder: string, homeId: string,
  chatSessionId: string): BotRow {
  const bot = new BotRow();
  bot.id = id;
  bot.hostId = hostId;
  bot.hostLabel = hostLabel;
  bot.name = name;
  bot.agent = agent;
  bot.avatar = avatar;
  bot.avatarColor = color;
  bot.needsYou = needsYou;
  bot.needsYouNew = needsYouNew;
  bot.lastActivityAt = lastActivityAt;
  bot.preview = preview;
  bot.specialty = specialty;
  bot.status = status;
  bot.folder = folder;
  bot.homeId = homeId;
  bot.chatSessionId = chatSessionId;
  return bot;
}

/** Three fictional bots across the same two computers as the demo workspaces. */
export function buildDemoBots(now: number): BotRow[] {
  const orange = makeBot('demo-bot-1', 'demo-host-yunshan', '云杉 MacBook', '小橘', 'claude',
    'mascot:A1', '#FFD8A8', 1, true, now - 3 * MINUTE,
    '引导页动效已调好，等你过目。', '帮你盯代码、改 Bug 的结对搭子', 'working',
    '~/Projects/orca-mobile', 'demo-home-1', 'demo-session-1');
  const dot = makeBot('demo-bot-2', 'demo-host-yunshan', '云杉 MacBook', '墨点', 'codex',
    'mascot:S2', '#BFE3FF', 0, false, now - 2 * HOUR,
    '图标规范文档已经更新，18 个组件都核对过了。', '文档与规范整理助手', 'done',
    '~/Projects/design-system', 'demo-home-2', 'demo-session-3');
  const star = makeBot('demo-bot-3', 'demo-host-songguo', '松果工作站', '星图', 'claude',
    'mascot:K2', '#C7D2FE', 0, false, now - 26 * HOUR,
    '今天的项目进展汇总：2 个会话进行中，1 项等待审批。', '每天早上汇总项目进展', '',
    '~/Projects/notes-site', 'demo-home-3', 'demo-session-5');
  return [orange, dot, star];
}

function demoReply(label: string, detail: string, recommended: boolean): HomeItemReplyInfo {
  const reply = new HomeItemReplyInfo();
  reply.label = label;
  reply.detail = detail;
  reply.recommended = recommended;
  return reply;
}

function demoItem(uid: string, botId: string, botName: string, hostId: string, number: number,
  title: string, status: string, questionText: string, questionGist: string, waitText: string,
  description: string, lastActivityAt: number, unseen: boolean): HomeItemRow {
  const row = new HomeItemRow();
  row.uid = uid;
  row.botId = botId;
  row.botName = botName;
  row.hostId = hostId;
  row.number = number;
  row.title = title;
  row.status = status;
  row.questionText = questionText;
  row.questionGist = questionGist;
  row.waitText = waitText;
  row.description = description;
  row.lastActivityAt = lastActivityAt;
  row.unseen = unseen;
  row.summary = homeItemSummary(questionGist, questionText, waitText, description, status);
  return row;
}

/** Three fictional todos: one needs you with quick replies, two in progress. */
export function buildDemoItems(now: number): HomeItemRow[] {
  const ask = demoItem('demo-item-1', 'demo-bot-1', '小橘', 'demo-host-yunshan', 12,
    '引导页卡片间距收尾', 'needs_you', '把引导页卡片间距统一成 16，还是保持现在的 12？',
    '引导页卡片间距统一成 16，还是保持 12？', '', '三段引导页已接入弹簧转场，间距需要你拍板。',
    now - 3 * MINUTE, true);
  ask.questionId = 'demo-question-1';
  const decision = new HomeItemDecisionInfo();
  decision.question = '卡片间距选哪个？';
  decision.replies.push(demoReply('保持 12（推荐）', '和现有卡片一致，改动最小', true));
  decision.replies.push(demoReply('统一成 16', '更宽松，需要回归 2 个页面', false));
  ask.decisions.push(decision);

  const working = demoItem('demo-item-2', 'demo-bot-1', '小橘', 'demo-host-yunshan', 13,
    '替换启动图占位资源', 'working', '', '', '正在生成深色模式启动图',
    '深色模式的启动图三件套正在生成，完成后会自动替换占位资源。', now - 8 * MINUTE, false);

  const waiting = demoItem('demo-item-3', 'demo-bot-2', '墨点', 'demo-host-yunshan', 7,
    '图标规范术语确认', 'waiting', '', '', '等你确认 2 处术语',
    '规范里 2 处术语需要你确认后，才能同步给设计组。', now - 35 * MINUTE, false);

  return [ask, working, waiting];
}

/** Six sample messages plus one pending approval, tailored with the session's own title. */
export function buildDemoChatThread(session: AgentSession): DemoThread {
  const thread = new DemoThread();
  const title: string = session.conversationName.length > 0 ? session.conversationName
    : (session.title.length > 0 ? session.title : '示例会话');
  const summary: string = session.lastAssistantMessage.length > 0 ? session.lastAssistantMessage
    : '主要改动已经完成，剩下最后的验证与收尾。';
  thread.messages = [
    msg('user', '「' + title + '」现在进展到哪一步了？'),
    msg('assistant', '我先看一下最近的改动和运行状态。'),
    msg('assistant', '已读取 3 个相关文件 · 用时 4 秒（示例）', 'note'),
    msg('assistant', summary),
    msg('assistant', '相关的测试用例也补齐了 2 条，覆盖了边界情况。'),
    msg('user', '好的，需要我确认的地方直接告诉我。'),
    msg('assistant', '有一条测试命令需要你批准后才会执行，我在下面放了审批卡片。')
  ];
  thread.approval.title = '需要你批准';
  thread.approval.detail = session.state === 'permission' || session.state === 'blocked'
    ? 'npm run test -- --filter session-window' : 'npm run lint -- --fix';
  thread.approval.hint = '演示审批：同意或拒绝只会在本机显示结果，不会发送到任何电脑。';
  return thread;
}

export const DEMO_TASKS_LINES: string[] = [
  '准备应用市场审核演示模式 · 已完成',
  '优化会话列表加载更多 · 进行中',
  '整理新手引导页文案 · 待处理',
  '修复深色主题对比度 · 已完成'
];

export const DEMO_HISTORY_LINES: string[] = [
  '新手引导页动效打磨 · 3 分钟前',
  '修复 24h 窗口边界 · 12 分钟前',
  '整理图标规范 · 2 小时前',
  '演示模式示例数据 · 1 天前'
];

export const DEMO_AUTOMATION_LINES: string[] = [
  '每日站会摘要 · 每天 09:00 · 示例',
  'PR 检查提醒 · 事件触发 · 示例',
  '周报草稿 · 每周五 17:30 · 示例'
];

export const DEMO_USAGE_LINES: string[] = [
  '今日会话 5 个（示例）',
  '活跃 Agent 2 个（示例）',
  '已用 Token 约 12.4k（示例）',
  '工具调用 18 次（示例）'
];

export const DEMO_MCP_LINES: string[] = [
  'filesystem · 本地文件读写（示例）',
  'git · 仓库状态与历史（示例）',
  'browser · 页面预览（示例）'
];