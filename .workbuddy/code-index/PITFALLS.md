# 万弈坊 · 容易出错的问题清单（PITFALLS）

> 适用工程：`E:/rabbish/wanyifang`（鸿蒙原生 ArkTS / API 23+，五棋合一「万弈坊」）
> 生成日期：2026-12-29（2027-01-02 追加第 9 类「扫码与相机权限」、第 10 类「本机战绩与反馈」、第 11 类「Canvas 棋局动效」、第 12 类「本地 AI 与搜索」、第 13 类「人机对决与 TaskPool 调度」与第 14 类「动效时序与终局结算」）　扫描范围：`entry/src/main/ets` 全部 52 个业务文件 + 7 个配置/资源文件（含 5 个反馈 WAV）
> 用途：复盘 HarmonyOS 平台约束、ArkTS 严格模式、状态渲染、规则引擎、联机、存档、手势交互、扫码组队、本机战绩（RDB）与反馈可维护性、本机战绩、扫码与 Canvas 棋局动效、本地 AI 搜索、人机调度与 TaskPool、动效时序与终局结算 14 大类易错点；本清单同时作为全量排查与回归测试（`.workbuddy/tests/pitfalls-regression.mjs`、`scan-join-regression.mjs`、`local-exp-regression.mjs`、`ai-regression.mjs`、`ai-mode-regression.mjs`、`ux-regression.mjs`）的依据。
> 行号以本轮修复后重建的索引（`index.json`）为准；若后续重构导致行号漂移，优先按「符号名」定位。

## 目录

| 类别 | 编号 | 条目数 |
| --- | --- | --- |
| 1. HarmonyOS 配置与生命周期 | P01–P07 | 7 |
| 2. ArkTS 严格模式 | P08–P13 | 6 |
| 3. 状态与渲染 | P14–P19 | 6 |
| 4. 规则引擎 | P20–P28 | 9 |
| 5. 联机与网络 | P29–P35 | 7 |
| 6. 存档与数据 | P36–P41 | 6 |
| 7. UI 交互与手势 | P42–P47 | 6 |
| 8. 代码可维护性 | P48–P52 | 5 |
| 9. 扫码与相机权限 | P53–P58 | 6 |
| 10. 本机战绩与反馈 | P59–P65 | 7 |
| 11. Canvas 棋局动效 | P66–P71 | 6 |
| 12. 本地 AI 与搜索 | P72–P76 | 5 |
| 13. 人机对决与 TaskPool 调度 | P77–P82 | 6 |
| 14. 动效时序与终局结算 | P83–P85 | 3 |
| **合计** | | **85** |

---

## 1. HarmonyOS 配置与生命周期

### P01 · `EntryAbility` 未开 `continuable` / `launchType` 导致接续不可见
- **风险等级**：高
- **典型位置**：`entry/src/main/module.json5:25-26`（`abilities[0].continuable`、`launchType`）
- **错误表现**：对端不显示接续图标，`onContinue` 永不触发。
- **根因**：`continuable` 默认 `false`；官方接续要求多实例应用（`launchType: "standard"`）；不存在 `continuation` / `supportModes` 标签。
- **正确做法**：配置 `"continuable": true`、`"launchType": "standard"`；运行时可用 `setMissionContinueState` 动态开关。
- **官方依据/自查**：[module-configuration-file-V5](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/module-configuration-file-V5)；`HARMONYOS_API_NOTES.md` §1.2；自查 `fixes-regression.mjs`「接续闭环」。

### P02 · 迁移启动漏实现 `onWindowStageRestore`
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/entryability/EntryAbility.ets:30`（`onWindowStageRestore`）
- **错误表现**：接续到目标设备后白屏或首屏未加载。
- **根因**：迁移启动在 `onCreate()`/`onNewWant()` 之后触发 `onWindowStageRestore()`，**不执行** `onWindowStageCreate()`；写在后者的 `loadContent` 不会执行。
- **正确做法**：在 `onWindowStageRestore` 重复 `windowStage.loadContent('pages/Index', ...)`。
- **官方依据/自查**：[UIAbility V2](https://developer.huawei.com/consumer/cn/doc/harmonyos-references-V2/js-apis-app-ability-uiability-0000001493584184-V2)；`HARMONYOS_API_NOTES.md` §1.1。

### P03 · `wantParam` 系统保留键覆盖与 100KB 上限、`MISMATCH` 误用
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/entryability/EntryAbility.ets:40-52`（`onContinue`）、`entry/src/main/ets/core/model/GameRecord.ets:39-41`（`CONTINUE_KEY` / `CONTINUE_MAX_BYTES`）
- **错误表现**：自定义数据被系统覆盖、超长棋谱迁移失败，或把「无活动对局」误报为版本不匹配。
- **根因**：`version`/`targetDevice`/`sessionId`/`SUPPORT_CONTINUE_PAGE_STACK_KEY` 为系统保留；`wantParam` 建议 < 100KB；`MISMATCH` 仅表示版本不匹配，不是「无数据」。
- **正确做法**：用 `boardgames_continue_record` 自定义键；`captureActiveJson()` 后校验 `parseContinueRecord` 与长度，有数据返回 `AGREE`，无活动对局返回 `REJECT`；大数据改走 `distributedDataObject` + `DISTRIBUTED_DATASYNC`。
- **官方依据/自查**：[bpta-continue-data](https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-continue-data)；`HARMONYOS_API_NOTES.md` §1.2、§7.1。

### P04 · Navigation 页面栈不随系统自动恢复
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/entryability/EntryAbility.ets:42`、`entry/src/main/ets/pages/Index.ets:31-47`（`consumeContinueRecord`）
- **错误表现**：接续后停在主页，而不是恢复原对局页。
- **根因**：系统页面栈自动恢复仅支持 Router，不支持 Navigation；且 `restoreWindowStage` 必须在 `onCreate`/`onNewWant` 同步路径调用。
- **正确做法**：`wantParam[wantConstant.Params.SUPPORT_CONTINUE_PAGE_STACK_KEY] = false`；对端仅当 `LaunchReason.CONTINUATION` 写入一次性 `continueRecord`，由 `Index.aboutToAppear` 解析、`restore()` 后手动 `pathStack.pushPathByName('GamePage', vm)` 并删除一次性键。
- **官方依据/自查**：[bpta-continue-cast](https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-continue-cast)；`HARMONYOS_API_NOTES.md` §1.1、§7.1。

### P05 · `INTERNET` 与 `GET_NETWORK_INFO` 权限职责混同
- **风险等级**：中
- **典型位置**：`entry/src/main/module.json5:55-58`、`entry/src/main/ets/viewmodel/GameSessionVM.ets:194`（`getLocalIp`）、`entry/src/main/ets/data/LanTransport.ets:10-12`
- **错误表现**：漏配权限导致 `socket.listen/connect/bind` 或 `connection.getDefaultNet()` 失败；误加 `DISTRIBUTED_DATASYNC` 引起不必要动态授权。
- **根因**：`@kit.NetworkKit` 的 `socket` 全部接口需 `INTERNET`；`connection.getDefaultNet/getConnectionProperties/getAllNets` 需 `GET_NETWORK_INFO`；两者都是 `system_grant`。
- **正确做法**：两项均保留；纯 TCP/UDP 局域网对战不需要分布式权限。
- **官方依据/自查**：[js-apis-socket](https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-network-kit/js-apis-socket.md)；`HARMONYOS_API_NOTES.md` §4.1。

### P06 · `SettingsStore.load()` 未 `await` 引发首屏竞态
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/pages/Index.ets:22-28`（`aboutToAppear`）、`entry/src/main/ets/data/SettingsStore.ets:67`（`load`）
- **错误表现**：首屏读到 `DEFAULT_SETTINGS`（如复盘速度 1200ms、撤销上限 10），用户已保存的设置看似失效。
- **根因**：`preferences.getPreferences`/`put`/`flush` 均为异步，未 await 时 `get()` 返回尚未加载的内存缓存。
- **正确做法**：`async aboutToAppear()` 中 `await SettingsStore.getInstance().load(ctx)` 后再 `init` 存档与消费接续记录。
- **官方依据/自查**：[js-apis-data-preferences](https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-arkdata/js-apis-data-preferences.md)；`HARMONYOS_API_NOTES.md` §3.2。

### P07 · 备份 `metadata` 用 `value` 且缺 `backup_config.json`
- **风险等级**：高
- **典型位置**：`entry/src/main/module.json5:45-50`、`entry/src/main/resources/base/profile/backup_config.json:1-9`、`entry/src/main/ets/backup/BackupExtension.ets:24-33`
- **错误表现**：系统云备份看似注册成功实际不拷贝任何沙箱数据。
- **根因**：官方要求 `metadata` 为 `"name": "ohos.extension.backup"` + `"resource": "$profile:backup_config"`；`allowToBackupRestore` 默认 `false`；`BackupExtensionContext` 只有 `backupDir`，不是 `cacheDir/backup`。
- **正确做法**：新增 `backup_config.json`（`allowToBackupRestore: true`、`includes` 指向 `el2/base/preferences/` 与 `el2/base/files/`、`fullBackupOnly: false`）；`BackupExtension` 用 `@kit.CoreFileKit` 零拷贝空实现，`onRestore(bundleVersion: BundleVersion)` 同步等待。
- **官方依据/自查**：[app-file-backup-extension](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/app-file-backup-extension)；`fixes-regression.mjs`「官方备份配置」。

---

## 2. ArkTS 严格模式

### P08 · `any` / `unknown` 与泛型类型实参
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/rules/IGameRules.ets:10`（`GameRules<S extends BaseGameState>`）、`entry/src/main/ets/core/rules/RuleRegistry.ets:14`（`Map<string, GameRules<BaseGameState>>`）
- **错误表现**：编译报 `arkts-no-any-unknown`（10605008）或 `arkts-no-inferred-generic-params`（10605034）。
- **根因**：ArkTS 禁用 `any`/`unknown`、条件/映射/交叉类型，仅支持 `Partial`/`Required`/`Readonly`/`Record`，不能仅凭返回类型推断泛型。
- **正确做法**：全部显式类型与类型实参，泛型约束用 `extends`；`catch (e)` 不标注 `any`。
- **官方依据/自查**：[typescript-to-arkts-migration-guide](https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/quick-start/typescript-to-arkts-migration-guide.md)；`pitfalls-regression.mjs`「全工程静态扫描」正则检查 36 文件。

### P09 · 禁用 `Object.assign` 与动态对象接口
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/data/SettingsStore.ets:94`（`merge`）、`entry/src/main/ets/data/ArchiveService.ets:18,36`（`capture`）
- **错误表现**：编译报 `arkts-limited-stdlib`（10605144）。
- **根因**：`Object.assign` / `Object.create` / `Object.defineProperty` / `Object.freeze` / `eval` 在 ArkTS 标准库中禁用。
- **正确做法**：逐字段显式赋值或用带参构造函数/工厂函数构造新对象。
- **官方依据/自查**：`HARMONYOS_API_NOTES.md` §5；自查 `Grep "Object.assign"` 应无命中。

### P10 · `JSON.parse` 无显式类型断言 / 无字段校验 / 双断言
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/model/GameRecord.ets:50`（`parseContinueRecord`）、`entry/src/main/ets/core/net/LanMatch.ets:43-59`（`parsePayload` / `parseStatePayload`）、`entry/src/main/ets/data/RecordRepo.ets:84,135,216`、`entry/src/main/ets/data/SettingsStore.ets:80`（`parsePatch`）
- **错误表现**：坏包/坏档导致 `ClassCastException` 或访问 `undefined` 闪退；双断言 `as unknown as X` 编译失败。
- **根因**：`arkts-as-casts`（10605053）规定 `as` 是唯一转换语法；JSON.parse 只保证是合法 JSON，不保证字段存在与类型。
- **正确做法**：`const p: T = JSON.parse(raw) as T;` 后逐字段 `typeof`/`Array.isArray` 校验，不合法返回 `null` 或空补丁；网络/续传包在入口统一校验。
- **官方依据/自查**：`HARMONYOS_API_NOTES.md` §5；`pitfalls-regression.mjs`「畸形载荷不导致主机/客机抛异常」。

### P11 · 纯类型导入未用 `import type` / import 位置错误
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/core/model/GameRecord.ets:4`、`entry/src/main/ets/core/net/LanProtocol.ets:19`、`entry/src/main/ets/core/net/LanMatch.ets:12-22`
- **错误表现**：编译告警「The re-export name 'xx' need to be marked as type」、运行时找不到类型符号或 `arkts-no-misplaced-imports`（10605150）。
- **根因**：仅作类型标注的符号若被普通 import，可能残留运行时引用；除动态 `import()` 外 import 必须在其他语句之前。
- **正确做法**：接口/类型一律 `import type`，并把所有 import 置于文件顶部。
- **官方依据/自查**：[arkts-language-guide-module-system](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/arkts-language-guide-module-system)；`HARMONYOS_API_NOTES.md` §5。

