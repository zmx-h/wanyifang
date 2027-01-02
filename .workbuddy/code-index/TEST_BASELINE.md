# 万弈坊 · 可复现测试基线报告

> 生成日期：2026-12-29　范围：`E:/rabbish/wanyifang`　约束：未修改 `entry/src` 下任何业务源码，未执行 git 命令。

## 1. 环境探测结论

| 项目 | 结果 | 说明 |
| --- | --- | --- |
| node | 可用 `v22.23.4` | 内置 `module.stripTypeScriptTypes`（transform 模式）+ `module.registerHooks` |
| npm / npx | 可用 `10.9.9` | 全局仅 `@tencent`、`corepack`、`npm` |
| tsc / esbuild / tsx | **不可用** | 全局与工程 `node_modules` 均未安装 |
| hvigorw / DevEco Studio | **不可用** | 工程仅有 `hvigor/hvigor-config.json5`，无 `hvigorw` 脚本、无 DevEco 安装目录 |
| Eclipse 编译器 | **不可用** | 未安装 |
| `@ohos/hypium` 模板测试 | 仅模板 | `entry/src/ohosTest/ets/test/Ability.test.ets:1-31` 为 `assertContain('abc','b')` 占位；`List.test.ets:1-5` 仅聚合；无 DevEco 无法真机/模拟器执行 |

**执行方案**：在 `.workbuddy/tests/ets-loader.mjs:1-39` 实现 Node ESM loader hook，按 `.ets` 后缀解析相对 import，并用 Node 内置 `stripTypeScriptTypes(raw, { mode: 'transform' })` 将真实 ArkTS 源码转译为 ESM 后直接执行。未重写任何被测逻辑，未复制业务源码。

## 2. 静态校验（294/294 通过）

命令：`node ./.workbuddy/tests/static-check.mjs`（日志 `.workbuddy/tests/static-check.log`）

| 校验项 | 数量 | 通过 | 失败 |
| --- | ---: | ---: | ---: |
| `index.json` 中记录的业务文件存在性（`root=entry/src/main/ets`） | 36 | 36 | 0 |
| `index.json` 每个文件 `imports` 字段指向的 `.ets` 存在性 | 120 | 120 | 0 |
| `index.json` `lines` 中真实相对 `import ... from './...'` 解析 | 131 | 131 | 0 |
| JSON / JSON5 配置文件可解析 | 7 | 7 | 0 |
| **合计** | **294** | **294** | **0** |

7 个配置文件：`AppScope/app.json5`、`entry/src/main/module.json5`、`entry/src/main/resources/base/profile/main_pages.json`、`oh-package.json5`、`entry/oh-package.json5`、`build-profile.json5`、`code-linter.json5`。其中 `code-linter.json5` 使用裸键与尾逗号，校验器内实现 JSON5 子集解析（`.workbuddy/tests/static-check.mjs:65-93`）后 `JSON.parse` 通过。

## 3. 核心逻辑自动化测试（47/47 通过）

命令：`node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs`
结果文件：`.workbuddy/tests/core-baseline.json`，日志 `.workbuddy/tests/core-baseline.log`。

