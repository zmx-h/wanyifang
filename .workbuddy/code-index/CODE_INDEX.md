# 万弈坊 · 代码索引与架构说明

> 鸿蒙原生（ArkTS / API 23+）五棋合一应用：`com.ruoan.wanyifang`
> 自动生成索引：`index.json`（机器可读）、`code-index.html`（浏览器离线检索）

## 1. 总览

| 指标 | 数值 |
| --- | --- |
| 业务源码文件 | 36 |
| 源码总行数 | 9557 |
| 提取符号数 | 598 |
| 分层数 | 12 |

五种棋：五子棋 / 中国象棋 / 国际象棋 / 围棋（中国数子法）/ 中国跳棋（2~6 人）；
支持本地双人同屏、局域网 TCP 对战、棋谱存档与自动保存、复盘、悔棋/重做、视口缩放与小地图、系统云备份。

## 2. 目录结构

```text
entry/src/main/ets/
├── entryability/EntryAbility.ets     UIAbility 入口 + 跨设备接续
├── backup/BackupExtension.ets        系统云备份/恢复
├── pages/Index.ets                   @Entry 容器 + Navigation 路由表
├── core/                             纯逻辑层（无 UI/系统 API 依赖）
│   ├── model/                        枚举、状态、走法、棋谱
│   ├── topology/                     IBoardTopology / RectTopology / StarTopology
│   ├── rules/                        IGameRules / RuleRegistry + 5 个棋种实现
│   ├── record/                       MoveRecorder / UndoManager
│   ├── replay/                       ReplayEngine
│   └── net/                          LanProtocol / LanMatch（权威主机+客机）
├── data/                             持久化与真机传输
│   ├── SettingsStore / RecordRepo / AutoSaveService / ArchiveService
│   └── LanTransport                  UDP 房间发现 + TCP 行帧
├── viewmodel/                        GameSessionVM（会话中枢）+ SessionCarrier
└── view/
    ├── pages/                        Home / Game / History / Settings / Lan
    └── board/                        BoardView / MinimapView（Canvas 渲染）
```

### 2.1 配置与资源

- `AppScope/app.json5` — 应用级配置：bundleName=com.ruoan.wanyifang，版本 1.0.0
- `entry/src/main/module.json5` — 模块配置：EntryAbility、BackupExtension、INTERNET/GET_NETWORK_INFO 权限、phone/tablet/2in1
- `entry/src/main/resources/base/profile/main_pages.json` — 页面路由表：仅 pages/Index（其余由 Navigation 管理）
- `oh-package.json5` — 工程依赖：@ohos/hypium 1.0.19、@ohos/hamock 1.0.0
- `build-profile.json5` — HarmonyOS 构建配置（API 23 / modelVersion 26.0.1）

## 3. 分层与依赖规则

```text
view/pages, view/board  ──►  viewmodel/GameSessionVM  ──►  core/rules (RuleRegistry)
        │                            │                      └──►  core/topology
        │                            ├──►  data/ArchiveService ──► RecordRepo / AutoSaveService
        │                            └──►  data/LanTransport ──► core/net/LanMatch
        └──────────────────────────►  data/SettingsStore
```

- **core 层为纯逻辑契约**：规则引擎只依赖 `BaseGameState` / `GameMove` / `IBoardTopology`，`applyMove` 约定返回新状态不改入参。
- **插件化扩展**：`RuleRegistry.init()` 注册 5 个 `GameRules` 实现；新增棋种只需实现接口 + 注册，UI 与记录层零改动。
- **VM 是唯一交互中枢**：`@Observed GameSessionVM` 被 `BoardView` / `MinimapView` / `GameContent` 以 `@ObjectLink` 观察。

## 4. 关键业务链路

### 4.1 启动与路由

UIAbility 加载 Index → 初始化规则/设置/存档 → Navigation 栈路由 4 个子页

入口文件：`entryability/EntryAbility.ets`、`pages/Index.ets`、`view/pages/HomePage.ets`

### 4.2 落子主链路

BoardView.handleTap 命中节点 → VM.onTapNode → tryMove/tryPlace → rules.isLegal → commitMove → applyMove → @Observed 刷新 Canvas

入口文件：`view/board/BoardView.ets`、`viewmodel/GameSessionVM.ets`、`core/rules/IGameRules.ets`

### 4.3 新增棋种

实现 GameRules<S> + 可选拓扑 → 在 RuleRegistry.init 注册 → GameType 枚举与首页卡片补充说明

入口文件：`core/rules/IGameRules.ets`、`core/rules/RuleRegistry.ets`、`core/model/GameTypes.ets`

### 4.4 坐标与拓扑

node 编号统一索引 board 数组，IBoardTopology 提供归一化布局、邻接、跳跃、成线与角成员

