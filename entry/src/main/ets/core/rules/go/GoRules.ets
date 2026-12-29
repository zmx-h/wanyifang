// [API 23+] 围棋规则引擎（中国规则 · 数子法）
// 位置：entry/src/main/ets/core/rules/go/GoRules.ets
//
// 棋盘：size × size（默认 19），node = row * size + col
// 棋子：1 = 黑（side 0），2 = 白（side 1），-1 = 空
//
// 已实现规则：
//   - 落子、气、提子（单子与整块）
//   - 禁入点（自杀禁着，提子时除外）
//   - 打劫（简单劫：koPoint 禁着）
//   - pass（连续两次 pass 终局）
//   - 终局数子法：黑 = 黑子 + 黑空；白 = 白子 + 白空 + 贴目（默认 3¾ 子）
//   - 记谱（列 A~T 跳过 I，行 1~19）

import type { BaseGameState, GoState } from '../../model/GameState';
import type { GameMove } from '../../model/GameMove';
import { GameStatus, GameType, MoveFlag } from '../../model/GameTypes';
import type { GameConfig, GameResult, ValidationResult } from '../../model/GameTypes';
import type { GameRules } from '../IGameRules';
import type { IBoardTopology } from '../../topology/IBoardTopology';
import { RectTopology } from '../../topology/RectTopology';

export const GO_EMPTY: number = -1;
export const GO_BLACK: number = 1;
export const GO_WHITE: number = 2;

interface GroupInfo {
  nodes: number[];
  liberties: number[];
}

export class GoRules implements GameRules<BaseGameState> {
  readonly gameType: GameType = GameType.GO;
  readonly displayName: string = '围棋';
  readonly minPlayers: number = 2;
  readonly maxPlayers: number = 2;

  static stoneOf(side: number): number {
    return side === 0 ? GO_BLACK : GO_WHITE;
  }

  static sideOf(stone: number): number {
    return stone === GO_BLACK ? 0 : 1;
  }

  validateConfig(config: GameConfig): ValidationResult {
    const size: number = config.boardSize;
    if (size !== 9 && size !== 13 && size !== 19) {
      const fail: ValidationResult = { valid: false, message: '围棋棋盘仅支持 9/13/19 路' };
      return fail;
    }
    const ok: ValidationResult = { valid: true, message: '' };
    return ok;
  }

  createTopology(config: GameConfig): IBoardTopology {
    return new RectTopology(config.boardSize, config.boardSize);
  }

  createInitialState(config: GameConfig): BaseGameState {
    const size: number = config.boardSize > 0 ? config.boardSize : 19;
    const board: number[] = [];
    for (let i: number = 0; i < size * size; i++) {
      board.push(GO_EMPTY);
    }
    const state: GoState = {
      gameType: GameType.GO,
      board: board,
      sideToMove: config.firstPlayer,
      halfMoveClock: 0,
      fullMoveNumber: 1,
      status: GameStatus.PLAYING,
      positionHistory: [],
      koPoint: -1,
      consecutivePasses: 0,
      capturedByBlack: 0,
      capturedByWhite: 0,
      komi: config.komi > 0 ? config.komi : 3.75,
      boardSize: size
    };
    return state;
  }

  // ================= 基础几何 =================

  private sizeOf(state: GoState): number {
    return state.boardSize > 0 ? state.boardSize : Math.round(Math.sqrt(state.board.length));
  }

  private neighbors(state: GoState, node: number): number[] {
    const size: number = this.sizeOf(state);
    const row: number = Math.floor(node / size);
    const col: number = node % size;
    const result: number[] = [];
    if (row > 0) {
      result.push(node - size);
    }
    if (row < size - 1) {
      result.push(node + size);
    }
    if (col > 0) {
      result.push(node - 1);
    }
    if (col < size - 1) {
      result.push(node + 1);
    }
    return result;
  }

