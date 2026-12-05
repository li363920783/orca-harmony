/**
 * 真折射玻璃：把玻璃下面那层内容抓成 PixelMap，按边缘 SDF 把 UV 往外推，红/绿/蓝三通道
 * 分别乘 1.12 / 1.00 / 0.88 裂出色散彩边，再补内、外两道 Fresnel 亮边和底色。
 * 抓图只在 refreshKey 变化（内容变了 / 滚动停了）时做一次，不逐帧调 getSync。
 */
import { componentSnapshot, componentUtils } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
/** 抓图和逐像素处理都走半分辨率，像素量和带宽各减一半。 */
const SNAP_SCALE: number = 0.5;
/** 三通道各自推挤系数：红多推、蓝少推，边缘裂出彩边。 */
const DISP_R: number = 1.12; const DISP_G: number = 1.00; const DISP_B: number = 0.88;
/** 边缘最大 UV 推挤量（抓图后的像素）与渐变带占半径的比例。 */
const PUSH_MAX: number = 30; const BAND: number = 0.55;
/** 长虹压纹：竖条周期 vp、横移幅度 vp、竖向软糊错位、每条纹切片数。 */
const REED_PERIOD: number = 22; const REED_SHIFT: number = 2.4; const REED_BLUR: number = 0.8;

/** 圆角矩形（正方形时就是圆）的有符号距离，负数在内部。取样点夹在图内并返回字节偏移。 */
function sdRound(x: number, y: number, hw: number, hh: number, r: number): number {
  const qx = Math.abs(x) - (hw - r);
  const qy = Math.abs(y) - (hh - r);
  return Math.sqrt(Math.max(qx, 0) ** 2 + Math.max(qy, 0) ** 2) + Math.min(Math.max(qx, qy), 0) - r;
}

/** 取样坐标夹在图内，返回 BGRA 字节偏移。 */
function sampleIndex(sx: number, sy: number, w: number, h: number): number {
  const x = Math.min(w - 1, Math.max(0, Math.floor(sx)));
  return (Math.min(h - 1, Math.max(0, Math.floor(sy))) * w + x) * 4;
}

@ComponentV2
export struct LensGlass {
  /** 玻璃下面那层内容的组件 id；按它在窗口里的位置取这块区域。 */
  @Param srcId: string = '';
  /** 透镜圆角半径 vp；容器是正方形时就是一颗圆片。 */
  @Param radius: number = 28;
  /** 'lens' 透镜 / 'reed' 长虹压纹。 */
  @Param mode: string = 'lens';
  /** 变了才重新抓图；父组件在内容变化或滚动结束时 +1。底色叠在折射结果之上。 */
  @Param refreshKey: number = 0;
  @Param tint: string = '#00FFFFFF';

  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  /** 透镜自己的宽度 vp，画边线时把 vp 换算成 canvas 单位。 */
  private boxW: number = 0;
  private placed: boolean = false; private retryTimer: number = -1; private tries: number = 0;
  /** 上一轮的抓图和成品；换图前先释放，别让 native 内存一路涨。 */
  private grabbed: image.PixelMap | undefined = undefined;
  private drawn: image.PixelMap | undefined = undefined;
  @Monitor('refreshKey') onRefreshKey(): void { this.deferRefresh(); }

  aboutToDisappear(): void {
    if (this.retryTimer >= 0) { clearTimeout(this.retryTimer); this.retryTimer = -1; }
    if (this.grabbed !== undefined) { this.grabbed.release().catch((): void => {}); }
    if (this.drawn !== undefined) { this.drawn.release().catch((): void => {}); }
    this.grabbed = undefined; this.drawn = undefined;
  }

  /** 滚动会让位置连续变化，攒到停下来再抓一次；也避开渲染线程未结束时 getSync 超时。 */
  private deferRefresh(): void {
    if (this.retryTimer >= 0) { clearTimeout(this.retryTimer); }
    this.retryTimer = setTimeout((): void => { this.retryTimer = -1; this.refresh(); }, 140);
  }

  /** 玻璃自己的组件 id，靠 srcId 派生保证同页唯一。 */
  private lensId(): string { return this.srcId + '_lens'; }

