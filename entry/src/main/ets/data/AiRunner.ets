// [API 23+] 本地 AI 异步运行器：TaskPool @Concurrent 任务 + JSON 序列化边界
// 位置：entry/src/main/ets/data/AiRunner.ets
//
// 职责：
//   - aiSearchTask：@Concurrent 顶层函数，仅接收/返回字符串，内部反序列化局面并调用 chooseAiMove；
//     不引用闭包、this 或外部可变状态，任何异常都返回安全的 {"move":null} JSON。
//   - AiRunner.compute：UI/VM 侧入口，taskpool 调度并解析结果，校验 GameMove 结构；
//     任何异常/非法结构返回 null（由 VM 走合法走法兜底/看门狗）。
//
// 约束：
//   - 入参 state / config 先在调用侧序列化为纯数据 JSON，避免 @Observed 代理或方法无法跨线程传递；
//   - 不修改 core/ai 语义；不在此层做无限等待（由 VM 看门狗兜底）。

import { taskpool } from '@kit.ArkTS';
import type { BaseGameState } from '../core/model/GameState';
import type { GameMove } from '../core/model/GameMove';
import { GameType } from '../core/model/GameTypes';
import type { GameConfig } from '../core/model/GameTypes';
import { chooseAiMove } from '../core/ai/AiEngine';
import type { AiDifficulty, AiDecision, AiSearchOptions } from '../core/ai/AiTypes';
import { parseAiDifficulty } from '../core/ai/AiTypes';

/** 跨线程入参：全部为可序列化基础字段/字符串 */
interface AiTaskPayload {
  gameType: string;
  stateJson: string;
  configJson: string;
  difficulty: number;
  options?: AiSearchOptions;
}

/** 跨线程出参（JSON 结构） */
interface AiTaskResult {
  move: GameMove | null;
  score: number;
  depth: number;
  nodes: number;
  elapsedMs: number;
}

/** 原始输出 JSON 的宽松视图（逐字段校验后才转成 GameMove） */
interface RawMoveJson {
  from?: number;
  to?: number;
  path?: number[];
  captured?: number[];
  promotion?: number;
  flags?: number;
}

interface RawDecisionJson {
  move?: RawMoveJson | null;
  score?: number;
  depth?: number;
  nodes?: number;
  elapsedMs?: number;
}

function isFiniteNum(v: number | undefined): boolean {
  return typeof v === 'number' && Number.isFinite(v);
}

function isNumArray(v: number[] | undefined): boolean {
  if (!Array.isArray(v)) {
    return false;
  }
  for (let i: number = 0; i < v.length; i++) {
    if (!isFiniteNum(v[i])) {
      return false;
    }
  }
  return true;
}

/** 校验并归一化跨线程回传的走法结构；非法返回 null */
function sanitizeMove(raw: RawMoveJson | null | undefined): GameMove | null {
  if (raw === null || raw === undefined || typeof raw !== 'object') {
    return null;
  }
  if (!isFiniteNum(raw.from) || !isFiniteNum(raw.to) || !isFiniteNum(raw.promotion)
    || !isFiniteNum(raw.flags)) {
    return null;
  }
  if (!isNumArray(raw.path) || !isNumArray(raw.captured)) {
    return null;
  }
  const move: GameMove = {
    from: Math.floor(raw.from as number),
    to: Math.floor(raw.to as number),
    path: (raw.path as number[]).slice(),
    captured: (raw.captured as number[]).slice(),
    promotion: Math.floor(raw.promotion as number),
    flags: Math.floor(raw.flags as number)
  };
  return move;
}

/**
 * [TaskPool 并发任务] 在子线程计算一手 AI 走法。
 * 仅接收一个 JSON 字符串并返回 JSON 字符串；不捕获任何闭包/this/外部可变状态。
 */
