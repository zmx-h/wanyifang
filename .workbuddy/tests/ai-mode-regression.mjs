// 人机对决模式回归测试：纯逻辑（GameRecord 字段校验 / UndoManager 不扣配额回退 / 五棋 AI 支持）
// + VM / AiRunner / ArchiveService / HomePage / GamePage 静态断言（VM 依赖 @kit 无法在 Node 加载）
// 运行：node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/ai-mode-regression.mjs
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  RECORD_SCHEMA_VERSION, isValidAiSideValue, isValidAiDifficultyValue, parseContinueRecord
} from '../../entry/src/main/ets/core/model/GameRecord.ets';
import { UndoManager } from '../../entry/src/main/ets/core/record/UndoManager.ets';
import { createDefaultConfig, GameType } from '../../entry/src/main/ets/core/model/GameTypes.ets';
import { RuleRegistry } from '../../entry/src/main/ets/core/rules/RuleRegistry.ets';
import { aiSupportsGame } from '../../entry/src/main/ets/core/ai/AiEngine.ets';
import { AiDifficulty, aiDifficultyLabel, aiProfileOf, parseAiDifficulty } from '../../entry/src/main/ets/core/ai/AiTypes.ets';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const src = (rel) => readFileSync(path.join(ROOT, rel), 'utf8');
const results = [];
let groupName = '';
const group = (n) => { groupName = n; };

function test(name, fn) {
  try {
    fn();
    results.push({ group: groupName, name, ok: true });
    console.log(`PASS [${groupName}] ${name}`);
  } catch (e) {
    results.push({ group: groupName, name, ok: false });
    console.log(`FAIL [${groupName}] ${name} :: ${e && e.message ? e.message : e}`);
  }
}
function eq(actual, expected, msg = '') {
  if (actual !== expected) throw new Error(`${msg} expected=${JSON.stringify(expected)} actual=${JSON.stringify(actual)}`);
}
function assert(cond, msg = 'assertion failed') {
  if (!cond) throw new Error(msg);
}

function makeMove(i) {
  return {
    index: i, side: i % 2, from: -1, to: i, path: [], captured: [],
    promotion: 0, flags: 0, notation: `m${i}`, timestamp: i * 10, elapsedMs: 10
  };
}

function validRecord(extra = {}) {
  const base = {
    id: 'rec_ai_1',
    schemaVersion: RECORD_SCHEMA_VERSION,
    title: '人机测试',
    config: createDefaultConfig(GameType.GOMOKU),
    moves: [],
    result: null,
    status: 'playing',
    createdAt: 1000,
    updatedAt: 2000,
    totalElapsedMs: 0,
    undoLimit: 10,
    undoUsed: 0,
    snapshot: ''
  };
  return { ...base, ...extra };
}

// ============================================================
// 1. GameRecord 可选 AI 字段与旧档兼容
// ============================================================
group('棋谱 AI 字段');

test('AI 字段校验：aiSide 仅 0/1 整数，aiDifficulty 仅 0~3 整数', () => {
  eq(isValidAiSideValue(0), true);
  eq(isValidAiSideValue(1), true);
  eq(isValidAiSideValue(2), false);
  eq(isValidAiSideValue(-1), false);
  eq(isValidAiSideValue(0.5), false);
  eq(isValidAiSideValue(undefined), false);
  eq(isValidAiDifficultyValue(0), true);
  eq(isValidAiDifficultyValue(3), true);
  eq(isValidAiDifficultyValue(4), false);
  eq(isValidAiDifficultyValue(-1), false);
  eq(isValidAiDifficultyValue(1.5), false);
  eq(isValidAiDifficultyValue(undefined), false);
});

