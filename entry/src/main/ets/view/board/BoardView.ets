// [API 23+] 通用棋盘渲染组件：视口缩放平移 + 点击命中 + 多棋种绘制 + 棋局动效
// 位置：entry/src/main/ets/view/board/BoardView.ets
//
// 坐标系统：
//   world 坐标 = 棋盘内容坐标，范围 [0, drawSize]（drawSize = canvasSize - 2*padding）
//   视口：显示 world 中 [offX*drawSize, offX*drawSize + drawSize/scale] 的范围
//   渲染：ctx.translate(pad,pad) → ctx.scale(scale) → ctx.translate(-off*drawSize)
//
// 手势：
//   双指捏合 = 缩放（1x ~ 4x，以视口中心为锚点）
//   单指拖动 = 缩放态下平移棋盘
//   单击     = 落子/选子（未缩放或点击不位移时）
//
// 动效（与既有落子回弹/合法点呼吸/将军光环共用同一帧循环）：
//   - 走法由 core/anim/MoveEffects.buildBoardEffect 推导（纯逻辑，不改局面）
//   - 五子棋胜利：光带扫过 → 胜线棋子依次消散 → 残余光晕淡出（总 1560ms）
//   - 围棋提子：提子 ghost 放大缩散 + 双层扩散环（440ms）
//   - 象棋/国象：棋子滑行 + 吃子 ghost 缩散（260 / 360ms）
//   - 跳棋：沿连跳路径分段跳跃（每段 140ms，封顶 420ms）
//   - 被移动棋子飞行期间隐藏终点真实棋子、胜线棋子由特效层接管，避免重影

import { GameSessionVM } from '../../viewmodel/GameSessionVM';
import { GomokuRules } from '../../core/rules/gomoku/GomokuRules';
import { NodeLayout } from '../../core/topology/IBoardTopology';
import { GameStatus, GameType } from '../../core/model/GameTypes';
import type { BaseGameState, XiangqiState, ChessState } from '../../core/model/GameState';
import type { GameMove } from '../../core/model/GameMove';
import {
  buildBoardEffect,
  EFFECT_MOVE_MS,
  EFFECT_CAPTURE_MS,
  EFFECT_GO_CAPTURE_MS,
  GOMOKU_WIN_MS,
  GOMOKU_WIN_BAND_MS,
  GOMOKU_WIN_DISSOLVE_END_MS,
  GOMOKU_WIN_PIECE_MS,
  GOMOKU_WIN_STAGGER_MS,
  CHECKERS_HOP_MS,
  EFFECT_CHECKERS_MAX_MS
} from '../../core/anim/MoveEffects';
import type { BoardEffect, CapturedPiece } from '../../core/anim/MoveEffects';

const COLOR_LAST_MOVE: string = '#E04040';
const COLOR_LEGAL_HINT: string = '#4080E0';
const COLOR_SELECT: string = '#20A020';
const COLOR_PENDING: string = '#FF9800';
const ANIM_PLACE_MS: number = 360; // 落子动画时长（双层扩散涟漪 + 落点光晕，复用单帧循环）

/** 棋盘主题（wood 经典木纹 / dark 深色 / light 浅色） */
class BoardTheme {
  bg: string = '#EFE7D8';
  surface: string = '#D8B88A';
  grid: string = '#8A6A42';
  star: string = '#5A4020';
  chessLight: string = '#F0D9B5';
  chessDark: string = '#B58863';
  hole: string = '#E9DEC6';
  holeEdge: string = '#BCA988';
}

const THEME_WOOD: BoardTheme = new BoardTheme();

const THEME_DARK: BoardTheme = new BoardTheme();
THEME_DARK.bg = '#2B2B30';
THEME_DARK.surface = '#3A3A42';
THEME_DARK.grid = '#8A8A96';
THEME_DARK.star = '#C8C8D0';
THEME_DARK.chessLight = '#6E6E78';
THEME_DARK.chessDark = '#4A4A54';
THEME_DARK.hole = '#4A4A54';
THEME_DARK.holeEdge = '#8A8A96';

const THEME_LIGHT: BoardTheme = new BoardTheme();
THEME_LIGHT.bg = '#FAFAF6';
THEME_LIGHT.surface = '#F2ECDC';
THEME_LIGHT.grid = '#B0A080';
THEME_LIGHT.star = '#807050';
THEME_LIGHT.chessLight = '#F8F4E8';
THEME_LIGHT.chessDark = '#D8CCB0';
THEME_LIGHT.hole = '#EFE8D6';
THEME_LIGHT.holeEdge = '#C0B494';

/** 终局状态 -> 胜方 side（0/1，-1 无胜方；仅五子棋胜线使用） */
function winnerOfStatus(status: GameStatus): number {
  if (status === GameStatus.BLACK_WIN) {
    return 0;
  }
  if (status === GameStatus.WHITE_WIN) {
    return 1;
  }
  return -1;
}

@Component
export struct BoardView {
  @ObjectLink @Watch('onVmChanged') vm: GameSessionVM;
  @State private canvasSize: number = 320;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context2d: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private cellSize: number = 20;
  private boardPadding: number = 14;
  private panStartOffX: number = 0;
  private panStartOffY: number = 0;
  private pinchStartScale: number = 1;
  private lastTapX: number = 0;
  private lastTapY: number = 0;
  private animNode: number = -1;      // 落子动画目标点
  private animStartMs: number = 0;
  private animTimer: number = -1;
  private loopRunning: boolean = false; // 帧循环是否在跑（落子动画 / 动效 / 合法点与将军呼吸共用）
  private destroyed: boolean = false;
  private prevLastNode: number = -1;  // 上一帧最后一手位置（触发动画用）
  private prevLastPiece: number = -1;
  // ---- 棋局动效状态 ----
  private prevBoard: number[] = [];           // 上一局面快照（用于 diff 提子/胜线）
  private prevStatus: GameStatus = GameStatus.PLAYING;
  private prevWinner: number = -1;
  private prevMovesLen: number = -1;          // < 0 表示尚未初始化快照（首帧不触发）
  private prevGameKey: string = '';
  private activeEffect: BoardEffect | null = null;
  private effectStartMs: number = 0;
  private effectElapsedMs: number = 0;
  private effectDurationMs: number = 0;

  aboutToAppear(): void {
    this.destroyed = false;
    this.activeEffect = null;
    this.prevMovesLen = -1;
    this.prevBoard = [];
    this.recalcMetrics();
  }

  aboutToDisappear(): void {
    this.destroyed = true;
    if (this.animTimer >= 0) {
      clearTimeout(this.animTimer);
      this.animTimer = -1;
    }
    this.loopRunning = false;
    this.activeEffect = null;
    this.animNode = -1;
  }

  private theme(): BoardTheme {
    if (this.vm.boardTheme === 'dark') {
      return THEME_DARK;
    }
    if (this.vm.boardTheme === 'light') {
      return THEME_LIGHT;
    }
    return THEME_WOOD;
  }