@Concurrent
export function aiSearchTask(payloadJson: string): string {
  const failJson: string = '{"move":null,"score":0,"depth":0,"nodes":0,"elapsedMs":0}';
  try {
    if (typeof payloadJson !== 'string' || payloadJson.length === 0) {
      return failJson;
    }
    const payload: AiTaskPayload = JSON.parse(payloadJson) as AiTaskPayload;
    if (payload === null || payload === undefined || typeof payload !== 'object') {
      return failJson;
    }
    // 仅使用入参/局部变量与 import 的函数（TaskPool 并发函数限制）
    if (typeof payload.gameType !== 'string') {
      return failJson;
    }
    const isKnown: boolean = payload.gameType === 'gomoku' || payload.gameType === 'xiangqi'
      || payload.gameType === 'chess' || payload.gameType === 'go' || payload.gameType === 'chinese_checkers';
    if (!isKnown) {
      return failJson;
    }
    if (typeof payload.stateJson !== 'string' || typeof payload.configJson !== 'string') {
      return failJson;
    }
    if (typeof payload.difficulty !== 'number' || !Number.isFinite(payload.difficulty)) {
      return failJson;
    }
    const state: BaseGameState = JSON.parse(payload.stateJson) as BaseGameState;
    if (state === null || state === undefined || typeof state !== 'object') {
      return failJson;
    }
    if (!Array.isArray(state.board) || typeof state.sideToMove !== 'number'
      || typeof state.status !== 'string') {
      return failJson;
    }
    const config: GameConfig = JSON.parse(payload.configJson) as GameConfig;
    if (config === null || config === undefined || typeof config !== 'object'
      || typeof config.gameType !== 'string') {
      return failJson;
    }
    const gameType: GameType = payload.gameType as GameType;
    const difficulty: AiDifficulty = parseAiDifficulty(payload.difficulty);
    let options: AiSearchOptions | undefined = undefined;
    if (payload.options !== undefined && payload.options !== null && typeof payload.options === 'object') {
      options = payload.options;
    }
    const decision: AiDecision = chooseAiMove(gameType, state, config, difficulty, options);
    const out: AiTaskResult = {
      move: decision.move,
      score: decision.score,
      depth: decision.depth,
      nodes: decision.nodes,
      elapsedMs: decision.elapsedMs
    };
    return JSON.stringify(out);
  } catch (e) {
    return failJson;
  }
}

/** UI 侧 AI 异步调度封装：任何失败返回 null，不抛异常 */
export class AiRunner {
  static async compute(gameType: GameType, state: BaseGameState, config: GameConfig,
    difficulty: AiDifficulty, options?: AiSearchOptions): Promise<AiDecision | null> {
    let payloadJson: string = '';
    try {
      const stateJson: string = JSON.stringify(state);
      const configJson: string = JSON.stringify(config);
      const payload: AiTaskPayload = {
        gameType: gameType as string,
        stateJson: stateJson,
        configJson: configJson,
        difficulty: difficulty as number,
        options: options
      };
      payloadJson = JSON.stringify(payload);
    } catch (e) {
      return null;
    }
    if (payloadJson.length === 0) {
      return null;
    }
    let rawResult: string = '';
    try {
      const task: taskpool.Task = new taskpool.Task(aiSearchTask, payloadJson);
      const result: Object = await taskpool.execute(task);
      if (result === null || result === undefined || typeof result !== 'string') {
        return null;
      }
      rawResult = result as string;
    } catch (e) {
      return null;
    }
    try {
      const parsed: RawDecisionJson = JSON.parse(rawResult) as RawDecisionJson;
      if (parsed === null || parsed === undefined || typeof parsed !== 'object') {
        return null;
      }
      const move: GameMove | null = sanitizeMove(parsed.move);
      if (move === null) {
        return null;
      }
      const decision: AiDecision = {
        move: move,
        score: isFiniteNum(parsed.score) ? (parsed.score as number) : 0,
        depth: isFiniteNum(parsed.depth) ? (parsed.depth as number) : 0,
        nodes: isFiniteNum(parsed.nodes) ? (parsed.nodes as number) : 0,
        elapsedMs: isFiniteNum(parsed.elapsedMs) ? (parsed.elapsedMs as number) : 0
      };
      return decision;
    } catch (e) {
      return null;
    }
  }
}
