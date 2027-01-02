// [API 23+] 对局会话 ViewModel：一局对局的完整状态与交互编排
// 位置：entry/src/main/ets/viewmodel/GameSessionVM.ets
// 职责：持有规则实例/拓扑/状态栈，处理选子、落子、撤销、认输；
// 不持有任何 UI 引用，可被任意组件 @ObjectLink。

import { BaseGameState } from '../core/model/GameState';
import type { XiangqiState, ChessState } from '../core/model/GameState';
import { GameMove } from '../core/model/GameMove';
import { GameStatus, GameType, MoveFlag, winStatusOf } from '../core/model/GameTypes';
import type { GameConfig, GameResult, MoveRecord } from '../core/model/GameTypes';
import type { GameRecord, MoveSnapshot } from '../core/model/GameRecord';
import { RECORD_SCHEMA_VERSION } from '../core/model/GameRecord';
import { MoveRecorder } from '../core/record/MoveRecorder';
import { UndoManager } from '../core/record/UndoManager';
import { ReplayEngine } from '../core/replay/ReplayEngine';
import { GameRules } from '../core/rules/IGameRules';
import { RuleRegistry } from '../core/rules/RuleRegistry';
import { IBoardTopology } from '../core/topology/IBoardTopology';
import { LanTcpTransport, LanDiscovery, LAN_TCP_PORT } from '../data/LanTransport';
import { LanMatchHost, LanMatchClient, LanMatchEvents } from '../core/net/LanMatch';
import { connection } from '@kit.NetworkKit';

@Observed
export class GameSessionVM {
  // ---- 对局核心 ----
  public gameType: string = '';
  public displayName: string = '';
  public state: BaseGameState | null = null;
  public topology: IBoardTopology | null = null;
  public moves: MoveRecord[] = [];
  public stateStack: BaseGameState[] = [];
  public config: GameConfig | null = null;

  // ---- 交互态 ----
  public selectedNode: number = -1;
  public legalTargets: number[] = [];
  public lastMoveNode: number = -1;
  public statusText: string = '';
  public resultText: string = '';

  // ---- 撤销配额 ----
  public undoLimit: number = 10;   // -1 = 无限
  public undoUsed: number = 0;

  // ---- 存档标识（RecordRepo 持久化用）----
  public recordId: string = '';
  public startedAt: number = 0;
  /** 对局变更后的自动保存钩子（页面注入，避免 VM 直接依赖存储层） */
  public autoSaveHook: ((vm: GameSessionVM) => void) | null = null;

  // ---- 落子记录 / 撤销配额 / 复盘委托给 core 纯逻辑工具类 ----
  private recorder: MoveRecorder | null = null;
  private undoManager: UndoManager | null = null;
  private replayEngine: ReplayEngine | null = null;

  // ---- 落子确认（C3：两段式） ----
  public moveConfirmEnabled: boolean = false;
  public pendingFrom: number = -1;
  public pendingTo: number = -1;

  // ---- 复盘模式（D7：只读游标，不消耗撤销、不改棋谱） ----
  public replayActive: boolean = false;
  public replayCursor: number = 0;
  public replayAutoPlay: boolean = false;
  /** 复盘游标对应的全量状态序列 */
  private replayStates: BaseGameState[] = [];

  // ---- 视口（大棋盘平移缩放，小地图联动） ----
  /** 视口左上角在内容中的归一化偏移（0 ~ 1 - 1/scale） */
  public viewOffsetX: number = 0;
  public viewOffsetY: number = 0;
  /** 1 = 全览，最大 4 */
  public viewScale: number = 1;
  /** 小地图开关 */
  public minimapVisible: boolean = true;
  /** 全屏模式 */
  public isFullscreen: boolean = false;
  /** 棋盘主题：wood / dark / light */
  public boardTheme: string = 'wood';

