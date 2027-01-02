# 万弈坊 · 代码索引与架构说明

> 鸿蒙原生（ArkTS / API 23+）五棋合一应用：`com.ruoan.wanyifang`
> 自动生成索引：`index.json`（机器可读）、`code-index.html`（浏览器离线检索）

## 1. 总览

| 指标 | 数值 |
| --- | --- |
| 业务源码文件 | 52 |
| 源码总行数 | 19540 |
| 提取符号数 | 1055 |
| 分层数 | 13 |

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
- `entry/src/main/resources/base/profile/backup_config.json` — 系统备份范围：el2/base/preferences 与 files，fullBackupOnly=false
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

### 4.1 人机对决调度（本地 AI 接入）

HomePage 人机配置 → vm.startAiGame 设 aiEnabled/aiSide/aiDifficulty → scheduleAiMoveIfNeeded（令牌 + 拟人延迟 + 看门狗）→ AiRunner.compute 经 TaskPool @Concurrent aiSearchTask 子线程 chooseAiMove → 回主线程校验令牌/局面/isLegal → commitMove 复用主链路 → 人类落子后再次调度；存档写 aiSide/aiDifficulty，restore 恢复续玩，战绩 mode=ai

入口文件：`view/pages/HomePage.ets`、`viewmodel/GameSessionVM.ets`、`data/AiRunner.ets`、`core/ai/AiEngine.ets`、`core/ai/AiTypes.ets`、`data/ArchiveService.ets`

### 4.2 启动与路由

UIAbility 加载 Index → 初始化规则/设置/存档/战绩库 → Navigation 栈路由 4 个子页

入口文件：`entryability/EntryAbility.ets`、`pages/Index.ets`、`view/pages/HomePage.ets`

### 4.3 本机战绩与扫码反馈

ArchiveService.capture 后 syncStats → StatsRepo.upsertMatch（relationalStore）→ HomePage StatsSheet 展示；LanPage 扫码反馈走 FeedbackService（vibrator + SoundPool），权限拒绝引导去设置

入口文件：`core/stats/StatsCalculator.ets`、`data/StatsRepo.ets`、`data/ArchiveService.ets`、`data/FeedbackService.ets`、`view/pages/HomePage.ets`、`data/QrCodeService.ets`

### 4.4 棋局动效

VM commitMove/syncRemoteState 先备齐 stateStack 走法前局面与 moves/lastMoveNode 再赋 state → @Watch 同步 BoardView.syncEffect 优先取 stateStack 栈顶 → core/anim/MoveEffects.buildBoardEffect 推导 place/move/capture/win → 单帧循环绘制落子光晕涟漪、光带、滑行、ghost 消散（撤销/新局/复盘/销毁立即清理，不改游戏状态）

入口文件：`core/anim/MoveEffects.ets`、`view/board/BoardView.ets`、`viewmodel/GameSessionVM.ets`

### 4.5 终局结算与反馈

VM 终局状态跃迁（commitMove/resign/confirmScoring/onGameOver）→ GameContent @Watch + lastStatus 守卫一次性弹出 ResultDialog 并调 FeedbackService.feedbackResult（win/lose/draw 震动 + SoundPool 短音效）→ 再来一局（clearCurrentGame + restartGame）/ 复盘（enterReplay）/ 返回主页（战绩已自动入库）

入口文件：`view/pages/GamePage.ets`、`viewmodel/GameSessionVM.ets`、`data/FeedbackService.ets`、`data/ArchiveService.ets`

### 4.6 本地 AI 对弈

chooseAiMove → RuleRegistry 规则 → 按棋种分派（五子棋模式分搜索 / 象棋国象 negamax+alpha-beta+quiescence / 跳棋推进度搜索 / 围棋启发+2层浅搜索）→ isLegal 最终校验与兜底；纯离线、不依赖系统 Kit

入口文件：`core/ai/AiEngine.ets`、`core/ai/AiTypes.ets`、`core/ai/NegamaxSearch.ets`、`core/ai/GomokuAi.ets`、`core/ai/XiangqiAi.ets`、`core/ai/ChessAi.ets`、`core/ai/CheckersAi.ets`、`core/ai/GoAi.ets`

