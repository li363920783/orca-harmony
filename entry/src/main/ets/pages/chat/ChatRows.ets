/**
 * One component per transcript tier: user bubble, agent prose, reasoning,
 * tool call, system note. Local expand state lives on the tool/reasoning rows,
 * so their ForEach keys stay stable while the rest of the transcript streams.
 */
import { curves } from '@kit.ArkUI';
import { ChatMessageView } from '../../orca/app/chatApi';
import { Haptics } from '../../orca/platform/Haptics';
import { AgentMark } from '../../orca/ui/AgentMark';
import { MarkdownView } from './Markdown';
import { formatToolDuration } from '../../orca/app/androidLayout';
import {
  BODY_SIZE,
  ItemMail,
  MailLine,
  META_SIZE,
  REASON_LINE,
  REASON_SIZE,
  USER_MAX_WIDTH,
  clockText,
  copyText,
  flattenText,
  looksLikeMail,
  parseItemMail,
  previewLine,
  toolGlyph
} from './ChatTheme';

const SPRING: ICurve = curves.springMotion(0.5, 0.85);
/** 思考块展开/收起：容器用更软的弹簧，内容像被撑开而不是硬跳高度。 */
const SPRING_FLUID: ICurve = curves.springMotion(0.35, 0.85);
/** 前段行程内容带模糊 + 低不透明度，随撑开过程淡掉。 */
const FLUID_BLUR_MAX: number = 10;
const FLUID_FADE_MS: number = 180;
const FLUID_SETTLE_MS: number = 320;
/** 工具分组展开时内部行的错峰间隔。 */
const TOOL_STAGGER_MS: number = 12;

const MAIL_FOLD_CHARS: number = 140;

/** Orchestration mail banner (ORCA:ITEMS etc.) as a native card: header, item title, quoted body, raw toggle. */
@ComponentV2
export struct ItemMailCard {
  @Param message: ChatMessageView = new ChatMessageView();
  @Local bodyOpen: boolean = false;
  @Local rawOpen: boolean = false;

  private mail(): ItemMail {
    const parsed = parseItemMail(this.message.text);
    return parsed !== null ? parsed : new ItemMail();
  }

  private totalChars(mail: ItemMail): number {
    let total = 0;
    for (let i = 0; i < mail.lines.length; i++) {
      total += mail.lines[i].text.length;
    }
    return total;
  }

  private canFold(mail: ItemMail): boolean {
    return mail.lines.length > 3 || this.totalChars(mail) > MAIL_FOLD_CHARS;
  }

  /** First lines up to MAIL_FOLD_CHARS, so a single long paragraph also folds. */
  private foldedLines(lines: MailLine[]): MailLine[] {
    const out: MailLine[] = [];
    let budget = MAIL_FOLD_CHARS;
    for (let i = 0; i < lines.length; i++) {
      if (budget <= 0) {
        break;
      }
      const source = lines[i];
      const copy = new MailLine();
      copy.quoted = source.quoted;
      copy.meta = source.meta;
      if (source.text.length <= budget) {
        copy.text = source.text;
        budget -= source.text.length + 1;
      } else {
        copy.text = source.text.substring(0, budget) + '…';
        budget = 0;
      }
      out.push(copy);
    }
    return out;
  }

  private shownLines(mail: ItemMail): MailLine[] {
    if (this.bodyOpen || !this.canFold(mail)) {
      return mail.lines;
    }
    return this.foldedLines(mail.lines);
  }

  @Builder
  actions() {
    Menu() {
      MenuItem({ content: '复制原文' })
        .onClick((): void => { copyText(this.message.text, this.getUIContext()); })
    }
  }

