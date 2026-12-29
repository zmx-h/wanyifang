// [API 23+] 页面入口：Navigation 容器 + 路由表
// 位置：entry/src/main/ets/pages/Index.ets
// 说明：这是页面（@Entry），不是 UIAbility。UIAbility 见 EntryAbility.ets。

import { HomePage } from '../view/pages/HomePage';
import { GamePage } from '../view/pages/GamePage';
import { HistoryPage } from '../view/pages/HistoryPage';
import { SettingsPage } from '../view/pages/SettingsPage';
import { LanPage } from '../view/pages/LanPage';
import { RuleRegistry } from '../core/rules/RuleRegistry';
import { SettingsStore } from '../data/SettingsStore';
import { ArchiveService } from '../data/ArchiveService';

@Entry
@Component
struct Index {
  @Provide('pathStack') pathStack: NavPathStack = new NavPathStack();

  aboutToAppear(): void {
    RuleRegistry.init();
    const ctx: Context = this.getUIContext().getHostContext() as Context;
    SettingsStore.getInstance().load(ctx);
    ArchiveService.getInstance().init(ctx);
  }

  @Builder
  pagesMap(name: string) {
    if (name === 'GamePage') {
      GamePage()
    } else if (name === 'HistoryPage') {
      HistoryPage()
    } else if (name === 'SettingsPage') {
      SettingsPage()
    } else if (name === 'LanPage') {
      LanPage()
    }
  }

  build() {
    Navigation(this.pathStack) {
      HomePage()
    }
    .mode(NavigationMode.Stack)
    .navDestination(this.pagesMap)
    .hideTitleBar(true)
    .width('100%')
    .height('100%')
  }
}
