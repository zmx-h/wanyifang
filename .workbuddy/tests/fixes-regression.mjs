// 9 处待闭环点 + 官方配置修正的针对性回归测试
// 运行：node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/fixes-regression.mjs
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { createDefaultConfig, GameStatus, GameType, winStatusOf } from '../../entry/src/main/ets/core/model/GameTypes.ets';
import { createPlaceMove, createStepMove } from '../../entry/src/main/ets/core/model/GameMove.ets';
import {
  CONTINUE_KEY, CONTINUE_MAX_BYTES, RECORD_SCHEMA_VERSION,
  parseContinueRecord, serializeContinueRecord
} from '../../entry/src/main/ets/core/model/GameRecord.ets';
import { GomokuRules } from '../../entry/src/main/ets/core/rules/gomoku/GomokuRules.ets';
import { CheckersRules, CK_EMPTY } from '../../entry/src/main/ets/core/rules/checkers/CheckersRules.ets';
import { StarTopology } from '../../entry/src/main/ets/core/topology/StarTopology.ets';
import { LanMatchHost, LanMatchClient, MemoryTransport } from '../../entry/src/main/ets/core/net/LanMatch.ets';
import { LanMessageType, LanProtocol } from '../../entry/src/main/ets/core/net/LanProtocol.ets';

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
    results.push({ group: groupName, name, ok: false, err: String(e.message || e) });
    console.log(`FAIL [${groupName}] ${name} :: ${e.message || e}`);
  }
}
async function testAsync(name, fn) {
  try {
    await fn();
    results.push({ group: groupName, name, ok: true });
    console.log(`PASS [${groupName}] ${name}`);
  } catch (e) {
    results.push({ group: groupName, name, ok: false, err: String(e.message || e) });
    console.log(`FAIL [${groupName}] ${name} :: ${e.message || e}`);
  }
}
function eq(actual, expected, msg = '') {
  if (actual !== expected) throw new Error(`${msg} expected=${expected} actual=${actual}`);
}
function assert(cond, msg = 'assertion failed') {
  if (!cond) throw new Error(msg);
}
function noop() {}

function makeRecord(overrides = {}) {
  return {
    id: 'r1', schemaVersion: RECORD_SCHEMA_VERSION, title: '测试局',
    config: { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15, forbiddenEnabled: false },
    moves: [], result: null, status: GameStatus.PLAYING,
    createdAt: 1000, updatedAt: 1000, totalElapsedMs: 0, undoLimit: 10, undoUsed: 0, snapshot: '',
    ...overrides
  };
}

// ============================================================
// 1. 跨设备接续闭环
// ============================================================
group('接续闭环');
test('接续记录序列化/解析与 100KB 上限', () => {
  const rec = makeRecord({
    moves: [{ index: 0, side: 0, from: -1, to: 112, path: [], captured: [],
      promotion: 0, flags: 0, notation: 'H8', timestamp: 1000, elapsedMs: 0 }]
  });
  const json = serializeContinueRecord(rec);
  assert(json.length > 0 && json.length < CONTINUE_MAX_BYTES);
  const parsed = parseContinueRecord(json);
  assert(parsed !== null);
  eq(parsed.id, 'r1');
  eq(parsed.config.gameType, GameType.GOMOKU);
  eq(parsed.moves.length, 1);
  eq(parsed.moves[0].to, 112);
  const huge = makeRecord({ title: 'x'.repeat(CONTINUE_MAX_BYTES) });
  eq(serializeContinueRecord(huge), '', '超 100KB 拒绝序列化');
  eq(parseContinueRecord(''), null);
  eq(parseContinueRecord('{bad json'), null);
  eq(parseContinueRecord(JSON.stringify({ ...rec, config: null })), null);
  eq(parseContinueRecord(JSON.stringify({ ...rec, moves: 'oops' })), null);
  eq(parseContinueRecord(JSON.stringify({ ...rec, schemaVersion: 99 })), null);
});