### 4.7 落子主链路

BoardView.handleTap 命中节点 → VM.onTapNode → tryMove/tryPlace → rules.isLegal → commitMove → applyMove → @Observed 刷新 Canvas

入口文件：`view/board/BoardView.ets`、`viewmodel/GameSessionVM.ets`、`core/rules/IGameRules.ets`

### 4.8 新增棋种

实现 GameRules<S> + 可选拓扑 → 在 RuleRegistry.init 注册 → GameType 枚举与首页卡片补充说明

入口文件：`core/rules/IGameRules.ets`、`core/rules/RuleRegistry.ets`、`core/model/GameTypes.ets`

### 4.9 坐标与拓扑

node 编号统一索引 board 数组，IBoardTopology 提供归一化布局、邻接、跳跃、成线与角成员

入口文件：`core/topology/IBoardTopology.ets`、`core/topology/RectTopology.ets`、`core/topology/StarTopology.ets`

### 4.10 撤销/重做/复盘

VM 委托 MoveRecorder/UndoManager/ReplayEngine 维护 moves/配额/重做栈/复盘状态缓存，公开字段保持 @Observed 兼容；撤销扣配额，重做不返还

入口文件：`viewmodel/GameSessionVM.ets`、`view/pages/GamePage.ets`、`core/record/MoveRecorder.ets`、`core/record/UndoManager.ets`、`core/replay/ReplayEngine.ets`

### 4.11 存档与自动保存

VM.autoSaveHook → ArchiveService.scheduleAuto → AutoSaveService 300ms 防抖 → RecordRepo 写 index.json/records/{id}.json/current.json

入口文件：`data/ArchiveService.ets`、`data/AutoSaveService.ets`、`data/RecordRepo.ets`、`backup/BackupExtension.ets`

### 4.12 局域网联机

LanPage UDP 发现房间 / 扫码加入（QrCodeService + JoinTicket）→ VM.startRemoteHost/joinRemote → TCP 行帧 → LanMatchHost 权威校验广播 / Client 等 ACK；主机联机条弹出邀请二维码

入口文件：`view/pages/LanPage.ets`、`data/LanTransport.ets`、`core/net/LanProtocol.ets`、`core/net/LanMatch.ets`、`core/net/JoinTicket.ets`、`data/QrCodeService.ets`

### 4.13 视口与小地图

VM 持有 viewScale/viewOffsetX/Y 并按棋种记忆；BoardView 手势更新视口；MinimapView 联动定位

入口文件：`viewmodel/GameSessionVM.ets`、`view/board/BoardView.ets`、`view/board/MinimapView.ets`

### 4.14 设置持久化

SettingsPage 修改 → SettingsStore.update → Preferences(boardgames_settings)；VM 在 HomePage/LanPage 创建时注入

入口文件：`data/SettingsStore.ets`、`view/pages/SettingsPage.ets`

## 5. 文件索引与符号速查

### 入口（3）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `backup/BackupExtension.ets` | 34 | 系统云备份扩展：由 backup_config.json 声明范围，框架零拷贝备份/恢复 | `DOMAIN`, `TAG`, `BackupExtension`, `onBackup`, `onRestore` |
| `entryability/EntryAbility.ets` | 71 | UIAbility 生命周期入口；加载 pages/Index，处理跨设备接续参数 | `DOMAIN`, `TAG`, `EntryAbility`, `onCreate`, `onWindowStageCreate`, `onWindowStageRestore`, `onContinue`, `onNewWant` |
| `pages/Index.ets` | 74 | @Entry 页面容器：Navigation 路由表 + 启动初始化 + 接续消费 | `Index`, `aboutToAppear`, `consumeContinueRecord`, `pagesMap`, `build` |

### 复盘（1）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/replay/ReplayEngine.ets` | 137 | 棋谱复盘引擎：一次性重放缓存全部中间状态，游标 O(1) 跳转与 fork 重下 | `ReplayEngine`, `constructor`, `buildStates`, `isValid`, `getStates`, `getTotal` |

