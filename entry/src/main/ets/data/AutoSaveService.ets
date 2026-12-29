// [API 23+] 自动保存服务：每步落子后节流写入，退出/切后台时强制落盘
// 位置：entry/src/main/ets/data/AutoSaveService.ets

import type { GameRecord } from '../core/model/GameRecord';
import { RecordRepo } from './RecordRepo';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0001;
const TAG: string = 'AutoSaveService';
const DEBOUNCE_MS: number = 300;

export class AutoSaveService {
  private repo: RecordRepo;
  private pending: GameRecord | null = null;
  private timerId: number = -1;
  private enabled: boolean = true;

  constructor(repo: RecordRepo) {
    this.repo = repo;
  }

  setEnabled(enabled: boolean): void {
    this.enabled = enabled;
  }

  /** 每步落子后调用（节流） */
  schedule(record: GameRecord): void {
    if (!this.enabled) {
      return;
    }
    this.pending = record;
    if (this.timerId >= 0) {
      clearTimeout(this.timerId);
    }
    this.timerId = setTimeout(() => {
      this.flush();
    }, DEBOUNCE_MS);
  }

  /** 立即落盘（onBackground / onDestroy / 退出对局时调用） */
  flush(): void {
    if (this.timerId >= 0) {
      clearTimeout(this.timerId);
      this.timerId = -1;
    }
    const record: GameRecord | null = this.pending;
    if (record === null) {
      return;
    }
    try {
      this.repo.save(record);
      this.repo.saveCurrent(record);
      this.pending = null;
    } catch (e) {
      hilog.error(DOMAIN, TAG, `自动保存失败: ${e}`);
    }
  }

  /** 放弃当前局：丢弃未落盘的自动保存与定时器（“不保存退出”用，防止销毁时 flush 写回） */
  cancel(): void {
    if (this.timerId >= 0) {
      clearTimeout(this.timerId);
      this.timerId = -1;
    }
    this.pending = null;
  }

  /** 启动时恢复上次未完成对局 */
  recoverCurrent(): GameRecord | null {
    return this.repo.loadCurrent();
  }

  /** 对局正常结束：清掉 current 指针 */
  finish(record: GameRecord): void {
    this.pending = record;
    this.flush();
    this.repo.clearCurrent();
  }
}
