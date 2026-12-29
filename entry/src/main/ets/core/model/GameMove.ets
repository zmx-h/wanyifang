// [API 23+] 走法结构
// 位置：entry/src/main/ets/core/model/GameMove.ets

import { MoveFlag } from './GameTypes';

export interface GameMove {
  /** 起点节点，-1 表示"放置"（五子棋/围棋） */
  from: number;
  /** 终点节点（连跳时为最终落点） */
  to: number;
  /** 连跳完整路径（含起点与各中间落点），非连跳时为空数组 */
  path: number[];
  /** 被提子节点列表 */
  captured: number[];
  /** 升变后的棋子编码，0 表示无 */
  promotion: number;
  /** MoveFlag 位掩码 */
  flags: number;
}

export function createPlaceMove(to: number): GameMove {
  const move: GameMove = {
    from: -1,
    to: to,
    path: [],
    captured: [],
    promotion: 0,
    flags: MoveFlag.NONE
  };
  return move;
}

export function createStepMove(from: number, to: number, flags: number): GameMove {
  const move: GameMove = {
    from: from,
    to: to,
    path: [],
    captured: [],
    promotion: 0,
    flags: flags
  };
  return move;
}
