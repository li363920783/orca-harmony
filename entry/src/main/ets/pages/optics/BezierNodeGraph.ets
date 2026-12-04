/**
 * 弹性节点贝塞尔线：按节点/连线数据自动分层布局，节点可拖动，控制柄锁定水平，信号光点沿曲线流动。
 * 用于工作区的 fork 拓扑：父工作区 → 当前工作区 → 子工作区。
 */
import { common } from '@kit.AbilityKit';
import { colorOf, Rgb, rgbaOf } from '../../orca/ui/CanvasInk';

const FLOW_PERIOD: number = 2000;
const BREATH_PERIOD: number = 1800;
const FRAME_MS: number = 16;
const HANDLE_MIN: number = 24;
const HANDLE_MAX: number = 120;
const LABEL_MAX: number = 14;
/** 单列最多节点数，超过就折成并排子列。 */
const MAX_ROWS: number = 4;
/** 子列之间的横向间距（占画布宽度的比例）。 */
const SUBCOL_SPAN: number = 0.13;

export class GraphNodeSpec {
  id: string = '';
  label: string = '';
  color: string = '#7C9CFF';
  radius: number = 24;
  /** 当前对象：纵向居中、画得更重，一眼看出图是以它为中心的。 */
  focus: boolean = false;
}

export class GraphEdgeSpec {
  from: string = '';
  to: string = '';
}

class GraphNode {
  id: string = '';
  label: string = '';
  color: string = '#7C9CFF';
  r: number = 24;
  fx: number = 0.5;
  fy: number = 0.5;
  /** 拖动过的节点不再被自动布局覆盖。 */
  pinned: boolean = false;
  focus: boolean = false;
}

class GraphEdge {
  a: number = 0;
  b: number = 0;
}

/** 两个控制柄的水平偏移，正负都夹到 [24,120]，保证两端切线永远水平。 */
function handleDx(x1: number, x2: number): number {
  const raw = (x2 - x1) * 0.45;
  if (raw < HANDLE_MIN) {
    return HANDLE_MIN;
  }
  if (raw > HANDLE_MAX) {
    return HANDLE_MAX;
  }
  return raw;
}

function rgba(hex: string, alpha: number): string {
  const r = parseInt(hex.substring(1, 3), 16);
  const g = parseInt(hex.substring(3, 5), 16);
  const b = parseInt(hex.substring(5, 7), 16);
  return 'rgba(' + r + ',' + g + ',' + b + ',' + alpha.toFixed(3) + ')';
}

function bezierAt(p0: number, c1: number, c2: number, p3: number, t: number): number {
  const u = 1 - t;
  return u * u * u * p0 + 3 * u * u * t * c1 + 3 * u * t * t * c2 + t * t * t * p3;
}

function clamp(v: number, lo: number, hi: number): number {
  if (v < lo) {
    return lo;
  }
  if (v > hi) {
    return hi;
  }
  return v;
}

function shorten(label: string): string {
  return label.length > LABEL_MAX ? label.substring(0, LABEL_MAX) + '…' : label;
}

@ComponentV2
export struct BezierNodeGraph {
  @Param nodes: GraphNodeSpec[] = [];
  @Param edges: GraphEdgeSpec[] = [];
  /** 画布高度 vp；同层节点太多时按需增高。 */
  @Param graphHeight: number = 260;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private live: GraphNode[] = [];
  private links: GraphEdge[] = [];
  private layoutKey: string = '';
  private dragIndex: number = -1;
  private timer: number = -1;
  private inkSoft: Rgb = new Rgb();
  private inkRgb: Rgb = new Rgb();
  /** 同层节点最多时撑高画布，避免节点叠在一起。 */
  @Local canvasH: number = 260;

  aboutToAppear(): void {
    this.canvasH = this.graphHeight;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.inkSoft = colorOf(context, $r('app.color.muted'));
    this.inkRgb = colorOf(context, $r('app.color.ink'));
  }