  // ---- 局域网联机（M8：local 本地双人 / host 主机 / client 客机） ----
  /** 本机角色 */
  public remoteRole: string = 'local';
  /** 联机通道已建立 */
  public remoteConnected: boolean = false;
  /** 联机提示（对方走子/悔棋/拒绝原因等） */
  public remoteNotices: string[] = [];
  /** 本机联机昵称（开房/加入时传入，供主机邀请二维码展示） */
  public remoteNickname: string = '';
  /** 联机本地固定端口（与 LanTransport 集中定义保持一致） */
  static readonly LAN_PORT: number = LAN_TCP_PORT;
  private hostSession: LanMatchHost | null = null;
  private clientSession: LanMatchClient | null = null;
  private discovery: LanDiscovery | null = null;

  /** 是否有远端对手（联机中） */
  isRemote(): boolean {
    return this.remoteRole === 'host' || this.remoteRole === 'client';
  }

  /** 作为主机开房（本机为 seat 0/先手） */
  async startRemoteHost(config: GameConfig, undoLimit: number,
    nickname: string): Promise<void> {
    this.startNewGame(config, undoLimit);
    this.remoteNickname = nickname;
    try {
      const transport: LanTcpTransport = new LanTcpTransport();
      await transport.startHost(GameSessionVM.LAN_PORT);
      const events: LanMatchEvents = {
        onStateUpdated: (s: BaseGameState, lastTo: number): void => this.syncRemoteState(s, lastTo),
        onStatus: (t: string): void => this.pushNotice(t),
        onNotice: (t: string): void => this.pushNotice(t),
        onGameOver: (r: GameResult): void => {
          this.resultText = r.detail;
          this.refreshStatusText();
        }
      };
      this.hostSession = new LanMatchHost(config, transport, events, nickname);
      // UDP 广播房间信息，供同 Wi-Fi 客机在大厅自动发现（无需输 IP）
      const ip: string = await GameSessionVM.getLocalIp();
      this.discovery = new LanDiscovery();
      await this.discovery.startHostAdvertising({
        roomName: `${nickname}的房间`,
        hostAddress: ip,
        port: GameSessionVM.LAN_PORT,
        gameType: config.gameType,
        playerCount: 2,
        maxPlayers: 2
      });
      this.remoteRole = 'host';
      this.remoteConnected = true;
      this.pushNotice('已开房，等待客机加入…');
    } catch (e) {
      this.remoteRole = 'local';
      this.remoteConnected = false;
      this.pushNotice('开房失败：' + (e as Error).message);
    }
  }

  /** 作为客机加入主机的房 */
  async joinRemote(address: string, config: GameConfig, undoLimit: number,
    nickname: string): Promise<void> {
    this.startNewGame(config, undoLimit);
    this.remoteNickname = nickname;
    try {
      const transport: LanTcpTransport = new LanTcpTransport();
      await transport.join(address, GameSessionVM.LAN_PORT);
      const events: LanMatchEvents = {
        onStateUpdated: (s: BaseGameState, lastTo: number): void => this.syncRemoteState(s, lastTo),
        onStatus: (t: string): void => this.pushNotice(t),
        onNotice: (t: string): void => this.pushNotice(t),
        onGameOver: (r: GameResult): void => {
          this.resultText = r.detail;
          this.refreshStatusText();
        }
      };
      this.clientSession = new LanMatchClient(transport, events, nickname);
      this.remoteRole = 'client';
      this.remoteConnected = true;
      await this.clientSession.join(address, GameSessionVM.LAN_PORT, config.gameType);
    } catch (e) {
      this.remoteRole = 'local';
      this.remoteConnected = false;
      this.pushNotice('加入失败：' + (e as Error).message);
    }
  }

  /** 客机主动认输 */
  remoteResign(): void {
    if (this.clientSession !== null) {
      this.clientSession.resign();
    } else if (this.hostSession !== null) {
      this.resign(0);
    }
  }

  /** 关闭联机会话：停 UDP 广播 + 断 TCP（退出对局页时调用） */
  closeRemote(): void {
    if (!this.isRemote()) {
      return;
    }
    if (this.discovery !== null) {
      this.discovery.stopHostAdvertising();
      this.discovery = null;
    }
    if (this.hostSession !== null) {
      this.hostSession.close();
      this.hostSession = null;
    }
    if (this.clientSession !== null) {
      this.clientSession.close();
      this.clientSession = null;
    }
    this.remoteConnected = false;
  }

