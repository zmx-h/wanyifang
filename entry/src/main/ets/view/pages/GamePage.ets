// [API 23+] 对局页：棋盘 + 玻璃状态栏 + 分层操作栏 + 小地图 + 全屏 + 卡片化复盘 + 宽屏侧栏
// 位置：entry/src/main/ets/view/pages/GamePage.ets
// 布局自适应：窄屏（手机竖屏）上下排布；宽屏（平板/折叠屏展开/横屏）
// 左棋盘 + 右侧信息栏，onAreaChange 动态切换，不丢局。
// 视觉升级：轻玻璃拟态状态胶囊、主次分明的操作按钮、复盘进度胶囊与步数列表高亮；业务逻辑与回调保持不变。

import { GameSessionVM } from '../../viewmodel/GameSessionVM';
import { SessionCarrier } from '../../viewmodel/SessionCarrier';
import { BoardView } from '../board/BoardView';
import { MinimapView, MINIMAP_W, MINIMAP_H } from '../board/MinimapView';
import { GameStatus, GameType, type GameConfig } from '../../core/model/GameTypes';
import type { XiangqiState, ChessState } from '../../core/model/GameState';
import { ArchiveService } from '../../data/ArchiveService';
import { SettingsStore } from '../../data/SettingsStore';
import { QrCodeService } from '../../data/QrCodeService';
import { encodeJoinTicket, type JoinTicket } from '../../core/net/JoinTicket';
import { image } from '@kit.ImageKit';
import { promptAction } from '@kit.ArkUI';
import {
  DUR_BASE, DUR_PRESS, PRESS_SCALE,
  RADIUS_CARD, RADIUS_DIALOG, SPACE_SM, gameFullName, sideDotColor
} from '../theme/DesignTokens';

const WIDE_BREAKPOINT: number = 600; // vp，折叠屏展开/平板阈值

@Component
export struct GamePage {
  @Consume('pathStack') pathStack: NavPathStack;
  @State vm: GameSessionVM | null = null;
  @State showExitDialog: boolean = false;
  @State showInviteDialog: boolean = false;

  build() {
    NavDestination() {
      if (this.vm !== null) {
        GameContent({ vm: this.vm, showExitDialog: $showExitDialog, showInviteDialog: $showInviteDialog })
      } else {
        Column() {
          Text('对局加载中…')
            .fontColor($r('app.color.text_secondary'))
        }
      }
    }
    .onReady((ctx: NavDestinationContext) => {
      if (ctx.pathInfo.param instanceof GameSessionVM) {
        this.vm = ctx.pathInfo.param;
      } else {
        const carried: GameSessionVM | null = SessionCarrier.get();
        if (carried !== null) {
          this.vm = carried;
        }
      }
    })
    // 侧滑/返回键拦截：全屏先退全屏；弹窗先关弹窗；进行中已落子弹确认；其余存档后正常返回
    .onBackPressed(() => {
      const vm: GameSessionVM | null = this.vm;
      if (vm === null) {
        return false;
      }
      if (vm.isFullscreen) {
        vm.toggleFullscreen();
        return true;
      }
      if (this.showInviteDialog) {
        this.showInviteDialog = false;
        return true;
      }
      if (this.showExitDialog) {
        this.showExitDialog = false;
        return true;
      }
      if (vm.state !== null && vm.state.status === GameStatus.PLAYING
        && vm.moves.length > 0) {
        this.showExitDialog = true;
        return true;
      }
      if (vm.moves.length > 0) {
        ArchiveService.getInstance().saveCurrent(vm);
      }
      return false;
    })
    .hideTitleBar(true)
  }
}

/** 将军警示胶囊：独立小组件，仅自身呼吸缩放，销毁时清理定时器 */
@Component
struct CheckPill {
  @State on: boolean = false;
  private timer: number = -1;

  aboutToAppear(): void {
    this.timer = setInterval(() => {
      this.on = !this.on;
    }, 650);
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  build() {
    Row({ space: 4 }) {
      Circle({ width: 6, height: 6 })
        .fill($r('app.color.danger'))
      Text('将军！')
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.danger'))
    }
    .padding({ left: 8, right: 8, top: 3, bottom: 3 })
    .borderRadius(10)
    .backgroundColor('rgba(208,64,64,0.14)')
    .opacity(this.on ? 1 : 0.62)
    .scale({ x: this.on ? 1.04 : 1, y: this.on ? 1.04 : 1 })
    .animation({ duration: 650, curve: Curve.EaseInOut })
  }
}

@Component
struct GameContent {
  @ObjectLink vm: GameSessionVM;
  @Consume('pathStack') pathStack: NavPathStack;
  @State showMoveList: boolean = true;
  @State minimapX: number = 0;
  @State minimapY: number = 0;
  @State minimapPlaced: boolean = false;
  @State pageWidth: number = 360;
  @State pageHeight: number = 640;
  @State pressedKey: string = '';
  @Link showExitDialog: boolean;
  /** 主机邀请二维码弹窗（与 GamePage 共享，返回键可先关弹窗） */
  @Link @Watch('onInviteDialogChange') showInviteDialog: boolean;
  @State qrCode: image.PixelMap | null = null;
  @State qrLoading: boolean = false;
  @State inviteAddr: string = '';
  /** 邀请弹窗会话令牌：关闭/重开后异步生成结果不再回写，防止泄漏与串台 */
  private inviteToken: number = 0;
  private autoPlayTimer: number = -1;

