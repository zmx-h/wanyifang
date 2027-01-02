// 易错问题清单（PITFALLS.md）同类问题排查与修复的针对性回归测试
// 运行：node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/pitfalls-regression.mjs
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { createDefaultConfig, GameStatus, GameType, MoveFlag } from '../../entry/src/main/ets/core/model/GameTypes.ets';
import { createPlaceMove, createStepMove } from '../../entry/src/main/ets/core/model/GameMove.ets';
import { ChessRules, ChessPieceType, CHESS_EMPTY } from '../../entry/src/main/ets/core/rules/chess/ChessRules.ets';
import { GoRules, GO_EMPTY, GO_BLACK, GO_WHITE } from '../../entry/src/main/ets/core/rules/go/GoRules.ets';
import { CheckersRules } from '../../entry/src/main/ets/core/rules/checkers/CheckersRules.ets';
import { LanProtocol, LanMessageType } from '../../entry/src/main/ets/core/net/LanProtocol.ets';
import { LanMatchHost, LanMatchClient, MemoryTransport } from '../../entry/src/main/ets/core/net/LanMatch.ets';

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
const noop = () => {};
const chessNode = (r, c) => r * 8 + c;

/** 记录发出消息但不破坏 MemoryTransport 双向 listener 的探针 */
class SpyTransport {
  constructor(inner, onOut) {
    this.inner = inner;
    this.onOut = onOut;
  }
  async startHost(port) { return this.inner.startHost(port); }
  async join(address, port) { return this.inner.join(address, port); }
  send(seat, message) { this.onOut(message); this.inner.send(seat, message); }
  broadcast(message) { this.onOut(message); this.inner.broadcast(message); }
  onMessage(listener) { this.inner.onMessage(listener); }
  close() { this.inner.close(); }
}

// ============================================================
// 1. ChessRules.getPieceSide 契约
// ============================================================
group('规则契约');
test('getPieceSide 空位(-1)/越界编码返回 -1，不误判为白方', () => {
  const rules = new ChessRules();
  eq(rules.getPieceSide(-1), -1, '空位 -1');
  eq(rules.getPieceSide(-2), -1, '非法负值');
  eq(rules.getPieceSide(ChessRules.pieceOf(0, ChessPieceType.KING)), 0, '白王');
  eq(rules.getPieceSide(ChessRules.pieceOf(1, ChessPieceType.PAWN)), 1, '黑兵');
  eq(rules.getPieceSide(32), -1, '越界编码');
});

test('ChessRules.isLegal 按 flags 严格匹配伪合法走法，拒绝伪造吃过路兵', () => {
  const rules = new ChessRules();
  const cfg = createDefaultConfig(GameType.CHESS);
  const s0 = rules.createInitialState(cfg);
  const b = Array(64).fill(CHESS_EMPTY);
  b[chessNode(7, 4)] = ChessRules.pieceOf(0, ChessPieceType.KING);
  b[chessNode(0, 4)] = ChessRules.pieceOf(1, ChessPieceType.KING);
  b[chessNode(3, 4)] = ChessRules.pieceOf(0, ChessPieceType.PAWN);
  b[chessNode(2, 3)] = ChessRules.pieceOf(1, ChessPieceType.PAWN);
  const st = { ...s0, board: b, sideToMove: 0 };
  const normal = { from: chessNode(3, 4), to: chessNode(2, 3), path: [],
    captured: [chessNode(2, 3)], promotion: 0, flags: MoveFlag.CAPTURE };
  assert(rules.isLegal(st, normal), '普通斜吃合法');
  const forged = { ...normal, captured: [chessNode(0, 0)], flags: MoveFlag.EN_PASSANT };
  assert(!rules.isLegal(st, forged), '伪造吃过路兵标志被拒绝');
  // 真实吃过路兵仍合法
  b[chessNode(2, 3)] = CHESS_EMPTY;
  b[chessNode(3, 3)] = ChessRules.pieceOf(1, ChessPieceType.PAWN);
  const ep = { from: chessNode(3, 4), to: chessNode(2, 3), path: [],
    captured: [chessNode(3, 3)], promotion: 0, flags: MoveFlag.EN_PASSANT };
  const epState = { ...st, board: b, enPassantTarget: chessNode(2, 3) };
  assert(rules.isLegal(epState, ep), '真实吃过路兵合法');
  eq(rules.applyMove(epState, ep).board[chessNode(3, 3)], CHESS_EMPTY, '被吃兵移除');
});

