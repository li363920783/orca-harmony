# orca-harmony · OrcaHM 鸿蒙客户端

Orca 桌面的**原生 ArkTS / ArkUI** 手机客户端。不包 ArkWeb、不复用 Web 客户端代码：
配对、E2EE 会话、RPC 协议与全部界面都由本工程实现。

- 应用名：`OrcaHM`；应用市场发布包名：`com.morin.orca`
- 工程包名：本仓库 `main` 分支的 `AppScope/app.json5` 为开发期包名 `dev.orca.harmony`（与本地调试签名 Profile 绑定）；发布时按 AGC 应用包名调整
- 工程：DevEco Studio 工程根目录（HarmonyOS SDK API 26，ArkUI 组件 V2）

## 已实现

| 页面 | 能力 |
|---|---|
| 总览 | 工作区/Agent/待你处理统计、机器人卡片、最近对话、更多入口 |
| 机器人 | 按电脑分组、状态点、待你处理数；详情（身份/权限/工具/连接器/谁可询问/agent/电脑） |
| 会话 | 按状态/工作区/项目/agent 分组，筛选面板，空闲折叠；会话详情带实时流式聊天 |
| 工作区 | 按项目分组、置顶/未读、子工作区分支树；详情（文件/终端/源码管理/重命名/删除） |
| 自动化 | 定时/事件/一次性任务列表、开关、最近运行、详情 |
| 使用情况 | 每台电脑 `stats.summary`：已启动智能体数、智能体时间、PR 数 |
| 聊天 | 原生 Markdown（标题/列表/引用/代码高亮/GFM 表格/图片）、工具调用分组、思考耗时、实时流式 |
| 聊天输入区 | `@` 引用工作区文件、`/` 斜杠命令、模型选择 chip、多终端标签条（新建/切换/关闭） |
| 其它 | 文件浏览与预览、终端（含键盘快捷键条）、源码管理、任务、历史会话、MCP、设置、外观 |

## 运行

### 1. 桌面端准备

在桌面上跑：

```bash
orca pair --mobile          # 打印二维码 + orca://pair?code=<base64url> 链接
orca pair --mobile --relay  # 走 Orca Cloud 中转（跨网/NAT 场景）
```

链接形如 `orca://pair?code=<base64url>`，一次性票据，过期重新执行上面的命令。
加 `--relay` 的链接会带中转凭据，客户端首次连上后自动安装 30 天有效的 resume 凭据，
之后不再需要新链接。

### 2. 构建安装

用 DevEco Studio 打开本目录，在 Signing Configs 中勾选自动签名（或填入自己的证书/Profile），
连接设备后 Run。

命令行（需先安装 DevEco Studio 与 `devecocli`）：

```bash
devecocli emulator start <模拟器名>
devecocli run --device 127.0.0.1:5555
```

真机：`devecocli run --device <serial>`（需先 `devecocli signature generate`）。

纯命令行构建（不经 devecocli，按本机 DevEco Studio 安装路径调整）：

```bash
export DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk
export PATH=/Applications/DevEco-Studio.app/Contents/tools/node/bin:\
/Applications/DevEco-Studio.app/Contents/tools/ohpm/bin:\
/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin:$PATH
ohpm install --all
hvigorw --no-daemon assembleHap --mode module -p product=default -p module=entry@default
```

> `build-profile.json5` 中的 `signingConfigs` 为占位示例，需替换为自己的证书路径与密码，
> 或在 DevEco Studio 中配置自动签名。
>
> 注意：调试签名包绝不能 `devecocli run --uninstall` 安装 —— 会清掉配对状态，
> 需要回到桌面重新生成链接。

### 3. 配对

首次启动进入连接页，粘贴配对链接 → 「连接」。链接会保存在本地，之后自动重连；
设置页可「再连一台电脑」，逐台追加（每条链接一个独立 socket，按 `runtime:<id>` 分池）。

配对流程：票据交换 → 设备密钥注册 → E2EE 握手（`OrcaRpcClient`）→
`runtime.clientCapabilities.update` 声明结构化聊天能力 → 正常 RPC。

## 代码结构

```
entry/src/main/ets/
├── orca/
│   ├── protocol/     E2EE 与 RPC 客户端（rpc.ts、信封、流式订阅）
│   ├── app/          ConnectionService（连接池/重连/relay）与各业务 API
│   ├── ui/           玻璃质感、状态点、头像、页头等共享组件
│   └── platform/     存储、震动、WebSocket 适配
├── pages/            Index（6 个底部 tab）与各页面
│   ├── chat/         Markdown 渲染、聊天行、输入面板、终端标签条
│   ├── home/         总览/机器人/会话/工作区四个 tab
│   └── …             files / terminal / source-control / tasks / history / mcp / stats …
└── entryability/
```

## 已知限制

- 模型选择在**非结构化会话**上只能写回默认模型（下次启动生效），面板会如实提示。
- `@`/`/` 插入追加到输入框末尾（ArkUI TextArea 无光标位置 API），安卓是光标处插入。
- 宿主（桌面）不支持 `files.searchPaths` 时，`@` 回退成 `files.list` 后本地过滤。
- `automation.list` 必须带 `params: {}`（空对象），不带参数桌面端不会应答。
- 桌面端旧版本缺某些 RPC 时，页面显示错误行而不是假装成功。

## 发布

华为应用市场发布信息：应用名 `OrcaHM`，包名 `com.morin.orca`。
自行发布需在 AppGallery Connect 创建应用并配置发布证书/Profile，用 `hvigorw assembleApp`
构建 `.app` 上传。AGC 凭据通过环境变量或本地 `.env` 提供（`.env` 已加入 `.gitignore`，不要提交）。

## 许可证

[MIT + No Capture License (MITNC-1.1)](https://github.com/the-shop/mitnc/blob/v1.1/LICENSE)，即「MIT + 禁用 Anthropic/闭源捕获」协议；全文见 [LICENSE](LICENSE)。

[![License: MITNC-1.1](https://img.shields.io/badge/License-MITNC--1.1-red.svg)](https://github.com/the-shop/mitnc/blob/v1.1/LICENSE)
