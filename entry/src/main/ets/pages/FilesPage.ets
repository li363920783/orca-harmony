import { curves, promptAction } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from '../orca/app/ConnectionService';
import { FileEntry, FileListing, FileText, listDirectory, readTextFile, statPath } from '../orca/app/filesApi';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, SPRING, SPRING_SOFT } from '../orca/ui/Chrome';
import { GlassChip } from './PageChips';
import {
  breadcrumbSegments, classify, FILTER_ALL, FILTER_CODE, FILTER_DIRECTORY, FILTER_IMAGE, FILTER_TEXT,
  formatSize, formatTime, iconOf, KIND_BINARY, KIND_DIRECTORY, kindLabel, pathAtSegments, SORT_NAME,
  SORT_SIZE, SORT_TIME, visibleEntries
} from './FileTypes';
import { hostErrorText } from '../orca/app/hostErrors';

// Imported by Index.ets (destination 'files'). Reads through ConnectionService.rpcClient() + filesApi.
// No wire schema is added here: files.readDir replies {entries[{name,isDirectory,isSymlink}],total,hasMore}.
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const PAGE_LIMIT: number = 300;
/** Row stat calls are one round trip each; enrich at most this many rows per directory. */
const ROW_STAT_LIMIT: number = 120;

@ComponentV2
export struct FilesPage {
  @Param worktreeId: string = '';
  @Param workspaceName: string = '';
  /** Empty for the paired desktop; `runtime:…` reads the tree on that server. */
  @Param executionHost: string = '';
  @Param service: ConnectionService = new ConnectionService();
  /** Embedded in the bot panel 文件 tab: hide the page's own back header. */
  @Param embedded: boolean = false;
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
  @Local entries: FileEntry[] = [];
  @Local query: string = '';
  @Local filter: number = FILTER_ALL;
  @Local sort: number = SORT_NAME;
  @Local ascending: boolean = true;
  @Local private insets: WindowInsets = windowInsets();
  /** Only the latest directory request may write the list; rapid taps drop stale answers. */
  private loadSeq: number = 0;
  private restorePending: boolean = false;
  private restoredListener: () => void = (): void => {};

  aboutToAppear(): void {
    this.restoredListener = (): void => { this.onRestored(); };
    this.service.onRestored(this.restoredListener);
    this.load('');
  }

  aboutToDisappear(): void {
    this.service.offRestored(this.restoredListener);
  }

  private onRestored(): void {
    if (!this.service.isConnected()) {
      return;
    }
    if (this.loading) {
      this.restorePending = true;
      return;
    }
    this.load(this.currentPath);
  }

  private runPendingRestore(): void {
    if (!this.restorePending || this.loading || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
    this.load(this.currentPath);
  }

  private topPad(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private async load(path: string): Promise<void> {
    const seq = ++this.loadSeq;
    if (!this.service.isConnected()) {
      if (seq === this.loadSeq) {
        this.loading = false;
        this.errorText = '连接已断开';
      }
      return;
    }
    this.loading = true;
    this.errorText = '';
    try {
      const listing: FileListing = await listDirectory(this.service.rpcClient(this.executionHost),
        this.worktreeId, path, PAGE_LIMIT, this.executionHost);
      if (seq !== this.loadSeq) {
        return;
      }
      const pathChanged = this.currentPath !== path;
      this.currentPath = path;
      this.total = listing.total;
      this.hasMore = listing.hasMore;
      this.legacy = listing.legacy;
      if (pathChanged) {
        this.query = '';
      }
      await this.enrichMissing(listing.entries);
      if (seq !== this.loadSeq) {
        return;
      }
      this.entries = listing.entries.slice();
      this.errorText = '';
    } catch (err) {
      if (seq !== this.loadSeq) {
        return;
      }
      this.errorText = '读取目录失败：' + hostErrorText(err);
      hilog.error(DOMAIN, TAG, 'files.readDir failed for %{public}s', path);
    }
    if (seq === this.loadSeq) {
      this.loading = false;
      this.runPendingRestore();
    }
  }

  /** filesApi stops after 40 stats; the list still shows sizes/mtimes for the visible page. */
  private async enrichMissing(entries: FileEntry[]): Promise<void> {
    let done: number = 0;
    for (let i = 0; i < entries.length && done < ROW_STAT_LIMIT; i++) {
      const entry = entries[i];
      if (entry.isDirectory || entry.size >= 0) {
        continue;
      }
      done++;
      try {
        const info = await statPath(this.service.rpcClient(this.executionHost), this.worktreeId,
          entry.relativePath, this.executionHost);
        entry.size = info.size;
        entry.mtimeMs = info.mtimeMs;
      } catch (err) {
        // A vanished row keeps its name; only metadata is missing.
      }
    }
  }

  private goUp(): void {
    const at = this.currentPath.lastIndexOf('/');
    this.load(at < 0 ? '' : this.currentPath.substring(0, at));
  }

  private open(entry: FileEntry): void {
    if (entry.isDirectory) {
      this.load(entry.relativePath);
      return;
    }
    this.onOpenFile(entry.relativePath, entry.name);
  }

  private segments(): string[] {
    return breadcrumbSegments(this.currentPath);
  }

  private visible(): FileEntry[] {
    return visibleEntries(this.entries, this.query, this.filter, this.sort, this.ascending);
  }

  private toggleSort(next: number): void {
    if (this.sort === next) {
      this.ascending = !this.ascending;
    } else {
      this.sort = next;
      this.ascending = true;
    }
  }

  private sortLabel(label: string, mode: number): string {
    return this.sort === mode ? label + (this.ascending ? ' ↑' : ' ↓') : label;
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message });
  }