  /** 取某点所在棋块（同色连通）与全部气 */
  private group(board: number[], state: GoState, start: number): GroupInfo {
    const stone: number = board[start];
    const visited: boolean[] = [];
    for (let i: number = 0; i < board.length; i++) {
      visited.push(false);
    }
    const nodes: number[] = [];
    const libertySet: number[] = [];
    const stack: number[] = [start];
    visited[start] = true;
    while (stack.length > 0) {
      const cur: number = stack.pop() as number;
      nodes.push(cur);
      const nbs: number[] = this.neighbors(state, cur);
      for (let i: number = 0; i < nbs.length; i++) {
        const nb: number = nbs[i];
        const v: number = board[nb];
        if (v === GO_EMPTY) {
          if (!libertySet.includes(nb)) {
            libertySet.push(nb);
          }
        } else if (v === stone && !visited[nb]) {
          visited[nb] = true;
          stack.push(nb);
        }
      }
    }
    const info: GroupInfo = { nodes: nodes, liberties: libertySet };
    return info;
  }

  // ================= 走法生成 =================

  generateMoves(state: BaseGameState, from: number): GameMove[] {
    return this.generateAllMoves(state);
  }

  generateAllMoves(state: BaseGameState): GameMove[] {
    const s: GoState = state as GoState;
    const result: GameMove[] = [];
    if (s.status !== GameStatus.PLAYING) {
      return result;
    }
    for (let node: number = 0; node < s.board.length; node++) {
      if (s.board[node] !== GO_EMPTY) {
        continue;
      }
      const move: GameMove = {
        from: -1, to: node, path: [], captured: [], promotion: 0, flags: MoveFlag.NONE
      };
      if (this.isLegal(s, move)) {
        result.push(move);
      }
    }
    // pass
    const passMove: GameMove = {
      from: -1, to: -1, path: [], captured: [], promotion: 0, flags: MoveFlag.PASS
    };
    result.push(passMove);
    return result;
  }

  getPieceSide(piece: number): number {
    if (piece === GO_BLACK) {
      return 0;
    }
    if (piece === GO_WHITE) {
      return 1;
    }
    return -1;
  }

  // ================= 合法性 =================

  isLegal(state: BaseGameState, move: GameMove): boolean {
    const s: GoState = state as GoState;
    if (s.status !== GameStatus.PLAYING) {
      return false;
    }
    // pass 恒合法
    if ((move.flags & MoveFlag.PASS) !== 0) {
      return true;
    }
    if (move.to < 0 || move.to >= s.board.length) {
      return false;
    }
    if (s.board[move.to] !== GO_EMPTY) {
      return false;
    }
    if (move.to === s.koPoint) {
      return false; // 打劫禁着
    }
    const stone: number = GoRules.stoneOf(s.sideToMove);
    const opponent: number = stone === GO_BLACK ? GO_WHITE : GO_BLACK;

    // 模拟落子 + 提对方无气块
    const next: number[] = s.board.slice();
    next[move.to] = stone;
    let capturedCount: number = 0;
    const nbs: number[] = this.neighbors(s, move.to);
    const checked: boolean[] = [];
    for (let i: number = 0; i < next.length; i++) {
      checked.push(false);
    }
    for (let i: number = 0; i < nbs.length; i++) {
      const nb: number = nbs[i];
      if (next[nb] !== opponent || checked[nb]) {
        continue;
      }
      const info: GroupInfo = this.group(next, s, nb);
      for (let k: number = 0; k < info.nodes.length; k++) {
        checked[info.nodes[k]] = true;
      }
      if (info.liberties.length === 0) {
        capturedCount += info.nodes.length;
        for (let k: number = 0; k < info.nodes.length; k++) {
          next[info.nodes[k]] = GO_EMPTY;
        }
      }
    }

    // 自杀禁着：自己棋块无气且没提子
    if (capturedCount === 0) {
      const ownInfo: GroupInfo = this.group(next, s, move.to);
      if (ownInfo.liberties.length === 0) {
        return false;
      }
    }
    return true;
  }

  // ================= 执行走法 =================

