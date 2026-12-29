// [API 23+] 云备份扩展（G3）：系统云空间自动备份/恢复设置与对局数据
// 位置：entry/src/main/ets/backup/BackupExtension.ets
// 注册：module.json5 中声明：
//   "extensionAbilities": [{
//     "name": "BackupExtension",
//     "type": "backup",
//     "srcEntry": "./ets/backup/BackupExtension.ets",
//     "exported": false,
//     "metadata": [{
//       "name": "ohos.extension.backup",
//       "value": "backupRestore"
//     }]
//   }]
// 备份范围（module.json5 backupExtension 配置）：
//   preferences/（设置）+ files/records/（对局棋谱）

import BackupExtensionAbility from '@ohos.application.BackupExtensionAbility';
import fileFs from '@ohos.file.fs';

export default class BackupExtension extends BackupExtensionAbility {
  /** 系统备份：把应用沙箱内数据复制到备份目录 */
  async onBackup(): Promise<void> {
    const srcDirs: string[] = [
      this.context.preferencesDir,
      `${this.context.filesDir}/records`
    ];
    const backupDir: string = `${this.context.cacheDir}/backup`;
    if (!fileFs.accessSync(backupDir)) {
      fileFs.mkdirSync(backupDir, true);
    }
    for (let i: number = 0; i < srcDirs.length; i++) {
      const src: string = srcDirs[i];
      if (!fileFs.accessSync(src)) {
        continue;
      }
      const names: string[] = fileFs.listFileSync(src);
      for (let j: number = 0; j < names.length; j++) {
        const srcFile: string = `${src}/${names[j]}`;
        if (fileFs.statSync(srcFile).isFile()) {
          fileFs.copyFileSync(srcFile, `${backupDir}/${i}_${names[j]}`);
        }
      }
    }
  }

  /** 系统恢复：把备份目录数据写回应用沙箱 */
  async onRestore(): Promise<void> {
    const backupDir: string = `${this.context.cacheDir}/backup`;
    if (!fileFs.accessSync(backupDir)) {
      return;
    }
    const names: string[] = fileFs.listFileSync(backupDir);
    for (let j: number = 0; j < names.length; j++) {
      const name: string = names[j];
      const prefix: string = name.split('_')[0];
      const realName: string = name.slice(name.indexOf('_') + 1);
      const dstDir: string = prefix === '0' ? this.context.preferencesDir
        : `${this.context.filesDir}/records`;
      if (!fileFs.accessSync(dstDir)) {
        fileFs.mkdirSync(dstDir, true);
      }
      fileFs.copyFileSync(`${backupDir}/${name}`, `${dstDir}/${realName}`);
    }
  }
}
