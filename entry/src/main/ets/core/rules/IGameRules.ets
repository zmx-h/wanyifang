// [API 23+] 棋种规则统一接口（核心契约）
// 位置：entry/src/main/ets/core/rules/IGameRules.ets

import type { BaseGameState } from '../model/GameState';
import type { GameMove } from '../model/GameMove';
import { GameStatus, GameType } from '../model/GameTypes';
import type { GameConfig, GameResult, ValidationResult } from '../model/GameTypes';
import type { IBoardTopology } from '../topology/IBoardTopology';

export interface GameRules<S extends BaseGameState> {
  readonly gameType: GameType;
  readonly displayName: string;
  readonly minPlayers: number;
  readonly maxPlayers: number;

  validateConfig(config: GameConfig): ValidationResult;
  createTopology(config: GameConfig): IBoardTopology;
  createInitialState(config: GameConfig): S;

  /** 指定起点的合法走法（UI 高亮用）；放置类棋种忽略 from */
  generateMoves(state: S, from: number): GameMove[];
  /** 当前方全部合法走法（AI / 终局判定用） */
  generateAllMoves(state: S): GameMove[];

  isLegal(state: S, move: GameMove): boolean;

  /** 棋子所属方（0/1），空位或未知返回 -1。用于 UI 判断点击是否选中己方棋子 */
  getPieceSide(piece: number): number;

  /** 纯函数：返回新状态，不修改入参 */
  applyMove(state: S, move: GameMove): S;

  getStatus(state: S): GameStatus;
  getResult(state: S): GameResult | null;

  toNotation(state: S, move: GameMove): string;
  getPositionKey(state: S): string;
}
