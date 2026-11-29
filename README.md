# orca-harmony

Orca 鸿蒙壳（路线 A）：ArkWeb 加载 Orca 桌面自带的 Web 客户端，通过配对链接直接进入 Orca 界面。

- 包名：`dev.orca.harmony`，应用名：`Orca`
- 页面：`entry/src/main/ets/pages/Index.ets`
- 配对逻辑由网页自己完成，壳只负责加载 `http://<host>:6768/web-index.html#pairing=...`

## 运行

1. DevEco Studio 打开本工程根目录。
2. 菜单 `File → Project Structure → Signing Configs`，勾选 `Automatically generate signature`，等待自动签名完成。
3. 连接手机（开启开发者模式与 USB 调试），点击 Run。
4. 首次启动在连接页粘贴 Orca 桌面生成的完整链接：
   Orca 桌面 → 设置 → 运行环境/配对 → 复制 Web 客户端链接。
   点「连接」后全屏加载；最近一次成功加载的链接会保存在本地，下次启动自动进入。

## 命令行构建（本机已验证）

```bash
export DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk
export PATH=/Applications/DevEco-Studio.app/Contents/tools/node/bin:/Applications/DevEco-Studio.app/Contents/tools/ohpm/bin:/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin:$PATH
cd /Users/limaolin/orca/workspaces/orca-harmony/orca-harmony-shell
ohpm install --all
hvigorw --no-daemon assembleHap --mode module -p product=default -p module=entry@default
```

产物（未签名，需在 DevEco 里自动签名后才能安装）：

```
entry/build/default/outputs/default/entry-default-unsigned.hap
```

## 未验证的风险

- 未在真机/模拟器上运行：ArkWeb 能否直接加载 `http://`（非 TLS）页面、xterm 渲染与配对流程是否正常，均未验证。
- 桌面端 `orcad --web-client-root <dir>` 服务与手机网络可达性（同一局域网/Tailscale）未联调。
- 未实现扫码、推送、E2EE；均为路线 A 之外的后续工作。