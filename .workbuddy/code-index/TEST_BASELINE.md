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
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/fixes-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/pitfalls-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/scan-join-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/local-exp-regression.mjs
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

---

## 10. 本机体验升级：本机战绩库 + 相机权限引导 + 扫码震动音效（2027-01-02）

### 10.1 改动范围

- 新增 `entry/src/main/ets/core/stats/StatsCalculator.ets`（纯逻辑，仅依赖 core，无 `@kit/@ohos` 导入）：`MatchStat`（winner 语义同 `GameResult.winner`：`0=先手胜 / 1=后手胜 / -1=和棋或未知`；`endedAt` 毫秒时间戳）、`GameTypeStat`、`StatsSummary`、`summarizeStats(list)`（过滤非法项、不改入参、按 `GameType` 枚举顺序固定输出 5 项、平均值仅按已结束对局 `Math.round`、空集返回 0 不产生 NaN、`recent` 按 `endedAt` 倒序取 5）与 `matchStatFromRecord(record, mode)`（存档记录 -> 战绩派生，坏档返回 null）。
- 新增 `entry/src/main/ets/data/StatsRepo.ets`（单例，`@kit.ArkData` / `relationalStore`）：库 `wanyifang_stats.db`（`SecurityLevel.S1`），表 `match_stats(id TEXT PRIMARY KEY, game_type TEXT NOT NULL, mode TEXT, status INTEGER, winner INTEGER, move_count INTEGER, duration_ms INTEGER, ended_at INTEGER)` + 索引 `idx_match_stats_game_type` / `idx_match_stats_ended_at` + 回填标记表 `stats_meta`；`init(context)` 幂等（`openPromise` 去重），全参数化 SQL（`?` 占位），`GameStatus` 字符串枚举经 `STATUS_CODES` 映射为稳定整数码落 `status` 列；`upsertMatch`（`INSERT OR REPLACE`）、`listAll`、`summary`（内部 `summarizeStats`，不可用返回 null）、`removeMatch`、`clearAll`、`isAvailable`；首次 init 用 `RecordRepo.list()` + `load(id)` 一次性回填历史对局（`stats_meta.backfilled`，坏档跳过，失败不影响使用）。
- `ArchiveService.ets`：`saveCurrent` 与 `scheduleAuto`（`capture` 后、`autoSave` 开关判断前）统一调用 `syncStats(record, vm)` -> `StatsRepo.upsertMatch`（进行中先 upsert、终局同 id REPLACE；`mode` 取 `vm.isRemote() ? 'remote' : 'local'`）；`removeRecord` / `discardCurrent` 同步 `removeMatch`；统计失败静默，不影响存档契约。`Index.ets` 启动在 `ArchiveService.init(ctx)` 后调用 `StatsRepo.getInstance().init(ctx)`。
- `HomePage.ets`：统计胶囊改为 `refreshStats()` 异步优先 `StatsRepo.summary()`，不可用/失败回退 `ArchiveService.listSummaries()`（保留 400ms 二次刷新）；`disposed` + `statToken/sheetToken` 守卫异步返回；统计胶囊整体可点击并显示「战绩 ›」；新增条件渲染「本机战绩」Sheet（`StatsSheet`）：loading 占位、「还没有对局，去下一局吧」空态、总览（总对局/已结束/进行中、先手胜/后手胜/和棋、平均手数/平均用时/分胜负率）、按棋种（emoji + 名称 + 局数 + `gameVisual` 主题色胜/负/和横条 + 平均手数/用时）、最近 5 局（棋种、结果胶囊 `statusTone`、相对/本地时间、手数、联机标记）；Bento 网格与既有入口回调未改动，全部沿用亮/暗成对颜色键（未新增色值）。
- `QrCodeService.ets`：新增 `checkCameraPermission(context)`（`bundleManager.getBundleInfoForSelfSync(...).appInfo.accessTokenId` + `AtManager.checkAccessTokenSync`）、`openCameraPermissionSetting(context)`（`requestPermissionOnSetting` 弹系统权限设置，异常 catch，返回后复检授权）；`requestCameraPermission` 保持 `Promise<boolean>` 且先查已有授权；`scanQrCode(context, out?)` 保持 `Promise<string | null>` 与旧调用兼容，`ScanOutcome { code: ScanCode, content }` 出参区分 `OK / CANCELLED（错误码 1000500002）/ FAILED`。
- `LanPage.ets`：`doScanJoin` 相机权限被拒不再只 toast，改为失败反馈（双震 + 低音）+ `AlertDialog.show` 引导（「需要相机权限才能扫码加入…」/「去设置」→ `openCameraPermissionSetting` → 已授权 `await this.doScanJoin()` 自动续扫；仍失败 toast 手动「设置 → 应用 → 万弈坊 → 权限」）；扫码成功且邀请码解析通过准备 join → `feedbackSuccess`（短震 + 上行双音）；拿到内容解析失败 / 扫码失败 / 权限被拒 → `feedbackError`；用户主动取消（`ScanCode.CANCELLED`）静默返回不震动不响；保留防重入、停/恢复雷达扫描与 `disposed` 守卫；`aboutToDisappear` 调用 `FeedbackService.release()`。
- 新增 `entry/src/main/ets/data/FeedbackService.ets`（单例）：`hapticLight/hapticSuccess/hapticError`（`vibrator.startVibration`，`type: 'time'` + `usage: 'touch'`，14 / 36 / 45+55ms 双震，尊重设置 `vibrationEnabled`）、`playScanOk/playScanErr`（`media.createSoundPool` + `STREAM_USAGE_MUSIC` + `rendererFlags: 0`，`getRawFdSync` 加载后 `closeRawFdSync`，不强行设音量，尊重 `soundEnabled`）、`feedbackSuccess/feedbackError` 组合、`release()`（代数防过期创建回写，释放池并清缓存）；全部 `try/catch` + `warnOnce` 只记一次 hilog，无振动/音频设备静默降级。
- `module.json5`：`requestPermissions` 新增 `{ "name": "ohos.permission.VIBRATE" }`（system_grant，无 reason）。
- 新增音频资源 `entry/src/main/resources/rawfile/feedback/scan_ok.wav`（15830 B，约 0.18s，上行两音 784→1175Hz）、`scan_err.wav`（19268 B，约 0.22s，下行低音 311→196Hz），均为 16-bit PCM / 单声道 / 44100Hz，由 Python 标准库 `wave` 生成。
- 同步更新：`.workbuddy/code-index/build_index.py`（ROLES 补 `StatsCalculator/StatsRepo/FeedbackService`，更新 `ArchiveService/QrCodeService/HomePage/LanPage` note 与 CONCEPTS）、`pitfalls-regression.mjs` 索引文件数断言（39 → 42）、新增 `.workbuddy/tests/local-exp-regression.mjs`、`README.md`、`PITFALLS.md`（新增第 10 类 P59–P65，共 65 条）。