test('parseContinueRecord：合法 AI 字段保留，非法字段忽略视为本地局', () => {
  const ok = parseContinueRecord(JSON.stringify(validRecord({ aiSide: 0, aiDifficulty: 3 })));
  assert(ok !== null, '合法记录可解析');
  eq(ok.aiSide, 0);
  eq(ok.aiDifficulty, 3);
  const badSide = parseContinueRecord(JSON.stringify(validRecord({ aiSide: 9, aiDifficulty: 1 })));
  assert(badSide !== null);
  eq(badSide.aiSide, undefined, '非法 aiSide 清除');
  eq(badSide.aiDifficulty, undefined, '缺 aiSide 时 aiDifficulty 一并清除视为本地局');
  const badDiff = parseContinueRecord(JSON.stringify(validRecord({ aiSide: 1, aiDifficulty: 8 })));
  assert(badDiff !== null);
  eq(badDiff.aiSide, undefined);
  eq(badDiff.aiDifficulty, undefined);
  const legacy = parseContinueRecord(JSON.stringify(validRecord()));
  assert(legacy !== null, '旧档无 AI 字段可解析');
  eq(legacy.aiSide, undefined);
  eq(legacy.aiDifficulty, undefined);
});

test('GameRecord 接口声明可选 aiSide/aiDifficulty，schemaVersion 保持 1', () => {
  const text = src('entry/src/main/ets/core/model/GameRecord.ets');
  assert(text.includes('aiSide?: number;'), '可选 aiSide');
  assert(text.includes('aiDifficulty?: number;'), '可选 aiDifficulty');
  assert(text.includes('export const RECORD_SCHEMA_VERSION: number = 1;'), 'schema 版本不变');
  assert(text.includes('export function isValidAiSideValue'), '导出 aiSide 校验');
  assert(text.includes('export function isValidAiDifficultyValue'), '导出 aiDifficulty 校验');
});

// ============================================================
// 2. UndoManager.undoNoQuota：不扣配额但保持双栈一致
// ============================================================
group('撤销配额');

test('undoNoQuota 撤销一步不扣配额且进入重做栈；undo 仍扣配额', () => {
  const moves = [makeMove(1), makeMove(2), makeMove(3)];
  const u = new UndoManager(2);
  u.bindUndoStack(moves);
  eq(u.getRemaining(), 2);
  const a = u.undo();
  assert(a !== null && a.to === 3, '第一次 undo 弹出最后一步');
  eq(u.getRemaining(), 1, 'undo 扣 1 次配额');
  const b = u.undoNoQuota();
  assert(b !== null && b.to === 2, 'undoNoQuota 弹出第二步');
  eq(u.getRemaining(), 1, 'undoNoQuota 不扣配额');
  eq(moves.length, 1, '棋谱剩余 1 步');
  eq(u.getRedoRecords().length, 2, '两步均入重做栈');
  eq(u.canRedo(), true, '重做栈一致');
  const c = u.undo();
  assert(c !== null && c.to === 1, '第三次 undo 弹出最后一步');
  eq(u.getRemaining(), 0, '配额用尽');
  eq(u.canUndo(), false, '配额用尽不可再撤');
  eq(u.undoNoQuota(), null, '空栈返回 null');
});

// ============================================================
// 3. 五种棋均可开人机（默认配置）
// ============================================================
group('五棋人机可用性');

test('aiSupportsGame 五种棋全为 true，默认配置通过 validateConfig', () => {
  RuleRegistry.init();
  const games = [GameType.GOMOKU, GameType.XIANGQI, GameType.CHESS, GameType.GO, GameType.CHINESE_CHECKERS];
  for (const g of games) {
    eq(aiSupportsGame(g), true, `${g} 支持 AI`);
    const cfg = createDefaultConfig(g);
    assert(RuleRegistry.get(g).validateConfig(cfg).valid, `${g} 默认配置合法`);
  }
});

