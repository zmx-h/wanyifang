// [API 23+] 本地 AI 唯一对外入口：分派五种棋 AI、合法性兜底校验与异常兜底
// 位置：entry/src/main/ets/core/ai/AiEngine.ets
//
// 对外契约：
//   chooseAiMove(gameType, state, config, difficulty, options?) -> AiDecision
//   listLegalMoves(gameType, state) -> GameMove[]（generateAllMoves 经 isLegal 过滤）
//   aiSupportsGame(gameType) -> boolean（五种棋均为 true）
//
// 约束：
//   - 不引系统 Kit（Kit/ohos 模块）、不引 data / view / viewmodel 层；只依赖 core 内部；
//   - 不修改入参 state（引擎内部只读，规则层 applyMove 返回新状态）；
//   - 不持有静态可变状态；不抛异常（整体 try/catch 兜底）。

import type { BaseGameState } from '../model/GameState';
import type { GameMove } from '../model/GameMove';
import type { GameConfig } from '../model/GameTypes';
import { GameStatus, GameType } from '../model/GameTypes';
import { RuleRegistry } from '../rules/RuleRegistry';
import type { GameRules } from '../rules/IGameRules';
import { AiDifficulty, aiProfileOf, resolveAiOptions } from './AiTypes';
import type { AiDecision, AiSearchOptions, RawDecision, ResolvedAiOptions } from './AiTypes';
import { decideGomokuMove } from './GomokuAi';
import { decideXiangqiMove } from './XiangqiAi';
import { decideChessMove } from './ChessAi';
import { decideCheckersMove } from './CheckersAi';
import { decideGoMove } from './GoAi';

/** 五种棋均支持本地 AI */
export function aiSupportsGame(gameType: GameType): boolean {
  return gameType === GameType.GOMOKU || gameType === GameType.XIANGQI
    || gameType === GameType.CHESS || gameType === GameType.GO
    || gameType === GameType.CHINESE_CHECKERS;
}

function ensureRules(gameType: GameType): GameRules<BaseGameState> {
  if (!RuleRegistry.has(gameType)) {
    RuleRegistry.init();
  }
  return RuleRegistry.get(gameType);
}

function computeLegal(rules: GameRules<BaseGameState>, state: BaseGameState): GameMove[] {
  const result: GameMove[] = [];
  if (state === null || state === undefined) {
    return result;
  }
  const raw: GameMove[] = rules.generateAllMoves(state);
  for (let i: number = 0; i < raw.length; i++) {
    const m: GameMove = raw[i];
    if (m === null || m === undefined) {
      continue;
    }
    if (rules.isLegal(state, m)) {
      result.push(m);
    }
  }
  return result;
}

/** 当前局面的全部合法走法（含围棋 pass；伪合法走法经 isLegal 过滤） */
export function listLegalMoves(gameType: GameType, state: BaseGameState): GameMove[] {
  if (state === null || state === undefined) {
    return [];
  }
  if (state.status !== GameStatus.PLAYING) {
    return [];
  }
  try {
    const rules: GameRules<BaseGameState> = ensureRules(gameType);
    return computeLegal(rules, state);
  } catch (e) {
    return [];
  }
}

function emptyDecision(startMs: number): AiDecision {
  const d: AiDecision = {
    move: null, score: 0, depth: 0, nodes: 0, elapsedMs: Date.now() - startMs
  };
  return d;
}

function decisionOf(raw: RawDecision, startMs: number): AiDecision {
  const d: AiDecision = {
    move: raw.move,
    score: raw.score,
    depth: raw.depth,
    nodes: raw.nodes,
    elapsedMs: Date.now() - startMs
  };
  return d;
}

function isMoveLegal(rules: GameRules<BaseGameState>, state: BaseGameState,
  move: GameMove | null): boolean {
  if (move === null || move === undefined) {
    return false;
  }
  try {
    return rules.isLegal(state, move);
  } catch (e) {
    return false;
  }
}

/** 异常/非法候选兜底：取合法走法中第一个（Go 的 pass 在列表末尾，优先选落点） */
function fallbackMove(gameType: GameType, state: BaseGameState): GameMove | null {
  try {
    const rules: GameRules<BaseGameState> = ensureRules(gameType);
    const legal: GameMove[] = computeLegal(rules, state);
    if (legal.length === 0) {
      return null;
    }
    return legal[0];
  } catch (e) {
    return null;
  }
}

/**
 * 为当前局面选择一手 AI 走法。
 * state 为 null 或非 PLAYING 时返回 move=null，不抛异常。
 */
export function chooseAiMove(gameType: GameType, state: BaseGameState, config: GameConfig,
  difficulty: AiDifficulty, options?: AiSearchOptions): AiDecision {
  const startMs: number = Date.now();
  if (state === null || state === undefined) {
    return emptyDecision(startMs);
  }
  if (state.status !== GameStatus.PLAYING) {
    return emptyDecision(startMs);
  }
  try {
    const rules: GameRules<BaseGameState> = ensureRules(gameType);
    const profile = aiProfileOf(gameType, difficulty);
    const opts: ResolvedAiOptions = resolveAiOptions(profile, options);
    const legal: GameMove[] = computeLegal(rules, state);
    if (legal.length === 0) {
      return emptyDecision(startMs);
    }
    // 扣除生成合法走法已耗时，保证整体接近预算
    const spent: number = Date.now() - startMs;
    const remaining: number = opts.timeBudgetMs - spent;
    opts.timeBudgetMs = remaining > 10 ? remaining : 10;

    const cfg: GameConfig = config;
    let raw: RawDecision | null = null;
    if (gameType === GameType.GOMOKU) {
      raw = decideGomokuMove(rules, state, cfg, opts, legal);
    } else if (gameType === GameType.XIANGQI) {
      raw = decideXiangqiMove(rules, state, cfg, opts, legal);
    } else if (gameType === GameType.CHESS) {
      raw = decideChessMove(rules, state, cfg, opts, legal);
    } else if (gameType === GameType.CHINESE_CHECKERS) {
      raw = decideCheckersMove(rules, state, cfg, opts, legal);
    } else if (gameType === GameType.GO) {
      raw = decideGoMove(rules, state, cfg, opts, legal);
    }

    let chosen: GameMove | null = raw !== null ? raw.move : null;
    if (!isMoveLegal(rules, state, chosen)) {
      chosen = null;
    }
    if (chosen === null) {
      // 兜底：合法走法中优先不送死（对弈类首选合法列表首项；围棋优先落点而非 pass）
      chosen = legal[0];
    }
    const rawSafe: RawDecision = raw !== null ? raw : {
      move: chosen, score: 0, depth: 0, nodes: 0
    };
    const finalRaw: RawDecision = {
      move: chosen, score: rawSafe.score, depth: rawSafe.depth, nodes: rawSafe.nodes
    };
    return decisionOf(finalRaw, startMs);
  } catch (e) {
    const fb: GameMove | null = fallbackMove(gameType, state);
    const fbRaw: RawDecision = { move: fb, score: 0, depth: 0, nodes: 0 };
    return decisionOf(fbRaw, startMs);
  }
}
