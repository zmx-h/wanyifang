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
import { StatsRepo } from '../data/StatsRepo';
import { GameSessionVM } from '../viewmodel/GameSessionVM';
import { SessionCarrier } from '../viewmodel/SessionCarrier';
import { parseContinueRecord } from '../core/model/GameRecord';

@Entry
@Component
struct Index {
  @Provide('pathStack') pathStack: NavPathStack = new NavPathStack();

  async aboutToAppear(): Promise<void> {
    RuleRegistry.init();
    const ctx: Context = this.getUIContext().getHostContext() as Context;
    await SettingsStore.getInstance().load(ctx);
    ArchiveService.getInstance().init(ctx);
    StatsRepo.getInstance().init(ctx);
    this.consumeContinueRecord();
  }

  /** 消费一次性跨设备接续记录：还原对局并手动跳转到 GamePage */
  private consumeContinueRecord(): void {
    const raw: string | undefined = AppStorage.get<string>('continueRecord');
    if (raw === undefined || raw.length === 0) {
      return;
    }
    AppStorage.delete('continueRecord');
    const record = parseContinueRecord(raw);
    if (record === null) {
      return;
    }
    const vm: GameSessionVM | null = ArchiveService.getInstance().restore(record);
    if (vm === null) {
      return;
    }
    SessionCarrier.set(vm);
    this.pathStack.pushPathByName('GamePage', vm);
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
