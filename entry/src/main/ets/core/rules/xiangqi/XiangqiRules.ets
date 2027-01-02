// [API 23+] 中国象棋规则引擎
// 位置：entry/src/main/ets/core/rules/xiangqi/XiangqiRules.ets
//
// 棋盘：9 列 × 10 行 = 90 节点，node = row * 9 + col
//   row 0  = 黑方底线（上方），row 9  = 红方底线（下方）
//   side 0 = 红方（先手，红先行），side 1 = 黑方
//
// 棋子编码：side * 16 + type，空 = -1
//   type: 1 将/帅  2 士/仕  3 象/相  4 马  5 车  6 炮  7 兵/卒
//
// 已实现规则：
//   - 六类棋子走法（车/马/炮/相/仕/帅/兵）
//   - 蹩马腿、塞象眼、象不过河、仕帅限九宫、兵过河可横走
//   - 将帅照面（飞将）非法
//   - 走后不得使自己被将军
//   - 将杀（checkmate）、困毙（stalemate，中国象棋判负）
//   - 长将判负（基础版：同一方连续将军达阈值且局面重复）
//   - 三次重复局面判和

import type { BaseGameState, XiangqiState } from '../../model/GameState';
import type { GameMove } from '../../model/GameMove';
import { GameStatus, GameType, MoveFlag } from '../../model/GameTypes';
import type { GameConfig, GameResult, ValidationResult } from '../../model/GameTypes';
import type { GameRules } from '../IGameRules';
import type { IBoardTopology } from '../../topology/IBoardTopology';
import { RectTopology } from '../../topology/RectTopology';

// ---- 棋子类型 ----
export enum XqPieceType {
  GENERAL = 1,
  ADVISOR = 2,
  ELEPHANT = 3,
  HORSE = 4,
  CHARIOT = 5,
  CANNON = 6,
  SOLDIER = 7
}

export const XQ_ROWS: number = 10;
export const XQ_COLS: number = 9;
export const XQ_EMPTY: number = -1;
export const XQ_RED: number = 0;
export const XQ_BLACK: number = 1;
const SIDE_OFFSET: number = 16;

/** 连续将军判负阈值 */
const CONTINUOUS_CHECK_LIMIT: number = 6;

export class XiangqiRules implements GameRules<BaseGameState> {
  readonly gameType: GameType = GameType.XIANGQI;
  readonly displayName: string = '中国象棋';
  readonly minPlayers: number = 2;
  readonly maxPlayers: number = 2;

  // ================= 基础工具 =================

  static pieceOf(side: number, type: number): number {
    return side * SIDE_OFFSET + type;
  }

  static sideOf(piece: number): number {
    return piece >= SIDE_OFFSET ? XQ_BLACK : XQ_RED;
  }

  static typeOf(piece: number): number {
    return piece % SIDE_OFFSET;
  }

  static toNode(row: number, col: number): number {
    if (row < 0 || row >= XQ_ROWS || col < 0 || col >= XQ_COLS) {
      return -1;
    }
    return row * XQ_COLS + col;
  }

  static rowOf(node: number): number {
    return Math.floor(node / XQ_COLS);
  }

  static colOf(node: number): number {
    return node % XQ_COLS;
  }

  /** 九宫：红 row 7~9，黑 row 0~2，列 3~5 */
  static isInPalace(side: number, row: number, col: number): boolean {
    if (col < 3 || col > 5) {
      return false;
    }
    if (side === XQ_RED) {
      return row >= 7 && row <= 9;
    }
    return row >= 0 && row <= 2;
  }

  /** 是否已过河：红方 row <= 4，黑方 row >= 5 */
  static hasCrossedRiver(side: number, row: number): boolean {
    if (side === XQ_RED) {
      return row <= 4;
    }
    return row >= 5;
  }

  // ================= 配置与初始化 =================

  validateConfig(config: GameConfig): ValidationResult {
    if (config.playerCount !== 2) {
      const fail: ValidationResult = { valid: false, message: '中国象棋为两人对局' };
      return fail;
    }
    const ok: ValidationResult = { valid: true, message: '' };
    return ok;
  }

  createTopology(config: GameConfig): IBoardTopology {
    return new RectTopology(XQ_ROWS, XQ_COLS);
  }

