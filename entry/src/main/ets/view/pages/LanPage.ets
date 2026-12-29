// [API 23+] 局域网对战大厅：进入即自动扫描同 Wi-Fi 房间，点卡片加入，一键创建房间
// 位置：entry/src/main/ets/view/pages/LanPage.ets
// 交互：
//   - 进入页面自动开始 UDP 监听（onShown），离开自动停止（onHidden）
//   - 房间列表实时刷新：主机每 2s 广播一包，>6s 未收到则从列表剔除
//   - 创建房间 = VM.startRemoteHost（TCP 监听 + UDP 广播本机房间）
//   - 点房间卡片 = VM.joinRemote（自动连主机 IP，无需手输）

import { GameSessionVM } from '../../viewmodel/GameSessionVM';
import { SessionCarrier } from '../../viewmodel/SessionCarrier';
import { createDefaultConfig, GameType } from '../../core/model/GameTypes';
import { SettingsStore, type AppSettings } from '../../data/SettingsStore';
import { ArchiveService } from '../../data/ArchiveService';
import { LanDiscovery } from '../../data/LanTransport';
import type { LanRoomInfo } from '../../core/net/LanProtocol';
import { promptAction } from '@kit.ArkUI';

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
  private discovery: LanDiscovery = new LanDiscovery();
  private seen: Map<string, RoomEntry> = new Map();
  private pruneTimer: number = -1;

  build() {
    NavDestination() {
      Column() {
        // ---- 顶栏 ----
        Row({ space: 12 }) {
          Text('‹')
            .fontSize(26)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .width(40)
            .height(40)
            .textAlign(TextAlign.Center)
            .borderRadius(20)
            .onClick(() => {
              this.pathStack.pop();
            })
          Text('局域网对战')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
          Text('● 扫描中')
            .fontSize(11)
            .fontColor($r('app.color.accent'))
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 10 })

        // ---- 昵称 + 创建房间 ----
        Row({ space: 10 }) {
          TextInput({ placeholder: '你的昵称', text: this.nickInput })
            .onChange((v: string) => {
              this.nickInput = v;
            })
            .height(44)
            .fontSize(14)
            .backgroundColor($r('app.color.input_bg'))
            .borderRadius(12)
            .layoutWeight(1)

          Button(`创建${this.gameName(this.gameType)}房间`)
            .fontSize(14)
            .height(44)
            .padding({ left: 14, right: 14 })
            .labelStyle({ minFontSize: 12 })
            .backgroundColor($r('app.color.accent'))
            .enabled(!this.busy)
            .onClick(() => {
              this.doHost();
            })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: 10 })

        // ---- 棋种切换（创建房间用） ----
        Scroll() {
          Row({ space: 8 }) {
            ForEach(GAME_CHIPS, (chip: GameChip) => {
              Text(`${chip.emoji} ${chip.title}`)
                .fontSize(13)
                .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                .borderRadius(18)
                .fontColor(this.gameType === chip.gameType
                  ? Color.White : $r('app.color.text_secondary'))
                .backgroundColor(this.gameType === chip.gameType
                  ? $r('app.color.accent') : $r('app.color.btn_plain_bg'))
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

        // ---- 房间列表 / 空态 ----
        if (this.rooms.length === 0) {
          Column({ space: 10 }) {
            Text('📡')
              .fontSize(44)
            Text('正在扫描同 Wi-Fi 下的房间…')
              .fontSize(15)
              .fontColor($r('app.color.text_secondary'))
            Text('让对方也打开万弈坊进入局域网对战，\n房间会自动出现在这里')
              .fontSize(12)
              .fontColor($r('app.color.text_tertiary'))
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
                  Text('📡')
                    .fontSize(20)
                    .width(44)
                    .height(44)
                    .textAlign(TextAlign.Center)
                    .borderRadius(14)
                    .backgroundColor($r('app.color.btn_plain_bg'))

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
                    .fontColor($r('app.color.accent'))
                }
                .width('100%')
                .padding(14)
                .borderRadius(16)
                .backgroundColor($r('app.color.card_bg'))
                .shadow({ radius: 6, color: 'rgba(0,0,0,0.06)', offsetY: 2 })
                .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.98 })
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
      .backgroundColor($r('app.color.page_bg'))
    }
    .onReady((ctx: NavDestinationContext) => {
      const p: string = ctx.pathInfo.param as string;
      if (typeof p === 'string') {
        this.gameType = p as GameType;
      }
    })
    .onShown(() => {
      this.startScan();
    })
    .onHidden(() => {
      this.stopScan();
    })
    .hideTitleBar(true)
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
  }

  private stopScan(): void {
    if (this.pruneTimer >= 0) {
      clearInterval(this.pruneTimer);
      this.pruneTimer = -1;
    }
    this.discovery.stopListen();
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
    this.stopScan();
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
