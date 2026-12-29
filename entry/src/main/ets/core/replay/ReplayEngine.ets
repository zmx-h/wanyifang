// [API 23+] 复盘引擎：游标浏览 + 从任意步 fork 重下
// 位置：entry/src/main/ets/core/replay/ReplayEngine.ets
// 特性：
// 1) 一次性重放缓存全部中间状态，前后跳转 O(1)；
// 2) 复盘只移动游标，不修改原棋谱；
// 3) fork(upto) 生成新记录（保留前 upto 手），原记录不变。

import type { BaseGameState } from '../model/GameState';
import type { GameRecord, MoveSnapshot } from '../model/GameRecord';
import type { GameMove } from '../model/GameMove';
import { GameStatus } from '../model/GameTypes';
import { RECORD_SCHEMA_VERSION } from '../model/GameRecord';
import { RuleRegistry } from '../rules/RuleRegistry';

export class ReplayEngine {
  private record: GameRecord;
  private states: BaseGameState[] = [];
  private cursor: number = 0;
  private valid: boolean = false;

  constructor(record: GameRecord) {
    this.record = record;
    this.buildStates();
  }

  /** 重放全部走法，构建状态序列（第 0 项为初始局面） */
  private buildStates(): void {
    this.states = [];
    try {
      const rules = RuleRegistry.get(this.record.config.gameType);
      let state: BaseGameState = rules.createInitialState(this.record.config);
      this.states.push(state);
      for (let i: number = 0; i < this.record.moves.length; i++) {
        const m: MoveSnapshot = this.record.moves[i];
        const move: GameMove = {
          from: m.from, to: m.to, path: m.path,
          captured: m.captured, promotion: m.promotion, flags: m.flags
        };
        state = rules.applyMove(state, move);
        this.states.push(state);
      }
      this.valid = true;
    } catch (e) {
      this.valid = false;
    }
  }

  isValid(): boolean {
    return this.valid;
  }

  /** 供 VM 复盘显示状态缓存复用（与游标共用同一序列） */
  getStates(): BaseGameState[] {
    return this.states;
  }

  getTotal(): number {
    return this.record.moves.length;
  }

  getCursor(): number {
    return this.cursor;
  }

  getStateAt(index: number): BaseGameState | null {
    if (index < 0 || index >= this.states.length) {
      return null;
    }
    return this.states[index];
  }

  getCurrentState(): BaseGameState | null {
    return this.getStateAt(this.cursor);
  }

  first(): void { this.cursor = 0; }
  last(): void { this.cursor = this.record.moves.length; }

  prev(): boolean {
    if (this.cursor <= 0) {
      return false;
    }
    this.cursor--;
    return true;
  }

  next(): boolean {
    if (this.cursor >= this.record.moves.length) {
      return false;
    }
    this.cursor++;
    return true;
  }

  seek(index: number): boolean {
    if (index < 0 || index > this.record.moves.length) {
      return false;
    }
    this.cursor = index;
    return true;
  }

  /** 当前游标对应的最近一步（用于高亮） */
  getLastMoveNode(): number {
    if (this.cursor <= 0) {
      return -1;
    }
    return this.record.moves[this.cursor - 1].to;
  }

  /**
   * 从第 upto 手之后重下：返回新记录（保留前 upto 手）。
   * 原记录不被修改；新记录 id 重新生成，undoUsed 归零。
   */
  fork(upto: number, newId: string, now: number): GameRecord {
    const keep: number = Math.max(0, Math.min(upto, this.record.moves.length));
    const keptMoves: MoveSnapshot[] = this.record.moves.slice(0, keep);
    const stateAtKeep: BaseGameState | null = this.getStateAt(keep);
    const forkedStatus: GameStatus = stateAtKeep !== null ? stateAtKeep.status : this.record.status;
    const forked: GameRecord = {
      id: newId,
      schemaVersion: RECORD_SCHEMA_VERSION,
      title: `${this.record.title}（重下）`,
      config: this.record.config,
      moves: keptMoves,
      result: null,
      status: forkedStatus,
      createdAt: now,
      updatedAt: now,
      totalElapsedMs: 0,
      undoLimit: this.record.undoLimit,
      undoUsed: 0,
      snapshot: stateAtKeep !== null ? JSON.stringify(stateAtKeep) : ''
    };
    return forked;
  }
}