  /** 获取本机局域网 IPv4（用于房间广播；失败返回 0.0.0.0） */
  static async getLocalIp(): Promise<string> {
    try {
      const net: connection.NetHandle = await connection.getDefaultNet();
      const prop: connection.ConnectionProperties = await connection.getConnectionProperties(net);
      // 文档提示 linkAddresses 可能为空，需空值保护
      const addrs: Array<connection.LinkAddress> = prop.linkAddresses;
      if (addrs !== undefined && addrs !== null) {
        for (let i: number = 0; i < addrs.length; i++) {
          const addr: string = addrs[i].address.address;
          // 取第一个 IPv4 地址
          if (addr !== undefined && addr.length > 0 && addr.indexOf(':') < 0) {
            const slash: number = addr.indexOf('/');
            return slash >= 0 ? addr.slice(0, slash) : addr;
          }
        }
      }
    } catch (e) {
      // 无网络等异常，走回退
    }
    return '0.0.0.0';
  }

  private pushNotice(text: string): void {
    this.remoteNotices.push(text);
  }

  /** 远端权威状态回写到本机画板 */
  private syncRemoteState(state: BaseGameState, lastTo: number): void {
    this.state = state;
    this.lastMoveNode = lastTo;
    this.selectedNode = -1;
    this.legalTargets = [];
    const result: GameResult | null = this.rules !== null ? this.rules.getResult(state) : null;
    if (result !== null) {
      this.resultText = result.detail;
    }
    this.refreshStatusText();
  }

  /** 联机模式下的走法提交（host 本地落子 / client 转发） */
  private submitRemoteMove(move: GameMove): boolean {
    if (this.hostSession !== null) {
      return this.hostSession.localMove(move);
    }
    if (this.clientSession !== null) {
      this.clientSession.sendMove(move);
      return true;
    }
    return false;
  }
  /** K7：视口记忆（gameType -> "scale,offX,offY"） */
  private viewportMemory: Map<string, string> = new Map();

  static readonly MIN_SCALE: number = 1;
  static readonly MAX_SCALE: number = 4;

  private rules: GameRules<BaseGameState> | null = null;
  private lastMoveTime: number = 0;

  public startNewGame(config: GameConfig, undoLimit: number): void {
    RuleRegistry.init();
    this.rules = RuleRegistry.get(config.gameType);
    this.config = config;
    this.undoLimit = undoLimit;
    this.undoUsed = 0;
    this.pendingFrom = -1;
    this.pendingTo = -1;
    this.replayActive = false;
    this.replayAutoPlay = false;
    this.replayEngine = null;
    this.replayStates = [];
    this.replayCursor = 0;
    this.topology = this.rules.createTopology(config);
    this.state = this.rules.createInitialState(config);
    this.stateStack = [];
    this.moves = [];
    const now: number = Date.now();
    this.recorder = new MoveRecorder(now);
    this.recorder.bindRecords(this.moves);
    this.undoManager = new UndoManager(undoLimit);
    this.undoManager.bindUndoStack(this.moves);
    this.selectedNode = -1;
    this.legalTargets = [];
    this.lastMoveNode = -1;
    this.resultText = '';
    this.lastMoveTime = now;
    this.startedAt = now;
    this.recordId = '';
    this.gameType = config.gameType;
    this.displayName = this.rules.displayName;
    this.restoreViewport(); // K7：恢复上次视口
    this.refreshStatusText();
  }

