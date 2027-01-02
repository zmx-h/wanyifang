// [API 23+] 五子棋本地 AI：邻域候选 + 模式启发分 + negamax/alpha-beta + 迭代加深 + 禁手规避
// 位置：entry/src/main/ets/core/ai/GomokuAi.ets
//
// 棋子编码（读 GomokuRules 确认）：1 = 黑（side 0）、2 = 白（side 1）、-1 = 空。
// 禁手：state.forbiddenEnabled 为 true 时，黑棋（stone 1）落子触发长连/双四/双三/四三禁手直接判负（白胜）；
//       AI 在根候选阶段用 GomokuRules.isForbiddenMove 过滤掉全部禁手落点（内部搜索保留长连近似判定）。
// 战术保证（所有档位）：存在立即成五的落点必走（黑棋避开禁手）；
//       对手下一步能成五时必封堵（若自身能先成五则优先成五）。
// 评估同时考虑己方进攻与对方防守；静态评估为全部 5 窗口模式分（己方 - 对方）。

import type { BaseGameState, GomokuState } from '../model/GameState';
import type { GameMove } from '../model/GameMove';
import { createPlaceMove } from '../model/GameMove';
import type { GameConfig } from '../model/GameTypes';
import type { GameRules } from '../rules/IGameRules';
import type { GomokuRules } from '../rules/gomoku/GomokuRules';
import type { ResolvedAiOptions, RawDecision } from './AiTypes';
import { shouldBlunder } from './AiTypes';

const GOMOKU_BLACK: number = 1;
const GOMOKU_WHITE: number = 2;
const EMPTY: number = -1;

// 模式分（与需求一致：成五 1e7；活四 1e6；冲四 1e5；活三 5e4；眠三/断三 1e4；活二 800；眠二 100）
const SCORE_FIVE: number = 10000000;
const SCORE_OPEN_FOUR: number = 1000000;
const SCORE_FOUR: number = 100000;
const SCORE_OPEN_THREE: number = 50000;
const SCORE_SLEEP_THREE: number = 10000;
const SCORE_OPEN_TWO: number = 800;
const SCORE_SLEEP_TWO: number = 100;

const GOMOKU_MATE: number = 1000000000;
const GOMOKU_INF: number = 1000000000000;
const MAX_ROOT_CANDIDATES: number = 36;
const MAX_INTERNAL_CANDIDATES: number = 10;

const DIRS: number[][] = [[0, 1], [1, 0], [1, 1], [1, -1]];
// 活三形状（线串取值：0 空 / 1 己方 / 2 阻挡，中心强制为 1）
const OPEN_THREE_PATTERNS: number[][] = [
  [0, 1, 1, 1, 0, 0],
  [0, 0, 1, 1, 1, 0],
  [0, 1, 1, 0, 1, 0],
  [0, 1, 0, 1, 1, 0]
];
// 静态评估：单个 5 窗口内己方/对方棋子数 -> 权重
const WINDOW_WEIGHTS: number[] = [0, 2, 18, 600, 30000, 5000000];

interface GomokuCand {
  node: number;
  score: number;
}

interface GomokuSearchResult {
  node: number;
  score: number;
  depth: number;
  nodes: number;
}

/** 以 node 为中心沿 (dr, dc) 取 9 格线串（越界/对方=2，空=0，己方=1，中心强制 1） */
function buildLine9(board: number[], size: number, node: number, stone: number,
  dr: number, dc: number): number[] {
  const row: number = Math.floor(node / size);
  const col: number = node % size;
  const line: number[] = [];
  for (let k: number = -4; k <= 4; k++) {
    if (k === 0) {
      line.push(1);
      continue;
    }
    const r: number = row + dr * k;
    const c: number = col + dc * k;
    if (r < 0 || r >= size || c < 0 || c >= size) {
      line.push(2);
      continue;
    }
    const v: number = board[r * size + c];
    if (v === EMPTY) {
      line.push(0);
    } else if (v === stone) {
      line.push(1);
    } else {
      line.push(2);
    }
  }
  return line;
}