### P12 · 状态管理 V1 `@Observed`/`@ObjectLink`/`@Watch` 限制
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/viewmodel/GameSessionVM.ets:23`（`@Observed`）、`entry/src/main/ets/view/board/BoardView.ets:61`、`entry/src/main/ets/view/board/MinimapView.ets:26,29-30`
- **错误表现**：UI 不刷新、编译报 `@ObjectLink` 类型错误、`@Watch` 不触发或同步死循环。
- **根因**：`@Observed` 须修饰 `new` 创建的 class 且只观察一层；`@ObjectLink` 在非 `@Entry` 组件使用、变量只读、API 19 前须为 `@Observed` 实例；`@Watch` 参数是同组件方法名常量、只观察一层、初始化不触发；V1 与 V2（`@ObservedV2`/`@Trace`）不可混用。
- **正确做法**：VM 整体 `@Observed`，子组件 `@ObjectLink vm`；深层状态变更通过替换或 `@Observed` 子对象；V1 保持单一体系。
- **官方依据/自查**：[arkts-observed-and-objectlink](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/arkts-observed-and-objectlink)、[arkts-watch](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/arkts-watch)。

### P13 · 裸对象字面量、`this` 误用与多静态块
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/data/RecordRepo.ets:19-21`（`RecordIndex`）、`entry/src/main/ets/core/record/MoveRecorder.ets:45`（`MoveRecord` 字面量）
- **错误表现**：`arkts-no-untyped-obj-literals`（10605038）、`arkts-no-standalone-this`（10605093）、`arkts-no-multiple-static-blocks`（10605016）。
- **根因**：对象字面量必须对应显式 class/interface；`this` 仅能在实例方法中使用；静态成员须 `ClassName.member`；一类只允许一个 `static {}`。
- **正确做法**：先声明接口并给局部变量显式类型；静态方法用类名访问静态成员（如 `RuleRegistry.RULES`）。
- **官方依据/自查**：`HARMONYOS_API_NOTES.md` §5；自查静态字段访问方式。

---

## 3. 状态与渲染

### P14 · `@Observed` VM 四栈一致性
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/viewmodel/GameSessionVM.ets:30-31,253-274`（`moves`/`stateStack`/`recorder`/`undoManager`）、`:549`（`undo` 前置校验）
- **错误表现**：撤销后棋盘与步数列表错位、状态栈提前耗尽、自动保存棋谱与实际局面不符。
- **根因**：`moves`、`stateStack`、`MoveRecorder.records`（绑定 `moves`）、`UndoManager.undoStack`（绑定 `moves`）必须等长；原 `undo()` 先 pop `moves` 再 pop `stateStack`，若后者为空会留下半完成状态。
- **正确做法**：在修改任何栈前校验 `stateStack.length === moves.length`；落子同步 push `stateStack` + `moves`；撤销同步 pop；重做走 `commitMove`。
- **官方依据/自查**：`pitfalls-regression.mjs`「四栈一致性」静态校验；手工连走/撤销/重做/复盘切换回归。

### P15 · 复盘游标与当前状态混淆
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/viewmodel/GameSessionVM.ets:498`（`getDisplayState`）、`:509`（`getDisplayLastMove`）、`entry/src/main/ets/view/board/MinimapView.ets:222`（`draw`）
- **错误表现**：进入复盘后小地图仍显示终局、棋盘与最后一步高亮不一致。
- **根因**：`state` 是当前对局状态，`replayStates[replayCursor]` 才是复盘显示局面；两处渲染入口必须消费同一接口。
- **正确做法**：`BoardView.drawAll()` 与 `MinimapView.draw()` 统一调用 `vm.getDisplayState()`/`vm.getDisplayLastMove()`；手动认输等终局在 `enterReplay` 补齐末态 status。
- **官方依据/自查**：`fixes-regression.mjs`「小地图复盘跟随」；`pitfalls-regression.mjs`。

### P16 · Canvas 落子动画定时器未清理/重复注册
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/view/board/BoardView.ets:82-87`（`aboutToDisappear`）、`:727-747`（`startPlaceAnim`/`tickAnim`）
- **错误表现**：连点落子出现多个 timer 叠加、页面销毁后仍回调 `drawAll()`、内存与电量消耗。
- **根因**：`tickAnim` 用 16ms 链式 `setTimeout` 自调度；若启动新动画或组件销毁时不 `clearTimeout`，旧链继续运行。
- **正确做法**：`startPlaceAnim` 先清理旧 `animTimer`，`aboutToDisappear` 清理并置 -1；动画结束标记 `animNode=-1`。
- **官方依据/自查**：[ts-canvasrenderingcontext2d](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/ts-canvasrenderingcontext2d)；自查所有 `setInterval`/`setTimeout` 与 `clear*` 成对。

### P17 · 视口 `scale`/`offset` 钳制与记忆恢复
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/viewmodel/GameSessionVM.ets:648-679`（`restoreViewport`/`setViewport`/`centerViewportOn`）
- **错误表现**：缩放超过 4x 或平移出棋盘外出现空白、双击/捏合锚点漂移。
- **根因**：`scale ∈ [1,4]`、`offset ∈ [0, 1-1/scale]`；记忆字符串 `"scale,offX,offY"` 若含非法数值会产生 `NaN` 视口。
- **正确做法**：在 `setViewport` 统一夹取 scale 与两个偏移；恢复视口时校验 `Number.isFinite`，异常回退全览。
- **官方依据/自查**：自查双击/捏合/小地图定位与 `resetViewport()` 后 `viewScale`/`viewOffsetX/Y` 均在界内。

### P18 · 小地图与主棋盘视口/复盘同步
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/view/board/MinimapView.ets:137-197`（`locate`/`mapDragStart`/`mapDragUpdate`）、`:289-300`（视口矩形）
- **错误表现**：小地图红框与主棋盘可见区域错位、拖动地图时悬浮窗一起移动。
- **根因**：主棋盘与小地图必须用同一 `viewScale`/`viewOffsetX/Y` 与同一显示状态；父子 PanGesture 需子手势优先；窗口尺寸变化后需夹回悬浮窗。
- **正确做法**：小地图写视口统一走 `vm.setViewport`/`centerViewportOn`；读状态走 `getDisplayState()`；`clampPos()` 与父组件 `onAreaChange` 双重夹取。
- **官方依据/自查**：`fixes-regression.mjs`「MinimapView.draw 使用 getDisplayState」。

### P19 · `@Watch` 回调内改同一状态导致死循环
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/view/board/BoardView.ets:99`（`onVmChanged`）、`entry/src/main/ets/view/board/MinimapView.ets:41,46`
- **错误表现**：UI 卡死、重复重绘、Stack Overflow。
- **根因**：`@Watch` 同步执行；在回调中修改所监听的同一状态变量会立即再次触发回调；回调内 `async/await` 也不被推荐。
- **正确做法**：`onVmChanged()` 仅调用 `drawAll()`/`draw()` 读取 VM，不改任何被监听状态；`@Watch('onBoundsChange')` 仅做位置夹取。
- **官方依据/自查**：[arkts-watch](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/arkts-watch)；`HARMONYOS_API_NOTES.md` §5。

---

## 4. 规则引擎

### P20 · `applyMove` 必须是纯函数
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/rules/IGameRules.ets:30-31`、`entry/src/main/ets/core/rules/chess/ChessRules.ets:573`、`entry/src/main/ets/core/rules/go/GoRules.ets:244`
- **错误表现**：调用 `applyMove` 后旧局面被就地修改，撤销、复盘、联机重放全部失真。
- **根因**：直接 `state.board[to] = ...` 或 `state.positionHistory.push(...)` 污染入参。
- **正确做法**：先 `board.slice()`、`positionHistory.slice()`、`finishedOrder.slice()`，再构造并返回新状态；`isLegal` 失败抛错而不改状态。
- **官方依据/自查**：`CODE_INDEX.md` §3「core 层为纯逻辑契约」；`core-baseline.mjs` 全量规则测试。

### P21 · 伪合法走法必须经 `isLegal` 过滤
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/viewmodel/GameSessionVM.ets:336-342`（选子高亮）、`:813-824`（`tryMove`）、`entry/src/main/ets/core/rules/chess/ChessRules.ets:538-563`
- **错误表现**：UI 高亮可落点但点击后崩溃，或允许送将、飞将、自杀、打劫回提。
- **根因**：`generateMoves` 为性能考虑只生成伪合法走法；照面/送将/自杀/劫争校验在 `isLegal`；`applyMove` 假定入参已通过 `isLegal`。
- **正确做法**：选子高亮时 `generateMoves(...).filter(m => rules.isLegal(state, m))`；提交走法同样先 `isLegal`；`applyMove` 开头再复核一次。
- **官方依据/自查**：`core-baseline.mjs`「飞将非法」「自杀禁着」「简单打劫」；`pitfalls-regression.mjs`「伪造吃过路兵」。

### P22 · 禁手/贴目等配置不得用进程级或实例级可变状态
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/rules/gomoku/GomokuRules.ets:54,172`（`GomokuState.forbiddenEnabled`）、`entry/src/main/ets/core/rules/go/GoRules.ets:415`（`computeScore`）
- **错误表现**：上一局开启禁手污染下一局；多局/复盘并行调用数子得到串味分数。
- **根因**：原 `GomokuRules.forbiddenEnabledStatic` 进程静态量、原 `GoRules.lastBlackScore/lastWhiteScore` 规则实例字段均在 `applyMove`/`computeScore` 路径写共享可变状态。
- **正确做法**：禁手由 `config.forbiddenEnabled` 初始化 `GomokuState` 并随 `applyMove` 传递；数子改为纯函数 `scoreOf(state): number[]`，外部签名 `computeScore(state): number[]` 不变，删除实例分数字段。
- **官方依据/自查**：`HARMONYOS_API_NOTES.md` §7 #3；`pitfalls-regression.mjs`「computeScore 无实例可变字段」、`known-issues.mjs` FIX-3。

### P23 · `getPieceSide` 空位 `-1` 误判为 WHITE(0)
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/rules/chess/ChessRules.ets:69`（`getPieceSide`）；对照 `entry/src/main/ets/core/rules/xiangqi/XiangqiRules.ets:555`、`checkers/CheckersRules.ets:42`
- **错误表现**：国际象棋点击空位时 `VM.isOwnPiece(-1)` 返回 `true`，选中空格、产生无效高亮。
- **根因**：`ChessRules.sideOf(-1)` 使用 `piece >= 16 ? 1 : 0`，`-1 < 16` 被判为白方；违反 `IGameRules.getPieceSide`「空位或未知返回 -1」契约。
- **正确做法**：入口先判断 `piece < 0 || piece >= 2 * SIDE_OFFSET` 返回 `-1`，再委托 `sideOf`。
- **官方依据/自查**：`entry/src/main/ets/core/rules/IGameRules.ets:27`；`pitfalls-regression.mjs`「getPieceSide 空位(-1)」。（本轮已修复）

