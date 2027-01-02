// [API 23+] 棋局动效纯逻辑：由前后局面 + 走法推导本手需要播放的动效语义
// 位置：entry/src/main/ets/core/anim/MoveEffects.ets
//
// 约束：
//   - 仅依赖 core 类型与枚举（不引任何系统 Kit / 平台 API），可被 Node ets-loader 直接执行；
//   - 不修改任何游戏状态：只读取前后 board/status 与 move，返回新的 BoardEffect；
//   - 所有入参做运行时防御（null/undefined、数组长度不一致、索引越界）不抛异常。
//
// 棋子编码（读规则源码确认）：
//   - 五子棋 / 围棋：1 = 黑（side 0），2 = 白（side 1），-1 = 空
//   - 象棋：side * 16 + type（side 0 红、1 黑）；国际象棋：side * 16 + type（side 0 白、1 黑）
//   - 跳棋：side * 16 + 1（side 0~5）；跳棋「跨过」的棋子不移除，因此 diff 无提子
//   - GameResult.winner：0 = 先手方胜，1 = 后手方胜，-1 = 和棋/未知（与 winStatusOf 一致）

import type { GameMove } from '../model/GameMove';
import { GameStatus, GameType, MoveFlag } from '../model/GameTypes';

/** 被提 / 被吃棋子：node 为棋盘节点，piece 为被吃前的棋子编码（prevBoard[node]） */
export interface CapturedPiece {
  node: number;
  piece: number;
}

/**
 * 一手棋的动效描述：
 *   kind = 'none' | 'place' | 'capture' | 'move' | 'win'
 *   - place：放置类落子（无提子/无胜线）
 *   - capture：发生提子/吃子（可能是放置提子，也可能是移动吃子）
 *   - move：移动类走子（象棋/国象/跳棋）
 *   - win：五子棋成五终局（winLine 为从一端到另一端的连线节点）
 */
export interface BoardEffect {
  placedNode: number;
  placedPiece: number;
  moveFrom: number;
  moveTo: number;
  movePiece: number;
  /** 连跳/易位路径（仅保留合法节点；非此类走法为空数组） */
  path: number[];
  captured: CapturedPiece[];
  winLine: number[];
  /** 胜方 side（0/1），无胜线时为 -1 */
  winSide: number;
  kind: string;
}

// ---- 动效时间常量（毫秒，供 BoardView 时间轴使用） ----
/** 移动棋子滑行时长 */
export const EFFECT_MOVE_MS: number = 260;
/** 吃子 ghost 消散时长（象棋/国象/跳棋） */
export const EFFECT_CAPTURE_MS: number = 360;
/** 围棋提子 ghost 消散时长 */
export const EFFECT_GO_CAPTURE_MS: number = 440;
/** 五子棋胜利动效总时长 */
export const GOMOKU_WIN_MS: number = 1560;
/** 阶段 1：光带扫过 + 棋子脉冲 */
export const GOMOKU_WIN_BAND_MS: number = 420;
/** 阶段 2：棋子依次消散（窗口 420 ~ 1100ms） */
export const GOMOKU_WIN_DISSOLVE_END_MS: number = 1100;
/** 单颗胜线棋子消散时长 */
export const GOMOKU_WIN_PIECE_MS: number = 380;
/** 胜线棋子错峰间隔（运行时会按胜线长度收紧，保证全部在消散窗口内完成） */
export const GOMOKU_WIN_STAGGER_MS: number = 64;
/** 跳棋单段跳跃时长与连跳总时长上限 */
export const CHECKERS_HOP_MS: number = 140;
export const EFFECT_CHECKERS_MAX_MS: number = 420;

function createEmptyEffect(): BoardEffect {
  const eff: BoardEffect = {
    placedNode: -1,
    placedPiece: -1,
    moveFrom: -1,
    moveTo: -1,
    movePiece: -1,
    path: [],
    captured: [],
    winLine: [],
    winSide: -1,
    kind: 'none'
  };
  return eff;
}

