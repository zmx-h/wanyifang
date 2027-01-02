# 万弈坊 · 规则一致性与体验审计报告（RULES_AUDIT）

- 审计日期：2027-01-02　|　性质：**只读校验 → 批次 1/2 修复后更新**（原审计未修改任何现有代码，仅新增本报告与 `.workbuddy/tests/rules-audit.mjs`；2027-01-02 批次 1、批次 2 修复后分别追加「修复记录」章节并更新审计脚本期望，见文末）
- 审计方式：Node ets-loader 真实执行 `entry/src/main/ets/core` 源码（规则引擎、动效纯逻辑、AI 引擎），UI 层（BoardView/GamePage/GameSessionVM）为只读静态追踪（含 @Watch 行为依据项目自证 `PITFALLS.md` P19「@Watch 同步执行」）
- 复现命令：`node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/rules-audit.mjs`（约 3s，exit 0，批次 2 修复后 PASS=43 / FINDING=5，剩余 FINDING 均为已声明简化项）
- 现实规则参照（以通行规则为准）：连珠规则（RIF）、中国象棋竞赛规则（2020）、FIDE Handbook（国际棋联 handbook laws）、中国围棋规则（2002 数子法）、中国跳棋通行约定

---

## 一、执行摘要（用户三个问题的直接答案）

### ① 游戏逻辑与现实规则是否一致？

总体高度一致：五棋种核心走法/胜负判定全部与通行规则一致（31 项 PASS）。共 **15 条 FINDING**（审计时点；批次 1 修复后 PASS=40 / FINDING=8，批次 2 修复后 **PASS=43 / FINDING=5**，见文末「修复记录」）：**⚠️ 偏差 5 条、ℹ️ 简化 6 条、次要 1 条**（另有 3 条为动效 UI 链证据，均已闭环）。最重要的偏差：

| # | 棋种 | 偏差 | 严重度 |
|---|------|------|--------|
| 1 | 围棋 | **终局数子完全没有死棋清理/协商机制**：带死子直接双 pass 数子必算错（9 路实测例：死白 3 子被计入白分，黑应得点被吞，胜负可反转）`GoRules.ets:348-401` | ⚠️ 重大 |
| 2 | 跳棋 | **无子可动无终局/跳过判定**：一方被围堵到 0 着法时对局卡死（构造局实测 `generateAllMoves`∩`isLegal`=0 且 status 仍 PLAYING）`CheckersRules.ets:169-204,236-247` | ⚠️ 重大 |
| 3 | 围棋 | **只有简单劫，无全局同形禁着(superko)**：三劫循环/循环劫可无限重复；`positionHistory` 已记录局面 key 但从未用于判定 `GoRules.ets:311-318,320-322` | ⚠️ 中 |
| 4 | 国象 | **enPassantTarget 无条件入重复判定 key**：无实际吃过路兵可能时也算不同局面 → 三次重复被少判（FIDE 9.2.3 要求按"实际可能性"）`ChessRules.ets:607-614,621,825-832` | ⚠️ 轻 |
| 5 | 象棋 | 长将判定为固定 6 半回合阈值（现实为"禁止长将"待判裁定、且含长捉）`XiangqiRules.ets:47,657-660` | ⚠️ 轻 |

ℹ️ 简化（有声明/常见做法，附建议）：五子棋三三/四四禁手未实现（README 只声明长连禁手，但开启"禁手"开关的用户易误解）；象棋重复一律判和未归责长将/长捉方；象棋自然限着未排除将军细化；国象 50 回合自动判和早于 FIDE（claim 50 / 自动 75）；围棋 9/13 路贴目固定 7.5 目；跳棋多人局第一名产生即终局（README"按到达顺序排名"未兑现）。

另确认无问题的高频疑点：黑棋长连禁手判黑负（白胜）与 RIF 一致；五连检测只看最后一手（结构性无漏检）；象棋 positionKey 含行棋方；困毙判负/逼和判和方向正确；围棋数子公式 komi=7.5 加白方等价黑贴 3¾ 子（19 路实测：黑 185 胜、黑 184 负，与中国规则一致）；子力不足覆盖集 = FIDE 9.6.1。

### ② 棋局动效为何在真机上感觉"没有实现"？（批次 2 已修复 R1/R2/R3，见文末第 7 节）

**数据源没有错，错在 UI 触发时序。** 用真实规则引擎推进真实对局验证 `buildBoardEffect`：五棋种 winLine（方向/顺序/长连）、captured（提子/吃子/吃过路兵）、易位 path、跳棋连跳 path 全部正确（4 项 PASS）——排除了"动效数据错误导致看不到"。

根因排序（静态证据，均在当前工作区行号）：

