import { image } from '@kit.ImageKit';
import { promptAction } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from '../orca/app/ConnectionService';
import { FileEntry, FileImage, FileStat, FileText, readImagePreview, readTextFile, statPath } from '../orca/app/filesApi';
import { hostErrorText } from '../orca/app/hostErrors';
import { decodeBase64 } from '../orca/core/bytes';
import { OrcaRpcClient } from '../orca/protocol/rpc';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, SPRING } from '../orca/ui/Chrome';
import {
  inlineTokens, MdBlock, MD_BULLET, MD_CODE, MD_HEADING, MD_ORDERED, MD_PARAGRAPH, MD_QUOTE, MD_RULE,
  languageOf, parseMarkdown, Token, TOKEN_BOLD, TOKEN_COMMENT, TOKEN_INLINE_CODE, TOKEN_ITALIC,
  TOKEN_KEYWORD, TOKEN_LINK, TOKEN_NUMBER, TOKEN_STRING, tokenizeDocument
} from './CodeHighlight';
import { baseNameOf, classify, formatSize, formatTime, iconOf, KIND_BINARY, KIND_CODE, KIND_IMAGE, KIND_MARKDOWN, kindLabel } from './FileTypes';
import { ColorLoupe } from './optics/ColorLoupe';

// Imported by Index.ets (destination 'preview'). Text comes from files.read -> {content,truncated,byteLength,isBinary};
// images come from files.readPreview -> {content(base64),isImage,mimeType}; sizes from files.stat.
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const MAX_PREVIEW_LINES: number = 4000;
const MAX_PREVIEW_CHARS: number = 300000;

class PreviewLine {
  index: number = 0;
  text: string = '';
  tokens: Token[] = [];
  colored: boolean = false;
}

class LineSource implements IDataSource {
  private lines: PreviewLine[] = [];
  private listeners: DataChangeListener[] = [];

  totalCount(): number {
    return this.lines.length;
  }

  getData(index: number): PreviewLine {
    return this.lines[index];
  }

