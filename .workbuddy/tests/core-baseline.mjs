// 核心逻辑自动化测试基线：直接执行 entry/src/main/ets/core 下真实 ArkTS 源码
// 运行：node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/core-baseline.mjs
import { writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { createDefaultConfig, GameStatus, GameType, MoveFlag } from '../../entry/src/main/ets/core/model/GameTypes.ets';
import { createPlaceMove, createStepMove } from '../../entry/src/main/ets/core/model/GameMove.ets';
import { RectTopology } from '../../entry/src/main/ets/core/topology/RectTopology.ets';
import { StarTopology } from '../../entry/src/main/ets/core/topology/StarTopology.ets';
import { RuleRegistry } from '../../entry/src/main/ets/core/rules/RuleRegistry.ets';
import { GomokuRules } from '../../entry/src/main/ets/core/rules/gomoku/GomokuRules.ets';
import { XiangqiRules, XqPieceType, XQ_EMPTY, XQ_ROWS, XQ_COLS } from '../../entry/src/main/ets/core/rules/xiangqi/XiangqiRules.ets';
import { ChessRules, ChessPieceType, CHESS_EMPTY } from '../../entry/src/main/ets/core/rules/chess/ChessRules.ets';
import { GoRules, GO_EMPTY, GO_BLACK, GO_WHITE } from '../../entry/src/main/ets/core/rules/go/GoRules.ets';
import { CheckersRules, CK_EMPTY } from '../../entry/src/main/ets/core/rules/checkers/CheckersRules.ets';
import { MoveRecorder } from '../../entry/src/main/ets/core/record/MoveRecorder.ets';
import { UndoManager } from '../../entry/src/main/ets/core/record/UndoManager.ets';
import { ReplayEngine } from '../../entry/src/main/ets/core/replay/ReplayEngine.ets';
import { LanProtocol, LanMessageType } from '../../entry/src/main/ets/core/net/LanProtocol.ets';
import { LanMatchHost, LanMatchClient, MemoryTransport } from '../../entry/src/main/ets/core/net/LanMatch.ets';

const results = [];
let currentGroup = '';
function group(name) { currentGroup = name; }

function test(name, fn) {
  try {
    const r = fn();
    if (r && typeof r.then === 'function') {
      throw new Error('Async test must use testAsync');
    }
    results.push({ group: currentGroup, name, ok: true });
    console.log(`PASS [${currentGroup}] ${name}`);
  } catch (e) {
    results.push({ group: currentGroup, name, ok: false, error: e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : String(e) });
    console.log(`FAIL [${currentGroup}] ${name} :: ${e && e.message ? e.message : e}`);
  }
}

async function testAsync(name, fn) {
  try {
    await fn();
    results.push({ group: currentGroup, name, ok: true });
    console.log(`PASS [${currentGroup}] ${name}`);
  } catch (e) {
    results.push({ group: currentGroup, name, ok: false, error: e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : String(e) });
    console.log(`FAIL [${currentGroup}] ${name} :: ${e && e.message ? e.message : e}`);
  }
}

function assert(cond, msg) {
  if (!cond) throw new Error(msg || 'assertion failed');
}
function eq(actual, expected, msg) {
  if (actual !== expected) throw new Error(`${msg || 'not equal'}: actual=${JSON.stringify(actual)} expected=${JSON.stringify(expected)}`);
}
function near(actual, expected, eps, msg) {
  if (Math.abs(actual - expected) > eps) throw new Error(`${msg || 'not near'}: actual=${actual} expected=${expected} eps=${eps}`);
}
function deepEq(actual, expected, msg) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) throw new Error(`${msg || 'deep not equal'}: actual=${JSON.stringify(actual)} expected=${JSON.stringify(expected)}`);
}
function throws(fn, msg) {
  let thrown = false;
  try { fn(); } catch (e) { thrown = true; }
  assert(thrown, msg || 'expected throw');
}

function cfg(gameType, overrides = {}) {
  return { ...createDefaultConfig(gameType), ...overrides };
}
function mkMove(from, to, extra = {}) {
  return { from, to, path: [], captured: [], promotion: 0, flags: MoveFlag.NONE, ...extra };
}
function blankBoard(n) { return Array(n).fill(-1); }
function findMove(moves, from, to) { return moves.find(m => m.from === from && m.to === to); }

RuleRegistry.init();

// ============================================================
// 1. RectTopology
// ============================================================
group('RectTopology');
test('9x10 nodeCount / toNode / getRow / getCol', () => {
  const t = new RectTopology(9, 10);
  eq(t.nodeCount, 90, 'nodeCount');
  eq(t.rows, 9); eq(t.cols, 10);
  eq(t.toNode(4, 7), 47);
  eq(t.toNode(-1, 0), -1); eq(t.toNode(9, 0), -1); eq(t.toNode(0, 10), -1);
  for (let n = 0; n < 90; n++) {
    eq(t.toNode(t.getRow(n), t.getCol(n)), n, `roundtrip ${n}`);
  }
});
test('15x15 nodeCount / 坐标往返 / 越界', () => {
  const t = new RectTopology(15, 15);
  eq(t.nodeCount, 225);
  eq(t.toNode(14, 14), 224);
  eq(t.getRow(224), 14); eq(t.getCol(224), 14);
  eq(t.toNode(15, 0), -1);
});
test('9x10 getLines 数量与合法性', () => {
  const lines = new RectTopology(9, 10).getLines();
  eq(lines.length, 39, '9x10 线数（横9+竖10+主对角10+副对角10）');
  for (const line of lines) assert(line.length >= 5, '线长>=5');
});
test('15x15 getLines 数量与缓存一致性', () => {
  const t = new RectTopology(15, 15);
  const lines = t.getLines();
  eq(lines.length, 72, '15x15 线数（横15+竖15+主对角21+副对角21）');
  assert(t.getLines() === lines, '返回缓存');
  for (const line of lines) assert(line.length >= 5);
});
test('getLayout 归一化与 getAllLayouts', () => {
  const t = new RectTopology(9, 10);
  deepEq(t.getLayout(0), { x: 0, y: 0 });
  deepEq(t.getLayout(89), { x: 1, y: 1 });
  near(t.getLayout(44).x, 4 / 9, 1e-9);
  near(t.getLayout(44).y, 0.5, 1e-9);
  const all = t.getAllLayouts();
  eq(all.length, 90);
  for (const p of all) assert(p.x >= 0 && p.x <= 1 && p.y >= 0 && p.y <= 1, '归一化区间');
});
test('getNeighbors 与 getJumpTarget/isInCorner 默认行为', () => {
  const t = new RectTopology(9, 10);
  deepEq(t.getNeighbors(0), [10, 1], 'dirs 顺序 [-1,0],[1,0],[0,-1],[0,1]');
  eq(t.getNeighbors(45).length, 4);
  eq(t.getJumpTarget(0, 1), -1);
  eq(t.isInCorner(0, 0), false);
});