1. **R1（Top1）`commitMove` 赋值顺序污染动效快照**：`GameSessionVM.ets:1178` 先 `this.state = after`，`:1183-1185` 才 `recorder.append` 追加 moves。@Watch 是同步回调（PITFALLS.md P19 自证），赋值瞬间 `onVmChanged → drawAll`（`BoardView.ets:154-156 → :514 syncEffect`）就在 moves 尚未 +1 时执行——此时 `syncEffect` 三个分支都不命中，却在 `BoardView.ets:496 snapshotLive` 把**落子后的局面**存进 `prevBoard/prevStatus`。随后 `handleTap` 末尾补发的 `drawAll`（`BoardView.ets:337`）看到 moves +1，但拿到的 `prevBoard` 已被污染：diff 找不到被提/被吃子、`prevStatus` 已非 PLAYING → **五子棋胜线消散、围棋提子 ghost、象棋/国象吃子 ghost 全部失效**；只有靠 move 自身字段的滑行/跳棋跳跃（`moveFrom/moveTo/path`）幸存。帧循环本身没问题（`tickAnim` 续跑条件含 `fxRunning`，`BoardView.ets:1495-1506`）。验证方法：真机 hilog 在 syncEffect 打印 prevStatus 与 moves.length；临时把 append 提到 state 赋值前复测。修复点：① commitMove 先 append 再赋值 state；② 或 syncEffect 改用 `vm.stateStack` 栈顶作 prevBoard（不依赖调用时序）。
2. **R2 联机路径同因失效**：`GameSessionVM.ets:267-277` `syncRemoteState` 先赋 `state`(:268) 后赋 `lastMoveNode`(:269) → 联机分支（`BoardView.ets:467-493`）在 lastMoveNode 尚为上一手时不合成动效即快照。修复：先赋 lastMoveNode 再赋 state，或赋值后补一次 drawAll。
3. **R3 观感符合实现范围**：`BoardView.ets:391-393 effectRelevant` 仅 win/move/captured——五子棋/围棋普通落子本就只有 260ms 回弹+涟漪，"平时没动效"是设计如此；README L45 声明的四种动效代码确实存在，但因 R1/R2 在真机上大多无法触发，故整体观感 = "没实现"。

### ③ 终局为什么没有提示、很突兀？（批次 2 已补齐结算弹窗 + 音效震动 + 战绩/复盘引导，见文末第 7 节）

因为**全链路只有一行 12px 小字**：`commitMove → getResult → resultText`（`GameSessionVM.ets:1188-1191`）→ `refreshStatusText` 拼成"对局结束：…"`:1205-1208` → `GamePage.statusLine`（`GamePage.ets:316-327`）→ StatusBar 第二行文字变 danger 色（`:584-591`）。确认不存在：终局弹窗/横幅/结算卡（promptAction 仅用于保存 toast `:285` 与二维码提示 `:812`）、无音效无震动（`FeedbackService` 全项目仅 LanPage 扫码使用，`LanPage.ets:562-592`）、无战绩入库提示、无复盘引导；联机 `onGameOver` 同样只写 resultText（`GameSessionVM.ets:154-157,193-196`）。修复清单见第五节。

---

## 二、五棋种规则对照表

图例：✅ 一致（真实代码验证）　⚠️ 偏差（实现与现实规则不符）　ℹ️ 简化（有意裁剪/README 已声明或常见做法，附影响）——⚠️/ℹ️ 均给建议修法（本轮不实施）。

### 五子棋（GomokuRules.ets）
| 检查项 | 结论 | 证据 |
|---|---|---|
| 黑先白后交替、落子占用、不得落已有子 | ✅ | `GomokuRules.ets:96-130`；rules-audit 随机局 |
| 四方向成五即胜（先五者胜）、边角成五、双向同时成五 | ✅ | 审计脚本 5 个构造局（横/竖/主对角/副对角角部/双线）全部 BLACK_WIN+five_in_row |
| 白棋无禁手、白长连(≥6)判白胜 | ✅ | 审计脚本白 6 连（禁手开）→ WHITE_WIN |
| 黑长连禁手：黑落 ≥6 连判黑负（白胜），detail 含"禁手" | ✅ 与 RIF 一致 | `GomokuRules.ets:119-125,171-173` |
| **三三/四四禁手完全没有** | ℹ️ | 探针：黑落双活三点 → status=PLAYING；`GomokuRules.ets:3-4` 注释 Phase 2；README L15 只声明长连禁手。**影响：开"禁手"用户会误以为有三三/四四禁手**。建议：设置项文案改「黑棋长连禁手」，或补 Phase 2 |
| 五连只检最后一手所在线（无漏检/误检） | ✅ | `GomokuRules.ets:116` maxRunLength(move.to)——成五必含最后一手，结构性无漏检 |
| 棋盘填满和棋 | ✅ | 9 路条纹盘实测 DRAW/board_full（与 core-baseline 一致） |
| 记谱 `H8/A15/O1`（列 A~O、行 1~15 自下而上） | ✅ 自洽 | `GomokuRules.ets:154-159`，README 未声明其他标准 |