test('EntryAbility/Index/ArchiveService 接续链路静态校验', () => {
  const mod = src('entry/src/main/module.json5');
  assert(mod.includes('"continuable": true'), 'continuable');
  assert(mod.includes('"launchType": "standard"'), 'launchType standard');
  const ability = src('entry/src/main/ets/entryability/EntryAbility.ets');
  assert(ability.includes('ArchiveService.getInstance().captureActiveJson()'), '读取当前对局');
  assert(ability.includes('SUPPORT_CONTINUE_PAGE_STACK_KEY'), '关闭系统页面栈恢复');
  assert(ability.includes('OnContinueResult.REJECT'), '无对局 REJECT');
  assert(!ability.includes('OnContinueResult.MISMATCH'), '不再误用 MISMATCH');
  assert(ability.includes('LaunchReason.CONTINUATION'), '仅接续启动');
  assert(ability.includes('onWindowStageRestore('), '实现 onWindowStageRestore');
  assert(ability.includes("AppStorage.setOrCreate('continueRecord'"), '写入 continueRecord');
  assert(ability.includes(CONTINUE_KEY) || ability.includes('CONTINUE_KEY'), '使用自定义 key');
  const archive = src('entry/src/main/ets/data/ArchiveService.ets');
  assert(archive.includes('public captureActiveJson(): string'), '公开 captureActiveJson');
  assert(archive.includes('SessionCarrier.get()') && archive.includes('repo.loadCurrent()'), '活动 VM + current.json 兜底');
  const index = src('entry/src/main/ets/pages/Index.ets');
  assert(index.includes('async aboutToAppear()'), 'async aboutToAppear');
  assert(index.includes('await SettingsStore.getInstance().load(ctx)'), 'await load');
  assert(index.includes("AppStorage.get<string>('continueRecord')"), '消费 continueRecord');
  assert(index.includes("AppStorage.delete('continueRecord')"), '一次性键删除');
  assert(index.includes('parseContinueRecord('), '显式校验');
  assert(index.includes('ArchiveService.getInstance().restore('), '恢复 VM');
  assert(index.includes('SessionCarrier.set(') && index.includes("pushPathByName('GamePage'"), '路由跳转');
});

// ============================================================
// 2. VM 委托核心工具类
// ============================================================
group('VM 委托');
test('MoveRecorder / UndoManager / ReplayEngine 进入 VM 主链路', () => {
  const vm = src('entry/src/main/ets/viewmodel/GameSessionVM.ets');
  assert(vm.includes('import { MoveRecorder }'), 'import MoveRecorder');
  assert(vm.includes('import { UndoManager }'), 'import UndoManager');
  assert(vm.includes('import { ReplayEngine }'), 'import ReplayEngine');
  assert(vm.includes('new MoveRecorder(') && vm.includes('bindRecords(this.moves)'), '绑定 moves');
  assert(vm.includes('new UndoManager(') && vm.includes('bindUndoStack(this.moves)'), '绑定撤销栈');
  assert(vm.includes('this.undoManager.undo()') && vm.includes('this.undoManager.redo()'), '撤销/重做委托');
  assert(vm.includes('this.recorder.append(') && vm.includes('this.recorder.pushExisting('), '记录委托');
  assert(vm.includes('new ReplayEngine(') && vm.includes('engine.getStates()'), '复盘引擎委托');
  assert(vm.includes('this.replayEngine.prev()') && vm.includes('this.replayEngine.next()'), '游标委托');
  assert(vm.includes('public moves: MoveRecord[]') && vm.includes('public stateStack: BaseGameState[]')
    && vm.includes('public replayCursor: number') && vm.includes('public getDisplayState()'), '兼容字段保留');
  assert(!vm.includes('private redoStack'), '移除重复 redoStack');
  assert(!vm.includes('forbiddenEnabledStatic'), '移除静态禁手赋值');
});