  aboutToDisappear(): void {
    this.stop();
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

  /** 规格变了才重建节点表；拖动位置按 id 保留。 */
  private syncSpec(): void {
    let key = '';
    for (let i = 0; i < this.nodes.length; i++) {
      key += this.nodes[i].id + '|' + this.nodes[i].label + '|' + this.nodes[i].color + ';';
    }
    for (let i = 0; i < this.edges.length; i++) {
      key += this.edges[i].from + '>' + this.edges[i].to + ';';
    }
    if (key === this.layoutKey) {
      return;
    }
    this.layoutKey = key;

    const kept: GraphNode[] = [];
    const indexOf: Map<string, number> = new Map<string, number>();
    for (let i = 0; i < this.nodes.length; i++) {
      const spec = this.nodes[i];
      let old: GraphNode | undefined = undefined;
      for (let j = 0; j < this.live.length; j++) {
        if (this.live[j].id === spec.id) {
          old = this.live[j];
          break;
        }
      }
      const node = new GraphNode();
      node.id = spec.id;
      node.label = spec.label;
      node.color = spec.color;
      node.r = spec.radius;
      node.focus = spec.focus;
      node.pinned = old !== undefined && old.pinned;
      node.fx = old !== undefined ? old.fx : 0.5;
      node.fy = old !== undefined ? old.fy : 0.5;
      indexOf.set(spec.id, kept.length);
      kept.push(node);
    }
    this.live = kept;
    this.links = [];
    for (let i = 0; i < this.edges.length; i++) {
      const a = indexOf.get(this.edges[i].from);
      const b = indexOf.get(this.edges[i].to);
      if (a === undefined || b === undefined) {
        continue;
      }
      const edge = new GraphEdge();
      edge.a = a;
      edge.b = b;
      this.links.push(edge);
    }
    this.relayout();
  }

  /** 按入度求层：根在最左，子层往右；同层内纵向均分。 */
  private relayout(): void {
    const count = this.live.length;
    if (count === 0) {
      return;
    }
    const indegree: number[] = [];
    const depth: number[] = [];
    for (let i = 0; i < count; i++) {
      indegree.push(0);
      depth.push(0);
    }
    for (let i = 0; i < this.links.length; i++) {
      indegree[this.links[i].b] = indegree[this.links[i].b] + 1;
    }
    // 层级松弛：边数很少，反复扫到稳定为止即可。
    for (let pass = 0; pass < count; pass++) {
      let moved = false;
      for (let i = 0; i < this.links.length; i++) {
        const edge = this.links[i];
        const want = depth[edge.a] + 1;
        if (depth[edge.b] < want) {
          depth[edge.b] = want;
          moved = true;
        }
      }
      if (!moved) {
        break;
      }
    }
    let maxDepth = 0;
    for (let i = 0; i < count; i++) {
      if (depth[i] > maxDepth) {
        maxDepth = depth[i];
      }
    }
    const columns: number[][] = [];
    for (let d = 0; d <= maxDepth; d++) {
      columns.push([]);
    }
    for (let i = 0; i < count; i++) {
      columns[depth[i]].push(i);
    }
    // 一列太多就折成多子列：老五这种 folder 工作区有十几个子工作区，单列会拉成一屏高
    let widest = 1;
    for (let d = 0; d <= maxDepth; d++) {
      const col = columns[d];
      const bandX = maxDepth === 0 ? 0.5
        : (maxDepth === 1 ? 0.32 + 0.36 * d : 0.16 + 0.68 * (d / maxDepth));
      const subCols = Math.ceil(col.length / MAX_ROWS);
      const perCol = Math.ceil(col.length / subCols);
      let widestSub = 0;
      for (let s = 0; s < subCols; s++) {
        const from = s * perCol;
        const to = Math.min(col.length, from + perCol);
        if (to - from > widestSub) {
          widestSub = to - from;
        }
        for (let k = from; k < to; k++) {
          const node = this.live[col[k]];
          if (node.pinned) {
            continue;
          }
          node.fx = bandX + (s - (subCols - 1) / 2) * SUBCOL_SPAN;
          // 焦点节点钉在该列正中，其余上下均分：图的主语永远是「我」，不会被一排兄弟挤偏
          node.fy = node.focus ? 0.5 : (k - from + 1) / (to - from + 1);
        }
      }
      if (widestSub > widest) {
        widest = widestSub;
      }
    }
    const want = Math.max(this.graphHeight, (widest + 1) * 36);
    if (want !== this.canvasH) {
      this.canvasH = want;
    }
  }

  private nodeX(node: GraphNode): number {
    return node.fx * this.ctx.width;
  }

  private nodeY(node: GraphNode): number {
    return node.fy * this.ctx.height;
  }

  private draw(): void {
    this.syncSpec();
    const ctx = this.ctx;
    const w = ctx.width;
    const h = ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    const now = Date.now();
    ctx.clearRect(0, 0, w, h);

    // 底色竖线，让画布有纵深
    ctx.strokeStyle = rgbaOf(this.inkRgb, 0.06);
    ctx.lineWidth = 1;
    for (let gx = 20; gx < w; gx += 32) {
      ctx.beginPath();
      ctx.moveTo(gx, 0);
      ctx.lineTo(gx, h);
      ctx.stroke();
    }

    for (let i = 0; i < this.links.length; i++) {
      const edge = this.links[i];
      const a = this.live[edge.a];
      const b = this.live[edge.b];
      const x1 = this.nodeX(a);
      const y1 = this.nodeY(a);
      const x2 = this.nodeX(b);
      const y2 = this.nodeY(b);
      const dx = handleDx(x1, x2);
      const c1x = x1 + dx;
      const c2x = x2 - dx;

      const grad = ctx.createLinearGradient(x1, y1, x2, y2);
      grad.addColorStop(0, rgba(a.color, 0.55));
      grad.addColorStop(1, rgba(b.color, 0.55));
      ctx.strokeStyle = grad;
      ctx.lineWidth = 1.6;
      ctx.beginPath();
      ctx.moveTo(x1, y1);
      ctx.bezierCurveTo(c1x, y1, c2x, y2, x2, y2);
      ctx.stroke();

      // 信号光点：匀速参数 t，两端淡入淡出
      const t = ((now % FLOW_PERIOD) / FLOW_PERIOD + i * 0.17) % 1;
      const px = bezierAt(x1, c1x, c2x, x2, t);
      const py = bezierAt(y1, y1, y2, y2, t);
      const fade = Math.sin(Math.PI * t);
      if (fade > 0.02) {
        ctx.fillStyle = rgba(b.color, 0.20 * fade);
        ctx.beginPath();
        ctx.arc(px, py, 8, 0, Math.PI * 2);
        ctx.fill();
        ctx.fillStyle = rgba(b.color, 0.95 * fade);
        ctx.beginPath();
        ctx.arc(px, py, 3.4, 0, Math.PI * 2);
        ctx.fill();
      }
    }

    for (let i = 0; i < this.live.length; i++) {
      const node = this.live[i];
      const x = this.nodeX(node);
      const y = this.nodeY(node);
      const breath = 1 + 0.02 * Math.sin((Math.PI * 2 * now) / BREATH_PERIOD + i * 0.9);
      const r = node.r * breath;

      const glow = ctx.createRadialGradient(x, y, r * 0.4, x, y, r * 2.1);
      glow.addColorStop(0, rgba(node.color, 0.34));
      glow.addColorStop(1, rgba(node.color, 0));
      ctx.fillStyle = glow;
      ctx.beginPath();
      ctx.arc(x, y, r * 2.1, 0, Math.PI * 2);
      ctx.fill();

      ctx.fillStyle = rgba(node.color, 0.16);
      ctx.beginPath();
      ctx.arc(x, y, r, 0, Math.PI * 2);
      ctx.fill();
      ctx.strokeStyle = rgba(node.color, 0.95);
      ctx.lineWidth = 1.6;
      ctx.beginPath();
      ctx.arc(x, y, r, 0, Math.PI * 2);
      ctx.stroke();
      ctx.fillStyle = rgba(node.color, 0.95);
      ctx.beginPath();
      ctx.arc(x, y, 3, 0, Math.PI * 2);
      ctx.fill();

      ctx.fillStyle = rgbaOf(this.inkSoft, 1);
      ctx.font = '600 11px sans-serif';
      ctx.textAlign = 'center';
      ctx.textBaseline = 'top';
      // 标签不许越出画布：边上的节点文字被裁一半比不显示更难看
      const text = shorten(node.label);
      const halfText = ctx.measureText(text).width / 2 + 4;
      const textX = clamp(x, halfText, w - halfText);
      const textY = y + r + 7 > h - 16 ? y - r - 20 : y + r + 7;
      ctx.fillText(text, textX, textY);
    }
  }

  private hitTest(vx: number, vy: number): number {
    for (let i = this.live.length - 1; i >= 0; i--) {
      const node = this.live[i];
      const dx = vx - this.nodeX(node);
      const dy = vy - this.nodeY(node);
      if (Math.sqrt(dx * dx + dy * dy) <= node.r + 14) {
        return i;
      }
    }
    return -1;
  }

  private moveNode(index: number, vx: number, vy: number): void {
    const w = this.ctx.width;
    const h = this.ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    const node = this.live[index];
    node.fx = clamp(vx / w, 0.08, 0.92);
    node.fy = clamp(vy / h, 0.12, 0.84);
    node.pinned = true;
  }

  private onTouchEvent(event: TouchEvent): void {
    const touch = event.touches[0];
    if (touch === undefined) {
      return;
    }
    if (event.type === TouchType.Down) {
      this.dragIndex = this.hitTest(touch.x, touch.y);
    } else if (event.type === TouchType.Move && this.dragIndex >= 0) {
      this.moveNode(this.dragIndex, touch.x, touch.y);
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.dragIndex = -1;
    }
  }

  build() {
    Column() {
      Canvas(this.ctx)
        .width('100%')
        .height(this.canvasH)
        .onReady((): void => {
          this.draw();
          this.start();
        })
        .onAreaChange((_old: Area, area: Area): void => {
          // 画布常在 Scroll 里，首次 onReady 可能拿不到尺寸
          if (Number(area.width) > 0 && Number(area.height) > 0) {
            this.start();
          }
        })
        .onTouch((event: TouchEvent): void => { this.onTouchEvent(event); })
    }
    .width('100%')
    .backgroundColor($r('app.color.subtle'))
    .borderRadius(18)
    .clip(true)
    .onVisibleAreaChange([0.0, 0.2], (isVisible: boolean, ratio: number): void => {
      if (isVisible && ratio > 0) {
        this.start();
      } else {
        this.stop();
      }
    })
  }
}