// ============================================================
// 2. StarTopology
// ============================================================
group('StarTopology');
test('121 节点与 6 角各 10 格', () => {
  const t = new StarTopology();
  eq(t.nodeCount, 121);
  eq(t.getCornerCount(), 6);
  const allCorners = new Set();
  for (let k = 0; k < 6; k++) {
    const nodes = t.getCornerNodes(k);
    eq(nodes.length, 10, `角 ${k} 格数`);
    for (const n of nodes) {
      assert(t.isInCorner(n, k), `isInCorner(${n},${k})`);
      assert(!allCorners.has(n), '角不重叠');
      allCorners.add(n);
    }
  }
  eq(allCorners.size, 60);
  eq(t.isInCorner(0, 6), false);
  eq(t.getCornerNodes(-1).length, 0);
});
test('getNeighbors 六方向邻接对称', () => {
  const t = new StarTopology();
  let sixDeg = 0;
  for (let n = 0; n < 121; n++) {
    const nbs = t.getNeighbors(n);
    assert(nbs.length >= 1 && nbs.length <= 6, `度 ${n}`);
    assert(!nbs.includes(n) && new Set(nbs).size === nbs.length, '无自环重复');
    if (nbs.length === 6) sixDeg++;
    for (const b of nbs) assert(t.getNeighbors(b).includes(n), `对称 ${n}<->${b}`);
  }
  assert(sixDeg > 40, `中心区域六度节点应较多，实际 ${sixDeg}`);
});
test('getJumpTarget 跳点为对称点且非法输入返回 -1', () => {
  const t = new StarTopology();
  let jumpChecked = 0;
  for (let n = 0; n < 121; n++) {
    for (const nb of t.getNeighbors(n)) {
      const target = t.getJumpTarget(n, nb);
      if (target >= 0) {
        assert(t.getNeighbors(target).includes(nb), `对称 ${n}->${nb}->${target}`);
        jumpChecked++;
      }
    }
  }
  assert(jumpChecked > 100, `有效跳点数量 ${jumpChecked}`);
  eq(t.getJumpTarget(-1, 0), -1);
  eq(t.getJumpTarget(0, -1), -1);
  eq(t.getJumpTarget(0, 120), -1);
});
test('等比缩放布局（邻接距离一致且居中）', () => {
  const t = new StarTopology();
  const layouts = t.getAllLayouts();
  eq(layouts.length, 121);
  let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
  for (const p of layouts) {
    minX = Math.min(minX, p.x); maxX = Math.max(maxX, p.x);
    minY = Math.min(minY, p.y); maxY = Math.max(maxY, p.y);
  }
  near(minX + maxX, 1, 1e-9, 'x 居中');
  near(minY + maxY, 1, 1e-9, 'y 居中');
  const dists = [];
  for (let n = 0; n < 121; n++) {
    for (const nb of t.getNeighbors(n)) {
      const dx = layouts[n].x - layouts[nb].x;
      const dy = layouts[n].y - layouts[nb].y;
      dists.push(Math.hypot(dx, dy));
    }
  }
  const dmin = Math.min(...dists), dmax = Math.max(...dists);
  near(dmin, dmax, 1e-9, '所有邻接边在归一化空间中等长');
  assert(dmin > 0, '边长>0');
});

// ============================================================
// 3. GomokuRules
// ============================================================
group('GomokuRules');
const gomoku = new GomokuRules();
const gomokuCfg = cfg(GameType.GOMOKU, { boardSize: 15 });
test('初始局面与合法落子', () => {
  const s0 = gomoku.createInitialState(gomokuCfg);
  eq(s0.board.length, 225);
  eq(s0.sideToMove, 0);
  eq(s0.status, GameStatus.PLAYING);
  eq(s0.forbiddenEnabled, gomokuCfg.forbiddenEnabled, '禁手开关来自 config');
  eq(gomoku.getResult(s0), null);
  eq(gomoku.generateAllMoves(s0).length, 225);
  const m = createPlaceMove(112);
  assert(gomoku.isLegal(s0, m));
  const s1 = gomoku.applyMove(s0, m);
  eq(s1.board[112], GomokuRules.BLACK);
  eq(s1.sideToMove, 1);
  eq(s1.stoneCount, 1);
  eq(s1.lastMoveNode, 112);
  eq(s0.board[112], -1, '纯函数不修改入参');
  assert(!gomoku.isLegal(s1, createPlaceMove(112)), '已有子非法');
  assert(!gomoku.isLegal(s1, createPlaceMove(-1)), '越界非法');
  throws(() => gomoku.applyMove(s1, createPlaceMove(112)));
});
test('连五判胜与记谱', () => {
  const s0 = gomoku.createInitialState(gomokuCfg);
  const b = s0.board.slice();
  for (let c = 2; c <= 5; c++) b[7 * 15 + c] = GomokuRules.BLACK;
  const s = { ...s0, board: b, sideToMove: 0 };
  const mv = createPlaceMove(7 * 15 + 6);
  eq(gomoku.toNotation(s, mv), 'G8');
  eq(gomoku.toNotation(s, createPlaceMove(0)), 'A15');
  eq(gomoku.toNotation(s, createPlaceMove(224)), 'O1');
  const s1 = gomoku.applyMove(s, mv);
  eq(s1.status, GameStatus.BLACK_WIN);
  const res = gomoku.getResult(s1);
  eq(res.winner, 0); eq(res.reason, 'five_in_row');
  assert(!gomoku.isLegal(s1, createPlaceMove(0)), '终局后不可落子');
});
test('黑棋长连禁手开/关', () => {
  const s0 = gomoku.createInitialState({ ...gomokuCfg, forbiddenEnabled: false });
  const b = s0.board.slice();
  for (let c = 2; c <= 6; c++) b[7 * 15 + c] = GomokuRules.BLACK;
  const s = { ...s0, board: b, sideToMove: 0, forbiddenEnabled: false };
  const mv = createPlaceMove(7 * 15 + 7); // 形成 6 连
  eq(gomoku.applyMove(s, mv).status, GameStatus.BLACK_WIN);
  const sForbidden = { ...s, forbiddenEnabled: true };
  const s1 = gomoku.applyMove(sForbidden, mv);
  eq(s1.status, GameStatus.WHITE_WIN, '禁手开启时长连判白胜');
  eq(s1.forbiddenEnabled, true, '禁手开关随局面传递');
  assert(gomoku.getResult(s1).detail.includes('禁手'));
});
test('棋盘填满和棋', () => {
  const size = 9;
  const small = cfg(GameType.GOMOKU, { boardSize: size });
  const s0 = gomoku.createInitialState(small);
  const b = blankBoard(size * size);
  // 斜条纹 pattern ((r + 2c) % 4 < 2)，四方向最大连长 3，无五连
  for (let r = 0; r < size; r++) {
    for (let c = 0; c < size; c++) {
      b[r * size + c] = ((r + 2 * c) % 4 < 2) ? 1 : 2;
    }
  }
  const last = 40;
  b[last] = -1;
  // 校验该空位落任一子均不成五
  for (const stone of [1, 2]) {
    const t = b.slice(); t[last] = stone;
    assert(gomoku.maxRunLength(t, last, stone) < 5, 'pattern 不应成五');
  }
  const s = { ...s0, board: b, sideToMove: 0, stoneCount: size * size - 1 };
  const s1 = gomoku.applyMove(s, createPlaceMove(last));
  eq(s1.status, GameStatus.DRAW);
  eq(gomoku.getResult(s1).reason, 'board_full');
});

