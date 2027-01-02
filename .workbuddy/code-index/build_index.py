# -*- coding: utf-8 -*-
"""万弈坊 (鸿蒙原生五棋合一) 代码索引生成器。

扫描 entry/src/main/ets 下的 ArkTS 源码，结合语义注释表，输出：
  - index.json        结构化机器可读索引（含行数组，支持行级全文检索）
  - CODE_INDEX.md     人类/Agent 可读的架构与符号速查文档
  - code-index.html   离线可搜索浏览器检索页

用法: python build_index.py
"""

import json
import os
import re
from collections import defaultdict

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
SRC = os.path.join(ROOT, 'entry', 'src', 'main', 'ets')
OUT = os.path.dirname(os.path.abspath(__file__))

# ---------------------------------------------------------------------------
# 语义元数据：每个文件的职责、标签、阅读提示
# ---------------------------------------------------------------------------
ROLES = {
    'entryability/EntryAbility.ets': {
        'layer': '入口', 'role': 'UIAbility 生命周期入口；加载 pages/Index，处理跨设备接续参数',
        'tags': ['Ability', '启动', '跨设备接续', 'AppStorage', 'loadContent', 'onWindowStageRestore'],
        'note': '已闭环：onContinue 从 ArchiveService.captureActiveJson 序列化当前 GameRecord 并关闭系统页面栈恢复；onCreate/onNewWant 仅 CONTINUATION 写 continueRecord；实现 onWindowStageRestore。'
    },
    'pages/Index.ets': {
        'layer': '入口', 'role': '@Entry 页面容器：Navigation 路由表 + 启动初始化 + 接续消费',
        'tags': ['路由', 'NavPathStack', 'Navigation', '初始化', 'RuleRegistry', 'continueRecord'],
        'note': 'aboutToAppear 改 async 并 await SettingsStore.load(ctx)，随后消费一次性 continueRecord 恢复 VM 并手动 pushPathByName(GamePage)。'
    },
    'backup/BackupExtension.ets': {
        'layer': '入口', 'role': '系统云备份扩展：由 backup_config.json 声明范围，框架零拷贝备份/恢复',
        'tags': ['云备份', 'BackupExtensionAbility', 'BundleVersion', 'backup_config'],
        'note': '已按官方 Kit 导入改为零拷贝空实现；范围由 resources/base/profile/backup_config.json 声明，不再手工拷贝 cacheDir/backup。'
    },
    'viewmodel/SessionCarrier.ets': {
        'layer': '视图模型', 'role': '跨页面静态传递 GameSessionVM 的兜底载体',
        'tags': ['SessionCarrier', 'VM传递', '静态单例'],
        'note': 'pushPathByName 参数与 SessionCarrier.set 双保险，GamePage.onReady 优先取参数。'
    },
    'viewmodel/GameSessionVM.ets': {
        'layer': '视图模型', 'role': '对局会话中枢：@Observed 状态、点击交互、走法提交、撤销/重做、复盘、视口、联机与人机 AI 调度编排',
        'tags': ['核心VM', 'onTapNode', 'commitMove', 'stateStack', 'undo', 'redo', 'replay', '视口', '联机', '人机', 'aiToken', 'scheduleAiMoveIfNeeded', 'startAiGame', 'restartGame', 'cancelAiPending', 'syncRemoteState', 'onGameOver'],
        'note': '规则契约的唯一 UI 调用方；moves/撤销配额/重做栈/复盘状态缓存已委托 MoveRecorder、UndoManager、ReplayEngine，保留 @Observed 字段兼容。人机模式：aiEnabled/aiSide/aiDifficulty/aiThinking + 令牌防过期 + 拟人延迟 + 看门狗同步兜底；AI 走子复用 commitMove 主链路；一次撤销回到人类回合（undoAiRound 两步行只扣 1 次配额，UndoManager.undoNoQuota），AI 模式禁用 redo；onTapNode/passTurn 对 AI 回合与思考中守卫；startNewGame 重置 AI 标志并取消思考，loadFromRecord 恢复 aiSide/aiDifficulty 并续接调度。批次 1：围棋数子确认（scoringActive/deadNodes/enterScoring/toggleDeadGroup/scoringPreview/confirmScoring；commitMove 对围棋二手 pass 提前拦截进数子阶段，联机主机确认经 LanMatchHost.applyDeadStoneRemoval，数子阶段不随存档持久化）。批次 2：动效时序修复——commitMove 先 stateStack.push/recorder.append 再赋 state，syncRemoteState 先维护 stateStack=[prev] 与 lastMoveNode 再赋 state，onGameOver 补齐 state.status 以触发终局结算跃迁。'
    },
    'core/model/GameTypes.ets': {
        'layer': '核心模型', 'role': '全局枚举与配置接口：GameType / GameStatus / MoveFlag / GameConfig / winStatusOf',
        'tags': ['枚举', 'MoveFlag', 'GameConfig', 'createDefaultConfig', 'winStatusOf', '类型'],
        'note': 'createDefaultConfig 默认 15 路、贴目 7.5、先手 0、两人；winStatusOf 供 VM 与联机双方共用棋种化胜方映射。'
    },
    'core/model/GameState.ets': {
        'layer': '核心模型', 'role': '局面状态模型：BaseGameState + 五个棋种的扩展状态接口',
        'tags': ['BaseGameState', 'positionHistory', 'GomokuState', 'forbiddenEnabled', 'XiangqiState', 'ChessState', 'GoState', 'CheckersState'],
        'note': 'board 为长度 = topology.nodeCount 的一维数组，-1 表示空；GomokuState.forbiddenEnabled 随配置进入局面，保证 applyMove 纯函数性。批次 1：GoState 增可选 deadNodes（死子标记）与 positionHashes（superko 局面哈希，pass 记 -1 对齐）；GomokuState 增可选 forbiddenType；CheckersState 增可选 endReason/blockedSide（无子可动判负）。'
    },
    'core/model/GameMove.ets': {
        'layer': '核心模型', 'role': '走法结构与工厂函数 createPlaceMove / createStepMove',
        'tags': ['GameMove', 'path', 'captured', 'promotion', 'flags'],
        'note': 'from=-1 表示放置；path 用于跳棋连跳与国象易位；captured 为被提/被吃节点列表。'
    },
    'core/model/GameRecord.ets': {
        'layer': '核心模型', 'role': '可序列化棋谱与列表摘要：GameRecord / MoveSnapshot / RecordSummary（含可选 AI 字段 aiSide/aiDifficulty）',
        'tags': ['棋谱', 'GameRecord', 'MoveSnapshot', 'RecordSummary', 'RECORD_SCHEMA_VERSION', 'aiSide', 'aiDifficulty', 'isValidAiSideValue'],
        'note': 'snapshot 字段预留但未写入；当前恢复靠重放 moves；提供 CONTINUE_KEY / serializeContinueRecord / parseContinueRecord 供跨设备接续；aiSide/aiDifficulty 为可选字段（schemaVersion 保持 1，旧档兼容），parseContinueRecord 对非法 AI 字段忽略视为本地局。'
    },
    'core/topology/IBoardTopology.ets': {
        'layer': '棋盘拓扑', 'role': '棋盘坐标与几何契约：规则层与渲染层的唯一坐标接口',
        'tags': ['IBoardTopology', 'NodeLayout', 'getLayout', 'getJumpTarget', 'getLines'],
        'note': 'getLayout 返回 0~1 归一化坐标，UI 乘画布尺寸得像素。'
    },
    'core/topology/RectTopology.ets': {
        'layer': '棋盘拓扑', 'role': '矩形网格拓扑（象棋/国象/五子棋/围棋共用），含四方向成线缓存',
        'tags': ['RectTopology', '矩形', 'toNode', 'getLines', 'linesCache'],
        'note': 'getLines 仅保留长度 >= 5 的横/竖/两对角线段；getJumpTarget/isInCorner 返回 -1/false。'
    },
    'core/topology/StarTopology.ets': {
        'layer': '棋盘拓扑', 'role': '中国跳棋六角星 121 格拓扑（cube 坐标 + 6 个各 10 格的角）',
        'tags': ['StarTopology', '跳棋', '立方坐标', 'getJumpTarget', 'getCornerNodes', '等比缩放'],
        'note': '中心六边形半径 4（61 格）+ 6 角各 10 格；getLayout 用统一比例尺避免三角网格纵向拉伸。'
    },
    'core/rules/IGameRules.ets': {
        'layer': '规则引擎', 'role': '棋种规则插件统一契约（泛型 GameRules<S>）',
        'tags': ['GameRules', '接口', 'validateConfig', 'createTopology', 'generateMoves', 'applyMove', 'toNotation'],
        'note': '新增棋种只需实现此接口并注册到 RuleRegistry，UI/存档层零改动。'
    },
    'core/rules/RuleRegistry.ets': {
        'layer': '规则引擎', 'role': '棋种注册表：init / register / get / has / list',
        'tags': ['RuleRegistry', '注册表', '插件', 'init'],
        'note': 'Index.aboutToAppear 与联机会话构造时调用 init，注册 5 种规则。'
    },
    'core/ai/AiTypes.ets': {
        'layer': '本地 AI', 'role': 'AI 公共类型：AiDifficulty / AiProfile / AiSearchOptions / AiDecision / Rng 与档位参数 aiProfileOf / parseAiDifficulty / resolveAiOptions',
        'tags': ['AiDifficulty', 'AiProfile', 'aiProfileOf', 'parseAiDifficulty', 'resolveAiOptions', 'createRng', 'blunderRate'],
        'note': '四档 EASY/NORMAL/HARD/MASTER：公共深度 1/3/5/8、预算 180/450/1100/2600ms、失误率 0.35/0.10/0.02/0、节点上限 3万~8万；五子棋/跳棋/围棋按分支微调深度（围棋 HARD/MASTER 为 2 层浅搜索）；Rng 为可复现 LCG（同种子同序列），无种子用 Date.now+Math.random。'
    },
    'core/ai/AiEngine.ets': {
        'layer': '本地 AI', 'role': '本地 AI 唯一对外入口：chooseAiMove（分派五棋种 + isLegal 兜底 + try/catch）、listLegalMoves、aiSupportsGame',
        'tags': ['chooseAiMove', 'listLegalMoves', 'aiSupportsGame', 'AiEngine', '本地AI', '兜底校验'],
        'note': 'state 为 null 或非 PLAYING 返回 move=null；先 RuleRegistry.init（幂等）取规则，generateAllMoves 伪合法经 isLegal 过滤得合法列表；候选着法最终再过 isLegal，不合法或异常时回退合法列表首项；扣除合法走法生成耗时后把剩余预算交给各棋种引擎；不引系统 Kit/data/view/viewmodel。'
    },
    'core/ai/NegamaxSearch.ets': {
        'layer': '本地 AI', 'role': '通用搜索框架：negamax + alpha-beta + 迭代加深 + 静态吃子搜索（quiescence，上限 3 层）+ 节点/时间预算中断',
        'tags': ['NegamaxSearch', 'SearchEvaluator', 'alpha-beta', 'quiescence', '迭代加深', 'MATE_SCORE'],
        'note': '象棋/国象/跳棋共用，通过 SearchEvaluator 注入评估/排序/战术判定；每节点查 nodeLimit、每 64 节点查 Date.now 预算，超时置 aborted 丢弃未完成迭代并保留上一完整深度结果；终局 ±(100000-ply) 越快将杀越高，和棋 0；generateAllMoves 伪合法逐着 isLegal 过滤。'
    },
    'core/ai/GomokuAi.ets': {
        'layer': '本地 AI', 'role': '五子棋 AI：邻域候选（距棋子 Chebyshev<=2）+ 9 格线串模式分（成五/活四/冲四/活三/眠三/活二/眠二）+ 攻防综合启发 + negamax/alpha-beta 迭代加深 + 黑棋长连禁手过滤',
        'tags': ['GomokuAi', 'decideGomokuMove', 'GomokuSearch', 'attackScore', 'forbiddenEnabled', '活三', '禁手'],
        'note': '所有档位必走立即成五（黑棋避开禁手）并封堵对手下一步成五；禁手开启时根候选用 GomokuRules.isForbiddenMove 过滤长连/双四/双三/四三全部禁手落点（内部搜索保留长连近似）；空盘取中心，候选限前 36；静态评估为全部 5 窗口权重和；EASY 必杀/必挡之外按 blunderRate 随机次优，NORMAL 起基本不失误。'
    },
    'core/ai/XiangqiAi.ets': {
        'layer': '本地 AI', 'role': '中国象棋 AI：子力（车900 马420 炮450 相/仕200 兵100 将100000 过河+100~200）+ 轻量位置分（车炮控中/马位/兵推进），MVV-LVA 排序，走 NegamaxSearch',
        'tags': ['XiangqiAi', 'decideXiangqiMove', 'XiangqiEvaluator', 'MVV-LVA', '吃子'],
        'note': '棋子编码 side*16+type；吃子优先排序，静态吃子搜索避免送子；EASY 按 blunderRate 随机合法着法；返回前由 AiEngine 统一 isLegal 校验。'
    },
    'core/ai/ChessAi.ets': {
        'layer': '本地 AI', 'role': '国际象棋 AI：子力（P100 N320 B330 R500 Q900 K20000）+ 位置分（中心兵/边兵惩罚/马象中心/兵推进/王留底线），MVV-LVA+升变/易位排序，走 NegamaxSearch',
        'tags': ['ChessAi', 'decideChessMove', 'ChessEvaluator', 'MVV-LVA', '升变', '王车易位'],
        'note': '易位/吃过路兵/升变全由规则层 generateAllMoves + isLegal + applyMove 处理；isTactical 含吃子/过路兵/升变以延伸静态搜索。'
    },
    'core/ai/CheckersAi.ets': {
        'layer': '本地 AI', 'role': '中国跳棋 AI：基于 StarTopology 布局坐标的推进度（距目标角越近越高）+ 进目标角重奖 + 中心控制 + 被堵惩罚，MVV-LVA 无静态延伸的 negamax',
        'tags': ['CheckersAi', 'decideCheckersMove', 'CheckersEvaluator', 'StarTopology', 'MULTI_JUMP'],
        'note': '2 人局为主（0 角→3 角、3 角→0 角），多人按 state.targetCorners 取目标角并以己方分减最强对手分；连跳整步由 generateAllMoves 给出，AI 直接选整步；EASY 高失误率随机合法步。'
    },
    'core/ai/GoAi.ets': {
        'layer': '本地 AI', 'role': '围棋 AI：提子/气/救弱棋/打吃/填眼规避/三四线与星位启发评分；HARD/MASTER 对前 8 候选做 2 层浅搜索（己方得分 - 0.55*对手最佳应对）',
        'tags': ['GoAi', 'decideGoMove', 'GoAnalyzer', 'atari', '提子', 'pass', '浅搜索'],
        'note': 'pass 走法与 VM.passTurn 形状一致（flags 含 MoveFlag.PASS）；上一手对方 pass（consecutivePasses>=1）且无可提子/无己方气<=2 弱棋时选择 pass；空盘取星位（三四线/天元），中盘取邻域<=2；9/13/19 路自适应，候选上限 90，只对合法表内落点评分。'
    },
    'core/anim/MoveEffects.ets': {
        'layer': '核心模型', 'role': '棋局动效纯逻辑：由前后局面 + 最后一手推导落点/移动/被吃提子/五子棋胜线，另导出动效时间常量',
        'tags': ['MoveEffects', 'buildBoardEffect', 'BoardEffect', 'CapturedPiece', 'winLine', 'GOMOKU_WIN_MS', 'EFFECT_MOVE_MS'],
        'note': '不引 @kit/@ohos，仅依赖 core 类型；五子棋沿 4 方向取最长同色连线（≥5，含长连）按一端到另一端排序，且仅当落子方=胜方时返回胜线（禁手判负不再绘制负方黑线）；围棋/移动类提子经 move.captured + 棋盘 diff（排除起点与路径节点、目标格覆盖兜底）；入参 null/越界/长度不一致不抛；时间常量：移动 260、吃子 360、围棋提子 440、五子棋胜利 1560（420 光带 + 680 消散 + 460 余晕）。'
    },
    'core/rules/gomoku/GomokuRules.ets': {
        'layer': '规则引擎', 'role': '五子棋规则：9~19 路、连五判胜、黑棋禁手（长连/三三/四四/四三，近似实现）',
        'tags': ['五子棋', 'GomokuRules', 'maxRunLength', '禁手', 'isForbiddenMove', 'forbiddenEnabled', 'forbiddenType'],
        'note': '已移除 forbiddenEnabledStatic；createInitialState 从 config.forbiddenEnabled 初始化 state.forbiddenEnabled，applyMove 只读 state。批次 1：isForbiddenMove 纯函数（长连≥6；四=一手成五点；活三=一手成活四的近似口径；双四/双三/四三组合），命中任一禁手判黑负白胜，state.forbiddenType 记录类型供 detail；假活三保守漏判。'
    },
    'core/rules/xiangqi/XiangqiRules.ets': {
        'layer': '规则引擎', 'role': '中国象棋规则：9×10、七类棋子、蹩马腿/塞象眼/飞将、将杀/困毙/长将/重复局面',
        'tags': ['象棋', 'XiangqiRules', 'XqPieceType', 'isNodeAttacked', 'isInCheck', 'hasAnyLegalMove', '连续将军'],
        'note': '棋子编码 side*16+type；CONTINUOUS_CHECK_LIMIT=6（长将判负为简化口径，detail/README 已注明，现实规则经待判裁定且含长捉）；60 回合无吃子无兵动判和。'
    },
    'core/rules/chess/ChessRules.ets': {
        'layer': '规则引擎', 'role': '国际象棋规则：8×8、王车易位、吃过路兵、四选一升变、将杀/逼和/子力不足',
        'tags': ['国际象棋', 'ChessRules', 'ChessPieceType', 'genCastling', 'genPawn', 'isSquareAttacked', 'isInsufficientMaterial'],
        'note': 'castlingRights 4 位权限；positionKey 含 side|rights|enPassantTarget 用于三次重复判定（批次 1：ep 目标仅在该吃过路兵真实可行时计入 key，FIDE 9.2.3 口径，epCapturable 纯函数）。'
    },
    'core/rules/go/GoRules.ets': {
        'layer': '规则引擎', 'role': '围棋规则（中国数子法）：9/13/19 路、气/提子/自杀禁着/简单打劫/全局同形禁着/pass 终局 + 死子数子',
        'tags': ['围棋', 'GoRules', 'group', 'koPoint', 'superko', 'computeScore', 'computeScoreWithDead', 'suggestDeadGroups', 'groupAt', '贴目'],
        'note': '连续两次 pass 触发数子（先按 state.deadNodes 或启发式 suggestDeadGroups 移除死子再数，中国规则数子法）；isLegal 内含 superko 全局同形检查（positionHashes 哈希粗筛 + positionHistory 前缀精确比对，pass 记 -1 哨兵对齐，空盘局面种子化）；computeScore(state) 旧签名兼容；computeScoreWithDead/withDeadMarks/groupAt/libertiesOf 为纯函数；列名跳过 I；默认贴目 3.75。'
    },
    'core/rules/checkers/CheckersRules.ets': {
        'layer': '规则引擎', 'role': '中国跳棋规则：2~6 人、单步与 DFS 连跳、10 子全部入对面角获胜',
        'tags': ['跳棋', 'CheckersRules', 'collectJumps', 'MULTI_JUMP', 'isPlayerFinished', '六人局'],
        'note': '棋子编码 side*16+1；连跳每个落点均为可选终点；finishedOrder[0] 0/1/2 映射黑/白/红胜，>=3 保留 DRAW 且 detail 写明获胜玩家与名次。批次 1：2 人局 applyMove 后下一方 generateAllMoves 为空 → 判其负（endReason=blocked/blockedSide，reason=blocked，detail「无子可动判负」）；多人局保持现状。'
    },
    'core/record/MoveRecorder.ets': {
        'layer': '对局记录', 'role': '走法记录生成器（已接入 VM 落子与重放主链路）',
        'tags': ['MoveRecorder', 'append', 'bindRecords', 'pushExisting', 'truncateTo', 'elapsedMs'],
        'note': 'bindRecords 绑定 @Observed VM.moves；append 生成 index/side/notation/timestamp/elapsedMs，重放存档用 pushExisting。'
    },
    'core/record/UndoManager.ets': {
        'layer': '对局记录', 'role': '撤销/重做双栈与配额管理（已接入 VM 撤销/重做主链路；含不扣配额的单步回退供人机撤销）',
        'tags': ['UndoManager', 'bindUndoStack', 'undoStack', 'redoStack', 'canUndo', '配额', 'undoNoQuota'],
        'note': '撤销扣配额，重做不返还；remaining=-1 表示无限；bindUndoStack 共享 vm.moves 消除重复栈；undoNoQuota 撤销一步不扣配额（人机模式两步行撤销的第二手，仍入重做栈保持双栈一致）。'
    },
    'core/replay/ReplayEngine.ets': {
        'layer': '复盘', 'role': '棋谱复盘引擎：一次性重放缓存全部中间状态，游标 O(1) 跳转与 fork 重下',
        'tags': ['ReplayEngine', 'buildStates', 'getStates', 'seek', 'fork', '复盘'],
        'note': 'GameSessionVM.enterReplay 构造快照交给本引擎，getStates 供 getDisplayState/小地图使用，游标统一由引擎维护。'
    },
    'core/net/LanProtocol.ets': {
        'layer': '联机协议', 'role': '局域网协议枚举、消息/载荷类型、JSON 编解码与 ILanTransport 接口',
        'tags': ['LanProtocol', 'LanMessageType', 'JOIN_REJECT', 'UndoPayload', 'ILanTransport', 'HELLO', 'MOVE_ACK', 'SYNC'],
        'note': '主机权威判定，客机发走法请求等 ACK；UndoPayload 带 stateJson、GameOverPayload 带棋种化 status；JSON 行（\\n 分隔）传输。'
    },
    'core/net/JoinTicket.ets': {
        'layer': '联机协议', 'role': '扫码组队邀请码纯逻辑：WYF1| 前缀 + 紧凑 JSON 编解码、字段校验与 GameConfig 转换',
        'tags': ['JoinTicket', 'encodeJoinTicket', 'parseJoinTicket', 'joinTicketToConfig', 'isValidJoinTicketHost', 'WYF1'],
        'note': '仅依赖 core（GameTypes + RuleRegistry），可 Node 单测；parse 对空串/错前缀/截断/缺字段/越界全部返回 null 且不抛；joinTicketToConfig 在 validateConfig 失败时回退棋种默认棋盘。'
    },
    'core/net/LanMatch.ets': {
        'layer': '联机会话', 'role': '权威主机 LanMatchHost、客机 LanMatchClient、单测用 MemoryTransport',
        'tags': ['LanMatchHost', 'LanMatchClient', 'MemoryTransport', 'applyAndBroadcast', 'stateStack', 'UNDO_ACK', 'JOIN_REJECT', 'winStatusOf'],
        'note': '主机保留 stateStack 真正回滚并广播权威 stateJson；满员返回 -1 并发 JOIN_REJECT；认输/终局统一 winStatusOf 映射。批次 1：新增 applyDeadStoneRemoval（围棋数子确认：主机在权威状态上移除死子并写入 GoState.deadNodes，随终局 pass 结算广播，不新增协议字段）。'
    },
    'core/stats/StatsCalculator.ets': {
        'layer': '核心模型', 'role': '本机战绩纯逻辑：MatchStat / GameTypeStat / StatsSummary + summarizeStats 聚合 + matchStatFromRecord 派生',
        'tags': ['StatsCalculator', 'MatchStat', 'StatsSummary', 'summarizeStats', 'matchStatFromRecord', '战绩统计'],
        'note': '只依赖 core（GameTypes + GameRecord），无 I/O 无时间依赖可 Node 单测；winner 0=先手胜 1=后手胜 其余已结束=和棋；平均值只按已结束对局 Math.round，空集安全；filter 非法项不改入参；byGameType 按 GameType 枚举顺序输出 5 项；recent 取 endedAt 倒序前 5。'
    },
    'data/StatsRepo.ets': {
        'layer': '数据持久化', 'role': '本机战绩仓库单例：relationalStore（wanyifang_stats.db）建表 match_stats + 索引，upsert/listAll/summary/removeMatch/clearAll/isAvailable',
        'tags': ['StatsRepo', 'relationalStore', 'RDB', 'SQLite', 'match_stats', 'wanyifang_stats.db', 'backfill', 'stats_meta'],
        'note': 'Index 启动 init(context) 幂等；getRdbStore 只打开一次（openPromise 去重），全程 try/catch 只 hilog 不抛，不可用返回 null 由调用方回退；SQL 全参数化（? 占位）；status 列存稳定整数码（STATUS_CODES 映射 GameStatus）；首次 init 由 RecordRepo.index.json 回填历史对局并以 stats_meta.backfilled 标记仅一次；summary() 内部 listAll + 纯函数 summarizeStats。'
    },
    'data/SettingsStore.ets': {
        'layer': '数据持久化', 'role': '应用设置单例：AppSettings / DEFAULT_SETTINGS + Preferences 持久化',
        'tags': ['SettingsStore', 'Preferences', 'undoLimit', 'boardTheme', 'replaySpeedMs', 'autoSave'],
        'note': 'load(context) 异步读、get() 同步读缓存、update(patch) 局部更新并 flush。'
    },
    'data/RecordRepo.ets': {
        'layer': '数据持久化', 'role': '棋谱文件仓库：index.json 摘要索引 + records/{id}.json 每局独立文件',
        'tags': ['RecordRepo', 'index.json', 'current.json', 'save', 'load', 'rename', 'remove', 'exportText'],
        'note': 'list() 对旧索引缺 gameType 自动回填；current.json 支撑断点续玩。'
    },
    'data/AutoSaveService.ets': {
        'layer': '数据持久化', 'role': '自动保存服务：300ms 防抖节流、flush 落盘、cancel 放弃、finish 归档',
        'tags': ['AutoSaveService', 'debounce', 'schedule', 'flush', 'cancel', 'recoverCurrent'],
        'note': 'flush 同时写 records/{id}.json 与 current.json；finish 额外清除 current 指针。'
    },
    'data/ArchiveService.ets': {
        'layer': '数据持久化', 'role': '存档门面单例：VM<->GameRecord 转换、保存/恢复/自动保存接线 + 战绩库同步（syncStats → StatsRepo.upsertMatch）',
        'tags': ['ArchiveService', 'capture', 'restore', 'saveCurrent', 'scheduleAuto', 'discardCurrent', 'syncStats', 'StatsRepo', 'aiSide', 'aiDifficulty', 'mode=ai'],
        'note': 'Index.aboutToAppear 调用 init(context)；GamePage 注入 autoSaveHook 触发 scheduleAuto；captureActiveJson 供跨设备接续序列化；saveCurrent/scheduleAuto 在 capture 后统一 syncStats（记录进行中 upsert、终局同 id 覆盖；不受 autoSave 开关影响），removeRecord/discardCurrent 同步 StatsRepo.removeMatch，统计失败不影响存档主链路；capture 在人机模式写入 aiSide/aiDifficulty，restore 经 loadFromRecord 恢复人机并续接 AI 调度，syncStats 的 mode 依次取 ai/remote/local。'
    },
    'data/AiRunner.ets': {
        'layer': '本地 AI', 'role': 'AI 异步运行器：@Concurrent aiSearchTask（TaskPool 子线程）+ AiRunner.compute（JSON 入参/出参解析与 GameMove 结构校验）',
        'tags': ['AiRunner', 'aiSearchTask', 'taskpool', 'Concurrent', 'TaskPool', 'JSON序列化', 'AiDecision', '异步'],
        'note': 'aiSearchTask 仅接收一个 JSON 字符串并返回 JSON 字符串，不引用闭包/this/外部可变状态，内部只用入参、局部变量与 import 函数（chooseAiMove/parseAiDifficulty），全程 try/catch 失败返回 {"move":null}；compute 先 JSON.stringify 纯状态/配置再 new taskpool.Task + execute，返回后逐字段校验 move 结构，任何异常或非法结构返回 null（由 VM 兜底/看门狗处理）。'
    },
    'data/FeedbackService.ets': {
        'layer': '数据持久化',         'role': '触觉与短音效反馈单例：vibrator 短震（light/success/error）+ SoundPool 播放 rawfile/feedback 五个 WAV（扫码 2 + 终局 3）',
        'tags': ['FeedbackService', 'vibrator', 'SoundPool', 'hapticLight', 'hapticSuccess', 'hapticError', 'playScanOk', 'playScanErr', 'feedbackResult', 'release'],
        'note': '振动 usage=touch time 型短震（14/36/45+55ms 双震），按设置 vibrationEnabled 开关；音效 STREAM_USAGE_MUSIC 混音模式不强行设音量（遵循媒体音量/静音），按 soundEnabled 开关；SoundPool 懒创建 + load 后复用，加载完 closeRawFdSync，页面销毁 release() 以代数防旧异步回写；全部 try/catch + warnOnce 只记一次 hilog，无振动/音频设备静默降级；需 module.json5 声明 ohos.permission.VIBRATE。批次 2：新增 feedbackResult(context, win|lose|draw) 组合反馈（成功脉冲+上行三音 / 错误双震+下行两音 / 轻触+中性双音），加载 result_win/result_lose/result_draw.wav，release 统一覆盖。'
    },
    'data/LanTransport.ets': {
        'layer': '联机传输', 'role': '真机网络传输：LanDiscovery（UDP 广播发现）+ LanTcpTransport（TCP 行帧通道）',
        'tags': ['LanDiscovery', 'LanTcpTransport', 'LineBuffer', 'UDP', 'TCP', 'bindSocket', '45678'],
        'note': '监听先于 await 注册并补 error 日志；UDP 广播尝试 bindSocket 绑定 WLAN，失败降级；仅需 INTERNET + GET_NETWORK_INFO。'
    },
    'data/QrCodeService.ets': {
        'layer': '联机传输', 'role': '扫码组队平台服务：generateQrPixelMap（ScanKit 生成二维码）+ scanQrCode（系统扫码 UI，可选出参区分取消/失败）+ 相机权限检查/申请/设置引导',
        'tags': ['QrCodeService', 'generateQrPixelMap', 'scanQrCode', 'ScanOutcome', 'ScanCode', 'checkCameraPermission', 'requestCameraPermission', 'openCameraPermissionSetting', 'requestPermissionOnSetting', 'CAMERA'],
        'note': '全部 try/catch + hilog，失败返回 null/false 不抛；仅此文件调用 @kit.ScanKit 生成/扫描 API（GamePage 仅引用 image.PixelMap 类型）；PixelMap 由调用方 release；checkCameraPermission 用 bundleManager.getBundleInfoForSelfSync().appInfo.accessTokenId + checkAccessTokenSync；scanQrCode 保持 Promise<string|null> 兼容，out 出参回填 OK/CANCELLED(错误码 1000500002)/FAILED；requestCameraPermission 先查已有授权；openCameraPermissionSetting 弹 requestPermissionOnSetting（用户拒绝后恢复授权弹窗）返回后复检授权。'
    },
    'view/theme/DesignTokens.ets': {
        'layer': '界面', 'role': '设计令牌：圆角 / 间距 / 动效时长常量 + 按棋种渐变视觉 / 状态胶囊 / 执子方色点纯函数',
        'tags': ['DesignTokens', '设计令牌', 'gameVisual', 'statusTone', 'sideDotColor', '圆角', '动效时长'],
        'note': '颜色型令牌统一使用 resources/base|dark/element/color.json 的成对键；本文件只放布局度量常量与动态纯函数映射，各页面统一引用。'
    },
    'view/pages/HomePage.ets': {
        'layer': '界面', 'role': '首页：渐变背景 + Hero 统计胶囊（可点击）+ Bento 棋种网格（主卡 + 2×2）+ 模式选择 Sheet（本地双人 / 局域网 / 人机对决 + 难度执子配置）+ 本机战绩 Sheet',
        'tags': ['HomePage', 'Bento', 'ModeDialog', 'AiConfigPanel', 'StatsSheet', '本机战绩', 'Sheet', '错峰入场', '统计胶囊', 'SessionCarrier', '条件渲染', '人机对决', 'doStartAi'],
        'note': '弹窗保持 Stack 条件渲染（规避 .overlay() 空节点拦截触摸）；统计胶囊优先 StatsRepo.summary()（async + statToken/disposed 守卫），不可用回退 ArchiveService.listSummaries；点击胶囊打开「本机战绩」Sheet（loading 占位 / 空态「还没有对局，去下一局吧」/ 总览 + 按棋种分布横条 + 最近 5 局），数据在打开时异步加载；ModeDialog 改 Scroll + maxHeight 86% 可滚动，人机卡片点击展开难度（aiDifficultyLabel 四档）与执子（执先手/执后手）配置，doStartAi 调 vm.startAiGame（人类执先 → AI side=1，执后 → AI side=0）。批次 1：五子棋卡片徽标改「黑棋禁手·近似」。'
    },
    'view/pages/GamePage.ets': {
        'layer': '界面',         'role': '对局页：宽/窄屏自适应布局、状态栏、操作栏、棋谱面板、复盘条、小地图停靠、退出确认、终局结算弹窗（含人机思考态与 AI 难度胶囊）',
        'tags': ['GamePage', 'GameContent', 'ActionBar', 'ReplayBar', 'MoveListPanel', 'ExitDialog', 'ResultDialog', 'showResultDialog', 'lastStatus', 'moreMenuItems', '响应式', 'InviteDialog', '邀请二维码', 'onAreaChange', 'minimapUserMoved', 'AI 思考中', 'restartGame', 'cancelAiPending', 'feedbackResult'],
        'note': '600vp 宽屏阈值；注入 autoSaveHook；startAutoPlay 读取 SettingsStore.replaySpeedMs；顶栏保存改为「保存」文字胶囊；操作栏统一次级胶囊 + disabled_bg/disabled_text（无 opacity 压暗）；窄屏棋盘卡面（圆角裁剪 + board_card_border + 阴影）且棋谱面板 layoutWeight(1) 吃余高；onBoardArea 记录棋盘区域、小地图默认停靠棋盘右上角内缩 8vp（用户拖动后仅夹取）；玻璃状态栏 + CheckPill 独立呼吸组件；主机联机条「邀请」弹 InviteDialog，@Watch 关闭/销毁时 release PixelMap；人机模式状态行显示「AI 思考中…」并附「人机 · 档位」胶囊，本地「新局」调 vm.restartGame()，认输按人类 side 提交，aboutToDisappear 调 vm.cancelAiPending() 清理 AI 定时器/令牌。批次 1：新增 ScoringBar（围棋数子确认条：预览得分 + 「点选死子，整组标记/取消」+ 确认数子按钮，宽/窄屏均接入）。批次 2：@ObjectLink @Watch + lastStatus 守卫检测 PLAYING → 非 PLAYING 一次性跃迁，弹出 ResultDialog（棋种/结果徽标、标题与原因、手数/总耗时/模式、战绩提示、再来一局/复盘/返回主页）并调用 FeedbackService.feedbackResult；showResultDialog 由 GamePage 持有，返回键优先关闭。'
    },
    'view/pages/HistoryPage.ets': {
        'layer': '界面', 'role': '历史对局页：按棋种筛选、继续/复盘、重命名、滑动扫选与批量删除',
        'tags': ['HistoryPage', '扫选', 'cacheSweepRects', 'sweepSelectAt', '批量删除', '重命名'],
        'note': '扫选缓存卡片 Y 区间并做 px2vp 换算，避免逐帧 getRectangleById 卡顿；视觉升级为分段胶囊筛选 + 色条卡片 + 空态引导。'
    },
    'view/pages/SettingsPage.ets': {
        'layer': '界面', 'role': '设置页：落子确认、撤销上限、自动保存、主题、音效振动、复盘速度',
        'tags': ['SettingsPage', 'RowToggle', 'RowStepper', 'RowThemePicker', '设置'],
        'note': '修改即时 SettingsStore.update 持久化；分组卡片 + 圆形色点主题选择 + 圆形步进器；恢复默认低饱和描边，完成按钮强调色渐变。'
    },
    'view/pages/LanPage.ets': {
        'layer': '界面', 'role': '局域网大厅：UDP 自动扫描房间、6s 超时剔除、一键开房/加入',
        'tags': ['LanPage', '房间发现', 'startScan', 'prune', 'doHost', 'doJoin', 'doScanJoin', '扫码加入'],
        'note': 'onShown 开启扫描与雷达脉冲定时器，onHidden/aboutToDisappear/stopScan 统一清理；房间 key = hostAddress:port；doScanJoin 走 相机权限 → ScanKit 扫码 → parseJoinTicket → joinTicketToConfig → joinRemote，失败回本页自动恢复扫描；权限被拒弹 AlertDialog「去设置」引导（openCameraPermissionSetting 回来已授权自动续扫）；扫码成功解析通过 feedbackSuccess、解析失败/权限被拒 feedbackError、用户取消静默；aboutToDisappear 释放 FeedbackService。'
    },
    'view/board/BoardView.ets': {
        'layer': '界面', 'role': 'Canvas 棋盘渲染：五棋种绘制、视口缩放平移、点击命中、落子回弹 + 棋局动效',
        'tags': ['BoardView', 'Canvas', 'nodeToWorld', 'worldToScreen', 'handleTap', 'drawStones', 'drawXiangqiPieces', 'drawChessPieces', 'drawCheckersBoard', 'easeOutBack', 'buildBoardEffect', 'syncEffect', 'stateStack', 'drawEffectWin', 'activeEffect', 'drawPlaceRipple'],
        'note': '双指捏合/单指平移/双击 1x<->2x；ctx.translate->scale->translate 视口变换；棋局动效由 MoveEffects.buildBoardEffect 驱动（moves 恰好 +1 且非复盘触发；撤销/新局/复盘/销毁清理）；五子棋胜利 1560ms 光带扫过→胜线棋子依次消散→余晕淡出；围棋提子 440ms ghost+双环；象棋/国象滑行 260ms + 吃子 ghost 360ms；跳棋沿 path 分段跳跃（140ms/段封顶 420ms）；飞行/胜线期间隐藏真实棋子由特效层接管；与合法落点呼吸/将军光环共用单帧循环，aboutToDisappear 清理。批次 1：围棋数子确认阶段（vm.scoringActive）死子组半透明绘制（alpha 0.35）。批次 2：syncEffect 优先从 vm.stateStack 栈顶读取走法前局面（本地/联机双路径，栈不可用时回退内部快照）；effectRelevant 纳入 place，落子动画 360ms 双层扩散涟漪 + 落点光晕（颜色随主题/执子方区分），不新增定时器。'
    },
    'view/board/MinimapView.ets': {
        'layer': '界面', 'role': '小地图悬浮窗：全盘缩略、强调色视口框与 L 形角标、指哪看哪、标题栏可拖动',
        'tags': ['MinimapView', 'locate', 'mapDragStart', 'centerViewportOn', 'clampPos', '视口', 'onUserMove', '玻璃卡片'],
        'note': 'MinimapView 140×174 圆角 16 紧凑玻璃卡片：移除左侧蓝色把手 GRIP_W 与红框；标题行小圆点 + 「小地图」 + 28vp 关闭热区；画布手绘木色缩略 + 轻遮罩 + 强调色视口描边与四角 L 标；子手势优先（画布拖动改视口、标题栏/卡片拖动移窗并回调 onUserMove）；draw 读 vm.getDisplayState() 跟随复盘；导出 MINIMAP_W/MINIMAP_H 供 GamePage 停靠夹取。'
    },
}

