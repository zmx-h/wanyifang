// [API 23+] 中国跳棋规则引擎（六角星 121 格）
// 位置：entry/src/main/ets/core/rules/checkers/CheckersRules.ets
//
// 规则：
//   - 每人 10 子，起始角 = 自己的角，目标角 = 对面角
//   - 走法一：单步移动到相邻空位（6 方向）
//   - 走法二：连续跳——跨过任意一枚棋子落到对称空位，可连跳；
//             连跳过程中每个落点都是一个可选终点（允许中途停止）
//   - 胜负：某方 10 子全部进入目标角即获胜
//
// 两人对局：玩家 0 角 0 → 角 3；玩家 1 角 3 → 角 0
// 六人对局：玩家 k 角 k → 角 (k+3) % 6

import type { BaseGameState, CheckersState } from '../../model/GameState';
import type { GameMove } from '../../model/GameMove';
import { GameStatus, GameType, MoveFlag, winStatusOf } from '../../model/GameTypes';
import type { GameConfig, GameResult, ValidationResult } from '../../model/GameTypes';
import type { GameRules } from '../IGameRules';
import type { IBoardTopology } from '../../topology/IBoardTopology';
import { StarTopology } from '../../topology/StarTopology';

export const CK_EMPTY: number = -1;
const SIDE_OFFSET: number = 16;

export class CheckersRules implements GameRules<BaseGameState> {
  readonly gameType: GameType = GameType.CHINESE_CHECKERS;
  readonly displayName: string = '跳棋';
  readonly minPlayers: number = 2;
  readonly maxPlayers: number = 6;

  private star: StarTopology = new StarTopology();

  static pieceOf(side: number): number {
    return side * SIDE_OFFSET + 1;
  }

  /** 玩家编号 0~5（支持六人局） */
  static sideOf(piece: number): number {
    return Math.floor(piece / SIDE_OFFSET);
  }

  getPieceSide(piece: number): number {
    if (piece < 0) {
      return -1;
    }
    return CheckersRules.sideOf(piece);
  }

  validateConfig(config: GameConfig): ValidationResult {
    if (config.playerCount < 2 || config.playerCount > 6) {
      const fail: ValidationResult = { valid: false, message: '跳棋支持 2~6 人对局' };
      return fail;
    }
    const ok: ValidationResult = { valid: true, message: '' };
    return ok;
  }

  createTopology(config: GameConfig): IBoardTopology {
    return new StarTopology();
  }

  createInitialState(config: GameConfig): BaseGameState {
    const topology: StarTopology = new StarTopology();
    const board: number[] = [];
    for (let i: number = 0; i < topology.nodeCount; i++) {
      board.push(CK_EMPTY);
    }
    const playerCount: number = config.playerCount >= 2 && config.playerCount <= 6 ? config.playerCount : 2;
    // 角分配（标准中国跳棋）：2 人用对面角，3/4/5 人均衡分布
    const cornerLayouts: number[][] = [
      [],
      [],
      [0, 3],
      [0, 2, 4],
      [0, 1, 3, 4],
      [0, 1, 2, 3, 4],
      [0, 1, 2, 3, 4, 5]
    ];
    const homes: number[] = cornerLayouts[playerCount];
    const homeCorners: number[] = [];
    const targetCorners: number[] = [];
    for (let p: number = 0; p < playerCount; p++) {
      const home: number = homes[p];
      homeCorners.push(home);
      targetCorners.push((home + 3) % 6);
      const homeNodes: number[] = topology.getCornerNodes(home);
      for (let i: number = 0; i < homeNodes.length; i++) {
        board[homeNodes[i]] = CheckersRules.pieceOf(p);
      }
    }
    const state: CheckersState = {
      gameType: GameType.CHINESE_CHECKERS,
      board: board,
      sideToMove: config.firstPlayer,
      halfMoveClock: 0,
      fullMoveNumber: 1,
      status: GameStatus.PLAYING,
      positionHistory: [],
      homeCorners: homeCorners,
      targetCorners: targetCorners,
      playerCount: playerCount,
      finishedOrder: []
    };
    return state;
  }

  // ================= 走法生成 =================

  generateMoves(state: BaseGameState, from: number): GameMove[] {
    const s: CheckersState = state as CheckersState;
    const result: GameMove[] = [];
    if (from < 0 || from >= s.board.length) {
      return result;
    }
    const piece: number = s.board[from];
    if (piece === CK_EMPTY || CheckersRules.sideOf(piece) !== s.sideToMove) {
      return result;
    }
    // 单步
    const nbs: number[] = this.star.getNeighbors(from);
    for (let i: number = 0; i < nbs.length; i++) {
      if (s.board[nbs[i]] === CK_EMPTY) {
        const move: GameMove = {
          from: from, to: nbs[i], path: [], captured: [], promotion: 0, flags: MoveFlag.NONE
        };
        result.push(move);
      }
    }
    // 连跳
    const visited: boolean[] = [];
    for (let i: number = 0; i < s.board.length; i++) {
      visited.push(false);
    }
    const path: number[] = [];
    this.collectJumps(s, from, from, visited, path, result);
    return result;
  }

