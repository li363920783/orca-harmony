import { curves } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from '../orca/app/ConnectionService';
import { FileImage, FileStat, FileText, readImagePreview, readTextFile, statPath } from '../orca/app/filesApi';
import { decodeBase64 } from '../orca/core/bytes';
import { OrcaRpcClient } from '../orca/protocol/rpc';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, SPRING } from '../orca/ui/Chrome';

// Imported by Index.ets (destination 'preview'). Text comes from files.read -> {content,truncated,byteLength,isBinary};
// images come from files.readPreview -> {content(base64),isImage,mimeType}; sizes from files.stat.
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const MAX_PREVIEW_LINES: number = 5000;
const MAX_PREVIEW_CHARS: number = 300000;
const IMAGE_EXTENSIONS: string[] = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'svg'];

class LineSource implements IDataSource {
  private lines: string[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.lines.length;
  }

  getData(index: number): string {
    return this.lines[index];
  }

  set(next: string[]): void {
    this.lines = next;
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

function extensionOf(name: string): string {
  const dot = name.lastIndexOf('.');
  return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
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

function looksBinary(message: string): boolean {
  return message.toLowerCase().indexOf('binary') >= 0;
}

@ComponentV2
export struct FilePreviewPage {
  @Param worktreeId: string = '';
  @Param relativePath: string = '';
  @Param fileName: string = '';
  /** Empty for the paired desktop; `runtime:…` reads the file on that server. */
  @Param executionHost: string = '';
  @Param service: ConnectionService = new ConnectionService();
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local isBinary: boolean = false;
  @Local pixelMap: image.PixelMap | undefined = undefined;
  @Local statText: string = '';
  private source: LineSource = new LineSource();

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    if (this.pixelMap !== undefined) {
      this.pixelMap.release();
      this.pixelMap = undefined;
    }
  }

  private isImage(): boolean {
    const name = this.fileName.length > 0 ? this.fileName : this.relativePath;
    return IMAGE_EXTENSIONS.indexOf(extensionOf(name)) >= 0;
  }

  private async load(): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return;
    }
    this.loading = true;
    this.errorText = '';
    this.notice = '';
    const client: OrcaRpcClient = this.service.rpcClient(this.executionHost);
    try {
      const stat: FileStat = await statPath(client, this.worktreeId, this.relativePath, this.executionHost);
      if (stat.isDirectory) {
        this.loading = false;
        this.errorText = '这是一个目录，请从文件列表进入';
        return;
      }
      this.statText = formatSize(stat.size) + (stat.mtimeMs > 0 ? ' · ' + formatTime(stat.mtimeMs) : '');
    } catch (err) {
      this.statText = '';
    }
    if (this.isImage()) {
      await this.loadImage(client);
    } else {
      await this.loadText(client);
    }
    this.loading = false;
  }

  private async loadImage(client: OrcaRpcClient): Promise<void> {
    try {
      const preview: FileImage = await readImagePreview(client, this.worktreeId, this.relativePath,
        this.executionHost);
      const bytes = decodeBase64(preview.base64);
      const buffer: ArrayBuffer = bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
      const source = image.createImageSource(buffer);
      this.pixelMap = await source.createPixelMap();
      source.release();
      this.notice = preview.mimeType;
    } catch (err) {
      const message = err instanceof Error ? err.message : '图片预览失败';
      if (looksBinary(message)) {
        this.isBinary = true;
        this.errorText = '该文件是二进制文件，手机端不提供预览';
      } else {
        this.errorText = '图片预览失败：' + message;
      }
      hilog.error(DOMAIN, TAG, 'files.readPreview failed');
    }
  }

  private async loadText(client: OrcaRpcClient): Promise<void> {
    try {
      const text: FileText = await readTextFile(client, this.worktreeId, this.relativePath,
        this.executionHost);
      if (text.isBinary) {
        this.isBinary = true;
        this.errorText = '该文件是二进制文件，手机端只显示大小与时间，不打开内容';
        return;
      }
      let content: string = text.content;
      if (content.length > MAX_PREVIEW_CHARS) {
        content = content.substring(0, MAX_PREVIEW_CHARS);
        this.notice = '文件过大，仅显示前 ' + MAX_PREVIEW_CHARS + ' 字符';
      } else if (text.truncated) {
        this.notice = '主机返回了截断内容（共 ' + text.byteLength + ' 字节）';
      }
      let lines: string[] = content.split('\n');
      if (lines.length > MAX_PREVIEW_LINES) {
        lines = lines.slice(0, MAX_PREVIEW_LINES);
        this.notice = (this.notice.length > 0 ? this.notice + '；' : '') +
          '仅显示前 ' + MAX_PREVIEW_LINES + ' 行';
      }
      this.source.set(lines);
    } catch (err) {
      const message = err instanceof Error ? err.message : '读取文件失败';
      if (looksBinary(message) || message.indexOf('binary_file') >= 0) {
        this.isBinary = true;
        this.errorText = '该文件是二进制文件，手机端不提供预览';
      } else if (message.indexOf('file_too_large') >= 0 || message.indexOf('too_large') >= 0) {
        this.errorText = '文件过大，手机端不提供预览';
      } else {
        this.errorText = '读取文件失败：' + message;
      }
      hilog.error(DOMAIN, TAG, 'files.read failed');
    }
  }

  @Builder
  lineRow(line: string, index: number) {
    Row() {
      Text('' + (index + 1))
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor($r('app.color.faint'))
        .width(44)
        .textAlign(TextAlign.End)
        .padding({ right: 8 })
      Text(line.length > 0 ? line : ' ')
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor($r('app.color.ink_soft'))
        .lineHeight(16)
        .layoutWeight(1)
        .textAlign(TextAlign.Start)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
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
          Text(this.fileName.length > 0 ? this.fileName : this.relativePath)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.relativePath + (this.statText.length > 0 ? ' · ' + this.statText : ''))
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 62, bottom: 8 })

      if (this.loading) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color($r('app.color.muted'))
          Text('正在读取文件…').fontSize(12).fontColor($r('app.color.muted'))
        }
        .width('100%')
        .padding({ left: 22, top: 6 })
      }

      if (this.notice.length > 0) {
        Text(this.notice)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .padding({ left: 18, right: 18, top: 4, bottom: 2 })
      }

      if (this.errorText.length > 0) {
        Column({ space: 10 }) {
          Text(this.errorText)
            .fontSize(13)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .padding(14)
            .borderRadius(16)
            .backgroundColor($r('app.color.error_surface'))
          if (!this.isBinary) {
            Button('重试')
              .height(40)
              .fontSize(13)
              .backgroundColor($r('app.color.primary_action'))
              .fontColor($r('app.color.on_primary_action'))
              .borderRadius(20)
              .onClick((): void => { this.load(); })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 6 })
      }

      if (this.pixelMap !== undefined) {
        Image(this.pixelMap)
          .objectFit(ImageFit.Contain)
          .width('100%')
          .layoutWeight(1)
          .borderRadius(18)
          .margin({ left: 14, right: 14, bottom: 14 })
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })
      } else if (!this.isBinary && this.errorText.length === 0) {
        List() {
          LazyForEach(this.source, (line: string, index: number): void => {
            ListItem() {
              this.lineRow(line, index)
            }
          }, (line: string, index: number): string => index + ':' + line.length)
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 12, right: 12, top: 6, bottom: 12 })
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.None)
        .borderRadius(18)
        .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THICK)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .margin({ left: 14, right: 14, bottom: 14 })
      }
    }
    .width('100%')
    .height('100%')
    .animation({ curve: SPRING })
  }
}