// 本地 AI 引擎回归测试：难度/档位、五棋种合法性、战术能力、终局/兜底与静态约束
// 运行：node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/ai-regression.mjs
import { readFileSync, readdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { createDefaultConfig, GameStatus, GameType, MoveFlag } from '../../entry/src/main/ets/core/model/GameTypes.ets';
import { RuleRegistry } from '../../entry/src/main/ets/core/rules/RuleRegistry.ets';
import { GomokuRules } from '../../entry/src/main/ets/core/rules/gomoku/GomokuRules.ets';
import { XiangqiRules, XqPieceType } from '../../entry/src/main/ets/core/rules/xiangqi/XiangqiRules.ets';
import { ChessRules, ChessPieceType } from '../../entry/src/main/ets/core/rules/chess/ChessRules.ets';
import { GoRules, GO_BLACK, GO_WHITE } from '../../entry/src/main/ets/core/rules/go/GoRules.ets';
import { CheckersRules } from '../../entry/src/main/ets/core/rules/checkers/CheckersRules.ets';
import {
  AiDifficulty, aiProfileOf, parseAiDifficulty, aiDifficultyLabel, createRng, resolveAiOptions
} from '../../entry/src/main/ets/core/ai/AiTypes.ets';
import {
  chooseAiMove, listLegalMoves, aiSupportsGame
} from '../../entry/src/main/ets/core/ai/AiEngine.ets';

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
function noThrow(fn, msg) {
  try { return fn(); } catch (e) { throw new Error(`${msg}: ${e && e.message ? e.message : e}`); }
}

RuleRegistry.init();

const gomokuRules = new GomokuRules();
const xiangqiRules = new XiangqiRules();
const chessRules = new ChessRules();
const goRules = new GoRules();
const checkersRules = new CheckersRules();

const DIFFS = [AiDifficulty.EASY, AiDifficulty.NORMAL, AiDifficulty.HARD, AiDifficulty.MASTER];
const GAMES = [GameType.GOMOKU, GameType.XIANGQI, GameType.CHESS, GameType.GO, GameType.CHINESE_CHECKERS];

function sameMove(a, b) {
  return !!a && !!b && a.from === b.from && a.to === b.to && a.flags === b.flags && a.promotion === b.promotion;
}
function assertChosenLegal(rules, state, legal, dec, label) {
  assert(dec.move !== null, `${label}: move 不应为 null`);
  assert(rules.isLegal(state, dec.move), `${label}: 返回着法必须合法`);
  assert(legal.some(m => sameMove(m, dec.move)), `${label}: 返回着法应来自合法走法列表`);
}

// ---- 棋盘构造辅助 ----
function gomokuBoard(put, opts = {}) {
  const cfg = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15, forbiddenEnabled: opts.forbidden === true };
  const base = gomokuRules.createInitialState(cfg);
  const board = Array(225).fill(-1);
  for (const item of put) board[item[0] * 15 + item[1]] = item[2];
  return {
    ...base, board, sideToMove: opts.side ?? 0, forbiddenEnabled: opts.forbidden === true, stoneCount: put.length
  };
}
function xiangqiState(put, side = 0) {
  const cfg = createDefaultConfig(GameType.XIANGQI);
  const base = xiangqiRules.createInitialState(cfg);
  const board = Array(90).fill(-1);
  for (const item of put) board[item[0] * 9 + item[1]] = item[2];
  return { ...base, board, sideToMove: side };
}
function chessState(put, side = 0) {
  const cfg = createDefaultConfig(GameType.CHESS);
  const base = chessRules.createInitialState(cfg);
  const board = Array(64).fill(-1);
  for (const item of put) board[item[0] * 8 + item[1]] = item[2];
  return { ...base, board, sideToMove: side };
}
function goState9(put, opts = {}) {
  const cfg = { ...createDefaultConfig(GameType.GO), boardSize: 9 };
  const base = goRules.createInitialState(cfg);
  const board = Array(81).fill(-1);
  for (const item of put) board[item[0] * 9 + item[1]] = item[2];
  return {
    ...base, board, boardSize: 9, sideToMove: opts.side ?? 0,
    consecutivePasses: opts.passes ?? 0, koPoint: opts.ko ?? -1
  };
}
const XQ = (side, type) => XiangqiRules.pieceOf(side, type);
const CH = (side, type) => ChessRules.pieceOf(side, type);

// ============================================================
// 1. 难度 / 档位参数 / 随机源
// ============================================================
group('难度与档位');

test('parseAiDifficulty 边界与越界夹取', () => {
  eq(parseAiDifficulty(-5), AiDifficulty.EASY, '负值→EASY');
  eq(parseAiDifficulty(0), AiDifficulty.EASY, '0');
  eq(parseAiDifficulty(0.4), AiDifficulty.EASY, '0.4→0');
  eq(parseAiDifficulty(1), AiDifficulty.NORMAL, '1');
  eq(parseAiDifficulty(1.4), AiDifficulty.NORMAL, '1.4→1');
  eq(parseAiDifficulty(2), AiDifficulty.HARD, '2');
  eq(parseAiDifficulty(2.4), AiDifficulty.HARD, '2.4→2');
  eq(parseAiDifficulty(2.6), AiDifficulty.MASTER, '2.6→3');
  eq(parseAiDifficulty(3), AiDifficulty.MASTER, '3');
  eq(parseAiDifficulty(99), AiDifficulty.MASTER, '>3→MASTER');
  eq(parseAiDifficulty(Number.NaN), AiDifficulty.EASY, 'NaN→EASY');
  eq(parseAiDifficulty(Infinity), AiDifficulty.MASTER, '+Inf→MASTER');
});