/** 单方向 9 格线串模式分（假设中心已落己方子） */
function lineScore9(line: number[]): number {
  // 成五
  for (let s: number = 0; s <= 4; s++) {
    let all: boolean = true;
    for (let k: number = 0; k < 5; k++) {
      if (line[s + k] !== 1) {
        all = false;
        break;
      }
    }
    if (all) {
      return SCORE_FIVE;
    }
  }
  // 活四：0 1 1 1 1 0
  for (let s: number = 0; s <= 3; s++) {
    if (line[s] === 0 && line[s + 1] === 1 && line[s + 2] === 1 && line[s + 3] === 1
      && line[s + 4] === 1 && line[s + 5] === 0) {
      return SCORE_OPEN_FOUR;
    }
  }
  // 活三
  for (let s: number = 0; s <= 3; s++) {
    for (let p: number = 0; p < OPEN_THREE_PATTERNS.length; p++) {
      const pat: number[] = OPEN_THREE_PATTERNS[p];
      let match: boolean = true;
      for (let k: number = 0; k < 6; k++) {
        if (line[s + k] !== pat[k]) {
          match = false;
          break;
        }
      }
      if (match) {
        return SCORE_OPEN_THREE;
      }
    }
  }
  // 5 窗口统计：断四（4 子 1 空）、眠三（3 子 2 空）、活二（2 子 3 空）、眠二（2 子 2 空 1 阻挡）
  let hasFour: boolean = false;
  let hasSleepThree: boolean = false;
  let hasOpenTwo: boolean = false;
  let hasSleepTwo: boolean = false;
  for (let s: number = 0; s <= 4; s++) {
    let ones: number = 0;
    let zeros: number = 0;
    let blocked: number = 0;
    for (let k: number = 0; k < 5; k++) {
      const v: number = line[s + k];
      if (v === 1) {
        ones++;
      } else if (v === 0) {
        zeros++;
      } else {
        blocked++;
      }
    }
    if (ones === 4 && zeros === 1) {
      hasFour = true;
    } else if (ones === 3 && zeros === 2) {
      hasSleepThree = true;
    } else if (ones === 2 && zeros === 3) {
      hasOpenTwo = true;
    } else if (ones === 2 && zeros === 2 && blocked === 1) {
      hasSleepTwo = true;
    }
  }
  if (hasFour) {
    return SCORE_FOUR;
  }
  if (hasSleepThree) {
    return SCORE_SLEEP_THREE;
  }
  if (hasOpenTwo) {
    return SCORE_OPEN_TWO;
  }
  if (hasSleepTwo) {
    return SCORE_SLEEP_TWO;
  }
  return 0;
}

/** 假设 stone 落在 node，四方向模式分之和（单方向成五直接返回 SCORE_FIVE） */
function attackScore(board: number[], size: number, node: number, stone: number): number {
  let total: number = 0;
  for (let d: number = 0; d < DIRS.length; d++) {
    const line: number[] = buildLine9(board, size, node, stone, DIRS[d][0], DIRS[d][1]);
    const sc: number = lineScore9(line);
    if (sc >= SCORE_FIVE) {
      return SCORE_FIVE;
    }
    total += sc;
  }
  return total;
}

/** 假设 stone 落在 node 后，该落点所在最长同色连线长度（含落子本身） */
function runLengthWith(board: number[], size: number, node: number, stone: number): number {
  const row: number = Math.floor(node / size);
  const col: number = node % size;
  let best: number = 1;
  for (let d: number = 0; d < DIRS.length; d++) {
    const dr: number = DIRS[d][0];
    const dc: number = DIRS[d][1];
    let count: number = 1;
    for (let sign: number = 1; sign >= -1; sign -= 2) {
      let r: number = row + dr * sign;
      let c: number = col + dc * sign;
      while (r >= 0 && r < size && c >= 0 && c < size && board[r * size + c] === stone) {
        count++;
        r += dr * sign;
        c += dc * sign;
      }
    }
    if (count > best) {
      best = count;
    }
  }
  return best;
}