### 对局记录（2）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/record/MoveRecorder.ets` | 96 | 走法记录生成器（已接入 VM 落子与重放主链路） | `MoveRecorder`, `constructor`, `bindRecords`, `pushExisting`, `syncTimer`, `getLastMoveWall` |
| `core/record/UndoManager.ets` | 121 | 撤销/重做双栈与配额管理（已接入 VM 撤销/重做主链路；含不扣配额的单步回退供人机撤销） | `UndoManager`, `constructor`, `bindUndoStack`, `resetRemaining`, `getRedoRecords`, `getTotal` |

### 数据持久化（6）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `data/ArchiveService.ets` | 281 | 存档门面单例：VM<->GameRecord 转换、保存/恢复/自动保存接线 + 战绩库同步（syncStats → StatsRepo.upsertMatch） | `ArchiveService`, `getInstance`, `init`, `capture`, `saveCurrent`, `scheduleAuto` |
| `data/AutoSaveService.ets` | 79 | 自动保存服务：300ms 防抖节流、flush 落盘、cancel 放弃、finish 归档 | `DOMAIN`, `TAG`, `DEBOUNCE_MS`, `constructor`, `setEnabled`, `schedule`, `flush`, `cancel` |
| `data/FeedbackService.ets` | 309 | 触觉与短音效反馈单例：vibrator 短震（light/success/error）+ SoundPool 播放 rawfile/feedback 五个 WAV（扫码 2 + 终局 3） | `DOMAIN`, `TAG`, `SOUND_SCAN_OK`, `getInstance`, `hapticLight`, `hapticSuccess`, `hapticError`, `vibrateOnce` |
| `data/RecordRepo.ets` | 262 | 棋谱文件仓库：index.json 摘要索引 + records/{id}.json 每局独立文件 | `DOMAIN`, `TAG`, `RECORDS_DIR`, `constructor`, `ensureDir`, `indexPath`, `recordPath`, `readText` |
| `data/SettingsStore.ets` | 160 | 应用设置单例：AppSettings / DEFAULT_SETTINGS + Preferences 持久化 | `AppSettings`, `SettingsPatch`, `DEFAULT_SETTINGS`, `getInstance`, `load`, `parsePatch`, `get`, `update` |
| `data/StatsRepo.ets` | 341 | 本机战绩仓库单例：relationalStore（wanyifang_stats.db）建表 match_stats + 索引，upsert/listAll/summary/removeMatch/clearAll/isAvailable | `DOMAIN`, `TAG`, `DB_NAME`, `getInstance`, `init`, `isAvailable`, `upsertMatch`, `listAll` |