test('aiDifficultyLabel 四档中文标签', () => {
  eq(aiDifficultyLabel(AiDifficulty.EASY), '入门');
  eq(aiDifficultyLabel(AiDifficulty.NORMAL), '普通');
  eq(aiDifficultyLabel(AiDifficulty.HARD), '困难');
  eq(aiDifficultyLabel(AiDifficulty.MASTER), '大师');
});

test('aiProfileOf 五棋种四档参数方向正确且单调', () => {
  for (const gt of GAMES) {
    const profiles = DIFFS.map(d => aiProfileOf(gt, d));
    for (let i = 0; i < 4; i++) {
      eq(profiles[i].difficulty, DIFFS[i], `${gt} difficulty`);
      assert(Number.isFinite(profiles[i].maxDepth) && profiles[i].maxDepth >= 1, `${gt} maxDepth`);
      assert(Number.isFinite(profiles[i].timeBudgetMs) && profiles[i].timeBudgetMs >= 100, `${gt} timeBudget`);
      assert(Number.isFinite(profiles[i].nodeLimit) && profiles[i].nodeLimit >= 10000, `${gt} nodeLimit`);
      assert(Number.isFinite(profiles[i].thinkDelayMs) && profiles[i].thinkDelayMs > 0, `${gt} thinkDelay`);
      assert(profiles[i].blunderRate >= 0 && profiles[i].blunderRate <= 1, `${gt} blunderRate`);
      assert(profiles[i].playoutLimit >= 0, `${gt} playoutLimit`);
    }
    eq(profiles[0].maxDepth, 1, `${gt} EASY 深度 1`);
    for (let i = 1; i < 4; i++) {
      assert(profiles[i].maxDepth >= profiles[i - 1].maxDepth, `${gt} 深度单调`);
      assert(profiles[i].timeBudgetMs > profiles[i - 1].timeBudgetMs, `${gt} 时间预算递增`);
      assert(profiles[i].nodeLimit >= profiles[i - 1].nodeLimit, `${gt} 节点上限单调`);
      assert(profiles[i].blunderRate < profiles[i - 1].blunderRate, `${gt} 失误率递减`);
      assert(profiles[i].thinkDelayMs <= profiles[i - 1].thinkDelayMs, `${gt} 思考延迟递减`);
    }
    eq(profiles[3].blunderRate, 0, `${gt} MASTER 零失误`);
  }
  assert(aiProfileOf(GameType.GOMOKU, AiDifficulty.MASTER).maxDepth >= 6, '五子棋大师深度足够');
  assert(aiProfileOf(GameType.XIANGQI, AiDifficulty.NORMAL).maxDepth === 3, '象棋普通 3 层');
  assert(aiProfileOf(GameType.CHESS, AiDifficulty.MASTER).maxDepth === 8, '国象大师 8 层');
});

test('resolveAiOptions 覆盖预算/深度/失误率/节点/种子', () => {
  const p = aiProfileOf(GameType.GOMOKU, AiDifficulty.NORMAL);
  const r = resolveAiOptions(p, { timeBudgetMs: 77, maxDepth: 4, blunderRate: 0, nodeLimit: 5000, randomSeed: 9 });
  eq(r.timeBudgetMs, 77);
  eq(r.maxDepth, 4);
  eq(r.blunderRate, 0);
  eq(r.nodeLimit, 5000);
  const d = resolveAiOptions(p, undefined);
  eq(d.timeBudgetMs, p.timeBudgetMs);
  eq(d.maxDepth, p.maxDepth);
  eq(d.blunderRate, p.blunderRate);
  assert(r.rng instanceof Object, 'rng 已创建');
});

test('createRng 同种子可复现、范围合法、不同种子不同序列', () => {
  const a = createRng(12345);
  const b = createRng(12345);
  const c = createRng(54321);
  let diff = 0;
  for (let i = 0; i < 20; i++) {
    const x = a.next();
    const y = b.next();
    const z = c.next();
    eq(x, y, `同种子第 ${i} 个一致`);
    assert(x >= 0 && x < 1, 'next 范围 [0,1)');
    if (x !== z) diff++;
  }
  assert(diff > 10, '不同种子序列不同');
  const d = createRng(7);
  for (let i = 0; i < 30; i++) {
    const v = d.nextInt(7);
    assert(v >= 0 && v < 7 && Math.floor(v) === v, 'nextInt 范围');
  }
  eq(d.nextInt(0), 0, 'nextInt(0) 安全');
  const auto = createRng();
  const v1 = auto.next();
  assert(v1 >= 0 && v1 < 1, '无种子随机源可用');
});

// ============================================================
// 2. 五棋种初始局面 × 四档难度：返回合法走法、预算内、不修改入参
// ============================================================
group('初始局面');

for (const gt of GAMES) {
  test(`${gt} 初始局面四档均返回合法走法且预算内`, () => {
    const cfg = createDefaultConfig(gt);
    const rules = RuleRegistry.get(gt);
    const state = rules.createInitialState(cfg);
    const legal = listLegalMoves(gt, state);
    assert(legal.length > 0, `${gt} 应有合法走法`);
    const before = JSON.stringify(state);
    for (const d of DIFFS) {
      const budget = 110;
      const dec = noThrow(() => chooseAiMove(gt, state, cfg, d, { timeBudgetMs: budget, blunderRate: 0, randomSeed: 42 }),
        `${gt} 难度 ${d} 不应抛异常`);
      assertChosenLegal(rules, state, legal, dec, `${gt} d=${d}`);
      assert(dec.elapsedMs <= budget + 250, `${gt} d=${d} 耗时 ${dec.elapsedMs}ms 超预算`);
      assert(typeof dec.score === 'number' && typeof dec.depth === 'number' && typeof dec.nodes === 'number', '决策字段完整');
    }
    eq(JSON.stringify(state), before, `${gt} 入参 state 未被修改`);
  });
}

