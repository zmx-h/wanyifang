// [API 23+] 通用棋类搜索框架：negamax + alpha-beta + 迭代加深 + 静态吃子搜索（quiescence）
// 位置：entry/src/main/ets/core/ai/NegamaxSearch.ets
//
// 使用方：XiangqiAi / ChessAi / CheckersAi（通过 SearchEvaluator 注入棋种评估与排序）
// 约束：
//   - 只读 rules / state，不修改入参；所有搜索状态保存在本次 search 调用新建的实例字段中；
//   - 时间预算每 64 个节点检查一次 Date.now()，节点数上限每个节点检查；
//   - 超时即置 aborted，递归逐层返回，根节点丢弃未完成的迭代，保留上一次完整深度结果；
//   - 将杀/终局分用 ±(100000 - ply) 区分（越快将杀分越高），和棋 0；
//   - 伪合法走法（象棋/国象 generateAllMoves）必须先经 rules.isLegal 过滤。

import type { BaseGameState } from '../model/GameState';
import type { GameMove } from '../model/GameMove';
import { GameStatus } from '../model/GameTypes';
import type { GameResult } from '../model/GameTypes';
import type { GameRules } from '../rules/IGameRules';

/** 棋种评估回调 */
export interface SearchEvaluator {
  /** 从 side 视角给局面打分（静态分，绝对值应远小于 100000） */
  evaluate(state: BaseGameState, side: number): number;
  /** 走法排序分（越大越先搜），通常为 MVV-LVA 与升变加成 */
  moveOrderScore(state: BaseGameState, move: GameMove): number;
  /** 是否为静态搜索应延伸的战术走法（吃子/升变等） */
  isTactical(state: BaseGameState, move: GameMove): boolean;
}

/** 搜索预算 */
export interface SearchBudget {
  maxDepth: number;
  timeBudgetMs: number;
  nodeLimit: number;
  /** 静态吃子搜索最大延伸层数，0 表示关闭 */
  quiescenceDepth: number;
}

/** 搜索输出 */
export interface SearchOutcome {
  move: GameMove | null;
  score: number;
  depth: number;
  nodes: number;
  aborted: boolean;
}

interface ScoredMove {
  move: GameMove;
  score: number;
}

interface IterResult {
  completed: boolean;
  move: GameMove;
  score: number;
}

const MATE_SCORE: number = 100000;
const INF_SCORE: number = 1000000000;

function sameMove(a: GameMove, b: GameMove): boolean {
  return a.from === b.from && a.to === b.to && a.promotion === b.promotion && a.flags === b.flags;
}

export class NegamaxSearch {
  private readonly rules: GameRules<BaseGameState>;
  private readonly evaluator: SearchEvaluator;
  private readonly quiescenceDepth: number;

  private nodes: number = 0;
  private aborted: boolean = false;
  private nodeLimit: number = 1;
  private deadline: number = 0;

  constructor(rules: GameRules<BaseGameState>, evaluator: SearchEvaluator, quiescenceDepth: number) {
    this.rules = rules;
    this.evaluator = evaluator;
    this.quiescenceDepth = quiescenceDepth;
  }

