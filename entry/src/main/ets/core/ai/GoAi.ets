// [API 23+] 围棋本地 AI：启发式评分（提子/气/救棋/打吃/角线/避免填眼）+ HARD/MASTER 候选 2 层浅搜索
// 位置：entry/src/main/ets/core/ai/GoAi.ets
//
// 棋子编码（读 GoRules 确认）：1 = 黑（side 0）、2 = 白（side 1）、-1 = 空。
// 走法：generateAllMoves 已按规则过滤自杀/打劫并附带 pass；pass 形状与 GameSessionVM.passTurn 一致：
//   { from: -1, to: -1, path: [], captured: [], promotion: 0, flags: MoveFlag.PASS }
// 本文件只依赖 core 规则/模型（不引用 VM）；每次调用新建局部分析器，不持有静态可变状态。

import type { BaseGameState, GoState } from '../model/GameState';
import type { GameMove } from '../model/GameMove';
import type { GameConfig } from '../model/GameTypes';
import { MoveFlag } from '../model/GameTypes';
import type { GameRules } from '../rules/IGameRules';
import { GO_EMPTY, GO_BLACK, GO_WHITE } from '../rules/go/GoRules';
import type { ResolvedAiOptions, RawDecision } from './AiTypes';
import { shouldBlunder } from './AiTypes';

interface GoGroupInfo {
  nodes: number[];
  liberties: number[];
}

interface GoCandidate {
  move: GameMove;
  node: number;
  score: number;
}

function makeBoolArray(len: number): boolean[] {
  const arr: boolean[] = [];
  for (let i: number = 0; i < len; i++) {
    arr.push(false);
  }
  return arr;
}

class GoAnalyzer {
  private readonly rules: GameRules<BaseGameState>;
  private readonly size: number;
  private readonly starLines: number[];

  constructor(rules: GameRules<BaseGameState>, size: number) {
    this.rules = rules;
    this.size = size;
    const edge: number = size >= 13 ? 3 : 2;
    const mid: number = Math.floor((size - 1) / 2);
    this.starLines = [edge, mid, size - 1 - edge];
  }

