// [API 23+] 国际象棋规则引擎
// 位置：entry/src/main/ets/core/rules/chess/ChessRules.ets
//
// 棋盘：8×8 = 64 节点，node = row * 8 + col
//   row 0 = 黑方底线（上方），row 7 = 白方底线（下方）
//   side 0 = 白方（先手），side 1 = 黑方
//
// 棋子编码：side * 16 + type，空 = -1
//   type: 1 王 2 后 3 车 4 象 5 马 6 兵
//
// 已实现规则：
//   - 六类棋子走法
//   - 王车易位（短/长易位，含全部前置条件校验）
//   - 吃过路兵
//   - 兵升变（默认升后，可选车/象/马）
//   - 将军 / 将杀 / 逼和（stalemate 判和）
//   - 50 回合规则、三次重复局面、子力不足判和

import type { BaseGameState, ChessState } from '../../model/GameState';
import type { GameMove } from '../../model/GameMove';
import { GameStatus, GameType, MoveFlag } from '../../model/GameTypes';
import type { GameConfig, GameResult, ValidationResult } from '../../model/GameTypes';
import type { GameRules } from '../IGameRules';
import type { IBoardTopology } from '../../topology/IBoardTopology';
import { RectTopology } from '../../topology/RectTopology';

export enum ChessPieceType {
  KING = 1,
  QUEEN = 2,
  ROOK = 3,
  BISHOP = 4,
  KNIGHT = 5,
  PAWN = 6
}

export const CHESS_ROWS: number = 8;
export const CHESS_COLS: number = 8;
export const CHESS_EMPTY: number = -1;
export const CHESS_WHITE: number = 0;
export const CHESS_BLACK: number = 1;
const SIDE_OFFSET: number = 16;

// 易位权限位
const CASTLE_WHITE_KING: number = 1;
const CASTLE_WHITE_QUEEN: number = 2;
const CASTLE_BLACK_KING: number = 4;
const CASTLE_BLACK_QUEEN: number = 8;

export class ChessRules implements GameRules<BaseGameState> {
  readonly gameType: GameType = GameType.CHESS;
  readonly displayName: string = '国际象棋';
  readonly minPlayers: number = 2;
  readonly maxPlayers: number = 2;

  // ================= 基础工具 =================

  static pieceOf(side: number, type: number): number {
    return side * SIDE_OFFSET + type;
  }

  static sideOf(piece: number): number {
    return piece >= SIDE_OFFSET ? CHESS_BLACK : CHESS_WHITE;
  }

  static typeOf(piece: number): number {
    return piece % SIDE_OFFSET;
  }

  getPieceSide(piece: number): number {
    // IGameRules 契约：空位(-1)或未知编码返回 -1，不能被误判为白方(0)
    if (piece < 0 || piece >= 2 * SIDE_OFFSET) {
      return -1;
    }
    return ChessRules.sideOf(piece);
  }

  static toNode(row: number, col: number): number {
    if (row < 0 || row >= CHESS_ROWS || col < 0 || col >= CHESS_COLS) {
      return -1;
    }
    return row * CHESS_COLS + col;
  }

  static rowOf(node: number): number {
    return Math.floor(node / CHESS_COLS);
  }

  static colOf(node: number): number {
    return node % CHESS_COLS;
  }

  // ================= 配置与初始化 =================

  validateConfig(config: GameConfig): ValidationResult {
    if (config.playerCount !== 2) {
      const fail: ValidationResult = { valid: false, message: '国际象棋为两人对局' };
      return fail;
    }
    const ok: ValidationResult = { valid: true, message: '' };
    return ok;
  }

  createTopology(config: GameConfig): IBoardTopology {
    return new RectTopology(CHESS_ROWS, CHESS_COLS);
  }

