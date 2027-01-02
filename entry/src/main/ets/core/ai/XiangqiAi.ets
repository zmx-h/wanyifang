// [API 23+] 中国象棋本地 AI：子力 + 轻量位置分评估，MVV-LVA 排序，negamax + alpha-beta + quiescence
// 位置：entry/src/main/ets/core/ai/XiangqiAi.ets
//
// 棋子编码（读 XiangqiRules 确认）：side * 16 + type；side 0 红、1 黑；type 1 将/帅 2 士/仕 3 象/相
// 4 马 5 车 6 炮 7 兵/卒；空 = -1。side 0 红方 row 9 底线向上（row 减小）为进。
// 所有走法均来自 RuleRegistry 注册的规则，落地前必须通过 rules.isLegal（伪合法已过滤）。

import type { BaseGameState, XiangqiState } from '../model/GameState';
import type { GameMove } from '../model/GameMove';
import type { GameConfig } from '../model/GameTypes';
import { MoveFlag } from '../model/GameTypes';
import type { GameRules } from '../rules/IGameRules';
import { XiangqiRules, XqPieceType, XQ_EMPTY } from '../rules/xiangqi/XiangqiRules';
import type { ResolvedAiOptions, RawDecision } from './AiTypes';
import { shouldBlunder } from './AiTypes';
import { NegamaxSearch } from './NegamaxSearch';
import type { SearchEvaluator, SearchBudget, SearchOutcome } from './NegamaxSearch';

// 子力价值：将 100000（双方都有，差值抵消），车 900，炮 450，马 420，相/仕 200，兵 100
const XQ_VALUES: number[] = [0, 100000, 200, 200, 420, 900, 450, 100];

class XiangqiEvaluator implements SearchEvaluator {
  evaluate(state: BaseGameState, side: number): number {
    const s: XiangqiState = state as XiangqiState;
    const board: number[] = s.board;
    let own: number = 0;
    let opp: number = 0;
    for (let node: number = 0; node < board.length; node++) {
      const piece: number = board[node];
      if (piece === XQ_EMPTY) {
        continue;
      }
      const ps: number = XiangqiRules.sideOf(piece);
      const type: number = XiangqiRules.typeOf(piece);
      const base: number = type >= 1 && type <= 7 ? XQ_VALUES[type] : 0;
      const v: number = base + XiangqiEvaluator.positionBonus(type, ps, node);
      if (ps === side) {
        own += v;
      } else {
        opp += v;
      }
    }
    return own - opp;
  }

  private static positionBonus(type: number, side: number, node: number): number {
    const row: number = XiangqiRules.rowOf(node);
    const col: number = XiangqiRules.colOf(node);
    if (type === XqPieceType.SOLDIER) {
      if (!XiangqiRules.hasCrossedRiver(side, row)) {
        return 0;
      }
      // 过河 +100；深入敌方腹地再 +100；中路兵略加
      let bonus: number = 100;
      if (side === 0 && row <= 3) {
        bonus += 100;
      } else if (side === 1 && row >= 6) {
        bonus += 100;
      }
      if (col >= 3 && col <= 5) {
        bonus += 10;
      }
      return bonus;
    }
    if (type === XqPieceType.HORSE) {
      // 马位：中路/靠中更佳，底线/边线略差
      let bonus: number = 20 - Math.abs(col - 4) * 4;
      if (row >= 2 && row <= 7) {
        bonus += 10;
      }
      return bonus;
    }
    if (type === XqPieceType.CANNON) {
      // 炮控中（中路/河口）
      let bonus: number = 0;
      if (col === 4) {
        bonus += 15;
      }
      if (row === 4 || row === 5) {
        bonus += 8;
      }
      return bonus;
    }
    if (type === XqPieceType.CHARIOT) {
      // 车占中路 / 过河压制
      let bonus: number = 0;
      if (col === 4) {
        bonus += 8;
      }
      if (side === 0 && row <= 4) {
        bonus += 12;
      } else if (side === 1 && row >= 5) {
        bonus += 12;
      }
      return bonus;
    }
    return 0;
  }

  moveOrderScore(state: BaseGameState, move: GameMove): number {
    const s: XiangqiState = state as XiangqiState;
    const target: number = s.board[move.to];
    if (target !== XQ_EMPTY) {
      const victim: number = XQ_VALUES[XiangqiRules.typeOf(target)];
      const attackerPiece: number = s.board[move.from];
      const attacker: number = attackerPiece === XQ_EMPTY
        ? 0 : XQ_VALUES[XiangqiRules.typeOf(attackerPiece)];
      // MVV-LVA：吃大子优先，用小子吃优先
      return victim * 10 - attacker;
    }
    // 兵推进略优先，其余 0
    const mover: number = s.board[move.from];
    if (mover !== XQ_EMPTY && XiangqiRules.typeOf(mover) === XqPieceType.SOLDIER) {
      return 1;
    }
    return 0;
  }

  isTactical(state: BaseGameState, move: GameMove): boolean {
    return (move.flags & MoveFlag.CAPTURE) !== 0 || move.captured.length > 0;
  }
}

/** 象棋 AI 入口：返回引擎原始决策（move 可能是 null，由 AiEngine 做最终校验与兜底） */
export function decideXiangqiMove(rules: GameRules<BaseGameState>, state: BaseGameState,
  config: GameConfig, options: ResolvedAiOptions, legal: GameMove[]): RawDecision {
  if (legal.length === 0) {
    const none: RawDecision = { move: null, score: 0, depth: 0, nodes: 0 };
    return none;
  }
  // EASY 档可随机失误（NORMAL 起 blunderRate 很低/为 0，测试可显式置 0）
  if (shouldBlunder(options.rng, options.blunderRate)) {
    const pick: GameMove = legal[options.rng.nextInt(legal.length)];
    const blunder: RawDecision = { move: pick, score: 0, depth: 0, nodes: 0 };
    return blunder;
  }

  const evaluator: XiangqiEvaluator = new XiangqiEvaluator();
  const search: NegamaxSearch = new NegamaxSearch(rules, evaluator, 3);
  const budget: SearchBudget = {
    maxDepth: options.maxDepth,
    timeBudgetMs: options.timeBudgetMs,
    nodeLimit: options.nodeLimit,
    quiescenceDepth: 3
  };
  const outcome: SearchOutcome = search.search(state, budget, legal);
  const decision: RawDecision = {
    move: outcome.move,
    score: outcome.score,
    depth: outcome.depth,
    nodes: outcome.nodes
  };
  return decision;
}