入口文件：`core/topology/IBoardTopology.ets`、`core/topology/RectTopology.ets`、`core/topology/StarTopology.ets`

### 4.5 撤销/重做/复盘

VM 内 stateStack/moves/redoStack/replayStates 四栈；撤销扣配额，重做不返还；复盘只读游标

入口文件：`viewmodel/GameSessionVM.ets`、`view/pages/GamePage.ets`、`core/record/UndoManager.ets`、`core/replay/ReplayEngine.ets`

### 4.6 存档与自动保存

VM.autoSaveHook → ArchiveService.scheduleAuto → AutoSaveService 300ms 防抖 → RecordRepo 写 index.json/records/{id}.json/current.json

入口文件：`data/ArchiveService.ets`、`data/AutoSaveService.ets`、`data/RecordRepo.ets`、`backup/BackupExtension.ets`

### 4.7 局域网联机

LanPage UDP 发现房间 → VM.startRemoteHost/joinRemote → TCP 行帧 → LanMatchHost 权威校验广播 / Client 等 ACK

入口文件：`view/pages/LanPage.ets`、`data/LanTransport.ets`、`core/net/LanProtocol.ets`、`core/net/LanMatch.ets`

### 4.8 视口与小地图

VM 持有 viewScale/viewOffsetX/Y 并按棋种记忆；BoardView 手势更新视口；MinimapView 联动定位

入口文件：`viewmodel/GameSessionVM.ets`、`view/board/BoardView.ets`、`view/board/MinimapView.ets`

### 4.9 设置持久化

SettingsPage 修改 → SettingsStore.update → Preferences(boardgames_settings)；VM 在 HomePage/LanPage 创建时注入

入口文件：`data/SettingsStore.ets`、`view/pages/SettingsPage.ets`

## 5. 文件索引与符号速查

### 入口（3）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `backup/BackupExtension.ets` | 65 | 系统云备份扩展：备份/恢复 preferences 与 files/records | `BackupExtension`, `onBackup`, `onRestore` |
| `entryability/EntryAbility.ets` | 47 | UIAbility 生命周期入口；加载 pages/Index，处理跨设备接续参数 | `DOMAIN`, `TAG`, `CONTINUE_KEY`, `onCreate`, `onWindowStageCreate`, `onContinue`, `onNewWant` |
| `pages/Index.ets` | 49 | @Entry 页面容器：Navigation 路由表 + 启动初始化 | `Index`, `aboutToAppear`, `pagesMap`, `build` |

### 复盘（1）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/replay/ReplayEngine.ets` | 132 | 棋谱复盘引擎：一次性重放缓存全部中间状态，游标 O(1) 跳转与 fork 重下 | `ReplayEngine`, `constructor`, `buildStates`, `isValid`, `getTotal`, `getCursor` |

### 对局记录（2）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/record/MoveRecorder.ets` | 74 | 走法记录生成器（纯逻辑，当前为独立工具类、VM 未调用） | `MoveRecorder`, `constructor`, `append`, `truncateTo`, `getRecords`, `getCount` |
| `core/record/UndoManager.ets` | 91 | 撤销/重做双栈与配额管理（纯逻辑，当前 VM 未调用） | `UndoManager`, `constructor`, `getTotal`, `getLastActiveMove`, `canUndo`, `canRedo` |

### 数据持久化（4）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `data/ArchiveService.ets` | 206 | 存档门面单例：VM<->GameRecord 转换、保存/恢复/自动保存接线 | `ArchiveService`, `getInstance`, `init`, `capture`, `saveCurrent`, `scheduleAuto` |
| `data/AutoSaveService.ets` | 79 | 自动保存服务：300ms 防抖节流、flush 落盘、cancel 放弃、finish 归档 | `DOMAIN`, `TAG`, `DEBOUNCE_MS`, `constructor`, `setEnabled`, `schedule`, `flush`, `cancel` |
| `data/RecordRepo.ets` | 246 | 棋谱文件仓库：index.json 摘要索引 + records/{id}.json 每局独立文件 | `DOMAIN`, `TAG`, `RECORDS_DIR`, `constructor`, `ensureDir`, `indexPath`, `recordPath`, `readText` |
| `data/SettingsStore.ets` | 120 | 应用设置单例：AppSettings / DEFAULT_SETTINGS + Preferences 持久化 | `AppSettings`, `SettingsPatch`, `DEFAULT_SETTINGS`, `getInstance`, `load`, `get`, `update`, `merge` |