CONCEPTS = [
    {'name': '人机对决调度（本地 AI 接入）', 'desc': 'HomePage 人机配置 → vm.startAiGame 设 aiEnabled/aiSide/aiDifficulty → scheduleAiMoveIfNeeded（令牌 + 拟人延迟 + 看门狗）→ AiRunner.compute 经 TaskPool @Concurrent aiSearchTask 子线程 chooseAiMove → 回主线程校验令牌/局面/isLegal → commitMove 复用主链路 → 人类落子后再次调度；存档写 aiSide/aiDifficulty，restore 恢复续玩，战绩 mode=ai',
     'files': ['view/pages/HomePage.ets', 'viewmodel/GameSessionVM.ets', 'data/AiRunner.ets', 'core/ai/AiEngine.ets', 'core/ai/AiTypes.ets', 'data/ArchiveService.ets']},
    {'name': '启动与路由', 'desc': 'UIAbility 加载 Index → 初始化规则/设置/存档/战绩库 → Navigation 栈路由 4 个子页',
     'files': ['entryability/EntryAbility.ets', 'pages/Index.ets', 'view/pages/HomePage.ets']},
    {'name': '本机战绩与扫码反馈', 'desc': 'ArchiveService.capture 后 syncStats → StatsRepo.upsertMatch（relationalStore）→ HomePage StatsSheet 展示；LanPage 扫码反馈走 FeedbackService（vibrator + SoundPool），权限拒绝引导去设置',
     'files': ['core/stats/StatsCalculator.ets', 'data/StatsRepo.ets', 'data/ArchiveService.ets', 'data/FeedbackService.ets', 'view/pages/HomePage.ets', 'data/QrCodeService.ets']},
    {'name': '棋局动效', 'desc': 'VM commitMove/syncRemoteState 先备齐 stateStack 走法前局面与 moves/lastMoveNode 再赋 state → @Watch 同步 BoardView.syncEffect 优先取 stateStack 栈顶 → core/anim/MoveEffects.buildBoardEffect 推导 place/move/capture/win → 单帧循环绘制落子光晕涟漪、光带、滑行、ghost 消散（撤销/新局/复盘/销毁立即清理，不改游戏状态）',
     'files': ['core/anim/MoveEffects.ets', 'view/board/BoardView.ets', 'viewmodel/GameSessionVM.ets']},
    {'name': '终局结算与反馈', 'desc': 'VM 终局状态跃迁（commitMove/resign/confirmScoring/onGameOver）→ GameContent @Watch + lastStatus 守卫一次性弹出 ResultDialog 并调 FeedbackService.feedbackResult（win/lose/draw 震动 + SoundPool 短音效）→ 再来一局（clearCurrentGame + restartGame）/ 复盘（enterReplay）/ 返回主页（战绩已自动入库）',
     'files': ['view/pages/GamePage.ets', 'viewmodel/GameSessionVM.ets', 'data/FeedbackService.ets', 'data/ArchiveService.ets']},
    {'name': '本地 AI 对弈', 'desc': 'chooseAiMove → RuleRegistry 规则 → 按棋种分派（五子棋模式分搜索 / 象棋国象 negamax+alpha-beta+quiescence / 跳棋推进度搜索 / 围棋启发+2层浅搜索）→ isLegal 最终校验与兜底；纯离线、不依赖系统 Kit',
     'files': ['core/ai/AiEngine.ets', 'core/ai/AiTypes.ets', 'core/ai/NegamaxSearch.ets', 'core/ai/GomokuAi.ets', 'core/ai/XiangqiAi.ets', 'core/ai/ChessAi.ets', 'core/ai/CheckersAi.ets', 'core/ai/GoAi.ets']},
    {'name': '落子主链路', 'desc': 'BoardView.handleTap 命中节点 → VM.onTapNode → tryMove/tryPlace → rules.isLegal → commitMove → applyMove → @Observed 刷新 Canvas',
     'files': ['view/board/BoardView.ets', 'viewmodel/GameSessionVM.ets', 'core/rules/IGameRules.ets']},
    {'name': '新增棋种', 'desc': '实现 GameRules<S> + 可选拓扑 → 在 RuleRegistry.init 注册 → GameType 枚举与首页卡片补充说明',
     'files': ['core/rules/IGameRules.ets', 'core/rules/RuleRegistry.ets', 'core/model/GameTypes.ets']},
    {'name': '坐标与拓扑', 'desc': 'node 编号统一索引 board 数组，IBoardTopology 提供归一化布局、邻接、跳跃、成线与角成员',
     'files': ['core/topology/IBoardTopology.ets', 'core/topology/RectTopology.ets', 'core/topology/StarTopology.ets']},
    {'name': '撤销/重做/复盘', 'desc': 'VM 委托 MoveRecorder/UndoManager/ReplayEngine 维护 moves/配额/重做栈/复盘状态缓存，公开字段保持 @Observed 兼容；撤销扣配额，重做不返还',
     'files': ['viewmodel/GameSessionVM.ets', 'view/pages/GamePage.ets', 'core/record/MoveRecorder.ets', 'core/record/UndoManager.ets', 'core/replay/ReplayEngine.ets']},
    {'name': '存档与自动保存', 'desc': 'VM.autoSaveHook → ArchiveService.scheduleAuto → AutoSaveService 300ms 防抖 → RecordRepo 写 index.json/records/{id}.json/current.json',
     'files': ['data/ArchiveService.ets', 'data/AutoSaveService.ets', 'data/RecordRepo.ets', 'backup/BackupExtension.ets']},
    {'name': '局域网联机', 'desc': 'LanPage UDP 发现房间 / 扫码加入（QrCodeService + JoinTicket）→ VM.startRemoteHost/joinRemote → TCP 行帧 → LanMatchHost 权威校验广播 / Client 等 ACK；主机联机条弹出邀请二维码',
     'files': ['view/pages/LanPage.ets', 'data/LanTransport.ets', 'core/net/LanProtocol.ets', 'core/net/LanMatch.ets', 'core/net/JoinTicket.ets', 'data/QrCodeService.ets']},
    {'name': '视口与小地图', 'desc': 'VM 持有 viewScale/viewOffsetX/Y 并按棋种记忆；BoardView 手势更新视口；MinimapView 联动定位',
     'files': ['viewmodel/GameSessionVM.ets', 'view/board/BoardView.ets', 'view/board/MinimapView.ets']},
    {'name': '设置持久化', 'desc': 'SettingsPage 修改 → SettingsStore.update → Preferences(boardgames_settings)；VM 在 HomePage/LanPage 创建时注入',
     'files': ['data/SettingsStore.ets', 'view/pages/SettingsPage.ets']},
]