### P24 · 易位权限、吃过路兵与走法 flags 一致性
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/rules/chess/ChessRules.ets:338-380`（`genCastling`）、`:317`（`enPassantTarget`）、`:538-563`（`isLegal`）、`entry/src/main/ets/core/net/LanMatch.ets:148-175`
- **错误表现**：王/车移动后仍可易位、王经过被攻击格易位、伪造 `EN_PASSANT` 标志移除任意棋子、联机易位被主机拒绝。
- **根因**：`castlingRights`/`enPassantTarget` 必须随状态流转；`isLegal` 原先只匹配 `to`/`promotion` 未匹配 `flags`，`simulate` 却按 `move.flags` 修改棋盘；联机 `MovePayload` 原先丢弃 `flags`。
- **正确做法**：`isLegal` 伪合法集合按 `to`+`promotion`+`flags` 严格匹配；`MovePayload` 增加 `flags`/`captured`，主机按 `from`/`to` 重算吃过路兵被吃位置、不信任客机列表；王/车移动或被吃即清对应权限位。
- **官方依据/自查**：`pitfalls-regression.mjs`「伪造吃过路兵」「客机 MOVE 携带 flags/captured」。

### P25 · 长将、三次重复与数子终局判定顺序
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/core/rules/xiangqi/XiangqiRules.ets:650-677`、`entry/src/main/ets/core/rules/chess/ChessRules.ets:633-663`、`entry/src/main/ets/core/rules/go/GoRules.ets:272-274`
- **错误表现**：将杀与长将/重复判和优先级颠倒、`getResult` 的 `reason` 与真实终局原因不符。
- **根因**：终局判定存在多条件叠加（无合法着、连续将军阈值、三次重复、半回合时钟、子力不足），顺序与 `reason` 推断逻辑必须一致。
- **正确做法**：象棋按「将杀/困毙 → 长将判负 → 三次重复 → 120 半回合」；国象按「将杀/逼和 → 50 回合 → 三次重复 → 子力不足」；围棋两次 pass 纯函数数子定胜负。
- **官方依据/自查**：`core-baseline.mjs`「长将判负」「三次重复」「逼和」「子力不足」「两次 pass 数子」。

### P26 · 围棋 `koPoint` 与自杀禁着边界
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/rules/go/GoRules.ets:185-240`（`isLegal`）、`:310-317`（`koPoint`）
- **错误表现**：可无限提劫、合法提子被误判自杀或自杀点被放行。
- **根因**：简单劫只在「恰好提 1 子且己方新块为单子单气」时设 `koPoint`；自杀禁着须在「未提任何对方子」时才检查己方气。
- **正确做法**：先模拟落子并提走无气敌块，`capturedCount === 0` 才判自杀；`captured === 1 && ownInfo.nodes.length === 1 && liberties.length === 1` 设劫点；pass/他处落子清 `koPoint`。
- **官方依据/自查**：`core-baseline.mjs`「简单打劫 koPoint」「自杀禁着」。

### P27 · 跳棋连跳 `visited` 防重复跨子与默认配置合法性
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/core/rules/checkers/CheckersRules.ets:130-167`（`collectJumps`）、`entry/src/main/ets/core/model/GameTypes.ets:69-90`（`createDefaultConfig`）
- **错误表现**：DFS 连跳无限递归/重复跨同一棋子；围棋默认 15 路无法通过 `validateConfig` 导致开局失败。
- **根因**：连跳路径需以 `visited[over]` 标记已跨过的棋子并在回溯时复位；`createDefaultConfig` 原先对所有棋种返回 `boardSize: 15`，而围棋仅支持 9/13/19。
- **正确做法**：`visited[over] = true` → 递归 → `path.pop()` → `visited[over] = false`；按棋种返回合法默认尺寸（围棋 19、象棋 10、国象 8、五子棋 15），所有默认配置必须过 `validateConfig`。
- **官方依据/自查**：`pitfalls-regression.mjs`「五种棋默认配置均通过 validateConfig」、`core-baseline.mjs`「DFS 两连跳」。

### P28 · `positionHistory` 签名完整性
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/core/rules/chess/ChessRules.ets:620-622,825`（含 `rights`/`ep`）、`entry/src/main/ets/core/rules/go/GoRules.ets:320,485`（含 `side`/`ko`）、`entry/src/main/ets/core/rules/xiangqi/XiangqiRules.ets:631`
- **错误表现**：不同局面因签名相同误判三次重复，或相同局面因签名不同漏判。
- **根因**：重复局面判定依赖完整 FEN 类签名：棋盘 + 轮次 + 易位权 + 过路兵目标 + 劫点；遗漏任一维度即失真。
- **正确做法**：所有规则在 `applyMove` 中构造包含该棋种全部影响后续合法性字段的 key，并 `history.push(key)`；禁止只存棋盘。
- **官方依据/自查**：`pitfalls-regression.mjs` / `core-baseline.mjs` 重复局面用例；自查每个棋种 `getPositionKey`。

---

## 5. 联机与网络

### P29 · 权威主机原则
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/net/LanMatch.ets:180-210`（`applyAndBroadcast`）、`:332-345`（`sendMove`）
- **错误表现**：双方各算各的导致棋盘分叉、非法走法在客机短暂显示后被回滚闪烁。
- **根因**：客机不含规则裁决权，仅发走法请求并等待 `MOVE_ACK` 携带的权威 `stateJson`。
- **正确做法**：主机 `rules.isLegal` + `applyMove` 后广播 `MOVE_ACK`（含 `stateJson`、`moverSeat`）；客机 `applyStateJson` 并触发 `onStateUpdated`。
- **官方依据/自查**：`core-baseline.mjs`「LanMatch E2E」。

### P30 · 监听先于 `await` 注册
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/data/LanTransport.ets:104-119`（UDP `on('message')` 先于 `bind`）、`:189-207`（TCP `on('connect')` 先于 `listen`）、`:228-243`（`on('message')` 先于 `connect`）
- **错误表现**：握手/广播包在 `await` 期间到达被丢弃，房间发现或首帧消息丢失。
- **根因**：`bind`/`listen`/`connect` 是异步的，先 await 再注册监听存在毫秒级窗口。
- **正确做法**：先 `udp.on('message')`/`server.on('connect')`/`client.on('message')` 与 `on('error')`，再 `await`。
- **官方依据/自查**：[js-apis-socket](https://gitee.com/openharmony/docs/blob/master/zh-cn/application-dev/reference/apis-network-kit/js-apis-socket.md)；`fixes-regression.mjs`「LanTransport 监听先注册」。

### P31 · UDP 广播 `bindSocket` 绑 WLAN 与选项顺序
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/data/LanTransport.ets:28-56`（`bindWlanForBroadcast`）、`:72-74`（`bind` → `setExtraOptions` → `bindWlanForBroadcast`）
- **错误表现**：向 `255.255.255.255` 广播报 `Permission denied` 或走蜂窝网络导致对端收不到。
- **根因**：`setExtraOptions({ broadcast: true })` 必须在 `bind` 成功后调用；广播前需用 `connection.getAllNets` + `getNetCapabilitiesSync(BEARER_WIFI)` 找 WLAN `NetHandle` 并 `bindSocket`。
- **正确做法**：按 `bind` → `setExtraOptions` → `bindSocket(WLAN)` 顺序执行，找不到 WLAN 时降级不崩溃。
- **官方依据/自查**：[faqs-network-70](https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/faqs-network-70)；`fixes-regression.mjs`「WLAN 绑定」。

### P32 · TCP 行帧 `LineBuffer` 与错误/关闭回调
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/data/LanTransport.ets:154-172`（`LineBuffer`）、`:196-205`（`conn.on('error'/'close')`）、`:237-239`
- **错误表现**：一条 JSON 被拆成多个 TCP 包或一次收到多包导致解析失败；断线后 seat 映射与缓冲区泄漏。
- **根因**：TCP 是字节流无消息边界；`TextDecoder` 对分片 UTF-8 需按累计字符串拼接；缺少 `error`/`close` 回调时断线无感知。
- **正确做法**：以 `\n` 分帧、残余缓存跨包累加；每个 socket 注册 `message`/`error`/`close`，`close` 时清理 `clientSockets` 与 `hostBuffers`；`close()` 统一关闭全部连接。
- **官方依据/自查**：`LanProtocol.encode` + `framed()` 以 `\n` 结尾；`socket.on('error')` 全量日志。

### P33 · 房间座位满员拒绝
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/net/LanMatch.ets:154-162`（`allocateSeat`）、`:113-122`（`JOIN_REJECT`）、`entry/src/main/ets/core/net/LanProtocol.ets:16`
- **错误表现**：2 人房连发 3 个 HELLO 得到座位 `[1,2,2]`，第三人覆盖第二人会话。
- **根因**：`allocateSeat()` 原先满员时仍返回 `next >= playerCount`。
- **正确做法**：满员返回 `-1`，主机发 `JOIN_REJECT` 提示「房间已满」，客户端 `onNotice` 呈现。
- **官方依据/自查**：`known-issues.mjs` FIX-2、`fixes-regression.mjs`「满员拒绝」。

### P34 · `UNDO_ACK` 携带权威状态与真回滚
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/net/LanMatch.ets:228-240`（`undoOneStep`）、`entry/src/main/ets/core/net/LanProtocol.ets:72-75`（`UndoPayload.stateJson`）
- **错误表现**：主机空实现 `localUndo()` 却广播 `UNDO_ACK`，客机被提示「请重走」而棋盘未回退。
- **根因**：主机未在 `applyAndBroadcast` 压入走法前局面 `stateStack`，悔棋无法恢复。
- **正确做法**：`stateStack.push(this.state)` 在 `this.state = next` 之前；`undoOneStep` 弹出前局面、清 `finished`、广播带 `stateJson` 的 `UNDO_ACK`，仅成功时扣 `undoCount`；客机应用权威状态。
- **官方依据/自查**：`known-issues.mjs` FIX-1、`fixes-regression.mjs`「联机悔棋」。

### P35 · 联机载荷校验、认输状态棋种化与断线清理
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/net/LanMatch.ets:43-59,110-175,420-515`、`entry/src/main/ets/core/model/GameTypes.ets:83`（`winStatusOf`）、`entry/src/main/ets/viewmodel/GameSessionVM.ets:174-191`（`closeRemote`）
- **错误表现**：畸形网络包导致 `JSON.parse` 抛异常闪退；象棋认输显示黑白胜而非红黑胜；退后台后 socket 继续占用。
- **根因**：`LanProtocol.decode` 原先仅检查 `type !== undefined`；各分支 `JSON.parse(payload) as T` 无字段校验；胜方状态原先写死黑白；socket 未在退出对局页时关闭。
- **正确做法**：信封校验 `type` 枚举/`seq`/`seat`/`payload` 类型，载荷经 `parsePayload<T>` 逐字段校验；统一 `winStatusOf(gameType, winner)`；`GameContent.aboutToDisappear` 调 `closeRemote()` 停 UDP 广播与 TCP；`on('error')` 记录日志。
- **官方依据/自查**：[socket-connection](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/socket-connection)；`pitfalls-regression.mjs`「畸形载荷不导致主机/客机抛异常」。

---

## 6. 存档与数据

### P36 · 自动保存 300ms 防抖的 `schedule`/`flush`/`cancel`/`finish`
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/data/AutoSaveService.ets:10,27-78`、`entry/src/main/ets/data/ArchiveService.ets:112-138`
- **错误表现**：退后台/退出页时最后一步丢失；「不保存退出」后定时器又把记录写回；终局后 `current.json` 残留。
- **根因**：`schedule` 写 `pending` 并 300ms 后落盘；`flush` 立即写盘并清 timer/pending；`cancel` 丢弃 pending（不写盘）；`finish` 落盘后 `clearCurrent()`。
- **正确做法**：`scheduleAuto` 在终局走 `auto.finish()`、进行中走 `auto.schedule()`；页面销毁/后台调 `flushAuto()`；放弃对局调 `discardCurrent()`（内部 `cancel()`）。
- **官方依据/自查**：`CODE_INDEX.md` §4.6；自查 `setTimeout` 与 `clearTimeout` 配对。

### P37 · `index.json` 与单文件一致性
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/data/RecordRepo.ets:120-127`（`save`）、`:173-189`（`rename`）、`:191-202`（`remove`）
- **错误表现**：历史列表显示有记录但点开「存档读取失败」，或删除后索引仍残留。
- **根因**：索引与实际文件是双写结构；若先写索引后写记录或中途异常，二者不一致。
- **正确做法**：先写 `records/{id}.json` 再更新 `index.json`；覆盖保存时按 `id` 去重 `unshift`；重命名同时改两处；删除两处同步。
- **官方依据/自查**：`pitfalls-regression.mjs`「RecordRepo 字段校验」；自查 `save`/`rename`/`remove` 顺序。