### 核心模型（4）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/model/GameMove.ets` | 43 | 走法结构与工厂函数 createPlaceMove / createStepMove | `GameMove`, `createPlaceMove`, `createStepMove` |
| `core/model/GameRecord.ets` | 52 | 可序列化棋谱与列表摘要：GameRecord / MoveSnapshot / RecordSummary | `MoveSnapshot`, `GameRecord`, `RECORD_SCHEMA_VERSION` |
| `core/model/GameState.ets` | 57 | 局面状态模型：BaseGameState + 五个棋种的扩展状态接口 | `BaseGameState`, `GomokuState`, `XiangqiState` |
| `core/model/GameTypes.ets` | 80 | 全局枚举与配置接口：GameType / GameStatus / MoveFlag / GameConfig / MoveRecord | `GameType`, `GameStatus`, `MoveFlag` |

### 棋盘拓扑（3）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/topology/IBoardTopology.ets` | 35 | 棋盘坐标与几何契约：规则层与渲染层的唯一坐标接口 | `NodeLayout`, `IBoardTopology` |
| `core/topology/RectTopology.ets` | 106 | 矩形网格拓扑（象棋/国象/五子棋/围棋共用），含四方向成线缓存 | `RectTopology`, `constructor`, `getLayout`, `getAllLayouts`, `toNode`, `getRow` |
| `core/topology/StarTopology.ets` | 264 | 中国跳棋六角星 121 格拓扑（cube 坐标 + 6 个各 10 格的角） | `SQRT3`, `HEX_RADIUS`, `CORNER_DEPTH`, `constructor`, `key`, `buildCells`, `addCell`, `buildCorners` |

### 界面（7）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `view/board/BoardView.ets` | 817 | Canvas 棋盘渲染：五棋种绘制、视口缩放平移、点击命中、落子回弹动画 | `COLOR_LAST_MOVE`, `COLOR_LEGAL_HINT`, `COLOR_SELECT`, `aboutToAppear`, `aboutToDisappear`, `theme`, `onVmChanged`, `build` |
| `view/board/MinimapView.ets` | 302 | 小地图悬浮窗：全盘缩略、红色视口框、指哪看哪、悬浮窗自身可拖动 | `GRIP_W`, `MINIMAP_W`, `MINIMAP_H`, `onVmChanged`, `onBoundsChange`, `clampPos`, `build`, `locate` |
| `view/pages/GamePage.ets` | 719 | 对局页：宽/窄屏自适应布局、状态栏、操作栏、复盘条、小地图、退出确认 | `WIDE_BREAKPOINT`, `GamePage`, `GameContent`, `build`, `aboutToAppear`, `aboutToDisappear`, `isWide`, `panelWidth` |
| `view/pages/HistoryPage.ets` | 712 | 历史对局页：按棋种筛选、继续/复盘、重命名、滑动扫选与批量删除 | `FilterChip`, `FILTER_CHIPS`, `HistoryPage`, `aboutToAppear`, `reload`, `statusText`, `fmtTime`, `pad` |
| `view/pages/HomePage.ets` | 288 | 首页：五棋种卡片列表 + 模式选择弹窗（本地双人 / 局域网） | `GameEntry`, `HomePage`, `build`, `buildVm`, `gotoGame`, `startGame`, `doStart` |
| `view/pages/LanPage.ets` | 338 | 局域网大厅：UDP 自动扫描房间、6s 超时剔除、一键开房/加入 | `RoomEntry`, `GameChip`, `GAME_CHIPS`, `build`, `startScan`, `stopScan`, `prune`, `syncRooms` |
| `view/pages/SettingsPage.ets` | 192 | 设置页：落子确认、撤销上限、自动保存、主题、音效振动、复盘速度 | `SettingsPage`, `ThemeOption`, `aboutToAppear`, `save`, `build`, `SectionTitle` |

### 联机会话（1）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/net/LanMatch.ets` | 485 | 权威主机 LanMatchHost、客机 LanMatchClient、单测用 MemoryTransport | `LanMatchEvents`, `LanMatchHost`, `LanMatchClient`, `localMove`, `localUndo`, `handleMessage`, `allocateSeat`, `sendTo` |

### 联机传输（1）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `data/LanTransport.ets` | 233 | 真机网络传输：LanDiscovery（UDP 广播发现）+ LanTcpTransport（TCP 行帧通道） | `DISCOVERY_PORT`, `PREFIX`, `LanDiscovery`, `startHostAdvertising`, `stopListen`, `bufferToString`, `stopHostAdvertising`, `push` |

### 联机协议（1）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/net/LanProtocol.ets` | 145 | 局域网协议枚举、消息/载荷类型、JSON 编解码与 ILanTransport 接口 | `LanMessageType`, `LanMessage`, `HelloPayload`, `encode`, `decode`, `create` |

