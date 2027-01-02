// [API 23+] 围棋规则引擎（中国规则 · 数子法）
// 位置：entry/src/main/ets/core/rules/go/GoRules.ets
//
// 棋盘：size × size（默认 19），node = row * size + col
// 棋子：1 = 黑（side 0），2 = 白（side 1），-1 = 空
//
// 已实现规则：
//   - 落子、气、提子（单子与整块）
//   - 禁入点（自杀禁着，提子时除外）
//   - 打劫（简单劫：koPoint 禁着）+ 全局同形禁着（superko，中国规则 2002 禁止全局同形）
//   - pass（连续两次 pass 终局；终局时若无手工死子标记则按启发式预标死子后再数子）
//   - 终局数子法：黑 = 黑子 + 黑空；白 = 白子 + 白空 + 贴目（默认 3¾ 子）
//     数子前先移除死子（state.deadNodes 标记或启发式预标，详见 computeScoreWithDead）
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

  /** 四邻节点（纯函数；越界由行列范围保证） */
  static neighborsOf(node: number, size: number): number[] {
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

  /** 局面 32 位哈希（盘面 + 行棋方；superko 粗筛用，命中后仍会做盘面前缀精确比对） */
  static positionHashOf(board: number[], side: number): number {
    let h: number = 2166136261;
    for (let i: number = 0; i < board.length; i++) {
      h = Math.imul(h ^ (board[i] + 1), 16777619);
    }
    h = Math.imul(h ^ (side + 1), 2166136261);
    return h >>> 0;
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
      positionHistory: [this.positionKeyOf(board, config.firstPlayer, -1)],
      positionHashes: [GoRules.positionHashOf(board, config.firstPlayer)],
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
    // 全局同形禁着（superko，中国规则 2002）：落子后不得复现任一历史局面（按盘面 + 行棋方比较，
    // koPoint 是盘面的派生信息不参与比较；pass 不产生新局面）。先用 32 位哈希粗筛再精确比对前缀。
    if (!this.isSuperkoLegal(s, next)) {
      return false;
    }
    return true;
  }

  /** 落子后的局面（盘面 + 行棋方）是否未与历史局面同形（纯函数；入参 next 为模拟盘面） */
  private isSuperkoLegal(s: GoState, nextBoard: number[]): boolean {
    const nextSide: number = 1 - s.sideToMove;
    const sameKey: string = this.boardSideKeyOf(nextBoard, nextSide);
    const sameHash: number = GoRules.positionHashOf(nextBoard, nextSide);
    const hashes: number[] = s.positionHashes !== undefined ? s.positionHashes : [];
    const history: string[] = s.positionHistory;
    for (let i: number = 0; i < hashes.length && i < history.length; i++) {
      if (hashes[i] === sameHash && history[i].indexOf(sameKey) === 0) {
        return false; // history[i] 形如 `${盘面}|${行棋方}|${劫点}`，前缀命中即全局同形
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
      const hashes: number[] = s.positionHashes !== undefined ? s.positionHashes.slice() : [];
      hashes.push(-1); // pass 不产生新局面，哨兵值与 history 保持对齐
      const next: GoState = {
        gameType: GameType.GO,
        board: s.board.slice(),
        sideToMove: nextSide,
        halfMoveClock: s.halfMoveClock + 1,
        fullMoveNumber: s.fullMoveNumber + 1,
        status: GameStatus.PLAYING,
        positionHistory: history,
        positionHashes: hashes,
        koPoint: -1,
        consecutivePasses: passes,
        capturedByBlack: s.capturedByBlack,
        capturedByWhite: s.capturedByWhite,
        komi: s.komi,
        boardSize: s.boardSize,
        deadNodes: s.deadNodes !== undefined ? s.deadNodes.slice() : undefined
      };
      if (passes >= 2) {
        // 终局数子：优先使用已有死子标记（数子确认流程写入）；否则启发式预标（保守，宁漏勿误）
        if (next.deadNodes === undefined) {
          next.deadNodes = GoRules.suggestDeadGroups(next);
        }
        const scores: number[] = this.scoreOf(next);
        next.status = this.statusOfScores(scores[0], scores[1]);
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
    const hashes: number[] = s.positionHashes !== undefined ? s.positionHashes.slice() : [];
    hashes.push(GoRules.positionHashOf(nextBoard, nextSide));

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
      positionHashes: hashes,
      koPoint: koPoint,
      consecutivePasses: 0,
      capturedByBlack: capturedByBlack,
      capturedByWhite: capturedByWhite,
      komi: s.komi,
      boardSize: s.boardSize,
      deadNodes: s.deadNodes !== undefined ? s.deadNodes.slice() : undefined
    };
    return next;
  }

  // ================= 数子终局 =================

  /** 中国规则数子（纯函数）：黑 = 黑子 + 黑空；白 = 白子 + 白空 + 贴目；返回 [黑, 白]
   *  若 state.deadNodes 非空：死子按已提处理（先从盘面移除再数子，中国规则·数子法终局口径） */
  private scoreOf(state: GoState): number[] {
    const dead: number[] = state.deadNodes !== undefined && state.deadNodes.length > 0
      ? state.deadNodes : [];
    let board: number[] = state.board;
    if (dead.length > 0) {
      board = state.board.slice();
      for (let i: number = 0; i < dead.length; i++) {
        const n: number = dead[i];
        if (n >= 0 && n < board.length) {
          board[n] = GO_EMPTY;
        }
      }
    }
    let blackStones: number = 0;
    let whiteStones: number = 0;
    for (let i: number = 0; i < board.length; i++) {
      if (board[i] === GO_BLACK) {
        blackStones++;
      } else if (board[i] === GO_WHITE) {
        whiteStones++;
      }
    }
    // 空区域归属
    const visited: boolean[] = [];
    for (let i: number = 0; i < board.length; i++) {
      visited.push(false);
    }
    let blackTerritory: number = 0;
    let whiteTerritory: number = 0;
    for (let node: number = 0; node < board.length; node++) {
      if (board[node] !== GO_EMPTY || visited[node]) {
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
          const v: number = board[nb];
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
    return [blackScore, whiteScore];
  }

  /** 分数 -> 终局状态（纯函数，不改动规则实例或入参） */
  private statusOfScores(blackScore: number, whiteScore: number): GameStatus {
    if (blackScore > whiteScore) {
      return GameStatus.BLACK_WIN;
    }
    if (whiteScore > blackScore) {
      return GameStatus.WHITE_WIN;
    }
    return GameStatus.DRAW;
  }

  /** 对外：计算当前局面数子结果（纯函数，不改变状态或规则实例；兼容旧签名，不计死子清理） */
  computeScore(state: BaseGameState): number[] {
    return this.scoreOf(state as GoState);
  }

  /** 对外：按指定死子标记数子（纯函数）：先把 deadNodes 指定的整组死子从盘面移除再按中国数子法计分 */
  computeScoreWithDead(state: BaseGameState, deadNodes: number[]): number[] {
    const s: GoState = state as GoState;
    const marked: GoState = {
      gameType: s.gameType, board: s.board, sideToMove: s.sideToMove,
      halfMoveClock: s.halfMoveClock, fullMoveNumber: s.fullMoveNumber,
      status: s.status, positionHistory: s.positionHistory,
      koPoint: s.koPoint, consecutivePasses: s.consecutivePasses,
      capturedByBlack: s.capturedByBlack, capturedByWhite: s.capturedByWhite,
      komi: s.komi, boardSize: s.boardSize, deadNodes: deadNodes
    };
    return this.scoreOf(marked);
  }

  /** 返回克隆的 GoState 并写入死子标记（纯函数；供数子确认流程把标记带入终局数子） */
  static withDeadMarks(state: GoState, deadNodes: number[]): GoState {
    const next: GoState = {
      gameType: state.gameType, board: state.board.slice(), sideToMove: state.sideToMove,
      halfMoveClock: state.halfMoveClock, fullMoveNumber: state.fullMoveNumber,
      status: state.status, positionHistory: state.positionHistory.slice(),
      koPoint: state.koPoint, consecutivePasses: state.consecutivePasses,
      capturedByBlack: state.capturedByBlack, capturedByWhite: state.capturedByWhite,
      komi: state.komi, boardSize: state.boardSize,
      deadNodes: deadNodes.slice(),
      positionHashes: state.positionHashes !== undefined ? state.positionHashes.slice() : []
    };
    return next;
  }

  /** 棋盘尺寸（纯函数） */
  static boardSizeOf(board: number[], state: GoState): number {
    if (state.boardSize > 0) {
      return state.boardSize;
    }
    const guess: number = Math.round(Math.sqrt(board.length));
    return guess > 0 ? guess : Math.floor(Math.sqrt(board.length));
  }

  /** 取某点所在同色连通块（纯函数，用四邻 adjacency；不区分死活） */
  static groupAt(board: number[], state: GoState, node: number): number[] {
    const size: number = GoRules.boardSizeOf(board, state);
    const stone: number = board[node];
    const result: number[] = [];
    if (stone !== GO_BLACK && stone !== GO_WHITE) {
      return result;
    }
    const visited: boolean[] = [];
    for (let i: number = 0; i < board.length; i++) {
      visited.push(false);
    }
    const stack: number[] = [node];
    visited[node] = true;
    while (stack.length > 0) {
      const cur: number = stack.pop() as number;
      result.push(cur);
      const nbs: number[] = GoRules.neighborsOf(cur, size);
      for (let i: number = 0; i < nbs.length; i++) {
        const nb: number = nbs[i];
        if (!visited[nb] && board[nb] === stone) {
          visited[nb] = true;
          stack.push(nb);
        }
      }
    }
    return result;
  }

  /** 某棋块的全部气（空邻点去重，纯函数） */
  static libertiesOf(board: number[], state: GoState, nodes: number[]): number[] {
    const size: number = GoRules.boardSizeOf(board, state);
    const libs: number[] = [];
    for (let i: number = 0; i < nodes.length; i++) {
      const nbs: number[] = GoRules.neighborsOf(nodes[i], size);
      for (let k: number = 0; k < nbs.length; k++) {
        const nb: number = nbs[k];
        if (board[nb] === GO_EMPTY && !libs.includes(nb)) {
          libs.push(nb);
        }
      }
    }
    return libs;
  }

  /**
   * 启发式预标死子（纯函数，保守口径：宁可漏标不可误标，供人机/本地数子确认与联机 v1 自动标记）：
   *   - 连通块气数 === 1 的块；或
   *   - 块大小 <= 2 且气数 <= 2 且每个气点均被对方/块自身紧围（无外逃空间）；或
   *   - 块大小 <= 6 且气数 === 0（仅人工构造/特殊局面可能出现的无气小块，按死子处理）。
   * 气数为 0 的大块（如满盘测试局面）无法判断，一律不标。仅作预标：人机/本地模式可在数子确认阶段
   * 手动整组调整（见 GameSessionVM.toggleDeadGroup）。
   */
  static suggestDeadGroups(state: GoState): number[] {
    const board: number[] = state.board;
    const size: number = GoRules.boardSizeOf(board, state);
    const dead: number[] = [];
    const visited: boolean[] = [];
    for (let i: number = 0; i < board.length; i++) {
      visited.push(false);
    }
    for (let node: number = 0; node < board.length; node++) {
      if (board[node] !== GO_BLACK && board[node] !== GO_WHITE) {
        continue;
      }
      if (visited[node]) {
        continue;
      }
      const nodes: number[] = GoRules.groupAt(board, state, node);
      for (let k: number = 0; k < nodes.length; k++) {
        visited[nodes[k]] = true;
      }
      const libs: number[] = GoRules.libertiesOf(board, state, nodes);
      let isDead: boolean = libs.length === 1;
      if (!isDead && libs.length === 0 && nodes.length <= 6) {
        isDead = true; // 无气小块（人工构造局面）按死子处理；大块不标（满盘等无法判断）
      }
      if (!isDead && libs.length === 2 && nodes.length <= 2
        && GoRules.libertiesAreEnclosed(board, size, libs, nodes)) {
        isDead = true;
      }
      if (isDead) {
        for (let k: number = 0; k < nodes.length; k++) {
          dead.push(nodes[k]);
        }
      }
    }
    return dead;
  }

  /** 气点是否被紧围：气的四邻只能是该块棋子、对方棋子、边界或同块的其他气（无外逃空间） */
  private static libertiesAreEnclosed(board: number[], size: number, libs: number[],
    nodes: number[]): boolean {
    for (let i: number = 0; i < libs.length; i++) {
      const nbs: number[] = GoRules.neighborsOf(libs[i], size);
      for (let k: number = 0; k < nbs.length; k++) {
        const nb: number = nbs[k];
        const v: number = board[nb];
        if (v === GO_EMPTY && !libs.includes(nb)) {
          return false; // 气点连通到更大的空间 → 未被紧围
        }
        if (v !== GO_EMPTY && v !== board[nodes[0]] && !nodes.includes(nb)) {
          return false; // 气点紧邻同色友军 → 存在连回空间，保守不标
        }
      }
    }
    return true;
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
    const deadCount: number = s.deadNodes !== undefined ? s.deadNodes.length : 0;
    const deadNote: string = deadCount > 0 ? `，含移除死子 ${deadCount} 枚` : '';
    const diff: number = Math.abs(black - white);
    const detail: string = winner < 0
      ? `和棋（黑 ${black} : 白 ${white}${deadNote}）`
      : `${winner === 0 ? '黑' : '白'}胜 ${diff.toFixed(2)} 子（黑 ${black} : 白 ${white}，贴 ${s.komi}${deadNote}）`;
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

  /** superko 比较键：盘面 + 行棋方（劫点是盘面的派生信息，不参与全局同形比较） */
  private boardSideKeyOf(board: number[], side: number): string {
    let key: string = '';
    for (let i: number = 0; i < board.length; i++) {
      const v: number = board[i];
      key += v === GO_EMPTY ? '.' : (v === GO_BLACK ? 'b' : 'w');
    }
    return `${key}|${side}`;
  }
}
