# 鸿蒙应用市场上架驳回修复报告：界面图标最小尺寸 + 色彩对比度

- 修复分支：`morin/integration-20261218`（worktree `integration-20261218`）
- 修复提交：`5b4073a`（本地提交，未 push / 未合并 / 未上传 AGC）
- 构建产物：`entry/build/default/outputs/default/entry-default-signed.hap`
  - sha256：`da7b433cfaf13dbb06ba430844a17e0021c0892bd7e381c641d721c3591f9fbc`
  - unsigned：`entry/build/default/outputs/default/entry-default-unsigned.hap`
  - unsigned sha256：`ed7b4e5c30a5e05ee4fc7cb1992a74a957d19154567662f031aae28551cf77f6`
- 验证脚本：`node scripts/verify-market-ux.mjs`（新增），以及原有 4 个 `scripts/verify-*.mjs`，全部通过。

## 1. 规范来源与判定口径

华为设计指南页面为 SPA，直接抓取只返回 Angular 壳，无法读取正文；实际采用的官方规则文本来自 AppAnalyzer 全量规则镜像，并与华为开发者论坛 FAQ 对照：

1. 华为设计指南（页面直取失败，作为规范入口记录）：
   `https://developer.huawei.com/consumer/cn/doc/design-guides/ux-guidelines-general-0000001760708152`
2. AppAnalyzer 规则文本镜像（`/tmp/app-analyzer-rules.md` 第 92–96 行，对应官方 AppAnalyzer 规则）：
   `https://raw.githubusercontent.com/liasica/harmonyos-skills/master/harmonyos/references/harmonyos-guides/ide-app-analyzer-all-rules.md`
   - 界面图标：“应用的界面图标大小需满足最小尺寸要求：手机/折叠屏/平板图标大小不小于 12vp（推荐），最小不得小于 8vp（必须）。”
   - 色彩对比度：“应用使用的色彩需满足最小对比度要求：1）图标或标题文字与背景对比度大于 3:1。2）正文文字与背景对比度大于 4.5:1。”
   - 字体大小（相关）：“手机/折叠/平板文本字号不小于 12vp（推荐），最小不得小于 8vp（必须）。”
   - 点击热区（相关）：“至少为 48vp×48vp（推荐），不得小于 40vp×40vp（必须）。”
3. 图标 FAQ 镜像（含 7×7vp 负例 / ≥8vp 正例）：
   `https://bbs.itying.com/topic/69ad8886dc652800528fb90c`
4. 华为开发者论坛原帖（不可直接抓取，仅作为索引来源）：
   `https://developer.huawei.com/consumer/cn/forum/topic/0204198799066197038?fid=0102104600515103427`

对比度计算口径：WCAG 相对亮度 `L = 0.2126R + 0.7152G + 0.0722B`（sRGB 分量反 gamma），对比度 `(L1 + 0.05) / (L2 + 0.05)`；半透明颜色先按 alpha 与底层表面合成再计算。下文数值均保留 2 位小数。

## 2. 图标尺寸审计

### 2.1 应用图标 / 启动图标

| 资源 | 当前尺寸 | 要求/核验 | 结论 |
|---|---|---|---|
| `AppScope/resources/base/media/foreground.png` / `background.png` | 1024×1024 RGBA/RGB | 分层图标 1024×1024 | 合规 |
| `entry/src/main/resources/base/media/foreground.png` / `background.png` | 1024×1024 | 分层图标 1024×1024 | 合规 |
| `entry/src/main/resources/base/media/startIcon.png` | 512×512 | 启动图标 ≥512×512 | 合规 |
| `entry/src/main/resources/base/media/icon.png` | 512×512 | 备用图标 ≥512×512 | 合规 |

`AppScope/app.json5` 引用 `$media:layered_image`（`layered_image.json` 映射 foreground/background），`module.json5` 引用 `$media:layered_image` 与 `$media:startIcon`。图标为深色底 + 白色 Orca 标记 + 青绿色光晕，前景与背景对比明显满足 3:1 图标对比要求（静态目视核验，未做像素级测量）。

老板补充“图标可以自己创意/不用原来的”：已核对驳回文案明确指向“界面图标最小尺寸”，不是应用图标；应用图标当前合规，本次不改设计。如后续需要新视觉，可在不改变 1024 分层与启动图标尺寸的前提下替换。

### 2.2 应用内图标违规与修复

判定线：SymbolGlyph、Image、LoadingProgress、文字图标等可识别图标统一提升到推荐值 12vp；状态/指示圆点不低于强制下限 8vp。