// ============================================================
// 3. 五子棋禁手纯函数化 & 重放不串味
// ============================================================
group('禁手纯函数');
test('禁手开关随 config -> state -> applyMove 传递，重放不串味', () => {
  const rules = new GomokuRules();
  const board = rules.createInitialState({ ...createDefaultConfig(GameType.GOMOKU), forbiddenEnabled: false }).board.slice();
  for (let c = 2; c <= 6; c++) board[7 * 15 + c] = GomokuRules.BLACK;
  const mv = createPlaceMove(7 * 15 + 7);
  const offCfg = { ...createDefaultConfig(GameType.GOMOKU), forbiddenEnabled: false };
  const onCfg = { ...createDefaultConfig(GameType.GOMOKU), forbiddenEnabled: true };
  const sOff0 = rules.createInitialState(offCfg);
  const sOn0 = rules.createInitialState(onCfg);
  eq(sOff0.forbiddenEnabled, false);
  eq(sOn0.forbiddenEnabled, true);
  // 先跑开启禁手的记录，再重放关闭禁手的记录，验证无进程级污染
  const rOn = rules.applyMove({ ...sOn0, board: board.slice(), sideToMove: 0 }, mv);
  eq(rOn.status, GameStatus.WHITE_WIN);
  eq(rOn.forbiddenEnabled, true);
  const rOff = rules.applyMove({ ...sOff0, board: board.slice(), sideToMove: 0 }, mv);
  eq(rOff.status, GameStatus.BLACK_WIN);
  eq(rOff.forbiddenEnabled, false);
  // 序列化后重建初始局面，行为与配置一致
  const jsonOn = serializeContinueRecord(makeRecord({ config: onCfg }));
  const restored = parseContinueRecord(jsonOn);
  const sRestored = rules.createInitialState(restored.config);
  eq(rules.applyMove({ ...sRestored, board: board.slice(), sideToMove: 0 }, mv).status, GameStatus.WHITE_WIN);
  assert(!('forbiddenEnabledStatic' in GomokuRules), '静态字段已删除');
});

// ============================================================
// 4. 复盘速度设置 & 小地图游标
// ============================================================
group('设置/小地图');
test('GamePage.startAutoPlay 读取 replaySpeedMs 且 Index await load', () => {
  const page = src('entry/src/main/ets/view/pages/GamePage.ets');
  assert(page.includes('SettingsStore.getInstance().get().replaySpeedMs'), '读取设置');
  assert(!page.includes('}, 1200);'), '无硬编码 1200');
});
test('MinimapView.draw 使用 getDisplayState', () => {
  const mm = src('entry/src/main/ets/view/board/MinimapView.ets');
  assert(mm.includes('const state = this.vm.getDisplayState();'), '跟随复盘游标');
});

// ============================================================
// 5. 联机悔棋真正闭环
// ============================================================
group('联机悔棋');
await testAsync('UNDO_REQUEST 回滚主机与客机权威状态并广播 stateJson', async () => {
  const cfg = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15, playerCount: 2 };
  const [ht, ct] = MemoryTransport.pair();
  const host = new LanMatchHost(cfg, ht, { onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop });
  let clientState = null, updates = 0;
  const notices = [];
  const client = new LanMatchClient(ct, {
    onStateUpdated: (s) => { clientState = s; updates++; }, onStatus: noop,
    onGameOver: noop, onNotice: (t) => notices.push(t)
  });
  await client.join('127.0.0.1', 12345, GameType.GOMOKU);
  eq(clientState.sideToMove, 0);
  host.localMove(createPlaceMove(112));
  eq(clientState.sideToMove, 1);
  eq(clientState.board[112], GomokuRules.BLACK);
  const beforeUndoUpdates = updates;
  client.requestUndo();
  eq(clientState.sideToMove, 0, '客机轮次回滚');
  eq(clientState.board[112], -1, '客机棋子回滚');
  eq(updates, beforeUndoUpdates + 1, 'UNDO_ACK 触发 onStateUpdated');
  assert(notices.includes('对方接受悔棋，请重走'));
  host.close(); client.close();
});
await testAsync('空悔棋拒绝且不扣配额；3 次后达上限', async () => {
  const cfg = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15, playerCount: 2 };
  const [ht, ct] = MemoryTransport.pair();
  const host = new LanMatchHost(cfg, ht, { onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop });
  let clientState = null;
  const notices = [];
  const client = new LanMatchClient(ct, {
    onStateUpdated: (s) => { clientState = s; }, onStatus: noop,
    onGameOver: noop, onNotice: (t) => notices.push(t)
  });
  await client.join('127.0.0.1', 12345, GameType.GOMOKU);
  client.requestUndo();
  assert(notices.some(t => t.includes('没有可悔的棋')), '空栈拒绝');
  for (let i = 1; i <= 3; i++) {
    host.localMove(createPlaceMove(100 + i));
    client.requestUndo();
    eq(clientState.board[100 + i], -1, `第 ${i} 次回滚成功`);
    eq(clientState.sideToMove, 0);
  }
  host.localMove(createPlaceMove(200));
  client.requestUndo();
  assert(notices.some(t => t.includes('悔棋次数已达上限')), '第 4 次达上限');
  eq(clientState.board[200], GomokuRules.BLACK, '超限时不得回滚');
  host.close(); client.close();
});

