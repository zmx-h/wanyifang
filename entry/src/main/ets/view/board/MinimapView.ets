// [API 23+] 小地图悬浮窗：全盘缩略 + 视口矩形 + 指哪看哪
// 位置：entry/src/main/ets/view/board/MinimapView.ets
//
// 交互（参考华为无界笔记地图窗口）：
//   1. 地图内部拖动 = 平移主视图视口（红框跟随手指）；子手势优先，
//      拖动地图时悬浮窗本体不动
//   2. 缩略图内点按（无位移）= 主视图定位到该点（指哪看哪）
//   3. 左侧蓝色“触手”把手 / 标题栏 / 地图外卡片区域拖动 = 移动悬浮窗位置
//      （@Link posX/posY 由父组件持有）
//   4. 右上角 ✕ = 关闭（vm.minimapVisible = false）
//   5. 视口外区域半透明遮罩，视口框红色描边
//   6. 父容器边界（boundW/boundH）变化时自动夹回可视区，窗口拉伸不丢失

import { GameSessionVM } from '../../viewmodel/GameSessionVM';
import { NodeLayout } from '../../core/topology/IBoardTopology';
import { GameType } from '../../core/model/GameTypes';

/** 左侧拖动把手宽 */
export const GRIP_W: number = 26;
/** 悬浮窗整体外接尺寸（含把手，供父组件与自身做边界夹取） */
export const MINIMAP_W: number = 158;
export const MINIMAP_H: number = 146;

@Component
export struct MinimapView {
  @ObjectLink @Watch('onVmChanged') vm: GameSessionVM;
  @Link posX: number;
  @Link posY: number;
  @Prop @Watch('onBoundsChange') boundW: number = 360;
  @Prop @Watch('onBoundsChange') boundH: number = 640;
  @State private mapSize: number = 118;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private context2d: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private dragStartX: number = 0;
  private dragStartY: number = 0;
  private mapDragStartX: number = 0;
  private mapDragStartY: number = 0;
  private grabDX: number = 0;
  private grabDY: number = 0;

  onVmChanged(): void {
    this.draw();
  }

  /** 父容器尺寸变化 → 把悬浮窗夹回可视区内（防窗口缩放后飘出屏幕） */
  onBoundsChange(): void {
    this.clampPos();
  }

  private clampPos(): void {
    this.posX = Math.max(0, Math.min(this.posX, this.boundW - MINIMAP_W));
    this.posY = Math.max(0, Math.min(this.posY, this.boundH - MINIMAP_H));
  }

  build() {
    Row() {
      // 左侧拖动把手（“触手”）：显眼的粗抓握区，抓这里或悬浮窗任意处均可拖动
      Column() {
        Text('⠿')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
      }
      .width(GRIP_W)
      .height(64)
      .justifyContent(FlexAlign.Center)
      .backgroundColor($r('app.color.brand_blue'))
      .borderRadius({ topLeft: 14, bottomLeft: 14 })

      // 地图卡片（轻玻璃卡片：半透明底 + 细描边 + 柔和阴影）
      Column() {
        Row() {
          Row({ space: 4 }) {
            Circle({ width: 5, height: 5 })
              .fill($r('app.color.accent'))
            Text('拖动地图')
              .fontSize(10)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_secondary'))
          }

          Blank()

          Row() {
            Text('✕')
              .fontSize(11)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_secondary'))
          }
          .width(22)
          .height(22)
          .justifyContent(FlexAlign.Center)
          .borderRadius(11)
          .backgroundColor($r('app.color.btn_plain_bg'))
          .onClick(() => {
            this.vm.minimapVisible = false;
          })
        }
        .width('100%')
        .height(24)
        .padding({ left: 8, right: 4 })

        Canvas(this.context2d)
          .width(this.mapSize)
          .height(this.mapSize)
          .borderRadius(8)
          .onReady(() => {
            this.draw();
          })
          .onClick((event: ClickEvent) => {
            this.locate(event.x, event.y);
          })
          // 地图内部拖动 = 平移视口（子手势优先，悬浮窗不跟随移动）
          .gesture(
            PanGesture({ fingers: 1, distance: 5 })
              .onActionStart((event: GestureEvent) => {
                this.mapDragStart(event);
              })
              .onActionUpdate((event: GestureEvent) => {
                this.mapDragUpdate(event);
              })
          )
      }
      .width(this.mapSize + 14)
      .backgroundColor($r('app.color.glass_bg'))
      .borderRadius({ topLeft: 4, topRight: 14, bottomLeft: 4, bottomRight: 14 })
      .border({ width: 1, color: $r('app.color.glass_border') })
    }
    .alignItems(VerticalAlign.Center)
    .shadow({ radius: 14, color: $r('app.color.shadow'), offsetY: 5 })
    .position({ x: this.posX, y: this.posY })
    // 地图外的把手/标题栏/卡片边缘拖动 = 移动悬浮窗；
    // 地图画布内部有独立的视口拖动手势（子手势优先），不会走到这里
    .gesture(
      PanGesture({ fingers: 1, distance: 5 })
        .onActionStart(() => {
          this.dragStartX = this.posX;
          this.dragStartY = this.posY;
        })
        .onActionUpdate((event: GestureEvent) => {
          const nx: number = this.dragStartX + event.offsetX;
          const ny: number = this.dragStartY + event.offsetY;
          this.posX = Math.max(0, Math.min(nx, this.boundW - MINIMAP_W));
          this.posY = Math.max(0, Math.min(ny, this.boundH - MINIMAP_H));
        })
    )
  }

