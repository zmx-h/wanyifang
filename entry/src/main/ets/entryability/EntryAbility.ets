// [API 23+] UIAbility 入口：加载 pages/Index + 跨设备接续
// 位置：entry/src/main/ets/entryability/EntryAbility.ets
// 说明：新建 DevEco 空工程自带的 EntryAbility 可直接用本文件替换。

import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0001;
const TAG: string = 'BoardGames';
const CONTINUE_KEY: string = 'boardgames_continue_record';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, TAG, 'EntryAbility onCreate');
    const record: string | undefined = want.parameters?.[CONTINUE_KEY] as string | undefined;
    if (record !== undefined && record.length > 0) {
      AppStorage.setOrCreate('continueRecord', record);
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'loadContent failed: %{public}s', JSON.stringify(err));
        return;
      }
    });
  }

  /** 跨设备接续：系统迁移时把当前对局序列化交给对端 */
  onContinue(wantParam: Record<string, Object>): AbilityConstant.OnContinueResult {
    const record: string | undefined = AppStorage.get<string>('lastAutosaveRecord');
    if (record !== undefined && record.length > 0) {
      wantParam[CONTINUE_KEY] = record;
      return AbilityConstant.OnContinueResult.AGREE;
    }
    return AbilityConstant.OnContinueResult.MISMATCH;
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    const record: string | undefined = want.parameters?.[CONTINUE_KEY] as string | undefined;
    if (record !== undefined && record.length > 0) {
      AppStorage.setOrCreate('continueRecord', record);
    }
  }
}
