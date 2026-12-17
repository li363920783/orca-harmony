# 鸿蒙客户端：首页待办直达 + 详情/审批/改状态 + 处理完实时刷新 + 慢因排查

日期：2026-12-17
设备：真机 `9QF0226912028194`（HarmonyOS），分支 `morin/home-items`，基线 `3302e5a`。
构建：`hvigorw --no-daemon assembleHap --mode module -p product=default -p module=entry@default` → `BUILD SUCCESSFUL`；自检 `node scripts/verify-home-items.mjs` → `verify-home-items: ok`。

## 需求原话（逐字）

> 待办事项应该在首页能直接展示并点进去看到具体内容和最新提示，然后可以便捷的审批并且能支持修改item当前的状态，处理完要实时刷新待办事项，我就觉得你这个太慢了，比安卓慢好多，不知道是为什么

## 一、实测结果（真机 hilog，单位 ms）

所有耗时来自客户端 `hilog` 的 `OrcaNative` `timing ...` 日志（`docs/evidence/hilog-home-items.txt` 为 18:02–18:05 原始摘录；17:46–18:01 的日志在设备日志缓冲滚动后已从文件摘录中缺失，数值来自同一设备 `hilog -x` 实测输出）。每条 RPC 都是经 relay（`wss://m-orca.ynzykj.com`）到桌面端主机的往返。

### 1. 首页待办拉取（`readHomeItems`，7 个机器人并行 `bots.items.owner.list`）

桌面端没有跨机器人聚合的待办列表 RPC，客户端只能对每个机器人并行调 `bots.items.owner.list`。

| 时间 | 机器人（并发） | 单 bot RPC ms | 总 `home_items` ms | 首页显示 rows/total |
|---|---|---|---|---|
| 17:46:19–20 | 小崔/老四/兰大一/牡丹江/一诺随访/老七 | 682 / 1237 / 1363 / 1366 / 1738 / 2131 | 2132 | 8 / 94 |
| 17:46:24–27 | 同上 | 1665 / 3940 / 2784 / 2785 / 4319 / 4712 | 4721 | 8 / 94 |
| 17:46:28–32 | 同上 | 1055 / 4004 / 4122 / 4501 / 4505 / 4906 | 4907 | 8 / 94 |
| 17:46:37–41 | 同上 | 1933 / 5432 / 5549 / 5926 / 5929 / 6337 | 6340 | 8 / 94 |
| 18:04:52–54 | 7 bots（含老五 runtime 主机） | 老五 1966；小崔 781；老四 1715；一诺 2466；兰大一 2581；牡丹江 2660；老七 3065 | 3067 | 8 / 98 |
| 18:04:56–57 | 同上 | 683 / 1389 / 1547 / 1672 / 1676 / 2054 / 2439 | 2440 | 8 / 98 |
| 18:05:02 | 同上 | — | 2833 | 8 / 98 |
| 18:05:08 | 同上 | 老五 4509；老七 3348；一诺 2951；兰大一 2339；牡丹江 2341；老四 2219；小崔 952 | 4514 | 8 / 98 |
| 18:05:27 | 同上 | — | 2553 | 8 / 98 |
| 18:00:31（冷启动首次） | 7 bots | — | **11236** | 8 / 98 |
| 17:59:25→18:00:34 典型 | — | — | 2683–2938 | 8 / 98 |

- **典型首页待办整表拿到：2.4–3.1 s；慢尾 4.4–6.8 s，冷启动首拉 11.2 s。**
- 慢点在单 bot 的 `bots.items.owner.list` RPC 本身（0.58–3.1 s，偶发 4.5–6.3 s）；并发时按发起顺序依次变慢（老七经常 2–6 s），说明 relay 单连接/桌面端串行处理排队。客户端已做并行请求、失败降级（单 bot 失败不影响其他机器人）、4 s 独立轮询与在途防重（`homeItemsInFlight`）。
- 首页展示做客户端排序与截断（`needs_you` > 未读 > 其他 open，再按最新活动；最多 8 条），所以 2.4–3.1 s 是整表耗时，不是渲染耗时；`home_items_ui_ms` 与 `home_items ms` 差值 0–1 ms（本地合并/排序）。

### 2. 首页整体刷新（`doRefresh` / `refreshAll`，工作区+机器人+会话缓存）

