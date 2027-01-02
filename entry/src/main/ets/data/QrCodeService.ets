// [API 23+] 扫码组队平台服务：邀请二维码生成 + 二维码扫描 + 相机权限申请
// 位置：entry/src/main/ets/data/QrCodeService.ets
// 依赖 @kit.ScanKit / @kit.ImageKit / @kit.AbilityKit；仅真机/模拟器运行，不被 Node 单测加载。
// 约定：全部方法 try/catch + hilog，失败降级返回 null/false，绝不向调用方抛异常。

import { scanCore, scanBarcode, generateBarcode } from '@kit.ScanKit';
import { image } from '@kit.ImageKit';
import { abilityAccessCtrl, common } from '@kit.AbilityKit';
import type { PermissionRequestResult, Permissions } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0001;
const TAG: string = 'QrCodeService';
/** 相机权限（user_grant：必须运行时申请并处理拒绝） */
const CAMERA_PERMISSION: Permissions = 'ohos.permission.CAMERA';
/** 二维码像素尺寸：ScanKit 要求 [200, 4096] */
const MIN_QR_SIZE: number = 200;
const MAX_QR_SIZE: number = 4096;
const DEFAULT_QR_SIZE: number = 420;

export class QrCodeService {
  /** 生成二维码图片（默认 420px 方形，供 220vp 弹窗显示）；失败返回 null */
  static async generateQrPixelMap(content: string, size: number = DEFAULT_QR_SIZE): Promise<image.PixelMap | null> {
    if (typeof content !== 'string' || content.length === 0) {
      return null;
    }
    let px: number = Math.round(size);
    if (!(px >= MIN_QR_SIZE)) {
      px = MIN_QR_SIZE;
    }
    if (px > MAX_QR_SIZE) {
      px = MAX_QR_SIZE;
    }
    try {
      const options: generateBarcode.CreateOptions = {
        scanType: scanCore.ScanType.QR_CODE,
        width: px,
        height: px
      };
      const pixelMap: image.PixelMap = await generateBarcode.createBarcode(content, options);
      hilog.info(DOMAIN, TAG, 'createBarcode ok len=%{public}d size=%{public}d', content.length, px);
      return pixelMap;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'createBarcode failed: %{public}s', JSON.stringify(e));
      return null;
    }
  }

  /** 拉起系统扫码 UI 扫二维码；取消或失败返回 null，成功返回去空白后的内容 */
  static async scanQrCode(context: common.Context): Promise<string | null> {
    if (context === null || context === undefined) {
      return null;
    }
    try {
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.QR_CODE]
      };
      const result: scanBarcode.ScanResult = await scanBarcode.startScanForResult(context, options);
      if (result === null || result === undefined) {
        return null;
      }
      const value: string = result.originalValue;
      if (typeof value !== 'string') {
        return null;
      }
      const trimmed: string = value.trim();
      if (trimmed.length === 0) {
        return null;
      }
      return trimmed;
    } catch (e) {
      // 用户取消 / 相机权限不足 / 拉起失败都会走这里：降级为 null，由调用方提示
      hilog.warn(DOMAIN, TAG, 'startScanForResult cancelled or failed: %{public}s', JSON.stringify(e));
      return null;
    }
  }

  /** 运行时申请相机权限：已授权或用户同意返回 true；拒绝/异常返回 false */
  static async requestCameraPermission(context: common.Context): Promise<boolean> {
    if (context === null || context === undefined) {
      return false;
    }
    try {
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const permissions: Array<Permissions> = [CAMERA_PERMISSION];
      const result: PermissionRequestResult = await atManager.requestPermissionsFromUser(context, permissions);
      if (result === null || result === undefined) {
        return false;
      }
      const authResults: Array<number> = result.authResults;
      if (authResults === undefined || authResults === null || authResults.length === 0) {
        return false;
      }
      // 0 = 已授权；-1 = 用户拒绝
      return authResults[0] === 0;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'requestCameraPermission failed: %{public}s', JSON.stringify(e));
      return false;
    }
  }
}