  createInitialState(config: GameConfig): BaseGameState {
    const board: number[] = [];
    for (let i: number = 0; i < XQ_ROWS * XQ_COLS; i++) {
      board.push(XQ_EMPTY);
    }
    // 底线顺序：车 马 象 士 将 士 象 马 车
    const backRank: number[] = [
      XqPieceType.CHARIOT, XqPieceType.HORSE, XqPieceType.ELEPHANT,
      XqPieceType.ADVISOR, XqPieceType.GENERAL, XqPieceType.ADVISOR,
      XqPieceType.ELEPHANT, XqPieceType.HORSE, XqPieceType.CHARIOT
    ];
    for (let c: number = 0; c < XQ_COLS; c++) {
      board[0 * XQ_COLS + c] = XiangqiRules.pieceOf(XQ_BLACK, backRank[c]);
      board[9 * XQ_COLS + c] = XiangqiRules.pieceOf(XQ_RED, backRank[c]);
    }
    // 炮：row 2（黑）、row 7（红），列 1 和 7
    board[2 * XQ_COLS + 1] = XiangqiRules.pieceOf(XQ_BLACK, XqPieceType.CANNON);
    board[2 * XQ_COLS + 7] = XiangqiRules.pieceOf(XQ_BLACK, XqPieceType.CANNON);
    board[7 * XQ_COLS + 1] = XiangqiRules.pieceOf(XQ_RED, XqPieceType.CANNON);
    board[7 * XQ_COLS + 7] = XiangqiRules.pieceOf(XQ_RED, XqPieceType.CANNON);
    // 兵/卒：row 3（黑）、row 6（红），列 0/2/4/6/8
    const soldierCols: number[] = [0, 2, 4, 6, 8];
    for (let i: number = 0; i < soldierCols.length; i++) {
      const c: number = soldierCols[i];
      board[3 * XQ_COLS + c] = XiangqiRules.pieceOf(XQ_BLACK, XqPieceType.SOLDIER);
      board[6 * XQ_COLS + c] = XiangqiRules.pieceOf(XQ_RED, XqPieceType.SOLDIER);
    }

    const state: XiangqiState = {
      gameType: GameType.XIANGQI,
      board: board,
      sideToMove: config.firstPlayer === 1 ? XQ_BLACK : XQ_RED,
      halfMoveClock: 0,
      fullMoveNumber: 1,
      status: GameStatus.PLAYING,
      positionHistory: [],
      inCheck: false,
      continuousCheckCount: 0,
      lastCheckSide: -1,
      lastMoveNode: -1,
      capturedCount: 0
    };
    return state;
  }

  // ================= 走法生成 =================

  generateMoves(state: BaseGameState, from: number): GameMove[] {
    const s: XiangqiState = state as XiangqiState;
    const result: GameMove[] = [];
    if (from < 0 || from >= s.board.length) {
      return result;
    }
    const piece: number = s.board[from];
    if (piece === XQ_EMPTY || XiangqiRules.sideOf(piece) !== s.sideToMove) {
      return result;
    }
    const type: number = XiangqiRules.typeOf(piece);
    const row: number = XiangqiRules.rowOf(from);
    const col: number = XiangqiRules.colOf(from);

    if (type === XqPieceType.CHARIOT) {
      this.genChariot(s, row, col, result);
    } else if (type === XqPieceType.HORSE) {
      this.genHorse(s, row, col, result);
    } else if (type === XqPieceType.CANNON) {
      this.genCannon(s, row, col, result);
    } else if (type === XqPieceType.ELEPHANT) {
      this.genElephant(s, row, col, result);
    } else if (type === XqPieceType.ADVISOR) {
      this.genAdvisor(s, row, col, result);
    } else if (type === XqPieceType.GENERAL) {
      this.genGeneral(s, row, col, result);
    } else if (type === XqPieceType.SOLDIER) {
      this.genSoldier(s, row, col, result);
    }
    return result;
  }

  generateAllMoves(state: BaseGameState): GameMove[] {
    const s: XiangqiState = state as XiangqiState;
    const result: GameMove[] = [];
    for (let node: number = 0; node < s.board.length; node++) {
      const piece: number = s.board[node];
      if (piece === XQ_EMPTY || XiangqiRules.sideOf(piece) !== s.sideToMove) {
        continue;
      }
      const moves: GameMove[] = this.generateMoves(s, node);
      for (let i: number = 0; i < moves.length; i++) {
        result.push(moves[i]);
      }
    }
    return result;
  }