  neighbors(node: number): number[] {
    const size: number = this.size;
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

  /** 取 start 所在同色棋块与全部气 */
  group(board: number[], start: number): GoGroupInfo {
    const stone: number = board[start];
    const visited: boolean[] = makeBoolArray(board.length);
    const nodes: number[] = [];
    const liberties: number[] = [];
    const stack: number[] = [start];
    visited[start] = true;
    while (stack.length > 0) {
      const cur: number = stack.pop() as number;
      nodes.push(cur);
      const nbs: number[] = this.neighbors(cur);
      for (let i: number = 0; i < nbs.length; i++) {
        const nb: number = nbs[i];
        const v: number = board[nb];
        if (v === GO_EMPTY) {
          if (!liberties.includes(nb)) {
            liberties.push(nb);
          }
        } else if (v === stone && !visited[nb]) {
          visited[nb] = true;
          stack.push(nb);
        }
      }
    }
    const info: GoGroupInfo = { nodes: nodes, liberties: liberties };
    return info;
  }

  private isStarPoint(row: number, col: number): boolean {
    const rm: boolean = this.starLines.includes(row);
    const cm: boolean = this.starLines.includes(col);
    return rm && cm;
  }

  /**
   * 评估一手落子（从落子方视角）：
   * 提子 >> 救被打吃己方 > 避免自紧气/填眼 > 位置（三四线/星位）> 接触/打吃
   */
  scoreMove(state: GoState, move: GameMove, stone: number, oppStone: number): number {
    const size: number = this.size;
    const board: number[] = state.board;
    const mover: number = state.sideToMove;
    const node: number = move.to;
    if (node < 0 || node >= board.length) {
      return -10000;
    }
    const nextBase: BaseGameState = this.rules.applyMove(state, move);
    const next: GoState = nextBase as GoState;
    const nextBoard: number[] = next.board;
    let score: number = 0;

    // 1) 提子（吃对方无气块）
    let captured: number = 0;
    if (mover === 0) {
      captured = next.capturedByBlack - state.capturedByBlack;
    } else {
      captured = next.capturedByWhite - state.capturedByWhite;
    }
    if (captured > 0) {
      score += 3000 + captured * 400;
    }

    // 2) 落子后自身棋块气数：1 气（自紧）大幅扣分
    const ownInfo: GoGroupInfo = this.group(nextBoard, node);
    const ownLibs: number = ownInfo.liberties.length;
    if (ownLibs <= 1) {
      score -= 420;
    } else if (ownLibs === 2) {
      score -= 15;
    } else {
      score += 10 + Math.min(ownLibs, 8) * 3;
    }

    const nbs: number[] = this.neighbors(node);

    // 3) 避免填自己的眼/自家空：四邻皆为已有己方子
    let ownNb: number = 0;
    let allOwn: boolean = true;
    for (let i: number = 0; i < nbs.length; i++) {
      if (board[nbs[i]] === stone) {
        ownNb++;
      } else {
        allOwn = false;
      }
    }
    if (allOwn && ownNb >= 2 && ownNb === nbs.length) {
      score -= 500;
    }

    // 4) 救己方弱棋：走前相邻己方棋块气 <= 2，走后合并棋块气变多
    const seen: boolean[] = makeBoolArray(board.length);
    let saveBest: number = 0;
    for (let i: number = 0; i < nbs.length; i++) {
      const nb: number = nbs[i];
      if (board[nb] !== stone || seen[nb]) {
        continue;
      }
      const g: GoGroupInfo = this.group(board, nb);
      for (let k: number = 0; k < g.nodes.length; k++) {
        seen[g.nodes[k]] = true;
      }
      const libsBefore: number = g.liberties.length;
      if (libsBefore <= 2 && ownLibs > libsBefore) {
        const bonus: number = libsBefore === 1 ? 1200 : 180;
        if (bonus > saveBest) {
          saveBest = bonus;
        }
      }
    }
    score += saveBest;

    // 5) 打吃/紧气对方：走后相邻对方棋块气数 1 为打吃
    const seenOpp: boolean[] = makeBoolArray(nextBoard.length);
    for (let i: number = 0; i < nbs.length; i++) {
      const nb: number = nbs[i];
      if (nextBoard[nb] !== oppStone || seenOpp[nb]) {
        continue;
      }
      const og: GoGroupInfo = this.group(nextBoard, nb);
      for (let k: number = 0; k < og.nodes.length; k++) {
        seenOpp[og.nodes[k]] = true;
      }
      const ol: number = og.liberties.length;
      if (ol === 1) {
        score += 160 + Math.min(og.nodes.length, 5) * 20;
      } else if (ol === 2) {
        score += 12;
      }
    }

    // 6) 位置：三/四线优先，一线惩罚，星位略加
    const row: number = Math.floor(node / size);
    const col: number = node % size;
    const d: number = Math.min(Math.min(row, size - 1 - row), Math.min(col, size - 1 - col));
    if (d === 0) {
      score -= 20;
    } else if (d === 1) {
      score += 8;
    } else if (d === 2) {
      score += 45;
    } else if (d === 3) {
      score += 60;
    } else {
      score += 15;
    }
    if (this.isStarPoint(row, col)) {
      score += 25;
    }

    // 7) 接触/配合
    let ownAdj: number = 0;
    let oppAdj: number = 0;
    for (let i: number = 0; i < nbs.length; i++) {
      if (board[nbs[i]] === stone) {
        ownAdj++;
      } else if (board[nbs[i]] === oppStone) {
        oppAdj++;
      }
    }
    score += ownAdj * 4 + oppAdj * 3;

    // 8) 确定性微小扰动（打散同分，避免固定棋形）
    score += ((node * 37) % 11) * 0.25;
    return score;
  }
}

/** 收集所有己方/对方棋块信息（用于 pass 判断） */
function scanGroups(analyzer: GoAnalyzer, board: number[], targetStone: number,
  minLibs: number, maxLibs: number): GoGroupInfo[] {
  const result: GoGroupInfo[] = [];
  const seen: boolean[] = makeBoolArray(board.length);
  for (let node: number = 0; node < board.length; node++) {
    if (board[node] !== targetStone || seen[node]) {
      continue;
    }
    const g: GoGroupInfo = analyzer.group(board, node);
    for (let k: number = 0; k < g.nodes.length; k++) {
      seen[g.nodes[k]] = true;
    }
    if (g.liberties.length >= minLibs && g.liberties.length <= maxLibs) {
      result.push(g);
    }
  }
  return result;
}

/** 以 center 为中心取半径为 radius 的方形邻域内空点（用于 2 层浅搜索的应对候选） */
function nearbyEmptyNodes(board: number[], size: number, center: number, radius: number,
  limit: number): number[] {
  const row: number = Math.floor(center / size);
  const col: number = center % size;
  const result: number[] = [];
  for (let dr: number = -radius; dr <= radius; dr++) {
    for (let dc: number = -radius; dc <= radius; dc++) {
      if (dr === 0 && dc === 0) {
        continue;
      }
      const r: number = row + dr;
      const c: number = col + dc;
      if (r < 0 || r >= size || c < 0 || c >= size) {
        continue;
      }
      const n: number = r * size + c;
      if (board[n] === GO_EMPTY) {
        result.push(n);
        if (result.length >= limit) {
          return result;
        }
      }
    }
  }
  return result;
}

function makePlaceMove(node: number): GameMove {
  const move: GameMove = {
    from: -1, to: node, path: [], captured: [], promotion: 0, flags: MoveFlag.NONE
  };
  return move;
}

/** 围棋 AI 入口 */
export function decideGoMove(rules: GameRules<BaseGameState>, state: BaseGameState,
  config: GameConfig, options: ResolvedAiOptions, legal: GameMove[]): RawDecision {
  const s: GoState = state as GoState;
  const size: number = s.boardSize > 0 ? s.boardSize : Math.round(Math.sqrt(s.board.length));
  const side: number = s.sideToMove;
  const stone: number = side === 0 ? GO_BLACK : GO_WHITE;
  const oppStone: number = stone === GO_BLACK ? GO_WHITE : GO_BLACK;
  const board: number[] = s.board;
  const deadline: number = Date.now() + (options.timeBudgetMs > 0 ? options.timeBudgetMs : 1);

  // 拆分 pass 与落点走法
  let passMove: GameMove | null = null;
  let firstPointMove: GameMove | null = null;
  const moveByNode: Map<number, GameMove> = new Map();
  for (let i: number = 0; i < legal.length; i++) {
    const m: GameMove = legal[i];
    if ((m.flags & MoveFlag.PASS) !== 0) {
      if (passMove === null) {
        passMove = m;
      }
    } else if (m.to >= 0 && m.to < board.length) {
      moveByNode.set(m.to, m);
      if (firstPointMove === null) {
        firstPointMove = m;
      }
    }
  }
  if (moveByNode.size === 0) {
    if (passMove !== null) {
      const onlyPass: RawDecision = { move: passMove, score: 0, depth: 0, nodes: 0 };
      return onlyPass;
    }
    const none: RawDecision = { move: null, score: 0, depth: 0, nodes: 0 };
    return none;
  }

  const analyzer: GoAnalyzer = new GoAnalyzer(rules, size);

  // 对手只剩 1 气的棋块（可提子）与己方气 <= 2 的弱棋（紧急点判断）
  const oppAtariGroups: GoGroupInfo[] = scanGroups(analyzer, board, oppStone, 0, 1);
  const ownWeakGroups: GoGroupInfo[] = scanGroups(analyzer, board, stone, 0, 2);
  const hasUrgent: boolean = oppAtariGroups.length > 0 || ownWeakGroups.length > 0;

  // 上一手对方 pass 且无紧急点 -> 可 pass 结束（两 pass 数子）
  if (s.consecutivePasses >= 1 && !hasUrgent && passMove !== null) {
    const passDecision: RawDecision = { move: passMove, score: 0, depth: 1, nodes: 0 };
    return passDecision;
  }

  // 候选点集合：空盘取星位；否则取已有棋子邻域 <= 2 的空点
  let hasStone: boolean = false;
  for (let i: number = 0; i < board.length; i++) {
    if (board[i] !== GO_EMPTY) {
      hasStone = true;
      break;
    }
  }
  let candidateNodes: number[] = [];
  if (!hasStone) {
    const star: number[] = [];
    const edge: number = size >= 13 ? 3 : 2;
    const mid: number = Math.floor((size - 1) / 2);
    const lines: number[] = [edge, mid, size - 1 - edge];
    for (let i: number = 0; i < lines.length; i++) {
      for (let j: number = 0; j < lines.length; j++) {
        const n: number = lines[i] * size + lines[j];
        if (!star.includes(n)) {
          star.push(n);
        }
      }
    }
    candidateNodes = star;
  } else {
    // 邻域 <= 2 的空点；提子点优先保底
    const mark: boolean[] = makeBoolArray(board.length);
    for (let i: number = 0; i < oppAtariGroups.length; i++) {
      const libs: number[] = oppAtariGroups[i].liberties;
      if (libs.length === 1) {
        mark[libs[0]] = true;
      }
    }
    for (let node: number = 0; node < board.length; node++) {
      if (board[node] === GO_EMPTY) {
        continue;
      }
      const row: number = Math.floor(node / size);
      const col: number = node % size;
      for (let dr: number = -2; dr <= 2; dr++) {
        for (let dc: number = -2; dc <= 2; dc++) {
          const r: number = row + dr;
          const c: number = col + dc;
          if (r < 0 || r >= size || c < 0 || c >= size) {
            continue;
          }
          const n: number = r * size + c;
          if (board[n] === GO_EMPTY) {
            mark[n] = true;
          }
        }
      }
    }
    const collected: number[] = [];
    for (let i: number = 0; i < mark.length; i++) {
      if (mark[i]) {
        collected.push(i);
      }
    }
    if (collected.length > 90) {
      candidateNodes = collected.slice(0, 90);
    } else {
      candidateNodes = collected;
    }
  }

  // 逐个候选评分（只保留在合法走法表中的点）
  const scored: GoCandidate[] = [];
  let nodesUsed: number = 0;
  for (let i: number = 0; i < candidateNodes.length; i++) {
    const n: number = candidateNodes[i];
    const mv: GameMove | undefined = moveByNode.get(n);
    if (mv === undefined) {
      continue;
    }
    const sc: number = analyzer.scoreMove(s, mv, stone, oppStone);
    const cand: GoCandidate = { move: mv, node: n, score: sc };
    scored.push(cand);
    nodesUsed++;
  }
  if (scored.length === 0) {
    // 邻域内无合法点（罕见）：取任意合法落点
    if (firstPointMove !== null) {
      const fb: RawDecision = { move: firstPointMove, score: 0, depth: 0, nodes: nodesUsed };
      return fb;
    }
    if (passMove !== null) {
      const fbPass: RawDecision = { move: passMove, score: 0, depth: 0, nodes: nodesUsed };
      return fbPass;
    }
    const none: RawDecision = { move: null, score: 0, depth: 0, nodes: nodesUsed };
    return none;
  }
  scored.sort((a: GoCandidate, b: GoCandidate): number => b.score - a.score);

  // EASY 可随机失误（从候选中随机选）
  if (shouldBlunder(options.rng, options.blunderRate)) {
    const pick: GoCandidate = scored[options.rng.nextInt(scored.length)];
    const blunder: RawDecision = {
      move: pick.move, score: pick.score, depth: 0, nodes: nodesUsed
    };
    return blunder;
  }

  // HARD / MASTER（maxDepth >= 2）：对启发前 8 名做 2 层浅搜索（己方得分 - 0.55 * 对手最佳应对分）
  const useDeep: boolean = options.maxDepth >= 2;
  if (useDeep) {
    let topCount: number = 8;
    if (scored.length < topCount) {
      topCount = scored.length;
    }
    const refined: GoCandidate[] = [];
    for (let i: number = 0; i < topCount; i++) {
      const cand: GoCandidate = scored[i];
      if (Date.now() >= deadline || nodesUsed >= options.nodeLimit) {
        refined.push(cand);
        continue;
      }
      const nextBase: BaseGameState = rules.applyMove(s, cand.move);
      const next: GoState = nextBase as GoState;
      const replyNodes: number[] = nearbyEmptyNodes(next.board, size, cand.node, 2, 14);
      let worstReply: number = 0;
      let replyCount: number = 0;
      for (let k: number = 0; k < replyNodes.length; k++) {
        if (Date.now() >= deadline || nodesUsed >= options.nodeLimit) {
          break;
        }
        const rn: number = replyNodes[k];
        if (next.board[rn] !== GO_EMPTY) {
          continue;
        }
        const rm: GameMove = makePlaceMove(rn);
        if (!rules.isLegal(next, rm)) {
          continue;
        }
        nodesUsed++;
        const rsc: number = analyzer.scoreMove(next, rm, oppStone, stone);
        if (rsc > worstReply) {
          worstReply = rsc;
        }
        replyCount++;
      }
      if (replyCount > 0) {
        cand.score = cand.score - 0.55 * worstReply;
      }
      refined.push(cand);
    }
    refined.sort((a: GoCandidate, b: GoCandidate): number => b.score - a.score);
    const best: GoCandidate = refined[0];
    const deepDecision: RawDecision = {
      move: best.move, score: best.score, depth: 2, nodes: nodesUsed
    };
    return deepDecision;
  }

  const best: GoCandidate = scored[0];
  const decision: RawDecision = {
    move: best.move, score: best.score, depth: 1, nodes: nodesUsed
  };
  return decision;
}