// ============================================================
// 4. XiangqiRules
// ============================================================
group('XiangqiRules');
const xq = new XiangqiRules();
const xqCfg = cfg(GameType.XIANGQI, { playerCount: 2 });
const xqNode = (r, c) => r * XQ_COLS + c;
function xqState(overrides = {}) {
  return { ...xq.createInitialState(xqCfg), ...overrides };
}
function xqEmptyExcept(pieces, sideToMove = 0, extra = {}) {
  const b = blankBoard(XQ_ROWS * XQ_COLS);
  for (const [r, c, side, type] of pieces) b[xqNode(r, c)] = XiangqiRules.pieceOf(side, type);
  return xqState({ board: b, sideToMove, positionHistory: [], ...extra });
}
test('90 节点初始摆子与开局合法走法数', () => {
  const s = xq.createInitialState(xqCfg);
  eq(s.board.length, 90);
  eq(s.board.filter(p => p !== XQ_EMPTY).length, 32);
  eq(s.sideToMove, 0);
  eq(xq.findGeneral(s.board, 0), xqNode(9, 4));
  eq(xq.findGeneral(s.board, 1), xqNode(0, 4));
  eq(xq.generateAllMoves(s).length, 44, '中国象棋开局 44 种合法走法');
});
test('车/炮/兵走法合法性', () => {
  // 车：直线通行，遇己子止、可吃敌子
  const s = xqEmptyExcept([[5, 0, 0, XqPieceType.CHARIOT], [5, 8, 1, XqPieceType.SOLDIER], [7, 0, 0, XqPieceType.SOLDIER]]);
  const from = xqNode(5, 0);
  const moves = xq.generateMoves(s, from);
  assert(findMove(moves, from, xqNode(5, 8)), '车可吃敌子');
  assert(!findMove(moves, from, xqNode(7, 0)), '车不可越己子');
  assert(!findMove(moves, from, xqNode(4, 1)), '车不可斜走');
  // 炮：隔一子吃，不吃炮架、不吃隔两子
  const s2 = xqEmptyExcept([
    [5, 1, 0, XqPieceType.CANNON], [5, 3, 0, XqPieceType.SOLDIER],
    [5, 6, 1, XqPieceType.CHARIOT], [5, 8, 1, XqPieceType.SOLDIER]
  ]);
  const m2 = xq.generateMoves(s2, xqNode(5, 1));
  assert(findMove(m2, xqNode(5, 1), xqNode(5, 6)), '炮隔子吃敌');
  assert(!findMove(m2, xqNode(5, 1), xqNode(5, 3)), '炮不吃炮架');
  assert(!findMove(m2, xqNode(5, 1), xqNode(5, 8)), '炮不可隔两子吃');
  assert(findMove(m2, xqNode(5, 1), xqNode(5, 2)), '炮可走空点');
  // 兵：未过河只进，过河可横走
  const s3 = xqEmptyExcept([[6, 4, 0, XqPieceType.SOLDIER]], 0, { sideToMove: 0 });
  const m3 = xq.generateMoves(s3, xqNode(6, 4));
  eq(m3.length, 1); eq(m3[0].to, xqNode(5, 4));
  const s4 = xqEmptyExcept([[4, 4, 0, XqPieceType.SOLDIER]]);
  eq(xq.generateMoves(s4, xqNode(4, 4)).length, 3, '过河兵三方向');
});
test('蹩马腿', () => {
  const s = xqEmptyExcept([[5, 4, 0, XqPieceType.HORSE], [4, 4, 1, XqPieceType.SOLDIER]]);
  const m = xq.generateMoves(s, xqNode(5, 4));
  assert(!findMove(m, xqNode(5, 4), xqNode(3, 3)), '上腿被蹩');
  assert(!findMove(m, xqNode(5, 4), xqNode(3, 5)), '上腿被蹩');
  assert(findMove(m, xqNode(5, 4), xqNode(7, 3)), '下腿可走');
  eq(m.length, 6);
});
test('飞将（将帅照面）非法', () => {
  const s = xqEmptyExcept([[9, 4, 0, XqPieceType.GENERAL], [0, 4, 1, XqPieceType.GENERAL]]);
  assert(xq.isInCheck(s.board, 0), '照面视为被将');
  // generateMoves 生成伪合法走法，照面过滤在 isLegal 中完成
  assert(xq.generateMoves(s, xqNode(9, 4)).some(m => m.to === xqNode(8, 4)), '伪合法集合含同列推进');
  assert(!xq.isLegal(s, mkMove(xqNode(9, 4), xqNode(8, 4))), '不能沿同列照面');
  assert(xq.isLegal(s, mkMove(xqNode(9, 4), xqNode(9, 3))), '离开同列合法');
});
test('将杀判定', () => {
  const s = xqEmptyExcept([
    [0, 4, 1, XqPieceType.GENERAL],
    [1, 0, 0, XqPieceType.CHARIOT],
    [2, 4, 0, XqPieceType.CHARIOT],
    [0, 8, 0, XqPieceType.CHARIOT],
    [9, 4, 0, XqPieceType.GENERAL]
  ]);
  const mv = mkMove(xqNode(1, 0), xqNode(0, 0));
  assert(xq.isLegal(s, mv), '车横移合法');
  const s1 = xq.applyMove(s, mv);
  eq(s1.status, GameStatus.RED_WIN);
  eq(xq.getResult(s1).reason, 'checkmate');
});
test('困毙判负（中国象棋）', () => {
  // 红双车控制 (0,3)/(0,5)/(1,4)，均不经由 (0,4)，故黑将未被将军却无路可走
  const s = xqEmptyExcept([
    [0, 4, 1, XqPieceType.GENERAL],
    [1, 5, 0, XqPieceType.CHARIOT],
    [5, 3, 0, XqPieceType.CHARIOT],
    [5, 4, 0, XqPieceType.SOLDIER], // 遮断飞将
    [9, 4, 0, XqPieceType.GENERAL]
  ]);
  const mv = mkMove(xqNode(5, 3), xqNode(1, 3));
  assert(xq.isLegal(s, mv));
  const s1 = xq.applyMove(s, mv);
  eq(s1.status, GameStatus.RED_WIN, '黑方无子可动，中国象棋困毙判负=红胜');
  eq(s1.inCheck, false, '未被将军');
  eq(xq.getResult(s1).reason, 'stalemate');
});
test('长将判负', () => {
  const s = xqEmptyExcept([
    [0, 4, 1, XqPieceType.GENERAL],
    [9, 4, 0, XqPieceType.GENERAL],
    [1, 3, 0, XqPieceType.CHARIOT],
    [5, 8, 1, XqPieceType.CHARIOT]
  ], 0, { continuousCheckCount: 5, lastCheckSide: 0 });
  // 红车 1,3 -> 1,4 将军黑将（第 6 次连续将军）
  const mv = mkMove(xqNode(1, 3), xqNode(1, 4));
  assert(xq.isLegal(s, mv));
  const s1 = xq.applyMove(s, mv);
  eq(s1.status, GameStatus.BLACK_WIN);
  eq(xq.getResult(s1).reason, 'perpetual_check');
});
test('三次重复局面判和', () => {
  const s = xqEmptyExcept([
    [0, 4, 1, XqPieceType.GENERAL],
    [9, 4, 0, XqPieceType.GENERAL],
    [5, 0, 0, XqPieceType.CHARIOT],
    [5, 4, 1, XqPieceType.SOLDIER] // 阻断飞将，避免开局即照面
  ]);
  let cur = s;
  const cycle = [
    [xqNode(5, 0), xqNode(4, 0)],
    [xqNode(0, 4), xqNode(0, 3)],
    [xqNode(4, 0), xqNode(5, 0)],
    [xqNode(0, 3), xqNode(0, 4)]
  ];
  let endedAt = -1;
  for (let i = 0; i < 12; i++) {
    const [f, t] = cycle[i % 4];
    const mv = mkMove(f, t);
    assert(xq.isLegal(cur, mv), `第 ${i + 1} 步合法`);
    cur = xq.applyMove(cur, mv);
    if (cur.status !== GameStatus.PLAYING) { endedAt = i + 1; break; }
  }
  eq(endedAt, 9, '第 9 步形成第 3 次重复');
  eq(cur.status, GameStatus.DRAW);
  eq(xq.getResult(cur).reason, 'repetition');
});