test('四档难度标签与延迟参数完整（入门/普通/困难/大师）', () => {
  const labels = [
    aiDifficultyLabel(AiDifficulty.EASY),
    aiDifficultyLabel(AiDifficulty.NORMAL),
    aiDifficultyLabel(AiDifficulty.HARD),
    aiDifficultyLabel(AiDifficulty.MASTER)
  ];
  eq(labels.join(','), '入门,普通,困难,大师');
  const games = [GameType.GOMOKU, GameType.XIANGQI, GameType.CHESS, GameType.GO, GameType.CHINESE_CHECKERS];
  for (const g of games) {
    for (const d of [AiDifficulty.EASY, AiDifficulty.NORMAL, AiDifficulty.HARD, AiDifficulty.MASTER]) {
      const p = aiProfileOf(g, d);
      assert(p.timeBudgetMs > 0 && p.thinkDelayMs >= 0, `${g}/${d} 参数有效`);
    }
  }
  eq(parseAiDifficulty(AiDifficulty.MASTER), AiDifficulty.MASTER);
});

// ============================================================
// 4. GameSessionVM 静态断言：AI 模式与调度
// ============================================================
group('VM 人机模式');

test('VM 含 AI 公开字段与基础方法', () => {
  const vm = src('entry/src/main/ets/viewmodel/GameSessionVM.ets');
  for (const token of [
    'public aiEnabled: boolean = false;',
    'public aiSide: number = 1;',
    'public aiDifficulty: AiDifficulty = AiDifficulty.NORMAL;',
    'public aiThinking: boolean = false;',
    'public isAi(): boolean',
    'public isAiTurn(): boolean',
    'public humanSide(): number',
    'private aiToken: number = 0;',
    'private aiWatchdog: number = -1;'
  ]) {
    assert(vm.includes(token), `缺少 ${token}`);
  }
  assert(vm.includes('import { AiRunner }') && vm.includes("from '../data/AiRunner'"), '引入 AiRunner');
  assert(vm.includes('chooseAiMove') && vm.includes('listLegalMoves'), '引入 AI 引擎入口与合法列表');
});

test('startAiGame / restartGame / cancelAiPending / scheduleAiMoveIfNeeded 齐全', () => {
  const vm = src('entry/src/main/ets/viewmodel/GameSessionVM.ets');
  const startBody = vm.slice(vm.indexOf('public startAiGame('), vm.indexOf('public restartGame('));
  assert(startBody.includes('this.startNewGame(') && startBody.includes('this.aiEnabled = true'), 'startAiGame 先开局再写 AI 配置');
  assert(startBody.indexOf('this.aiEnabled = true') > startBody.indexOf('this.startNewGame('), '写 AI 配置在 startNewGame 重置之后');
  assert(startBody.includes('this.scheduleAiMoveIfNeeded()'), 'startAiGame 触发调度');
  const restartBody = vm.slice(vm.indexOf('public restartGame('), vm.indexOf('public cancelAiPending('));
  assert(restartBody.includes('this.aiEnabled') && restartBody.includes('this.startAiGame('), 'restartGame 人机保留 AI 设置');
  assert(restartBody.includes('this.startNewGame('), 'restartGame 非人机保持原行为');
  const cancelBody = vm.slice(vm.indexOf('public cancelAiPending('), vm.indexOf('private clearAiWatchdog('));
  assert(cancelBody.includes('this.aiToken++'), '取消递增令牌');
  assert(cancelBody.includes('this.aiThinking = false'), '取消清除思考态');
  assert(cancelBody.includes('clearTimeout(this.aiWatchdog)'), '清理看门狗定时器');
  assert(cancelBody.includes('clearTimeout(this.aiDelayTimer)'), '清理延迟定时器');
  assert(!cancelBody.includes('commitMove'), '取消不提交着法');
});