### 中国象棋（XiangqiRules.ets）
| 检查项 | 结论 | 证据 |
|---|---|---|
| 9×10 初始 32 子布局、红先 | ✅ | core-baseline（90 节点、开局 44 合法着法、将帅坐标） |
| 车/马/炮/相/仕/帅/兵走法 + 蹩马腿/塞象眼/不过河/九宫/兵过河横走/底线横走 | ✅ | core-baseline 车/炮/兵/蹩腿用例 + 审计脚本"底线兵可横走不可退" |
| 将帅照面非法（飞将）、走后不得送将 | ✅ | core-baseline 飞将用例；`XiangqiRules.ets:419-534,562-592` |
| 将杀判负、困毙判负（未将军无着法） | ✅ | core-baseline 将杀/困毙用例；与国象逼和判和方向正确区分 |
| **长将判负 = 连续 6 半回合将军自动判负** | ⚠️ | 实测：continuousCheckCount=5 起手再将军 → BLACK_WIN/perpetual_check；转闲计数归零（"一将一闲"不误判 ✅）。现实：无固定阈值、经待判/循环局面裁定且含"长捉"。建议：保留阈值 + UI 标注"简化规则"，后续引入长捉 |
| 三次重复判和（positionKey=局面\|行棋方，无无关字段） | ✅/ℹ️ | 实测 9 步循环 → repetition；key `XiangqiRules.ets:781-788`。ℹ️：现实由长将/长捉造成的重复判责任方负，实现一律判和。建议：记录循环发起方归责 |
| 60 回合（120 半回合）无吃子无兵动判和；吃子/兵动重置 | ✅/ℹ️ | 实测 halfMoveClock=119 车平移 → fifty_move；`XiangqiRules.ets:610-612,673-676`。ℹ️：现实自然限着对将军有细化，实现略宽松。建议：将军手不计入 |
| 记谱 `炮B3-E3` 坐标制 | ✅ 可读自洽 | `XiangqiRules.ets:766-774`（非传统纵线记谱，README 未声明） |

### 国际象棋（ChessRules.ets）
| 检查项 | 结论 | 证据 |
|---|---|---|
| 初始布局/走法/兵首步两格/升变四选一（非法升王被拒） | ✅ | core-baseline + 审计脚本 promotion=1 被 isLegal 拒 |
| 王车易位全条件（权位/空格/不在将中/不经过被攻击格） | ✅ | core-baseline 易位用例（含 f1 被攻击禁止） |
| 吃过路兵（目标格/移除被吃兵/仅一手有效） | ✅ | core-baseline + 动效链 captured=被吃兵节点 |
| 送王非法、将杀/逼和 | ✅ | core-baseline 愚人杀/逼和 |
| 三次重复 key 含行棋方+易位权+ep 目标 | ✅ 要素齐全（符合 FIDE 9.2.2） | `ChessRules.ets:820-832` |
| **ep 目标无条件入 key（无实际吃子可能也区分）** | ⚠️ | `ChessRules.ets:607-614` 兵走两格必写 enPassantTarget → 同形被少判重复（方向=少判和，影响轻微）。建议：写 ep 前检查对方有无可吃兵 |
| 50 回合规则（100 半回合自动判和，吃子/兵动重置正确） | ✅ 口径/ℹ️ 阈值 | 实测 99+车平移 → fifty_move、兵动重置 0。ℹ️：FIDE 为 50 回合可要求、75 回合自动；实现更早强制。建议：阈值 150 或加 claim |
| 子力不足覆盖集 = FIDE 9.6.1（K / K+B / K+N / 同色双象；KNN 不自动判） | ✅ | `ChessRules.ets:683-713` + 审计脚本实测 |