  aboutToAppear(): void {
    // 注入自动保存钩子：落子/撤销/重做/认输后节流存档（受设置 autoSave 开关控制）
    this.vm.autoSaveHook = (v: GameSessionVM): void => {
      ArchiveService.getInstance().scheduleAuto(v);
    };
  }

  aboutToDisappear(): void {
    this.stopAutoPlay();
    // 邀请弹窗清理：令牌失效 + 释放 PixelMap，避免页面销毁后异步回写
    this.inviteToken++;
    this.qrLoading = false;
    this.releaseQr();
    this.vm.autoSaveHook = null;
    ArchiveService.getInstance().flushAuto();
    // 联机对局：离开对局页即断开（停 UDP 广播 + 断 TCP）
    this.vm.closeRemote();
  }

  private isWide(): boolean {
    return this.pageWidth >= WIDE_BREAKPOINT;
  }

  /** 宽屏右侧信息栏宽度：随窗口宽度 252~340vp 自适应 */
  private panelWidth(): number {
    return Math.min(340, Math.max(252, Math.round(this.pageWidth * 0.3)));
  }

  /** 窄屏棋盘边长：受宽高双约束，给状态条与下方滚动操作区留足空间，绝不与按钮重叠 */
  private narrowBoardSize(): number {
    const w: number = this.pageWidth - 24;
    const h: number = this.pageHeight - 280;
    return Math.max(140, Math.min(w, h));
  }

  private startAutoPlay(): void {
    this.stopAutoPlay();
    const interval: number = SettingsStore.getInstance().get().replaySpeedMs;
    this.vm.replayAutoPlay = true;
    this.autoPlayTimer = setInterval(() => {
      const ok: boolean = this.vm.replayNext();
      if (!ok) {
        this.stopAutoPlay();
      }
    }, interval);
  }

  private stopAutoPlay(): void {
    if (this.autoPlayTimer >= 0) {
      clearInterval(this.autoPlayTimer);
      this.autoPlayTimer = -1;
    }
    this.vm.replayAutoPlay = false;
  }

  /** 返回主页：进行中且已落子的局先弹窗确认（保存/不保存），其余直接返回 */
  private goHome(): void {
    if (this.vm.state !== null && this.vm.state.status === GameStatus.PLAYING
      && this.vm.moves.length > 0) {
      this.showExitDialog = true;
      return;
    }
    if (this.vm.moves.length > 0) {
      ArchiveService.getInstance().saveCurrent(this.vm);
    }
    this.pathStack.pop();
  }

  /** 手动保存当前进度 */
  private saveNow(): void {
    const ok: boolean = ArchiveService.getInstance().saveCurrent(this.vm);
    promptAction.showToast({ message: ok ? '已保存当前进度' : '保存失败' });
  }

  /** 打开历史对局列表 */
  private openHistory(): void {
    this.pathStack.pushPathByName('HistoryPage', null);
  }

  // ---- 展示辅助（纯读取，不改业务状态） ----

  /** 当前走子方是否被将军（象棋/国象状态字段；其余棋种 false） */
  private inCheckNow(): boolean {
    const st = this.vm.state;
    if (st === null || st.status !== GameStatus.PLAYING) {
      return false;
    }
    if (this.vm.gameType === GameType.XIANGQI) {
      return (st as XiangqiState).inCheck;
    }
    if (this.vm.gameType === GameType.CHESS) {
      return (st as ChessState).inCheck;
    }
    return false;
  }

  private sideColor(): string {
    const st = this.vm.state;
    const side: number = st !== null ? st.sideToMove : 0;
    return sideDotColor(this.vm.gameType, side);
  }

  private statusLine(): string {
    if (this.vm.replayActive) {
      return `复盘 ${this.vm.replayCursor}/${this.vm.getReplayTotal()} 手`;
    }
    if (this.inCheckNow()) {
      return this.vm.statusText.replace(' · 将军！', '');
    }
    return this.vm.statusText;
  }

  private canResign(): boolean {
    if (this.vm.isRemote()) {
      return this.vm.remoteConnected && !this.vm.replayActive;
    }
    return this.vm.state !== null && this.vm.state.status === GameStatus.PLAYING
      && !this.vm.replayActive;
  }

  private canReplay(): boolean {
    return this.vm.moves.length > 0 && !this.vm.replayActive && !this.vm.isRemote();
  }

  private undoLabel(): string {
    if (this.vm.undoLimit < 0) {
      return '撤销 ∞';
    }
    return `撤销 ${this.vm.getRemainingUndo()}/${this.vm.undoLimit}`;
  }