test('调度链：令牌 + 拟人延迟 + 看门狗 + 复用 commitMove + 兜底', () => {
  const vm = src('entry/src/main/ets/viewmodel/GameSessionVM.ets');
  const schedBody = vm.slice(vm.indexOf('public scheduleAiMoveIfNeeded('), vm.indexOf('private dispatchAiSearch('));
  assert(schedBody.includes('!this.isAiTurn() || this.aiThinking'), '非 AI 回合或思考中直接返回');
  assert(schedBody.includes('aiProfileOf(') && schedBody.includes('thinkDelayMs'), '按档位拟人延迟');
  assert(schedBody.includes('const token: number = ++this.aiToken'), '每次思考递增令牌');
  assert(schedBody.includes('setTimeout(') && schedBody.includes('this.aiWatchdog') && schedBody.includes('this.aiDelayTimer'), '延迟与看门狗定时器');
  assert(schedBody.includes('this.cloneStateForAi('), '传入纯数据副本');
  assert(schedBody.includes('timeBudgetMs + 4500'), '看门狗超时预算');
  const doneBody = vm.slice(vm.indexOf('private onAiSearchDone('), vm.indexOf('private onAiWatchdog('));
  assert(doneBody.includes('if (token !== this.aiToken)') && doneBody.includes('return;'), '旧令牌结果丢弃');
  assert(doneBody.includes("this.state.status !== GameStatus.PLAYING") && doneBody.includes('this.state.sideToMove !== this.aiSide'), '回来时复核局面');
  const watchdogBody = vm.slice(vm.indexOf('private onAiWatchdog('), vm.indexOf('private applyAiDecision('));
  assert(watchdogBody.includes('chooseAiMove('), '看门狗同步兜底调用 chooseAiMove');
  assert(watchdogBody.includes('timeBudgetMs: 60') && watchdogBody.includes('maxDepth: 1') && watchdogBody.includes('blunderRate: 0.5'), '看门狗快速参数');
  const applyBody = vm.slice(vm.indexOf('private applyAiDecision('), vm.indexOf('private isLegalAiMove('));
  assert(applyBody.includes('this.isLegalAiMove(move)') && applyBody.includes('this.commitMove(move)'), '合法走法复用 commitMove');
  assert(applyBody.includes('listLegalMoves('), '非法/空走法用合法列表兜底');
  assert(applyBody.includes('MoveFlag.PASS'), '围棋无着法走 pass');
  assert(applyBody.includes('this.resign(this.aiSide)'), '无合法着法最终认输兜底');
  assert(vm.includes('JSON.parse(JSON.stringify(state)) as BaseGameState'), 'JSON 深拷贝为纯数据');
  assert(vm.includes('AiRunner.compute(gameType, state, cfg, difficulty)'), '经 AiRunner 异步计算');
});

test('commitMove 后触发调度，AI 走子复用记录/撤销/存档/终局链路', () => {
  const vm = src('entry/src/main/ets/viewmodel/GameSessionVM.ets');
  const commitBody = vm.slice(vm.indexOf('private commitMove('), vm.indexOf('private refreshStatusText('));
  assert(commitBody.indexOf('this.notifyAutosave()') > 0, 'commitMove 保留自动保存');
  assert(commitBody.indexOf('this.scheduleAiMoveIfNeeded()') > commitBody.indexOf('this.notifyAutosave()'), '提交后按需调度 AI');
  assert(commitBody.indexOf('this.scheduleAiMoveIfNeeded()') > commitBody.indexOf('this.state = after'), '状态推进后再调度');
  // applyAiDecision 内不再自写 applyMove 状态推进
  const applyBody = vm.slice(vm.indexOf('private applyAiDecision('), vm.indexOf('private isLegalAiMove('));
  assert(!applyBody.includes('applyMove('), '不另写状态推进');
});

test('人工输入守卫：onTapNode / passTurn 在 AI 回合或思考中拒绝；resign 先取消 AI', () => {
  const vm = src('entry/src/main/ets/viewmodel/GameSessionVM.ets');
  const tapBody = vm.slice(vm.indexOf('public onTapNode('), vm.indexOf('private clearPending('));
  assert(tapBody.includes('this.replayActive'), '复盘只读保留');
  assert(tapBody.includes('if (this.aiEnabled && (this.aiThinking || this.state.sideToMove === this.aiSide))'), 'AI 回合/思考中守卫');
  const passBody = vm.slice(vm.indexOf('public passTurn('), vm.indexOf('public canUndo('));
  assert(passBody.includes('this.aiEnabled && (this.aiThinking || this.state.sideToMove === this.aiSide)'), 'passTurn 守卫');
  const resignBody = vm.slice(vm.indexOf('public resign('), vm.indexOf('private sideName('));
  assert(resignBody.includes('this.cancelAiPending()'), '认输先取消 AI');
  assert(resignBody.indexOf('this.cancelAiPending()') < resignBody.indexOf('this.state.status ='), '取消在终局写入前');
});