DEBTS_RESOLVED = [
    {'title': '跨设备接续未闭环（已修复）', 'where': 'entryability/EntryAbility.ets, pages/Index.ets, data/ArchiveService.ets',
     'detail': 'module.json5 开启 continuable/launchType=standard；onContinue 序列化当前 GameRecord 并关闭系统页面栈恢复，无对局 REJECT；onCreate/onNewWant 仅 CONTINUATION 写 continueRecord；Index async await 设置后消费并恢复路由；实现 onWindowStageRestore。'},
    {'title': '核心工具类未被 VM 使用（已修复）', 'where': 'viewmodel/GameSessionVM.ets, core/record/*, core/replay/*',
     'detail': 'VM 通过 bindRecords/bindUndoStack 与委托 canUndo/undo/redo/enterReplay/replay* 将三个工具类接入真实主链路，保留 moves/stateStack/replayCursor 兼容。'},
    {'title': '五子棋禁手开关为进程级静态量（已修复）', 'where': 'core/rules/gomoku/GomokuRules.ets, core/model/GameState.ets',
     'detail': '删除 forbiddenEnabledStatic；config.forbiddenEnabled 初始化 GomokuState.forbiddenEnabled 并随 applyMove 传递，规则层只读 state。'},
    {'title': '复盘自动播放速度设置未生效（已修复）', 'where': 'view/pages/GamePage.ets',
     'detail': 'startAutoPlay 读取 SettingsStore.getInstance().get().replaySpeedMs，Index.aboutToAppear 已 await load(ctx)。'},
    {'title': '联机悔棋为空实现（已修复）', 'where': 'core/net/LanMatch.ets, core/net/LanProtocol.ets',
     'detail': '主机保留 stateStack，undoOneStep 恢复前局面、清 finished、广播带权威 stateJson 的 UNDO_ACK；handleUndoRequest 仅成功时扣配额，客机解析 stateJson 并 onStateUpdated。'},
    {'title': '联机座位满员判断失效（已修复）', 'where': 'core/net/LanMatch.ets',
     'detail': 'allocateSeat 满员返回 -1；HELLO 收到负座位发送 JOIN_REJECT，客户端 onNotice 呈现「房间已满」。'},
    {'title': '联机认输胜方状态枚举未棋种化（已修复）', 'where': 'core/model/GameTypes.ets, core/net/LanMatch.ets',
     'detail': '抽公共 winStatusOf(gameType, winner) 供 VM/主机/客机共用；GameOverPayload 带 status，多人跳棋认输按 finishedOrder/未认输座位判定。'},
    {'title': '小地图复盘不跟随游标（已修复）', 'where': 'view/board/MinimapView.ets',
     'detail': 'draw() 读取 vm.getDisplayState()，与 BoardView 复盘游标同步。'},
    {'title': '跳棋 3 人以上胜利用和棋占位（已修复）', 'where': 'core/rules/checkers/CheckersRules.ets',
     'detail': 'finishedOrder[0] 0/1/2 映射 BLACK_WIN/WHITE_WIN/RED_WIN，>=3 保留 DRAW；getResult.detail 写明获胜玩家与完整名次。'},
    {'title': '官方备份配置偏差（已修复）', 'where': 'entry/src/main/resources/base/profile/backup_config.json, module.json5, backup/BackupExtension.ets',
     'detail': '新增 backup_config.json（el2 preferences/files，fullBackupOnly=false）；metadata 改为 $profile:backup_config；Kit 导入 + 零拷贝空实现。'},
    {'title': 'LanTransport 网络稳健性（已修复）', 'where': 'data/LanTransport.ets',
     'detail': 'on(message/connect) 先于 await 注册，补 on(error) 日志；UDP 广播尝试 bindSocket 绑定 WLAN 并降级；修正 DISTRIBUTED_DATASYNC 误导注释。'},
]

