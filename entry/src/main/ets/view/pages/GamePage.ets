// [API 23+] 对局页：棋盘 + 状态栏 + 操作栏 + 小地图 + 全屏 + 复盘 + 宽屏侧栏
// 位置：entry/src/main/ets/view/pages/GamePage.ets
// 布局自适应：窄屏（手机竖屏）上下排布；宽屏（平板/折叠屏展开/横屏）
// 左棋盘 + 右侧信息栏，onAreaChange 动态切换，不丢局。

import { GameSessionVM } from '../../viewmodel/GameSessionVM';
import { SessionCarrier } from '../../viewmodel/SessionCarrier';
import { BoardView } from '../board/BoardView';
import { MinimapView, MINIMAP_W, MINIMAP_H } from '../board/MinimapView';
import { GameStatus, GameType } from '../../core/model/GameTypes';
import { ArchiveService } from '../../data/ArchiveService';
import { SettingsStore } from '../../data/SettingsStore';
import { promptAction } from '@kit.ArkUI';

const WIDE_BREAKPOINT: number = 600; // vp，折叠屏展开/平板阈值

@Component
export struct GamePage {
  @Consume('pathStack') pathStack: NavPathStack;
  @State vm: GameSessionVM | null = null;
  @State showExitDialog: boolean = false;

