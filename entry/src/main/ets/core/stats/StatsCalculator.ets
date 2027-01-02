// [API 23+] 本机战绩纯逻辑：MatchStat 模型 + summarizeStats 聚合（只依赖 core，可 Node 单测）
// 位置：entry/src/main/ets/core/stats/StatsCalculator.ets
// 约定：
// - 无 I/O、无时间依赖、不修改入参；时间由调用方以 endedAt（毫秒时间戳）传入
// - winner 语义与 GameResult.winner 一致：0 = 先手方（五子/围棋黑、象棋红、国象白、跳棋座位 0），
//   1 = 后手方，-1（或其它值）= 和棋 / 未知；仅已结束（status !== PLAYING）的对局计入胜/负/和
// - 平均手数 / 平均用时按「已结束」对局计算，无已结束对局时为 0（不产生 NaN）
// - 各棋种统计按 GameType 枚举声明顺序输出（5 种始终全部输出，无对局为 0）

import { GameStatus, GameType } from '../model/GameTypes';
import type { GameRecord } from '../model/GameRecord';

export interface MatchStat {
  /** 与 GameRecord.id 一致（同一局自动保存 -> 终局更新同一行） */
  id: string;
  gameType: GameType;
  /** 'local' 本地同屏 / 'remote' 局域网联机 */
  mode: string;
  status: GameStatus;
  /** 0 = 先手胜，1 = 后手胜，-1 = 和棋或未知（与 GameResult.winner 一致） */
  winner: number;
  moveCount: number;
  durationMs: number;
  /** 结束（或最近一次更新）的毫秒时间戳 */
  endedAt: number;
}

export interface GameTypeStat {
  gameType: GameType;
  total: number;
  finished: number;
  firstWins: number;
  secondWins: number;
  draws: number;
  avgMoves: number;
  avgDurationMs: number;
  lastPlayedAt: number;
}

export interface StatsSummary {
  total: number;
  finished: number;
  playing: number;
  firstWins: number;
  secondWins: number;
  draws: number;
  avgMoves: number;
  avgDurationMs: number;
  byGameType: GameTypeStat[];
  /** 最近 5 局，按 endedAt 倒序 */
  recent: MatchStat[];
}

/** 最近对局展示条数 */
export const RECENT_LIMIT: number = 5;

/** GameType 枚举声明顺序（各棋种统计固定按此顺序输出） */
export const GAME_TYPE_ORDER: GameType[] = [
  GameType.XIANGQI,
  GameType.CHESS,
  GameType.GOMOKU,
  GameType.GO,
  GameType.CHINESE_CHECKERS
];

const STATUS_VALUES: string[] = [
  GameStatus.PLAYING,
  GameStatus.RED_WIN,
  GameStatus.BLACK_WIN,
  GameStatus.WHITE_WIN,
  GameStatus.DRAW,
  GameStatus.PENDING_SCORING,
  GameStatus.ABORTED
];

/** 字符串是否为合法棋种枚举值 */
export function isGameTypeValue(value: string): boolean {
  if (typeof value !== 'string') {
    return false;
  }
  for (let i: number = 0; i < GAME_TYPE_ORDER.length; i++) {
    if (GAME_TYPE_ORDER[i] === value) {
      return true;
    }
  }
  return false;
}

/** 字符串是否为合法对局状态枚举值 */
export function isGameStatusValue(value: string): boolean {
  if (typeof value !== 'string') {
    return false;
  }
  for (let i: number = 0; i < STATUS_VALUES.length; i++) {
    if (STATUS_VALUES[i] === value) {
      return true;
    }
  }
  return false;
}

/** 是否为合法的 MatchStat 条目（脏数据直接跳过，绝不抛出） */
function isValidMatch(item: MatchStat | null | undefined): boolean {
  if (item === null || item === undefined || typeof item !== 'object') {
    return false;
  }
  if (typeof item.id !== 'string' || item.id.length === 0) {
    return false;
  }
  if (!isGameTypeValue(item.gameType)) {
    return false;
  }
  if (!isGameStatusValue(item.status)) {
    return false;
  }
  if (typeof item.moveCount !== 'number' || !Number.isFinite(item.moveCount)) {
    return false;
  }
  if (typeof item.durationMs !== 'number' || !Number.isFinite(item.durationMs)) {
    return false;
  }
  if (typeof item.endedAt !== 'number' || !Number.isFinite(item.endedAt)) {
    return false;
  }
  return true;
}