### 围棋（GoRules.ets）
| 检查项 | 结论 | 证据 |
|---|---|---|
| 落子/气/提子（单子与整块、多块同提）/禁自杀（提子例外） | ✅ | core-baseline 提子/自杀用例；角/边特例覆盖 |
| 简单劫：koPoint 设置（提 1 子且己方单子单气）/下一手禁回提/落他处或 pass 清除 | ✅ | `GoRules.ets:311-318,253-277` + 审计脚本 |
| **无全局同形禁着（superko）** | ⚠️ | `positionHistory` 记录 key（`:320-322,469-481`）但任何判定都不查阅 → 三劫循环可无限重复（中国规则 2002 禁止全局同形）。影响：极端局面死循环。建议：applyMove 后比对 history（key 已有，只差比对） |
| 数子法公式：黑=子+空，白=子+空+komi(7.5) | ✅ 等价黑贴 3¾ 子 | 19 路实测：满盘黑 185 → 黑 185 : 白 183.5 黑胜；黑 184 → 白 184.5 白胜。与中国规则"黑 185 胜"一致；`GoRules.ets:348-401` |
| **终局无死子清理/点目协商** | ⚠️ 重大 | 9 路实测：白 3 子被围死双 pass → computeScore 黑 5 : 白 11.5，3 个死白子计入白分；现实数子法应先提死子再数（本例黑多得 ≥3 点，胜负可反转）。建议：终局"标记死子"交互或简单死活启发 |
| 9/13 路贴目固定 7.5 目 | ℹ️ | `GoRules.ets:78`、`GameTypes.ets:83`；现实 9 路常用贴 5.5 目。建议：按 boardSize 给默认（komi 已可配置） |
| 连续两次 pass 终局、pass 中断重置 | ✅ | 审计脚本实测 |

### 中国跳棋（CheckersRules.ets）
| 检查项 | 结论 | 证据 |
|---|---|---|
| 121 格、2~6 人各 10 子起始角、目标=(home+3)%6、多人座位 | ✅ | core-baseline 2~6 人初始化用例 |
| 单步/隔一子对称跳/连跳任意步可停/被跨子不分敌我不移除/不可隔两子 | ✅ | 全拓扑 390 跳点对称公式复验 + core-baseline DFS 连跳 |
| 全部 10 子入目标角获胜（落子后即判） | ✅ | core-baseline |
| **无子可动无终局/跳过判定 → 对局卡死** | ⚠️ | 实测：2 人局角尖唯一邻点+跳点被占 → 合法着法 0 且 status=PLAYING（`CheckersRules.ets:169-204,236-247` 无空着法分支）。通行规则：判负或 pass。建议：applyMove 后下一方 0 着法 → 判负或强制 pass |
| 多人名次 | ℹ️ | 第一名入角即终局（`:244-246`），"按到达顺序排名"（README L19）实际最多 1 人；README L282 已声明 UI 限制但"规则层已支持排名"表述不符。建议：3 人以上局改为"仅剩一名未完成"才终局 |
| "不得进入/停留他人目标营"等附加限制 | ℹ️ | 未实现；现实无统一强制条款，属可自选规则，注明即可 |

### 横切
| 检查项 | 结论 | 证据 |
|---|---|---|
| isLegal 与 applyMove 自洽（isLegal 通过 → applyMove 必成功不抛、纯函数） | ✅ | 五棋种种子随机对局 g=34/x=40/c=40/go=40/ck=40 步全程不抛 |
| 象棋/国象"合法集合空但未终局"死角 | ✅ 无 | 将杀/逼和/困毙联动覆盖（core-baseline）；**跳棋/围棋存在死角**（见上 ⚠️） |
| AI 合法性链路 | ✅ | 五棋种初始局面 chooseAiMove 返回走法全部 isLegal（大场景 42 项见 ai-regression.mjs，未重跑） |

---

## 三、动效排查（问题②）

### 3.1 数据链验证（真实代码，全部正确 → 排除数据源问题）
| 场景 | 结果 | 证据 |
|---|---|---|
| 五子棋 winLine：横/竖/副对角方向、节点顺序（一端→另一端）、长连 6 节点 | ✅ | `MoveEffects.ets:111-147 findWinLine` + 审计脚本 |
| 围棋提子 captured=[{node, piece}]、placedNode | ✅ | `MoveEffects.ets:181-197` + 审计脚本 |
| 象棋吃子 captured、国象易位 path=[车起点,车落点]、吃过路兵 captured | ✅ | `MoveEffects.ets:213-256` + 审计脚本 |
| 跳棋连跳 path=[中转,终点]、captured=[]（被跨子不移除） | ✅ | 审计脚本 |
| ⚠️ 次要：禁手长连（黑 6 连判白胜）会播放"黑线消散"但 winSide=白 | MINOR | `MoveEffects.ets:198-212`。建议：禁手判负不播 winLine 或改提示层 |

