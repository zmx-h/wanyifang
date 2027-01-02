# 万弈坊 · HarmonyOS 五棋合一

一款鸿蒙原生（ArkTS / Stage 模型 / API 26）的五棋合一应用：**五子棋、中国象棋、国际象棋、围棋（中国数子法）、中国跳棋**，支持本地双人同屏、人机对决（本地 AI 四档难度）、局域网联机、棋谱存档与断点续玩、复盘、视口缩放与小地图、跨设备接续与系统云备份。

> 规则引擎纯逻辑离线运行，不依赖任何服务端。

---

## 一、游戏玩法

### 1. 五种棋

| 棋种 | 棋盘 | 核心规则 | 胜负判定 |
| --- | --- | --- | --- |
| **五子棋** | 默认 15 路（9~19 可配） | 黑白轮流落子；可选「黑棋禁手（长连 / 三三 / 四四 / 四三 · 近似实现）」 | 连成五子；棋盘填满和棋 |
| **中国象棋** | 9 × 10 | 车 / 马 / 炮 / 相 / 仕 / 帅 / 兵；蹩马腿、塞象眼、象不过河、九宫限制、将帅照面 | 将杀、困毙（无子可动方负）、长将判负（简化口径：连续 6 半回合将军自动判负）、三次重复或 60 回合无吃子无兵动判和 |
| **国际象棋** | 8 × 8 | 六类棋子；王车易位（长/短）、吃过路兵、兵升变四选一（后/车/象/马） | 将杀、逼和（无子可动但未将军）、50 回合规则、三次重复（按 FIDE 口径：无实际吃子可能的吃过路兵目标不计入同形判定）、子力不足判和 |
| **围棋** | 9 / 13 / 19 路（默认 19） | 气、提子、自杀禁着、简单打劫（ko）、全局同形禁着（superko）、弃一手（pass）、贴目 7.5 | 连续两次 pass 后进入数子确认（点选标记死子，整组标记/取消；启发式预标可手动调整），按中国数子法结算（子 + 空 + 贴目，死子先提再数） |
| **中国跳棋** | 六角星 121 格，2~6 人 | 单步走相邻空位；隔一子对称跳，可连续跳，每个落点都可停 | 10 枚棋子全部进入对面角；2 人局无子可动判负 |

### 2. 通用操作

- **落子**：点击棋子选中 → 高亮全部合法落点 → 点击目标落子；放置类棋种（五子棋/围棋）直接点空位。走法完全由本地规则引擎校验，不依赖任何服务端。
- **落子确认**（设置可开）：第一次点击目标点进入橙色待确认状态，再点一次才落子，防误触。
- **撤销 / 重做**：撤销有次数配额（设置中可调 0~50 或 `-1` 无限），重做不返还配额；新走法会清空重做栈。
- **复盘**：对局中随时进入只读复盘，单步前后 / 首尾跳转、自动播放、点击步数列表直达某手；复盘不消耗撤销配额、不改棋谱。
- **认输 / 弃一手**：认输直接判定负；围棋在「⋯」菜单里提供「弃一手」。
- **人机对决（本地 AI，离线零 token）**：
  1. 首页选棋种 → 底部 Sheet 选「人机对决」卡片展开配置（小屏可上下滑动）；
  2. **难度四档**：入门 / 普通 / 困难 / 大师（默认普通），档位决定搜索深度、时间预算与失误率；
  3. **执子**：可执先手或执后手（默认执先手）；执后手时 AI 先走；
  4. 点「开始人机对局」进入对局页：轮到 AI 时状态行显示「AI 思考中…」，短暂拟人延迟后自动落子；期间棋盘点击、弃一手均被忽略，仍可认输；
  5. **撤销**：人机模式一次撤销回到你的回合（AI 应手后撤销会同时退回 AI 与你各一手，只扣 1 次撤销配额）；人机模式不提供重做；
  6. **新局**：保留当前 AI 难度与执子重新开局（执后手时 AI 自动先走）；**认输**按人类一方结算；
  7. 人机对局同样支持复盘、自动保存/手动保存、历史继续（继续人机局会接着让 AI 走，AI 尚待落子时自动续走）、跨设备接续；战绩面板「最近对局」标注「人机」，战绩库 `mode='ai'`。
