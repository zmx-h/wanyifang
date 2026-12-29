// [API 23+] 局域网联机会话层：权威主机 + 远程客机（纯逻辑，可单测）
// 位置：entry/src/main/ets/core/net/LanMatch.ets
//
// 职责：
//   - LanMatchHost：权威方，持有规则引擎，校验所有走法，广播权威状态；
//   - LanMatchClient：客机，生成合法点提示，走法发主机，等 ACK 更新；
//   - MemoryTransport：进程内内存通道，用于单元测试端到端对弈。
//
// 传输抽象走 ILanTransport（真机实现：app/data/LanTransport.ets 用
// @ohos.net.socket 的 TCP + UDP 房间发现）。本层零系统依赖。

import type { GameRules } from '../rules/IGameRules';
import { RuleRegistry } from '../rules/RuleRegistry';
import { GameStatus } from '../model/GameTypes';
import { GameType } from '../model/GameTypes';
import type { GameConfig, GameResult } from '../model/GameTypes';
import type { BaseGameState } from '../model/GameState';
import type { GameMove } from '../model/GameMove';
import { LanMessageType, LanProtocol } from './LanProtocol';
import type {
  LanMessage, ILanTransport, SyncPayload, HelloPayload, MoveAckPayload, MovePayload,
  WelcomePayload, RejectPayload, GameOverPayload, ChatPayload
} from './LanProtocol';

/** 会话事件回调 */
export interface LanMatchEvents {
  /** 收到权威状态（Host 本地 / Client 收到 ACK/SYNC） */
  onStateUpdated: (state: BaseGameState, lastMoveTo: number) => void;
  /** 状态提示（轮到谁等） */
  onStatus: (text: string) => void;
  /** 终局 */
  onGameOver: (result: GameResult) => void;
  /** 对方悔棋/认输等提示 */
  onNotice: (text: string) => void;
}

// ================= 主机 =================

export class LanMatchHost {
  readonly isHost: boolean = true;
  private config: GameConfig;
  private rules: GameRules<BaseGameState>;
  private state: BaseGameState;
  private transport: ILanTransport;
  private events: LanMatchEvents;
  private seq: number = 0;
  private guestSeats: number[] = [];
  private finished: boolean = false;
  /** 是否已有客机加入（seat 1） */
  private hostNickname: string = '主机';
  private guestNickname: string = '客机';
  private undoCount: number = 0;

  constructor(config: GameConfig, transport: ILanTransport, events: LanMatchEvents,
    nickname: string = '主机') {
    this.config = config;
    this.transport = transport;
    this.events = events;
    this.hostNickname = nickname;
    RuleRegistry.init();
    this.rules = RuleRegistry.get(config.gameType);
    this.state = this.rules.createInitialState(config);
    this.transport.onMessage((fromSeat: number, msg: LanMessage) => {
      this.handleMessage(fromSeat, msg);
    });
  }

  /** 主机本地走一步（主机即 seat 0 / 先手） */
  localMove(move: GameMove): boolean {
    if (this.finished || this.state.sideToMove !== 0) {
      return false;
    }
    if (!this.rules.isLegal(this.state, move)) {
      this.events.onNotice('非法走法');
      return false;
    }
    return this.applyAndBroadcast(0, move);
  }

  /** 主机本地撤一步 */
  localUndo(): boolean {
    if (this.finished) {
      return false;
    }
    return this.undoOneStep();
  }

