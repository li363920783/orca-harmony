# 会话列表 / 动态渲染图标：按 agent 类型渲染品牌图标

日期：2026-12-17
设备：真机 `9QF0226912028194`，分支 `morin/home-items`。
需求原话：「会话列表的图标太丑了，你实在不行就用agent的图标，我用的claude你就渲染claude，我用其他的你就渲染其他的，没图标可以去安卓版本的找找」

## 改动清单

- `entry/src/main/ets/orca/ui/AgentMark.ets`
  - L7-64 `normalizedAgentId`：agent 别名归一化（`claude-agent-teams`/`anthropic` → `claude`，`openai`/`gpt` → `codex`，`opencode2` → `opencode`，以及 Android `tui-agent` 的显示名如 `qoder cli`、`github copilot`、`mistral vibe`、`factory droid` 等）。
  - L67-69 `isClaudeAgent`：复用归一化判断 Claude 系，兼容显示名。
  - L72-120 `agentIconSource`：44 个 agent id → 对应 `$r('app.media.agent_*')` 品牌图标；未知 id 兜底中性终端符号 `agent_terminal`（无字母、无 emoji）。
  - L123-126 `isMonoAgent`：codex/pi/aider 单色矢量用 `fillColor($r('app.color.ink'))` 跟随明暗主题。
  - L128-148 `AgentMark`：渲染品牌图标，彩色图标加 24% 圆角（对齐 Android `MobileAgentIcon`），无通用字母占位。
- `entry/src/main/resources/base/media/agent_*`（新增 44 个，共 45 个含原有 `agent_claude.svg`）
  - 37 个 PNG 来自安卓端 `src/shared/agent-icons/*.png`（只读，连字符改下划线）。
  - SVG：`agent_claude.svg`（原有）+ 新移植 `agent_codex.svg`、`agent_pi.svg`、`agent_omp.svg`、`agent_aider.svg`、`agent_opencode_go.svg`、`agent_minimax.svg`（路径取自安卓 `AgentIcons.tsx` 内联 SVG）+ 中性兜底 `agent_terminal.svg`。
- 调用点无需改动：`SessionsTab.ets:311`、`OverviewTab.ets:335`、`ChatRows.ets:372`、`ChatPage.ets:1890/1971`、`SessionTabsBar.ets:64`、`AgentHistoryPage.ets:319/509`、`DemoChatPage.ets:168`、`DemoWorkspacePage.ets:94` 均已通过 `AgentMark` 自动按 agent 渲染。

## 验证

- 构建：`hvigorw --no-daemon assembleHap --mode module -p product=default -p module=entry@default` → `BUILD SUCCESSFUL`。
- 真机 `hdc install -r` 后验证：
  - 真实模式首页与「会话」列表：Claude 会话显示 Claude 品牌图标，状态符号（工作/等待/完成）清晰可辨。
  - 演示模式首页：「最近会话」中 codex 会话 `整理图标规范` 显示 Codex 品牌图标；待办状态显示语义色矢量符号。
- 演示模式已退出，设备停留在真实模式。

## 截图

- `docs/evidence/agent-icons-real-home.jpeg`：真实模式首页，会话/机器人行 Claude 图标 + 待办状态符号。
- `docs/evidence/agent-icons-real-sessions.jpeg`：真实模式「会话」列表，全部会话按 agent 渲染 Claude 品牌图标。
- `docs/evidence/agent-icons-demo-home.jpeg`：演示模式首页，待办状态矢量符号（等待/进行中/待你处理）。
- `docs/evidence/agent-icons-demo-codex.jpeg`：演示模式首页滚动到「最近会话」，codex 会话显示 Codex 品牌图标。