- **局域网联机**：
  1. 双方连接同一 Wi-Fi，打开「局域网对战」；
  2. 一方选棋种点「创建房间」，页面自动广播房间（UDP，每 2 秒一包）；
  3. 另一方大厅自动扫到房间卡片，点「加入」即可开始，无需输入 IP；
  4. **扫码组队（更快）**：主机进入对局页后点联机条上的「邀请」，弹出房间二维码；客机在局域网大厅点「扫码加入」扫一下即自动进房（首次使用需允许相机权限：`ohos.permission.CAMERA`，仅用于扫描房间二维码）；若相机权限被拒绝，会弹窗说明并引导「去设置」开启（返回后已授权则自动继续扫码）；扫码成功/失败/权限被拒有短震动 + 短音效反馈（遵循系统静音与设置中的音效/振动开关），用户主动取消扫码则静默返回；
  5. 主机为权威判定方（先手），客机走法经主机校验后广播，双方状态与终局保持一致；若两台设备不在同一 Wi-Fi 或主机尚未开房，扫码会提示加入失败，可回退用大厅房间列表。
- **本机战绩**：首页统计胶囊（全部 / 进行中 / 已结束）实时读取本机战绩库（SQLite，`wanyifang_stats.db`），点击胶囊或右侧「战绩 ›」打开「本机战绩」面板：总览（总对局、已结束、先手胜 / 后手胜 / 和棋、平均手数、平均用时、分胜负率）、按棋种分布（局数 + 胜/负/和横条 + 平均手数/用时）、最近 5 局（棋种、结果、相对时间、手数）；没有对局时显示「还没有对局，去下一局吧」。首次启动会把历史存档一次性回填进战绩库。
- **存档与续玩**：每步自动保存（300ms 防抖）；对局中可手动「保存进度」；退出进行中的对局会询问「保存并退出 / 不保存」；历史页可按棋种筛选、重命名、多选（支持按住滑动扫选）与批量删除，进行中的局点「继续」即可恢复。
- **棋盘操作**：双指捏合缩放（1x~4x，以视口中心为锚点）、缩放后单指拖动平移、双击在 1x/2x 间切换、小地图悬浮窗可拖动并「指哪看哪」（首次默认停靠棋盘右上角，不再遮挡棋谱）、支持全屏对局。
- **棋局动效**：五子棋连五后「光带扫过 → 胜线棋子依次消散 → 残余光晕淡出」（约 1.56s，棋子仍在原处）；围棋提子放大缩散 + 双层扩散环（440ms）；象棋/国际象棋棋子滑行（260ms）+ 被吃子 ghost 缩散（360ms）；中国跳棋沿连跳路径分段跳跃（每段 140ms，封顶 420ms）；普通落子 360ms 回弹 + 双层扩散涟漪与落点光晕（颜色随棋盘主题/执子方区分）。动效快照取自 `stateStack` 栈顶「走法前局面」，不再受 `@Watch` 同步时序影响，本地落子、人机 AI 与联机放置类走法均能稳定触发；撤销、新局、进入复盘或页面销毁会立即取消动效；复盘期间不重复触发动效。
- **终局结算**：局面由进行中转为终局（落子成五/将杀/困毙/围棋数子确认/认输/联机 GAME_OVER 等）时弹出结算卡，展示棋种与胜方徽标、大标题与结果原因（连五取胜/将杀/中国数子法/认输等）、手数、总耗时与模式，并提示「本局已自动计入本机战绩」；同时按胜负和触发一次短震动 + 短音效（胜=成功脉冲+上行三音，负=双震+下行两音，和=轻触+中性双音，遵循设置开关与系统静音）。提供「再来一局」（本地/人机，保留 AI 难度与执子）、「复盘」（有手数且非联机）、「返回主页」；联机局只显示「返回主页」。首次打开历史终局棋谱只初始化不弹窗。
- **主题与布局**：木纹 / 深色 / 浅色三套棋盘主题；手机竖屏与平板/折叠屏展开（600vp 断点）自动切换为「左棋盘 + 右侧信息栏」；对局页采用玻璃胶囊顶栏 + 棋盘卡面 + 统一操作胶囊 + 自适应棋谱面板（吃掉剩余高度）与统一禁用态令牌。

---

## 二、技术解析

### 1. 技术栈