| 时间 | `refreshAll total_ms` | `refresh_ms` | rows / bots |
|---|---|---|---|
| 17:46:18 | 2324 | 2340 | 319 / 6 |
| 17:46:35 | 3527 | 3548 | 319 / 6 |
| 17:59:53 | 5161 | 5180 | 362 / 7 |
| 18:02:26 | 2562 | 2590 | 362 / 7 |
| 18:02:47 | 6180 | 6197 | 362 / 7 |
| 18:05:10 | 3199 | 3219 | 360 / 7 |

- 首页整体刷新仍在 2.3–6.2 s，主要由 `worktree.ps`（362 行工作区，主主机约 2.8 s，见日志 `host=primary rows_ms=2810 ...`）和 `bots.*` 叠加；旧首页 15 s 全量轮询（`HOME_POLL_MS=15000`）仍在跑，与待办 4 s 轮询并发时会互相拖慢（18:00:31 首拉 11.2 s、18:02:54 6.8 s 均发生在 refreshAll 并发期间）。
- 退出演示模式/重启后的恢复：缓存命中 647–675 ms 先展示上次内容，但真正后端连接和首页待办就绪需 **16–19 s**：18:04:36.586 `demo mode exited` → 18:04:41.457 primary 连接（4.9 s）→ 18:04:48.347 第二台主机 runtime 连接（11.8 s）→ 18:04:55.177 首次 `home_items` 完成（18.6 s）。17:59:02.727 恢复 → 17:59:19.128 首次 `home_items` 完成（16.4 s）。这部分是连接握手/双主机串行 + 首次待办拉取，属于 relay/桌面端侧卡点，客户端在此期间显示“正在读取待办…”。

### 3. 详情打开（首页待办点一行 → 详情页，`bots.items.owner.show newest=true`）

| 时间 | item | `detail_open_ms` | events |
|---|---|---|---|
| 17:46:33–34 | #497 一诺随访 | 1306 | 50 |
| 17:53:13 | #556 兰大一（6 条动态） | 715 | 6 |
| 17:54:56 | #556（重进） | 2374 | 6 |
| 18:02:28 | #445 一诺随访 | 1436 | 50 |

- 典型 0.7–1.4 s；并发轮询时最慢 2.4 s。桌面端 `show` RPC 返回 newest 页（最多 50 条事件，按时间倒序展示“动态 · 最新在上”）；详情本地 `emitChanged → home_item_apply_ms=0–1 ms`。
- 旧路径原本是 4 步（Bots → 机器人 → BotDetailPage → 事项），现在首页 1 次点击直达详情，详情首屏含标题、状态、描述、完成标准、等待、最新动态（倒序）。

### 4. 审批提交 / 改状态（`bots.items.owner.comment` / `bots.items.owner.status`）

**真实模式改状态**（真机 item #556 兰一 HIS ODS 三表历史行回补，测试后已恢复）：

| 操作 | 时间 | RPC/action 日志 | 首页乐观更新 | 详情静默刷新 |
|---|---|---|---|---|
| 进行中 → 计划中 | 17:55:39.856 | `action_ms kind=status write_ms=522 emit_ms=1` | `home_item_apply_ms=0 status=planned` | `detail_refresh_ms=490` |
| 计划中 → 进行中（恢复） | 17:55:47.820 | `action_ms kind=status write_ms=470 emit_ms=1` | `home_item_apply_ms=0 status=working` | `detail_refresh_ms=469` |
| 进行中 → 等待中（带等待原因 `waiting for CI`） | 17:55:14.000 | `action_ms kind=status write_ms=475 emit_ms=1` | `home_item_apply_ms=1 status=waiting` | `detail_refresh_ms=456`，返回状态仍是 `working`（见卡点 3） |

- 写 RPC 往返 470–522 ms（经 relay/桌面端），客户端提交后本地事件/状态/首页行更新 **0–1 ms**，随后后台静默刷新详情 0.46–0.49 s，不阻塞界面、不整页重拉。
- 真机上 7 个机器人的待办 `needs=0`（无 open 的 needs_you 事项），无法对真实事项做快捷审批；快捷审批在演示模式验证：首页行内快捷回复 `action_ms kind=home_reply write_ms=0 ui_ms=0 total_ms=0`，行立即变为“已回复：保持 12（推荐）/ 进行中 / 刚刚”（`home-items-demo-replied.jpeg`）；详情页决策按钮回复后 `home_item_apply_ms=0 status=working`，状态从待你处理变为进行中（`home-items-demo-detail-replied.jpeg`）。真实快捷审批的写入耗时未直接测到，标注【未验证】；同一写入通道的 `owner.status` 实测为 470–522 ms。
- 等待中状态原先失败根因（已修）：桌面 `bots.items.owner.status` 要求 `waiting` 的原因放在 `note` 字段，旧客户端发到了 `comment` 字段（桌面报 `invalid_argument: Say what it waits on.`）。已改为传 `note`，并在详情状态面板选“等待中”时展开必填输入框。

