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
import { StatsRepo } from '../../data/StatsRepo';
import type { RecordSummary } from '../../core/model/GameRecord';
import { GameStatus } from '../../core/model/GameTypes';
import type { GameTypeStat, MatchStat, StatsSummary } from '../../core/stats/StatsCalculator';
import { summarizeStats } from '../../core/stats/StatsCalculator';
import { AiDifficulty, aiDifficultyLabel } from '../../core/ai/AiTypes';
import {
  DUR_BASE, DUR_FAST, DUR_PRESS, DUR_SHEET, DUR_SLOW, ENTER_OFFSET_Y,
  gameFullName, gameVisual, PRESS_SCALE, RADIUS_CARD, RADIUS_CARD_LG,
  RADIUS_DIALOG, RADIUS_INPUT, SPACE_LG, SPACE_MD, SPACE_XL, STAGGER_MS, statusTone, TOUCH_LG
} from '../theme/DesignTokens';
import type { GameVisual, StatusTone } from '../theme/DesignTokens';


const HERO_TOP: number = 22;
const AI_DIFF_OPTIONS: AiDifficulty[] = [
  AiDifficulty.EASY, AiDifficulty.NORMAL, AiDifficulty.HARD, AiDifficulty.MASTER
];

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
    emoji: '⚫', chip: '15 路', extraChip: '黑棋禁手·近似'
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
  /** 人机配置区展开 / 难度 / 人类是否执先手 */
  @State aiConfigOpen: boolean = false;
  @State aiDifficulty: AiDifficulty = AiDifficulty.NORMAL;
  @State humanFirst: boolean = true;
  @State entered: boolean = false;
  @State pressedKey: string = '';
  @State pressedBtn: string = '';
  @State statTotal: number = 0;
  @State statPlaying: number = 0;
  @State statFinished: number = 0;
  /** 本机战绩面板 */
  @State showStatsSheet: boolean = false;
  @State statsLoading: boolean = false;
  @State statsSummary: StatsSummary | null = null;
  private statTimer: number = -1;
  /** 页面已销毁标志 + 异步令牌：异步统计返回时页面已销毁/有更新请求则丢弃 */
  private disposed: boolean = false;
  private statToken: number = 0;
  private sheetToken: number = 0;

  aboutToAppear(): void {
    this.disposed = false;
    this.refreshStats();
    // Index 启动时异步 await 设置加载后才 init 存档/战绩服务：延迟再取一次统计，无数据时保持 0
    if (this.statTimer >= 0) {
      clearTimeout(this.statTimer);
    }
    this.statTimer = setTimeout(() => {
      this.statTimer = -1;
      if (!this.disposed) {
        this.refreshStats();
      }
    }, 400);
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.statToken++;
    this.sheetToken++;
    if (this.statTimer >= 0) {
      clearTimeout(this.statTimer);
      this.statTimer = -1;
    }
  }

  /**
   * 刷新首页统计胶囊：优先读本机战绩库（SQLite，异步），不可用/失败时回退旧的存档索引逻辑。
   * 异步返回后若页面已销毁或有更新的请求则丢弃，避免回写已销毁组件。
   */
  private async refreshStats(): Promise<void> {
    const token: number = ++this.statToken;
    let sum: StatsSummary | null = null;
    try {
      sum = await StatsRepo.getInstance().summary();
    } catch (e) {
      sum = null;
    }
    if (this.disposed || token !== this.statToken) {
      return;
    }
    if (sum !== null) {
      this.statTotal = sum.total;
      this.statPlaying = sum.playing;
      this.statFinished = sum.finished;
      if (this.showStatsSheet) {
        this.statsSummary = sum;
      }
      return;
    }
    this.refreshStatsFromArchive();
  }

  /** 旧逻辑回退：从存档索引统计全部 / 进行中 / 已结束（无数据优雅显示 0） */
  private refreshStatsFromArchive(): void {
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

  /** 打开本机战绩面板：轻量占位后异步加载聚合结果 */
  private openStatsSheet(): void {
    this.showStatsSheet = true;
    this.statsLoading = true;
    this.statsSummary = null;
    const token: number = ++this.sheetToken;
    this.loadStats(token);
  }

  private async loadStats(token: number): Promise<void> {
    let sum: StatsSummary | null = null;
    try {
      sum = await StatsRepo.getInstance().summary();
    } catch (e) {
      sum = null;
    }
    if (this.disposed || token !== this.sheetToken) {
      return;
    }
    if (sum === null) {
      sum = this.fallbackSummary();
    }
    this.statsSummary = sum;
    this.statsLoading = false;
  }

  /** 战绩库不可用时从存档索引临时拼装（仅总览与按棋种局数/最近对局可用，胜负分布未知） */
  private fallbackSummary(): StatsSummary {
    const list: RecordSummary[] = ArchiveService.getInstance().listSummaries();
    const stats: MatchStat[] = [];
    for (let i: number = 0; i < list.length; i++) {
      const s: RecordSummary = list[i];
      const m: MatchStat = {
        id: s.id,
        gameType: s.gameType,
        mode: 'local',
        status: s.status,
        winner: -1,
        moveCount: s.moveCount,
        durationMs: s.totalElapsedMs,
        endedAt: s.updatedAt > 0 ? s.updatedAt : s.createdAt
      };
      stats.push(m);
    }
    return summarizeStats(stats);
  }

  // ---- 战绩面板展示辅助（纯读取） ----

  private sumTotal(): number {
    const s: StatsSummary | null = this.statsSummary;
    return s === null ? 0 : s.total;
  }

  private sumFinished(): number {
    const s: StatsSummary | null = this.statsSummary;
    return s === null ? 0 : s.finished;
  }

  private sumPlaying(): number {
    const s: StatsSummary | null = this.statsSummary;
    return s === null ? 0 : s.playing;
  }

  private sumFirstWins(): number {
    const s: StatsSummary | null = this.statsSummary;
    return s === null ? 0 : s.firstWins;
  }

  private sumSecondWins(): number {
    const s: StatsSummary | null = this.statsSummary;
    return s === null ? 0 : s.secondWins;
  }

  private sumDraws(): number {
    const s: StatsSummary | null = this.statsSummary;
    return s === null ? 0 : s.draws;
  }

  private sumAvgMoves(): number {
    const s: StatsSummary | null = this.statsSummary;
    return s === null ? 0 : s.avgMoves;
  }

  private sumAvgDurationMs(): number {
    const s: StatsSummary | null = this.statsSummary;
    return s === null ? 0 : s.avgDurationMs;
  }

  /** 分胜负率 = (先手胜 + 后手胜) / 已结束；无已结束对局显示 — */
  private winRateText(): string {
    const s: StatsSummary | null = this.statsSummary;
    if (s === null || s.finished <= 0) {
      return '—';
    }
    const decided: number = s.firstWins + s.secondWins;
    if (decided <= 0) {
      return '—';
    }
    return `${Math.round((decided / s.finished) * 100)}%`;
  }

  private typeStats(): GameTypeStat[] {
    const s: StatsSummary | null = this.statsSummary;
    if (s === null) {
      return [];
    }
    // 仅展示有对局的棋种（按统计输出顺序 = 枚举顺序）
    const out: GameTypeStat[] = [];
    for (let i: number = 0; i < s.byGameType.length; i++) {
      if (s.byGameType[i].total > 0) {
        out.push(s.byGameType[i]);
      }
    }
    return out;
  }

  private recentList(): MatchStat[] {
    const s: StatsSummary | null = this.statsSummary;
    return s === null ? [] : s.recent;
  }

  private gameEmoji(t: string): string {
    if (t === GameType.GOMOKU) {
      return '⚫';
    }
    if (t === GameType.XIANGQI) {
      return '🀄';
    }
    if (t === GameType.CHESS) {
      return '♞';
    }
    if (t === GameType.GO) {
      return '⚪';
    }
    if (t === GameType.CHINESE_CHECKERS) {
      return '🔺';
    }
    return '🎲';
  }

  private resultLabel(m: MatchStat): string {
    if (m.status === GameStatus.PLAYING) {
      return '进行中';
    }
    if (m.winner === 0) {
      return '先手胜';
    }
    if (m.winner === 1) {
      return '后手胜';
    }
    return '和棋';
  }

  private resultTone(m: MatchStat): StatusTone {
    const tone: StatusTone = statusTone(m.status);
    return tone;
  }

  private pad2(n: number): string {
    return n < 10 ? `0${n}` : `${n}`;
  }

  /** 相对时间（<7 天）或本地 M/D HH:mm */
  private fmtRelativeTime(ts: number): string {
    if (!(ts > 0)) {
      return '—';
    }
    const diff: number = Date.now() - ts;
    if (diff >= 0 && diff < 60000) {
      return '刚刚';
    }
    if (diff >= 0 && diff < 3600000) {
      return `${Math.floor(diff / 60000)} 分钟前`;
    }
    if (diff >= 0 && diff < 86400000) {
      return `${Math.floor(diff / 3600000)} 小时前`;
    }
    if (diff >= 0 && diff < 7 * 86400000) {
      return `${Math.floor(diff / 86400000)} 天前`;
    }
    const d: Date = new Date(ts);
    return `${d.getMonth() + 1}/${d.getDate()} ${this.pad2(d.getHours())}:${this.pad2(d.getMinutes())}`;
  }

  /** 毫秒时长 -> 可读文本（0 显示 —） */
  private fmtDuration(ms: number): string {
    if (!(ms > 0)) {
      return '—';
    }
    const totalSec: number = Math.round(ms / 1000);
    if (totalSec < 60) {
      return `${totalSec} 秒`;
    }
    const min: number = Math.floor(totalSec / 60);
    const sec: number = totalSec % 60;
    if (min < 60) {
      return sec > 0 ? `${min} 分 ${sec} 秒` : `${min} 分钟`;
    }
    const hour: number = Math.floor(min / 60);
    return `${hour} 小时 ${min % 60} 分`;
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
    this.aiConfigOpen = false;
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
              Text('五种棋 · 本地双人 · 人机对决 · 联机')
                .fontSize(12)
                .fontColor($r('app.color.text_secondary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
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

          // ---- 统计胶囊（可点击打开「本机战绩」面板） ----
          Row({ space: 4 }) {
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
            .layoutWeight(1)

            Text('战绩 ›')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent'))
              .padding({ left: 6, right: 4, top: 6, bottom: 6 })
          }
          .width('100%')
          .padding({ top: 10, bottom: 10, left: 6, right: 8 })
          .borderRadius(20)
          .backgroundColor($r('app.color.glass_bg'))
          .border({ width: 1, color: $r('app.color.glass_border') })
          .shadow({ radius: 14, color: $r('app.color.shadow'), offsetY: 5 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
          .onClick(() => {
            this.openStatsSheet();
          })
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

      // ---- 本机战绩 Sheet（条件渲染，关闭时无节点、不拦截触摸） ----
      if (this.showStatsSheet) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('rgba(0,0,0,0.46)')
          .transition(TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut }))
          .onClick(() => {
            this.showStatsSheet = false;
          })

        Column() {
          this.StatsSheet()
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

  /** 开始人机对局：人类执先手 → AI 执后手(1)；人类执后手 → AI 先手(0) */
  private doStartAi(): void {
    console.info('WYF_TEST: doStart mode=ai game=' + this.pendingGame
      + ' difficulty=' + this.aiDifficulty + ' humanFirst=' + this.humanFirst);
    this.showModeDialog = false;
    this.aiConfigOpen = false;
    const config = createDefaultConfig(this.pendingGame);
    const check = RuleRegistry.get(this.pendingGame).validateConfig(config);
    if (!check.valid) {
      return;
    }
    const settings = SettingsStore.getInstance().get();
    ArchiveService.getInstance().clearCurrentGame();
    const vm: GameSessionVM = new GameSessionVM();
    const aiSide: number = this.humanFirst ? 1 : 0;
    vm.startAiGame(config, settings.undoLimit, aiSide, this.aiDifficulty);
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

  /** 底部上滑 Sheet：grabber + 标题 + 昵称输入 + 三种对局方式 + 人机配置 + 取消（超高可滚动） */
  @Builder
  ModeDialog() {
    Scroll() {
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

        // 选项三：人机对决（点击展开难度/执子配置）
        Row({ space: SPACE_MD }) {
          Stack({ alignContent: Alignment.Center }) {
            Circle({ width: 46, height: 46 })
              .fill($r('app.color.accent_bg'))
            Text('🤖')
              .fontSize(22)
          }
          .width(46)
          .height(46)

          Column({ space: 3 }) {
            Text('人机对决')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text('与本地 AI 对弈 · 四档难度 · 离线可玩')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text(this.aiConfigOpen ? '⌄' : '›')
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.aiConfigOpen ? $r('app.color.accent') : $r('app.color.text_tertiary'))
        }
        .width('100%')
        .padding(14)
        .borderRadius(RADIUS_CARD)
        .backgroundColor(this.aiConfigOpen ? $r('app.color.accent_soft') : $r('app.color.surface_2'))
        .border({ width: 1, color: this.aiConfigOpen ? $r('app.color.accent') : $r('app.color.hairline') })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
        .onClick(() => { this.aiConfigOpen = !this.aiConfigOpen; })

        if (this.aiConfigOpen) {
          this.AiConfigPanel()
        }

        Button('取消')
          .fontSize(14)
          .fontColor($r('app.color.btn_plain_text'))
          .backgroundColor($r('app.color.btn_plain_bg'))
          .width('100%')
          .height(44)
          .borderRadius(22)
          .margin({ top: 2 })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.aiConfigOpen = false;
            this.showModeDialog = false;
          })
      }
      .width('100%')
    }
    .width('100%')
    .constraintSize({ maxWidth: 640, maxHeight: '86%' })
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .padding({ left: 20, right: 20, top: 10, bottom: 26 })
    .borderRadius({ topLeft: RADIUS_DIALOG, topRight: RADIUS_DIALOG })
    .backgroundColor($r('app.color.dialog_bg'))
    .shadow({ radius: 30, color: 'rgba(0,0,0,0.28)', offsetY: -6 })
    .transition(TransitionEffect.translate({ y: 420 }).animation({ duration: DUR_SHEET, curve: Curve.EaseOut }))
  }

  /** 人机配置面板：四档难度胶囊 + 执子选择 + 开始人机对局 */
  @Builder
  AiConfigPanel() {
    Column({ space: 10 }) {
      Text('难度')
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')

      Row({ space: 8 }) {
        ForEach(AI_DIFF_OPTIONS, (d: AiDifficulty) => {
          Text(aiDifficultyLabel(d))
            .fontSize(13)
            .fontWeight(this.aiDifficulty === d ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(this.aiDifficulty === d ? $r('app.color.text_on_accent') : $r('app.color.text_secondary'))
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
            .height(36)
            .borderRadius(18)
            .backgroundColor(this.aiDifficulty === d ? $r('app.color.accent') : $r('app.color.surface_2'))
            .border({ width: 1, color: this.aiDifficulty === d ? $r('app.color.accent') : $r('app.color.hairline') })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
            .onClick(() => {
              this.aiDifficulty = d;
            })
        }, (d: AiDifficulty): string => `ai_diff_${d}`)
      }
      .width('100%')

      Text('执子')
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')

      Row({ space: 8 }) {
        Text('执先手')
          .fontSize(13)
          .fontWeight(this.humanFirst ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(this.humanFirst ? $r('app.color.accent') : $r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .height(36)
          .borderRadius(18)
          .backgroundColor(this.humanFirst ? $r('app.color.accent_bg') : $r('app.color.surface_2'))
          .border({ width: 1, color: this.humanFirst ? $r('app.color.accent') : $r('app.color.hairline') })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick(() => {
            this.humanFirst = true;
          })
        Text('执后手')
          .fontSize(13)
          .fontWeight(!this.humanFirst ? FontWeight.Bold : FontWeight.Normal)
          .fontColor(!this.humanFirst ? $r('app.color.accent') : $r('app.color.text_secondary'))
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
          .height(36)
          .borderRadius(18)
          .backgroundColor(!this.humanFirst ? $r('app.color.accent_bg') : $r('app.color.surface_2'))
          .border({ width: 1, color: !this.humanFirst ? $r('app.color.accent') : $r('app.color.hairline') })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick(() => {
            this.humanFirst = false;
          })
      }
      .width('100%')

      Text(this.humanFirst ? '先手先落子：你执先手，AI 执后手' : '执后手时 AI 先走，你执后手')
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .width('100%')

      Button('开始人机对局')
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
        .shadow({ radius: 12, color: 'rgba(31,122,54,0.28)', offsetY: 5 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => {
          this.doStartAi();
        })
    }
    .width('100%')
    .padding(14)
    .borderRadius(RADIUS_CARD)
    .backgroundColor($r('app.color.surface_2'))
    .border({ width: 1, color: $r('app.color.hairline') })
  }

  /** 本机战绩 Sheet：总览 + 按棋种分布 + 最近 5 局（loading 占位 / 空态） */
  @Builder
  StatsSheet() {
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

      Row() {
        Column({ space: 2 }) {
          Text('本机战绩')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
          Text('仅统计保存在本机的对局（本地 · 人机 · 局域网）')
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('📊')
          .fontSize(22)
      }
      .width('100%')

      if (this.statsLoading) {
        Column({ space: 10 }) {
          LoadingProgress()
            .width(24)
            .height(24)
            .color($r('app.color.accent'))
          Text('正在汇总本机战绩…')
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
          Row({ space: 8 }) {
            Row().height(8).layoutWeight(3).borderRadius(4).backgroundColor($r('app.color.surface_2'))
            Row().height(8).layoutWeight(2).borderRadius(4).backgroundColor($r('app.color.surface_2'))
            Row().height(8).layoutWeight(1).borderRadius(4).backgroundColor($r('app.color.surface_2'))
          }
          .width('72%')
        }
        .width('100%')
        .padding({ top: 26, bottom: 26 })
        .alignItems(HorizontalAlign.Center)
      } else if (this.sumTotal() === 0) {
        Column({ space: 8 }) {
          Text('🪹')
            .fontSize(34)
          Text('还没有对局，去下一局吧')
            .fontSize(14)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .padding({ top: 28, bottom: 28 })
        .alignItems(HorizontalAlign.Center)
      } else {
        Scroll() {
          Column({ space: SPACE_MD }) {
            this.StatsOverview()
            this.StatsByType()
            this.StatsRecent()
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: 420 })
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }

      Button('关闭')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.btn_plain_text'))
        .backgroundColor($r('app.color.btn_plain_bg'))
        .width('100%')
        .height(44)
        .borderRadius(22)
        .margin({ top: 2 })
        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
        .onClick(() => { this.showStatsSheet = false; })
    }
    .width('100%')
    .constraintSize({ maxWidth: 640 })
    .padding({ left: 20, right: 20, top: 10, bottom: 26 })
    .borderRadius({ topLeft: RADIUS_DIALOG, topRight: RADIUS_DIALOG })
    .backgroundColor($r('app.color.dialog_bg'))
    .shadow({ radius: 30, color: 'rgba(0,0,0,0.28)', offsetY: -6 })
    .transition(TransitionEffect.translate({ y: 420 }).animation({ duration: DUR_SHEET, curve: Curve.EaseOut }))
  }

  @Builder
  StatsOverview() {
    Column({ space: 10 }) {
      Row() {
        this.OverviewCell('总对局', `${this.sumTotal()}`)
        this.OverviewCell('已结束', `${this.sumFinished()}`)
        this.OverviewCell('进行中', `${this.sumPlaying()}`)
      }
      .width('100%')

      Row() {
        this.OverviewCell('先手胜', `${this.sumFirstWins()}`)
        this.OverviewCell('后手胜', `${this.sumSecondWins()}`)
        this.OverviewCell('和棋', `${this.sumDraws()}`)
      }
      .width('100%')

      Row() {
        this.OverviewCell('平均手数', `${this.sumAvgMoves()}`)
        this.OverviewCell('平均用时', this.fmtDuration(this.sumAvgDurationMs()))
        this.OverviewCell('胜率', this.winRateText())
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 6, right: 6, top: 12, bottom: 12 })
    .borderRadius(RADIUS_CARD)
    .backgroundColor($r('app.color.surface_2'))
    .border({ width: 1, color: $r('app.color.hairline') })
  }

  @Builder
  OverviewCell(label: string, value: string) {
    Column({ space: 3 }) {
      Text(value)
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .fontFamily('monospace')
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  StatsByType() {
    Column({ space: 8 }) {
      Row() {
        Text('按棋种')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_secondary'))
        Blank()
        Text('先手胜 / 后手胜 / 和棋')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')

      ForEach(this.typeStats(), (t: GameTypeStat) => {
        this.TypeRow(t)
      }, (t: GameTypeStat): string => t.gameType)
    }
    .width('100%')
  }

  @Builder
  TypeRow(t: GameTypeStat) {
    Column({ space: 7 }) {
      Row({ space: 8 }) {
        Stack({ alignContent: Alignment.Center }) {
          Circle({ width: 30, height: 30 })
            .fill(gameVisual(t.gameType).gradStart)
          Text(this.gameEmoji(t.gameType))
            .fontSize(15)
        }
        .width(30)
        .height(30)

        Text(gameFullName(t.gameType))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))

        Blank()

        Text(`${t.total} 局`)
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .fontFamily('monospace')
      }
      .width('100%')

      // 胜/负/和分布横条：先手胜 = 主题亮色，后手胜 = 主题深色，和棋 = 中性灰
      Row({ space: 2 }) {
        if (t.firstWins > 0) {
          Row()
            .height(6)
            .layoutWeight(t.firstWins)
            .borderRadius(3)
            .backgroundColor(gameVisual(t.gameType).gradEnd)
        }
        if (t.secondWins > 0) {
          Row()
            .height(6)
            .layoutWeight(t.secondWins)
            .borderRadius(3)
            .backgroundColor(gameVisual(t.gameType).gradStart)
        }
        if (t.draws > 0) {
          Row()
            .height(6)
            .layoutWeight(t.draws)
            .borderRadius(3)
            .backgroundColor($r('app.color.text_tertiary'))
        }
        if (t.finished === 0) {
          Row()
            .height(6)
            .layoutWeight(1)
            .borderRadius(3)
            .backgroundColor($r('app.color.hairline'))
        }
      }
      .width('100%')
      .height(6)

      Row() {
        Text(`先手胜 ${t.firstWins} · 后手胜 ${t.secondWins} · 和 ${t.draws}`)
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
        Blank()
        Text(`均 ${t.avgMoves} 手 · ${this.fmtDuration(t.avgDurationMs)}`)
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .fontFamily('monospace')
      }
      .width('100%')
    }
    .width('100%')
    .padding(10)
    .borderRadius(RADIUS_CARD)
    .backgroundColor($r('app.color.surface_2'))
    .border({ width: 1, color: $r('app.color.hairline') })
  }

  @Builder
  StatsRecent() {
    Column({ space: 8 }) {
      Text('最近对局')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')

      if (this.recentList().length === 0) {
        Text('暂无最近对局')
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
      } else {
        ForEach(this.recentList(), (m: MatchStat) => {
          this.RecentRow(m)
        }, (m: MatchStat): string => m.id)
      }
    }
    .width('100%')
  }

  @Builder
  RecentRow(m: MatchStat) {
    Row({ space: 10 }) {
      Stack({ alignContent: Alignment.Center }) {
        Circle({ width: 32, height: 32 })
          .fill(gameVisual(m.gameType).gradStart)
        Text(this.gameEmoji(m.gameType))
          .fontSize(15)
      }
      .width(32)
      .height(32)

      Column({ space: 2 }) {
        Text(gameFullName(m.gameType))
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Text(`${this.fmtRelativeTime(m.endedAt)} · ${m.moveCount} 手${m.mode === 'remote' ? ' · 联机' : (m.mode === 'ai' ? ' · 人机' : '')}`)
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.resultLabel(m))
        .fontSize(11)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.resultTone(m).fg)
        .padding({ left: 9, right: 9, top: 4, bottom: 4 })
        .borderRadius(11)
        .backgroundColor(this.resultTone(m).bg)
    }
    .width('100%')
    .padding(10)
    .borderRadius(RADIUS_CARD)
    .backgroundColor($r('app.color.surface_2'))
    .border({ width: 1, color: $r('app.color.hairline') })
  }
}