| 分组 | 通过/总数 | 覆盖要点 |
| --- | --- | --- |
| RectTopology | 6/6 | 9x10 与 15x15 nodeCount、toNode/getRow/getCol 往返、getLines 39/72 条且长度≥5、getLayout 归一化、getNeighbors/getJumpTarget/isInCorner |
| StarTopology | 4/4 | 121 节点、6 角各 10 格且互不重叠、getNeighbors 六方向对称、getJumpTarget 对称跳点、等比缩放布局（所有邻接边归一化长度一致且居中） |
| GomokuRules | 4/4 | 初始局面、合法/非法落子、连五判胜与记谱、黑棋长连禁手开关（`forbiddenEnabledStatic`）、填满和棋 |
| XiangqiRules | 8/8 | 90 节点 32 子与开局 44 着、车/炮/兵/蹩马腿、飞将非法、将杀、困毙判负、长将判负（阈值 6）、三次重复判和 |
| ChessRules | 7/7 | 64 节点 32 子与 20 着、短/长易位及被攻击禁止、吃过路兵、升变四选一、愚人杀将杀、逼和、子力不足判和 |
| GoRules | 5/5 | 9 路初始化与配置校验、单子/整块提子、自杀禁着与提子例外、简单打劫 `koPoint` 禁着与解劫、连续两次 pass 数子终局与贴目计分 |
| CheckersRules | 4/4 | 2~6 人初始化（各 10 子、目标角 `(home+3)%6`）、单步、DFS 两连跳 `path`/`MULTI_JUMP`、全部入对面角获胜 |
| MoveRecorder | 1/1 | 追加索引/首步耗时、truncateTo 截断与边界 |
| UndoManager | 2/2 | 撤销配额扣减、重做不返还配额、新走法清空重做栈、无限配额 `-1` |
| ReplayEngine | 3/3 | seek/prev/next/first/last 游标与 `getLastMoveNode`、fork 新记录且不改原记录、非法棋谱 `isValid=false` |
| LanProtocol | 1/1 | encode/decode 往返、create、坏 JSON 与缺 type 返回 null |
| LanMatch E2E | 2/2 | `MemoryTransport.pair()` 主机+客机加入、各走一步 ACK 同步、拒绝占点非法走法、拒绝非回合走法 |
| **合计** | **47/47** | **失败 0** |

### 失败根因说明

- **基线失败数：0**。测试脚本首次运行时出现 13 项失败，逐项核对源码后均为**测试夹具假设偏差**（如 `RectTopology.getNeighbors(0)` 方向顺序为 `[10,1]`、9x10 中心点非整数列、`generateMoves` 返回伪合法走法而照面过滤在 `isLegal`、中国象棋困毙由无子可动方负即红胜、围棋劫形需标准形状且需轮到白方回提、跳棋角尖与中心仅基点相邻、`UndoManager.redo` 需先清空重做栈、`ReplayEngine` join SYNC 也触发 `onStateUpdated` 等），已修正夹具，业务源码零改动。

## 4. 额外定位的源码缺陷（已修复，现转为验证探针）

复现命令：`node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs`

1. **联机悔棋为空实现**：`entry/src/main/ets/core/net/LanMatch.ets:218-223` 的 `undoOneStep()` 恒 `return false`，`localUndo()` 返回 false；但 `:215` 仍广播 `UNDO_ACK`，客机收到“对方接受悔棋，请重走”而权威状态并未回退。
2. **满员房间可继续加入**：`entry/src/main/ets/core/net/LanMatch.ets:148-156` 的 `allocateSeat()` 在满员时返回 `next`（`>= playerCount`）而非 `-1`，且 `:95-96` 只检查 `seat < 0`；实测 2 人局连续 3 个 HELLO 得到座位 `[1,2,2]`。
3. **五子棋禁手开关为进程级静态变量**：`entry/src/main/ets/core/rules/gomoku/GomokuRules.ets:169-178` 读取 `forbiddenEnabledStatic`，规则层不读 `config.forbiddenEnabled`；目前靠 `viewmodel/GameSessionVM.ets:273` 与 `:705` 外置赋值，复盘/联机等直接使用规则类的调用方可能受上一局配置污染。

## 5. 可复现命令（在 `E:/rabbish/wanyifang` 下执行）

```bash
node ./.workbuddy/tests/static-check.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs
```

产物：`.workbuddy/tests/ets-loader.mjs`、`.workbuddy/tests/static-check.mjs`、`.workbuddy/tests/core-baseline.mjs`、`.workbuddy/tests/known-issues.mjs`、`.workbuddy/tests/fixes-regression.mjs`、`.workbuddy/tests/static-check.log`、`.workbuddy/tests/core-baseline.log`、`.workbuddy/tests/core-baseline.json`、本报告。

---

## 6. 修复与复测（2026-12-29）

### 6.1 落地修复清单