  createInitialState(config: GameConfig): BaseGameState {
    const board: number[] = [];
    for (let i: number = 0; i < CHESS_ROWS * CHESS_COLS; i++) {
      board.push(CHESS_EMPTY);
    }
    // 底线：车 马 象 后 王 象 马 车
    const backRank: number[] = [
      ChessPieceType.ROOK, ChessPieceType.KNIGHT, ChessPieceType.BISHOP,
      ChessPieceType.QUEEN, ChessPieceType.KING, ChessPieceType.BISHOP,
      ChessPieceType.KNIGHT, ChessPieceType.ROOK
    ];
    for (let c: number = 0; c < CHESS_COLS; c++) {
      board[0 * CHESS_COLS + c] = ChessRules.pieceOf(CHESS_BLACK, backRank[c]);
      board[7 * CHESS_COLS + c] = ChessRules.pieceOf(CHESS_WHITE, backRank[c]);
      board[1 * CHESS_COLS + c] = ChessRules.pieceOf(CHESS_BLACK, ChessPieceType.PAWN);
      board[6 * CHESS_COLS + c] = ChessRules.pieceOf(CHESS_WHITE, ChessPieceType.PAWN);
    }
    const state: ChessState = {
      gameType: GameType.CHESS,
      board: board,
      sideToMove: config.firstPlayer === 1 ? CHESS_BLACK : CHESS_WHITE,
      halfMoveClock: 0,
      fullMoveNumber: 1,
      status: GameStatus.PLAYING,
      positionHistory: [],
      castlingRights: CASTLE_WHITE_KING | CASTLE_WHITE_QUEEN | CASTLE_BLACK_KING | CASTLE_BLACK_QUEEN,
      enPassantTarget: -1,
      inCheck: false
    };
    return state;
  }

  // ================= 走法生成 =================

  generateMoves(state: BaseGameState, from: number): GameMove[] {
    const s: ChessState = state as ChessState;
    const result: GameMove[] = [];
    if (from < 0 || from >= s.board.length) {
      return result;
    }
    const piece: number = s.board[from];
    if (piece === CHESS_EMPTY || ChessRules.sideOf(piece) !== s.sideToMove) {
      return result;
    }
    const type: number = ChessRules.typeOf(piece);
    const row: number = ChessRules.rowOf(from);
    const col: number = ChessRules.colOf(from);

    if (type === ChessPieceType.PAWN) {
      this.genPawn(s, row, col, result);
    } else if (type === ChessPieceType.KNIGHT) {
      this.genKnight(s, row, col, result);
    } else if (type === ChessPieceType.BISHOP) {
      this.genSliding(s, row, col, result, true, false);
    } else if (type === ChessPieceType.ROOK) {
      this.genSliding(s, row, col, result, false, true);
    } else if (type === ChessPieceType.QUEEN) {
      this.genSliding(s, row, col, result, true, true);
    } else if (type === ChessPieceType.KING) {
      this.genKing(s, row, col, result);
      this.genCastling(s, row, col, result);
    }
    return result;
  }

  generateAllMoves(state: BaseGameState): GameMove[] {
    const s: ChessState = state as ChessState;
    const result: GameMove[] = [];
    for (let node: number = 0; node < s.board.length; node++) {
      const piece: number = s.board[node];
      if (piece === CHESS_EMPTY || ChessRules.sideOf(piece) !== s.sideToMove) {
        continue;
      }
      const moves: GameMove[] = this.generateMoves(s, node);
      for (let i: number = 0; i < moves.length; i++) {
        result.push(moves[i]);
      }
    }
    return result;
  }

  private pushMove(s: ChessState, from: number, to: number, flags: number,
    captured: number[], promotion: number, path: number[], result: GameMove[]): void {
    const move: GameMove = {
      from: from, to: to, path: path, captured: captured,
      promotion: promotion, flags: flags
    };
    result.push(move);
  }

  private genSliding(s: ChessState, row: number, col: number, result: GameMove[],
    diagonal: boolean, straight: boolean): void {
    const from: number = ChessRules.toNode(row, col);
    const side: number = s.sideToMove;
    const dirs: number[][] = [];
    if (straight) {
      dirs.push([-1, 0]);
      dirs.push([1, 0]);
      dirs.push([0, -1]);
      dirs.push([0, 1]);
    }
    if (diagonal) {
      dirs.push([-1, -1]);
      dirs.push([-1, 1]);
      dirs.push([1, -1]);
      dirs.push([1, 1]);
    }
    for (let d: number = 0; d < dirs.length; d++) {
      let r: number = row + dirs[d][0];
      let c: number = col + dirs[d][1];
      while (true) {
        const to: number = ChessRules.toNode(r, c);
        if (to < 0) {
          break;
        }
        const target: number = s.board[to];
        if (target === CHESS_EMPTY) {
          this.pushMove(s, from, to, MoveFlag.NONE, [], 0, [], result);
        } else {
          if (ChessRules.sideOf(target) !== side) {
            this.pushMove(s, from, to, MoveFlag.CAPTURE, [to], 0, [], result);
          }
          break;
        }
        r += dirs[d][0];
        c += dirs[d][1];
      }
    }
  }