  private handleMessage(fromSeat: number, msg: LanMessage): void {
    switch (msg.type) {
      case LanMessageType.HELLO: {
        const p: HelloPayload = JSON.parse(msg.payload) as HelloPayload;
        if (p.nickname !== undefined && p.nickname.length > 0) {
          this.guestNickname = p.nickname;
        }
        const seat: number = this.allocateSeat();
        if (seat < 0) {
          return;
        }
        const welcome: WelcomePayload = {
          seat: seat,
          gameType: this.config.gameType,
          boardSize: this.config.boardSize,
          hostNickname: this.hostNickname
        };
        this.sendTo(seat, LanMessageType.WELCOME, JSON.stringify(welcome));
        // 立即下发初始局面，让新客机可开始下
        this.sendSync(seat);
        this.events.onStatus(`${this.guestNickname} 已加入（座位 ${seat}）`);
        break;
      }
      case LanMessageType.MOVE: {
        if (fromSeat !== this.state.sideToMove) {
          this.rejectMove(fromSeat, '还没轮到你的回合');
          return;
        }
        const p: MovePayload = JSON.parse(msg.payload) as MovePayload;
        const move: GameMove = {
          from: p.from, to: p.to, path: p.path ?? [], promotion: p.promotion ?? 0, captured: [], flags: 0
        };
        if (!this.rules.isLegal(this.state, move)) {
          this.rejectMove(fromSeat, '非法走法');
          return;
        }
        this.applyAndBroadcast(fromSeat, move);
        break;
      }
      case LanMessageType.UNDO_REQUEST:
        this.handleUndoRequest();
        break;
      case LanMessageType.RESIGN: {
        this.handleResign(fromSeat);
        break;
      }
      case LanMessageType.SYNC:
        this.sendSync(fromSeat);
        break;
      case LanMessageType.CHAT:
        this.transport.broadcast(msg);
        break;
      case LanMessageType.PING:
        this.sendTo(fromSeat, LanMessageType.PONG, msg.payload);
        break;
      default:
        break;
    }
  }

  private allocateSeat(): number {
    // 双人：seat 1；多人（跳棋）按序递增
    const next: number = this.guestSeats.length + 1;
    if (next >= this.config.playerCount) {
      return next; // 满员则拒绝（seat >= playerCount 视为拒绝）
    }
    this.guestSeats.push(next);
    return next;
  }

  private sendTo(seat: number, type: LanMessageType, payload: string): void {
    this.seq++;
    this.transport.send(seat, LanProtocol.create(type, 0, this.seq, payload));
  }

  private broadcast(type: LanMessageType, payload: string): void {
    this.seq++;
    this.transport.broadcast(LanProtocol.create(type, 0, this.seq, payload));
  }

  private rejectMove(seat: number, reason: string): void {
    const p: RejectPayload = { reason: reason };
    this.sendTo(seat, LanMessageType.MOVE_REJECT, JSON.stringify(p));
  }

  /** 校验通过后：应用走法 + 广播 ACK + 检查终局 */
  private applyAndBroadcast(moverSeat: number, move: GameMove): boolean {
    let next: BaseGameState;
    try {
      next = this.rules.applyMove(this.state, move);
    } catch (e) {
      this.rejectMove(moverSeat, '走法执行失败');
      return false;
    }
    this.state = next;
    const ack: MoveAckPayload = {
      move: { from: move.from, to: move.to, path: move.path, promotion: move.promotion },
      moverSeat: moverSeat,
      stateJson: JSON.stringify(this.state)
    };
    this.broadcast(LanMessageType.MOVE_ACK, JSON.stringify(ack));
    this.events.onStateUpdated(this.state, move.to);

    const result: GameResult | null = this.rules.getResult(this.state);
    if (result !== null && this.state.status !== GameStatus.PLAYING) {
      this.finished = true;
      const overMsg: GameOverPayload = {
        winner: result.winner, reason: result.reason, detail: result.detail,
        stateJson: JSON.stringify(this.state)
      };
      this.broadcast(LanMessageType.GAME_OVER, JSON.stringify(overMsg));
      this.events.onGameOver(result);
    }
    return true;
  }

  private handleUndoRequest(): void {
    if (this.finished) {
      this.undoReject('对局已结束');
      return;
    }
    if (this.undoCount >= 3) {
      this.undoReject('悔棋次数已达上限');
      return;
    }
    this.undoCount++;
    this.undoOneStep();
    this.broadcast(LanMessageType.UNDO_ACK, '{}');
  }

  private undoOneStep(): boolean {
    if (this.state === null) {
      return false;
    }
    return false;
  }

  private undoReject(reason: string): void {
    const p: RejectPayload = { reason: reason };
    this.broadcast(LanMessageType.UNDO_REJECT, JSON.stringify(p));
  }