### 10.2 hvigor 编译验证

```bash
cd E:/rabbish/wanyifang && DEVECO_SDK_HOME="D:/developer/DevEco Studio/sdk" "D:/developer/DevEco Studio/tools/hvigor/bin/hvigorw.bat" --mode module -p product=default -p module=entry@default assembleHap --no-daemon
```

| 任务 | 结果 |
| --- | --- |
| `CompileArkTS` | **通过**（0 error；新文件仅剩 `executeSql/createSoundPool/release`「Function may throw exceptions」与 ScanKit syscap 能力提示 WARN，均已在 try/catch 内处理；`AlertDialog.show` 沿用项目既有 `promptAction.showToast` 同类 deprecated WARN） |
| `PackageHap` | **通过** |
| `SignHap` | 失败（本机无证书，`Invalid storeFile value`，预期内） |
| 产物 | `entry/build/default/outputs/default/entry-default-unsigned.hap` 已生成；解压确认含 `resources/rawfile/feedback/scan_ok.wav`（15830 B）与 `scan_err.wav`（19268 B） |

构建未改动 `oh-package-lock.json5`（`git status` 无该文件变更，仍执行 `git checkout --` 兜底）。

### 10.3 复测结果（全部通过）

```bash
python .workbuddy/code-index/build_index.py
node ./.workbuddy/tests/static-check.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/fixes-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/pitfalls-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/scan-join-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/local-exp-regression.mjs
```

| 套件 | 结果 | 说明 |
| --- | --- | --- |
| 静态校验 | **390/390 通过，0 失败** | 索引重建：42 文件、163 index imports、178 src imports、7 配置（较上轮 +34 项来自新增 3 个文件及其 import） |
| 核心基线 | **47/47 通过，0 失败** | 规则/拓扑/记录/复盘未触碰 |
| 已知缺陷探针 | **3/3 修复验证通过** | FIX-1/FIX-2/FIX-3 输出与基线一致 |
| 针对性回归 | **16/16 通过，0 失败** | 既有断言未改动 |
| 易错清单回归 | **14/14 通过，0 失败** | 索引文件数断言 39 → 42；42 个业务文件无 any/unknown/Object.assign/双断言 |
| 扫码组队回归 | **20/20 通过，0 失败** | 既有断言未改动（`scanQrCode(` 兼容调用签名与步骤顺序保持） |
| 本机体验回归（新增） | **19/19 通过，0 失败** | StatsCalculator：空集/多棋种胜负和归类/平均取整/未知终局记和/进行中不计胜和/recent 倒序截断/非法输入容错/不修改入参；matchStatFromRecord 派生与坏档；静态：StatsRepo relationalStore + match_stats 建表/索引/参数化 SQL、ArchiveService upsertMatch/删除同步、Index 初始化顺序、HomePage summary 优先 + 回退 + 「本机战绩」+ 空态 + 异步守卫、QrCodeService 权限检查/设置引导/try-catch/取消错误码、LanPage 拒绝分支「去设置」与反馈接入/取消静默、FeedbackService vibrator + SoundPool + 静音/开关/释放、module.json5 VIBRATE、两个 WAV 为 RIFF/WAVE 16-bit PCM 44100Hz 单声道且 <20KB、新增文件无禁用写法 |

**合计：509 项检查全部通过，失败 0**（390 + 47 + 3 + 16 + 14 + 20 + 19）。

### 10.4 剩余风险

- 未在真机/模拟器验收 RDB 链路：`getRdbStore` 首建库、`match_stats` 建表建索引、首次 `RecordRepo` 回填（大量历史对局时的耗时）与 `requestPermissionOnSetting` 系统权限弹窗的实际 UI 表现（不同系统版本弹窗样式/是否直接跳设置页）、设备无振动马达与无音频输出的降级行为需真机确认。
- `requestPermissionOnSetting` 仅支持「已被用户拒绝的 user_grant 权限」；若系统版本行为差异或用户选「禁止且不再询问」后直接抛错，会走 `checkCameraPermission` 复检失败分支，页面提示手动路径（「设置 → 应用 → 万弈坊 → 权限」），无法一键直达设置页（`openPermissionOnSetting` 仅支持 manual_settings 权限，不适用于 CAMERA）。
- 音效走 `STREAM_USAGE_MUSIC`（SoundPool 混音模式），遵循媒体音量；若设备把游戏/媒体音量调为 0 或系统勿扰策略静音媒体流，则仅有振动可用；`scan_err.wav` 为双音低音短音，音色偏好因人而异，文件均在 20KB 内。
- 战绩写入在每次自动保存（含每步落子后 VM 钩子）都会 upsert 一行同 id 记录，走异步队列；高频操作下 SQLite 写入开销很低但未做大对局压力测试；旧存档缺少「联机/本地」标记，回填记录 `mode` 统一记为 `local`。

---

## 11. 对局页视觉重排 + 棋局动效（2027-01-02）

