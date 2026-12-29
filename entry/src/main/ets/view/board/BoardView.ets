// [API 23+] 通用棋盘渲染组件：视口缩放平移 + 点击命中 + 多棋种绘制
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

import { GameSessionVM } from '../../viewmodel/GameSessionVM';
import { GomokuRules } from '../../core/rules/gomoku/GomokuRules';
import { NodeLayout } from '../../core/topology/IBoardTopology';
import { GameType } from '../../core/model/GameTypes';
import type { BaseGameState, XiangqiState, ChessState } from '../../core/model/GameState';

const COLOR_LAST_MOVE: string = '#E04040';
const COLOR_LEGAL_HINT: string = '#4080E0';
const COLOR_SELECT: string = '#20A020';
const COLOR_PENDING: string = '#FF9800';
const ANIM_PLACE_MS: number = 260; // 落子动画时长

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
  private loopRunning: boolean = false; // 帧循环是否在跑（落子动画 / 合法点与将军呼吸共用）
  private destroyed: boolean = false;
  private prevLastNode: number = -1;  // 上一帧最后一手位置（触发动画用）
  private prevLastPiece: number = -1;

  aboutToAppear(): void {
    this.destroyed = false;
    this.recalcMetrics();
  }

  aboutToDisappear(): void {
    this.destroyed = true;
    if (this.animTimer >= 0) {
      clearTimeout(this.animTimer);
      this.animTimer = -1;
    }
    this.loopRunning = false;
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
    // 最后一手发生变化（新落子/撤销重做/复盘步进）→ 触发落子动画
    const lastNode: number = this.vm.getDisplayLastMove();
    if (lastNode >= 0 && state.board[lastNode] >= 0
      && this.animNode !== lastNode
      && (lastNode !== this.prevLastNode || state.board[lastNode] !== this.prevLastPiece)) {
      this.startPlaceAnim(lastNode);
    }
    this.prevLastNode = lastNode;
    this.prevLastPiece = lastNode >= 0 ? state.board[lastNode] : -1;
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
      this.drawXiangqiPieces(ctx, state.board);
    } else if (this.vm.gameType === GameType.CHESS) {
      this.drawChessBoard(ctx, topology as BoardTopologyRef);
      this.drawChessPieces(ctx, state.board);
    } else if (this.vm.gameType === GameType.CHINESE_CHECKERS) {
      this.drawCheckersBoard(ctx, state.board);
    } else {
      this.drawStars(ctx, topology);
      this.drawStones(ctx, state.board);
    }
    this.drawCheckHalo(ctx, state);
    this.drawLegalHints(ctx);
    this.drawPlaceRipple(ctx);
    this.drawLastMoveMarker(ctx);
    this.drawSelection(ctx);
    this.drawPendingMarker(ctx);

    ctx.restore();

    // 合法落点呼吸 / 将军光环 / 落子动画共用同一帧循环，销毁时统一清理
    if (this.animNode >= 0 || this.vm.legalTargets.length > 0 || this.isCheckState(state)) {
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

  private drawStones(ctx: CanvasRenderingContext2D, board: number[]): void {
    const baseRadius: number = this.cellSize * 0.44;
    for (let node: number = 0; node < board.length; node++) {
      const stone: number = board[node];
      if (stone < 0) {
        continue;
      }
      const p: PixelPos = this.nodeToWorld(node);
      const radius: number = baseRadius * this.animScaleFor(node);
      // 投影（向下偏移，上缘被棋子遮挡形成底缘阴影）
      ctx.beginPath();
      ctx.arc(p.x, p.y + radius * 0.12, radius, 0, Math.PI * 2);
      ctx.fillStyle = 'rgba(0,0,0,0.16)';
      ctx.fill();
      // 主体：径向渐变（左上受光）
      const grad = ctx.createRadialGradient(
        p.x - radius * 0.35, p.y - radius * 0.4, radius * 0.06,
        p.x, p.y, radius);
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
      ctx.arc(p.x, p.y, radius, 0, Math.PI * 2);
      ctx.fillStyle = grad;
      ctx.fill();
      ctx.strokeStyle = stone === GomokuRules.BLACK ? '#000000' : '#B8AE9C';
      ctx.lineWidth = 1 / this.vm.viewScale;
      ctx.stroke();
      // 高光点
      ctx.beginPath();
      ctx.arc(p.x - radius * 0.32, p.y - radius * 0.36, radius * 0.18, 0, Math.PI * 2);
      ctx.fillStyle = stone === GomokuRules.BLACK
        ? 'rgba(255,255,255,0.32)' : 'rgba(255,255,255,0.85)';
      ctx.fill();
    }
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

  /** 象棋棋子：渐变圆底 + 内圈 + 汉字 */
  private drawXiangqiPieces(ctx: CanvasRenderingContext2D, board: number[]): void {
    const baseRadius: number = this.cellSize * 0.42;
    for (let node: number = 0; node < board.length; node++) {
      const piece: number = board[node];
      if (piece < 0) {
        continue;
      }
      const side: number = piece >= 16 ? 1 : 0;
      const type: number = piece % 16;
      const p: PixelPos = this.nodeToWorld(node);
      const radius: number = baseRadius * this.animScaleFor(node);
      const inkColor: string = side === 0 ? '#B33A2B' : '#2B2B2B';
      // 投影
      ctx.beginPath();
      ctx.arc(p.x, p.y + radius * 0.1, radius, 0, Math.PI * 2);
      ctx.fillStyle = 'rgba(0,0,0,0.15)';
      ctx.fill();
      // 渐变圆底（左上受光，仿木质凸面）
      const grad = ctx.createRadialGradient(
        p.x - radius * 0.3, p.y - radius * 0.35, radius * 0.1,
        p.x, p.y, radius);
      grad.addColorStop(0, '#FFFCF0');
      grad.addColorStop(0.65, '#F6EEDB');
      grad.addColorStop(1, '#E3D7BC');
      ctx.beginPath();
      ctx.arc(p.x, p.y, radius, 0, Math.PI * 2);
      ctx.fillStyle = grad;
      ctx.fill();
      ctx.strokeStyle = inkColor;
      ctx.lineWidth = 1.5 / this.vm.viewScale;
      ctx.stroke();
      ctx.beginPath();
      ctx.arc(p.x, p.y, radius * 0.82, 0, Math.PI * 2);
      ctx.lineWidth = 1 / this.vm.viewScale;
      ctx.stroke();
      ctx.fillStyle = inkColor;
      ctx.font = `${Math.floor(radius * 1.2)}px sans-serif`;
      ctx.textAlign = 'center';
      ctx.textBaseline = 'middle';
      ctx.fillText(this.xiangqiPieceName(side, type), p.x, p.y + radius * 0.06);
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

  /** 国象棋子：Unicode 实心符号（白棋白填充深描边带投影，黑棋黑填充） */
  private drawChessPieces(ctx: CanvasRenderingContext2D, board: number[]): void {
    const cell: number = this.cellSize;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    for (let node: number = 0; node < board.length; node++) {
      const piece: number = board[node];
      if (piece < 0) {
        continue;
      }
      const side: number = piece >= 16 ? 1 : 0;
      const type: number = piece % 16;
      const p: PixelPos = this.nodeToWorld(node);
      const glyph: string = this.chessGlyph(type);
      const k: number = this.animScaleFor(node);
      ctx.font = `${Math.floor(cell * 0.8 * k)}px sans-serif`;
      if (side === 0) {
        ctx.shadowColor = 'rgba(0,0,0,0.4)';
        ctx.shadowBlur = 2;
        ctx.shadowOffsetY = 1;
        ctx.fillStyle = '#FFFFFF';
        ctx.strokeStyle = '#2B2B2B';
        ctx.lineWidth = 1.4 / this.vm.viewScale;
        ctx.strokeText(glyph, p.x, p.y + cell * 0.04);
        ctx.fillText(glyph, p.x, p.y + cell * 0.04);
        ctx.shadowBlur = 0;
        ctx.shadowOffsetY = 0;
      } else {
        ctx.fillStyle = '#1A1A1A';
        ctx.fillText(glyph, p.x, p.y + cell * 0.04);
      }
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
    const colors: string[] = ['#2F6FB2', '#D9534F', '#4E9A51', '#C9A227', '#8E5BB5', '#2FA3A3'];
    const basePieceR: number = this.cellSize * 0.4;
    for (let i: number = 0; i < board.length; i++) {
      const piece: number = board[i];
      if (piece < 0) {
        continue;
      }
      const side: number = Math.floor(piece / 16);
      const p: PixelPos = this.nodeToWorld(i);
      const pieceR: number = basePieceR * this.animScaleFor(i);
      // 投影
      ctx.beginPath();
      ctx.arc(p.x, p.y + pieceR * 0.12, pieceR, 0, Math.PI * 2);
      ctx.fillStyle = 'rgba(0,0,0,0.16)';
      ctx.fill();
      // 主体
      ctx.beginPath();
      ctx.arc(p.x, p.y, pieceR, 0, Math.PI * 2);
      ctx.fillStyle = colors[side % colors.length];
      ctx.fill();
      ctx.strokeStyle = 'rgba(0,0,0,0.35)';
      ctx.lineWidth = 1 / this.vm.viewScale;
      ctx.stroke();
      // 渐变高光（左上受光）
      const hl = ctx.createRadialGradient(
        p.x - pieceR * 0.3, p.y - pieceR * 0.35, pieceR * 0.05,
        p.x, p.y, pieceR);
      hl.addColorStop(0, 'rgba(255,255,255,0.55)');
      hl.addColorStop(0.45, 'rgba(255,255,255,0.12)');
      hl.addColorStop(1, 'rgba(255,255,255,0)');
      ctx.beginPath();
      ctx.arc(p.x, p.y, pieceR, 0, Math.PI * 2);
      ctx.fillStyle = hl;
      ctx.fill();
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

  // ---- 落子动画 ----

  /** 启动落子动画：easeOutBack 回弹缩放 + 扩散涟漪 */
  private startPlaceAnim(node: number): void {
    this.animNode = node;
    this.animStartMs = Date.now();
    if (this.animTimer >= 0) {
      clearTimeout(this.animTimer);
      this.animTimer = -1;
    }
    this.loopRunning = false;
    this.ensureLoop();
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
    this.drawAll();
    const state = this.vm.getDisplayState();
    const pulsing: boolean = this.vm.legalTargets.length > 0
      || (state !== null && this.isCheckState(state));
    if (animating || pulsing) {
      this.animTimer = setTimeout(() => {
        this.tickAnim();
      }, animating ? 16 : 40);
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

  /** 落子涟漪：双层圆环向外扩散并淡出（第二层延迟 70ms 形成余韵） */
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
    // 外层
    const r1: number = this.cellSize * (0.45 + 0.62 * p);
    const a1: number = 0.48 * (1 - p);
    ctx.beginPath();
    ctx.arc(pt.x, pt.y, r1, 0, Math.PI * 2);
    ctx.strokeStyle = `rgba(224,64,64,${a1.toFixed(3)})`;
    ctx.lineWidth = 2.2 / this.vm.viewScale;
    ctx.stroke();
    // 内层（延迟）
    const p2: number = Math.min(1, Math.max(0, (elapsed - 70) / ANIM_PLACE_MS));
    if (elapsed > 70 && p2 < 1) {
      const r2: number = this.cellSize * (0.38 + 0.52 * p2);
      const a2: number = 0.34 * (1 - p2);
      ctx.beginPath();
      ctx.arc(pt.x, pt.y, r2, 0, Math.PI * 2);
      ctx.strokeStyle = `rgba(224,64,64,${a2.toFixed(3)})`;
      ctx.lineWidth = 1.6 / this.vm.viewScale;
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
