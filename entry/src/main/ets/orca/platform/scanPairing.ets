import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { parsePairingInput } from '../protocol/pairing';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaScan';

export interface ScanPairingResult {
  ok: boolean;
  link: string;
  message: string;
}

/**
 * Open the system QR scan UI and validate the scanned text as an Orca pairing link.
 * The default UI is pre-granted camera access by the system, so no CAMERA permission is requested.
 */
export async function scanPairingLink(context: common.UIAbilityContext): Promise<ScanPairingResult> {
  try {
    const options: scanBarcode.ScanOptions = {
      scanTypes: [scanCore.ScanType.QR_CODE]
    };
    const result: scanBarcode.ScanResult = await scanBarcode.startScanForResult(context, options);
    const scanned: string = result.originalValue.trim();
    if (parsePairingInput(scanned) === null) {
      hilog.warn(DOMAIN, TAG, 'scan rejected: not a valid pairing link');
      return { ok: false, link: '', message: '扫到的二维码不是有效的 Orca 配对链接' };
    }
    hilog.info(DOMAIN, TAG, 'scan accepted a pairing link');
    return { ok: true, link: scanned, message: '' };
  } catch (err) {
    const code: number = (err as BusinessError).code;
    if (code === 1000500002) {
      hilog.info(DOMAIN, TAG, 'scan cancelled by user');
      return { ok: false, link: '', message: '已取消扫码' };
    }
    if (code === 201) {
      hilog.warn(DOMAIN, TAG, 'scan denied: camera permission, code=%{public}d', code);
      return { ok: false, link: '', message: '没有相机权限，请在系统设置中允许后重试，或粘贴配对链接' };
    }
    hilog.warn(DOMAIN, TAG, 'scan failed, code=%{public}d', code);
    return { ok: false, link: '', message: '扫码失败，请重试或粘贴配对链接' };
  }
}