// ============================================================
// 5. ChessRules
// ============================================================
group('ChessRules');
const chess = new ChessRules();
const chessCfg = cfg(GameType.CHESS, { playerCount: 2 });
const chNode = (r, c) => r * 8 + c;
function chessState(overrides = {}) {
  return { ...chess.createInitialState(chessCfg), ...overrides };
}
function chessEmptyExcept(pieces, sideToMove = 0, extra = {}) {
  const b = blankBoard(64);
  for (const [r, c, side, type] of pieces) b[chNode(r, c)] = ChessRules.pieceOf(side, type);
  return chessState({ board: b, sideToMove, positionHistory: [], ...extra });
}
const WK = [7, 4, 0, ChessPieceType.KING], BK = [0, 4, 1, ChessPieceType.KING];
test('64 节点初始摆子与 20 个开局走法', () => {
  const s = chess.createInitialState(chessCfg);
  eq(s.board.length, 64);
  eq(s.board.filter(p => p !== CHESS_EMPTY).length, 32);
  eq(s.castlingRights, 15);
  eq(chess.generateAllMoves(s).length, 20);
});
test('王车易位（短/长）与非法易位', () => {
  const s = chessState();
  const b = s.board.slice();
  b[chNode(7, 5)] = CHESS_EMPTY; b[chNode(7, 6)] = CHESS_EMPTY; // f1,g1
  const st = { ...s, board: b };
  const kingSide = findMove(chess.generateMoves(st, chNode(7, 4)), chNode(7, 4), chNode(7, 6));
  assert(kingSide && (kingSide.flags & MoveFlag.CASTLE_KING_SIDE) !== 0, '存在短易位');
  const s1 = chess.applyMove(st, kingSide);
  eq(s1.board[chNode(7, 6)], ChessRules.pieceOf(0, ChessPieceType.KING));
  eq(s1.board[chNode(7, 5)], ChessRules.pieceOf(0, ChessPieceType.ROOK));
  eq(s1.board[chNode(7, 7)], CHESS_EMPTY);
  eq(chess.toNotation(st, kingSide), 'O-O');
  // 长易位
  const b2 = s.board.slice();
  for (const c of [1, 2, 3]) b2[chNode(7, c)] = CHESS_EMPTY;
  const st2 = { ...s, board: b2 };
  const queenSide = findMove(chess.generateMoves(st2, chNode(7, 4)), chNode(7, 4), chNode(7, 2));
  assert(queenSide && (queenSide.flags & MoveFlag.CASTLE_QUEEN_SIDE) !== 0, '存在长易位');
  const s2 = chess.applyMove(st2, queenSide);
  eq(s2.board[chNode(7, 2)], ChessRules.pieceOf(0, ChessPieceType.KING));
  eq(s2.board[chNode(7, 3)], ChessRules.pieceOf(0, ChessPieceType.ROOK));
  // 王经过被攻击格不能易位：黑车在 f8 攻击 f1
  const b3 = b2.slice(); b3[chNode(0, 5)] = ChessRules.pieceOf(1, ChessPieceType.ROOK);
  assert(!findMove(chess.generateMoves({ ...s, board: b3 }, chNode(7, 4)), chNode(7, 4), chNode(7, 6)), 'f1 被攻击时禁止短易位');
});
test('吃过路兵', () => {
  const s = chessEmptyExcept([
    [3, 4, 0, ChessPieceType.PAWN], [3, 3, 1, ChessPieceType.PAWN], WK, BK
  ], 0, { enPassantTarget: chNode(2, 3) });
  const mv = findMove(chess.generateMoves(s, chNode(3, 4)), chNode(3, 4), chNode(2, 3));
  assert(mv && (mv.flags & MoveFlag.EN_PASSANT) !== 0, '生成吃过路兵走法');
  deepEq(mv.captured, [chNode(3, 3)]);
  const s1 = chess.applyMove(s, mv);
  eq(s1.board[chNode(3, 3)], CHESS_EMPTY, '被吃过路兵移除');
  eq(s1.board[chNode(2, 3)], ChessRules.pieceOf(0, ChessPieceType.PAWN));
});
test('兵升变四选一', () => {
  const s = chessEmptyExcept([[1, 0, 0, ChessPieceType.PAWN], [0, 7, 1, ChessPieceType.KING], [7, 7, 0, ChessPieceType.KING]], 0);
  const promos = chess.generateMoves(s, chNode(1, 0)).filter(m => m.to === chNode(0, 0));
  eq(promos.length, 4);
  deepEq(promos.map(m => m.promotion).sort(), [2, 3, 4, 5]);
  for (const mv of promos) {
    const s1 = chess.applyMove(s, mv);
    eq(s1.board[chNode(0, 0)], ChessRules.pieceOf(0, mv.promotion));
    assert(chess.toNotation(s, mv).includes('=' + chess.toNotation(s, mv).slice(-1)) || chess.toNotation(s, mv).includes('=Q') || chess.toNotation(s, mv).includes('=R') || chess.toNotation(s, mv).includes('=B') || chess.toNotation(s, mv).includes('=N'));
  }
  assert(chess.toNotation(s, promos.find(m => m.promotion === 2)).includes('=Q'));
});
test('将杀（愚人杀）', () => {
  const s = chess.createInitialState(chessCfg);
  const seq = [[chNode(6, 5), chNode(5, 5)], [chNode(1, 4), chNode(3, 4)],
    [chNode(6, 6), chNode(4, 6)], [chNode(0, 3), chNode(4, 7)]];
  let cur = s;
  for (const [f, t] of seq) {
    const mv = findMove(chess.generateMoves(cur, f), f, t);
    assert(mv, `走法 ${f}->${t} 应合法`);
    cur = chess.applyMove(cur, mv);
  }
  eq(cur.status, GameStatus.BLACK_WIN);
  eq(chess.getResult(cur).reason, 'checkmate');
});
test('逼和', () => {
  const s = chessEmptyExcept([
    [1, 5, 0, ChessPieceType.KING],
    [3, 6, 0, ChessPieceType.QUEEN],
    [0, 7, 1, ChessPieceType.KING]
  ], 0);
  const mv = mkMove(chNode(3, 6), chNode(2, 6));
  assert(chess.isLegal(s, mv));
  const s1 = chess.applyMove(s, mv);
  eq(s1.status, GameStatus.DRAW);
  eq(s1.inCheck, false);
  eq(chess.getResult(s1).reason, 'stalemate');
});
test('子力不足判和', () => {
  assert(chess.isInsufficientMaterial([-1, 1].concat(Array(62).fill(-1))), 'K vs K');
  const bKB = Array(64).fill(-1); bKB[0] = 1; bKB[63] = 17; bKB[9] = 4;
  assert(chess.isInsufficientMaterial(bKB), 'K+B vs K');
  const bKN = Array(64).fill(-1); bKN[0] = 1; bKN[63] = 17; bKN[9] = 5;
  assert(chess.isInsufficientMaterial(bKN), 'K+N vs K');
  const bKQ = bKN.slice(); bKQ[9] = 2;
  assert(!chess.isInsufficientMaterial(bKQ), 'K+Q 非不足');
  const s = chessEmptyExcept([
    [0, 7, 1, ChessPieceType.KING], [7, 7, 0, ChessPieceType.KING],
    [1, 0, 0, ChessPieceType.KING], [0, 0, 1, ChessPieceType.QUEEN]
  ], 0);
  const mv = findMove(chess.generateMoves(s, chNode(1, 0)), chNode(1, 0), chNode(0, 0));
  assert(mv && (mv.flags & MoveFlag.CAPTURE) !== 0, '王吃掉最后一枚非王棋子');
  const s1 = chess.applyMove(s, mv);
  eq(s1.status, GameStatus.DRAW, '吃后 K vs K 判和');
  eq(chess.getResult(s1).reason, 'insufficient_material');
});