function isValidNode(node: number, len: number): boolean {
  return typeof node === 'number' && node >= 0 && node < len && Math.floor(node) === node;
}

function pushCaptured(list: CapturedPiece[], node: number, piece: number): void {
  for (let i: number = 0; i < list.length; i++) {
    if (list[i].node === node) {
      return;
    }
  }
  const cp: CapturedPiece = { node: node, piece: piece };
  list.push(cp);
}

function containsNode(list: number[], node: number): boolean {
  for (let i: number = 0; i < list.length; i++) {
    if (list[i] === node) {
      return true;
    }
  }
  return false;
}

/**
 * 五子棋胜线：以最后落点为基点，沿 4 个方向向正反两侧收集同色连续节点。
 * 返回长度最长的一条（>=5 才有效；等长取方向枚举顺序靠前者），节点按一端到另一端顺序排列。
 */
function findWinLine(board: number[], size: number, to: number, stone: number): number[] {
  if (stone <= 0 || size <= 1 || size * size !== board.length) {
    return [];
  }
  const row: number = Math.floor(to / size);
  const col: number = to % size;
  const dirs: number[][] = [[1, 0], [0, 1], [1, 1], [1, -1]];
  let best: number[] = [];
  for (let d: number = 0; d < dirs.length; d++) {
    const dr: number = dirs[d][0];
    const dc: number = dirs[d][1];
    const back: number[] = [];
    let r: number = row - dr;
    let c: number = col - dc;
    while (r >= 0 && r < size && c >= 0 && c < size && board[r * size + c] === stone) {
      back.push(r * size + c);
      r -= dr;
      c -= dc;
    }
    const line: number[] = [];
    for (let i: number = back.length - 1; i >= 0; i--) {
      line.push(back[i]);
    }
    line.push(to);
    r = row + dr;
    c = col + dc;
    while (r >= 0 && r < size && c >= 0 && c < size && board[r * size + c] === stone) {
      line.push(r * size + c);
      r += dr;
      c += dc;
    }
    if (line.length >= 5 && line.length > best.length) {
      best = line;
    }
  }
  return best;
}

/**
 * 由前后局面 + 最后一手构造动效描述。
 * 任何非法输入返回安全空效果（kind='none'，各节点 -1、数组为空），绝不抛异常。
 */
