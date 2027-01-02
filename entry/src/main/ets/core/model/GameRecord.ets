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
  /** 人机对局：AI 所执 side（0/1）；缺省或非法视为本地局 */
  aiSide?: number;
  /** 人机对局：AI 难度档位（0~3）；缺省或非法视为本地局 */
  aiDifficulty?: number;
}

/** 合法 AI 执子侧：仅 0/1 整数 */
export function isValidAiSideValue(v: number | undefined): boolean {
  return typeof v === 'number' && Number.isInteger(v) && (v === 0 || v === 1);
}

/** 合法 AI 难度档位：仅 0~3 整数 */
export function isValidAiDifficultyValue(v: number | undefined): boolean {
  return typeof v === 'number' && Number.isInteger(v) && v >= 0 && v <= 3;
}

export const RECORD_SCHEMA_VERSION: number = 1;
/** 跨设备接续 wantParam 自定义键（避开 version/targetDevice/sessionId 等系统键） */
export const CONTINUE_KEY: string = 'boardgames_continue_record';
/** wantParam 建议上限 100KB；超限返回空串，需改走分布式数据对象 */
export const CONTINUE_MAX_BYTES: number = 100 * 1024;

/** 序列化当前对局用于接续；超限返回空串 */
export function serializeContinueRecord(record: GameRecord): string {
  const json: string = JSON.stringify(record);
  return json.length < CONTINUE_MAX_BYTES ? json : '';
}

/** 解析并校验对端传入的接续记录，坏包返回 null */
export function parseContinueRecord(json: string): GameRecord | null {
  if (json.length === 0 || json.length >= CONTINUE_MAX_BYTES) {
    return null;
  }
  try {
    const parsed: GameRecord = JSON.parse(json) as GameRecord;
    if (parsed === null || typeof parsed !== 'object') {
      return null;
    }
    if (parsed.schemaVersion !== RECORD_SCHEMA_VERSION || typeof parsed.status !== 'string') {
      return null;
    }
    if (parsed.config === null || typeof parsed.config !== 'object'
      || typeof parsed.config.gameType !== 'string' || parsed.config.gameType.length === 0) {
      return null;
    }
    if (!Array.isArray(parsed.moves)) {
      return null;
    }
    // 旧档兼容：AI 字段缺失/非法时忽略（视为本地局），不抛异常
    if (parsed.aiSide !== undefined && !isValidAiSideValue(parsed.aiSide)) {
      parsed.aiSide = undefined;
    }
    if (parsed.aiDifficulty !== undefined && !isValidAiDifficultyValue(parsed.aiDifficulty)) {
      parsed.aiDifficulty = undefined;
    }
    if (parsed.aiSide === undefined || parsed.aiDifficulty === undefined) {
      parsed.aiSide = undefined;
      parsed.aiDifficulty = undefined;
    }
    return parsed;
  } catch (e) {
    return null;
  }
}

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