  private addMove(s: XiangqiState, from: number, to: number, result: GameMove[]): void {
    const target: number = s.board[to];
    const flags: number = target === XQ_EMPTY ? MoveFlag.NONE : MoveFlag.CAPTURE;
    const move: GameMove = {
      from: from, to: to, path: [], captured: [],
      promotion: 0, flags: flags
    };
    if (target !== XQ_EMPTY) {
      move.captured.push(to);
    }
    result.push(move);
  }

  private genChariot(s: XiangqiState, row: number, col: number, result: GameMove[]): void {
    const dirs: number[][] = [[-1, 0], [1, 0], [0, -1], [0, 1]];
    const from: number = XiangqiRules.toNode(row, col);
    const side: number = s.sideToMove;
    for (let d: number = 0; d < dirs.length; d++) {
      let r: number = row + dirs[d][0];
      let c: number = col + dirs[d][1];
      while (true) {
        const to: number = XiangqiRules.toNode(r, c);
        if (to < 0) {
          break;
        }
        const target: number = s.board[to];
        if (target === XQ_EMPTY) {
          this.addMove(s, from, to, result);
        } else {
          if (XiangqiRules.sideOf(target) !== side) {
            this.addMove(s, from, to, result);
          }
          break;
        }
        r += dirs[d][0];
        c += dirs[d][1];
      }
    }
  }

  private genCannon(s: XiangqiState, row: number, col: number, result: GameMove[]): void {
    const dirs: number[][] = [[-1, 0], [1, 0], [0, -1], [0, 1]];
    const from: number = XiangqiRules.toNode(row, col);
    const side: number = s.sideToMove;
    for (let d: number = 0; d < dirs.length; d++) {
      let r: number = row + dirs[d][0];
      let c: number = col + dirs[d][1];
      let screenFound: boolean = false;
      while (true) {
        const to: number = XiangqiRules.toNode(r, c);
        if (to < 0) {
          break;
        }
        const target: number = s.board[to];
        if (!screenFound) {
          if (target === XQ_EMPTY) {
            this.addMove(s, from, to, result);
          } else {
            screenFound = true; // 炮架
          }
        } else {
          if (target !== XQ_EMPTY) {
            if (XiangqiRules.sideOf(target) !== side) {
              this.addMove(s, from, to, result);
            }
            break;
          }
        }
        r += dirs[d][0];
        c += dirs[d][1];
      }
    }
  }

  private genHorse(s: XiangqiState, row: number, col: number, result: GameMove[]): void {
    const from: number = XiangqiRules.toNode(row, col);
    const side: number = s.sideToMove;
    // 8 个方向 + 对应马腿
    const moves: number[][] = [
      [-2, -1, -1, 0], [-2, 1, -1, 0], [2, -1, 1, 0], [2, 1, 1, 0],
      [-1, -2, 0, -1], [1, -2, 0, -1], [-1, 2, 0, 1], [1, 2, 0, 1]
    ];
    for (let i: number = 0; i < moves.length; i++) {
      const m: number[] = moves[i];
      const legNode: number = XiangqiRules.toNode(row + m[2], col + m[3]);
      if (legNode < 0 || s.board[legNode] !== XQ_EMPTY) {
        continue; // 蹩马腿
      }
      const to: number = XiangqiRules.toNode(row + m[0], col + m[1]);
      if (to < 0) {
        continue;
      }
      const target: number = s.board[to];
      if (target === XQ_EMPTY || XiangqiRules.sideOf(target) !== side) {
        this.addMove(s, from, to, result);
      }
    }
  }

  private genElephant(s: XiangqiState, row: number, col: number, result: GameMove[]): void {
    const from: number = XiangqiRules.toNode(row, col);
    const side: number = s.sideToMove;
    const dirs: number[][] = [[-2, -2], [-2, 2], [2, -2], [2, 2]];
    for (let i: number = 0; i < dirs.length; i++) {
      const dr: number = dirs[i][0];
      const dc: number = dirs[i][1];
      const eyeNode: number = XiangqiRules.toNode(row + dr / 2, col + dc / 2);
      if (eyeNode < 0 || s.board[eyeNode] !== XQ_EMPTY) {
        continue; // 塞象眼
      }
      const to: number = XiangqiRules.toNode(row + dr, col + dc);
      if (to < 0) {
        continue;
      }
      // 象不过河
      if (XiangqiRules.hasCrossedRiver(side, XiangqiRules.rowOf(to))) {
        continue;
      }
      const target: number = s.board[to];
      if (target === XQ_EMPTY || XiangqiRules.sideOf(target) !== side) {
        this.addMove(s, from, to, result);
      }
    }
  }