  onVmChanged(): void {
    this.drawAll();
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Canvas(this.context2d)
        .width(this.canvasSize)
        .height(this.canvasSize)
        .onReady(() => {
          this.recalcMetrics();
          this.drawAll();
        })
        .onClick((event: ClickEvent) => {
          this.lastTapX = event.x;
          this.lastTapY = event.y;
          this.handleTap(event.x, event.y);
        })
        .gesture(
          GestureGroup(GestureMode.Exclusive,
            PinchGesture({ fingers: 2 })
              .onActionStart(() => {
                this.pinchStartScale = this.vm.viewScale;
              })
              .onActionUpdate((event: GestureEvent) => {
                this.handlePinch(event);
              }),
            PanGesture({ fingers: 1, distance: 12 })
              .onActionStart(() => {
                this.panStartOffX = this.vm.viewOffsetX;
                this.panStartOffY = this.vm.viewOffsetY;
              })
              .onActionUpdate((event: GestureEvent) => {
                this.handlePan(event);
              }),
            TapGesture({ count: 2 })
              .onAction(() => {
                this.handleDoubleTap(this.lastTapX, this.lastTapY);
              })
          )
        )
    }
    .width('100%')
    .height('100%')
    .onAreaChange((_oldValue: Area, newValue: Area) => {
      const w: number = Number(newValue.width);
      const h: number = Number(newValue.height);
      const size: number = Math.min(w, h);
      if (size > 0 && Math.abs(size - this.canvasSize) > 0.5) {
        this.canvasSize = size;
        this.recalcMetrics();
        this.drawAll();
      }
    })
  }

  // ---- 度量 ----

  private drawSize(): number {
    return this.canvasSize - this.boardPadding * 2;
  }

  private recalcMetrics(): void {
    const topology = this.vm.topology;
    if (topology === null) {
      return;
    }
    if (this.vm.gameType === GameType.CHESS) {
      // 国象是格子制：格距 = 画布 / 列数
      this.cellSize = this.drawSize() / topology.cols;
      return;
    }
    if (this.vm.gameType === GameType.CHINESE_CHECKERS) {
      // 星形棋盘：按逻辑网格跨度估算格距（含最外棋子预留 2×0.4 半径）
      this.cellSize = (this.drawSize() - 4) / 16.8;
      return;
    }
    const span: number = Math.max(topology.rows, topology.cols) - 1;
    if (span <= 0) {
      this.cellSize = this.drawSize();
      return;
    }
    // 格距按“网格跨度 + 两侧棋子半径预留”反算，保证最外侧棋子完整可见
    const pieceRatio: number = this.isXiangqi() ? 0.42 : 0.44;
    this.cellSize = (this.drawSize() - 4) / (span + pieceRatio * 2);
  }

  /** 网格内缩量：给最外侧棋子留完整落位（棋子半径 + 描边余量） */
  private gridInset(): number {
    if (this.vm.gameType === GameType.CHESS) {
      return 0; // 格子制：格子本身就在棋盘面内
    }
    if (this.vm.gameType === GameType.CHINESE_CHECKERS) {
      return this.cellSize * 0.4 + 2;
    }
    if (this.isXiangqi()) {
      return this.cellSize * 0.42 + 2;
    }
    return this.cellSize * 0.44 + 2;
  }

  /** 网格可用跨度（棋盘面内缩后） */
  private gridExtent(): number {
    return this.drawSize() - this.gridInset() * 2;
  }

  /** 节点 -> world 坐标 */
  private nodeToWorld(node: number): PixelPos {
    const topology = this.vm.topology;
    const pos: PixelPos = { x: 0, y: 0 };
    if (topology === null) {
      return pos;
    }
    if (this.vm.gameType === GameType.CHESS) {
      // 国象棋子落在格子中心
      const row: number = Math.floor(node / topology.cols);
      const col: number = node % topology.cols;
      pos.x = (col + 0.5) / topology.cols * this.drawSize();
      pos.y = (row + 0.5) / topology.rows * this.drawSize();
      return pos;
    }
    const layout: NodeLayout = topology.getLayout(node);
    const inset: number = this.gridInset();
    const span: number = this.gridExtent();
    pos.x = inset + layout.x * span;
    pos.y = inset + layout.y * span;
    return pos;
  }

  /** world 坐标 -> 屏幕坐标 */
  private worldToScreen(wx: number, wy: number): PixelPos {
    const ds: number = this.drawSize();
    const s: number = this.vm.viewScale;
    const pos: PixelPos = {
      x: (wx - this.vm.viewOffsetX * ds) * s + this.boardPadding,
      y: (wy - this.vm.viewOffsetY * ds) * s + this.boardPadding
    };
    return pos;
  }

  // ---- 手势 ----

  /** K8：双击棋盘 1x <-> 2x，以点击点为中心 */
  private handleDoubleTap(x: number, y: number): void {
    const ds: number = this.drawSize();
    const s: number = this.vm.viewScale;
    // 屏幕坐标 -> world 坐标
    const wx: number = (x - this.boardPadding) / s + this.vm.viewOffsetX * ds;
    const wy: number = (y - this.boardPadding) / s + this.vm.viewOffsetY * ds;
    if (this.vm.isZoomed()) {
      this.vm.resetViewport();
    } else {
      this.vm.setViewport(0, 0, 2);
      this.vm.centerViewportOn(wx / ds, wy / ds);
    }
    this.drawAll();
  }

  private handleTap(x: number, y: number): void {
    const topology = this.vm.topology;
    if (topology === null) {
      return;
    }
    const ds: number = this.drawSize();
    const s: number = this.vm.viewScale;
    // 屏幕坐标反算 world
    const wx: number = (x - this.boardPadding) / s + this.vm.viewOffsetX * ds;
    const wy: number = (y - this.boardPadding) / s + this.vm.viewOffsetY * ds;
    const threshold: number = Math.max(22, this.cellSize * 0.45 * s);
    let bestNode: number = -1;
    let bestDist: number = Number.MAX_VALUE;
    for (let node: number = 0; node < topology.nodeCount; node++) {
      const p: PixelPos = this.nodeToWorld(node);
      const dx: number = p.x - wx;
      const dy: number = p.y - wy;
      const dist: number = Math.sqrt(dx * dx + dy * dy) * s;
      if (dist < bestDist) {
        bestDist = dist;
        bestNode = node;
      }
    }
    if (bestNode >= 0 && bestDist <= threshold) {
      this.vm.onTapNode(bestNode);
      this.drawAll();
    }
  }

  private handlePan(event: GestureEvent): void {
    if (!this.vm.isZoomed()) {
      return; // 未缩放时不拦截拖动（留给页面滚动）
    }
    const ds: number = this.drawSize();
    const s: number = this.vm.viewScale;
    const dx: number = event.offsetX / (ds * s);
    const dy: number = event.offsetY / (ds * s);
    this.vm.setViewport(this.panStartOffX - dx, this.panStartOffY - dy, s);
    this.drawAll();
  }

  private handlePinch(event: GestureEvent): void {
    const newScale: number = this.pinchStartScale * event.scale;
    // 以当前视口中心为锚点缩放
    const span: number = 1 / this.vm.viewScale;
    const centerX: number = this.vm.viewOffsetX + span / 2;
    const centerY: number = this.vm.viewOffsetY + span / 2;
    this.vm.setViewport(0, 0, newScale);
    this.vm.centerViewportOn(centerX, centerY);
    this.drawAll();
  }

  // ---- 动效检测与时间轴 ----

  private liveGameKey(state: BaseGameState): string {
    const config = this.vm.config;
    const boardSize: number = config !== null ? config.boardSize : state.board.length;
    const first: number = config !== null ? config.firstPlayer : 0;
    return `${this.vm.gameType}|${boardSize}|${first}|${state.board.length}`;
  }

  private snapshotLive(state: BaseGameState, movesLen: number, key: string, winner: number): void {
    this.prevBoard = state.board.slice();
    this.prevStatus = state.status;
    this.prevWinner = winner;
    this.prevMovesLen = movesLen;
    this.prevGameKey = key;
  }

  private boardsDiffer(a: number[], b: number[]): boolean {
    for (let i: number = 0; i < a.length; i++) {
      if (a[i] !== b[i]) {
        return true;
      }
    }
    return false;
  }

  /** 该动效是否需要独立帧循环与特效层（place 纳入轻量落点光效，复用 animNode 帧循环） */
  private effectRelevant(eff: BoardEffect): boolean {
    return eff.kind === 'win' || eff.kind === 'place' || eff.moveFrom >= 0 || eff.captured.length > 0;
  }

  /** 动效总时长（ms），与 BoardView 各绘制函数的分段阈值一致 */
  private computeEffectDuration(eff: BoardEffect): number {
    if (eff.kind === 'win') {
      return GOMOKU_WIN_MS;
    }
    if (eff.kind === 'place') {
      return ANIM_PLACE_MS;
    }
    let moveDur: number = 0;
    if (eff.moveFrom >= 0) {
      if (this.vm.gameType === GameType.CHINESE_CHECKERS) {
        moveDur = this.checkersFlightMs(eff);
      } else {
        moveDur = EFFECT_MOVE_MS;
      }
    }
    let capDur: number = 0;
    if (eff.captured.length > 0) {
      capDur = eff.moveFrom < 0 ? EFFECT_GO_CAPTURE_MS : EFFECT_CAPTURE_MS;
    }
    return Math.max(moveDur, capDur);
  }

  private checkersFlightMs(eff: BoardEffect): number {
    const segs: number = Math.max(1, eff.path.length > 0 ? eff.path.length : 1);
    return Math.min(EFFECT_CHECKERS_MAX_MS, Math.max(CHECKERS_HOP_MS, segs * CHECKERS_HOP_MS));
  }

  /**
   * 检测新走法并驱动 activeEffect 生命周期：
   *   - 首帧 / 棋种配置变化：只记录快照，不触发
   *   - moves 恰好 +1 且非复盘、显示局面即当前局面：buildBoardEffect 生成动效
   *   - moves 减少/跳变（撤销、新局、载入记录）、复盘期间：立即取消
   *   - 动效不修改 VM 任何状态
   */
  private syncEffect(displayState: BaseGameState, now: number): void {
    const liveState: BaseGameState | null = this.vm.state;
    if (liveState === null) {
      this.activeEffect = null;
      return;
    }
    const curLen: number = this.vm.moves.length;
    const key: string = this.liveGameKey(liveState);
    const winner: number = winnerOfStatus(liveState.status);
    // 动效快照（R1/R2 双重保险）：优先取 stateStack 栈顶「走法前局面」，
    // 不再依赖 @Watch 同步回调与字段赋值先后；仅栈不可用时回退内部缓存快照
    const stackLen: number = this.vm.stateStack.length;
    const stackTop: BaseGameState | undefined = stackLen > 0 ? this.vm.stateStack[stackLen - 1] : undefined;
    const stackExpected: number = this.vm.isRemote() ? 1 : curLen;
    const useStack: boolean = !this.vm.replayActive && stackTop !== undefined
      && stackTop.board.length === liveState.board.length && stackLen === stackExpected;
    let prevBoard: number[] = this.prevBoard;
    let prevStatus: GameStatus = this.prevStatus;
    let prevWinner: number = this.prevWinner;
    if (stackTop !== undefined && useStack) {
      prevBoard = stackTop.board;
      prevStatus = stackTop.status;
      prevWinner = winnerOfStatus(stackTop.status);
    }
    if (this.prevMovesLen < 0 || key !== this.prevGameKey) {
      this.activeEffect = null;
      this.snapshotLive(liveState, curLen, key, winner);
      return;
    }
    if (this.vm.replayActive) {
      // 复盘期间不产生、不保留动效（进入复盘/跳转立即取消）
      this.activeEffect = null;
    } else if (curLen === this.prevMovesLen + 1 && curLen > 0 && displayState === liveState
      && prevBoard.length === liveState.board.length) {
      const rec = this.vm.moves[curLen - 1];
      const pathArr: number[] = Array.isArray(rec.path) ? rec.path : [];
      const capArr: number[] = Array.isArray(rec.captured) ? rec.captured : [];
      const mv: GameMove = {
        from: rec.from, to: rec.to, path: pathArr, captured: capArr,
        promotion: rec.promotion, flags: rec.flags
      };
      const eff: BoardEffect = buildBoardEffect(
        this.vm.gameType as GameType, prevBoard, prevStatus, prevWinner,
        liveState.board, liveState.status, winner, mv);
      if (this.effectRelevant(eff)) {
        this.activeEffect = eff;
        this.effectStartMs = now;
        this.effectDurationMs = this.computeEffectDuration(eff);
        this.effectElapsedMs = 0;
      } else {
        this.activeEffect = null;
      }
    } else if (curLen !== this.prevMovesLen) {
      // 撤销 / 新局 / 载入记录等 moves 数量变化：取消当前动效
      this.activeEffect = null;
    } else if (this.vm.isRemote() && !this.vm.replayActive && displayState === liveState
      && prevBoard.length === liveState.board.length
      && (this.vm.gameType === GameType.GOMOKU || this.vm.gameType === GameType.GO)
      && this.boardsDiffer(prevBoard, liveState.board)) {
      // 联机状态由主机权威同步（moves 不增长）：放置类棋种用 lastMoveNode 合成一手放置走法，
      // 仍复用同一套 buildBoardEffect（终局胜线 / 提子），不修改 VM 与 moves
      const lastNode: number = this.vm.lastMoveNode;
      if (lastNode >= 0 && lastNode < liveState.board.length
        && prevBoard[lastNode] < 0 && liveState.board[lastNode] >= 0) {
        const synthetic: GameMove = {
          from: -1, to: lastNode, path: [], captured: [], promotion: 0, flags: 0
        };
        const eff: BoardEffect = buildBoardEffect(
          this.vm.gameType as GameType, prevBoard, prevStatus, prevWinner,
          liveState.board, liveState.status, winner, synthetic);
        if (this.effectRelevant(eff)) {
          this.activeEffect = eff;
          this.effectStartMs = now;
          this.effectDurationMs = this.computeEffectDuration(eff);
          this.effectElapsedMs = 0;
        } else {
          this.activeEffect = null;
        }
      } else {
        // 联机悔棋等：局面回退，取消未完成动效
        this.activeEffect = null;
      }
    }
    // 先落快照再返回（drawAll 末尾据 activeEffect 启动/续跑单一帧循环，避免重入重复触发）
    this.snapshotLive(liveState, curLen, key, winner);
  }

  // ---- 绘制 ----

  private drawAll(): void {
    if (this.destroyed) {
      return;
    }
    const ctx = this.context2d;
    const topology = this.vm.topology;
    const state = this.vm.getDisplayState();
    if (topology === null || state === null) {
      return;
    }
    const theme: BoardTheme = this.theme();
    const ds: number = this.drawSize();
    const now: number = Date.now();
    this.syncEffect(state, now);

    // 最后一手发生变化（新落子/撤销重做/复盘步进）→ 触发落子动画
    const lastNode: number = this.vm.getDisplayLastMove();
    if (lastNode >= 0 && state.board[lastNode] >= 0
      && this.animNode !== lastNode
      && (lastNode !== this.prevLastNode || state.board[lastNode] !== this.prevLastPiece)) {
      this.startPlaceAnim(lastNode);
    }
    this.prevLastNode = lastNode;
    this.prevLastPiece = lastNode >= 0 ? state.board[lastNode] : -1;

    // 动效时间轴：超过时长即清理，恢复正常棋盘绘制
    if (this.activeEffect !== null) {
      const elapsed: number = now - this.effectStartMs;
      if (elapsed >= this.effectDurationMs) {
        this.activeEffect = null;
        this.effectElapsedMs = 0;
      } else {
        this.effectElapsedMs = Math.max(0, elapsed);
      }
    } else {
      this.effectElapsedMs = 0;
    }

    ctx.clearRect(0, 0, this.canvasSize, this.canvasSize);
    // 画布底色
    ctx.fillStyle = theme.bg;
    ctx.fillRect(0, 0, this.canvasSize, this.canvasSize);

    // 视口变换
    ctx.save();
    ctx.beginPath();
    ctx.rect(this.boardPadding, this.boardPadding, ds, ds);
    ctx.clip();
    ctx.translate(this.boardPadding, this.boardPadding);
    ctx.scale(this.vm.viewScale, this.vm.viewScale);
    ctx.translate(-this.vm.viewOffsetX * ds, -this.vm.viewOffsetY * ds);

    // 棋盘底面（world 0..ds）
    ctx.fillStyle = theme.surface;
    ctx.fillRect(0, 0, ds, ds);

    this.drawGrid(ctx, topology);
    if (this.isXiangqi()) {
      this.drawXiangqiDecor(ctx, topology as BoardTopologyRef);
      this.drawEffectGhosts(ctx);
      this.drawXiangqiPieces(ctx, state.board);
      this.drawEffectFlights(ctx);
    } else if (this.vm.gameType === GameType.CHESS) {
      this.drawChessBoard(ctx, topology as BoardTopologyRef);
      this.drawEffectGhosts(ctx);
      this.drawChessPieces(ctx, state.board);
      this.drawEffectFlights(ctx);
    } else if (this.vm.gameType === GameType.CHINESE_CHECKERS) {
      this.drawCheckersBoard(ctx, state.board);
      this.drawEffectGhosts(ctx);
      this.drawEffectFlights(ctx);
    } else {
      this.drawStars(ctx, topology);
      this.drawStones(ctx, state.board);
      this.drawEffectGhosts(ctx);
      this.drawEffectWin(ctx, state.board);
    }
    this.drawCheckHalo(ctx, state);
    this.drawLegalHints(ctx);
    this.drawPlaceRipple(ctx);
    this.drawLastMoveMarker(ctx);
    this.drawSelection(ctx);
    this.drawPendingMarker(ctx);

    ctx.restore();

    // 合法落点呼吸 / 将军光环 / 落子动画 / 棋局动效共用同一帧循环，销毁时统一清理
    if (this.animNode >= 0 || this.activeEffect !== null
      || this.vm.legalTargets.length > 0 || this.isCheckState(state)) {
      this.ensureLoop();
    }
  }

  /** 当前显示局面是否处于将军（象棋 / 国象） */
  private isCheckState(state: BaseGameState): boolean {
    if (this.vm.gameType === GameType.XIANGQI) {
      return (state as XiangqiState).inCheck;
    }
    if (this.vm.gameType === GameType.CHESS) {
      return (state as ChessState).inCheck;
    }
    return false;
  }

  private isXiangqi(): boolean {
    return this.vm.gameType === GameType.XIANGQI;
  }

  private strokeLine(ctx: CanvasRenderingContext2D, fromNode: number, toNode: number): void {
    const a: PixelPos = this.nodeToWorld(fromNode);
    const b: PixelPos = this.nodeToWorld(toNode);
    ctx.beginPath();
    ctx.moveTo(a.x, a.y);
    ctx.lineTo(b.x, b.y);
    ctx.stroke();
  }

  private drawGrid(ctx: CanvasRenderingContext2D, topology: object): void {
    const t = topology as BoardTopologyRef;
    // 国象用格子棋盘，不画格点线；跳棋画星形点位
    if (this.vm.gameType === GameType.CHESS || this.vm.gameType === GameType.CHINESE_CHECKERS) {
      return;
    }
    ctx.strokeStyle = this.theme().grid;
    ctx.lineWidth = 1 / this.vm.viewScale;
    for (let row: number = 0; row < t.rows; row++) {
      this.strokeLine(ctx, t.toNode(row, 0), t.toNode(row, t.cols - 1));
    }
    if (this.isXiangqi()) {
      const midRow: number = Math.floor(t.rows / 2);
      for (let col: number = 0; col < t.cols; col++) {
        if (col === 0 || col === t.cols - 1) {
          this.strokeLine(ctx, t.toNode(0, col), t.toNode(t.rows - 1, col));
        } else {
          this.strokeLine(ctx, t.toNode(0, col), t.toNode(midRow - 1, col));
          this.strokeLine(ctx, t.toNode(midRow, col), t.toNode(t.rows - 1, col));
        }
      }
      return;
    }
    for (let col: number = 0; col < t.cols; col++) {
      this.strokeLine(ctx, t.toNode(0, col), t.toNode(t.rows - 1, col));
    }
  }

  private drawStars(ctx: CanvasRenderingContext2D, topology: object): void {
    const t = topology as BoardTopologyRef;
    let stars: number[][] = [];
    if (t.rows === 15 && t.cols === 15) {
      stars = [[3, 3], [3, 11], [11, 3], [11, 11], [7, 7]];
    } else if (t.rows === 19 && t.cols === 19) {
      const coords: number[] = [3, 9, 15];
      for (let i: number = 0; i < coords.length; i++) {
        for (let j: number = 0; j < coords.length; j++) {
          stars.push([coords[i], coords[j]]);
        }
      }
    } else if (t.rows === 13 && t.cols === 13) {
      stars = [[3, 3], [3, 9], [9, 3], [9, 9], [6, 6]];
    } else if (t.rows === 9 && t.cols === 9) {
      stars = [[2, 2], [2, 6], [6, 2], [6, 6], [4, 4]];
    } else {
      return;
    }
    ctx.fillStyle = this.theme().star;
    for (let i: number = 0; i < stars.length; i++) {
      const node: number = t.toNode(stars[i][0], stars[i][1]);
      const p: PixelPos = this.nodeToWorld(node);
      ctx.beginPath();
      ctx.arc(p.x, p.y, 3 / this.vm.viewScale + 1, 0, Math.PI * 2);
      ctx.fill();
    }
  }

  private drawLegalHints(ctx: CanvasRenderingContext2D): void {
    const targets: number[] = this.vm.legalTargets;
    if (targets.length === 0) {
      return;
    }
    const breath: number = 0.5 + 0.5 * Math.sin(Date.now() / 520);
    const cell: number = this.cellSize;
    for (let i: number = 0; i < targets.length; i++) {
      const p: PixelPos = this.nodeToWorld(targets[i]);
      // 外圈柔和光晕（径向渐变 + 轻微呼吸）
      const haloR: number = cell * (0.32 + 0.05 * breath);
      const halo = ctx.createRadialGradient(p.x, p.y, cell * 0.08, p.x, p.y, haloR);
      halo.addColorStop(0, `rgba(64,128,224,${(0.30 + 0.10 * breath).toFixed(3)})`);
      halo.addColorStop(1, 'rgba(64,128,224,0)');
      ctx.beginPath();
      ctx.arc(p.x, p.y, haloR, 0, Math.PI * 2);
      ctx.fillStyle = halo;
      ctx.fill();
      // 细环
      ctx.beginPath();
      ctx.arc(p.x, p.y, cell * 0.25, 0, Math.PI * 2);
      ctx.strokeStyle = `rgba(64,128,224,${(0.40 + 0.18 * breath).toFixed(3)})`;
      ctx.lineWidth = 1.2 / this.vm.viewScale;
      ctx.stroke();
      // 中心渐变小圆
      const dotR: number = cell * 0.16;
      const grad = ctx.createRadialGradient(
        p.x - dotR * 0.3, p.y - dotR * 0.3, dotR * 0.1, p.x, p.y, dotR);
      grad.addColorStop(0, '#9CC0FF');
      grad.addColorStop(1, '#2F6FDE');
      ctx.beginPath();
      ctx.arc(p.x, p.y, dotR, 0, Math.PI * 2);
      ctx.fillStyle = grad;
      ctx.fill();
    }
  }

  // ---- 棋子绘制辅助（可带透明度 / 缩放，供常规绘制与动效层复用） ----

  /** 五子棋 / 围棋棋子（黑 1 / 白 2） */
  private drawStoneAt(ctx: CanvasRenderingContext2D, x: number, y: number,
    radius: number, stone: number, alpha: number): void {
    if (radius <= 0.05 || alpha <= 0.001) {
      return;
    }
    ctx.save();
    ctx.globalAlpha = alpha;
    // 投影（向下偏移，上缘被棋子遮挡形成底缘阴影）
    ctx.beginPath();
    ctx.arc(x, y + radius * 0.12, radius, 0, Math.PI * 2);
    ctx.fillStyle = 'rgba(0,0,0,0.16)';
    ctx.fill();
    // 主体：径向渐变（左上受光）
    const grad = ctx.createRadialGradient(
      x - radius * 0.35, y - radius * 0.4, radius * 0.06,
      x, y, radius);
    if (stone === GomokuRules.BLACK) {
      grad.addColorStop(0, '#7A7A7A');
      grad.addColorStop(0.4, '#3C3C3C');
      grad.addColorStop(1, '#0D0D0D');
    } else {
      grad.addColorStop(0, '#FFFFFF');
      grad.addColorStop(0.55, '#F7F1E6');
      grad.addColorStop(1, '#D8CFBC');
    }
    ctx.beginPath();
    ctx.arc(x, y, radius, 0, Math.PI * 2);
    ctx.fillStyle = grad;
    ctx.fill();
    ctx.strokeStyle = stone === GomokuRules.BLACK ? '#000000' : '#B8AE9C';
    ctx.lineWidth = 1 / this.vm.viewScale;
    ctx.stroke();
    // 高光点
    ctx.beginPath();
    ctx.arc(x - radius * 0.32, y - radius * 0.36, radius * 0.18, 0, Math.PI * 2);
    ctx.fillStyle = stone === GomokuRules.BLACK
      ? 'rgba(255,255,255,0.32)' : 'rgba(255,255,255,0.85)';
    ctx.fill();
    ctx.restore();
  }

  private drawStones(ctx: CanvasRenderingContext2D, board: number[]): void {
    const baseRadius: number = this.cellSize * 0.44;
    const scoring: boolean = this.vm.scoringActive; // 围棋数子确认：标记的死子组半透明绘制
    for (let node: number = 0; node < board.length; node++) {
      const stone: number = board[node];
      if (stone < 0) {
        continue;
      }
      if (this.isWinStoneHidden(node)) {
        continue; // 胜线棋子由动效层接管，避免重影
      }
      const p: PixelPos = this.nodeToWorld(node);
      const radius: number = baseRadius * this.animScaleFor(node);
      const alpha: number = scoring && this.vm.deadNodes.indexOf(node) >= 0 ? 0.35 : 1;
      this.drawStoneAt(ctx, p.x, p.y, radius, stone, alpha);
    }
  }

  /** 象棋棋子：渐变圆底 + 内圈 + 汉字（可带透明度 / 半径缩放） */
  private drawXiangqiPieceAt(ctx: CanvasRenderingContext2D, x: number, y: number,
    radius: number, piece: number, alpha: number): void {
    if (radius <= 0.05 || alpha <= 0.001 || piece < 0) {
      return;
    }
    const side: number = piece >= 16 ? 1 : 0;
    const type: number = piece % 16;
    const inkColor: string = side === 0 ? '#B33A2B' : '#2B2B2B';
    ctx.save();
    ctx.globalAlpha = alpha;
    // 投影
    ctx.beginPath();
    ctx.arc(x, y + radius * 0.1, radius, 0, Math.PI * 2);
    ctx.fillStyle = 'rgba(0,0,0,0.15)';
    ctx.fill();
    // 渐变圆底（左上受光，仿木质凸面）
    const grad = ctx.createRadialGradient(
      x - radius * 0.3, y - radius * 0.35, radius * 0.1,
      x, y, radius);
    grad.addColorStop(0, '#FFFCF0');
    grad.addColorStop(0.65, '#F6EEDB');
    grad.addColorStop(1, '#E3D7BC');
    ctx.beginPath();
    ctx.arc(x, y, radius, 0, Math.PI * 2);
    ctx.fillStyle = grad;
    ctx.fill();
    ctx.strokeStyle = inkColor;
    ctx.lineWidth = 1.5 / this.vm.viewScale;
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(x, y, radius * 0.82, 0, Math.PI * 2);
    ctx.lineWidth = 1 / this.vm.viewScale;
    ctx.stroke();
    ctx.fillStyle = inkColor;
    ctx.font = `${Math.floor(radius * 1.2)}px sans-serif`;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(this.xiangqiPieceName(side, type), x, y + radius * 0.06);
    ctx.restore();
  }

  /** 象棋棋子：渐变圆底 + 内圈 + 汉字 */
  private drawXiangqiPieces(ctx: CanvasRenderingContext2D, board: number[]): void {
    const baseRadius: number = this.cellSize * 0.42;
    for (let node: number = 0; node < board.length; node++) {
      const piece: number = board[node];
      if (piece < 0) {
        continue;
      }
      if (this.isFlightTargetHidden(node)) {
        continue; // 飞行中的棋子由动效层绘制
      }
      const p: PixelPos = this.nodeToWorld(node);
      const radius: number = baseRadius * this.animScaleFor(node);
      this.drawXiangqiPieceAt(ctx, p.x, p.y, radius, piece, 1);
    }
  }

  private xiangqiPieceName(side: number, type: number): string {
    if (type === 1) {
      return side === 0 ? '帅' : '将';
    }
    if (type === 2) {
      return side === 0 ? '仕' : '士';
    }
    if (type === 3) {
      return side === 0 ? '相' : '象';
    }
    if (type === 4) {
      return '马';
    }
    if (type === 5) {
      return '车';
    }
    if (type === 6) {
      return '炮';
    }
    return side === 0 ? '兵' : '卒';
  }

  /** 象棋装饰：九宫斜线 + 楚河汉界文字 */
  private drawXiangqiDecor(ctx: CanvasRenderingContext2D, t: BoardTopologyRef): void {
    ctx.strokeStyle = this.theme().grid;
    ctx.lineWidth = 1 / this.vm.viewScale;
    const diagonals: number[][] = [
      [0, 3, 2, 5], [0, 5, 2, 3],
      [7, 3, 9, 5], [7, 5, 9, 3]
    ];
    for (let i: number = 0; i < diagonals.length; i++) {
      const d: number[] = diagonals[i];
      this.strokeLine(ctx, t.toNode(d[0], d[1]), t.toNode(d[2], d[3]));
    }
    const y4: number = this.nodeToWorld(t.toNode(4, 0)).y;
    const y5: number = this.nodeToWorld(t.toNode(5, 0)).y;
    const midY: number = (y4 + y5) / 2;
    const xLeft: number = this.nodeToWorld(t.toNode(4, 1)).x + this.cellSize * 0.5;
    const xRight: number = this.nodeToWorld(t.toNode(4, 7)).x + this.cellSize * 0.5;
    ctx.fillStyle = '#7A5A32';
    ctx.font = `${Math.floor(this.cellSize * 0.6)}px sans-serif`;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText('楚 河', xLeft, midY);
    ctx.fillText('汉 界', xRight, midY);
  }

  /** 国象格子棋盘：深浅交替 + 外框 */
  private drawChessBoard(ctx: CanvasRenderingContext2D, t: BoardTopologyRef): void {
    const ds: number = this.drawSize();
    const cw: number = ds / t.cols;
    const ch: number = ds / t.rows;
    for (let r: number = 0; r < t.rows; r++) {
      for (let c: number = 0; c < t.cols; c++) {
        ctx.fillStyle = (r + c) % 2 === 0 ? '#EBDCBC' : '#B58863';
        ctx.fillRect(c * cw, r * ch, cw, ch);
      }
    }
    ctx.strokeStyle = '#6B4E2E';
    ctx.lineWidth = 1.5 / this.vm.viewScale;
    ctx.strokeRect(0, 0, ds, ds);
  }

  /** 国象棋子：Unicode 实心符号（可带透明度 / 缩放） */
  private drawChessPieceAt(ctx: CanvasRenderingContext2D, x: number, y: number,
    cell: number, piece: number, alpha: number, scale: number): void {
    if (alpha <= 0.001 || scale <= 0.01 || piece < 0) {
      return;
    }
    const side: number = piece >= 16 ? 1 : 0;
    const type: number = piece % 16;
    const glyph: string = this.chessGlyph(type);
    ctx.save();
    ctx.globalAlpha = alpha;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.font = `${Math.floor(cell * 0.8 * scale)}px sans-serif`;
    if (side === 0) {
      ctx.shadowColor = 'rgba(0,0,0,0.4)';
      ctx.shadowBlur = 2;
      ctx.shadowOffsetY = 1;
      ctx.fillStyle = '#FFFFFF';
      ctx.strokeStyle = '#2B2B2B';
      ctx.lineWidth = 1.4 / this.vm.viewScale;
      ctx.strokeText(glyph, x, y + cell * 0.04);
      ctx.fillText(glyph, x, y + cell * 0.04);
    } else {
      ctx.fillStyle = '#1A1A1A';
      ctx.fillText(glyph, x, y + cell * 0.04);
    }
    ctx.restore();
  }

  /** 国象棋子：Unicode 实心符号（白棋白填充深描边带投影，黑棋黑填充） */
  private drawChessPieces(ctx: CanvasRenderingContext2D, board: number[]): void {
    const cell: number = this.cellSize;
    for (let node: number = 0; node < board.length; node++) {
      const piece: number = board[node];
      if (piece < 0) {
        continue;
      }
      if (this.isFlightTargetHidden(node)) {
        continue; // 飞行中的棋子由动效层绘制
      }
      const p: PixelPos = this.nodeToWorld(node);
      const k: number = this.animScaleFor(node);
      this.drawChessPieceAt(ctx, p.x, p.y, cell, piece, 1, k);
    }
  }

  private chessGlyph(type: number): string {
    if (type === 1) {
      return '\u265A'; // 王
    }
    if (type === 2) {
      return '\u265B'; // 后
    }
    if (type === 3) {
      return '\u265C'; // 车
    }
    if (type === 4) {
      return '\u265D'; // 象
    }
    if (type === 5) {
      return '\u265E'; // 马
    }
    return '\u265F'; // 兵
  }

  /** 跳棋棋子：彩色圆 + 高光（可带透明度） */
  private drawCheckerPieceAt(ctx: CanvasRenderingContext2D, x: number, y: number,
    pieceR: number, piece: number, alpha: number): void {
    if (pieceR <= 0.05 || alpha <= 0.001 || piece < 0) {
      return;
    }
    const colors: string[] = ['#2F6FB2', '#D9534F', '#4E9A51', '#C9A227', '#8E5BB5', '#2FA3A3'];
    const side: number = Math.floor(piece / 16);
    ctx.save();
    ctx.globalAlpha = alpha;
    // 投影
    ctx.beginPath();
    ctx.arc(x, y + pieceR * 0.12, pieceR, 0, Math.PI * 2);
    ctx.fillStyle = 'rgba(0,0,0,0.16)';
    ctx.fill();
    // 主体
    ctx.beginPath();
    ctx.arc(x, y, pieceR, 0, Math.PI * 2);
    ctx.fillStyle = colors[side % colors.length];
    ctx.fill();
    ctx.strokeStyle = 'rgba(0,0,0,0.35)';
    ctx.lineWidth = 1 / this.vm.viewScale;
    ctx.stroke();
    // 渐变高光（左上受光）
    const hl = ctx.createRadialGradient(
      x - pieceR * 0.3, y - pieceR * 0.35, pieceR * 0.05,
      x, y, pieceR);
    hl.addColorStop(0, 'rgba(255,255,255,0.55)');
    hl.addColorStop(0.45, 'rgba(255,255,255,0.12)');
    hl.addColorStop(1, 'rgba(255,255,255,0)');
    ctx.beginPath();
    ctx.arc(x, y, pieceR, 0, Math.PI * 2);
    ctx.fillStyle = hl;
    ctx.fill();
    ctx.restore();
  }

  /** 跳棋星形棋盘：121 个点位 + 彩色棋子（支持 2~6 人） */
  private drawCheckersBoard(ctx: CanvasRenderingContext2D, board: number[]): void {
    const t = this.vm.topology;
    if (t === null) {
      return;
    }
    const holeR: number = this.cellSize * 0.34;
    for (let i: number = 0; i < t.nodeCount; i++) {
      const p: PixelPos = this.nodeToWorld(i);
      ctx.beginPath();
      ctx.arc(p.x, p.y, holeR, 0, Math.PI * 2);
      ctx.fillStyle = this.theme().hole;
      ctx.fill();
      ctx.strokeStyle = this.theme().holeEdge;
      ctx.lineWidth = 1 / this.vm.viewScale;
      ctx.stroke();
    }
    const basePieceR: number = this.cellSize * 0.4;
    for (let i: number = 0; i < board.length; i++) {
      const piece: number = board[i];
      if (piece < 0) {
        continue;
      }
      if (this.isFlightTargetHidden(i)) {
        continue; // 飞行中的棋子由动效层绘制
      }
      const p: PixelPos = this.nodeToWorld(i);
      const pieceR: number = basePieceR * this.animScaleFor(i);
      this.drawCheckerPieceAt(ctx, p.x, p.y, pieceR, piece, 1);
    }
  }

  private drawLastMoveMarker(ctx: CanvasRenderingContext2D): void {
    const lastNode: number = this.vm.getDisplayLastMove();
    if (lastNode < 0) {
      return;
    }
    const p: PixelPos = this.nodeToWorld(lastNode);
    // 双环：外圈细环 + 内点
    ctx.strokeStyle = COLOR_LAST_MOVE;
    ctx.lineWidth = 2 / this.vm.viewScale;
    ctx.beginPath();
    ctx.arc(p.x, p.y, this.cellSize * 0.27, 0, Math.PI * 2);
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(p.x, p.y, Math.max(2, this.cellSize * 0.085), 0, Math.PI * 2);
    ctx.fillStyle = COLOR_LAST_MOVE;
    ctx.fill();
  }

  /** 将军提示：在将 / 帅 / 王所在节点绘制红色呼吸光环与柔光 */
  private drawCheckHalo(ctx: CanvasRenderingContext2D, state: BaseGameState): void {
    if (!this.isCheckState(state)) {
      return;
    }
    if (this.vm.gameType !== GameType.XIANGQI && this.vm.gameType !== GameType.CHESS) {
      return;
    }
    const board: number[] = state.board;
    const side: number = state.sideToMove;
    let kingNode: number = -1;
    for (let i: number = 0; i < board.length; i++) {
      const piece: number = board[i];
      if (piece >= 0 && piece % 16 === 1 && (piece >= 16 ? 1 : 0) === side) {
        kingNode = i;
        break;
      }
    }
    if (kingNode < 0) {
      return;
    }
    const p: PixelPos = this.nodeToWorld(kingNode);
    const pulse: number = 0.5 + 0.5 * Math.sin(Date.now() / 420);
    const baseR: number = this.cellSize * (this.isXiangqi() ? 0.42 : 0.44);
    const r: number = baseR * (1.12 + 0.10 * pulse);
    const glow = ctx.createRadialGradient(p.x, p.y, baseR * 0.62, p.x, p.y, r + baseR * 0.4);
    glow.addColorStop(0, 'rgba(224,64,64,0)');
    glow.addColorStop(0.55, `rgba(224,64,64,${(0.18 + 0.16 * pulse).toFixed(3)})`);
    glow.addColorStop(1, 'rgba(224,64,64,0)');
    ctx.beginPath();
    ctx.arc(p.x, p.y, r + baseR * 0.4, 0, Math.PI * 2);
    ctx.fillStyle = glow;
    ctx.fill();
    ctx.beginPath();
    ctx.arc(p.x, p.y, r, 0, Math.PI * 2);
    ctx.strokeStyle = `rgba(224,64,64,${(0.55 + 0.40 * pulse).toFixed(3)})`;
    ctx.lineWidth = 2.5 / this.vm.viewScale;
    ctx.stroke();
  }

  // ---- 棋局动效绘制 ----

  private effectHasWin(): boolean {
    return this.activeEffect !== null && this.activeEffect.kind === 'win'
      && this.activeEffect.winLine.length >= 5;
  }

  /** 胜线棋子隐藏判定：动效期间由特效层接管绘制 */
  private isWinStoneHidden(node: number): boolean {
    if (!this.effectHasWin()) {
      return false;
    }
    const eff: BoardEffect = this.activeEffect as BoardEffect;
    return eff.winLine.indexOf(node) >= 0;
  }

  private flightDuration(): number {
    if (this.activeEffect === null) {
      return 0;
    }
    const eff: BoardEffect = this.activeEffect;
    if (eff.kind === 'win' || eff.moveFrom < 0) {
      return 0;
    }
    if (this.vm.gameType === GameType.CHINESE_CHECKERS) {
      return this.checkersFlightMs(eff);
    }
    return EFFECT_MOVE_MS;
  }

  /** 飞行中的落点真实棋子隐藏（由动效层在插值位置绘制） */
  private isFlightTargetHidden(node: number): boolean {
    if (this.activeEffect === null) {
      return false;
    }
    const eff: BoardEffect = this.activeEffect;
    if (eff.kind === 'win' || eff.moveFrom < 0) {
      return false;
    }
    return this.effectElapsedMs < this.flightDuration() && node === eff.moveTo;
  }

  private hash01(seed: number): number {
    const v: number = Math.sin(seed * 12.9898 + 78.233) * 43758.5453;
    return v - Math.floor(v);
  }

  private easeInOutCubic(p: number): number {
    if (p < 0.5) {
      return 4 * p * p * p;
    }
    const f: number = -2 * p + 2;
    return 1 - f * f * f / 2;
  }

  /** 几何小光点（确定性伪随机角度，避免逐帧抖动；每颗棋子 ≤6 个） */
  private drawSparkleParticles(ctx: CanvasRenderingContext2D, cx: number, cy: number,
    t: number, count: number, seed: number, dist: number, rgbA: string, rgbB: string): void {
    if (t >= 1 || t < 0) {
      return;
    }
    const fade: number = 1 - t;
    const cell: number = this.cellSize;
    for (let i: number = 0; i < count; i++) {
      const ang: number = (Math.PI * 2 * i) / count + this.hash01(seed + i * 7.31) * 1.2;
      const spd: number = 0.55 + 0.55 * this.hash01(seed + i * 3.17 + 1.3);
      const d: number = dist * spd * (0.25 + 0.85 * t);
      const px: number = cx + Math.cos(ang) * d;
      const py: number = cy + Math.sin(ang) * d - dist * 0.22 * t;
      const r: number = Math.max(0.5, cell * 0.06 * (0.5 + 0.5 * fade));
      const rgb: string = i % 2 === 0 ? rgbA : rgbB;
      ctx.beginPath();
      ctx.arc(px, py, r, 0, Math.PI * 2);
      ctx.fillStyle = `rgba(${rgb},${(fade * 0.9).toFixed(3)})`;
      ctx.fill();
    }
  }

  /** 被提 / 被吃棋子 ghost：位于棋子层之下（象棋/国象）或棋子层之上（围棋） */
  private drawEffectGhosts(ctx: CanvasRenderingContext2D): void {
    if (this.activeEffect === null) {
      return;
    }
    const eff: BoardEffect = this.activeEffect;
    if (eff.captured.length === 0) {
      return;
    }
    const isPlacementCapture: boolean = eff.moveFrom < 0;
    const dur: number = isPlacementCapture ? EFFECT_GO_CAPTURE_MS : EFFECT_CAPTURE_MS;
    const el: number = this.effectElapsedMs;
    if (el >= dur) {
      return;
    }
    const t: number = Math.max(0, Math.min(1, el / dur));
    const cell: number = this.cellSize;
    for (let i: number = 0; i < eff.captured.length; i++) {
      const cap: CapturedPiece = eff.captured[i];
      const p: PixelPos = this.nodeToWorld(cap.node);
      const seed: number = cap.node * 13.7 + i * 5.1;
      if (isPlacementCapture) {
        // 围棋提子：放大一点再缩散 + 双层扩散环 + 淡烟 + 光点
        const scale: number = 1 + 0.22 * Math.sin(Math.PI * t) - 0.8 * t * t;
        const alpha: number = Math.max(0, 1 - t * t);
        // 低透明烟雾（向上飘）
        for (let k: number = 0; k < 3; k++) {
          const sy: number = p.y - cell * (0.15 + 0.18 * k) * t;
          const sx: number = p.x + (k - 1) * cell * 0.12 * t;
          ctx.beginPath();
          ctx.arc(sx, sy, cell * (0.26 + 0.08 * k) * (0.6 + 0.5 * t), 0, Math.PI * 2);
          ctx.fillStyle = `rgba(214,228,235,${((1 - t) * 0.10).toFixed(3)})`;
          ctx.fill();
        }
        // 扩散环（金 / 青两层）
        const r1: number = cell * (0.42 + 0.85 * t);
        ctx.beginPath();
        ctx.arc(p.x, p.y, r1, 0, Math.PI * 2);
        ctx.strokeStyle = `rgba(240,195,106,${((1 - t) * 0.55).toFixed(3)})`;
        ctx.lineWidth = Math.max(1, cell * 0.05);
        ctx.stroke();
        const r2: number = cell * (0.32 + 0.62 * t);
        ctx.beginPath();
        ctx.arc(p.x, p.y, r2, 0, Math.PI * 2);
        ctx.strokeStyle = `rgba(142,220,236,${((1 - t) * 0.42).toFixed(3)})`;
        ctx.lineWidth = Math.max(1, cell * 0.035);
        ctx.stroke();
        // 棋子残影
        this.drawStoneAt(ctx, p.x, p.y - cell * 0.18 * t * t,
          cell * 0.44 * Math.max(0.05, scale), cap.piece, alpha);
        // 光点
        this.drawSparkleParticles(ctx, p.x, p.y, t, 4, seed, cell * 1.15, '245,205,120', '190,232,240');
      } else {
        // 移动吃子 ghost：缩小淡出 + 外扩环 + 碎点
        const scale: number = 1 - 0.72 * t;
        const alpha: number = Math.max(0, 1 - t * 1.05);
        const ringR: number = cell * (0.46 + 0.72 * t);
        ctx.beginPath();
        ctx.arc(p.x, p.y, ringR, 0, Math.PI * 2);
        ctx.strokeStyle = `rgba(240,195,106,${((1 - t) * 0.50).toFixed(3)})`;
        ctx.lineWidth = Math.max(1, cell * 0.05);
        ctx.stroke();
        const gameType: string = this.vm.gameType;
        if (gameType === GameType.XIANGQI) {
          this.drawXiangqiPieceAt(ctx, p.x, p.y - cell * 0.10 * t, cell * 0.42 * scale, cap.piece, alpha);
        } else if (gameType === GameType.CHESS) {
          this.drawChessPieceAt(ctx, p.x, p.y, cell, cap.piece, alpha, scale);
        } else if (gameType === GameType.CHINESE_CHECKERS) {
          this.drawCheckerPieceAt(ctx, p.x, p.y - cell * 0.10 * t, cell * 0.4 * scale, cap.piece, alpha);
        } else {
          this.drawStoneAt(ctx, p.x, p.y, cell * 0.44 * scale, cap.piece, alpha);
        }
        this.drawSparkleParticles(ctx, p.x, p.y, t, 3, seed, cell * 0.95, '245,205,120', '255,248,220');
      }
    }
  }

  /** 飞行棋子：象棋/国象沿起点→终点滑行（轻微弧线 + 抬升放大），跳棋沿连跳路径分段跳跃 */
  private drawEffectFlights(ctx: CanvasRenderingContext2D): void {
    if (this.activeEffect === null) {
      return;
    }
    const eff: BoardEffect = this.activeEffect;
    if (eff.kind === 'win' || eff.moveFrom < 0) {
      return;
    }
    const dur: number = this.flightDuration();
    if (dur <= 0 || this.effectElapsedMs >= dur) {
      return;
    }
    const p: number = Math.max(0, Math.min(1, this.effectElapsedMs / dur));
    const cell: number = this.cellSize;
    const piece: number = eff.movePiece;
    if (piece < 0) {
      return;
    }
    if (this.vm.gameType === GameType.CHINESE_CHECKERS) {
      const pts: number[] = [];
      pts.push(eff.moveFrom);
      for (let i: number = 0; i < eff.path.length; i++) {
        const node: number = eff.path[i];
        if (pts[pts.length - 1] !== node) {
          pts.push(node);
        }
      }
      if (pts[pts.length - 1] !== eff.moveTo) {
        pts.push(eff.moveTo);
      }
      const segs: number = Math.max(1, pts.length - 1);
      const scaled: number = p * segs;
      let seg: number = Math.floor(scaled);
      if (seg >= segs) {
        seg = segs - 1;
      }
      const local: number = Math.max(0, Math.min(1, scaled - seg));
      const a: PixelPos = this.nodeToWorld(pts[seg]);
      const b: PixelPos = this.nodeToWorld(pts[seg + 1]);
      const sm: number = local * local * (3 - 2 * local);
      const x: number = a.x + (b.x - a.x) * sm;
      const y: number = a.y + (b.y - a.y) * sm - cell * 0.55 * Math.sin(Math.PI * local);
      const hopScale: number = 1 + 0.12 * Math.sin(Math.PI * local);
      this.drawCheckerPieceAt(ctx, x, y, cell * 0.4 * hopScale, piece, 1);
      return;
    }
    const t: number = this.easeInOutCubic(p);
    const a: PixelPos = this.nodeToWorld(eff.moveFrom);
    const b: PixelPos = this.nodeToWorld(eff.moveTo);
    const x: number = a.x + (b.x - a.x) * t;
    const y: number = a.y + (b.y - a.y) * t - cell * 0.06 * Math.sin(Math.PI * t);
    const lift: number = 1 + 0.06 * Math.sin(Math.PI * t);
    if (this.vm.gameType === GameType.XIANGQI) {
      this.drawXiangqiPieceAt(ctx, x, y, cell * 0.42 * lift, piece, 1);
    } else if (this.vm.gameType === GameType.CHESS) {
      this.drawChessPieceAt(ctx, x, y, cell, piece, 1, lift);
    } else if (this.vm.gameType === GameType.GOMOKU || this.vm.gameType === GameType.GO) {
      this.drawStoneAt(ctx, x, y, cell * 0.44 * lift, piece, 1);
    }
  }

  /** 五子棋胜利收束：光带扫过（0~420ms）→ 依次消散（420~1100ms）→ 残余光晕淡出（1100~1560ms） */
  private drawEffectWin(ctx: CanvasRenderingContext2D, board: number[]): void {
    if (!this.effectHasWin()) {
      return;
    }
    const eff: BoardEffect = this.activeEffect as BoardEffect;
    const line: number[] = eff.winLine;
    const n: number = line.length;
    const el: number = this.effectElapsedMs;
    if (el >= GOMOKU_WIN_MS) {
      return;
    }
    const cell: number = this.cellSize;
    const baseRadius: number = cell * 0.44;
    const stagger: number = n > 1 ? Math.min(GOMOKU_WIN_STAGGER_MS, 300 / (n - 1)) : 0;

    // ---- 阶段 1/2：逐颗棋子（脉冲 → 消散） ----
    for (let i: number = 0; i < n; i++) {
      const node: number = line[i];
      const piece: number = node >= 0 && node < board.length ? board[node] : -1;
      if (piece < 0) {
        continue;
      }
      const pt: PixelPos = this.nodeToWorld(node);
      const delay: number = GOMOKU_WIN_BAND_MS + i * stagger;
      const local: number = el - delay;
      if (local < 0) {
        // 尚未进入消散：阶段 1 脉冲 + 经过时金色高亮环
        let pulse: number = 0;
        if (el < GOMOKU_WIN_BAND_MS) {
          const startAt: number = (n > 1 ? i / (n - 1) : 0) * (GOMOKU_WIN_BAND_MS - 200);
          const pp: number = Math.min(1, Math.max(0, (el - startAt) / 300));
          pulse = Math.sin(Math.PI * pp);
          if (pp > 0 && pp < 1) {
            const ringR: number = baseRadius * (1.04 + 0.52 * pp);
            ctx.beginPath();
            ctx.arc(pt.x, pt.y, ringR, 0, Math.PI * 2);
            ctx.strokeStyle = `rgba(255,228,150,${((1 - pp) * 0.78).toFixed(3)})`;
            ctx.lineWidth = Math.max(1, cell * 0.05);
            ctx.stroke();
          }
        }
        this.drawStoneAt(ctx, pt.x, pt.y, baseRadius * (1 + 0.12 * pulse), piece, 1);
      } else if (local < GOMOKU_WIN_PIECE_MS) {
        const t: number = local / GOMOKU_WIN_PIECE_MS;
        const s: number = 1 - 0.9 * t;
        const alpha: number = Math.max(0, 1 - t);
        const dy: number = -0.35 * cell * t;
        const rot: number = (i % 2 === 0 ? 1 : -1) * 0.5 * t;
        // 外扩光环（2 层错峰）
        const r1: number = cell * (0.46 + 1.05 * t);
        ctx.beginPath();
        ctx.arc(pt.x, pt.y + dy, r1, 0, Math.PI * 2);
        ctx.strokeStyle = `rgba(240,195,106,${((1 - t) * 0.55).toFixed(3)})`;
        ctx.lineWidth = Math.max(1, cell * 0.05);
        ctx.stroke();
        if (local > 70) {
          const t2: number = Math.min(1, (local - 70) / (GOMOKU_WIN_PIECE_MS - 70));
          if (t2 < 1) {
            const r2: number = cell * (0.36 + 0.72 * t2);
            ctx.beginPath();
            ctx.arc(pt.x, pt.y + dy, r2, 0, Math.PI * 2);
            ctx.strokeStyle = `rgba(255,244,210,${((1 - t2) * 0.38).toFixed(3)})`;
            ctx.lineWidth = Math.max(1, cell * 0.035);
            ctx.stroke();
          }
        }
        // 带旋转与上飘的消散棋子
        ctx.save();
        ctx.translate(pt.x, pt.y + dy);
        ctx.rotate(rot);
        this.drawStoneAt(ctx, 0, 0, baseRadius * Math.max(0.05, s), piece, alpha);
        ctx.restore();
        // 金 / 白碎光（每颗 5 个）
        this.drawSparkleParticles(ctx, pt.x, pt.y + dy, t, 5, node * 3.7 + i * 1.9,
          cell * 1.35, '244,203,116', '255,250,228');
      }
    }

    // ---- 阶段 1：光带扫过（按胜线顺序从第一颗到最后一颗，画在棋子之上） ----
    if (el < GOMOKU_WIN_BAND_MS + 220) {
      const first: PixelPos = this.nodeToWorld(line[0]);
      const last: PixelPos = this.nodeToWorld(line[n - 1]);
      const bandP: number = Math.min(1, Math.max(0, el / GOMOKU_WIN_BAND_MS));
      const bandAlpha: number = el > GOMOKU_WIN_BAND_MS
        ? Math.max(0, 1 - (el - GOMOKU_WIN_BAND_MS) / 220) : 1;
      const grad = ctx.createLinearGradient(first.x, first.y, last.x, last.y);
      grad.addColorStop(0, 'rgba(240,195,106,0)');
      grad.addColorStop(0.18, 'rgba(240,195,106,0.55)');
      grad.addColorStop(0.5, 'rgba(255,236,170,0.95)');
      grad.addColorStop(0.82, 'rgba(240,195,106,0.55)');
      grad.addColorStop(1, 'rgba(240,195,106,0)');
      const front: number = bandP * (n - 1);
      // 外发光层
      ctx.save();
      ctx.globalAlpha = bandAlpha * 0.30;
      ctx.strokeStyle = grad;
      ctx.lineWidth = cell * 0.42;
      for (let i: number = 0; i < n - 1; i++) {
        const frac: number = Math.min(1, Math.max(0, front - i));
        if (frac <= 0) {
          break;
        }
        const a: PixelPos = this.nodeToWorld(line[i]);
        const b: PixelPos = this.nodeToWorld(line[i + 1]);
        ctx.beginPath();
        ctx.moveTo(a.x, a.y);
        ctx.lineTo(a.x + (b.x - a.x) * frac, a.y + (b.y - a.y) * frac);
        ctx.stroke();
      }
      ctx.restore();
      // 核心亮线
      ctx.save();
      ctx.globalAlpha = bandAlpha;
      ctx.strokeStyle = grad;
      ctx.lineWidth = cell * 0.13;
      for (let i: number = 0; i < n - 1; i++) {
        const frac: number = Math.min(1, Math.max(0, front - i));
        if (frac <= 0) {
          break;
        }
        const a: PixelPos = this.nodeToWorld(line[i]);
        const b: PixelPos = this.nodeToWorld(line[i + 1]);
        ctx.beginPath();
        ctx.moveTo(a.x, a.y);
        ctx.lineTo(a.x + (b.x - a.x) * frac, a.y + (b.y - a.y) * frac);
        ctx.stroke();
      }
      ctx.restore();
    }

    // ---- 阶段 3：残余光晕淡出 + 末尾棋子柔和回归 ----
    if (el >= GOMOKU_WIN_DISSOLVE_END_MS) {
      const p3: number = Math.min(1, Math.max(0,
        (el - GOMOKU_WIN_DISSOLVE_END_MS) / (GOMOKU_WIN_MS - GOMOKU_WIN_DISSOLVE_END_MS)));
      const mid: PixelPos = this.nodeToWorld(line[Math.floor((n - 1) / 2)]);
      const glowR: number = cell * (2.6 + 1.6 * p3);
      const glow = ctx.createRadialGradient(mid.x, mid.y, cell * 0.2, mid.x, mid.y, glowR);
      glow.addColorStop(0, `rgba(255,226,150,${((1 - p3) * 0.30).toFixed(3)})`);
      glow.addColorStop(1, 'rgba(255,226,150,0)');
      ctx.beginPath();
      ctx.arc(mid.x, mid.y, glowR, 0, Math.PI * 2);
      ctx.fillStyle = glow;
      ctx.fill();
      // 末尾约 220ms 内棋子柔和回归，避免动效结束时突兀弹出
      const recover: number = Math.min(1, Math.max(0, (p3 - 0.52) / 0.48));
      if (recover > 0.001) {
        for (let i: number = 0; i < n; i++) {
          const node: number = line[i];
          const piece: number = node >= 0 && node < board.length ? board[node] : -1;
          if (piece < 0) {
            continue;
          }
          const pt: PixelPos = this.nodeToWorld(node);
          this.drawStoneAt(ctx, pt.x, pt.y, baseRadius * (0.93 + 0.07 * recover), piece, recover);
        }
      }
    }
  }

  // ---- 落子动画 ----

  /** 启动落子动画：easeOutBack 回弹缩放 + 扩散涟漪（复用/启动既有单一帧循环，不另起 timer 链） */
  private startPlaceAnim(node: number): void {
    this.animNode = node;
    this.animStartMs = Date.now();
    if (!this.loopRunning) {
      this.ensureLoop();
    }
  }

  /** 确保帧循环已启动（已有循环时不重复注册，避免多 timer 叠加） */
  private ensureLoop(): void {
    if (this.destroyed || this.loopRunning) {
      return;
    }
    this.loopRunning = true;
    this.tickAnim();
  }

  private tickAnim(): void {
    if (this.destroyed) {
      this.loopRunning = false;
      this.animTimer = -1;
      return;
    }
    const now: number = Date.now();
    const animating: boolean = this.animNode >= 0 && now - this.animStartMs < ANIM_PLACE_MS;
    if (this.animNode >= 0 && !animating) {
      this.animNode = -1;
    }
    if (this.activeEffect !== null && now - this.effectStartMs >= this.effectDurationMs) {
      this.activeEffect = null;
    }
    this.drawAll();
    const state = this.vm.getDisplayState();
    const pulsing: boolean = this.vm.legalTargets.length > 0
      || (state !== null && this.isCheckState(state));
    const fxRunning: boolean = this.activeEffect !== null;
    if (animating || fxRunning || pulsing) {
      this.animTimer = setTimeout(() => {
        this.tickAnim();
      }, (animating || fxRunning) ? 16 : 40);
    } else {
      this.animTimer = -1;
      this.loopRunning = false;
    }
  }

  /** 该点当前动画缩放系数：1.38 → 0.96 → 1.0（easeOutBack 回弹）；非动画点返回 1 */
  private animScaleFor(node: number): number {
    if (this.animNode < 0 || this.animNode !== node) {
      return 1;
    }
    const p: number = Math.min(1, Math.max(0, (Date.now() - this.animStartMs) / ANIM_PLACE_MS));
    const t: number = p - 1;
    const c1: number = 1.7;
    const c3: number = c1 + 1;
    const back: number = 1 + c3 * t * t * t + c1 * t * t;
    return 1.38 - 0.38 * back;
  }

  /** 落子涟漪配色：随棋盘主题与执子方区分（深色盘暖金/冰蓝，木纹与浅色盘朱红/湖蓝） */
  private rippleRgb(): string {
    const st: BaseGameState | null = this.vm.getDisplayState();
    const node: number = this.animNode;
    let side: number = 0;
    if (st !== null && node >= 0 && node < st.board.length) {
      const piece: number = st.board[node];
      if (this.vm.gameType === GameType.GOMOKU || this.vm.gameType === GameType.GO) {
        side = piece === 2 ? 1 : 0;
      } else if (piece >= 0) {
        side = Math.floor(piece / 16);
      }
    }
    if (this.vm.boardTheme === 'dark') {
      return side === 0 ? '255,206,120' : '130,210,255';
    }
    return side === 0 ? '224,96,64' : '56,148,214';
  }

  /** 落子涟漪：落点光晕 + 双层圆环向外扩散并淡出（第二层延迟 90ms，360ms 复用现有帧循环） */
  private drawPlaceRipple(ctx: CanvasRenderingContext2D): void {
    if (this.animNode < 0) {
      return;
    }
    const elapsed: number = Date.now() - this.animStartMs;
    const p: number = Math.min(1, Math.max(0, elapsed / ANIM_PLACE_MS));
    if (p >= 1) {
      return;
    }
    const pt: PixelPos = this.nodeToWorld(this.animNode);
    const rgb: string = this.rippleRgb();
    // 落点柔光：前 65% 时间内淡出，让普通落子有明确视觉落点
    const glowFade: number = Math.min(1, Math.max(0, 1 - p / 0.65));
    if (glowFade > 0.001) {
      const glowR: number = this.cellSize * (0.55 + 0.45 * p);
      const glow = ctx.createRadialGradient(pt.x, pt.y, 0, pt.x, pt.y, glowR);
      glow.addColorStop(0, `rgba(${rgb},${(0.24 * glowFade).toFixed(3)})`);
      glow.addColorStop(1, `rgba(${rgb},0)`);
      ctx.beginPath();
      ctx.arc(pt.x, pt.y, glowR, 0, Math.PI * 2);
      ctx.fillStyle = glow;
      ctx.fill();
    }
    // 外层
    const r1: number = this.cellSize * (0.45 + 0.78 * p);
    const a1: number = 0.56 * (1 - p);
    ctx.beginPath();
    ctx.arc(pt.x, pt.y, r1, 0, Math.PI * 2);
    ctx.strokeStyle = `rgba(${rgb},${a1.toFixed(3)})`;
    ctx.lineWidth = 2.4 / this.vm.viewScale;
    ctx.stroke();
    // 内层（延迟 90ms 形成余韵）
    const p2: number = Math.min(1, Math.max(0, (elapsed - 90) / (ANIM_PLACE_MS - 90)));
    if (elapsed > 90 && p2 < 1) {
      const r2: number = this.cellSize * (0.38 + 0.62 * p2);
      const a2: number = 0.40 * (1 - p2);
      ctx.beginPath();
      ctx.arc(pt.x, pt.y, r2, 0, Math.PI * 2);
      ctx.strokeStyle = `rgba(${rgb},${a2.toFixed(3)})`;
      ctx.lineWidth = 1.8 / this.vm.viewScale;
      ctx.stroke();
    }
  }

  /** 落子确认：待确认目标点橙色圈 */
  private drawPendingMarker(ctx: CanvasRenderingContext2D): void {
    if (this.vm.pendingTo < 0) {
      return;
    }
    const p: PixelPos = this.nodeToWorld(this.vm.pendingTo);
    ctx.strokeStyle = COLOR_PENDING;
    ctx.lineWidth = 3 / this.vm.viewScale;
    ctx.beginPath();
    ctx.arc(p.x, p.y, this.cellSize * 0.42, 0, Math.PI * 2);
    ctx.stroke();
  }

  private drawSelection(ctx: CanvasRenderingContext2D): void {
    if (this.vm.selectedNode < 0) {
      return;
    }
    const p: PixelPos = this.nodeToWorld(this.vm.selectedNode);
    const r: number = this.cellSize * 0.5;
    // 外发光（加粗柔环）
    ctx.strokeStyle = 'rgba(32,160,32,0.20)';
    ctx.lineWidth = 8 / this.vm.viewScale;
    ctx.beginPath();
    ctx.arc(p.x, p.y, r, 0, Math.PI * 2);
    ctx.stroke();
    // 主选中环
    ctx.strokeStyle = COLOR_SELECT;
    ctx.lineWidth = 3 / this.vm.viewScale;
    ctx.beginPath();
    ctx.arc(p.x, p.y, r, 0, Math.PI * 2);
    ctx.stroke();
  }
}

interface PixelPos {
  x: number;
  y: number;
}

/** 拓扑引用接口（避免组件内 import 循环，仅取行列与 toNode） */
interface BoardTopologyRef {
  rows: number;
  cols: number;
  toNode(row: number, col: number): number;
}
