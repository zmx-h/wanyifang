// [API 23+] 首页：东方雅致 × Bento 网格棋种选择 + 底部上滑模式选择 Sheet
// 位置：entry/src/main/ets/view/pages/HomePage.ets
// 交互要点：
//   - 页面背景用 bg_grad_start -> bg_grad_end 渐变 + 两枚半透明装饰光晕（不拦截触摸）
//   - 五子棋为跨整行主卡，其余四棋种 2×2 Bento 网格；卡片按棋种渐变、错峰入场、按压回弹
//   - 模式选择弹窗保持 Stack 内条件渲染（关闭时零节点、不拦截触摸），改为底部上滑 Sheet

import { GameSessionVM } from '../../viewmodel/GameSessionVM';
import { SessionCarrier } from '../../viewmodel/SessionCarrier';
import { createDefaultConfig, GameType } from '../../core/model/GameTypes';
import { RuleRegistry } from '../../core/rules/RuleRegistry';
import { SettingsStore, type AppSettings } from '../../data/SettingsStore';
import { ArchiveService } from '../../data/ArchiveService';
import type { RecordSummary } from '../../core/model/GameRecord';
import {
  DUR_BASE, DUR_FAST, DUR_PRESS, DUR_SHEET, DUR_SLOW, ENTER_OFFSET_Y,
  gameVisual, PRESS_SCALE, RADIUS_CARD, RADIUS_CARD_LG,
  RADIUS_DIALOG, RADIUS_INPUT, SPACE_LG, SPACE_MD, SPACE_XL, STAGGER_MS, TOUCH_LG
} from '../theme/DesignTokens';
import type { GameVisual } from '../theme/DesignTokens';


const HERO_TOP: number = 22;

interface GameEntry {
  gameType: GameType;
  title: string;
  subtitle: string;
  emoji: string;
  chip: string;
  extraChip: string;
}

interface HeroStat {
  label: string;
  value: number;
  dotColor: string;
}

@Component
export struct HomePage {
  @Consume('pathStack') pathStack: NavPathStack;
  private mainEntry: GameEntry = {
    gameType: GameType.GOMOKU, title: '五子棋', subtitle: '经典连珠 · 先手黑棋 · 15 路棋盘',
    emoji: '⚫', chip: '15 路', extraChip: '可选禁手'
  };
  private sideEntries: GameEntry[] = [
    { gameType: GameType.XIANGQI, title: '中国象棋', subtitle: '将杀 · 困毙', emoji: '🀄', chip: '红先', extraChip: '' },
    { gameType: GameType.CHESS, title: '国际象棋', subtitle: '易位 · 升变', emoji: '♞', chip: '白先', extraChip: '' },
    { gameType: GameType.GO, title: '围棋', subtitle: '数子法 · 贴目', emoji: '⚪', chip: '19 路', extraChip: '' },
    { gameType: GameType.CHINESE_CHECKERS, title: '跳棋', subtitle: '六角星 · 连跳', emoji: '🔺', chip: '121 格', extraChip: '' }
  ];
  @State showModeDialog: boolean = false;
  @State pendingGame: GameType = GameType.GOMOKU;
  @State nickInput: string = '玩家';
  @State entered: boolean = false;
  @State pressedKey: string = '';
  @State pressedBtn: string = '';
  @State statTotal: number = 0;
  @State statPlaying: number = 0;
  @State statFinished: number = 0;
  private statTimer: number = -1;

  aboutToAppear(): void {
    this.refreshStats();
    // Index 启动时异步 await 设置加载后才 init 存档服务：延迟再取一次统计，无数据时保持 0
    if (this.statTimer >= 0) {
      clearTimeout(this.statTimer);
    }
    this.statTimer = setTimeout(() => {
      this.statTimer = -1;
      this.refreshStats();
    }, 400);
  }

  aboutToDisappear(): void {
    if (this.statTimer >= 0) {
      clearTimeout(this.statTimer);
      this.statTimer = -1;
    }
  }

  /** 从存档索引统计：全部 / 进行中 / 已结束（无数据优雅显示 0） */
  private refreshStats(): void {
    let total: number = 0;
    let playing: number = 0;
    let finished: number = 0;
    try {
      const list: RecordSummary[] = ArchiveService.getInstance().listSummaries();
      total = list.length;
      for (let i: number = 0; i < list.length; i++) {
        if (list[i].status === 'playing') {
          playing++;
        } else {
          finished++;
        }
      }
    } catch (e) {
      total = 0;
      playing = 0;
      finished = 0;
    }
    this.statTotal = total;
    this.statPlaying = playing;
    this.statFinished = finished;
  }