  build() {
    NavDestination() {
      if (this.vm !== null) {
        GameContent({ vm: this.vm, showExitDialog: $showExitDialog })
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
  @Link showExitDialog: boolean;
  private autoPlayTimer: number = -1;

  aboutToAppear(): void {
    // 注入自动保存钩子：落子/撤销/重做/认输后节流存档（受设置 autoSave 开关控制）
    this.vm.autoSaveHook = (v: GameSessionVM): void => {
      ArchiveService.getInstance().scheduleAuto(v);
    };
  }

  aboutToDisappear(): void {
    this.stopAutoPlay();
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
            .borderRadius(16)
            .backgroundColor($r('app.color.card_bg'))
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

      // 全屏退出按钮
      if (this.vm.isFullscreen) {
        Row() {
          Text('退出全屏')
            .fontSize(12)
            .fontColor('#FFFFFF')
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .backgroundColor('rgba(0,0,0,0.55)')
            .borderRadius(16)
            .onClick(() => {
              this.vm.toggleFullscreen();
            })
        }
        .position({ x: 12, y: 12 })
      }

      // 退出确认弹窗（进行中对局返回主页时）
      if (this.showExitDialog) {
        // 半透明遮罩：点击空白关闭并留在对局
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('rgba(0,0,0,0.5)')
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
    }
    .width('100%')
    .height('100%')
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

  @Builder
  StatusBar() {
    // 两行结构：标题+撤销数+⋯菜单一行，状态文字独占一行自由换行（窄侧栏下不被挤压出"…"）
    Column({ space: 2 }) {
      Row({ space: 8 }) {
        Text(this.vm.displayName)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.vm.undoLimit < 0 ? '撤销 ∞' : `撤销 ${this.vm.getRemainingUndo()}`)
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
        // 进行中棋局：显式手动保存进度按钮（ alongside ⋯ 菜单）
        if (this.vm.state !== null && this.vm.state.status === GameStatus.PLAYING
          && this.vm.moves.length > 0) {
          Row() {
            Text('💾')
              .fontSize(15)
          }
          .width(34)
          .height(34)
          .justifyContent(FlexAlign.Center)
          .borderRadius(17)
          .backgroundColor($r('app.color.accent_bg'))
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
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
        .width(34)
        .height(34)
        .justifyContent(FlexAlign.Center)
        .borderRadius(17)
        .backgroundColor($r('app.color.btn_plain_bg'))
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
        .bindMenu(this.moreMenuItems())
      }
      .width('100%')

      Text(this.vm.replayActive
        ? `复盘 ${this.vm.replayCursor}/${this.vm.getReplayTotal()} 手` : this.vm.statusText)
        .fontSize(14)
        .fontColor(this.vm.state !== null && this.vm.state.status !== GameStatus.PLAYING
          ? $r('app.color.danger') : $r('app.color.text_secondary'))
        .width('100%')
    }
    .width('100%')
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

  /** 退出确认弹窗内容 */
  @Builder
  ExitDialog() {
    Column({ space: 14 }) {
      Text('对局尚未结束')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Text('离开前要保存当前进度吗？不保存将从历史中移除本局。')
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)

      Button('保存并退出')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .width('100%')
        .height(42)
        .borderRadius(21)
        .backgroundColor($r('app.color.accent'))
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .onClick(() => {
          this.showExitDialog = false;
          ArchiveService.getInstance().saveCurrent(this.vm);
          this.pathStack.pop();
        })

      Button('不保存')
        .fontSize(14)
        .width('100%')
        .height(38)
        .borderRadius(19)
        .backgroundColor($r('app.color.btn_plain_bg'))
        .fontColor($r('app.color.danger'))
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .onClick(() => {
          this.showExitDialog = false;
          ArchiveService.getInstance().discardCurrent(this.vm);
          this.pathStack.pop();
        })

      Button('继续对局')
        .fontSize(14)
        .width('100%')
        .height(38)
        .borderRadius(19)
        .backgroundColor(Color.Transparent)
        .fontColor($r('app.color.text_secondary'))
        .onClick(() => {
          this.showExitDialog = false;
        })
    }
    .width('76%')
    .padding(22)
    .borderRadius(18)
    .backgroundColor($r('app.color.dialog_bg'))
    .shadow({ radius: 24, color: 'rgba(0,0,0,0.3)' })
  }

  /** 联机状态条 */
  @Builder
  RemoteBar() {
    if (this.vm.isRemote()) {
      Row({ space: 8 }) {
        Text(this.vm.remoteRole === 'host' ? '🟢 主机（先手）' : '🔵 客机')
          .fontSize(13)
          .fontColor($r('app.color.brand_blue'))
        Text(this.vm.remoteConnected ? '· 已连接' : '· 连接中…')
          .fontSize(13)
          .fontColor($r('app.color.accent'))
      }
      .width('100%')
      Text(this.vm.remoteNotices.length > 0
        ? this.vm.remoteNotices[this.vm.remoteNotices.length - 1] : '')
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')
        .maxLines(2)
    }
  }

  /** 落子确认提示条 */
  @Builder
  ConfirmBar() {
    if (this.vm.pendingTo >= 0) {
      Row({ space: 10 }) {
        Text('再点一次目标点确认落子')
          .fontSize(13)
          .fontColor($r('app.color.warn_text'))
          .layoutWeight(1)
        Button('取消')
          .fontSize(12)
          .height(30)
          .backgroundColor($r('app.color.btn_plain_bg'))
          .fontColor($r('app.color.btn_plain_text'))
          .onClick(() => {
            this.vm.clearPendingPublic();
          })
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .backgroundColor($r('app.color.warn_bg'))
      .borderRadius(8)
    }
  }

  /** 复盘控制条（导航键一行、播放/退出一行，窄侧栏下每个按钮有足够宽度；
   *  labelStyle 锁字号下限，先缩字不轻易省略） */
  @Builder
  ReplayBar() {
    if (this.vm.replayActive) {
      Column({ space: 6 }) {
        Row({ space: 6 }) {
          Button('⏮')
            .fontSize(14)
            .padding({ left: 4, right: 4 })
            .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 11, maxFontSize: 14 })
            .layoutWeight(1)
            .onClick(() => { this.stopAutoPlay(); this.vm.replayFirst(); })
          Button('◀')
            .fontSize(14)
            .padding({ left: 4, right: 4 })
            .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 11, maxFontSize: 14 })
            .layoutWeight(1)
            .onClick(() => { this.stopAutoPlay(); this.vm.replayPrev(); })
          Text(`${this.vm.replayCursor}/${this.vm.getReplayTotal()}`)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .width(44)
            .textAlign(TextAlign.Center)
          Button('▶')
            .fontSize(14)
            .padding({ left: 4, right: 4 })
            .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 11, maxFontSize: 14 })
            .layoutWeight(1)
            .onClick(() => { this.stopAutoPlay(); this.vm.replayNext(); })
          Button('⏭')
            .fontSize(14)
            .padding({ left: 4, right: 4 })
            .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 11, maxFontSize: 14 })
            .layoutWeight(1)
            .onClick(() => { this.stopAutoPlay(); this.vm.replayLast(); })
        }
        .width('100%')