- **语言与框架**：ArkTS（严格模式）+ ArkUI 声明式 UI（`Navigation` / `NavDestination` / `Canvas` / `@Observed` / `@ObjectLink` / `@Watch`）
- **应用模型**：Stage 模型，单 `UIAbility` + `BackupExtensionAbility` 云备份扩展
- **系统能力**：`@kit.ArkTS`（`taskpool` / `@Concurrent` 本地 AI 子线程计算）、`@kit.NetworkKit`（TCP / UDP Socket、网络信息）、`@kit.ScanKit`（二维码生成 `generateBarcode` / 扫码 `scanBarcode`）、`@kit.ImageKit`（`PixelMap`）、`@kit.ArkData`（`relationalStore` 本机战绩库 SQLite）、`@kit.SensorServiceKit`（`vibrator` 触觉反馈）、`@kit.MediaKit` + `@kit.AudioKit`（`SoundPool` 短音效）、`@ohos.data.preferences`（设置持久化）、`@ohos.file.fs`（棋谱文件）、`@kit.AbilityKit`（跨设备接续、相机权限 `abilityAccessCtrl`）、`@kit.PerformanceAnalysisKit`（`hilog`）
- **声明权限**：`INTERNET`、`GET_NETWORK_INFO`、`CAMERA`（user_grant，含 `reason` / `usedScene`）、`VIBRATE`（system_grant，扫码与终局反馈短震动）
- **运行环境**：`targetSdkVersion 26.0.0` / `compatibleSdkVersion 26.0.0`，HarmonyOS 设备（手机 / 平板 / 2in1）

### 2. 分层架构

```text
┌──────────────────────────── UI 层（ArkUI）────────────────────────────┐
│  HomePage / GamePage / HistoryPage / SettingsPage / LanPage           │
│  BoardView（Canvas 棋盘渲染·视口·手势·动画）  MinimapView（悬浮小地图） │
└───────────────────────────────┬───────────────────────────────────────┘
                                │ @ObjectLink / @Consume
┌───────────────────────────────▼───────────────────────────────────────┐
│                    GameSessionVM（@Observed 会话中枢）                  │
│  选子/落子/撤销/重做/复盘/认输/视口/联机编排；持 state / topology / moves │
└───────┬───────────────────────────────┬──────────────────────┬────────┘
        │                               │                      │
┌───────▼───────────────┐   ┌───────────▼────────────┐  ┌──────▼──────────┐
│ core/rules            │   │ core/topology          │  │ core/net        │
│ IGameRules 插件契约   │   │ IBoardTopology         │  │ LanMatchHost    │
│ RuleRegistry          │   │ RectTopology           │  │ LanMatchClient  │
│ 5 个棋种规则实现       │   │ StarTopology（121 格）  │  │ LanProtocol     │
│ core/record core/replay│  │                        │  │                 │
│ MoveRecorder/Undo/   │   │                        │  │                 │
│ ReplayEngine         │   │                        │  │                 │
└───────────────────────┘   └────────────────────────┘  └─────────────────┘
                                │
┌───────────────────────────────▼───────────────────────────────────────┐
│                           data 层（持久化与传输）                        │
│ SettingsStore(Preferences) · RecordRepo(JSON 文件) · AutoSaveService    │
│ ArchiveService（VM↔GameRecord 转换 + syncStats） · StatsRepo(SQLite)     │
│ FeedbackService(vibrator + SoundPool) · LanTransport(UDP 广播 + TCP 行帧) │
└───────────────────────────────────────────────────────────────────────┘
```

**依赖方向**：`view → viewmodel → core`，`viewmodel → data → core`；`core` 层不依赖任何 UI 或系统持久化 API，可在 Node 中直接执行。

### 3. 目录结构

```text
entry/src/main/ets/
├── entryability/EntryAbility.ets   UIAbility 入口 + 跨设备接续
├── backup/BackupExtension.ets      系统云备份/恢复扩展
├── pages/Index.ets                 @Entry 容器 + Navigation 路由表
├── core/                           纯逻辑层
│   ├── model/                      GameTypes / GameState / GameMove / GameRecord
│   ├── topology/                   IBoardTopology · RectTopology · StarTopology
│   ├── rules/                      IGameRules · RuleRegistry · 五棋种实现
│   ├── record/                     MoveRecorder · UndoManager
│   ├── replay/                     ReplayEngine
│   ├── anim/                       MoveEffects（棋局动效推导：胜线/提子/移动/时间常量）
│   ├── ai/                         本地 AI 引擎：AiTypes · AiEngine · NegamaxSearch · 五棋种 AI
│   └── net/                        LanProtocol · LanMatch
├── data/                           SettingsStore · RecordRepo · AutoSaveService
│                                   · ArchiveService · LanTransport · AiRunner（TaskPool）
├── viewmodel/                      GameSessionVM · SessionCarrier
└── view/
    ├── pages/                      Home / Game / History / Settings / Lan
    └── board/                      BoardView · MinimapView
```

### 4. 核心设计

#### ① 规则插件化：一个接口装下五种棋

`core/rules/IGameRules.ets` 定义统一契约 `GameRules<S extends BaseGameState>`：

```ts
validateConfig(config) / createTopology(config) / createInitialState(config)
generateMoves(state, from) / generateAllMoves(state) / isLegal(state, move)
getPieceSide(piece) / applyMove(state, move)
getStatus(state) / getResult(state) / toNotation(state, move) / getPositionKey(state)
```

