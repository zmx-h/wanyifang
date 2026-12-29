// [API 23+] 步记录生成器：把一著棋固化为不可变的 MoveRecord
// 位置：entry/src/main/ets/core/record/MoveRecorder.ets
// Moves 数组与 stateStack 长度严格对应，撤销即 pop，重做即 push。
// 纯逻辑，无 UI 依赖，可单测。

import type { GameMove } from '../model/GameMove';
import type { MoveRecord } from '../model/GameTypes';

export class MoveRecorder {
  private readonly startedAt: number;
  private records: MoveRecord[] = [];
  private lastMoveWall: number = 0;

  constructor(startedAt: number) {
    this.startedAt = startedAt;
    this.lastMoveWall = startedAt;
  }

  /** 绑定外部（@Observed VM）的 moves 数组，避免双份棋谱副本 */
  bindRecords(records: MoveRecord[]): void {
    this.records = records;
    this.lastMoveWall = this.startedAt;
  }

  /** 重放存档时追加一条已固化的记录（保留原时间戳与耗时） */
  pushExisting(record: MoveRecord): void {
    this.records.push(record);
    this.lastMoveWall = record.timestamp;
  }

  /** 撤销后同步计时基线 */
  syncTimer(): void {
    const n: number = this.records.length;
    this.lastMoveWall = n > 0 ? this.records[n - 1].timestamp : this.startedAt;
  }

  getLastMoveWall(): number {
    return this.lastMoveWall;
  }

  /** 追加一步（side=执子方，notation=记谱文本）。返回新记录并缓存 */
  append(side: number, move: GameMove, notation: string): MoveRecord {
    const now: number = Date.now();
    const elapsedMs: number = this.records.length === 0 ? 0 : (now - this.lastMoveWall);
    const record: MoveRecord = {
      index: this.records.length,
      side: side,
      from: move.from,
      to: move.to,
      path: move.path,
      captured: move.captured,
      promotion: move.promotion,
      flags: move.flags,
      notation: notation,
      timestamp: now,
      elapsedMs: elapsedMs
    };
    this.records.push(record);
    this.lastMoveWall = now;
    return record;
  }

  /** 撤销后回退的辅助：截断到目标长度（重放时用） */
  truncateTo(length: number): void {
    if (length < 0) {
      return;
    }
    if (length >= this.records.length) {
      return;
    }
    const removed: MoveRecord[] = this.records.splice(length);
    // 重置计时基线：若还有记录，以最后一条的时间戳为基线
    if (this.records.length > 0) {
      this.lastMoveWall = this.records[this.records.length - 1].timestamp;
    } else {
      this.lastMoveWall = this.startedAt;
    }
  }

  getRecords(): MoveRecord[] {
    return this.records;
  }

  getCount(): number {
    return this.records.length;
  }

  /** 当前有效步数内最后一步，无则 null */
  getLast(): MoveRecord | null {
    const n: number = this.records.length;
    if (n === 0) {
      return null;
    }
    return this.records[n - 1];
  }
}