| 文件:行号（修复后行号） | 原尺寸 | 修复后 | 说明 |
|---|---|---|---|
| `pages/home/WorkspacesTab.ets:248` | 11vp | 12vp | `arrow_up_right` |
| `pages/home/WorkspacesTab.ets:260` | 10vp | 12vp | `bell_fill` |
| `pages/home/WorkspacesTab.ets:265` | 11vp | 12vp | `pin_fill` |
| `pages/home/WorkspacesTab.ets:305` | 10vp | 12vp | 子工作区展开 chevron |
| `pages/chat/ChatRows.ets:109` | 11vp | 12vp | 铃铛 SymbolGlyph |
| `pages/ChatPage.ets:2460` | 11vp | 12vp | 审批详情 chevron_right |
| `pages/chat/ChatRows.ets:322-323` | 11vp | 12vp | LoadingProgress |
| `pages/FilesPage.ets:241` | 11vp | 12vp | `Text(iconOf(...))` |
| `pages/FilePreviewPage.ets:304` | 11vp | 12vp | `Text(iconOf(...))` |
| `pages/WorkspaceDetail.ets:193` | 11vp | 12vp | 分支图标 `'⑂'` |
| `pages/chat/ChatRows.ets:788` | 11vp | 12vp | 勾号 `'✓'` |
| `orca/ui/StatusDot.ets:4,44-47` | 调用方 6/7vp | 组件内 clamp 到 8vp | `StateMark` 全局下限；调用方 `AgentMark.ets:164`、`WorkspacesTab.ets:238`、`WorkspaceDetail.ets:177`、`BotChatsSection.ets:648` |
| `pages/ChatPage.ets:1941` | 7×7vp | 8×8vp | 头部状态点 |
| `pages/DemoChatPage.ets:368` | 6×6vp | 8×8vp | 演示横幅指示点 |
| `pages/DemoPlaceholderPage.ets:40,64` | 6/7vp | 8vp | 指示点 |
| `pages/DemoWorkspacePage.ets:133` | 6×6vp | 8×8vp | 禁用行指示点 |
| `pages/GuidePage.ets:166,254-255` | 6vp / 7vp | 8vp / 8vp | 列表圆点、轮播指示点（高 8） |
| `pages/Index.ets:3127,3182` | 7×7vp | 8×8vp | 演示横幅、连接状态点 |
| `pages/SettingsPage.ets:409,485` | 7×7vp | 8×8vp | 电脑/链路状态点 |
| `pages/TerminalPage.ets:239` | 7×7vp | 8×8vp | 连接状态点 |
| `pages/automations/AutomationDetailPage.ets:241` | 7×7vp | 8×8vp | 运行状态点 |
| `pages/bots/BotDetailPage.ets:882-883,926-927` | 6×6vp | 8×8vp | 未读/新增提示点 |
| `pages/bots/BotItemDetailPage.ets:733` | 6×6vp | 8×8vp | 动态时间线圆点 |
| `pages/bots/BotItemsPage.ets:162-163` | 7×7vp | 8×8vp | 未读点 |
| `pages/home/OverviewTab.ets:516-517` | 6×6vp | 8×8vp | 未读点 |
| `pages/chat/Markdown.ets:640` | 5×5vp | 8×8vp | 列表圆点 |

其他已核验合规项：
- `pages/Index.ets` 底部 Tab 图标 SymbolGlyph 20vp，Tab 文字 9vp（文字规则最小 8vp，通过；非图标）。
- 所有 `Image(...)` 显式数值尺寸均 ≥12vp；`AgentMark` 调用方 markSize 最小 12vp（`SessionTabsBar.ets:64`）；`BotAvatar` diameter 最小 32vp；`Image` 内嵌资源（mascot/上传图片）按 32–88vp 显示。
- 装饰性元素不计入“界面图标”（未改）：`orca/ui/Chrome.ets:149` 颗粒纹理圆点（1.6/3.2vp，opacity 0.05）、进度条高度 4vp（`TopProgressBar`/`UsageTab`）、分隔条宽度 2–3vp（`Markdown.ets:610`、`WorkspaceDetail.ets:574`、`FilePreviewPage.ets:428`）、布局占位 `Row().height(6)`（`FilePreviewPage.ets:449`）。

## 3. 色彩对比度审计与修复

### 3.1 主题 token 修改（`entry/src/main/resources/base/element/color.json` 与 `dark/element/color.json`）

