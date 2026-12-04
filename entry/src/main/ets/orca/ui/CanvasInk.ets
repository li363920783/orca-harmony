/** Canvas 只吃颜色字符串，取不到 $r()；这里把主题色资源解析成通道值。 */
import { common } from '@kit.AbilityKit';

export class Rgb {
  r: number = 0;
  g: number = 0;
  b: number = 0;
}

/** 资源色 → RGB 通道；主题切换后重新调用即可拿到新值。 */
export function colorOf(context: common.UIAbilityContext, res: Resource): Rgb {
  const value: number = context.resourceManager.getColorSync(res.id);
  const rgb = new Rgb();
  rgb.r = (value >> 16) & 0xFF;
  rgb.g = (value >> 8) & 0xFF;
  rgb.b = value & 0xFF;
  return rgb;
}

/** 固定 alpha 的 rgba 字符串。 */
export function rgbaOf(rgb: Rgb, alpha: number): string {
  return 'rgba(' + rgb.r + ',' + rgb.g + ',' + rgb.b + ',' + alpha.toFixed(3) + ')';
}

function pad2(v: number): string {
  const s = v.toString(16).toUpperCase();
  return s.length < 2 ? '0' + s : s;
}

/** RGB → `#RRGGBB`，给 Canvas 的渐变端点用。 */
export function hexOf(rgb: Rgb): string {
  return '#' + pad2(rgb.r) + pad2(rgb.g) + pad2(rgb.b);
}

/** 通道插值，用于透明度/热度渐变。 */
export function mixRgb(from: Rgb, to: Rgb, t: number): Rgb {
  const out = new Rgb();
  out.r = Math.round(from.r + (to.r - from.r) * t);
  out.g = Math.round(from.g + (to.g - from.g) * t);
  out.b = Math.round(from.b + (to.b - from.b) * t);
  return out;
}