DEBTS = [
    {'title': '跨设备接续真机条件与体积上限（剩余风险）', 'where': 'entryability/EntryAbility.ets',
     'detail': '需同华为账号、WLAN+蓝牙、开启接续；wantParam 超 100KB 返回 REJECT，后续大棋谱需改走 distributedDataObject 并动态申请 DISTRIBUTED_DATASYNC。'},
    {'title': '多人联机传输与名次展示（剩余风险）', 'where': 'data/LanTransport.ets, view/board/BoardView.ets',
     'detail': '当前 TCP 实现面向双人对局，3+ 人房间需扩展多连接路由；跳棋多人名次目前体现在结果文案，UI 未做独立排行榜。'},
    {'title': '网络与复盘体验优化（剩余风险）', 'where': 'data/LanTransport.ets, view/pages/GamePage.ets',
     'detail': 'UDP 周期广播与 socket 操作仍在 UI 线程，建议后续移入 Worker/taskpool；复盘自动播放中修改速度需重启定时器才生效。'},
]

CONFIG_FILES = [
    ('AppScope/app.json5', '应用级配置：bundleName=com.ruoan.wanyifang，版本 1.0.0'),
    ('entry/src/main/module.json5', '模块配置：EntryAbility、BackupExtension、INTERNET/GET_NETWORK_INFO 权限、phone/tablet/2in1'),
    ('entry/src/main/resources/base/profile/main_pages.json', '页面路由表：仅 pages/Index（其余由 Navigation 管理）'),
    ('entry/src/main/resources/base/profile/backup_config.json', '系统备份范围：el2/base/preferences 与 files，fullBackupOnly=false'),
    ('oh-package.json5', '工程依赖：@ohos/hypium 1.0.19、@ohos/hamock 1.0.0'),
    ('build-profile.json5', 'HarmonyOS 构建配置（API 23 / modelVersion 26.0.1）'),
]

