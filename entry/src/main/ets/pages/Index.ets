import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { webview } from '@kit.ArkWeb';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaShell';
const PREFS_NAME: string = 'orca_shell';
const URL_KEY: string = 'last_url';

/**
 * Orca 鸿蒙壳：首次启动粘贴桌面端生成的 Web 客户端链接，
 * 之后全屏 ArkWeb 加载该链接；配对由网页自己完成。
 */
@Entry
@ComponentV2
struct Index {
  @Local url: string = '';
  @Local input: string = '';
  @Local loading: boolean = false;
  @Local errorText: string = '';
  @Local restoring: boolean = true;

  private controller: webview.WebviewController = new webview.WebviewController();
  private prefs: preferences.Preferences | undefined = undefined;
  // 当前这次加载的主框架是否已报错；报错时不把 URL 记为"成功"。
  private loadFailed: boolean = false;

  aboutToAppear(): void {
    webview.WebviewController.setWebDebuggingAccess(true);
    this.restoreLastUrl();
  }

  onBackPress(): boolean {
    if (this.url.length === 0) {
      return false;
    }
    try {
      if (this.controller.accessBackward()) {
        this.controller.backward();
        return true;
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'backward failed: %{public}s', JSON.stringify(err));
    }
    return false;
  }

  private async restoreLastUrl(): Promise<void> {
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const p = await preferences.getPreferences(ctx, PREFS_NAME);
      this.prefs = p;
      const saved = await p.get(URL_KEY, '') as string;
      if (saved.length > 0) {
        this.input = saved;
        this.loadFailed = false;
        this.loading = true;
        this.url = saved;
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'restore last url failed: %{public}s', JSON.stringify(err));
    } finally {
      this.restoring = false;
    }
  }

  private async saveUrl(value: string): Promise<void> {
    try {
      if (this.prefs === undefined) {
        return;
      }
      await this.prefs.put(URL_KEY, value);
      await this.prefs.flush();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'save url failed: %{public}s', JSON.stringify(err));
    }
  }

  private connect(): void {
    const next: string = this.input.trim();
    if (!next.startsWith('http://') && !next.startsWith('https://')) {
      this.errorText = '链接需以 http:// 或 https:// 开头';
      return;
    }
    this.errorText = '';
    this.loadFailed = false;
    this.loading = true;
    this.url = next;
  }

  private retry(): void {
    this.errorText = '';
    this.loadFailed = false;
    this.loading = true;
    try {
      this.controller.refresh();
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'refresh failed: %{public}s', JSON.stringify(err));
      this.loading = false;
      this.errorText = '重试失败，请更换连接';
    }
  }

  private async disconnect(): Promise<void> {
    try {
      if (this.prefs !== undefined) {
        await this.prefs.delete(URL_KEY);
        await this.prefs.flush();
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'clear url failed: %{public}s', JSON.stringify(err));
    }
    this.url = '';
    this.input = '';
    this.errorText = '';
    this.loading = false;
  }

  private fail(message: string): void {
    this.loadFailed = true;
    this.loading = false;
    this.errorText = message;
  }

  @Builder
  errorOverlay() {
    Column({ space: 12 }) {
      Text('无法加载')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
      Text(this.errorText)
        .fontSize(13)
        .fontColor($r('app.color.error_text'))
        .textAlign(TextAlign.Center)
      Row({ space: 12 }) {
        Button('重试')
          .layoutWeight(1)
          .onClick(() => this.retry())
        Button('更换连接')
          .layoutWeight(1)
          .onClick(() => this.disconnect())
      }
      .width('100%')
    }
    .padding(20)
    .width('86%')
    .backgroundColor($r('app.color.raised'))
    .borderRadius(12)
    .shadow({ radius: 16, color: $r('app.color.shadow') })
  }

  @Builder
  loadingOverlay() {
    Column({ space: 12 }) {
      LoadingProgress()
        .width(40)
        .height(40)
        .color($r('app.color.ink'))
      Text('正在连接 Orca…')
        .fontSize(13)
        .fontColor($r('app.color.muted'))
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.canvas'))
  }

  @Builder
  connectPage() {
    Column({ space: 16 }) {
      Text('Orca')
        .fontSize(32)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
      Text('粘贴 Orca 桌面生成的 Web 客户端链接')
        .fontSize(14)
        .fontColor($r('app.color.muted'))

      TextInput({ text: this.input, placeholder: 'http://<host>:6768/web-index.html#pairing=...' })
        .width('100%')
        .height(48)
        .fontSize(13)
        .onChange((value: string) => {
          this.input = value;
        })

      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize(12)
          .fontColor($r('app.color.error_text'))
          .width('100%')
      }

      Button('连接')
        .width('100%')
        .height(44)
        .onClick(() => this.connect())

      Text('在 Orca 桌面 → 设置 → 运行环境/配对 里复制 Web 客户端链接（手机需能访问该主机地址）')
        .fontSize(12)
        .fontColor($r('app.color.faint'))
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .width('100%')
    .height('100%')
    .padding(24)
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.canvas'))
  }

  @Builder
  webPage() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Web({ src: this.url, controller: this.controller })
        .width('100%')
        .height('100%')
        .domStorageAccess(true)
        .javaScriptAccess(true)
        .databaseAccess(true)
        .onlineImageAccess(true)
        .fileAccess(false)
        .onPageBegin((event) => {
          hilog.info(DOMAIN, TAG, 'pageBegin: %{public}s', event !== undefined ? event.url : '?');
        })
        .onConsole((event) => {
          if (event !== undefined) {
            const msg = event.message;
            hilog.info(DOMAIN, TAG, 'console: %{public}s (%{public}s:%{public}d)',
              msg.getMessage(), msg.getSourceId(), msg.getLineNumber());
          }
          return false;
        })
        .onPageEnd(() => {
          this.loading = false;
          if (!this.loadFailed) {
            this.saveUrl(this.url);
          }
        })
        .onErrorReceive((event) => {
          if (event !== undefined && event.request.isMainFrame()) {
            this.fail('网络错误：' + event.error.getErrorInfo() + '（' + event.error.getErrorCode() + '）');
          }
        })
        .onHttpErrorReceive((event) => {
          if (event !== undefined && event.request.isMainFrame()) {
            this.fail('服务端返回 HTTP ' + event.response.getResponseCode() + '，请确认 Orca 桌面端和端口可访问');
          }
        })

      if (this.loading) {
        this.loadingOverlay()
      }

      if (this.errorText.length > 0) {
        Column() {
          this.errorOverlay()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor('#66000000')
      }

      if (!this.loading && this.errorText.length === 0) {
        Button('更换连接')
          .fontSize(12)
          .height(32)
          .margin(8)
          .backgroundColor('#CCFFFFFF')
          .fontColor($r('app.color.ink'))
          .onClick(() => this.disconnect())
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.canvas'))
  }

  build() {
    Stack() {
      if (this.restoring) {
        this.loadingOverlay()
      } else if (this.url.length === 0) {
        this.connectPage()
      } else {
        this.webPage()
      }
    }
    .width('100%')
    .height('100%')
  }
}