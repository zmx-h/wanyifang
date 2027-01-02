// [API 23+] 棋局状态模型：基础状态 + 各棋种扩展
// 位置：entry/src/main/ets/core/model/GameState.ets

import { GameStatus, GameType } from './GameTypes';

export interface BaseGameState {
  gameType: GameType;
  /** 长度 = topology.nodeCount；-1 表示空，其余为棋子编码 */
  board: number[];
  /** 0 = 先手方，1 = 后手方 */
  sideToMove: number;
  halfMoveClock: number;
  fullMoveNumber: number;
  status: GameStatus;
  /** 局面签名历史，用于重复局面判定 */
  positionHistory: string[];
}

export interface GomokuState extends BaseGameState {
  lastMoveNode: number;
  stoneCount: number;
  /** basic 长连禁手开关（随开局配置进入局面，保证 applyMove 纯函数性） */
  forbiddenEnabled: boolean;
  /** 最后一手触发的黑棋禁手类型（'overline'/'double_four'/'double_three'/'four_three'，仅终局记录用） */
  forbiddenType?: string;
}

// ---- 以下棋种状态在 M3~M6 中使用，此处先占位定义 ----

export interface XiangqiState extends BaseGameState {
  inCheck: boolean;
  continuousCheckCount: number;
  /** 上一次将军的一方（-1 表示无），用于连续将军计数 */
  lastCheckSide: number;
  /** 最近一手落点（UI 高亮用） */
  lastMoveNode: number;
  /** 被吃子总数（用于 halfMoveClock 重置判断） */
  capturedCount: number;
}

export interface ChessState extends BaseGameState {
  castlingRights: number;
  enPassantTarget: number;
  inCheck: boolean;
}

export interface GoState extends BaseGameState {
  koPoint: number;
  consecutivePasses: number;
  capturedByBlack: number;
  capturedByWhite: number;
  komi: number;
  boardSize: number;
  /** 数子阶段标记的死子节点（双 pass 终局时由规则启发式预标或数子确认写入；数子时按已提处理） */
  deadNodes?: number[];
  /** 与 positionHistory 逐项对齐的局面哈希（落子步记录、pass 记 -1），供全局同形（superko）快速比对 */
  positionHashes?: number[];
}

export interface CheckersState extends BaseGameState {
  homeCorners: number[];
  targetCorners: number[];
  playerCount: number;
  finishedOrder: number[];
  /** 终局补充原因：'blocked' = 无子可动判负（仅 2 人局） */
  endReason?: string;
  /** endReason='blocked' 时无子可动的一方 */
  blockedSide?: number;
}