// ============================================================
// 6. GoRules
// ============================================================
group('GoRules');
const go = new GoRules();
const goCfg = cfg(GameType.GO, { boardSize: 9, komi: 7.5 });
const goNode = (r, c) => r * 9 + c;
function goState(overrides = {}) {
  return { ...go.createInitialState(goCfg), ...overrides };
}
function goFromMap(map, sideToMove = 0, extra = {}) {
  const b = blankBoard(81);
  for (const [r, c, stone] of map) b[goNode(r, c)] = stone;
  return goState({ board: b, sideToMove, ...extra });
}
test('初始局面与配置校验', () => {
  const s = go.createInitialState(goCfg);
  eq(s.board.length, 81);
  eq(s.komi, 7.5);
  eq(s.koPoint, -1);
  assert(go.validateConfig(goCfg).valid);
  assert(!go.validateConfig(cfg(GameType.GO, { boardSize: 15 })).valid, '仅支持 9/13/19');
});
test('提子（单子与整块）', () => {
  // 白单子 (2,2) 仅剩 (2,3) 一气，黑落 (2,3) 提之
  const s = goFromMap([
    [1, 2, GO_BLACK], [2, 1, GO_BLACK], [3, 2, GO_BLACK], [2, 2, GO_WHITE]
  ], 0);
  const mv = mkMove(-1, goNode(2, 3));
  assert(go.isLegal(s, mv));
  const s1 = go.applyMove(s, mv);
  eq(s1.board[goNode(2, 2)], GO_EMPTY);
  eq(s1.capturedByBlack, 1);
  // 整块两子
  const s2 = goFromMap([
    [2, 2, GO_WHITE], [2, 3, GO_WHITE],
    [1, 2, GO_BLACK], [2, 1, GO_BLACK], [3, 2, GO_BLACK],
    [1, 3, GO_BLACK], [3, 3, GO_BLACK], [2, 4, GO_BLACK]
  ], 0);
  const s3 = go.applyMove(s2, mkMove(-1, goNode(1, 1))); // 不提子？改在唯一气 (1,?) 
  // 上面白块气为 (1,2)B(1,3)B(2,1)B(2,4)B(3,2)B(3,3)B，已无气 → 改为合法提子测试：白块气仅 (1,4)
  const s4 = goFromMap([
    [2, 2, GO_WHITE], [2, 3, GO_WHITE],
    [1, 2, GO_BLACK], [2, 1, GO_BLACK], [3, 2, GO_BLACK],
    [3, 3, GO_BLACK], [2, 4, GO_BLACK]
  ], 0);
  const mv4 = mkMove(-1, goNode(1, 3));
  assert(go.isLegal(s4, mv4), '提两块气');
  const s5 = go.applyMove(s4, mv4);
  eq(s5.board[goNode(2, 2)], GO_EMPTY);
  eq(s5.board[goNode(2, 3)], GO_EMPTY);
  eq(s5.capturedByBlack, 2);
  void s3;
});
test('自杀禁着', () => {
  // 中心 (2,2) 被白完全包围，黑落子自杀
  const s = goFromMap([
    [1, 2, GO_WHITE], [2, 1, GO_WHITE], [2, 3, GO_WHITE], [3, 2, GO_WHITE]
  ], 0);
  assert(!go.isLegal(s, mkMove(-1, goNode(2, 2))), '自杀非法');
  throws(() => go.applyMove(s, mkMove(-1, goNode(2, 2))));
  // 但提子后自身有气则合法（见提子用例）
  const s2 = goFromMap([
    [1, 2, GO_BLACK], [2, 1, GO_BLACK], [3, 2, GO_BLACK], [2, 2, GO_WHITE]
  ], 0);
  assert(go.isLegal(s2, mkMove(-1, goNode(2, 3))), '提子使自身有气，合法');
});
test('简单打劫 koPoint', () => {
  // 标准劫形：黑提 (2,3) 吃白 (2,2)，黑子仅剩 (2,2) 一气
  const s = goFromMap([
    [1, 2, GO_BLACK], [2, 1, GO_BLACK], [3, 2, GO_BLACK],
    [1, 3, GO_WHITE], [2, 2, GO_WHITE], [2, 4, GO_WHITE], [3, 3, GO_WHITE]
  ], 0);
  const cap = mkMove(-1, goNode(2, 3));
  const s1 = go.applyMove(s, cap);
  eq(s1.board[goNode(2, 2)], GO_EMPTY);
  eq(s1.koPoint, goNode(2, 2), '劫眼设置');
  assert(!go.isLegal(s1, mkMove(-1, goNode(2, 2))), '劫禁着');
  const s2 = go.applyMove(s1, mkMove(-1, goNode(0, 0)));
  eq(s2.koPoint, -1, '他处落子解除劫');
  const s2b = go.applyMove(s2, mkMove(-1, goNode(8, 8))); // 黑他处落子，轮到白
  assert(go.isLegal(s2b, mkMove(-1, goNode(2, 2))), '解劫后可回提');
  const s3 = go.applyMove(s2b, mkMove(-1, goNode(2, 2)));
  eq(s3.board[goNode(2, 3)], GO_EMPTY);
  eq(s3.koPoint, goNode(2, 3));
});
test('连续两次 pass 数子终局与贴目计分', () => {
  let s = goFromMap([
    [0, 0, GO_BLACK], [0, 1, GO_BLACK], [1, 0, GO_BLACK],
    [8, 8, GO_WHITE], [8, 7, GO_WHITE]
  ], 0);
  const pass = { from: -1, to: -1, path: [], captured: [], promotion: 0, flags: MoveFlag.PASS };
  s = go.applyMove(s, pass);
  eq(s.consecutivePasses, 1);
  eq(s.status, GameStatus.PLAYING);
  s = go.applyMove(s, pass);
  eq(s.consecutivePasses, 2);
  assert(s.status !== GameStatus.PLAYING, '两次 pass 终局');
  const scores = go.computeScore(s);
  eq(scores.length, 2);
  assert(go.getResult(s).detail.includes('贴 7.5'), '计分含贴目');
  assert(go.getResult(s).detail.includes(String(scores[0])) && go.getResult(s).detail.includes(String(scores[1])));
});