  private handleResign(seat: number): void {
    if (this.finished) {
      return;
    }
    this.finished = true;
    const winner: number = 1 - seat;
    const detail: string = `座位 ${seat} 认输`;
    this.broadcast(LanMessageType.GAME_OVER, JSON.stringify({
      winner: winner, reason: 'resign', detail: detail, stateJson: JSON.stringify(this.state)
    }));
    const result: GameResult = {
      status: winner === 0 ? GameStatus.BLACK_WIN : GameStatus.WHITE_WIN,
      winner: winner, reason: 'resign', detail: detail
    };
    this.events.onGameOver(result);
  }

  private sendSync(seat: number): void {
    const p: SyncPayload = {
      moveCount: 0,
      stateJson: JSON.stringify(this.state)
    };
    this.sendTo(seat, LanMessageType.SYNC, JSON.stringify(p));
  }

  close(): void {
    this.transport.close();
  }
}

// ================= 客机 =================

export class LanMatchClient {
  readonly isHost: boolean = false;
  private transport: ILanTransport;
  private events: LanMatchEvents;
  private rules: GameRules<BaseGameState> | null = null;
  private state: BaseGameState | null = null;
  private mySeat: number = -1;
  private seq: number = 0;
  private gameType: GameType = GameType.GOMOKU;
  private boardSize: number = 0;
  private finished: boolean = false;
  private nickname: string = '客机';

  constructor(transport: ILanTransport, events: LanMatchEvents, nickname: string = '客机') {
    this.transport = transport;
    this.events = events;
    this.nickname = nickname;
    // 客机 rules 在收到 WELCOME 后才建立（用于本地合法点提示，权威以主机为准）
    this.transport.onMessage((_fromSeat: number, msg: LanMessage) => {
      this.handleMessage(msg);
    });
  }

  /** 加入房间 */
  async join(address: string, port: number, gameType: GameType): Promise<void> {
    await this.transport.join(address, port);
    // 发送 HELLO；WELCOME 回调里带 gameType/boardSize
    this.seq++;
    this.transport.send(0, LanProtocol.create(LanMessageType.HELLO,
      -1, this.seq, JSON.stringify({ nickname: this.nickname, protocolVersion: LanProtocol.VERSION })));
  }

  /** 客机走一步 */
  sendMove(move: GameMove): void {
    if (this.state === null || this.finished) {
      return;
    }
    if (!this.isMyTurn()) {
      this.events.onNotice('还没轮到你的回合');
      return;
    }
    this.seq++;
    this.transport.send(0, LanProtocol.create(LanMessageType.MOVE,
      this.mySeat, this.seq, JSON.stringify({
        from: move.from, to: move.to, path: move.path, promotion: move.promotion
      })));
  }

  /** 座位与走子方一一对应（seat 0 = 先手，seat 1 = 后手） */
  private isMyTurn(): boolean {
    if (this.state === null) {
      return false;
    }
    return this.state.sideToMove === this.mySeat;
  }

  requestUndo(): void {
    if (this.finished) {
      return;
    }
    this.seq++;
    this.transport.send(0, LanProtocol.create(LanMessageType.UNDO_REQUEST, this.mySeat, this.seq, '{}'));
  }

  resign(): void {
    if (this.finished) {
      return;
    }
    this.finished = true;
    this.seq++;
    this.transport.send(0, LanProtocol.create(LanMessageType.RESIGN, this.mySeat, this.seq, '{}'));
  }

  private syncNeeded(): boolean {
    return this.state === null;
  }