# ---------------------------------------------------------------------------
# 解析
# ---------------------------------------------------------------------------
TOP_DECL = re.compile(
    r'^(?:(?:export|default|public|private|protected|static|readonly|async|abstract|override|declare)\s+)*'
    r'(class|interface|enum|struct|type|const|function)\s+([A-Za-z_$][\w$]*)'
)
METHOD_DECL = re.compile(
    r'^(\s{2})(?:(?:public|private|protected|static|readonly|async|override|get|set)\s+)*'
    r'([A-Za-z_$][\w$]*)\s*\([^)]*\)\s*(?::[^{]+)?\{'
)
IMPORT_RE = re.compile(r"from\s+['\"](\.\.?/[^'\"]+)['\"]")
KEYWORDS = {'if', 'for', 'while', 'switch', 'catch', 'return', 'else', 'do', 'with', 'new', 'typeof'}
ROLE_KEYS = {k[:-4] if k.endswith('.ets') else k for k in ROLES}


def collect_ets_files():
    result = []
    for dirpath, _, filenames in os.walk(SRC):
        for fn in filenames:
            if fn.endswith('.ets'):
                full = os.path.join(dirpath, fn)
                rel = os.path.relpath(full, SRC).replace('\\', '/')
                result.append((rel, full))
    return sorted(result)