  private copyText(text: string, label: string): void {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    pasteboard.getSystemPasteboard().setData(data).then((): void => {
      this.toast(label + '已复制');
    }, (): void => {
      this.toast('复制失败');
    });
  }

  private copyPath(entry: FileEntry): void {
    this.copyText(entry.relativePath, '路径');
  }

  private async copyContent(entry: FileEntry): Promise<void> {
    if (!this.service.isConnected()) {
      this.toast('连接已断开');
      return;
    }
    try {
      const text: FileText = await readTextFile(this.service.rpcClient(this.executionHost),
        this.worktreeId, entry.relativePath, this.executionHost);
      if (text.isBinary) {
        this.toast('二进制文件没有可复制的文本');
        return;
      }
      this.copyText(text.content, '内容');
    } catch (err) {
      this.toast('读取内容失败：' + hostErrorText(err));
    }
  }

  private metaOf(entry: FileEntry): string {
    const kind = classify(entry);
    const size = entry.isDirectory ? '' : formatSize(entry.size);
    const time = entry.mtimeMs > 0 ? formatTime(entry.mtimeMs) : '';
    if (entry.isDirectory) {
      return time.length > 0 ? '目录 · ' + time : '目录';
    }
    const head = size.length > 0 ? size : kindLabel(kind);
    return time.length > 0 ? head + ' · ' + time : head;
  }

  @Builder
  iconTile(entry: FileEntry) {
    Stack() {
      if (classify(entry) === KIND_DIRECTORY) {
        SymbolGlyph($r('sys.symbol.folder'))
          .fontSize(18)
          .fontColor([$r('app.color.ink_soft')])
      } else {
        Text(iconOf(classify(entry)))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(classify(entry) === KIND_BINARY ? $r('app.color.faint') : $r('app.color.ink_soft'))
      }
    }
    .width(38)
    .height(38)
    .borderRadius(12)
    .backgroundBlurStyle(GLASS_BLUR_THIN)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  rowMenu(entry: FileEntry) {
    Menu() {
      if (entry.isDirectory) {
        MenuItem({ content: '打开目录' })
          .onClick((): void => { this.open(entry); })
      } else {
        MenuItem({ content: '打开预览' })
          .onClick((): void => { this.open(entry); })
        if (classify(entry) !== KIND_BINARY) {
          MenuItem({ content: '复制内容' })
            .onClick((): void => { this.copyContent(entry); })
        }
      }
      MenuItem({ content: '复制路径' })
        .onClick((): void => { this.copyPath(entry); })
    }
  }

  @Builder
  fileRow(entry: FileEntry) {
    Row({ space: 11 }) {
      this.iconTile(entry)
      Column({ space: 3 }) {
        Text(entry.name)
          .fontSize(15)
          .fontWeight(entry.isDirectory ? FontWeight.Medium : FontWeight.Normal)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(this.metaOf(entry))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('⋯')
        .fontSize(18)
        .fontColor($r('app.color.muted'))
        .width(34)
        .height(34)
        .textAlign(TextAlign.Center)
        .borderRadius(17)
        .bindMenu(this.rowMenu(entry))
      if (entry.isDirectory) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(14)
          .fontColor([$r('app.color.faint')])
      }
    }
    .width('100%')
    .padding({ left: 10, right: 12, top: 9, bottom: 9 })
    .borderRadius(16)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .scale({ x: this.pressed === entry.relativePath ? 0.985 : 1, y: this.pressed === entry.relativePath ? 0.985 : 1 })
    .animation({ curve: SPRING_SOFT })
    .onClick((): void => { this.open(entry); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressed = entry.relativePath;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = '';
      }
    })
    .bindContextMenu(this.rowMenu(entry), ResponseType.LongPress)
  }