- 新增棋种只需实现接口并在 `RuleRegistry.init()` 注册，UI、存档、复盘、联机层**零改动**。
- `applyMove` 是**纯函数**：不改入参、返回全新状态；配置（如五子棋禁手）随 `state` 传递，不依赖任何静态可变字段。
- 走法生成分「伪合法」与「真合法」两层：先生成候选，再经 `isLegal` 过滤掉送将、将帅照面等，兼顾性能与正确性。

#### ② 棋盘拓扑：坐标与渲染解耦

`IBoardTopology` 统一 1 维节点编号与几何：

- `RectTopology`：矩形网格（象棋 / 国象 / 五子棋 / 围棋），提供 `toNode`、四方向成线缓存 `getLines()`、归一化布局 `getLayout()`。
- `StarTopology`：跳棋六角星，基于 cube 坐标 `(x+y+z=0)` 生成中心六边形（半径 4，61 格）+ 6 个角（各 10 格）= 121 格；`getNeighbors` 给六方向邻接，`getJumpTarget` 算隔子对称落点，布局用统一比例尺避免三角网格纵向拉伸。
- 布局输出归一化坐标 `[0,1]`，`BoardView` 乘画布尺寸得到像素，规则层与渲染层只通过 `node` 编号交互。

#### ③ 状态推进：不可变状态 + 四栈协同

`GameSessionVM` 维护 `state`（当前局面）、`stateStack`（每步前局面）、`moves`（棋谱记录）、`redoStack`（被撤销走法），并委托：

- `MoveRecorder`：生成带时间戳与耗时（`elapsedMs`）的 `MoveRecord`；
- `UndoManager`：撤销配额与重做栈规则（撤销扣配额、重做不返还、新走法清空重做）；
- `ReplayEngine`：一次性重放缓存全部中间状态，复盘游标 O(1) 跳转与 `fork` 重下。

#### ④ 会话中枢：`@Observed GameSessionVM`

- 所有页面与 Canvas 组件通过 `@ObjectLink` 订阅同一个 VM，属性变更自动触发重绘，不持有任何 UI 引用。
- 交互入口 `onTapNode(node)` 统一处理：复盘只读 → 对局结束拦截 → 落子确认二段式 → 放置/移动类分支 → 选中己方棋子并高亮合法落点 → 提交走法。
- `loadFromRecord(record)` 按棋谱重放重建整局（含坏档防御：遇到非法步中断并保留已重放部分），恢复时间、记谱、撤销配额与续玩状态。

#### ⑤ 局域网联机：权威主机 + 行帧通道

```text
客机                                  主机（权威判定方）
 │  UDP 广播发现房间（45678）  ←──────── 每 2s 广播
 │  TCP connect（45679）                 │
 │  HELLO ──────────────────────────────▶│ 分配座位 / 满员拒绝（JOIN_REJECT）
 │  ◀────────────────────────── WELCOME + SYNC（当前权威局面）
 │  MOVE ───────────────────────────────▶│ rules.isLegal → applyMove → 状态栈
 │  ◀────────────────────────── MOVE_ACK（合法走法 + 权威状态 JSON）
 │  ◀────────────────────────── MOVE_REJECT（非法/非你回合）
 │  UNDO_REQUEST ───────────────────────▶│ 状态栈回滚 → UNDO_ACK（带权威状态）
 │                                       │ 终局 → GAME_OVER + 结果
```

- 协议为 JSON 行帧（`\n` 分割），`LineBuffer` 处理 TCP 粘包/拆包。
- 主机保留 `stateStack` 实现真悔棋；终局 `GameStatus` 通过 `winStatusOf(gameType, winner)` 统一按棋种映射。
- 纯逻辑层（`LanMatchHost/Client`）通过 `ILanTransport` 抽象与传输解耦，单测用 `MemoryTransport` 在进程内端到端跑完整对局。
- 真机传输 `LanTransport` 实现 UDP 房间发现（优先绑定 WLAN 网卡，失败降级）与 TCP 服务/连接，监听先于 `await` 注册，避免丢消息窗口。
- **扫码组队**（UDP 房间列表作为回退保留）：主机对局页联机条「邀请」→ `GamePage` 取本机 IPv4（`GameSessionVM.getLocalIp()`）与集中端口常量 `LAN_PORT`，用 `encodeJoinTicket` 编码为 `WYF1|` + 紧凑 JSON（<160 字符，远低于二维码 512 字符上限）→ `QrCodeService.generateQrPixelMap` 生成 `PixelMap` 并展示（关闭/销毁时 `release()`）；客机大厅「扫码加入」→ 运行时申请 `CAMERA` → `QrCodeService.scanQrCode` 扫得原串 → `parseJoinTicket` 逐字段校验（host 必须为合法 IPv4/主机名、port 1~65535、棋种枚举合法、boardSize 1~19、hostName 字符串）→ `joinTicketToConfig` 以棋种默认配置为底覆盖棋盘尺寸，`validateConfig` 不通过则回退默认棋盘 → `vm.joinRemote`（与卡片加入同一套建 VM + `SessionCarrier.set` + 跳转 `GamePage`）。扫码期间先停雷达与 UDP 扫描，未成功进房回本页时自动恢复；相机权限被拒/取消/无效码均 toast 提示不崩溃。