  applyMove(state: BaseGameState, move: GameMove): BaseGameState {
    const s: GoState = state as GoState;
    if (!this.isLegal(s, move)) {
      throw new Error('非法走法');
    }
    const mover: number = s.sideToMove;
    const nextSide: number = 1 - mover;

    // ---- pass ----
    if ((move.flags & MoveFlag.PASS) !== 0) {
      const passes: number = s.consecutivePasses + 1;
      const history: string[] = s.positionHistory.slice();
      history.push(`pass|${nextSide}`);
      const next: GoState = {
        gameType: GameType.GO,
        board: s.board.slice(),
        sideToMove: nextSide,
        halfMoveClock: s.halfMoveClock + 1,
        fullMoveNumber: s.fullMoveNumber + 1,
        status: GameStatus.PLAYING,
        positionHistory: history,
        koPoint: -1,
        consecutivePasses: passes,
        capturedByBlack: s.capturedByBlack,
        capturedByWhite: s.capturedByWhite,
        komi: s.komi,
        boardSize: s.boardSize
      };
      if (passes >= 2) {
        this.finishByScoring(next);
      }
      return next;
    }

    // ---- 落子 ----
    const stone: number = GoRules.stoneOf(mover);
    const opponent: number = stone === GO_BLACK ? GO_WHITE : GO_BLACK;
    const nextBoard: number[] = s.board.slice();
    nextBoard[move.to] = stone;

    // 提对方无气块
    let captured: number = 0;
    let lastCapturedNode: number = -1;
    const nbs: number[] = this.neighbors(s, move.to);
    const checked: boolean[] = [];
    for (let i: number = 0; i < nextBoard.length; i++) {
      checked.push(false);
    }
    for (let i: number = 0; i < nbs.length; i++) {
      const nb: number = nbs[i];
      if (nextBoard[nb] !== opponent || checked[nb]) {
        continue;
      }
      const info: GroupInfo = this.group(nextBoard, s, nb);
      for (let k: number = 0; k < info.nodes.length; k++) {
        checked[info.nodes[k]] = true;
      }
      if (info.liberties.length === 0) {
        captured += info.nodes.length;
        for (let k: number = 0; k < info.nodes.length; k++) {
          nextBoard[info.nodes[k]] = GO_EMPTY;
          lastCapturedNode = info.nodes[k];
        }
      }
    }

    // 打劫判定：恰好提 1 子，且自己新棋块只有 1 口气 → 禁着点为刚提的位置
    let koPoint: number = -1;
    if (captured === 1) {
      const ownInfo: GroupInfo = this.group(nextBoard, s, move.to);
      if (ownInfo.nodes.length === 1 && ownInfo.liberties.length === 1) {
        koPoint = lastCapturedNode;
      }
    }

    const key: string = this.positionKeyOf(nextBoard, nextSide, koPoint);
    const history: string[] = s.positionHistory.slice();
    history.push(key);

    const capturedByBlack: number = mover === 0 ? s.capturedByBlack + captured : s.capturedByBlack;
    const capturedByWhite: number = mover === 1 ? s.capturedByWhite + captured : s.capturedByWhite;

    const next: GoState = {
      gameType: GameType.GO,
      board: nextBoard,
      sideToMove: nextSide,
      halfMoveClock: 0,
      fullMoveNumber: s.fullMoveNumber + 1,
      status: GameStatus.PLAYING,
      positionHistory: history,
      koPoint: koPoint,
      consecutivePasses: 0,
      capturedByBlack: capturedByBlack,
      capturedByWhite: capturedByWhite,
      komi: s.komi,
      boardSize: s.boardSize
    };
    return next;
  }

  // ================= 数子终局 =================

  /** 中国规则数子：黑 = 黑子 + 黑空；白 = 白子 + 白空 + 贴目 */
  private finishByScoring(state: GoState): void {
    const size: number = this.sizeOf(state);
    let blackStones: number = 0;
    let whiteStones: number = 0;
    for (let i: number = 0; i < state.board.length; i++) {
      if (state.board[i] === GO_BLACK) {
        blackStones++;
      } else if (state.board[i] === GO_WHITE) {
        whiteStones++;
      }
    }
    // 空区域归属
    const visited: boolean[] = [];
    for (let i: number = 0; i < state.board.length; i++) {
      visited.push(false);
    }
    let blackTerritory: number = 0;
    let whiteTerritory: number = 0;
    for (let node: number = 0; node < state.board.length; node++) {
      if (state.board[node] !== GO_EMPTY || visited[node]) {
        continue;
      }
      // flood fill 空区域
      const region: number[] = [];
      const stack: number[] = [node];
      visited[node] = true;
      let touchesBlack: boolean = false;
      let touchesWhite: boolean = false;
      while (stack.length > 0) {
        const cur: number = stack.pop() as number;
        region.push(cur);
        const nbs: number[] = this.neighbors(state, cur);
        for (let i: number = 0; i < nbs.length; i++) {
          const nb: number = nbs[i];
          const v: number = state.board[nb];
          if (v === GO_BLACK) {
            touchesBlack = true;
          } else if (v === GO_WHITE) {
            touchesWhite = true;
          } else if (v === GO_EMPTY && !visited[nb]) {
            visited[nb] = true;
            stack.push(nb);
          }
        }
      }
      if (touchesBlack && !touchesWhite) {
        blackTerritory += region.length;
      } else if (touchesWhite && !touchesBlack) {
        whiteTerritory += region.length;
      }
    }
    const blackScore: number = blackStones + blackTerritory;
    const whiteScore: number = whiteStones + whiteTerritory + state.komi;
    if (blackScore > whiteScore) {
      state.status = GameStatus.BLACK_WIN;
    } else if (whiteScore > blackScore) {
      state.status = GameStatus.WHITE_WIN;
    } else {
      state.status = GameStatus.DRAW;
    }
    // 记录分数到 halfMoveClock 之外无处存放，用 result 计算时重算
    this.lastBlackScore = blackScore;
    this.lastWhiteScore = whiteScore;
  }

