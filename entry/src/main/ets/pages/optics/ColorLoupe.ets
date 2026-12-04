/**
 * 7×7 光学取色放大镜（纯浮层）：盖在图片上，采样源 PixelMap 的一小块像素放大，中心色值可一键复制。
 * 直接读 PixelMap 而不是截屏：Canvas 的 getImageData 拿不到屏上像素，
 * componentSnapshot 的 region 参数在真机上返回的是一块纯色，靠不住。
 * 调用方负责把图片已解码的 PixelMap 传进来，并把本组件叠在与 Image 同尺寸的容器里。
 */
import { promptAction } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const GRID: number = 7;
const HALF: number = 3;
const LOUPE_SIZE: number = 132;
const THROTTLE_MS: number = 60;

@ComponentV2
export struct ColorLoupe {
  /** 源图已解码的 PixelMap；与下面 Image 用的必须是同一个对象。 */
  @Param pixelMap: image.PixelMap | undefined = undefined;

  private loupeCtx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));
  /** 49 个格子颜色，索引 j*7+i。 */
  private cells: string[] = [];
  private boxW: number = 0;
  private boxH: number = 0;
  private lastGrab: number = 0;

  @Local hex: string = '#------';
  @Local tipX: number = 0;
  @Local tipY: number = 0;
  @Local hasTip: boolean = false;

  aboutToAppear(): void {
    this.fill(GRID * GRID, '#EEEEEE');
  }

  private fill(count: number, color: string): void {
    this.cells = [];
    for (let i = 0; i < count; i++) {
      this.cells.push(color);
    }
  }

  /** ImageFit.Contain：等比缩到框内居中，左右或上下留白。触摸点要先减掉留白再换算到图像像素。 */
  private grabAt(vx: number, vy: number): void {
    const now = Date.now();
    if (now - this.lastGrab < THROTTLE_MS) {
      return;
    }
    this.lastGrab = now;
    const pm = this.pixelMap;
    if (pm === undefined || this.boxW <= 0 || this.boxH <= 0) {
      return;
    }
    const info: image.ImageInfo = pm.getImageInfoSync();
    const imgW = info.size.width;
    const imgH = info.size.height;
    if (imgW < GRID || imgH < GRID) {
      return;
    }
    const scale = Math.min(this.boxW / imgW, this.boxH / imgH);
    const offX = (this.boxW - imgW * scale) / 2;
    const offY = (this.boxH - imgH * scale) / 2;
    const imgX = (vx - offX) / scale;
    const imgY = (vy - offY) / scale;
    const left = clampInt(Math.round(imgX) - HALF, 0, imgW - GRID);
    const top = clampInt(Math.round(imgY) - HALF, 0, imgH - GRID);

    const area: image.PositionArea = {
      pixels: new ArrayBuffer(GRID * GRID * 4),
      offset: 0,
      stride: GRID * 4,
      region: { size: { width: GRID, height: GRID }, x: left, y: top }
    };
    try {
      // readPixels 固定输出 BGRA_8888，与源图格式无关
      pm.readPixelsSync(area);
      this.readCells(new Uint8Array(area.pixels), GRID * 4);
      this.drawLoupe();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'loupe read failed: %{public}s',
        err instanceof Error ? err.message : 'unknown');
    }
  }

  private readCells(bytes: Uint8Array, stride: number): void {
    for (let j = 0; j < GRID; j++) {
      for (let i = 0; i < GRID; i++) {
        const off = j * stride + i * 4;
        if (off + 3 >= bytes.length) {
          continue;
        }
        this.cells[j * GRID + i] = this.hexOf(bytes[off + 2], bytes[off + 1], bytes[off]);
      }
    }
    this.hex = this.cells[HALF * GRID + HALF];
  }

  private hexOf(r: number, g: number, b: number): string {
    return '#' + this.pad(r) + this.pad(g) + this.pad(b);
  }

  private pad(v: number): string {
    const s = v.toString(16).toUpperCase();
    return s.length < 2 ? '0' + s : s;
  }

  private drawLoupe(): void {
    const ctx = this.loupeCtx;
    const w = ctx.width;
    const h = ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    ctx.clearRect(0, 0, w, h);
    const size = Math.min(w, h);
    const cell = size / GRID;
    const originX = (w - size) / 2;
    const originY = (h - size) / 2;

    for (let j = 0; j < GRID; j++) {
      for (let i = 0; i < GRID; i++) {
        ctx.fillStyle = this.cells[j * GRID + i];
        ctx.fillRect(originX + i * cell, originY + j * cell, cell + 0.6, cell + 0.6);
      }
    }

    // 极细网格
    ctx.strokeStyle = 'rgba(255,255,255,0.42)';
    ctx.lineWidth = 1;
    for (let i = 1; i < GRID; i++) {
      ctx.beginPath();
      ctx.moveTo(originX + i * cell, originY);
      ctx.lineTo(originX + i * cell, originY + size);
      ctx.stroke();
      ctx.beginPath();
      ctx.moveTo(originX, originY + i * cell);
      ctx.lineTo(originX + size, originY + i * cell);
      ctx.stroke();
    }

    // 中心准星：外黑内白
    const cx = originX + size / 2;
    const cy = originY + size / 2;
    ctx.strokeStyle = 'rgba(0,0,0,0.85)';
    ctx.lineWidth = 2.4;
    ctx.beginPath();
    ctx.moveTo(cx, originY);
    ctx.lineTo(cx, originY + size);
    ctx.moveTo(originX, cy);
    ctx.lineTo(originX + size, cy);
    ctx.stroke();
    ctx.strokeStyle = 'rgba(255,255,255,0.95)';
    ctx.lineWidth = 1.1;
    ctx.beginPath();
    ctx.moveTo(cx, originY + 6);
    ctx.lineTo(cx, originY + size - 6);
    ctx.moveTo(originX + 6, cy);
    ctx.lineTo(originX + size - 6, cy);
    ctx.stroke();

    ctx.strokeStyle = 'rgba(0,0,0,0.55)';
    ctx.lineWidth = 3;
    ctx.beginPath();
    ctx.arc(cx, cy, cell * 0.52, 0, Math.PI * 2);
    ctx.stroke();
    ctx.strokeStyle = 'rgba(255,255,255,0.95)';
    ctx.lineWidth = 1.1;
    ctx.beginPath();
    ctx.arc(cx, cy, cell * 0.52, 0, Math.PI * 2);
    ctx.stroke();
  }

  private onTouchEvent(event: TouchEvent): void {
    const touch = event.touches[0];
    if (touch === undefined) {
      return;
    }
    if (event.type === TouchType.Down || event.type === TouchType.Move) {
      this.tipX = touch.x;
      this.tipY = touch.y;
      this.hasTip = true;
      this.grabAt(touch.x, touch.y);
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.grabAt(touch.x, touch.y);
    }
  }

  private async copyHex(): Promise<void> {
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.hex);
      await pasteboard.getSystemPasteboard().setData(data);
      promptAction.showToast({ message: this.hex + ' 已复制' });
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'copy hex failed: %{public}s',
        err instanceof Error ? err.message : 'unknown');
    }
  }

  /** 放大镜浮在手指上方，别被手指挡住；靠顶边时翻到下方。 */
  private loupeTop(): number {
    return this.tipY > LOUPE_SIZE + 72 ? -LOUPE_SIZE - 34 : 34;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.hasTip) {
        // 取色环：不吃触摸，只做视觉反馈
        Circle({ width: 26, height: 26 })
          .fill(Color.Transparent)
          .stroke('#FFFFFF')
          .strokeWidth(1.8)
          .offset({ x: this.tipX - 13, y: this.tipY - 13 })
          .hitTestBehavior(HitTestMode.None)
        Column({ space: 5 }) {
          Stack() {
            Canvas(this.loupeCtx)
              .width(LOUPE_SIZE)
              .height(LOUPE_SIZE)
              .onReady((): void => { this.drawLoupe(); })
          }
          .width(LOUPE_SIZE)
          .height(LOUPE_SIZE)
          .borderRadius(LOUPE_SIZE / 2)
          .clip(true)
          .border({ width: 3, color: '#FFFFFF' })
          .shadow({ radius: 18, color: 'rgba(20,20,40,0.35)', offsetY: 6 })
          Text(this.hex)
            .fontSize(14)
            .fontFamily('monospace')
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(9)
            .backgroundColor('rgba(10,10,11,0.78)')
            .onClick((): void => { this.copyHex(); })
        }
        .offset({ x: this.tipX - LOUPE_SIZE / 2, y: this.tipY + this.loupeTop() })
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_old: Area, area: Area): void => {
      this.boxW = Number(area.width);
      this.boxH = Number(area.height);
    })
    .onTouch((event: TouchEvent): void => { this.onTouchEvent(event); })
  }
}

function clampInt(v: number, lo: number, hi: number): number {
  if (v < lo) {
    return lo;
  }
  if (v > hi) {
    return hi;
  }
  return v;
}