  set(next: PreviewLine[]): void {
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
  @Local loupeOn: boolean = false;
  @Local statText: string = '';
  @Local kind: number = KIND_CODE;
  @Local rawContent: string = '';
  @Local blocks: MdBlock[] = [];
  @Local private insets: WindowInsets = windowInsets();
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

  private topPad(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private displayName(): string {
    return this.fileName.length > 0 ? this.fileName : baseNameOf(this.relativePath);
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
    this.isBinary = false;
    this.blocks = [];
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
    this.kind = this.inferKind();
    if (this.kind === KIND_IMAGE) {
      await this.loadImage(client);
    } else {
      await this.loadText(client);
    }
    this.loading = false;
  }

  private inferKind(): number {
    const probe = new FileEntry();
    probe.name = this.displayName();
    return classify(probe);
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
        this.kind = KIND_BINARY;
        this.errorText = '该文件是二进制文件，手机端不提供预览';
      } else {
        this.errorText = '图片预览失败：' + hostErrorText(err);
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
        this.kind = KIND_BINARY;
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
      this.rawContent = content;
      let lines: string[] = content.split('\n');
      if (lines.length > MAX_PREVIEW_LINES) {
        lines = lines.slice(0, MAX_PREVIEW_LINES);
        this.notice = (this.notice.length > 0 ? this.notice + '；' : '') +
          '仅显示前 ' + MAX_PREVIEW_LINES + ' 行';
      }
      if (this.kind === KIND_MARKDOWN) {
        this.blocks = parseMarkdown(lines);
        return;
      }
      this.fillLines(lines, this.kind === KIND_CODE);
    } catch (err) {
      const message = err instanceof Error ? err.message : '读取文件失败';
      if (looksBinary(message) || message.indexOf('binary_file') >= 0) {
        this.isBinary = true;
        this.kind = KIND_BINARY;
        this.errorText = '该文件是二进制文件，手机端不提供预览';
      } else if (message.indexOf('file_too_large') >= 0 || message.indexOf('too_large') >= 0) {
        this.errorText = '文件过大，手机端不提供预览';
      } else {
        this.errorText = '读取文件失败：' + hostErrorText(err);
      }
      hilog.error(DOMAIN, TAG, 'files.read failed');
    }
  }

  private fillLines(lines: string[], colored: boolean): void {
    const tokens: Token[][] = colored ? tokenizeDocument(lines, languageOf(this.displayName())) : [];
    const next: PreviewLine[] = [];
    for (let i = 0; i < lines.length; i++) {
      const row = new PreviewLine();
      row.index = i;
      row.text = lines[i];
      row.colored = colored;
      if (colored) {
        row.tokens = tokens[i];
      }
      next.push(row);
    }
    this.source.set(next);
  }

  private tokenColor(kind: number): ResourceColor {
    if (kind === TOKEN_KEYWORD) {
      return $r('app.color.transitioning');
    }
    if (kind === TOKEN_STRING) {
      return $r('app.color.session_accent_text');
    }
    if (kind === TOKEN_COMMENT) {
      return $r('app.color.faint');
    }
    if (kind === TOKEN_NUMBER) {
      return $r('app.color.notice_warning');
    }
    if (kind === TOKEN_LINK) {
      return $r('app.color.transitioning');
    }
    if (kind === TOKEN_INLINE_CODE) {
      return $r('app.color.session_accent_text');
    }
    return $r('app.color.ink_soft');
  }

  private tokenWeight(kind: number): FontWeight {
    if (kind === TOKEN_BOLD || kind === TOKEN_ITALIC || kind === TOKEN_KEYWORD) {
      return FontWeight.Medium;
    }
    return FontWeight.Normal;
  }

  private copyText(text: string, label: string): void {
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    pasteboard.getSystemPasteboard().setData(data).then((): void => {
      promptAction.showToast({ message: label + '已复制' });
    }, (): void => {
      promptAction.showToast({ message: '复制失败' });
    });
  }

  @Builder
  headerMenu() {
    Menu() {
      if (this.pixelMap !== undefined) {
        MenuItem({ content: this.loupeOn ? '退出取色' : '取色（7×7）' })
          .onClick((): void => { this.loupeOn = !this.loupeOn; })
      }
      MenuItem({ content: '复制路径' })
        .onClick((): void => { this.copyText(this.relativePath, '路径'); })
      if (this.rawContent.length > 0) {
        MenuItem({ content: '复制内容' })
          .onClick((): void => { this.copyText(this.rawContent, '内容'); })
      }
    }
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
        Row({ space: 6 }) {
          Text(iconOf(this.kind))
            .fontSize(11)
            .fontColor($r('app.color.muted'))
          Text(this.displayName())
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        Text(kindLabel(this.kind) + (this.statText.length > 0 ? ' · ' + this.statText : ''))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('⋯')
        .fontSize(19)
        .fontColor($r('app.color.ink_soft'))
        .width(38)
        .height(38)
        .textAlign(TextAlign.Center)
        .borderRadius(19)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .border({ width: 1, color: $r('app.color.card_border') })
        .bindMenu(this.headerMenu())
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: this.topPad() + 6, bottom: 8 })
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassThin())
    .border({ width: { bottom: 1 }, color: $r('app.color.header_border') })
  }

  @Builder
  richText(text: string, size: number, weight: FontWeight) {
    Text() {
      ForEach(inlineTokens(text), (token: Token): void => {
        Span(token.text)
          .fontSize(size)
          .fontColor(this.tokenColor(token.kind))
          .fontWeight(token.kind === TOKEN_BOLD ? FontWeight.Bold : weight)
      }, (token: Token, index: number): string => index + '|' + token.kind)
    }
    .width('100%')
    .fontSize(size)
    .fontColor($r('app.color.ink_soft'))
    .lineHeight(size + 8)
  }

  @Builder
  codeBlock(block: MdBlock) {
    Column({ space: 3 }) {
      ForEach(tokenizeDocument(block.lines, block.lang.length > 0 ? block.lang : 'js'),
        (tokens: Token[], index: number): void => {
          Row() {
            Text('' + (index + 1))
              .fontSize(10)
              .fontFamily('monospace')
              .fontColor($r('app.color.faint'))
              .width(30)
              .textAlign(TextAlign.End)
              .padding({ right: 6 })
            Text() {
              ForEach(tokens, (token: Token): void => {
                Span(token.text)
                  .fontSize(11)
                  .fontColor(this.tokenColor(token.kind))
              }, (token: Token, at: number): string => at + '|' + token.kind)
            }
            .layoutWeight(1)
            .fontFamily('monospace')
            .fontSize(11)
            .lineHeight(16)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }, (tokens: Token[], index: number): string => index + '|' + tokens.length)
    }
    .width('100%')
    .padding(10)
    .borderRadius(12)
    .backgroundColor($r('app.color.code_surface'))
    .border({ width: 1, color: $r('app.color.code_border') })
  }

  @Builder
  mdRow(block: MdBlock) {
    if (block.kind === MD_HEADING) {
      this.richText(block.text, block.level <= 1 ? 22 : (block.level === 2 ? 18 : 15), FontWeight.Bold)
    } else if (block.kind === MD_BULLET) {
      Row({ space: 8 }) {
        Text('•')
          .fontSize(13)
          .fontColor($r('app.color.muted'))
        Column() {
          this.richText(block.text, 14, FontWeight.Normal)
        }
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 4 + block.level * 14 })
      .alignItems(VerticalAlign.Top)
    } else if (block.kind === MD_ORDERED) {
      Row({ space: 8 }) {
        Text('' + block.level + '.')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width(22)
          .textAlign(TextAlign.End)
        Column() {
          this.richText(block.text, 14, FontWeight.Normal)
        }
        .layoutWeight(1)
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    } else if (block.kind === MD_QUOTE) {
      Row() {
        Column()
          .width(3)
          .height('100%')
          .backgroundColor($r('app.color.session_accent'))
          .borderRadius(2)
        Column() {
          this.richText(block.text, 13, FontWeight.Normal)
        }
        .layoutWeight(1)
        .padding({ left: 10 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
    } else if (block.kind === MD_CODE) {
      this.codeBlock(block)
    } else if (block.kind === MD_RULE) {
      Divider()
        .color($r('app.color.divider'))
        .margin({ top: 6, bottom: 6 })
    } else if (block.kind === MD_PARAGRAPH) {
      this.richText(block.text, 14, FontWeight.Normal)
    } else {
      Row().height(6)
    }
  }

  @Builder
  lineRow(line: PreviewLine) {
    Row() {
      Text('' + (line.index + 1))
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor($r('app.color.faint'))
        .width(44)
        .textAlign(TextAlign.End)
        .padding({ right: 8 })
      if (line.colored) {
        Text() {
          ForEach(line.tokens, (token: Token): void => {
            Span(token.text)
              .fontSize(11)
              .fontColor(this.tokenColor(token.kind))
              .fontWeight(this.tokenWeight(token.kind))
          }, (token: Token, at: number): string => at + '|' + token.kind)
        }
        .fontSize(11)
        .fontFamily('monospace')
        .lineHeight(16)
        .layoutWeight(1)
        .textAlign(TextAlign.Start)
      } else {
        Text(line.text.length > 0 ? line.text : ' ')
          .fontSize(11)
          .fontFamily('monospace')
          .fontColor($r('app.color.ink_soft'))
          .lineHeight(16)
          .layoutWeight(1)
          .textAlign(TextAlign.Start)
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  binaryCard() {
    Column({ space: 8 }) {
      Text(iconOf(KIND_BINARY))
        .fontSize(22)
        .fontColor($r('app.color.faint'))
      Text('无法预览')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
      Text(this.displayName())
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .maxLines(2)
        .textAlign(TextAlign.Center)
      Text(this.statText.length > 0 ? this.statText : '大小未知')
        .fontSize(11)
        .fontColor($r('app.color.faint'))
      Text('这是二进制文件，不提供文本预览')
        .fontSize(11)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding(28)
    .borderRadius(22)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  build() {
    Column() {
      this.header()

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
          .padding({ left: 18, right: 18, top: 2, bottom: 2 })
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
        // ponytail: 放大镜与 Image 同框，内部按 ImageFit.Contain 的缩放/留白反算图像坐标
        Stack() {
          Image(this.pixelMap)
            .objectFit(ImageFit.Contain)
            .width('100%')
            .height('100%')
            .borderRadius(18)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
          if (this.loupeOn) {
            ColorLoupe({ pixelMap: this.pixelMap })
              .width('100%')
              .height('100%')
          }
        }
        .width('100%')
        .layoutWeight(1)
        .margin({ left: 14, right: 14, bottom: 14 })
      } else if (this.isBinary) {
        this.binaryCard()
      } else if (this.kind === KIND_MARKDOWN && this.blocks.length > 0) {
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.blocks, (block: MdBlock, index: number): void => {
              this.mdRow(block)
            }, (block: MdBlock, index: number): string => index + '|' + block.kind + '|' + block.text.length)
          }
          .width('100%')
          .padding(16)
        }
        .align(Alignment.Top)
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 14, right: 14 })
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
        .borderRadius(18)
        .backgroundBlurStyle(BlurStyle.COMPONENT_ULTRA_THICK)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .margin({ bottom: 14 })
      } else if (this.errorText.length === 0) {
        List() {
          LazyForEach(this.source, (line: PreviewLine): void => {
            ListItem() {
              this.lineRow(line)
            }
          }, (line: PreviewLine): string => line.index + ':' + line.text.length + ':' + line.colored)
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