  private genKnight(s: ChessState, row: number, col: number, result: GameMove[]): void {
    const from: number = ChessRules.toNode(row, col);
    const side: number = s.sideToMove;
    const deltas: number[][] = [
      [-2, -1], [-2, 1], [-1, -2], [-1, 2],
      [1, -2], [1, 2], [2, -1], [2, 1]
    ];
    for (let i: number = 0; i < deltas.length; i++) {
      const to: number = ChessRules.toNode(row + deltas[i][0], col + deltas[i][1]);
      if (to < 0) {
        continue;
      }
      const target: number = s.board[to];
      if (target === CHESS_EMPTY) {
        this.pushMove(s, from, to, MoveFlag.NONE, [], 0, [], result);
      } else if (ChessRules.sideOf(target) !== side) {
        this.pushMove(s, from, to, MoveFlag.CAPTURE, [to], 0, [], result);
      }
    }
  }

  private genKing(s: ChessState, row: number, col: number, result: GameMove[]): void {
    const from: number = ChessRules.toNode(row, col);
    const side: number = s.sideToMove;
    for (let dr: number = -1; dr <= 1; dr++) {
      for (let dc: number = -1; dc <= 1; dc++) {
        if (dr === 0 && dc === 0) {
          continue;
        }
        const to: number = ChessRules.toNode(row + dr, col + dc);
        if (to < 0) {
          continue;
        }
        const target: number = s.board[to];
        if (target === CHESS_EMPTY) {
          this.pushMove(s, from, to, MoveFlag.NONE, [], 0, [], result);
        } else if (ChessRules.sideOf(target) !== side) {
          this.pushMove(s, from, to, MoveFlag.CAPTURE, [to], 0, [], result);
        }
      }
    }
  }

  private genPawn(s: ChessState, row: number, col: number, result: GameMove[]): void {
    const from: number = ChessRules.toNode(row, col);
    const side: number = s.sideToMove;
    const dir: number = side === CHESS_WHITE ? -1 : 1;
    const startRow: number = side === CHESS_WHITE ? 6 : 1;
    const promoRow: number = side === CHESS_WHITE ? 0 : 7;

    // 前进一格
    const one: number = ChessRules.toNode(row + dir, col);
    if (one >= 0 && s.board[one] === CHESS_EMPTY) {
      if (ChessRules.rowOf(one) === promoRow) {
        this.pushPromotions(s, from, one, [], result);
      } else {
        this.pushMove(s, from, one, MoveFlag.NONE, [], 0, [], result);
        // 前进两格
        if (row === startRow) {
          const two: number = ChessRules.toNode(row + dir * 2, col);
          if (two >= 0 && s.board[two] === CHESS_EMPTY) {
            this.pushMove(s, from, two, MoveFlag.NONE, [], 0, [], result);
          }
        }
      }
    }
    // 斜吃
    const diagCols: number[] = [col - 1, col + 1];
    for (let i: number = 0; i < diagCols.length; i++) {
      const to: number = ChessRules.toNode(row + dir, diagCols[i]);
      if (to < 0) {
        continue;
      }
      const target: number = s.board[to];
      if (target !== CHESS_EMPTY && ChessRules.sideOf(target) !== side) {
        if (ChessRules.rowOf(to) === promoRow) {
          this.pushPromotions(s, from, to, [to], result);
        } else {
          this.pushMove(s, from, to, MoveFlag.CAPTURE, [to], 0, [], result);
        }
      } else if (target === CHESS_EMPTY && to === s.enPassantTarget) {
        // 吃过路兵：被吃兵在 to 的同一列、出发行
        const capturedNode: number = ChessRules.toNode(row, diagCols[i]);
        if (capturedNode >= 0) {
          this.pushMove(s, from, to, MoveFlag.EN_PASSANT, [capturedNode], 0, [], result);
        }
      }
    }
  }

