/**
 * One component per transcript tier: user bubble, agent prose, reasoning,
 * tool call, system note. Local expand state lives on the tool/reasoning rows,
 * so their ForEach keys stay stable while the rest of the transcript streams.
 */
import { curves } from '@kit.ArkUI';
import { ChatMessageView } from '../../orca/app/chatApi';
import { Haptics } from '../../orca/platform/Haptics';
import { GLASS_BLUR_THIN, glassThin } from '../../orca/ui/Chrome';
import { MarkdownView } from './Markdown';
import {
  BODY_SIZE,
  META_SIZE,
  REASON_LINE,
  REASON_SIZE,
  USER_MAX_WIDTH,
  clockText,
  copyText,
  flattenText,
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
            .width(11)
            .height(11)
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
        // A small identity chip makes the agent side read as a speaker, not as page text.
        Stack() {
          Text(this.agentLabel.substring(0, 1))
            .fontSize(10)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.on_primary_action'))
        }
        .width(18)
        .height(18)
        .borderRadius(6)
        .backgroundColor($r('app.color.session_accent'))
        Text(this.agentLabel)
          .fontSize(11.5)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.session_accent_text'))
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
  /** The newest group while the agent is still working stays open, like the desktop's live row. */
  @Param live: boolean = false;
  @Local open: boolean = false;
  /** 0 = 完全清晰；撑开瞬间先给一个模糊量，再随高度落位淡掉。 */
  @Local fluidBlur: number = 0;
  @Local fluidAlpha: number = 1;
  private collapseTimer: number = -1;

  aboutToAppear(): void {
    this.open = this.live;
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
  /** The newest group while the agent is still working stays open, like the desktop's live row. */
  @Param live: boolean = false;
  @Local open: boolean = false;

  aboutToAppear(): void {
    this.open = this.live;
  }

  private summary(): string {
    return flattenText(this.message.toolSummary);
  }

  /** One desktop line: `Bash {"command":…}` / `结果 …`, never a stacked name + summary. */
  private title(): string {
    const name = this.message.toolName.length > 0 ? this.message.toolName : '工具调用';
    const summary = this.summary();
    return summary.length > 0 ? name + ' ' + summary : name;
  }

  /** Anything the card can expand into: the one-line summary, or a diff/tool-output body. */
  private hasBody(): boolean {
    return this.summary().length > 0 || this.message.detail.length > 0;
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
          .padding({ left: 6, right: 6 })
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

  private isAttention(): boolean {
    return this.message.toolName.indexOf('审批') >= 0 || this.message.toolName.indexOf('回答') >= 0;
  }

  private glyphColor(): ResourceColor {
    if (this.message.role === 'tool-error') {
      return $r('app.color.danger');
    }
    if (this.isAttention()) {
      return $r('app.color.active_dot');
    }
    if (this.message.role === 'tool-result') {
      return $r('app.color.session_accent_text');
    }
    return $r('app.color.muted');
  }

  private cardBorder(): ResourceColor {
    if (this.message.role === 'tool-error') {
      return $r('app.color.error_border');
    }
    if (this.isAttention()) {
      return $r('app.color.active_dot');
    }
    return $r('app.color.card_border');
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Stack() {
          Text(toolGlyph(this.message))
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.glyphColor())
        }
        .width(18)
        .height(18)
        .borderRadius(5)
        .backgroundColor(this.isAttention() || this.message.role === 'tool-error'
          ? $r('app.color.raised') : Color.Transparent)

        Column({ space: 1 }) {
          Text(this.title())
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.message.role === 'tool-error'
              ? $r('app.color.danger') : $r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)

        Text(clockText(this.message.timeMs))
          .fontSize(META_SIZE)
          .fontColor($r('app.color.faint'))
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(11)
          .fontColor([$r('app.color.faint')])
          .rotate({ angle: this.open ? 90 : 0 })
          .opacity(this.hasBody() ? 1 : 0)
          .animation({ curve: SPRING })
      }
      .width('100%')
      .padding({ left: 8, right: 4, top: 5, bottom: 5 })
      .onClick((): void => {
        if (!this.hasBody()) {
          return;
        }
        Haptics.soft();
        this.open = !this.open;
      })
      .gesture(LongPressGesture().onAction((): void => {
        Haptics.soft();
        copyText(this.message.toolName + '\n' + this.message.toolSummary, this.getUIContext());
      }))

      if (this.open && this.hasBody() && this.message.isDiff && this.message.detail.length > 0) {
        Column() {
          this.diffBody()
        }
        .width('100%')
        .padding({ left: 26, right: 4, bottom: 8 })
        .transition(TransitionEffect.OPACITY.animation({ duration: 160, curve: SPRING }))
      } else if (this.open && this.hasBody()) {
        Column() {
          Scroll() {
            Text(this.message.detail.length > 0 ? this.message.detail : this.summary())
              .fontSize(11.5)
              .lineHeight(17)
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
        }
        .width('100%')
        .padding({ left: 26, right: 4, bottom: 8 })
        .transition(TransitionEffect.OPACITY.animation({ duration: 160, curve: SPRING }))
      }
    }
    .width('100%')
    .padding({ left: 6 })
    .border({ width: { left: 1.5 }, color: this.cardBorder(), style: BorderStyle.Solid })
    .margin({ top: 1, bottom: 1 })
  }
}