/** 归一化数值：非法/负数按 0，非有限 winner 按 -1（不修改原对象，返回新对象） */
function normalizeMatch(item: MatchStat): MatchStat {
  const moveCount: number = item.moveCount > 0 ? Math.floor(item.moveCount) : 0;
  const durationMs: number = item.durationMs > 0 ? Math.round(item.durationMs) : 0;
  const endedAt: number = item.endedAt > 0 ? item.endedAt : 0;
  let winner: number = -1;
  if (typeof item.winner === 'number' && Number.isFinite(item.winner)) {
    winner = Math.floor(item.winner);
  }
  const mode: string = typeof item.mode === 'string' ? item.mode : '';
  const out: MatchStat = {
    id: item.id,
    gameType: item.gameType,
    mode: mode,
    status: item.status,
    winner: winner,
    moveCount: moveCount,
    durationMs: durationMs,
    endedAt: endedAt
  };
  return out;
}

interface TypeAcc {
  gameType: GameType;
  total: number;
  finished: number;
  firstWins: number;
  secondWins: number;
  draws: number;
  moveSum: number;
  durSum: number;
  lastPlayedAt: number;
}

function newAcc(gameType: GameType): TypeAcc {
  const acc: TypeAcc = {
    gameType: gameType,
    total: 0,
    finished: 0,
    firstWins: 0,
    secondWins: 0,
    draws: 0,
    moveSum: 0,
    durSum: 0,
    lastPlayedAt: 0
  };
  return acc;
}

function findAcc(accs: TypeAcc[], gameType: GameType): TypeAcc | null {
  for (let i: number = 0; i < accs.length; i++) {
    if (accs[i].gameType === gameType) {
      return accs[i];
    }
  }
  return null;
}

function accumMatch(acc: TypeAcc, m: MatchStat): void {
  acc.total++;
  if (m.endedAt > acc.lastPlayedAt) {
    acc.lastPlayedAt = m.endedAt;
  }
  if (m.status === GameStatus.PLAYING) {
    return;
  }
  acc.finished++;
  acc.moveSum += m.moveCount;
  acc.durSum += m.durationMs;
  if (m.winner === 0) {
    acc.firstWins++;
  } else if (m.winner === 1) {
    acc.secondWins++;
  } else {
    acc.draws++;
  }
}

/**
 * 聚合本机战绩：
 * - 过滤非法项（缺 id / 未知棋种或状态 / 数值非法），不修改入参
 * - 胜/负/和仅统计已结束对局；平均手数/平均用时按已结束对局取整
 * - recent 取最近的 RECENT_LIMIT 局（按 endedAt 倒序，稳定）
 */
