// [API 23+] 棋谱与对局记录模型（可序列化，支持断点续玩与跨设备接续）
// 位置：entry/src/main/ets/core/model/GameRecord.ets

import type { GameConfig, GameResult, GameStatus, GameType } from './GameTypes';

export interface MoveSnapshot {
  index: number;
  side: number;
  from: number;
  to: number;
  path: number[];
  captured: number[];
  promotion: number;
  flags: number;
  notation: string;
  timestamp: number;
  elapsedMs: number;
}

export interface GameRecord {
  id: string;
  schemaVersion: number;
  title: string;
  config: GameConfig;
  moves: MoveSnapshot[];
  result: GameResult | null;
  status: GameStatus;
  createdAt: number;
  updatedAt: number;
  totalElapsedMs: number;
  undoLimit: number;       // -1 = 无限
  undoUsed: number;
  /** 当前进度快照（序列化的 BaseGameState JSON），用于免重放恢复 */
  snapshot: string;
}

export const RECORD_SCHEMA_VERSION: number = 1;

/** 从记录派生展示信息（列表用） */
export interface RecordSummary {
  id: string;
  title: string;
  /** 棋种（历史页标签筛选用；旧索引缺该字段时由 RecordRepo 回填） */
  gameType: GameType;
  moveCount: number;
  status: GameStatus;
  createdAt: number;
  updatedAt: number;
  totalElapsedMs: number;
  undoLimit: number;
  undoUsed: number;
}
