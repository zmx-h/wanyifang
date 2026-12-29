// [API 23+] 棋种注册表：新增棋种只需 register，UI 与记录层零改动
// 位置：entry/src/main/ets/core/rules/RuleRegistry.ets

import type { BaseGameState } from '../model/GameState';
import { GameType } from '../model/GameTypes';
import type { GameRules } from './IGameRules';
import { GomokuRules } from './gomoku/GomokuRules';
import { XiangqiRules } from './xiangqi/XiangqiRules';
import { ChessRules } from './chess/ChessRules';
import { GoRules } from './go/GoRules';
import { CheckersRules } from './checkers/CheckersRules';

export class RuleRegistry {
  private static readonly RULES: Map<string, GameRules<BaseGameState>> = new Map();

  static init(): void {
    // M1：五子棋；M3：中国象棋；M4~M6 依次注册国象/围棋/跳棋
    RuleRegistry.register(new GomokuRules());
    RuleRegistry.register(new XiangqiRules());
    RuleRegistry.register(new ChessRules());
    RuleRegistry.register(new GoRules());
    RuleRegistry.register(new CheckersRules());
  }

  static register(rules: GameRules<BaseGameState>): void {
    RuleRegistry.RULES.set(rules.gameType, rules);
  }

  static get(gameType: GameType): GameRules<BaseGameState> {
    const rules: GameRules<BaseGameState> | undefined = RuleRegistry.RULES.get(gameType);
    if (rules === undefined) {
      throw new Error(`未注册的棋种: ${gameType}`);
    }
    return rules;
  }

  static has(gameType: GameType): boolean {
    return RuleRegistry.RULES.has(gameType);
  }

  static list(): GameRules<BaseGameState>[] {
    return Array.from(RuleRegistry.RULES.values());
  }
}