  /** 升变：生成后/车/象/马 4 种选择 */
  private pushPromotions(s: ChessState, from: number, to: number,
    captured: number[], result: GameMove[]): void {
    const choices: number[] = [
      ChessPieceType.QUEEN, ChessPieceType.ROOK, ChessPieceType.BISHOP, ChessPieceType.KNIGHT
    ];
    for (let i: number = 0; i < choices.length; i++) {
      const flags: number = captured.length > 0
        ? (MoveFlag.CAPTURE | MoveFlag.PROMOTION)
        : MoveFlag.PROMOTION;
      this.pushMove(s, from, to, flags, captured, choices[i], [], result);
    }
  }

  /** 王车易位：校验权限、空格、王不在将军、经过格与落点不被攻击 */
  private genCastling(s: ChessState, row: number, col: number, result: GameMove[]): void {
    const side: number = s.sideToMove;
    const homeRow: number = side === CHESS_WHITE ? 7 : 0;
    if (row !== homeRow || col !== 4) {
      return; // 王不在初始位置
    }
    const kingNode: number = ChessRules.toNode(homeRow, 4);
    if (this.isSquareAttacked(s.board, kingNode, 1 - side)) {
      return; // 王正在被将军，不能易位
    }
    const kingRight: number = side === CHESS_WHITE ? CASTLE_WHITE_KING : CASTLE_BLACK_KING;
    const queenRight: number = side === CHESS_WHITE ? CASTLE_WHITE_QUEEN : CASTLE_BLACK_QUEEN;

    // 短易位（王翼）：f、g 空，h 有己方车
    if ((s.castlingRights & kingRight) !== 0) {
      const f: number = ChessRules.toNode(homeRow, 5);
      const g: number = ChessRules.toNode(homeRow, 6);
      const h: number = ChessRules.toNode(homeRow, 7);
      if (s.board[f] === CHESS_EMPTY && s.board[g] === CHESS_EMPTY &&
        s.board[h] === ChessRules.pieceOf(side, ChessPieceType.ROOK)) {
        if (!this.isSquareAttacked(s.board, f, 1 - side) &&
          !this.isSquareAttacked(s.board, g, 1 - side)) {
          const path: number[] = [h, f];
          this.pushMove(s, kingNode, g, MoveFlag.CASTLE_KING_SIDE, [], 0, path, result);
        }
      }
    }
    // 长易位（后翼）：b、c、d 空，a 有己方车
    if ((s.castlingRights & queenRight) !== 0) {
      const b: number = ChessRules.toNode(homeRow, 1);
      const c: number = ChessRules.toNode(homeRow, 2);
      const d: number = ChessRules.toNode(homeRow, 3);
      const a: number = ChessRules.toNode(homeRow, 0);
      if (s.board[b] === CHESS_EMPTY && s.board[c] === CHESS_EMPTY && s.board[d] === CHESS_EMPTY &&
        s.board[a] === ChessRules.pieceOf(side, ChessPieceType.ROOK)) {
        if (!this.isSquareAttacked(s.board, d, 1 - side) &&
          !this.isSquareAttacked(s.board, c, 1 - side)) {
          const path: number[] = [a, d];
          this.pushMove(s, kingNode, c, MoveFlag.CASTLE_QUEEN_SIDE, [], 0, path, result);
        }
      }
    }
  }

  // ================= 攻击检测 =================

  findKing(board: number[], side: number): number {
    const target: number = ChessRules.pieceOf(side, ChessPieceType.KING);
    for (let i: number = 0; i < board.length; i++) {
      if (board[i] === target) {
        return i;
      }
    }
    return -1;
  }

