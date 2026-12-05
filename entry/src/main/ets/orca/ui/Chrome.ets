import { uiMaterial } from '@kit.ArkUI';
import { curves } from '@kit.ArkUI';

/**
 * ponytail: 真机 HUAWEI Mate 90 Pro Max / HarmonyOS 7.0.0.115 实测日志里 23 条
 * `W C03900/Ace: Material inactive: out of scope. Use component in navigation title bar or Tabbar.`
 * —— systemMaterial 在这台机上只对「导航标题栏」和「Tabbar」生效，卡片/输入条/header/sheet/胶囊
 * 全部空转成死代码。所以这里直接返回 undefined（`.systemMaterial(undefined)` 合法），只留
 * backgroundBlurStyle 干活。签名和 175 个调用点都保留不动。
 * 升级路径：等系统放宽 scope 后，把下面两个函数体换回 `new uiMaterial.ImmersiveMaterial({...})`
 * 并把返回类型改回 `uiMaterial.ImmersiveMaterial`，只动这两处。
 */
export function glassSurface(): uiMaterial.ImmersiveMaterial | undefined {
  return undefined;
}

export function glassThin(): uiMaterial.ImmersiveMaterial | undefined {
  return undefined;
}

export const GLASS_BLUR: BlurStyle = BlurStyle.COMPONENT_THICK;
export const GLASS_BLUR_THIN: BlurStyle = BlurStyle.COMPONENT_THIN;
export const SPRING: ICurve = curves.springMotion(0.5, 0.85);
export const SPRING_SOFT: ICurve = curves.responsiveSpringMotion(0.3, 0.8);
/** Every tappable surface dips to this scale on SPRING_SOFT; one value, one feel. */
export const PRESS_SCALE: number = 0.97;
/** 首页底纹层（渐变 + 点阵）的组件 id；透镜要抓「玻璃下面那层」时靠它定位。 */
export const BACKDROP_ID: string = 'orca_backdrop';
/** 聊天页底纹的组件 id：输入条、会话 tab 胶囊的透镜都抓它当「玻璃下面那层」。 */
export const CHAT_BACKDROP_ID: string = 'orca_chat_backdrop';
/** 文件页底纹的组件 id：排序胶囊的长虹压纹抓它。 */
export const FILES_BACKDROP_ID: string = 'orca_files_backdrop';

/** One colour halo: rgb triple, peak alpha, centre as a fraction of the canvas, radius vp. */
class Halo {
  rgb: string = '';
  alpha: number = 0;
  fx: number = 0;
  fy: number = 0;
  r: number = 0;

  constructor(rgb: string, alpha: number, fx: number, fy: number, r: number) {
    this.rgb = rgb;
    this.alpha = alpha;
    this.fx = fx;
    this.fy = fy;
    this.r = r;
  }
}

function halo(rgb: string, alpha: number, fx: number, fy: number, r: number): Halo {
  return new Halo(rgb, alpha, fx, fy, r);
}

/**
 * The colour fields. Drawn as radial gradients on one canvas: `Circle().blur()` is a local
 * filter, so every blurred circle was clipped at its own (offset) bounding box and showed a
 * hard edge. A canvas has no such box, so the halos fade into each other with no seam.
 */
const HALOS: Halo[] = [
  halo('124,156,255', 0.40, 0.16, 0.08, 320),
  halo('255,156,200', 0.32, 0.84, 0.16, 280),
  halo('110,231,216', 0.30, 0.62, 0.42, 300),
  halo('196,162,255', 0.22, 0.14, 0.66, 240),
  halo('255,210,138', 0.18, 0.88, 0.76, 230),
  halo('76,116,216', 0.34, 0.18, 0.86, 270),
  halo('127,168,242', 0.30, 0.82, 0.90, 250)
];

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

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;

  @Monitor('parallax') onParallax(): void {
    this.draw();
  }

  /** Whole backdrop in one pass: every halo is a radial gradient that reaches zero alpha. */
  private draw(): void {
    if (!this.ready) {
      return;
    }
    const ctx = this.ctx;
    const w: number = ctx.width;
    const h: number = ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    ctx.clearRect(0, 0, w, h);
    const shift: number = this.parallax * 0.06;
    for (let i = 0; i < HALOS.length; i++) {
      const b: Halo = HALOS[i];
      const cx: number = b.fx * w;
      const cy: number = b.fy * h + shift;
      const grad = ctx.createRadialGradient(cx, cy, 0, cx, cy, b.r);
      grad.addColorStop(0, 'rgba(' + b.rgb + ',' + b.alpha + ')');
      grad.addColorStop(0.5, 'rgba(' + b.rgb + ',' + (b.alpha * 0.55) + ')');
      grad.addColorStop(1, 'rgba(' + b.rgb + ',0)');
      ctx.fillStyle = grad;
      ctx.fillRect(0, 0, w, h);
    }
  }

  build() {
    Stack() {
      Canvas(this.ctx)
        .width('100%')
        .height('100%')
        .onReady((): void => {
          this.ready = true;
          this.draw();
        })
        .onAreaChange((_old: Area, area: Area): void => {
          if (Number(area.width) > 0 && Number(area.height) > 0) {
            this.draw();
          }
        })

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