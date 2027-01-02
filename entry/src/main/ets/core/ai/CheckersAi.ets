// [API 23+] 中国跳棋本地 AI：推进度 + 进角 + 中心控制 + 被堵惩罚，negamax + alpha-beta
// 位置：entry/src/main/ets/core/ai/CheckersAi.ets
//
// 棋子编码（读 CheckersRules 确认）：side * 16 + 1（side 0~5），空 = -1；六角星 121 格。
// 2 人局：玩家 0 角 0 → 角 3，玩家 1 角 3 → 角 0。多人局按 state.targetCorners[player] 取目标角。
// 连跳（MULTI_JUMP）由规则层 generateAllMoves 给出完整走法，AI 直接选整步。

import type { BaseGameState, CheckersState } from '../model/GameState';
import type { GameMove } from '../model/GameMove';
import type { GameConfig } from '../model/GameTypes';
import type { GameRules } from '../rules/IGameRules';
import { CheckersRules, CK_EMPTY } from '../rules/checkers/CheckersRules';
import { StarTopology } from '../topology/StarTopology';
import type { NodeLayout } from '../topology/IBoardTopology';
import type { ResolvedAiOptions, RawDecision } from './AiTypes';
import { shouldBlunder } from './AiTypes';
import { NegamaxSearch } from './NegamaxSearch';
import type { SearchEvaluator, SearchBudget, SearchOutcome } from './NegamaxSearch';

class CheckersEvaluator implements SearchEvaluator {
  private readonly layoutX: number[] = [];
  private readonly layoutY: number[] = [];
  private readonly targetX: number[] = [];
  private readonly targetY: number[] = [];
  private readonly inTarget: boolean[][] = [];
  private readonly players: number;
  private readonly neighborCache: number[][] = [];

  constructor(initial: CheckersState) {
    const topology: StarTopology = new StarTopology();
    const count: number = topology.nodeCount;
    for (let i: number = 0; i < count; i++) {
      const layout: NodeLayout = topology.getLayout(i);
      this.layoutX.push(layout.x);
      this.layoutY.push(layout.y);
      this.neighborCache.push(topology.getNeighbors(i));
    }
    const playerCount: number = initial.playerCount >= 2 && initial.playerCount <= 6
      ? initial.playerCount : 2;
    this.players = playerCount;
    for (let p: number = 0; p < playerCount; p++) {
      const corner: number = initial.targetCorners.length > p ? initial.targetCorners[p] : -1;
      const nodes: number[] = corner >= 0 ? topology.getCornerNodes(corner) : [];
      let sx: number = 0;
      let sy: number = 0;
      const flags: boolean[] = [];
      for (let i: number = 0; i < count; i++) {
        flags.push(false);
      }
      for (let i: number = 0; i < nodes.length; i++) {
        sx += this.layoutX[nodes[i]];
        sy += this.layoutY[nodes[i]];
        flags[nodes[i]] = true;
      }
      if (nodes.length > 0) {
        this.targetX.push(sx / nodes.length);
        this.targetY.push(sy / nodes.length);
      } else {
        this.targetX.push(0.5);
        this.targetY.push(0.5);
      }
      this.inTarget.push(flags);
    }
  }

  evaluate(state: BaseGameState, side: number): number {
    const s: CheckersState = state as CheckersState;
    const scores: number[] = [];
    for (let p: number = 0; p < this.players; p++) {
      scores.push(this.sideScore(s.board, p));
    }
    const me: number = side >= 0 && side < this.players ? side : 0;
    let worstOther: number = -1000000000;
    for (let p: number = 0; p < this.players; p++) {
      if (p !== me && scores[p] > worstOther) {
        worstOther = scores[p];
      }
    }
    if (worstOther === -1000000000) {
      return 0;
    }
    return scores[me] - worstOther;
  }

  private sideScore(board: number[], player: number): number {
    let total: number = 0;
    const tx: number = this.targetX[player];
    const ty: number = this.targetY[player];
    const flags: boolean[] = this.inTarget[player];
    for (let node: number = 0; node < board.length; node++) {
      const piece: number = board[node];
      if (piece === CK_EMPTY || CheckersRules.sideOf(piece) !== player) {
        continue;
      }
      total += this.pieceScore(node, player, board, tx, ty, flags);
    }
    return total;
  }

  private pieceScore(node: number, player: number, board: number[], tx: number, ty: number,
    flags: boolean[]): number {
    const x: number = this.layoutX[node];
    const y: number = this.layoutY[node];
    const dx: number = x - tx;
    const dy: number = y - ty;
    const dist: number = Math.sqrt(dx * dx + dy * dy);
    // 越接近目标角中心分越高；进入目标角额外重奖
    let v: number = 500 - dist * 320;
    if (flags[node]) {
      v += 900;
    }
    // 中心控制：靠近六角星中心略加分
    const cdx: number = x - 0.5;
    const cdy: number = y - 0.5;
    const cd: number = Math.sqrt(cdx * cdx + cdy * cdy);
    if (cd < 0.65) {
      v += (0.65 - cd) * 60;
    }
    // 被己方棋子包围（堵死）轻惩罚
    const nbs: number[] = this.neighborCache[node];
    let ownAround: number = 0;
    for (let i: number = 0; i < nbs.length; i++) {
      const p: number = board[nbs[i]];
      if (p !== CK_EMPTY && CheckersRules.sideOf(p) === player) {
        ownAround++;
      }
    }
    if (ownAround >= 5) {
      v -= 40;
    } else if (ownAround >= 4) {
      v -= 12;
    }
    return v;
  }

  moveOrderScore(state: BaseGameState, move: GameMove): number {
    const s: CheckersState = state as CheckersState;
    const side: number = s.sideToMove;
    let score: number = 0;
    if (move.path.length > 0) {
      score += 1000 + move.path.length * 120;
    }
    if (side >= 0 && side < this.players && this.inTarget[side][move.to]) {
      score += 300;
    }
    const tx: number = side >= 0 && side < this.players ? this.targetX[side] : 0.5;
    const ty: number = side >= 0 && side < this.players ? this.targetY[side] : 0.5;
    const fx: number = this.layoutX[move.from];
    const fy: number = this.layoutY[move.from];
    const txx: number = this.layoutX[move.to];
    const tyy: number = this.layoutY[move.to];
    const dFrom: number = Math.sqrt((fx - tx) * (fx - tx) + (fy - ty) * (fy - ty));
    const dTo: number = Math.sqrt((txx - tx) * (txx - tx) + (tyy - ty) * (tyy - ty));
    score += (dFrom - dTo) * 80;
    return score;
  }

  isTactical(state: BaseGameState, move: GameMove): boolean {
    return false;
  }
}

/** 跳棋 AI 入口 */
export function decideCheckersMove(rules: GameRules<BaseGameState>, state: BaseGameState,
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

  const evaluator: CheckersEvaluator = new CheckersEvaluator(state as CheckersState);
  const search: NegamaxSearch = new NegamaxSearch(rules, evaluator, 0);
  const budget: SearchBudget = {
    maxDepth: options.maxDepth,
    timeBudgetMs: options.timeBudgetMs,
    nodeLimit: options.nodeLimit,
    quiescenceDepth: 0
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