  /** 棋盘点击入口：node = 命中的节点 ID */
  public onTapNode(node: number): void {
    if (this.state === null || this.rules === null) {
      return;
    }
    if (this.replayActive) {
      return; // 复盘只读，不允许落子
    }
    if (this.state.status !== GameStatus.PLAYING) {
      return;
    }
    // 落子确认：pending 已设且再次点击同一目标 → 确认执行
    if (this.moveConfirmEnabled && this.pendingTo === node && this.pendingFrom >= 0) {
      const from: number = this.pendingFrom;
      this.clearPending();
      this.tryMove(from, node);
      return;
    }
    if (this.moveConfirmEnabled && this.pendingTo === node && this.pendingFrom < 0) {
      this.clearPending();
      this.tryPlace(node);
      return;
    }
    this.clearPending();
    // 放置类棋种（五子棋/围棋）
    if (this.isPlacementGame()) {
      if (this.moveConfirmEnabled && this.isLegalPlacement(node)) {
        this.pendingFrom = -1;
        this.pendingTo = node; // 第一次点：等待确认
        return;
      }
      this.tryPlace(node);
      return;
    }
    // 移动类棋种（象棋/国象/跳棋）：选中 -> 高亮 -> 落子
    if (this.selectedNode >= 0 && this.legalTargets.indexOf(node) >= 0) {
      if (this.moveConfirmEnabled) {
        this.pendingFrom = this.selectedNode;
        this.pendingTo = node; // 第一次点：等待确认
        return;
      }
      this.tryMove(this.selectedNode, node);
      return;
    }
    const piece: number = this.state.board[node];
    if (piece >= 0 && this.isOwnPiece(piece)) {
      this.selectedNode = node;
      // generateMoves 为伪合法走法（含送将/将帅照面），需 isLegal 过滤后再作为可落点提示
      const candidates: GameMove[] = this.rules.generateMoves(this.state, node);
      const legal: number[] = [];
      for (let i: number = 0; i < candidates.length; i++) {
        if (this.rules.isLegal(this.state, candidates[i])) {
          legal.push(candidates[i].to);
        }
      }
      console.info(`WYF_DEBUG: tap node=${node} piece=${piece} side=${this.state.sideToMove}`
        + ` inCheck=${this.currentlyInCheck()} cand=${candidates.length} legal=${legal.length}`);
      this.legalTargets = legal;
    } else {
      this.selectedNode = -1;
      this.legalTargets = [];
    }
  }

  private clearPending(): void {
    this.pendingFrom = -1;
    this.pendingTo = -1;
  }

  /** UI 侧取消待确认落子 */
  public clearPendingPublic(): void {
    this.clearPending();
  }

  private isLegalPlacement(node: number): boolean {
    if (this.rules === null || this.state === null) {
      return false;
    }
    const move: GameMove = {
      from: -1, to: node, path: [], captured: [], promotion: 0, flags: MoveFlag.NONE
    };
    return this.rules.isLegal(this.state, move);
  }

  // ---- 复盘模式（只读游标） ----

  /** 进入复盘：由 ReplayEngine 重放缓存全部中间状态，游标停在末尾 */
  public enterReplay(): void {
    if (this.moves.length === 0 || this.state === null || this.config === null || this.isRemote()) {
      return;
    }
    const snapshot: GameRecord = this.buildReplayRecord();
    const engine: ReplayEngine = new ReplayEngine(snapshot);
    if (engine.isValid()) {
      this.replayEngine = engine;
      this.replayStates = engine.getStates();
      const lastIdx: number = this.replayStates.length - 1;
      // 手动认输等终局无法由 applyMove 复现，补齐末态状态枚举
      if (lastIdx >= 0 && this.replayStates[lastIdx].status !== this.state.status) {
        const base: BaseGameState = this.replayStates[lastIdx];
        const terminal: BaseGameState = {
          gameType: base.gameType, board: base.board.slice(), sideToMove: base.sideToMove,
          halfMoveClock: base.halfMoveClock, fullMoveNumber: base.fullMoveNumber,
          status: this.state.status, positionHistory: base.positionHistory.slice()
        };
        this.replayStates = this.replayStates.slice();
        this.replayStates[lastIdx] = terminal;
      }
      engine.last();
    } else {
      this.replayEngine = null;
      this.replayStates = this.stateStack.concat([this.state]);
    }
    this.replayActive = true;
    this.replayCursor = this.replayStates.length - 1;
    this.replayAutoPlay = false;
    this.clearPending();
    this.selectedNode = -1;
    this.legalTargets = [];
  }