  // ---- 交互 ----

  /** 指哪看哪：把主视图定位到缩略图上的点 */
  private locate(x: number, y: number): void {
    const pad: number = 7;
    const ds: number = this.mapSize - pad * 2;
    if (ds <= 0) {
      return;
    }
    let nx: number = (x - pad) / ds;
    let ny: number = (y - pad) / ds;
    nx = nx < 0 ? 0 : (nx > 1 ? 1 : nx);
    ny = ny < 0 ? 0 : (ny > 1 ? 1 : ny);
    // 全览态下点击小地图自动放大，让"指哪看哪"立即生效
    if (this.vm.viewScale < 1.5) {
      this.vm.setViewport(0, 0, 2);
    }
    this.vm.centerViewportOn(nx, ny);
    this.draw();
  }

  /** 地图内拖动开始：视口内按下 = 相对拖动；视口外/全览态按下 = 跳到该点再跟随 */
  private mapDragStart(event: GestureEvent): void {
    let lx: number = this.mapSize / 2;
    let ly: number = this.mapSize / 2;
    if (event.fingerList.length > 0) {
      lx = event.fingerList[0].localX;
      ly = event.fingerList[0].localY;
    }
    this.mapDragStartX = lx;
    this.mapDragStartY = ly;
    const nx: number = this.toMapX(lx);
    const ny: number = this.toMapY(ly);
    // 全览态（或轻微缩放）先放大到 2x 并落到按下点，拖动立即生效
    if (this.vm.viewScale < 1.5) {
      this.vm.setViewport(nx - 0.25, ny - 0.25, 2);
      this.grabDX = 0;
      this.grabDY = 0;
      this.draw();
      return;
    }
    const span: number = 1 / this.vm.viewScale;
    const inRect: boolean = nx >= this.vm.viewOffsetX && nx <= this.vm.viewOffsetX + span
      && ny >= this.vm.viewOffsetY && ny <= this.vm.viewOffsetY + span;
    if (inRect) {
      // 按在视口框内：记住抓取偏移，红框与手指 1:1 跟随
      this.grabDX = nx - (this.vm.viewOffsetX + span / 2);
      this.grabDY = ny - (this.vm.viewOffsetY + span / 2);
    } else {
      // 按在视口框外：视口中心直接跳到按下点
      this.vm.centerViewportOn(nx, ny);
      this.grabDX = 0;
      this.grabDY = 0;
    }
    this.draw();
  }

  /** 地图内拖动更新：视口中心跟随手指（保持按下时的抓取偏移） */
  private mapDragUpdate(event: GestureEvent): void {
    const nx: number = this.toMapX(this.mapDragStartX + event.offsetX);
    const ny: number = this.toMapY(this.mapDragStartY + event.offsetY);
    this.vm.centerViewportOn(nx - this.grabDX, ny - this.grabDY);
    this.draw();
  }

  /** 画布 x 坐标 → 地图归一化 x（0~1，越界钳制） */
  private toMapX(lx: number): number {
    const pad: number = 7;
    const ds: number = this.mapSize - pad * 2;
    let nx: number = ds > 0 ? (lx - pad) / ds : 0.5;
    nx = nx < 0 ? 0 : (nx > 1 ? 1 : nx);
    return nx;
  }

  /** 画布 y 坐标 → 地图归一化 y（0~1，越界钳制） */
  private toMapY(ly: number): number {
    const pad: number = 7;
    const ds: number = this.mapSize - pad * 2;
    let ny: number = ds > 0 ? (ly - pad) / ds : 0.5;
    ny = ny < 0 ? 0 : (ny > 1 ? 1 : ny);
    return ny;
  }