| 主题 | token（定义行） | 修改前 | 修改后 | 代表使用位置 | 背景 | 修复前 | 修复后 | 门槛 |
|---|---|---|---|---|---|---|---|---|
| 亮 | `muted` (L40) | `#777777` | `#5A5A5A` | `FilesPage.ets:287` | canvas `#FDFCFB` | 4.37 | 6.73 | ≥4.5 |
| 亮 | `muted` | `#777777` | `#5A5A5A` | 同上 | raised `#FFFFFF` | 4.48 | 6.90 | ≥4.5 |
| 亮 | `muted` | `#777777` | `#5A5A5A` | `BotActivityPage.ets:193` | subtle `#F1F0ED` | 3.93 | 6.05 | ≥4.5 |
| 亮 | `muted` | `#777777` | `#5A5A5A` | `BotActivityPage.ets:193` | pill `#E4E2DD` | 3.46 | 5.33 | ≥4.5 |
| 亮 | `faint` (L44) | `#AAA8A2` | `#666460` | `McpServersPage.ets:357` | canvas | 2.32 | 5.76 | ≥4.5 |
| 亮 | `faint` | `#AAA8A2` | `#666460` | 同上 | raised | 2.38 | 5.90 | ≥4.5 |
| 亮 | `faint` | `#AAA8A2` | `#666460` | `WorkspacesTab.ets:279` | subtle | 2.09 | 5.18 | ≥4.5 |
| 亮 | `faint` | `#AAA8A2` | `#666460` | `WorkspacesTab.ets:279` | pill | 1.84 | 4.56 | ≥4.5 |
| 亮 | `muted_alt` (L52) | `#A1A1AA` | `#666460` | `StatusDot.ets` 等 | canvas | 2.50 | 5.76 | ≥4.5 |
| 亮 | `danger` (L120) | `#EF4444` | `#B91C1C` | `WorkspaceDetail.ets:336` | canvas | 3.67 | 6.31 | ≥4.5 |
| 亮 | `danger` | `#EF4444` | `#B91C1C` | `SourceControlPage.ets:1077` | diff_del `#FDEDED` | 3.32 | 5.70 | ≥4.5 |
| 亮 | `danger` | `#EF4444` | `#B91C1C` | 同上 | subtle | 3.30 | 5.68 | ≥4.5 |
| 亮 | `danger` | `#EF4444` | `#B91C1C` | 错误态 | error_surface `#FFF4F4` | 3.49 | 6.01 | ≥4.5 |
| 亮 | `running` (L132) | `#10B981` | `#046C4E` | `SourceControlPage.ets:981` | canvas | 2.48 | 6.29 | ≥4.5 |
| 亮 | `running` | `#10B981` | `#046C4E` | `StatusDot.ets:87` | subtle | 2.23 | 5.65 | ≥4.5 |
| 亮 | `transitioning` (L136) | `#3B82F6` | `#1D4ED8` | `WorkspaceDetail.ets:214` | canvas | 3.59 | 6.54 | ≥4.5 |
| 亮 | `transitioning` | `#3B82F6` | `#1D4ED8` | 同上 | subtle | 3.23 | 5.88 | ≥4.5 |
| 亮 | `active_dot` (L140) | `#F59E0B` | `#B45309` | `WorkspacesTab.ets:225` 文件夹图标 | canvas | 2.10 | 4.90 | ≥3（图标） |
| 亮 | `active_dot` | `#F59E0B` | `#B45309` | 同上 | subtle | 1.88 | 4.41 | ≥3（图标） |
| 亮 | `notice_warning` (L144) | `#D97706` | `#8F5300` | `ChatPage.ets` 警告文字 | canvas | 3.11 | 6.02 | ≥4.5 |
| 亮 | `notice_warning` | `#D97706` | `#8F5300` | `BotDetailPage.ets` 分组提示 | subtle | 2.80 | 5.41 | ≥4.5 |
| 亮 | `notice_success` (L148) | `#16A34A` | `#13663A` | `McpServerDetailPage.ets:486` | canvas | 3.22 | 6.86 | ≥4.5 |
| 亮 | `notice_success` | `#16A34A` | `#13663A` | `SourceControlPage.ets:1076` | subtle/diff_add | 2.89 | 6.16 | ≥4.5 |
| 亮 | `session_accent` (L152) | `#18866A` | `#146B56` | `WorkspaceDetail.ets:536` | subtle | 3.96 | 5.64 | ≥4.5 |
| 亮 | `accent_blue` (L216) | `#225BE3` | `#1D4ED8` | `BotsTab.ets:107`（改用新 token） | pill | 4.42 | 5.18 | ≥4.5 |
| 暗 | `muted` (L40) | `#A3A3A3` | `#B4B4B4` | `FilesPage.ets:287` | canvas | 7.89 | 9.60 | ≥4.5 |
| 暗 | `faint` (L44) | `#737373` | `#A0A0A0` | `McpServersPage.ets:357` | canvas | 4.20 | 7.61 | ≥4.5 |
| 暗 | `faint` | `#737373` | `#A0A0A0` | 同上 | raised `#1F1F1F` | 3.48 | 6.30 | ≥4.5 |
| 暗 | `faint` | `#737373` | `#A0A0A0` | 同上 | subtle `#292929` | 3.07 | 5.56 | ≥4.5 |
| 暗 | `danger` (L120) | `#EF4444` | `#F87171` | `WorkspaceDetail.ets:336` | raised | 4.38 | 5.96 | ≥4.5 |
| 暗 | `danger` | `#EF4444` | `#F87171` | `ChatRows.ets` | bubble `#2A2A2A` | 3.81 | 5.19 | ≥4.5 |
| 暗 | `danger` | `#EF4444` | `#F87171` | 同上 | subtle | 3.87 | 5.26 | ≥4.5 |
| 暗 | `transitioning` (L136) | `#3B82F6` | `#60A5FA` | `WorkspaceDetail.ets:214` | raised | 4.48 | 6.48 | ≥4.5 |
| 暗 | `transitioning` | `#3B82F6` | `#60A5FA` | 同上 | dialog `#242424` | 4.22 | 6.11 | ≥4.5 |
| 暗 | `accent_blue_text`（新增 L219，替代原 `accent_blue` 文字/图标用法） | `#3276F2` | `#8AB4FF` | `BotsTab.ets:107` | raised | 3.93 | 7.89 | ≥4.5 |
| 暗 | `accent_blue_text` | `#3276F2` | `#8AB4FF` | `BotDetailPage.ets:1022` | subtle | 3.47 | 6.96 | ≥4.5 |
| 暗 | `accent_blue_text` | `#3276F2` | `#8AB4FF` | 同上 | pill | 3.29 | 6.59 | ≥4.5 |

