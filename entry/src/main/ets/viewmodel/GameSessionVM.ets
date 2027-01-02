// [API 23+] 对局会话 ViewModel：一局对局的完整状态与交互编排
// 位置：entry/src/main/ets/viewmodel/GameSessionVM.ets
// 职责：持有规则实例/拓扑/状态栈，处理选子、落子、撤销、认输；
// 不持有任何 UI 引用，可被任意组件 @ObjectLink。

import { BaseGameState } from '../core/model/GameState';
import type { XiangqiState, ChessState, GoState } from '../core/model/GameState';
import { GameMove } from '../core/model/GameMove';
import { GameStatus, GameType, MoveFlag, winStatusOf } from '../core/model/GameTypes';
import type { GameConfig, GameResult, MoveRecord } from '../core/model/GameTypes';
import type { GameRecord, MoveSnapshot } from '../core/model/GameRecord';
import { RECORD_SCHEMA_VERSION, isValidAiSideValue, isValidAiDifficultyValue } from '../core/model/GameRecord';
import { AiDifficulty, aiProfileOf, parseAiDifficulty } from '../core/ai/AiTypes';
import type { AiDecision, AiSearchOptions } from '../core/ai/AiTypes';
import { chooseAiMove, listLegalMoves } from '../core/ai/AiEngine';
import { AiRunner } from '../data/AiRunner';
import { MoveRecorder } from '../core/record/MoveRecorder';
import { UndoManager } from '../core/record/UndoManager';
import { ReplayEngine } from '../core/replay/ReplayEngine';
import { GameRules } from '../core/rules/IGameRules';
import { RuleRegistry } from '../core/rules/RuleRegistry';
import { GoRules } from '../core/rules/go/GoRules';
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

  // ---- 围棋数子确认（终局死子处理：双 pass 后先标记死子再结算） ----
  /** 数子确认阶段进行中（仅围棋；期间棋盘点击 = 整组标记/取消死子） */
  public scoringActive: boolean = false;
  /** 当前标记的死子节点（整组连通块） */
  public deadNodes: number[] = [];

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

  // ---- 人机对战（本地 AI）----
  /** 是否人机模式 */
  public aiEnabled: boolean = false;
  /** AI 所执 side（0/1），人类为另一方 */
  public aiSide: number = 1;
  /** AI 难度档位 */
  public aiDifficulty: AiDifficulty = AiDifficulty.NORMAL;
  /** AI 正在思考（含拟人延迟与异步计算）*/
  public aiThinking: boolean = false;
  /** AI 令牌：每次开始思考/取消都递增，旧异步结果返回时据此丢弃 */
  private aiToken: number = 0;
  /** 看门狗：任务池异常时同步兜底，避免永远卡在思考中 */
  private aiWatchdog: number = -1;
  /** 拟人延迟定时器句柄 */
  private aiDelayTimer: number = -1;

  /** 是否人机模式（联机不参与） */
  public isAi(): boolean {
    return this.aiEnabled && !this.isRemote();
  }

  /** 人类所执 side */
  public humanSide(): number {
    return 1 - this.aiSide;
  }

  /** 当前是否轮到 AI 走子（可触发调度） */
  public isAiTurn(): boolean {
    if (!this.aiEnabled || this.isRemote() || this.replayActive || this.state === null) {
      return false;
    }
    if (this.scoringActive) {
      return false; // 数子确认阶段无走法，终局确认由人类完成
    }
    if (this.state.status !== GameStatus.PLAYING) {
      return false;
    }
    return this.state.sideToMove === this.aiSide;
  }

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
          // 主机/客机终局统一补齐 state.status，使对局页终局跃迁守卫与结算弹窗一致触发
          if (this.state !== null && this.state.status === GameStatus.PLAYING) {
            this.state.status = r.status;
          }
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
          // 客机收到 GAME_OVER 广播时权威状态可能只经 applyStateJson 更新，补齐 state.status 以触发结算弹窗
          if (this.state !== null && this.state.status === GameStatus.PLAYING) {
            this.state.status = r.status;
          }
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
    this.cancelAiPending();
    this.exitScoring(); // 退出页面/关闭联机时清理数子确认状态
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

  /** 远端权威状态回写到本机画板（@Watch 同步触发，先备齐走法前局面与 lastMoveNode，最后赋 state） */
  private syncRemoteState(state: BaseGameState, lastTo: number): void {
    const prev: BaseGameState | null = this.state;
    // 联机不维护 moves；stateStack 仅保留「走法前局面」供 BoardView.syncEffect 优先读取，
    // 使联机放置类动效不再依赖 @Watch 的字段赋值先后（UNDO_ACK/SYNC 同样安全）
    if (prev !== null && prev !== state) {
      this.stateStack = [prev];
    }
    this.lastMoveNode = lastTo;
    this.selectedNode = -1;
    this.legalTargets = [];
    const result: GameResult | null = this.rules !== null ? this.rules.getResult(state) : null;
    if (result !== null) {
      this.resultText = result.detail;
    }
    this.state = state;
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
    // 复位人机配置与挂起思考（startAiGame 随后重新写入 AI 配置）
    this.cancelAiPending();
    this.aiEnabled = false;
    this.aiSide = 1;
    this.aiDifficulty = AiDifficulty.NORMAL;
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
    this.scoringActive = false;
    this.deadNodes = [];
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

  /** 开始人机对局：aiSide = AI 所执 side（0 先手 / 1 后手），人类执另一方 */
  public startAiGame(config: GameConfig, undoLimit: number, aiSide: number,
    difficulty: AiDifficulty): void {
    this.startNewGame(config, undoLimit);
    this.aiEnabled = true;
    this.aiSide = aiSide === 0 ? 0 : 1;
    this.aiDifficulty = parseAiDifficulty(difficulty);
    this.aiThinking = false;
    this.refreshStatusText();
    // 若 AI 先手立即开始思考；人类先手则等待人类落子后由 commitMove 触发
    this.scheduleAiMoveIfNeeded();
  }

  /** 对局页「新局」：人机模式保留 AI 设置重新开局（AI 先手会自动开始思考） */
  public restartGame(): void {
    if (this.config === null) {
      return;
    }
    if (this.aiEnabled) {
      this.startAiGame(this.config, this.undoLimit, this.aiSide, this.aiDifficulty);
    } else {
      this.startNewGame(this.config, this.undoLimit);
    }
  }

  /**
   * 取消挂起中的 AI 思考：令牌递增使旧异步结果失效 + 清定时器。
   * 只取消不提交，不改变 aiEnabled / aiSide / aiDifficulty。
   */
  public cancelAiPending(): void {
    this.aiToken++;
    this.aiThinking = false;
    if (this.aiWatchdog >= 0) {
      clearTimeout(this.aiWatchdog);
      this.aiWatchdog = -1;
    }
    if (this.aiDelayTimer >= 0) {
      clearTimeout(this.aiDelayTimer);
      this.aiDelayTimer = -1;
    }
  }

  private clearAiWatchdog(): void {
    if (this.aiWatchdog >= 0) {
      clearTimeout(this.aiWatchdog);
      this.aiWatchdog = -1;
    }
  }

  /** 轮到 AI 且未在思考时调度：拟人延迟后异步计算，带令牌与看门狗 */
  public scheduleAiMoveIfNeeded(): void {
    if (!this.isAiTurn() || this.aiThinking) {
      return;
    }
    if (this.rules === null || this.state === null || this.config === null) {
      return;
    }
    this.aiThinking = true;
    const token: number = ++this.aiToken;
    const stateCopy: BaseGameState = this.cloneStateForAi(this.state);
    const cfg: GameConfig = this.config;
    const gameType: GameType = cfg.gameType;
    const difficulty: AiDifficulty = this.aiDifficulty;
    const profile = aiProfileOf(gameType, difficulty);
    const delayMs: number = profile.thinkDelayMs > 0 ? profile.thinkDelayMs : 0;
    const watchdogMs: number = profile.timeBudgetMs + 4500;
    this.clearAiWatchdog();
    if (this.aiDelayTimer >= 0) {
      clearTimeout(this.aiDelayTimer);
      this.aiDelayTimer = -1;
    }
    this.aiWatchdog = setTimeout(() => {
      this.onAiWatchdog(token, gameType, stateCopy, cfg, difficulty);
    }, watchdogMs);
    this.aiDelayTimer = setTimeout(() => {
      this.aiDelayTimer = -1;
      if (token !== this.aiToken) {
        return; // 延迟期间被取消
      }
      this.dispatchAiSearch(token, gameType, stateCopy, cfg, difficulty);
    }, delayMs);
    this.refreshStatusText();
  }

  private dispatchAiSearch(token: number, gameType: GameType, state: BaseGameState,
    cfg: GameConfig, difficulty: AiDifficulty): void {
    AiRunner.compute(gameType, state, cfg, difficulty).then((decision: AiDecision | null) => {
      this.onAiSearchDone(token, decision);
    }).catch(() => {
      this.onAiSearchDone(token, null);
    });
  }

  private onAiSearchDone(token: number, decision: AiDecision | null): void {
    if (token !== this.aiToken) {
      return; // 旧结果：已取消/被新思考取代，丢弃且不触碰当前 thinking 状态
    }
    if (!this.aiEnabled || this.isRemote() || this.replayActive || this.state === null
      || this.state.status !== GameStatus.PLAYING || this.state.sideToMove !== this.aiSide) {
      this.aiThinking = false;
      this.clearAiWatchdog();
      this.refreshStatusText();
      return;
    }
    this.applyAiDecision(token, decision);
  }

  /** 看门狗：任务池超时未回，作废旧令牌并同步快速兜底，避免永久卡在「AI 思考中」 */
  private onAiWatchdog(token: number, gameType: GameType, stateSnapshot: BaseGameState,
    cfg: GameConfig, difficulty: AiDifficulty): void {
    this.aiWatchdog = -1;
    if (token !== this.aiToken || !this.aiThinking) {
      return;
    }
    const cur: BaseGameState = this.state !== null ? this.state : stateSnapshot;
    const opts: AiSearchOptions = { timeBudgetMs: 60, maxDepth: 1, blunderRate: 0.5 };
    let decision: AiDecision | null = null;
    try {
      decision = chooseAiMove(gameType, cur, cfg, difficulty, opts);
    } catch (e) {
      decision = null;
    }
    const freshToken: number = ++this.aiToken;
    this.aiThinking = true;
    this.applyAiDecision(freshToken, decision);
  }

  /** 提交 AI 决策：校验合法后复用 commitMove 主链路；非法/为空走合法列表兜底或 pass/认输 */
  private applyAiDecision(token: number, decision: AiDecision | null): void {
    if (token !== this.aiToken) {
      return;
    }
    this.clearAiWatchdog();
    this.aiThinking = false;
    if (this.state === null || this.rules === null || this.config === null) {
      return;
    }
    if (!this.aiEnabled || this.isRemote() || this.replayActive) {
      this.refreshStatusText();
      return;
    }
    if (this.state.status !== GameStatus.PLAYING || this.state.sideToMove !== this.aiSide) {
      this.refreshStatusText();
      return;
    }
    const move: GameMove | null = decision !== null ? decision.move : null;
    if (move !== null && this.isLegalAiMove(move)) {
      this.commitMove(move);
      return;
    }
    const gameType: GameType = this.state.gameType;
    const legal: GameMove[] = listLegalMoves(gameType, this.state);
    if (legal.length > 0 && this.isLegalAiMove(legal[0])) {
      this.commitMove(legal[0]);
      return;
    }
    // 无可用着法：围棋走 pass（同 passTurn 形状），其余棋种判 AI 认输
    const passMove: GameMove = {
      from: -1, to: -1, path: [], captured: [], promotion: 0, flags: MoveFlag.PASS
    };
    if (gameType === GameType.GO && this.isLegalAiMove(passMove)) {
      this.commitMove(passMove);
      return;
    }
    this.resign(this.aiSide);
  }

  private isLegalAiMove(move: GameMove): boolean {
    if (this.rules === null || this.state === null) {
      return false;
    }
    try {
      return this.rules.isLegal(this.state, move);
    } catch (e) {
      return false;
    }
  }

  /** 跨线程传入纯数据副本（避免 @Observed 代理/方法无法序列化） */
  private cloneStateForAi(state: BaseGameState): BaseGameState {
    try {
      const pure: BaseGameState = JSON.parse(JSON.stringify(state)) as BaseGameState;
      if (pure === null || pure === undefined || typeof pure !== 'object' || !Array.isArray(pure.board)) {
        return state;
      }
      return pure;
    } catch (e) {
      return state;
    }
  }

  /** 棋盘点击入口：node = 命中的节点 ID */
  public onTapNode(node: number): void {
    if (this.state === null || this.rules === null) {
      return;
    }
    if (this.replayActive) {
      return; // 复盘只读，不允许落子
    }
    // 数子确认阶段：点棋子 = 整组标记/取消死子（不落子）
    if (this.scoringActive) {
      this.toggleDeadGroup(node);
      return;
    }
    if (this.state.status !== GameStatus.PLAYING) {
      return;
    }
    // 人机模式：AI 思考中或轮到 AI 时拒绝人工输入
    if (this.aiEnabled && (this.aiThinking || this.state.sideToMove === this.aiSide)) {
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
    this.cancelAiPending();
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
    if (this.aiEnabled) {
      this.scheduleAiMoveIfNeeded();
    }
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
    if (this.scoringActive) {
      return; // 数子确认阶段：先确认结算或撤销，不再接受弃一手
    }
    if (this.aiEnabled && (this.aiThinking || this.state.sideToMove === this.aiSide)) {
      return; // AI 回合/思考中禁止人工弃一手
    }
    const move: GameMove = {
      from: -1, to: -1, path: [], captured: [], promotion: 0, flags: MoveFlag.PASS
    };
    if (!this.rules.isLegal(this.state, move)) {
      return;
    }
    this.commitMove(move);
  }

  // ---- 围棋数子确认（终局死子处理；核心规则：GoRules.computeScoreWithDead / suggestDeadGroups） ----

  /** 进入数子确认阶段：双 pass 后调用；用启发式预标死子（人机/本地可手动整组调整） */
  public enterScoring(): void {
    if (this.rules === null || this.state === null || this.gameType !== GameType.GO) {
      return;
    }
    if (this.scoringActive || this.state.status !== GameStatus.PLAYING) {
      return;
    }
    const gs: GoState = this.state as GoState;
    if (gs.consecutivePasses < 1) {
      return; // 仅双 pass 终局流程
    }
    this.cancelAiPending();
    this.scoringActive = true;
    this.deadNodes = GoRules.suggestDeadGroups(gs);
    this.clearPending();
    this.selectedNode = -1;
    this.legalTargets = [];
    this.refreshStatusText();
  }

  /** 退出数子确认阶段（撤销 / 认输 / 关闭联机时清理；不动对局状态） */
  public exitScoring(): void {
    this.scoringActive = false;
    this.deadNodes = [];
  }

  /** 点选棋子：把该子所在同色连通块整组加入 / 移出死子标记 */
  public toggleDeadGroup(node: number): void {
    if (!this.scoringActive || this.state === null || this.gameType !== GameType.GO) {
      return;
    }
    const gs: GoState = this.state as GoState;
    const board: number[] = gs.board;
    if (node < 0 || node >= board.length || board[node] < 0) {
      return;
    }
    const group: number[] = GoRules.groupAt(board, gs, node);
    const isMarked: boolean = this.deadNodes.indexOf(node) >= 0;
    const next: number[] = this.deadNodes.slice();
    for (let i: number = 0; i < group.length; i++) {
      const n: number = group[i];
      const idx: number = next.indexOf(n);
      if (isMarked && idx >= 0) {
        next.splice(idx, 1);
      } else if (!isMarked && idx < 0) {
        next.push(n);
      }
    }
    this.deadNodes = next;
    this.refreshStatusText();
  }

  /** 当前死子标记下的双方得分预览 [黑, 白]（数子口径与终局结算一致） */
  public scoringPreview(): number[] {
    if (this.state === null || this.rules === null) {
      return [0, 0];
    }
    const goRules: GoRules = this.rules as GoRules;
    return goRules.computeScoreWithDead(this.state, this.deadNodes);
  }

  /** 数子确认条文案：预览得分 + 移除死子数 */
  public scoringPreviewText(): string {
    const scores: number[] = this.scoringPreview();
    return `黑 ${scores[0]} : 白 ${scores[1]}（移除 ${this.deadNodes.length} 子）`;
  }

  /** 确认数子：写入死子标记并提交终局 pass，走既有终局链路（记谱/自动保存/战绩/联机广播） */
  public confirmScoring(): void {
    if (!this.scoringActive || this.state === null || this.rules === null) {
      return;
    }
    if (this.gameType !== GameType.GO || this.state.status !== GameStatus.PLAYING) {
      this.exitScoring();
      return;
    }
    const marks: number[] = this.deadNodes.slice();
    if (this.remoteRole === 'host' && this.hostSession !== null) {
      // 联机（主机确认）：把死子移除写入权威状态，随终局 pass 一并结算与广播
      this.hostSession.applyDeadStoneRemoval(marks);
    } else if (!this.isRemote()) {
      // 本地 / 人机：把死子标记写入当前局面，最终 pass 数子按标记结算
      this.state = GoRules.withDeadMarks(this.state as GoState, marks);
    }
    this.exitScoring();
    const pass: GameMove = {
      from: -1, to: -1, path: [], captured: [], promotion: 0, flags: MoveFlag.PASS
    };
    this.commitMove(pass);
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
    // 数子确认阶段撤销：先退出数子，再按既有语义回退到 pass 前
    this.exitScoring();
    // 四栈一致性：stateStack 与 moves 长度应严格同步，先校验再 pop，避免半途失败造成两栈错位
    if (this.stateStack.length !== this.moves.length) {
      return false;
    }
    // 人机模式：一次撤销回到人类回合（最多回退两手，只扣 1 次配额）
    if (this.aiEnabled && !this.isRemote() && !this.replayActive) {
      return this.undoAiRound();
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

  /**
   * 人机模式撤销：回到人类回合（只扣 1 次配额，可回退 AI + 人类两手）。
   * - 人类刚走/AI 思考中：撤销人类那一手（取消 AI，不自动重走）
   * - AI 已应手：撤销 AI 那手 + 人类上一手（第二手不额外扣配额）
   * - AI 先手且人类未走过：仅撤销 AI 首手，随后让 AI 重新走，避免死锁
   */
  private undoAiRound(): boolean {
    if (this.state === null || this.undoManager === null || this.recorder === null) {
      return false;
    }
    if (this.stateStack.length !== this.moves.length) {
      return false;
    }
    this.cancelAiPending();
    const first: MoveRecord | null = this.undoManager.undo();
    if (first === null) {
      return false;
    }
    const prev1: BaseGameState | undefined = this.stateStack.pop();
    if (prev1 === undefined) {
      return false;
    }
    let target: BaseGameState = prev1;
    if (first.side === this.aiSide) {
      const lastIdx: number = this.moves.length - 1;
      if (lastIdx >= 0 && this.moves[lastIdx].side === this.humanSide()) {
        const second: MoveRecord | null = this.undoManager.undoNoQuota();
        if (second !== null) {
          const prev2: BaseGameState | undefined = this.stateStack.pop();
          if (prev2 !== undefined) {
            target = prev2;
          }
        }
      }
    }
    this.recorder.syncTimer();
    this.lastMoveTime = this.recorder.getLastMoveWall();
    if (this.undoLimit < 0) {
      this.undoUsed++;
    } else {
      this.undoUsed = Math.max(0, this.undoLimit - this.undoManager.getRemaining());
    }
    this.state = target;
    this.pendingFrom = -1;
    this.pendingTo = -1;
    this.selectedNode = -1;
    this.legalTargets = [];
    const lastIdx: number = this.moves.length - 1;
    this.lastMoveNode = lastIdx >= 0 ? this.moves[lastIdx].to : -1;
    this.refreshStatusText();
    this.notifyAutosave();
    // 通常撤销后轮到人类；仅当历史耗尽（AI 先手首手被撤）仍需 AI 走时重新调度
    if (this.isAiTurn()) {
      this.scheduleAiMoveIfNeeded();
    }
    return true;
  }

  /** 重做：重新执行最近被撤销的走法（不返还撤销配额） */
  public canRedo(): boolean {
    return !this.replayActive && !this.isRemote() && !this.aiEnabled && this.undoManager !== null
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
    this.exitScoring();
    this.cancelAiPending();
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
    this.cancelAiPending();
    this.aiEnabled = false;
    this.aiSide = 1;
    this.aiDifficulty = AiDifficulty.NORMAL;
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
    // 数子确认阶段不随存档持久化：恢复后按既有流程走（再次双 pass 时重新进入数子确认，
    // 等价于「降级为启发式预标 + 手动确认」，避免存档 schema 复杂化）
    this.scoringActive = false;
    this.deadNodes = [];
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
    // 旧档兼容：仅当 aiSide/aiDifficulty 同时合法时恢复人机对局，否则视为本地局
    if (record.aiSide !== undefined && record.aiDifficulty !== undefined
      && isValidAiSideValue(record.aiSide) && isValidAiDifficultyValue(record.aiDifficulty)) {
      this.aiEnabled = true;
      this.aiSide = record.aiSide === 0 ? 0 : 1;
      this.aiDifficulty = parseAiDifficulty(record.aiDifficulty);
      this.refreshStatusText();
      // 续玩时若正轮到 AI（存档时 AI 尚未落子），继续自动走子
      this.scheduleAiMoveIfNeeded();
    }
    console.info(`WYF_DEBUG: loadFromRecord id=${record.id} type=${record.config.gameType}`
      + ` moves=${record.moves.length} status=${this.state.status} inCheck=${this.currentlyInCheck()}`
      + ` ai=${this.aiEnabled ? this.aiSide : -1}`);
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
    // 围棋数子确认：二手 pass 不直接终局，先进入数子阶段（本地/人机双方、联机主机；客机照常提交）。
    // 仅提前拦截，不改变下方既有的赋值顺序。
    if ((move.flags & MoveFlag.PASS) !== 0 && this.gameType === GameType.GO
      && !this.scoringActive && this.state.status === GameStatus.PLAYING
      && (this.state as GoState).consecutivePasses >= 1
      && (!this.isRemote() || this.remoteRole === 'host')) {
      this.enterScoring();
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
    // 动效时序（R1）：@Watch 同步执行，先完成 stateStack 与 moves 的记录，
    // 再最后赋 state 触发 BoardView.drawAll → syncEffect 取走法前局面
    this.stateStack.push(before);
    const record: MoveRecord = restoredRecord !== undefined
      ? restoredRecord
      : this.recorder.append(before.sideToMove, move, this.rules.toNotation(before, move));
    this.state = after;
    this.lastMoveNode = move.to;
    this.lastMoveTime = this.recorder.getLastMoveWall();
    this.selectedNode = -1;
    this.legalTargets = [];

    const result: GameResult | null = this.rules.getResult(after);
    if (result !== null) {
      this.resultText = result.detail;
    }
    this.refreshStatusText();
    this.notifyAutosave();
    // 人类走完轮到 AI：自动调度（AI 自己落子后 sideToMove 已变，此处不会重复触发）
    if (this.aiEnabled && !this.isRemote()) {
      this.scheduleAiMoveIfNeeded();
    }
  }

  private refreshStatusText(): void {
    if (this.state === null) {
      this.statusText = '';
      return;
    }
    if (this.scoringActive) {
      this.statusText = '数子确认 · 点选死子整组标记/取消';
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