### 5. 处理完实时刷新待办

- 详情页任何操作（审批/评论/改状态/延后）通过 `onChanged` 回调到首页 `applyHomeItemChange`，本地 0–1 ms 替换/重排/移除该行，不整页重拉、不依赖 15 s 轮询。
- 首页行内快捷回复：先乐观更新本地行（0 ms），再只刷新该机器人（`readBotHomeItems`，避免全量 7 bots）。
- 真机操作后回退首页截图 `home-items-updated.jpeg` 可见 #556 更新时间变为“刚刚”、列表顺序变化，无需手动刷新。
- 待办独立轮询周期 4 s（`HOME_ITEMS_POLL_MS=4000`），只在前台总览页且无子页面时运行；实测两次完成间隔 3.7–6.0 s（因为单次拉取 2.4–4.5 s 占用在途）。

## 二、与安卓端对比（只读源码事实，未运行安卓端测耗时）

只读查看 `/Users/limaolin/orca/workspaces/orca/relay-worktrees-fix/mobile`（未修改、未运行）：

- 安卓/RN 首页 Feed 段落只有：机器人行（`MobileHomeBots`）、活跃 Agent（`MobileHomeActiveAgents`）、主机/任务/更新卡片，**没有首页逐条待办列表**（`mobile/src/home/tabs/MobileHomeFeedTab.tsx:129-160`）；要看待办仍需进 Bots/机器人页面；这一点鸿蒙当前实现是更直接的。
- 安卓的首页机器人数据查询：`HOME_BOTS_REFRESH_FLOOR_MS = 3000`、`staleTime: 3000`、`refetchOnWindowFocus: true`、事件驱动 `events: ['botsChanged', 'relayHostsChanged']` + 3 s 地板，**没有固定定时轮询**（`mobile/src/home/bots/home-bots-query.ts:16,79-89`）。
- 安卓事项详情：首次 `readBotItem(client, uid, { newest: true })`，后续只按 `after` 游标增量读最新事件，不每次整页重读（`mobile/src/bots/items/use-phone-bot-item-view.ts:49,71,104`）。
- 安卓事项操作：评论有 pending/optimistic 展示（`mobile/src/bots/items/use-phone-bot-item-pending-comments.ts`、`MobileBotItemPage.tsx:113-131,149`），列表读由 `botsChanged` 事件/重连/前台触发（`mobile/src/bots/items/use-phone-bot-items.ts:2,38-42`），不靠长轮询等待。
- 结论（源码事实）：安卓“手感快”主要来自事件驱动刷新、乐观 pending 和增量事件读取；鸿蒙旧版是 15 s 全量轮询 + 4 步跳转 + 操作后整页静默重读。本任务已把这三点客户端侧改掉（首页直达 + 4 s 独立待办轮询 + 乐观本地更新 + 定向单 bot 刷新 + `newest:true`），统一走 `botsChanged` 事件需要桌面端/连接层支持，当前 `ConnectionService` 未暴露对应事件订阅，标注【未验证/建议】。安卓端实际毫秒数未测（无安卓真机运行），不入表。

## 三、客户端慢点与修复前后

