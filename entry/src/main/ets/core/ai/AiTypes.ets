// [API 23+] 本地 AI 公共类型：难度、档位参数、搜索选项、随机数与决策结果
// 位置：entry/src/main/ets/core/ai/AiTypes.ets
//
// 约束：
//   - 仅依赖 core/model，不引系统 Kit（Kit/ohos 模块）与 data / view / viewmodel 层；
//   - 不持有静态可变游戏状态，每次调用只使用局部变量；
//   - 只使用 Date.now() 与 Math.random() 作为非确定性来源，测试可传 randomSeed 复现。

import { GameType } from '../model/GameTypes';
import type { GameMove } from '../model/GameMove';

/** AI 难度档位（数值即档位序，0 最弱） */
export enum AiDifficulty {
  EASY = 0,
  NORMAL = 1,
  HARD = 2,
  MASTER = 3
}

/** 任意数值 -> 最近合法档位：越界夹取，非整数四舍五入，非有限数归 EASY */
export function parseAiDifficulty(v: number): AiDifficulty {
  if (Number.isNaN(v)) {
    return AiDifficulty.EASY;
  }
  if (v >= 3) {
    return AiDifficulty.MASTER;
  }
  if (v <= 0) {
    return AiDifficulty.EASY;
  }
  const n: number = Math.round(v);
  if (n <= 0) {
    return AiDifficulty.EASY;
  }
  if (n === 1) {
    return AiDifficulty.NORMAL;
  }
  if (n === 2) {
    return AiDifficulty.HARD;
  }
  return AiDifficulty.MASTER;
}

/** 难度中文标签 */
export function aiDifficultyLabel(d: AiDifficulty): string {
  if (d === AiDifficulty.NORMAL) {
    return '普通';
  }
  if (d === AiDifficulty.HARD) {
    return '困难';
  }
  if (d === AiDifficulty.MASTER) {
    return '大师';
  }
  return '入门';
}

/** 档位参数：搜索深度/时间预算/失误率/思考延迟/节点上限/模拟上限 */
export interface AiProfile {
  difficulty: AiDifficulty;
  maxDepth: number;
  timeBudgetMs: number;
  blunderRate: number;
  thinkDelayMs: number;
  nodeLimit: number;
  playoutLimit: number;
}

/** 调用方/测试覆盖参数（不传字段则沿用 profile） */
export interface AiSearchOptions {
  timeBudgetMs?: number;
  maxDepth?: number;
  blunderRate?: number;
  nodeLimit?: number;
  playoutLimit?: number;
  randomSeed?: number;
}

/** 最终对外决策 */
export interface AiDecision {
  move: GameMove | null;
  score: number;
  depth: number;
  nodes: number;
  elapsedMs: number;
}

/** 引擎内部原始结果（elapsedMs 由 AiEngine 统一补齐） */
export interface RawDecision {
  move: GameMove | null;
  score: number;
  depth: number;
  nodes: number;
}

/** 概率随机源：LCG，可由 seed 复现 */
export class Rng {
  private state: number = 1;

  constructor(seed: number) {
    let s: number = 0;
    if (Number.isFinite(seed)) {
      s = (Math.floor(seed) ^ 0x9E3779B9) >>> 0;
    } else {
      const t: number = Date.now() & 0xFFFFFFFF;
      const r: number = Math.floor(Math.random() * 0xFFFFFFFF);
      s = (t ^ r) >>> 0;
    }
    if (s === 0) {
      s = 0x1234567;
    }
    this.state = s;
  }

  /** [0, 1) */
  next(): number {
    this.state = (Math.imul(this.state, 1664525) + 1013904223) >>> 0;
    return this.state / 4294967296;
  }

  /** [0, bound) 整数；bound <= 0 返回 0 */
  nextInt(bound: number): number {
    if (!(bound > 0)) {
      return 0;
    }
    const v: number = Math.floor(this.next() * bound);
    return v >= bound ? bound - 1 : v;
  }
}

/** seed 为 undefined/NaN 时退回 Date.now 与 Math.random 混合种子 */
export function createRng(seed?: number): Rng {
  if (seed === undefined) {
    return new Rng(Number.NaN);
  }
  return new Rng(seed);
}

/** 解析后的有效搜索参数（引擎内部统一使用） */
export interface ResolvedAiOptions {
  maxDepth: number;
  timeBudgetMs: number;
  blunderRate: number;
  nodeLimit: number;
  playoutLimit: number;
  rng: Rng;
}

function clampNumber(v: number, lo: number, hi: number): number {
  if (!Number.isFinite(v)) {
    return lo;
  }
  if (v < lo) {
    return lo;
  }
  if (v > hi) {
    return hi;
  }
  return v;
}