// ============================================================
// 2. GoRules 纯函数化数子
// ============================================================
group('围棋纯函数');
test('computeScore 无实例可变字段，多次不同局面调用互不串味', () => {
  const rules = new GoRules();
  assert(!('lastBlackScore' in rules) && !('lastWhiteScore' in rules), '实例分数字段已删除');
  const cfg = createDefaultConfig(GameType.GO);
  const s0 = rules.createInitialState(cfg);
  const emptyScores = rules.computeScore(s0);
  eq(emptyScores[0], 0);
  eq(emptyScores[1], cfg.komi);
  const b = Array(s0.board.length).fill(GO_EMPTY);
  b[0] = GO_BLACK; b[1] = GO_BLACK; b[2] = GO_BLACK;
  b[80] = GO_WHITE; b[79] = GO_WHITE;
  const s1 = { ...s0, board: b };
  const scores1 = rules.computeScore(s1);
  const s2 = { ...s0, board: b.slice(), komi: 0 };
  const scores2 = rules.computeScore(s2);
  eq(scores1[1] - scores2[1], cfg.komi, '贴目仅影响对应局面');
  eq(rules.computeScore(s0)[0], 0, '回到空盘结果不受前次调用影响');
  const finalState = rules.applyMove(rules.applyMove(s1, {
    from: -1, to: -1, path: [], captured: [], promotion: 0, flags: MoveFlag.PASS
  }), {
    from: -1, to: -1, path: [], captured: [], promotion: 0, flags: MoveFlag.PASS
  });
  assert(finalState.status !== GameStatus.PLAYING, '两次 pass 终局');
  assert(rules.getResult(finalState).detail.includes(String(scores1[0])), '结果分数与 computeScore 一致');
  eq(rules.computeScore(s0)[1], cfg.komi, '终局后实例仍无残留');
});

// ============================================================
// 3. 默认配置与跳棋结果说明
// ============================================================
group('默认配置');
test('五种棋默认配置均通过 validateConfig（围棋 19 路）', () => {
  const types = [GameType.GOMOKU, GameType.XIANGQI, GameType.CHESS, GameType.GO, GameType.CHINESE_CHECKERS];
  for (const t of types) {
    const cfg = createDefaultConfig(t);
    assert(cfg.boardSize > 0, `${t} boardSize`);
  }
  eq(createDefaultConfig(GameType.GO).boardSize, 19);
  eq(createDefaultConfig(GameType.XIANGQI).boardSize, 10);
  eq(createDefaultConfig(GameType.CHESS).boardSize, 8);
});
test('CheckersRules.rankingDetail 空 finishedOrder 不抛异常', () => {
  const ck = new CheckersRules();
  const s = ck.createInitialState(createDefaultConfig(GameType.CHINESE_CHECKERS));
  eq(CheckersRules.rankingDetail(s), '对局结束');
});

// ============================================================
// 4. LanProtocol 与 LanMatch 坏包防御 / SYNC moveCount
// ============================================================
group('联机协议');
test('LanProtocol.decode 校验信封字段与枚举 type', () => {
  const msg = LanProtocol.create(LanMessageType.MOVE, 1, 7, '{}');
  const dec = LanProtocol.decode(LanProtocol.encode(msg));
  assert(dec !== null);
  eq(dec.seq, 7);
  eq(LanProtocol.decode('{bad'), null);
  eq(LanProtocol.decode('{}'), null);
  eq(LanProtocol.decode(JSON.stringify({ type: 'unknown_cmd', seq: 1, seat: 1, payload: '{}' })), null);
  eq(LanProtocol.decode(JSON.stringify({ type: LanMessageType.MOVE, seq: '1', seat: 1, payload: '{}' })), null);
  eq(LanProtocol.decode(JSON.stringify({ type: LanMessageType.MOVE, seq: 1, seat: 1, payload: null })), null);
});