### 11.1 改动范围

- 新增 `entry/src/main/ets/core/anim/MoveEffects.ets`（纯逻辑，仅依赖 core 类型/枚举，不引 `@kit/@ohos`）：`CapturedPiece` / `BoardEffect` / `buildBoardEffect(...)` + 时间常量（`EFFECT_MOVE_MS=260`、`EFFECT_CAPTURE_MS=360`、`EFFECT_GO_CAPTURE_MS=440`、`GOMOKU_WIN_MS=1560`、`GOMOKU_WIN_BAND_MS=420`、`GOMOKU_WIN_DISSOLVE_END_MS=1100`、`GOMOKU_WIN_PIECE_MS=380`、`GOMOKU_WIN_STAGGER_MS=64`、`CHECKERS_HOP_MS=140`、`EFFECT_CHECKERS_MAX_MS=420`）。五子棋胜线沿 4 方向取最长同色连续线（≥5 含长连）按一端到另一端返回；围棋/移动类 capture 经 `move.captured` + prev/next diff（排除起点、path 节点；目标格被覆盖兜底，易位车起点不误判）；入参 null/长度不一致/越界不抛。
- `entry/src/main/ets/view/board/BoardView.ets`：接入 `buildBoardEffect`（`moves` 恰好 +1 且非复盘/显示即当前触发；首帧/棋种配置变化只落快照；撤销/新局/载入记录/进入复盘/销毁清理 `activeEffect`；联机放置类用 `lastMoveNode` 合成放置走法）；五子棋胜利 1560ms（光带扫过 → 胜线棋子依次消散 + 光环/粒子 → 残晕淡出 + 末尾柔和回归）；围棋提子 440ms ghost+双环+淡烟；象棋/国象滑行 260ms + 吃子 ghost 360ms；跳棋沿 `path` 分段跳跃（140ms/段封顶 420ms）；移动/胜线期间隐藏真实棋子由特效层接管；抽取 `drawStoneAt / drawXiangqiPieceAt / drawChessPieceAt / drawCheckerPieceAt` 共用样式；与落子回弹/合法点呼吸/将军光环共用单 `ensureLoop/tickAnim` 帧循环；`aboutToDisappear` 清理计时器与 effect。
- `entry/src/main/ets/view/board/MinimapView.ets`：重做为 140×174 圆角 16 紧凑玻璃卡片；移除 `GRIP_W`/蓝色触手 `⠿`/整圈红框/「拖动地图」文案；标题行小圆点 +「小地图」+ 28vp 关闭热区（按压反馈）；画布柔木色 + 轻遮罩 `rgba(0,0,0,0.12)` + 强调色视口描边 + 四角 L 角标；保留画布内 Pan/Click 指哪看哪与卡片拖动（`@Link posX/posY`、`@Prop boundW/boundH`），新增 `onUserMove` 通知父级；保留 `MINIMAP_W/MINIMAP_H` 导出与 `draw()` 读取 `vm.getDisplayState()`。
- `entry/src/main/ets/view/pages/GamePage.ets`：顶栏保存按钮由 `💾` 圆球改为 54×40「保存」文字胶囊（accent 字、surface_2 底+hairline 描边），与撤销配额胶囊、`⋯` 圆按钮同高 40；顶栏 padding/圆角加大呼吸；ActionBar 统一（新局 accent 渐变主按钮；撤销/重做/复盘/认输统一 surface_2 + hairline + 语义字色；禁用态 `disabled_bg` + `disabled_text`，移除 `opacity(0.55)` 与逐按钮不同底色；remote 新局禁用仍保留同分支点击体与顺序）；窄屏棋盘加圆角 20 卡面（clip + `board_card_border` + 柔和阴影），棋谱面板 `layoutWeight(1)` 吃掉剩余高度（内部列表/空态同样 layoutWeight(1)，最小高度由 `narrowBoardSize` 的 `h-300` 保证）；棋谱面板新增标题行「棋谱 / 共 N 手」、空态改为圆角方框交叉线纯 ArkUI 符号 + 主次文案、行高 42、手数徽章 30×24（当前复盘手 accent 底）、棋子质感先后手标记（高光 + 描边）、等宽记谱与右对齐耗时；`onAreaChange` 记录页面原点与棋盘区域，小地图默认停靠 `boardX + boardW - MINIMAP_W - 8 / boardY + 8`（无棋盘坐标回退页面右上角），用户拖动后 `minimapUserMoved` 仅做边界夹取；全屏/宽屏/弹窗/邀请/自动保存/返回键逻辑未变；退出弹窗图标由 `💾` 改为 `!`。
- 颜色令牌 `entry/src/main/resources/base/element/color.json` 与 `dark/element/color.json` 成对新增：`board_card_border`、`disabled_bg`、`disabled_text`、`stone_black`、`stone_black_edge`、`stone_white`、`stone_white_edge`、`minimap_viewport`、`gold_line`（各 44 项）。
- 同步更新：`build_index.py`（新增 `core/anim/MoveEffects.ets` ROLES + 更新 GamePage/BoardView/MinimapView note + CONCEPTS「棋局动效」）、`pitfalls-regression.mjs` 索引文件数断言 42 → 43、`README.md`（棋局动效 + 渲染章节 + 测试数）、`PITFALLS.md`（新增第 11 类 P66–P71，共 71 条）、新增 `.workbuddy/tests/anim-regression.mjs`（25 项）。

### 11.2 hvigor 编译验证

```bash
cd E:/rabbish/wanyifang && DEVECO_SDK_HOME="D:/developer/DevEco Studio/sdk" "D:/developer/DevEco Studio/tools/hvigor/bin/hvigorw.bat" --mode module -p product=default -p module=entry@default assembleHap --no-daemon
```