### 3.2 UI 触发链逐项评估（静态，只读）
- `@ObjectLink @Watch('onVmChanged')`（`BoardView.ets:96`）：commitMove 中被赋值的字段有 `state`(:1178)、`lastMoveNode`(:1179)、`selectedNode/legalTargets`(:1180-1181)、`statusText/resultText`(refreshStatusText)；**`this.moves` 从不整体重赋值**——由 `MoveRecorder.append` 向绑定数组 push（`MoveRecorder.ets:42-58`），数组 push 不触发 V1 一层观察 → 动效触发**完全依赖** `state` 赋值引发的同步 @Watch。
- **R1（Top1 根因）**：@Watch 同步在 `:1178` 赋值瞬间触发 `drawAll`，此时 moves 未 +1、`syncEffect` 无分支命中，但 `:496 snapshotLive` 已把落子后局面写入 prevBoard/prevStatus；`handleTap` 末尾 `:337` 补发 drawAll 时 moves 已 +1，`buildBoardEffect` 拿到被污染快照 → diff 无提子、prevStatus 非 PLAYING → **win/capture 类动效全灭**，move 类（滑行/跳跃）靠 move 自身字段幸存。
- `displayState === liveState` 同一性：✅（getDisplayState 未进复盘时直接返回 `this.state`，`GameSessionVM.ets:748-756`）；prevMovesLen 初始化 ✅（`aboutToAppear` 置 -1 首帧只落快照）；prevGameKey ✅。
- 帧循环：✅ 无问题——`tickAnim` 续跑条件含 `fxRunning = activeEffect !== null`（`BoardView.ets:1495-1506`），ensureLoop 触发条件含 activeEffect（`:588-591`）。
- AI 落子（taskpool 回调 → applyAiDecision → commitMove）与本地落子**同链路**：同受 R1 影响；撤销/新局/复盘取消逻辑 ✅（moves 减少/跳变、replayActive、key 变化均取消，`BoardView.ets:441-466`）。
- **R2 联机**：`syncRemoteState`（`GameSessionVM.ets:267-277`）state 先于 lastMoveNode 赋值 → 联机放置类动效同因失效。
- **R3 范围**：普通落子 kind='place' 不在 effectRelevant（`BoardView.ets:391-393`），只有 260ms 回弹+涟漪——README L45 声明的四种动效代码存在，但真机上因 R1/R2 大多无法播放，故观感"没实现"与实际"实现但触发时序失效"同时成立。

---

## 四、终局体验现状（问题③）

| 项 | 现状 | 证据 |
|---|---|---|
| 结果呈现 | 仅 StatusBar 12px 小字"对局结束：…"变 danger 色 | `GameSessionVM.ets:1200-1213`、`GamePage.ets:316-327,584-591` |
| 弹窗/横幅/结算卡 | 无 | GamePage 全文仅 2 处 promptAction（保存 toast :285、二维码提示 :812） |
| 音效/震动 | 无（FeedbackService 仅 LanPage 扫码用） | `LanPage.ets:562-592`；设置有音效/振动开关但终局未消费 |
| 战绩入库提示 / 复盘引导 | 无 | syncStats 静默执行（autoSaveHook 链） |
| 联机终局 | 同样只有文案（onGameOver → resultText） | `GameSessionVM.ets:154-157,193-196` |

**"突兀"结论**：终局瞬间唯一的可见变化是顶栏一行小字变红，棋盘无任何收束反馈，用户注意力在棋盘上时极易完全错过。

**修复清单（供下一轮，优先级排序）**：
1. **P0 终局结算弹窗/全屏结算卡**：胜方/原因（复用 GameResult.detail）/手数/耗时 + 按钮「再来一局 / 复盘 / 返回」；触发点放在 commitMove 检测到 `getResult !== null` 与联机 onGameOver 两处（联机对齐同一 UI）。
2. **P1 FeedbackService 接入终局**：胜负不同震动强度 + 提示音（复用现有 scan_ok/scan_err 或新增 rawfile 资源），遵循设置中音效/振动开关；顺带给落子/吃子轻反馈可选。
3. **P2 战绩入库提示与复盘引导**：结算卡内展示"已记入战绩"，复盘按钮高亮/首次气泡引导。
4. **P3 规则配套**：配合第六节修 Go 死棋点目后再结算，避免结算卡展示错误分数。

---

## 五、审计方法与复现

- 脚本：`.workbuddy/tests/rules-audit.mjs`（只读 import 真实源码；不变量校验 + 现实对照场景；输出 PASS/FINDING；exit 恒 0；实测 ~3s）
- 运行：`node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/rules-audit.mjs`
- 输出：`PASS=31 FINDING=15`（⚠️ DEVIATION×5、ℹ️ SIMPLIFIED×6、MINOR×1、ROOT×2、SCOPE×1）
- 现有 9 组测试复跑（证明未动任何代码，全部通过，共 11s）：
  - static-check：550/550 ✅
  - core-baseline：47/47 ✅
  - known-issues：3/3 ✅（exit 0）
  - fixes-regression：16/16 ✅
  - pitfalls-regression：14/14 ✅
  - scan-join-regression：20/20 ✅
  - local-exp-regression：19/19 ✅
  - anim-regression：25/25 ✅
  - ai-regression：42/42 ✅