test('撤销/重做：人机两步行只扣 1 次配额，canRedo 在 AI 模式禁用', () => {
  const vm = src('entry/src/main/ets/viewmodel/GameSessionVM.ets');
  assert(vm.includes('this.undoManager.undoNoQuota()'), '第二手不扣配额');
  const undoRoute = vm.slice(vm.indexOf('public undo('), vm.indexOf('private undoAiRound('));
  assert(undoRoute.includes('return this.undoAiRound()'), '人机模式走专项撤销');
  const aiUndo = vm.slice(vm.indexOf('private undoAiRound('), vm.indexOf('public canRedo('));
  assert(aiUndo.includes('this.cancelAiPending()'), '撤销先取消 AI');
  assert(aiUndo.includes('first.side === this.aiSide'), 'AI 应手后回退两手');
  assert(aiUndo.includes('this.undoManager.undoNoQuota()'), '第二手不额外扣配额');
  assert(aiUndo.includes('this.moves[lastIdx].side === this.humanSide()'), '仅当上一手为人类时再回退');
  assert(aiUndo.includes('this.undoUsed = Math.max(0, this.undoLimit - this.undoManager.getRemaining())'), '配额账目与 UndoManager 对齐');
  assert(aiUndo.includes('if (this.isAiTurn())') && aiUndo.includes('this.scheduleAiMoveIfNeeded()'), '仅 AI 先手首手被撤后重新调度避免死锁');
  const canRedoBody = vm.slice(vm.indexOf('public canRedo('), vm.indexOf('public redo('));
  assert(canRedoBody.includes('!this.aiEnabled'), 'AI 模式禁用重做');
  assert(canRedoBody.includes('!this.replayActive') && canRedoBody.includes('!this.isRemote()'), '本地/联机原行为保留');
  const canUndoBody = vm.slice(vm.indexOf('public canUndo('), vm.indexOf('public undo('));
  assert(canUndoBody.includes('this.isRemote()') && canUndoBody.includes('this.undoManager.canUndo()'), 'canUndo 原逻辑保留');
});

test('生命周期：startNewGame 重置并取消，enterReplay 取消，exitReplay 调度，loadFromRecord 恢复 AI', () => {
  const vm = src('entry/src/main/ets/viewmodel/GameSessionVM.ets');
  const newBody = vm.slice(vm.indexOf('public startNewGame('), vm.indexOf('public startAiGame('));
  assert(newBody.indexOf('this.cancelAiPending()') < newBody.indexOf('this.aiEnabled = false'), '开局先取消再重置');
  assert(newBody.includes('this.aiEnabled = false;'), '重置 aiEnabled');
  assert(newBody.includes('this.aiDifficulty = AiDifficulty.NORMAL;'), '重置难度');
  const replayBody = vm.slice(vm.indexOf('public enterReplay('), vm.indexOf('private buildReplayRecord('));
  assert(replayBody.indexOf('this.cancelAiPending()') < replayBody.indexOf('if (this.moves.length === 0'), '进复盘先取消 AI');
  const exitBody = vm.slice(vm.indexOf('public exitReplay('), vm.indexOf('public replayFirst('));
  assert(exitBody.includes('if (this.aiEnabled)') && exitBody.includes('this.scheduleAiMoveIfNeeded()'), '退出复盘续接 AI');
  const loadBody = vm.slice(vm.indexOf('public loadFromRecord('), vm.indexOf('private isPlacementGame('));
  assert(loadBody.indexOf('this.cancelAiPending()') < loadBody.indexOf('RuleRegistry.init()'), '读档先取消 AI');
  assert(loadBody.includes('isValidAiSideValue(record.aiSide)') && loadBody.includes('isValidAiDifficultyValue(record.aiDifficulty)'), '旧档/非法 AI 字段校验');
  assert(loadBody.includes('this.aiEnabled = true') && loadBody.includes('this.scheduleAiMoveIfNeeded()'), '恢复人机并续接调度');
  const closeBody = vm.slice(vm.indexOf('closeRemote(): void'), vm.indexOf('static async getLocalIp('));
  assert(closeBody.indexOf('this.cancelAiPending()') < closeBody.indexOf('if (!this.isRemote())'), '关闭联机先取消 AI');
});