  // ---- 绘制 ----

  private draw(): void {
    const ctx = this.context2d;
    const topology = this.vm.topology;
    const state = this.vm.getDisplayState();
    if (topology === null || state === null) {
      return;
    }
    const pad: number = 7;
    const ds: number = this.mapSize - pad * 2;
    ctx.clearRect(0, 0, this.mapSize, this.mapSize);

    // 棋盘底
    ctx.fillStyle = '#D8B88A';
    ctx.fillRect(pad, pad, ds, ds);

    // 网格缩略
    ctx.strokeStyle = 'rgba(138,106,66,0.4)';
    ctx.lineWidth = 0.5;
    const rows: number = topology.rows;
    const cols: number = topology.cols;
    for (let r: number = 0; r < rows; r++) {
      const y: number = pad + (rows > 1 ? r / (rows - 1) : 0.5) * ds;
      ctx.beginPath();
      ctx.moveTo(pad, y);
      ctx.lineTo(pad + ds, y);
      ctx.stroke();
    }
    for (let c: number = 0; c < cols; c++) {
      const x: number = pad + (cols > 1 ? c / (cols - 1) : 0.5) * ds;
      ctx.beginPath();
      ctx.moveTo(x, pad);
      ctx.lineTo(x, pad + ds);
      ctx.stroke();
    }

    // 棋子点
    const isXiangqi: boolean = this.vm.gameType === GameType.XIANGQI;
    const isChess: boolean = this.vm.gameType === GameType.CHESS;
    const dotR: number = Math.max(1.4, ds / Math.max(rows, cols) * 0.34);
    for (let node: number = 0; node < state.board.length; node++) {
      const piece: number = state.board[node];
      if (piece < 0) {
        continue;
      }
      let x: number = 0;
      let y: number = 0;
      if (isChess) {
        // 国象棋子落在格子中心
        const r: number = Math.floor(node / cols);
        const c: number = node % cols;
        x = pad + (c + 0.5) / cols * ds;
        y = pad + (r + 0.5) / rows * ds;
      } else {
        const layout: NodeLayout = topology.getLayout(node);
        x = pad + layout.x * ds;
        y = pad + layout.y * ds;
      }
      ctx.beginPath();
      ctx.arc(x, y, dotR, 0, Math.PI * 2);
      if (isXiangqi) {
        ctx.fillStyle = piece >= 16 ? '#2B2B2B' : '#B33A2B';
      } else if (isChess) {
        ctx.fillStyle = piece >= 16 ? '#1A1A1A' : '#FFFFFF';
      } else {
        ctx.fillStyle = piece === 1 ? '#262626' : '#F5F0E8';
      }
      ctx.fill();
    }

    // 视口矩形 + 外部遮罩
    const span: number = 1 / this.vm.viewScale;
    const vx: number = pad + this.vm.viewOffsetX * ds;
    const vy: number = pad + this.vm.viewOffsetY * ds;
    const vw: number = span * ds;
    ctx.fillStyle = 'rgba(0,0,0,0.16)';
    ctx.fillRect(pad, pad, ds, vy - pad);                          // 上
    ctx.fillRect(pad, vy + vw, ds, pad + ds - (vy + vw));          // 下
    ctx.fillRect(pad, vy, vx - pad, vw);                           // 左
    ctx.fillRect(vx + vw, vy, pad + ds - (vx + vw), vw);           // 右
    ctx.strokeStyle = '#E04040';
    ctx.lineWidth = 1.5;
    ctx.strokeRect(vx, vy, vw, vw);
    // 视口红框四角 L 形角标
    const corner: number = Math.min(12, Math.max(4, vw * 0.32));
    ctx.lineWidth = 2.6;
    ctx.beginPath();
    ctx.moveTo(vx, vy + corner);
    ctx.lineTo(vx, vy);
    ctx.lineTo(vx + corner, vy);
    ctx.moveTo(vx + vw - corner, vy);
    ctx.lineTo(vx + vw, vy);
    ctx.lineTo(vx + vw, vy + corner);
    ctx.moveTo(vx + vw, vy + vw - corner);
    ctx.lineTo(vx + vw, vy + vw);
    ctx.lineTo(vx + vw - corner, vy + vw);
    ctx.moveTo(vx + corner, vy + vw);
    ctx.lineTo(vx, vy + vw);
    ctx.lineTo(vx, vy + vw - corner);
    ctx.stroke();
  }
}