        Row({ space: 6 }) {
          Button(this.vm.replayAutoPlay ? '⏸ 停止' : '▶▶ 播放')
            .fontSize(13)
            .padding({ left: 4, right: 4 })
            .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 11, maxFontSize: 13 })
            .layoutWeight(1)
            .backgroundColor(this.vm.replayAutoPlay ? $r('app.color.danger') : $r('app.color.accent_bg'))
            .onClick(() => {
              if (this.vm.replayAutoPlay) {
                this.stopAutoPlay();
              } else {
                this.startAutoPlay();
              }
            })
          Button('退出复盘')
            .fontSize(13)
            .padding({ left: 4, right: 4 })
            .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 11, maxFontSize: 13 })
            .layoutWeight(1.4)
            .backgroundColor($r('app.color.btn_plain_bg'))
            .fontColor($r('app.color.btn_plain_text'))
            .onClick(() => {
              this.stopAutoPlay();
              this.vm.exitReplay();
            })
        }
        .width('100%')
      }
      .width('100%')
    }
  }

  /** 操作行：单行五个高频操作（新局/撤销/重做/复盘/认输），
   *  低频操作收进状态栏 ⋯ 菜单；按钮收紧默认内边距（默认16vp会挤爆窄侧栏），
   *  labelStyle 锁字号下限，先缩字再省略 */
  @Builder
  ActionBar() {
    Row({ space: 6 }) {
      Button('新局')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 10, maxFontSize: 14 })
        .padding({ left: 3, right: 3 })
        .layoutWeight(1.15)
        .height(42)
        .borderRadius(21)
        .backgroundColor($r('app.color.accent'))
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
        .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 10, maxFontSize: 13 })
        .padding({ left: 3, right: 3 })
        .layoutWeight(1)
        .height(42)
        .borderRadius(21)
        .backgroundColor($r('app.color.btn_plain_bg'))
        .fontColor($r('app.color.btn_plain_text'))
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
        .height(42)
        .borderRadius(21)
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .enabled(this.vm.canRedo())
        .backgroundColor(this.vm.canRedo() ? $r('app.color.brand_blue_bg') : $r('app.color.btn_plain_bg'))
        .fontColor(this.vm.canRedo() ? $r('app.color.brand_blue') : $r('app.color.text_tertiary'))
        .onClick(() => {
          this.vm.redo();
        })
      Button('复盘')
        .fontSize(13)
        .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 10, maxFontSize: 13 })
        .padding({ left: 3, right: 3 })
        .layoutWeight(1)
        .height(42)
        .borderRadius(21)
        .backgroundColor($r('app.color.btn_plain_bg'))
        .fontColor($r('app.color.btn_plain_text'))
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .enabled(this.vm.moves.length > 0 && !this.vm.replayActive && !this.vm.isRemote())
        .onClick(() => {
          this.vm.enterReplay();
        })
      Button('认输')
        .fontSize(13)
        .labelStyle({ overflow: TextOverflow.Ellipsis, maxLines: 1, minFontSize: 10, maxFontSize: 13 })
        .padding({ left: 3, right: 3 })
        .layoutWeight(1)
        .height(42)
        .borderRadius(21)
        .backgroundColor($r('app.color.btn_plain_bg'))
        .fontColor($r('app.color.danger'))
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.95 })
        .enabled(this.vm.isRemote()
          ? this.vm.remoteConnected && !this.vm.replayActive
          : this.vm.state !== null && this.vm.state.status === GameStatus.PLAYING
            && !this.vm.replayActive)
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

  @Builder
  MoveListPanel() {
    Scroll() {
      Column({ space: 4 }) {
        ForEach(this.vm.moves, (record: RecordItem, index: number) => {
          Row({ space: 8 }) {
            Text(`${index + 1}.`)
              .fontSize(13)
              .fontColor($r('app.color.text_tertiary'))
              .width(32)
            Text(record.side === 0 ? '先' : '后')
              .fontSize(13)
              .width(28)
              .fontColor($r('app.color.text_secondary'))
            Text(record.notation)
              .fontSize(13)
              .layoutWeight(1)
              .fontColor($r('app.color.text_primary'))
            Text(`${Math.round(record.elapsedMs / 100) / 10}s`)
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(6)
          .backgroundColor(this.vm.replayActive && this.vm.replayCursor === index + 1
            ? $r('app.color.warn_bg') : Color.Transparent)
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
    .height(150)
    .width('100%')
    .borderRadius(8)
    .backgroundColor($r('app.color.input_bg'))
    .padding(8)
  }
}

/** ForEach 条目接口（MoveRecord 的展示子集） */
interface RecordItem {
  side: number;
  notation: string;
  elapsedMs: number;
}