  /** 根搜索：迭代加深，返回最佳走法与完整深度的分数 */
  search(state: BaseGameState, budget: SearchBudget, rootLegal?: GameMove[]): SearchOutcome {
    this.nodes = 0;
    this.aborted = false;
    this.nodeLimit = budget.nodeLimit > 0 ? budget.nodeLimit : 1;
    const budgetMs: number = budget.timeBudgetMs > 0 ? budget.timeBudgetMs : 1;
    this.deadline = Date.now() + budgetMs;

    const rootSide: number = state.sideToMove;
    let rootMoves: GameMove[] = [];
    if (rootLegal !== undefined && rootLegal !== null) {
      rootMoves = rootLegal;
    } else {
      rootMoves = this.legalMoves(state);
    }
    const emptyOutcome: SearchOutcome = {
      move: null, score: 0, depth: 0, nodes: this.nodes, aborted: false
    };
    if (rootMoves.length === 0) {
      return emptyOutcome;
    }

    let ordered: GameMove[] = this.orderMoves(state, rootMoves);
    // 兜底：即使首层超时，也按排序（吃子优先）给出第一着，避免返回 null
    let bestMove: GameMove = ordered[0];
    let bestScore: number = 0;
    let completedDepth: number = 0;
    let wasAborted: boolean = false;

    for (let depth: number = 1; depth <= budget.maxDepth; depth++) {
      if (Date.now() >= this.deadline || this.nodes >= this.nodeLimit) {
        break;
      }
      const iter: IterResult = this.searchRoot(state, ordered, depth, rootSide);
      if (!iter.completed || this.aborted) {
        wasAborted = true;
        break;
      }
      bestMove = iter.move;
      bestScore = iter.score;
      completedDepth = depth;
      ordered = this.moveToFront(ordered, bestMove);
    }

    const outcome: SearchOutcome = {
      move: bestMove,
      score: bestScore,
      depth: completedDepth,
      nodes: this.nodes,
      aborted: wasAborted
    };
    return outcome;
  }

  private searchRoot(state: BaseGameState, ordered: GameMove[], depth: number,
    rootSide: number): IterResult {
    let alpha: number = -INF_SCORE;
    const beta: number = INF_SCORE;
    let bestMove: GameMove = ordered[0];
    let bestScore: number = -INF_SCORE;
    let found: boolean = false;

    for (let i: number = 0; i < ordered.length; i++) {
      const move: GameMove = ordered[i];
      const next: BaseGameState = this.rules.applyMove(state, move);
      let score: number;
      if (next.status !== GameStatus.PLAYING) {
        score = this.terminalScore(next, rootSide, 1);
      } else {
        score = -this.negamax(next, depth - 1, -beta, -alpha, 1);
      }
      if (this.aborted) {
        const failed: IterResult = { completed: false, move: bestMove, score: bestScore };
        return failed;
      }
      if (!found || score > bestScore) {
        bestScore = score;
        bestMove = move;
        found = true;
      }
      if (score > alpha) {
        alpha = score;
      }
    }
    const result: IterResult = { completed: true, move: bestMove, score: bestScore };
    return result;
  }

  private negamax(state: BaseGameState, depth: number, alpha: number, beta: number,
    ply: number): number {
    if (this.aborted) {
      return 0;
    }
    this.nodes++;
    if (this.nodes >= this.nodeLimit) {
      this.aborted = true;
      return 0;
    }
    if ((this.nodes & 63) === 0 && Date.now() >= this.deadline) {
      this.aborted = true;
      return 0;
    }
    if (depth <= 0) {
      return this.quiescence(state, alpha, beta, 0, ply);
    }

    const moves: GameMove[] = this.legalMoves(state);
    if (moves.length === 0) {
      // 无着可走：按被将死处理（象棋困毙同为负；国象逼和已在 applyMove 中判和，不会走到这里）
      return -(MATE_SCORE - ply);
    }
    const ordered: GameMove[] = this.orderMoves(state, moves);
    let best: number = -INF_SCORE;
    let a: number = alpha;
    const mover: number = state.sideToMove;

    for (let i: number = 0; i < ordered.length; i++) {
      const move: GameMove = ordered[i];
      const next: BaseGameState = this.rules.applyMove(state, move);
      let score: number;
      if (next.status !== GameStatus.PLAYING) {
        score = this.terminalScore(next, mover, ply + 1);
      } else {
        score = -this.negamax(next, depth - 1, -beta, -a, ply + 1);
      }
      if (this.aborted) {
        return 0;
      }
      if (score > best) {
        best = score;
      }
      if (best > a) {
        a = best;
      }
      if (a >= beta) {
        break;
      }
    }
    return best;
  }

