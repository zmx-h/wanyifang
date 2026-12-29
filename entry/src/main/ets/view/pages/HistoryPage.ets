// [API 23+] 历史对局页：存档列表 · 继续对局 · 复盘 · 删除
// 位置：entry/src/main/ets/view/pages/HistoryPage.ets
// 数据来自 RecordRepo 的索引（index.json 摘要列表），
// 点击条目加载完整棋谱并重放恢复，经 SessionCarrier 进入 GamePage。
// 视觉：分段胶囊筛选、左侧棋种色条 + 状态胶囊卡片、空态引导；扫选 / 多选 / 返回键拦截逻辑完全保留。

import type { RecordSummary } from '../../core/model/GameRecord';
import { GameStatus, GameType } from '../../core/model/GameTypes';
import { ArchiveService } from '../../data/ArchiveService';
import { SessionCarrier } from '../../viewmodel/SessionCarrier';
import { promptAction } from '@kit.ArkUI';
import {
  DUR_BASE, gameVisual, RADIUS_CARD, RADIUS_DIALOG, RADIUS_INPUT, statusTone
} from '../theme/DesignTokens';

/** 筛选标签（null = 全部） */
interface FilterChip {
  label: string;
  gameType: GameType | null;
}

const FILTER_CHIPS: FilterChip[] = [
  { label: '全部', gameType: null },
  { label: '五子棋', gameType: GameType.GOMOKU },
  { label: '中国象棋', gameType: GameType.XIANGQI },
  { label: '国际象棋', gameType: GameType.CHESS },
  { label: '围棋', gameType: GameType.GO },
  { label: '跳棋', gameType: GameType.CHINESE_CHECKERS }
];

