/** Three-page onboarding guide; shown on first unpaired launch and replayable from demo/settings. */
import { Haptics } from '../orca/platform/Haptics';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, PRESS_SCALE, SPRING_SOFT, OrcaBackdrop } from '../orca/ui/Chrome';
import { mascotResource } from '../orca/ui/BotAvatar';
import { DotField } from './optics/DotField';

class GuideSlide {
  badge: string = '';
  title: string = '';
  body: string = '';
  mascot: string = '';
  bullets: string[] = [];
}

function buildSlides(): GuideSlide[] {
  const first = new GuideSlide();
  first.badge = '01 · 认识 Orca';
  first.title = '把电脑上的 AI 搭子，装进口袋';
  first.body = 'Orca 让手机连上电脑上的工作区，随时查看 Agent 在做什么。';
  first.mascot = 'A1';
  first.bullets = [
    '桌面端运行 orca pair 生成配对二维码',
    '手机扫码或粘贴链接即可连接',
    '直连不通时也可通过中转连接'
  ];
  const second = new GuideSlide();
  second.badge = '02 · 首页怎么看';
  second.title = '总览、会话、机器人，一眼看懂';
  second.body = '首页把正在发生的事按卡片排好，点一下就能进入细节。';
  second.mascot = 'K2';
  second.bullets = [
    '工作区：电脑上的项目与分支',
    '会话：Agent 正在处理的任务与进度',
    '机器人：常驻助手，有需要会提醒你'
  ];
  const third = new GuideSlide();
  third.badge = '03 · 会话里能做什么';
  third.title = '看进度、批命令、继续对话';
  third.body = '在会话里实时看到 Agent 的输出，需要确认的命令会弹出审批卡片。';
  third.mascot = 'S2';
  third.bullets = [
    '实时进度与工具调用记录',
    '审批命令：同意或拒绝，一键完成',
    '继续发消息，把任务往下推'
  ];
  return [first, second, third];
}

@ComponentV2
export struct GuidePage {
  @Event onFinish: () => void = (): void => {};
  @Event onSkip: () => void = (): void => {};