### 本地 AI（9）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/ai/AiEngine.ets` | 180 | 本地 AI 唯一对外入口：chooseAiMove（分派五棋种 + isLegal 兜底 + try/catch）、listLegalMoves、aiSupportsGame | `aiSupportsGame`, `ensureRules`, `computeLegal` |
| `core/ai/AiTypes.ets` | 300 | AI 公共类型：AiDifficulty / AiProfile / AiSearchOptions / AiDecision / Rng 与档位参数 aiProfileOf / parseAiDifficulty / resolveAiOptions | `AiDifficulty`, `parseAiDifficulty`, `aiDifficultyLabel`, `constructor`, `next`, `nextInt` |
| `core/ai/CheckersAi.ets` | 192 | 中国跳棋 AI：基于 StarTopology 布局坐标的推进度（距目标角越近越高）+ 进目标角重奖 + 中心控制 + 被堵惩罚，MVV-LVA 无静态延伸的 negamax | `CheckersEvaluator`, `decideCheckersMove`, `constructor`, `evaluate`, `sideScore`, `moveOrderScore`, `isTactical` |
| `core/ai/ChessAi.ets` | 160 | 国际象棋 AI：子力（P100 N320 B330 R500 Q900 K20000）+ 位置分（中心兵/边兵惩罚/马象中心/兵推进/王留底线），MVV-LVA+升变/易位排序，走 NegamaxSearch | `CHESS_VALUES`, `ChessEvaluator`, `decideChessMove`, `evaluate`, `positionBonus`, `moveOrderScore`, `isTactical` |
| `core/ai/GoAi.ets` | 502 | 围棋 AI：提子/气/救弱棋/打吃/填眼规避/三四线与星位启发评分；HARD/MASTER 对前 8 候选做 2 层浅搜索（己方得分 - 0.55*对手最佳应对） | `GoGroupInfo`, `GoCandidate`, `makeBoolArray`, `constructor`, `neighbors`, `group`, `isStarPoint`, `scoreMove` |
| `core/ai/GomokuAi.ets` | 669 | 五子棋 AI：邻域候选（距棋子 Chebyshev<=2）+ 9 格线串模式分（成五/活四/冲四/活三/眠三/活二/眠二）+ 攻防综合启发 + negamax/alpha-beta 迭代加深 + 黑棋长连禁手过滤 | `GOMOKU_BLACK`, `GOMOKU_WHITE`, `EMPTY`, `getNodes`, `tick`, `evaluate`, `topCandidates` |
| `core/ai/NegamaxSearch.ets` | 342 | 通用搜索框架：negamax + alpha-beta + 迭代加深 + 静态吃子搜索（quiescence，上限 3 层）+ 节点/时间预算中断 | `SearchEvaluator`, `SearchBudget`, `SearchOutcome`, `constructor`, `search`, `terminalScore`, `legalMoves`, `orderMoves` |
| `core/ai/XiangqiAi.ets` | 154 | 中国象棋 AI：子力（车900 马420 炮450 相/仕200 兵100 将100000 过河+100~200）+ 轻量位置分（车炮控中/马位/兵推进），MVV-LVA 排序，走 NegamaxSearch | `XQ_VALUES`, `XiangqiEvaluator`, `decideXiangqiMove`, `evaluate`, `positionBonus`, `moveOrderScore`, `isTactical` |
| `data/AiRunner.ets` | 215 | AI 异步运行器：@Concurrent aiSearchTask（TaskPool 子线程）+ AiRunner.compute（JSON 入参/出参解析与 GameMove 结构校验） | `AiTaskPayload`, `AiTaskResult`, `RawMoveJson` |

### 核心模型（6）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/anim/MoveEffects.ets` | 275 | 棋局动效纯逻辑：由前后局面 + 最后一手推导落点/移动/被吃提子/五子棋胜线，另导出动效时间常量 | `CapturedPiece`, `BoardEffect`, `EFFECT_MOVE_MS` |
| `core/model/GameMove.ets` | 43 | 走法结构与工厂函数 createPlaceMove / createStepMove | `GameMove`, `createPlaceMove`, `createStepMove` |
| `core/model/GameRecord.ets` | 113 | 可序列化棋谱与列表摘要：GameRecord / MoveSnapshot / RecordSummary（含可选 AI 字段 aiSide/aiDifficulty） | `MoveSnapshot`, `GameRecord`, `isValidAiSideValue` |
| `core/model/GameState.ets` | 69 | 局面状态模型：BaseGameState + 五个棋种的扩展状态接口 | `BaseGameState`, `GomokuState`, `XiangqiState` |
| `core/model/GameTypes.ets` | 113 | 全局枚举与配置接口：GameType / GameStatus / MoveFlag / GameConfig / winStatusOf | `GameType`, `GameStatus`, `MoveFlag` |
| `core/stats/StatsCalculator.ets` | 345 | 本机战绩纯逻辑：MatchStat / GameTypeStat / StatsSummary + summarizeStats 聚合 + matchStatFromRecord 派生 | `MatchStat`, `GameTypeStat`, `StatsSummary` |

### 棋盘拓扑（3）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/topology/IBoardTopology.ets` | 35 | 棋盘坐标与几何契约：规则层与渲染层的唯一坐标接口 | `NodeLayout`, `IBoardTopology` |
| `core/topology/RectTopology.ets` | 106 | 矩形网格拓扑（象棋/国象/五子棋/围棋共用），含四方向成线缓存 | `RectTopology`, `constructor`, `getLayout`, `getAllLayouts`, `toNode`, `getRow` |
| `core/topology/StarTopology.ets` | 264 | 中国跳棋六角星 121 格拓扑（cube 坐标 + 6 个各 10 格的角） | `SQRT3`, `HEX_RADIUS`, `CORNER_DEPTH`, `constructor`, `key`, `buildCells`, `addCell`, `buildCorners` |

