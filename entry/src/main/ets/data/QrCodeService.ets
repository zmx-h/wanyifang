// [API 23+] 扫码组队平台服务：邀请二维码生成 + 二维码扫描 + 相机权限申请
// 位置：entry/src/main/ets/data/QrCodeService.ets
// 依赖 @kit.ScanKit / @kit.ImageKit / @kit.AbilityKit；仅真机/模拟器运行，不被 Node 单测加载。
// 约定：全部方法 try/catch + hilog，失败降级返回 null/false，绝不向调用方抛异常。

import { scanCore, scanBarcode, generateBarcode } from '@kit.ScanKit';
import { image } from '@kit.ImageKit';
import { abilityAccessCtrl, bundleManager, common } from '@kit.AbilityKit';
import type { PermissionRequestResult, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0001;
const TAG: string = 'QrCodeService';
/** 相机权限（user_grant：必须运行时申请并处理拒绝） */
const CAMERA_PERMISSION: Permissions = 'ohos.permission.CAMERA';
/** ScanKit startScanForResult：用户主动取消扫码的业务错误码 */
const SCAN_CANCEL_CODE: number = 1000500002;

/** 扫码结果分类（供调用方区分「用户取消（静默）」与「失败（震动+音效提示）」） */
export enum ScanCode {
  OK = 0,
  CANCELLED = 1,
  FAILED = 2
}

/** scanQrCode 可选出参：调用方传入空对象，扫码结束时回填分类结果（保持原返回值兼容） */
export interface ScanOutcome {
  code: ScanCode;
  content: string;
}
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

  /**
   * 拉起系统扫码 UI 扫二维码；取消或失败返回 null，成功返回去空白后的内容。
   * 可选出参 out：成功回填 OK + 内容；用户取消回填 CANCELLED；其它失败回填 FAILED。
   * 兼容旧调用：只传 context 时行为与原实现完全一致。
   */
  static async scanQrCode(context: common.Context, out?: ScanOutcome): Promise<string | null> {
    if (out !== undefined) {
      out.code = ScanCode.FAILED;
      out.content = '';
    }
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
      if (out !== undefined) {
        out.code = ScanCode.OK;
        out.content = trimmed;
      }
      return trimmed;
    } catch (e) {
      let code: number = -1;
      try {
        const err: BusinessError = e as BusinessError;
        if (err !== null && err !== undefined && typeof err.code === 'number' && Number.isFinite(err.code)) {
          code = err.code;
        }
      } catch (inner) {
        code = -1;
      }
      if (code === SCAN_CANCEL_CODE) {
        // 用户主动取消系统扫码：静默返回，不记为失败
        if (out !== undefined) {
          out.code = ScanCode.CANCELLED;
          out.content = '';
        }
        hilog.info(DOMAIN, TAG, 'startScanForResult cancelled by user');
        return null;
      }
      // 相机权限不足 / 拉起失败 / 内部错误：降级为 null + FAILED，由调用方提示
      hilog.warn(DOMAIN, TAG, 'startScanForResult failed: code=%{public}d err=%{public}s',
        code, JSON.stringify(e));
      return null;
    }
  }

  /** 同步检查相机权限是否已授予（不弹窗；查询异常保守返回 false） */
  static checkCameraPermission(context: common.Context): boolean {
    try {
      if (context === null || context === undefined) {
        return false;
      }
      const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(
        bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION);
      const tokenId: number = info.appInfo.accessTokenId;
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const status: abilityAccessCtrl.GrantStatus = atManager.checkAccessTokenSync(tokenId, CAMERA_PERMISSION);
      return status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'checkCameraPermission failed: %{public}s', JSON.stringify(e));
      return false;
    }
  }

  /** 运行时申请相机权限：已授权或用户同意返回 true；拒绝/异常返回 false */
  static async requestCameraPermission(context: common.Context): Promise<boolean> {
    if (context === null || context === undefined) {
      return false;
    }
    // 已授权时直接返回，避免重复弹窗
    if (QrCodeService.checkCameraPermission(context)) {
      return true;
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

  /**
   * 用户已拒绝相机权限后引导去设置：弹出系统权限设置弹窗（requestPermissionOnSetting），
   * 返回后重新检查授权状态；异常/失败返回 false，由页面给出手动设置路径提示。
   */
  static async openCameraPermissionSetting(context: common.Context): Promise<boolean> {
    if (context === null || context === undefined) {
      return false;
    }
    try {
      const atManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const permissions: Array<Permissions> = [CAMERA_PERMISSION];
      const results: Array<abilityAccessCtrl.GrantStatus> =
        await atManager.requestPermissionOnSetting(context, permissions);
      if (results !== null && results !== undefined && results.length > 0) {
        if (results[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED) {
          return true;
        }
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'requestPermissionOnSetting failed: %{public}s', JSON.stringify(e));
    }
    // 以重新查询的授权状态为准（系统弹窗返回也可能延迟生效）
    return QrCodeService.checkCameraPermission(context);
  }
}