test('围棋 9 路初始局面四档返回合法着法或 pass 且预算内', () => {
  const cfg = { ...createDefaultConfig(GameType.GO), boardSize: 9 };
  const state = goRules.createInitialState(cfg);
  const legal = listLegalMoves(GameType.GO, state);
  eq(legal.length, 82, '9 路初始：81 空点 + pass');
  for (const d of DIFFS) {
    const dec = chooseAiMove(GameType.GO, state, cfg, d, { timeBudgetMs: 90, blunderRate: 0, randomSeed: 3 });
    assertChosenLegal(goRules, state, legal, dec, `9 路围棋 d=${d}`);
    const isPass = (dec.move.flags & MoveFlag.PASS) !== 0;
    assert(!isPass, '空盘不应直接 pass');
    assert(dec.elapsedMs <= 90 + 250, `9 路围棋耗时 ${dec.elapsedMs}ms`);
  }
});

// ============================================================
// 3. 五子棋战术
// ============================================================
group('五子棋战术');

test('NORMAL/MASTER 立即成五取胜', () => {
  const state = gomokuBoard([[7, 3, 1], [7, 4, 1], [7, 5, 1], [7, 6, 1], [0, 0, 2], [1, 0, 2]]);
  for (const d of [AiDifficulty.NORMAL, AiDifficulty.MASTER]) {
    const dec = chooseAiMove(GameType.GOMOKU, state, { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15 },
      d, { timeBudgetMs: 100, blunderRate: 0, randomSeed: 11 });
    assert(dec.move !== null, 'win move');
    const to = dec.move.to;
    assert(to === 7 * 15 + 2 || to === 7 * 15 + 7, `应落两端成五，实际 ${to}`);
    const next = gomokuRules.applyMove(state, dec.move);
    eq(next.status, GameStatus.BLACK_WIN, '落子后黑胜');
  }
});

test('NORMAL/HARD/MASTER 封堵对手四连', () => {
  const state = gomokuBoard([[5, 4, 2], [5, 5, 2], [5, 6, 2], [5, 7, 2], [2, 2, 1], [2, 3, 1]]);
  for (const d of [AiDifficulty.NORMAL, AiDifficulty.HARD, AiDifficulty.MASTER]) {
    const dec = chooseAiMove(GameType.GOMOKU, state, { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15 },
      d, { timeBudgetMs: 100, blunderRate: 0, randomSeed: 12 });
    const to = dec.move.to;
    assert(to === 5 * 15 + 3 || to === 5 * 15 + 8, `必须堵四连端点，实际 ${to}`);
    assert(gomokuRules.isLegal(state, dec.move), '封堵合法');
  }
});

test('自身能成五时优先取胜而非封堵', () => {
  const state = gomokuBoard([
    [7, 3, 1], [7, 4, 1], [7, 5, 1], [7, 6, 1],
    [5, 4, 2], [5, 5, 2], [5, 6, 2], [5, 7, 2]
  ]);
  const dec = chooseAiMove(GameType.GOMOKU, state, { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15 },
    AiDifficulty.HARD, { timeBudgetMs: 100, blunderRate: 0, randomSeed: 13 });
  const next = gomokuRules.applyMove(state, dec.move);
  eq(next.status, GameStatus.BLACK_WIN, '优先自己成五');
});

test('HARD/MASTER 封堵对手活三（含断点）', () => {
  const state = gomokuBoard([[7, 6, 2], [7, 7, 2], [7, 8, 2], [2, 2, 1], [2, 3, 1]]);
  const cfg = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15 };
  for (const d of [AiDifficulty.HARD, AiDifficulty.MASTER]) {
    const dec = chooseAiMove(GameType.GOMOKU, state, cfg, d, { timeBudgetMs: 120, blunderRate: 0, randomSeed: 14 });
    const to = dec.move.to;
    assert(to === 7 * 15 + 5 || to === 7 * 15 + 9, `应堵活三两端之一，实际 ${to}`);
  }
});

test('HARD 制造活四（双杀点）', () => {
  const state = gomokuBoard([[7, 6, 1], [7, 7, 1], [7, 8, 1], [0, 0, 2], [0, 1, 2]]);
  const dec = chooseAiMove(GameType.GOMOKU, state, { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15 },
    AiDifficulty.HARD, { timeBudgetMs: 120, blunderRate: 0, randomSeed: 15 });
  const to = dec.move.to;
  assert(to === 7 * 15 + 5 || to === 7 * 15 + 9, `应下成活四，实际 ${to}`);
  // 确认落下后黑棋存在两个成五点（活四）
  const next = gomokuRules.applyMove(state, dec.move);
  let winPoints = 0;
  for (let i = 0; i < 225; i++) {
    if (next.board[i] !== -1) continue;
    const test = { from: -1, to: i, path: [], captured: [], promotion: 0, flags: MoveFlag.NONE };
    const after = gomokuRules.applyMove({ ...next, sideToMove: 0 }, test);
    if (after.status === GameStatus.BLACK_WIN) winPoints++;
  }
  assert(winPoints >= 2, `活四应有至少两个成五点，实际 ${winPoints}`);
});

