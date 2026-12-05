/**
 * 光学与场：三件原生实现的集中验收页。
 * 贝塞尔节点图 / 7×7 取色放大镜 / 磁力微点场，各自独立成卡，页面可滚动。
 * 放大镜的源图在这里现场生成 PixelMap，不依赖任何文件，保证 Hex 是真读出来的。
 */
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BotPageHeader, BOT_CARD_RADIUS } from '../bots/BotPageHeader';
import { GLASS_BLUR_THIN, glassThin } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { AppearancePrefs, appearanceStore, scaled } from '../AppearancePrefs';
import { BezierNodeGraph, GraphEdgeSpec, GraphNodeSpec } from './BezierNodeGraph';
import { ColorLoupe } from './ColorLoupe';
import { DotField } from './DotField';
import { LensGlass } from '../../orca/ui/LensGlass';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
/** 取色源图尺寸；小一点读得快，7×7 窗口也够看出色块边界。 */
const SRC_W: number = 180;
const SRC_H: number = 130;
const LOUPE_BOX_H: number = 320;
const FIELD_H: number = 260;
/** 斜纹图放大铺满整行，自己一套尺寸，别再拿 180px 的取色源硬拉。 */
const REED_W: number = 720;
const REED_H: number = 520;
/** 透镜验收用的两层源图 id：一层给圆片透镜，一层给长虹压纹。 */
const LENS_SRC: string = 'optics_lens_src';
const REED_SRC: string = 'optics_reed_src';

function node(id: string, label: string, color: string, radius: number, focus: boolean): GraphNodeSpec {
  const spec = new GraphNodeSpec();
  spec.id = id;
  spec.label = label;
  spec.color = color;
  spec.radius = radius;
  spec.focus = focus;
  return spec;
}

function edge(from: string, to: string): GraphEdgeSpec {
  const spec = new GraphEdgeSpec();
  spec.from = from;
  spec.to = to;
  return spec;
}

@ComponentV2
export struct OpticsLabPage {
  @Event onBack: () => void = (): void => {};

  @Local prefs: AppearancePrefs = appearanceStore();
  @Local insets: WindowInsets = windowInsets();
  /** 滚动停下后 +1，让玻璃重抓一次；否则截图里那块是滚动中途抓的旧内容。 */
  @Local lensKey: number = 0;
  private lensTimer: number = -1;
  @Local source: image.PixelMap | undefined = undefined;
  /** 长虹压纹专用的斜纹测试图：横移会把斜纹推成波浪，平涂色块看不出来。 */
  @Local reedSource: image.PixelMap | undefined = undefined;

  aboutToAppear(): void {
    this.buildSource();
    this.buildReedSource();
  }

  aboutToDisappear(): void {
    if (this.lensTimer >= 0) { clearTimeout(this.lensTimer); this.lensTimer = -1; }
    const pm = this.source;
    this.source = undefined;
    const rp = this.reedSource;
    this.reedSource = undefined;
    if (rp !== undefined) {
      rp.release().catch((err: Error): void => {
        hilog.warn(DOMAIN, TAG, 'reed source release failed: %{public}s', err.message);
      });
    }
    if (pm !== undefined) {
      pm.release().catch((err: Error): void => {
        hilog.warn(DOMAIN, TAG, 'loupe source release failed: %{public}s', err.message);
      });
    }
  }

  /** 现场画一张色块图：2×2 饱和色块 + 下方灰阶，读出来的 Hex 一眼能对上位置。 */
  private buildSource(): void {
    const buf = new ArrayBuffer(SRC_W * SRC_H * 4);
    const px = new Uint8Array(buf);
    const blocks: number[][] = [
      [232, 76, 76], [246, 168, 48], [58, 176, 120], [70, 120, 226]
    ];
    for (let y = 0; y < SRC_H; y++) {
      for (let x = 0; x < SRC_W; x++) {
        const off = (y * SRC_W + x) * 4;
        let r = 0;
        let g = 0;
        let b = 0;
        if (y < SRC_H * 0.62) {
          const col = x < SRC_W / 2 ? 0 : 1;
          const row = y < SRC_H * 0.31 ? 0 : 1;
          const pick = blocks[row * 2 + col];
          r = pick[0];
          g = pick[1];
          b = pick[2];
        } else {
          // 灰阶：指针横扫过去 Hex 连续变化，能证明是实时读的
          const t = x / SRC_W;
          r = Math.round(24 + t * 216);
          g = r;
          b = r;
        }
        // createPixelMap 默认把入参当 BGRA_8888，所以按 b,g,r,a 顺序落字节
        px[off] = b;
        px[off + 1] = g;
        px[off + 2] = r;
        px[off + 3] = 255;
      }
    }
    const options: image.InitializationOptions = {
      size: { width: SRC_W, height: SRC_H },
      srcPixelFormat: image.PixelMapFormat.BGRA_8888,
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: false
    };
    image.createPixelMap(buf, options)
      .then((pm: image.PixelMap): void => { this.source = pm; })
      .catch((err: Error): void => {
        hilog.warn(DOMAIN, TAG, 'loupe source create failed: %{public}s', err.message);
      });
  }

