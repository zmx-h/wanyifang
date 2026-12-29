// [API 23+] 通用类型定义：枚举、配置、结果、步记录
// 位置：entry/src/main/ets/core/model/GameTypes.ets

export enum GameType {
  XIANGQI = 'xiangqi',
  CHESS = 'chess',
  GOMOKU = 'gomoku',
  GO = 'go',
  CHINESE_CHECKERS = 'chinese_checkers'
}

export enum GameStatus {
  PLAYING = 'playing',
  RED_WIN = 'red_win',
  BLACK_WIN = 'black_win',
  WHITE_WIN = 'white_win',
  DRAW = 'draw',
  PENDING_SCORING = 'pending_scoring',
  ABORTED = 'aborted'
}

export enum MoveFlag {
  NONE = 0,
  CAPTURE = 1 << 0,
  CASTLE_KING_SIDE = 1 << 1,
  CASTLE_QUEEN_SIDE = 1 << 2,
  EN_PASSANT = 1 << 3,
  PROMOTION = 1 << 4,
  PASS = 1 << 5,
  MULTI_JUMP = 1 << 6
}

export interface GameConfig {
  gameType: GameType;
  firstPlayer: number;
  boardSize: number;
  komi: number;
  forbiddenEnabled: boolean;
  repetitionRule: string;
  playerCount: number;
}

export interface ValidationResult {
  valid: boolean;
  message: string;
}

export interface GameResult {
  status: GameStatus;
  winner: number;
  reason: string;
  detail: string;
}

export interface MoveRecord {
  index: number;
  side: number;
  from: number;
  to: number;
  path: number[];
  captured: number[];
  promotion: number;
  flags: number;
  notation: string;
  timestamp: number;
  elapsedMs: number;
}

export function createDefaultConfig(gameType: GameType): GameConfig {
  const config: GameConfig = {
    gameType: gameType,
    firstPlayer: 0,
    boardSize: 15,
    komi: 7.5,
    forbiddenEnabled: false,
    repetitionRule: 'basic',
    playerCount: 2
  };
  return config;
}