  /** 构造供 ReplayEngine 重放的当前棋谱快照 */
  private buildReplayRecord(): GameRecord {
    const snaps: MoveSnapshot[] = [];
    for (let i: number = 0; i < this.moves.length; i++) {
      const m: MoveRecord = this.moves[i];
      const snap: MoveSnapshot = {
        index: m.index, side: m.side, from: m.from, to: m.to, path: m.path,
        captured: m.captured, promotion: m.promotion, flags: m.flags,
        notation: m.notation, timestamp: m.timestamp, elapsedMs: m.elapsedMs
      };
      snaps.push(snap);
    }
    const now: number = Date.now();
    const record: GameRecord = {
      id: this.recordId,
      schemaVersion: RECORD_SCHEMA_VERSION,
      title: this.displayName,
      config: this.config as GameConfig,
      moves: snaps,
      result: null,
      status: this.state !== null ? this.state.status : GameStatus.PLAYING,
      createdAt: this.startedAt > 0 ? this.startedAt : now,
      updatedAt: now,
      totalElapsedMs: 0,
      undoLimit: this.undoLimit,
      undoUsed: this.undoUsed,
      snapshot: ''
    };
    return record;
  }

  public exitReplay(): void {
    this.replayActive = false;
    this.replayAutoPlay = false;
    this.replayEngine = null;
    this.replayStates = [];
    this.refreshStatusText();
  }

  public replayFirst(): void {
    if (this.replayActive && this.replayEngine !== null) {
      this.replayEngine.first();
      this.replayCursor = this.replayEngine.getCursor();
    }
  }

  public replayLast(): void {
    if (this.replayActive && this.replayEngine !== null) {
      this.replayEngine.last();
      this.replayCursor = this.replayEngine.getCursor();
    }
  }

  public replayPrev(): boolean {
    if (!this.replayActive || this.replayEngine === null) {
      return false;
    }
    const ok: boolean = this.replayEngine.prev();
    this.replayCursor = this.replayEngine.getCursor();
    return ok;
  }

  public replayNext(): boolean {
    if (!this.replayActive || this.replayEngine === null) {
      this.replayAutoPlay = false;
      return false;
    }
    const ok: boolean = this.replayEngine.next();
    this.replayCursor = this.replayEngine.getCursor();
    if (!ok) {
      this.replayAutoPlay = false;
    }
    return ok;
  }

  public replaySeek(index: number): void {
    if (!this.replayActive || this.replayEngine === null) {
      return;
    }
    this.replayEngine.seek(index);
    this.replayCursor = this.replayEngine.getCursor();
  }

  public getReplayTotal(): number {
    return this.replayEngine !== null ? this.replayEngine.getTotal()
      : (this.replayStates.length > 0 ? this.replayStates.length - 1 : 0);
  }

  /** 渲染层统一取显示状态：复盘时返回游标局面，否则当前局面 */
  public getDisplayState(): BaseGameState | null {
    if (!this.replayActive) {
      return this.state;
    }
    if (this.replayCursor >= 0 && this.replayCursor < this.replayStates.length) {
      return this.replayStates[this.replayCursor];
    }
    return this.state;
  }

  /** 渲染层统一取最近一步标记：复盘时按游标取 */
  public getDisplayLastMove(): number {
    if (!this.replayActive) {
      return this.lastMoveNode;
    }
    if (this.replayEngine !== null) {
      return this.replayEngine.getLastMoveNode();
    }
    if (this.replayCursor <= 0) {
      return -1;
    }
    const rec: MoveRecord | undefined = this.moves[this.replayCursor - 1];
    return rec === undefined ? -1 : rec.to;
  }

  /** 围棋弃一手（pass） */
  public passTurn(): void {
    if (this.rules === null || this.state === null) {
      return;
    }
    const move: GameMove = {
      from: -1, to: -1, path: [], captured: [], promotion: 0, flags: MoveFlag.PASS
    };
    if (!this.rules.isLegal(this.state, move)) {
      return;
    }
    this.commitMove(move);
  }

  public canUndo(): boolean {
    if (this.isRemote() || this.undoManager === null) {
      return false; // 联机撤销由主机悔棋流程处理
    }
    return this.state !== null && this.moves.length > 0 && this.undoManager.canUndo();
  }

