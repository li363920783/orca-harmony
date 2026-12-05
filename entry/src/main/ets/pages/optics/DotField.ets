/**
 * 磁力微点向量场：指针高斯衰减外推点阵，半径/颜色/透明度平滑逼近。
 * 用作配对页背景：未连接时整页只有一个输入框，点阵让空态有生命。
 */
import { common } from '@kit.AbilityKit';
import { colorOf, mixRgb, Rgb, rgbaOf } from '../../orca/ui/CanvasInk';

const GAP: number = 22;
const BASE_R: number = 2.0;
const SIGMA: number = 72;
const PUSH: number = 26;
const LERP: number = 0.16;
const FRAME_MS: number = 16;

class FieldDot {
  ox: number = 0;
  oy: number = 0;
  x: number = 0;
  y: number = 0;
  r: number = BASE_R;
  g: number = 0;
  /** 每个点自己的静态半径与透明度系数；等距等大就是网格纸。 */
  r0: number = BASE_R;
  a0: number = 1;
}

/** 位置 → 0..1 的确定性伪随机，同一格每次重建都拿到同一个值。 */
function hash(n: number): number {
  const v: number = Math.sin(n * 12.9898) * 43758.5453;
  return v - Math.floor(v);
}

@ComponentV2
export struct DotField {
  /** 点间距；铺满整页当面背景时拉大到 34，点的数量降到手机扛得住的量级。 */
  @Param gap: number = GAP;
  /** 刷新间隔；背景态用 33ms（30fps）就够，点本身在慢速插值。 */
  @Param frameMs: number = FRAME_MS;
  /** 外部滚动位置：整片点阵随滚动「呼吸」一下，而不是跟着像素平移。 */
  @Param drift: number = 0;
  /** 静态点的底色不透明度；整页当背景时由外层再乘一道 opacity，这里保持能看清。 */
  @Param alphaBase: number = 0.85;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  /** 点数据只在这里建一次，每帧原地插值，不重建数组。 */
  private dots: FieldDot[] = [];
  private cols: number = 0;
  private rows: number = 0;
  private widthPx: number = 0;
  private heightPx: number = 0;
  /** 建点阵时用的间距，换 gap 后要重建网格。 */
  private gapPx: number = GAP;
  private pointerX: number = -9999;
  private pointerY: number = -9999;
  private hasPointer: boolean = false;
  private timer: number = -1;
  private base: Rgb = new Rgb();
  private hot: Rgb = new Rgb();

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.base = colorOf(context, $r('app.color.muted'));
    this.hot = colorOf(context, $r('app.color.transitioning'));
  }

  aboutToDisappear(): void {
    this.stop();
  }

  private layout(): void {
    const w = this.ctx.width;
    const h = this.ctx.height;
    const gap = this.gap;
    if (w <= 0 || h <= 0) {
      return;
    }
    // gap / 尺寸任一变化都要重建点阵；只比尺寸会让换 gap 的页面沿用旧网格。
    if (Math.abs(w - this.widthPx) < 0.5 && Math.abs(h - this.heightPx) < 0.5
      && Math.abs(gap - this.gapPx) < 0.01 && this.dots.length > 0) {
      return;
    }
    this.widthPx = w;
    this.heightPx = h;
    this.gapPx = gap;
    this.cols = Math.floor(w / gap) + 1;
    this.rows = Math.floor(h / gap) + 1;
    const offsetX = (w - (this.cols - 1) * gap) / 2;
    const offsetY = (h - (this.rows - 1) * gap) / 2;
    this.dots = [];
    for (let j = 0; j < this.rows; j++) {
      for (let i = 0; i < this.cols; i++) {
        const dot = new FieldDot();
        const seed: number = i * 57 + j * 131;
        // 网格位置 ±1.5px、半径 1.0~2.6、透明度 0.35~1.0 各自抖开，点阵才不像方格纸。
        dot.ox = offsetX + i * gap + (hash(seed) - 0.5) * 3;
        dot.oy = offsetY + j * gap + (hash(seed + 7.31) - 0.5) * 3;
        dot.x = dot.ox;
        dot.y = dot.oy;
        dot.r0 = 1.0 + hash(seed + 13.7) * 1.6;
        dot.a0 = 0.35 + hash(seed + 29.3) * 0.65;
        dot.r = dot.r0;
        dot.g = 0;
        this.dots.push(dot);
      }
    }
  }

  private interp(a: number, b: number, g: number): number {
    return a + (b - a) * g;
  }

  private draw(): void {
    this.layout();
    const ctx = this.ctx;
    const w = ctx.width;
    const h = ctx.height;
    if (w <= 0 || h <= 0 || this.dots.length === 0) {
      return;
    }
    ctx.clearRect(0, 0, w, h);
    const twoSigma2 = 2 * SIGMA * SIGMA;
    // 滚动量归一成 -1..1：点阵跟着页面滚动起伏，但不做逐像素平移（那样只会看到一片糊）。
    const drag = Math.max(-1, Math.min(1, this.drift / 700));

    for (let k = 0; k < this.dots.length; k++) {
      const dot = this.dots[k];
      let targetX = dot.ox;
      let targetY = dot.oy;
      let targetG = 0;
      if (this.hasPointer) {
        const dx = dot.ox - this.pointerX;
        const dy = dot.oy - this.pointerY;
        const dist2 = dx * dx + dy * dy;
        targetG = Math.exp(-dist2 / twoSigma2);
        if (targetG > 0.002) {
          const dist = Math.sqrt(dist2);
          let ux = 0;
          let uy = 0;
          if (dist > 0.001) {
            ux = dx / dist;
            uy = dy / dist;
          }
          targetX = dot.ox + ux * targetG * PUSH;
          targetY = dot.oy + uy * targetG * PUSH;
        }
      }
      // 滚动波：越滚越亮的一层底噪，横向是 cos 波，读起来像背景在「呼吸」。
      if (drag !== 0) {
        const wave = 0.5 + 0.5 * Math.cos(dot.oy * 0.010 + drag * 3.2 + dot.ox * 0.004);
        targetG = Math.max(targetG, 0.16 * Math.abs(drag) * wave);
      }

      dot.x = this.interp(dot.x, targetX, LERP);
      dot.y = this.interp(dot.y, targetY, LERP);
      dot.g = this.interp(dot.g, targetG, LERP);

      const r = dot.r0 + dot.g * 2.4;
      const rgb = mixRgb(this.base, this.hot, dot.g);
      // 配对页底色是近白，点要 0.85 才看得见；铺满整页当面背景时降到 0.35，否则糊成噪声墙。
      ctx.fillStyle = rgbaOf(rgb, this.alphaBase * dot.a0 + dot.g * 0.15);
      ctx.beginPath();
      ctx.arc(dot.x, dot.y, r, 0, Math.PI * 2);
      ctx.fill();
    }
  }

  private start(): void {
    if (this.timer >= 0) {
      return;
    }
    this.timer = setInterval((): void => { this.draw(); }, this.frameMs);
    this.draw();
  }

  private stop(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private onTouchEvent(event: TouchEvent): void {
    const touch = event.touches[0];
    if (touch === undefined) {
      return;
    }
    if (event.type === TouchType.Down || event.type === TouchType.Move) {
      this.pointerX = touch.x;
      this.pointerY = touch.y;
      this.hasPointer = true;
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.hasPointer = false;
      this.pointerX = -9999;
      this.pointerY = -9999;
    }
  }

  build() {
    Column() {
      Canvas(this.ctx)
        .width('100%')
        .height('100%')
        .onReady((): void => {
          this.draw();
          this.start();
        })
        .onAreaChange((_old: Area, area: Area): void => {
          // 页面在 Scroll 里，Canvas 首次 onReady 可能拿不到尺寸；测量变化后补一次
          if (Number(area.width) > 0 && Number(area.height) > 0) {
            this.start();
          }
        })
        .onTouch((event: TouchEvent): void => { this.onTouchEvent(event); })
        .onHover((isHover: boolean, event: HoverEvent): void => {
          if (isHover && event.x !== undefined && event.y !== undefined) {
            this.pointerX = event.x;
            this.pointerY = event.y;
            this.hasPointer = true;
          } else if (!isHover) {
            this.hasPointer = false;
          }
        })
    }
    .width('100%')
    .height('100%')
    .onVisibleAreaChange([0.0, 0.2], (isVisible: boolean, ratio: number): void => {
      if (isVisible && ratio > 0) {
        this.start();
      } else {
        this.stop();
      }
    })
  }
}