  build() {
    Column({ space: 8 }) {
      Row({ space: 6 }) {
        Stack() {
          SymbolGlyph($r('sys.symbol.bell'))
            .fontSize(12)
            .fontColor([$r('app.color.session_accent_text')])
        }
        .width(20)
        .height(20)
        .borderRadius(6)
        .backgroundColor($r('app.color.subtle'))

        Text(this.mail().source)
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.session_accent_text'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (this.mail().kind.length > 0) {
          Text(this.mail().kind)
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.muted'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(8)
            .backgroundColor($r('app.color.subtle'))
        }
        Text(clockText(this.message.timeMs))
          .fontSize(META_SIZE)
          .fontColor($r('app.color.faint'))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      if (this.mail().headline.length > 0) {
        Text(this.mail().headline)
          .fontSize(14.5)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .lineHeight(20)
          .width('100%')
      }

      if (this.mail().eventLabel.length > 0 || this.mail().itemNumber.length > 0) {
        Row({ space: 6 }) {
          if (this.mail().itemNumber.length > 0) {
            Text('#' + this.mail().itemNumber)
              .fontSize(10.5)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.session_accent_text'))
              .padding({ left: 6, right: 6, top: 1, bottom: 1 })
              .borderRadius(6)
              .backgroundColor($r('app.color.subtle'))
          }
          if (this.mail().eventLabel.length > 0) {
            Text(this.mail().eventLabel)
              .fontSize(11.5)
              .fontColor($r('app.color.muted'))
              .layoutWeight(1)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }

      if (this.mail().lines.length > 0) {
        Column({ space: 3 }) {
          ForEach(this.shownLines(this.mail()), (line: MailLine, index: number): void => {
            if (line.quoted) {
              Row() {
                Text(line.text.length > 0 ? line.text : ' ')
                  .fontSize(13)
                  .lineHeight(19)
                  .fontColor($r('app.color.ink_soft'))
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .backgroundColor($r('app.color.subtle'))
              .border({ width: { left: 2.5 }, color: $r('app.color.session_accent_text') })
              .borderRadius(6)
            } else {
              Text(line.text.length > 0 ? line.text : ' ')
                .fontSize(13)
                .lineHeight(19)
                .fontColor(line.meta ? $r('app.color.faint') : $r('app.color.ink_soft'))
                .width('100%')
                .padding({ left: 2 })
            }
          }, (line: MailLine, index: number): string => index + '|' + (line.quoted ? 'q' : 'p') + '|' + line.text.length)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }

      Row({ space: 14 }) {
        if (this.canFold(this.mail())) {
          Text(this.bodyOpen ? '收起正文' : '展开正文')
            .fontSize(11.5)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.session_accent_text'))
            .onClick((): void => {
              Haptics.soft();
              this.bodyOpen = !this.bodyOpen;
            })
        }
        Blank()
        Text(this.rawOpen ? '收起原文' : '查看原文')
          .fontSize(11.5)
          .fontColor($r('app.color.muted'))
          .onClick((): void => {
            Haptics.soft();
            this.rawOpen = !this.rawOpen;
          })
      }
      .width('100%')
      .padding({ top: 2 })

      if (this.rawOpen) {
        Scroll() {
          Text(this.message.text)
            .fontSize(11)
            .lineHeight(16)
            .fontFamily('monospace')
            .fontColor($r('app.color.ink_soft'))
            .copyOption(CopyOptions.LocalDevice)
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
        .padding(10)
        .borderRadius(10)
        .backgroundColor($r('app.color.code_surface'))
        .border({ width: 1, color: $r('app.color.code_border') })
        .transition(TransitionEffect.OPACITY.animation({ duration: 160, curve: SPRING }))
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(14)
    .backgroundColor($r('app.color.raised'))
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 12, color: $r('app.color.shadow'), offsetY: 2 })
    .bindContextMenu(this.actions(), ResponseType.LongPress)
  }
}

@ComponentV2
export struct UserRow {
  @Param message: ChatMessageView = new ChatMessageView();
  /** Quote this row's text into the composer. */
  @Event onQuote: (text: string) => void = (text: string): void => {};

  private isPending(): boolean {
    return this.message.id.indexOf('local-') === 0;
  }

  @Builder
  actions() {
    Menu() {
      MenuItem({ content: '复制' })
        .onClick((): void => { copyText(this.message.text, this.getUIContext()); })
      MenuItem({ content: '引用' })
        .onClick((): void => {
          Haptics.soft();
          this.onQuote(this.message.text);
        })
    }
  }

  build() {
    if (looksLikeMail(this.message.text)) {
      Column() {
        ItemMailCard({ message: this.message })
      }
      .width('100%')
      .padding({ top: 4, bottom: 2 })
    } else {
      Column({ space: 4 }) {
        Row() {
          Blank()
          Column({ space: 6 }) {
            ForEach(this.message.images, (uri: string): void => {
              Image(uri)
                .width(190)
                .constraintSize({ maxHeight: 240 })
                .objectFit(ImageFit.Contain)
                .borderRadius(12)
                .backgroundColor($r('app.color.subtle'))
                .interpolation(ImageInterpolation.High)
            }, (uri: string): string => uri)
            if (this.message.text.length > 0) {
              // No copyOption: text selection would swallow long-press and the row menu would never open.
              Text(this.message.text)
                .fontSize(BODY_SIZE)
                .lineHeight(22)
                .fontColor($r('app.color.on_primary_action'))
            }
          }
          .alignItems(HorizontalAlign.End)
          .padding({ left: 14, right: 14, top: 10, bottom: 10 })
          .constraintSize({ maxWidth: USER_MAX_WIDTH })
          .borderRadius({ topLeft: 20, topRight: 20, bottomLeft: 20, bottomRight: 6 })
          .backgroundColor($r('app.color.primary_action'))
        }
        .width('100%')

        Row({ space: 6 }) {
          Blank()
          if (this.isPending()) {
            LoadingProgress()
              .width(12)
              .height(12)
              .color($r('app.color.faint'))
          }
          Text(this.isPending() ? '发送中' : clockText(this.message.timeMs))
            .fontSize(META_SIZE)
            .fontColor($r('app.color.faint'))
        }
        .width('100%')
      }
      .width('100%')
      .padding({ top: 4, bottom: 2 })
      .bindContextMenu(this.actions(), ResponseType.LongPress)
    }
  }
}

@ComponentV2
export struct AgentRow {
  @Param message: ChatMessageView = new ChatMessageView();
  @Param agentLabel: string = 'Agent';
  /** True only for the newest assistant reply: the one row whose retry re-asks the last prompt. */
  @Param canRetry: boolean = false;
  @Event onQuote: (text: string) => void = (text: string): void => {};
  @Event onRetry: () => void = (): void => {};

  @Builder
  actions() {
    Menu() {
      MenuItem({ content: '复制' })
        .onClick((): void => { copyText(this.message.text, this.getUIContext()); })
      MenuItem({ content: '引用' })
        .onClick((): void => {
          Haptics.soft();
          this.onQuote(this.message.text);
        })
      if (this.canRetry) {
        MenuItem({ content: '重试' })
          .onClick((): void => {
            Haptics.soft();
            this.onRetry();
          })
      }
    }
  }

  build() {
    Column({ space: 7 }) {
      Row({ space: 7 }) {
        // Speaker mark: shared AgentMark (Claude = orange brand glyph, no tile; Android size 14).
        AgentMark({ agent: this.agentLabel, markSize: 14 })
        Text(this.agentLabel)
          .fontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(clockText(this.message.timeMs))
          .fontSize(META_SIZE)
          .fontColor($r('app.color.faint'))
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .padding({ left: 2 })

      Column() {
        MarkdownView({
          text: this.message.text,
          baseSize: BODY_SIZE,
          lineHeightVp: 24,
          ink: $r('app.color.ink'),
          selectable: false
        })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding({ left: 14, right: 14, top: 12, bottom: 12 })
      .borderRadius({ topLeft: 4, topRight: 18, bottomLeft: 18, bottomRight: 18 })
      .backgroundColor($r('app.color.raised'))
      .border({ width: 1, color: $r('app.color.card_border') })
      .shadow({ radius: 12, color: $r('app.color.shadow'), offsetY: 2 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ top: 2, bottom: 4 })
    .bindContextMenu(this.actions(), ResponseType.LongPress)
  }
}

@ComponentV2
export struct ReasoningRow {
  @Param message: ChatMessageView = new ChatMessageView();
  @Param thinkMs: number = 0;
  /** Opened directly when the enclosing process card expands. */
  @Param startOpen: boolean = false;
  @Local open: boolean = false;
  /** 0 = 完全清晰；撑开瞬间先给一个模糊量，再随高度落位淡掉。 */
  @Local fluidBlur: number = 0;
  @Local fluidAlpha: number = 1;
  private collapseTimer: number = -1;

  aboutToAppear(): void {
    if (this.startOpen) {
      this.open = true;
    }
  }

  aboutToDisappear(): void {
    if (this.collapseTimer !== -1) {
      clearTimeout(this.collapseTimer);
      this.collapseTimer = -1;
    }
  }

  /** 撑开：先模糊+半透，再在弹簧节奏里落成清晰；收起：反过来，落完才摘掉内容。 */
  private toggle(): void {
    Haptics.soft();
    if (this.collapseTimer !== -1) {
      clearTimeout(this.collapseTimer);
      this.collapseTimer = -1;
    }
    if (!this.open) {
      this.fluidBlur = FLUID_BLUR_MAX;
      this.fluidAlpha = 0.45;
      this.open = true;
      this.getUIContext().animateTo({ curve: SPRING_FLUID }, (): void => {
        this.fluidBlur = 0;
        this.fluidAlpha = 1;
      });
      return;
    }
    this.getUIContext().animateTo({ duration: FLUID_FADE_MS, curve: Curve.EaseOut }, (): void => {
      this.fluidBlur = FLUID_BLUR_MAX;
      this.fluidAlpha = 0.35;
    });
    this.collapseTimer = setTimeout((): void => {
      this.collapseTimer = -1;
      this.open = false;
      this.fluidBlur = 0;
      this.fluidAlpha = 1;
    }, FLUID_FADE_MS);
  }

  private title(): string {
    if (this.thinkMs >= 1000) {
      return '思考 · ' + Math.round(this.thinkMs / 1000) + 's';
    }
    return '思考';
  }

  build() {
    Column() {
      Row({ space: 6 }) {
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(12)
          .fontColor([$r('app.color.faint')])
          .rotate({ angle: this.open ? 90 : 0 })
          .animation({ curve: SPRING })
        Text(this.title())
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.muted'))
        Text(previewLine(this.message.text, 48))
          .fontSize(11.5)
          .fontColor($r('app.color.faint'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(clockText(this.message.timeMs))
          .fontSize(META_SIZE)
          .fontColor($r('app.color.faint'))
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 8, bottom: 8 })
      .onClick((): void => { this.toggle(); })

      if (this.open) {
        Column() {
          MarkdownView({
            text: this.message.text,
            baseSize: REASON_SIZE,
            lineHeightVp: REASON_LINE,
            ink: $r('app.color.muted'),
            selectable: false
          })
        }
        .width('100%')
        .padding({ left: 12, right: 10, bottom: 10 })
        .blur(this.fluidBlur)
        .opacity(this.fluidAlpha)
        .transition(TransitionEffect
          .asymmetric(
            TransitionEffect.OPACITY.animation({ duration: FLUID_FADE_MS, curve: SPRING_FLUID }),
            TransitionEffect.OPACITY.animation({ duration: FLUID_FADE_MS, curve: Curve.EaseOut }))
          .combine(TransitionEffect.translate({ y: 6 })
            .animation({ duration: FLUID_SETTLE_MS, curve: SPRING_FLUID })))
      }
    }
    .width('100%')
    .backgroundColor($r('app.color.tool_surface'))
    .borderRadius(10)
    .margin({ top: 2, bottom: 2 })
    .animation({ curve: SPRING_FLUID })
  }
}

@ComponentV2
export struct ToolRow {
  @Param message: ChatMessageView = new ChatMessageView();
  /** Default collapsed (Android ToolRun parity); tap opens the command/output detail. */
  @Local open: boolean = false;

  private summary(): string {
    return flattenText(this.message.toolSummary);
  }

  private hasBody(): boolean {
    return this.message.detail.length > 0 || this.message.toolOutput.length > 0;
  }

  private failed(): boolean {
    return this.message.role === 'tool-error' || this.message.toolFailed
      || (this.message.hasExitCode && this.message.exitCode !== 0);
  }

  private durationText(): string {
    return formatToolDuration(this.message.durationMs);
  }

  private exitText(): string {
    if (!this.message.hasExitCode || this.message.exitCode === 0) {
      return '';
    }
    return 'exit ' + this.message.exitCode;
  }

  private diffColor(line: string): ResourceColor {
    if (line.indexOf('+++') === 0 || line.indexOf('---') === 0) {
      return $r('app.color.muted');
    }
    if (line.indexOf('@@') === 0) {
      return $r('app.color.faint');
    }
    if (line.indexOf('+') === 0) {
      return $r('app.color.session_accent_text');
    }
    if (line.indexOf('-') === 0) {
      return $r('app.color.danger');
    }
    return $r('app.color.ink_soft');
  }

  /** A diff head can be tens of KB; draw a readable slice instead of a mountain of text. */
  private diffLines(): string[] {
    const lines = this.message.detail.split('\n');
    return lines.length > 400 ? lines.slice(0, 400) : lines;
  }

  @Builder
  diffBody() {
    Column() {
      ForEach(this.diffLines(), (line: string, index: number): void => {
        Text(line.length > 0 ? line : ' ')
          .fontSize(11.5)
          .lineHeight(16)
          .fontFamily('monospace')
          .fontColor(this.diffColor(line))
          .copyOption(CopyOptions.LocalDevice)
          .width('100%')
          .padding({ left: 8, right: 8 })
          .backgroundColor(line.indexOf('+') === 0 || line.indexOf('-') === 0
            ? $r('app.color.code_surface') : Color.Transparent)
      }, (line: string, index: number): string => index + '|' + line.length)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ top: 6, bottom: 6 })
    .borderRadius(10)
    .backgroundColor($r('app.color.code_surface'))
    .border({ width: 1, color: $r('app.color.code_border') })
  }

  @Builder
  codeBox(title: string, body: string) {
    Column({ space: 4 }) {
      if (title.length > 0) {
        Text(title)
          .fontSize(10.5)
          .fontColor($r('app.color.faint'))
          .width('100%')
      }
      Scroll() {
        Text(body)
          .fontSize(11.5)
          .lineHeight(17)
          .fontFamily('monospace')
          .fontColor($r('app.color.ink_soft'))
          .copyOption(CopyOptions.LocalDevice)
          .width('100%')
      }
      .scrollable(ScrollDirection.Vertical)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
      .constraintSize({ maxHeight: 280 })
      .padding(10)
      .borderRadius(10)
      .backgroundColor($r('app.color.code_surface'))
      .border({ width: 1, color: $r('app.color.code_border') })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Stack() {
          Text(toolGlyph(this.message))
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.failed() ? $r('app.color.danger') : $r('app.color.muted'))
        }
        .width(24)
        .height(24)
        .alignContent(Alignment.Center)

        Text(this.message.toolName.length > 0 ? this.message.toolName : '工具调用')
          .fontSize(12.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.failed() ? $r('app.color.danger') : $r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 96 })

        Text(this.summary())
          .fontSize(13)
          .fontColor(this.failed() ? $r('app.color.danger') : $r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (this.exitText().length > 0) {
          Text(this.exitText())
            .fontSize(11.5)
            .fontFamily('monospace')
            .fontColor($r('app.color.danger'))
        }
        if (this.durationText().length > 0) {
          Text(this.durationText())
            .fontSize(11.5)
            .fontColor($r('app.color.muted'))
        }
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(12)
          .fontColor([$r('app.color.faint')])
          .rotate({ angle: this.open ? 90 : 0 })
          .opacity(this.hasBody() ? 1 : 0)
          .animation({ curve: SPRING })
      }
      .width('100%')
      .constraintSize({ minHeight: 32 })
      .padding({ left: 4, right: 4, top: 4, bottom: 4 })
      .alignItems(VerticalAlign.Center)
      .onClick((): void => {
        if (!this.hasBody()) {
          return;
        }
        Haptics.soft();
        this.open = !this.open;
      })
      .gesture(LongPressGesture().onAction((): void => {
        Haptics.soft();
        copyText(this.message.toolName + ' ' + this.message.toolSummary + '\n' + this.message.toolOutput,
          this.getUIContext());
      }))

      if (this.open && this.message.isDiff && this.message.detail.length > 0) {
        Column() {
          this.diffBody()
        }
        .width('100%')
        .padding({ left: 32, right: 4, bottom: 8 })
        .transition(TransitionEffect.OPACITY.animation({ duration: 160, curve: SPRING }))
      } else if (this.open && this.hasBody()) {
        Column({ space: 6 }) {
          if (this.message.detail.length > 0) {
            this.codeBox(this.message.toolName.length > 0 ? this.message.toolName : '输入', this.message.detail)
          }
          if (this.message.toolOutput.length > 0) {
            this.codeBox('输出', this.message.toolOutput)
          }
        }
        .width('100%')
        .padding({ left: 32, right: 4, bottom: 8 })
        .transition(TransitionEffect.OPACITY.animation({ duration: 160, curve: SPRING }))
      }
    }
    .width('100%')
  }
}

@ComponentV2
export struct ToolGroupRow {
  @Param message: ChatMessageView = new ChatMessageView();
  /** Default collapsed; one-line summary only, tap opens the member tool rows. */
  @Local open: boolean = false;

  private label(): string {
    return this.message.groupLabel.length > 0 ? this.message.groupLabel : '已运行工具';
  }

  /** Latest call's name + target shown quietly at the right of the summary row (Android parity). */
  private latestCall(): string {
    const members = this.message.groupMembers;
    for (let i = members.length - 1; i >= 0; i--) {
      if (members[i].role === 'tool-call') {
        const summary = flattenText(members[i].toolSummary);
        return summary.length > 0 ? members[i].toolName + ' ' + summary : members[i].toolName;
      }
    }
    return '';
  }

  /** Every call has a result and none errored: show the settled check mark like the Android row. */
  private allSettled(): boolean {
    let calls = 0;
    let errors = 0;
    const members = this.message.groupMembers;
    for (let i = 0; i < members.length; i++) {
      if (members[i].role === 'tool-call') {
        calls++;
        if (members[i].toolFailed || members[i].hasExitCode && members[i].exitCode !== 0) {
          errors++;
        }
      } else if (members[i].role === 'tool-error') {
        errors++;
      }
    }
    return calls > 0 && errors === 0;
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Stack() {
          Text('⚙')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.muted'))
        }
        .width(24)
        .height(24)
        .alignContent(Alignment.Center)

        Text(this.label())
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink_soft'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        if (this.latestCall().length > 0) {
          Text(this.latestCall())
            .fontSize(11.5)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .constraintSize({ maxWidth: 120 })
        }
        if (this.allSettled()) {
          Text('✓')
            .fontSize(12)
            .fontColor($r('app.color.session_accent_text'))
        }
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(12)
          .fontColor([$r('app.color.faint')])
          .rotate({ angle: this.open ? 90 : 0 })
          .animation({ curve: SPRING })
      }
      .width('100%')
      .constraintSize({ minHeight: 32 })
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .alignItems(VerticalAlign.Center)
      .onClick((): void => {
        Haptics.soft();
        this.open = !this.open;
      })

      if (this.open) {
        Scroll() {
          Column({ space: 2 }) {
            ForEach(this.message.groupMembers, (member: ChatMessageView, index: number): void => {
              Column() {
                ToolRow({ message: member })
              }
              .width('100%')
              .transition(TransitionEffect.OPACITY
                .animation({ duration: 160, curve: SPRING, delay: index * TOOL_STAGGER_MS }))
            }, (member: ChatMessageView): string => member.id + '|' + member.role)
          }
          .width('100%')
          .padding({ left: 6, right: 6, top: 2, bottom: 6 })
        }
        .scrollable(ScrollDirection.Vertical)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
        .constraintSize({ maxHeight: 288 })
        .background($r('app.color.subtle'))
        .borderRadius(10)
        .transition(TransitionEffect.OPACITY.animation({ duration: 120, curve: SPRING }))
      }
    }
    .width('100%')
    .backgroundColor($r('app.color.subtle'))
    .borderRadius(12)
    .margin({ top: 2, bottom: 2 })
    .animation({ curve: SPRING })
  }
}

@ComponentV2
export struct ProcessGroupRow {
  @Param message: ChatMessageView = new ChatMessageView();
  /** Default collapsed: one status line for adjacent thinking + tool steps. */
  @Local open: boolean = false;

  private label(): string {
    return this.message.groupLabel.length > 0 ? this.message.groupLabel : '处理过程';
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Stack() {
          Text('✦')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.muted'))
        }
        .width(24)
        .height(24)
        .alignContent(Alignment.Center)

        Text(this.label())
          .fontSize(12.5)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)

        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(12)
          .fontColor([$r('app.color.faint')])
          .rotate({ angle: this.open ? 90 : 0 })
          .animation({ curve: SPRING })
      }
      .width('100%')
      .constraintSize({ minHeight: 32 })
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .alignItems(VerticalAlign.Center)
      .onClick((): void => {
        Haptics.soft();
        this.open = !this.open;
      })

      if (this.open) {
        Scroll() {
          Column({ space: 2 }) {
            ForEach(this.message.groupMembers, (member: ChatMessageView, index: number): void => {
              Column() {
                if (member.isTool) {
                  ToolRow({ message: member })
                } else if (member.role === 'reasoning') {
                  ReasoningRow({ message: member, thinkMs: member.thinkMs, startOpen: true })
                }
              }
              .width('100%')
              .transition(TransitionEffect.OPACITY
                .animation({ duration: 160, curve: SPRING, delay: index * TOOL_STAGGER_MS }))
            }, (member: ChatMessageView): string => member.id + '|' + member.role)
          }
          .width('100%')
          .padding({ left: 6, right: 6, top: 2, bottom: 6 })
        }
        .scrollable(ScrollDirection.Vertical)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
        .constraintSize({ maxHeight: 360 })
        .borderRadius(10)
        .transition(TransitionEffect.OPACITY.animation({ duration: 120, curve: SPRING }))
      }
    }
    .width('100%')
    .backgroundColor($r('app.color.subtle'))
    .borderRadius(12)
    .margin({ top: 2, bottom: 2 })
    .animation({ curve: SPRING })
  }
}

@ComponentV2
export struct SystemRow {
  @Param message: ChatMessageView = new ChatMessageView();

  private isError(): boolean {
    return this.message.tone === 'error';
  }

  private isWarning(): boolean {
    return this.message.tone === 'warning';
  }

  build() {
    if (looksLikeMail(this.message.text)) {
      Column() {
        ItemMailCard({ message: this.message })
      }
      .width('100%')
      .padding({ top: 4, bottom: 4 })
    } else {
      Row() {
        Text(this.message.text)
          .fontSize(this.isError() || this.isWarning() ? 12 : 11.5)
          .lineHeight(17)
          .fontColor(this.isError() ? $r('app.color.error_text')
            : (this.isWarning() ? $r('app.color.notice_warning') : $r('app.color.muted')))
          .textAlign(TextAlign.Center)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .borderRadius(10)
          .backgroundColor(this.isError() ? $r('app.color.error_surface') : $r('app.color.subtle'))
          .copyOption(CopyOptions.LocalDevice)
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .padding({ top: 4, bottom: 4 })
    }
  }
}