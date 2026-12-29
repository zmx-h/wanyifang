// [API 23+] 五子棋规则：完整对局 + 胜负判定 + 可选长连禁手（basic 级）
// 位置：entry/src/main/ets/core/rules/gomoku/GomokuRules.ets
// 禁手分级：off = 无禁手（>=5 连即胜）；basic = 黑棋长连(>=6)判负。
// 三三/四四禁手与假禁手递归判定留待 Phase 2。

import type { BaseGameState, GomokuState } from '../../model/GameState';
import { createPlaceMove } from '../../model/GameMove';
import type { GameMove } from '../../model/GameMove';
import { GameStatus, GameType, MoveFlag } from '../../model/GameTypes';
import type { GameConfig, GameResult, ValidationResult } from '../../model/GameTypes';
import type { GameRules } from '../IGameRules';
import type { IBoardTopology } from '../../topology/IBoardTopology';
import { RectTopology } from '../../topology/RectTopology';

export class GomokuRules implements GameRules<GomokuState> {
  readonly gameType: GameType = GameType.GOMOKU;
  readonly displayName: string = '五子棋';
  readonly minPlayers: number = 2;
  readonly maxPlayers: number = 2;

  static readonly EMPTY: number = -1;
  static readonly BLACK: number = 1;  // 先手方 side 0
  static readonly WHITE: number = 2;  // 后手方 side 1

  validateConfig(config: GameConfig): ValidationResult {
    if (config.boardSize < 9 || config.boardSize > 19) {
      const fail: ValidationResult = { valid: false, message: '棋盘尺寸需在 9~19 之间' };
      return fail;
    }
    const ok: ValidationResult = { valid: true, message: '' };
    return ok;
  }

  createTopology(config: GameConfig): IBoardTopology {
    return new RectTopology(config.boardSize, config.boardSize);
  }

  createInitialState(config: GameConfig): GomokuState {
    const size: number = config.boardSize;
    const board: number[] = [];
    for (let i: number = 0; i < size * size; i++) {
      board.push(GomokuRules.EMPTY);
    }
    const state: GomokuState = {
      gameType: GameType.GOMOKU,
      board: board,
      sideToMove: config.firstPlayer,
      halfMoveClock: 0,
      fullMoveNumber: 1,
      status: GameStatus.PLAYING,
      positionHistory: [],
      lastMoveNode: -1,
      stoneCount: 0
    };
    return state;
  }

  generateMoves(state: GomokuState, from: number): GameMove[] {
    return this.generateAllMoves(state);
  }

  generateAllMoves(state: GomokuState): GameMove[] {
    const moves: GameMove[] = [];
    if (state.status !== GameStatus.PLAYING) {
      return moves;
    }
    for (let i: number = 0; i < state.board.length; i++) {
      if (state.board[i] === GomokuRules.EMPTY) {
        moves.push(createPlaceMove(i));
      }
    }
    return moves;
  }

  isLegal(state: GomokuState, move: GameMove): boolean {
    if (state.status !== GameStatus.PLAYING) {
      return false;
    }
    if (move.to < 0 || move.to >= state.board.length) {
      return false;
    }
    return state.board[move.to] === GomokuRules.EMPTY;
  }

  getPieceSide(piece: number): number {
    if (piece === GomokuRules.BLACK) {
      return 0;
    }
    if (piece === GomokuRules.WHITE) {
      return 1;
    }
    return -1;
  }

