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
  // 按棋种给合法默认棋盘尺寸：围棋仅支持 9/13/19 路，默认 15 会导致开局校验失败
  let boardSize: number = 15;
  if (gameType === GameType.GO) {
    boardSize = 19;
  } else if (gameType === GameType.XIANGQI) {
    boardSize = 10;
  } else if (gameType === GameType.CHESS) {
    boardSize = 8;
  }
  const config: GameConfig = {
    gameType: gameType,
    firstPlayer: 0,
    boardSize: boardSize,
    komi: 7.5,
    forbiddenEnabled: false,
    repetitionRule: 'basic',
    playerCount: 2
  };
  return config;
}

/** 胜方座位 -> GameStatus 统一映射（VM / 联机主机 / 联机客机共用） */
export function winStatusOf(gameType: GameType, winner: number): GameStatus {
  if (gameType === GameType.XIANGQI) {
    return winner === 0 ? GameStatus.RED_WIN : GameStatus.BLACK_WIN;
  }
  if (gameType === GameType.CHESS) {
    return winner === 0 ? GameStatus.WHITE_WIN : GameStatus.BLACK_WIN;
  }
  if (gameType === GameType.GOMOKU || gameType === GameType.GO) {
    return winner === 0 ? GameStatus.BLACK_WIN : GameStatus.WHITE_WIN;
  }
  // 跳棋多人：前三名分别对应黑/白/红胜，其余按和棋（detail 写明名次）
  if (winner === 0) {
    return GameStatus.BLACK_WIN;
  }
  if (winner === 1) {
    return GameStatus.WHITE_WIN;
  }
  if (winner === 2) {
    return GameStatus.RED_WIN;
  }
  return GameStatus.DRAW;
}