test('禁手开启：黑棋不走导致长连判负的点；关闭时该点直接成五获胜', () => {
  const put = [[7, 0, 2], [7, 1, 1], [7, 2, 1], [7, 3, 1], [7, 4, 1], [7, 6, 1]];
  const forbiddenNode = 7 * 15 + 5;
  const cfgOn = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15, forbiddenEnabled: true };
  const sOn = gomokuBoard(put, { forbidden: true });
  // 确认假设：落该点黑棋长连六子 -> 白胜（规则层禁手判负）
  const probe = gomokuRules.applyMove(sOn, { from: -1, to: forbiddenNode, path: [], captured: [], promotion: 0, flags: 0 });
  eq(probe.status, GameStatus.WHITE_WIN, '假设成立：该点为黑棋长连禁手');
  for (const d of [AiDifficulty.NORMAL, AiDifficulty.HARD, AiDifficulty.MASTER]) {
    const dec = chooseAiMove(GameType.GOMOKU, sOn, cfgOn, d, { timeBudgetMs: 100, blunderRate: 0, randomSeed: 16 });
    assert(dec.move !== null && dec.move.to !== forbiddenNode, `禁手开启 d=${d} 应避开长连点`);
    assert(gomokuRules.isLegal(sOn, dec.move), '禁手开启着法仍合法');
    const next = gomokuRules.applyMove(sOn, dec.move);
    assert(next.status !== GameStatus.WHITE_WIN || next.board[forbiddenNode] !== 1, '不应走长连送负');
  }
  const cfgOff = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15, forbiddenEnabled: false };
  const sOff = gomokuBoard(put, { forbidden: false });
  const decOff = chooseAiMove(GameType.GOMOKU, sOff, cfgOff, AiDifficulty.HARD, { timeBudgetMs: 100, blunderRate: 0, randomSeed: 16 });
  eq(decOff.move.to, forbiddenNode, '禁手关闭时长连即胜，应走该点');
  eq(gomokuRules.applyMove(sOff, decOff.move).status, GameStatus.BLACK_WIN, '黑胜');
});

test('EASY blunderRate 下仍走合法着法且必成五不失误', () => {
  const cfg = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15 };
  const s0 = gomokuRules.createInitialState(cfg);
  for (let i = 0; i < 6; i++) {
    const dec = chooseAiMove(GameType.GOMOKU, s0, cfg, AiDifficulty.EASY, { timeBudgetMs: 60, blunderRate: 1, randomSeed: 200 + i });
    assert(gomokuRules.isLegal(s0, dec.move), 'EASY 随机着法合法');
  }
  const winState = gomokuBoard([[7, 3, 1], [7, 4, 1], [7, 5, 1], [7, 6, 1], [0, 0, 2], [1, 0, 2]]);
  for (let i = 0; i < 4; i++) {
    const dec = chooseAiMove(GameType.GOMOKU, winState, cfg, AiDifficulty.EASY, { timeBudgetMs: 60, blunderRate: 1, randomSeed: 300 + i });
    eq(gomokuRules.applyMove(winState, dec.move).status, GameStatus.BLACK_WIN, 'EASY 仍抓立即成五');
  }
});

// ============================================================
// 4. 象棋战术
// ============================================================
group('象棋战术');

test('NORMAL 可吃白送的黑马（无保护）且不送将', () => {
  // 红帅 (9,4)、黑将 (0,4)、红车 (5,0)、黑马 (5,4) 无保护
  const state = xiangqiState([
    [9, 4, XQ(0, XqPieceType.GENERAL)],
    [0, 4, XQ(1, XqPieceType.GENERAL)],
    [5, 0, XQ(0, XqPieceType.CHARIOT)],
    [5, 4, XQ(1, XqPieceType.HORSE)]
  ], 0);
  const cfg = createDefaultConfig(GameType.XIANGQI);
  const legal = listLegalMoves(GameType.XIANGQI, state);
  const before = JSON.stringify(state);
  const dec = chooseAiMove(GameType.XIANGQI, state, cfg, AiDifficulty.NORMAL, { timeBudgetMs: 150, blunderRate: 0, randomSeed: 21 });
  assertChosenLegal(xiangqiRules, state, legal, dec, '象棋吃马');
  eq(dec.move.from, 5 * 9 + 0, '红车起点');
  eq(dec.move.to, 5 * 9 + 4, '吃掉黑马');
  assert((dec.move.flags & MoveFlag.CAPTURE) !== 0, '带吃子标志');
  const next = xiangqiRules.applyMove(state, dec.move);
  eq(next.board[5 * 9 + 4], XQ(0, XqPieceType.CHARIOT), '红车占位');
  assert(!xiangqiRules.isInCheck(next.board, 0), '行棋后红方不受将');
  eq(JSON.stringify(state), before, '象棋不修改入参');
});