  /** node 是否被 attackerSide 攻击 */
  isSquareAttacked(board: number[], node: number, attackerSide: number): boolean {
    const row: number = ChessRules.rowOf(node);
    const col: number = ChessRules.colOf(node);

    // 兵：白兵在 (r+1, c±1) 攻击本格；黑兵在 (r-1, c±1)
    const pawnRow: number = attackerSide === CHESS_WHITE ? row + 1 : row - 1;
    const pawnCols: number[] = [col - 1, col + 1];
    for (let i: number = 0; i < pawnCols.length; i++) {
      const pn: number = ChessRules.toNode(pawnRow, pawnCols[i]);
      if (pn >= 0) {
        const p: number = board[pn];
        if (p !== CHESS_EMPTY && ChessRules.sideOf(p) === attackerSide &&
          ChessRules.typeOf(p) === ChessPieceType.PAWN) {
          return true;
        }
      }
    }

    // 马
    const knightDeltas: number[][] = [
      [-2, -1], [-2, 1], [-1, -2], [-1, 2],
      [1, -2], [1, 2], [2, -1], [2, 1]
    ];
    for (let i: number = 0; i < knightDeltas.length; i++) {
      const kn: number = ChessRules.toNode(row + knightDeltas[i][0], col + knightDeltas[i][1]);
      if (kn >= 0) {
        const p: number = board[kn];
        if (p !== CHESS_EMPTY && ChessRules.sideOf(p) === attackerSide &&
          ChessRules.typeOf(p) === ChessPieceType.KNIGHT) {
          return true;
        }
      }
    }

    // 王（相邻）
    for (let dr: number = -1; dr <= 1; dr++) {
      for (let dc: number = -1; dc <= 1; dc++) {
        if (dr === 0 && dc === 0) {
          continue;
        }
        const kn: number = ChessRules.toNode(row + dr, col + dc);
        if (kn >= 0) {
          const p: number = board[kn];
          if (p !== CHESS_EMPTY && ChessRules.sideOf(p) === attackerSide &&
            ChessRules.typeOf(p) === ChessPieceType.KING) {
            return true;
          }
        }
      }
    }

    // 直线：车 / 后
    const straightDirs: number[][] = [[-1, 0], [1, 0], [0, -1], [0, 1]];
    for (let d: number = 0; d < straightDirs.length; d++) {
      let r: number = row + straightDirs[d][0];
      let c: number = col + straightDirs[d][1];
      while (true) {
        const cur: number = ChessRules.toNode(r, c);
        if (cur < 0) {
          break;
        }
        const p: number = board[cur];
        if (p !== CHESS_EMPTY) {
          if (ChessRules.sideOf(p) === attackerSide) {
            const t: number = ChessRules.typeOf(p);
            if (t === ChessPieceType.ROOK || t === ChessPieceType.QUEEN) {
              return true;
            }
          }
          break;
        }
        r += straightDirs[d][0];
        c += straightDirs[d][1];
      }
    }

    // 斜线：象 / 后
    const diagDirs: number[][] = [[-1, -1], [-1, 1], [1, -1], [1, 1]];
    for (let d: number = 0; d < diagDirs.length; d++) {
      let r: number = row + diagDirs[d][0];
      let c: number = col + diagDirs[d][1];
      while (true) {
        const cur: number = ChessRules.toNode(r, c);
        if (cur < 0) {
          break;
        }
        const p: number = board[cur];
        if (p !== CHESS_EMPTY) {
          if (ChessRules.sideOf(p) === attackerSide) {
            const t: number = ChessRules.typeOf(p);
            if (t === ChessPieceType.BISHOP || t === ChessPieceType.QUEEN) {
              return true;
            }
          }
          break;
        }
        r += diagDirs[d][0];
        c += diagDirs[d][1];
      }
    }

    return false;
  }

  isInCheck(board: number[], side: number): boolean {
    const kingNode: number = this.findKing(board, side);
    if (kingNode < 0) {
      return true;
    }
    return this.isSquareAttacked(board, kingNode, 1 - side);
  }

  // ================= 合法性 =================

  private simulate(state: ChessState, move: GameMove): number[] {
    const next: number[] = state.board.slice();
    const piece: number = next[move.from];
    next[move.to] = piece;
    next[move.from] = CHESS_EMPTY;
    // 易位：同步移动车
    if ((move.flags & (MoveFlag.CASTLE_KING_SIDE | MoveFlag.CASTLE_QUEEN_SIDE)) !== 0 &&
      move.path.length >= 2) {
      const rookFrom: number = move.path[0];
      const rookTo: number = move.path[1];
      next[rookTo] = next[rookFrom];
      next[rookFrom] = CHESS_EMPTY;
    }
    // 吃过路兵：移除被吃兵
    if ((move.flags & MoveFlag.EN_PASSANT) !== 0 && move.captured.length > 0) {
      next[move.captured[0]] = CHESS_EMPTY;
    }
    // 升变
    if ((move.flags & MoveFlag.PROMOTION) !== 0 && move.promotion > 0) {
      const side: number = ChessRules.sideOf(piece);
      next[move.to] = ChessRules.pieceOf(side, move.promotion);
    }
    return next;
  }

