// [API 23+] 国际象棋本地 AI：子力 + 轻量位置表评估，MVV-LVA 排序，negamax + alpha-beta + quiescence
// 位置：entry/src/main/ets/core/ai/ChessAi.ets
//
// 棋子编码（读 ChessRules 确认）：side * 16 + type；side 0 白（row 7 底线）、1 黑（row 0 底线）
// type 1 王 2 后 3 车 4 象 5 马 6 兵；空 = -1。
// 易位/吃过路兵/升变均由规则层 generateAllMoves + isLegal + applyMove 正确处理。

import type { BaseGameState, ChessState } from '../model/GameState';
import type { GameMove } from '../model/GameMove';
import type { GameConfig } from '../model/GameTypes';
import { MoveFlag } from '../model/GameTypes';
import type { GameRules } from '../rules/IGameRules';
import { ChessRules, ChessPieceType, CHESS_EMPTY } from '../rules/chess/ChessRules';
import type { ResolvedAiOptions, RawDecision } from './AiTypes';
import { shouldBlunder } from './AiTypes';
import { NegamaxSearch } from './NegamaxSearch';
import type { SearchEvaluator, SearchBudget, SearchOutcome } from './NegamaxSearch';

// 子力价值：王 20000，后 900，车 500，象 330，马 320，兵 100
const CHESS_VALUES: number[] = [0, 20000, 900, 500, 330, 320, 100];

class ChessEvaluator implements SearchEvaluator {
  evaluate(state: BaseGameState, side: number): number {
    const s: ChessState = state as ChessState;
    const board: number[] = s.board;
    let own: number = 0;
    let opp: number = 0;
    for (let node: number = 0; node < board.length; node++) {
      const piece: number = board[node];
      if (piece === CHESS_EMPTY) {
        continue;
      }
      const ps: number = ChessRules.sideOf(piece);
      const type: number = ChessRules.typeOf(piece);
      const base: number = type >= 1 && type <= 6 ? CHESS_VALUES[type] : 0;
      const v: number = base + ChessEvaluator.positionBonus(type, ps, node);
      if (ps === side) {
        own += v;
      } else {
        opp += v;
      }
    }
    return own - opp;
  }

  private static positionBonus(type: number, side: number, node: number): number {
    const row: number = ChessRules.rowOf(node);
    const col: number = ChessRules.colOf(node);
    // 距中心（3.5, 3.5）曼哈顿距离 * 2，范围 0（中心）~14（角）
    const centerDist: number = Math.abs(col * 2 - 7) + Math.abs(row * 2 - 7);
    const centerBonus: number = 14 - centerDist;

    if (type === ChessPieceType.PAWN) {
      let bonus: number = 0;
      // 白兵向上（row 减小），黑兵向下（row 增大）
      const adv: number = side === 0 ? 6 - row : row - 1;
      if (adv > 0) {
        bonus += adv * 5;
      }
      if (col === 3 || col === 4) {
        bonus += 10; // 中心兵
      } else if (col === 0 || col === 7) {
        bonus -= 10; // 边兵惩罚
      }
      // 接近升变格（白 row 1 / 黑 row 6）再奖励
      if ((side === 0 && row === 1) || (side === 1 && row === 6)) {
        bonus += 30;
      }
      return bonus;
    }
    if (type === ChessPieceType.KNIGHT) {
      // 马靠中心，角/边显著差（centerBonus 0~14）
      return centerBonus * 2;
    }
    if (type === ChessPieceType.BISHOP) {
      return centerBonus + (col === 3 || col === 4 ? 4 : 0);
    }
    if (type === ChessPieceType.ROOK) {
      let bonus: number = (col === 3 || col === 4) ? 6 : 0;
      // 车占对方次底线（白 row 1 / 黑 row 6）
      if ((side === 0 && row === 1) || (side === 1 && row === 6)) {
        bonus += 12;
      }
      return bonus;
    }
    if (type === ChessPieceType.QUEEN) {
      return centerBonus;
    }
    if (type === ChessPieceType.KING) {
      // 王安全简化：留在底线靠边（易位后位置）略加分，远离底线扣分
      const homeRow: number = side === 0 ? 7 : 0;
      if (row === homeRow) {
        if (col >= 5 || col <= 2) {
          return 12;
        }
        return 4;
      }
      return -8;
    }
    return 0;
  }

  moveOrderScore(state: BaseGameState, move: GameMove): number {
    const s: ChessState = state as ChessState;
    let score: number = 0;
    const target: number = s.board[move.to];
    if (target !== CHESS_EMPTY) {
      const victim: number = CHESS_VALUES[ChessRules.typeOf(target)];
      const attackerPiece: number = s.board[move.from];
      const attacker: number = attackerPiece === CHESS_EMPTY
        ? 0 : CHESS_VALUES[ChessRules.typeOf(attackerPiece)];
      score = victim * 10 - attacker;
    }
    if ((move.flags & MoveFlag.PROMOTION) !== 0) {
      score += 800;
    }
    if ((move.flags & (MoveFlag.CASTLE_KING_SIDE | MoveFlag.CASTLE_QUEEN_SIDE)) !== 0) {
      score += 30;
    }
    return score;
  }

  isTactical(state: BaseGameState, move: GameMove): boolean {
    if ((move.flags & (MoveFlag.CAPTURE | MoveFlag.EN_PASSANT | MoveFlag.PROMOTION)) !== 0) {
      return true;
    }
    return move.captured.length > 0;
  }
}

/** 国际象棋 AI 入口 */
export function decideChessMove(rules: GameRules<BaseGameState>, state: BaseGameState,
  config: GameConfig, options: ResolvedAiOptions, legal: GameMove[]): RawDecision {
  if (legal.length === 0) {
    const none: RawDecision = { move: null, score: 0, depth: 0, nodes: 0 };
    return none;
  }
  if (shouldBlunder(options.rng, options.blunderRate)) {
    const pick: GameMove = legal[options.rng.nextInt(legal.length)];
    const blunder: RawDecision = { move: pick, score: 0, depth: 0, nodes: 0 };
    return blunder;
  }

  const evaluator: ChessEvaluator = new ChessEvaluator();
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
