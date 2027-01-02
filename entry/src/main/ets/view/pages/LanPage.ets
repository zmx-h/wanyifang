// [API 23+] 局域网对战大厅：进入即自动扫描同 Wi-Fi 房间，点卡片加入，一键创建房间，或扫主机邀请二维码直接进房
// 位置：entry/src/main/ets/view/pages/LanPage.ets
// 交互：
//   - 进入页面自动开始 UDP 监听（onShown），离开自动停止（onHidden）
//   - 房间列表实时刷新：主机每 2s 广播一包，>6s 未收到则从列表剔除
//   - 创建房间 = VM.startRemoteHost（TCP 监听 + UDP 广播本机房间）
//   - 点房间卡片 = VM.joinRemote（自动连主机 IP，无需手输）
//   - 扫码加入 = 相机权限 -> ScanKit 扫邀请码 -> parseJoinTicket -> joinTicketToConfig -> VM.joinRemote
// 视觉：轻量雷达脉冲（环形扩散呼吸，随扫描启停清理定时器）、卡片化房间列表与醒目开房按钮。

import { GameSessionVM } from '../../viewmodel/GameSessionVM';
import { SessionCarrier } from '../../viewmodel/SessionCarrier';
import { createDefaultConfig, GameType, type GameConfig } from '../../core/model/GameTypes';
import { SettingsStore, type AppSettings } from '../../data/SettingsStore';
import { ArchiveService } from '../../data/ArchiveService';
import { LanDiscovery } from '../../data/LanTransport';
import { QrCodeService } from '../../data/QrCodeService';
import { FeedbackService } from '../../data/FeedbackService';
import { ScanCode } from '../../data/QrCodeService';
import type { ScanOutcome } from '../../data/QrCodeService';
import { joinTicketToConfig, parseJoinTicket, type JoinTicket } from '../../core/net/JoinTicket';
import type { LanRoomInfo } from '../../core/net/LanProtocol';
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import {
  DUR_PULSE, RADIUS_CARD, RADIUS_INPUT, SPACE_SM
} from '../theme/DesignTokens';

interface RoomEntry {
  key: string;
  room: LanRoomInfo;
  lastSeen: number;
}

interface GameChip {
  gameType: GameType;
  title: string;
  emoji: string;
}

const GAME_CHIPS: GameChip[] = [
  { gameType: GameType.GOMOKU, title: '五子棋', emoji: '⚫' },
  { gameType: GameType.XIANGQI, title: '中国象棋', emoji: '🀄' },
  { gameType: GameType.CHESS, title: '国际象棋', emoji: '♞' },
  { gameType: GameType.GO, title: '围棋', emoji: '⚪' },
  { gameType: GameType.CHINESE_CHECKERS, title: '跳棋', emoji: '🔺' }
];

const ROOM_STALE_MS: number = 6000; // 超过该时长未收到广播视为离线下架

@Component
export struct LanPage {
  @Consume('pathStack') pathStack: NavPathStack;
  @State gameType: GameType = GameType.GOMOKU;
  @State rooms: RoomEntry[] = [];
  @State nickInput: string = '玩家';
  @State busy: boolean = false;
  @State scanning: boolean = false;
  @State pulseOn: boolean = false;
  @State pressedCreate: boolean = false;
  private discovery: LanDiscovery = new LanDiscovery();
  private seen: Map<string, RoomEntry> = new Map();
  private pruneTimer: number = -1;
  private pulseTimer: number = -1;
  /** 页面已销毁标志：扫码 / 加入的异步回调返回后不再重启扫描或跳转 */
  private disposed: boolean = false;