  isLegal(state: BaseGameState, move: GameMove): boolean {
    const s: ChessState = state as ChessState;
    if (s.status !== GameStatus.PLAYING) {
      return false;
    }
    if (move.from < 0 || move.from >= s.board.length || move.to < 0 || move.to >= s.board.length) {
      return false;
    }
    const piece: number = s.board[move.from];
    if (piece === CHESS_EMPTY || ChessRules.sideOf(piece) !== s.sideToMove) {
      return false;
    }
    // 必须在伪合法集合内（按 from/to/promotion/flags 匹配；避免伪造 EN_PASSANT/CASTLE 标志篡改棋盘）
    const pseudo: GameMove[] = this.generateMoves(s, move.from);
    let found: boolean = false;
    for (let i: number = 0; i < pseudo.length; i++) {
      if (pseudo[i].to === move.to && pseudo[i].promotion === move.promotion
        && pseudo[i].flags === move.flags) {
        found = true;
        break;
      }
    }
    if (!found) {
      return false;
    }
    // 走后自己王不能在被将军状态
    const nextBoard: number[] = this.simulate(s, move);
    if (this.isInCheck(nextBoard, s.sideToMove)) {
      return false;
    }
    return true;
  }

  // ================= 执行走法 =================

  applyMove(state: BaseGameState, move: GameMove): BaseGameState {
    const s: ChessState = state as ChessState;
    if (!this.isLegal(s, move)) {
      throw new Error(`非法走法: ${move.from}->${move.to}`);
    }
    const movingPiece: number = s.board[move.from];
    const capturedPiece: number = s.board[move.to];
    const movingType: number = ChessRules.typeOf(movingPiece);
    const mover: number = s.sideToMove;
    const isCastle: boolean = (move.flags & (MoveFlag.CASTLE_KING_SIDE | MoveFlag.CASTLE_QUEEN_SIDE)) !== 0;
    const isEnPassant: boolean = (move.flags & MoveFlag.EN_PASSANT) !== 0;
    const isPromotion: boolean = (move.flags & MoveFlag.PROMOTION) !== 0;

    const nextBoard: number[] = this.simulate(s, move);

    // 易位权限更新
    let rights: number = s.castlingRights;
    if (movingType === ChessPieceType.KING) {
      rights = mover === CHESS_WHITE
        ? (rights & ~(CASTLE_WHITE_KING | CASTLE_WHITE_QUEEN))
        : (rights & ~(CASTLE_BLACK_KING | CASTLE_BLACK_QUEEN));
    }
    // 车离开原位或被吃
    const rookSquares: number[][] = [
      [7 * CHESS_COLS + 0, CASTLE_WHITE_QUEEN], [7 * CHESS_COLS + 7, CASTLE_WHITE_KING],
      [0 * CHESS_COLS + 0, CASTLE_BLACK_QUEEN], [0 * CHESS_COLS + 7, CASTLE_BLACK_KING]
    ];
    for (let i: number = 0; i < rookSquares.length; i++) {
      if (move.from === rookSquares[i][0] || move.to === rookSquares[i][0]) {
        rights = rights & ~rookSquares[i][1];
      }
    }

    // 吃过路兵目标：兵走两格后设置
    let enPassantTarget: number = -1;
    if (movingType === ChessPieceType.PAWN) {
      const fromRow: number = ChessRules.rowOf(move.from);
      const toRow: number = ChessRules.rowOf(move.to);
      if (Math.abs(toRow - fromRow) === 2) {
        enPassantTarget = ChessRules.toNode((fromRow + toRow) / 2, ChessRules.colOf(move.from));
      }
    }

    const resetClock: boolean = capturedPiece !== CHESS_EMPTY || isEnPassant ||
      movingType === ChessPieceType.PAWN;
    const halfMoveClock: number = resetClock ? 0 : s.halfMoveClock + 1;
    const nextSide: number = 1 - mover;

    const key: string = this.positionKey(nextBoard, nextSide, rights, enPassantTarget);
    const history: string[] = s.positionHistory.slice();
    history.push(key);

    const next: ChessState = {
      gameType: GameType.CHESS,
      board: nextBoard,
      sideToMove: nextSide,
      halfMoveClock: halfMoveClock,
      fullMoveNumber: mover === CHESS_BLACK ? s.fullMoveNumber + 1 : s.fullMoveNumber,
      status: GameStatus.PLAYING,
      positionHistory: history,
      castlingRights: rights,
      enPassantTarget: enPassantTarget,
      inCheck: this.isInCheck(nextBoard, nextSide)
    };

    // ---- 终局判定 ----
    const opponentHasMove: boolean = this.hasAnyLegalMove(next);
    if (!opponentHasMove) {
      if (next.inCheck) {
        next.status = mover === CHESS_WHITE ? GameStatus.WHITE_WIN : GameStatus.BLACK_WIN;
      } else {
        next.status = GameStatus.DRAW; // 逼和
      }
      return next;
    }
    // 50 回合规则（100 个半回合）
    if (halfMoveClock >= 100) {
      next.status = GameStatus.DRAW;
      return next;
    }
    // 三次重复局面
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
    // 子力不足
    if (this.isInsufficientMaterial(nextBoard)) {
      next.status = GameStatus.DRAW;
    }
    return next;
  }