| 任务 | 结果 |
| --- | --- |
| `CompileArkTS` | **通过**（0 error；新增/改动 `MoveEffects`/`BoardView`/`MinimapView` 无新增 WARN；仅剩 `GamePage` 既有 `promptAction.showToast` deprecated/可能抛异常 WARN 于 282、793 行） |
| `PackageHap` | **通过** |
| `SignHap` | 失败（本机无证书，`Invalid storeFile value`，预期内） |
| 产物 | `entry/build/default/outputs/default/entry-default-unsigned.hap` 已重新生成；`oh-package-lock.json5` mtime 保持 2026-12-29 14:53，未被构建改动 |

### 11.3 复测结果（全部通过）

```bash
python .workbuddy/code-index/build_index.py
node ./.workbuddy/tests/static-check.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/fixes-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/pitfalls-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/scan-join-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/local-exp-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/anim-regression.mjs
```

| 套件 | 结果 | 说明 |
| --- | --- | --- |
| 静态校验 | **401/401 通过，0 失败** | 索引重建：43 文件、168 index imports、183 src imports、7 配置（+11 项来自 MoveEffects 及 BoardView/GamePage 新 import） |
| 核心基线 | **47/47 通过，0 失败** | 未触碰 core/rules 与数据层 |
| 已知缺陷探针 | **3/3 修复验证通过** | FIX-1/FIX-2/FIX-3 输出与基线一致 |
| 针对性回归 | **16/16 通过，0 失败** | 既有断言未改动 |
| 易错清单回归 | **14/14 通过，0 失败** | 索引文件数断言 42 → 43；43 个业务文件无 any/unknown/Object.assign/双断言 |
| 扫码组队回归 | **20/20 通过，0 失败** | GamePage 邀请二维码静态链路保持 |
| 本机体验回归 | **19/19 通过，0 失败** | 既有断言未改动 |
| 棋局动效回归（新增） | **25/25 通过，0 失败** | MoveEffects：五子棋横/竖/两条斜线连五顺序与白方 winSide、六连长连全 6 节点、未成五/终局落点不在线/和棋/非五子棋为空；围棋提 1 子与整块多子、pass 无捕获、diff 多子兜底；象棋吃子/不吃子、国象吃子/不吃子/吃过路兵/易位 path 不误判车起点；跳棋两连跳 path/moveTo/movePiece + 跨子不移除 captured 为空 + diff 多子兜底；move=null/全 null/无参/长度不一致/越界不抛；时间常量区间；静态：MoveEffects 不引系统 Kit、BoardView 触发/清理/帧循环/隐藏真实棋子、MinimapView 无把手/红框且保留导出与 getDisplayState、GamePage 无 `.height(160)`/emoji/`opacity(0.55)` 且含自适应布局与棋盘右上角停靠、9 个颜色令牌亮暗成对 |

**合计：545 项检查全部通过，失败 0**（401 + 47 + 3 + 16 + 14 + 20 + 19 + 25）。

### 11.4 剩余风险

- 未在真机/模拟器目测：五子棋 1560ms 收束动效的实际流畅度与节奏、各棋种 ghost/粒子观感、Minimap 新卡片在棋盘右上角的实际遮挡比例、深色/浅色下 `disabled_text`/`board_card_border` 对比度，需真机截图确认；帧率（16ms 循环在低端机/大棋盘下）需真机确认。
- GamePage 窄屏棋盘尺寸改为 `min(pageWidth-24, pageHeight-300)` 后，极矮屏（<360vp）可用的棋谱区域约 140vp；`MoveListPanel` 使用 `layoutWeight(1)` 自适应，未再引入外层滚动兜底，极端窗口比例（小窗/分屏极矮）需真机确认是否出现挤压。
- 联机移动类棋种（象棋/国象/跳棋）的走法不进入客机 `vm.moves`（既有 VM 契约未改），本轮仅为放置类（五子棋/围棋）在联机同步时用 `lastMoveNode` 合成走法复用动效；联机移动类滑行/吃子动效暂不触发（本地对局全部生效）。
- `onAreaChange` 用 `globalPosition - 页面根 globalPosition` 计算棋盘相对坐标；若系统窗口坐标系在悬浮窗/多窗口模式下与预期不同，小地图停靠坐标可能偏移（有用户拖动后仅夹取的兜底）。
- 颜色令牌新增 `minimap_viewport`/`gold_line` 供后续 UI 统一引用；Canvas 内部动效/小地图颜色仍按项目约定硬编码字符串。

---

## 12. Phase 1：本地 AI 引擎（2027-01-02）

### 12.1 改动范围（仅新增 `core/ai/` 纯逻辑与测试/索引/文档，未触碰 UI / VM / data / rules / model）

新增 `entry/src/main/ets/core/ai/`（8 个文件，均不引系统 Kit / data / view / viewmodel，不修改入参 state，不持有静态可变游戏状态，可在 Node ets-loader 直接执行）：