  private onPress(key: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      this.pressedKey = key;
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.pressedKey = '';
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.vm.isFullscreen) {
        Stack({ alignContent: Alignment.Center }) {
          BoardView({ vm: this.vm })
            .width('100%')
            .height('100%')
        }
        .width('100%')
        .height('100%')
      } else if (this.isWide()) {
        // 宽屏（平板/折叠屏展开/横屏）：左棋盘 + 右侧信息栏
        Row({ space: 12 }) {
          Column() {
            BoardView({ vm: this.vm })
              .width('100%')
              .height('100%')
          }
          .layoutWeight(1)
          .height('100%')

          Scroll() {
            Column({ space: 10 }) {
              this.StatusBar()
              this.RemoteBar()
              this.ConfirmBar()
              this.ReplayBar()
              this.ActionBar()
              this.MoveListPanel()
            }
            .width(this.panelWidth() - 12)
            .padding(12)
            .borderRadius(20)
            .backgroundColor($r('app.color.glass_bg'))
            .border({ width: 1, color: $r('app.color.glass_border') })
            .shadow({ radius: 16, color: $r('app.color.shadow'), offsetY: 6 })
          }
          .scrollBar(BarState.Off)
          .width(this.panelWidth())
          .height('100%')
        }
        .width('100%')
        .height('100%')
        .padding(12)
      } else {
        // 窄屏（手机竖屏 / 小窗）：棋盘固定在上方，下方操作区独立滚动，
        // 滚动不与棋盘拖动手势争抢，历史步数永远在屏幕内可达
        Column({ space: 10 }) {
          this.StatusBar()
          this.RemoteBar()
          this.ConfirmBar()
          BoardView({ vm: this.vm })
            .width(this.narrowBoardSize())
            .height(this.narrowBoardSize())

          Scroll() {
            Column({ space: 10 }) {
              this.ReplayBar()
              this.ActionBar()
              if (this.showMoveList) {
                this.MoveListPanel()
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Center)
          }
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
          .layoutWeight(1)
          .width('100%')
        }
        .width('100%')
        .height('100%')
        .padding(12)
        .alignItems(HorizontalAlign.Center)
      }

      // 小地图悬浮窗（普通与全屏都显示）
      if (this.vm.minimapVisible) {
        MinimapView({
          vm: this.vm,
          posX: $minimapX,
          posY: $minimapY,
          boundW: this.pageWidth,
          boundH: this.pageHeight
        })
      }

      // 全屏退出按钮（玻璃胶囊）
      if (this.vm.isFullscreen) {
        Row({ space: 6 }) {
          Text('⤢')
            .fontSize(12)
            .fontColor('#FFFFFF')
          Text('退出全屏')
            .fontSize(12)
            .fontColor('#FFFFFF')
        }
        .padding({ left: 14, right: 14, top: 8, bottom: 8 })
        .borderRadius(18)
        .backgroundColor($r('app.color.glass_bg'))
        .border({ width: 1, color: $r('app.color.glass_border') })
        .shadow({ radius: 12, color: 'rgba(0,0,0,0.25)', offsetY: 4 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
        .position({ x: 12, y: 12 })
        .onClick(() => {
          this.vm.toggleFullscreen();
        })
      }

      // 退出确认弹窗（进行中对局返回主页时）
      if (this.showExitDialog) {
        // 半透明遮罩：点击空白关闭并留在对局
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('rgba(0,0,0,0.48)')
          .transition(TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut }))
          .onClick(() => {
            this.showExitDialog = false;
          })

        Column() {
          this.ExitDialog()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.None)
      }

      // 邀请二维码弹窗（主机联机中点击联机条「邀请」；非主机不显示）
      if (this.showInviteDialog && this.vm.remoteRole === 'host') {
        // 半透明遮罩：点击空白关闭弹窗
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('rgba(0,0,0,0.48)')
          .transition(TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut }))
          .onClick(() => {
            this.closeInvite();
          })