// ============================================================
// 6. 满员拒绝
// ============================================================
group('满员拒绝');
test('allocateSeat 满员返回 -1 并发送 JOIN_REJECT，客户端呈现提示', () => {
  const cfg = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15, playerCount: 2 };
  const [ht, ct] = MemoryTransport.pair();
  const welcomes = [];
  const rejects = [];
  const notices = [];
  const client = new LanMatchClient(ct, {
    onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: (t) => notices.push(t)
  });
  ct.onMessage((_f, m) => {
    if (m.type === LanMessageType.WELCOME) welcomes.push(JSON.parse(m.payload).seat);
    if (m.type === LanMessageType.JOIN_REJECT) rejects.push(JSON.parse(m.payload).reason);
  });
  const host = new LanMatchHost(cfg, ht, { onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop });
  for (let i = 1; i <= 3; i++) {
    ht.listener(-1, LanProtocol.create(LanMessageType.HELLO, -1, i, JSON.stringify({ nickname: 'g' + i })));
  }
  eq(welcomes.join(','), '1');
  eq(rejects.length, 2);
  assert(rejects.every(r => r.includes('满')), '拒绝原因');
  // 客户端真实 JOIN_REJECT 分支呈现
  const [ht2, ct2] = MemoryTransport.pair();
  const c2 = new LanMatchClient(ct2, {
    onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: (t) => notices.push(t)
  });
  ct2.listener(0, LanProtocol.create(LanMessageType.JOIN_REJECT, 0, 1, JSON.stringify({ reason: '房间已满' })));
  assert(notices.some(t => t.includes('加入被拒') && t.includes('房间已满')), '客户端 onNotice');
  host.close(); client.close(); c2.close();
  void ht2;
});

// ============================================================
// 7. 认输/终局胜方状态棋种化
// ============================================================
group('棋种化终局');
test('公共 winStatusOf 映射各棋种', () => {
  eq(winStatusOf(GameType.XIANGQI, 0), GameStatus.RED_WIN);
  eq(winStatusOf(GameType.XIANGQI, 1), GameStatus.BLACK_WIN);
  eq(winStatusOf(GameType.CHESS, 0), GameStatus.WHITE_WIN);
  eq(winStatusOf(GameType.CHESS, 1), GameStatus.BLACK_WIN);
  eq(winStatusOf(GameType.GOMOKU, 0), GameStatus.BLACK_WIN);
  eq(winStatusOf(GameType.GO, 1), GameStatus.WHITE_WIN);
  eq(winStatusOf(GameType.CHINESE_CHECKERS, 2), GameStatus.RED_WIN);
  eq(winStatusOf(GameType.CHINESE_CHECKERS, 3), GameStatus.DRAW);
});
await testAsync('主机认输广播棋种化 status，客机 GAME_OVER 同步', async () => {
  // seat 认输时胜方 = 1 - seat：象棋先手红/后手黑，国象先手白/后手黑
  const overByType = [
    [GameType.XIANGQI, 0, GameStatus.BLACK_WIN],
    [GameType.XIANGQI, 1, GameStatus.RED_WIN],
    [GameType.CHESS, 0, GameStatus.BLACK_WIN],
    [GameType.CHESS, 1, GameStatus.WHITE_WIN],
    [GameType.GOMOKU, 1, GameStatus.BLACK_WIN],
    [GameType.GO, 0, GameStatus.WHITE_WIN]
  ];
  for (const [type, seat, expected] of overByType) {
    const cfg = { ...createDefaultConfig(type), playerCount: 2 };
    const [ht, ct] = MemoryTransport.pair();
    const host = new LanMatchHost(cfg, ht, { onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop });
    let clientResult = null;
    const client = new LanMatchClient(ct, {
      onStateUpdated: noop, onStatus: noop, onGameOver: (r) => { clientResult = r; }, onNotice: noop
    });
    await client.join('127.0.0.1', 12345, type);
    ct.send(seat, LanProtocol.create(LanMessageType.RESIGN, seat, 9, '{}'));
    eq(clientResult.status, expected, `${type} seat=${seat}`);
    host.close(); client.close();
  }
});
await testAsync('多人跳棋认输按 finishedOrder / 未认输座位判定', async () => {
  const cfg = { ...createDefaultConfig(GameType.CHINESE_CHECKERS), playerCount: 4 };
  const [ht, ct] = MemoryTransport.pair();
  const host = new LanMatchHost(cfg, ht, { onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop });
  let result = null;
  const client = new LanMatchClient(ct, {
    onStateUpdated: noop, onStatus: noop, onGameOver: (r) => { result = r; }, onNotice: noop
  });
  await client.join('127.0.0.1', 12345, GameType.CHINESE_CHECKERS);
  ct.send(1, LanProtocol.create(LanMessageType.RESIGN, 1, 9, '{}'));
  eq(result.winner, 0, '首位未认输者胜');
  eq(result.status, GameStatus.BLACK_WIN);
  host.close(); client.close();
});