/** 按难度生成档位参数；各棋种只在深度/节点上有微调，整体随难度单调增强 */
export function aiProfileOf(gameType: GameType, difficulty: AiDifficulty): AiProfile {
  const d: AiDifficulty = parseAiDifficulty(difficulty);

  // 公共默认：EASY depth1/180ms/0.35/320ms；NORMAL depth3/450ms/0.10/320ms；
  // HARD depth5/1100ms/0.02/260ms；MASTER 迭代加深 8/2600ms/0/200ms
  let maxDepth: number = 1;
  let timeBudgetMs: number = 180;
  let blunderRate: number = 0.35;
  let thinkDelayMs: number = 320;
  let nodeLimit: number = 30000;
  let playoutLimit: number = 0;

  if (d === AiDifficulty.NORMAL) {
    maxDepth = 3;
    timeBudgetMs = 450;
    blunderRate = 0.10;
    thinkDelayMs = 320;
    nodeLimit = 45000;
  } else if (d === AiDifficulty.HARD) {
    maxDepth = 5;
    timeBudgetMs = 1100;
    blunderRate = 0.02;
    thinkDelayMs = 260;
    nodeLimit = 65000;
  } else if (d === AiDifficulty.MASTER) {
    maxDepth = 8;
    timeBudgetMs = 2600;
    blunderRate = 0;
    thinkDelayMs = 200;
    nodeLimit = 80000;
  }

  if (gameType === GameType.GOMOKU) {
    // 五子棋分支因子受候选限制（约 30~40），深度可更深
    if (d === AiDifficulty.EASY) {
      maxDepth = 1;
    } else if (d === AiDifficulty.NORMAL) {
      maxDepth = 2;
    } else if (d === AiDifficulty.HARD) {
      maxDepth = 4;
    } else {
      maxDepth = 6;
    }
  } else if (gameType === GameType.CHINESE_CHECKERS) {
    // 跳棋分支较大，深度略低
    if (d === AiDifficulty.EASY) {
      maxDepth = 1;
    } else if (d === AiDifficulty.NORMAL) {
      maxDepth = 2;
    } else if (d === AiDifficulty.HARD) {
      maxDepth = 3;
    } else {
      maxDepth = 4;
    }
  } else if (gameType === GameType.GO) {
    // 围棋：EASY/NORMAL 启发式 1 层；HARD/MASTER 为候选 2 层浅搜索
    if (d === AiDifficulty.EASY) {
      maxDepth = 1;
    } else if (d === AiDifficulty.NORMAL) {
      maxDepth = 1;
    } else if (d === AiDifficulty.HARD) {
      maxDepth = 2;
    } else {
      maxDepth = 2;
    }
    if (d === AiDifficulty.EASY) {
      timeBudgetMs = 180;
    } else if (d === AiDifficulty.NORMAL) {
      timeBudgetMs = 450;
    } else if (d === AiDifficulty.HARD) {
      timeBudgetMs = 1100;
    } else {
      timeBudgetMs = 2600;
    }
  }
  // XIANGQI / CHESS 沿用公共深度 1/3/5/8

  const profile: AiProfile = {
    difficulty: d,
    maxDepth: maxDepth,
    timeBudgetMs: timeBudgetMs,
    blunderRate: blunderRate,
    thinkDelayMs: thinkDelayMs,
    nodeLimit: nodeLimit,
    playoutLimit: playoutLimit
  };
  return profile;
}

/** 合并 profile 与调用方覆盖项，并创建本次调用的随机源 */
export function resolveAiOptions(profile: AiProfile, options?: AiSearchOptions): ResolvedAiOptions {
  let maxDepth: number = profile.maxDepth;
  let timeBudgetMs: number = profile.timeBudgetMs;
  let blunderRate: number = profile.blunderRate;
  let nodeLimit: number = profile.nodeLimit;
  let playoutLimit: number = profile.playoutLimit;
  let seed: number | undefined = undefined;

  if (options !== undefined && options !== null) {
    if (options.maxDepth !== undefined) {
      maxDepth = Math.floor(clampNumber(options.maxDepth, 1, 12));
    }
    if (options.timeBudgetMs !== undefined) {
      timeBudgetMs = Math.floor(clampNumber(options.timeBudgetMs, 1, 60000));
    }
    if (options.blunderRate !== undefined) {
      blunderRate = clampNumber(options.blunderRate, 0, 1);
    }
    if (options.nodeLimit !== undefined) {
      nodeLimit = Math.floor(clampNumber(options.nodeLimit, 100, 1000000));
    }
    if (options.playoutLimit !== undefined) {
      playoutLimit = Math.floor(clampNumber(options.playoutLimit, 0, 1000));
    }
    if (options.randomSeed !== undefined) {
      seed = options.randomSeed;
    }
  }

  const rng: Rng = createRng(seed);
  const resolved: ResolvedAiOptions = {
    maxDepth: maxDepth,
    timeBudgetMs: timeBudgetMs,
    blunderRate: blunderRate,
    nodeLimit: nodeLimit,
    playoutLimit: playoutLimit,
    rng: rng
  };
  return resolved;
}

/** 掷骰判断是否失误（rate <= 0 恒 false） */
export function shouldBlunder(rng: Rng, rate: number): boolean {
  if (!(rate > 0)) {
    return false;
  }
  return rng.next() < rate;
}