新增 token（明暗两套资源同位置）：
- `danger_fill`（L124）：`#B91C1C`，两套主题相同，白字对比度 `6.47:1`（原 `danger #EF4444` 白字 `3.76:1`）。
- `badge_neutral`（L128）：`#6B6B6B`，两套主题相同，白字对比度 `5.33:1`（原 `#C4C2BC` 白字 `1.78:1`）。
- `accent_blue_text`（L219）：亮 `#1D4ED8`，暗 `#8AB4FF`；`accent_blue` 保留给 FAB/背景使用（暗 `#3276F2` 底上白色 “+” 图标 `4.19:1 ≥ 3:1`）。

### 3.2 代码中的字面量颜色修复

| 文件:行号 | 类型 | 修复前 | 修复后 | 对比度 |
|---|---|---|---|---|
| `orca/ui/StatusDot.ets:182` | CountBadge 红底白字 | `#EF4444` | `danger_fill` `#B91C1C` | 3.76 → 6.47 |
| `orca/ui/StatusDot.ets:182` | CountBadge 灰底白字 | `#C4C2BC` | `badge_neutral` `#6B6B6B` | 1.78 → 5.33 |
| `WorkspaceDetail.ets:734`、`BotGroupsPage.ets:189`、`BotSharingPage.ets:333`、`BotWhoCanAskPage.ets:367,619`、`McpServersPage.ets:218` | 白字实心危险按钮/徽标 | `danger #EF4444` | `danger_fill #B91C1C` | 3.76 → 6.47 |
| `mcp/McpServersPage.ets:213` | 徽标文字 | `on_primary_action`（暗主题为近黑） | `Color.White` | 暗色 danger_fill 上提升到 6.47 |
| `home/WorkspacesTab.ets:405` | 左滑置顶白字按钮 | `#F59E0B` | `#9A5B00` | 2.15 → 5.43 |
| `home/WorkspacesTab.ets:413` | 左滑未读白字按钮 | `#3B82F6` | `#1D4ED8` | 3.68 → 6.70 |
| `ChatPage.ets:328` | 头部 idle 状态点 | `#AAA8A2` | `$r('app.color.faint')` | canvas 2.32 → 5.76 |
| `orca/ui/StatusDot.ets:3-24` | `C_*` 硬编码状态色 / `stateColor` | `#10B981` 等 5 个固定值 | 主题 token `running/notice_warning/transitioning/notice_success/faint` | 随亮暗主题各自生效 |
| `orca/ui/BotAvatar.ets:70-80,109` | 头像首字母 | 固定 `#1D2B36`（深色底色如 `#3a3f4b` 仅 1.37） | 深色底色用白色（10.54），浅色底色用 `ink` token | 1.37 → 10.54（深色底色） |

