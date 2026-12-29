// [API 23+] 首页：棋种选择列表（深浅色自适应）
// 位置：entry/src/main/ets/view/pages/HomePage.ets
// 修复说明：模式选择弹窗原通过 .overlay() 挂在内容层上，overlay 包装节点
// 即使渲染空内容也会阻塞其下方所有交互（官方文档明确该行为），导致
// 齿轮/卡片点击与列表滚动全部失效。现改为 Stack 内条件渲染：关闭时
// 不产生任何节点，绝不拦截触摸。

import { GameSessionVM } from '../../viewmodel/GameSessionVM';
import { SessionCarrier } from '../../viewmodel/SessionCarrier';
import { createDefaultConfig, GameType } from '../../core/model/GameTypes';
import { RuleRegistry } from '../../core/rules/RuleRegistry';
import { SettingsStore, type AppSettings } from '../../data/SettingsStore';
import { ArchiveService } from '../../data/ArchiveService';

interface GameEntry {
  gameType: GameType;
  title: string;
  subtitle: string;
  available: boolean;
  emoji: string;
  chipColor: string;
}

@Component
export struct HomePage {
  @Consume('pathStack') pathStack: NavPathStack;
  @State entries: GameEntry[] = [
    { gameType: GameType.GOMOKU, title: '五子棋', subtitle: '15 路 · 可选禁手', available: true, emoji: '⚫', chipColor: '#3A3A3F' },
    { gameType: GameType.XIANGQI, title: '中国象棋', subtitle: '9×10 · 红先 · 将杀/困毙', available: true, emoji: '🀄', chipColor: '#B33A2B' },
    { gameType: GameType.CHESS, title: '国际象棋', subtitle: '8×8 · 白先 · 易位/吃过路兵/升变', available: true, emoji: '♞', chipColor: '#6B4A2B' },
    { gameType: GameType.GO, title: '围棋', subtitle: '19 路 · 数子法 · 贴 3¾ 子', available: true, emoji: '⚪', chipColor: '#4A6A8A' },
    { gameType: GameType.CHINESE_CHECKERS, title: '跳棋', subtitle: '六角星 121 格 · 连跳', available: true, emoji: '🔺', chipColor: '#8A5AA8' }
  ];
  @State showModeDialog: boolean = false;
  @State pendingGame: GameType = GameType.GOMOKU;
  @State nickInput: string = '玩家';

  build() {
    Stack() {
      Column() {
        // ---- 顶部横幅 ----
        Column() {
          Row() {
            Column({ space: 4 }) {
              Text('万弈坊')
                .fontSize(26)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.header_text'))
              Text('五种棋 · 本地双人同屏 · 局域网对战')
                .fontSize(13)
                .fontColor($r('app.color.header_subtext'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Row({ space: 8 }) {
              Row() {
                Text('🕘')
                  .fontSize(18)
                  .fontColor($r('app.color.header_text'))
              }
              .width(40)
              .height(40)
              .justifyContent(FlexAlign.Center)
              .borderRadius(20)
              .backgroundColor('rgba(255,255,255,0.14)')
              .onClick(() => {
                this.pathStack.pushPathByName('HistoryPage', null);
              })

              Row() {
                Text('⚙️')
                  .fontSize(20)
                  .fontColor($r('app.color.header_text'))
              }
              .width(40)
              .height(40)
              .justifyContent(FlexAlign.Center)
              .borderRadius(20)
              .backgroundColor('rgba(255,255,255,0.14)')
              .onClick(() => {
                this.pathStack.pushPathByName('SettingsPage', null);
              })
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 20, right: 20, top: 24, bottom: 22 })
        .linearGradient({
          angle: 160,
          colors: [[$r('app.color.header_grad_start'), 0], [$r('app.color.header_grad_end'), 1]]
        })

        // ---- 棋种列表 ----
        Scroll() {
          Column({ space: 12 }) {
            ForEach(this.entries, (entry: GameEntry) => {
              Row({ space: 14 }) {
                Text(entry.emoji)
                  .fontSize(26)
                  .width(52)
                  .height(52)
                  .textAlign(TextAlign.Center)
                  .borderRadius(16)
                  .backgroundColor(entry.chipColor)

                Column({ space: 4 }) {
                  Text(entry.title)
                    .fontSize(18)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                  Text(entry.subtitle)
                    .fontSize(12)
                    .fontColor($r('app.color.text_secondary'))
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text('›')
                  .fontSize(24)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_tertiary'))
              }
              .width('100%')
              .padding(16)
              .borderRadius(18)
              .backgroundColor($r('app.color.card_bg'))
              .shadow({ radius: 8, color: 'rgba(0,0,0,0.07)', offsetY: 3 })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
              .onClick(() => {
                console.info('WYF_TEST: card clicked ' + entry.title);
                if (entry.available) {
                  this.pendingGame = entry.gameType;
                  this.showModeDialog = true;
                }
              })
            }, (entry: GameEntry): string => entry.gameType)

            Text('v1.0 · 规则引擎离线运行，无需联网')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .margin({ top: 8, bottom: 20 })
          }
          .width('100%')
          .padding({ left: 16, right: 16 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      // 平板/宽屏下居中限宽（640vp），避免卡片被拉满整行显得廉价
      .constraintSize({ maxWidth: 640 })
      .backgroundColor($r('app.color.page_bg'))

      // ---- 模式选择弹窗（条件渲染，关闭时无节点、不拦截触摸） ----
      if (this.showModeDialog) {
        // 半透明遮罩：点击空白处关闭
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('rgba(0,0,0,0.5)')
          .onClick(() => {
            this.showModeDialog = false;
          })

        // 居中容器：自身不参与触摸测试（None），点击穿透到遮罩；弹窗内容正常响应
        Column() {
          this.ModeDialog()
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

  @Builder
  ModeDialog() {
    Column({ space: 14 }) {
      Text('选择对局方式')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))

      Text('本地双人 · 同屏轮流落子')
        .fontSize(12)
        .fontColor($r('app.color.text_secondary'))

      TextInput({ placeholder: '你的昵称', text: this.nickInput })
        .onChange((v: string) => { this.nickInput = v; })
        .height(44)
        .fontSize(14)
        .backgroundColor($r('app.color.input_bg'))
        .borderRadius(10)

      Button('本地双人开始')
        .fontSize(15)
        .width('100%')
        .height(44)
        .backgroundColor($r('app.color.accent'))
        .onClick(() => { this.doStart('local'); })

      Divider()
        .color($r('app.color.text_tertiary'))
        .opacity(0.3)

      Button('局域网对战')
        .fontSize(14)
        .width('100%')
        .height(40)
        .backgroundColor($r('app.color.brand_blue'))
        .onClick(() => {
          this.showModeDialog = false;
          this.pathStack.pushPathByName('LanPage', this.pendingGame);
        })

      Text('自动扫描同 Wi-Fi 房间，点一下即可加入，无需输入 IP')
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))

      Button('取消')
        .fontSize(14)
        .width('100%')
        .height(38)
        .fontColor($r('app.color.btn_plain_text'))
        .backgroundColor($r('app.color.btn_plain_bg'))
        .onClick(() => { this.showModeDialog = false; })
    }
    .width('88%')
    .padding(22)
    .borderRadius(20)
    .backgroundColor($r('app.color.dialog_bg'))
    .shadow({ radius: 24, color: 'rgba(0,0,0,0.3)' })
  }
}