  hasAnyLegalMove(state: ChessState): boolean {
    const pseudo: GameMove[] = this.generateAllMoves(state);
    for (let i: number = 0; i < pseudo.length; i++) {
      const nextBoard: number[] = this.simulate(state, pseudo[i]);
      if (!this.isInCheck(nextBoard, state.sideToMove)) {
        return true;
      }
    }
    return false;
  }

  /** 子力不足判和：K vs K、K+B vs K、K+N vs K、K+B vs K+B（同色格象） */
  isInsufficientMaterial(board: number[]): boolean {
    const pieces: number[] = [];
    let bishopSquareColors: number[] = [];
    for (let i: number = 0; i < board.length; i++) {
      const p: number = board[i];
      if (p === CHESS_EMPTY) {
        continue;
      }
      const t: number = ChessRules.typeOf(p);
      if (t === ChessPieceType.KING) {
        continue;
      }
      pieces.push(t);
      if (t === ChessPieceType.BISHOP) {
        const r: number = ChessRules.rowOf(i);
        const c: number = ChessRules.colOf(i);
        bishopSquareColors.push((r + c) % 2);
      }
    }
    if (pieces.length === 0) {
      return true; // K vs K
    }
    if (pieces.length === 1) {
      const t: number = pieces[0];
      return t === ChessPieceType.BISHOP || t === ChessPieceType.KNIGHT;
    }
    if (pieces.length === 2 && bishopSquareColors.length === 2) {
      return bishopSquareColors[0] === bishopSquareColors[1];
    }
    return false;
  }

  // ================= 状态与结果 =================

  getStatus(state: BaseGameState): GameStatus {
    return (state as ChessState).status;
  }

  getResult(state: BaseGameState): GameResult | null {
    const s: ChessState = state as ChessState;
    if (s.status === GameStatus.PLAYING) {
      return null;
    }
    let winner: number = -1;
    let reason: string = '';
    let detail: string = '';
    if (s.status === GameStatus.WHITE_WIN) {
      winner = CHESS_WHITE;
      detail = '白方胜';
    } else if (s.status === GameStatus.BLACK_WIN) {
      winner = CHESS_BLACK;
      detail = '黑方胜';
    } else {
      detail = '和棋';
    }
    if (s.status === GameStatus.WHITE_WIN || s.status === GameStatus.BLACK_WIN) {
      reason = 'checkmate';
      detail += '（将杀）';
    } else if (s.status === GameStatus.DRAW) {
      if (this.isInsufficientMaterial(s.board)) {
        reason = 'insufficient_material';
        detail += '（子力不足）';
      } else if (s.halfMoveClock >= 100) {
        reason = 'fifty_move';
        detail += '（50 回合）';
      } else if (!this.hasAnyLegalMove(s)) {
        reason = 'stalemate';
        detail += '（逼和）';
      } else {
        reason = 'repetition';
        detail += '（三次重复）';
      }
    }
    const result: GameResult = { status: s.status, winner: winner, reason: reason, detail: detail };
    return result;
  }