### P38 · 开新局未清理 `current.json` 断点指针
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/viewmodel/GameSessionVM.ets:281`（`startNewGame` 清空 `recordId`）、`entry/src/main/ets/data/ArchiveService.ets:197`（`clearCurrentGame`）、`entry/src/main/ets/view/pages/GamePage.ets:600`
- **错误表现**：新局未落子即退出，冷启动 `recoverCurrent()`/`captureActiveJson()` 恢复的还是上一局残局。
- **根因**：`startNewGame` 只重置 VM 内存字段，不触碰磁盘 `current.json`；VM 按设计不依赖存储层，存储层清理须由页面入口触发。
- **正确做法**：`ArchiveService.clearCurrentGame()`（`auto.cancel()` + `repo.clearCurrent()`，不删除已归档历史）；在 GamePage「新局」、HomePage 开局、LanPage 开房/加入前统一调用。
- **官方依据/自查**：`pitfalls-regression.mjs`「新局入口清理 current.json」。（本轮已修复）

### P39 · 旧索引 `gameType` 回填
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/data/RecordRepo.ets:142-166`（`list`）
- **错误表现**：升级后历史页筛选标签失效、卡片角标显示「对局」。
- **根因**：旧版 `RecordSummary` 无 `gameType` 字段，筛选依赖 `s.gameType === filter`。
- **正确做法**：`list()` 发现缺字段时从 `records/{id}.json` 读取并用 `toSummary()` 重建，置 `dirty` 后一次写回索引。
- **官方依据/自查**：`CODE_INDEX.md` §6 已闭环项；自查 `RecordRepo.list()`。

### P40 · 坏档重放防御
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/viewmodel/GameSessionVM.ets:711-777`（`loadFromRecord`）、`entry/src/main/ets/core/replay/ReplayEngine.ets:27-46`（`buildStates`）
- **错误表现**：打开非法/损坏棋谱时 `applyMove` 抛异常闪退，或步数列表与最后一步高亮错位。
- **根因**：序列化记录可能来自旧版本、跨设备篡改或中断写入。
- **正确做法**：逐手 `try/catch` 重放，非法步即中断并保留已成功部分；`lastMoveNode` 取 `this.moves.length` 而非原始 `record.moves.length`；复盘前 `loadFromRecord` 先 `RuleRegistry.init()` 再 `get()`。
- **官方依据/自查**：`pitfalls-regression.mjs`「坏档与初始化顺序防御」。

### P41 · 云备份零拷贝与异步等待
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/backup/BackupExtension.ets:24-33`、`entry/src/main/resources/base/profile/backup_config.json:1-9`
- **错误表现**：手工拷贝 `cacheDir/backup` 因权限或目录约定错误导致备份文件丢失；`onRestore` 未完成异步操作就被框架清空备份目录。
- **根因**：`BackupExtensionContext` 临时路径为 `backupDir` 而非 `cacheDir/backup`；`fullBackupOnly: false` 时框架按 `includes` 直接覆盖沙箱原路径。
- **正确做法**：`backup_config.json` 声明 el2 的 `preferences/` 与 `files/`，`BackupExtension` 空实现仅打日志；若自定义合并才设 `fullBackupOnly: true` 并在 `async onRestore` 中 `await` 全部拷贝。
- **官方依据/自查**：[app-data-migration-adaptation](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/app-data-migration-adaptation)；`fixes-regression.mjs`「备份配置」。

---

## 7. UI 交互与手势