@ComponentV2
export struct ToolGroupRow {
  @Param message: ChatMessageView = new ChatMessageView();
  /** The newest group while the agent is still working stays open, like the desktop's live row. */
  @Param live: boolean = false;
  @Local open: boolean = false;

  aboutToAppear(): void {
    this.open = this.live;
  }

  private label(): string {
    return this.message.groupLabel.length > 0 ? this.message.groupLabel : '已运行工具';
  }

  /** Every call has a result and none errored: show the settled check mark like the Android row. */
  private allSettled(): boolean {
    let calls = 0;
    let results = 0;
    let errors = 0;
    const members = this.message.groupMembers;
    for (let i = 0; i < members.length; i++) {
      if (members[i].role === 'tool-call') {
        calls++;
      } else if (members[i].role === 'tool-result') {
        results++;
      } else if (members[i].role === 'tool-error') {
        errors++;
      }
    }
    return errors === 0 && results >= calls;
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Stack() {
          Text('⚙')
            .fontSize(11)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.muted'))
        }
        .width(18)
        .height(18)
        .borderRadius(5)
        .backgroundColor($r('app.color.raised'))

        Text(this.label())
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })

        if (this.allSettled()) {
          Text('✓')
            .fontSize(11)
            .fontColor($r('app.color.session_accent_text'))
        }
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(11)
          .fontColor([$r('app.color.faint')])
          .rotate({ angle: this.open ? 90 : 0 })
          .animation({ curve: SPRING })
      }
      .width('100%')
      .padding({ left: 8, right: 6, top: 6, bottom: 6 })
      .onClick((): void => {
        Haptics.soft();
        this.open = !this.open;
      })

      if (this.open) {
        Column({ space: 2 }) {
          // 每行错开 12ms 淡入：分组「一层层摊开」而不是整块闪现。
          ForEach(this.message.groupMembers, (member: ChatMessageView, index: number): void => {
            Column() {
              ToolRow({ message: member })
            }
            .width('100%')
            .transition(TransitionEffect.OPACITY
              .animation({ duration: 180, curve: SPRING, delay: index * TOOL_STAGGER_MS }))
          }, (member: ChatMessageView): string => member.id + '|' + member.role)
        }
        .width('100%')
        .padding({ left: 4, top: 2, bottom: 2 })
        .transition(TransitionEffect.OPACITY.animation({ duration: 120, curve: SPRING }))
      }
    }
    .width('100%')
    .backgroundBlurStyle(GLASS_BLUR_THIN)
    .systemMaterial(glassThin())
    .borderRadius(12)
    .border({ width: 1, color: $r('app.color.card_border') })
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