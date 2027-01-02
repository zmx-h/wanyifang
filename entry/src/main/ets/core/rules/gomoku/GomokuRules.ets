// [API 23+] 五子棋规则：完整对局 + 胜负判定 + 可选黑棋禁手（连珠口径的近似实现）
// 位置：entry/src/main/ets/core/rules/gomoku/GomokuRules.ets
// 禁手分级：off = 无禁手（>=5 连即胜）；basic = 黑棋禁手（长连 / 三三 / 四四 / 四三）判负。
//   禁手为近似实现：活三按「存在一手可成活四」的保守判定，不递归展开后续变化（README 已注明）。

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
      stoneCount: 0,
      forbiddenEnabled: config.forbiddenEnabled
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
    const isBlack: boolean = stone === GomokuRules.BLACK;
    // 黑棋禁手（仅 forbiddenEnabled 时生效）：长连 / 双四 / 双三 / 四三，按连珠规则判黑负（白胜）
    const forbiddenType: string = isBlack && state.forbiddenEnabled
      ? this.isForbiddenMove(state, move.to) : 'none';
    const next: GomokuState = {
      gameType: state.gameType,
      board: state.board.slice(),
      sideToMove: 1 - state.sideToMove,
      halfMoveClock: state.halfMoveClock + 1,
      fullMoveNumber: state.fullMoveNumber + 1,
      status: state.status,
      positionHistory: state.positionHistory.slice(),
      lastMoveNode: move.to,
      stoneCount: state.stoneCount + 1,
      forbiddenEnabled: state.forbiddenEnabled
    };
    next.board[move.to] = stone;
    next.positionHistory.push(this.getPositionKey(next));

    const runLen: number = this.maxRunLength(next.board, move.to, stone);

    if (runLen >= 5) {
      if (isBlack && forbiddenType !== 'none') {
        // 黑棋禁手判负（含长连 overline），白胜
        next.status = GameStatus.WHITE_WIN;
        next.forbiddenType = forbiddenType;
      } else {
        next.status = isBlack ? GameStatus.BLACK_WIN : GameStatus.WHITE_WIN;
      }
    } else if (forbiddenType !== 'none' && isBlack) {
      // 未成五但触发的禁手（双三 / 双四 / 四三）：黑负白胜
      next.status = GameStatus.WHITE_WIN;
      next.forbiddenType = forbiddenType;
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
    const forbiddenDetail: string = state.forbiddenType !== undefined
      ? `黑棋禁手（${GomokuRules.forbiddenTypeName(state.forbiddenType)}），白方获胜`
      : '黑棋禁手，白方获胜';
    const result: GameResult = {
      status: state.status,
      winner: winner,
      reason: state.status === GameStatus.DRAW ? 'board_full' : 'five_in_row',
      detail: state.status === GameStatus.DRAW ? '棋盘已满，和棋'
        : (state.status === GameStatus.WHITE_WIN && state.lastMoveNode >= 0
          && state.board[state.lastMoveNode] === GomokuRules.BLACK
          ? forbiddenDetail : '连成五子')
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

  /**
   * 黑棋禁手判定（纯函数，近似实现；仅 forbiddenEnabled=true 时对黑方生效）：
   *   - overline 长连：落子形成 >= 6 连；
   *   - double_four 双四：本手同时形成 >= 2 个「四」（四 = 该方向上存在一手成五点，含冲四与活四）；
   *   - double_three 双三：本手同时形成 >= 2 个「活三」（活三 = 存在一手可成活四 0 1111 0 的三，近似口径）；
   *   - four_three 四三：本手同时形成 >= 1 个四且 >= 1 个活三。
   * 只检查本手新形成的 4 个方向线，不递归展开后续变化；假活三等复杂场景保守漏判（宁漏勿误）。
   * 返回 'none' | 'overline' | 'double_four' | 'double_three' | 'four_three'。
   */
  isForbiddenMove(state: GomokuState, node: number): string {
    if (!state.forbiddenEnabled || state.sideToMove !== 0) {
      return 'none';
    }
    if (node < 0 || node >= state.board.length || state.board[node] !== GomokuRules.EMPTY) {
      return 'none';
    }
    const size: number = Math.round(Math.sqrt(state.board.length));
    if (size < 5 || size * size !== state.board.length) {
      return 'none';
    }
    const nextBoard: number[] = state.board.slice();
    nextBoard[node] = GomokuRules.BLACK;
    const runLen: number = this.maxRunLength(nextBoard, node, GomokuRules.BLACK);
    if (runLen >= 6) {
      return 'overline';
    }
    if (runLen === 5) {
      return 'none'; // 成五即胜，不是禁手
    }
    const dirs: number[][] = [[0, 1], [1, 0], [1, 1], [1, -1]];
    const row: number = Math.floor(node / size);
    const col: number = node % size;
    let fours: number = 0;
    let openThrees: number = 0;
    const dirIsFour: boolean[] = [false, false, false, false];
    for (let d: number = 0; d < dirs.length; d++) {
      const line: number[] = GomokuRules.buildLine(nextBoard, size, row, col,
        dirs[d][0], dirs[d][1]);
      if (GomokuRules.lineHasFivePoint(line)) {
        dirIsFour[d] = true;
        fours++;
      }
    }
    for (let d: number = 0; d < dirs.length; d++) {
      if (dirIsFour[d]) {
        continue; // 已成四的方向不再计活三
      }
      const line: number[] = GomokuRules.buildLine(nextBoard, size, row, col,
        dirs[d][0], dirs[d][1]);
      if (GomokuRules.lineHasOpenFourPoint(line)) {
        openThrees++;
      }
    }
    if (fours >= 2) {
      return 'double_four';
    }
    if (fours >= 1 && openThrees >= 1) {
      return 'four_three';
    }
    if (openThrees >= 2) {
      return 'double_three';
    }
    return 'none';
  }

  /** 禁手类型中文名 */
  static forbiddenTypeName(type: string): string {
    if (type === 'overline') {
      return '长连';
    }
    if (type === 'double_four') {
      return '四四';
    }
    if (type === 'double_three') {
      return '三三';
    }
    if (type === 'four_three') {
      return '四三';
    }
    return type;
  }

  /** 以 (row, col) 为中心沿 (dr, dc) 取 ±5 的线串：0 空 / 1 黑 / 2 阻挡（越界或白子） */
  private static buildLine(board: number[], size: number, row: number, col: number,
    dr: number, dc: number): number[] {
    const line: number[] = [];
    for (let k: number = -5; k <= 5; k++) {
      if (k === 0) {
        line.push(1);
        continue;
      }
      const r: number = row + dr * k;
      const c: number = col + dc * k;
      if (r < 0 || r >= size || c < 0 || c >= size) {
        line.push(2);
        continue;
      }
      const v: number = board[r * size + c];
      if (v === GomokuRules.EMPTY) {
        line.push(0);
      } else if (v === GomokuRules.BLACK) {
        line.push(1);
      } else {
        line.push(2);
      }
    }
    return line;
  }

  /** 线串上是否存在一手成五点（即已构成「四」：某 5 窗口 4 黑 1 空，补空即五连） */
  private static lineHasFivePoint(line: number[]): boolean {
    for (let e: number = 0; e < line.length; e++) {
      if (line[e] !== 0) {
        continue;
      }
      line[e] = 1;
      let hit: boolean = false;
      for (let s: number = 0; s + 5 <= line.length; s++) {
        let all: boolean = true;
        for (let k: number = 0; k < 5; k++) {
          if (line[s + k] !== 1) {
            all = false;
            break;
          }
        }
        if (all) {
          hit = true;
          break;
        }
      }
      line[e] = 0;
      if (hit) {
        return true;
      }
    }
    return false;
  }

  /** 线串上是否存在一手成「活四」的点（0 1 1 1 1 0，近似活三判定） */
  private static lineHasOpenFourPoint(line: number[]): boolean {
    for (let e: number = 0; e < line.length; e++) {
      if (line[e] !== 0) {
        continue;
      }
      line[e] = 1;
      let hit: boolean = false;
      for (let s: number = 0; s + 6 <= line.length; s++) {
        if (line[s] === 0 && line[s + 1] === 1 && line[s + 2] === 1
          && line[s + 3] === 1 && line[s + 4] === 1 && line[s + 5] === 0) {
          hit = true;
          break;
        }
      }
      line[e] = 0;
      if (hit) {
        return true;
      }
    }
    return false;
  }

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