#### ⑥ 存档与自动保存

```text
落子/撤销/重做/认输 → VM.autoSaveHook → ArchiveService.scheduleAuto
   → AutoSaveService（300ms 防抖）→ RecordRepo
        ├── index.json（摘要索引，列表页只读它）
        ├── records/{id}.json（每局完整棋谱）
        └── current.json（当前进行中对局指针，断点续玩）
```

- 存档文件为可序列化 `GameRecord`（配置 + 全部走法 + 结果 + 耗时 + 撤销配额）。
- 终局时由规则引擎补齐 `winner / reason / detail`；手动认输单独还原 `reason: 'resign'`。
- 历史页按棋种筛选、重命名、多选扫选（缓存卡片 Y 区间 + 边缘自动滚动，避免逐帧测量造成卡顿）。
- 系统云备份通过 `backup_config.json` 声明包含 `preferences/` 与 `files/`，由系统按清单自动备份/恢复。

#### ⑦ 渲染与交互：Canvas + 视口变换

- `BoardView` 用 Canvas 绘制：棋盘网格、楚河汉界、格子棋盘、星形点位、棋子渐变与投影、合法点提示、最后一手标记、待确认标记、选中圈。
- 视口模型：`world` 坐标 = 棋盘内容坐标；`nodeToWorld` / `worldToScreen` 互转；`translate → scale → translate` 完成缩放平移，`clip` 限制绘制区域。
- 手势：双指捏合缩放、单指平移（仅在缩放态生效）、双击 1x↔2x、单击按最近节点 + 阈值命中；`MinimapView` 为紧凑玻璃卡片（小标题 + 关闭热区），显示全盘缩略与强调色视口描边 + 四角 L 形角标，支持「指哪看哪」与地图内拖视口（画布子手势优先），标题栏/卡片拖动移窗并通过 `onUserMove` 通知父级不再自动停靠；默认停靠棋盘区域右上角内缩 8vp（`GamePage.onAreaChange` 记录棋盘区域，取不到时回退页面右上角）。
- 落子动画：`easeOutBack` 回弹缩放 + 落点光晕 + 双层扩散涟漪（360ms，颜色随棋盘主题/执子方区分，16ms 帧循环），定时器在组件销毁时清理。
- **棋局动效**：纯逻辑 `core/anim/MoveEffects.buildBoardEffect` 由前后局面 + 最后一手推导 `placedNode / moveFrom / moveTo / path / captured / winLine / winSide / kind`（不修改任何游戏状态，不依赖系统 Kit）；`BoardView.syncEffect` 优先从 `vm.stateStack` 栈顶读取「走法前局面」（栈不可用时回退内部快照），在 `moves` 恰好 +1 且非复盘时触发，与落子回弹/合法点呼吸/将军光环共用同一帧循环（`ensureLoop/tickAnim`）。`effectRelevant` 包含 `place`，普通落子也有轻量光晕与涟漪。绘制层在移动棋子飞行期间隐藏终点真实棋子、五子棋胜线棋子由特效层接管（避免重影），播放仍处于 world 变换内，缩放/平移下坐标正确；联机放置类棋种由 `lastMoveNode` 合成放置走法复用同一套逻辑（VM 先备齐 `stateStack=[prev]` 与 `lastMoveNode` 再赋 `state`）。撤销/新局/载入记录/进入复盘/销毁时立即清理 `activeEffect`。

#### ⑧ 本地 AI 引擎与人机调度