  public undo(): boolean {
    if (!this.canUndo() || this.state === null || this.undoManager === null || this.recorder === null) {
      return false;
    }
    // 四栈一致性：stateStack 与 moves 长度应严格同步，先校验再 pop，避免半途失败造成两栈错位
    if (this.stateStack.length !== this.moves.length) {
      return false;
    }
    // UndoManager 共享 vm.moves 数组：内部完成 pop + 重做栈入栈 + 配额扣减
    const undone: MoveRecord | null = this.undoManager.undo();
    if (undone === null) {
      return false;
    }
    const prevState: BaseGameState | undefined = this.stateStack.pop();
    if (prevState === undefined) {
      return false;
    }
    this.recorder.syncTimer();
    this.lastMoveTime = this.recorder.getLastMoveWall();
    if (this.undoLimit < 0) {
      this.undoUsed++;
    } else {
      this.undoUsed = Math.max(0, this.undoLimit - this.undoManager.getRemaining());
    }
    this.state = prevState;
    this.selectedNode = -1;
    this.legalTargets = [];
    const lastIdx: number = this.moves.length - 1;
    this.lastMoveNode = lastIdx >= 0 ? this.moves[lastIdx].to : -1;
    this.refreshStatusText();
    this.notifyAutosave();
    return true;
  }

  /** 重做：重新执行最近被撤销的走法（不返还撤销配额） */
  public canRedo(): boolean {
    return !this.replayActive && !this.isRemote() && this.undoManager !== null
      && this.undoManager.canRedo() && this.state !== null
      && this.state.status === GameStatus.PLAYING;
  }

  public redo(): boolean {
    if (!this.canRedo() || this.undoManager === null || this.recorder === null) {
      return false;
    }
    const restored: MoveRecord | null = this.undoManager.redo();
    if (restored === null) {
      return false;
    }
    const move: GameMove = {
      from: restored.from, to: restored.to, path: restored.path,
      captured: restored.captured, promotion: restored.promotion, flags: restored.flags
    };
    this.commitMove(move, restored);
    return true;
  }

  public resign(side: number): void {
    if (this.state === null || this.state.status !== GameStatus.PLAYING) {
      return;
    }
    const winner: number = 1 - side;
    const gameType: GameType = this.config !== null ? this.config.gameType : GameType.GOMOKU;
    this.state.status = winStatusOf(gameType, winner);
    this.resultText = `${this.sideName(side)}认输，${this.sideName(winner)}获胜`;
    this.refreshStatusText();
    this.notifyAutosave();
  }

  /** 方名称 */
  private sideName(side: number): string {
    if (this.gameType === GameType.XIANGQI) {
      return side === 0 ? '红方' : '黑方';
    }
    if (this.gameType === GameType.CHESS) {
      return side === 0 ? '白方' : '黑方';
    }
    if (this.gameType === GameType.GOMOKU) {
      return side === 0 ? '黑方' : '白方';
    }
    if (this.gameType === GameType.GO) {
      return side === 0 ? '黑方' : '白方';
    }
    if (this.gameType === GameType.CHINESE_CHECKERS) {
      return `玩家 ${side + 1}`;
    }
    return side === 0 ? '先手方' : '后手方';
  }

  public getRemainingUndo(): number {
    if (this.undoLimit < 0) {
      return -1;
    }
    const remain: number = this.undoLimit - this.undoUsed;
    return remain > 0 ? remain : 0;
  }

  // ---- 视口控制 ----

  /** K7：保存当前视口（按棋种） */
  public rememberViewport(): void {
    if (this.gameType.length > 0) {
      this.viewportMemory.set(this.gameType,
        `${this.viewScale},${this.viewOffsetX},${this.viewOffsetY}`);
    }
  }

  /** K7：恢复该棋种上次视口 */
  public restoreViewport(): void {
    const saved: string | undefined = this.viewportMemory.get(this.gameType);
    if (saved === undefined) {
      return;
    }
    const parts: string[] = saved.split(',');
    if (parts.length === 3) {
      this.setViewport(Number(parts[1]), Number(parts[2]), Number(parts[0]));
    }
  }