  @Local current: number = 0;
  @Local entered: boolean = false;
  @Local pressed: boolean = false;
  @Local skipPressed: boolean = false;
  private controller: SwiperController = new SwiperController();
  private slides: GuideSlide[] = buildSlides();
  private insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    setTimeout((): void => { this.entered = true; }, 60);
  }

  private topPad(): number {
    return this.getUIContext().px2vp(this.insets.top) + 6;
  }

  private bottomPad(): number {
    return this.getUIContext().px2vp(this.insets.bottom) + 18;
  }

  private primaryLabel(): string {
    return this.current < this.slides.length - 1 ? '下一步' : '开始体验';
  }

  private advance(): void {
    if (this.current < this.slides.length - 1) {
      Haptics.soft();
      this.controller.showNext();
      return;
    }
    Haptics.success();
    this.onFinish();
  }

  @Builder
  floatingChip(icon: Resource, tint: ResourceColor, x: number, y: number) {
    Stack() {
      SymbolGlyph(icon)
        .fontSize(18)
        .fontColor([tint])
    }
    .width(44)
    .height(44)
    .borderRadius(22)
    .backgroundBlurStyle(GLASS_BLUR_THIN)
    .systemMaterial(glassThin())
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 12, color: $r('app.color.shadow'), offsetY: 5 })
    .offset({ x: x, y: y })
    .scale({ x: this.entered ? 1 : 0.6, y: this.entered ? 1 : 0.6 })
    .opacity(this.entered ? 1 : 0)
    .animation({ duration: 420, curve: SPRING_SOFT })
  }

  @Builder
  slideView(slide: GuideSlide) {
    Column({ space: 14 }) {
      Stack() {
        Stack() {
          if (mascotResource(slide.mascot) !== null) {
            Image(mascotResource(slide.mascot))
              .width(118)
              .height(118)
              .objectFit(ImageFit.Cover)
          }
        }
        .width(150)
        .height(150)
        .borderRadius(75)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .shadow({ radius: 26, color: $r('app.color.shadow'), offsetY: 12 })
        .clip(true)

        this.floatingChip($r('sys.symbol.pc'), $r('app.color.transitioning'), 82, -58)
        this.floatingChip($r('sys.symbol.text_bubble_left_2'), $r('app.color.running'), -88, -22)
        this.floatingChip($r('sys.symbol.checkmark'), $r('app.color.active_dot'), 70, 72)
      }
      .width(240)
      .height(210)
      .alignContent(Alignment.Center)
      .scale({ x: this.entered ? 1 : 0.9, y: this.entered ? 1 : 0.9 })
      .opacity(this.entered ? 1 : 0)
      .animation({ duration: 420, curve: SPRING_SOFT })

      Text(slide.badge)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.session_accent_text'))
        .padding({ left: 10, right: 10, top: 4, bottom: 4 })
        .borderRadius(12)
        .backgroundColor($r('app.color.subtle'))

      Text(slide.title)
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .textAlign(TextAlign.Center)
        .width('100%')

      Text(slide.body)
        .fontSize(13)
        .fontColor($r('app.color.muted'))
        .textAlign(TextAlign.Center)
        .lineHeight(20)
        .padding({ left: 8, right: 8 })

      Column({ space: 9 }) {
        ForEach(slide.bullets, (bullet: string): void => {
          Row({ space: 9 }) {
            Circle({ width: 6, height: 6 })
              .fill($r('app.color.session_accent'))
            Text(bullet)
              .fontSize(13)
              .fontColor($r('app.color.ink_soft'))
              .layoutWeight(1)
              .lineHeight(19)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }, (bullet: string): string => bullet)
      }
      .width('86%')
      .padding({ left: 14, right: 14, top: 12, bottom: 12 })
      .borderRadius(18)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      .border({ width: 1, color: $r('app.color.card_border') })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 22, right: 22, top: 6, bottom: 8 })
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Stack() {
      OrcaBackdrop()
      DotField({ gap: 34, frameMs: 33, drift: 0, alphaBase: 0.18 })
        .width('100%')
        .height('100%')
        .hitTestBehavior(HitTestMode.Transparent)

      Column() {
        Row({ space: 8 }) {
          Row({ space: 6 }) {
            Circle({ width: 8, height: 8 })
              .fill($r('app.color.session_accent'))
            Text('Orca 新手引导')
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink'))
          }
          .layoutWeight(1)

          Text('跳过')
            .fontSize(13)
            .fontColor($r('app.color.ink_soft'))
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(16)
            .backgroundBlurStyle(GLASS_BLUR_THIN)
            .systemMaterial(glassThin())
            .border({ width: 1, color: $r('app.color.card_border') })
            .scale({ x: this.skipPressed ? PRESS_SCALE : 1, y: this.skipPressed ? PRESS_SCALE : 1 })
            .animation({ curve: SPRING_SOFT })
            .onTouch((event: TouchEvent): void => {
              if (event.type === TouchType.Down) {
                this.skipPressed = true;
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.skipPressed = false;
              }
            })
            .onClick((): void => {
              Haptics.soft();
              this.onSkip();
            })
        }
        .width('100%')
        .padding({ left: 22, right: 18, top: this.topPad(), bottom: 4 })
        .alignItems(VerticalAlign.Center)

        Swiper(this.controller) {
          ForEach(this.slides, (slide: GuideSlide): void => {
            this.slideView(slide);
          }, (slide: GuideSlide): string => slide.badge)
        }
        .indicator(false)
        .loop(false)
        .width('100%')
        .layoutWeight(1)
        .onChange((index: number): void => {
          this.current = index;
        })

        Column({ space: 12 }) {
          Row({ space: 7 }) {
            ForEach([0, 1, 2], (i: number): void => {
              Row()
                .width(this.current === i ? 22 : 7)
                .height(7)
                .borderRadius(4)
                .backgroundColor(this.current === i
                  ? $r('app.color.primary_action') : $r('app.color.faint'))
                .opacity(this.current === i ? 1 : 0.55)
                .animation({ curve: SPRING_SOFT })
            }, (i: number): string => 'dot' + i)
          }

          Button(this.primaryLabel())
            .width('100%')
            .height(50)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.on_primary_action'))
            .backgroundColor($r('app.color.primary_action'))
            .borderRadius(25)
            .scale({ x: this.pressed ? PRESS_SCALE : 1, y: this.pressed ? PRESS_SCALE : 1 })
            .animation({ curve: SPRING_SOFT })
            .onTouch((event: TouchEvent): void => {
              if (event.type === TouchType.Down) {
                this.pressed = true;
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.pressed = false;
              }
            })
            .onClick((): void => { this.advance(); })

          Text('演示模式使用虚构示例数据，不会连接或上传任何内容')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .textAlign(TextAlign.Center)
            .width('100%')
        }
        .width('100%')
        .padding({ left: 22, right: 22, bottom: this.bottomPad() })
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.canvas'))
  }
}