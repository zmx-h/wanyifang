// [API 23+] 局域网联机协议骨架（P2 实现，接口先定）
// 位置：entry/src/main/ets/core/net/LanProtocol.ets
// 架构：
//   主机（Host）：权威判定方，持有规则引擎，校验所有走法后广播；
//   客机（Client）：发送走法请求，接收权威状态；
//   传输：TCP 长连接（@ohos.net.socket TCPSocketServer / TCPSocket），
//        UDP 广播做房间发现（同一 Wi-Fi 下自动发现主机）。
// 规则引擎零改动：主机侧走 GameRules.applyMove，客机只做 UI。

import { GameStatus, GameType } from '../model/GameTypes';


export enum LanMessageType {
  HELLO = 'hello',          // 客机 -> 主机：加入请求（昵称、协议版本）
  WELCOME = 'welcome',      // 主机 -> 客机：分配座位、对局配置
  JOIN_REJECT = 'join_reject', // 主机 -> 客机：满员等加入拒绝提示
  READY = 'ready',          // 双方准备
  MOVE = 'move',            // 走法请求（from/to/path/promotion）
  MOVE_ACK = 'move_ack',    // 主机确认 + 广播权威走法 + 最新状态
  MOVE_REJECT = 'move_reject', // 主机拒绝（非法/非你回合）
  UNDO_REQUEST = 'undo_request',
  UNDO_ACK = 'undo_ack',
  UNDO_REJECT = 'undo_reject',
  RESIGN = 'resign',
  GAME_OVER = 'game_over',  // 主机广播终局
  CHAT = 'chat',
  SYNC = 'sync',            // 全量状态同步（重连/纠偏）
  PING = 'ping',
  PONG = 'pong'
}

export interface LanMessage {
  type: LanMessageType;
  seq: number;
  /** 发送方座位号：0 = 主机/先手，1..n = 客机 */
  seat: number;
  payload: string;          // JSON 字符串，按 type 解析
}

export interface HelloPayload {
  nickname: string;
  protocolVersion: number;
}

export interface WelcomePayload {
  seat: number;
  gameType: GameType;
  boardSize: number;
  hostNickname: string;
}

export interface MovePayload {
  from: number;
  to: number;
  path: number[];
  promotion: number;
  /** MoveFlag 位掩码（易位/吃过路兵/升变等必须随包传递，否则主机校验会拒绝） */
  flags?: number;
  /** 被吃子/被提子节点（吃过路兵等） */
  captured?: number[];
}

export interface MoveAckPayload {
  /** 合法走法（host 校验后） */
  move: MovePayload;
  /** 落子方座位 */
  moverSeat: number;
  /** 走法后权威状态 JSON（BaseGameState 序列化） */
  stateJson: string;
}

export interface RejectPayload {
  reason: string;
}

export interface UndoPayload {
  /** 悔棋回滚后的权威状态 JSON（BaseGameState 序列化） */
  stateJson: string;
}

export interface ResignPayload {
  seat: number;
}

export interface GameOverPayload {
  winner: number;
  reason: string;
  detail: string;
  stateJson: string;
  /** 按棋种映射的终局状态（缺省时客机按 winStatusOf 兜底） */
  status?: GameStatus;
}

export interface ReadyPayload {
}

export interface ChatPayload {
  text: string;
}

export interface SyncPayload {
  moveCount: number;
  /** 序列化的 BaseGameState */
  stateJson: string;
}

export interface LanRoomInfo {
  roomName: string;
  hostAddress: string;
  port: number;
  gameType: string;
  playerCount: number;
  maxPlayers: number;
}

export class LanProtocol {
  static readonly VERSION: number = 1;

  static encode(msg: LanMessage): string {
    return JSON.stringify(msg);
  }

  static decode(raw: string): LanMessage | null {
    try {
      const msg: LanMessage = JSON.parse(raw) as LanMessage;
      if (msg === null || typeof msg !== 'object' || !LanProtocol.isKnownType(msg.type)
        || typeof msg.seq !== 'number' || typeof msg.seat !== 'number'
        || typeof msg.payload !== 'string') {
        return null;
      }
      return msg;
    } catch (e) {
      return null;
    }
  }

  /** 显式枚举校验：避免未知 type 进入 switch 或被当作合法包 */
  private static isKnownType(type: string): boolean {
    switch (type) {
      case LanMessageType.HELLO:
      case LanMessageType.WELCOME:
      case LanMessageType.JOIN_REJECT:
      case LanMessageType.READY:
      case LanMessageType.MOVE:
      case LanMessageType.MOVE_ACK:
      case LanMessageType.MOVE_REJECT:
      case LanMessageType.UNDO_REQUEST:
      case LanMessageType.UNDO_ACK:
      case LanMessageType.UNDO_REJECT:
      case LanMessageType.RESIGN:
      case LanMessageType.GAME_OVER:
      case LanMessageType.CHAT:
      case LanMessageType.SYNC:
      case LanMessageType.PING:
      case LanMessageType.PONG:
        return true;
      default:
        return false;
    }
  }

  static create(type: LanMessageType, seat: number, seq: number, payload: string): LanMessage {
    const msg: LanMessage = { type: type, seat: seat, seq: seq, payload: payload };
    return msg;
  }
}

/**
 * 联机对局同步器（VM 侧使用）：
 * - 主机：收到 MOVE 后调用 rules.isLegal + applyMove，成功则广播 MOVE_ACK；
 * - 客机：本地乐观渲染 + 等待 ACK，REJECT 时回滚。
 * 具体实现依赖 LanTransport（TCP），M8 落地。
 */
export interface ILanTransport {
  startHost(port: number): Promise<void>;
  join(hostAddress: string, port: number): Promise<void>;
  send(seat: number, message: LanMessage): void;
  broadcast(message: LanMessage): void;
  onMessage(listener: (fromSeat: number, message: LanMessage) => void): void;
  close(): void;
}