- **纯逻辑 AI（`core/ai/`）**：`chooseAiMove(gameType, state, config, difficulty, options)` 为唯一入口，按棋种分派（五子棋模式分搜索 / 象棋·国象·跳棋 negamax+alpha-beta+quiescence / 围棋启发+2 层浅搜索）；`listLegalMoves` 以 `isLegal` 过滤伪合法走法；返回前再 `isLegal` 复核并回退合法首项；四档 `AiProfile` 决定预算/深度/失误率/思考延迟。不引系统 Kit、不修改入参、不持有静态可变状态，可 Node 直测。
- **异步调度（`data/AiRunner.ets`）**：`@Concurrent` 顶层函数 `aiSearchTask(payloadJson: string): string` 经 `taskpool.Task` + `taskpool.execute` 在子线程计算，入参/出参只用 JSON 字符串（`state` 先在 VM 侧 `JSON.parse(JSON.stringify())` 成纯数据），函数体内不捕获 `this`/闭包/模块可变状态，全程 try/catch 失败返回 `{"move":null}`；主线程回包后 `sanitizeMove` 逐字段校验 `GameMove` 结构，任何异常返回 `null`。
- **VM 调度（`GameSessionVM`）**：`aiEnabled / aiSide / aiDifficulty / aiThinking` + `startAiGame / restartGame / cancelAiPending / scheduleAiMoveIfNeeded / isAiTurn / humanSide`。每次开始思考递增 `aiToken`，取消（撤销/新局/认输/进复盘/读档/离页/关联机）同样递增并清定时器，旧异步结果按令牌丢弃；`thinkDelayMs` 拟人延迟后开始计算；看门狗在 `timeBudgetMs + 4500ms` 未回时作废旧令牌并同步 `chooseAiMove(..., { timeBudgetMs: 60, maxDepth: 1, blunderRate: 0.5 })` 兜底，避免永远「AI 思考中」。
- **落子复用主链路**：AI 决策校验合法后直接 `commitMove(move)`（走法记录、撤销栈、自动保存、战绩、终局刷新全部复用）；非法/为 null 时回退 `listLegalMoves` 首项，无着可走时围棋走 pass、其它棋种判 AI 认输。人类 `commitMove` 后自动触发 AI 调度；`onTapNode / passTurn` 在 AI 回合或思考中守卫；`resign` 先取消 AI。
- **撤销语义**：AI 模式一次撤销回到人类回合（最多回退两手），只扣 1 次配额；第二手通过 `UndoManager.undoNoQuota()` 回退（仍入重做栈保持双栈一致）；`canRedo` 在 AI 模式返回 false。AI 先手首手被撤销（历史耗尽）时自动重新调度 AI，避免轮到 AI 却无人走子。
- **存档与战绩**：`GameRecord` 新增可选 `aiSide / aiDifficulty`（schemaVersion 仍为 1，旧档/非法值忽略视为本地局，`parseContinueRecord` 同步清洗）；`ArchiveService.capture` 在人机模式写入字段，`restore → loadFromRecord` 恢复 AI 配置并续接调度（历史继续、断点续玩、跨设备接续自动生效）；`syncStats` 的 `mode` 取 `ai / remote / local`。

#### ⑨ 鸿蒙系统能力接入

- **跨设备接续**：`module.json5` 开启 `continuable`；源端 `onContinue` 把当前对局序列化为 `GameRecord` JSON 写入 `wantParam`（<100KB 校验，无对局返回 `REJECT`），并关闭 Navigation 页面栈自动恢复；对端 `onCreate/onNewWant` 仅在 `CONTINUATION` 启动原因下把记录交给 `Index` 消费，自动恢复并进入对局页；补实现 `onWindowStageRestore`。
- **应用设置**：`SettingsStore` 基于 Preferences 持久化，`Index` 启动时 `await` 加载后再消费接续记录，避免首屏读到默认值。
- **本机战绩库（relationalStore / SQLite）**：`Index` 启动时 `StatsRepo.init(context)` 打开 `wanyifang_stats.db`（幂等，失败只记日志不抛）；表 `match_stats` 以棋局 `id` 为主键，`ArchiveService` 每次写存档（手动保存 / 自动保存 / 终局）后统一 `syncStats → StatsRepo.upsertMatch`，进行中先 upsert、终局同 id REPLACE，删除存档/放弃当前局同步 `removeMatch`；首次启动由 `RecordRepo` 的 `index.json` + 单局文件一次性回填历史对局（`stats_meta.backfilled` 标记）。统计聚合由纯逻辑 `core/stats/StatsCalculator.summarizeStats` 完成（只依赖 core，可 Node 单测）；首页胶囊优先读 `StatsRepo.summary()`，不可用时回退旧 `ArchiveService.listSummaries()`。战绩与存档文件相互独立，风格与文件仓库一致。
- **触觉与音效反馈**：`FeedbackService` 单例封装 `vibrator.startVibration`（`type: 'time'` 短震，`usage: 'touch'`，14/36/45+55ms）与 `SoundPool`（`resourceManager.getRawFdSync` 加载 `rawfile/feedback/` 下 `scan_ok.wav`、`scan_err.wav` 与终局 `result_win.wav`、`result_lose.wav`、`result_draw.wav`，`STREAM_USAGE_MUSIC` 混音模式，不强行设音量）；`feedbackResult(context, 'win'|'lose'|'draw')` 在终局跃迁守卫内触发一次，人机/本地/联机统一生效；全部 `try/catch` + 失败只记一次 `hilog`，无马达/无音频设备静默降级；遵循设置中的「音效 / 振动」开关，页面销毁 `release()` 释放音效池；`module.json5` 声明 `ohos.permission.VIBRATE`（system_grant）。