// ============================================================
// 7. CheckersRules
// ============================================================
group('CheckersRules');
const ck = new CheckersRules();
const star = new StarTopology();
test('2~6 人初始化', () => {
  for (let p = 2; p <= 6; p++) {
    const c = cfg(GameType.CHINESE_CHECKERS, { playerCount: p });
    assert(ck.validateConfig(c).valid, `${p} 人配置合法`);
    const s = ck.createInitialState(c);
    eq(s.board.length, 121);
    eq(s.playerCount, p);
    eq(s.homeCorners.length, p);
    eq(s.targetCorners.length, p);
    eq(s.board.filter(x => x !== CK_EMPTY).length, p * 10, `${p} 人总子数`);
    for (let i = 0; i < p; i++) eq(s.targetCorners[i], (s.homeCorners[i] + 3) % 6);
    for (let i = 0; i < p; i++) {
      const home = star.getCornerNodes(s.homeCorners[i]);
      for (const n of home) eq(CheckersRules.sideOf(s.board[n]), i, `${p} 人玩家 ${i} 起始角`);
    }
  }
  assert(!ck.validateConfig(cfg(GameType.CHINESE_CHECKERS, { playerCount: 1 })).valid);
  assert(!ck.validateConfig(cfg(GameType.CHINESE_CHECKERS, { playerCount: 7 })).valid);
});
test('单步走法', () => {
  const s = ck.createInitialState(cfg(GameType.CHINESE_CHECKERS, { playerCount: 2 }));
  const base = star.getCornerNodes(0)[0]; // 角与中心六边形唯一邻接点
  const tip = base;
  const moves = ck.generateMoves(s, tip);
  assert(moves.length >= 1, '角基点有合法单步');
  const step = moves.find(m => m.path.length === 0);
  assert(step, '存在单步');
  eq(s.board[tip], CheckersRules.pieceOf(0));
  const s1 = ck.applyMove(s, step);
  eq(s1.board[tip], CK_EMPTY);
  eq(s1.board[step.to], CheckersRules.pieceOf(0));
  eq(s1.sideToMove, 1);
});
test('DFS 连跳（多跳与路径）', () => {
  const s0 = ck.createInitialState(cfg(GameType.CHINESE_CHECKERS, { playerCount: 2 }));
  const b = blankBoard(121);
  // 在中心找一个两连跳链
  let chain = null;
  for (let a = 0; a < 121 && !chain; a++) {
    for (const nb1 of star.getNeighbors(a)) {
      const c = star.getJumpTarget(a, nb1);
      if (c < 0) continue;
      for (const nb2 of star.getNeighbors(c)) {
        const e = star.getJumpTarget(c, nb2);
        if (e >= 0 && e !== a && e !== c && nb2 !== nb1 && nb2 !== c) {
          chain = { a, nb1, c, nb2, e }; break;
        }
      }
      if (chain) break;
    }
  }
  assert(chain, '找到两连跳拓扑链');
  b[chain.a] = CheckersRules.pieceOf(0);
  b[chain.nb1] = CheckersRules.pieceOf(1);
  b[chain.nb2] = CheckersRules.pieceOf(1);
  const s = { ...s0, board: b, sideToMove: 0 };
  const moves = ck.generateMoves(s, chain.a);
  const multi = moves.find(m => m.to === chain.e && m.path.length === 2);
  assert(multi, '存在两步连跳走法');
  eq(multi.flags, MoveFlag.MULTI_JUMP);
  deepEq(multi.path, [chain.c, chain.e]);
  const s1 = ck.applyMove(s, multi);
  eq(s1.board[chain.a], CK_EMPTY);
  eq(s1.board[chain.e], CheckersRules.pieceOf(0));
  eq(s1.board[chain.nb1], CheckersRules.pieceOf(1), '被跨棋子不移除');
  assert(ck.toNotation(s, multi).includes('2 连跳'));
});
test('全部进入对面角获胜', () => {
  const s0 = ck.createInitialState(cfg(GameType.CHINESE_CHECKERS, { playerCount: 2 }));
  const target = s0.targetCorners[0];
  const cornerNodes = star.getCornerNodes(target);
  const b = blankBoard(121);
  for (let i = 1; i < 10; i++) b[cornerNodes[i]] = CheckersRules.pieceOf(0);
  const emptyCornerNode = cornerNodes[0]; // 角基点，与中心六边形相邻
  // 在角外找相邻空点放第 10 枚己子
  const outside = star.getNeighbors(emptyCornerNode).find(n => !cornerNodes.includes(n));
  assert(outside !== undefined, '存在角外邻点');
  b[outside] = CheckersRules.pieceOf(0);
  const s = { ...s0, board: b, sideToMove: 0 };
  assert(!ck.isPlayerFinished(s, 0));
  const mv = mkMove(outside, emptyCornerNode);
  assert(ck.isLegal(s, mv), '最后一步入角合法');
  const s1 = ck.applyMove(s, mv);
  assert(ck.isPlayerFinished(s1, 0));
  eq(s1.status, GameStatus.BLACK_WIN);
  eq(ck.getResult(s1).reason, 'all_home');
  eq(ck.getResult(s1).winner, 0);
});