| 文件 | 职责与算法要点 |
| --- | --- |
| `AiTypes.ets` | `AiDifficulty`（EASY/NORMAL/HARD/MASTER）、`parseAiDifficulty`（越界夹取/非整数四舍五入/NaN→EASY/+Inf→MASTER）、`aiDifficultyLabel`（入门/普通/困难/大师）、`AiProfile` + `aiProfileOf`、`AiSearchOptions` + `resolveAiOptions`、`AiDecision`、LCG `Rng`/`createRng`、`shouldBlunder` |
| `AiEngine.ets` | 唯一对外入口：`chooseAiMove`（null/非 PLAYING 返回 move=null；RuleRegistry 幂等 init；分派五棋种；候选 `isLegal` 复核 + 合法列表兜底；整体 try/catch 不抛）、`listLegalMoves`（generateAllMoves 经 isLegal 过滤）、`aiSupportsGame`（5 种均 true） |
| `NegamaxSearch.ets` | 通用搜索框架（象棋/国象/跳棋共用）：negamax + alpha-beta + 迭代加深 + 静态吃子搜索（quiescence 3 层）+ 节点/时间预算中断（每节点查 nodeLimit、每 64 节点查 Date.now；超时丢弃未完成迭代保留上一完整深度结果）；终局 ±(100000-ply)，和棋 0；伪合法先 isLegal |
| `GomokuAi.ets` | 邻域候选（Chebyshev ≤2，空盘取中心，根限前 36）+ 9 格线串模式分（成五 1e7 / 活四 1e6 / 冲四 1e5 / 活三 5e4 / 眠三 1e4 / 活二 800 / 眠二 100）+ 攻防综合（防守权重 0.85）+ negamax/alpha-beta 迭代加深（内部候选 10）+ 静态评估为全部 5 窗口权重和；全部档位必走立即成五并封堵对手成五；`forbiddenEnabled` 时黑棋过滤 >=6 长连落点；EASY 在必杀/必挡之外按 blunderRate 随机次优 |
| `XiangqiAi.ets` | 象棋评估：将 100000 / 车 900 / 炮 450 / 马 420 / 相仕 200 / 兵 100（过河 +100，深入 +100，中路兵 +10）+ 轻量位置分（车炮控中、马位、过河压制）；MVV-LVA 排序；走 `NegamaxSearch`（quiescence 3 层） |
| `ChessAi.ets` | 国象评估：K20000/Q900/R500/B330/N320/P100 + 位置分（中心兵/边兵惩罚/兵推进/升变前奖励、马象中心化、王留底线）；MVV-LVA + 升变/易位排序；isTactical 含吃子/过路兵/升变；走 `NegamaxSearch` |
| `CheckersAi.ets` | 基于 `StarTopology.getLayout` 的几何评估：距目标角推进度（500 - 1.6*dist*200 级别）+ 进目标角 +900 + 中心控制 + 被己方围堵惩罚；MVV-LVA（连跳优先、进角加分、推进差值）；`NegamaxSearch`（quiescence 关闭）；多人局按 targetCorners 取目标角、己方分减最强对手分；连跳由规则层给出整步 |
| `GoAi.ets` | 启发评分：提子 3000+400/子、救己方弱棋（气 1 被打吃 +1200 / 气 2 +180）、自紧气（气 1 -420）、填眼（四邻皆己 -500）、打吃对手（气 1 +160~260）、三四线 +45/+60、星位 +25、一线 -20、接触/自身气加分；空盘取星位，中盘取邻域 ≤2（上限 90 含提子点优先）；HARD/MASTER 对前 8 候选 2 层浅搜索（己方分 - 0.55×对手最佳应对）；pass 形状 `{from:-1,to:-1,flags:MoveFlag.PASS}`（与 VM.passTurn 一致），`consecutivePasses>=1` 且无可提子/无己方气<=2 弱棋时 pass |

四档参数（`aiProfileOf`，整体单调增强）：

| 档位 | 预算 ms | 失误率 | 思考延迟 ms | 节点上限 | 深度（象棋/国象 · 五子棋 · 跳棋 · 围棋） | 围棋 playoutLimit |
| --- | --- | --- | --- | --- | --- | --- |
| EASY 入门 | 180 | 0.35 | 320 | 30000 | 1 · 1 · 1 · 1 | 0 |
| NORMAL 普通 | 450 | 0.10 | 320 | 45000 | 3 · 2 · 2 · 1 | 0 |
| HARD 困难 | 1100 | 0.02 | 260 | 65000 | 5 · 4 · 3 · 2 | 0 |
| MASTER 大师 | 2600 | 0 | 200 | 80000 | 8 · 6 · 4 · 2（迭代加深） | 0（2 层确定性浅搜索替代随机 rollout） |

可验证战术能力：五子棋 NORMAL+ 必成五/必挡四、HARD/MASTER 挡活三与制造活四、禁手开启避开黑长连；象棋/国象 NORMAL+ 吃白送大子且返回必合法、不送将/不送王（isLegal 过滤）；跳棋各档合法、EASY 16 手自对弈稳定、3 人局不崩；围棋四档可提单气 atari 子、不自杀/不打劫、无紧急点且对方 pass 后选择 pass 终局、19 路空盘开局三线内。

### 12.2 hvigor 编译验证

```bash
cd E:/rabbish/wanyifang && DEVECO_SDK_HOME="D:/developer/DevEco Studio/sdk" "D:/developer/DevEco Studio/tools/hvigor/bin/hvigorw.bat" --mode module -p product=default -p module=entry@default assembleHap --no-daemon
```

| 任务 | 结果 |
| --- | --- |
| `CompileArkTS` | **通过**（0 error；`core/ai` 8 个文件无新增 WARN；构建尾段 WARN 均为 `LanPage` 既有 `showToast`/`AlertDialog` deprecated 与「可能抛异常」提示） |
| `PackageHap` | **通过**（`entry-default-unsigned.hap` 已重新生成） |
| `SignHap` | 失败（本机无证书 `Invalid storeFile value`，预期内） |
| 锁文件 | `oh-package-lock.json5` mtime 保持 2026-12-29 14:53，未被构建改动（未执行 git 命令） |

### 12.3 复测结果（全部通过）

```bash
python .workbuddy/code-index/build_index.py
node ./.workbuddy/tests/static-check.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/fixes-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/pitfalls-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/scan-join-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/local-exp-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/anim-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/ai-regression.mjs
```