/** 黑棋禁手落点（根候选过滤）：仅 forbiddenEnabled 且黑棋，覆盖长连/双四/双三/四三全部类型 */
function isForbiddenRoot(rules: GameRules<BaseGameState>, s: GomokuState, node: number,
  stone: number): boolean {
  if (stone !== GOMOKU_BLACK || s.forbiddenEnabled !== true) {
    return false;
  }
  const gomoku: GomokuRules = rules as GomokuRules;
  return gomoku.isForbiddenMove(s, node) !== 'none';
}

/** 中心权重（轻微，远离中心递减到 0） */
function centerBonus(size: number, node: number): number {
  const mid: number = (size - 1) / 2;
  const row: number = Math.floor(node / size);
  const col: number = node % size;
  const d: number = Math.abs(row - mid) + Math.abs(col - mid);
  const bonus: number = 24 - d * 2;
  return bonus > 0 ? bonus : 0;
}

/** 距任意已有棋子 Chebyshev 距离 <= 2 的空位集合 */
function collectNeighborhood(board: number[], size: number): number[] {
  const mark: boolean[] = [];
  for (let i: number = 0; i < board.length; i++) {
    mark.push(false);
  }
  for (let node: number = 0; node < board.length; node++) {
    if (board[node] === EMPTY) {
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
        if (board[n] === EMPTY) {
          mark[n] = true;
        }
      }
    }
  }
  const result: number[] = [];
  for (let i: number = 0; i < mark.length; i++) {
    if (mark[i]) {
      result.push(i);
    }
  }
  return result;
}

/** 进攻 + 防守 + 中心 综合启发分（防守权重 0.85，避免漏挡对手大威胁） */
function candidateScore(board: number[], size: number, node: number, stone: number,
  oppStone: number): number {
  const atk: number = attackScore(board, size, node, stone);
  let total: number = atk;
  if (atk < SCORE_FIVE) {
    const def: number = attackScore(board, size, node, oppStone);
    total += def * 0.85;
  }
  return total + centerBonus(size, node);
}

class GomokuSearch {
  private readonly size: number;
  private readonly forbidden: boolean;
  private readonly deadline: number;
  private readonly nodeLimit: number;
  private readonly maxInternal: number;
  private nodes: number = 0;
  private aborted: boolean = false;

  constructor(size: number, forbidden: boolean, deadline: number, nodeLimit: number,
    maxInternal: number) {
    this.size = size;
    this.forbidden = forbidden;
    this.deadline = deadline;
    this.nodeLimit = nodeLimit;
    this.maxInternal = maxInternal;
  }

  getNodes(): number {
    return this.nodes;
  }

  private tick(): boolean {
    if (this.aborted) {
      return true;
    }
    this.nodes++;
    if (this.nodes >= this.nodeLimit) {
      this.aborted = true;
      return true;
    }
    if ((this.nodes & 31) === 0 && Date.now() >= this.deadline) {
      this.aborted = true;
      return true;
    }
    return false;
  }

  /** 静态评估：全部 5 窗口模式分（side 视角） */
  private evaluate(board: number[], side: number): number {
    const size: number = this.size;
    const stone: number = side === 0 ? GOMOKU_BLACK : GOMOKU_WHITE;
    const opp: number = 3 - stone;
    let total: number = 24; // 先行/节奏微加分
    // 横
    for (let r: number = 0; r < size; r++) {
      for (let c: number = 0; c < size - 4; c++) {
        total += this.windowValue(board, r, c, 0, 1, stone, opp);
      }
    }
    // 竖
    for (let c: number = 0; c < size; c++) {
      for (let r: number = 0; r < size - 4; r++) {
        total += this.windowValue(board, r, c, 1, 0, stone, opp);
      }
    }
    // 主对角
    for (let r: number = 0; r < size - 4; r++) {
      for (let c: number = 0; c < size - 4; c++) {
        total += this.windowValue(board, r, c, 1, 1, stone, opp);
      }
    }
    // 副对角
    for (let r: number = 0; r < size - 4; r++) {
      for (let c: number = 4; c < size; c++) {
        total += this.windowValue(board, r, c, 1, -1, stone, opp);
      }
    }
    return total;
  }