// ============================================================
// 8. MoveRecorder / UndoManager / ReplayEngine
// ============================================================
group('MoveRecorder');
function rec(index) {
  return { index, side: index % 2, from: -1, to: 100 + index, path: [], captured: [],
    promotion: 0, flags: 0, notation: `N${index}`, timestamp: 1000 + index, elapsedMs: index * 10 };
}
test('追加与截断', () => {
  const r = new MoveRecorder(1000);
  eq(r.getLast(), null);
  const a = r.append(0, createPlaceMove(10), 'A1');
  const b = r.append(1, createPlaceMove(20), 'B2');
  const c = r.append(0, createPlaceMove(30), 'C3');
  eq(r.getCount(), 3);
  eq(a.index, 0); eq(b.index, 1); eq(c.index, 2);
  eq(a.elapsedMs, 0, '首步耗时 0');
  eq(r.getLast().notation, 'C3');
  r.truncateTo(1);
  eq(r.getCount(), 1);
  eq(r.getLast().notation, 'A1');
  r.truncateTo(99); eq(r.getCount(), 1);
  r.truncateTo(-1); eq(r.getCount(), 1);
  eq(r.append(1, createPlaceMove(40), 'D4').index, 1, '截断后继续追加');
});

group('UndoManager');
test('配额扣减与重做不返还配额', () => {
  const u = new UndoManager(2);
  u.pushMove(rec(0)); u.pushMove(rec(1)); u.pushMove(rec(2));
  eq(u.getCursor(), 3);
  eq(u.getLastActiveMove().notation, 'N2');
  const u1 = u.undo(); eq(u1.notation, 'N2'); eq(u.getRemaining(), 1);
  const u2 = u.undo(); eq(u2.notation, 'N1'); eq(u.getRemaining(), 0);
  assert(!u.canUndo());
  eq(u.undo(), null);
  const r1 = u.redo(); eq(r1.notation, 'N1');
  const r2 = u.redo(); eq(r2.notation, 'N2');
  eq(u.getCursor(), 3);
  eq(u.getRemaining(), 0, '重做不返还配额');
  assert(!u.canUndo(), '配额用尽不可再撤销');
  u.pushMove(rec(3));
  assert(!u.canRedo(), '新走法清空重做栈');
});
test('无限配额与边界', () => {
  const u = new UndoManager(-1);
  u.pushMove(rec(0)); u.pushMove(rec(1));
  eq(u.undo().notation, 'N1');
  eq(u.undo().notation, 'N0');
  eq(u.getRemaining(), -1);
  eq(u.undo(), null);
  eq(u.redo().notation, 'N0');
  eq(u.redo().notation, 'N1');
  eq(u.redo(), null);
});