  /** 静态吃子搜索：只延伸战术走法，上限 quiescenceDepth 层 */
  private quiescence(state: BaseGameState, alpha: number, beta: number, qdepth: number,
    ply: number): number {
    if (this.aborted) {
      return 0;
    }
    const standPat: number = this.evaluator.evaluate(state, state.sideToMove);
    if (qdepth >= this.quiescenceDepth) {
      return standPat;
    }
    this.nodes++;
    if (this.nodes >= this.nodeLimit) {
      this.aborted = true;
      return 0;
    }
    if ((this.nodes & 63) === 0 && Date.now() >= this.deadline) {
      this.aborted = true;
      return 0;
    }

    let best: number = standPat;
    let a: number = alpha;
    if (best > a) {
      a = best;
    }
    if (a >= beta) {
      return best;
    }

    const pseudo: GameMove[] = this.rules.generateAllMoves(state);
    const tactical: GameMove[] = [];
    for (let i: number = 0; i < pseudo.length; i++) {
      const m: GameMove = pseudo[i];
      if (!this.evaluator.isTactical(state, m)) {
        continue;
      }
      if (!this.rules.isLegal(state, m)) {
        continue;
      }
      tactical.push(m);
    }
    if (tactical.length === 0) {
      return best;
    }
    const ordered: GameMove[] = this.orderMoves(state, tactical);
    const mover: number = state.sideToMove;
    for (let i: number = 0; i < ordered.length; i++) {
      const move: GameMove = ordered[i];
      const next: BaseGameState = this.rules.applyMove(state, move);
      let score: number;
      if (next.status !== GameStatus.PLAYING) {
        score = this.terminalScore(next, mover, ply + 1);
      } else {
        score = -this.quiescence(next, -beta, -a, qdepth + 1, ply + 1);
      }
      if (this.aborted) {
        return 0;
      }
      if (score > best) {
        best = score;
      }
      if (best > a) {
        a = best;
      }
      if (a >= beta) {
        break;
      }
    }
    return best;
  }

  /** 终局分：从 moverSide 视角，胜 +(100000 - ply)，负 -(100000 - ply)，和 0 */
  private terminalScore(next: BaseGameState, moverSide: number, ply: number): number {
    const result: GameResult | null = this.rules.getResult(next);
    if (result === null) {
      return 0;
    }
    if (result.winner === moverSide) {
      return MATE_SCORE - ply;
    }
    if (result.winner < 0) {
      return 0;
    }
    return -(MATE_SCORE - ply);
  }

  /** generateAllMoves 伪合法 -> 逐着 isLegal 过滤 */
  private legalMoves(state: BaseGameState): GameMove[] {
    const pseudo: GameMove[] = this.rules.generateAllMoves(state);
    const result: GameMove[] = [];
    for (let i: number = 0; i < pseudo.length; i++) {
      if (this.rules.isLegal(state, pseudo[i])) {
        result.push(pseudo[i]);
      }
    }
    return result;
  }

  private orderMoves(state: BaseGameState, moves: GameMove[]): GameMove[] {
    const scored: ScoredMove[] = [];
    for (let i: number = 0; i < moves.length; i++) {
      const sm: ScoredMove = { move: moves[i], score: this.evaluator.moveOrderScore(state, moves[i]) };
      scored.push(sm);
    }
    scored.sort((a: ScoredMove, b: ScoredMove): number => b.score - a.score);
    const out: GameMove[] = [];
    for (let i: number = 0; i < scored.length; i++) {
      out.push(scored[i].move);
    }
    return out;
  }

  private moveToFront(list: GameMove[], target: GameMove): GameMove[] {
    const out: GameMove[] = [target];
    for (let i: number = 0; i < list.length; i++) {
      if (!sameMove(list[i], target)) {
        out.push(list[i]);
      }
    }
    return out;
  }
}