| # | 修复项 | 落地位置 |
| --- | --- | --- |
| 1 | 跨设备接续闭环 | `module.json5`（continuable + launchType + 关闭系统页面栈）、`EntryAbility.ets`（captureActiveJson 序列化、AGREE/REJECT、CONTINUATION 判断、onWindowStageRestore）、`ArchiveService.captureActiveJson()`、`Index.ets`（async await load + 消费一次性 continueRecord 并手动 push GamePage）、`GameRecord.ets`（CONTINUE_KEY / serialize / parse） |
| 2 | 工具类接入主链路 | `GameSessionVM.ets` 委托 `MoveRecorder` / `UndoManager` / `ReplayEngine`（bindRecords/bindUndoStack/getStates），保留 `@Observed` 公开字段 |
| 3 | 禁手纯函数化 | 删除 `GomokuRules.forbiddenEnabledStatic`，`GomokuState.forbiddenEnabled` 由 config 初始化并随 applyMove 传递；删除 VM 静态赋值 |
| 4 | 复盘速度设置生效 | `GamePage.startAutoPlay()` 读 `SettingsStore.getInstance().get().replaySpeedMs` |
| 5 | 联机悔棋真正闭环 | `LanMatchHost.stateStack` 回滚、清 finished、`UndoPayload.stateJson` 权威广播；仅成功扣 `undoCount`；`LanMatchClient` 应用 stateJson 并 `onStateUpdated` |
| 6 | 满员拒绝 | `allocateSeat()` 满员返回 -1，HELLO 发 `JOIN_REJECT`，客户端 `onNotice` 呈现 |
| 7 | 终局状态棋种化 | `GameTypes.winStatusOf(gameType, winner)` 公共映射；主机/客机/VM 共用，`GameOverPayload.status` 随包下发 |
| 8 | 小地图复盘跟随 | `MinimapView.draw()` 改用 `vm.getDisplayState()` |
| 9 | 多人跳棋名次 | `CheckersRules.statusOfOrder` 映射 0/1/2 到黑/白/红胜，>=3 保留 DRAW；`rankingDetail` 写明获胜玩家与名次 |
| 10 | 官方备份配置修正 | 新增 `backup_config.json`、`module.json5` 改 `$profile:backup_config`、`BackupExtension.ets` 改 `@kit.CoreFileKit` + 零拷贝空实现 |
| 11 | LanTransport 网络稳健性 | 监听先于 await 注册、补 `on('error')` 日志、UDP 广播尝试 `bindSocket` 绑定 WLAN 并降级、修正权限注释 |

### 6.2 复测结果（全部通过）

命令（在 `E:/rabbish/wanyifang` 下执行）：

```bash
python .workbuddy/code-index/build_index.py
node ./.workbuddy/tests/static-check.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/fixes-regression.mjs
```

| 套件 | 结果 | 说明 |
| --- | --- | --- |
| 静态校验 | **313/313 通过，0 失败** | 索引随改动重建（36 文件、129 index imports、141 src imports、7 配置） |
| 核心基线 | **47/47 通过，0 失败** | 夹具中禁手开关由静态变量改为 state 字段；业务基线语义不变 |
| 已知缺陷探针 | **3/3 修复验证通过** | 联机悔棋回滚、满员拒绝、禁手随 state 生效 |
| 新增针对性回归 | **16/16 通过，0 失败** | 接续序列化/校验/静态链路、VM 委托、禁手重放不串味、复盘速度、小地图游标、联机悔棋与配额、满员拒绝、棋种化终局、多人跳棋名次、备份配置、LanTransport 稳健性、ArkTS 严格模式禁用写法 |

**合计：379 项检查全部通过，失败 0**（313 + 47 + 3 + 16）。

### 6.3 剩余风险

- 真机接续需同华为账号、WLAN+蓝牙与接续开关；`wantParam` 超 100KB 时返回 REJECT，大棋谱需改走 `distributedDataObject` 并动态申请 `DISTRIBUTED_DATASYNC`。
- 无 DevEco/真机环境，ArkUI 生命周期、`@kit.*` 调用与系统备份恢复仅按官方文档核对与静态校验，未做编译/真机验证。
- 多人联机 TCP 当前仅双连接路由，3+ 人房间与跳棋多人名次 UI 排行榜留待后续；UDP 周期广播与 socket 操作仍在 UI 线程。

---

## 7. 易错清单与同类问题排查（2026-12-29）

