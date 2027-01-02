// 本机体验升级回归测试：本机战绩（StatsCalculator 纯逻辑 + StatsRepo/ArchiveService/HomePage 静态）
//                     + 相机权限引导（QrCodeService/LanPage）+ 扫码震动音效（FeedbackService/module.json5/wav）
// 运行：node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/local-exp-regression.mjs
import { readFileSync, existsSync, statSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { GameStatus, GameType } from '../../entry/src/main/ets/core/model/GameTypes.ets';
import {
  summarizeStats, matchStatFromRecord, isGameTypeValue, isGameStatusValue,
  GAME_TYPE_ORDER, RECENT_LIMIT
} from '../../entry/src/main/ets/core/stats/StatsCalculator.ets';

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
function eq(actual, expected, msg = '') {
  if (actual !== expected) throw new Error(`${msg} expected=${expected} actual=${actual}`);
}
function assert(cond, msg = 'assertion failed') {
  if (!cond) throw new Error(msg);
}
/** 构造一条合法战绩 */
const mk = (over = {}) => ({
  id: 'm1',
  gameType: GameType.GOMOKU,
  mode: 'local',
  status: GameStatus.BLACK_WIN,
  winner: 0,
  moveCount: 20,
  durationMs: 60000,
  endedAt: 1000,
  ...over
});

// ============================================================
// 1. StatsCalculator 纯逻辑
// ============================================================
group('战绩纯逻辑');
test('空集安全：全 0、无 NaN、按枚举顺序输出 5 棋种、recent 为空', () => {
  const s = summarizeStats([]);
  eq(s.total, 0);
  eq(s.finished, 0);
  eq(s.playing, 0);
  eq(s.firstWins, 0);
  eq(s.secondWins, 0);
  eq(s.draws, 0);
  eq(s.avgMoves, 0);
  eq(s.avgDurationMs, 0);
  assert(Number.isFinite(s.avgMoves) && !Number.isNaN(s.avgMoves), 'avgMoves 非 NaN');
  assert(!Number.isNaN(s.avgDurationMs), 'avgDurationMs 非 NaN');
  eq(s.byGameType.length, 5, '5 个棋种');
  const expectedOrder = [GameType.XIANGQI, GameType.CHESS, GameType.GOMOKU, GameType.GO, GameType.CHINESE_CHECKERS];
  for (let i = 0; i < expectedOrder.length; i++) {
    eq(s.byGameType[i].gameType, expectedOrder[i], `第 ${i} 项棋种`);
    eq(s.byGameType[i].total, 0);
    eq(s.byGameType[i].total, 0);
    eq(s.byGameType[i].avgMoves, 0);
    eq(s.byGameType[i].avgDurationMs, 0);
    eq(s.byGameType[i].lastPlayedAt, 0);
  }
  eq(s.recent.length, 0);
  eq(RECENT_LIMIT, 5);
  eq(GAME_TYPE_ORDER.length, 5);
});

test('胜负和归类：winner 0=先手胜 / 1=后手胜 / 其余已结束=和棋；进行中不计胜和', () => {
  const list = [
    mk({ id: 'a', gameType: GameType.GOMOKU, status: GameStatus.BLACK_WIN, winner: 0, moveCount: 10, durationMs: 2000, endedAt: 100 }),
    mk({ id: 'b', gameType: GameType.GOMOKU, status: GameStatus.WHITE_WIN, winner: 1, moveCount: 20, durationMs: 4000, endedAt: 200 }),
    mk({ id: 'c', gameType: GameType.GOMOKU, status: GameStatus.DRAW, winner: -1, moveCount: 30, durationMs: 6000, endedAt: 300 }),
    mk({ id: 'd', gameType: GameType.XIANGQI, status: GameStatus.RED_WIN, winner: 0, moveCount: 11, durationMs: 5000, endedAt: 400 }),
    mk({ id: 'e', gameType: GameType.XIANGQI, status: GameStatus.BLACK_WIN, winner: 1, moveCount: 12, durationMs: 5000, endedAt: 500 }),
    mk({ id: 'f', gameType: GameType.CHESS, status: GameStatus.PLAYING, winner: 0, moveCount: 99, durationMs: 99999, endedAt: 600 })
  ];
  const s = summarizeStats(list);
  eq(s.total, 6);
  eq(s.finished, 5);
  eq(s.playing, 1);
  eq(s.firstWins, 2, '先手胜');
  eq(s.secondWins, 2, '后手胜');
  eq(s.draws, 1, '和棋');
  // 平均只计已结束：手数 (10+20+30+11+12)/5=16.6->17；时长 (2000+4000+6000+5000+5000)/5=4400
  eq(s.avgMoves, 17);
  eq(s.avgDurationMs, 4400);
  const gomoku = s.byGameType.find((x) => x.gameType === GameType.GOMOKU);
  eq(gomoku.total, 3);
  eq(gomoku.finished, 3);
  eq(gomoku.firstWins, 1);
  eq(gomoku.secondWins, 1);
  eq(gomoku.draws, 1);
  eq(gomoku.avgMoves, 20);
  eq(gomoku.avgDurationMs, 4000);
  eq(gomoku.lastPlayedAt, 300);
  const xiangqi = s.byGameType.find((x) => x.gameType === GameType.XIANGQI);
  eq(xiangqi.total, 2);
  eq(xiangqi.firstWins, 1);
  eq(xiangqi.secondWins, 1);
  eq(xiangqi.draws, 0);
  eq(xiangqi.lastPlayedAt, 500);
  const chess = s.byGameType.find((x) => x.gameType === GameType.CHESS);
  eq(chess.total, 1);
  eq(chess.finished, 0);
  eq(chess.firstWins, 0, '进行中的 winner 不计入胜场');
  eq(chess.avgMoves, 0);
  eq(chess.lastPlayedAt, 600);
  const go = s.byGameType.find((x) => x.gameType === GameType.GO);
  eq(go.total, 0);
  eq(go.lastPlayedAt, 0);
});

test('平均取整：Math.round（3.5->4），未知 winner 与跳过终局状态记和棋', () => {
  const list = [
    mk({ id: '1', status: GameStatus.BLACK_WIN, winner: 0, moveCount: 3, durationMs: 1000, endedAt: 10 }),
    mk({ id: '2', status: GameStatus.WHITE_WIN, winner: 1, moveCount: 4, durationMs: 1500, endedAt: 20 }),
    mk({ id: '3', status: GameStatus.PENDING_SCORING, winner: 2, moveCount: 5, durationMs: 2002, endedAt: 30 }),
    mk({ id: '4', status: GameStatus.ABORTED, winner: -1, moveCount: 6, durationMs: 2000, endedAt: 40 })
  ];
  const s = summarizeStats(list);
  eq(s.finished, 4);
  eq(s.firstWins, 1);
  eq(s.secondWins, 1);
  eq(s.draws, 2, 'winner 非 0/1 的已结束对局（含待数子/中止）记和棋');
  eq(s.avgMoves, 5, '(3+4+5+6)/4=4.5->5');
  eq(s.avgDurationMs, 1626, '(1000+1500+2002+2000)/4=1625.5->1626');
});

test('recent：按 endedAt 倒序取最近 5 局（包含进行中）；不改入参数组顺序', () => {
  const list = [];
  for (let i = 0; i < 8; i++) {
    list.push(mk({ id: `r${i}`, endedAt: i * 100, status: i === 7 ? GameStatus.PLAYING : GameStatus.BLACK_WIN }));
  }
  // 故意乱序
  const input = [list[3], list[0], list[7], list[5], list[1], list[6], list[2], list[4]];
  const before = input.map((x) => x.id);
  const s = summarizeStats(input);
  eq(s.recent.length, 5);
  eq(s.recent.map((x) => x.id).join(','), 'r7,r6,r5,r4,r3', '倒序前 5');
  eq(s.recent[0].status, GameStatus.PLAYING, '进行中的最近对局也展示');
  eq(input.map((x) => x.id).join(','), before.join(','), '入参数组顺序不变');
  // 原始对象未被改写
  eq(list[7].status, GameStatus.PLAYING);
});

test('非法输入容错：空值/缺字段/未知枚举/NaN 一律过滤或归零，不抛异常', () => {
  const bad = [
    null, undefined, {}, { id: '' }, { id: 'x1', gameType: 'shogi', status: GameStatus.DRAW, moveCount: 1, durationMs: 1, endedAt: 1 },
    { id: 'x2', gameType: GameType.GO, status: 'weird_status', moveCount: 1, durationMs: 1, endedAt: 1 },
    { id: 'x3', gameType: GameType.GO, status: GameStatus.DRAW, moveCount: NaN, durationMs: 1, endedAt: 1 },
    { id: 'x4', gameType: GameType.GO, status: GameStatus.DRAW, moveCount: 1, durationMs: Infinity, endedAt: 1 },
    { id: 'x5', gameType: GameType.GO, status: GameStatus.DRAW, moveCount: 1, durationMs: 1, endedAt: NaN },
    { id: 'x6', gameType: GameType.GO, status: GameStatus.DRAW, moveCount: '3', durationMs: 1, endedAt: 1 }
  ];
  let s = summarizeStats(bad);
  eq(s.total, 0);
  eq(s.recent.length, 0);
  // 非数组入参也不抛
  for (const weird of [null, undefined, 123, 'x', {}, { length: 2 }]) {
    let out = null;
    try {
      out = summarizeStats(weird);
    } catch (e) {
      throw new Error(`summarizeStats 不应抛异常: ${String(weird)}`);
    }
    eq(out.total, 0);
    eq(out.byGameType.length, 5);
  }
  // 合法项与非法项混合：仅合法项计入；winner 非数字按 -1（和棋）
  s = summarizeStats([
    mk({ id: 'ok', gameType: GameType.GO, status: GameStatus.DRAW, winner: 'oops', moveCount: -5, durationMs: -10, endedAt: -1 })
  ]);
  eq(s.total, 1);
  eq(s.draws, 1);
  eq(s.avgMoves, 0, '负数手数按 0');
  eq(s.avgDurationMs, 0, '负数时长按 0');
  eq(s.recent[0].endedAt, 0, '负数时间按 0');
  eq(isGameTypeValue('gomoku'), true);
  eq(isGameTypeValue('shogi'), false);
  eq(isGameStatusValue('playing'), true);
  eq(isGameStatusValue('nope'), false);
});

test('不修改入参：入参数组与元素对象保持原样，返回新对象', () => {
  const a = mk({ id: 'n1', moveCount: 5, durationMs: 100, endedAt: 10 });
  const b = mk({ id: 'n2', status: GameStatus.PLAYING, winner: 0, moveCount: 0, durationMs: 0, endedAt: 20 });
  const list = [a, b];
  const snap = JSON.stringify(list);
  const s = summarizeStats(list);
  eq(JSON.stringify(list), snap, '入参序列化保持不变');
  s.byGameType[0].total = 999;
  eq(list.length, 2);
  eq(a.moveCount, 5);
  eq(b.status, GameStatus.PLAYING);
  eq(JSON.stringify(list), snap);
});

// ============================================================
// 2. 存档记录 -> 战绩派生（matchStatFromRecord）
// ============================================================
group('记录派生');
const recordOf = (over = {}) => ({
  id: 'rec1',
  schemaVersion: 1,
  title: '五子棋 · 1/2 10:00',
  config: {
    gameType: GameType.GOMOKU, firstPlayer: 0, boardSize: 15, komi: 7.5,
    forbiddenEnabled: false, repetitionRule: 'basic', playerCount: 2
  },
  moves: [{ index: 0 }, { index: 1 }, { index: 2 }],
  result: { status: GameStatus.BLACK_WIN, winner: 0, reason: 'five', detail: '黑棋连五' },
  status: GameStatus.BLACK_WIN,
  createdAt: 1000,
  updatedAt: 2000,
  totalElapsedMs: 4500,
  undoLimit: 10,
  undoUsed: 0,
  snapshot: '',
  ...over
});

test('matchStatFromRecord：winner/moveCount/durationMs/endedAt 推导正确，终局与进行中均可用', () => {
  const st = matchStatFromRecord(recordOf(), 'remote');
  assert(st !== null);
  eq(st.id, 'rec1');
  eq(st.gameType, GameType.GOMOKU);
  eq(st.mode, 'remote');
  eq(st.status, GameStatus.BLACK_WIN);
  eq(st.winner, 0);
  eq(st.moveCount, 3);
  eq(st.durationMs, 4500);
  eq(st.endedAt, 2000, 'endedAt 取 updatedAt');
  // 进行中（result=null）：winner=-1，endedAt 取 updatedAt
  const playing = matchStatFromRecord(recordOf({ status: GameStatus.PLAYING, result: null, updatedAt: 0 }), '');
  assert(playing !== null);
  eq(playing.status, GameStatus.PLAYING);
  eq(playing.winner, -1);
  eq(playing.mode, 'local', '空 mode 回退 local');
  eq(playing.endedAt, 1000, 'updatedAt 为 0 时回退 createdAt');
  eq(playing.durationMs, 4500);
});

test('matchStatFromRecord：坏档/未知枚举返回 null 不抛', () => {
  const bads = [
    null, undefined, {}, { id: '', config: { gameType: 'gomoku' }, status: 'playing' },
    recordOf({ config: null }), recordOf({ config: { gameType: 'shogi' } }),
    recordOf({ status: 'weird' }), recordOf({ id: 123 }), recordOf({ moves: 'oops' })
  ];
  for (const b of bads) {
    let out = 'THREW';
    try {
      out = matchStatFromRecord(b, 'local');
    } catch (e) {
      throw new Error('matchStatFromRecord 不应抛异常');
    }
    if (b !== null && b !== undefined && b.id === 'rec1' && b.moves === 'oops') {
      // moves 非数组按 0 手处理，仍可派生
      assert(out !== null && out.moveCount === 0, 'moves 非数组按 0');
    } else {
      eq(out, null, `坏档应返回 null: ${JSON.stringify(b)}`);
    }
  }
});

// ============================================================
// 3. 静态校验：StatsCalculator 纯度 / StatsRepo / ArchiveService / HomePage
// ============================================================
group('战绩静态链路');
test('StatsCalculator 纯逻辑：只依赖 core，不引 @kit/@ohos，导出全部纯函数', () => {
  const text = src('entry/src/main/ets/core/stats/StatsCalculator.ets');
  assert(!text.includes('@kit'), '不得引入 @kit');
  assert(!text.includes('@ohos'), '不得引入 @ohos');
  assert(text.includes("from '../model/GameTypes'"), '依赖 core 模型');
  assert(text.includes("from '../model/GameRecord'"), '依赖 core 棋谱模型');
  for (const name of ['MatchStat', 'GameTypeStat', 'StatsSummary', 'summarizeStats', 'matchStatFromRecord', 'isGameTypeValue', 'isGameStatusValue']) {
    assert(new RegExp(`export (interface|function) ${name}`).test(text) || text.includes(`export interface ${name}`), `缺少导出 ${name}`);
  }
  assert(text.includes('export function summarizeStats(list: MatchStat[]): StatsSummary'), 'summarizeStats 签名');
  assert(!/\bany\b|\bunknown\b/.test(text), '无 any/unknown');
});

test('StatsRepo：@kit.ArkData + relationalStore 建表（match_stats + 索引）与参数化 SQL', () => {
  const text = src('entry/src/main/ets/data/StatsRepo.ets');
  assert(text.includes("from '@kit.ArkData'"), '引入 @kit.ArkData');
  assert(text.includes('relationalStore'), '使用 relationalStore');
  assert(text.includes('getRdbStore('), '打开数据库');
  assert(text.includes('relationalStore.SecurityLevel.S1'), '安全等级 S1');
  assert(text.includes('wanyifang_stats.db'), '库名');
  assert(text.includes('CREATE TABLE IF NOT EXISTS match_stats'), '建表 match_stats');
  assert(text.includes('id TEXT PRIMARY KEY'), '主键 id');
  assert(text.includes('CREATE INDEX IF NOT EXISTS idx_match_stats_game_type'), 'game_type 索引');
  assert(text.includes('CREATE INDEX IF NOT EXISTS idx_match_stats_ended_at'), 'ended_at 索引');
  assert(text.includes('INSERT OR REPLACE INTO match_stats'), 'INSERT OR REPLACE');
  assert(text.includes('WHERE id = ?'), '删除使用参数化占位');
  assert(text.includes('VALUES (?, ?, ?, ?, ?, ?, ?, ?)'), '写入使用参数化占位');
  assert(!/\$\{.*\}.*(SELECT|INSERT|DELETE|WHERE)/i.test(text), '不拼接 SQL');
  for (const m of ['public init(context: common.Context): void', 'public async upsertMatch(', 'public async listAll(',
    'public async summary(', 'public async removeMatch(', 'public async clearAll(', 'public isAvailable(']) {
    assert(text.includes(m), `缺少方法 ${m}`);
  }
  assert(text.includes('summarizeStats(list)'), 'summary 走纯函数聚合');
  assert(text.includes('new RecordRepo(context.filesDir)') && text.includes('backfillIfNeeded'), '首次从 RecordRepo 回填');
  assert(text.includes('META_BACKFILLED') || text.includes("'backfilled'"), '回填仅一次标记');
  assert(text.includes('matchStatFromRecord('), '复用纯逻辑派生');
  assert(text.includes('try {') && text.includes('catch (e)'), '全程 try/catch');
  assert(!/\bany\b|\bunknown\b/.test(text), '无 any/unknown');
  assert(!text.includes('Object.assign') && !text.includes('as unknown as'), '无 Object.assign/双断言');
});

test('ArchiveService：写入 RecordRepo 后统一 upsertMatch，删除/放弃同步移除', () => {
  const text = src('entry/src/main/ets/data/ArchiveService.ets');
  assert(text.includes("from './StatsRepo'"), '引入 StatsRepo');
  assert(text.includes("from '../core/stats/StatsCalculator'"), '引入纯逻辑');
  assert(text.includes('matchStatFromRecord(record, mode)'), '派生战绩');
  assert(text.includes('StatsRepo.getInstance().upsertMatch(stat)'), '调用 upsertMatch');
  const saveBody = text.slice(text.indexOf('public saveCurrent('), text.indexOf('public scheduleAuto('));
  assert(saveBody.includes('repo.save(record)') && saveBody.includes('this.syncStats(record, vm)'), '手动保存后写战绩');
  const autoBody = text.slice(text.indexOf('public scheduleAuto('), text.indexOf('public flushAuto('));
  assert(autoBody.indexOf('this.syncStats(record, vm)') > autoBody.indexOf('this.capture(vm)'), '自动保存 capture 后写战绩');
  assert(autoBody.indexOf('this.syncStats(record, vm)') < autoBody.indexOf('auto.finish(record)'), '终局前 upsert（随后同 id 覆盖）');
  const rmBody = text.slice(text.indexOf('public removeRecord('), text.indexOf('private syncStats('));
  assert(rmBody.includes('StatsRepo.getInstance().removeMatch(id)'), '删除存档同步删战绩');
  const discardBody = text.slice(text.indexOf('public discardCurrent('), text.indexOf('public renameRecord('));
  assert(discardBody.includes('StatsRepo.getInstance().removeMatch(vm.recordId)'), '放弃当前局同步删战绩');
  assert(text.includes("vm.isRemote() ? 'remote' : 'local'"), 'mode 取本地/联机');
  const index = src('entry/src/main/ets/pages/Index.ets');
  assert(index.includes('StatsRepo.getInstance().init(ctx)'), 'Index 启动初始化');
  assert(index.indexOf('StatsRepo.getInstance().init(ctx)') > index.indexOf('ArchiveService.getInstance().init(ctx)'), '在 ArchiveService 之后初始化');
});

test('HomePage：优先 StatsRepo.summary()，失败回退 ArchiveService，且含「本机战绩」面板与空态', () => {
  const text = src('entry/src/main/ets/view/pages/HomePage.ets');
  assert(text.includes("from '../../data/StatsRepo'"), '引入 StatsRepo');
  assert(text.includes('StatsRepo.getInstance().summary()'), '优先汇总战绩库');
  assert(text.includes('listSummaries()'), '保留存档索引回退');
  assert(text.includes('refreshStatsFromArchive()'), '回退方法');
  assert(text.includes('private async refreshStats()'), '统计刷新为异步');
  assert(text.includes('this.disposed') && text.includes('this.statToken'), '异步守卫（销毁/令牌）');
  assert(text.includes('this.sheetToken'), '面板加载令牌');
  assert(text.includes('本机战绩'), '面板标题');
  assert(text.includes('还没有对局，去下一局吧'), '空态文案');
  assert(text.includes('StatsSheet()') && text.includes('showStatsSheet'), '战绩 Sheet 条件渲染');
  assert(text.includes('正在汇总本机战绩'), 'loading 占位');
  assert(text.includes('先手胜') && text.includes('后手胜') && text.includes('和棋'), '总览胜/负/和');
  assert(text.includes('平均手数') && text.includes('平均用时'), '平均值展示');
  assert(text.includes('最近对局'), '最近 5 局区块');
  assert(text.includes('gameVisual(t.gameType)'), '按棋种用主题色');
  assert(text.includes("$r('app.color."), '沿用主题色体系');
  assert(text.includes('onClick(() => {\n            this.openStatsSheet();\n          })'), '统计胶囊可点击打开战绩');
  assert(text.includes("this.pathStack.pushPathByName('HistoryPage', null)"), '历史入口保持');
  assert(text.includes("this.pathStack.pushPathByName('SettingsPage', null)"), '设置入口保持');
  assert(text.includes('this.MainCard(this.mainEntry)') && text.includes('this.GridCard(this.sideEntries[0], 1)'), 'Bento 网格保持');
  assert(!/\bany\b|\bunknown\b/.test(text), '无 any/unknown');
});

// ============================================================
// 4. 相机权限引导
// ============================================================
group('相机权限引导');
test('QrCodeService：checkCameraPermission / requestCameraPermission / openCameraPermissionSetting 且 try/catch', () => {
  const text = src('entry/src/main/ets/data/QrCodeService.ets');
  assert(text.includes('static checkCameraPermission(context: common.Context): boolean'), '权限检查');
  assert(text.includes('checkAccessTokenSync('), '同步查询授权');
  assert(text.includes('getBundleInfoForSelfSync(') && text.includes('accessTokenId'), '取应用 tokenId');
  assert(text.includes('static async requestCameraPermission(context: common.Context): Promise<boolean>'), '原申请 API 签名兼容');
  assert(text.includes('if (QrCodeService.checkCameraPermission(context))'), '申请前先查已有授权');
  assert(text.includes('static async openCameraPermissionSetting(context: common.Context): Promise<boolean>'), '设置引导 API');
  assert(text.includes('requestPermissionOnSetting(context, permissions)'), '调系统权限设置');
  assert(text.includes('GrantStatus.PERMISSION_GRANTED'), '按授权枚举判断');
  assert(text.includes('return QrCodeService.checkCameraPermission(context)'), '返回后复检授权');
  for (const call of ['requestPermissionOnSetting(', 'checkAccessTokenSync(', 'getBundleInfoForSelfSync(', 'requestPermissionsFromUser(', 'startScanForResult(']) {
    const at = text.indexOf(call);
    assert(at > 0, `缺少 ${call}`);
    assert(text.lastIndexOf('try {', at) >= 0, `${call} 未在 try 内`);
    assert(text.indexOf('catch', at) > at, `${call} 未接 catch`);
  }
  assert(text.includes('Promise<string | null>'), 'scanQrCode 返回类型兼容');
  assert(text.includes('ScanCode.CANCELLED') && text.includes('1000500002'), '区分用户取消错误码');
  assert(!/\bany\b|\bunknown\b/.test(text), '无 any/unknown');
});

test('LanPage：权限被拒不只 toast，弹「去设置」引导，回来已授权自动继续扫码', () => {
  const text = src('entry/src/main/ets/view/pages/LanPage.ets');
  const start = text.indexOf('private async doScanJoin');
  const fn = text.slice(start);
  assert(fn.includes('QrCodeService.requestCameraPermission('), '申请权限');
  const deniedAt = fn.indexOf('if (!granted)');
  assert(deniedAt > 0, '存在拒绝分支');
  const deniedBlock = fn.slice(deniedAt, removedIndex(fn, deniedAt) > 0 ? removedIndex(fn, deniedAt) : deniedAt + 600);
  assert(deniedBlock.includes('feedbackError(context)'), '权限被拒震动+音效');
  assert(deniedBlock.includes('this.showPermissionGuide(context)'), '权限被拒弹引导');
  assert(text.includes('AlertDialog.show({'), '使用 AlertDialog');
  assert(text.includes("value: '去设置'"), '去设置按钮');
  assert(text.includes("value: '取消'"), '取消按钮');
  assert(text.includes('QrCodeService.openCameraPermissionSetting(context)'), '调用设置引导 API');
  assert(text.includes('await this.doScanJoin()'), '已授权后继续扫码流程');
  assert(text.includes('中手动开启相机权限'), '仍失败二次提示手动路径');
  assert(text.includes('「设置 → 应用 → 万弈坊 → 权限」'), '文案给出设置路径');
  assert(text.includes('需要相机权限才能扫码加入'), '保留权限提示文案');
  // 既有步骤顺序不被破坏
  let prev = -1;
  for (const s of ['QrCodeService.requestCameraPermission(', 'QrCodeService.scanQrCode(', 'parseJoinTicket(', 'joinTicketToConfig(', 'vm.joinRemote(']) {
    const at = fn.indexOf(s);
    assert(at > prev, `步骤顺序错位: ${s}`);
    prev = at;
  }
  assert(text.includes('this.stopScan()') && text.includes('this.startScan()'), '保留停止/恢复雷达扫描');
  assert(text.includes('this.scanning') && text.includes('private disposed'), '保留防重入与销毁守卫');
  assert(text.includes('SessionCarrier.set(vm)') && text.includes("pushPathByName('GamePage', vm)"), '保留进房跳转');
});

/** 从 if 分支起点找到该分支 return; 结尾（用于截取拒绝分支块） */
function removedIndex(s, from) {
  const ret = s.indexOf('return;', from);
  return ret > 0 ? ret + 7 : -1;
}

// ============================================================
// 5. 扫码震动 + 短音效
// ============================================================
group('震动与音效');
test('FeedbackService：vibrator + SoundPool，尊重设置开关与静音，失败静默降级', () => {
  const text = src('entry/src/main/ets/data/FeedbackService.ets');
  assert(text.includes("from '@kit.SensorServiceKit'"), '引入 SensorServiceKit');
  assert(text.includes('vibrator.startVibration('), '调用 startVibration');
  assert(text.includes("type: 'time'") && text.includes("usage: 'touch'"), '短震效果与 usage');
  assert(text.includes("from '@kit.MediaKit'"), '引入 MediaKit');
  assert(text.includes('media.createSoundPool('), '创建 SoundPool');
  assert(text.includes('audio.StreamUsage.STREAM_USAGE_MUSIC'), '媒体流（混音模式，不打断其它音频）');
  assert(text.includes('rendererFlags: 0'), '不设特殊渲染标志');
  assert(text.includes('getRawFdSync(path)') && text.includes('closeRawFdSync(path)'), 'rawfile fd 加载并关闭');
  assert(text.includes('pool.load(raw.fd, raw.offset, raw.length)'), 'SoundPool.load');
  assert(text.includes('pool.play(soundId, params)'), 'SoundPool.play');
  assert(text.includes('pool.release()'), 'release 释放池');
  assert(text.includes('public release(): void'), '提供 release');
  for (const m of ['public hapticLight(): void', 'public hapticSuccess(): void', 'public hapticError(): void',
    'public playScanOk(context: common.Context): void', 'public playScanErr(context: common.Context): void',
    'public feedbackSuccess(context: common.Context): void', 'public feedbackError(context: common.Context): void']) {
    assert(text.includes(m), `缺少方法 ${m}`);
  }
  assert(text.includes("'feedback/scan_ok.wav'") && text.includes("'feedback/scan_err.wav'"), '两个 rawfile 路径');
  assert(text.includes('vibrationEnabled') && text.includes('soundEnabled'), '尊重设置中的振动/音效开关');
  assert(!text.includes('setVolume') && !text.includes('setAudioVolume'), '不强行设置音量');
  assert(text.includes('catch (e)'), '全部 try/catch');
  assert(text.includes('warnOnce(') && text.includes('loggedOnce'), '失败只记一次避免刷屏');
  assert(text.includes('getInstance()'), '单例风格');
  assert(!/\bany\b|\bunknown\b/.test(text), '无 any/unknown');
});

test('LanPage 接入反馈：成功（解析通过准备 join）→ feedbackSuccess；解析失败/权限被拒 → feedbackError；用户取消静默', () => {
  const text = src('entry/src/main/ets/view/pages/LanPage.ets');
  assert(text.includes("from '../../data/FeedbackService'"), '引入 FeedbackService');
  const fn = text.slice(text.indexOf('private async doScanJoin'));
  const cancelAt = fn.indexOf('outcome.code === ScanCode.CANCELLED');
  assert(cancelAt > 0, '区分用户取消');
  const cancelBlock = fn.slice(cancelAt, fn.indexOf('if (raw === null)', cancelAt));
  assert(cancelBlock.includes('return;'), '取消直接返回');
  assert(!cancelBlock.includes('feedbackError') && !cancelBlock.includes('showToast'), '用户取消不震动不响不提示');
  const okAt = fn.indexOf('FeedbackService.getInstance().feedbackSuccess(context)');
  assert(okAt > 0, '成功反馈');
  assert(okAt > fn.indexOf('joinTicketToConfig('), '解析通过后才成功反馈');
  assert(okAt < fn.indexOf('vm.joinRemote('), '加入前反馈');
  const firstErrAt = fn.indexOf('FeedbackService.getInstance().feedbackError(context)');
  assert(firstErrAt > 0 && firstErrAt < fn.indexOf('parseJoinTicket('), '解析前失败分支有失败反馈');
  const failParseAt = fn.indexOf('FeedbackService.getInstance().feedbackError(context)', fn.indexOf('parseJoinTicket('));
  assert(failParseAt > 0, '解析失败分支有失败反馈');
  assert(fn.includes('FeedbackService.getInstance().feedbackError(context)'), '权限被拒/失败反馈复用');
  assert(text.includes('FeedbackService.getInstance().release()'), '页面销毁释放音效池');
});

test('module.json5 声明 VIBRATE（system_grant，无需 reason）且保留既有权限', () => {
  const mod = src('entry/src/main/module.json5');
  assert(mod.includes('"ohos.permission.VIBRATE"'), '缺少 VIBRATE 声明');
  assert(mod.includes('"ohos.permission.CAMERA"') && mod.includes('"$string:camera_reason"'), '保留 CAMERA');
  assert(mod.includes('"ohos.permission.INTERNET"') && mod.includes('"ohos.permission.GET_NETWORK_INFO"'), '保留网络权限');
  const idx = mod.indexOf('"ohos.permission.VIBRATE"');
  const block = mod.slice(idx, mod.indexOf('}', idx));
  assert(!block.includes('"reason"'), 'system_grant 权限不写 reason');
});

test('rawfile/feedback 两个 WAV 存在、<20KB 且为 16-bit PCM / 44100Hz / 单声道', () => {
  const dir = 'entry/src/main/resources/rawfile/feedback';
  for (const [name, minDur, maxDur] of [['scan_ok.wav', 0.10, 0.30], ['scan_err.wav', 0.10, 0.30]]) {
    const p = path.join(ROOT, dir, name);
    assert(existsSync(p), `缺少 ${name}`);
    const st = statSync(p);
    assert(st.size > 44 && st.size < 20 * 1024, `${name} 大小 ${st.size} 应在 (44, 20KB)`);
    const buf = readFileSync(p);
    eq(buf.toString('ascii', 0, 4), 'RIFF', `${name} RIFF 头`);
    eq(buf.toString('ascii', 8, 12), 'WAVE', `${name} WAVE 头`);
    eq(buf.toString('ascii', 12, 16), 'fmt ', `${name} fmt 块`);
    eq(buf.readUInt16LE(20), 1, `${name} PCM`);
    eq(buf.readUInt16LE(22), 1, `${name} 单声道`);
    eq(buf.readUInt32LE(24), 44100, `${name} 采样率`);
    eq(buf.readUInt16LE(34), 16, `${name} 16-bit`);
    eq(buf.toString('ascii', 36, 40), 'data', `${name} data 块`);
    const dur = buf.readUInt32LE(40) / (44100 * 2);
    assert(dur >= minDur && dur <= maxDur, `${name} 时长 ${dur.toFixed(3)}s 应在 [${minDur}, ${maxDur}]`);
  }
});

test('新增业务文件无 ArkTS 严格模式禁用写法', () => {
  const files = [
    'entry/src/main/ets/core/stats/StatsCalculator.ets',
    'entry/src/main/ets/data/StatsRepo.ets',
    'entry/src/main/ets/data/FeedbackService.ets',
    'entry/src/main/ets/data/ArchiveService.ets',
    'entry/src/main/ets/data/QrCodeService.ets',
    'entry/src/main/ets/view/pages/HomePage.ets',
    'entry/src/main/ets/view/pages/LanPage.ets',
    'entry/src/main/ets/pages/Index.ets'
  ];
  for (const f of files) {
    const text = src(f);
    assert(!/\bany\b|\bunknown\b/.test(text), `${f}: any/unknown`);
    assert(!text.includes('Object.assign'), `${f}: Object.assign`);
    assert(!text.includes('as unknown as'), `${f}: 双断言`);
  }
});

const passed = results.filter((r) => r.ok).length;
console.log(`\nLOCAL EXP REGRESSION SUMMARY: total=${results.length} pass=${passed} fail=${results.length - passed}`);
if (results.length - passed > 0) {
  process.exitCode = 1;
}