| 套件 | 结果 | 说明 |
| --- | --- | --- |
| 静态校验 | **526/526 通过，0 失败** | 索引重建：51 文件、219 index imports、249 src imports、7 配置（+125 项来自 8 个 AI 文件及其 core 内部 import） |
| 核心基线 | **47/47 通过，0 失败** | 未触碰 core/rules 与既有模型 |
| 已知缺陷探针 | **3/3 修复验证通过** | FIX-1/FIX-2/FIX-3 输出一致 |
| 针对性回归 | **16/16 通过，0 失败** | 既有断言未改动 |
| 易错清单回归 | **14/14 通过，0 失败** | 索引文件数断言 43 → 51；51 个业务文件无 any/unknown/Object.assign/双断言 |
| 扫码组队回归 | **20/20 通过，0 失败** | 既有断言未改动 |
| 本机体验回归 | **19/19 通过，0 失败** | 既有断言未改动 |
| 棋局动效回归 | **25/25 通过，0 失败** | 既有断言未改动 |
| 本地 AI 回归（新增） | **42/42 通过，0 失败** | 难度/标签/profile 单调/RNG 可复现（5）；五棋种初始 × 四档合法 + 预算内 + 不改入参 + 9 路围棋（6）；五子棋战术成五/挡四/先胜/挡活三/活四/禁手/EASY blunder（7）；象棋吃马/吃炮/合法（3）；国象吃后/吃车/初始（3）；跳棋四档/16 手自对弈/8 手 NORMAL/3 人局（4）；围棋提 atari/不 pass 打吃/pass 终局/不自杀/19 路开局/合法（6）；入口与兜底 aiSupportsGame/listLegalMoves 数量/伪合法过滤/终局/null/未知棋种（6）；静态约束 core/ai 禁依赖与 AiEngine 分派兜底（2）；单套约 2.7s，连续 3 次均 42/42 |

**合计：712 项检查全部通过，失败 0**（526 + 47 + 3 + 16 + 14 + 20 + 19 + 25 + 42）；9 组套件合计约 10s。

### 12.4 剩余风险

- 尚未接入 VM/UI（本轮按约定只做纯逻辑引擎层）：真实对局中的 AI 回合调度、思考延迟（`thinkDelayMs`）、`blunderRate` 难度体验与「AI 对弈」开关/选档界面待后续批次接入；引擎已提供 `AiProfile.thinkDelayMs` 与 `AiDecision.elapsedMs` 供 UI 使用。
- 象棋/国象深度受限：规则层 `applyMove` 每次做完整将杀检测（`hasAnyLegalMove`），M3 默认 450/1100/2600ms 在 Node 中通常能完成 2~3 层（象棋）与 3~4 层（国象），MASTER 难以稳定到达 8 层；棋力约为业余入门~中级，未做置换表/杀手启发/开局库。
- 五子棋深层搜索（HARD 4 层 / MASTER 6 层）在 15/19 路复杂局面下会被时间预算提前截断（保留已完成深度结果），战术强度依赖根启发排序；禁手仅覆盖规则层已有的黑棋长连 basic 级，三三/四四禁手待规则层 Phase 2 同步。
- 围棋为启发式 + 2 层浅搜索（未实现蒙特卡洛/随机 rollout，`playoutLimit` 四档均为 0），19 路中后盘候选按邻域上限 90 截断，棋力与死活判断有限；`consecutivePasses>=1` 时若己方仍有气<=2 的棋块会持续落子而不 pass，极端收束阶段可能拖延终局。
- 多人跳棋（3~6 人）仅保证「不崩溃且合法」，评估以「己方分减最强对手分」近似零和，结算由规则层 `finishedOrder` 判定，棋力未针对多人策略调优；性能只在 Node 环境测量，真机 ArkTS 运行时的实际耗时与 UI 线程占用需真机确认（建议后续放入 taskpool）。

---

## 13. Phase 2：人机对决模式接入（2027-01-02）

### 13.1 改动范围

| 文件 | 改动 |
| --- | --- |
| `data/AiRunner.ets`（新增） | `@Concurrent export function aiSearchTask(payloadJson: string): string`（TaskPool 子线程，只用入参/局部变量 + import 的 `chooseAiMove/parseAiDifficulty`，全程 try/catch 失败返回 `{"move":null,...}`）；`AiRunner.compute` 用 `new taskpool.Task(...)` + `taskpool.execute` 调度，回包 `sanitizeMove` 逐字段校验 `GameMove` 结构，任何异常/非法返回 null |
| `viewmodel/GameSessionVM.ets` | 新增 `aiEnabled/aiSide/aiDifficulty/aiThinking`、`aiToken/aiWatchdog/aiDelayTimer`、`isAi/isAiTurn/humanSide/startAiGame/restartGame/cancelAiPending/scheduleAiMoveIfNeeded` 与私有 `dispatchAiSearch/onAiSearchDone/onAiWatchdog/applyAiDecision/isLegalAiMove/cloneStateForAi/undoAiRound`；AI 走子复用 `commitMove`；非法回退 `listLegalMoves` 首项 / 围棋 pass / 其它认输；`onTapNode/passTurn` AI 回合守卫；`resign/enterReplay/loadFromRecord/closeRemote/startNewGame` 取消思考；`exitReplay/commitMove` 按需调度；`undo` AI 两步行只扣 1 次配额；`canRedo` AI 模式禁用；`loadFromRecord` 恢复 AI 并续接调度 |
| `core/record/UndoManager.ets` | 新增 `undoNoQuota()`：撤销一步不扣配额、仍入重做栈（既有契约与测试不变） |
| `core/model/GameRecord.ets` | 可选 `aiSide?/aiDifficulty?`（schema 仍为 1）+ `isValidAiSideValue/isValidAiDifficultyValue`；`parseContinueRecord` 清洗非法/缺省 AI 字段 |
| `data/ArchiveService.ets` | `capture` 人机模式写入 `aiSide/aiDifficulty`；`syncStats` mode 改为 `vm.aiEnabled ? 'ai' : (vm.isRemote() ? 'remote' : 'local')`；`restore` 经 `loadFromRecord` 自动恢复人机并续接（注释补充） |
| `view/pages/HomePage.ets` | ModeDialog 改 `Scroll` + `constraintSize({ maxWidth: 640, maxHeight: '86%' })`；新增「人机对决」卡片与 `AiConfigPanel`（四档难度 `aiDifficultyLabel` 胶囊、执先手/执后手、开始人机对局按钮）、`doStartAi()` 调 `vm.startAiGame`；首页副标题与战绩副标题/最近对局更新（人机） |
| `view/pages/GamePage.ets` | `statusLine` 思考中显示「AI 思考中…」；状态栏新增「人机 · 难度」胶囊（状态文本 layoutWeight 1 避免挤爆）；本地「新局」改 `vm.restartGame()`（仍先 `clearCurrentGame()`，联机分支原样保留）；认输按 `vm.aiEnabled ? humanSide() : sideToMove`；`aboutToDisappear` 调 `vm.cancelAiPending()` |
| 索引/文档/测试 | `build_index.py` 补 AiRunner 角色与 VM/HomePage/GamePage/ArchiveService/GameRecord/UndoManager 说明 + 新人机调度概念链路并重建索引（52 文件）；`PITFALLS.md` 新增第 13 类 P77–P82；`README.md` 玩法/技术解析/质量保障更新；`pitfalls-regression.mjs` 索引文件数 51 → 52；新增 `.workbuddy/tests/ai-mode-regression.mjs` |