### P42 · `overlay` 空节点拦截触摸
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/view/pages/HomePage.ets:157-177`、`entry/src/main/ets/view/pages/HistoryPage.ets:650-688`
- **错误表现**：弹窗关闭后首页卡片/齿轮/列表滚动全部无响应。
- **根因**：官方 `overlay()` 包装节点即使渲染空内容也会参与触摸测试并阻塞下方交互。
- **正确做法**：改为 `Stack` 内 `if (showDialog)` 条件渲染（关闭时零节点）；居中容器 `.hitTestBehavior(HitTestMode.None)` 使空白点击穿透到遮罩。
- **官方依据/自查**：`HomePage.ets` 文件头修复说明；自查全工程无 `.overlay(` 弹窗节点。

### P43 · `Stack` 条件渲染与返回键拦截顺序
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/view/pages/GamePage.ets:45-67`（`onBackPressed`）、`:161-281`（`Stack`）、`entry/src/main/ets/view/pages/HistoryPage.ets:694-709`
- **错误表现**：按返回键直接退场丢失未保存对局；弹窗与全屏同时存在时退出顺序错乱。
- **根因**：多个可消费返回事件的状态未按「最上层优先」排序。
- **正确做法**：GamePage 顺序「全屏 → 退出确认弹窗 → 进行中已落子弹确认 → 存档并正常返回」；HistoryPage 顺序「删除确认 → 重命名 → 退出多选 → 正常返回」。
- **官方依据/自查**：`GamePage.ets`/`HistoryPage.ets` `onBackPressed`；手工按返回键逐层验证。

### P44 · `px2vp` 密度换算
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/view/pages/HistoryPage.ets:237-255`（`cacheSweepRects`）
- **错误表现**：高密度屏上扫选生效区域被按密度因子压缩，滑过卡片选不中。
- **根因**：`getRectangleById` 返回 `windowOffset`/`size` 单位为 px，而 `TouchEvent.windowY`、`Scroller.currentOffset().yOffset/scrollBy()` 单位为 vp。
- **正确做法**：`ui.px2vp(rect.windowOffset.y)` 与 `ui.px2vp(rect.size.height)` 统一换算成 vp 后缓存。
- **官方依据/自查**：`HistoryPage.ets:237` 注释；自查所有 `getRectangleById` 调用均有 `px2vp`。

### P45 · 扫选缓存 Y 区间与滚动偏移补偿
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/view/pages/HistoryPage.ets:203-295`（`onListTouch`/`cacheSweepRects`/`sweepSelectAt`）
- **错误表现**：快速滑动漏选、边缘自动滚动后选中错位、逐帧 `getRectangleById` 卡顿。
- **根因**：扫选期间列表可程序化滚动，缓存坐标系固定而指针窗口坐标变化；同步测量查询昂贵。
- **正确做法**：扫选激活时一次性缓存卡片 `[top, bottom]`，用 `scrollDelta() = currentOffset.yOffset - sweepBaseOffset` 补偿；以 `[min(prevY, curY), max(...)]` 区间覆盖命中，并在 `Up/Cancel` 清空缓存。
- **官方依据/自查**：`HistoryPage.ets` 注释；自查 `sweepRects.clear()` 在抬手时执行。

### P46 · 手势互斥与子手势优先
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/view/board/BoardView.ets:117-139`（`GestureGroup(GestureMode.Exclusive, ...)`）、`entry/src/main/ets/view/board/MinimapView.ets:99-131`
- **错误表现**：双指捏合与单指拖动同时触发、拖动小地图时悬浮窗本体跟着跑、双击与单击落子冲突。
- **根因**：多个 `gesture` 未声明互斥或未利用子手势优先规则。
- **正确做法**：BoardView 用 `GestureMode.Exclusive` 包裹 Pinch/Pan/DoubleTap；MinimapView 在 `Canvas` 内挂独立 `PanGesture` 平移视口，父 `Row` 的 `PanGesture` 负责拖动窗口，由子手势优先隔离。
- **官方依据/自查**：`MinimapView.ets` 文件头交互说明；实机手势验证（无 DevEco 环境时静态核对）。

### P47 · 宽窄屏断点与 `onAreaChange`
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/view/pages/GamePage.ets:15,100-114,286-303`
- **错误表现**：折叠屏展开/横屏后操作栏被挤压、小地图飘到屏幕外、棋盘与按钮重叠。
- **根因**：固定宽高适配无法响应窗口尺寸变化。
- **正确做法**：`WIDE_BREAKPOINT = 600` vp 区分左棋盘+右栏与上下布局，`onAreaChange` 更新 `pageWidth/pageHeight` 并 `clampPos` 把小地图夹回可视区；窄屏棋盘取 `min(w-24, h-280)` 双约束。
- **官方依据/自查**：`GamePage.ets` 文件头与 `onAreaChange`；自查断点常量与侧栏宽度函数一致。

---

## 8. 代码可维护性

### P48 · 规则实例可变状态污染
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/core/rules/go/GoRules.ets:347-417`（已纯函数化）、`entry/src/main/ets/core/rules/gomoku/GomokuRules.ets:54,172`
- **错误表现**：同一规则单例被多局/复盘/联机共享时，上一局配置或计分结果污染下一局。
- **根因**：规则对象由 `RuleRegistry` 全局单例复用，任何写在 `this` 上的对局态都是隐式全局状态。
- **正确做法**：规则实例只保留只读元数据（`gameType`/`displayName` 等）与无状态算法；对局参数与结果全部经 `config`/`state`/返回值传递。
- **官方依据/自查**：`HARMONYOS_API_NOTES.md` §7 #3；`pitfalls-regression.mjs`「computeScore 无实例可变字段」「静态字段已删除」。

### P49 · 硬编码常量与设置项/端口脱节
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/view/pages/GamePage.ets:118`（`replaySpeedMs`）、`entry/src/main/ets/data/SettingsStore.ets:48`（默认 1200ms）、`entry/src/main/ets/data/LanTransport.ets:24-27`（`DISCOVERY_PORT`/`LAN_TCP_PORT`）、`entry/src/main/ets/viewmodel/GameSessionVM.ets:89`
- **错误表现**：改了设置里的复盘速度仍按 1200ms 播放；UDP/TCP 端口在不同文件各写一份导致开房与加入端口不一致。
- **正确做法**：复盘间隔读 `SettingsStore.getInstance().get().replaySpeedMs`（200~5000ms 由 `merge()` 钳制）；端口集中导出 `DISCOVERY_PORT=45678`、`LAN_TCP_PORT=45679`，VM 引用 `LAN_TCP_PORT`。
- **官方依据/自查**：`fixes-regression.mjs`「无硬编码 1200」；`pitfalls-regression.mjs`「端口集中定义」。

### P50 · 孤立工具类未接入主链路
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/core/record/MoveRecorder.ets`、`UndoManager.ets`、`entry/src/main/ets/core/replay/ReplayEngine.ets`、`entry/src/main/ets/viewmodel/GameSessionVM.ets:51-54,271-274,380-383`
- **错误表现**：工具类单测全绿但实际业务仍走 VM 内部重复实现，修 bug 只修一边。
- **根因**：重构阶段新增纯逻辑类但未替换 VM 原有内联逻辑。
- **正确做法**：VM 通过 `bindRecords(this.moves)` / `bindUndoStack(this.moves)` / `new ReplayEngine(snapshot)` 委托三个工具类，公开 `@Observed` 字段保持兼容。
- **官方依据/自查**：`HARMONYOS_API_NOTES.md` §7 #2；`fixes-regression.mjs`「VM 委托」。

### P51 · 记谱与结果元数据缺失
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/data/ArchiveService.ets:64-90`（`capture`）、`entry/src/main/ets/core/model/GameRecord.ets:20-35`（`GameRecord.result`/`snapshot`）
- **错误表现**：历史棋谱终局结果 `winner=-1`、`reason=''`，无法按胜方统计；手动认输 reason 误标将杀。
- **根因**：`capture()` 原先只写 `detail = vm.resultText`，未调用规则引擎 `getResult(vm.state)`；`snapshot` 字段暂为空串（当前统一走逐手重放恢复）。
- **正确做法**：终局时调用 `RuleRegistry.get(vm.config.gameType).getResult(vm.state)` 补齐 `winner`/`reason`/`detail`；若 `vm.resultText` 含「认输」则还原 `reason='resign'`。
- **官方依据/自查**：`pitfalls-regression.mjs`「ArchiveService.capture 调用 Rules.getResult」。（本轮已修复）

### P52 · UI 对比度与死代码
- **风险等级**：低
- **典型位置**：`entry/src/main/ets/view/pages/SettingsPage.ets:54-55`（「恢复默认设置」按钮）、`entry/src/main/ets/core/net/LanMatch.ets:syncNeeded`（未使用方法）
- **错误表现**：按钮背景色与文字色相同导致文案不可见；未使用方法增加阅读噪声。
- **根因**：复制按钮样式时只改了 `backgroundColor` 未改 `fontColor`；重构后残留旧辅助方法。
- **正确做法**：`fontColor('#FFFFFF')` 与 `danger` 背景形成对比；定期清理未引用的私有辅助方法。
- **官方依据/自查**：`pitfalls-regression.mjs`「恢复默认按钮文字与背景有对比度」。（本轮已修复按钮对比度）

---

## 9. 扫码与相机权限

### P53 · `ohos.permission.CAMERA` 是 user_grant，只声明不申请必被拒
- **风险等级**：高
- **典型位置**：`entry/src/main/module.json5`（`requestPermissions`）、`entry/src/main/ets/data/QrCodeService.ets`（`requestCameraPermission`）、`entry/src/main/ets/view/pages/LanPage.ets`（`doScanJoin`）
- **错误表现**：`module.json5` 只写 `INTERNET`/`GET_NETWORK_INFO`，或只声明 `CAMERA` 不在运行时申请；真机点「扫码加入」直接拉起失败/黑屏，甚至抛异常导致页面状态卡死。
- **根因**：`CAMERA` 属 `user_grant` 权限，安装时不自动授予，必须 `abilityAccessCtrl.createAtManager().requestPermissionsFromUser(context, ['ohos.permission.CAMERA'])`，并检查 `authResults[0] === 0`（0 已授权，-1 拒绝）。
- **正确做法**：`module.json5` 声明 `reason: "$string:camera_reason"` + `usedScene { abilities: ["EntryAbility"], when: "inuse" }`，`string.json` 提供中文说明；拒绝时 toast「需要相机权限才能扫码加入」并直接返回，不崩溃；权限申请放在 `try/catch`，异常按拒绝处理。
- **官方依据/自查**：`scan-join-regression.mjs`「module.json5 声明 CAMERA」「string.json 存在 camera_reason」「QrCodeService 封装 ScanKit」。

### P54 · 扫码与权限 API 需要 UIAbility 上下文
- **风险等级**：中
- **典型位置**：`LanPage.doScanJoin`（`this.getUIContext().getHostContext()`）、`QrCodeService.scanQrCode(context: common.Context)`
- **错误表现**：传 `getContext(this)` 拿到的页面级或空上下文，或组件已销毁再调用，`startScanForResult` 报参数错误。
- **正确做法**：统一用 `this.getUIContext().getHostContext() as common.UIAbilityContext`（与 `Index.ets` 一致），为空直接提示「扫码不可用」；异步返回后检查 `disposed` 标志，页面已销毁不再重启扫描/跳转。
- **官方依据/自查**：`startScanForResult(context: common.Context, options?: ScanOptions)`；`scan-join-regression.mjs`「LanPage 接入扫码加入」。

### P55 · PixelMap 不 release 泄漏；关闭/销毁后异步结果不得回写
- **风险等级**：中
- **典型位置**：`GamePage.ets`（`openInvite`/`closeInvite`/`onInviteDialogChange`/`releaseQr`/`releasePixelMap`）
- **错误表现**：反复打开邀请弹窗内存持续上涨；弹窗关闭后才生成完成，把已释放/过期的 PixelMap 赋给 `@State`，导致后续再打开串台或已销毁组件仍被写入。
- **根因**：`generateBarcode.createBarcode` 返回的 `image.PixelMap` 持有原生像素内存，需显式 `release()`；`getLocalIp()` 与生成均为异步，存在竞态。
- **正确做法**：用递增 `inviteToken` 做会话令牌，生成返回后 `token !== this.inviteToken` 直接 `release` 丢弃；`showInviteDialog` 加 `@Watch`，关闭/返回键/`aboutToDisappear` 统一 `releaseQr()` 并置 `qrCode = null`；`release()` 本身 `try/catch`（Promise reject 吞掉）。
- **官方依据/自查**：`scan-join-regression.mjs`「GamePage 主机侧邀请二维码」（`.release()` / `@Watch` / `inviteToken`）。

### P56 · 二维码内容 ≤512 字符、尺寸 [200,4096]、载荷必须紧凑
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/core/net/JoinTicket.ets`（`JOIN_TICKET_PREFIX`/`JOIN_TICKET_MAX_LENGTH`/`encodeJoinTicket`）、`QrCodeService.generateQrPixelMap`
- **错误表现**：把整个配置对象或带缩进 JSON 塞进二维码，内容超 512 字符直接生成失败；`width/height` 传 100 或 5000 抛错。
- **正确做法**：载荷固定前缀 `WYF1|` + 短字段名紧凑 JSON（`h/p/g/b/n`，实测 <100 字符）；`generateQrPixelMap` 把尺寸钳制到 `[200, 4096]`（默认 420px）；`parseJoinTicket` 先校验长度上限再解析；昵称截断 ≤24。
- **官方依据/自查**：`scan-join-regression.mjs`「五种棋种 × 不同棋盘尺寸 encode -> parse 无损往返」「超长昵称截断」。

### P57 · 扫到码也连不通：冷启动未开房 / 跨 Wi-Fi / 旧邀请码
- **风险等级**：中
- **典型位置**：`LanPage.doScanJoin`（失败提示 + 回退）、`GameSessionVM.joinRemote`
- **错误表现**：主机还没点「创建房间」就展示了旧截图码；或两台设备不在同一 Wi-Fi / 主机切后台，客机 TCP connect 超时，页面误报「二维码无效」或一直转圈。
- **正确做法**：区分提示——解析失败提示「二维码无效，请确认是万弈坊房间码」；连接失败提示「加入失败，请确认与主机在同一 Wi-Fi 且主机已开房」并 `vm.closeRemote()`；扫码失败后 `finally` 中若仍在本页（`!navigated && !disposed`）恢复雷达与 UDP 房间列表扫描，玩家可回退到大厅卡片加入；`joinRemote` 失败不抛异常，沿用其 `remoteNotices` 与 `remoteConnected` 判定。
- **官方依据/自查**：`scan-join-regression.mjs`「LanPage 接入扫码加入」（停止/恢复扫描、失败提示、防重复点击）。

### P58 · 生成失败要降级、扫码不能阻塞主线程
- **风险等级**：低
- **典型位置**：`QrCodeService.generateQrPixelMap`、`GamePage.InviteDialog`
- **错误表现**：设备不支持 `ScanKit` 某些 syscap 或生成接口异常时弹窗永久空白/白屏；在主线程同步等待大图生成造成卡顿。
- **正确做法**：`QrCodeService` 全部方法 `try/catch + hilog` 并返回 `null/false`；`qrCode === null` 且非加载中时显示降级文案「二维码生成失败，请让好友在大厅房间列表选择本房间加入」；生成/获取 IP 均 `await` 异步调用，加载态用 `LoadingProgress`，UI 不阻塞。
- **官方依据/自查**：`scan-join-regression.mjs`「QrCodeService 封装 ScanKit：startScanForResult / createBarcode 均在 try/catch 内」；编译 WARN 中 `scanBarcode` 的 syscap 提示属预期，已在 UI 与返回值层面降级。
- **备注**：系统默认扫码 UI（`startScanForResult`）官方说明已预授予相机权限，但本应用仍显式声明并运行时申请 `CAMERA`，以便后续相机能力扩展与权限透明。

---

## 10. 本机战绩与反馈

### P59 · relationalStore SQL 拼接注入与库版本/表结构漂移
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/data/StatsRepo.ets`（`SQL_UPSERT_MATCH`、`SQL_DELETE_ONE`、`SQL_SET_META`、`SQL_CREATE_MATCH`）
- **错误表现**：删除/查询条件直接拼字符串时，`id` 含引号或特殊字符会导致 SQL 报错甚至注入；升级后给旧库加列/加索引未执行 `CREATE ... IF NOT EXISTS` 造成 "no such column/table"。
- **根因**：`RdbStore.executeSql` / `querySql` 支持 `?` 占位 + `bindArgs`；`StoreConfig` 没有声明式 schema，`getRdbStore` 只负责打开/创建文件，建表建索引必须自己执行且要幂等。
- **正确做法**：全部 SQL 用常量 + `?` 占位与 `Array<relationalStore.ValueType>` 实参（`executeSql(SQL, args)` / `querySql(SQL, args)`），禁止模板拼接外部输入；建表与索引一律 `CREATE TABLE/INDEX IF NOT EXISTS`，每轮启动重复执行无副作用；需要新增列时先查 `PRAGMA table_info` 再 `ALTER TABLE`（本轮无列变更，仅新建）。
- **官方依据/自查**：`local-exp-regression.mjs`「StatsRepo：…参数化 SQL」「WHERE id = ?」「VALUES (?, ?, ?, ?, ?, ?, ?, ?)」。

### P60 · `getRdbStore` 需要上下文、同库不可重复/并发打开、失败不能抛
- **风险等级**：高
- **典型位置**：`StatsRepo.init(context)`、`openAndPrepare`、`ensureStore`
- **错误表现**：`getRdbStore` 拿不到 Context 报 401；页面每次刷新都重新 `getRdbStore` 造成重复打开/资源泄漏；数据库损坏（14800011）时异常冒泡把首页/存档主链路一起带崩。
- **根因**：`getRdbStore(context, config)` 为异步打开，同进程同库名应只打开一次并复用 `RdbStore`；Index 的 `aboutToAppear` 是异步的，首页可能早于 init 发起查询。
- **正确做法**：`Index` 启动在 `ArchiveService.init(ctx)` 之后调用 `StatsRepo.getInstance().init(ctx)`；单例用 `openPromise` 去重（并发调用共享同一个打开 Promise），`init` 幂等；`ensureStore()` 若尚未 init 或打开失败返回 `null`；所有方法 `try/catch + hilog`，失败返回 `[] / null / void`，由调用方回退旧统计逻辑。
- **官方依据/自查**：`local-exp-regression.mjs`「HomePage … 保留存档索引回退 / 异步守卫」「StatsRepo 方法清单」。

### P61 · 首次回填与异步守卫：重复回填、坏档中断、页面销毁后回写
- **风险等级**：中
- **典型位置**：`StatsRepo.backfillIfNeeded`、`StatsRepo.listAll`（`ResultSet`）、`HomePage.refreshStats` / `loadStats`
- **错误表现**：每次启动都把 `index.json` 历史重新插入（用户清空战绩后"复活"）；单条坏档让整轮回填中断；首页/战绩面板异步返回时页面已销毁导致状态回写异常或旧请求覆盖新请求。
- **根因**：RDB 回填没有一次性标记；`ResultSet` 未 `close()` 泄漏；异步回调与页面生命周期/多次刷新之间没有令牌。
- **正确做法**：用 `stats_meta(k='backfilled')` 标记仅回填一次（`clearAll` 不清标记）；回填逐条 `try/catch` 跳过坏档、先校验再 `INSERT OR REPLACE`（按 id 去重），失败不影响 DB 使用；`ResultSet` 在 `finally` 中 `close()`；读取时用 `isGameTypeValue/isGameStatusValue` 校验坏行跳过，status 整数码由 `STATUS_CODES` 双向映射；页面侧 `disposed` 标志 + 递增令牌（`statToken` / `sheetToken`）在 `await` 返回后比对，过期即丢弃。
- **官方依据/自查**：`local-exp-regression.mjs`「非法输入容错」「HomePage：…异步守卫」。

### P62 · `ohos.permission.VIBRATE` 是 system_grant 权限，漏声明必被拒
- **风险等级**：中
- **典型位置**：`entry/src/main/module.json5`（`requestPermissions` 新增 `VIBRATE`）、`FeedbackService.vibrateOnce`
- **错误表现**：`vibrator.startVibration` 抛 201（权限被拒）或设备无振动马达时返回错误，未捕获导致扫码流程异常；误给 system_grant 权限写 `reason`/`usedScene` 触发配置校验问题。
- **根因**：`ohos.permission.VIBRATE` 属 `system_grant`，安装即授予，只需在 `requestPermissions` 中声明 `{ "name": "ohos.permission.VIBRATE" }`，无需运行时申请与 `reason`。
- **正确做法**：模块 `requestPermissions` 增加 `VIBRATE`（放在 `GET_NETWORK_INFO` 之后，不写 `reason`）；代码侧 `startVibration(effect, attribute).then(成功, 失败回调)` + 外层 `try/catch`，失败只用 `warnOnce` 记一次 hilog；振动前检查设置 `vibrationEnabled`；失败（45+55ms 双震）定时器保存句柄，`release()` 时清理。
- **官方依据/自查**：`local-exp-regression.mjs`「module.json5 声明 VIBRATE（system_grant，无需 reason）」「FeedbackService：vibrator」。

### P63 · SoundPool / AVPlayer 生命周期、静音策略与 rawfile 资源释放
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/data/FeedbackService.ets`（`createPool` / `loadSound` / `doLoad` / `playAsync` / `release`）、`LanPage.aboutToDisappear`
- **错误表现**：每次播放都 `createSoundPool`/`load` 导致句柄与内存持续增长、声音延迟；`getRawFdSync` 后不 `closeRawFdSync` 泄漏 HAP fd；强行设置音量/绕过系统静音引起用户反感；页面销毁后池未释放造成泄漏。
- **根因**：SoundPool 适合短音效且应复用：`media.createSoundPool(maxStreams, audioRendererInfo)` 的 `AudioRendererInfo { usage, rendererFlags }` 决定音频流类型；`load(fd, offset, length)` 需从 `resourceManager.getRawFdSync` 取偏移/长度；`STREAM_USAGE_MUSIC` 走混音模式（不打断其他音频，遵循媒体音量与系统静音/勿扰）。
- **正确做法**：单例懒创建池（`poolPromise` 去重）、`loadedIds` 缓存 soundID、`loadingIds` 去重并发加载；`load` 完成后 `finally` 中 `closeRawFdSync(path)`；`play` 只用 `{ loop: 0 }`，不设 `leftVolume/rightVolume`、不调用音量设置；`release()` 释放池并清空缓存，用 `generation` 代数防止 release 期间完成创建的池回写（发现过期立即 release）；页面 `aboutToDisappear` 调用 `FeedbackService.getInstance().release()`；播放前检查设置 `soundEnabled`；失败 `warnOnce` 静默降级。
- **官方依据/自查**：`local-exp-regression.mjs`「FeedbackService：…STREAM_USAGE_MUSIC / closeRawFdSync / release / 不强行设置音量 / warnOnce」「rawfile/feedback 两个 WAV 存在、<20KB 且为 16-bit PCM / 44100Hz / 单声道」；HAP 解压含 `resources/rawfile/feedback/scan_ok.wav`、`scan_err.wav`。

### P64 · `requestPermissionOnSetting` 的前置条件与系统扫码「用户取消」区分
- **风险等级**：中
- **典型位置**：`QrCodeService.openCameraPermissionSetting`、`QrCodeService.scanQrCode`、`LanPage.showPermissionGuide` / `guideToSettingAndResume`
- **错误表现**：权限尚未拒绝就调用设置弹窗抛 12100011/12100012；直接把「用户取消扫码」当失败处理，取消时也震动/报错/弹 toast；从设置回来后未重新检查授权就继续扫码。
- **根因**：`AtManager.requestPermissionOnSetting(context, permissionList)` 仅支持已被用户拒绝且属于同一权限组的 `user_grant` 权限，需 UIAbility 上下文；`scanBarcode.startScanForResult` 用户取消时 reject 错误码 `1000500002`（其他失败为 `1000500001` 等）。
- **正确做法**：`checkCameraPermission` 用 `bundleManager.getBundleInfoForSelfSync(GET_BUNDLE_INFO_WITH_APPLICATION).appInfo.accessTokenId` + `checkAccessTokenSync`；(user 拒绝后)「去设置」→ `await openCameraPermissionSetting(context)`（内部 `try/catch` + 返回后复检授权）→ 已授权重新 `await this.doScanJoin()` 走完整流程（守卫、复检、扫码、加入），仍失败 toast 提示「设置 → 应用 → 万弈坊 → 权限」手动开启；`scanQrCode(context, out?)` 保持 `Promise<string | null>` 兼容，`out.code` 区分 `OK / CANCELLED / FAILED`，取消直接静默 `return`（不震动、不响、不 toast）。
- **官方依据/自查**：`local-exp-regression.mjs`「QrCodeService：…」「LanPage：权限被拒…」「LanPage 接入反馈：…用户取消静默」。

### P65 · 战绩统计口径：winner/status 语义、INTEGER status 映射、平均值与入参不可变
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/core/stats/StatsCalculator.ets`、`StatsRepo.STATUS_CODES` / `statusToCode` / `codeToStatus`、`matchStatFromRecord`
- **错误表现**：把 `winner=-1` 当后手胜或漏算和棋；把进行中对局计入胜负；空集平均值出现 `NaN`；`summarizeStats` 排序时直接 `list.sort()` 改写入参影响调用方；`GameStatus` 是字符串枚举却往 `status INTEGER` 列塞字符串（依赖 SQLite 弱类型），换读取方式（`getLong`）就错乱。
- **根因**：`GameResult.winner` 约定 `0=先手胜、1=后手胜、-1=和棋/未知`（`winStatusOf` 棋种化）；`GameStatus` 为字符串枚举，而约定表列 `status INTEGER`；统计聚合应保持纯函数（无 I/O、无时间依赖、不改入参）。
- **正确做法**：`winner===0` 记 firstWins、`===1` 记 secondWins、其余且已结束（`status !== PLAYING`）记 draws，进行中只计入 total/playing；`byGameType` 固定按 `GameType` 枚举顺序输出 5 项；平均值只按已结束对局 `Math.round`，`finished===0` 返回 0；`recent` 先 `slice()` 再按 `endedAt` 倒序取前 5；对 null/缺字段/未知枚举/NaN 过滤跳过不抛；DB 层 `status` 存 `STATUS_CODES` 整数码并读回映射为 `GameStatus`；`endedAt` 取 `record.updatedAt`（终局落盘时刻），`durationMs` 取 `totalElapsedMs`、`moveCount` 取 `moves.length`、`mode` 取 `vm.isRemote() ? 'remote' : 'local'`（旧档回填默认 `local`）。
- **官方依据/自查**：`local-exp-regression.mjs`「战绩纯逻辑」6 项 + 「记录派生」2 项；`core/stats/StatsCalculator.ets` 不引 `@kit/@ohos` 由「StatsCalculator 纯逻辑」断言。

---

## 11. Canvas 棋局动效

### P66 · 动效自建多 timer / 销毁后仍回调绘制
- **风险等级**：高
- **典型位置**：`entry/src/main/ets/view/board/BoardView.ets`（`ensureLoop` / `tickAnim` / `aboutToDisappear`）
- **错误表现**：连点/连续吃子出现多个 16ms 链叠加，页面销毁后仍 `drawAll()`，耗电或崩溃。
- **根因**：`tickAnim` 用 `setTimeout` 自调度；若动效再起一条独立定时器链，或多处重复启动，旧链不会自动停止。
- **正确做法**：落子回弹、棋局动效、合法点呼吸、将军光环共用同一 `ensureLoop`/`tickAnim` 单链；`tickAnim` 以 `animating || fxRunning || pulsing` 决定是否续排，并选择 16ms/40ms 间隔；`aboutToDisappear` 置 `destroyed=true`、`clearTimeout`、`loopRunning=false`、`activeEffect=null`。
- **官方依据/自查**：`anim-regression.mjs`「BoardView 接入 buildBoardEffect：动效清理 + 单帧循环」；自查全文件仅一个 `setTimeout` 自调度点。

### P67 · 撤销 / 新局 / 复盘 / 载入记录后动效残留或误触发
- **风险等级**：高
- **典型位置**：`BoardView.syncEffect`（`prevMovesLen` / `prevGameKey` / `replayActive` / 快照）
- **错误表现**：撤销后画面仍有消散中的 ghost；新开一局时首帧误播上一局胜线；进入复盘或拖动复盘游标反复播放胜利动画；载入历史棋谱时凭空动画。
- **根因**：动效触发只检查 `moves` 增量不够，未覆盖 `moves` 减少/跳变、棋种或棋盘配置变化、复盘游标切换与首帧载入。
- **正确做法**：首次绘制 `prevMovesLen=-1` 只落快照不触发；仅当 `moves.length===prevMovesLen+1`、非复盘、显示局面即当前局面时调用 `buildBoardEffect`；`moves` 减少/跳变、棋种/配置 key 变化、进入复盘、销毁时立即 `activeEffect=null`；复盘期间不生成。
- **官方依据/自查**：`anim-regression.mjs`「BoardView 接入 buildBoardEffect：动效清理 + 单帧循环」；手工：落子→撤销→重做→新局→进入复盘。

### P68 · 绘制过程中修改 VM / `@Watch` 重入导致重复触发或死循环
- **风险等级**：高
- **典型位置**：`BoardView.drawAll` / `syncEffect` / `ensureLoop`
- **错误表现**：动效不断从头开始、CPU 占满、日志刷屏。
- **根因**：`drawAll` 由 `@Watch('onVmChanged')` 与 `tickAnim` 共同调用；若在绘制中写 VM 字段会触发 `@Watch` 立即重入；若触发后未先更新快照就启动循环，`tick → drawAll` 重入会再次看到 `moves=prev+1` 并重复触发。
- **正确做法**：`syncEffect` 只读取 `vm.moves/state/replayActive/config`，绝不写 VM；生成动效后先 `snapshotLive(prevBoard/prevStatus/prevMovesLen/prevGameKey)` 再 `ensureLoop()`；`ensureLoop` 以 `loopRunning` 防重入。
- **官方依据/自查**：`anim-regression.mjs`「BoardView 接入 buildBoardEffect」断言 `activeEffect` 清理与只读调用；`PITFALLS` P19。

### P69 · 特效与真实棋子重影 / 坐标未走 world 变换 / 被吃棋子画成当前子
- **风险等级**：中
- **典型位置**：`BoardView.drawStones`、`drawXiangqiPieces`、`drawChessPieces`、`drawCheckersBoard`、`drawEffect*`
- **错误表现**：移动棋子飞行时终点已有静止棋子、五子棋胜线消散时原棋子仍显示；缩放后动效偏离棋盘；被吃子 ghost 用错颜色。
- **根因**：`state.board` 已是终局/新状态；特效层与绘制层若同时画同一节点即重影；屏幕坐标直接绘制会在视口变换下错位；diff 只能给出节点，颜色需从上一局面取。
- **正确做法**：`drawStones` 跳过 `winLine` 节点（`isWinStoneHidden`），移动类棋种在飞行时长内跳过 `moveTo`（`isFlightTargetHidden`），由特效层用 `drawStoneAt/drawXiangqiPieceAt/drawChessPieceAt/drawCheckerPieceAt` 重绘；所有坐标走 `nodeToWorld(node)` 并位于 `translate→scale→translate` 的 world 变换内；`CapturedPiece.piece` 取 `prevBoard[node]`，不要从 `nextBoard` 读。
- **官方依据/自查**：`anim-regression.mjs` 捕获编码（五子棋 1/2、象棋/国象 side*16+type、跳棋 side*16+1）与静态断言 `isWinStoneHidden/isFlightTargetHidden`。

### P70 · 吃子判定漏掉「目标格被覆盖」/ 误判起点与易位车
- **风险等级**：中
- **典型位置**：`entry/src/main/ets/core/anim/MoveEffects.ets`（`buildBoardEffect`）
- **错误表现**：象棋/国象吃子不播 ghost；跳棋/国象易位把起点或车起点当成被吃子；围棋提子多/少子；五子棋胜线顺序错乱或漏掉长连。
- **根因**：移动类吃子目标格在 `nextBoard` 中是被移动棋子覆盖（不是空），只按「next 为空」diff 找不到；起点在 `nextBoard` 必为空必须排除；国象易位 `path=[h,f]` 中车起点在 `next` 也为空需排除；五子棋胜线要以落点为基点双向收集且长度 ≥5（含长连），顺序按一端到另一端。
- **正确做法**：优先采用 `move.captured`（prev 有子、非起点，目标格被覆盖也算）；diff 兜底取 prev 有子且 next 为空、排除起点与 path 节点；目标格单独兜底（prev 有子且 next 与 prev 不同）；五子棋沿 `(1,0)(0,1)(1,1)(1,-1)` 取最长同色连续线，`winner 0/1` 映射 `winSide`；数组长度不一致/越界/ null 入参一律安全空结果。
- **官方依据/自查**：`anim-regression.mjs`「象棋/国象吃子」「国象易位」「跳棋」「五子棋胜线」；真实规则 `applyMove` 生成前后局面对照。

### P71 · 每帧大数组/随机数抖动/过度粒子拖慢帧率
- **风险等级**：低
- **典型位置**：`BoardView.drawEffectWin` / `drawEffectGhosts` / `drawSparkleParticles` / `hash01`
- **错误表现**：动效期间掉帧、粒子闪烁乱跳、内存分配抖动。
- **根因**：每帧 `Math.random()` 会让粒子角度每帧变化；每帧创建大数组或大量渐变对象开销高；帧间隔依赖固定帧数而非时间会在掉帧时变慢。
- **正确做法**：用 `Date.now()` 计算进度（时间驱动而非帧计数）；粒子为纯几何小圆点（每颗 ≤6），角度/速度用节点种子与 `sin` 哈希确定性生成；只对胜线/被吃节点创建少量渐变；不建大数组、不复制 board。
- **官方依据/自查**：`anim-regression.mjs`「动效时间常量存在且区间合理」「粒子为纯几何小点」；真机观察 16ms 帧率。

---

## 12. 本地 AI 与搜索

### P72 · 伪合法走法未过 isLegal 直接搜索/返回（象棋/国象送将、围棋自杀与劫）
- **风险等级**：高
- **典型位置**：`core/ai/AiEngine.ets`（computeLegal / isLegal 兜底）、`core/ai/NegamaxSearch.ets`（legalMoves / quiescence）、`core/ai/GoAi.ets`
- **错误表现**：AI 走出送将/送帅着法、`applyMove` 抛「非法走法」异常、围棋走自杀点或打劫禁着点、候选非法导致对局卡死。
- **根因**：`generateAllMoves` 在象棋/国象返回伪合法走法（只按棋子走法生成，未过滤走后自将），围棋的打劫/自杀只有 `isLegal` 才判定；仅凭伪合法列表选点或直接 `applyMove` 会抛错。
- **正确做法**：`listLegalMoves` 与各搜索节点统一「`generateAllMoves` → 逐着 `rules.isLegal`」过滤；`AiEngine` 返回前再 `isLegal(state, move)` 复核，失败或异常回退合法列表首项；围棋候选只从合法表内挑选，2 层浅搜索的对手应对也先 `isLegal`；规则层接口不改。
- **官方依据/自查**：`ai-regression.mjs`「listLegalMoves 过滤象棋/国象伪合法」「9 路不自杀」「可提 atari 子」「初始局面四档合法」；`pitfalls-regression` 既有 `isLegal` 契约用例。

### P73 · 搜索无时间/节点预算检查，或超时后丢弃已完成深度导致返回劣着/超时
- **风险等级**：高
- **典型位置**：`core/ai/NegamaxSearch.ets`、`core/ai/GomokuAi.ets`（GomokuSearch）、`core/ai/GoAi.ets`、`core/ai/AiEngine.ets`
- **错误表现**：19 路围棋/象棋开局思考数秒甚至卡死；UI 线程明显掉帧；预算很小（测试 60~120ms）时返回 null 或随手落子。
- **根因**：只在根节点检查时间；递归内部无中断标志；超时把当前未完成迭代的部分结果当最佳；合法走法生成耗时未计入预算；未设节点上限。
- **正确做法**：递归节点入口递增计数并检查 `nodeLimit`，每 64 节点（五子棋 32）检查 `Date.now() >= deadline`，超时置 `aborted` 逐层返回；根节点迭代加深丢弃未完成迭代、保留上一完整深度最佳着法，并以初始排序首着兜底；`AiEngine` 先扣掉生成合法走法的耗时再传剩余预算；`aiProfileOf` 给每档 180/450/1100/2600ms 预算与 3 万~8 万节点上限。
- **官方依据/自查**：`ai-regression.mjs`「初始局面四档…预算内」「19 路空盘 NORMAL/HARD…预算内」「跳棋 EASY 自对弈 16 手预算内」；手工测 `elapsedMs <= timeBudgetMs + 250`。

### P74 · AI 修改入参 state / 搜索使用静态可变字段 / ArkTS 严格模式写法违规
- **风险等级**：中
- **典型位置**：`core/ai/*.ets`（尤其 `GomokuSearch`、`GoAnalyzer`、`CheckersEvaluator`）
- **错误表现**：调用 AI 后原局面被改动、连续两局/连续两次调用结果串味、并发或回放时状态错乱；ArkTS 编译失败（any/unknown/无类型字面量/import 非置顶）。
- **根因**：直接改动 `state.board` 或复用模块级静态缓存数组；把节点计数/截止时间做成静态字段；ArkTS 严格模式禁用 `any/unknown`、`Object.assign`、双断言与裸对象字面量。
- **正确做法**：AI 只读 `state`，模拟走子一律 `rules.applyMove` 返回新状态或 `board.slice()`；搜索计数/截止时间放每次调用新建的类实例（`NegamaxSearch` / `GomokuSearch`）或局部变量；对象字面量全部写显式接口类型；`core/ai` 只 import core 内部相对路径（不引系统 Kit 与 data/view/viewmodel）；注释也不出现禁用英文词。
- **官方依据/自查**：`ai-regression.mjs`「入参 state 未被修改」「core/ai 下 8 个文件：无系统 Kit…」「AiEngine 分派五棋种入口…」；`pitfalls-regression.mjs` 全工程静态扫描（52 文件）。

### P75 · 五子棋禁手与围棋 pass/提子逻辑遗漏
- **风险等级**：中
- **典型位置**：`core/ai/GomokuAi.ets`（isForbiddenOverline / decideGomokuMove）、`core/ai/GoAi.ets`（pass 判断 / 提子评分）
- **错误表现**：禁手开启时黑棋 AI 走成长连直接判负；有立即成五却因禁手规则误判；围棋明明可提 atari 子却 pass/走别处；围棋 pass 形状与规则不匹配导致 `isLegal` 失败。
- **根因**：禁手只写在 `GomokuRules.applyMove`（黑棋 runLen>=6 判白胜），AI 若只按「>=5 即胜」评分会主动走长连；围棋 pass 需 `flags` 含 `MoveFlag.PASS` 且 `to=-1`；`GoRules` 两 pass 才终局，`consecutivePasses>=1` 才可考虑 pass，但必须先扫描可提子/己方气<=2 弱棋排除紧急点。
- **正确做法**：五子棋候选阶段过滤 `stone===黑 && forbiddenEnabled && run>=6` 落点，立即成五判定同样避开长连；围棋 pass 走法直接取规则生成列表中的 pass（形状 `{from:-1,to:-1,flags:MoveFlag.PASS}`，与 `GameSessionVM.passTurn` 一致）；提子（`capturedBy*` 差值）给最高分 3000+；填眼（四邻皆己）、自紧气（气<=1）大幅扣分。
- **官方依据/自查**：`ai-regression.mjs`「禁手开启：黑棋不走导致长连判负的点；关闭时该点直接成五获胜」「9 路可提掉只剩 1 气的白子」「9 路打吃时不 pass」「9 路无紧急点且上一手对方 pass 时选择 pass 终局」。

### P76 · AI 测试随机性/耗时导致 flaky，或大预算档位拖慢全套测试
- **风险等级**：中
- **典型位置**：`.workbuddy/tests/ai-regression.mjs`、`core/ai/AiTypes.ets`（createRng / blunderRate）
- **错误表现**：同一测试多次运行偶发失败（EASY 随机失误没吃子/没挡四）；测试套件耗时数十秒；不同机器上超时断言不稳定。
- **根因**：EASY/NORMAL 默认 `blunderRate` 会随机选次优着法；M3 默认预算 450/1100/2600ms 直接跑 MASTER 会让单测变慢；真实时钟下迭代加深完成深度受机器性能影响。
- **正确做法**：测试用 `options` 覆盖小预算（40~150ms）、`blunderRate: 0`、固定 `randomSeed`；战术断言只在「与搜索深度无关的稳健点」上做（五子棋必杀/必挡/活三、单步吃白送大子、围棋单点提 atari）；EASY 的必成五/必挡不受 blunder 影响；耗时断言留预算 + 250ms 容差；整套 AI 用例目标 2~3 秒。
- **官方依据/自查**：`ai-regression.mjs` 连续运行 3 次均 42/42 通过（约 2.7s）；`createRng` 同种子同序列、「EASY blunderRate 下仍合法且必成五不失误」。

---

## 13. 人机对决与 TaskPool 调度

### P77 · `@Concurrent` 任务函数引用闭包/`this`/同模块非导入变量导致编译失败或子线程报错
- **风险等级**：高
- **典型位置**：`data/AiRunner.ets`（`aiSearchTask`）
- **错误表现**：编译报「并发函数内不能使用闭包/this/外部变量」；或真机子线程执行时找不到同文件顶层辅助函数（`isKnownGameType` 等）。
- **根因**：TaskPool 并发函数在子线程模块上下文中执行，只能使用入参、局部变量与 `import` 进来的函数/常量；直接读模块级辅助函数、`this`、VM 字段或闭包变量都不合法。
- **正确做法**：`aiSearchTask` 只收一个 JSON 字符串、只返回 JSON 字符串；判断逻辑（棋种字符串、字段类型）全部内联成局部表达式，只调用 `import` 的 `chooseAiMove/parseAiDifficulty`；`try/catch` 包住全流程，异常返回 `{"move":null,"score":0,"depth":0,"nodes":0,"elapsedMs":0}`；主线程侧用 `new taskpool.Task(aiSearchTask, payloadJson)` + `taskpool.execute(task)`，不把 `@Observed` 代理直接跨线程传，先 `JSON.parse(JSON.stringify(state))` + `JSON.stringify` 成纯字符串。
- **官方依据/自查**：`ai-mode-regression.mjs`「AiRunner：@kit.ArkTS taskpool + @Concurrent 导出任务 + try/catch + JSON 断言与字段校验」（任务体内无 `this.`、含 try/catch 与 JSON 断言）；hvigor `CompileArkTS` 通过。

### P78 · 异步 AI 结果过期回写：撤销/新局/认输/复盘后旧的思考结果又落了一子
- **风险等级**：高
- **典型位置**：`viewmodel/GameSessionVM.ets`（`aiToken` / `scheduleAiMoveIfNeeded` / `onAiSearchDone` / `cancelAiPending`）
- **错误表现**：用户点撤销或开新局后，几百毫秒前发出的 AI 结果回来把子落在新局/复盘盘面上，或把 `aiThinking` 误清导致后续卡死。
- **根因**：`taskpool` 计算无法真正中断；若回主线程只判断 `aiThinking`，会被新一轮思考的 `true` 骗过；若任何取消路径不递增令牌，旧结果会被当作当前决策。
- **正确做法**：每次 `scheduleAiMoveIfNeeded` 取 `token = ++aiToken`；`cancelAiPending()` 统一 `aiToken++` + `aiThinking=false` + 清延迟与看门狗定时器，在撤销/新局/认输/进复盘/读档/离页/关联机/重新调度处调用；回包先比 `token !== aiToken` → 直接 return（不碰任何状态），令牌一致时才复核 `aiEnabled / !isRemote / !replayActive / state.status===PLAYING / sideToMove===aiSide`，不满足仅置 `aiThinking=false`。
- **官方依据/自查**：`ai-mode-regression.mjs`「调度链」「生命周期」断言；手工：思考中连点撤销/新局/复盘/认输，盘面无额外落子。

### P79 · 定时器/看门狗未清理，或任务池异常导致永久「AI 思考中」
- **风险等级**：高
- **典型位置**：`viewmodel/GameSessionVM.ets`（`aiDelayTimer` / `aiWatchdog` / `onAiWatchdog`）、`view/pages/GamePage.ets`（`aboutToDisappear`）
- **错误表现**：离开对局页后定时器仍在跑并回写 VM；页面上「AI 思考中…」永不消失、棋盘永远不能操作。
- **根因**：拟人延迟与看门狗均为 `setTimeout`；`taskpool` 可能因任务池 busy/异常永不返回；页面销毁只停 UI 定时器（`CheckPill`/自动播放）而忘了 VM 内定时器。
- **正确做法**：`scheduleAiMoveIfNeeded` 保存两个句柄（重置前先 `clearTimeout`），`cancelAiPending/clearAiWatchdog/applyAiDecision` 统一清零并置 `-1`；看门狗时长取 `profile.timeBudgetMs + 4500`，到点若令牌未变仍 `aiThinking` 则作废旧令牌并同步 `chooseAiMove(..., { timeBudgetMs: 60, maxDepth: 1, blunderRate: 0.5 })` 走同一 `applyAiDecision` 兜底；`GamePage.aboutToDisappear` 先 `vm.cancelAiPending()` 再 `closeRemote()`。不要在 UI 层新增会泄漏的呼吸动画定时器。
- **官方依据/自查**：`ai-mode-regression.mjs`「startAiGame / restartGame / cancelAiPending / scheduleAiMoveIfNeeded 齐全」「调度链」；`anim-regression.mjs` 清理类断言仍通过。

### P80 · AI 回合/思考中未守卫人工输入，或 AI 走子另写一套状态推进
- **风险等级**：高
- **典型位置**：`viewmodel/GameSessionVM.ets`（`onTapNode` / `passTurn` / `resign` / `commitMove` / `applyAiDecision`）
- **错误表现**：AI 思考中人类还能落子造成两子连走/回合错乱；AI 落子不进走法记录或撤销栈、不触发自动保存/终局刷新/战绩；AI 认输把认输算到人类头上。
- **根因**：`onTapNode` 只看 `sideToMove` 没看 `aiThinking`；直接写 `state = applyMove(...)` 绕过 `commitMove`；`resign(this.state.sideToMove)` 在 AI 回合时把认输方当成 AI。
- **正确做法**：`onTapNode` 与 `passTurn` 在 `aiEnabled && (aiThinking || state.sideToMove === aiSide)` 时直接 return；`resign(side)` 开头先 `cancelAiPending()` 再改终局；`applyAiDecision` 校验合法后只调 `commitMove(move)`（复用走法记录/撤销栈/自动保存/战绩/终局），非法/为 null 回退 `listLegalMoves` 首项，无着可走时围棋走 `MoveFlag.PASS`、其它棋种 `resign(aiSide)`；人类 `commitMove` 末尾按需 `scheduleAiMoveIfNeeded()`（AI 自己提交后 `sideToMove` 已变不会重复触发）；对局页认输按 `vm.aiEnabled ? vm.humanSide() : state.sideToMove` 提交。
- **官方依据/自查**：`ai-mode-regression.mjs`「commitMove 后触发调度…」「人工输入守卫…」。

### P81 · 人机撤销配额/重做语义错乱，或 AI 先手首手撤销后死锁
- **风险等级**：中
- **典型位置**：`viewmodel/GameSessionVM.ets`（`undo` / `undoAiRound` / `canRedo`）、`core/record/UndoManager.ets`（`undoNoQuota`）
- **错误表现**：撤销 AI 应手要扣 2 次配额或只退 AI 不退人类，撤销后仍轮到 AI 立刻又走；AI 模式重做让 AI 重算出现歧义；执后手时撤销 AI 首手后棋盘停住无人可走。
- **根因**：`UndoManager.undo()` 每次调用都扣配额；`canRedo` 未排除 AI 模式；AI 先手且人类未落子时撤掉首手后 `sideToMove=aiSide` 但撤销流程约定不自动调度。
- **正确做法**：`undo()` 在 AI 模式转 `undoAiRound()`：先 `cancelAiPending()`，第一手用 `undoManager.undo()` 扣 1 次配额；若撤的是 AI 着法且上一手为人类，再用 `undoManager.undoNoQuota()` 退第二手（不额外扣配额，仍入重做栈保持双栈一致）；`undoUsed` 仍按 `undoLimit - getRemaining()` 计算；`canRedo` 加 `!this.aiEnabled`；撤销末尾仅当 `isAiTurn()`（历史耗尽，AI 先手首手被撤）才重新 `scheduleAiMoveIfNeeded()`，其余情况轮到人类不自动触发。
- **官方依据/自查**：`ai-mode-regression.mjs`「undoNoQuota 撤销一步不扣配额且进入重做栈」「撤销/重做：人机两步行只扣 1 次配额，canRedo 在 AI 模式禁用」；`core-baseline.mjs` UndoManager 既有断言不变。

### P82 · 人机存档/旧档兼容与战绩 mode 漏接
- **风险等级**：中
- **典型位置**：`core/model/GameRecord.ets`（`aiSide?/aiDifficulty?`、`isValidAiSideValue/isValidAiDifficultyValue`、`parseContinueRecord`）、`data/ArchiveService.ets`（`capture/restore/syncStats`）、`viewmodel/GameSessionVM.ets`（`loadFromRecord`）
- **错误表现**：人机局续玩后变成双人同屏（AI 不再走）；旧档无 AI 字段被误当人机或解析抛异常；战绩把联机/人机都记成 `local`；`createDefaultConfig` 之外的脏值（`aiSide=9`）导致换边。
- **根因**：`GameRecord` 原无 AI 字段；若提升 `RECORD_SCHEMA_VERSION` 会破坏旧档解析；`syncStats` 原只有 remote/local 两分支；`restore` 只重放 moves 不恢复 AI 状态。
- **正确做法**：字段保持可选（schema 仍为 1），`parseContinueRecord` 与 `loadFromRecord` 双端校验（`aiSide` 仅 0/1 整数、`aiDifficulty` 仅 0~3 整数，任一非法或缺省即忽略视为本地局）；`capture` 仅 `vm.aiEnabled` 时写 `record.aiSide/aiDifficulty`；`loadFromRecord` 头部先取消 AI 并复位字段，末尾合法时恢复 `aiEnabled/aiSide/aiDifficulty` 并 `scheduleAiMoveIfNeeded()`（历史继续/断点续玩/跨设备接续均经 `restore → loadFromRecord` 自动生效）；`syncStats` 用 `vm.aiEnabled ? 'ai' : (vm.isRemote() ? 'remote' : 'local')` 保留旧断言子串。
- **官方依据/自查**：`ai-mode-regression.mjs`「AI 字段校验」「parseContinueRecord…」「ArchiveService…」；`local-exp-regression.mjs` 原 `mode`/战绩断言仍通过。

---

## 14. 动效时序与终局结算（批次 2）

### P83 · `@Watch` 同步回调下状态赋值顺序污染动效快照（R1/R2）
- **风险等级**：高
- **典型位置**：`viewmodel/GameSessionVM.ets`（`commitMove` / `syncRemoteState`）、`view/board/BoardView.ets`（`syncEffect` / `snapshotLive`）
- **错误表现**：五子棋胜线消散、围棋提子 ghost、象棋/国象吃子 ghost 与联机放置类动效在真机上全部不触发；只有靠 `moveFrom/moveTo/path` 自身字段的滑行/跳跃幸存，观感像「没实现动效」。
- **根因**：`@ObjectLink @Watch` 是同步回调（P19）；`commitMove` 旧实现先 `this.state = after` 再 `recorder.append`（`moves` 的 V1 一层观察不触发 @Watch），回调在 `moves` 未 +1 时跑 `drawAll → syncEffect`，把「落子后局面」存进 `prevBoard/prevStatus`；随后补发 `drawAll` 的 diff 为空、胜线前状态已非 PLAYING。`syncRemoteState` 旧实现先 `state` 后 `lastMoveNode` 同因失效。
- **正确做法**：双重保险——①`commitMove` 先 `stateStack.push(before)` 与 `recorder.append(...)`，再赋 `this.state = after`（并把 `resultText`/`refreshStatusText` 等 @Watch 字段放在 state 之后，避免中途抢跑）；`syncRemoteState` 先 `this.stateStack = [prev]` 与 `this.lastMoveNode = lastTo`，最后 `this.state = state`；②`BoardView.syncEffect` 优先从 `vm.stateStack` 栈顶读取 `prevBoard/prevStatus/prevWinner`，栈不可用时才回退内部缓存快照，且 `drawAll` 末尾仍只落一次内部快照，不写 VM 状态、不产生递归 @Watch。`onGameOver` 补齐 `state.status` 使联机客机终局与本地走同一跃迁链路。
- **官方依据/自查**：`.workbuddy/tests/rules-audit.mjs` B5（R1/R2 PASS）、`.workbuddy/tests/ux-regression.mjs`「commitMove」「syncRemoteState」「syncEffect」；`ai-mode-regression.mjs`/`pitfalls-regression.mjs` 四栈一致性与撤销/存档链路不变。

### P84 · 普通落子只有 260ms 涟漪导致观感「没动效」
- **风险等级**：中
- **典型位置**：`view/board/BoardView.ets`（`effectRelevant` / `computeEffectDuration` / `drawPlaceRipple` / `tickAnim`）
- **错误表现**：五子棋与围棋连续落子时除了小回弹几乎看不到反馈，与 README 声明的「有动效」落差大。
- **根因**：`effectRelevant` 仅含 `win/move/captured`，`kind='place'` 被排除；落子涟漪固定红色 260ms 且无落点光晕，深浅主题与黑白子下对比度不足。
- **正确做法**：`effectRelevant` 纳入 `eff.kind === 'place'`，`computeEffectDuration` 为 place 返回 `ANIM_PLACE_MS`；落子动画延长至 360ms（双层扩散环第二层延迟 90ms + 前 65% 时间内淡出的落点径向光晕），颜色按棋盘主题与执子方区分；复用 `startPlaceAnim → ensureLoop → tickAnim` 单帧循环（`animating || fxRunning || pulsing` 续跑），不新增定时器，连续落子不会叠加 timer 链。
- **官方依据/自查**：`.workbuddy/tests/rules-audit.mjs` B5 R3、`.workbuddy/tests/ux-regression.mjs`「effectRelevant 含 place」。

### P85 · 终局无弹窗/反馈，或弹窗守卫/定时器清理不当
- **风险等级**：高
- **典型位置**：`view/pages/GamePage.ets`（`GameContent.syncResultDialog` / `ResultDialog` / `onBackPressed` / `goHome`）、`data/FeedbackService.ets`（`feedbackResult`）
- **错误表现**：终局只有 12px 状态栏小字变红，用户注意力在棋盘上完全错过；或首次打开历史终局棋谱就弹窗、重开/撤销后重复弹窗、返回键被弹窗卡死、离页后音效回调泄漏。
- **根因**：终局路径分散在 `commitMove/resign/confirmScoring/onGameOver`，逐处弹窗易漏路径且重复；`@Watch` 首次挂载与状态跃迁未区分；遮罩/弹窗未用条件渲染导致空节点拦截触摸；音效 vibrate/play 未复用设置开关与 `release()`。
- **正确做法**：`GameContent` 用 `@ObjectLink @Watch('onVmChanged')` + `lastStatus: GameStatus | null` 守卫，`aboutToAppear` 首次调用只初始化（不弹窗）；仅 `prev === PLAYING && cur !== PLAYING` 时置 `showResultDialog = true` 并调用一次 `FeedbackService.feedbackResult(ctx, outcome)`；`restartGame` 重置状态为 PLAYING 后守卫自动复位，新局/再来一局无需手工清缓存；弹窗与遮罩条件渲染、容器 `hitTestBehavior(HitTestMode.None)`，关闭时零节点不拦截触摸；`showResultDialog` 由 `GamePage` 外层 `@State` 持有，返回键优先关闭结算弹窗，再按原逻辑处理全屏/邀请/退出确认；`goHome` 对非 PLAYING 局直接保存并返回，不弹「退出进行中对局」；终局 WAV 走既有 `SoundPool` + `warnOnce` + `release()` 清理。
- **官方依据/自查**：`.workbuddy/tests/ux-regression.mjs`「showResultDialog 与一次性终局状态跃迁守卫」「返回键拦截顺序」「feedbackResult」「三个 result WAV」；`.workbuddy/tests/local-exp-regression.mjs` 既有扫码反馈链路不变。

---

## 自查命令（在 `E:/rabbish/wanyifang` 下执行）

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
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/ux-regression.mjs
node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/rules-audit.mjs
```