### 界面（8）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `view/board/BoardView.ets` | 1654 | Canvas 棋盘渲染：五棋种绘制、视口缩放平移、点击命中、落子回弹 + 棋局动效 | `COLOR_LAST_MOVE`, `COLOR_LEGAL_HINT`, `COLOR_SELECT`, `aboutToAppear`, `aboutToDisappear`, `theme`, `onVmChanged`, `build` |
| `view/board/MinimapView.ets` | 344 | 小地图悬浮窗：全盘缩略、强调色视口框与 L 形角标、指哪看哪、标题栏可拖动 | `MINIMAP_W`, `MINIMAP_H`, `MinimapView`, `onVmChanged`, `onBoundsChange`, `clampPos`, `build`, `locate` |
| `view/pages/GamePage.ets` | 1802 | 对局页：宽/窄屏自适应布局、状态栏、操作栏、棋谱面板、复盘条、小地图停靠、退出确认、终局结算弹窗（含人机思考态与 AI 难度胶囊） | `WIDE_BREAKPOINT`, `GamePage`, `CheckPill`, `build`, `aboutToAppear`, `aboutToDisappear`, `build`, `aboutToAppear` |
| `view/pages/HistoryPage.ets` | 912 | 历史对局页：按棋种筛选、继续/复盘、重命名、滑动扫选与批量删除 | `FilterChip`, `FILTER_CHIPS`, `HistoryPage`, `aboutToAppear`, `reload`, `statusText`, `fmtTime`, `pad` |
| `view/pages/HomePage.ets` | 1440 | 首页：渐变背景 + Hero 统计胶囊（可点击）+ Bento 棋种网格（主卡 + 2×2）+ 模式选择 Sheet（本地双人 / 局域网 / 人机对决 + 难度执子配置）+ 本机战绩 Sheet | `HERO_TOP`, `AI_DIFF_OPTIONS`, `GameEntry`, `aboutToAppear`, `aboutToDisappear`, `refreshStats`, `refreshStatsFromArchive`, `openStatsSheet` |
| `view/pages/LanPage.ets` | 647 | 局域网大厅：UDP 自动扫描房间、6s 超时剔除、一键开房/加入 | `RoomEntry`, `GameChip`, `GAME_CHIPS`, `build`, `PulseRings`, `startScan`, `stopScan`, `startPulse` |
| `view/pages/SettingsPage.ets` | 325 | 设置页：落子确认、撤销上限、自动保存、主题、音效振动、复盘速度 | `SettingsPage`, `ThemeOption`, `aboutToAppear`, `save`, `onPress`, `build`, `SectionTitle` |
| `view/theme/DesignTokens.ets` | 190 | 设计令牌：圆角 / 间距 / 动效时长常量 + 按棋种渐变视觉 / 状态胶囊 / 执子方色点纯函数 | `RADIUS_CARD`, `RADIUS_CARD_LG`, `RADIUS_DIALOG` |

### 联机会话（1）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/net/LanMatch.ets` | 655 | 权威主机 LanMatchHost、客机 LanMatchClient、单测用 MemoryTransport | `LanMatchEvents`, `MultiPlayerState`, `parsePayload`, `localMove`, `localUndo`, `applyDeadStoneRemoval`, `handleMessage`, `allocateSeat` |

### 联机传输（2）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `data/LanTransport.ets` | 305 | 真机网络传输：LanDiscovery（UDP 广播发现）+ LanTcpTransport（TCP 行帧通道） | `DOMAIN`, `TAG`, `DISCOVERY_PORT`, `startHostAdvertising`, `stopListen`, `bufferToString`, `stopHostAdvertising`, `push` |
| `data/QrCodeService.ets` | 195 | 扫码组队平台服务：generateQrPixelMap（ScanKit 生成二维码）+ scanQrCode（系统扫码 UI，可选出参区分取消/失败）+ 相机权限检查/申请/设置引导 | `DOMAIN`, `TAG`, `CAMERA_PERMISSION`, `generateQrPixelMap`, `scanQrCode`, `checkCameraPermission`, `requestCameraPermission`, `openCameraPermissionSetting` |