  private windowValue(board: number[], r: number, c: number, dr: number, dc: number,
    stone: number, opp: number): number {
    const size: number = this.size;
    let own: number = 0;
    let other: number = 0;
    for (let k: number = 0; k < 5; k++) {
      const v: number = board[(r + dr * k) * size + (c + dc * k)];
      if (v === stone) {
        own++;
      } else if (v === opp) {
        other++;
      }
    }
    if (own > 0 && other > 0) {
      return 0;
    }
    if (own > 0) {
      return WINDOW_WEIGHTS[own];
    }
    if (other > 0) {
      return -WINDOW_WEIGHTS[other];
    }
    return 0;
  }

  /** 节点候选：邻域内空位按启发分降序取前 limit 个（黑棋长连近似禁手点跳过；根候选已用 isForbiddenMove 全量过滤） */
  private topCandidates(board: number[], side: number, limit: number): GomokuCand[] {
    const size: number = this.size;
    const stone: number = side === 0 ? GOMOKU_BLACK : GOMOKU_WHITE;
    const oppStone: number = 3 - stone;
    const pool: number[] = collectNeighborhood(board, size);
    const scored: GomokuCand[] = [];
    for (let i: number = 0; i < pool.length; i++) {
      const n: number = pool[i];
      if (this.forbidden && stone === GOMOKU_BLACK
        && runLengthWith(board, size, n, stone) >= 6) {
        continue;
      }
      const cand: GomokuCand = { node: n, score: candidateScore(board, size, n, stone, oppStone) };
      scored.push(cand);
    }
    scored.sort((a: GomokuCand, b: GomokuCand): number => b.score - a.score);
    if (scored.length > limit) {
      scored.splice(limit, scored.length - limit);
    }
    return scored;
  }