### 7.1 扫描范围与产出

- 产出清单：`.workbuddy/code-index/PITFALLS.md`（8 大类、52 条易错点，每条含编号/标题/风险等级/典型位置/错误表现/根因/正确做法/官方依据或自查方法）。
- 扫描范围：`entry/src/main/ets` 全部 **36 个业务文件**、7 个配置/资源文件（`module.json5`、`backup_config.json`、`main_pages.json`、`code-linter.json5`、`AppScope/app.json5`、两个 `oh-package.json5`、`build-profile.json5`）；重点核对 `@Watch`、`setInterval`/`setTimeout`、`socket` 监听、`JSON.parse` 类型断言与字段校验、硬编码常量、规则实例可变状态及配置文档一致性。
- 新增回归套件：`.workbuddy/tests/pitfalls-regression.mjs`（14 项，含动态规则/联机用例与全工程 ArkTS 严格模式静态扫描）。

### 7.2 新发现并修复的问题（12 项）

| # | 问题 | 修复位置 |
| --- | --- | --- |
| 1 | `ChessRules.getPieceSide(-1)` 误判白方 0，违反 IGameRules「空位返回 -1」契约 | `core/rules/chess/ChessRules.ets:getPieceSide` |
| 2 | `ChessRules.isLegal` 伪合法集合只匹配 to/promotion，未匹配 flags，可伪造吃过路兵篡改棋盘；联机 MOVE 丢失 flags/captured 导致易位/吃过路兵不可用 | `core/rules/chess/ChessRules.ets:isLegal`、`core/net/LanProtocol.ets:MovePayload`、`core/net/LanMatch.ets:handleMessage/sendMove` |
| 3 | `GoRules.lastBlackScore/lastWhiteScore` 实例可变字段使 `computeScore`/`finishByScoring` 污染规则单例 | `core/rules/go/GoRules.ets:scoreOf/statusOfScores/computeScore` |
| 4 | `ArchiveService.capture()` 终局结果固定 `winner=-1, reason=''`，历史棋谱结果元数据缺失 | `data/ArchiveService.ets:capture` |
| 5 | `LanMatchHost.sendSync()` 的 `SyncPayload.moveCount` 恒 0 | `core/net/LanMatch.ets:sendSync` |
| 6 | 开新局未清理 `current.json` 断点指针，新局未落子即退出时冷启动恢复上一局 | `data/ArchiveService.ets:clearCurrentGame`、`view/pages/GamePage.ets`、`view/pages/HomePage.ets`、`view/pages/LanPage.ets` |
| 7 | `createDefaultConfig(GameType.GO)` 默认 `boardSize=15` 不合法（围棋仅 9/13/19），导致围棋无法开局 | `core/model/GameTypes.ets:createDefaultConfig` |
| 8 | `GameSessionVM.loadFromRecord()` 先 `RuleRegistry.get` 后 `init()`；坏档重放中断后 `lastMoveNode` 用原始步数；`undo()` 两栈可能错位 | `viewmodel/GameSessionVM.ets:loadFromRecord/undo` |
| 9 | `JSON.parse` 载荷缺字段校验：联机信封/载荷、设置 Preferences、棋谱与索引、UDP 房间广播 | `core/net/LanProtocol.ets:decode`、`core/net/LanMatch.ets:parsePayload/parseStatePayload`、`data/SettingsStore.ets:parsePatch`、`data/RecordRepo.ets:isValidRecord/isValidIndex`、`data/LanTransport.ets:startListen` |
| 10 | 端口常量分散硬编码（45678/45679）易与开房/加入脱节 | `data/LanTransport.ets:DISCOVERY_PORT/LAN_TCP_PORT`、`viewmodel/GameSessionVM.ets:LAN_PORT` |
| 11 | `CheckersRules.rankingDetail()` 空 `finishedOrder` 会越界访问 | `core/rules/checkers/CheckersRules.ets:rankingDetail` |
| 12 | 「恢复默认设置」按钮背景与文字同色（均为 danger） | `view/pages/SettingsPage.ets` |

### 7.3 最终复测（全部通过）