### 联机协议（2）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/net/JoinTicket.ets` | 262 | 扫码组队邀请码纯逻辑：WYF1| 前缀 + 紧凑 JSON 编解码、字段校验与 GameConfig 转换 | `JOIN_TICKET_PREFIX`, `JOIN_TICKET_MAX_LENGTH`, `JOIN_TICKET_HOST_NAME_MAX` |
| `core/net/LanProtocol.ets` | 181 | 局域网协议枚举、消息/载荷类型、JSON 编解码与 ILanTransport 接口 | `LanMessageType`, `LanMessage`, `HelloPayload`, `encode`, `decode`, `isKnownType`, `create` |

### 规则引擎（7）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `core/rules/IGameRules.ets` | 38 | 棋种规则插件统一契约（泛型 GameRules<S>） | `GameRules` |
| `core/rules/RuleRegistry.ets` | 44 | 棋种注册表：init / register / get / has / list | `RuleRegistry`, `init`, `register`, `get`, `has`, `list` |
| `core/rules/checkers/CheckersRules.ets` | 372 | 中国跳棋规则：2~6 人、单步与 DFS 连跳、10 子全部入对面角获胜 | `CK_EMPTY`, `SIDE_OFFSET`, `CheckersRules`, `pieceOf`, `sideOf`, `getPieceSide`, `validateConfig`, `createTopology` |
| `core/rules/chess/ChessRules.ets` | 861 | 国际象棋规则：8×8、王车易位、吃过路兵、四选一升变、将杀/逼和/子力不足 | `ChessPieceType`, `CHESS_ROWS`, `CHESS_COLS`, `pieceOf`, `sideOf`, `typeOf`, `getPieceSide`, `toNode` |
| `core/rules/go/GoRules.ets` | 718 | 围棋规则（中国数子法）：9/13/19 路、气/提子/自杀禁着/简单打劫/全局同形禁着/pass 终局 + 死子数子 | `GO_EMPTY`, `GO_BLACK`, `GO_WHITE`, `stoneOf`, `sideOf`, `neighborsOf`, `positionHashOf`, `validateConfig` |
| `core/rules/gomoku/GomokuRules.ets` | 372 | 五子棋规则：9~19 路、连五判胜、黑棋禁手（长连/三三/四四/四三，近似实现） | `GomokuRules`, `validateConfig`, `createTopology`, `createInitialState`, `generateMoves`, `generateAllMoves` |
| `core/rules/xiangqi/XiangqiRules.ets` | 789 | 中国象棋规则：9×10、七类棋子、蹩马腿/塞象眼/飞将、将杀/困毙/长将/重复局面 | `XqPieceType`, `XQ_ROWS`, `XQ_COLS`, `pieceOf`, `sideOf`, `typeOf`, `toNode`, `rowOf` |

### 视图模型（2）

| 文件 | 行数 | 职责 | 主要符号 |
| --- | ---: | --- | --- |
| `viewmodel/GameSessionVM.ets` | 1378 | 对局会话中枢：@Observed 状态、点击交互、走法提交、撤销/重做、复盘、视口、联机与人机 AI 调度编排 | `GameSessionVM`, `isAi`, `humanSide`, `isAiTurn`, `isRemote`, `remoteResign` |
| `viewmodel/SessionCarrier.ets` | 14 | 跨页面静态传递 GameSessionVM 的兜底载体 | `SessionCarrier`, `set`, `get` |

## 6. 已知技术债 / 剩余风险

