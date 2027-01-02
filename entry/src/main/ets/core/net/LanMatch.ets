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
import { GameStatus, GameType, MoveFlag, winStatusOf } from '../model/GameTypes';
import type { GameConfig, GameResult } from '../model/GameTypes';
import { ChessRules } from '../rules/chess/ChessRules';
import { GoRules, GO_BLACK, GO_WHITE } from '../rules/go/GoRules';
import type { BaseGameState, GoState } from '../model/GameState';
import type { GameMove } from '../model/GameMove';
import { LanMessageType, LanProtocol } from './LanProtocol';
import type {
  LanMessage, ILanTransport, SyncPayload, HelloPayload, MoveAckPayload, MovePayload,
  WelcomePayload, RejectPayload, UndoPayload, GameOverPayload, ChatPayload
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

/** 多人棋种（跳棋）状态中的完赛名次扩展 */
interface MultiPlayerState extends BaseGameState {
  finishedOrder: number[];
}

/** 显式类型断言 + 字段校验的 JSON 载荷解析；坏包返回 null，避免联机消息导致闪退 */
function parsePayload<T extends object>(raw: string, isValid: (p: T) => boolean): T | null {
  try {
    const parsed: T = JSON.parse(raw) as T;
    if (parsed === null || !isValid(parsed)) {
      return null;
    }
    return parsed;
  } catch (e) {
    return null;
  }
}

/** 权威状态 JSON 校验（board / status / positionHistory 必须具备） */
function parseStatePayload(json: string): BaseGameState | null {
  return parsePayload<BaseGameState>(json, (p: BaseGameState): boolean =>
    typeof p === 'object' && Array.isArray(p.board) && typeof p.status === 'string'
    && Array.isArray(p.positionHistory) && typeof p.sideToMove === 'number');
}

// ================= 主机 =================

export class LanMatchHost {
  readonly isHost: boolean = true;
  private config: GameConfig;
  private rules: GameRules<BaseGameState>;
  private state: BaseGameState;
  private stateStack: BaseGameState[] = [];
  private resignedSeats: number[] = [];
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

  /** 主机本地撤一步（回滚权威状态并清除终局标志） */
  localUndo(): boolean {
    return this.undoOneStep();
  }

  /**
   * 围棋数子确认（主机）：在权威状态上按主机确认的死子标记移除死子并写入标记，
   * 随后的终局 pass 会按该标记数子并广播（客户端只收终局结果，不新增协议字段）。
   * 注意：客机先二手 pass 时由规则层启发式自动预标（见 GoRules.suggestDeadGroups）。
   */
  applyDeadStoneRemoval(nodes: number[]): void {
    if (this.finished || this.config.gameType !== GameType.GO) {
      return;
    }
    if (this.state.status !== GameStatus.PLAYING) {
      return;
    }
    const s: GoState = this.state as GoState;
    const board: number[] = s.board.slice();
    const marks: number[] = [];
    for (let i: number = 0; i < nodes.length; i++) {
      const n: number = nodes[i];
      if (n >= 0 && n < board.length && (board[n] === GO_BLACK || board[n] === GO_WHITE)) {
        board[n] = -1;
        marks.push(n);
      }
    }
    const next: GoState = {
      gameType: s.gameType,
      board: board,
      sideToMove: s.sideToMove,
      halfMoveClock: s.halfMoveClock,
      fullMoveNumber: s.fullMoveNumber,
      status: s.status,
      positionHistory: s.positionHistory.slice(),
      positionHashes: s.positionHashes !== undefined ? s.positionHashes.slice() : [],
      koPoint: s.koPoint,
      consecutivePasses: s.consecutivePasses,
      capturedByBlack: s.capturedByBlack,
      capturedByWhite: s.capturedByWhite,
      komi: s.komi,
      boardSize: s.boardSize,
      deadNodes: marks
    };
    this.state = next;
  }

  private handleMessage(fromSeat: number, msg: LanMessage): void {
    switch (msg.type) {
      case LanMessageType.HELLO: {
        const p: HelloPayload | null = parsePayload<HelloPayload>(msg.payload,
          (v: HelloPayload): boolean => typeof v.nickname === 'string');
        if (p === null) {
          this.events.onNotice('收到无效的加入请求');
          return;
        }
        if (p.nickname.length > 0) {
          this.guestNickname = p.nickname;
        }
        const seat: number = this.allocateSeat();
        if (seat < 0) {
          const reject: RejectPayload = { reason: '房间已满' };
          this.sendTo(fromSeat, LanMessageType.JOIN_REJECT, JSON.stringify(reject));
          this.events.onNotice('房间已满，拒绝加入');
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
        const p: MovePayload | null = parsePayload<MovePayload>(msg.payload,
          (v: MovePayload): boolean => typeof v.from === 'number' && typeof v.to === 'number');
        if (p === null) {
          this.rejectMove(fromSeat, '走法格式无效');
          return;
        }
        const path: number[] = Array.isArray(p.path) ? p.path : [];
        const promotion: number = typeof p.promotion === 'number' ? p.promotion : 0;
        const flags: number = typeof p.flags === 'number' ? p.flags : 0;
        const captured: number[] = Array.isArray(p.captured) ? p.captured : [];
        // 吃过路兵的被吃兵位置由 from/to 唯一确定，不信任客机上报的 captured
        if (this.config.gameType === GameType.CHESS && (flags & MoveFlag.EN_PASSANT) !== 0) {
          captured.length = 0;
          const pawnNode: number = ChessRules.toNode(ChessRules.rowOf(p.from), ChessRules.colOf(p.to));
          if (pawnNode >= 0) {
            captured.push(pawnNode);
          }
        }
        const move: GameMove = {
          from: p.from, to: p.to, path: path, promotion: promotion,
          captured: captured, flags: flags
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
    // 双人：seat 1；多人（跳棋）按序递增；满员返回 -1
    const next: number = this.guestSeats.length + 1;
    if (next >= this.config.playerCount) {
      return -1;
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
    this.stateStack.push(this.state); // 保存走法前局面，供悔棋真正回滚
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
        stateJson: JSON.stringify(this.state),
        status: winStatusOf(this.config.gameType, result.winner)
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
    if (!this.undoOneStep()) {
      this.undoReject('没有可悔的棋');
      return;
    }
    this.undoCount++;
  }

  /** 真正回滚一步：恢复走法前局面、清除终局、广播权威 stateJson */
  private undoOneStep(): boolean {
    const prev: BaseGameState | undefined = this.stateStack.pop();
    if (prev === undefined) {
      return false;
    }
    this.state = prev;
    this.finished = false;
    const ack: UndoPayload = { stateJson: JSON.stringify(this.state) };
    this.broadcast(LanMessageType.UNDO_ACK, JSON.stringify(ack));
    this.events.onStateUpdated(this.state, -1);
    return true;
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
    this.resignedSeats.push(seat);
    let winner: number = 1 - seat;
    if (this.config.gameType === GameType.CHINESE_CHECKERS && this.config.playerCount > 2) {
      winner = this.checkersWinnerAfterResign();
    }
    const detail: string = `座位 ${seat} 认输`;
    const status: GameStatus = winStatusOf(this.config.gameType, winner);
    const over: GameOverPayload = {
      winner: winner, reason: 'resign', detail: detail,
      stateJson: JSON.stringify(this.state), status: status
    };
    this.broadcast(LanMessageType.GAME_OVER, JSON.stringify(over));
    const result: GameResult = {
      status: status, winner: winner, reason: 'resign', detail: detail
    };
    this.events.onGameOver(result);
  }

  /** 多人跳棋认输：先看已完赛名次，否则取最后未认输的座位 */
  private checkersWinnerAfterResign(): number {
    const multi: MultiPlayerState = this.state as MultiPlayerState;
    if (Array.isArray(multi.finishedOrder) && multi.finishedOrder.length > 0) {
      return multi.finishedOrder[0];
    }
    for (let s: number = 0; s < this.config.playerCount; s++) {
      if (!this.resignedSeats.includes(s)) {
        return s;
      }
    }
    return -1;
  }

  private sendSync(seat: number): void {
    const p: SyncPayload = {
      moveCount: this.stateStack.length,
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
        from: move.from, to: move.to, path: move.path,
        promotion: move.promotion, flags: move.flags, captured: move.captured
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
        const p: WelcomePayload | null = parsePayload<WelcomePayload>(msg.payload,
          (v: WelcomePayload): boolean => typeof v.seat === 'number'
            && typeof v.gameType === 'string' && typeof v.boardSize === 'number');
        if (p === null) {
          this.events.onNotice('加入响应格式无效');
          return;
        }
        this.mySeat = p.seat;
        this.gameType = p.gameType as GameType;
        this.boardSize = p.boardSize;
        this.setupRules();
        this.events.onStatus(`已加入对局，你是座位 ${p.seat}`);
        break;
      }
      case LanMessageType.MOVE_ACK: {
        const p: MoveAckPayload | null = parsePayload<MoveAckPayload>(msg.payload,
          (v: MoveAckPayload): boolean => v.move !== undefined && typeof v.move.to === 'number'
            && typeof v.stateJson === 'string');
        if (p === null || !this.applyStateJson(p.stateJson)) {
          return;
        }
        this.events.onStateUpdated(this.state as BaseGameState, p.move.to);
        break;
      }
      case LanMessageType.MOVE_REJECT: {
        const p: RejectPayload | null = parsePayload<RejectPayload>(msg.payload,
          (v: RejectPayload): boolean => typeof v.reason === 'string');
        if (p !== null) {
          this.events.onNotice(`走法被拒：${p.reason}`);
        }
        break;
      }
      case LanMessageType.JOIN_REJECT: {
        const p: RejectPayload | null = parsePayload<RejectPayload>(msg.payload,
          (v: RejectPayload): boolean => typeof v.reason === 'string');
        if (p !== null) {
          this.events.onNotice(`加入被拒：${p.reason}`);
        }
        break;
      }
      case LanMessageType.UNDO_ACK: {
        const p: UndoPayload | null = parsePayload<UndoPayload>(msg.payload,
          (v: UndoPayload): boolean => typeof v.stateJson === 'string');
        if (p !== null && p.stateJson.length > 0 && this.applyStateJson(p.stateJson)) {
          this.events.onStateUpdated(this.state as BaseGameState, -1);
        }
        this.events.onNotice('对方接受悔棋，请重走');
        break;
      }
      case LanMessageType.UNDO_REJECT: {
        const p: RejectPayload | null = parsePayload<RejectPayload>(msg.payload,
          (v: RejectPayload): boolean => typeof v.reason === 'string');
        if (p !== null) {
          this.events.onNotice(`悔棋被拒：${p.reason}`);
        }
        break;
      }
      case LanMessageType.GAME_OVER: {
        const p: GameOverPayload | null = parsePayload<GameOverPayload>(msg.payload,
          (v: GameOverPayload): boolean => typeof v.winner === 'number'
            && typeof v.reason === 'string' && typeof v.detail === 'string'
            && typeof v.stateJson === 'string');
        if (p === null || !this.applyStateJson(p.stateJson)) {
          return;
        }
        this.finished = true;
        const status: GameStatus = p.status !== undefined
          ? p.status : winStatusOf(this.gameType, p.winner);
        const result: GameResult = {
          status: status, winner: p.winner, reason: p.reason, detail: p.detail
        };
        this.events.onGameOver(result);
        break;
      }
      case LanMessageType.SYNC: {
        const p: SyncPayload | null = parsePayload<SyncPayload>(msg.payload,
          (v: SyncPayload): boolean => typeof v.stateJson === 'string');
        if (p !== null && this.applyStateJson(p.stateJson)) {
          this.events.onStateUpdated(this.state as BaseGameState, -1);
        }
        break;
      }
      case LanMessageType.CHAT: {
        const p: ChatPayload | null = parsePayload<ChatPayload>(msg.payload,
          (v: ChatPayload): boolean => typeof v.text === 'string');
        if (p !== null) {
          this.events.onNotice(`聊天：${p.text}`);
        }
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

  private applyStateJson(json: string): boolean {
    const parsed: BaseGameState | null = parseStatePayload(json);
    if (parsed === null) {
      this.events.onNotice('收到无效的权威状态');
      return false;
    }
    this.state = parsed;
    return true;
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