  /** 设置视口（自动钳制 scale 与偏移边界） */
  public setViewport(offsetX: number, offsetY: number, scale: number): void {
    let s: number = scale;
    if (s < GameSessionVM.MIN_SCALE) {
      s = GameSessionVM.MIN_SCALE;
    }
    if (s > GameSessionVM.MAX_SCALE) {
      s = GameSessionVM.MAX_SCALE;
    }
    this.viewScale = s;
    const maxOff: number = 1 - 1 / s;
    this.viewOffsetX = offsetX < 0 ? 0 : (offsetX > maxOff ? maxOff : offsetX);
    this.viewOffsetY = offsetY < 0 ? 0 : (offsetY > maxOff ? maxOff : offsetY);
    this.rememberViewport();
  }

  /** 以某个归一化内容点为中心缩放（双击/小地图定位用） */
  public centerViewportOn(worldX: number, worldY: number): void {
    const span: number = 1 / this.viewScale;
    this.setViewport(worldX - span / 2, worldY - span / 2, this.viewScale);
  }

  public resetViewport(): void {
    this.viewScale = 1;
    this.viewOffsetX = 0;
    this.viewOffsetY = 0;
    this.rememberViewport();
  }

  public toggleMinimap(): void {
    this.minimapVisible = !this.minimapVisible;
  }

  public toggleFullscreen(): void {
    this.isFullscreen = !this.isFullscreen;
  }

  /** 当前视口是否处于缩放态（用于判定拖动是否平移棋盘） */
  public isZoomed(): boolean {
    return this.viewScale > 1.001;
  }

  // ---- 私有方法 ----

  /** 通知页面层做自动保存（未注入钩子时为空操作） */
  private notifyAutosave(): void {
    if (this.autoSaveHook !== null) {
      this.autoSaveHook(this);
    }
  }

  /** 从存档恢复整局：重放走法重建状态栈，保留原始记谱与用时 */
  public loadFromRecord(record: GameRecord): boolean {
    RuleRegistry.init();
    const rules: GameRules<BaseGameState> = RuleRegistry.get(record.config.gameType);
    this.rules = rules;
    this.config = record.config;
    this.undoLimit = record.undoLimit;
    this.undoUsed = record.undoUsed;
    this.pendingFrom = -1;
    this.pendingTo = -1;
    this.replayActive = false;
    this.replayAutoPlay = false;
    this.replayEngine = null;
    this.replayStates = [];
    this.replayCursor = 0;
    this.topology = rules.createTopology(record.config);
    let st: BaseGameState = rules.createInitialState(record.config);
    this.stateStack = [];
    this.moves = [];
    const startedAt: number = record.createdAt > 0 ? record.createdAt : Date.now();
    this.recorder = new MoveRecorder(startedAt);
    this.recorder.bindRecords(this.moves);
    this.undoManager = new UndoManager(record.undoLimit);
    this.undoManager.resetRemaining(record.undoLimit, record.undoUsed);
    this.undoManager.bindUndoStack(this.moves);
    for (let i: number = 0; i < record.moves.length; i++) {
      const snap: MoveSnapshot = record.moves[i];
      const move: GameMove = {
        from: snap.from, to: snap.to, path: snap.path, captured: snap.captured,
        promotion: snap.promotion, flags: snap.flags
      };
      const prev: BaseGameState = st;
      try {
        st = rules.applyMove(st, move);
      } catch (e) {
        // 坏档防御：非法步中断回放，保留已重放部分，避免打开存档闪退
        break;
      }
      this.stateStack.push(prev);
      const rec: MoveRecord = {
        index: snap.index, side: snap.side, from: snap.from, to: snap.to,
        path: snap.path, captured: snap.captured, promotion: snap.promotion,
        flags: snap.flags, notation: snap.notation, timestamp: snap.timestamp,
        elapsedMs: snap.elapsedMs
      };
      this.recorder.pushExisting(rec);
    }
    // 认输等终局由存档状态补齐（applyMove 无法复现手动认输）
    if (record.status !== GameStatus.PLAYING && st.status === GameStatus.PLAYING) {
      st.status = record.status;
    }
    this.state = st;
    this.recordId = record.id;
    this.startedAt = record.createdAt;
    const n: number = this.moves.length;
    this.lastMoveNode = n > 0 ? this.moves[n - 1].to : -1;
    this.lastMoveTime = this.recorder.getLastMoveWall();
    this.selectedNode = -1;
    this.legalTargets = [];
    this.resultText = record.result !== null ? record.result.detail : '';
    this.gameType = record.config.gameType;
    this.displayName = rules.displayName;
    this.restoreViewport();
    this.refreshStatusText();
    console.info(`WYF_DEBUG: loadFromRecord id=${record.id} type=${record.config.gameType}`
      + ` moves=${record.moves.length} status=${this.state.status} inCheck=${this.currentlyInCheck()}`);
    return true;
  }

