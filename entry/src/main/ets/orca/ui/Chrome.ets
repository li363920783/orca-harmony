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

/** Three blurred colour fields behind translucent surfaces, so the blur is actually visible. */
@ComponentV2
export struct OrcaBackdrop {
  build() {
    Stack() {
      Circle({ width: 360, height: 360 })
        .fill('#7C9CFF')
        .opacity(0.42)
        .blur(70)
        .offset({ x: -110, y: -190 })
      Circle({ width: 320, height: 320 })
        .fill('#FF9CC8')
        .opacity(0.34)
        .blur(70)
        .offset({ x: 130, y: -40 })
      Circle({ width: 380, height: 380 })
        .fill('#6EE7D8')
        .opacity(0.30)
        .blur(80)
        .offset({ x: 60, y: 300 })
    }
    .width('100%')
    .height('100%')
    .clip(true)
  }
}