  applyMove(state: GomokuState, move: GameMove): GomokuState {
    if (!this.isLegal(state, move)) {
      throw new Error(`非法走法: ${move.to}`);
    }
    const stone: number = this.stoneOf(state.sideToMove);
    const next: GomokuState = {
      gameType: state.gameType,
      board: state.board.slice(),
      sideToMove: 1 - state.sideToMove,
      halfMoveClock: state.halfMoveClock + 1,
      fullMoveNumber: state.fullMoveNumber + 1,
      status: state.status,
      positionHistory: state.positionHistory.slice(),
      lastMoveNode: move.to,
      stoneCount: state.stoneCount + 1
    };
    next.board[move.to] = stone;
    next.positionHistory.push(this.getPositionKey(next));

    const runLen: number = this.maxRunLength(next.board, move.to, stone);
    const isBlack: boolean = stone === GomokuRules.BLACK;

    if (runLen >= 5) {
      if (isBlack && this.isOverlineForbidden(state, runLen)) {
        // basic 禁手：黑棋长连(>=6)判负，白胜
        next.status = GameStatus.WHITE_WIN;
      } else {
        next.status = isBlack ? GameStatus.BLACK_WIN : GameStatus.WHITE_WIN;
      }
    } else if (next.stoneCount >= next.board.length) {
      next.status = GameStatus.DRAW;
    }
    return next;
  }

  getStatus(state: GomokuState): GameStatus {
    return state.status;
  }

  getResult(state: GomokuState): GameResult | null {
    if (state.status === GameStatus.PLAYING) {
      return null;
    }
    const winner: number = state.status === GameStatus.BLACK_WIN ? 0
      : (state.status === GameStatus.WHITE_WIN ? 1 : -1);
    const result: GameResult = {
      status: state.status,
      winner: winner,
      reason: state.status === GameStatus.DRAW ? 'board_full' : 'five_in_row',
      detail: state.status === GameStatus.DRAW ? '棋盘已满，和棋'
        : (state.status === GameStatus.WHITE_WIN && state.lastMoveNode >= 0
          && state.board[state.lastMoveNode] === GomokuRules.BLACK
          ? '黑棋长连禁手，白方获胜' : '连成五子')
    };
    return result;
  }

  toNotation(state: GomokuState, move: GameMove): string {
    const size: number = Math.round(Math.sqrt(state.board.length));
    const col: string = String.fromCharCode(65 + (move.to % size));
    const row: number = size - Math.floor(move.to / size);
    return `${col}${row}`;
  }

  getPositionKey(state: GomokuState): string {
    return state.board.join(',');
  }

  /** side -> 棋子编码 */
  stoneOf(side: number): number {
    return side === 0 ? GomokuRules.BLACK : GomokuRules.WHITE;
  }

  /** 是否启用 basic 长连禁手（由配置传入，M1 通过 config.forbiddenEnabled） */
  private isOverlineForbidden(state: GomokuState, runLen: number): boolean {
    // 通过 positionHistory 长度无法拿到 config，这里约定：
    // GameSessionVM 在创建 state 前已校验 config，禁手开关由 VM 侧
    // 通过 forbiddenEnabled 标记传入（见 GameSessionVM.forbiddenEnabled）。
    // 规则层保持纯函数：由调用方在 applyMove 前通过 setForbidden 开关注入。
    return runLen >= 6 && GomokuRules.forbiddenEnabledStatic;
  }

  /** 静态禁手开关（进程级，M2 将随 GameConfig 一起序列化到 state） */
  static forbiddenEnabledStatic: boolean = false;

  /** 以落点为中心，四方向最大连续长度 */
  maxRunLength(board: number[], node: number, stone: number): number {
    const size: number = Math.round(Math.sqrt(board.length));
    const row: number = Math.floor(node / size);
    const col: number = node % size;
    const dirs: number[][] = [[0, 1], [1, 0], [1, 1], [1, -1]];
    let best: number = 1;
    for (let d: number = 0; d < dirs.length; d++) {
      let count: number = 1;
      count += this.countDirection(board, size, row, col, dirs[d][0], dirs[d][1], stone);
      count += this.countDirection(board, size, row, col, -dirs[d][0], -dirs[d][1], stone);
      if (count > best) {
        best = count;
      }
    }
    return best;
  }

  private countDirection(board: number[], size: number, row: number, col: number,
    dr: number, dc: number, stone: number): number {
    let count: number = 0;
    let r: number = row + dr;
    let c: number = col + dc;
    while (r >= 0 && r < size && c >= 0 && c < size && board[r * size + c] === stone) {
      count++;
      r += dr;
      c += dc;
    }
    return count;
  }
}