说明：`WorkspacesTab.ets:153,166` 的绿色计数胶囊底色 `#1A18866A` 与 `session_accent_text` 在亮/暗合成后分别为 `4.99:1` / `6.27:1`，已纳入回归脚本校验。

## 4. 修改文件与行号（提交 `5b4073a`）

- `entry/src/main/resources/base/element/color.json`：L41,45,53,121-129,133,137,141,145,149,153,185,217-221,224
- `entry/src/main/resources/dark/element/color.json`：L41,45,53,121-129,137,218-221,224
- `entry/src/main/ets/orca/ui/StatusDot.ets`：L3-24,44-76,182
- `entry/src/main/ets/orca/ui/BotAvatar.ets`：L3,68-80,109,128,136
- `entry/src/main/ets/pages/ChatPage.ets`：L326-328,1941,2460
- `entry/src/main/ets/pages/home/WorkspacesTab.ets`：L248,260,265,305,405,413
- `entry/src/main/ets/pages/chat/ChatRows.ets`：L109,322-323,788
- `entry/src/main/ets/pages/FilesPage.ets`：L241
- `entry/src/main/ets/pages/FilePreviewPage.ets`：L304
- `entry/src/main/ets/pages/WorkspaceDetail.ets`：L193,734
- `entry/src/main/ets/pages/bots/BotGroupsPage.ets`：L189
- `entry/src/main/ets/pages/bots/BotSharingPage.ets`：L333
- `entry/src/main/ets/pages/bots/BotWhoCanAskPage.ets`：L367,619
- `entry/src/main/ets/pages/mcp/McpServersPage.ets`：L213,218
- `entry/src/main/ets/pages/home/BotsTab.ets`：L107
- `entry/src/main/ets/pages/home/OverviewTab.ets`：L290,470,479,484,516-517,560
- `entry/src/main/ets/pages/home/SessionsTab.ets`：L291
- `entry/src/main/ets/pages/bots/BotDetailPage.ets`：L797,882-883,926-927,962,1022,1030,1067
- 8×8vp 指示点：`DemoChatPage.ets:368`、`DemoPlaceholderPage.ets:40,64`、`DemoWorkspacePage.ets:133`、`GuidePage.ets:166,254-255`、`Index.ets:3127,3182`、`SettingsPage.ets:409,485`、`TerminalPage.ets:239`、`automations/AutomationDetailPage.ets:241`、`bots/BotItemDetailPage.ets:733`、`bots/BotItemsPage.ets:162-163`、`chat/Markdown.ets:640`
- 新增：`scripts/verify-market-ux.mjs`

## 5. 验证结果

- `node scripts/verify-android-layout.mjs`：ok
- `node scripts/verify-home-items.mjs`：ok
- `node scripts/verify-session-paging.mjs`：`OK: window=86400000ms page=20 older=55 pages=3`
- `node scripts/verify-ux-fixes.mjs`：ok
- `node scripts/verify-market-ux.mjs`：`ok (icons >= 12vp, dots >= 8vp, contrast text >= 4.5:1 / icons >= 3:1)`
- 构建：`hvigorw --no-daemon assembleHap --mode module -p product=default -p module=entry@default` → `BUILD SUCCESSFUL`（见顶部产物与 sha256）

未执行/阻塞项：
- 未运行模拟器/真机截图验证（未占用设备、未触碰配对状态）；本报告以静态扫描 + 哈希校验 + HAP 构建作为可复现证据。Huawei AppAnalyzer 在线检测与 AppGallery 复审仍需在华为侧执行。
- 规范页面 `developer.huawei.com` 为 SPA，直取无正文；已用官方 AppAnalyzer 规则镜像 + 论坛 FAQ 镜像取证，来源已在第 1 节列出。
- 当前集成分支不含 1.0.2 正式发布配置：`morin/release-102` 提交 `68fc4e8` 相对共同祖先 `5da7b30` 的差异仅在 `.gitignore`、`AppScope/app.json5`（bundle `com.morin.orca`，version 1.0.2/1000002）、`build-profile.json5` release 签名配置、字符串资源；本分支 `AppScope/app.json5` 仍是 `dev.orca.harmony` 1.0.0/1000000，`release` product 无签名配置。
- 重建正式发布包需：在 `morin/release-102` 上合入/移植本次修复（或走后续合入流程），补齐 AGC release 签名证书/Profile 与 `bundleName=com.morin.orca`、`versionCode/versionName` 递增到 1000002/1.0.2，构建 release APP 并在 AGC 重新上传提交审核。本次未修改任何 AGC/后台/签名密钥配置。