### 5. 一步棋的旅程

```text
用户点击棋盘
  → BoardView.handleTap（反算 world 坐标 → 最近节点命中）
  → GameSessionVM.onTapNode（选子 → 高亮合法目标）
  → 再点目标：tryMove / tryPlace
  → rules.isLegal（过滤伪合法）
  → VM.commitMove → rules.applyMove（纯函数生成新状态）
  → stateStack / moves / UndoManager 同步 → 自动保存钩子
  → @Observed 属性变更 → BoardView.drawAll 重绘 + 落子动画
```

### 6. 质量保障

- **可复现测试**：不依赖 DevEco，在 Node 22 中通过 `stripTypeScriptTypes` 直接执行真实 ArkTS 源码，覆盖拓扑、五种棋规则、记录/复盘、联机端到端、本机战绩统计、棋局动效与回归用例；当前 **772 项断言全部通过**（静态校验 558 + 核心规则 47 + 缺陷探针 3 + 针对性回归 16 + 易错清单回归 14 + 扫码组队 20 + 本机体验 19 + 棋局动效 25 + 本地 AI 引擎 42 + 人机模式 17 + 终局体验与动效时序 11），11 组套件约 11s；另有规则审计报告 `.workbuddy/tests/rules-audit.mjs`（PASS=43 / FINDING=5，均为已声明简化项，exit 0）。
- **项目内文档**：
  - `.workbuddy/code-index/CODE_INDEX.md` —— 架构与符号速查（覆盖全部 52 个业务源码）
  - `.workbuddy/code-index/code-index.html` —— 离线可搜索代码索引页（支持符号检索与源码定位）
  - `.workbuddy/code-index/PITFALLS.md` —— 85 条易错点清单（鸿蒙配置 / ArkTS 严格模式 / 状态渲染 / 规则 / 联机 / 存档 / 手势 / 扫码 / 战绩与反馈 / Canvas 棋局动效 / 本地 AI / 人机调度与 TaskPool / 动效时序与终局结算）
  - `.workbuddy/code-index/TEST_BASELINE.md` —— 测试基线、修复记录与复现命令
  - `.workbuddy/code-index/HARMONYOS_API_NOTES.md` —— 鸿蒙官方 API 核对笔记

---

## 三、构建与运行

### 方式一：DevEco Studio（推荐）

1. 安装 DevEco Studio 26.x（HarmonyOS SDK API 26）。
2. `Open` 打开工程根目录，等待 Sync 完成。
3. 登录华为账号，在 `File → Project Structure → Signing Configs` 勾选 **Automatically generate signature**（生成调试证书与 Profile）。
4. 连接真机（开启开发者模式与 USB 调试，`hdc list targets` 可见设备），选择设备后点 **Run**。首次启动会自动编译、签名、安装并拉起 `EntryAbility`。
5. 开发期修改 ArkTS 代码后可直接使用工具栏 **Hot Reload** 增量推送，不重启 Ability、保留当前对局。

### 方式二：命令行

```bash
# 项目根目录执行；需保证 DEVECO_SDK_HOME 指向 DevEco Studio 自带 SDK
# hvigorw 位于 DevEco Studio 安装目录的 tools/hvigor/bin/ 下（或使用 command-line-tools）
hvigorw assembleHap --mode module -p product=default -p module=entry@default --no-daemon

# 安装到已授权真机
hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
hdc shell aa start -a EntryAbility -b com.ruoan.wanyifang
```

> 未配置签名时构建会在 `SignHap` 阶段报证书缺失，但已产出 `entry-default-unsigned.hap`（无法直接安装到真机，需自行签名）。

### 发布包