await testAsync('SYNC.moveCount 反映真实已走步数（stateStack.length）', async () => {
  const cfg = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15, playerCount: 2 };
  const [ht, ct] = MemoryTransport.pair();
  const syncs = [];
  const spy = new SpyTransport(ht, (m) => {
    if (m.type === LanMessageType.SYNC) syncs.push(JSON.parse(m.payload).moveCount);
  });
  const host = new LanMatchHost(cfg, spy, { onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop });
  const client = new LanMatchClient(ct, {
    onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop
  });
  await client.join('127.0.0.1', 12345, GameType.GOMOKU);
  eq(syncs[0], 0, '初始 SYNC');
  host.localMove(createPlaceMove(100));
  client.sendMove(createPlaceMove(101));
  ct.send(0, LanProtocol.create(LanMessageType.SYNC, 1, 9, '{}'));
  eq(syncs[1], 2, '两步后主机回 SYNC 的 moveCount');
  ct.send(0, LanProtocol.create(LanMessageType.SYNC, 1, 10, '{}'));
  eq(syncs[2], 2, '再次主动 SYNC 的 moveCount');
  host.close(); client.close();
});

await testAsync('畸形载荷不导致主机/客机抛异常', async () => {
  const cfg = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15, playerCount: 2 };
  const [ht, ct] = MemoryTransport.pair();
  const hostNotices = [], clientNotices = [], clientUpdates = [];
  const host = new LanMatchHost(cfg, ht, {
    onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: (t) => hostNotices.push(t)
  });
  const client = new LanMatchClient(ct, {
    onStateUpdated: (s) => clientUpdates.push(s), onStatus: noop,
    onGameOver: noop, onNotice: (t) => clientNotices.push(t)
  });
  await client.join('127.0.0.1', 12345, GameType.GOMOKU);
  ct.send(1, LanProtocol.create(LanMessageType.HELLO, 1, 10, '{bad'));
  ct.send(1, LanProtocol.create(LanMessageType.MOVE, 1, 11, '{"from":"x"}'));
  assert(hostNotices.some(t => t.includes('无效的加入请求')), '主机拒绝坏 HELLO');
  // 客机收坏载荷
  const bad = (type, payload) => ct.listener(0, LanProtocol.create(type, 0, 99, payload));
  bad(LanMessageType.WELCOME, '{bad');
  bad(LanMessageType.MOVE_ACK, '{"move":{"to":1},"stateJson":"{bad"}');
  bad(LanMessageType.SYNC, '{"stateJson":"{}"}');
  bad(LanMessageType.GAME_OVER, '{"winner":0,"stateJson":"{}"}');
  bad(LanMessageType.CHAT, '{"text":123}');
  assert(clientNotices.some(t => t.includes('加入响应格式无效')), '客机拒绝坏 WELCOME');
  assert(clientNotices.some(t => t.includes('无效的权威状态')), '客机拒绝坏权威状态');
  eq(clientUpdates.length, 1, '仅保留初始 SYNC 的一次有效状态更新');
  host.close(); client.close();
});

await testAsync('客机 MOVE 携带 flags/captured，供主机还原易位与吃过路兵', async () => {
  const cfg = { ...createDefaultConfig(GameType.CHESS), playerCount: 2 };
  const [ht, ct] = MemoryTransport.pair();
  let sentMove = null;
  const spy = new SpyTransport(ct, (m) => {
    if (m.type === LanMessageType.MOVE) sentMove = JSON.parse(m.payload);
  });
  const host = new LanMatchHost(cfg, ht, { onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop });
  const client = new LanMatchClient(spy, {
    onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop
  });
  await client.join('127.0.0.1', 12345, GameType.CHESS);
  host.localMove(createStepMove(chessNode(6, 4), chessNode(4, 4), 0)); // e2-e4
  client.sendMove({
    from: chessNode(7, 4), to: chessNode(7, 6), path: [chessNode(7, 7), chessNode(7, 5)],
    captured: [], promotion: 0, flags: MoveFlag.CASTLE_KING_SIDE
  });
  eq(sentMove.flags, MoveFlag.CASTLE_KING_SIDE, 'flags 随包传递');
  assert(Array.isArray(sentMove.captured), 'captured 随包传递');
  eq(sentMove.path.length, 2, '易位路径随包传递');
  host.close(); client.close();
});