```bash
python .workbuddy/code-index/build_index.py
node ./.workbuddy/tests/static-check.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/fixes-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/pitfalls-regression.mjs
```

| 套件 | 结果 |
| --- | --- |
| 静态校验（索引随本轮改动重建：36 文件、133 index imports、145 src imports、7 配置） | **321/321 通过，0 失败** |
| 核心基线 | **47/47 通过，0 失败** |
| 已知缺陷探针 | **3/3 修复验证通过** |
| 首轮针对性回归 | **16/16 通过，0 失败** |
| 易错清单针对性回归 | **14/14 通过，0 失败** |

**合计：401 项检查全部通过，失败 0**（321 + 47 + 3 + 16 + 14）。


---

## 8. 界面升级与编译验证（2026-12-29）

### 8.1 改动范围

- Design Token：`entry/src/main/resources/base/element/color.json` 与 `dark/element/color.json` 保留全部旧键并成对新增 `bg_grad_start/bg_grad_end/surface_1/surface_2/hairline/glass_bg/glass_border/accent_strong/accent_soft/gold/gold_bg/shadow/text_on_accent`；新增 `entry/src/main/ets/view/theme/DesignTokens.ets`（圆角/间距/动效时长常量 + `gameVisual` / `statusTone` / `sideDotColor` / `gameShortLabel` 纯函数）。
- 页面：`HomePage`（渐变背景 + 装饰光晕 + 统计胶囊 + Bento 主卡/2×2 网格 + 错峰入场 + 底部上滑模式 Sheet）、`GamePage`（玻璃状态栏 + 独立 `CheckPill` 呼吸组件 + 主次操作栏 + 卡片化复盘条 + 步数列表高亮 + 确认/联机条过渡 + 卡片弹窗）、`HistoryPage`（分段胶囊筛选 + 色条状态卡片 + 空态引导 + 卡片弹窗）、`SettingsPage`（分组卡片 + 圆形主题色点 + 圆形步进器 + 低饱和描边恢复默认）、`LanPage`（雷达脉冲双层同心圆，`pulseTimer` 随 `stopScan/onHidden/aboutToDisappear` 清理）。
- 棋盘：`BoardView`（合法落点渐变光晕+呼吸、最后一手双环、选中环加粗+外发光、象棋/国象将军红色呼吸光环、双层涟漪；与落子动画共用同一帧循环 `ensureLoop/tickAnim`，`aboutToDisappear` 清理 timer）；`MinimapView`（玻璃卡片 + 标题栏/关闭按钮 + 视口红框四角 L 形角标）。
- 未改动 `core/`、`data/`、`viewmodel/`、`pages/Index.ets` 业务契约；仅更新 `.workbuddy/code-index/build_index.py` ROLES（新增 DesignTokens 条目与页面 note）及 `.workbuddy/tests/pitfalls-regression.mjs` 索引文件数断言（36 → 37）。

### 8.2 hvigor 编译验证

```bash
cd E:/rabbish/wanyifang && DEVECO_SDK_HOME="D:/developer/DevEco Studio/sdk" "D:/developer/DevEco Studio/tools/hvigor/bin/hvigorw.bat" --mode module -p product=default -p module=entry@default assembleHap --no-daemon
```

| 任务 | 结果 |
| --- | --- |
| `CompileArkTS` | **通过**（0 error；仅剩既有 `promptAction.showToast` deprecated / 可能抛异常类 WARN，新增与改动代码无新增 WARN） |
| `PackageHap` | **通过** |
| `SignHap` | 失败（本机无证书，`Invalid storeFile value`，预期内） |
| 产物 | `entry/build/default/outputs/default/entry-default-unsigned.hap` 已生成 |

### 8.3 复测结果（全部通过）

```bash
python .workbuddy/code-index/build_index.py
node ./.workbuddy/tests/static-check.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/fixes-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/pitfalls-regression.mjs
```