- 行号以当前工作区为准；规则原文参照：RIF 连珠规则、中国象棋竞赛规则（2020）、FIDE Handbook（Laws of Chess 9.2/9.3/9.6）、中国围棋规则（2002）、中国跳棋通行约定——均以"通行规则"为参照非逐条引文。

---

## 六、修复记录（批次 1，2027-01-02）

> 范围：规则与动效数据层（终局结算弹窗/音效/动效时序属批次 2，未动；commitMove 赋值顺序未动）。
> 验证：rules-audit PASS=40 / FINDING=8（15→8）；static-check 550/550、core-baseline 47/47、known-issues 3/3、
> fixes-regression 16/16、pitfalls-regression 14/14、scan-join-regression 20/20、local-exp-regression 19/19、
> anim-regression 25/25、ai-regression 42/42、ai-mode-regression 17/17 全部通过；hvigor CompileArkTS + PackageHap 通过。

### 1. 围棋终局死子处理（⚠️ 重大，已修复）
- 方案：`GoState` 新增可选 `deadNodes`（死子标记随局面传递，保持 applyMove 纯函数）；`scoreOf` 数子前按标记把死子按已提处理；双 pass 终局时若无手工标记则用启发式 `GoRules.suggestDeadGroups` 预标（气≤1 的块；≤2 子且气≤2 且气点被紧围；无气小块≤6 子；满盘大块不标，宁漏勿误）；新增 `computeScoreWithDead(state, deadNodes)`、`GoRules.groupAt`、`withDeadMarks` 纯函数，`computeScore(state)` 旧签名完全兼容。
- 交互：VM 新增 `scoringActive`/`deadNodes`/`enterScoring`/`toggleDeadGroup`（整组标记/取消）/`scoringPreview(Text)`/`confirmScoring`；`commitMove` 对围棋二手 pass 提前拦截进入数子确认阶段（本地/人机双方、联机主机；不改变既有赋值顺序）；BoardView 死子组半透明绘制；GamePage 新增数子确认条（预览得分 + 「点选死子，整组标记/取消」+ 确认按钮）；确认走既有终局链路（记谱/自动保存/战绩/联机广播），detail 写明「含移除死子 N 枚」。
- 联机 v1：主机确认 = `LanMatchHost.applyDeadStoneRemoval`（权威状态移除死子 + 写标记，随终局 pass 结算广播，不新增协议字段）；客机先二手 pass 时由规则层启发式自动标记后结算；数子阶段不随存档持久化（README 已注明）。
- 回归：rules-audit 4.3（9 路死白组 → 黑分 +3、胜负反转、detail 含移除死子数、`computeScoreWithDead` 与 19 路手工终局）+ 数子 UI 链静态证据。
- 涉及：`core/rules/go/GoRules.ets`、`core/model/GameState.ets`（GoState.deadNodes）、`viewmodel/GameSessionVM.ets`、`view/board/BoardView.ets`、`view/pages/GamePage.ets`、`core/net/LanMatch.ets`。

### 2. 围棋全局同形禁着 superko（⚠️ 中，已修复）
- 方案：`isLegal` 在模拟落子后比对 `positionHistory`（盘面 + 行棋方 key，劫点为派生信息不参与比较）；新增 `GoState.positionHashes`（与 history 逐项对齐，pass 记 -1 哨兵）做 32 位哈希粗筛 + 前缀精确比对，避免 O(n²) 全文比对；`createInitialState` 种子化空盘局面；简单劫 koPoint 快路径保留。
- 兼容：`loadFromRecord` 重放遇 superko 非法步沿用坏档防御中断；ReplayEngine/UndoManager 不受影响（回归确认）。
- 回归：rules-audit 4.1（三劫循环第 6 手回提被禁 + applyMove 防御抛出 + 普通落子不受影响 + 简单劫既有用例）；ai-regression 42 项全过（AI 在 superko 下依旧全合法）。
- 涉及：`core/rules/go/GoRules.ets`、`core/model/GameState.ets`（GoState.positionHashes）。

### 3. 中国跳棋无子可动判负（⚠️ 重大，已修复）
- 方案：`CheckersRules.applyMove` 在 2 人局且无入角终局时检查下一方 `generateAllMoves` 为空 → 判其负（`winStatusOf` 对 mover 取胜方语义），`CheckersState.endReason='blocked'`/`blockedSide` 记录；`getResult` 返回 reason `'blocked'`、detail「玩家X 无子可动，判负」。多人（>2）局保持现状（README 名次简化项仍开放）。
- 回归：rules-audit 5.2（构造围堵局 → 对手走子后立即终局、reason=blocked、胜方正确）。
- 涉及：`core/rules/checkers/CheckersRules.ets`、`core/model/GameState.ets`。