未修改 `core/ai/` 算法语义（只读参考）；未执行 git 命令。

### 13.2 hvigor 编译验证

```bash
cd E:/rabbish/wanyifang && DEVECO_SDK_HOME="D:/developer/DevEco Studio/sdk" "D:/developer/DevEco Studio/tools/hvigor/bin/hvigorw.bat" --mode module -p product=default -p module=entry@default assembleHap --no-daemon
```

| 任务 | 结果 |
| --- | --- |
| `CompileArkTS` | **通过**（0 error；`@Concurrent` / `taskpool.Task` / `taskpool.execute` 写法一次编译通过；WARN 均为 `LanPage` 既有 `showToast`/`AlertDialog` deprecated 提示） |
| `PackageHap` | **通过**（HAP 已重新打包） |
| `SignHap` | 失败（本机无证书 `Invalid storeFile value`，预期内） |

### 13.3 复测结果（全部通过）

```bash
python .workbuddy/code-index/build_index.py
node ./.workbuddy/tests/static-check.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/fixes-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/pitfalls-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/scan-join-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/local-exp-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/anim-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/ai-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/ai-mode-regression.mjs
```

| 套件 | 结果 | 说明 |
| --- | --- | --- |
| 静态校验 | **550/550 通过，0 失败** | 索引重建：52 文件、229 index imports、262 src imports、7 配置 |
| 核心基线 | **47/47 通过，0 失败** | UndoManager 既有断言不变（新增 `undoNoQuota` 不影响） |
| 已知缺陷探针 | **3/3 修复验证通过** | FIX-1/FIX-2/FIX-3 输出一致 |
| 针对性回归 | **16/16 通过，0 失败** | 含新增/改动文件无 any/unknown/Object.assign/双断言 |
| 易错清单回归 | **14/14 通过，0 失败** | 索引文件数断言 51 → 52；52 文件静态扫描通过 |
| 扫码组队回归 | **20/20 通过，0 失败** | 既有断言未改动 |
| 本机体验回归 | **19/19 通过，0 失败** | 含 `vm.isRemote() ? 'remote' : 'local'` 子串仍保留 |
| 棋局动效回归 | **25/25 通过，0 失败** | 既有断言未改动 |
| 本地 AI 回归 | **42/42 通过，0 失败** | `core/ai` 未改语义，42 项全绿 |
| 人机模式回归（新增） | **17/17 通过，0 失败** | 纯逻辑：GameRecord AI 字段校验与旧档清洗、UndoManager.undoNoQuota 配额/重做栈、五棋 aiSupportsGame + 默认配置、四档标签/profile；静态：VM 字段与调度链（令牌/延迟/看门狗/复用 commitMove/兜底）、输入守卫与认输、AI 两步行撤销与 redo 禁用、生命周期（startNewGame/loadFromRecord/enterReplay/exitReplay/closeRemote）、AiRunner @Concurrent/taskpool/JSON 校验/try-catch/无 this、ArchiveService 读写与 mode、HomePage 人机卡片/四档/执子/可滚动 Sheet、GamePage 思考中/胶囊/restartGame/cancelAiPending/认输按人类方 |

**合计：753 项检查全部通过，失败 0**（550 + 47 + 3 + 16 + 14 + 20 + 19 + 25 + 42 + 17）；10 组套件合计约 9s。

### 13.4 剩余风险

- **真机 TaskPool 表现**：`@Concurrent`/`taskpool` 仅编译通过与 Node 侧静态/纯逻辑测试，未在真机子线程实测；若子线程拿不到规则注册表或任务池并发受限，`AiRunner.compute` 返回 null 或超时，VM 看门狗会以 60ms/1 层快速兜底（不卡死但棋力下降）。
- **AI 耗时**：象棋/国象 MASTER 预算 2.6s、看门狗 `timeBudgetMs + 4500ms`；真机低端芯片若单线程计算超出预算会被看门狗截断，拟人延迟 + 计算总时长约 2.8~3s 上限体感。
- **跨设备接续人机局**：依赖系统接续能力与接续后 `Index → restore → loadFromRecord` 链路；续玩若轮到 AI 会自动开始思考（当前无接续瞬间取消的额外交互），且 `GameRecord` 的 100KB 上限对长棋谱仍有效。
- **人机语义限制**：AI 模式禁用重做、撤销为整回合；AI 先手首手撤销后会自动重新思考一手；AI 无合法着法时判 AI 认输（围棋优先 pass）。

---

## 14. 修复批次 2（2027-01-02：动效时序 R1/R2/R3 + 终局结算/音效震动闭环）

### 14.1 改动范围与实现要点

