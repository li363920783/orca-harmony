import { vibrator } from '@kit.SensorServiceKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaHaptics';

/** 系统触觉反馈封装。失败只记日志，不影响交互。 */
export class Haptics {
  /** 轻触：按钮、列表行点击。 */
  static soft(): void {
    Haptics.play(vibrator.HapticFeedback.EFFECT_SOFT);
  }

  /** 明确确认：连接成功。 */
  static success(): void {
    Haptics.play(vibrator.HapticFeedback.EFFECT_HARD);
  }

  private static play(effectId: string): void {
    const effect: vibrator.VibratePreset = { type: 'preset', effectId: effectId, count: 1 };
    const attribute: vibrator.VibrateAttribute = { id: 0, usage: 'touch' };
    try {
      vibrator.startVibration(effect, attribute).catch((e: Error): void => {
        hilog.warn(DOMAIN, TAG, 'vibrate failed: %{public}s', JSON.stringify(e));
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'vibrate threw: %{public}s', JSON.stringify(e));
    }
  }
}