  build() {
    NavDestination() {
      Column() {
        // ---- 顶栏：返回 + 标题 + 扫描状态（雷达脉冲） ----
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
            Text('局域网对战')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text('同一 Wi-Fi 自动发现 · 也可扫码加入')
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Row({ space: 2 }) {
            this.PulseRings(14)
            Text('扫描中')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent'))
          }
          .padding({ left: 8, right: 12, top: 6, bottom: 6 })
          .borderRadius(16)
          .backgroundColor($r('app.color.accent_bg'))
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 12 })

        // ---- 昵称 + 创建房间 ----
        Row({ space: 10 }) {
          TextInput({ placeholder: '你的昵称', text: this.nickInput })
            .onChange((v: string) => {
              this.nickInput = v;
            })
            .height(46)
            .fontSize(14)
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .backgroundColor($r('app.color.input_bg'))
            .borderRadius(RADIUS_INPUT)
            .border({ width: 1, color: $r('app.color.hairline') })
            .padding({ left: 14, right: 14 })
            .layoutWeight(1)

          Button(`创建${this.gameName(this.gameType)}房间`)
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_on_accent'))
            .height(46)
            .padding({ left: 18, right: 18 })
            .borderRadius(23)
            .labelStyle({ minFontSize: 12 })
            .backgroundColor($r('app.color.accent'))
            .linearGradient({
              angle: 135,
              colors: [[$r('app.color.accent'), 0], [$r('app.color.accent_strong'), 1]]
            })
            .shadow({ radius: 12, color: 'rgba(31,122,54,0.30)', offsetY: 5 })
            .opacity(this.busy ? 0.5 : 1)
            .scale({ x: this.pressedCreate ? 0.96 : 1, y: this.pressedCreate ? 0.96 : 1 })
            .animation({ duration: 140, curve: Curve.EaseOut })
            .onTouch((event: TouchEvent) => {
              if (event.type === TouchType.Down) {
                this.pressedCreate = true;
              } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
                this.pressedCreate = false;
              }
            })
            .enabled(!this.busy)
            .onClick(() => {
              this.doHost();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 2, bottom: 10 })

        // ---- 棋种切换（创建房间用） ----
        Scroll() {
          Row({ space: SPACE_SM }) {
            ForEach(GAME_CHIPS, (chip: GameChip) => {
              Text(`${chip.emoji} ${chip.title}`)
                .fontSize(13)
                .fontWeight(this.gameType === chip.gameType ? FontWeight.Medium : FontWeight.Normal)
                .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                .borderRadius(18)
                .fontColor(this.gameType === chip.gameType
                  ? $r('app.color.text_on_accent') : $r('app.color.text_secondary'))
                .backgroundColor(this.gameType === chip.gameType
                  ? $r('app.color.accent') : $r('app.color.surface_1'))
                .border({
                  width: 1,
                  color: this.gameType === chip.gameType
                    ? $r('app.color.accent') : $r('app.color.hairline')
                })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
                .onClick(() => {
                  this.gameType = chip.gameType;
                })
            }, (chip: GameChip): string => chip.gameType)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .margin({ bottom: 4 })

        // ---- 扫码加入：扫主机邀请二维码直接进房（UDP 房间列表作为回退保留） ----
        Column() {
          Row({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              Circle({ width: 34, height: 34 })
                .fill($r('app.color.accent_bg'))
              Text('📷')
                .fontSize(16)
            }
            .width(34)
            .height(34)

            Column({ space: 2 }) {
              Text('扫码加入')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Text('扫主机邀请二维码，直接进入对局')
                .fontSize(11)
                .fontColor($r('app.color.text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Text(this.scanning ? '扫码中…' : '扫码 ›')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.accent'))
              .padding({ left: 12, right: 12, top: 8, bottom: 8 })
              .borderRadius(17)
              .backgroundColor($r('app.color.accent_bg'))
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 9, bottom: 9 })
          .borderRadius(RADIUS_CARD)
          .backgroundColor($r('app.color.surface_1'))
          .border({ width: 1, color: $r('app.color.hairline') })
          .shadow({ radius: 12, color: $r('app.color.shadow'), offsetY: 4 })
          .opacity(this.scanning || this.busy ? 0.55 : 1)
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
          .onClick(() => {
            this.doScanJoin();
          })
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 10 })

        // ---- 房间列表 / 空态 ----
        if (this.rooms.length === 0) {
          Column({ space: 10 }) {
            Stack({ alignContent: Alignment.Center }) {
              this.PulseRings(56)
              Circle({ width: 86, height: 86 })
                .fill($r('app.color.accent_bg'))
              Text('📡')
                .fontSize(36)
            }
            .width(150)
            .height(150)

            Text('正在扫描同 Wi-Fi 下的房间…')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.text_primary'))
            Text('让对方也打开万弈坊进入局域网对战，\n房间会自动出现在这里')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
              .textAlign(TextAlign.Center)
              .lineHeight(20)
          }
          .width('100%')
          .layoutWeight(1)
          .justifyContent(FlexAlign.Center)
        } else {
          Scroll() {
            Column({ space: 10 }) {
              ForEach(this.rooms, (entry: RoomEntry) => {
                Row({ space: 12 }) {
                  Stack({ alignContent: Alignment.Center }) {
                    Circle({ width: 46, height: 46 })
                      .fill($r('app.color.accent_bg'))
                    Text('📡')
                      .fontSize(20)
                  }
                  .width(46)
                  .height(46)

                  Column({ space: 4 }) {
                    Text(entry.room.roomName)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor($r('app.color.text_primary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${this.gameName(entry.room.gameType)} · ${entry.room.hostAddress} · ${entry.room.playerCount}/${entry.room.maxPlayers} 人`)
                      .fontSize(12)
                      .fontColor($r('app.color.text_secondary'))
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Text('加入 ›')
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_on_accent'))
                    .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                    .borderRadius(17)
                    .backgroundColor($r('app.color.accent'))
                    .linearGradient({
                      angle: 135,
                      colors: [[$r('app.color.accent'), 0], [$r('app.color.accent_strong'), 1]]
                    })
                    .shadow({ radius: 8, color: 'rgba(31,122,54,0.28)', offsetY: 3 })
                }
                .width('100%')
                .padding(14)
                .borderRadius(RADIUS_CARD)
                .backgroundColor($r('app.color.surface_1'))
                .border({ width: 1, color: $r('app.color.hairline') })
                .shadow({ radius: 12, color: $r('app.color.shadow'), offsetY: 4 })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.97 })
                .onClick(() => {
                  this.doJoin(entry.room);
                })
              }, (entry: RoomEntry): string => entry.key)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 8, bottom: 20 })
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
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
    .onReady((ctx: NavDestinationContext) => {
      const p: string = ctx.pathInfo.param as string;
      if (typeof p === 'string') {
        this.gameType = p as GameType;
      }
    })
    .onShown(() => {
      this.disposed = false;
      this.startScan();
    })
    .onHidden(() => {
      this.stopScan();
    })
    .hideTitleBar(true)
  }

  /** 轻量雷达脉冲：两层同心圆扩散并淡出（依赖 pulseOn 由脉冲定时器驱动，随扫描停止清理） */
  @Builder
  PulseRings(d: number) {
    Stack({ alignContent: Alignment.Center }) {
      Circle({ width: d, height: d })
        .fill(Color.Transparent)
        .stroke($r('app.color.accent'))
        .strokeWidth(1.6)
        .opacity(this.pulseOn ? 0 : 0.55)
        .scale({ x: this.pulseOn ? 2.0 : 0.55, y: this.pulseOn ? 2.0 : 0.55 })
        .animation({ duration: DUR_PULSE, curve: Curve.EaseOut })
      Circle({ width: d, height: d })
        .fill(Color.Transparent)
        .stroke($r('app.color.accent'))
        .strokeWidth(1.2)
        .opacity(this.pulseOn ? 0 : 0.32)
        .scale({ x: this.pulseOn ? 1.6 : 0.45, y: this.pulseOn ? 1.6 : 0.45 })
        .animation({ duration: DUR_PULSE, curve: Curve.EaseOut, delay: 160 })
    }
    .width(d * 2.05)
    .height(d * 2.05)
    .hitTestBehavior(HitTestMode.None)
  }

  // ---- 扫描 ----

  private startScan(): void {
    this.discovery.startListen((room: LanRoomInfo) => {
      const key: string = `${room.hostAddress}:${room.port}`;
      this.seen.set(key, { key: key, room: room, lastSeen: Date.now() });
      this.syncRooms();
    }).catch(() => {
      promptAction.showToast({ message: '扫描启动失败，请检查 Wi-Fi' });
    });
    if (this.pruneTimer >= 0) {
      clearInterval(this.pruneTimer);
    }
    this.pruneTimer = setInterval(() => {
      this.prune();
    }, 1500);
    this.startPulse();
  }

  private stopScan(): void {
    if (this.pruneTimer >= 0) {
      clearInterval(this.pruneTimer);
      this.pruneTimer = -1;
    }
    this.stopPulse();
    this.discovery.stopListen();
  }

  /** 启动雷达脉冲定时器（已存在则不重复注册） */
  private startPulse(): void {
    if (this.pulseTimer >= 0) {
      return;
    }
    this.pulseTimer = setInterval(() => {
      this.pulseOn = !this.pulseOn;
    }, 1000);
  }

  /** 停止雷达脉冲并清理定时器（aboutToDisappear / onHidden / stopScan 统一走这里） */
  private stopPulse(): void {
    if (this.pulseTimer >= 0) {
      clearInterval(this.pulseTimer);
      this.pulseTimer = -1;
    }
    this.pulseOn = false;
  }

  /** 剔除超时未广播的房间（主机已关） */
  private prune(): void {
    const now: number = Date.now();
    let changed: boolean = false;
    this.seen.forEach((entry: RoomEntry) => {
      if (now - entry.lastSeen > ROOM_STALE_MS) {
        this.seen.delete(entry.key);
        changed = true;
      }
    });
    if (changed) {
      this.syncRooms();
    }
  }

  private syncRooms(): void {
    const list: RoomEntry[] = [];
    this.seen.forEach((entry: RoomEntry) => {
      list.push(entry);
    });
    this.rooms = list;
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.stopScan();
    FeedbackService.getInstance().release();
  }

  // ---- 开房 / 加入 ----

  private async doHost(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    const config = createDefaultConfig(this.gameType);
    const settings = SettingsStore.getInstance().get();
    ArchiveService.getInstance().clearCurrentGame();
    const vm: GameSessionVM = new GameSessionVM();
    await vm.startRemoteHost(config, settings.undoLimit,
      this.nickInput.trim().length > 0 ? this.nickInput.trim() : '主机');
    this.busy = false;
    if (!vm.remoteConnected) {
      vm.closeRemote();
      promptAction.showToast({ message: '开房失败，请检查 Wi-Fi' });
      return;
    }
    this.applySettings(vm, settings);
    SessionCarrier.set(vm);
    this.pathStack.pushPathByName('GamePage', vm);
  }

  private async doJoin(room: LanRoomInfo): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    promptAction.showToast({ message: `正在加入 ${room.roomName}…` });
    const config = createDefaultConfig(room.gameType as GameType);
    const settings = SettingsStore.getInstance().get();
    ArchiveService.getInstance().clearCurrentGame();
    const vm: GameSessionVM = new GameSessionVM();
    await vm.joinRemote(room.hostAddress, config, settings.undoLimit,
      this.nickInput.trim().length > 0 ? this.nickInput.trim() : '客机');
    this.busy = false;
    if (!vm.remoteConnected) {
      vm.closeRemote();
      promptAction.showToast({ message: '加入失败，请确认主机仍在线' });
      return;
    }
    this.applySettings(vm, settings);
    SessionCarrier.set(vm);
    this.pathStack.pushPathByName('GamePage', vm);
  }

  /** 相机权限被拒引导：明确弹窗说明 + 「去设置」跳系统权限设置，回来已授权则自动继续扫码 */
  private showPermissionGuide(context: common.UIAbilityContext): void {
    AlertDialog.show({
      title: '需要相机权限',
      message: '需要相机权限才能扫码加入，请前往「设置 → 应用 → 万弈坊 → 权限」开启相机权限。',
      autoCancel: true,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '去设置',
        action: () => {
          this.guideToSettingAndResume(context);
        }
      },
      secondaryButton: {
        value: '取消',
        action: () => {
        }
      }
    });
  }

  /** 打开系统权限设置弹窗，返回后若已授权则继续扫码流程；仍拒绝则提示手动开启路径 */
  private async guideToSettingAndResume(context: common.UIAbilityContext): Promise<void> {
    let granted: boolean = false;
    try {
      granted = await QrCodeService.openCameraPermissionSetting(context);
    } catch (e) {
      granted = false;
    }
    if (this.disposed) {
      return;
    }
    if (granted) {
      // 已授权：重新走 doScanJoin（守卫 + 权限复检 + 扫码 + 加入完整流程）
      await this.doScanJoin();
      return;
    }
    promptAction.showToast({
      message: '仍未获得相机权限，请在「设置 → 应用 → 万弈坊 → 权限」中手动开启相机权限'
    });
  }

  /** 扫码加入：相机权限 -> 扫主机邀请码 -> 解析 -> joinRemote（与 doJoin 同一套建 VM/跳转流程） */
  private async doScanJoin(): Promise<void> {
    if (this.scanning || this.busy) {
      return;
    }
    this.scanning = true;
    let navigated: boolean = false;
    try {
      const rawCtx: common.Context | undefined = this.getUIContext().getHostContext();
      if (rawCtx === undefined || rawCtx === null) {
        promptAction.showToast({ message: '扫码不可用，请稍后重试' });
        return;
      }
      const context: common.UIAbilityContext = rawCtx as common.UIAbilityContext;
      const granted: boolean = await QrCodeService.requestCameraPermission(context);
      if (!granted) {
        // 权限被拒：失败反馈（双震 + 低音）+ 引导去设置（回来后已授权则自动继续扫码）
        FeedbackService.getInstance().feedbackError(context);
        this.showPermissionGuide(context);
        return;
      }
      // 系统扫码 UI 覆盖本页期间先停雷达与 UDP 监听；未成功进房回到本页时在 finally 恢复
      this.stopScan();
      const outcome: ScanOutcome = { code: ScanCode.FAILED, content: '' };
      const raw: string | null = await QrCodeService.scanQrCode(context, outcome);
      if (outcome.code === ScanCode.CANCELLED) {
        // 用户主动取消系统扫码：不震动、不响、不打扰
        return;
      }
      if (raw === null) {
        FeedbackService.getInstance().feedbackError(context);
        promptAction.showToast({ message: '未获取到二维码，请重试' });
        return;
      }
      const ticket: JoinTicket | null = parseJoinTicket(raw);
      if (ticket === null) {
        FeedbackService.getInstance().feedbackError(context);
        promptAction.showToast({ message: '二维码无效，请确认是万弈坊房间码' });
        return;
      }
      const config: GameConfig | null = joinTicketToConfig(ticket);
      if (config === null) {
        FeedbackService.getInstance().feedbackError(context);
        promptAction.showToast({ message: '二维码无效，请确认是万弈坊房间码' });
        return;
      }
      // 邀请码解析通过、准备加入：成功反馈（短震 + 上行双音）
      FeedbackService.getInstance().feedbackSuccess(context);
      this.busy = true;
      promptAction.showToast({
        message: `正在加入 ${ticket.hostName.length > 0 ? ticket.hostName : ticket.host} 的房间…`
      });
      const settings = SettingsStore.getInstance().get();
      ArchiveService.getInstance().clearCurrentGame();
      const vm: GameSessionVM = new GameSessionVM();
      await vm.joinRemote(ticket.host, config, settings.undoLimit,
        this.nickInput.trim().length > 0 ? this.nickInput.trim() : '客机');
      this.busy = false;
      if (!vm.remoteConnected) {
        vm.closeRemote();
        promptAction.showToast({ message: '加入失败，请确认与主机在同一 Wi-Fi 且主机已开房' });
        return;
      }
      this.applySettings(vm, settings);
      SessionCarrier.set(vm);
      navigated = true;
      this.pathStack.pushPathByName('GamePage', vm);
    } catch (e) {
      this.busy = false;
      promptAction.showToast({ message: '扫码加入失败，请重试' });
    } finally {
      this.scanning = false;
      if (!navigated && !this.disposed) {
        this.startScan();
      }
    }
  }

  private applySettings(vm: GameSessionVM, settings: AppSettings): void {
    vm.moveConfirmEnabled = settings.moveConfirm;
    vm.boardTheme = settings.boardTheme;
    vm.minimapVisible = settings.minimapDefault;
  }

  private gameName(t: string): string {
    if (t === GameType.GOMOKU) {
      return '五子棋';
    }
    if (t === GameType.XIANGQI) {
      return '中国象棋';
    }
    if (t === GameType.CHESS) {
      return '国际象棋';
    }
    if (t === GameType.GO) {
      return '围棋';
    }
    if (t === GameType.CHINESE_CHECKERS) {
      return '跳棋';
    }
    return t;
  }
}