  /** DFS 枚举所有跳跃路径；每个落点都是一个可选终点 */
  private collectJumps(s: CheckersState, from: number, current: number,
    visited: boolean[], path: number[], result: GameMove[]): void {
    const nbs: number[] = this.star.getNeighbors(current);
    for (let i: number = 0; i < nbs.length; i++) {
      const over: number = nbs[i];
      if (s.board[over] === CK_EMPTY || visited[over]) {
        continue; // 必须跨过一枚棋子，且同一枚不能重复跨
      }
      const target: number = this.star.getJumpTarget(current, over);
      if (target < 0 || s.board[target] !== CK_EMPTY) {
        continue;
      }
      visited[over] = true;
      path.push(target);
      const pathCopy: number[] = [];
      for (let k: number = 0; k < path.length; k++) {
        pathCopy.push(path[k]);
      }
      const move: GameMove = {
        from: from, to: target, path: pathCopy, captured: [], promotion: 0,
        flags: path.length > 1 ? MoveFlag.MULTI_JUMP : MoveFlag.NONE
      };
      result.push(move);
      this.collectJumps(s, from, target, visited, path, result);
      path.pop();
      visited[over] = false;
    }
  }

  generateAllMoves(state: BaseGameState): GameMove[] {
    const s: CheckersState = state as CheckersState;
    const result: GameMove[] = [];
    for (let node: number = 0; node < s.board.length; node++) {
      const piece: number = s.board[node];
      if (piece === CK_EMPTY || CheckersRules.sideOf(piece) !== s.sideToMove) {
        continue;
      }
      const moves: GameMove[] = this.generateMoves(s, node);
      for (let i: number = 0; i < moves.length; i++) {
        result.push(moves[i]);
      }
    }
    return result;
  }

  isLegal(state: BaseGameState, move: GameMove): boolean {
    const s: CheckersState = state as CheckersState;
    if (s.status !== GameStatus.PLAYING) {
      return false;
    }
    if (move.from < 0 || move.from >= s.board.length || move.to < 0 || move.to >= s.board.length) {
      return false;
    }
    const piece: number = s.board[move.from];
    if (piece === CK_EMPTY || CheckersRules.sideOf(piece) !== s.sideToMove) {
      return false;
    }
    const moves: GameMove[] = this.generateMoves(s, move.from);
    for (let i: number = 0; i < moves.length; i++) {
      if (moves[i].to === move.to) {
        return true;
      }
    }
    return false;
  }

  applyMove(state: BaseGameState, move: GameMove): BaseGameState {
    const s: CheckersState = state as CheckersState;
    if (!this.isLegal(s, move)) {
      throw new Error(`非法走法: ${move.from}->${move.to}`);
    }
    const piece: number = s.board[move.from];
    const mover: number = s.sideToMove;
    const nextBoard: number[] = s.board.slice();
    nextBoard[move.to] = piece;
    nextBoard[move.from] = CK_EMPTY;

    const nextSide: number = this.nextSide(s, mover);
    const key: string = this.positionKey(nextBoard, nextSide);
    const history: string[] = s.positionHistory.slice();
    history.push(key);

    const next: CheckersState = {
      gameType: GameType.CHINESE_CHECKERS,
      board: nextBoard,
      sideToMove: nextSide,
      halfMoveClock: s.halfMoveClock + 1,
      fullMoveNumber: mover === s.playerCount - 1 ? s.fullMoveNumber + 1 : s.fullMoveNumber,
      status: GameStatus.PLAYING,
      positionHistory: history,
      homeCorners: s.homeCorners,
      targetCorners: s.targetCorners,
      playerCount: s.playerCount,
      finishedOrder: s.finishedOrder.slice()
    };

    // 胜负：某方全部棋子进入目标角
    for (let p: number = 0; p < s.playerCount; p++) {
      if (this.isPlayerFinished(next, p)) {
        if (!next.finishedOrder.includes(p)) {
          next.finishedOrder.push(p);
        }
      }
    }
    if (next.finishedOrder.length > 0) {
      next.status = CheckersRules.statusOfOrder(next.finishedOrder[0]);
      return next;
    }
    // 无子可动判负（通行跳棋约定；仅 2 人局启用，多人局名次规则另行处理、保持现状）
    if (s.playerCount === 2 && this.generateAllMoves(next).length === 0) {
      next.endReason = 'blocked';
      next.blockedSide = nextSide;
      next.status = winStatusOf(GameType.CHINESE_CHECKERS, mover);
    }
    return next;
  }