  /** 抓源图、算折射、画亮边，一条龙走完。 */
  private refresh(): void {
    if (!this.placed || this.srcId.length === 0) { return; }
    const px: number = this.getUIContext().vp2px(1);
    let src: componentUtils.ComponentInfo;
    let self: componentUtils.ComponentInfo;
    // 两个矩形都从 getRectangleById 取，保证在同一个坐标系里，滚动偏移自动抵消。
    try {
      src = componentUtils.getRectangleById(this.srcId);
      self = componentUtils.getRectangleById(this.lensId());
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'lens source missing: %{public}s', this.srcId);
      return;
    }
    // 换成源组件自己的坐标系，截不到的部分裁掉。
    const left: number = Math.floor(self.windowOffset.x - src.windowOffset.x);
    const top: number = Math.floor(self.windowOffset.y - src.windowOffset.y);
    // 圆片正好内切在抓图框里，贴边的 UV 往外推会直接推到图外被夹住、看不出折射。
    // 所以四周各多抓一个最大推挤量，边缘才有真实内容可拉。
    const pad: number = Math.ceil(PUSH_MAX * DISP_R / SNAP_SCALE);
    const boxLeft: number = Math.max(0, left - pad);
    const boxTop: number = Math.max(0, top - pad);
    const region: componentSnapshot.SnapshotRegion = {
      left: boxLeft,
      top: boxTop,
      right: Math.min(src.size.width, Math.ceil(left + self.size.width + pad)),
      bottom: Math.min(src.size.height, Math.ceil(top + self.size.height + pad))
    };
    if (region.right <= region.left || region.bottom <= region.top) { return; }
    let pm: image.PixelMap;
    try {
      pm = componentSnapshot.getSync(this.srcId, {
        region: region, scale: SNAP_SCALE, waitUntilRenderFinished: true
      });
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'lens snapshot failed: %{public}s %{public}s', this.srcId, (err as Error).message);
      // 渲染线程还没就绪时 getSync 会超时，退避重试两次。
      if (this.tries < 2) { this.tries++; this.deferRefresh(); }
      return;
    }
    this.tries = 0;
    if (this.grabbed !== undefined) { this.grabbed.release().catch((): void => {}); }
    this.grabbed = pm;
    const info = pm.getImageInfoSync();
    const w: number = info.size.width; const h: number = info.size.height;
    if (w <= 0 || h <= 0) { return; }
    this.ctx.clearRect(0, 0, this.ctx.width, this.ctx.height);
    // 抓图多了四周的 padding，按圆片自己在图里的位置裁出来画。
    const ox: number = Math.round((left - boxLeft) * SNAP_SCALE);
    const oy: number = Math.round((top - boxTop) * SNAP_SCALE);
    const lw: number = Math.max(1, Math.min(w - ox, Math.round(self.size.width * SNAP_SCALE)));
    const lh: number = Math.max(1, Math.min(h - oy, Math.round(self.size.height * SNAP_SCALE)));
    if (this.mode === 'reed') { this.drawReed(pm, w, h, px, ox, oy, lw, lh); } else { this.drawLens(pm, w, h, px, ox, oy, lw, lh); }
    this.drawEdges(px);
  }

  /** 透镜版：逐像素把边缘的 UV 往外推，三通道各偏一档做出色散。 */
  private drawLens(pm: image.PixelMap, w: number, h: number, px: number,
                   ox: number, oy: number, lw: number, lh: number): void {
    const out = new ArrayBuffer(lw * lh * 4); const outBuf = new Uint8Array(out);
    const cx: number = lw / 2; const cy: number = lh / 2; const hw: number = cx; const hh: number = cy;
    const r: number = Math.min(this.radius * px * SNAP_SCALE, Math.min(hw, hh));
    const band: number = Math.max(2, r * BAND);
    const inBuf = this.readBgra(pm, w, h);
    for (let y = 0; y < lh; y++) {
      for (let x = 0; x < lw; x++) {
        const o: number = (y * lw + x) * 4;
        const dx: number = x + 0.5 - cx;
        const dy: number = y + 0.5 - cy;
        const d: number = sdRound(dx, dy, hw, hh, r);
        if (d > 0) {
          outBuf[o + 3] = 0;
          continue;
        }
        // 越贴边推得越狠，中间不动；外法线由「投到内框上的差向量」得到。
        const t: number = Math.max(0, Math.min(1, 1 + d / band));
        let nx: number = dx - Math.max(-(hw - r), Math.min(hw - r, dx));
        let ny: number = dy - Math.max(-(hh - r), Math.min(hh - r, dy));
        const len: number = Math.sqrt(nx * nx + ny * ny);
        if (len > 0.001) { nx /= len; ny /= len; } else { nx = 0; ny = 0; }
        const push: number = PUSH_MAX * t;
        const ir: number = sampleIndex(ox + x + nx * push * DISP_R, oy + y + ny * push * DISP_R, w, h);
        const ig: number = sampleIndex(ox + x + nx * push * DISP_G, oy + y + ny * push * DISP_G, w, h);
        const ib: number = sampleIndex(ox + x + nx * push * DISP_B, oy + y + ny * push * DISP_B, w, h);
        // 源和目标都是 BGRA 字节序：b,g,r,a。
        outBuf[o] = inBuf[ib]; outBuf[o + 1] = inBuf[ig + 1];
        outBuf[o + 2] = inBuf[ir + 2]; outBuf[o + 3] = inBuf[ig + 3];
      }
    }
    const outPm: image.PixelMap = this.toPixelMap(out, lw, lh);
    if (this.drawn !== undefined) { this.drawn.release().catch((): void => {}); }
    this.drawn = outPm;
    this.ctx.drawImage(outPm, 0, 0, this.ctx.width, this.ctx.height);
  }

  /** 逐像素处理的结果都是 BGRA，交回 canvas 前转成 RGBA。 */
  private toPixelMap(buf: ArrayBuffer, w: number, h: number): image.PixelMap {
    return image.createPixelMapFromPixelsSync(buf, {
      size: { width: w, height: h },
      srcPixelFormat: image.PixelMapFormat.BGRA_8888,
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: false
    });
  }

  private readBgra(pm: image.PixelMap, w: number, h: number): Uint8Array {
    const raw = new ArrayBuffer(w * h * 4);
    pm.readPixelsToAreaSync({ pixels: raw, offset: 0, stride: w * 4, region: { size: { width: w, height: h }, x: 0, y: 0 } });
    return new Uint8Array(raw);
  }

  /** 长虹压纹版：按 22vp 周期把内容横向推成余弦，叠竖向软糊，再补脊线微高光。 */
  private drawReed(pm: image.PixelMap, w: number, h: number, px: number,
                   ox: number, oy: number, lw: number, lh: number): void {
    const period: number = Math.max(4, REED_PERIOD * px * SNAP_SCALE);
    const amp: number = REED_SHIFT * px * SNAP_SCALE;
    const blur: number = Math.max(1, Math.round(REED_BLUR * px * SNAP_SCALE));
    const inBuf = this.readBgra(pm, w, h);
    const out = new ArrayBuffer(lw * lh * 4);
    const outBuf = new Uint8Array(out);
    for (let y = 0; y < lh; y++) {
      for (let x = 0; x < lw; x++) {
        const o: number = (y * lw + x) * 4;
        // 每条纹把内容横移一个余弦量；上下各采一次平均做竖向软糊，棱线两侧不留硬边。
        const sx: number = ox + x + Math.cos(x / period * Math.PI * 2) * amp;
        const a: number = sampleIndex(sx, oy + y, w, h);
        const b: number = sampleIndex(sx, oy + y + blur, w, h);
        const c: number = sampleIndex(sx, oy + y - blur, w, h);
        for (let k = 0; k < 3; k++) { outBuf[o + k] = (inBuf[a + k] * 2 + inBuf[b + k] + inBuf[c + k]) >> 2; }
        outBuf[o + 3] = inBuf[a + 3];
      }
    }
    const outPm: image.PixelMap = this.toPixelMap(out, lw, lh);
    if (this.drawn !== undefined) { this.drawn.release().catch((): void => {}); }
    this.drawn = outPm;
    const ctx = this.ctx;
    const cw: number = ctx.width; const ch: number = ctx.height;
    ctx.drawImage(outPm, 0, 0, cw, ch);
    // 脊线微高光：每个波峰压一道极淡的白线。
    ctx.fillStyle = 'rgba(255,255,255,0.16)';
    for (let i = 0; i * REED_PERIOD < cw; i++) { ctx.fillRect(i * REED_PERIOD, 0, 1, ch); }
  }

  /** 双向 Fresnel 亮边：贴着形状内外各一道，靠近光源的一侧更亮。 */
  private drawEdges(px: number): void {
    const ctx = this.ctx;
    const cw: number = ctx.width; const ch: number = ctx.height;
    const unit: number = cw / Math.max(1, this.boxW);
    const r: number = Math.min(this.radius * unit, Math.min(cw, ch) / 2);
    const grad = ctx.createLinearGradient(0, 0, cw, ch);
    grad.addColorStop(0, 'rgba(255,255,255,0.72)');
    grad.addColorStop(0.45, 'rgba(255,255,255,0.16)');
    grad.addColorStop(1, 'rgba(255,255,255,0.05)');
    ctx.lineWidth = Math.max(1, unit * 1.1); ctx.strokeStyle = grad;
    ctx.beginPath(); ctx.roundRect(0.6, 0.6, cw - 1.2, ch - 1.2, r); ctx.stroke();
    ctx.lineWidth = Math.max(1, unit); ctx.strokeStyle = 'rgba(255,255,255,0.16)';
    ctx.beginPath(); ctx.roundRect(-0.4, -0.4, cw + 0.8, ch + 0.8, r + 0.4); ctx.stroke();
    if (this.tint.length > 0) {
      ctx.fillStyle = this.tint; ctx.beginPath(); ctx.roundRect(0, 0, cw, ch, r); ctx.fill();
    }
  }

  build() {
    Canvas(this.ctx)
      .id(this.lensId())
      .width('100%')
      .height('100%')
      .onReady((): void => { this.deferRefresh(); })
      .onAreaChange((_old: Area, area: Area): void => {
        this.boxW = Number(area.width);
        this.placed = true;
        this.tries = 0;
        this.deferRefresh();
      })
  }
}