GitHub Releases 提供各版本产物：
[**Releases**](https://github.com/zmx-h/wanyifang/releases) · 最新 [`v1.4.0`](https://github.com/zmx-h/wanyifang/releases/tag/v1.4.0)

- `wanyifang-v1.4.0-unsigned.hap`：未签名 HAP，真机安装前需用 DevEco 自动签名或 `hap-sign-tool` 重新签名。
- `wanyifang-v1.4.0-source.zip`：与 tag 一致的源码压缩包。
- 历史版本：`v1.3.0`（人机对决）、`v1.2.0`（扫码组队 / 本机战绩 / 对局页重排 / 棋局动效）、`v1.1.0`（界面与动效升级）、`v1.0.0`（首个公开版本）。

**v1.4.0 更新要点**：规则审计闭环与体验修复——围棋死子标记数子确认与全局同形禁着（superko）、跳棋无子可动判负、国象吃过路兵重复口径对齐 FIDE、五子棋完整禁手（长连/双四/双三/四三·近似实现）与 AI 过滤；修复动效触发时序使五子棋胜线消除、围棋提子、象棋/国象吃子与联机动效真正生效，普通落子增强 360ms 双层涟漪；新增终局结算弹窗（胜负/原因/手数/耗时/战绩提示 + 再来一局/复盘/返回）与胜负和音效震动。

**v1.2.0 更新要点**：局域网扫码组队（主机邀请二维码 / 客机扫码进房）；本机战绩库（SQLite）与首页「本机战绩」面板；相机权限被拒引导「去设置」；扫码成功/失败震动与音效；对局页视觉重排（禁用态可读性、棋谱面板撑满余高、小地图玻璃卡片默认停靠棋盘右上角、棋盘卡面）；五棋种棋局动效（五子棋连五光带 + 棋子消散、围棋提子、象棋/国象吃子滑行、跳棋分段跳跃）。

---

## 四、已知限制与后续方向

- 围棋数子确认：死子启发式预标为保守近似（气 ≤1 的块、或 ≤2 子且气 ≤2 的块，宁漏勿误），人机/本地模式可在确认条中整组调整；联机 v1 为「启发式自动标记 + 主机确认」——主机侧二手 pass 可调整后确认结算，客机先二手 pass 时由规则层按启发式自动标记后直接结算（不新增协议字段），客户端只看终局结果。
- 围棋数子确认阶段不随存档持久化：恢复存档后再次双 pass 会重新进入数子确认（等价于按启发式重新预标），存档 schema 保持不变。
- 五子棋禁手为近似实现：活三按「存在一手可成活四」保守判定，未递归展开假禁手等复杂变化（可能漏判个别复杂禁手，不会误判）。
- 中国象棋「长将判负」为简化口径：连续 6 半回合将军自动判负；现实竞赛规则经待判/循环局面裁定且含「长捉」，尚未实现。
- 3 人以上跳棋的联机多连接路由与名次榜 UI 尚未完整实现（规则层已支持排名顺序）。
- UDP 房间广播与 Socket 通信运行在 UI 线程，极端场景可迁移至 Worker/taskpool。
- 跨设备接续与系统云备份依赖真机系统能力，当前按官方文档规范实现并通过静态/逻辑测试，尚需真机联调确认。
- 扫码组队依赖相机与 `@kit.ScanKit`（部分设备 syscap 可能不支持），二维码生成/扫码失败均已降级为提示并保留 UDP 房间列表加入；真机扫码、相机权限拒绝与跨 Wi-Fi 场景尚需真机验收。
- 人机对局 TaskPool 子线程在真机上的实际耗时/并发表现需真机验收（当前按官方 `@Concurrent` 约束实现并编译通过）；看门狗在任务池异常时以 60ms/1 层快速兜底，棋力会明显下降但不卡死。
- AI 棋力：象棋/国象仅 1~3 层可用深度，五子棋深层受时间预算截断，围棋为启发式 + 2 层浅搜索；EASY/NORMAL 存在随机失误率，属娱乐向强度。
- 跨设备接续人机局依赖系统接续能力（同账号/WLAN+蓝牙）；接续后若轮到 AI 会自动续走，若接续瞬间处于延迟/计算中则以恢复后的回合为准重新调度。
- 人机模式禁用重做、撤销整回合语义与本地双人不同；AI 先手首手被撤销会自动重新思考一手。
- 棋局动效与终局音效/震动已按 `@Watch` 同步时序修正并通过 hvigor 编译、静态与纯逻辑回归；真机上的 Canvas 帧率、SoundPool 首次加载延迟与振动强度仍建议实机走一局验收（含联机 GAME_OVER 与围棋数子确认终局）。
- 发布包需开发者自行签名；HMOS 上架所需的软著与 App 备案等资质不在代码范畴内。

---

## 五、参与与反馈

- 代码索引、易错清单与测试脚本随仓库提供，便于快速定位与二次开发。
- 欢迎提 Issue / PR 反馈棋规细节、联机体验或鸿蒙能力适配问题。
