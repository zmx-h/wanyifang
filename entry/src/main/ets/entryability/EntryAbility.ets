// [API 23+] UIAbility 入口：加载 pages/Index + 跨设备接续
// 位置：entry/src/main/ets/entryability/EntryAbility.ets
// 说明：新建 DevEco 空工程自带的 EntryAbility 可直接用本文件替换。

import { AbilityConstant, UIAbility, Want, wantConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ArchiveService } from '../data/ArchiveService';
import { CONTINUE_KEY, CONTINUE_MAX_BYTES, parseContinueRecord } from '../core/model/GameRecord';

const DOMAIN: number = 0x0001;
const TAG: string = 'BoardGames';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onCreate');
    this.continueRestore(want, launchParam);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
    });
  }

  /** 迁移启动不触发 onWindowStageCreate，需重复加载首页 */
  onWindowStageRestore(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'loadContent on restore failed: %{public}s', JSON.stringify(err));
        return;
      }
    });
  }

  /** 跨设备接续：序列化当前对局写 wantParam，无活动对局返回 REJECT */
  onContinue(wantParam: Record<string, Object>): AbilityConstant.OnContinueResult {
    // Navigation 页面栈不支持系统自动恢复，务必关闭后由 Index 手动路由
    wantParam[wantConstant.Params.SUPPORT_CONTINUE_PAGE_STACK_KEY] = false;
    const json: string = ArchiveService.getInstance().captureActiveJson();
    if (json.length === 0 || json.length >= CONTINUE_MAX_BYTES || parseContinueRecord(json) === null) {
      hilog.info(DOMAIN, TAG, 'onContinue: no active record, reject');
      return AbilityConstant.OnContinueResult.REJECT;
    }
    wantParam[CONTINUE_KEY] = json;
    AppStorage.setOrCreate('lastAutosaveRecord', json);
    hilog.info(DOMAIN, TAG, 'onContinue: active record serialized, len=%{public}d', json.length);
    return AbilityConstant.OnContinueResult.AGREE;
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.continueRestore(want, launchParam);
  }

  /** 仅接续启动时把一次性接续记录交给页面层消费 */
  private continueRestore(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    if (launchParam.launchReason !== AbilityConstant.LaunchReason.CONTINUATION) {
      return;
    }
    const raw: Object | undefined = want.parameters?.[CONTINUE_KEY];
    if (typeof raw !== 'string' || raw.length === 0) {
      return;
    }
    if (parseContinueRecord(raw) !== null) {
      AppStorage.setOrCreate('continueRecord', raw);
    }
  }
}