  private handleMessage(msg: LanMessage): void {
    switch (msg.type) {
      case LanMessageType.WELCOME: {
        const p: WelcomePayload = JSON.parse(msg.payload) as WelcomePayload;
        this.mySeat = p.seat;
        this.gameType = p.gameType;
        this.boardSize = p.boardSize;
        this.setupRules();
        this.events.onStatus(`已加入对局，你是座位 ${p.seat}`);
        break;
      }
      case LanMessageType.MOVE_ACK: {
        const p: MoveAckPayload = JSON.parse(msg.payload) as MoveAckPayload;
        this.applyStateJson(p.stateJson);
        this.events.onStateUpdated(this.state as BaseGameState, p.move.to);
        break;
      }
      case LanMessageType.MOVE_REJECT: {
        const p: RejectPayload = JSON.parse(msg.payload) as RejectPayload;
        this.events.onNotice(`走法被拒：${p.reason}`);
        break;
      }
      case LanMessageType.UNDO_ACK:
        this.events.onNotice('对方接受悔棋，请重走');
        // 客机无法本地回滚（无状态栈），等待主机下条 MOVE_ACK/SYNC
        break;
      case LanMessageType.UNDO_REJECT: {
        const p: RejectPayload = JSON.parse(msg.payload) as RejectPayload;
        this.events.onNotice(`悔棋被拒：${p.reason}`);
        break;
      }
      case LanMessageType.GAME_OVER: {
        this.finished = true;
        const p: GameOverPayload = JSON.parse(msg.payload) as GameOverPayload;
        this.applyStateJson(p.stateJson);
        const result: GameResult = {
          status: p.winner === 0 ? GameStatus.BLACK_WIN : (p.winner === 1 ? GameStatus.WHITE_WIN : GameStatus.DRAW),
          winner: p.winner, reason: p.reason, detail: p.detail
        };
        this.events.onGameOver(result);
        break;
      }
      case LanMessageType.SYNC: {
        const p: SyncPayload = JSON.parse(msg.payload) as SyncPayload;
        this.applyStateJson(p.stateJson);
        this.events.onStateUpdated(this.state as BaseGameState, -1);
        break;
      }
      case LanMessageType.CHAT: {
        const p: ChatPayload = JSON.parse(msg.payload) as ChatPayload;
        this.events.onNotice(`聊天：${p.text}`);
        break;
      }
      case LanMessageType.PONG:
        break;
      default:
        break;
    }
  }

  private setupRules(): void {
    try {
      RuleRegistry.init();
      this.rules = RuleRegistry.get(this.gameType);
    } catch (e) {
      this.rules = null;
    }
  }

  private applyStateJson(json: string): void {
    const parsed: BaseGameState = JSON.parse(json) as BaseGameState;
    this.state = parsed;
  }

  getState(): BaseGameState | null {
    return this.state;
  }

  getMySeat(): number {
    return this.mySeat;
  }

  /** 本地合法点提示（仅展示，权威以主机为准） */
  generateMoves(from: number): number[] {
    if (this.rules === null || this.state === null) {
      return [];
    }
    if (this.state.sideToMove !== this.mySeat) {
      return [];
    }
    try {
      return this.rules.generateMoves(this.state, from).map((m: GameMove): number => m.to);
    } catch (e) {
      return [];
    }
  }

  close(): void {
    this.transport.close();
  }
}

// ================= 进程内内存传输（单测） =================

export class MemoryTransport implements ILanTransport {
  private peer: MemoryTransport | null = null;
  private listener: ((fromSeat: number, message: LanMessage) => void) | null = null;
  private isServer: boolean = false;

  /** 建立"连接"：把两者互指 */
  static pair(): [MemoryTransport, MemoryTransport] {
    const a: MemoryTransport = new MemoryTransport();
    const b: MemoryTransport = new MemoryTransport();
    a.peer = b;
    b.peer = a;
    a.isServer = true;
    return [a, b];
  }

  async startHost(_port: number): Promise<void> {
    this.isServer = true;
  }

  async join(_address: string, _port: number): Promise<void> {
    this.isServer = false;
  }

  send(_seat: number, message: LanMessage): void {
    // 双人：唯一对端收到，fromSeat = message.seat（发送者座位）
    if (this.peer !== null && this.peer.listener !== null) {
      this.peer.listener(message.seat, message);
    }
  }

  broadcast(message: LanMessage): void {
    this.send(0, message);
  }

  onMessage(listener: (fromSeat: number, message: LanMessage) => void): void {
    this.listener = listener;
  }

  close(): void {
    this.peer = null;
  }
}