@Component
export struct HistoryPage {
  @Consume('pathStack') pathStack: NavPathStack;
  @State summaries: RecordSummary[] = [];
  @State filter: GameType | null = null;
  @State renameShow: boolean = false;
  @State renameId: string = '';
  @State renameInput: string = '';
  @State selectMode: boolean = false;
  @State selectedIds: string[] = [];
  @State confirmShow: boolean = false;
  private scroller: Scroller = new Scroller();
  private sweepActive: boolean = false;
  private sweepStartX: number = 0;
  private sweepStartY: number = 0;
  private sweepPrevY: number = -1;                       // 上一事件指针Y（区间覆盖选择）
  private sweepRects: Map<string, number[]> = new Map(); // 卡片Y区间缓存（扫选期间一次测量）
  private sweepBaseOffset: number = 0;                   // 缓存时刻的滚动偏移
  private sweepListTop: number = 0;                      // 列表视口边界（边缘自动滚动用）
  private sweepListBottom: number = 0;

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    this.summaries = ArchiveService.getInstance().listSummaries();
  }

  private statusText(status: GameStatus): string {
    if (status === GameStatus.PLAYING) {
      return '进行中';
    }
    if (status === GameStatus.RED_WIN) {
      return '红方胜';
    }
    if (status === GameStatus.BLACK_WIN) {
      return '黑方胜';
    }
    if (status === GameStatus.WHITE_WIN) {
      return '白方胜';
    }
    if (status === GameStatus.DRAW) {
      return '平局';
    }
    if (status === GameStatus.PENDING_SCORING) {
      return '待终局计数';
    }
    return '已结束';
  }

  private fmtTime(ts: number): string {
    const d: Date = new Date(ts);
    const m: number = d.getMonth() + 1;
    const day: number = d.getDate();
    return `${m}/${day} ${this.pad(d.getHours())}:${this.pad(d.getMinutes())}`;
  }

  private pad(n: number): string {
    return n < 10 ? `0${n}` : `${n}`;
  }

  /** 进行中局数（顶部副标题统计） */
  private playingCount(): number {
    let n: number = 0;
    for (let i: number = 0; i < this.summaries.length; i++) {
      if (this.summaries[i].status === GameStatus.PLAYING) {
        n++;
      }
    }
    return n;
  }

  private open(s: RecordSummary): void {
    const record = ArchiveService.getInstance().loadRecord(s.id);
    if (record === null) {
      promptAction.showToast({ message: '存档读取失败' });
      return;
    }
    const vm = ArchiveService.getInstance().restore(record);
    if (vm === null) {
      promptAction.showToast({ message: '对局恢复失败' });
      return;
    }
    SessionCarrier.set(vm);
    this.pathStack.pushPathByName('GamePage', vm);
  }

  private remove(s: RecordSummary): void {
    ArchiveService.getInstance().removeRecord(s.id);
    promptAction.showToast({ message: '已删除该对局' });
    this.reload();
  }

  /** 当前筛选下的可见列表 */
  private visibleSummaries(): RecordSummary[] {
    if (this.filter === null) {
      return this.summaries;
    }
    return this.summaries.filter((s: RecordSummary): boolean => s.gameType === this.filter);
  }

  /** 棋种短名（卡片角标） */
  private gameTag(t: GameType): string {
    if (t === GameType.GOMOKU) {
      return '五子棋';
    }
    if (t === GameType.XIANGQI) {
      return '象棋';
    }
    if (t === GameType.CHESS) {
      return '国象';
    }
    if (t === GameType.GO) {
      return '围棋';
    }
    if (t === GameType.CHINESE_CHECKERS) {
      return '跳棋';
    }
    return '对局';
  }

  /** 打开重命名弹窗 */
  private startRename(s: RecordSummary): void {
    this.renameId = s.id;
    this.renameInput = s.title;
    this.renameShow = true;
  }

  // ---- 批量管理 ----

  /** 进入多选模式（清空既有选择） */
  private enterSelectMode(): void {
    this.selectedIds = [];
    this.selectMode = true;
  }

  /** 退出多选模式 */
  private exitSelectMode(): void {
    this.selectMode = false;
    this.selectedIds = [];
  }

  private isSelected(id: string): boolean {
    return this.selectedIds.indexOf(id) >= 0;
  }

  /** 勾选/取消勾选一条 */
  private toggleSelect(id: string): void {
    const i: number = this.selectedIds.indexOf(id);
    if (i >= 0) {
      this.selectedIds.splice(i, 1);
    } else {
      this.selectedIds.push(id);
    }
  }

  /** 全选当前筛选下可见的对局 */
  private selectAllVisible(): void {
    const list: RecordSummary[] = this.visibleSummaries();
    const ids: string[] = [];
    for (let i: number = 0; i < list.length; i++) {
      ids.push(list[i].id);
    }
    this.selectedIds = ids;
  }

  /** 批量删除（确认后调用） */
  private doBatchDelete(): void {
    const ids: string[] = this.selectedIds;
    for (let i: number = 0; i < ids.length; i++) {
      ArchiveService.getInstance().removeRecord(ids[i]);
    }
    const n: number = ids.length;
    this.confirmShow = false;
    this.selectedIds = [];
    this.selectMode = false;
    this.reload();
    promptAction.showToast({ message: `已删除 ${n} 局对局` });
  }

  // ---- 滑动多选：手指扫过的卡片自动勾选 ----
  // 性能要点：扫选激活时一次性缓存所有卡片 Y 区间，之后命中测试纯内存比较，
  // 不再逐帧调用 getRectangleById（同步测量查询是此前卡顿根因）；
  // 滚动偏移差用于把指针换算回缓存坐标系；区间覆盖保证快速滑动不漏选。

  /** 列表容器 touch 事件：移动超阈值(6vp)后进入扫选，扫过的卡片全部勾选 */
  private onListTouch(event: TouchEvent): void {
    if (!this.selectMode) {
      return;
    }
    if (event.type === TouchType.Down) {
      const t: TouchObject = event.touches[0];
      this.sweepActive = false;
      this.sweepStartX = t.windowX;
      this.sweepStartY = t.windowY;
    } else if (event.type === TouchType.Move) {
      const t: TouchObject = event.touches[0];
      if (!this.sweepActive) {
        const dx: number = t.windowX - this.sweepStartX;
        const dy: number = t.windowY - this.sweepStartY;
        if (dx * dx + dy * dy < 36) {
          return;
        }
        this.sweepActive = true;
        this.cacheSweepRects();
        this.sweepPrevY = this.sweepStartY + this.scrollDelta();
      }
      this.sweepSelectAt(t.windowY);
      this.sweepAutoScroll(t.windowY);
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.sweepActive = false;
      this.sweepRects.clear();
    }
  }

  /** 当前滚动偏移与缓存时刻的差值 */
  private scrollDelta(): number {
    return this.scroller.currentOffset().yOffset - this.sweepBaseOffset;
  }

  /** 一次性缓存全部卡片 Y 区间（统一换算为 vp）
   * 官方文档单位：触摸事件 windowY = vp；Scroller.currentOffset/scrollBy = vp；
   * 但 getRectangleById 的 windowOffset/size = px——必须 px2vp 换算，否则生效区域被密度因子压缩 */
  private cacheSweepRects(): void {
    this.sweepRects.clear();
    const ui = this.getUIContext();
    const utils = ui.getComponentUtils();
    const list: RecordSummary[] = this.visibleSummaries();
    for (let i: number = 0; i < list.length; i++) {
      const id: string = list[i].id;
      const rect = utils.getRectangleById(`hcard_${id}`);
      const top: number = ui.px2vp(rect.windowOffset.y);
      this.sweepRects.set(id, [top, top + ui.px2vp(rect.size.height)]);
    }
    const vr = utils.getRectangleById('hlist_scroll');
    this.sweepListTop = ui.px2vp(vr.windowOffset.y);
    this.sweepListBottom = this.sweepListTop + ui.px2vp(vr.size.height);
    this.sweepBaseOffset = this.scroller.currentOffset().yOffset;
  }

  /** 边缘自动滚动：多选模式拖动已被禁用，手指靠近列表边缘时程序化滚屏，
   *  让扫选可以延伸到屏幕外的卡片（越靠近边缘滚得越快） */
  private sweepAutoScroll(gy: number): void {
    const zone: number = 80;
    if (this.sweepListBottom <= this.sweepListTop) {
      return;
    }
    if (gy < this.sweepListTop + zone) {
      const t: number = Math.min(1, (this.sweepListTop + zone - gy) / zone);
      this.scroller.scrollBy(0, -(4 + 12 * t));
    } else if (gy > this.sweepListBottom - zone) {
      const t: number = Math.min(1, (gy - (this.sweepListBottom - zone)) / zone);
      this.scroller.scrollBy(0, 4 + 12 * t);
    }
  }

  /** 区间命中：勾选 [上一指针位置 → 当前指针位置] 扫过的所有卡片 */
  private sweepSelectAt(gy: number): void {
    const delta: number = this.scrollDelta();
    const fy: number = gy + delta;
    const lo: number = Math.min(this.sweepPrevY, fy);
    const hi: number = Math.max(this.sweepPrevY, fy);
    const list: RecordSummary[] = this.visibleSummaries();
    for (let i: number = 0; i < list.length; i++) {
      const id: string = list[i].id;
      if (this.isSelected(id)) {
        continue;
      }
      const range: number[] | undefined = this.sweepRects.get(id);
      if (range === undefined) {
        continue;
      }
      // 卡片区间与扫过区间有交集即选中
      if (range[0] <= hi && range[1] >= lo) {
        this.selectedIds.push(id);
      }
    }
    this.sweepPrevY = fy;
  }

  /** 确认重命名 */
  private confirmRename(): void {
    const ok: boolean = ArchiveService.getInstance().renameRecord(this.renameId, this.renameInput);
    this.renameShow = false;
    if (ok) {
      this.reload();
      promptAction.showToast({ message: '已重命名' });
    } else {
      promptAction.showToast({ message: '名称不能为空' });
    }
  }

  /** 重命名弹窗内容 */
  @Builder
  RenameDialog() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        Circle({ width: 56, height: 56 })
          .fill($r('app.color.brand_blue_bg'))
        Text('✎')
          .fontSize(22)
          .fontColor($r('app.color.brand_blue'))
      }
      .width(56)
      .height(56)
      .margin({ bottom: 12 })

      Text('重命名对局')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .margin({ bottom: 14 })

      TextInput({ text: this.renameInput, placeholder: '输入新的对局名称' })
        .height(46)
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_tertiary'))
        .backgroundColor($r('app.color.input_bg'))
        .borderRadius(RADIUS_INPUT)
        .border({ width: 1, color: $r('app.color.hairline') })
        .onChange((v: string) => {
          this.renameInput = v;
        })

      Row({ space: 10 }) {
        Button('取消')
          .fontSize(14)
          .layoutWeight(1)
          .height(44)
          .borderRadius(22)
          .backgroundColor($r('app.color.btn_plain_bg'))
          .fontColor($r('app.color.btn_plain_text'))
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.renameShow = false;
          })
        Button('确定')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_on_accent'))
          .layoutWeight(1)
          .height(44)
          .borderRadius(22)
          .backgroundColor($r('app.color.accent'))
          .linearGradient({
            angle: 135,
            colors: [[$r('app.color.accent'), 0], [$r('app.color.accent_strong'), 1]]
          })
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.confirmRename();
          })
      }
      .width('100%')
      .margin({ top: 18 })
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

  /** 批量删除确认弹窗内容 */
  @Builder
  DeleteConfirmDialog() {
    Column() {
      Stack({ alignContent: Alignment.Center }) {
        Circle({ width: 56, height: 56 })
          .fill('rgba(208,64,64,0.12)')
        Text('🗑')
          .fontSize(22)
      }
      .width(56)
      .height(56)
      .margin({ bottom: 12 })

      Text('删除对局')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
      Text(`确定删除选中的 ${this.selectedIds.length} 局对局吗？删除后无法恢复。`)
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .textAlign(TextAlign.Center)
        .lineHeight(20)
        .margin({ top: 8, bottom: 18 })

      Row({ space: 10 }) {
        Button('取消')
          .fontSize(14)
          .layoutWeight(1)
          .height(44)
          .borderRadius(22)
          .backgroundColor($r('app.color.btn_plain_bg'))
          .fontColor($r('app.color.btn_plain_text'))
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.confirmShow = false;
          })
        Button('删除')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .layoutWeight(1)
          .height(44)
          .borderRadius(22)
          .backgroundColor($r('app.color.danger'))
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
          .onClick(() => {
            this.doBatchDelete();
          })
      }
      .width('100%')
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

  build() {
    NavDestination() {
      Stack() {
        Column() {
        // ---- 顶栏（普通态 / 多选管理态） ----
        if (!this.selectMode) {
          Row({ space: 10 }) {
            Row() {
              Text('‹')
                .fontSize(24)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
            }
            .width(40)
            .height(40)
            .justifyContent(FlexAlign.Center)
            .borderRadius(20)
            .backgroundColor($r('app.color.surface_1'))
            .border({ width: 1, color: $r('app.color.hairline') })
            .shadow({ radius: 8, color: $r('app.color.shadow'), offsetY: 2 })
            .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.92 })
            .onClick(() => {
              this.pathStack.pop();
            })

            Column({ space: 2 }) {
              Text('历史对局')
                .fontSize(22)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
              Text(`${this.summaries.length} 局存档 · ${this.playingCount()} 局进行中`)
                .fontSize(11)
                .fontColor($r('app.color.text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text('刷新')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.btn_plain_text'))
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .borderRadius(18)
              .backgroundColor($r('app.color.surface_1'))
              .border({ width: 1, color: $r('app.color.hairline') })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
              .onClick(() => {
                this.reload();
              })
            Text('管理')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.summaries.length > 0 ? $r('app.color.accent') : $r('app.color.text_tertiary'))
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .borderRadius(18)
              .backgroundColor($r('app.color.accent_bg'))
              .opacity(this.summaries.length > 0 ? 1 : 0.5)
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
              .onClick(() => {
                if (this.summaries.length > 0) {
                  this.enterSelectMode();
                }
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: 12 })
        } else {
          Row({ space: 8 }) {
            Text('取消')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.btn_plain_text'))
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .borderRadius(18)
              .backgroundColor($r('app.color.surface_1'))
              .border({ width: 1, color: $r('app.color.hairline') })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
              .onClick(() => {
                this.exitSelectMode();
              })
            Text(`已选 ${this.selectedIds.length} 局`)
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
            Text('全选')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.btn_plain_text'))
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .borderRadius(18)
              .backgroundColor($r('app.color.surface_1'))
              .border({ width: 1, color: $r('app.color.hairline') })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
              .onClick(() => {
                this.selectAllVisible();
              })
            Text(`删除(${this.selectedIds.length})`)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.selectedIds.length > 0 ? '#FFFFFF' : $r('app.color.text_tertiary'))
              .padding({ left: 12, right: 12, top: 9, bottom: 9 })
              .borderRadius(18)
              .backgroundColor(this.selectedIds.length > 0
                ? $r('app.color.danger') : $r('app.color.btn_plain_bg'))
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
              .onClick(() => {
                if (this.selectedIds.length > 0) {
                  this.confirmShow = true;
                }
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: 12 })
        }

        // 多选模式提示
        if (this.selectMode) {
          Text('点击或按住滑动卡片即可连续勾选')
            .fontSize(11)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ bottom: 8 })
        }

        // ---- 筛选标签行（有存档时显示，分段胶囊样式，横向可滚动） ----
        if (this.summaries.length > 0) {
          Scroll() {
            Row({ space: 4 }) {
              ForEach(FILTER_CHIPS, (chip: FilterChip) => {
                Text(chip.label)
                  .fontSize(13)
                  .fontWeight(this.filter === chip.gameType ? FontWeight.Medium : FontWeight.Normal)
                  .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                  .borderRadius(17)
                  .backgroundColor(this.filter === chip.gameType
                    ? $r('app.color.accent') : Color.Transparent)
                  .fontColor(this.filter === chip.gameType
                    ? $r('app.color.text_on_accent') : $r('app.color.text_secondary'))
                  .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                  .onClick(() => {
                    this.filter = chip.gameType;
                  })
              }, (chip: FilterChip): string => chip.label)
            }
            .padding(4)
            .borderRadius(21)
            .backgroundColor($r('app.color.surface_1'))
            .border({ width: 1, color: $r('app.color.hairline') })
            .shadow({ radius: 8, color: $r('app.color.shadow'), offsetY: 2 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
          .padding({ left: 16, right: 16 })
          .margin({ bottom: 10 })
        }

        // ---- 列表 ----
        if (this.summaries.length === 0) {
          Column({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              Circle({ width: 104, height: 104 })
                .fill($r('app.color.accent_bg'))
              Text('📜')
                .fontSize(44)
            }
            .width(104)
            .height(104)
            .margin({ bottom: 4 })
            Text('暂无历史对局')
              .fontSize(17)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text('对局中每步会自动存档，也可点「保存」手动归档')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .textAlign(TextAlign.Center)
              .lineHeight(18)
            Button('去下一局')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_on_accent'))
              .height(42)
              .padding({ left: 26, right: 26 })
              .borderRadius(21)
              .margin({ top: 10 })
              .backgroundColor($r('app.color.accent'))
              .linearGradient({
                angle: 135,
                colors: [[$r('app.color.accent'), 0], [$r('app.color.accent_strong'), 1]]
              })
              .shadow({ radius: 12, color: 'rgba(31,122,54,0.28)', offsetY: 5 })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.pathStack.clear();
              })
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
          .padding({ left: 32, right: 32 })
        } else if (this.visibleSummaries().length === 0) {
          Column({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              Circle({ width: 96, height: 96 })
                .fill($r('app.color.surface_2'))
              Text('🔍')
                .fontSize(40)
            }
            .width(96)
            .height(96)
            Text('该棋种暂无对局')
              .fontSize(15)
              .fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          Scroll(this.scroller) {
            Column({ space: 10 }) {
              ForEach(this.visibleSummaries(), (s: RecordSummary) => {
                Row({ space: 10 }) {
                  // 多选模式：左侧勾选指示圈
                  if (this.selectMode) {
                    Text(this.isSelected(s.id) ? '✓' : '')
                      .fontSize(13)
                      .fontWeight(FontWeight.Bold)
                      .width(22)
                      .height(22)
                      .textAlign(TextAlign.Center)
                      .borderRadius(11)
                      .backgroundColor(this.isSelected(s.id)
                        ? $r('app.color.accent') : Color.Transparent)
                      .fontColor('#FFFFFF')
                      .border({
                        width: 1.5,
                        color: this.isSelected(s.id)
                          ? $r('app.color.accent') : $r('app.color.text_tertiary')
                      })
                  }
                  // 左侧棋种色条
                  Column()
                    .width(4)
                    .height(46)
                    .borderRadius(2)
                    .backgroundColor(gameVisual(s.gameType).gradEnd)

                  Column({ space: 6 }) {
                    Row({ space: 6 }) {
                      Text(s.title)
                        .fontSize(15)
                        .fontWeight(FontWeight.Medium)
                        .fontColor($r('app.color.text_primary'))
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                      Text(this.statusText(s.status))
                        .fontSize(10)
                        .fontWeight(FontWeight.Medium)
                        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                        .borderRadius(10)
                        .fontColor(statusTone(s.status).fg)
                        .backgroundColor(statusTone(s.status).bg)
                    }
                    .width('100%')

                    Row({ space: 6 }) {
                      Text(this.gameTag(s.gameType))
                        .fontSize(10)
                        .fontWeight(FontWeight.Medium)
                        .fontColor('#FFFFFF')
                        .padding({ left: 7, right: 7, top: 2, bottom: 2 })
                        .borderRadius(8)
                        .backgroundColor(gameVisual(s.gameType).gradEnd)
                      Text(`${s.moveCount} 手`)
                        .fontSize(11)
                        .fontFamily('monospace')
                        .fontColor($r('app.color.text_secondary'))
                      Text(`· ${this.fmtTime(s.updatedAt)}`)
                        .fontSize(11)
                        .fontFamily('monospace')
                        .fontColor($r('app.color.text_tertiary'))
                    }
                    .width('100%')

                    // 普通模式：显示操作按钮；多选模式隐藏（整卡点击切换勾选）
                    if (!this.selectMode) {
                      Row({ space: 8 }) {
                        Button(s.status === GameStatus.PLAYING ? '继续' : '复盘')
                          .fontSize(12)
                          .fontWeight(FontWeight.Medium)
                          .height(32)
                          .padding({ left: 16, right: 16 })
                          .borderRadius(16)
                          .backgroundColor($r('app.color.accent_bg'))
                          .fontColor($r('app.color.accent'))
                          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                          .onClick(() => {
                            this.open(s);
                          })
                        Blank()
                        Row() {
                          Text('✎')
                            .fontSize(13)
                            .fontColor($r('app.color.btn_plain_text'))
                        }
                        .width(32)
                        .height(32)
                        .justifyContent(FlexAlign.Center)
                        .borderRadius(16)
                        .backgroundColor($r('app.color.surface_2'))
                        .border({ width: 1, color: $r('app.color.hairline') })
                        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
                        .onClick(() => {
                          this.startRename(s);
                        })
                        Row() {
                          Text('🗑')
                            .fontSize(13)
                        }
                        .width(32)
                        .height(32)
                        .justifyContent(FlexAlign.Center)
                        .borderRadius(16)
                        .backgroundColor($r('app.color.surface_2'))
                        .border({ width: 1, color: $r('app.color.hairline') })
                        .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.9 })
                        .onClick(() => {
                          this.remove(s);
                        })
                      }
                      .width('100%')
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                }
                .width('100%')
                .padding(14)
                .borderRadius(RADIUS_CARD)
                .backgroundColor(this.isSelected(s.id) && this.selectMode
                  ? $r('app.color.accent_soft') : $r('app.color.surface_1'))
                .border({
                  width: 1,
                  color: this.isSelected(s.id) && this.selectMode
                    ? $r('app.color.accent') : $r('app.color.hairline')
                })
                .shadow({ radius: 12, color: $r('app.color.shadow'), offsetY: 4 })
                .onClick(() => {
                  if (this.selectMode) {
                    this.toggleSelect(s.id);
                  }
                })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
                .id(`hcard_${s.id}`)
              }, (s: RecordSummary): string => s.id)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 4, bottom: 20 })
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
          // 多选模式禁用拖动滚动：滑动位移 100% 转化为扫选（否则内容跟手滚动吃掉位移，扫选不跟手）
          .enableScrollInteraction(!this.selectMode)
          .id('hlist_scroll')
          .onTouch((event: TouchEvent) => {
            this.onListTouch(event);
          })
        }
      }
      .width('100%')
      .height('100%')
      .linearGradient({
        angle: 165,
        colors: [[$r('app.color.bg_grad_start'), 0], [$r('app.color.bg_grad_end'), 1]]
      })
      .backgroundColor($r('app.color.page_bg'))

        // ---- 重命名弹窗（条件渲染，关闭时无节点） ----
        if (this.renameShow) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('rgba(0,0,0,0.48)')
            .transition(TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut }))
            .onClick(() => {
              this.renameShow = false;
            })

          Column() {
            this.RenameDialog()
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .alignItems(HorizontalAlign.Center)
          .hitTestBehavior(HitTestMode.None)
        }

        // ---- 批量删除确认弹窗 ----
        if (this.confirmShow) {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('rgba(0,0,0,0.48)')
            .transition(TransitionEffect.OPACITY.animation({ duration: DUR_BASE, curve: Curve.EaseOut }))
            .onClick(() => {
              this.confirmShow = false;
            })

          Column() {
            this.DeleteConfirmDialog()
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
    // 侧滑/返回键拦截：弹窗先关弹窗，多选态先退出多选，其余正常返回
    .onBackPressed(() => {
      if (this.confirmShow) {
        this.confirmShow = false;
        return true;
      }
      if (this.renameShow) {
        this.renameShow = false;
        return true;
      }
      if (this.selectMode) {
        this.selectMode = false;
        this.selectedIds = [];
        return true;
      }
      return false;
    })
    .hideTitleBar(true)
  }
}