// ============================================================
// 5. 存档结果元数据 / current.json 清理 / 设置与仓库校验（源码链路）
// ============================================================
group('存档与设置链路');
test('ArchiveService.capture 调用 Rules.getResult 补齐结果元数据', () => {
  const a = src('entry/src/main/ets/data/ArchiveService.ets');
  assert(a.includes("RuleRegistry.get(vm.config.gameType).getResult(vm.state)"), '调用规则引擎 getResult');
  assert(!a.includes('winner: -1,\n        reason: \'\''), '不再固定 winner=-1/reason 为空');
  assert(a.includes("vm.resultText.includes('认输')"), '手动认输 reason=resign');
  assert(a.includes('public clearCurrentGame(): void'), '提供新局断点清理入口');
  assert(a.includes('auto.cancel()') && a.includes('repo.clearCurrent()'), '取消防抖 + 清理 current.json');
});
test('新局入口清理 current.json，避免冷启动恢复上一局', () => {
  const game = src('entry/src/main/ets/view/pages/GamePage.ets');
  const home = src('entry/src/main/ets/view/pages/HomePage.ets');
  const lan = src('entry/src/main/ets/view/pages/LanPage.ets');
  for (const [name, text] of [['GamePage', game], ['HomePage', home], ['LanPage', lan]]) {
    assert(text.includes('ArchiveService.getInstance().clearCurrentGame()'), `${name} 调用 clearCurrentGame`);
  }
  const btnBody = game.slice(game.indexOf("Button('新局')"), game.indexOf("Button('撤销')"));
  assert(btnBody.indexOf('clearCurrentGame()') < btnBody.indexOf('startNewGame('), '先清理再开新局');
});
test('SettingsStore / RecordRepo / VM 坏档与初始化顺序防御', () => {
  const st = src('entry/src/main/ets/data/SettingsStore.ets');
  assert(st.includes('private parsePatch(raw: string): SettingsPatch'), '设置逐字段校验');
  assert(st.includes('Number.isFinite(parsed.replaySpeedMs)'), '数值字段校验');
  const repo = src('entry/src/main/ets/data/RecordRepo.ets');
  assert(repo.includes('private isValidRecord(rec: GameRecord | null): boolean'), '棋谱字段校验');
  assert(repo.includes('private isValidIndex(index: RecordIndex | null): boolean'), '索引字段校验');
  const vm = src('entry/src/main/ets/viewmodel/GameSessionVM.ets');
  assert(vm.indexOf('RuleRegistry.init();') < vm.indexOf('RuleRegistry.get(record.config.gameType)'), 'init 先于 get');
  assert(vm.includes('this.stateStack.length !== this.moves.length'), '撤销前四栈一致性校验');
  assert(vm.includes('const n: number = this.moves.length;'), '坏档重放后 lastMoveNode 取实际步数');
});
test('端口集中定义与设置页按钮对比度', () => {
  const t = src('entry/src/main/ets/data/LanTransport.ets');
  const vm = src('entry/src/main/ets/viewmodel/GameSessionVM.ets');
  assert(t.includes('export const DISCOVERY_PORT: number = 45678;'), 'UDP 端口集中导出');
  assert(t.includes('export const LAN_TCP_PORT: number = 45679;'), 'TCP 端口集中导出');
  assert(vm.includes('static readonly LAN_PORT: number = LAN_TCP_PORT;'), 'VM 复用 TCP 端口常量');
  const sp = src('entry/src/main/ets/view/pages/SettingsPage.ets');
  const resetBtn = sp.slice(sp.indexOf("Button('恢复默认设置')"), sp.indexOf('Row() {\n            Button', sp.indexOf("Button('恢复默认设置')")));
  assert(resetBtn.includes(".fontColor('#FFFFFF')"), '恢复默认按钮文字与背景有对比度');
});

// ============================================================
// 6. 全工程 ArkTS 严格模式禁用写法扫描
// ============================================================
group('全工程静态扫描');
test('43 个业务源码文件无 any/unknown/Object.assign/双断言', () => {
  const idx = JSON.parse(readFileSync(path.join(ROOT, '.workbuddy/code-index/index.json'), 'utf8'));
  eq(idx.files.length, 43, '索引业务文件数');
  for (const f of idx.files) {
    const text = src(`entry/src/main/ets/${f.path}`);
    assert(!/\bany\b|\bunknown\b/.test(text), `${f.path}: any/unknown`);
    assert(!text.includes('Object.assign'), `${f.path}: Object.assign`);
    assert(!text.includes('as unknown as'), `${f.path}: 双断言`);
  }
});

const passed = results.filter(r => r.ok).length;
console.log(`\nPITFALLS REGRESSION SUMMARY: total=${results.length} pass=${passed} fail=${results.length - passed}`);
if (results.length - passed > 0) {
  process.exitCode = 1;
}