def parse_symbols(lines):
    """提取顶层声明与类/组件内方法、生命周期、Builder。"""
    symbols = []
    in_comment = False
    for i, line in enumerate(lines, 1):
        s = line.strip()
        if s.startswith('/*'):
            in_comment = True
        if in_comment:
            if '*/' in s:
                in_comment = False
            continue
        if s.startswith('//') or s.startswith('*'):
            continue
        m = TOP_DECL.match(line)
        if m:
            symbols.append({'name': m.group(2), 'kind': m.group(1), 'line': i})
            continue
        m = METHOD_DECL.match(line)
        if m:
            indent, name = len(m.group(1)), m.group(2)
            if name not in KEYWORDS and not name.startswith('@'):
                kind = 'builder' if any('@Builder' in l for l in lines[max(0, i - 3):i]) else 'method'
                symbols.append({'name': name, 'kind': kind, 'line': i, 'indent': indent})
    # 去重（同名同位置）
    seen = set()
    out = []
    for sym in symbols:
        k = (sym['name'], sym['line'])
        if k not in seen:
            seen.add(k)
            sym.pop('indent', None)
            out.append(sym)
    return out


def parse_imports(rel, lines):
    deps = []
    base_dir = os.path.dirname(rel)
    for line in lines:
        for m in IMPORT_RE.finditer(line):
            target = os.path.normpath(os.path.join(base_dir, m.group(1))).replace('\\', '/')
            if target.endswith('.ets'):
                target = target[:-4]
            if target in ROLE_KEYS:
                deps.append(target + '.ets')
    return sorted(set(deps))


def main():
    files = []
    rel_to_entry = {}
    for rel, full in collect_ets_files():
        with open(full, 'r', encoding='utf-8') as f:
            lines = [l.rstrip('\r\n') for l in f]
        meta = ROLES.get(rel, {'layer': '未知', 'role': '', 'tags': [], 'note': ''})
        symbols = parse_symbols(lines)
        imports = parse_imports(rel, lines)
        entry = {
            'path': rel,
            'layer': meta['layer'],
            'role': meta['role'],
            'tags': meta['tags'],
            'note': meta['note'],
            'linesCount': len(lines),
            'symbols': symbols,
            'imports': imports,
            'usedBy': [],
            'lines': lines,
        }
        files.append(entry)
        rel_to_entry[rel] = entry

    for e in files:
        for dep in e['imports']:
            if dep in rel_to_entry:
                rel_to_entry[dep]['usedBy'].append(e['path'])

    layers = sorted(set(e['layer'] for e in files))
    data = {
        'project': '万弈坊 · 鸿蒙原生五棋合一',
        'bundleName': 'com.ruoan.wanyifang',
        'root': 'entry/src/main/ets',
        'stats': {
            'files': len(files),
            'lines': sum(e['linesCount'] for e in files),
            'symbols': sum(len(e['symbols']) for e in files),
            'layers': len(layers),
        },
        'layers': layers,
        'files': files,
        'concepts': CONCEPTS,
        'debts': DEBTS,
        'resolvedDebts': DEBTS_RESOLVED,
        'configFiles': [{'path': p, 'role': r} for p, r in CONFIG_FILES],
    }

    with open(os.path.join(OUT, 'index.json'), 'w', encoding='utf-8') as f:
        json.dump(data, f, ensure_ascii=False, indent=2)

    write_markdown(data)
    write_html(data)
    print('OK files=%d lines=%d symbols=%d' % (
        data['stats']['files'], data['stats']['lines'], data['stats']['symbols']))