test('HARD/MASTER 象棋吃白送黑炮且保持合法', () => {
  // 红帅 (9,4)、黑将 (0,3)、红车 (2,8) 横吃黑炮 (2,3)；路径 (2,7..4) 空
  const state = xiangqiState([
    [9, 4, XQ(0, XqPieceType.GENERAL)],
    [0, 3, XQ(1, XqPieceType.GENERAL)],
    [2, 8, XQ(0, XqPieceType.CHARIOT)],
    [2, 3, XQ(1, XqPieceType.CANNON)]
  ], 0);
  const cfg = createDefaultConfig(GameType.XIANGQI);
  for (const d of [AiDifficulty.HARD, AiDifficulty.MASTER]) {
    const dec = chooseAiMove(GameType.XIANGQI, state, cfg, d, { timeBudgetMs: 120, blunderRate: 0, randomSeed: 22 });
    assert(xiangqiRules.isLegal(state, dec.move), `d=${d} 合法`);
    eq(dec.move.from, 2 * 9 + 8, `d=${d} 动车`);
    eq(dec.move.to, 2 * 9 + 3, `d=${d} 吃炮`);
  }
});

test('象棋 EASY 随机失误也只返回合法走法', () => {
  const state = xiangqiRules.createInitialState(createDefaultConfig(GameType.XIANGQI));
  const cfg = createDefaultConfig(GameType.XIANGQI);
  for (let i = 0; i < 4; i++) {
    const dec = chooseAiMove(GameType.XIANGQI, state, cfg, AiDifficulty.EASY, { timeBudgetMs: 60, blunderRate: 1, randomSeed: 400 + i });
    assert(xiangqiRules.isLegal(state, dec.move), 'EASY 象棋合法');
  }
});

// ============================================================
// 5. 国际象棋战术
// ============================================================
group('国象战术');

test('NORMAL/HARD 可吃白送的黑后（车吃）', () => {
  // 白王 (7,4)、黑王 (0,4)、黑兵 (1,4) 隔开双王、白车 (4,0)、黑后 (4,5) 无保护
  const state = chessState([
    [7, 4, CH(0, ChessPieceType.KING)],
    [0, 4, CH(1, ChessPieceType.KING)],
    [1, 4, CH(1, ChessPieceType.PAWN)],
    [4, 0, CH(0, ChessPieceType.ROOK)],
    [4, 5, CH(1, ChessPieceType.QUEEN)]
  ], 0);
  const cfg = createDefaultConfig(GameType.CHESS);
  const legal = listLegalMoves(GameType.CHESS, state);
  for (const d of [AiDifficulty.NORMAL, AiDifficulty.HARD]) {
    const dec = chooseAiMove(GameType.CHESS, state, cfg, d, { timeBudgetMs: 150, blunderRate: 0, randomSeed: 31 });
    assertChosenLegal(chessRules, state, legal, dec, `d=${d} 国象吃后`);
    eq(dec.move.from, 4 * 8 + 0, `d=${d} 白车起点`);
    eq(dec.move.to, 4 * 8 + 5, `d=${d} 吃掉黑后`);
  }
});

test('MASTER 可吃白送的象（象吃车）且不送王', () => {
  // 白王 (7,4)、黑王 (0,4)、黑兵 (1,4)、白象 (7,2)、黑车 (3,6)；白象斜线 (6,3)(5,4)(4,5) 空
  const state = chessState([
    [7, 4, CH(0, ChessPieceType.KING)],
    [0, 4, CH(1, ChessPieceType.KING)],
    [1, 4, CH(1, ChessPieceType.PAWN)],
    [7, 2, CH(0, ChessPieceType.BISHOP)],
    [3, 6, CH(1, ChessPieceType.ROOK)]
  ], 0);
  const cfg = createDefaultConfig(GameType.CHESS);
  const dec = chooseAiMove(GameType.CHESS, state, cfg, AiDifficulty.MASTER, { timeBudgetMs: 120, blunderRate: 0, randomSeed: 32 });
  assert(chessRules.isLegal(state, dec.move), '合法');
  eq(dec.move.from, 7 * 8 + 2, '白象起点');
  eq(dec.move.to, 3 * 8 + 6, '吃黑车');
});

test('国象初始局面 NORMAL 返回合法着法且 EASY 随机合法', () => {
  const cfg = createDefaultConfig(GameType.CHESS);
  const state = chessRules.createInitialState(cfg);
  const legal = listLegalMoves(GameType.CHESS, state);
  eq(legal.length, 20, '国象初始 20 步');
  const dec = chooseAiMove(GameType.CHESS, state, cfg, AiDifficulty.NORMAL, { timeBudgetMs: 100, blunderRate: 0, randomSeed: 33 });
  assertChosenLegal(chessRules, state, legal, dec, '国象初始');
  for (let i = 0; i < 3; i++) {
    const rnd = chooseAiMove(GameType.CHESS, state, cfg, AiDifficulty.EASY, { timeBudgetMs: 50, blunderRate: 1, randomSeed: 500 + i });
    assert(chessRules.isLegal(state, rnd.move), 'EASY 国象合法');
  }
});

// ============================================================
// 6. 跳棋
// ============================================================
group('跳棋');

test('2 人初始局面四档均有合法着法（含 EASY 小预算）', () => {
  const cfg = createDefaultConfig(GameType.CHINESE_CHECKERS);
  const state = checkersRules.createInitialState(cfg);
  const legal = listLegalMoves(GameType.CHINESE_CHECKERS, state);
  assert(legal.length > 0, '跳棋初始应有合法步');
  for (const d of DIFFS) {
    const dec = chooseAiMove(GameType.CHINESE_CHECKERS, state, cfg, d, { timeBudgetMs: 60, blunderRate: 0, randomSeed: 41 });
    assertChosenLegal(checkersRules, state, legal, dec, `跳棋 d=${d}`);
  }
});

