import { curves } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from '../orca/app/ConnectionService';
import { FileEntry, FileListing, listDirectory } from '../orca/app/filesApi';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, SPRING } from '../orca/ui/Chrome';

// Imported by Index.ets (destination 'files'). Reads through ConnectionService.rpcClient() + filesApi.
// No wire schema is added here: files.readDir replies {entries[{name,isDirectory,isSymlink}],total,hasMore}.
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const PAGE_LIMIT: number = 300;

class EntrySource implements IDataSource {
  private entries: FileEntry[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.entries.length;
  }

  getData(index: number): FileEntry {
    return this.entries[index];
  }

  set(next: FileEntry[]): void {
    this.entries = next;
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i].onDataReloaded();
    }
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (this.listeners.indexOf(listener) < 0) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const at = this.listeners.indexOf(listener);
    if (at >= 0) {
      this.listeners.splice(at, 1);
    }
  }
}

function formatSize(size: number): string {
  if (size < 0) {
    return '';
  }
  if (size < 1024) {
    return size + ' B';
  }
  if (size < 1024 * 1024) {
    return (size / 1024).toFixed(1) + ' KB';
  }
  return (size / (1024 * 1024)).toFixed(1) + ' MB';
}

function formatTime(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const date = new Date(ms);
  const pad = (value: number): string => value < 10 ? '0' + value : '' + value;
  return date.getFullYear() + '-' + pad(date.getMonth() + 1) + '-' + pad(date.getDate()) +
    ' ' + pad(date.getHours()) + ':' + pad(date.getMinutes());
}

@ComponentV2
export struct FilesPage {
  @Param worktreeId: string = '';
  @Param workspaceName: string = '';
  /** Empty for the paired desktop; `runtime:…` reads the tree on that server. */
  @Param executionHost: string = '';
  @Param service: ConnectionService = new ConnectionService();
  @Event onBack: () => void = (): void => {};
  @Event onOpenFile: (relativePath: string, name: string) => void =
    (relativePath: string, name: string): void => {};

  @Local currentPath: string = '';
  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local total: number = 0;
  @Local hasMore: boolean = false;
  @Local legacy: boolean = false;
  @Local pressed: string = '';
  private source: EntrySource = new EntrySource();

  aboutToAppear(): void {
    this.load('');
  }