1. **跨设备接续真机条件与体积上限（剩余风险）**（`entryability/EntryAbility.ets`）— 需同华为账号、WLAN+蓝牙、开启接续；wantParam 超 100KB 返回 REJECT，后续大棋谱需改走 distributedDataObject 并动态申请 DISTRIBUTED_DATASYNC。
2. **多人联机传输与名次展示（剩余风险）**（`data/LanTransport.ets, view/board/BoardView.ets`）— 当前 TCP 实现面向双人对局，3+ 人房间需扩展多连接路由；跳棋多人名次目前体现在结果文案，UI 未做独立排行榜。
3. **网络与复盘体验优化（剩余风险）**（`data/LanTransport.ets, view/pages/GamePage.ets`）— UDP 周期广播与 socket 操作仍在 UI 线程，建议后续移入 Worker/taskpool；复盘自动播放中修改速度需重启定时器才生效。

### 已闭环项（原 9 处待闭环点 + 官方配置修正）

1. **跨设备接续未闭环（已修复）**（`entryability/EntryAbility.ets, pages/Index.ets, data/ArchiveService.ets`）— module.json5 开启 continuable/launchType=standard；onContinue 序列化当前 GameRecord 并关闭系统页面栈恢复，无对局 REJECT；onCreate/onNewWant 仅 CONTINUATION 写 continueRecord；Index async await 设置后消费并恢复路由；实现 onWindowStageRestore。
2. **核心工具类未被 VM 使用（已修复）**（`viewmodel/GameSessionVM.ets, core/record/*, core/replay/*`）— VM 通过 bindRecords/bindUndoStack 与委托 canUndo/undo/redo/enterReplay/replay* 将三个工具类接入真实主链路，保留 moves/stateStack/replayCursor 兼容。
3. **五子棋禁手开关为进程级静态量（已修复）**（`core/rules/gomoku/GomokuRules.ets, core/model/GameState.ets`）— 删除 forbiddenEnabledStatic；config.forbiddenEnabled 初始化 GomokuState.forbiddenEnabled 并随 applyMove 传递，规则层只读 state。
4. **复盘自动播放速度设置未生效（已修复）**（`view/pages/GamePage.ets`）— startAutoPlay 读取 SettingsStore.getInstance().get().replaySpeedMs，Index.aboutToAppear 已 await load(ctx)。
5. **联机悔棋为空实现（已修复）**（`core/net/LanMatch.ets, core/net/LanProtocol.ets`）— 主机保留 stateStack，undoOneStep 恢复前局面、清 finished、广播带权威 stateJson 的 UNDO_ACK；handleUndoRequest 仅成功时扣配额，客机解析 stateJson 并 onStateUpdated。
6. **联机座位满员判断失效（已修复）**（`core/net/LanMatch.ets`）— allocateSeat 满员返回 -1；HELLO 收到负座位发送 JOIN_REJECT，客户端 onNotice 呈现「房间已满」。
7. **联机认输胜方状态枚举未棋种化（已修复）**（`core/model/GameTypes.ets, core/net/LanMatch.ets`）— 抽公共 winStatusOf(gameType, winner) 供 VM/主机/客机共用；GameOverPayload 带 status，多人跳棋认输按 finishedOrder/未认输座位判定。
8. **小地图复盘不跟随游标（已修复）**（`view/board/MinimapView.ets`）— draw() 读取 vm.getDisplayState()，与 BoardView 复盘游标同步。
9. **跳棋 3 人以上胜利用和棋占位（已修复）**（`core/rules/checkers/CheckersRules.ets`）— finishedOrder[0] 0/1/2 映射 BLACK_WIN/WHITE_WIN/RED_WIN，>=3 保留 DRAW；getResult.detail 写明获胜玩家与完整名次。
10. **官方备份配置偏差（已修复）**（`entry/src/main/resources/base/profile/backup_config.json, module.json5, backup/BackupExtension.ets`）— 新增 backup_config.json（el2 preferences/files，fullBackupOnly=false）；metadata 改为 $profile:backup_config；Kit 导入 + 零拷贝空实现。
11. **LanTransport 网络稳健性（已修复）**（`data/LanTransport.ets`）— on(message/connect) 先于 await 注册，补 on(error) 日志；UDP 广播尝试 bindSocket 绑定 WLAN 并降级；修正 DISTRIBUTED_DATASYNC 误导注释。

---

检索方式：打开同目录 `code-index.html`（离线全文/符号检索），或检索 `index.json` 中的 `files[].symbols` 与 `files[].lines`。