// ============================================================
// 8. 多人跳棋名次
// ============================================================
group('跳棋多人名次');
test('finishedOrder 0/1/2 映射对应胜方，>=3 保留 DRAW 且 detail 写明名次', () => {
  eq(CheckersRules.statusOfOrder(0), GameStatus.BLACK_WIN);
  eq(CheckersRules.statusOfOrder(1), GameStatus.WHITE_WIN);
  eq(CheckersRules.statusOfOrder(2), GameStatus.RED_WIN);
  eq(CheckersRules.statusOfOrder(3), GameStatus.DRAW);
  const ck = new CheckersRules();
  const star = new StarTopology();
  const cfg = { ...createDefaultConfig(GameType.CHINESE_CHECKERS), playerCount: 4 };
  for (const p of [1, 2, 3]) {
    const s0 = ck.createInitialState(cfg);
    const target = s0.targetCorners[p];
    const cornerNodes = star.getCornerNodes(target);
    const b = s0.board.slice();
    // 清空目标角，并放入该玩家 9 子
    for (const n of cornerNodes) b[n] = CK_EMPTY;
    for (let i = 1; i < cornerNodes.length; i++) b[cornerNodes[i]] = CheckersRules.pieceOf(p);
    const base = cornerNodes[0];
    const outside = star.getNeighbors(base).find(n => !cornerNodes.includes(n));
    assert(outside !== undefined, '存在角外邻点');
    b[outside] = CheckersRules.pieceOf(p);
    const st = { ...s0, board: b, sideToMove: p };
    const mv = createStepMove(outside, base);
    assert(ck.isLegal(st, mv), `玩家 ${p} 最后一步入角合法`);
    const s1 = ck.applyMove(st, mv);
    eq(s1.status, CheckersRules.statusOfOrder(p), `玩家 ${p} 胜方状态`);
    const res = ck.getResult(s1);
    eq(res.winner, p);
    assert(res.detail.includes(`玩家${p + 1}获胜`), 'detail 含获胜玩家');
    assert(res.detail.includes('第1名'), 'detail 含名次');
  }
  const s0 = ck.createInitialState(cfg);
  const drawState = { ...s0, status: GameStatus.DRAW, finishedOrder: [3, 1] };
  const drawRes = ck.getResult(drawState);
  eq(drawRes.status, GameStatus.DRAW);
  eq(drawRes.winner, 3);
  assert(drawRes.detail.includes('玩家4获胜') && drawRes.detail.includes('玩家2（第2名）'),
    '>=3 人 DRAW 写明获胜玩家与名次');
});