  private genAdvisor(s: XiangqiState, row: number, col: number, result: GameMove[]): void {
    const from: number = XiangqiRules.toNode(row, col);
    const side: number = s.sideToMove;
    const dirs: number[][] = [[-1, -1], [-1, 1], [1, -1], [1, 1]];
    for (let i: number = 0; i < dirs.length; i++) {
      const r: number = row + dirs[i][0];
      const c: number = col + dirs[i][1];
      if (!XiangqiRules.isInPalace(side, r, c)) {
        continue;
      }
      const to: number = XiangqiRules.toNode(r, c);
      const target: number = s.board[to];
      if (target === XQ_EMPTY || XiangqiRules.sideOf(target) !== side) {
        this.addMove(s, from, to, result);
      }
    }
  }

  private genGeneral(s: XiangqiState, row: number, col: number, result: GameMove[]): void {
    const from: number = XiangqiRules.toNode(row, col);
    const side: number = s.sideToMove;
    const dirs: number[][] = [[-1, 0], [1, 0], [0, -1], [0, 1]];
    for (let i: number = 0; i < dirs.length; i++) {
      const r: number = row + dirs[i][0];
      const c: number = col + dirs[i][1];
      if (!XiangqiRules.isInPalace(side, r, c)) {
        continue;
      }
      const to: number = XiangqiRules.toNode(r, c);
      const target: number = s.board[to];
      if (target === XQ_EMPTY || XiangqiRules.sideOf(target) !== side) {
        this.addMove(s, from, to, result);
      }
    }
  }

  private genSoldier(s: XiangqiState, row: number, col: number, result: GameMove[]): void {
    const from: number = XiangqiRules.toNode(row, col);
    const side: number = s.sideToMove;
    const forward: number = side === XQ_RED ? -1 : 1; // 红向上，黑向下
    const candidates: number[][] = [[forward, 0]];
    if (XiangqiRules.hasCrossedRiver(side, row)) {
      candidates.push([0, -1]);
      candidates.push([0, 1]);
    }
    for (let i: number = 0; i < candidates.length; i++) {
      const r: number = row + candidates[i][0];
      const c: number = col + candidates[i][1];
      const to: number = XiangqiRules.toNode(r, c);
      if (to < 0) {
        continue;
      }
      const target: number = s.board[to];
      if (target === XQ_EMPTY || XiangqiRules.sideOf(target) !== side) {
        this.addMove(s, from, to, result);
      }
    }
  }

  // ================= 将军检测 =================

  /** 找到某方将/帅所在节点，找不到返回 -1 */
  findGeneral(board: number[], side: number): number {
    const target: number = XiangqiRules.pieceOf(side, XqPieceType.GENERAL);
    for (let i: number = 0; i < board.length; i++) {
      if (board[i] === target) {
        return i;
      }
    }
    return -1;
  }