  private heroStats(): HeroStat[] {
    const stats: HeroStat[] = [
      { label: '全部对局', value: this.statTotal, dotColor: '#5BC46A' },
      { label: '进行中', value: this.statPlaying, dotColor: '#E0A84A' },
      { label: '已结束', value: this.statFinished, dotColor: '#7FA2D8' }
    ];
    return stats;
  }

  private onCardTouch(key: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      this.pressedKey = key;
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.pressedKey = '';
    }
  }

  private onBtnTouch(key: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      this.pressedBtn = key;
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.pressedBtn = '';
    }
  }

  private openEntry(entry: GameEntry): void {
    console.info('WYF_TEST: card clicked ' + entry.title);
    this.refreshStats();
    this.pendingGame = entry.gameType;
    this.showModeDialog = true;
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // ---- 背景装饰光晕（不拦截触摸） ----
      Circle({ width: 300, height: 300 })
        .fill($r('app.color.accent'))
        .opacity(0.10)
        .position({ x: '64%', y: -110 })
        .hitTestBehavior(HitTestMode.None)
      Circle({ width: 200, height: 200 })
        .fill($r('app.color.brand_blue'))
        .opacity(0.07)
        .position({ x: -70, y: 250 })
        .hitTestBehavior(HitTestMode.None)

      Column() {
        // ---- Hero 区 ----
        Column({ space: SPACE_MD }) {
          Row() {
            Column({ space: 4 }) {
              Text('万弈坊')
                .fontSize(30)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
                .letterSpacing(1)
              Text('五种棋 · 本地同屏 · 局域网对战')
                .fontSize(13)
                .fontColor($r('app.color.text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Row({ space: 10 }) {
              Row() {
                Text('🕘')
                  .fontSize(18)
              }
              .width(TOUCH_LG)
              .height(TOUCH_LG)
              .justifyContent(FlexAlign.Center)
              .borderRadius(TOUCH_LG / 2)
              .backgroundColor($r('app.color.glass_bg'))
              .border({ width: 1, color: $r('app.color.glass_border') })
              .shadow({ radius: 10, color: $r('app.color.shadow'), offsetY: 4 })
              .scale({ x: this.pressedBtn === 'history' ? 0.9 : 1, y: this.pressedBtn === 'history' ? 0.9 : 1 })
              .animation({ duration: DUR_FAST, curve: Curve.EaseOut })
              .onTouch((event: TouchEvent) => { this.onBtnTouch('history', event); })
              .onClick(() => {
                this.refreshStats();
                this.pathStack.pushPathByName('HistoryPage', null);
              })

              Row() {
                Text('⚙️')
                  .fontSize(19)
              }
              .width(TOUCH_LG)
              .height(TOUCH_LG)
              .justifyContent(FlexAlign.Center)
              .borderRadius(TOUCH_LG / 2)
              .backgroundColor($r('app.color.glass_bg'))
              .border({ width: 1, color: $r('app.color.glass_border') })
              .shadow({ radius: 10, color: $r('app.color.shadow'), offsetY: 4 })
              .scale({ x: this.pressedBtn === 'settings' ? 0.9 : 1, y: this.pressedBtn === 'settings' ? 0.9 : 1 })
              .animation({ duration: DUR_FAST, curve: Curve.EaseOut })
              .onTouch((event: TouchEvent) => { this.onBtnTouch('settings', event); })
              .onClick(() => {
                this.pathStack.pushPathByName('SettingsPage', null);
              })
            }
          }
          .width('100%')

          // ---- 统计胶囊 ----
          Row() {
            ForEach(this.heroStats(), (item: HeroStat) => {
              Row({ space: 6 }) {
                Circle({ width: 6, height: 6 })
                  .fill(item.dotColor)
                Text(`${item.label}`)
                  .fontSize(11)
                  .fontColor($r('app.color.text_secondary'))
                Text(`${item.value}`)
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_primary'))
                  .fontFamily('monospace')
              }
              .layoutWeight(1)
              .justifyContent(FlexAlign.Center)
            }, (item: HeroStat): string => item.label)
          }
          .width('100%')
          .padding({ top: 10, bottom: 10, left: 6, right: 6 })
          .borderRadius(20)
          .backgroundColor($r('app.color.glass_bg'))
          .border({ width: 1, color: $r('app.color.glass_border') })
          .shadow({ radius: 14, color: $r('app.color.shadow'), offsetY: 5 })
          .opacity(this.entered ? 1 : 0)
          .translate({ x: 0, y: this.entered ? 0 : ENTER_OFFSET_Y })
          .animation({ duration: DUR_SLOW, curve: Curve.EaseOut })
        }
        .width('100%')
        .padding({ left: SPACE_LG, right: SPACE_LG, top: HERO_TOP, bottom: SPACE_MD })

        // ---- Bento 棋种网格 ----
        Scroll() {
          Column({ space: SPACE_MD }) {
            this.MainCard(this.mainEntry)

            Row({ space: SPACE_MD }) {
              this.GridCard(this.sideEntries[0], 1)
              this.GridCard(this.sideEntries[1], 2)
            }
            .width('100%')

            Row({ space: SPACE_MD }) {
              this.GridCard(this.sideEntries[2], 3)
              this.GridCard(this.sideEntries[3], 4)
            }
            .width('100%')

            Text('v1.0 · 规则引擎离线运行，无需联网')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .margin({ top: 6, bottom: 20 })
          }
          .width('100%')
          .padding({ left: SPACE_LG, right: SPACE_LG, top: 4 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      // 平板/宽屏下居中限宽（640vp），避免卡片被拉满整行显得廉价
      .constraintSize({ maxWidth: 640 })
      .onAppear(() => {
        this.entered = true;
      })

      // ---- 模式选择 Sheet（条件渲染，关闭时无节点、不拦截触摸） ----
      if (this.showModeDialog) {
        // 半透明遮罩：点击空白处关闭
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('rgba(0,0,0,0.46)')
          .transition(TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut }))
          .onClick(() => {
            this.showModeDialog = false;
          })

        // 底部容器：自身不参与触摸测试（None），空白点击穿透到遮罩；Sheet 内容正常响应
        Column() {
          this.ModeDialog()
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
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
  }

  /** 主卡（五子棋）：跨整行，大号 emoji 徽章 + 装饰光晕圆 + 主行动胶囊 */
  @Builder
  MainCard(entry: GameEntry) {
    Column() {
      Column() {
        Row({ space: SPACE_MD }) {
          Column({ space: 6 }) {
            Row({ space: 6 }) {
              Text(entry.chip)
                .fontSize(11)
                .fontColor('#FFFFFF')
                .padding({ left: 9, right: 9, top: 3, bottom: 3 })
                .borderRadius(10)
                .backgroundColor(gameVisual(entry.gameType).chipBg)
              Text(entry.extraChip)
                .fontSize(11)
                .fontColor('rgba(255,255,255,0.86)')
                .padding({ left: 9, right: 9, top: 3, bottom: 3 })
                .borderRadius(10)
                .backgroundColor(gameVisual(entry.gameType).chipBg)
            }
            Text(entry.title)
              .fontSize(25)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFFFFF')
            Text(entry.subtitle)
              .fontSize(12)
              .fontColor('rgba(255,255,255,0.80)')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Stack({ alignContent: Alignment.Center }) {
            Circle({ width: 112, height: 112 })
              .fill(gameVisual(entry.gameType).glow)
            Circle({ width: 76, height: 76 })
              .fill(gameVisual(entry.gameType).badgeBg)
            Text(entry.emoji)
              .fontSize(42)
          }
          .width(112)
          .height(112)
        }
        .width('100%')
        .padding({ left: SPACE_XL, right: 18, top: SPACE_LG, bottom: SPACE_LG })

        Row({ space: 6 }) {
          Text('开始对局')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(gameVisual(entry.gameType).gradStart)
          Text('→')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor(gameVisual(entry.gameType).gradStart)
          Blank()
          Text('五子连珠 · 先手黑棋')
            .fontSize(11)
            .fontColor('rgba(255,255,255,0.72)')
        }
        .width('100%')
        .padding({ left: 10, right: 12, top: 6, bottom: 6 })
        .margin({ left: SPACE_LG, right: SPACE_LG, bottom: SPACE_LG })
        .borderRadius(18)
        .backgroundColor('rgba(255,255,255,0.92)')
      }
      .width('100%')
      .borderRadius(RADIUS_CARD_LG)
      .linearGradient({
        angle: 132,
        colors: [[gameVisual(entry.gameType).gradStart, 0], [gameVisual(entry.gameType).gradEnd, 1]]
      })
      .clip(true)
      .shadow({
        radius: this.pressedKey === entry.gameType ? 10 : 22,
        color: $r('app.color.shadow'),
        offsetY: this.pressedKey === entry.gameType ? 4 : 10
      })
      .scale({
        x: this.pressedKey === entry.gameType ? PRESS_SCALE : 1,
        y: this.pressedKey === entry.gameType ? PRESS_SCALE : 1
      })
      .animation({ duration: DUR_PRESS, curve: Curve.EaseOut })
      .onTouch((event: TouchEvent) => { this.onCardTouch(entry.gameType, event); })
      .onClick(() => {
        this.openEntry(entry);
      })
    }
    .width('100%')
    .opacity(this.entered ? 1 : 0)
    .translate({ x: 0, y: this.entered ? 0 : ENTER_OFFSET_Y + 2 })
    .animation({ duration: DUR_SLOW, curve: Curve.EaseOut, delay: 0 })
  }

  /** 网格卡（其余四棋种）：2×2 Bento 小卡，渐变底 + 徽章 + 标签 chip + 右下箭头 */
  @Builder
  GridCard(entry: GameEntry, index: number) {
    Column() {
      Column({ space: 6 }) {
        Row() {
          Stack({ alignContent: Alignment.Center }) {
            Circle({ width: 44, height: 44 })
              .fill(gameVisual(entry.gameType).badgeBg)
            Text(entry.emoji)
              .fontSize(22)
          }
          .width(44)
          .height(44)
          Blank()
          Text('›')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor('rgba(255,255,255,0.78)')
        }
        .width('100%')

        Blank()

        Text(entry.title)
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor('#FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(entry.subtitle)
          .fontSize(11)
          .fontColor('rgba(255,255,255,0.78)')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row() {
          Text(entry.chip)
            .fontSize(10)
            .fontColor('#FFFFFF')
            .padding({ left: 8, right: 8, top: 2, bottom: 2 })
            .borderRadius(9)
            .backgroundColor(gameVisual(entry.gameType).chipBg)
        }
        .width('100%')
      }
      .width('100%')
      .height(152)
      .padding(SPACE_MD)
      .borderRadius(RADIUS_CARD)
      .linearGradient({
        angle: 140,
        colors: [[gameVisual(entry.gameType).gradStart, 0], [gameVisual(entry.gameType).gradEnd, 1]]
      })
      .clip(true)
      .shadow({
        radius: this.pressedKey === entry.gameType ? 8 : 16,
        color: $r('app.color.shadow'),
        offsetY: this.pressedKey === entry.gameType ? 3 : 7
      })
      .scale({
        x: this.pressedKey === entry.gameType ? PRESS_SCALE : 1,
        y: this.pressedKey === entry.gameType ? PRESS_SCALE : 1
      })
      .animation({ duration: DUR_PRESS, curve: Curve.EaseOut })
      .onTouch((event: TouchEvent) => { this.onCardTouch(entry.gameType, event); })
      .onClick(() => {
        this.openEntry(entry);
      })
    }
    .layoutWeight(1)
    .opacity(this.entered ? 1 : 0)
    .translate({ x: 0, y: this.entered ? 0 : ENTER_OFFSET_Y })
    .animation({ duration: DUR_SLOW, curve: Curve.EaseOut, delay: index * STAGGER_MS + 60 })
  }

  private buildVm(): GameSessionVM | null {
    const config = createDefaultConfig(this.pendingGame);
    const check = RuleRegistry.get(this.pendingGame).validateConfig(config);
    if (!check.valid) {
      return null;
    }
    const settings = SettingsStore.getInstance().get();
    ArchiveService.getInstance().clearCurrentGame();
    const vm: GameSessionVM = new GameSessionVM();
    vm.startNewGame(config, settings.undoLimit);
    this.applySettings(vm, settings);
    return vm;
  }

  private gotoGame(vm: GameSessionVM): void {
    SessionCarrier.set(vm);
    this.pathStack.pushPathByName('GamePage', vm);
  }

  private startGame(gameType: GameType): void {
    this.pendingGame = gameType;
    const vm: GameSessionVM | null = this.buildVm();
    if (vm !== null) {
      this.gotoGame(vm);
    }
  }

  private doStart(mode: string): void {
    console.info('WYF_TEST: doStart mode=' + mode + ' game=' + this.pendingGame);
    this.showModeDialog = false;
    const config = createDefaultConfig(this.pendingGame);
    const check = RuleRegistry.get(this.pendingGame).validateConfig(config);
    if (!check.valid) {
      return;
    }
    const settings = SettingsStore.getInstance().get();
    ArchiveService.getInstance().clearCurrentGame();
    const vm: GameSessionVM = new GameSessionVM();
    vm.startNewGame(config, settings.undoLimit);
    this.applySettings(vm, settings);
    this.gotoGame(vm);
  }

  private applySettings(vm: GameSessionVM, settings: AppSettings): void {
    vm.moveConfirmEnabled = settings.moveConfirm;
    vm.boardTheme = settings.boardTheme;
    vm.minimapVisible = settings.minimapDefault;
  }

  private goLan(): void {
    this.showModeDialog = false;
    this.pathStack.pushPathByName('LanPage', this.pendingGame);
  }

  /** 底部上滑 Sheet：grabber + 标题 + 昵称输入 + 两个大选项卡片 + 取消 */
  @Builder
  ModeDialog() {
    Column({ space: SPACE_MD }) {
      Row() {
        Row()
          .width(40)
          .height(4)
          .borderRadius(2)
          .backgroundColor($r('app.color.hairline'))
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .margin({ bottom: 2 })

      Column({ space: 4 }) {
        Text('选择对局方式')
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Text(`${gameVisual(this.pendingGame).shortLabel} · 准备开局`)
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')

      TextInput({ placeholder: '你的昵称', text: this.nickInput })
        .onChange((v: string) => { this.nickInput = v; })
        .height(46)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_tertiary'))
        .backgroundColor($r('app.color.input_bg'))
        .borderRadius(RADIUS_INPUT)
        .border({ width: 1, color: $r('app.color.hairline') })
        .padding({ left: 14, right: 14 })

      // 选项一：本地双人
      Row({ space: SPACE_MD }) {
        Stack({ alignContent: Alignment.Center }) {
          Circle({ width: 46, height: 46 })
            .fill($r('app.color.accent_bg'))
          Text('👥')
            .fontSize(22)
        }
        .width(46)
        .height(46)

        Column({ space: 3 }) {
          Text('本地双人')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text('同屏轮流落子，一机对弈')
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('›')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')
      .padding(14)
      .borderRadius(RADIUS_CARD)
      .backgroundColor($r('app.color.surface_2'))
      .border({ width: 1, color: $r('app.color.hairline') })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
      .onClick(() => { this.doStart('local'); })

      // 选项二：局域网对战
      Row({ space: SPACE_MD }) {
        Stack({ alignContent: Alignment.Center }) {
          Circle({ width: 46, height: 46 })
            .fill($r('app.color.brand_blue_bg'))
          Text('📡')
            .fontSize(22)
        }
        .width(46)
        .height(46)

        Column({ space: 3 }) {
          Text('局域网对战')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          Text('自动扫描同 Wi-Fi 房间，点一下加入，无需输入 IP')
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('›')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')
      .padding(14)
      .borderRadius(RADIUS_CARD)
      .backgroundColor($r('app.color.surface_2'))
      .border({ width: 1, color: $r('app.color.hairline') })
      .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
      .onClick(() => { this.goLan(); })

      Button('取消')
        .fontSize(14)
        .fontColor($r('app.color.btn_plain_text'))
        .backgroundColor($r('app.color.btn_plain_bg'))
        .width('100%')
        .height(44)
        .borderRadius(22)
        .margin({ top: 2 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => { this.showModeDialog = false; })
    }
    .width('100%')
    .constraintSize({ maxWidth: 640 })
    .padding({ left: 20, right: 20, top: 10, bottom: 26 })
    .borderRadius({ topLeft: RADIUS_DIALOG, topRight: RADIUS_DIALOG })
    .backgroundColor($r('app.color.dialog_bg'))
    .shadow({ radius: 30, color: 'rgba(0,0,0,0.28)', offsetY: -6 })
    .transition(TransitionEffect.translate({ y: 420 }).animation({ duration: DUR_SHEET, curve: Curve.EaseOut }))
  }
}