| 客户端慢点（修复前） | 修复 | 修复后实测 |
|---|---|---|
| 首页无待办，需 Bots→机器人→详情→事项列表 4 步 | 首页新增待办区块，`needs_you`/未读/最新活动排序，点一行直达详情（`OverviewTab.ets:616-663`、`Index.ets:1058-1062,1692-1706`） | 1 次点击进详情；详情打开 0.7–1.4 s |
| 首页全量轮询 15 s，待办等轮询 | 待办独立 4 s 轮询，且在途防重、仅总览页前台运行；详情/操作后立即本地更新（`Index.ets:91,971-980,988-1042,1066-1091`） | 操作→首页行更新 0–1 ms；待办拉取 2.4–3.1 s（典型） |
| 详情操作后整页重拉 | 乐观本地提交 + 后台静默刷新 + 定向单 bot 刷新（`BotItemDetailPage.ets:170-185,192-285`、`Index.ets:1094-1147`） | 写入 470–522 ms 后 UI 0–1 ms 更新；静默刷新 0.46–0.49 s |
| 详情读 `owner.show` 不带 newest，最新活动在尾页 | `readBotItem(..., true)` 传 `newest:true`，详情“动态 · 最新在上”倒序（`botItemsApi.ets:469-472,549-556`、`BotItemDetailPage.ets:331-339,650-665`） | 50 条事件详情 1.3–1.4 s |
| 等待中状态改不了（发错 `comment` 字段） | `OwnerStatusRequest.note` + 等待原因必填输入（`botItemsApi.ets:481-486,569-578`、`BotItemDetailPage.ets:249-285,450-490`） | 写 475 ms；桌面接受 note，但见卡点 3 |
| 详情快捷审批后本地状态仍显示待你处理 | 答题（questionId 非空）本地状态同步置为 `working`（`BotItemDetailPage.ets:199-235`） | 演示详情回复后立即显示“进行中”（`home_item_apply_ms=0 status=working`） |
| 退出演示后待办空窗显示“没有待办事项” | `homeItemsLoading` 初始为 true，退出演示置 true，连接前显示“正在读取待办…”（`Index.ets:150,395,1023,1030,1036`） | 退出演示后首屏显示“正在读取待办…”，就绪后自动加载 |

## 四、卡点与未验证项

1. **桌面/relay 侧慢（卡点）**：无跨 bot 聚合的待办 RPC，每个 bot 的 `bots.items.owner.list` 0.5–3 s（并发时 4–6 s），首页待办整表 2.4–3.1 s、冷启动 11.2 s；首页整体 `refreshAll` 2.3–6.2 s（`worktree.ps` 362 行），旧 15 s 全量轮询仍会与待办轮询争抢。客户端侧已并行/降级/分离轮询，进一步降耗需桌面端做聚合待办 RPC 或缓存，或调低全量轮询频率/裁剪 worktree.ps 负载。
2. **连接恢复慢（卡点）**：退出演示/冷启动从缓存展示到待办就绪 16–19 s（primary 握手 ~5 s、第二台 runtime 主机 ~7 s、首次待办 2.4–3.1 s）。属 relay/多主机握手，客户端无法在本次范围内解决；期间已用缓存 +“正在读取待办…”过渡。
3. **等待中状态在运行主机上未生效（桌面/主机侧现象，卡点）**：客户端已按契约发 `status=waiting` + `note`（如 `waiting for CI`），桌面接受 note 并写入“等待”文本，但运行主机返回的状态仍是 `working`（`18:00` 机器人对 #445 也产生“把状态从「进行中」改为「进行中」”的同形事件）。客户端本地乐观状态会被随后 `detail_refresh_ms=456` 的 `working` 覆盖；需要桌面端排查 `ownerStatus → waiting` 分支。
4. **真实快捷审批耗时【未验证】**：测试时 7 个机器人所有 open 待办 `needs=0`，没有真实的 `needs_you` 可审批；演示模式验证了 UI 与本地刷新，真实 `owner.comment` 快捷审批耗时未直接测到（同 RPC 写入通道 hint：status 写入 470–522 ms）。
5. **安卓端实测耗时【未验证】**：安卓端只做了只读源码对比，未运行测量毫秒数。
6. **真机测试副作用**：为验证改状态，对真实事项 #556（兰一 HIS ODS 三表历史行回补）做了 进行中→计划中→进行中 恢复，并试过一次等待中（备注 `waiting for CI`）；其状态已恢复“进行中”，但动态里留下了 3 条测试 status 事件，且等待中事件在主机侧记为“进行中→进行中”。除此之外未改任何真实数据；未做 push、未发版、未动 AGC/生产库/服务。
7. **构建/测试**：`hvigorw assembleHap` 成功；`node scripts/verify-home-items.mjs` 通过（排序、过滤迟到/延后、合并、摘要截断、快捷回复文本）。

## 五、改动清单（文件:行号）

- `entry/src/main/ets/orca/app/botItemsApi.ets`
  - `OwnerShowRequest.newest`（469–472）；`readBotItem` 支持 `newest`（549–556）
  - `OwnerStatusRequest.note`（481–486）；`setBotItemStatus` 传 `note`（569–578）
  - `commentBotItem`（581–592）