  @Builder
  header() {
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
        Text((this.workspaceName.length > 0 ? this.workspaceName + ' · ' : '') +
          (this.currentPath.length === 0 ? '根目录' : this.currentPath))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('↻')
        .fontSize(17)
        .fontColor($r('app.color.ink_soft'))
        .width(38)
        .height(38)
        .textAlign(TextAlign.Center)
        .borderRadius(19)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .border({ width: 1, color: $r('app.color.card_border') })
        .onClick((): void => { this.load(this.currentPath); })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: this.topPad() + 6, bottom: 4 })
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassThin())
    .border({ width: { bottom: 1 }, color: $r('app.color.header_border') })
  }

  @Builder
  breadcrumbs() {
    Scroll() {
      Row({ space: 6 }) {
        GlassChip({
          label: '根',
          active: this.currentPath.length === 0,
          onTap: (): void => { this.load(''); }
        })
        ForEach(this.segments(), (segment: string, index: number): void => {
          Text('/')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
          GlassChip({
            label: segment,
            active: index === this.segments().length - 1,
            onTap: (): void => { this.load(pathAtSegments(this.segments(), index + 1)); }
          })
        }, (segment: string, index: number): string => index + '|' + segment)
      }
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
  }

  @Builder
  filterBar() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text('⌕')
          .fontSize(16)
          .fontColor($r('app.color.muted'))
        TextInput({ text: $$this.query, placeholder: '搜索当前目录' })
          .layoutWeight(1)
          .height(36)
          .fontSize(13)
          .borderRadius(12)
          .backgroundColor(Color.Transparent)
        if (this.query.length > 0) {
          Text('✕')
            .fontSize(13)
            .fontColor($r('app.color.muted'))
            .width(28)
            .height(28)
            .textAlign(TextAlign.Center)
            .onClick((): void => { this.query = ''; })
        }
      }
      .width('100%')
      .padding({ left: 12, right: 6 })
      .borderRadius(14)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .border({ width: 1, color: $r('app.color.card_border') })

      Scroll() {
        Row({ space: 6 }) {
          GlassChip({
            label: this.sortLabel('名称', SORT_NAME),
            active: this.sort === SORT_NAME,
            onTap: (): void => { this.toggleSort(SORT_NAME); }
          })
          GlassChip({
            label: this.sortLabel('时间', SORT_TIME),
            active: this.sort === SORT_TIME,
            onTap: (): void => { this.toggleSort(SORT_TIME); }
          })
          GlassChip({
            label: this.sortLabel('大小', SORT_SIZE),
            active: this.sort === SORT_SIZE,
            onTap: (): void => { this.toggleSort(SORT_SIZE); }
          })
          Text('·').fontSize(12).fontColor($r('app.color.faint'))
          GlassChip({
            label: '全部',
            active: this.filter === FILTER_ALL,
            onTap: (): void => { this.filter = FILTER_ALL; }
          })
          GlassChip({
            label: '目录',
            active: this.filter === FILTER_DIRECTORY,
            onTap: (): void => { this.filter = FILTER_DIRECTORY; }
          })
          GlassChip({
            label: '代码',
            active: this.filter === FILTER_CODE,
            onTap: (): void => { this.filter = FILTER_CODE; }
          })
          GlassChip({
            label: '图片',
            active: this.filter === FILTER_IMAGE,
            onTap: (): void => { this.filter = FILTER_IMAGE; }
          })
          GlassChip({
            label: '文本',
            active: this.filter === FILTER_TEXT,
            onTap: (): void => { this.filter = FILTER_TEXT; }
          })
        }
        .padding({ left: 16, right: 16 })
      }
      .width('100%')
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 6 })
  }

  @Builder
  bodyState() {
    if (this.loading) {
      Row({ space: 8 }) {
        LoadingProgress().width(18).height(18).color($r('app.color.muted'))
        Text('正在读取目录…').fontSize(12).fontColor($r('app.color.muted'))
      }
      .width('100%')
      .padding({ left: 22, top: 10 })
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
      .padding({ left: 16, right: 16, top: 8 })
    }
    if (!this.loading && this.errorText.length === 0 && this.visible().length === 0) {
      Column({ space: 8 }) {
        Text(this.query.length > 0 ? '没有匹配的文件' : '这个目录是空的')
          .fontSize(14)
          .fontColor($r('app.color.muted'))
        Text(this.query.length > 0 ? '换个关键词试试' : '换个目录看看，或返回上级')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
      }
      .width('100%')
      .padding({ top: 48 })
      .alignItems(HorizontalAlign.Center)
    }
  }

  build() {
    Column() {
      if (!this.embedded) {
        this.header()
      }
      if (this.currentPath.length > 0) {
        Row() {
          Button('↑ 上级目录')
            .height(30)
            .padding({ left: 12, right: 12 })
            .fontSize(12)
            .fontColor($r('app.color.ink_soft'))
            .backgroundColor(Color.Transparent)
            .borderRadius(15)
            .backgroundBlurStyle(GLASS_BLUR_THIN)
            .border({ width: 1, color: $r('app.color.card_border') })
            .onClick((): void => { this.goUp(); })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: 2 })
      }
      this.breadcrumbs()
      this.filterBar()
      this.bodyState()

      List({ space: 8 }) {
        ForEach(this.visible(), (entry: FileEntry): void => {
          ListItem() {
            this.fileRow(entry)
          }
        }, (entry: FileEntry): string => entry.relativePath + '|' + entry.isDirectory + '|' +
          entry.size + '|' + entry.mtimeMs)
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 14, right: 14, top: 6 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      Text(this.footerText())
        .fontSize(11)
        .fontColor($r('app.color.faint'))
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 6, bottom: this.embedded ? 40 : 24 })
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
    const shown = this.visible().length;
    if (this.hasMore) {
      return '显示 ' + shown + ' 项（共 ' + this.total + ' 项）';
    }
    return shown + ' 项';
  }
}