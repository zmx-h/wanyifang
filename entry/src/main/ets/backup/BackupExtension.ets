// [API 23+] 系统备份扩展（G3）：由 backup_config.json 声明范围，框架自动零拷贝备份/恢复
// 位置：entry/src/main/ets/backup/BackupExtension.ets
// 注册：module.json5 中声明：
//   "extensionAbilities": [{
//     "name": "BackupExtension",
//     "type": "backup",
//     "srcEntry": "./ets/backup/BackupExtension.ets",
//     "exported": false,
//     "metadata": [{
//       "name": "ohos.extension.backup",
//       "resource": "$profile:backup_config"
//     }]
//   }]
// 备份范围（resources/base/profile/backup_config.json）：
//   data/storage/el2/base/preferences/（设置）+ data/storage/el2/base/files/（含 records/ 棋谱）
// fullBackupOnly=false：恢复时直接覆盖沙箱原路径，无需在回调中手工拷贝。

import { BackupExtensionAbility, BundleVersion } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0001;
const TAG: string = 'BackupExtension';

export default class BackupExtension extends BackupExtensionAbility {
  /** 备份准备阶段：范围由 backup_config.json 声明，空实现由框架自动完成 */
  async onBackup(): Promise<void> {
    hilog.info(DOMAIN, TAG, 'onBackup: delegated to backup_config.json');
  }

  /** 恢复完成阶段：fullBackupOnly=false 已直接还原到沙箱，空实现 */
  async onRestore(bundleVersion: BundleVersion): Promise<void> {
    hilog.info(DOMAIN, TAG, 'onRestore: bundleVersion=%{public}s', bundleVersion.name);
  }
}
