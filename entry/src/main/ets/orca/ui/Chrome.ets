import { uiMaterial } from '@kit.ArkUI';
import { curves } from '@kit.ArkUI';

/** Frosted surface shared by cards, bars and sheets; blur stays under the immersive material. */
export function glassSurface(): uiMaterial.ImmersiveMaterial {
  return new uiMaterial.ImmersiveMaterial({
    style: uiMaterial.ImmersiveStyle.REGULAR,
    interactive: true,
    lightEffect: { color: '#66FFFFFF' }
  });
}

export function glassThin(): uiMaterial.ImmersiveMaterial {
  return new uiMaterial.ImmersiveMaterial({
    style: uiMaterial.ImmersiveStyle.THIN,
    interactive: true
  });
}

export const GLASS_BLUR: BlurStyle = BlurStyle.COMPONENT_THICK;
export const GLASS_BLUR_THIN: BlurStyle = BlurStyle.COMPONENT_THIN;
export const SPRING: ICurve = curves.springMotion(0.5, 0.85);
export const SPRING_SOFT: ICurve = curves.responsiveSpringMotion(0.3, 0.8);
/** Every tappable surface dips to this scale on SPRING_SOFT; one value, one feel. */
export const PRESS_SCALE: number = 0.97;
/** 首页底纹层（渐变 + 点阵）的组件 id；透镜要抓「玻璃下面那层」时靠它定位。 */
export const BACKDROP_ID: string = 'orca_backdrop';

/** Deterministic grain: tiny translucent dots laid over the colour fields. */
const GRAIN: number[][] = [
  [40, 120, 2], [180, 60, 1], [320, 200, 2], [90, 360, 1], [260, 430, 2],
  [30, 560, 1], [390, 620, 2], [140, 720, 1], [280, 830, 2], [60, 900, 1],
  [350, 980, 2], [200, 1080, 1], [120, 1180, 2], [380, 1260, 1], [50, 1360, 2],
  [240, 1450, 1], [330, 1520, 2], [100, 1610, 1], [290, 1700, 2], [170, 1790, 1]
];

/**
 * Layered backdrop: three large colour fields, fine grain, and a slow parallax
 * tied to the active tab's scroll offset, so translucent surfaces have depth.
 */
@ComponentV2
export struct OrcaBackdrop {
  /** Negative when content scrolls down; the fields drift a fraction of it. */
  @Param parallax: number = 0;

  build() {
    Stack() {
      Column() {
        Circle({ width: 420, height: 420 })
          .fill('#7C9CFF')
          .opacity(0.40)
          .blur(80)
          .offset({ x: -130, y: -210 })
        Circle({ width: 340, height: 340 })
          .fill('#FF9CC8')
          .opacity(0.32)
          .blur(70)
          .offset({ x: 140, y: -60 })
        Circle({ width: 400, height: 400 })
          .fill('#6EE7D8')
          .opacity(0.30)
          .blur(80)
          .offset({ x: 50, y: 300 })
        Circle({ width: 220, height: 220 })
          .fill('#C4A2FF')
          .opacity(0.22)
          .blur(60)
          .offset({ x: -150, y: 640 })
        Circle({ width: 280, height: 280 })
          .fill('#FFD28A')
          .opacity(0.18)
          .blur(70)
          .offset({ x: 170, y: 760 })
        // Structure low on the screen: the tab bar blurs what sits behind it, and a
        // flat gradient blurs to a flat wash, so the glass needs shapes to pick up.
        Circle({ width: 320, height: 320 })
          .fill('#4C74D8')
          .opacity(0.34)
          .blur(80)
          .offset({ x: -140, y: 520 })
        Circle({ width: 280, height: 280 })
          .fill('#7FA8F2')
          .opacity(0.30)
          .blur(70)
          .offset({ x: 150, y: 540 })
      }
      .width('100%')
      .height('100%')
      .translate({ y: this.parallax * 0.06 })

      // Bottom sink: gives the floating tab bar a body to sit in instead of dead white glass.
      // Full-height gradient rather than a positioned 260vp block: Stack children have no
      // .align() positioner, so a fixed-height block just stacks at the top.
      Column()
        .width('100%')
        .height('100%')
        .linearGradient({
          angle: 160,
          colors: [[$r('app.color.backdrop_sink_clear'), 0.0],
            [$r('app.color.backdrop_sink_clear'), 0.55],
            [$r('app.color.backdrop_sink'), 0.82],
            [$r('app.color.backdrop_sink_deep'), 1.0]]
        })

      ForEach(GRAIN, (dot: number[]): void => {
        Circle({ width: dot[2] * 1.6, height: dot[2] * 1.6 })
          .fill('#FFFFFF')
          .opacity(0.05)
          .offset({ x: dot[0], y: dot[1] - this.parallax * 0.12 })
      }, (dot: number[], index: number): string => 'g' + index)
    }
    .width('100%')
    .height('100%')
    .clip(true)
  }
}