### 规则引擎（7）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/rules/IGameRules.ets` | 38 | 棋种规则插件统一契约（泛型 GameRules<S>） | `GameRules` |
| `core/rules/RuleRegistry.ets` | 44 | 棋种注册表：init / register / get / has / list | `RuleRegistry`, `init`, `register`, `get`, `has`, `list` |
| `core/rules/checkers/CheckersRules.ets` | 331 | 中国跳棋规则：2~6 人、单步与 DFS 连跳、10 子全部入对面角获胜 | `CK_EMPTY`, `SIDE_OFFSET`, `CheckersRules`, `pieceOf`, `sideOf`, `getPieceSide`, `validateConfig`, `createTopology` |
| `core/rules/chess/ChessRules.ets` | 828 | 国际象棋规则：8×8、王车易位、吃过路兵、四选一升变、将杀/逼和/子力不足 | `ChessPieceType`, `CHESS_ROWS`, `CHESS_COLS`, `pieceOf`, `sideOf`, `typeOf`, `getPieceSide`, `toNode` |
| `core/rules/go/GoRules.ets` | 493 | 围棋规则（中国数子法）：9/13/19 路、气/提子/自杀禁着/简单打劫/pass 终局 | `GO_EMPTY`, `GO_BLACK`, `GO_WHITE`, `stoneOf`, `sideOf`, `validateConfig`, `createTopology`, `createInitialState` |
| `core/rules/gomoku/GomokuRules.ets` | 210 | 五子棋规则：9~19 路、连五判胜、黑棋长连 basic 禁手 | `GomokuRules`, `validateConfig`, `createTopology`, `createInitialState`, `generateMoves`, `generateAllMoves` |
| `core/rules/xiangqi/XiangqiRules.ets` | 789 | 中国象棋规则：9×10、七类棋子、蹩马腿/塞象眼/飞将、将杀/困毙/长将/重复局面 | `XqPieceType`, `XQ_ROWS`, `XQ_COLS`, `pieceOf`, `sideOf`, `typeOf`, `toNode`, `rowOf` |

### 视图模型（2）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `viewmodel/GameSessionVM.ets` | 833 | 对局会话中枢：@Observed 状态、点击交互、走法提交、撤销/重做、复盘、视口与联机编排 | `GameSessionVM`, `isRemote`, `remoteResign`, `closeRemote`, `getLocalIp`, `pushNotice` |
| `viewmodel/SessionCarrier.ets` | 14 | 跨页面静态传递 GameSessionVM 的兜底载体 | `SessionCarrier`, `set`, `get` |

## 6. 已知技术债 / 待闭环点

1. **跨设备接续未闭环**（`entryability/EntryAbility.ets:33,18`）— onContinue 读取 AppStorage 键 lastAutosaveRecord，但全工程无写入点；continueRecord 写入后也无人消费，onContinue 恒返回 MISMATCH。
2. **核心工具类未被 VM 使用**（`core/record/MoveRecorder.ets, UndoManager.ets, core/replay/ReplayEngine.ets`）— 三者均为独立纯逻辑实现；GameSessionVM 自行维护 stateStack/moves/redoStack/replayStates 与撤销配额，存在逻辑重复。
3. **五子棋禁手开关为进程级静态量**（`core/rules/gomoku/GomokuRules.ets:174-178`）— forbiddenEnabledStatic 破坏了 applyMove 的纯函数性；同一进程内多局并存或复盘时可能串味。
4. **复盘自动播放速度设置未生效**（`view/pages/GamePage.ets:115-124`）— startAutoPlay 硬编码 1200ms，未读取 SettingsStore.replaySpeedMs（设置页可配置 200~5000ms）。
5. **联机悔棋为空实现**（`core/net/LanMatch.ets:218-223`）— LanMatchHost.undoOneStep() 直接 return false；handleUndoRequest 仍会递增 undoCount 并广播 UNDO_ACK，客机无法回滚。
6. **联机座位满员判断失效**（`core/net/LanMatch.ets:148-156`）— allocateSeat 满员时返回 next（>= playerCount）而非注释约定的 -1，调用方未拦截。
7. **联机认输胜方状态枚举未棋种化**（`core/net/LanMatch.ets:240-244,374-377`）— 固定映射为 BLACK_WIN/WHITE_WIN，中国象棋（RED_WIN）等棋种语义不准。
8. **小地图复盘不跟随游标**（`view/board/MinimapView.ets:222`）— draw() 读取 this.vm.state 而非 vm.getDisplayState()，复盘时主棋盘变化但小地图仍显示终局局面。
9. **跳棋 3 人以上胜利用和棋占位**（`core/rules/checkers/CheckersRules.ets:244-253`）— finishedOrder 记录名次，但 winner>=2 时状态置为 DRAW，未做多人排名展示。

---

检索方式：打开同目录 `code-index.html`（离线全文/符号检索），或检索 `index.json` 中的 `files[].symbols` 与 `files[].lines`。