| 文件 | 改动 |
| --- | --- |
| `viewmodel/GameSessionVM.ets` | R1：`commitMove` 先 `stateStack.push(before)` + `recorder.append(...)`，最后赋 `this.state = after`（`resultText`/`refreshStatusText` 均在 state 之后，避免 @Watch 中途抢跑）；R2：`syncRemoteState` 先 `stateStack = [prev]` + `lastMoveNode = lastTo`，最后赋 `this.state = state`；`onGameOver`（主机/客机）补齐 `state.status`，使联机 GAME_OVER 广播与本地终局走同一跃迁守卫 |
| `view/board/BoardView.ets` | R1/R2 双重保险：`syncEffect` 优先取 `vm.stateStack` 栈顶作 `prevBoard/prevStatus/prevWinner`（联机栈长=1，本地栈长=moves.length），栈不可用时回退内部快照；R3：`effectRelevant` 纳入 `place`，`ANIM_PLACE_MS=360`，`drawPlaceRipple` 增加落点径向光晕 + 双层扩散环（第二层延迟 90ms），颜色随棋盘主题与执子方区分，复用 `ensureLoop/tickAnim` 单帧循环 |
| `view/pages/GamePage.ets` | 新增 `showResultDialog`（GamePage 外层 `@State` / GameContent `@Link`）与 `GameContent` 的 `@ObjectLink @Watch('onVmChanged')` + `lastStatus` 一次性终局跃迁守卫；`ResultDialog` 玻璃卡片（棋种/胜方徽标、标题与 `resultText` 原因、手数/总耗时/模式、「本局已自动计入本机战绩」、再来一局/复盘/返回主页，热区 42~46vp）；返回键优先关闭结算弹窗；守卫内调用一次 `FeedbackService.feedbackResult` |
| `data/FeedbackService.ets` | 新增 `feedbackResult(context, 'win' \| 'lose' \| 'draw')`：win=成功脉冲+上行三音，lose=错误双震+下行两音，draw=轻触+中性双音；复用 `SoundPool`/`getRawFdSync`/设置开关/`warnOnce`/`release()` |
| `entry/src/main/resources/rawfile/feedback/` | 新增 `result_win.wav`（21212B/0.24s）、`result_lose.wav`（19448B/0.22s）、`result_draw.wav`（17684B/0.20s），均 16-bit PCM 单声道 44100Hz |
| 测试/索引/文档 | `rules-audit.mjs` B5 三条 FINDING 探针改为 PASS 断言；新增 `.workbuddy/tests/ux-regression.mjs`（11 项）；`build_index.py` ROLES/CONCEPTS 更新并重建索引（52 文件）；`PITFALLS.md` 新增第 14 类 P83–P85（85 条）；`README.md` 更新动效/终局结算/反馈/测试数；`RULES_AUDIT.md` 追加批次 2 修复记录并更新汇总 |

### 14.2 hvigor 编译验证

```bash
cd E:/rabbish/wanyifang && DEVECO_SDK_HOME="D:/developer/DevEco Studio/sdk" "D:/developer/DevEco Studio/tools/hvigor/bin/hvigorw.bat" --mode module -p product=default -p module=entry@default assembleHap --no-daemon
```

| 任务 | 结果 |
| --- | --- |
| `CompileArkTS` | **通过**（0 error；WARN 均为 LanPage 既有 deprecated 提示） |
| `PackageHap` | **通过**（`entry-default-unsigned.hap` 内含 `result_win/result_lose/result_draw.wav` 与既有 2 个扫码 WAV） |
| `SignHap` | 失败（本机无证书 `Invalid storeFile value`，预期内） |

### 14.3 复测结果（全部通过）

```bash
python .workbuddy/code-index/build_index.py
node ./.workbuddy/tests/static-check.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/fixes-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/pitfalls-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/scan-join-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/local-exp-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/anim-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/ai-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/ai-mode-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/rules-audit.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/ux-regression.mjs
```

| 套件 | 结果 | 说明 |
| --- | --- | --- |
| 静态校验 | **558/558 通过，0 失败** | 索引重建：52 文件、233 index imports、266 src imports、7 配置（GamePage 新增 2 个 import） |
| 核心基线 | **47/47 通过，0 失败** | 规则语义未改 |
| 已知缺陷探针 | **3/3 通过** | FIX-1/FIX-2/FIX-3 输出一致 |
| 针对性回归 | **16/16 通过，0 失败** | 含禁用写法扫描 |
| 易错清单回归 | **14/14 通过，0 失败** | 业务文件数仍为 52，禁用写法全过 |
| 扫码组队回归 | **20/20 通过，0 失败** | 既有断言未改 |
| 本机体验回归 | **19/19 通过，0 失败** | 既有 2 个扫码 WAV 断言保持 |
| 棋局动效回归 | **25/25 通过，0 失败** | 既有断言未改 |
| 本地 AI 回归 | **42/42 通过，0 失败** | `core/ai` 未改 |
| 人机模式回归 | **17/17 通过，0 失败** | commitMove 保留 `state = after` → 调度顺序断言仍成立 |
| 规则审计（rules-audit） | **PASS=43 / FINDING=5** | R1/R2/R3 三条 FINDING 转 PASS；剩余 5 条均为已声明 ℹ️ 简化项，exit 0 |
| 终局体验与动效时序（新增 ux-regression） | **11/11 通过，0 失败** | 赋值顺序/stateStack/place 特效/弹窗守卫与按钮条件/返回键拦截/feedbackResult/3 个 WAV 头 |

**合计：772 项断言全部通过，失败 0**（558 + 47 + 3 + 16 + 14 + 20 + 19 + 25 + 42 + 17 + 11）；12 组套件约 12s。

### 14.4 真机待验点

- 五子棋连五胜线消散、围棋提子 ghost、象棋/国象吃子 ghost 与联机放置类动效的帧率与触发时机（尤其联机 MOVE_ACK/UNDO_ACK）。
- 终局结算弹窗在认输、人机 AI 走完、围棋数子确认、联机 GAME_OVER（主机与客机）各路径只弹一次；返回键优先关闭弹窗，返回主页不弹「退出进行中对局」。
- `SoundPool` 首次加载 `result_*.wav` 的延迟与静音/勿扰模式、振动开关下的静默降级表现。