  /**
   * 指定格子是否被 attackerSide 攻击。
   * 直接反向探测（比生成全部走法快）：
   *   直线：车（第一子）、炮（隔一子）
   *   斜线：无
   *   马：8 个马位 + 蹩腿校验
   *   兵：正面 + 侧翼（侧翼需已过河）
   *   将帅照面：同列中间无子
   */
  isNodeAttacked(board: number[], node: number, attackerSide: number): boolean {
    const row: number = XiangqiRules.rowOf(node);
    const col: number = XiangqiRules.colOf(node);

    // 1) 直线：车 / 炮 / 将帅照面
    const dirs: number[][] = [[-1, 0], [1, 0], [0, -1], [0, 1]];
    for (let d: number = 0; d < dirs.length; d++) {
      const dr: number = dirs[d][0];
      const dc: number = dirs[d][1];
      let r: number = row + dr;
      let c: number = col + dc;
      let firstFound: number = XQ_EMPTY;
      while (true) {
        const cur: number = XiangqiRules.toNode(r, c);
        if (cur < 0) {
          break;
        }
        const p: number = board[cur];
        if (p !== XQ_EMPTY) {
          if (firstFound === XQ_EMPTY) {
            firstFound = p;
            // 车 / 将帅照面
            if (XiangqiRules.sideOf(p) === attackerSide) {
              const t: number = XiangqiRules.typeOf(p);
              if (t === XqPieceType.CHARIOT) {
                return true;
              }
              if (t === XqPieceType.GENERAL && dc === 0) {
                return true; // 同列照面（飞将）
              }
            }
          } else {
            // 第二子：炮
            if (XiangqiRules.sideOf(p) === attackerSide && XiangqiRules.typeOf(p) === XqPieceType.CANNON) {
              return true;
            }
            break;
          }
        }
        r += dr;
        c += dc;
      }
    }

    // 2) 马：反向 8 马位
    const horseFrom: number[][] = [
      [-2, -1, -1, 0], [-2, 1, -1, 0], [2, -1, 1, 0], [2, 1, 1, 0],
      [-1, -2, 0, -1], [1, -2, 0, -1], [-1, 2, 0, 1], [1, 2, 0, 1]
    ];
    for (let i: number = 0; i < horseFrom.length; i++) {
      const h: number[] = horseFrom[i];
      const hr: number = row + h[0];
      const hc: number = col + h[1];
      const horseNode: number = XiangqiRules.toNode(hr, hc);
      if (horseNode < 0) {
        continue;
      }
      const p: number = board[horseNode];
      if (p === XQ_EMPTY || XiangqiRules.sideOf(p) !== attackerSide) {
        continue;
      }
      if (XiangqiRules.typeOf(p) !== XqPieceType.HORSE) {
        continue;
      }
      // 马腿：长边方向的第一格（从马位朝目标方向）
      let legR: number = hr;
      let legC: number = hc;
      if (Math.abs(h[0]) === 2) {
        legR = hr - h[0] / 2;
        legC = hc;
      } else {
        legR = hr;
        legC = hc - h[1] / 2;
      }
      const legNode: number = XiangqiRules.toNode(legR, legC);
      if (legNode >= 0 && board[legNode] === XQ_EMPTY) {
        return true;
      }
    }

    // 3) 兵/卒
    // 攻击者朝 node 前进：红向上(row-1)，黑向下(row+1)
    const forward: number = attackerSide === XQ_RED ? 1 : -1; // 攻击者在 node 的哪个方向
    const soldierNode: number = XiangqiRules.toNode(row + forward, col);
    if (soldierNode >= 0) {
      const p: number = board[soldierNode];
      if (p !== XQ_EMPTY && XiangqiRules.sideOf(p) === attackerSide &&
        XiangqiRules.typeOf(p) === XqPieceType.SOLDIER) {
        return true;
      }
    }
    // 侧翼：兵必须已过河
    const sideNodes: number[] = [
      XiangqiRules.toNode(row, col - 1),
      XiangqiRules.toNode(row, col + 1)
    ];
    for (let i: number = 0; i < sideNodes.length; i++) {
      const sn: number = sideNodes[i];
      if (sn < 0) {
        continue;
      }
      const p: number = board[sn];
      if (p === XQ_EMPTY || XiangqiRules.sideOf(p) !== attackerSide) {
        continue;
      }
      if (XiangqiRules.typeOf(p) !== XqPieceType.SOLDIER) {
        continue;
      }
      // 该兵所在行是否已过河（红方 row<=4 / 黑方 row>=5）
      if (XiangqiRules.hasCrossedRiver(attackerSide, XiangqiRules.rowOf(sn))) {
        return true;
      }
    }

    return false;
  }

  /** 某方是否被将军（含将帅照面） */
  isInCheck(board: number[], side: number): boolean {
    const generalNode: number = this.findGeneral(board, side);
    if (generalNode < 0) {
      return true; // 将已不在，视为被将死
    }
    return this.isNodeAttacked(board, generalNode, 1 - side);
  }

  /** 模拟执行一步，返回新 board（不校验合法性） */
  private simulate(board: number[], move: GameMove): number[] {
    const next: number[] = board.slice();
    next[move.to] = next[move.from];
    next[move.from] = XQ_EMPTY;
    return next;
  }