  private isPlacementGame(): boolean {
    return this.gameType === GameType.GOMOKU || this.gameType === GameType.GO;
  }

  /** 棋子是否属于当前走子方（按规则层提供的编码解析） */
  private isOwnPiece(piece: number): boolean {
    if (this.state === null || this.rules === null) {
      return false;
    }
    return this.rules.getPieceSide(piece) === this.state.sideToMove;
  }

  private tryPlace(node: number): void {
    if (this.rules === null || this.state === null) {
      return;
    }
    const move: GameMove = {
      from: -1,
      to: node,
      path: [],
      captured: [],
      promotion: 0,
      flags: MoveFlag.NONE
    };
    if (!this.rules.isLegal(this.state, move)) {
      return;
    }
    this.commitMove(move);
  }

  private tryMove(from: number, to: number): void {
    if (this.rules === null || this.state === null) {
      return;
    }
    const candidates: GameMove[] = this.rules.generateMoves(this.state, from);
    for (let i: number = 0; i < candidates.length; i++) {
      if (candidates[i].to === to) {
        // 伪合法走法（送将/将帅照面等）拒绝执行，避免 applyMove 抛异常闪退
        if (!this.rules.isLegal(this.state, candidates[i])) {
          console.info(`WYF_DEBUG: reject ${from}->${to} inCheck=${this.currentlyInCheck()}`);
          return;
        }
        this.commitMove(candidates[i]);
        return;
      }
    }
  }

  private commitMove(move: GameMove, restoredRecord?: MoveRecord): void {
    if (this.rules === null || this.state === null || this.recorder === null || this.undoManager === null) {
      return;
    }
    // 联机：走法提交到会话（host 校验/广播；client 转发）
    if (this.isRemote()) {
      this.submitRemoteMove(move);
      return;
    }
    if (restoredRecord === undefined) {
      this.undoManager.clearRedo(); // 新走法使重做分支失效
    }
    this.clearPending();
    const before: BaseGameState = this.state;
    const after: BaseGameState = this.rules.applyMove(before, move);
    this.stateStack.push(before);
    this.state = after;
    this.lastMoveNode = move.to;
    this.selectedNode = -1;
    this.legalTargets = [];

    const record: MoveRecord = restoredRecord !== undefined
      ? restoredRecord
      : this.recorder.append(before.sideToMove, move, this.rules.toNotation(before, move));
    this.lastMoveTime = this.recorder.getLastMoveWall();

    const result = this.rules.getResult(after);
    if (result !== null) {
      this.resultText = result.detail;
    }
    this.refreshStatusText();
    this.notifyAutosave();
  }

  private refreshStatusText(): void {
    if (this.state === null) {
      this.statusText = '';
      return;
    }
    if (this.state.status !== GameStatus.PLAYING) {
      this.statusText = this.resultText.length > 0
        ? `对局结束：${this.resultText}` : '对局结束';
      return;
    }
    const sideName: string = this.sideName(this.state.sideToMove);
    const checkSuffix: string = this.currentlyInCheck() ? ' · 将军！' : '';
    this.statusText = `第 ${this.moves.length + 1} 手 · ${sideName}执子${checkSuffix}`;
  }

  /** 当前走子方是否被将军（象棋/国象状态字段；其余棋种 false） */
  private currentlyInCheck(): boolean {
    if (this.state === null) {
      return false;
    }
    if (this.state.gameType === GameType.XIANGQI) {
      return (this.state as XiangqiState).inCheck;
    }
    if (this.state.gameType === GameType.CHESS) {
      return (this.state as ChessState).inCheck;
    }
    return false;
  }
}