  /** 名次首位 -> 胜方状态（0/1/2 映射三种胜方，>=3 保留 DRAW 并在 detail 写明名次） */
  static statusOfOrder(winner: number): GameStatus {
    if (winner === 0) {
      return GameStatus.BLACK_WIN;
    }
    if (winner === 1) {
      return GameStatus.WHITE_WIN;
    }
    if (winner === 2) {
      return GameStatus.RED_WIN;
    }
    return GameStatus.DRAW;
  }

  /** 把 finishedOrder 拼成含获胜玩家与名次的结果说明 */
  static rankingDetail(s: CheckersState): string {
    if (s.finishedOrder.length === 0) {
      return '对局结束';
    }
    const parts: string[] = [];
    for (let i: number = 0; i < s.finishedOrder.length; i++) {
      parts.push(`玩家${s.finishedOrder[i] + 1}（第${i + 1}名）`);
    }
    return `玩家${s.finishedOrder[0] + 1}获胜；名次：${parts.join('、')}`;
  }

  /** 轮转下一位玩家 */
  private nextSide(s: CheckersState, mover: number): number {
    return (mover + 1) % s.playerCount;
  }

  /** 某方 10 子是否全部在目标角内 */
  isPlayerFinished(s: CheckersState, player: number): boolean {
    const target: number = s.targetCorners[player];
    const cornerNodes: number[] = this.star.getCornerNodes(target);
    let inCorner: number = 0;
    for (let i: number = 0; i < s.board.length; i++) {
      const p: number = s.board[i];
      if (p !== CK_EMPTY && CheckersRules.sideOf(p) === player) {
        if (cornerNodes.includes(i)) {
          inCorner++;
        }
      }
    }
    return inCorner >= 10;
  }

  getStatus(state: BaseGameState): GameStatus {
    return (state as CheckersState).status;
  }

  getResult(state: BaseGameState): GameResult | null {
    const s: CheckersState = state as CheckersState;
    if (s.status === GameStatus.PLAYING) {
      return null;
    }
    // 无子可动判负（2 人局）：无子可动的一方负
    if (s.endReason === 'blocked' && s.blockedSide !== undefined) {
      const winner: number = 1 - s.blockedSide;
      const result2: GameResult = {
        status: s.status, winner: winner, reason: 'blocked',
        detail: `玩家${s.blockedSide + 1} 无子可动，判负`
      };
      return result2;
    }
    let winner: number = -1;
    let detail: string = '';
    if (s.finishedOrder.length > 0) {
      winner = s.finishedOrder[0];
      detail = CheckersRules.rankingDetail(s);
    } else if (s.status === GameStatus.BLACK_WIN) {
      winner = 0;
      detail = '先手方胜（全部到达对面角）';
    } else if (s.status === GameStatus.WHITE_WIN) {
      winner = 1;
      detail = '后手方胜（全部到达对面角）';
    } else if (s.status === GameStatus.RED_WIN) {
      winner = 2;
      detail = '玩家3胜（全部到达对面角）';
    } else {
      detail = '对局结束';
    }
    const result: GameResult = {
      status: s.status, winner: winner, reason: 'all_home', detail: detail
    };
    return result;
  }

  toNotation(state: BaseGameState, move: GameMove): string {
    const s: CheckersState = state as CheckersState;
    const piece: number = s.board[move.from];
    const side: number = piece === CK_EMPTY ? 0 : CheckersRules.sideOf(piece);
    const prefix: string = side === 0 ? '黑' : '白';
    if (move.path.length > 1) {
      return `${prefix}${move.from}⇒${move.to}（${move.path.length} 连跳）`;
    }
    if (move.path.length === 1) {
      return `${prefix}${move.from}→${move.to}（跳）`;
    }
    return `${prefix}${move.from}→${move.to}`;
  }

  getPositionKey(state: BaseGameState): string {
    const s: CheckersState = state as CheckersState;
    return this.positionKey(s.board, s.sideToMove);
  }

  private positionKey(board: number[], side: number): string {
    let key: string = '';
    for (let i: number = 0; i < board.length; i++) {
      const v: number = board[i];
      key += v === CK_EMPTY ? '.' : String.fromCharCode(97 + Math.floor(v / SIDE_OFFSET));
    }
    return `${key}|${side}`;
  }
}