  /** 最近一次数子结果（getResult 使用） */
  public lastBlackScore: number = 0;
  public lastWhiteScore: number = 0;

  /** 对外：计算当前局面数子结果（不改变状态） */
  computeScore(state: BaseGameState): number[] {
    const s: GoState = state as GoState;
    const snapshot: GoState = {
      gameType: s.gameType, board: s.board.slice(), sideToMove: s.sideToMove,
      halfMoveClock: s.halfMoveClock, fullMoveNumber: s.fullMoveNumber,
      status: s.status, positionHistory: [], koPoint: s.koPoint,
      consecutivePasses: s.consecutivePasses, capturedByBlack: s.capturedByBlack,
      capturedByWhite: s.capturedByWhite, komi: s.komi, boardSize: s.boardSize
    };
    this.finishByScoring(snapshot);
    return [this.lastBlackScore, this.lastWhiteScore];
  }

  // ================= 状态与结果 =================

  getStatus(state: BaseGameState): GameStatus {
    return (state as GoState).status;
  }

  getResult(state: BaseGameState): GameResult | null {
    const s: GoState = state as GoState;
    if (s.status === GameStatus.PLAYING) {
      return null;
    }
    const scores: number[] = this.computeScore(s);
    const black: number = scores[0];
    const white: number = scores[1];
    let winner: number = -1;
    if (s.status === GameStatus.BLACK_WIN) {
      winner = 0;
    } else if (s.status === GameStatus.WHITE_WIN) {
      winner = 1;
    }
    const diff: number = Math.abs(black - white);
    const detail: string = winner < 0
      ? `和棋（黑 ${black} : 白 ${white}）`
      : `${winner === 0 ? '黑' : '白'}胜 ${diff.toFixed(2)} 子（黑 ${black} : 白 ${white}，贴 ${s.komi}）`;
    const result: GameResult = {
      status: s.status, winner: winner,
      reason: 'scoring', detail: detail
    };
    return result;
  }

  // ================= 记谱 =================

  private columnLetter(col: number): string {
    // 标准围棋列名跳过 I
    const letters: string = 'ABCDEFGHJKLMNOPQRST';
    return letters.charAt(col);
  }

  toNotation(state: BaseGameState, move: GameMove): string {
    const s: GoState = state as GoState;
    if ((move.flags & MoveFlag.PASS) !== 0) {
      return 'pass';
    }
    const size: number = this.sizeOf(s);
    const row: number = Math.floor(move.to / size);
    const col: number = move.to % size;
    return `${this.columnLetter(col)}${size - row}`;
  }

  getPositionKey(state: BaseGameState): string {
    const s: GoState = state as GoState;
    return this.positionKeyOf(s.board, s.sideToMove, s.koPoint);
  }

  private positionKeyOf(board: number[], side: number, ko: number): string {
    let key: string = '';
    for (let i: number = 0; i < board.length; i++) {
      const v: number = board[i];
      key += v === GO_EMPTY ? '.' : (v === GO_BLACK ? 'b' : 'w');
    }
    return `${key}|${side}|${ko}`;
  }
}
