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
}

@ComponentV2
export struct DotField {
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  /** 点数据只在这里建一次，每帧原地插值，不重建数组。 */
  private dots: FieldDot[] = [];
  private cols: number = 0;
  private rows: number = 0;
  private widthPx: number = 0;
  private heightPx: number = 0;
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
    if (w <= 0 || h <= 0) {
      return;
    }
    if (Math.abs(w - this.widthPx) < 0.5 && Math.abs(h - this.heightPx) < 0.5 && this.dots.length > 0) {
      return;
    }
    this.widthPx = w;
    this.heightPx = h;
    this.cols = Math.floor(w / GAP) + 1;
    this.rows = Math.floor(h / GAP) + 1;
    const offsetX = (w - (this.cols - 1) * GAP) / 2;
    const offsetY = (h - (this.rows - 1) * GAP) / 2;
    this.dots = [];
    for (let j = 0; j < this.rows; j++) {
      for (let i = 0; i < this.cols; i++) {
        const dot = new FieldDot();
        dot.ox = offsetX + i * GAP;
        dot.oy = offsetY + j * GAP;
        dot.x = dot.ox;
        dot.y = dot.oy;
        dot.r = BASE_R;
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

      dot.x = this.interp(dot.x, targetX, LERP);
      dot.y = this.interp(dot.y, targetY, LERP);
      dot.g = this.interp(dot.g, targetG, LERP);

      const r = BASE_R + dot.g * 2.4;
      const rgb = mixRgb(this.base, this.hot, dot.g);
      // 配对页底色是近白，0.55 透明度的暖灰点几乎看不见；底色重一些，指针附近才提亮
      ctx.fillStyle = rgbaOf(rgb, 0.85 + dot.g * 0.15);
      ctx.beginPath();
      ctx.arc(dot.x, dot.y, r, 0, Math.PI * 2);
      ctx.fill();
    }
  }

  private start(): void {
    if (this.timer >= 0) {
      return;
    }
    this.timer = setInterval((): void => { this.draw(); }, FRAME_MS);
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