// ============================================================
// 5. AiRunner 静态断言
// ============================================================
group('AiRunner 异步运行器');

test('AiRunner：@kit.ArkTS taskpool + @Concurrent 导出任务 + try/catch + JSON 断言与字段校验', () => {
  const text = src('entry/src/main/ets/data/AiRunner.ets');
  assert(text.includes("from '@kit.ArkTS'"), '引入 taskpool Kit');
  assert(text.includes('taskpool.Task') && text.includes('taskpool.execute('), 'TaskPool 调度');
  assert(text.includes('@Concurrent') && text.includes('export function aiSearchTask(payloadJson: string): string'), '@Concurrent 导出任务签名');
  assert(text.includes('JSON.parse(payloadJson) as AiTaskPayload'), '入参 JSON.parse 显式断言');
  assert(text.includes("typeof payload.gameType !== 'string'"), '字段校验');
  assert(text.includes('chooseAiMove(gameType, state, config, difficulty, options)'), '调用统一 AI 入口');
  assert(text.includes('JSON.stringify(out)'), '返回 JSON 字符串');
  assert(text.includes('{ move: null') || text.includes('{"move":null,"score":0,"depth":0,"nodes":0,"elapsedMs":0}'), '异常安全返回');
  assert(text.includes('static async compute('), '导出 compute');
  assert(text.includes('sanitizeMove('), '回传 move 结构校验');
  assert((text.match(/try \{/g) || []).length >= 4 && (text.match(/catch \(e\)/g) || []).length >= 4, '多处 try/catch 兜底');
  // @Concurrent 函数体内不得使用 this / 外部可变状态
  const taskStart = text.indexOf('@Concurrent');
  const taskEnd = text.indexOf('export class AiRunner');
  const taskBody = text.slice(taskStart, taskEnd);
  assert(!taskBody.includes('this.'), '@Concurrent 内不捕获 this');
  assert(!/\bany\b|\bunknown\b/.test(text), '无 any/unknown');
  assert(!text.includes('Object.assign') && !text.includes('as unknown as'), '无 Object.assign/双断言');
});

// ============================================================
// 6. ArchiveService / 存档 / 战绩
// ============================================================
group('存档与战绩');

test('ArchiveService：写入/恢复 AI 字段，mode 含 ai 且保留 local/remote 判定', () => {
  const text = src('entry/src/main/ets/data/ArchiveService.ets');
  const captureBody = text.slice(text.indexOf('public capture('), text.indexOf('public saveCurrent('));
  assert(captureBody.includes('if (vm.aiEnabled)'), '仅人机写 AI 字段');
  assert(captureBody.includes('record.aiSide = vm.aiSide;'), '写 aiSide');
  assert(captureBody.includes('record.aiDifficulty = vm.aiDifficulty'), '写 aiDifficulty');
  assert(text.includes("vm.aiEnabled ? 'ai' : (vm.isRemote() ? 'remote' : 'local')"), 'mode 依次 ai/remote/local');
  assert(text.includes('vm.isRemote() ? \'remote\' : \'local\''), 'local/remote 原判定子串保留');
  assert(text.includes('vm.loadFromRecord(record)'), 'restore 走 loadFromRecord（恢复 AI 并续接）');
});

// ============================================================
// 7. 首页 / 对局页静态断言
// ============================================================
group('首页与对局页');

test('HomePage：人机卡片、四档难度、执子选择、开始人机对局', () => {
  const text = src('entry/src/main/ets/view/pages/HomePage.ets');
  assert(text.includes('人机对决'), '人机对决卡片');
  assert(text.includes('与本地 AI 对弈 · 四档难度 · 离线可玩'), '说明文案');
  assert(text.includes("from '../../core/ai/AiTypes'") && text.includes('aiDifficultyLabel('), '引用统一难度标签');
  assert(text.includes('AiDifficulty.EASY') && text.includes('AiDifficulty.NORMAL')
    && text.includes('AiDifficulty.HARD') && text.includes('AiDifficulty.MASTER'), '四档难度常量');
  assert(text.includes('执先手') && text.includes('执后手'), '执子选择');
  assert(text.includes('开始人机对局'), '主按钮');
  assert(text.includes('vm.startAiGame(config, settings.undoLimit, aiSide, this.aiDifficulty)'), '调用 startAiGame');
  assert(text.includes('private doStartAi(): void'), 'doStartAi 存在');
  assert(text.includes('this.AiConfigPanel()') && text.includes('aiConfigOpen'), '配置面板条件展开');
  assert(text.includes('aiDifficulty: AiDifficulty = AiDifficulty.NORMAL'), '默认普通难度');
  assert(text.includes('humanFirst: boolean = true'), '默认执先手');
  const modeBody = text.slice(text.indexOf('ModeDialog() {'), text.indexOf('AiConfigPanel() {'));
  assert(modeBody.includes('Scroll()'), 'Sheet 内容可滚动');
  assert(modeBody.includes("constraintSize({ maxWidth: 640, maxHeight: '86%' })"), '最大高度约束');
  assert(modeBody.includes('this.doStart(\'local\')') && modeBody.includes('this.goLan()'), '本地/局域网原回调保留');
  assert(text.includes('本地 · 人机 · 局域网'), '战绩副标题含人机');
  assert(!/\bany\b|\bunknown\b/.test(text), '无 any/unknown');
});

test('GamePage：AI 思考中、人机胶囊、restartGame、cancelAiPending、认输按人类方', () => {
  const text = src('entry/src/main/ets/view/pages/GamePage.ets');
  assert(text.includes("return 'AI 思考中…'"), '思考中文案');
  assert(text.includes('aiDifficultyLabel(this.vm.aiDifficulty)'), '人机难度胶囊');
  assert(text.includes('if (this.vm.aiEnabled)'), 'AI 模式展示');
  assert(text.includes('this.vm.restartGame()'), '本地新局走 restartGame');
  const localNewGame = text.slice(text.lastIndexOf("Button('新局')"));
  assert(localNewGame.indexOf('clearCurrentGame()') < localNewGame.indexOf('this.vm.restartGame()'), '先清断点再 restartGame');
  assert(text.includes('this.vm.cancelAiPending()'), '页面销毁取消 AI');
  const disappearBody = text.slice(text.indexOf('aboutToDisappear(): void'), text.indexOf('private isWide('));
  assert(disappearBody.indexOf('this.vm.cancelAiPending()') < disappearBody.indexOf('this.vm.closeRemote()'), '销毁先取消 AI 再关联机');
  assert(text.includes('this.vm.aiEnabled ? this.vm.humanSide() : this.vm.state.sideToMove'), '人机认输按人类 side');
  assert(text.includes('CheckPill()'), '将军胶囊保留');
  assert(!/\bany\b|\bunknown\b/.test(text), '无 any/unknown');
});

const passed = results.filter(r => r.ok).length;
console.log(`\nAI MODE REGRESSION SUMMARY: total=${results.length} pass=${passed} fail=${results.length - passed}`);
if (results.length - passed > 0) {
  process.exitCode = 1;
}