- `entry/src/main/ets/orca/app/homeItems.ts`（新增，纯 TS 可 Node 自检）
  - `HOME_ITEMS_LIMIT`（6）；`HomeItemReplyInfo/DecisionInfo/Row`（8–40）；`homeItemSummary`（78）；`rankHomeItems`（113）；`mergeBotHomeItems`（140）；`homeReplyText`（155）
- `entry/src/main/ets/orca/app/homeItemsApi.ets`（新增）
  - `HomeItemsPage`（29）；`homeRowFromItem`（46）；`toBotItem`（87）；`home_bot_items` 计时（147）；`readHomeItems`（164–193）；`readBotHomeItems`（195）
- `entry/src/main/ets/orca/app/demoData.ets`
  - 演示待办 `buildDemoItems`（191–234，含 needs_you 快捷回复示例）
- `entry/src/main/ets/pages/bots/BotItemDetailPage.ets`
  - 默认 `@Param botName/demoMode/onChanged`；`waitInputOpen/waitDraft`（85–86）
  - `makeEvent/load(quiet)/emitChanged/commitLocal`（105–185）
  - `send` 乐观回复+答题置 working（192–245）；`changeStatus` 乐观改状态 + `note`（249–285）；`snooze` 计时（288–316）
  - `newestEvents`（331–339）；状态事件带 note（350–356）；`statusOption/statusSheet` 等待原因输入（424–490）；`bindSheet` 高度（733）
  - 动态倒序“动态 · 最新在上”展示（650–665）
- `entry/src/main/ets/pages/home/OverviewTab.ets`
  - 待办参数/事件（100–108）；`todoLine` 行与快捷回复（388–471）；首页待办区块（616–663）
- `entry/src/main/ets/pages/Index.ets`
  - `HOME_ITEMS_POLL_MS=4000`（91）；状态（148–155）；演示进入/退出（360,395）；连接后加载（547,574–575）；`doRefresh` 后刷新（933）
  - `startHomeItemsPoll`（971–980）；`loadHomeItems`（988–1042）；`botForRow/openHomeItem`（1044–1062）
  - `applyHomeItemChange`（1066–1091）；`refreshHomeItemsForBot`（1094–1112）；`quickReplyFromHome`（1115–1147）；`applyLocalReply`（1149+）
  - `home-item` 页面分支（1692–1710）；OverviewTab 参数接线（2319–2321）
- `scripts/verify-home-items.mjs`（新增）
- `docs/evidence/`
  - `home-items-report.md`（本报告）
  - `hilog-home-items.txt`（真机 hilog 原始摘录，18:02–18:05）
  - 截图：`home-items-home.jpeg`（首页待办区块 8 条）、`home-items-updated.jpeg`（改状态后首页立即更新“刚刚”）、`home-items-detail.jpeg`（详情内容+最新动态）、`home-items-status-sheet.jpeg`（改状态面板+等待原因输入）、`home-items-status-planned.jpeg`（改为计划中+toast）、`home-items-demo-home.jpeg` / `home-items-demo-replied.jpeg`（演示首页快捷审批前后）、`home-items-demo-detail.jpeg` / `home-items-demo-detail-replied.jpeg`（演示详情快捷审批前后）

## 六、建议（可推翻）

- 桌面端新增跨 bot 聚合待办 RPC（一次返回全部 open 项的精简字段：uid/bot/title/status/question/wait/lastActivityAt/未读），首页待办可压到 1 次 RTT（预计 0.5–1 s 级）；否则当前 7 次并发 list 受 relay 排队限制，用户感知仍在 2.5–3 s。
- 首页 15 s 全量 `doRefresh`（含 `worktree.ps` 362 行）与待办 4 s 轮询并存会互相拖慢；若无桌面端改动，可把全量工作区轮询放宽到 30–60 s 或只刷新可见区，减少与待办的并发争抢。
- 待办可在本地缓存上次结果（类似首页快照），冷启动先显示缓存待办再后台刷新，避免连接 16–19 s 内只有“正在读取待办…”。
- 安卓端的 `botsChanged` 事件驱动、`after` 游标增量事件读取、pending 评论若能在 `ConnectionService` 层接入，可替代 4 s 轮询并让详情刷新也只追增量；当前客户端未接入该事件流，属后续可推翻方向。