| 套件 | 结果 | 说明 |
| --- | --- | --- |
| 静态校验 | **337/337 通过，0 失败** | 索引重建：37 文件、142 index imports、151 src imports、7 配置（较上轮 +16 项来自新增 DesignTokens 文件及其 import） |
| 核心基线 | **47/47 通过，0 失败** | 未触碰规则与数据层 |
| 已知缺陷探针 | **3/3 修复验证通过** | FIX-1/FIX-2/FIX-3 输出与基线一致 |
| 针对性回归 | **16/16 通过，0 失败** | GamePage 新版仍保留 `SettingsStore.getInstance().get().replaySpeedMs`、新局 `clearCurrentGame()` 先于 `startNewGame()`；MinimapView 仍用 `getDisplayState()` |
| 易错清单回归 | **14/14 通过，0 失败** | 37 个业务文件无 any/unknown/Object.assign/双断言；SettingsPage 恢复默认按钮对比度断言通过 |

**合计：417 项检查全部通过，失败 0**（337 + 47 + 3 + 16 + 14；原有 401 项全部保留通过，新增 16 项为索引随新文件自然增长）。

### 8.4 剩余风险

- 未在真机/模拟器上截图验收：玻璃半透明叠加、渐变卡片对比度、底部 Sheet 过渡与 `TransitionEffect` 插入/移除动画的观感需真机确认。
- 动画性能需真机确认：BoardView 在存在合法落点或将军局面时以 40ms 间隔重绘（约 25fps），跳棋/围棋多合法点场景需观察帧率；CheckPill 与 LanPage 雷达脉冲为小组件/小范围状态驱动。
- HomePage 统计胶囊仅读取 `ArchiveService.listSummaries()`，从对局返回首页后需点击卡片或进入历史页时才会刷新，未引入新的全局状态订阅。

---

## 9. 扫码组队（邀请二维码 + 相机扫码加入）（2027-01-02）

### 9.1 改动范围

- 新增 `entry/src/main/ets/core/net/JoinTicket.ets`（纯逻辑，仅依赖 core，无 `@kit` 导入）：`JOIN_TICKET_PREFIX = 'WYF1|'`、`JoinTicket`、`encodeJoinTicket`（紧凑 JSON 字段 `h/p/g/b/n`）、`parseJoinTicket`（显式断言 + 逐字段校验，非法输入一律 `null` 不抛）、`joinTicketToConfig`（默认配置 + 覆盖 `boardSize`，`validateConfig` 不通过回退默认棋盘，非法棋种返回 `null`）、`isValidJoinTicketHost`（IPv4 点分十进制或带点合法主机名）。
- 新增 `entry/src/main/ets/data/QrCodeService.ets`：封装 `@kit.ScanKit`（`generateBarcode.createBarcode` / `scanBarcode.startScanForResult`）、`@kit.ImageKit`（`PixelMap`）、`@kit.AbilityKit`（`requestPermissionsFromUser`），全部 `try/catch + hilog`，失败降级 `null/false`。
- 权限：`entry/src/main/module.json5` 新增 `ohos.permission.CAMERA`（`reason: "$string:camera_reason"`、`usedScene { abilities: ["EntryAbility"], when: "inuse" }`）；`resources/base/element/string.json` 新增 `camera_reason`。
- `LanPage.ets`：新增「扫码加入」入口卡片与 `doScanJoin`（相机权限 → 扫码 → `parseJoinTicket` → `joinTicketToConfig` → `joinRemote` → `SessionCarrier.set` + 跳转 `GamePage`）；扫码前 `stopScan`，未进房回本页 `finally` 恢复扫描；`scanning`/`busy` 防重复点击，`disposed` 防销毁后重启扫描；UDP 房间列表发现保持不变。
- `GamePage.ets`：联机条仅 `remoteRole === 'host'` 显示「邀请」按钮（40vp 热区，玻璃胶囊风格）；`InviteDialog` 弹窗居中卡片（淡入 + 缩放），展示 220×220 二维码、棋种 + `IP:端口`、引导文案与失败降级文案；`@Watch` 关闭/返回键/遮罩/页面销毁统一 `release()` PixelMap；`inviteToken` 令牌防止异步回写串台。
- `GameSessionVM.ets`：仅新增 `public remoteNickname`（`startRemoteHost`/`joinRemote` 写入）供邀请码携带主机昵称；既有公开签名与网络协议零改动。
- 同步更新：`.workbuddy/code-index/build_index.py`（ROLES 补 `JoinTicket` / `QrCodeService`，更新 `LanPage`/`GamePage` note 与联机 CONCEPTS）、`pitfalls-regression.mjs` 索引文件数断言（37 → 39）、`README.md`、`PITFALLS.md`（新增第 9 类 P53–P58）、新增 `.workbuddy/tests/scan-join-regression.mjs`。