export function buildBoardEffect(
  gameType: GameType,
  prevBoard: number[],
  prevStatus: GameStatus,
  prevWinner: number,
  nextBoard: number[],
  nextStatus: GameStatus,
  nextWinner: number,
  move: GameMove | null
): BoardEffect {
  const eff: BoardEffect = createEmptyEffect();
  if (move === null || move === undefined) {
    return eff;
  }
  if (!Array.isArray(prevBoard) || !Array.isArray(nextBoard)) {
    return eff;
  }
  const fromRaw: number = move.from;
  const toRaw: number = move.to;
  if (typeof fromRaw !== 'number' || typeof toRaw !== 'number'
    || !Number.isFinite(fromRaw) || !Number.isFinite(toRaw)) {
    return eff;
  }
  const from: number = fromRaw;
  const to: number = toRaw;
  const flags: number = typeof move.flags === 'number' ? move.flags : 0;
  const sameLen: boolean = prevBoard.length === nextBoard.length;

  if (from < 0) {
    // ---- 放置类（五子棋 / 围棋）；pass 时 to = -1 ----
    const isPass: boolean = to < 0 || (flags & MoveFlag.PASS) !== 0;
    if (isPass) {
      return eff;
    }
    if (isValidNode(to, nextBoard.length)) {
      eff.placedNode = to;
      eff.placedPiece = nextBoard[to];
    }
    if (sameLen) {
      for (let i: number = 0; i < prevBoard.length; i++) {
        if (i !== to && prevBoard[i] >= 0 && nextBoard[i] < 0) {
          pushCaptured(eff.captured, i, prevBoard[i]);
        }
      }
    }
    // 五子棋胜线：仅对局从进行中进入终局 + 合法胜方 + 落点有效 + 落子方即胜方
    // （禁手判负时最后一手是负方黑棋，不高亮"负方"连线：winLine 置空，由提示层表达终局）
    const winnerValid: boolean = nextWinner === 0 || nextWinner === 1;
    if (gameType === GameType.GOMOKU && prevStatus === GameStatus.PLAYING
      && nextStatus !== undefined && nextStatus !== null && nextStatus !== GameStatus.PLAYING
      && winnerValid && sameLen && isValidNode(to, nextBoard.length)) {
      const size: number = Math.round(Math.sqrt(nextBoard.length));
      if (size > 1 && size * size === nextBoard.length) {
        const stone: number = nextBoard[to];
        const stoneSide: number = stone === 1 ? 0 : (stone === 2 ? 1 : -1);
        if (stoneSide === nextWinner) {
          const line: number[] = findWinLine(nextBoard, size, to, stone);
          if (line.length >= 5) {
            eff.winLine = line;
            eff.winSide = nextWinner === 0 ? 0 : 1;
          }
        }
      }
    }
  } else {
    // ---- 移动类（象棋 / 国际象棋 / 跳棋） ----
    eff.moveFrom = from;
    eff.moveTo = to;
    if (sameLen && isValidNode(from, prevBoard.length) && prevBoard[from] >= 0) {
      eff.movePiece = prevBoard[from];
    } else if (isValidNode(to, nextBoard.length)) {
      eff.movePiece = nextBoard[to];
    }
    // 路径（跳棋连跳 / 国象易位）：只保留棋盘内节点，用于分段滑行与 diff 排除
    if (move.path !== undefined && move.path !== null && Array.isArray(move.path)) {
      for (let i: number = 0; i < move.path.length; i++) {
        const p: number = move.path[i];
        if (isValidNode(p, nextBoard.length)) {
          eff.path.push(p);
        }
      }
    }
    // 优先 move.captured（需满足 prev 有子、非起点；目标格被移动棋子覆盖亦视为吃子）
    if (sameLen && move.captured !== undefined && move.captured !== null && Array.isArray(move.captured)) {
      for (let i: number = 0; i < move.captured.length; i++) {
        const c: number = move.captured[i];
        if (isValidNode(c, prevBoard.length) && c !== from && prevBoard[c] >= 0
          && (nextBoard[c] < 0 || c === to)) {
          pushCaptured(eff.captured, c, prevBoard[c]);
        }
      }
    }
    // diff 兜底：prev 有子、next 为空、排除起点（起点在 next 中必为空）与路径节点（易位车起点等）
    if (sameLen) {
      for (let i: number = 0; i < prevBoard.length; i++) {
        if (i === from || containsNode(eff.path, i)) {
          continue;
        }
        if (prevBoard[i] >= 0 && nextBoard[i] < 0) {
          pushCaptured(eff.captured, i, prevBoard[i]);
        }
      }
      // 目标格吃子兜底：prev 目标有子、next 目标被移动棋子覆盖（与原棋子不同）
      if (isValidNode(to, prevBoard.length) && to !== from && prevBoard[to] >= 0
        && nextBoard[to] !== prevBoard[to]) {
        pushCaptured(eff.captured, to, prevBoard[to]);
      }
    }
  }

  if (eff.winLine.length >= 5) {
    eff.kind = 'win';
  } else if (eff.captured.length > 0) {
    eff.kind = 'capture';
  } else if (eff.moveFrom >= 0) {
    eff.kind = 'move';
  } else if (eff.placedNode >= 0) {
    eff.kind = 'place';
  } else {
    eff.kind = 'none';
  }
  return eff;
}