  /** 斜纹测试图：45° 粗条纹，任何横向位移都会立刻显形，屏摄能直接量出余弦。 */
  private buildReedSource(): void {
    const buf = new ArrayBuffer(REED_W * REED_H * 4);
    const px = new Uint8Array(buf);
    for (let y = 0; y < REED_H; y++) {
      for (let x = 0; x < REED_W; x++) {
        const off = (y * REED_W + x) * 4;
        // 条宽 12px、方向 45°；深浅两色交替，边界是硬边。
        const band: boolean = Math.floor((x + y) / 12) % 2 === 0;
        px[off] = band ? 226 : 40;
        px[off + 1] = band ? 120 : 60;
        px[off + 2] = band ? 70 : 180;
        px[off + 3] = 255;
      }
    }
    image.createPixelMap(buf, {
      size: { width: REED_W, height: REED_H },
      srcPixelFormat: image.PixelMapFormat.BGRA_8888,
      pixelFormat: image.PixelMapFormat.RGBA_8888,
      editable: false
    })
      .then((pm: image.PixelMap): void => { this.reedSource = pm; })
      .catch((err: Error): void => {
        hilog.warn(DOMAIN, TAG, 'reed source create failed: %{public}s', err.message);
      });
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private fs(base: number): number {
    return scaled(base, this.prefs.fontScale);
  }

  private graphNodes(): GraphNodeSpec[] {
    return [
      node('a', '桌面端', '#7C9CFF', 20, false),
      node('b', '配对', '#F0A63C', 18, false),
      node('c', '会话', '#39A887', 26, true),
      node('d', '工作区', '#7C9CFF', 18, false),
      node('e', 'MCP', '#B07CE8', 18, false)
    ];
  }

  private graphEdges(): GraphEdgeSpec[] {
    return [
      edge('a', 'b'), edge('b', 'c'), edge('c', 'd'), edge('c', 'e'),
      edge('a', 'd'), edge('b', 'e')
    ];
  }

  @Builder
  cardTitle(title: string, hint: string) {
    Column({ space: 2 }) {
      Text(title)
        .fontSize(this.fs(14))
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .width('100%')
      Text(hint)
        .fontSize(this.fs(10))
        .fontColor($r('app.color.faint'))
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 4, right: 4, bottom: 8 })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '光学与场',
        topInset: this.topInset(),
        onBack: this.onBack
      })

      Scroll() {
        Column({ space: 14 }) {
          Column({ space: 0 }) {
            this.cardTitle('弹性节点贝塞尔线', '按住节点拖动，切线始终水平；光点沿曲线匀速流动')
            BezierNodeGraph({
              nodes: this.graphNodes(),
              edges: this.graphEdges(),
              graphHeight: 220
            })
              .width('100%')
          }
          .width('100%')
          .padding(14)
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .systemMaterial(glassThin())
          .border({ width: 1, color: $r('app.color.card_border') })

          Column({ space: 0 }) {
            this.cardTitle('7×7 光学取色放大镜', '手指按住色块拖动，放大镜跟着走；点 Hex 复制')
            Stack() {
              if (this.source !== undefined) {
                Image(this.source)
                  .objectFit(ImageFit.Contain)
                  .width('100%')
                  .height('100%')
                  .borderRadius(16)
                ColorLoupe({ pixelMap: this.source })
                  .width('100%')
                  .height('100%')
              } else {
                Text('源图生成中…')
                  .fontSize(this.fs(12))
                  .fontColor($r('app.color.faint'))
              }
            }
            .width('100%')
            .height(LOUPE_BOX_H)
            .borderRadius(16)
            .clip(true)
          }
          .width('100%')
          .padding(14)
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .systemMaterial(glassThin())
          .border({ width: 1, color: $r('app.color.card_border') })

          Column({ space: 0 }) {
            this.cardTitle('真折射玻璃', '圆片把底下的色块往外推，红绿蓝各偏一档，边缘裂出彩边；下面一条是 22vp 周期的长虹压纹')
            if (this.source !== undefined) {
              Column({ space: 8 }) {
                Stack() {
                  // 斜纹底图比平涂色块更能看出边缘被推开：斜线在圆边处会明显弯折并裂出彩边。
                  Image(this.reedSource !== undefined ? this.reedSource : this.source)
                    .objectFit(ImageFit.Cover)
                    .width('100%')
                    .height(200)
                    .id(LENS_SRC)
                  LensGlass({ srcId: LENS_SRC, radius: 66, mode: 'lens', refreshKey: this.lensKey })
                    .width(132)
                    .height(132)
                }
                .width('100%')
                .height(200)
                .borderRadius(14)
                .clip(true)

                Stack() {
                  Image(this.reedSource !== undefined ? this.reedSource : this.source)
                    .objectFit(ImageFit.Cover)
                    .width('100%')
                    .height(64)
                    .id(REED_SRC)
                  LensGlass({ srcId: REED_SRC, radius: 10, mode: 'reed', refreshKey: this.lensKey })
                    .width('100%')
                    .height('100%')
                }
                .width('100%')
                .height(64)
                .borderRadius(14)
                .clip(true)
              }
              .width('100%')
            } else {
              Text('源图生成中…')
                .fontSize(this.fs(12))
                .fontColor($r('app.color.faint'))
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .systemMaterial(glassThin())
          .border({ width: 1, color: $r('app.color.card_border') })

          Column({ space: 0 }) {
            this.cardTitle('磁力微点向量场', '按住屏幕拖动，点阵按高斯衰减沿径向外推并放大提亮')
            DotField()
              .width('100%')
              .height(FIELD_H)
              .hitTestBehavior(HitTestMode.Transparent)
          }
          .width('100%')
          .padding(14)
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .systemMaterial(glassThin())
          .border({ width: 1, color: $r('app.color.card_border') })
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 40 })
      }
      .align(Alignment.Top)
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .onScroll(() => {
        if (this.lensTimer >= 0) { clearTimeout(this.lensTimer); }
        this.lensTimer = setTimeout(() => { this.lensTimer = -1; this.lensKey += 1; }, 200);
      })
    }
    .width('100%')
    .height('100%')
  }
}