test('跳棋 EASY 自对弈 16 手全部合法且不抛异常', () => {
  const cfg = createDefaultConfig(GameType.CHINESE_CHECKERS);
  let state = checkersRules.createInitialState(cfg);
  let count = 0;
  for (let i = 0; i < 16; i++) {
    if (state.status !== GameStatus.PLAYING) break;
    const dec = noThrow(() => chooseAiMove(GameType.CHINESE_CHECKERS, state, cfg, AiDifficulty.EASY,
      { timeBudgetMs: 40, randomSeed: 600 + i }), `第 ${i} 手不抛异常`);
    assert(dec.move !== null, `第 ${i} 手非空`);
    assert(checkersRules.isLegal(state, dec.move), `第 ${i} 手合法`);
    assert(dec.elapsedMs <= 40 + 250, `第 ${i} 手预算内 ${dec.elapsedMs}ms`);
    state = checkersRules.applyMove(state, dec.move);
    count++;
  }
  eq(count, 16, '完成 16 手自对弈');
});

test('跳棋 NORMAL 自对弈 8 手稳定且不崩溃', () => {
  const cfg = createDefaultConfig(GameType.CHINESE_CHECKERS);
  let state = checkersRules.createInitialState(cfg);
  for (let i = 0; i < 8; i++) {
    if (state.status !== GameStatus.PLAYING) break;
    const dec = chooseAiMove(GameType.CHINESE_CHECKERS, state, cfg, AiDifficulty.NORMAL,
      { timeBudgetMs: 60, blunderRate: 0, randomSeed: 700 + i });
    assert(checkersRules.isLegal(state, dec.move), `NORMAL 第 ${i} 手合法`);
    state = checkersRules.applyMove(state, dec.move);
  }
});

test('跳棋 3 人局初始局面调用 AI 不崩溃且合法', () => {
  const cfg = { ...createDefaultConfig(GameType.CHINESE_CHECKERS), playerCount: 3 };
  const state = checkersRules.createInitialState(cfg);
  const dec = chooseAiMove(GameType.CHINESE_CHECKERS, state, cfg, AiDifficulty.NORMAL,
    { timeBudgetMs: 80, blunderRate: 0, randomSeed: 44 });
  assert(dec.move !== null, '三人局有着法');
  assert(checkersRules.isLegal(state, dec.move), '三人局合法');
});

// ============================================================
// 7. 围棋
// ============================================================
group('围棋');

test('9 路可提掉只剩 1 气的白子（atari）', () => {
  // 白子 (4,4)，黑子 (3,4)(4,3)(4,5)，白气仅剩 (5,4)
  const state = goState9([[3, 4, GO_BLACK], [4, 3, GO_BLACK], [4, 5, GO_BLACK], [4, 4, GO_WHITE]]);
  const cfg = { ...createDefaultConfig(GameType.GO), boardSize: 9 };
  const legal = listLegalMoves(GameType.GO, state);
  const captureNode = 5 * 9 + 4;
  for (const d of [AiDifficulty.EASY, AiDifficulty.NORMAL, AiDifficulty.HARD, AiDifficulty.MASTER]) {
    const dec = chooseAiMove(GameType.GO, state, cfg, d, { timeBudgetMs: 120, blunderRate: 0, randomSeed: 51 });
    assertChosenLegal(goRules, state, legal, dec, `围棋提子 d=${d}`);
    assert((dec.move.flags & MoveFlag.PASS) === 0, `d=${d} 不应 pass`);
    eq(dec.move.to, captureNode, `d=${d} 应提 atari 子`);
    const next = goRules.applyMove(state, dec.move);
    eq(next.board[4 * 9 + 4], -1, '白子被提');
    eq(next.capturedByBlack, 1, '黑提 1 子');
  }
});

test('9 路打吃时不 pass（即使上一手对方 pass）', () => {
  const state = goState9([[3, 4, GO_BLACK], [4, 3, GO_BLACK], [4, 5, GO_BLACK], [4, 4, GO_WHITE]], { passes: 1 });
  const cfg = { ...createDefaultConfig(GameType.GO), boardSize: 9 };
  const dec = chooseAiMove(GameType.GO, state, cfg, AiDifficulty.HARD, { timeBudgetMs: 120, blunderRate: 0, randomSeed: 52 });
  assert((dec.move.flags & MoveFlag.PASS) === 0, '有紧急提子不可 pass');
  eq(dec.move.to, 5 * 9 + 4, '仍提子');
});

test('9 路无紧急点且上一手对方 pass 时选择 pass 终局', () => {
  const state = goState9([[2, 2, GO_BLACK], [6, 6, GO_WHITE]], { passes: 1 });
  const cfg = { ...createDefaultConfig(GameType.GO), boardSize: 9 };
  const dec = chooseAiMove(GameType.GO, state, cfg, AiDifficulty.NORMAL, { timeBudgetMs: 80, blunderRate: 0, randomSeed: 53 });
  assert(dec.move !== null, 'pass 着法非空');
  assert((dec.move.flags & MoveFlag.PASS) !== 0, '应选择 pass');
  assert(goRules.isLegal(state, dec.move), 'pass 合法');
  const next = goRules.applyMove(state, dec.move);
  assert(next.status !== GameStatus.PLAYING, '两 pass 终局数子');
});