### 9.2 hvigor 编译验证

```bash
cd E:/rabbish/wanyifang && DEVECO_SDK_HOME="D:/developer/DevEco Studio/sdk" "D:/developer/DevEco Studio/tools/hvigor/bin/hvigorw.bat" --mode module -p product=default -p module=entry@default assembleHap --no-daemon
```

| 任务 | 结果 |
| --- | --- |
| `CompileArkTS` | **通过**（0 error；新增 `QrCodeService` 仅剩 `scanBarcode` syscap「not supported on all devices」能力提示 WARN，`JoinTicket` 无 WARN；既有 `promptAction.showToast` deprecated WARN 不变） |
| `PackageHap` | **通过** |
| `SignHap` | 失败（本机无证书，`Invalid storeFile value`，预期内） |
| 产物 | `entry/build/default/outputs/default/entry-default-unsigned.hap` 已生成 |

构建未改动 `oh-package-lock.json5`（mtime 与内容保持原样，无需还原）。

### 9.3 复测结果（全部通过）

```bash
python .workbuddy/code-index/build_index.py
node ./.workbuddy/tests/static-check.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/fixes-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/pitfalls-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/scan-join-regression.mjs
```

| 套件 | 结果 | 说明 |
| --- | --- | --- |
| 静态校验 | **356/356 通过，0 失败** | 索引重建：39 文件、150 index imports、160 src imports、7 配置（较上轮 +19 项来自新增 2 个文件及其 import） |
| 核心基线 | **47/47 通过，0 失败** | 未触碰规则与数据层 |
| 已知缺陷探针 | **3/3 修复验证通过** | FIX-1/FIX-2/FIX-3 输出与基线一致 |
| 针对性回归 | **16/16 通过，0 失败** | 既有断言未改动 |
| 易错清单回归 | **14/14 通过，0 失败** | 索引文件数断言 37 → 39；39 个业务文件无 any/unknown/Object.assign/双断言 |
| 扫码组队回归（新增） | **20/20 通过，0 失败** | 邀请码往返（5 棋种 × 多棋盘尺寸）；非法输入（空串/错前缀/截断/缺字段/非法 host/port/gameType/boardSize/hostName 非字符串）全部 null 且不抛；`joinTicketToConfig` 默认合法/自定义棋盘/回退默认/非法棋种 null；CAMERA 权限声明与 `camera_reason`、QrCodeService try/catch 包裹、JoinTicket 不引 @kit、LanPage 步骤顺序与清理、GamePage 邀请码生成/释放静态校验 |

**合计：456 项检查全部通过，失败 0**（356 + 47 + 3 + 16 + 14 + 20）。

### 9.4 剩余风险

- 未在真机验收扫码链路：`scanBarcode.startScanForResult` 系统扫码 UI 拉起/取消/相机权限弹窗、`generateBarcode.createBarcode` 实际出图与可扫性（220vp 显示清晰度）、相册/反光等场景需真机确认；部分设备 syscap 不支持时走降级文案。
- 跨 Wi-Fi / 主机切后台 / 主机未开房时二维码仍可解析但 TCP 连接失败，已提示「加入失败，请确认与主机在同一 Wi-Fi 且主机已开房」并恢复大厅扫描，用户需回退用房间列表。
- `getLocalIp()` 失败时返回 `0.0.0.0`（合法 IPv4，二维码可生成但不可连接），与既有 UDP 广播兜底一致；多网卡（VPN/热点）环境可能取到非目标网段 IP。
- 相机权限拒绝只 toast 提示不引导去设置；系统默认扫码 UI 官方说明已预授相机权限，申请仅为显式合规与后续扩展，若系统版本行为差异需真机复核。