  // ================= 记谱 =================

  private pieceLetter(type: number): string {
    if (type === ChessPieceType.KING) {
      return 'K';
    }
    if (type === ChessPieceType.QUEEN) {
      return 'Q';
    }
    if (type === ChessPieceType.ROOK) {
      return 'R';
    }
    if (type === ChessPieceType.BISHOP) {
      return 'B';
    }
    if (type === ChessPieceType.KNIGHT) {
      return 'N';
    }
    return '';
  }

  private squareName(node: number): string {
    const row: number = ChessRules.rowOf(node);
    const col: number = ChessRules.colOf(node);
    return String.fromCharCode(97 + col) + (CHESS_ROWS - row);
  }

  toNotation(state: BaseGameState, move: GameMove): string {
    const s: ChessState = state as ChessState;
    const piece: number = s.board[move.from];
    const type: number = piece === CHESS_EMPTY ? 0 : ChessRules.typeOf(piece);
    if ((move.flags & MoveFlag.CASTLE_KING_SIDE) !== 0) {
      return 'O-O';
    }
    if ((move.flags & MoveFlag.CASTLE_QUEEN_SIDE) !== 0) {
      return 'O-O-O';
    }
    const letter: string = this.pieceLetter(type);
    const isCapture: boolean = (move.flags & MoveFlag.CAPTURE) !== 0 || (move.flags & MoveFlag.EN_PASSANT) !== 0;
    let text: string = '';
    if (type === ChessPieceType.PAWN) {
      if (isCapture) {
        text = String.fromCharCode(97 + ChessRules.colOf(move.from)) + 'x' + this.squareName(move.to);
      } else {
        text = this.squareName(move.to);
      }
      if ((move.flags & MoveFlag.PROMOTION) !== 0 && move.promotion > 0) {
        text += '=' + this.pieceLetter(move.promotion);
      }
    } else {
      text = letter + (isCapture ? 'x' : '') + this.squareName(move.to);
    }
    // 将军/将杀后缀
    const nextBoard: number[] = this.simulate(s, move);
    if (this.isInCheck(nextBoard, 1 - s.sideToMove)) {
      text += '+';
    }
    return text;
  }

  getPositionKey(state: BaseGameState): string {
    const s: ChessState = state as ChessState;
    return this.positionKey(s.board, s.sideToMove, s.castlingRights, s.enPassantTarget);
  }

  /**
   * 吃过路兵目标是否真实可行（FIDE 9.2.3 口径）：仅当行棋方有兵位于能立即吃过路兵的位置时，
   * ep 目标才计入局面 key（否则同一局面按同形计重复）。
   */
  private epCapturable(board: number[], ep: number, side: number): boolean {
    if (ep < 0 || ep >= board.length) {
      return false;
    }
    const row: number = ChessRules.rowOf(ep);
    const col: number = ChessRules.colOf(ep);
    // 行棋方兵位于 ep 目标格斜后方一格（白兵从下往上吃：row+1；黑兵从上往下吃：row-1）
    const pawnRow: number = side === CHESS_WHITE ? row + 1 : row - 1;
    const pawnCols: number[] = [col - 1, col + 1];
    for (let i: number = 0; i < pawnCols.length; i++) {
      const pn: number = ChessRules.toNode(pawnRow, pawnCols[i]);
      if (pn >= 0) {
        const p: number = board[pn];
        if (p !== CHESS_EMPTY && ChessRules.sideOf(p) === side
          && ChessRules.typeOf(p) === ChessPieceType.PAWN) {
          return true;
        }
      }
    }
    return false;
  }

  private positionKey(board: number[], side: number, rights: number, ep: number): string {
    let key: string = '';
    for (let i: number = 0; i < board.length; i++) {
      const p: number = board[i];
      key += p === CHESS_EMPTY ? '.' : String.fromCharCode(97 + p);
    }
    // ep 目标仅在该吃过路兵真实可行时入 key（FIDE 9.2.3：无实际吃子可能的同形按同一局面计）
    const epField: number = this.epCapturable(board, ep, side) ? ep : -1;
    return `${key}|${side}|${rights}|${epField}`;
  }
}