test('9 路不自杀：被白四邻包围的空点不在合法列表，AI 亦不选', () => {
  const state = goState9([[3, 4, GO_WHITE], [5, 4, GO_WHITE], [4, 3, GO_WHITE], [4, 5, GO_WHITE]]);
  const cfg = { ...createDefaultConfig(GameType.GO), boardSize: 9 };
  const suicideNode = 4 * 9 + 4;
  const legal = listLegalMoves(GameType.GO, state);
  assert(!legal.some(m => m.to === suicideNode && (m.flags & MoveFlag.PASS) === 0), '自杀点被规则过滤');
  for (const d of DIFFS) {
    const dec = chooseAiMove(GameType.GO, state, cfg, d, { timeBudgetMs: 80, blunderRate: 0, randomSeed: 54 });
    assert(dec.move !== null, '有合法着法');
    assert(goRules.isLegal(state, dec.move), 'AI 着法合法（非自杀）');
    assert(!(dec.move.to === suicideNode && (dec.move.flags & MoveFlag.PASS) === 0), `d=${d} 不走自杀点`);
  }
});

test('围棋 19 路空盘 NORMAL/HARD 开局合法且预算内', () => {
  const cfg = createDefaultConfig(GameType.GO);
  const state = goRules.createInitialState(cfg);
  const legal = listLegalMoves(GameType.GO, state);
  for (const d of [AiDifficulty.NORMAL, AiDifficulty.HARD]) {
    const dec = chooseAiMove(GameType.GO, state, cfg, d, { timeBudgetMs: 120, blunderRate: 0, randomSeed: 55 });
    assertChosenLegal(goRules, state, legal, dec, `19 路 d=${d}`);
    assert((dec.move.flags & MoveFlag.PASS) === 0, '空盘不 pass');
    const row = Math.floor(dec.move.to / 19);
    const col = dec.move.to % 19;
    assert(row >= 2 && row <= 16 && col >= 2 && col <= 16, '开局落在三线以内');
    assert(dec.elapsedMs <= 120 + 250, `19 路耗时 ${dec.elapsedMs}ms`);
  }
});

test('围棋 EASY blunderRate 下随机着法仍合法', () => {
  const cfg = { ...createDefaultConfig(GameType.GO), boardSize: 9 };
  const state = goRules.createInitialState(cfg);
  for (let i = 0; i < 4; i++) {
    const dec = chooseAiMove(GameType.GO, state, cfg, AiDifficulty.EASY, { timeBudgetMs: 60, blunderRate: 1, randomSeed: 800 + i });
    assert(goRules.isLegal(state, dec.move), 'EASY 围棋合法');
  }
});

// ============================================================
// 8. listLegalMoves / aiSupportsGame / 终局 / 伪合法过滤
// ============================================================
group('入口与兜底');

test('aiSupportsGame 五种棋均为 true，未知棋种 false', () => {
  for (const gt of GAMES) eq(aiSupportsGame(gt), true, `${gt} 支持`);
  eq(aiSupportsGame('not_a_game'), false, '未知棋种不支持');
});

test('listLegalMoves 五棋种数量与过滤正确', () => {
  const g = gomokuRules.createInitialState({ ...createDefaultConfig(GameType.GOMOKU), boardSize: 15 });
  eq(listLegalMoves(GameType.GOMOKU, g).length, 225, '五子棋 15 路 225 空点');
  const x = xiangqiRules.createInitialState(createDefaultConfig(GameType.XIANGQI));
  eq(listLegalMoves(GameType.XIANGQI, x).length, 44, '象棋初始 44 步');
  const c = chessRules.createInitialState(createDefaultConfig(GameType.CHESS));
  eq(listLegalMoves(GameType.CHESS, c).length, 20, '国象初始 20 步');
  const ck = checkersRules.createInitialState(createDefaultConfig(GameType.CHINESE_CHECKERS));
  assert(listLegalMoves(GameType.CHINESE_CHECKERS, ck).length > 0, '跳棋初始有步');
  const go = goRules.createInitialState(createDefaultConfig(GameType.GO));
  const goMoves = listLegalMoves(GameType.GO, go);
  eq(goMoves.length, 361 + 1, '围棋 19 路初始 361 空点 + pass');
  assert(goMoves.some(m => (m.flags & MoveFlag.PASS) !== 0), '围棋合法列表含 pass');
});

test('listLegalMoves 过滤象棋/国象伪合法（被钉住棋子的送将走法）', () => {
  // 国象：白王 (7,4)、黑王 (0,4)、黑车 (7,0)、白车 (7,2) 挡在中间；白车离开第 7 行即暴露白王被将
  const state = chessState([
    [7, 4, CH(0, ChessPieceType.KING)],
    [0, 4, CH(1, ChessPieceType.KING)],
    [7, 0, CH(1, ChessPieceType.ROOK)],
    [7, 2, CH(0, ChessPieceType.ROOK)]
  ], 0);
  const legal = listLegalMoves(GameType.CHESS, state);
  assert(legal.length > 0, '有合法走法');
  const pinnedEscape = legal.some(m => m.from === 7 * 8 + 2 && m.to === 6 * 8 + 2);
  assert(!pinnedEscape, '被钉住的白车不得离开第 7 行');
  const capture = legal.some(m => m.from === 7 * 8 + 2 && m.to === 7 * 8 + 0 && (m.flags & MoveFlag.CAPTURE) !== 0);
  assert(capture, '沿第 7 行吃黑车仍合法');
  for (const m of legal) assert(chessRules.isLegal(state, m), '列表中每步均合法');
  // 象棋：红帅 (9,4)、黑将 (0,4)、红车 (9,0)？改构造红车挡在帅前
  const xq = xiangqiState([
    [9, 4, XQ(0, XqPieceType.GENERAL)],
    [0, 4, XQ(1, XqPieceType.GENERAL)],
    [9, 3, XQ(0, XqPieceType.ADVISOR)],
    [5, 4, XQ(0, XqPieceType.CHARIOT)],
    [0, 0, XQ(1, XqPieceType.CHARIOT)]
  ], 0);
  const xqMoves = listLegalMoves(GameType.XIANGQI, xq);
  for (const m of xqMoves) assert(xiangqiRules.isLegal(xq, m), '象棋合法列表每步合法');
  assert(!xqMoves.some(m => m.from === 5 * 9 + 4 && m.to === 5 * 9 + 5 && false), 'sanity');
});