  private negamax(board: number[], depth: number, alpha: number, beta: number, ply: number,
    side: number): number {
    if (this.tick()) {
      return 0;
    }
    if (depth <= 0) {
      return this.evaluate(board, side);
    }
    const size: number = this.size;
    const stone: number = side === 0 ? GOMOKU_BLACK : GOMOKU_WHITE;
    const oppSide: number = 1 - side;
    const cands: GomokuCand[] = this.topCandidates(board, side, this.maxInternal);
    if (cands.length === 0) {
      return this.evaluate(board, side);
    }
    let best: number = -GOMOKU_INF;
    let a: number = alpha;
    for (let i: number = 0; i < cands.length; i++) {
      if (this.aborted) {
        return 0;
      }
      const node: number = cands[i].node;
      const run: number = runLengthWith(board, size, node, stone);
      let score: number = 0;
      if (run >= 5) {
        const loss: boolean = stone === GOMOKU_BLACK && this.forbidden && run >= 6;
        score = loss ? -(GOMOKU_MATE - (ply + 1)) : (GOMOKU_MATE - (ply + 1));
      } else {
        const nextBoard: number[] = board.slice();
        nextBoard[node] = stone;
        score = -this.negamax(nextBoard, depth - 1, -beta, -a, ply + 1, oppSide);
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

  /** 根搜索：迭代加深，超时丢弃未完成迭代，保留上一完整深度结果 */
  searchRoot(board: number[], rootSide: number, rootCands: GomokuCand[],
    maxDepth: number): GomokuSearchResult {
    const size: number = this.size;
    const rootStone: number = rootSide === 0 ? GOMOKU_BLACK : GOMOKU_WHITE;
    const oppSide: number = 1 - rootSide;
    let ordered: GomokuCand[] = [];
    for (let i: number = 0; i < rootCands.length; i++) {
      const c: GomokuCand = { node: rootCands[i].node, score: rootCands[i].score };
      ordered.push(c);
    }
    let bestNode: number = ordered[0].node;
    let bestScore: number = 0;
    let completedDepth: number = 0;

    for (let depth: number = 1; depth <= maxDepth; depth++) {
      if (Date.now() >= this.deadline || this.nodes >= this.nodeLimit) {
        break;
      }
      let alpha: number = -GOMOKU_INF;
      let iterBest: number = -GOMOKU_INF;
      let iterNode: number = ordered[0].node;
      let found: boolean = false;
      for (let i: number = 0; i < ordered.length; i++) {
        const node: number = ordered[i].node;
        const run: number = runLengthWith(board, size, node, rootStone);
        let score: number = 0;
        if (run >= 5) {
          const loss: boolean = rootStone === GOMOKU_BLACK && this.forbidden && run >= 6;
          score = loss ? -(GOMOKU_MATE - 1) : (GOMOKU_MATE - 1);
        } else {
          if (this.tick()) {
            break;
          }
          const nextBoard: number[] = board.slice();
          nextBoard[node] = rootStone;
          score = -this.negamax(nextBoard, depth - 1, -GOMOKU_INF, -alpha, 1, oppSide);
        }
        if (this.aborted) {
          break;
        }
        if (!found || score > iterBest) {
          iterBest = score;
          iterNode = node;
          found = true;
        }
        if (score > alpha) {
          alpha = score;
        }
      }
      if (this.aborted || !found) {
        break;
      }
      bestNode = iterNode;
      bestScore = iterBest;
      completedDepth = depth;
      // 下一轮优先搜索上一轮最佳着法
      const reordered: GomokuCand[] = [];
      for (let i: number = 0; i < ordered.length; i++) {
        if (ordered[i].node === bestNode) {
          reordered.push(ordered[i]);
        }
      }
      for (let i: number = 0; i < ordered.length; i++) {
        if (ordered[i].node !== bestNode) {
          reordered.push(ordered[i]);
        }
      }
      ordered = reordered;
    }
    const result: GomokuSearchResult = {
      node: bestNode, score: bestScore, depth: completedDepth, nodes: this.nodes
    };
    return result;
  }
}

/** 五子棋 AI 入口 */
export function decideGomokuMove(rules: GameRules<BaseGameState>, state: BaseGameState,
  config: GameConfig, options: ResolvedAiOptions, legal: GameMove[]): RawDecision {
  const s: GomokuState = state as GomokuState;
  const board: number[] = s.board;
  const size: number = Math.max(5, Math.round(Math.sqrt(board.length)));
  const side: number = s.sideToMove;
  const stone: number = side === 0 ? GOMOKU_BLACK : GOMOKU_WHITE;
  const oppStone: number = 3 - stone;
  const forbidden: boolean = s.forbiddenEnabled === true;
  const timeBudget: number = options.timeBudgetMs > 0 ? options.timeBudgetMs : 1;
  const deadline: number = Date.now() + timeBudget;

  // 合法落点（规则层已过滤）；用布尔表 O(1) 查询
  const legalFlag: boolean[] = [];
  for (let i: number = 0; i < board.length; i++) {
    legalFlag.push(false);
  }
  const legalNodes: number[] = [];
  for (let i: number = 0; i < legal.length; i++) {
    const m: GameMove = legal[i];
    if (m.to >= 0 && m.to < board.length && board[m.to] === EMPTY && !legalFlag[m.to]) {
      legalFlag[m.to] = true;
      legalNodes.push(m.to);
    }
  }
  if (legalNodes.length === 0) {
    const none: RawDecision = { move: null, score: 0, depth: 0, nodes: 0 };
    return none;
  }

  // 1) 己方立即成五（黑棋避开长连禁手）
  for (let i: number = 0; i < legalNodes.length; i++) {
    const n: number = legalNodes[i];
    const run: number = runLengthWith(board, size, n, stone);
    if (run >= 5) {
      const loss: boolean = stone === GOMOKU_BLACK && forbidden && run >= 6;
      if (!loss) {
        const win: RawDecision = {
          move: createPlaceMove(n), score: GOMOKU_MATE, depth: 1, nodes: legalNodes.length
        };
        return win;
      }
    }
  }

  // 2) 过滤黑棋全部禁手落点（长连 / 双四 / 双三 / 四三，用规则层 isForbiddenMove 判定）
  const allowedFlag: boolean[] = [];
  for (let i: number = 0; i < board.length; i++) {
    allowedFlag.push(false);
  }
  const allowed: number[] = [];
  for (let i: number = 0; i < legalNodes.length; i++) {
    const n: number = legalNodes[i];
    if (!isForbiddenRoot(rules, s, n, stone)) {
      allowedFlag[n] = true;
      allowed.push(n);
    }
  }
  if (allowed.length === 0) {
    const only: RawDecision = { move: createPlaceMove(legalNodes[0]), score: 0, depth: 0, nodes: 0 };
    return only;
  }

  // 3) 对手下一步能成五 -> 必须封堵（选择合适的封堵点；若多威胁则按启发分选最佳）
  const blockNodes: number[] = [];
  for (let i: number = 0; i < allowed.length; i++) {
    const n: number = allowed[i];
    const runOpp: number = runLengthWith(board, size, n, oppStone);
    if (runOpp >= 5) {
      const oppLoss: boolean = oppStone === GOMOKU_BLACK && forbidden && runOpp >= 6;
      if (!oppLoss) {
        blockNodes.push(n);
      }
    }
  }
  if (blockNodes.length > 0) {
    let bestBlock: number = blockNodes[0];
    let bestBlockScore: number = -GOMOKU_INF;
    for (let i: number = 0; i < blockNodes.length; i++) {
      const n: number = blockNodes[i];
      const sc: number = candidateScore(board, size, n, stone, oppStone);
      if (sc > bestBlockScore) {
        bestBlockScore = sc;
        bestBlock = n;
      }
    }
    const block: RawDecision = {
      move: createPlaceMove(bestBlock), score: 0, depth: 1, nodes: allowed.length
    };
    return block;
  }

  // 4) 候选点：空盘取中心/天元；否则取已有棋子邻域 <= 2 的空位
  let hasStone: boolean = false;
  for (let i: number = 0; i < board.length; i++) {
    if (board[i] !== EMPTY) {
      hasStone = true;
      break;
    }
  }
  let pool: number[] = [];
  if (!hasStone) {
    const mid: number = Math.floor(size / 2);
    pool = [mid * size + mid];
  } else {
    pool = collectNeighborhood(board, size);
  }
  const scored: GomokuCand[] = [];
  for (let i: number = 0; i < pool.length; i++) {
    const n: number = pool[i];
    if (!allowedFlag[n]) {
      continue;
    }
    const cand: GomokuCand = { node: n, score: candidateScore(board, size, n, stone, oppStone) };
    scored.push(cand);
  }
  if (scored.length === 0) {
    const fb: RawDecision = { move: createPlaceMove(allowed[0]), score: 0, depth: 0, nodes: 0 };
    return fb;
  }
  scored.sort((a: GomokuCand, b: GomokuCand): number => b.score - a.score);

  // EASY 可随机失误（必赢/必挡已在前面强制处理，不参与失误）
  if (shouldBlunder(options.rng, options.blunderRate)) {
    const pick: GomokuCand = scored[options.rng.nextInt(scored.length)];
    const blunder: RawDecision = {
      move: createPlaceMove(pick.node), score: pick.score, depth: 0, nodes: scored.length
    };
    return blunder;
  }

  let rootCands: GomokuCand[] = scored;
  if (rootCands.length > MAX_ROOT_CANDIDATES) {
    rootCands = scored.slice(0, MAX_ROOT_CANDIDATES);
  }

  const search: GomokuSearch = new GomokuSearch(
    size, forbidden, deadline, options.nodeLimit, MAX_INTERNAL_CANDIDATES);
  const result: GomokuSearchResult = search.searchRoot(board, side, rootCands, options.maxDepth);
  const decision: RawDecision = {
    move: createPlaceMove(result.node),
    score: result.score,
    depth: result.depth,
    nodes: result.nodes
  };
  return decision;
}