### 4. 国际象棋吃过路兵与三次重复（⚠️ 轻，已修复）
- 方案：`ChessRules.positionKey` 中 ep 目标仅在「行棋方有兵位于可立即吃过路兵的位置」时计入（`epCapturable` 纯函数，FIDE 9.2.3 口径）；`getPositionKey` 与 applyMove 重复计数共用同一 key。
- 回归：rules-audit 3.1（ep 可行/不可行两种局面 key 区分）+ 3.1b 真实序列 1.d4 Nc6 2.Nf3 Nb8 3.Ng1 Nc6 4.Nf3 Nb8 5.Ng1 → ep 失效后同形三次重复判和（旧实现被 ep 字段阻断不判和）。
- 涉及：`core/rules/chess/ChessRules.ets`。

### 5. 中国象棋长将判负口径（⚠️ 轻，按审计建议最小实现）
- 方案：按报告建议保留 6 半回合阈值（结果方向与竞赛规则一致），`getResult` detail 改为「长将判负·简化规则：连续 6 半回合将军，现实竞赛规则经待判裁定且含长捉，暂未实现」，README 同步；行为在 rules-audit 2.3 固化（FINDING→PASS）。
- 涉及：`core/rules/xiangqi/XiangqiRules.ets`（detail 文案）、README。

### 6. 五子棋三三 / 四四 / 四三禁手（ℹ️ 提前实现，仅 forbiddenEnabled=true 对黑方生效）
- 方案：`GomokuRules.isForbiddenMove(state, node)` 纯函数返回 'none'|'overline'|'double_four'|'double_three'|'four_three'：长连（≥6 连）；四 = 该方向存在一手成五点（含冲四/活四）；活三 = 存在一手可成活四（0 1111 0）的近似口径，只检查本手新形成的 4 个方向线、不递归展开（假活三保守漏判）；applyMove 命中任一禁手判黑负（白胜，与现有长连判负路径同模式），`GomokuState.forbiddenType` 记录类型供 detail 显示「黑棋禁手（三三/四四/四三/长连）」。
- 联动：`GomokuAi` 根候选改用 `isForbiddenMove` 过滤全部禁手类型（内部搜索保留长连近似）；`MoveEffects.buildBoardEffect` 胜线仅在「落子方 = 胜方」时返回（禁手判负不再播放负方黑线消散，原 MINOR 项关闭）；首页文案改「黑棋禁手·近似」，README 同步注明近似实现。
- 回归：rules-audit 1.4（双活三/双四/四三真实序列判黑负、detail 标明类型、眠三不误判、禁手关闭合法）+ 1.4b（AI 开禁手时避开禁手点）+ 动效 B1（禁手判负 winLine 置空）。
- 涉及：`core/rules/gomoku/GomokuRules.ets`、`core/ai/GomokuAi.ets`、`core/anim/MoveEffects.ets`、`core/model/GameState.ets`、`view/pages/HomePage.ets`、README。

### 7. 汇总统计更新
- 修复后：⚠️ 偏差 5 条全部闭环；ℹ️ 简化剩余 4 条（象棋重复归责、象棋自然限着细化、围棋小棋盘贴目、跳棋多人名次）与动效 UI 链 R1/R2/R3（批次 2）仍为 FINDING；MINOR 1 条已关闭。
- 新增测试：rules-audit 31→40 PASS（新增禁手 2 项、superko 1 项、死子 1 项、跳棋 blocked 1 项、国象 ep 2 项、数子 UI 链 1 项、动效语义 1 项并转换既有探针）。

---

## 七、修复记录（批次 2，R1/R2/R3 与终局体验闭环，2027-01-02）

> 范围：动效触发时序 R1/R2/R3 + 终局结算弹窗（P0）+ 终局音效震动（P1）+ 战绩/复盘引导（P2）；不改任何规则语义。
> 验证：`rules-audit` **PASS=43 / FINDING=5**（B5 三条 FINDING 探针改为「断言已修复」的 PASS，剩余 5 条均为 ℹ️ 已声明简化项）；
> static-check 558/558、core-baseline 47/47、known-issues 3/3、fixes-regression 16/16、pitfalls-regression 14/14、
> scan-join-regression 20/20、local-exp-regression 19/19、anim-regression 25/25、ai-regression 42/42、
> ai-mode-regression 17/17、新增 ux-regression 11/11 全部通过（合计 772 项，失败 0）；hvigor CompileArkTS + PackageHap 通过（unsigned hap 含 3 个 result WAV）。