// ============================================================
// 9. 官方备份配置 & LanTransport 稳健性 & ArkTS 严格模式
// ============================================================
group('官方配置与严格模式');
test('备份配置与 BackupExtension 零拷贝 Kit 实现', () => {
  const cfg = JSON.parse(src('entry/src/main/resources/base/profile/backup_config.json'));
  eq(cfg.allowToBackupRestore, true);
  eq(cfg.fullBackupOnly, false);
  assert(cfg.includes.includes('data/storage/el2/base/preferences/'));
  assert(cfg.includes.includes('data/storage/el2/base/files/'));
  const mod = src('entry/src/main/module.json5');
  assert(mod.includes('"resource": "$profile:backup_config"'));
  assert(!mod.includes('"value": "backupRestore"'));
  const ext = src('entry/src/main/ets/backup/BackupExtension.ets');
  assert(ext.includes("from '@kit.CoreFileKit'"));
  assert(ext.includes('async onBackup(): Promise<void>'));
  assert(ext.includes('async onRestore(bundleVersion: BundleVersion): Promise<void>'));
  assert(!ext.includes('cacheDir/backup') && !ext.includes('copyFileSync'));
});
test('LanTransport 监听先注册、error 日志、WLAN 绑定与权限注释', () => {
  const t = src('entry/src/main/ets/data/LanTransport.ets');
  const listenBody = t.slice(t.indexOf('async startListen('), t.indexOf('stopListen():'));
  assert(listenBody.indexOf("udp.on('message'") < listenBody.indexOf('await udp.bind('), 'UDP 监听先于 bind');
  const hostBody = t.slice(t.indexOf('async startHost('), t.indexOf('private handleHostData('));
  assert(hostBody.indexOf("server.on('connect'") < hostBody.indexOf('await server.listen('), 'TCP connect 先于 listen');
  const joinBody = t.slice(t.indexOf('async join('), t.indexOf('send(seat:'));
  assert(joinBody.indexOf("client.on('message'") < joinBody.indexOf('await client.connect('), 'TCP message 先于 connect');
  assert(t.includes("on('error'") && t.includes('hilog.error'), '错误日志');
  assert(t.includes('getAllNets') && t.includes('getNetCapabilitiesSync')
    && t.includes('BEARER_WIFI') && t.includes('bindSocket'), 'WLAN 绑定');
  assert(!t.includes('⚠️ 真机需要权限'), '移除误导性 DISTRIBUTED_DATASYNC 权限声明');
});
test('本轮改动文件无 ArkTS 严格模式禁用写法', () => {
  const files = [
    'entry/src/main/ets/core/model/GameTypes.ets',
    'entry/src/main/ets/core/model/GameState.ets',
    'entry/src/main/ets/core/model/GameRecord.ets',
    'entry/src/main/ets/core/net/LanProtocol.ets',
    'entry/src/main/ets/core/net/LanMatch.ets',
    'entry/src/main/ets/core/record/MoveRecorder.ets',
    'entry/src/main/ets/core/record/UndoManager.ets',
    'entry/src/main/ets/core/replay/ReplayEngine.ets',
    'entry/src/main/ets/core/rules/gomoku/GomokuRules.ets',
    'entry/src/main/ets/core/rules/checkers/CheckersRules.ets',
    'entry/src/main/ets/viewmodel/GameSessionVM.ets',
    'entry/src/main/ets/pages/Index.ets',
    'entry/src/main/ets/entryability/EntryAbility.ets',
    'entry/src/main/ets/data/ArchiveService.ets',
    'entry/src/main/ets/data/LanTransport.ets',
    'entry/src/main/ets/backup/BackupExtension.ets',
    'entry/src/main/ets/view/pages/GamePage.ets',
    'entry/src/main/ets/view/board/MinimapView.ets'
  ];
  for (const f of files) {
    const text = src(f);
    assert(!/\bany\b|\bunknown\b/.test(text), `${f}: any/unknown`);
    assert(!text.includes('Object.assign'), `${f}: Object.assign`);
    assert(!text.includes('as unknown as'), `${f}: 双断言`);
  }
});

const passed = results.filter(r => r.ok).length;
console.log(`\nREGRESSION SUMMARY: total=${results.length} pass=${passed} fail=${results.length - passed}`);
if (results.length - passed > 0) {
  process.exitCode = 1;
}
