// [API 23+] 撤销/重做管理器：配额扣减 + 双栈
// 位置：entry/src/main/ets/core/record/UndoManager.ets
// 规则（见 DESIGN.md §6）：
//  - 走一步：undoStack 入栈，清空 redoStack
//  - 撤销成功：undoStack pop，redoStack push，扣 1 次配额
//  - 重做：redoStack pop 取回，undoStack push，不返还配额
//  - remaining = -1 表示无限配额
// 纯逻辑，无 UI 依赖，可单测。

import type { MoveRecord } from '../model/GameTypes';

export class UndoManager {
  private undoStack: MoveRecord[] = [];
  private redoStack: MoveRecord[] = [];
  private remaining: number;

  constructor(undoLimit: number) {
    this.remaining = undoLimit;
  }

  /** 绑定外部（@Observed VM）的 moves 数组作为撤销栈，消除重复存储 */
  bindUndoStack(records: MoveRecord[]): void {
    this.undoStack = records;
  }

  /** 从存档恢复剩余撤销配额 */
  resetRemaining(undoLimit: number, used: number): void {
    this.remaining = undoLimit < 0 ? -1 : Math.max(0, undoLimit - used);
  }

  getRedoRecords(): MoveRecord[] {
    return this.redoStack;
  }

  /** 当前总步数（含已撤销的历史，不含重做区） */
  getTotal(): number {
    return this.undoStack.length;
  }

  /** 撤销后仍保留在棋谱中的最后一步（撤销到第 N-1 步），无则空 */
  getLastActiveMove(): MoveRecord | null {
    const n: number = this.undoStack.length;
    if (n === 0) {
      return null;
    }
    return this.undoStack[n - 1];
  }

  canUndo(): boolean {
    const quotaOk: boolean = this.remaining < 0 || this.remaining > 0;
    return this.undoStack.length > 0 && quotaOk;
  }

  canRedo(): boolean {
    return this.redoStack.length > 0;
  }

  /** 走下一步：入栈并清空重做区。返回入栈是否成功 */
  pushMove(record: MoveRecord): void {
    this.undoStack.push(record);
    this.redoStack = [];
  }

  /** 撤销一步。成功返回被撤销的记录并扣配额；失败返回 null */
  undo(): MoveRecord | null {
    if (!this.canUndo()) {
      return null;
    }
    const top: MoveRecord | undefined = this.undoStack.pop();
    if (top === undefined) {
      return null;
    }
    this.redoStack.push(top);
    if (this.remaining > 0) {
      this.remaining--;
    }
    return top;
  }

  /**
   * 撤销一步但不扣配额（仍入重做栈保持双栈一致）。
   * 供人机模式「一次撤销回退两手」的第二手使用：配额已在第一手扣除。
   */
  undoNoQuota(): MoveRecord | null {
    if (this.undoStack.length === 0) {
      return null;
    }
    const top: MoveRecord | undefined = this.undoStack.pop();
    if (top === undefined) {
      return null;
    }
    this.redoStack.push(top);
    return top;
  }

  /** 重做一步。成功返回该记录；失败返回 null。不返还配额 */
  redo(): MoveRecord | null {
    if (!this.canRedo()) {
      return null;
    }
    const top: MoveRecord | undefined = this.redoStack.pop();
    if (top === undefined) {
      return null;
    }
    this.undoStack.push(top);
    return top;
  }

  clearRedo(): void {
    this.redoStack = [];
  }

  getRemaining(): number {
    return this.remaining;
  }

  /** 当前处于撤销区的最顶部游标位置（= 有效棋谱步数） */
  getCursor(): number {
    return this.undoStack.length;
  }
}