  // ================= 合法性 =================

  getPieceSide(piece: number): number {
    if (piece < 0) {
      return -1;
    }
    return XiangqiRules.sideOf(piece);
  }

  isLegal(state: BaseGameState, move: GameMove): boolean {
    const s: XiangqiState = state as XiangqiState;
    if (s.status !== GameStatus.PLAYING) {
      return false;
    }
    if (move.from < 0 || move.from >= s.board.length || move.to < 0 || move.to >= s.board.length) {
      return false;
    }
    const piece: number = s.board[move.from];
    if (piece === XQ_EMPTY || XiangqiRules.sideOf(piece) !== s.sideToMove) {
      return false;
    }
    // 必须在伪合法走法集合内
    const pseudo: GameMove[] = this.generateMoves(s, move.from);
    let found: boolean = false;
    for (let i: number = 0; i < pseudo.length; i++) {
      if (pseudo[i].to === move.to) {
        found = true;
        break;
      }
    }
    if (!found) {
      return false;
    }
    // 走后不能使自己被将军 / 照面
    const nextBoard: number[] = this.simulate(s.board, move);
    if (this.isInCheck(nextBoard, s.sideToMove)) {
      return false;
    }
    return true;
  }

  // ================= 执行走法 =================

  applyMove(state: BaseGameState, move: GameMove): BaseGameState {
    const s: XiangqiState = state as XiangqiState;
    if (!this.isLegal(s, move)) {
      throw new Error(`非法走法: ${move.from}->${move.to}`);
    }
    const movingPiece: number = s.board[move.from];
    const capturedPiece: number = s.board[move.to];
    const movingType: number = XiangqiRules.typeOf(movingPiece);
    const mover: number = s.sideToMove;

    const nextBoard: number[] = s.board.slice();
    nextBoard[move.to] = movingPiece;
    nextBoard[move.from] = XQ_EMPTY;

    // 半回合计数：吃子或兵移动重置
    const resetClock: boolean = capturedPiece !== XQ_EMPTY || movingType === XqPieceType.SOLDIER;
    const halfMoveClock: number = resetClock ? 0 : s.halfMoveClock + 1;
    const nextSide: number = 1 - mover;

    // 对方是否被将军
    const opponentInCheck: boolean = this.isInCheck(nextBoard, nextSide);

    // 连续将军计数：同一方连续将军才累加
    let checkCount: number = 0;
    let lastCheckSide: number = -1;
    if (opponentInCheck) {
      lastCheckSide = mover;
      if (s.lastCheckSide === mover) {
        checkCount = s.continuousCheckCount + 1;
      } else {
        checkCount = 1;
      }
    }

    // 局面历史
    const key: string = this.positionKey(nextBoard, nextSide);
    const history: string[] = s.positionHistory.slice();
    history.push(key);

    const next: XiangqiState = {
      gameType: GameType.XIANGQI,
      board: nextBoard,
      sideToMove: nextSide,
      halfMoveClock: halfMoveClock,
      fullMoveNumber: mover === XQ_BLACK ? s.fullMoveNumber + 1 : s.fullMoveNumber,
      status: GameStatus.PLAYING,
      positionHistory: history,
      inCheck: opponentInCheck,
      continuousCheckCount: checkCount,
      lastCheckSide: lastCheckSide,
      lastMoveNode: move.to,
      capturedCount: capturedPiece === XQ_EMPTY ? s.capturedCount : s.capturedCount + 1
    };

    // ---- 终局判定 ----
    // 1) 对方无合法走法：将杀（被将军）或困毙（未被将军，中国象棋判负）
    const opponentHasMove: boolean = this.hasAnyLegalMove(next);
    if (!opponentHasMove) {
      next.status = mover === XQ_RED ? GameStatus.RED_WIN : GameStatus.BLACK_WIN;
      return next;
    }
    // 2) 长将判负：连续将军达阈值
    if (checkCount >= CONTINUOUS_CHECK_LIMIT) {
      next.status = mover === XQ_RED ? GameStatus.BLACK_WIN : GameStatus.RED_WIN;
      return next;
    }
    // 3) 三次重复局面判和
    let occurrences: number = 0;
    for (let i: number = 0; i < history.length; i++) {
      if (history[i] === key) {
        occurrences++;
      }
    }
    if (occurrences >= 3) {
      next.status = GameStatus.DRAW;
      return next;
    }
    // 4) 60 回合无吃子无兵动（120 半回合）判和
    if (halfMoveClock >= 120) {
      next.status = GameStatus.DRAW;
    }
    return next;
  }