  private async load(path: string): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return;
    }
    this.loading = true;
    this.errorText = '';
    try {
      const listing: FileListing = await listDirectory(this.service.rpcClient(this.executionHost),
        this.worktreeId, path, PAGE_LIMIT, this.executionHost);
      this.currentPath = path;
      this.total = listing.total;
      this.hasMore = listing.hasMore;
      this.legacy = listing.legacy;
      this.source.set(listing.entries);
    } catch (err) {
      this.errorText = '读取目录失败：' + (err instanceof Error ? err.message : '未知错误');
      hilog.error(DOMAIN, TAG, 'files.readDir failed for %{public}s', path);
    }
    this.loading = false;
  }

  private goUp(): void {
    const at = this.currentPath.lastIndexOf('/');
    const parent = at < 0 ? '' : this.currentPath.substring(0, at);
    this.load(parent);
  }

  private open(entry: FileEntry): void {
    if (entry.isDirectory) {
      this.load(entry.relativePath);
      return;
    }
    this.onOpenFile(entry.relativePath, entry.name);
  }

  private pathLabel(): string {
    return this.currentPath.length === 0 ? '/ 根目录' : '/ ' + this.currentPath;
  }

  @Builder
  row(entry: FileEntry) {
    Row({ space: 12 }) {
      Text(entry.isDirectory ? '▸' : (entry.isSymlink ? '↗' : '·'))
        .fontSize(16)
        .fontColor($r('app.color.muted'))
        .width(18)
        .textAlign(TextAlign.Center)
      Column({ space: 3 }) {
        Text(entry.name)
          .fontSize(15)
          .fontWeight(entry.isDirectory ? FontWeight.Medium : FontWeight.Normal)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text((entry.isDirectory ? '目录' : (formatSize(entry.size).length > 0 ? formatSize(entry.size) : '文件')) +
          (entry.mtimeMs > 0 ? ' · ' + formatTime(entry.mtimeMs) : ''))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (entry.isDirectory) {
        Text('›').fontSize(18).fontColor($r('app.color.faint'))
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    .borderRadius(16)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .scale({ x: this.pressed === entry.relativePath ? 0.985 : 1, y: this.pressed === entry.relativePath ? 0.985 : 1 })
    .animation({ curve: curves.responsiveSpringMotion(0.25, 0.7) })
    .onClick((): void => { this.open(entry); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressed = entry.relativePath;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = '';
      }
    })
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Button('‹')
          .width(38)
          .height(38)
          .fontSize(22)
          .fontColor($r('app.color.ink'))
          .backgroundColor(Color.Transparent)
          .borderRadius(19)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .border({ width: 1, color: $r('app.color.card_border') })
          .onClick((): void => { this.onBack(); })
        Column({ space: 1 }) {
          Text('文件')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .width('100%')
          Text((this.workspaceName.length > 0 ? this.workspaceName + ' · ' : '') + this.pathLabel())
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        if (this.currentPath.length > 0) {
          Button('↑ 上级')
            .height(32)
            .padding({ left: 12, right: 12 })
            .fontSize(12)
            .fontColor($r('app.color.ink'))
            .backgroundColor(Color.Transparent)
            .borderRadius(16)
            .backgroundBlurStyle(GLASS_BLUR_THIN)
            .border({ width: 1, color: $r('app.color.card_border') })
            .onClick((): void => { this.goUp(); })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 62, bottom: 8 })

      if (this.loading) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color($r('app.color.muted'))
          Text('正在读取目录…').fontSize(12).fontColor($r('app.color.muted'))
        }
        .width('100%')
        .padding({ left: 22, top: 6 })
      }

      if (this.errorText.length > 0) {
        Column({ space: 10 }) {
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor($r('app.color.error_surface'))
          Button('重试')
            .height(40)
            .fontSize(13)
            .backgroundColor($r('app.color.primary_action'))
            .fontColor($r('app.color.on_primary_action'))
            .borderRadius(20)
            .onClick((): void => { this.load(this.currentPath); })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4 })
      }

      if (!this.loading && this.errorText.length === 0 && this.source.totalCount() === 0) {
        Column({ space: 8 }) {
          Text('这个目录是空的').fontSize(14).fontColor($r('app.color.muted'))
          Text('换个目录看看，或返回上级').fontSize(11).fontColor($r('app.color.faint'))
        }
        .width('100%')
        .padding({ top: 48 })
        .alignItems(HorizontalAlign.Center)
      }

      List({ space: 8 }) {
        LazyForEach(this.source, (entry: FileEntry): void => {
          ListItem() {
            this.row(entry)
          }
        }, (entry: FileEntry): string => entry.relativePath + '|' + (entry.isDirectory ? 'd' : 'f'))
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 14, right: 14, top: 4 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      Text(this.footerText())
        .fontSize(11)
        .fontColor($r('app.color.faint'))
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 6, bottom: 24 })
        .visibility(this.footerText().length > 0 ? Visibility.Visible : Visibility.Hidden)
    }
    .width('100%')
    .height('100%')
    .animation({ curve: SPRING })
  }

  private footerText(): string {
    if (this.loading || this.errorText.length > 0) {
      return '';
    }
    if (this.legacy) {
      return '旧版主机只提供文件清单（不完整目录树）';
    }
    if (this.hasMore) {
      return '仅显示前 ' + this.source.totalCount() + ' 项（共 ' + this.total + ' 项）';
    }
    return this.source.totalCount() + ' 项';
  }
}