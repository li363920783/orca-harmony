import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService, ConnectResult, WorkspaceRow } from '../orca/app/ConnectionService';
import { OfferStore } from '../orca/platform/OfferStore';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

/**
 * Orca native entry: paste the desktop pairing link (orca://pair?code=...), connect over E2EE,
 * list workspaces. The saved link is reused on the next launch; 「更换连接」 clears it.
 */
@Entry
@ComponentV2
struct Index {
  @Local input: string = '';
  @Local loading: boolean = false;
  @Local restoring: boolean = true;
  @Local connected: boolean = false;
  @Local errorText: string = '';
  @Local runtimeId: string = '';
  @Local endpoint: string = '';
  @Local rows: WorkspaceRow[] = [];

  private service: ConnectionService = new ConnectionService();
  private store: OfferStore | undefined = undefined;

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.store = new OfferStore(ctx);
    this.restore();
  }

  aboutToDisappear(): void {
    this.service.close();
  }

  private async restore(): Promise<void> {
    let saved: string = '';
    if (this.store !== undefined) {
      saved = await this.store.load();
    }
    this.restoring = false;
    if (saved.length > 0) {
      this.input = saved;
      await this.connect(saved);
    }
  }

  private async connect(link: string): Promise<void> {
    const trimmed: string = link.trim();
    if (trimmed.length === 0) {
      this.errorText = '请粘贴 orca://pair?code=... 配对链接';
      return;
    }
    this.errorText = '';
    this.loading = true;
    try {
      const result: ConnectResult = await this.service.connect(trimmed);
      this.runtimeId = result.runtimeId;
      this.endpoint = result.endpoint;
      this.rows = result.rows;
      this.connected = true;
      if (this.store !== undefined) {
        await this.store.save(trimmed);
      }
      hilog.info(DOMAIN, TAG, 'render: %{public}d workspaces', result.rows.length);
    } catch (err) {
      const message: string = err instanceof Error ? err.message : JSON.stringify(err);
      hilog.error(DOMAIN, TAG, 'connect failed: %{public}s', message);
      this.errorText = message;
      this.connected = false;
      this.service.close();
    } finally {
      this.loading = false;
    }
  }

  private async disconnect(): Promise<void> {
    this.service.close();
    if (this.store !== undefined) {
      await this.store.clear();
    }
    this.connected = false;
    this.rows = [];
    this.runtimeId = '';
    this.endpoint = '';
    this.input = '';
    this.errorText = '';
  }

  @Builder
  loadingView(text: string) {
    Column({ space: 12 }) {
      LoadingProgress()
        .width(40)
        .height(40)
        .color($r('app.color.ink'))
      Text(text)
        .fontSize(13)
        .fontColor($r('app.color.muted'))
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor($r('app.color.canvas'))
  }

  @Builder
  pairView() {
    Column({ space: 16 }) {
      Text('Orca')
        .fontSize(32)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
      Text('粘贴 Orca 桌面生成的配对链接')
        .fontSize(14)
        .fontColor($r('app.color.muted'))

      TextInput({ text: this.input, placeholder: 'orca://pair?code=...' })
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
        .backgroundColor($r('app.color.ink'))
        .fontColor($r('app.color.canvas'))
        .onClick(() => {
          this.connect(this.input);
        })

      Text('在 Orca 桌面端运行 orca pair 获取链接（手机需能访问该主机地址）')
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
  workspaceRow(row: WorkspaceRow) {
    Column({ space: 4 }) {
      Row() {
        Text(row.name)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(row.sessions + ' 个会话')
          .fontSize(12)
          .fontColor(row.sessions > 0 ? $r('app.color.running') : $r('app.color.faint'))
      }
      .width('100%')
      Text(row.path)
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (row.repo.length > 0) {
        Text(row.repo)
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .padding(14)
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.raised'))
    .borderRadius(12)
    .border({ width: 1, color: $r('app.color.border') })
  }

  @Builder
  workspaceView() {
    Column() {
      Row() {
        Column({ space: 2 }) {
          Text('工作区')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
          Text('已连接 · ' + this.endpoint + ' · ' + this.rows.length + ' 个')
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('runtime ' + this.runtimeId)
            .fontSize(10)
            .fontColor($r('app.color.faint'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Button('更换连接')
          .fontSize(12)
          .height(32)
          .backgroundColor($r('app.color.raised'))
          .fontColor($r('app.color.ink'))
          .border({ width: 1, color: $r('app.color.border') })
          .onClick(() => {
            this.disconnect();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 12 })

      if (this.rows.length === 0) {
        Text('桌面端还没有工作区')
          .fontSize(14)
          .fontColor($r('app.color.muted'))
          .margin({ top: 48 })
      } else {
        List({ space: 10 }) {
          ForEach(this.rows, (row: WorkspaceRow) => {
            ListItem() {
              this.workspaceRow(row)
            }
          }, (row: WorkspaceRow, index: number) => index + '|' + row.path + '|' + row.name)
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 16 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.canvas'))
  }

  build() {
    Stack() {
      if (this.restoring) {
        this.loadingView('正在读取配对信息…')
      } else if (this.loading) {
        this.loadingView('正在连接 Orca…')
      } else if (this.connected) {
        this.workspaceView()
      } else {
        this.pairView()
      }
    }
    .width('100%')
    .height('100%')
  }
}