        Column() {
          this.InviteDialog()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
    .linearGradient({
      angle: 165,
      colors: [[$r('app.color.bg_grad_start'), 0], [$r('app.color.bg_grad_end'), 1]]
    })
    .backgroundColor($r('app.color.page_bg'))
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const w: number = Number(newArea.width);
      const h: number = Number(newArea.height);
      if (!(w > 0) || !(h > 0)) {
        return;
      }
      this.pageWidth = w;
      this.pageHeight = h;
      if (!this.minimapPlaced) {
        this.minimapX = Math.max(0, w - MINIMAP_W - 8);
        this.minimapY = Math.max(0, h - MINIMAP_H - 12);
        this.minimapPlaced = true;
      } else {
        // 窗口尺寸/比例变化后把小地图夹回可视区内，防止“消失”在屏幕外
        this.minimapX = Math.max(0, Math.min(this.minimapX, w - MINIMAP_W));
        this.minimapY = Math.max(0, Math.min(this.minimapY, h - MINIMAP_H));
      }
    })
  }

  /** 顶栏：玻璃胶囊状态区（执子方色点 + 手数状态 + 将军警示）+ 撤销配额 + 保存/⋯ */
  @Builder
  StatusBar() {
    Row({ space: SPACE_SM }) {
      // 状态主区
      Row({ space: 10 }) {
        Stack({ alignContent: Alignment.Center }) {
          Circle({ width: 22, height: 22 })
            .fill($r('app.color.surface_2'))
          Circle({ width: 12, height: 12 })
            .fill(this.sideColor())
            .stroke($r('app.color.hairline'))
            .strokeWidth(1)
        }
        .width(22)
        .height(22)

        Column({ space: 2 }) {
          Text(this.vm.displayName)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 6 }) {
            Text(this.statusLine())
              .fontSize(12)
              .fontColor(this.vm.state !== null && this.vm.state.status !== GameStatus.PLAYING
                ? $r('app.color.danger') : $r('app.color.text_secondary'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (this.inCheckNow()) {
              CheckPill()
            }
          }
          .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .layoutWeight(1)

      // 右侧：撤销配额胶囊 + 保存 + ⋯
      Row({ space: 6 }) {
        Text(this.undoLabel())
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_secondary'))
          .fontFamily('monospace')
          .maxLines(1)
          .padding({ left: 9, right: 9, top: 6, bottom: 6 })
          .borderRadius(14)
          .backgroundColor($r('app.color.surface_2'))
          .border({ width: 1, color: $r('app.color.hairline') })

        // 进行中棋局：显式手动保存进度按钮（alongside ⋯ 菜单）
        if (this.vm.state !== null && this.vm.state.status === GameStatus.PLAYING
          && this.vm.moves.length > 0) {
          Row() {
            Text('💾')
              .fontSize(15)
          }
          .width(40)
          .height(40)
          .justifyContent(FlexAlign.Center)
          .borderRadius(20)
          .backgroundColor($r('app.color.accent_bg'))
          .border({ width: 1, color: $r('app.color.hairline') })
          .scale({ x: this.pressedKey === 'save' ? PRESS_SCALE : 1, y: this.pressedKey === 'save' ? PRESS_SCALE : 1 })
          .animation({ duration: DUR_PRESS, curve: Curve.EaseOut })
          .onTouch((event: TouchEvent) => { this.onPress('save', event); })
          .onClick(() => {
            this.saveNow();
          })
        }
        Row() {
          Text('⋯')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.btn_plain_text'))
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .borderRadius(20)
        .backgroundColor($r('app.color.btn_plain_bg'))
        .scale({ x: this.pressedKey === 'more' ? PRESS_SCALE : 1, y: this.pressedKey === 'more' ? PRESS_SCALE : 1 })
        .animation({ duration: DUR_PRESS, curve: Curve.EaseOut })
        .onTouch((event: TouchEvent) => { this.onPress('more', event); })
        .bindMenu(this.moreMenuItems())
      }
    }
    .width('100%')
    .padding({ left: 12, right: 10, top: 9, bottom: 9 })
    .borderRadius(20)
    .backgroundColor($r('app.color.glass_bg'))
    .border({ width: 1, color: $r('app.color.glass_border') })
    .shadow({ radius: 14, color: $r('app.color.shadow'), offsetY: 5 })
  }

  /** ⋯ 更多菜单：低频操作收纳（保存/历史/步数/地图/缩放/全屏/弃一手/主页） */
  private moreMenuItems(): Array<MenuElement> {
    const items: Array<MenuElement> = [
      { value: '保存进度', action: (): void => { this.saveNow(); } },
      { value: '历史对局', action: (): void => { this.openHistory(); } },
      {
        value: this.showMoveList ? '隐藏步数列表' : '显示步数列表',
        action: (): void => { this.showMoveList = !this.showMoveList; }
      },
      {
        value: this.vm.minimapVisible ? '隐藏小地图' : '显示小地图',
        action: (): void => { this.vm.toggleMinimap(); }
      },
      {
        value: this.vm.isZoomed() ? '复位视图' : '放大棋盘',
        action: (): void => { this.zoomToggle(); }
      },
      { value: '全屏对局', action: (): void => { this.vm.toggleFullscreen(); } },
      { value: '返回主页', action: (): void => { this.goHome(); } }
    ];
    if (this.vm.gameType === GameType.GO) {
      items.push({
        value: '弃一手',
        action: (): void => { this.vm.passTurn(); }
      });
    }
    return items;
  }

  /** 放大/复位棋盘视图 */
  private zoomToggle(): void {
    if (this.vm.isZoomed()) {
      this.vm.resetViewport();
    } else {
      const span: number = 1 / this.vm.viewScale;
      this.vm.setViewport(0, 0, 2);
      this.vm.centerViewportOn(this.vm.viewOffsetX + span / 2, this.vm.viewOffsetY + span / 2);
    }
  }

  /** 退出确认弹窗内容：顶部图标圆 + 标题 + 说明 + 保存并退出 / 不保存 / 继续对局 */
  @Builder
  ExitDialog() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        Circle({ width: 60, height: 60 })
          .fill($r('app.color.warn_bg'))
        Text('💾')
          .fontSize(26)
      }
      .width(60)
      .height(60)
      .margin({ bottom: 12 })

      Text('对局尚未结束')
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Text('离开前要保存当前进度吗？不保存将从历史中移除本局。')
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)
        .lineHeight(20)
        .margin({ top: 8, bottom: 18 })

      Button('保存并退出')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_on_accent'))
        .width('100%')
        .height(46)
        .borderRadius(23)
        .backgroundColor($r('app.color.accent'))
        .linearGradient({
          angle: 135,
          colors: [[$r('app.color.accent'), 0], [$r('app.color.accent_strong'), 1]]
        })
        .shadow({ radius: 12, color: 'rgba(31,122,54,0.30)', offsetY: 5 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.showExitDialog = false;
          ArchiveService.getInstance().saveCurrent(this.vm);
          this.pathStack.pop();
        })

      Button('不保存')
        .fontSize(14)
        .width('100%')
        .height(42)
        .borderRadius(21)
        .margin({ top: 10 })
        .backgroundColor(Color.Transparent)
        .fontColor($r('app.color.danger'))
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.showExitDialog = false;
          ArchiveService.getInstance().discardCurrent(this.vm);
          this.pathStack.pop();
        })

      Button('继续对局')
        .fontSize(14)
        .width('100%')
        .height(42)
        .borderRadius(21)
        .margin({ top: 4 })
        .backgroundColor($r('app.color.btn_plain_bg'))
        .fontColor($r('app.color.btn_plain_text'))
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.showExitDialog = false;
        })
    }
    .width('82%')
    .constraintSize({ maxWidth: 360 })
    .padding({ left: 22, right: 22, top: 24, bottom: 18 })
    .borderRadius(RADIUS_DIALOG)
    .backgroundColor($r('app.color.dialog_bg'))
    .shadow({ radius: 30, color: 'rgba(0,0,0,0.30)', offsetY: 10 })
    .transition(
      TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut })
        .combine(TransitionEffect.scale({ x: 0.92, y: 0.92 }))
    )
  }

  // ---- 邀请二维码（主机侧） ----

  /** 打开邀请弹窗并异步生成二维码：IP 异步获取 + 令牌防串台，旧 PixelMap 先释放 */
  private async openInvite(): Promise<void> {
    if (this.vm.remoteRole !== 'host') {
      return;
    }
    const config: GameConfig | null = this.vm.config;
    if (config === null) {
      promptAction.showToast({ message: '当前对局尚未就绪' });
      return;
    }
    this.releaseQr();
    this.inviteToken++;
    const token: number = this.inviteToken;
    this.qrLoading = true;
    this.showInviteDialog = true;
    try {
      const ip: string = await GameSessionVM.getLocalIp();
      const rawName: string = this.vm.remoteNickname.trim();
      const hostName: string = rawName.length > 24 ? rawName.slice(0, 24)
        : (rawName.length > 0 ? rawName : '主机');
      const port: number = GameSessionVM.LAN_PORT;
      const ticket: JoinTicket = {
        host: ip,
        port: port,
        gameType: config.gameType,
        boardSize: config.boardSize,
        hostName: hostName
      };
      this.inviteAddr = `${ip}:${port}`;
      const payload: string = encodeJoinTicket(ticket);
      const pixelMap: image.PixelMap | null = await QrCodeService.generateQrPixelMap(payload);
      if (token !== this.inviteToken || !this.showInviteDialog) {
        // 弹窗已关闭或页面已销毁：丢弃本次结果
        this.releasePixelMap(pixelMap);
        return;
      }
      this.qrCode = pixelMap;
      this.qrLoading = false;
    } catch (e) {
      if (token === this.inviteToken) {
        this.releaseQr();
        this.qrLoading = false;
      }
    }
  }

  /** 关闭邀请弹窗（@Watch 回调统一释放 PixelMap） */
  private closeInvite(): void {
    this.showInviteDialog = false;
  }

  /** showInviteDialog 由 true -> false 时触发：令牌失效并释放二维码像素内存 */
  onInviteDialogChange(): void {
    if (!this.showInviteDialog) {
      this.inviteToken++;
      this.qrLoading = false;
      this.releaseQr();
    }
  }

  /** 释放当前展示的 PixelMap 并置空 */
  private releaseQr(): void {
    const pm: image.PixelMap | null = this.qrCode;
    this.qrCode = null;
    this.releasePixelMap(pm);
  }

  /** 安全释放 PixelMap（release 为异步且可能抛错，统一吞掉并记日志） */
  private releasePixelMap(pm: image.PixelMap | null): void {
    if (pm === null) {
      return;
    }
    try {
      pm.release().catch(() => {
        console.warn('WYF_DEBUG: invite qr release failed');
      });
    } catch (e) {
      console.warn('WYF_DEBUG: invite qr release threw');
    }
  }

  private inviteInfoLine(): string {
    const addr: string = this.inviteAddr.length > 0 ? ` · ${this.inviteAddr}` : '';
    return `${gameFullName(this.vm.gameType)}${addr}`;
  }

  /** 邀请二维码弹窗内容：标题 + 二维码/加载/降级 + 棋种与地址 + 引导文案 + 关闭 */
  @Builder
  InviteDialog() {
    Column() {
      Text('扫码加入房间')
        .fontSize(19)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Text('好友用万弈坊扫一扫即可加入本局')
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .margin({ top: 4 })

      Stack({ alignContent: Alignment.Center }) {
        if (this.qrCode !== null) {
          Image(this.qrCode)
            .width(220)
            .height(220)
            .borderRadius(12)
        } else if (this.qrLoading) {
          Column({ space: 8 }) {
            LoadingProgress()
              .width(36)
              .height(36)
              .color($r('app.color.accent'))
            Text('正在生成邀请二维码…')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
          }
        } else {
          Column({ space: 6 }) {
            Text('⚠️')
              .fontSize(28)
            Text('二维码生成失败，请让好友在大厅房间列表选择本房间加入')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .textAlign(TextAlign.Center)
              .lineHeight(18)
          }
          .padding({ left: 12, right: 12 })
        }
      }
      .width(220)
      .height(220)
      .borderRadius(16)
      .backgroundColor(this.qrCode !== null ? '#FFFFFF' : $r('app.color.surface_2'))
      .border({ width: 1, color: $r('app.color.hairline') })
      .margin({ top: 14, bottom: 12 })

      Text(this.inviteInfoLine())
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text('好友打开万弈坊 → 局域网联机 → 扫码加入')
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)
        .lineHeight(18)
        .margin({ top: 6, bottom: 14 })

      Button('关闭')
        .fontSize(14)
        .width('100%')
        .height(42)
        .borderRadius(21)
        .backgroundColor($r('app.color.btn_plain_bg'))
        .fontColor($r('app.color.btn_plain_text'))
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.closeInvite();
        })
    }
    .width('84%')
    .constraintSize({ maxWidth: 340 })
    .padding({ left: 20, right: 20, top: 22, bottom: 16 })
    .borderRadius(RADIUS_DIALOG)
    .backgroundColor($r('app.color.dialog_bg'))
    .shadow({ radius: 30, color: 'rgba(0,0,0,0.30)', offsetY: 10 })
    .transition(
      TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut })
        .combine(TransitionEffect.scale({ x: 0.92, y: 0.92 }))
    )
  }

  /** 联机状态条：玻璃胶囊 + 条件渲染淡入上移；主机侧附「邀请」按钮（弹出邀请二维码） */
  @Builder
  RemoteBar() {
    if (this.vm.isRemote()) {
      Column({ space: 4 }) {
        Row({ space: 8 }) {
          Text(this.vm.remoteRole === 'host' ? '🟢 主机（先手）' : '🔵 客机')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.brand_blue'))
            .maxLines(1)
          Text(this.vm.remoteConnected ? '· 已连接' : '· 连接中…')
            .fontSize(12)
            .fontColor($r('app.color.accent'))
            .maxLines(1)
          Blank()
          if (this.vm.remoteRole === 'host') {
            Row({ space: 4 }) {
              Text('⊞')
                .fontSize(14)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.accent'))
              Text('邀请')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.accent'))
            }
            .height(40)
            .padding({ left: 12, right: 12 })
            .borderRadius(20)
            .backgroundColor($r('app.color.accent_bg'))
            .border({ width: 1, color: $r('app.color.hairline') })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick(() => {
              this.openInvite();
            })
          }
        }
        .width('100%')
        if (this.vm.remoteNotices.length > 0) {
          Text(this.vm.remoteNotices[this.vm.remoteNotices.length - 1])
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')
            .maxLines(2)
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .borderRadius(16)
      .backgroundColor($r('app.color.glass_bg'))
      .border({ width: 1, color: $r('app.color.glass_border') })
      .shadow({ radius: 10, color: $r('app.color.shadow'), offsetY: 3 })
      .transition(
        TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut })
          .combine(TransitionEffect.translate({ y: -8 }))
      )
    }
  }

  /** 落子确认提示条：琥珀色卡片 + 取消胶囊 */
  @Builder
  ConfirmBar() {
    if (this.vm.pendingTo >= 0) {
      Row({ space: 10 }) {
        Circle({ width: 8, height: 8 })
          .fill($r('app.color.warn_text'))
        Text('再点一次目标点确认落子')
          .fontSize(13)
          .fontColor($r('app.color.warn_text'))
          .layoutWeight(1)
        Button('取消')
          .fontSize(12)
          .height(32)
          .borderRadius(16)
          .padding({ left: 14, right: 14 })
          .backgroundColor($r('app.color.btn_plain_bg'))
          .fontColor($r('app.color.btn_plain_text'))
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick(() => {
            this.vm.clearPendingPublic();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 8, top: 7, bottom: 7 })
      .backgroundColor($r('app.color.warn_bg'))
      .borderRadius(16)
      .border({ width: 1, color: 'rgba(178,106,0,0.18)' })
      .transition(
        TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut })
          .combine(TransitionEffect.translate({ y: -8 }))
      )
    }
  }

  /** 复盘控制条：卡片化 + 进度胶囊 + 圆形导航键 + 播放/退出 */
  @Builder
  ReplayBar() {
    if (this.vm.replayActive) {
      Column({ space: 8 }) {
        Row({ space: 8 }) {
          Text(`${this.vm.replayCursor} / ${this.vm.getReplayTotal()} 手`)
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontFamily('monospace')
            .fontColor($r('app.color.accent'))
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .borderRadius(14)
            .backgroundColor($r('app.color.accent_bg'))
          Blank()
          Button('⏮')
            .fontSize(13)
            .width(36)
            .height(36)
            .padding(0)
            .borderRadius(18)
            .backgroundColor($r('app.color.surface_2'))
            .fontColor($r('app.color.text_primary'))
            .border({ width: 1, color: $r('app.color.hairline') })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
            .onClick(() => { this.stopAutoPlay(); this.vm.replayFirst(); })
          Button('◀')
            .fontSize(13)
            .width(36)
            .height(36)
            .padding(0)
            .borderRadius(18)
            .backgroundColor($r('app.color.surface_2'))
            .fontColor($r('app.color.text_primary'))
            .border({ width: 1, color: $r('app.color.hairline') })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
            .onClick(() => { this.stopAutoPlay(); this.vm.replayPrev(); })
          Button('▶')
            .fontSize(13)
            .width(36)
            .height(36)
            .padding(0)
            .borderRadius(18)
            .backgroundColor($r('app.color.surface_2'))
            .fontColor($r('app.color.text_primary'))
            .border({ width: 1, color: $r('app.color.hairline') })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
            .onClick(() => { this.stopAutoPlay(); this.vm.replayNext(); })
          Button('⏭')
            .fontSize(13)
            .width(36)
            .height(36)
            .padding(0)
            .borderRadius(18)
            .backgroundColor($r('app.color.surface_2'))
            .fontColor($r('app.color.text_primary'))
            .border({ width: 1, color: $r('app.color.hairline') })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
            .onClick(() => { this.stopAutoPlay(); this.vm.replayLast(); })
        }
        .width('100%')

        Row({ space: 8 }) {
          Button(this.vm.replayAutoPlay ? '⏸ 停止' : '▶ 播放')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 11, maxFontSize: 13 })
            .layoutWeight(1)
            .height(38)
            .borderRadius(19)
            .backgroundColor(this.vm.replayAutoPlay ? $r('app.color.danger') : $r('app.color.accent'))
            .fontColor('#FFFFFF')
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
            .onClick(() => {
              if (this.vm.replayAutoPlay) {
                this.stopAutoPlay();
              } else {
                this.startAutoPlay();
              }
            })
          Button('退出复盘')
            .fontSize(13)
            .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 11, maxFontSize: 13 })
            .layoutWeight(1)
            .height(38)
            .borderRadius(19)
            .backgroundColor($r('app.color.btn_plain_bg'))
            .fontColor($r('app.color.btn_plain_text'))
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
            .onClick(() => {
              this.stopAutoPlay();
              this.vm.exitReplay();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(10)
      .borderRadius(RADIUS_CARD)
      .backgroundColor($r('app.color.surface_1'))
      .border({ width: 1, color: $r('app.color.hairline') })
      .shadow({ radius: 10, color: $r('app.color.shadow'), offsetY: 3 })
      .transition(
        TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut })
          .combine(TransitionEffect.translate({ y: 8 }))
      )
    }
  }

  /** 操作行：新局为主按钮（渐变胶囊），撤销/重做/复盘/认输为次按钮；保留 enabled 条件与点击逻辑 */
  @Builder
  ActionBar() {
    Row({ space: 6 }) {
      Button('新局')
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_on_accent'))
        .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 10, maxFontSize: 14 })
        .padding({ left: 3, right: 3 })
        .layoutWeight(1.25)
        .height(44)
        .borderRadius(22)
        .backgroundColor($r('app.color.accent'))
        .linearGradient({
          angle: 135,
          colors: [[$r('app.color.accent'), 0], [$r('app.color.accent_strong'), 1]]
        })
        .shadow({ radius: 10, color: 'rgba(31,122,54,0.30)', offsetY: 4 })
        .opacity(this.vm.isRemote() ? 0.45 : 1)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .enabled(!this.vm.isRemote())
        .onClick(() => {
          // 先清掉旧局的 current.json 断点与未落盘自动保存，避免新局未落子即退出时冷启动恢复上一局
          ArchiveService.getInstance().clearCurrentGame();
          if (this.vm.config !== null) {
            this.vm.startNewGame(this.vm.config, this.vm.undoLimit);
          }
        })
      Button('撤销')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 10, maxFontSize: 13 })
        .padding({ left: 3, right: 3 })
        .layoutWeight(1)
        .height(44)
        .borderRadius(22)
        .backgroundColor($r('app.color.surface_2'))
        .fontColor(this.vm.canUndo() ? $r('app.color.text_primary') : $r('app.color.text_tertiary'))
        .border({ width: 1, color: $r('app.color.hairline') })
        .opacity(this.vm.canUndo() ? 1 : 0.55)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .enabled(this.vm.canUndo())
        .onClick(() => {
          this.vm.undo();
        })
      Button('重做')
        .fontSize(13)
        .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 10, maxFontSize: 13 })
        .padding({ left: 3, right: 3 })
        .layoutWeight(1)
        .height(44)
        .borderRadius(22)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .enabled(this.vm.canRedo())
        .backgroundColor(this.vm.canRedo() ? $r('app.color.brand_blue_bg') : $r('app.color.btn_plain_bg'))
        .fontColor(this.vm.canRedo() ? $r('app.color.brand_blue') : $r('app.color.text_tertiary'))
        .opacity(this.vm.canRedo() ? 1 : 0.55)
        .onClick(() => {
          this.vm.redo();
        })
      Button('复盘')
        .fontSize(13)
        .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 10, maxFontSize: 13 })
        .padding({ left: 3, right: 3 })
        .layoutWeight(1)
        .height(44)
        .borderRadius(22)
        .backgroundColor($r('app.color.surface_2'))
        .fontColor(this.canReplay() ? $r('app.color.brand_blue') : $r('app.color.text_tertiary'))
        .border({ width: 1, color: $r('app.color.hairline') })
        .opacity(this.canReplay() ? 1 : 0.55)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .enabled(this.canReplay())
        .onClick(() => {
          this.vm.enterReplay();
        })
      Button('认输')
        .fontSize(13)
        .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 10, maxFontSize: 13 })
        .padding({ left: 3, right: 3 })
        .layoutWeight(1)
        .height(44)
        .borderRadius(22)
        .backgroundColor($r('app.color.btn_plain_bg'))
        .fontColor(this.canResign() ? $r('app.color.danger') : $r('app.color.text_tertiary'))
        .opacity(this.canResign() ? 1 : 0.55)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .enabled(this.canResign())
        .onClick(() => {
          if (this.vm.isRemote()) {
            this.vm.remoteResign();
          } else if (this.vm.state !== null) {
            this.vm.resign(this.vm.state.sideToMove);
          }
        })
    }
    .width('100%')
  }

  /** 步数列表：手数徽章 + 先/后色点 + 等宽记谱 + 耗时右对齐，当前复盘手左侧强调竖条 + 浅底 */
  @Builder
  MoveListPanel() {
    Column() {
      if (this.vm.moves.length === 0) {
        Column({ space: 6 }) {
          Text('🪷')
            .fontSize(30)
            .opacity(0.7)
          Text('落子后将在此生成棋谱')
            .fontSize(12)
            .fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 26, bottom: 26 })
      } else {
        Scroll() {
          Column({ space: 2 }) {
            ForEach(this.vm.moves, (record: RecordItem, index: number) => {
              Row({ space: 8 }) {
                Text(`${index + 1}`)
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontFamily('monospace')
                  .fontColor(this.vm.replayActive && this.vm.replayCursor === index + 1
                    ? $r('app.color.accent') : $r('app.color.text_secondary'))
                  .width(26)
                  .height(22)
                  .textAlign(TextAlign.Center)
                  .borderRadius(8)
                  .backgroundColor(this.vm.replayActive && this.vm.replayCursor === index + 1
                    ? $r('app.color.accent_bg') : $r('app.color.surface_1'))
                Circle({ width: 8, height: 8 })
                  .fill(sideDotColor(this.vm.gameType, record.side))
                  .stroke($r('app.color.hairline'))
                  .strokeWidth(1)
                Text(record.notation)
                  .fontSize(13)
                  .fontFamily('monospace')
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .fontColor($r('app.color.text_primary'))
                Text(`${Math.round(record.elapsedMs / 100) / 10}s`)
                  .fontSize(11)
                  .fontFamily('monospace')
                  .fontColor($r('app.color.text_tertiary'))
              }
              .width('100%')
              .height(38)
              .padding({ left: 8, right: 10 })
              .borderRadius(10)
              .backgroundColor(this.vm.replayActive && this.vm.replayCursor === index + 1
                ? $r('app.color.accent_soft') : Color.Transparent)
              .border({
                width: { left: this.vm.replayActive && this.vm.replayCursor === index + 1 ? 3 : 0 },
                color: $r('app.color.accent')
              })
              .onClick(() => {
                // 点击步数：进入复盘并跳到该步之后
                if (!this.vm.replayActive) {
                  this.vm.enterReplay();
                }
                this.vm.replaySeek(index + 1);
              })
            }, (record: RecordItem, index: number): string => index.toString())
          }
          .width('100%')
        }
        .height(160)
        .width('100%')
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .padding(8)
    .borderRadius(16)
    .backgroundColor($r('app.color.surface_1'))
    .border({ width: 1, color: $r('app.color.hairline') })
    .shadow({ radius: 10, color: $r('app.color.shadow'), offsetY: 3 })
    .transition(TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut }))
  }
}

/** ForEach 条目接口（MoveRecord 的展示子集） */
interface RecordItem {
  side: number;
  notation: string;
  elapsedMs: number;
}