export function summarizeStats(list: MatchStat[]): StatsSummary {
  const accs: TypeAcc[] = [];
  for (let i: number = 0; i < GAME_TYPE_ORDER.length; i++) {
    accs.push(newAcc(GAME_TYPE_ORDER[i]));
  }
  const valid: MatchStat[] = [];
  if (Array.isArray(list)) {
    for (let i: number = 0; i < list.length; i++) {
      const raw: MatchStat | null | undefined = list[i];
      if (!isValidMatch(raw)) {
        continue;
      }
      const item: MatchStat | null | undefined = raw;
      if (item === null || item === undefined) {
        continue;
      }
      const m: MatchStat = normalizeMatch(item);
      valid.push(m);
      const acc: TypeAcc | null = findAcc(accs, m.gameType);
      if (acc !== null) {
        accumMatch(acc, m);
      }
    }
  }

  let total: number = 0;
  let finished: number = 0;
  let playing: number = 0;
  let firstWins: number = 0;
  let secondWins: number = 0;
  let draws: number = 0;
  let moveSum: number = 0;
  let durSum: number = 0;

  const byGameType: GameTypeStat[] = [];
  for (let i: number = 0; i < accs.length; i++) {
    const a: TypeAcc = accs[i];
    total += a.total;
    finished += a.finished;
    firstWins += a.firstWins;
    secondWins += a.secondWins;
    draws += a.draws;
    moveSum += a.moveSum;
    durSum += a.durSum;
    const stat: GameTypeStat = {
      gameType: a.gameType,
      total: a.total,
      finished: a.finished,
      firstWins: a.firstWins,
      secondWins: a.secondWins,
      draws: a.draws,
      avgMoves: a.finished > 0 ? Math.round(a.moveSum / a.finished) : 0,
      avgDurationMs: a.finished > 0 ? Math.round(a.durSum / a.finished) : 0,
      lastPlayedAt: a.lastPlayedAt
    };
    byGameType.push(stat);
  }
  playing = total - finished;

  // 最近 5 局：拷贝数组后按 endedAt 倒序（不改入参数组）
  const sorted: MatchStat[] = valid.slice();
  sorted.sort((a: MatchStat, b: MatchStat): number => b.endedAt - a.endedAt);
  const recent: MatchStat[] = sorted.slice(0, RECENT_LIMIT);

  const summary: StatsSummary = {
    total: total,
    finished: finished,
    playing: playing,
    firstWins: firstWins,
    secondWins: secondWins,
    draws: draws,
    avgMoves: finished > 0 ? Math.round(moveSum / finished) : 0,
    avgDurationMs: finished > 0 ? Math.round(durSum / finished) : 0,
    byGameType: byGameType,
    recent: recent
  };
  return summary;
}

/**
 * 从存档记录派生一条战绩（供 StatsRepo 回填与 ArchiveService 入库共用）
 * - 时长取 totalElapsedMs（各步耗时之和），endedAt 取 updatedAt（旧记录无独立结束时间字段，终局落盘时即结束时刻）
 * - 坏记录返回 null，不抛异常
 */
export function matchStatFromRecord(record: GameRecord | null | undefined, mode: string): MatchStat | null {
  if (record === null || record === undefined || typeof record !== 'object') {
    return null;
  }
  if (typeof record.id !== 'string' || record.id.length === 0) {
    return null;
  }
  if (record.config === null || record.config === undefined || typeof record.config !== 'object') {
    return null;
  }
  const gameTypeRaw: string = record.config.gameType;
  if (!isGameTypeValue(gameTypeRaw)) {
    return null;
  }
  const statusRaw: string = record.status;
  if (!isGameStatusValue(statusRaw)) {
    return null;
  }
  const moveCount: number = Array.isArray(record.moves) ? record.moves.length : 0;
  let durationMs: number = 0;
  if (typeof record.totalElapsedMs === 'number' && Number.isFinite(record.totalElapsedMs)
    && record.totalElapsedMs > 0) {
    durationMs = Math.round(record.totalElapsedMs);
  }
  let endedAt: number = 0;
  if (typeof record.updatedAt === 'number' && Number.isFinite(record.updatedAt) && record.updatedAt > 0) {
    endedAt = Math.round(record.updatedAt);
  } else if (typeof record.createdAt === 'number' && Number.isFinite(record.createdAt) && record.createdAt > 0) {
    endedAt = Math.round(record.createdAt);
  }
  let winner: number = -1;
  if (record.result !== null && record.result !== undefined && typeof record.result === 'object') {
    if (typeof record.result.winner === 'number' && Number.isFinite(record.result.winner)) {
      winner = Math.floor(record.result.winner);
    }
  }
  const safeMode: string = typeof mode === 'string' && mode.length > 0 ? mode : 'local';
  const stat: MatchStat = {
    id: record.id,
    gameType: gameTypeRaw as GameType,
    mode: safeMode,
    status: statusRaw as GameStatus,
    winner: winner,
    moveCount: moveCount,
    durationMs: durationMs,
    endedAt: endedAt
  };
  return stat;
}