### 1. 动效时序 R1（P0，双重保险）
- `GameSessionVM.commitMove`：先 `stateStack.push(before)` 与 `recorder.append(...)`（moves +1），再赋 `this.state = after` 触发同步 `@Watch`；`lastMoveNode / resultText / refreshStatusText` 等会触发 `@Watch` 的字段全部排在 `state` 之后，避免回调中途抢跑快照；`undoManager.clearRedo / notifyAutosave / scheduleAiMoveIfNeeded` 顺序保持不变。
- `BoardView.syncEffect`：优先从 `vm.stateStack` 栈顶读取 `prevBoard/prevStatus/prevWinner`（本地栈长 = `moves.length`），仅栈不可用时回退内部缓存快照；内部 `snapshotLive` 仍在 `drawAll` 末尾落一次，不写 VM 状态、不产生递归 `@Watch`。
- 效果：五子棋胜线消散、围棋提子 ghost、象棋/国象吃子 ghost 与联机放置类动效在真机上不再因同步回调时序失效。

### 2. 动效时序 R2（P0，联机）
- `GameSessionVM.syncRemoteState`：先 `stateStack = [prev]`（走法前局面）与 `lastMoveNode = lastTo`，最后赋 `this.state = state`；`BoardView.syncEffect` 联机分支以栈顶 `prevBoard` 合成放置走法，UNDO_ACK/SYNC 时 `lastNode=-1` 或盘面回退不误触发、不残留动效。
- `onGameOver`（主机/客机）：补齐 `this.state.status = r.status`，使联机 GAME_OVER 广播与本地终局走同一状态跃迁链路。

### 3. 普通落子观感 R3
- `BoardView.effectRelevant` 纳入 `eff.kind === 'place'`，`computeEffectDuration` 给 place 返回 `ANIM_PLACE_MS`；落子动画由 260ms 延长至 360ms，双层扩散环（第二层延迟 90ms）+ 落点径向光晕，颜色随棋盘主题与执子方区分；复用 `ensureLoop/tickAnim` 单帧循环（`animating || fxRunning || pulsing`），不新增定时器。

### 4. 终局结算弹窗（P0）+ 音效震动（P1）+ 战绩/复盘引导（P2）
- `GamePage`：`@State showResultDialog` 外层持有，`GameContent` 通过 `@ObjectLink @Watch('onVmChanged')` + `lastStatus` 守卫检测 `PLAYING → 非 PLAYING` 一次性跃迁（首次挂载含历史终局棋谱只初始化不弹窗，新局/再来一局自动复位），覆盖本地落子、认输、人机 AI、围棋数子确认、联机 GAME_OVER（含客机）与长将/无子可动等全部终局路径。
- `ResultDialog`：沿用玻璃卡片/遮罩/过渡风格，条件渲染且关闭时零节点不拦截触摸；顶部棋种/结果徽标 + 大标题（按 GameStatus + `gameVisual` 文案）+ 原因 detail（`vm.resultText`）+ 手数/总耗时/模式统计 +「本局已自动计入本机战绩」；按钮「再来一局」（仅本地/人机，先 `clearCurrentGame()` 再 `restartGame()`，保留 AI 难度与执子）、「复盘」（`canReplay()` 时显示，先 `stopAutoPlay()` 再 `enterReplay()`）、「返回主页」（终局不弹退出确认）。返回键优先关闭结算弹窗。
- `FeedbackService.feedbackResult(context, 'win'|'lose'|'draw')`：与弹窗同一守卫只调用一次；win=成功脉冲+上行三音 `result_win.wav`，lose=错误双震+下行两音 `result_lose.wav`，draw=轻触+中性双音 `result_draw.wav`；复用 `SettingsStore` 开关、`SoundPool`/`getRawFdSync`、`warnOnce` 与 `release()`，全部 try/catch 降级，遵循系统静音。
- 新增 3 个 16-bit PCM / 44100Hz / 单声道 WAV（各 <25KB），unsigned hap 已验证打包完整。

### 5. 汇总统计更新
- 修复后：⚠️ 偏差 5 条全部闭环（批次 1）；ℹ️ 简化剩余 5 条（象棋重复归责、象棋自然限着细化、围棋小棋盘贴目、跳棋多人名次）；动效 UI 链 R1/R2/R3 与终局体验 FINDING 全部关闭。
- `rules-audit` 31 → 40（批次 1）→ **43 PASS / 5 FINDING**（批次 2）；新增 `.workbuddy/tests/ux-regression.mjs`（11 项），`PITFALLS.md` 新增第 14 类 P83–P85（85 条）。