def write_markdown(data):
    out = []
    add = out.append
    add('# 万弈坊 · 代码索引与架构说明')
    add('')
    add('> 鸿蒙原生（ArkTS / API 23+）五棋合一应用：`com.ruoan.wanyifang`')
    add('> 自动生成索引：`index.json`（机器可读）、`code-index.html`（浏览器离线检索）')
    add('')
    add('## 1. 总览')
    add('')
    add('| 指标 | 数值 |')
    add('| --- | --- |')
    add('| 业务源码文件 | %d |' % data['stats']['files'])
    add('| 源码总行数 | %d |' % data['stats']['lines'])
    add('| 提取符号数 | %d |' % data['stats']['symbols'])
    add('| 分层数 | %d |' % data['stats']['layers'])
    add('')
    add('五种棋：五子棋 / 中国象棋 / 国际象棋 / 围棋（中国数子法）/ 中国跳棋（2~6 人）；')
    add('支持本地双人同屏、局域网 TCP 对战、棋谱存档与自动保存、复盘、悔棋/重做、视口缩放与小地图、系统云备份。')
    add('')
    add('## 2. 目录结构')
    add('')
    add('```text')
    add('entry/src/main/ets/')
    add('├── entryability/EntryAbility.ets     UIAbility 入口 + 跨设备接续')
    add('├── backup/BackupExtension.ets        系统云备份/恢复')
    add('├── pages/Index.ets                   @Entry 容器 + Navigation 路由表')
    add('├── core/                             纯逻辑层（无 UI/系统 API 依赖）')
    add('│   ├── model/                        枚举、状态、走法、棋谱')
    add('│   ├── topology/                     IBoardTopology / RectTopology / StarTopology')
    add('│   ├── rules/                        IGameRules / RuleRegistry + 5 个棋种实现')
    add('│   ├── record/                       MoveRecorder / UndoManager')
    add('│   ├── replay/                       ReplayEngine')
    add('│   └── net/                          LanProtocol / LanMatch（权威主机+客机）')
    add('├── data/                             持久化与真机传输')
    add('│   ├── SettingsStore / RecordRepo / AutoSaveService / ArchiveService')
    add('│   └── LanTransport                  UDP 房间发现 + TCP 行帧')
    add('├── viewmodel/                        GameSessionVM（会话中枢）+ SessionCarrier')
    add('└── view/')
    add('    ├── pages/                        Home / Game / History / Settings / Lan')
    add('    └── board/                        BoardView / MinimapView（Canvas 渲染）')
    add('```')
    add('')
    add('### 2.1 配置与资源')
    add('')
    for c in data['configFiles']:
        add('- `%s` — %s' % (c['path'], c['role']))
    add('')
    add('## 3. 分层与依赖规则')
    add('')
    add('```text')
    add('view/pages, view/board  ──►  viewmodel/GameSessionVM  ──►  core/rules (RuleRegistry)')
    add('        │                            │                      └──►  core/topology')
    add('        │                            ├──►  data/ArchiveService ──► RecordRepo / AutoSaveService')
    add('        │                            └──►  data/LanTransport ──► core/net/LanMatch')
    add('        └──────────────────────────►  data/SettingsStore')
    add('```')
    add('')
    add('- **core 层为纯逻辑契约**：规则引擎只依赖 `BaseGameState` / `GameMove` / `IBoardTopology`，`applyMove` 约定返回新状态不改入参。')
    add('- **插件化扩展**：`RuleRegistry.init()` 注册 5 个 `GameRules` 实现；新增棋种只需实现接口 + 注册，UI 与记录层零改动。')
    add('- **VM 是唯一交互中枢**：`@Observed GameSessionVM` 被 `BoardView` / `MinimapView` / `GameContent` 以 `@ObjectLink` 观察。')
    add('')
    add('## 4. 关键业务链路')
    add('')
    for i, c in enumerate(data['concepts'], 1):
        add('### 4.%d %s' % (i, c['name']))
        add('')
        add(c['desc'])
        add('')
        add('入口文件：' + '、'.join('`%s`' % f for f in c['files']))
        add('')
    add('## 5. 文件索引与符号速查')
    add('')
    for layer in data['layers']:
        group = [e for e in data['files'] if e['layer'] == layer]
        add('### %s（%d）' % (layer, len(group)))
        add('')
        add('| 文件 | 行数 | 职责 | 主要符号 |')
        add('| --- | ---: | --- | --- |')
        for e in group:
            top = [s['name'] for s in e['symbols'] if s['kind'] in ('class', 'interface', 'enum', 'struct', 'function', 'const')]
            meth = [s['name'] for s in e['symbols'] if s['kind'] in ('method', 'builder')]
            syms = ', '.join('`%s`' % s for s in (top[:3] + meth[:5]))
            add('| `%s` | %d | %s | %s |' % (e['path'], e['linesCount'], e['role'], syms))
        add('')
    add('## 6. 已知技术债 / 剩余风险')
    add('')
    for i, d in enumerate(data['debts'], 1):
        add('%d. **%s**（`%s`）— %s' % (i, d['title'], d['where'], d['detail']))
    add('')
    add('### 已闭环项（原 9 处待闭环点 + 官方配置修正）')
    add('')
    for i, d in enumerate(data['resolvedDebts'], 1):
        add('%d. **%s**（`%s`）— %s' % (i, d['title'], d['where'], d['detail']))
    add('')
    add('---')
    add('')
    add('检索方式：打开同目录 `code-index.html`（离线全文/符号检索），或检索 `index.json` 中的 `files[].symbols` 与 `files[].lines`。')
    with open(os.path.join(OUT, 'CODE_INDEX.md'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(out) + '\n')


def write_html(data):
    payload = json.dumps(data, ensure_ascii=False, separators=(',', ':')).replace('</', '<\\/')
    html = r'''<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>万弈坊 · 代码索引检索</title>
<style>
:root{
  --bg:#0e1117; --panel:#151a23; --panel2:#1b222e; --line:#2a3342;
  --text:#e6edf3; --muted:#8b98a9; --dim:#647084;
  --accent:#5aa9ff; --accent-bg:#1c334d; --green:#4ec9a0; --amber:#e3b341; --purple:#c792ea;
  --code:#0b0e14; --hit:#4a3b12; --hit-text:#ffd76a;
}
*{box-sizing:border-box}
html,body{margin:0;height:100%;background:var(--bg);color:var(--text);
  font-family:"PingFang SC","Microsoft YaHei",-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;font-size:14px}
button,input{font:inherit;color:inherit}
.app{display:flex;flex-direction:column;height:100vh}
header{padding:12px 18px;background:var(--panel);border-bottom:1px solid var(--line);display:flex;gap:16px;align-items:center;flex-wrap:wrap}
.brand{font-size:16px;font-weight:700;letter-spacing:.3px;white-space:nowrap}
.brand span{color:var(--accent)}
.stat{color:var(--muted);font-size:12px;white-space:nowrap}
.search-wrap{flex:1;min-width:220px;position:relative}
#q{width:100%;padding:9px 12px 9px 34px;border-radius:8px;border:1px solid var(--line);
  background:var(--code);outline:none;font-size:13px}
#q:focus{border-color:var(--accent);box-shadow:0 0 0 2px rgba(90,169,255,.15)}
.search-icon{position:absolute;left:11px;top:50%;transform:translateY(-50%);color:var(--dim);font-size:14px}
.kbd{position:absolute;right:10px;top:50%;transform:translateY(-50%);color:var(--dim);font-size:11px;
  border:1px solid var(--line);border-radius:4px;padding:1px 5px}
.chips{display:flex;gap:6px;flex-wrap:wrap;padding:8px 18px;background:var(--panel);border-bottom:1px solid var(--line)}
.chip{padding:4px 11px;border-radius:14px;border:1px solid var(--line);background:transparent;
  color:var(--muted);cursor:pointer;font-size:12px;white-space:nowrap}
.chip:hover{color:var(--text);border-color:var(--accent)}
.chip.on{background:var(--accent-bg);border-color:var(--accent);color:var(--accent)}
.tabs{display:flex;gap:6px;margin-left:auto}
.main{display:flex;flex:1;min-height:0}
.side{width:340px;min-width:260px;border-right:1px solid var(--line);background:var(--panel);
  display:flex;flex-direction:column;overflow:hidden}
.side-title{padding:9px 14px;color:var(--muted);font-size:12px;border-bottom:1px solid var(--line);
  display:flex;justify-content:space-between}
.list{overflow:auto;flex:1}
.item{padding:9px 14px;border-bottom:1px solid rgba(42,51,66,.55);cursor:pointer}
.item:hover{background:var(--panel2)}
.item.on{background:var(--accent-bg);border-left:3px solid var(--accent);padding-left:11px}
.item-name{font-family:"Cascadia Code",Consolas,monospace;font-size:12.5px;color:var(--text);word-break:break-all}
.item-dir{color:var(--dim);font-size:11px;margin-bottom:2px}
.item-role{color:var(--muted);font-size:11.5px;margin-top:3px;line-height:1.45;
  display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden}
.item-meta{display:flex;gap:8px;margin-top:4px;font-size:10.5px;color:var(--dim)}
.badge{background:var(--panel2);border:1px solid var(--line);border-radius:4px;padding:0 5px}
.hitcount{color:var(--amber)}
.detail{flex:1;overflow:auto;padding:20px 24px}
.crumb{color:var(--muted);font-size:12px;font-family:Consolas,monospace;word-break:break-all}
h1{font-size:20px;margin:6px 0 10px;font-family:Consolas,"Microsoft YaHei",monospace}
.role{font-size:14px;line-height:1.7;color:var(--text);margin:0 0 8px}
.note{font-size:12.5px;color:var(--muted);line-height:1.65;border-left:2px solid var(--accent);
  padding:4px 10px;background:var(--panel);margin:10px 0 14px}
.tags{display:flex;gap:6px;flex-wrap:wrap;margin-bottom:16px}
.tag{font-size:11px;padding:2px 8px;border-radius:10px;background:var(--panel2);color:var(--accent);border:1px solid var(--line)}
.sec{margin:18px 0 8px;font-size:12px;letter-spacing:.5px;color:var(--muted);text-transform:uppercase;
  border-bottom:1px solid var(--line);padding-bottom:5px;display:flex;justify-content:space-between;align-items:center}
.sec-tip{font-size:11px;color:var(--dim);text-transform:none;letter-spacing:0}
.sym-grid{display:flex;flex-wrap:wrap;gap:6px}
.sym{font-family:Consolas,monospace;font-size:11.5px;padding:3px 8px;border-radius:5px;
  background:var(--panel2);border:1px solid var(--line);cursor:pointer}
.sym:hover{border-color:var(--accent);color:var(--accent)}
.sym .k{color:var(--purple);font-size:10px;margin-right:5px}
.dep{font-family:Consolas,monospace;font-size:11.5px;color:var(--green);cursor:pointer;margin:2px 6px 2px 0;display:inline-block}
.dep:hover{text-decoration:underline}
.code{background:var(--code);border:1px solid var(--line);border-radius:8px;overflow:auto;max-height:60vh;font-family:Consolas,"Cascadia Code",monospace;font-size:12px;line-height:1.55}
.cl{display:flex;white-space:pre;padding:0 10px}
.cl:hover{background:rgba(90,169,255,.06)}
.cl.hit{background:var(--hit);color:var(--hit-text)}
.ln{color:var(--dim);width:44px;min-width:44px;text-align:right;padding-right:12px;user-select:none}
.cmt{color:#6a7b8f}
.caption{color:var(--muted);font-size:12.5px;line-height:1.7;margin:8px 0}
.concept{background:var(--panel);border:1px solid var(--line);border-radius:8px;padding:12px 14px;margin-bottom:10px}
.concept h3{margin:0 0 6px;font-size:14px;color:var(--accent)}
.concept p{margin:0 0 8px;color:var(--muted);font-size:12.5px;line-height:1.6}
.debt{background:var(--panel);border:1px solid var(--line);border-left:3px solid var(--amber);
  border-radius:6px;padding:10px 13px;margin-bottom:9px}
.debt b{color:var(--amber);font-size:13px}
.debt code{color:var(--green);font-family:Consolas,monospace;font-size:11.5px}
.debt p{margin:5px 0 0;color:var(--muted);font-size:12.5px;line-height:1.6}
.empty{color:var(--dim);text-align:center;padding:40px 20px;font-size:13px}
mark{background:var(--hit);color:var(--hit-text);border-radius:2px;padding:0 1px}
::-webkit-scrollbar{width:8px;height:8px}
::-webkit-scrollbar-thumb{background:#2c3646;border-radius:4px}
::-webkit-scrollbar-track{background:transparent}
</style>
</head>
<body>
<div class="app">
<header>
  <div class="brand">⚫ 万弈坊 <span>代码索引</span></div>
  <div class="stat" id="stat"></div>
  <div class="search-wrap">
    <span class="search-icon">⌕</span>
    <input id="q" placeholder="搜索文件、职责、标签、符号名或源码内容（空格分隔多关键词）" autocomplete="off">
    <span class="kbd">/</span>
  </div>
</header>
<div class="chips">
  <button class="chip on" data-layer="全部">全部</button>
  <span id="layerChips" style="display:contents"></span>
  <div class="tabs">
    <button class="chip on" data-tab="files">文件索引</button>
    <button class="chip" data-tab="symbols">符号检索</button>
    <button class="chip" data-tab="concepts">业务链路</button>
    <button class="chip" data-tab="debts">技术债</button>
  </div>
</div>
<div class="main">
  <div class="side">
    <div class="side-title"><span id="listTitle">文件列表</span><span id="listCount"></span></div>
    <div class="list" id="list"></div>
  </div>
  <div class="detail" id="detail"></div>
</div>
</div>
<script>
const DATA = __PAYLOAD__;
const $ = s => document.querySelector(s);
const esc = s => String(s).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]));
let state = {layer:'全部', tab:'files', selected:DATA.files[0].path, query:''};

$('#stat').textContent = `${DATA.stats.files} 文件 · ${DATA.stats.lines} 行 · ${DATA.stats.symbols} 符号`;
DATA.layers.forEach(l => {
  const b = document.createElement('button');
  b.className = 'chip'; b.dataset.layer = l; b.textContent = l;
  $('#layerChips').appendChild(b);
});

function terms(){ return state.query.trim().toLowerCase().split(/\s+/).filter(Boolean); }

function fileMatches(f, ts){
  if(!ts.length) return {ok:true, lines:[], syms:[]};
  const hay = (f.path + ' ' + f.role + ' ' + f.tags.join(' ') + ' ' + f.note + ' ' +
    f.symbols.map(s=>s.name).join(' ')).toLowerCase();
  if(ts.every(t=>hay.includes(t))){
    const hitLines = [];
    f.lines.forEach((l,i)=>{ if(ts.every(t=>l.toLowerCase().includes(t))) hitLines.push(i+1); });
    return {ok:true, lines:hitLines.slice(0,40), syms:f.symbols.filter(s=>ts.every(t=>s.name.toLowerCase().includes(t)))};
  }
  const hitLines = [];
  f.lines.forEach((l,i)=>{ if(ts.every(t=>l.toLowerCase().includes(t))) hitLines.push(i+1); });
  if(hitLines.length) return {ok:true, lines:hitLines.slice(0,40), syms:[]};
  return {ok:false, lines:[], syms:[]};
}

function renderChips(){
  document.querySelectorAll('.chip[data-layer]').forEach(b=>b.classList.toggle('on',b.dataset.layer===state.layer));
  document.querySelectorAll('.chip[data-tab]').forEach(b=>b.classList.toggle('on',b.dataset.tab===state.tab));
}

function renderList(){
  const ts = terms();
  $('#listTitle').textContent = {files:'文件索引',symbols:'符号检索',concepts:'业务链路',debts:'技术债'}[state.tab];
  let html = '';
  if(state.tab==='files'){
    const rows = DATA.files.filter(f=>(state.layer==='全部'||f.layer===state.layer)).map(f=>({f,m:fileMatches(f,ts)}))
      .filter(x=>x.m.ok);
    $('#listCount').textContent = rows.length + ' / ' + DATA.files.length;
    if(!rows.length){ $('#list').innerHTML='<div class="empty">没有匹配的文件</div>'; return; }
    html = rows.map(({f,m})=>{
      const dir = f.path.split('/').slice(0,-1).join('/');
      const name = f.path.split('/').pop();
      const hits = m.lines.length ? `<span class="hitcount">${m.lines.length} 行命中</span>` : '';
      return `<div class="item ${f.path===state.selected?'on':''}" data-open="${esc(f.path)}">
        <div class="item-dir">${esc(dir)}</div>
        <div class="item-name">${esc(name)}</div>
        <div class="item-role">${esc(f.role)}</div>
        <div class="item-meta"><span class="badge">${esc(f.layer)}</span><span>${f.linesCount} 行</span><span>${f.symbols.length} 符号</span>${hits}</div>
      </div>`;
    }).join('');
  } else if(state.tab==='symbols'){
    const syms=[];
    DATA.files.filter(f=>state.layer==='全部'||f.layer===state.layer).forEach(f=>{
      f.symbols.forEach(s=>{
        const hay=(s.name+' '+f.path+' '+f.role).toLowerCase();
        if(!ts.length || ts.every(t=>hay.includes(t))) syms.push({f,s});
      });
    });
    $('#listCount').textContent = syms.length + ' 符号';
    if(!syms.length){ $('#list').innerHTML='<div class="empty">没有匹配的符号</div>'; return; }
    html = syms.slice(0,300).map(({f,s})=>`<div class="item ${f.path===state.selected?'on':''}" data-open="${esc(f.path)}" data-line="${s.line}">
      <div class="item-name"><span class="k" style="color:var(--purple)">${esc(s.kind)}</span> ${esc(s.name)}</div>
      <div class="item-dir">${esc(f.path)} : ${s.line}</div>
      <div class="item-role">${esc(f.role)}</div>
    </div>`).join('');
  } else if(state.tab==='concepts'){
    $('#listCount').textContent = DATA.concepts.length + ' 条链路';
    html = DATA.concepts.map((c,i)=>`<div class="item" data-concept="${i}">
      <div class="item-name">${i+1}. ${esc(c.name)}</div>
      <div class="item-role">${esc(c.desc)}</div>
    </div>`).join('');
  } else {
    $('#listCount').textContent = DATA.debts.length + ' 项';
    html = DATA.debts.map((d,i)=>`<div class="item" data-debt="${i}">
      <div class="item-name" style="color:var(--amber)">${i+1}. ${esc(d.title)}</div>
      <div class="item-dir">${esc(d.where)}</div>
    </div>`).join('');
  }
  $('#list').innerHTML = html;
}

function codeHtml(f, hitLines, focusLine){
  const hits = new Set(hitLines||[]);
  return f.lines.map((l,i)=>{
    const n=i+1;
    const cls = (hits.has(n)||n===focusLine)?'cl hit':'cl';
    const body = l.trim().startsWith('//') ? `<span class="cmt">${esc(l)}</span>` : esc(l);
    return `<div class="${cls}" id="L${n}"><span class="ln">${n}</span><span>${body||' '}</span></div>`;
  }).join('');
}

function renderDetail(f, hitLines, focusLine){
  const top = f.symbols.filter(s=>['class','interface','enum','struct','function','const'].includes(s.kind));
  const meth = f.symbols.filter(s=>['method','builder'].includes(s.kind));
  const symHtml = (arr)=>arr.map(s=>`<span class="sym" data-goto="${s.line}"><span class="k">${esc(s.kind)}</span>${esc(s.name)}<span style="color:var(--dim);margin-left:4px">:${s.line}</span></span>`).join('');
  $('#detail').innerHTML = `
    <div class="crumb">entry/src/main/ets/${esc(f.path)}</div>
    <h1>${esc(f.path.split('/').pop())}</h1>
    <p class="role">${esc(f.role)}</p>
    ${f.note?`<div class="note">📌 ${esc(f.note)}</div>`:''}
    <div class="tags">${f.tags.map(t=>`<span class="tag">${esc(t)}</span>`).join('')}<span class="tag" style="color:var(--muted)">${esc(f.layer)}</span></div>
    ${top.length?`<div class="sec">顶层声明 <span class="sec-tip">${top.length}</span></div><div class="sym-grid">${symHtml(top)}</div>`:''}
    ${meth.length?`<div class="sec">方法与构建器 <span class="sec-tip">${meth.length} · 点击跳转</span></div><div class="sym-grid">${symHtml(meth)}</div>`:''}
    <div class="sec">内部依赖 <span class="sec-tip">${f.imports.length} 出 / ${f.usedBy.length} 入</span></div>
    <div>${f.imports.length?f.imports.map(d=>`<span class="dep" data-open="${esc(d)}">→ ${esc(d.split('/').pop())}</span>`).join(''):'<span style="color:var(--dim)">无</span>'}</div>
    ${f.usedBy.length?`<div style="margin-top:6px">被引用：${f.usedBy.map(d=>`<span class="dep" data-open="${esc(d)}">← ${esc(d.split('/').pop())}</span>`).join('')}</div>`:''}
    <div class="sec">源码 <span class="sec-tip">${f.linesCount} 行${hitLines&&hitLines.length?` · 命中 ${hitLines.length} 行`:''}</span></div>
    <div class="code" id="codeBox">${codeHtml(f,hitLines,focusLine)}</div>`;
  if(focusLine){
    const el = $('#L'+focusLine);
    if(el) el.scrollIntoView({block:'center'});
  }
}

function renderDetailByTab(){
  if(state.tab==='concepts'||state.tab==='debts'){
    const arr = state.tab==='concepts'?DATA.concepts:DATA.debts;
    $('#detail').innerHTML = state.tab==='concepts'
      ? `<h1>业务链路与入口</h1><p class="role">按功能域快速定位入口文件与调用顺序</p>` +
        arr.map((c,i)=>`<div class="concept"><h3>${i+1}. ${esc(c.name)}</h3><p>${esc(c.desc)}</p>
          <div>${c.files.map(f=>`<span class="dep" data-open="${esc(f)}">${esc(f)}</span>`).join('')}</div></div>`).join('')
      : `<h1>已知技术债 / 剩余风险</h1><p class="role">阅读与维护时建议优先关注的缺口</p>` +
        arr.map(d=>`<div class="debt"><b>${esc(d.title)}</b> <code>${esc(d.where)}</code><p>${esc(d.detail)}</p></div>`).join('') +
        `<h2 style="margin-top:24px">已闭环项</h2>` +
        DATA.resolvedDebts.map(d=>`<div class="debt"><b>${esc(d.title)}</b> <code>${esc(d.where)}</code><p>${esc(d.detail)}</p></div>`).join('');
    return;
  }
  const f = DATA.files.find(x=>x.path===state.selected) || DATA.files[0];
  const m = fileMatches(f, terms());
  renderDetail(f, m.lines, null);
}

function render(){ renderChips(); renderList(); renderDetailByTab(); }

document.addEventListener('click', e=>{
  const layerBtn = e.target.closest('.chip[data-layer]');
  if(layerBtn){ state.layer=layerBtn.dataset.layer; render(); return; }
  const tabBtn = e.target.closest('.chip[data-tab]');
  if(tabBtn){ state.tab=tabBtn.dataset.tab; render(); return; }
  const goto = e.target.closest('[data-goto]');
  if(goto){
    const n=+goto.dataset.goto, el=$('#L'+n);
    document.querySelectorAll('.cl.hit').forEach(x=>x.classList.remove('hit'));
    if(el){ el.classList.add('hit'); el.scrollIntoView({block:'center'}); }
    return;
  }
  const open = e.target.closest('[data-open]');
  if(open){
    const p=open.dataset.open, line=open.dataset.line?+open.dataset.line:null;
    if(DATA.files.some(f=>f.path===p)){
      state.selected=p; state.tab='files'; state.layer='全部';
      const f=DATA.files.find(x=>x.path===p);
      render(); renderDetail(f, fileMatches(f,terms()).lines, line);
    }
    return;
  }
  const concept = e.target.closest('[data-concept]');
  if(concept){ state.tab='concepts'; render(); return; }
  const debt = e.target.closest('[data-debt]');
  if(debt){ state.tab='debts'; render(); return; }
  const item = e.target.closest('.item[data-open]');
  if(item){
    state.selected=item.dataset.open;
    const f=DATA.files.find(x=>x.path===state.selected);
    renderList(); renderDetail(f, fileMatches(f,terms()).lines, item.dataset.line?+item.dataset.line:null);
  }
});

$('#q').addEventListener('input', e=>{ state.query=e.target.value; render(); });
document.addEventListener('keydown', e=>{
  if(e.key==='/' && document.activeElement!==$('#q')){ e.preventDefault(); $('#q').focus(); }
  if(e.key==='Escape'){ $('#q').value=''; state.query=''; render(); $('#q').blur(); }
});
render();
</script>
</body>
</html>'''
    html = html.replace('__PAYLOAD__', payload)
    with open(os.path.join(OUT, 'code-index.html'), 'w', encoding='utf-8') as f:
        f.write(html)


if __name__ == '__main__':
    main()