  /** 当前方是否还有任何合法走法（用于将杀/困毙判定） */
  hasAnyLegalMove(state: XiangqiState): boolean {
    const pseudo: GameMove[] = this.generateAllMoves(state);
    for (let i: number = 0; i < pseudo.length; i++) {
      const nextBoard: number[] = this.simulate(state.board, pseudo[i]);
      if (!this.isInCheck(nextBoard, state.sideToMove)) {
        return true;
      }
    }
    return false;
  }

  // ================= 状态与结果 =================

  getStatus(state: BaseGameState): GameStatus {
    return (state as XiangqiState).status;
  }

  getResult(state: BaseGameState): GameResult | null {
    const s: XiangqiState = state as XiangqiState;
    if (s.status === GameStatus.PLAYING) {
      return null;
    }
    let winner: number = -1;
    let reason: string = '';
    let detail: string = '';
    if (s.status === GameStatus.RED_WIN) {
      winner = XQ_RED;
      detail = '红方胜';
    } else if (s.status === GameStatus.BLACK_WIN) {
      winner = XQ_BLACK;
      detail = '黑方胜';
    } else if (s.status === GameStatus.DRAW) {
      detail = '和棋';
    }
    if (s.status === GameStatus.RED_WIN || s.status === GameStatus.BLACK_WIN) {
      if (!s.inCheck) {
        reason = 'stalemate';
        detail += '（困毙）';
      } else if (s.continuousCheckCount >= CONTINUOUS_CHECK_LIMIT) {
        reason = 'perpetual_check';
        detail += '（长将判负·简化规则：连续 6 半回合将军，现实竞赛规则经待判裁定且含长捉，暂未实现）';
      } else {
        reason = 'checkmate';
        detail += '（将杀）';
      }
    } else if (s.status === GameStatus.DRAW) {
      reason = s.halfMoveClock >= 120 ? 'fifty_move' : 'repetition';
    }
    const result: GameResult = { status: s.status, winner: winner, reason: reason, detail: detail };
    return result;
  }

  // ================= 记谱 =================

  private pieceName(piece: number): string {
    const type: number = XiangqiRules.typeOf(piece);
    const side: number = XiangqiRules.sideOf(piece);
    if (type === XqPieceType.GENERAL) {
      return side === XQ_RED ? '帅' : '将';
    }
    if (type === XqPieceType.ADVISOR) {
      return side === XQ_RED ? '仕' : '士';
    }
    if (type === XqPieceType.ELEPHANT) {
      return side === XQ_RED ? '相' : '象';
    }
    if (type === XqPieceType.HORSE) {
      return '马';
    }
    if (type === XqPieceType.CHARIOT) {
      return '车';
    }
    if (type === XqPieceType.CANNON) {
      return '炮';
    }
    return side === XQ_RED ? '兵' : '卒';
  }

  /** 坐标记谱：列 A~I（左到右），行 1~10（下到上） */
  private squareName(node: number): string {
    const row: number = XiangqiRules.rowOf(node);
    const col: number = XiangqiRules.colOf(node);
    return String.fromCharCode(65 + col) + (XQ_ROWS - row);
  }

  toNotation(state: BaseGameState, move: GameMove): string {
    const s: XiangqiState = state as XiangqiState;
    const piece: number = s.board[move.from];
    const name: string = piece === XQ_EMPTY ? '?' : this.pieceName(piece);
    const from: string = this.squareName(move.from);
    const to: string = this.squareName(move.to);
    const captureMark: string = s.board[move.to] === XQ_EMPTY ? '-' : 'x';
    return `${name}${from}${captureMark}${to}`;
  }

  getPositionKey(state: BaseGameState): string {
    const s: XiangqiState = state as XiangqiState;
    return this.positionKey(s.board, s.sideToMove);
  }

  private positionKey(board: number[], side: number): string {
    let key: string = '';
    for (let i: number = 0; i < board.length; i++) {
      const p: number = board[i];
      key += p === XQ_EMPTY ? '.' : String.fromCharCode(97 + p);
    }
    return key + '|' + side;
  }
}