group('ReplayEngine');
function makeGomokuRecord() {
  const moves = [createPlaceMove(112), createPlaceMove(113), createPlaceMove(114), createPlaceMove(115)].map((m, i) => ({
    index: i, side: i % 2, from: m.from, to: m.to, path: [], captured: [],
    promotion: 0, flags: 0, notation: `N${i}`, timestamp: 1000 + i, elapsedMs: 0
  }));
  return {
    id: 'r1', schemaVersion: 1, title: '测试棋谱', config: gomokuCfg, moves,
    result: null, status: GameStatus.PLAYING, createdAt: 1000, updatedAt: 1000,
    totalElapsedMs: 0, undoLimit: -1, undoUsed: 0, snapshot: ''
  };
}
test('游标 seek / prev / next / first / last', () => {
  const r = makeGomokuRecord();
  const e = new ReplayEngine(r);
  assert(e.isValid());
  eq(e.getTotal(), 4);
  eq(e.getCursor(), 0);
  eq(e.getCurrentState().stoneCount, 0);
  assert(!e.prev());
  assert(e.seek(2));
  eq(e.getCurrentState().board[112], 1);
  eq(e.getCurrentState().board[113], 2);
  eq(e.getCurrentState().board[114], -1, 'seek(2) 后第 3 手尚未落');
  eq(e.getCurrentState().board[115], -1);
  eq(e.getLastMoveNode(), 113);
  assert(e.next()); eq(e.getCursor(), 3);
  assert(e.next()); eq(e.getCursor(), 4);
  assert(!e.next());
  e.last(); eq(e.getCursor(), 4); eq(e.getLastMoveNode(), 115);
  e.first(); eq(e.getCursor(), 0); eq(e.getLastMoveNode(), -1);
  assert(!e.seek(-1)); assert(!e.seek(5));
});
test('fork 生成新记录且不修改原记录', () => {
  const r = makeGomokuRecord();
  r.undoUsed = 3;
  const e = new ReplayEngine(r);
  const f = e.fork(2, 'r2', 2000);
  eq(f.id, 'r2');
  eq(f.moves.length, 2);
  eq(f.undoUsed, 0);
  eq(f.status, GameStatus.PLAYING);
  eq(r.moves.length, 4, '原记录不变');
  assert(f.title.includes('重下'));
  const fe = new ReplayEngine(f);
  assert(fe.isValid());
  eq(fe.getTotal(), 2);
  eq(fe.getCurrentState().stoneCount, 0);
});
test('非法棋谱 isValid=false', () => {
  const r = makeGomokuRecord();
  r.moves[1].to = 112; // 重复落子
  const e = new ReplayEngine(r);
  eq(e.isValid(), false);
});

// ============================================================
// 9. LanProtocol + LanMatchHost / Client over MemoryTransport
// ============================================================
group('LanProtocol');
test('encode / decode 与 create', () => {
  const msg = LanProtocol.create(LanMessageType.MOVE, 1, 7, JSON.stringify({ from: -1, to: 10 }));
  const raw = LanProtocol.encode(msg);
  const dec = LanProtocol.decode(raw);
  deepEq(dec, msg);
  eq(LanProtocol.VERSION, 1);
  eq(LanProtocol.decode('{bad json'), null);
  eq(LanProtocol.decode('{}'), null);
});

group('LanMatch E2E');
await testAsync('MemoryTransport 主机-客机加入并各走一步 + 拒绝非法走法', async () => {
  const [ht, ct] = MemoryTransport.pair();
  const hostNotices = [], hostStatus = [], clientNotices = [], clientStates = [], clientStatus = [];
  const noop = () => {};
  const host = new LanMatchHost(cfg(GameType.GOMOKU, { boardSize: 15, playerCount: 2 }), ht, {
    onStateUpdated: noop, onStatus: (s) => hostStatus.push(s), onGameOver: noop, onNotice: (s) => hostNotices.push(s)
  }, '主机');
  const client = new LanMatchClient(ct, {
    onStateUpdated: (s, to) => clientStates.push({ s, to }), onStatus: (s) => clientStatus.push(s),
    onGameOver: noop, onNotice: (s) => clientNotices.push(s)
  }, '客机');
  await client.join('127.0.0.1', 12345, GameType.GOMOKU);
  eq(client.getMySeat(), 1, '客机座位');
  assert(client.getState() !== null, '收到初始 SYNC');
  assert(hostStatus.some(s => s.includes('已加入')), '主机收到加入状态');

  assert(host.localMove(createPlaceMove(112)), '主机落子成功');
  eq(client.getState().board[112], GomokuRules.BLACK, '客机收到 ACK 后同步');
  eq(clientStates.filter(x => x.to >= 0).length, 1, '收到 1 次 MOVE_ACK（另 1 次为 join SYNC）');

  // 客机非法走法（占点）
  client.sendMove(createPlaceMove(112));
  await Promise.resolve();
  assert(clientNotices.some(s => s.includes('走法被拒：非法走法')), `应收到非法走法拒绝: ${clientNotices.join(';')}`);

  // 客机合法走法
  client.sendMove(createPlaceMove(113));
  await Promise.resolve();
  eq(client.getState().board[113], GomokuRules.WHITE);
  eq(clientStates.filter(x => x.to >= 0).length, 2, '收到 2 次 MOVE_ACK');
  // 非己方回合不再发 MOVE
  client.sendMove(createPlaceMove(114));
  await Promise.resolve();
  assert(clientNotices.some(s => s.includes('还没轮到你的回合')), '非回合提示');
  eq(client.getState().board[114], -1);
  host.close(); client.close();
});

await testAsync('主机拒绝非回合客机 MOVE', async () => {
  const [ht, ct] = MemoryTransport.pair();
  const clientNotices = [];
  const noop = () => {};
  const host = new LanMatchHost(cfg(GameType.GOMOKU, { boardSize: 15, playerCount: 2 }), ht, {
    onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop
  });
  const client = new LanMatchClient(ct, {
    onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: (s) => clientNotices.push(s)
  });
  await client.join('127.0.0.1', 12345, GameType.GOMOKU);
  // 此时 sideToMove=0，直接以 seat=1 发 MOVE
  ct.send(0, LanProtocol.create(LanMessageType.MOVE, 1, 1, JSON.stringify({ from: -1, to: 50, path: [], promotion: 0 })));
  await Promise.resolve();
  assert(clientNotices.some(s => s.includes('还没轮到你的回合')), `应拒绝非回合走法: ${clientNotices.join(';')}`);
  host.close(); client.close();
});

// ============================================================
// 汇总
// ============================================================
const passed = results.filter(r => r.ok).length;
const failed = results.length - passed;
const byGroup = {};
for (const r of results) {
  if (!byGroup[r.group]) byGroup[r.group] = { total: 0, pass: 0, fail: 0, failures: [] };
  byGroup[r.group].total++;
  if (r.ok) byGroup[r.group].pass++;
  else { byGroup[r.group].fail++; byGroup[r.group].failures.push({ name: r.name, error: r.error }); }
}
console.log(`\nCORE SUMMARY: total=${results.length} pass=${passed} fail=${failed}`);
for (const [g, st] of Object.entries(byGroup)) console.log(`  ${g}: ${st.pass}/${st.total} (fail=${st.fail})`);
const outPath = path.join(path.dirname(fileURLToPath(import.meta.url)), 'core-baseline.json');
writeFileSync(outPath, JSON.stringify({ total: results.length, pass: passed, fail: failed, byGroup, results }, null, 2), 'utf8');
if (failed > 0) process.exitCode = 1;