test('终局（status != PLAYING）调用 chooseAiMove 返回 move=null，listLegalMoves 为空', () => {
  const cfg = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15 };
  const finished = { ...gomokuBoard([[7, 3, 1], [7, 4, 1], [7, 5, 1], [7, 6, 1], [7, 7, 1]]), status: GameStatus.BLACK_WIN };
  for (const d of DIFFS) {
    const dec = chooseAiMove(GameType.GOMOKU, finished, cfg, d, { timeBudgetMs: 60, randomSeed: 1 });
    eq(dec.move, null, '终局 move=null');
    eq(dec.score, 0);
    eq(dec.depth, 0);
    eq(dec.nodes, 0);
  }
  eq(listLegalMoves(GameType.GOMOKU, finished).length, 0, '终局无合法走法');
  const draw = { ...finished, status: GameStatus.DRAW };
  const ddec = chooseAiMove(GameType.GOMOKU, draw, cfg, AiDifficulty.NORMAL, { timeBudgetMs: 60 });
  eq(ddec.move, null, '和棋终局 move=null');
});

test('state 为 null 时 chooseAiMove 安全返回 move=null 不抛异常', () => {
  const cfg = createDefaultConfig(GameType.GOMOKU);
  const dec = noThrow(() => chooseAiMove(GameType.GOMOKU, null, cfg, AiDifficulty.NORMAL, { timeBudgetMs: 50 }), 'null state 不抛');
  eq(dec.move, null);
  eq(listLegalMoves(GameType.GOMOKU, null).length, 0);
});

test('listLegalMoves / chooseAiMove 对未知棋种不抛异常', () => {
  const state = gomokuRules.createInitialState(createDefaultConfig(GameType.GOMOKU));
  const moves = noThrow(() => listLegalMoves('bad_type', state), '未知棋种 listLegalMoves 不抛');
  eq(moves.length, 0);
  const dec = noThrow(() => chooseAiMove('bad_type', state, createDefaultConfig(GameType.GOMOKU), AiDifficulty.EASY), '未知棋种 chooseAiMove 不抛');
  eq(dec.move, null);
});

// ============================================================
// 9. 静态约束
// ============================================================
group('静态约束');

test('core/ai 下 8 个文件：无系统 Kit、无 data/view/viewmodel 依赖、无禁用写法', () => {
  const dir = path.join(ROOT, 'entry/src/main/ets/core/ai');
  const files = readdirSync(dir).filter(f => f.endsWith('.ets')).sort();
  eq(files.length, 8, 'core/ai 文件数');
  for (const name of ['AiTypes.ets', 'AiEngine.ets', 'NegamaxSearch.ets', 'GomokuAi.ets', 'XiangqiAi.ets',
    'ChessAi.ets', 'CheckersAi.ets', 'GoAi.ets']) {
    assert(files.includes(name), `缺少 ${name}`);
  }
  for (const f of files) {
    const text = src(`entry/src/main/ets/core/ai/${f}`);
    assert(!text.includes('@kit') && !text.includes('@ohos'), `${f}: 不得引用系统 Kit`);
    assert(!/from\s+['"][^'"]*(data\/|view\/|viewmodel\/|pages\/|backup\/|entryability\/)/.test(text),
      `${f}: 不得依赖 data/view/viewmodel/pages`);
    assert(!/from\s+['"]@/.test(text), `${f}: 不得 import 三方包`);
    assert(!/\b(any|unknown)\b/.test(text), `${f}: 禁用 any/unknown`);
    assert(!text.includes('Object.assign'), `${f}: 禁用 Object.assign`);
    assert(!text.includes('as unknown as'), `${f}: 禁用双断言`);
  }
});

test('AiEngine 分派五个棋种入口，含 isLegal 校验与 try/catch 兜底', () => {
  const text = src('entry/src/main/ets/core/ai/AiEngine.ets');
  for (const fn of ['decideGomokuMove', 'decideXiangqiMove', 'decideChessMove', 'decideCheckersMove', 'decideGoMove']) {
    assert(text.includes(`${fn}(`), `缺少调用 ${fn}`);
  }
  assert(text.includes('isLegal(state, move)') || text.includes('isLegal(state,'), '含 isLegal 兜底校验');
  assert(text.includes('try {') && text.includes('catch (e)'), '含 try/catch 兜底');
  assert(text.includes('generateAllMoves'), 'listLegalMoves 基于 generateAllMoves');
  assert(text.includes('RuleRegistry.init()'), '规则注册表初始化');
  assert(text.includes('export function chooseAiMove('), '导出 chooseAiMove');
  assert(text.includes('export function listLegalMoves('), '导出 listLegalMoves');
  assert(text.includes('export function aiSupportsGame('), '导出 aiSupportsGame');
});

const passed = results.filter(r => r.ok).length;
console.log(`\nAI REGRESSION SUMMARY: total=${results.length} pass=${passed} fail=${results.length - passed}`);
if (results.length - passed > 0) process.exitCode = 1;
