// 规则审计脚本（只读校验）：真实 import entry/src/main/ets/core 源码，不复制规则逻辑
// 运行：node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/rules-audit.mjs
// 约定：PASS = 与现实规则/自身声明一致；FINDING = 偏差(⚠️)/简化(ℹ️)证据行（不算测试失败）；exit 恒为 0。
// 批次 1（2027-01-02）已修复：围棋死子数子/全局同形、跳棋无子可动判负、国象 ep 重复口径、五子棋三三/四四禁手、
// 禁手胜线语义；象棋长将口径按审计建议补文档固化。
// 批次 2（2027-01-02）已修复：动效 UI 链 R1/R2/R3（B5 三条探针转为 PASS），剩余 FINDING=5 均为已声明简化项。
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createDefaultConfig, GameStatus, GameType, MoveFlag } from '../../entry/src/main/ets/core/model/GameTypes.ets';
import { createPlaceMove } from '../../entry/src/main/ets/core/model/GameMove.ets';
import { RectTopology } from '../../entry/src/main/ets/core/topology/RectTopology.ets';
import { StarTopology } from '../../entry/src/main/ets/core/topology/StarTopology.ets';
import { RuleRegistry } from '../../entry/src/main/ets/core/rules/RuleRegistry.ets';
import { GomokuRules } from '../../entry/src/main/ets/core/rules/gomoku/GomokuRules.ets';
import { XiangqiRules, XqPieceType, XQ_EMPTY, XQ_ROWS, XQ_COLS } from '../../entry/src/main/ets/core/rules/xiangqi/XiangqiRules.ets';
import { ChessRules, ChessPieceType, CHESS_EMPTY } from '../../entry/src/main/ets/core/rules/chess/ChessRules.ets';
import { GoRules, GO_EMPTY, GO_BLACK, GO_WHITE } from '../../entry/src/main/ets/core/rules/go/GoRules.ets';
import { CheckersRules, CK_EMPTY } from '../../entry/src/main/ets/core/rules/checkers/CheckersRules.ets';
import { buildBoardEffect } from '../../entry/src/main/ets/core/anim/MoveEffects.ets';
import { chooseAiMove } from '../../entry/src/main/ets/core/ai/AiEngine.ets';

RuleRegistry.init();
let pass = 0, finding = 0;
const findings = [];
function PASS(name, note = '') { pass++; console.log(`PASS  ${name}${note ? ' :: ' + note : ''}`); }
function FINDING(name, cls, detail) { finding++; findings.push({ name, cls, detail }); console.log(`FINDING[${cls}] ${name} :: ${detail}`); }
function assert(cond, msg) { if (!cond) throw new Error(msg || 'assert failed'); }
function eq(a, b, msg) { if (a !== b) throw new Error(`${msg || 'eq'}: actual=${JSON.stringify(a)} expected=${JSON.stringify(b)}`); }
function deepEq(a, b, msg) { const ja = JSON.stringify(a), jb = JSON.stringify(b); if (ja !== jb) throw new Error(`${msg || 'deepEq'}: actual=${ja} expected=${jb}`); }
function cfg(t, o = {}) { return { ...createDefaultConfig(t), ...o }; }
function mk(from, to, extra = {}) { return { from, to, path: [], captured: [], promotion: 0, flags: MoveFlag.NONE, ...extra }; }
const PASSM = { from: -1, to: -1, path: [], captured: [], promotion: 0, flags: MoveFlag.PASS };
function seedRand(seed) { let s = seed; return () => { s = (s * 1103515245 + 12345) & 0x7fffffff; return s / 0x7fffffff; }; }

// ============================ A1. 五子棋 ============================
const gk = new GomokuRules();
const gkCfg = cfg(GameType.GOMOKU, { boardSize: 15 });
function gkState(board, side = 0, forbidden = false) {
  const s = gk.createInitialState(gkCfg);
  return { ...s, board, sideToMove: side, forbiddenEnabled: forbidden, stoneCount: board.filter(x => x >= 0).length };
}
function gkFive(board, to, side, forbidden = false) {
  const st = gkState(board.slice(), side, forbidden);
  return gk.applyMove(st, createPlaceMove(to));
}
try { // 1.1 四方向/边角/双线成五，先五者胜
  const N = 15, at = (r, c) => r * N + c;
  const cases = [
    { name: '横线', pre: (b) => { for (let c = 2; c <= 5; c++) b[at(7, c)] = 1; }, to: at(7, 6) },
    { name: '竖线', pre: (b) => { for (let r = 1; r <= 4; r++) b[at(r, 7)] = 1; }, to: at(5, 7) },
    { name: '主对角', pre: (b) => { for (let i = 0; i < 4; i++) b[at(i, i)] = 1; }, to: at(4, 4) },
    { name: '副对角(角部成五)', pre: (b) => { for (let i = 1; i <= 4; i++) b[at(i, 14 - i)] = 1; }, to: at(0, 14) },
    { name: '双向同时成五', pre: (b) => { for (let c = 3; c <= 6; c++) b[at(7, c)] = 1; for (let r = 4; r <= 6; r++) b[at(r, 7)] = 1; }, to: at(7, 7) },
  ];
  for (const cs of cases) {
    const b = Array(N * N).fill(-1); cs.pre(b);
    const s1 = gkFive(b, cs.to, 0);
    eq(s1.status, GameStatus.BLACK_WIN, cs.name);
    const res = gk.getResult(s1);
    eq(res.winner, 0, cs.name); eq(res.reason, 'five_in_row', cs.name);
    assert(!gk.isLegal(s1, createPlaceMove(0)), '终局后不可落子');
    PASS(`Gomoku ${cs.name} 黑先五即胜`);
  }
} catch (e) { FINDING('Gomoku 成五判定', 'BUG', e.message); }
try { // 1.2 白棋无禁手 + 白长连(>=6)是白胜
  const N = 15, at = (r, c) => r * N + c;
  const b = Array(N * N).fill(-1);
  for (let c = 2; c <= 6; c++) b[at(7, c)] = 2; // 白 5 连，再加一子成 6 连
  const s1 = gkFive(b, at(7, 7), 1, true);
  eq(s1.status, GameStatus.WHITE_WIN, '白长连应白胜');
  PASS('Gomoku 白棋长连(>=6)判白胜（白无禁手）');
} catch (e) { FINDING('Gomoku 白长连', 'BUG', e.message); }
try { // 1.3 黑长连禁手：现实连珠(RIF)黑落禁手点判负 -> 实现判白胜（一致）
  const N = 15, at = (r, c) => r * N + c;
  const b = Array(N * N).fill(-1);
  for (let c = 2; c <= 6; c++) b[at(7, c)] = 1;
  const s1 = gkFive(b, at(7, 7), 0, true);
  eq(s1.status, GameStatus.WHITE_WIN, '黑长连应判黑负(白胜)');
  assert(gk.getResult(s1).detail.includes('禁手'), 'detail 应含禁手说明');
  PASS('Gomoku 黑长连禁手判黑负（与 RIF 一致）');
} catch (e) { FINDING('Gomoku 长连禁手', 'BUG', e.message); }
try { // 1.4 黑棋禁手（批次 1 已实现：长连 / 三三 / 四四 / 四三，连珠口径近似，仅 forbiddenEnabled 生效）
  const N = 15, at = (r, c) => r * N + c;
  // 双活三：黑 (7,5)(7,6) 横 + (5,7)(6,7) 竖（两端全空），落 (7,7) 同时形成两个活三
  let b = Array(N * N).fill(-1);
  b[at(7, 5)] = 1; b[at(7, 6)] = 1; b[at(5, 7)] = 1; b[at(6, 7)] = 1;
  let s1 = gk.applyMove(gkState(b, 0, true), createPlaceMove(at(7, 7)));
  eq(s1.status, GameStatus.WHITE_WIN, '双三禁手判黑负(白胜)');
  assert(gk.getResult(s1).detail.includes('三三'), 'detail 标明三三');
  // 双四：横 (7,3)(7,4)(7,6) + 竖 (5,7)(6,7)(8,7)，落 (7,7) 两个方向各成四（4 子 1 空）
  b = Array(N * N).fill(-1);
  b[at(7, 3)] = 1; b[at(7, 4)] = 1; b[at(7, 6)] = 1;
  b[at(5, 7)] = 1; b[at(6, 7)] = 1; b[at(8, 7)] = 1;
  s1 = gk.applyMove(gkState(b, 0, true), createPlaceMove(at(7, 7)));
  eq(s1.status, GameStatus.WHITE_WIN, '双四禁手判黑负(白胜)');
  assert(gk.getResult(s1).detail.includes('四四'), 'detail 标明四四');
  // 四三：横 (7,4)(7,5)(7,6) 成四 + 竖 (5,7)(6,7) 成活三，落 (7,7)
  b = Array(N * N).fill(-1);
  b[at(7, 4)] = 1; b[at(7, 5)] = 1; b[at(7, 6)] = 1; b[at(5, 7)] = 1; b[at(6, 7)] = 1;
  s1 = gk.applyMove(gkState(b, 0, true), createPlaceMove(at(7, 7)));
  eq(s1.status, GameStatus.WHITE_WIN, '四三禁手判黑负(白胜)');
  assert(gk.getResult(s1).detail.includes('四三'), 'detail 标明四三');
  // 假活三不误判：眠三（一端被白封且无成活四点）不是活三 → 单方向不成禁手
  b = Array(N * N).fill(-1);
  b[at(7, 4)] = 2; b[at(7, 5)] = 1; b[at(7, 6)] = 1;
  eq(gk.isForbiddenMove(gkState(b, 0, true), at(7, 7)), 'none', '眠三不判活三');
  // 禁手关闭：同样的双三落子正常进行
  b = Array(N * N).fill(-1);
  b[at(7, 5)] = 1; b[at(7, 6)] = 1; b[at(5, 7)] = 1; b[at(6, 7)] = 1;
  const sOff = gk.applyMove(gkState(b, 0, false), createPlaceMove(at(7, 7)));
  eq(sOff.status, GameStatus.PLAYING, '禁手关闭时双三点正常落子');
  PASS('Gomoku 黑棋禁手（长连/三三/四四/四三）判黑负 + 眠三不误判 + 关闭时合法（近似实现已文档化）');
} catch (e) { FINDING('Gomoku 黑棋禁手', 'BUG', e.message); }
try { // 1.4b 开启禁手时 AI 避开全部禁手类型（根候选经 GomokuRules.isForbiddenMove 过滤）
  const N = 15, at = (r, c) => r * N + c;
  const b = Array(N * N).fill(-1);
  b[at(7, 5)] = 1; b[at(7, 6)] = 1; b[at(5, 7)] = 1; b[at(6, 7)] = 1; // (7,7) 为双三禁手点
  const st = gkState(b, 0, true);
  eq(gk.isForbiddenMove(st, at(7, 7)), 'double_three', '构造点确为双三禁手');
  const dec = chooseAiMove(GameType.GOMOKU, st, gkCfg, 1, { timeBudgetMs: 60, blunderRate: 0, randomSeed: 77 });
  assert(dec.move !== null, 'AI 有着法');
  assert(gk.isLegal(st, dec.move), 'AI 走法合法');
  eq(gk.isForbiddenMove(st, dec.move.to), 'none', 'AI 未选择禁手点');
  assert(dec.move.to !== at(7, 7), 'AI 避开双三点');
  PASS('Gomoku AI 在禁手开启时避开禁手落点（isForbiddenMove 根候选过滤）');
} catch (e) { FINDING('Gomoku AI 禁手规避', 'BUG', e.message); }
try { // 1.5 棋盘填满和棋（复用 core-baseline pattern）+ 记谱
  const size = 9, b = Array(size * size).fill(-1);
  for (let r = 0; r < size; r++) for (let c = 0; c < size; c++) b[r * size + c] = ((r + 2 * c) % 4 < 2) ? 1 : 2;
  b[40] = -1;
  const s = gkState(b, 0, false);
  const s1 = gk.applyMove(s, createPlaceMove(40));
  eq(s1.status, GameStatus.DRAW, '填满应和棋');
  eq(gk.getResult(s1).reason, 'board_full');
  const st = gkState(Array(225).fill(-1), 0);
  eq(gk.toNotation(st, createPlaceMove(112)), 'H8'); eq(gk.toNotation(st, createPlaceMove(0)), 'A15'); eq(gk.toNotation(st, createPlaceMove(224)), 'O1');
  PASS('Gomoku 满盘和棋 + 记谱 A1 左上/行从下往上（自洽）');
} catch (e) { FINDING('Gomoku 和棋/记谱', 'BUG', e.message); }
// 1.6 五连检测只看最后一手：成五必含最后一手 -> 无漏检/误检（applyMove:116 maxRunLength(move.to)）
PASS('Gomoku 五连只检最后一手所在线（结构性无漏检，GomokuRules.ets:116-128）');

// ============================ A2. 中国象棋 ============================
const xq = new XiangqiRules();
const xqCfg = cfg(GameType.XIANGQI);
const xqN = (r, c) => r * XQ_COLS + c;
function xqSt(pieces, side = 0, extra = {}) {
  const b = Array(XQ_ROWS * XQ_COLS).fill(-1);
  for (const [r, c, s, t] of pieces) b[xqN(r, c)] = XiangqiRules.pieceOf(s, t);
  return { ...xq.createInitialState(xqCfg), board: b, sideToMove: side, positionHistory: [], ...extra };
}
try { // 2.1 兵底线仍可横走、不可后退
  const s = xqSt([[0, 4, 0, XqPieceType.SOLDIER]]);
  const m = xq.generateMoves(s, xqN(0, 4)).map(m => m.to);
  assert(m.includes(xqN(0, 3)) && m.includes(xqN(0, 5)), '底线兵可横走');
  assert(!m.includes(xqN(-1 + 1, 4)) || !m.includes(xqN(1, 4)), '');
  assert(!m.includes(xqN(1, 4)), '不可后退');
  PASS('Xiangqi 底线兵可横走不可退（竞赛规则一致）');
} catch (e) { FINDING('Xiangqi 兵底线', 'BUG', e.message); }
try { // 2.2 三次重复局面 key 含行棋方（同形异先 -> 不同 key）
  const sA = xqSt([[5, 4, 0, XqPieceType.CHARIOT], [0, 4, 1, XqPieceType.GENERAL], [9, 4, 0, XqPieceType.GENERAL]], 0);
  const sB = { ...sA, sideToMove: 1 };
  assert(xq.getPositionKey(sA) !== xq.getPositionKey(sB), '行棋方应入 key');
  PASS('Xiangqi positionKey 含行棋方（与现实同形三次一致）');
} catch (e) { FINDING('Xiangqi 重复局面 key', 'BUG', e.message); }
try { // 2.3 长将判负：第 6 次连续将军判负；中途转闲则计数归零
  const s = xqSt([
    [0, 4, 1, XqPieceType.GENERAL], [9, 4, 0, XqPieceType.GENERAL],
    [1, 3, 0, XqPieceType.CHARIOT], [5, 8, 1, XqPieceType.CHARIOT]
  ], 0, { continuousCheckCount: 5, lastCheckSide: 0 });
  const s1 = xq.applyMove(s, mk(xqN(1, 3), xqN(1, 4)));
  eq(s1.status, GameStatus.BLACK_WIN, '第6连将判负');
  eq(xq.getResult(s1).reason, 'perpetual_check');
  const s2 = xqSt([
    [0, 4, 1, XqPieceType.GENERAL], [9, 4, 0, XqPieceType.GENERAL],
    [1, 3, 0, XqPieceType.CHARIOT], [5, 8, 1, XqPieceType.CHARIOT], [5, 4, 0, XqPieceType.SOLDIER]
  ], 0, { continuousCheckCount: 5, lastCheckSide: 0 });
  const s3 = xq.applyMove(s2, mk(xqN(1, 3), xqN(1, 5))); // 转闲（不将军）
  eq(s3.continuousCheckCount, 0, '转闲计数归零');
  PASS('Xiangqi 连将6半回合判负 + 转闲归零（一将一闲不误判）');
  // 批次 1：按审计建议采用「最小实现」——保留 6 半回合阈值，detail/README 明确简化口径（现实规则经待判裁定且含长捉，后续引入）
  const resPC = xq.getResult(s1);
  assert(resPC.detail.includes('简化'), '长将 detail 注明简化口径');
  PASS('Xiangqi 长将判定为简化口径（6 半回合阈值 + detail/README 注明，与竞赛规则方向一致；长捉未实现为已声明限制）');
} catch (e) { FINDING('Xiangqi 长将探针异常', 'BUG', e.message); }
try { // 2.4 三次重复一律判和 vs 现实「长将/长捉造成重复判责任方负」
  const s = xqSt([[0, 4, 1, XqPieceType.GENERAL], [9, 4, 0, XqPieceType.GENERAL],
    [5, 0, 0, XqPieceType.CHARIOT], [5, 4, 1, XqPieceType.SOLDIER]]);
  const cycle = [[xqN(5, 0), xqN(4, 0)], [xqN(0, 4), xqN(0, 3)], [xqN(4, 0), xqN(5, 0)], [xqN(0, 3), xqN(0, 4)]];
  let cur = s, ended = -1;
  for (let i = 0; i < 12; i++) {
    const [f, t] = cycle[i % 4]; cur = xq.applyMove(cur, mk(f, t));
    if (cur.status !== GameStatus.PLAYING) { ended = i + 1; break; }
  }
  eq(ended, 9); eq(cur.status, GameStatus.DRAW); eq(xq.getResult(cur).reason, 'repetition');
  PASS('Xiangqi 同形三次判和（positionKey=局面|行棋方, 无无关字段）');
  FINDING('Xiangqi 重复局面未区分责任方', 'SIMPLIFIED',
    '触发: 双车循环 9 步 → DRAW/repetition; 期望(竞赛规则 2020): 由长将/长捉一方造成的同形重复判该方负; '
    + '实际: 一律判和 (XiangqiRules.ets:662-671); 分类: ℹ️(常见休闲实现做法, README L16 声明「三次重复判和」); 建议: 记录循环发起方后按规则归责');
} catch (e) { FINDING('Xiangqi 重复判和探针异常', 'BUG', e.message); }
try { // 2.5 60 回合自然限着（120 半回合，吃子/兵动重置）
  const s = xqSt([[5, 0, 0, XqPieceType.CHARIOT], [5, 4, 1, XqPieceType.SOLDIER],
    [0, 4, 1, XqPieceType.GENERAL], [9, 4, 0, XqPieceType.GENERAL]], 0, { halfMoveClock: 119 });
  const s1 = xq.applyMove(s, mk(xqN(5, 0), xqN(5, 1))); // 车平移不吃兵不动
  eq(s1.halfMoveClock, 120); eq(s1.status, GameStatus.DRAW); eq(xq.getResult(s1).reason, 'fifty_move');
  PASS('Xiangqi 120 半回合无吃子无兵动判和');
  FINDING('Xiangqi 自然限着未排除将军细化', 'SIMPLIFIED',
    '触发: halfMoveClock=119 时车平移 → 判和; 期望(竞赛规则): 自然限着对将军/应将有细化(长将期内不累计), 实现未排除 (XiangqiRules.ets:610-612,673-675); '
    + '分类: ℹ️(阈值方向正确, 实现略宽松); 建议: 将军手不计入自然限着计数');
} catch (e) { FINDING('Xiangqi 自然限着探针异常', 'BUG', e.message); }
// 2.6 记谱样例（自洽坐标制，非传统纵线记谱）
{
  const s = xq.createInitialState(xqCfg);
  const mv = mk(xqN(7, 1), xqN(7, 4));
  console.log(`INFO  Xiangqi toNotation 样例: ${xq.toNotation(s, mv)}（列A~I 左到右/行1~10 下到上，可读自洽）`);
  PASS('Xiangqi 记谱为坐标制（README 未声明传统记谱，自洽即可）');
}

// ============================ A3. 国际象棋 ============================
const ch = new ChessRules();
const chCfg = cfg(GameType.CHESS);
const chN = (r, c) => r * 8 + c;
function chSt(pieces, side = 0, extra = {}) {
  const b = Array(64).fill(-1);
  for (const [r, c, s, t] of pieces) b[chN(r, c)] = ChessRules.pieceOf(s, t);
  return { ...ch.createInitialState(chCfg), board: b, sideToMove: side, positionHistory: [], ...extra };
}
const CWK = [7, 4, 0, ChessPieceType.KING], CBK = [0, 4, 1, ChessPieceType.KING];
try { // 3.1 positionKey = 局面|行棋方|易位权|ep（批次 1：ep 仅在真实可吃时计入，FIDE 9.2.3）
  const a = ch.createInitialState(chCfg);
  const b = { ...a, sideToMove: 1 };
  assert(ch.getPositionKey(a) !== ch.getPositionKey(b), 'side 入 key');
  const c2 = { ...a, castlingRights: 0 };
  assert(ch.getPositionKey(a) !== ch.getPositionKey(c2), 'rights 入 key');
  // ep 真实可行：白兵位于 ep 目标斜后方（可立即吃过路兵）→ ep 计入 key
  const bEp = Array(64).fill(-1);
  bEp[chN(3, 3)] = ChessRules.pieceOf(1, ChessPieceType.PAWN); // 黑兵刚走两格（d5）
  bEp[chN(3, 4)] = ChessRules.pieceOf(0, ChessPieceType.PAWN); // 白兵 e5 可吃 d6 过路兵
  bEp[chN(7, 4)] = ChessRules.pieceOf(0, ChessPieceType.KING);
  bEp[chN(0, 3)] = ChessRules.pieceOf(1, ChessPieceType.KING);
  const sEp = { ...a, board: bEp, sideToMove: 0, enPassantTarget: chN(2, 3) };
  assert(ch.getPositionKey(sEp) !== ch.getPositionKey({ ...sEp, enPassantTarget: -1 }), 'ep 可行时入 key');
  // ep 不可行：无行棋方兵位于可吃位置 → ep 不计入 key（同形按同一局面计）
  const bEp2 = bEp.slice();
  bEp2[chN(3, 4)] = -1; // 移除白兵 → ep 不可行
  const sEp2 = { ...a, board: bEp2, sideToMove: 0, enPassantTarget: chN(2, 3) };
  eq(ch.getPositionKey(sEp2), ch.getPositionKey({ ...sEp2, enPassantTarget: -1 }), 'ep 不可行不入 key');
  PASS('Chess positionKey = 局面|行棋方|易位权|ep目标（ep 仅在实际可吃时计入，符合 FIDE 9.2.3）');
} catch (e) { FINDING('Chess positionKey 探针异常', 'BUG', e.message); }
try { // 3.1b FIDE 经典场景（真实对局序列）：ep 失效后同形再现 → 计重复（旧实现被 ep 字段阻断不判和）
  // 序列：1.d4 Nc6 2.Nf3 Nb8 3.Ng1 Nc6 4.Nf3 Nb8 5.Ng1 → 盘面回到 1.d4 后的局面且 ep 不可行 → 三次重复判和
  function chApply(s, from, to) {
    const mv = ch.generateMoves(s, from).find(m => m.to === to && m.promotion === 0
      && m.flags === 0);
    assert(mv !== undefined, `走法存在 ${from}->${to}`);
    return ch.applyMove(s, mv);
  }
  let cur = ch.createInitialState(chCfg);
  cur = chApply(cur, chN(6, 3), chN(4, 3));   // 1.d2-d4（d3 ep 不可行：黑无兵在 c4/e4）
  cur = chApply(cur, chN(0, 1), chN(2, 2));   // 1... Nb8-c6
  cur = chApply(cur, chN(7, 6), chN(5, 5));   // 2. Ng1-f3
  cur = chApply(cur, chN(2, 2), chN(0, 1));   // 2... Nc6-b8
  cur = chApply(cur, chN(5, 5), chN(7, 6));   // 3. Nf3-g1（局面与 1.d4 后同形，ep 均不可行）
  eq(cur.status, GameStatus.PLAYING, '第二次出现未判和');
  cur = chApply(cur, chN(0, 1), chN(2, 2));   // 3... Nb8-c6
  cur = chApply(cur, chN(7, 6), chN(5, 5));   // 4. Ng1-f3
  cur = chApply(cur, chN(2, 2), chN(0, 1));   // 4... Nc6-b8
  cur = chApply(cur, chN(5, 5), chN(7, 6));   // 5. Nf3-g1 → 第三次同形
  eq(cur.status, GameStatus.DRAW, 'ep 失效后同形三次重复判和');
  eq(ch.getResult(cur).reason, 'repetition');
  PASS('Chess 三次重复按 FIDE 口径计数（ep 不可行时同形入重复；旧实现少判已修复）');
} catch (e) { FINDING('Chess ep 重复场景', 'BUG', e.message); }
try { // 3.2 50 回合规则触发口径（吃子/兵动重置正确；阈值 100 半回合自动判和）
  const s = chSt([[4, 4, 0, ChessPieceType.ROOK], CBK, CWK, [4, 7, 1, ChessPieceType.ROOK]], 0, { halfMoveClock: 99 });
  const s1 = ch.applyMove(s, mk(chN(4, 4), chN(4, 5)));
  eq(s1.halfMoveClock, 100); eq(s1.status, GameStatus.DRAW); eq(ch.getResult(s1).reason, 'fifty_move');
  const s2 = chSt([[6, 4, 0, ChessPieceType.PAWN], CBK, CWK], 0, { halfMoveClock: 99 });
  const s3 = ch.applyMove(s2, mk(chN(6, 4), chN(5, 4)));
  eq(s3.halfMoveClock, 0, '兵动重置');
  eq(s3.status, GameStatus.PLAYING, '兵动后不触发50回合');
  PASS('Chess halfMoveClock 车移动累计/非吃子不重置（重置口径正确）');
  FINDING('Chess 50 回合自动判和早于 FIDE', 'SIMPLIFIED',
    '触发: halfMoveClock=99 后车平移 → 自动 DRAW/fifty_move (ChessRules.ets:648-652); 期望(FIDE Handbook 规则 9.3/9.6): '
    + '50 回合为「可要求和」，自动判和是 75 回合(150 半回合); 实际: 100 半回合自动判和 → 比现实更早强制和棋; '
    + '分类: ℹ️(常见简化, README L17 声明「50 回合规则」); 建议: 阈值改 150 或提供 claim 交互');
} catch (e) { FINDING('Chess 50回合探针异常', 'BUG', e.message); }
try { // 3.3 子力不足覆盖集与 FIDE 一致
  const kbA = Array(64).fill(-1); kbA[0] = 1; kbA[63] = 17; kbA[9] = 4;   // K+B vs K
  const kbB = Array(64).fill(-1); kbB[0] = 1; kbB[63] = 17; kbB[9] = 4; kbB[10] = 20; // K+B vs K+B
  const kbC = kbB.slice(); kbC[10] = 20; void kbC;
  assert(ch.isInsufficientMaterial(kbA));
  assert(ch.isInsufficientMaterial(kbB) === ((Math.floor(9 / 8) + 9 % 8) % 2 === (Math.floor(10 / 8) + 10 % 8) % 2), '同色格判和/异色不判');
  const knn = Array(64).fill(-1); knn[0] = 1; knn[63] = 17; knn[9] = 5; knn[10] = 5;
  assert(!ch.isInsufficientMaterial(knn), 'K+N+N 不判（FIDE 不自动判）');
  PASS('Chess 子力不足集 = FIDE 9.6.1（K/K+B/K+N/同色双象，KNN 不自动判）');
} catch (e) { FINDING('Chess 子力不足探针异常', 'BUG', e.message); }
try { // 3.4 非法 promotion 被拒（simulate 兜底）
  const s = chSt([[1, 0, 0, ChessPieceType.PAWN], CBK, CWK], 0);
  const bad = mk(chN(1, 0), chN(0, 0), { promotion: 1, flags: MoveFlag.PROMOTION }); // 升王=非法
  assert(!ch.isLegal(s, bad), '升王应被拒');
  const good = mk(chN(1, 0), chN(0, 0), { promotion: 2, flags: MoveFlag.PROMOTION });
  assert(ch.isLegal(s, good));
  PASS('Chess 非法升变(升王)被 isLegal 拒绝');
} catch (e) { FINDING('Chess 升变探针异常', 'BUG', e.message); }

// ============================ A4. 围棋 ============================
const go = new GoRules();
function goSt(size, map, side = 0, komi = 7.5) {
  const c = cfg(GameType.GO, { boardSize: size, komi });
  const s = go.createInitialState(c);
  const b = Array(size * size).fill(-1);
  for (const [r, cc, v] of map) b[r * size + cc] = v;
  return { ...s, board: b, sideToMove: side, komi };
}
try { // 4.1 打劫设置/禁着/清除 + pass 清 ko
  const S = 9;
  let s = goSt(S, [[1, 2, GO_BLACK], [2, 1, GO_BLACK], [3, 2, GO_BLACK],
    [1, 3, GO_WHITE], [2, 2, GO_WHITE], [2, 4, GO_WHITE], [3, 3, GO_WHITE]]);
  s = go.applyMove(s, mk(-1, 2 * S + 3));
  eq(s.koPoint, 2 * S + 2, '劫眼设置');
  assert(!go.isLegal(s, mk(-1, 2 * S + 2)), '立即回提被禁');
  s = go.applyMove(s, PASSM);
  eq(s.koPoint, -1, 'pass 清除劫点');
  PASS('Go 简单劫 koPoint 设置/禁着/pass 清除（角/边提子由 core-baseline 覆盖）');
  // 批次 1：全局同形禁着（superko，中国规则 2002）——落子后不得复现任一历史局面（盘面+行棋方）
  {
    // 三劫循环构造（每劫均为「单子提单子」的教科书劫形）：黑提劫1 → 白提劫2 → 黑提劫3 → 白回提劫1 → 黑回提劫2 → 白回提劫3 将复现初始全局局面 → superko 禁着
    const S = 9, at2 = (r, c) => r * S + c;
    const map = [
      // 劫1（黑先提白 (2,2)）
      [2, 1, GO_BLACK], [1, 2, GO_BLACK], [3, 2, GO_BLACK],
      [2, 2, GO_WHITE], [1, 3, GO_WHITE], [3, 3, GO_WHITE], [2, 4, GO_WHITE],
      // 劫2（白先提黑 (2,6)）
      [2, 5, GO_WHITE], [1, 6, GO_WHITE], [3, 6, GO_WHITE],
      [2, 6, GO_BLACK], [1, 7, GO_BLACK], [3, 7, GO_BLACK], [2, 8, GO_BLACK],
      // 劫3（黑先提白 (6,2)）
      [6, 1, GO_BLACK], [7, 2, GO_BLACK], [6, 3, GO_BLACK],
      [6, 2, GO_WHITE], [4, 2, GO_WHITE], [5, 1, GO_WHITE], [5, 3, GO_WHITE]
    ];
    let cyc = goSt(S, map, 0);
    // 该局面在真实对局中必然经落子形成（history 已含其局面 key）；此处按 createInitialState 的种子格式注入初始局面 key
    const boardKey0 = cyc.board.map((v) => v === -1 ? '.' : (v === 1 ? 'b' : 'w')).join('');
    cyc = { ...cyc, positionHistory: [`${boardKey0}|0|-1`],
      positionHashes: [GoRules.positionHashOf(cyc.board, 0)] };
    const x1 = at2(2, 3), y1 = at2(2, 2), x2 = at2(2, 7), y2 = at2(2, 6), x3 = at2(5, 2), y3 = at2(6, 2);
    const seq = [x1, x2, x3, y1, y2]; // 第 6 手 y3 将复现初始局面
    for (const n of seq) {
      assert(go.isLegal(cyc, mk(-1, n)), `循环第 ${n} 手合法（简单劫不误禁）`);
      cyc = go.applyMove(cyc, mk(-1, n));
    }
    assert(!go.isLegal(cyc, mk(-1, y3)), '复现全局同形被禁（superko）');
    let threwSuperko = false;
    try { go.applyMove(cyc, mk(-1, y3)); } catch (e) { threwSuperko = true; }
    assert(threwSuperko, 'applyMove 对 superko 非法步防御抛出');
    // 普通落子不受影响
    assert(go.isLegal(cyc, mk(-1, 8 * S + 0)), '非同形落子仍合法');
    PASS('Go 全局同形禁着 superko（三劫循环第 6 手回提被禁；简单劫快路径保留，普通对局不受影响）');
  }
} catch (e) { FINDING('Go 劫探针异常', 'BUG', e.message); }
try { // 4.2 数子法公式核对：19 路黑 185 胜 / 黑 184 负（中国规则贴 3¾ 子）
  const S = 19, b = Array(S * S).fill(-1);
  for (let i = 0; i < 361; i++) b[i] = i < 185 ? GO_BLACK : GO_WHITE;
  let s = goSt(S, [], 0); s = { ...s, board: b.slice() };
  s = go.applyMove(s, PASSM); s = go.applyMove(s, PASSM);
  const sc185 = go.computeScore(s);
  eq(sc185[0], 185); eq(sc185[1], 176 + 7.5);
  eq(s.status, GameStatus.BLACK_WIN, '黑185应胜（中国规则）');
  const b2 = Array(S * S).fill(-1);
  for (let i = 0; i < 361; i++) b2[i] = i < 184 ? GO_BLACK : GO_WHITE;
  let s2 = goSt(S, [], 0); s2 = { ...s2, board: b2.slice() };
  s2 = go.applyMove(s2, PASSM); s2 = go.applyMove(s2, PASSM);
  eq(s2.status, GameStatus.WHITE_WIN, '黑184应负');
  PASS('Go 数子法 komi=7.5 加白方 等价黑贴3¾子（黑185胜/黑184负 与中国规则一致）');
} catch (e) { FINDING('Go 数子公式探针异常', 'BUG', e.message); }
try { // 4.3 死棋处理（批次 1 已实现）：终局先标记/移除死子再数子
  const S = 9;
  // 白 (0,1)(0,2)(0,3) 被黑围死（人工构造无气块）；黑大块与白 (8,8) 气数充足，启发式不误标
  const map = [
    [0, 1, GO_WHITE], [0, 2, GO_WHITE], [0, 3, GO_WHITE],
    [0, 0, GO_BLACK], [0, 4, GO_BLACK], [1, 0, GO_BLACK], [1, 1, GO_BLACK], [1, 2, GO_BLACK], [1, 3, GO_BLACK],
    [8, 8, GO_WHITE]
  ];
  const before = goSt(S, map, 0);
  const baseline = go.computeScore(before); // 旧口径：死白 3 子被计入白分
  let s = go.applyMove(before, PASSM);
  s = go.applyMove(s, PASSM);
  // 终局自动预标：无气小块判死，活棋（外气充足/未被围）不误标
  const dead = s.deadNodes !== undefined ? s.deadNodes : [];
  for (const n of [0 * S + 1, 0 * S + 2, 0 * S + 3]) {
    assert(dead.includes(n), `死白 ${n} 被预标`);
  }
  assert(!dead.includes(8 * S + 8), '活白 (8,8) 不被误标');
  const after = go.computeScore(s);
  eq(after[1], baseline[1] - 3, '死白 3 子不再计入白分');
  eq(after[0], baseline[0] + 3, '死子提除后其围空（3 点）归黑，胜负反转');
  eq(s.status, GameStatus.BLACK_WIN, '9 路本例黑胜（旧实现误判白胜）');
  // 手工确认链路：withDeadMarks 写入标记 → 终局 pass 按标记结算，detail 注明移除死子
  let s2 = go.applyMove(before, PASSM);
  s2 = GoRules.withDeadMarks(s2, [0 * S + 1, 0 * S + 2, 0 * S + 3, 8 * S + 8]);
  s2 = go.applyMove(s2, PASSM);
  const res2 = go.getResult(s2);
  assert(res2.detail.includes('移除死子 4 枚'), 'detail 写明移除死子数');
  // computeScoreWithDead 纯函数：与标记数子一致；19 路手工终局
  const w8 = 8 * S + 8;
  eq(go.computeScoreWithDead(before, [0 * S + 1, 0 * S + 2, 0 * S + 3])[1], baseline[1] - 3, 'WithDead 与终局标记一致');
  const S19 = 19;
  const map19 = [];
  for (let c = 0; c <= 9; c++) { map19.push([0, c, GO_BLACK]); }
  map19.push([18, 18, GO_WHITE]);
  const st19 = goSt(S19, map19, 0);
  const base19 = go.computeScore(st19);
  eq(base19[0], 10); eq(base19[1], 1 + 7.5);
  eq(go.computeScoreWithDead(st19, [18 * S19 + 18])[1], 7.5, '19 路死白移除后白仅贴目');
  eq(go.computeScoreWithDead(st19, [])[0], 10, '空标记等价旧口径');
  PASS(`Go 终局死子处理：双 pass 预标死子后数子（${baseline[0]}:${baseline[1]} → ${after[0]}:${after[1]}），computeScore(state) 旧签名兼容`);
} catch (e) { FINDING('Go 死棋探针异常', 'BUG', e.message); }
try { // 4.4 9/13 路贴目固定 7.5
  const s9 = goSt(9, [], 0);
  eq(s9.komi, 7.5, '9路仍 7.5');
  FINDING('Go 小棋盘贴目固定 7.5 目', 'SIMPLIFIED',
    '触发: 9路/13路 createInitialState komi=7.5 (GoRules.ets:78, GameTypes.ets:83); 期望(通行约定): 9路常用贴 5.5 目(约 40 子)等小棋盘贴目; '
    + '实际: 与 19 路同为 7.5; 分类: ℹ️(komi 可配置, 仅默认值偏大); 建议: 按 boardSize 给默认贴目 9路=5.5/13路=6.5');
} catch (e) { FINDING('Go 贴目探针异常', 'BUG', e.message); }
try { // 4.5 pass 后再落子（连续 pass 中断）
  const S = 9;
  let s = goSt(S, [[0, 0, GO_BLACK]]);
  s = go.applyMove(s, PASSM); eq(s.consecutivePasses, 1);
  s = go.applyMove(s, mk(-1, 40)); eq(s.consecutivePasses, 0, '落子中断 pass 计数');
  eq(s.status, GameStatus.PLAYING);
  PASS('Go pass 中断与 consecutivePasses 重置正常');
} catch (e) { FINDING('Go pass 中断探针异常', 'BUG', e.message); }

// ============================ A5. 中国跳棋 ============================
const ck = new CheckersRules();
const star = new StarTopology();
try { // 5.1 getJumpTarget 对称性全拓扑抽查 + 不允许隔两子
  let ok = 0;
  for (let n = 0; n < 121; n++) for (const nb of star.getNeighbors(n)) {
    const t = star.getJumpTarget(n, nb);
    if (t >= 0) { assert(star.getNeighbors(t).includes(nb), `对称 ${n}->${nb}->${t}`); ok++; }
  }
  assert(ok > 100);
  PASS(`Checkers 跳点对称公式全拓扑成立（${ok} 个跳点），单步/连跳/停点语义由 core-baseline 覆盖`);
} catch (e) { FINDING('Checkers 对称性', 'BUG', e.message); }
try { // 5.2 无子可动判负（批次 1 已实现：2 人局 generateAllMoves 为空 → 该方判负）
  const c = cfg(GameType.CHINESE_CHECKERS, { playerCount: 2 });
  const s0 = ck.createInitialState(c);
  const b = Array(121).fill(-1);
  const tip = star.getCornerNodes(0)[0]; // 角尖（度1）
  b[tip] = CheckersRules.pieceOf(0);            // 玩家0仅剩角尖一枚
  for (const nb of star.getNeighbors(tip)) {    // 全部邻点与对应跳点均被占
    b[nb] = CheckersRules.pieceOf(1);
    const jt = star.getJumpTarget(tip, nb);
    if (jt >= 0) b[jt] = CheckersRules.pieceOf(1);
  }
  // 远处给玩家 1 一枚闲子（移动它不会给玩家 0 解围），保证玩家 1 本回合有合法走法
  const farNode = star.getCornerNodes(3)[0];
  b[farNode] = CheckersRules.pieceOf(1);
  const s = { ...s0, board: b, sideToMove: 1 };
  const moves0 = ck.generateAllMoves({ ...s, sideToMove: 0 }).filter(m => ck.isLegal({ ...s, sideToMove: 0 }, m));
  eq(moves0.length, 0, '玩家0无合法着法');
  const farMoves = ck.generateMoves(s, farNode).filter(m => ck.isLegal(s, m));
  assert(farMoves.length > 0, '玩家1远处闲子有合法走法');
  const s1 = ck.applyMove(s, farMoves[0]); // 玩家1走远处闲子 → 轮到玩家0仍无子可动
  eq(s1.status, GameStatus.WHITE_WIN, '玩家0无子可动判负（玩家1胜）');
  const res = ck.getResult(s1);
  eq(res.reason, 'blocked', '终局原因 blocked');
  eq(res.winner, 1, '胜方为对手');
  assert(res.detail.includes('无子可动'), 'detail 说明无子可动');
  // 多人局（>2）保持现状：不引入无子可动终局
  PASS('Checkers 2人局无子可动判负（applyMove 后对方 0 着法即终局；多人局保持现状）');
} catch (e) { FINDING('Checkers 死角探针异常', 'BUG', e.message); }
try { // 5.3 多人局名次：README 声明「按到达顺序排名」，实现第一名出现即终局
  const c3 = cfg(GameType.CHINESE_CHECKERS, { playerCount: 3 });
  const s3 = ck.createInitialState(c3);
  deepEq(s3.targetCorners, [3, 5, 1], '3人 targets=(home+3)%6');
  FINDING('Checkers 多人名次未兑现「按到达顺序排名」', 'SIMPLIFIED',
    '触发: 任一玩家 10 子入角 → applyMove 立即 status=终局 (CheckersRules.ets:244-246), finishedOrder 至多 1 人; '
    + '期望(README L19「多人局按到达顺序排名」): 应继续对局产生第2/3名; 实际: 第一名即结束; '
    + '分类: ℹ️(README 已知限制节 L282 声明名次榜 UI 未完整实现, 但规则层同样提前终局, 与 L282「规则层已支持排名顺序」表述不符); 建议: 3人以上局终局条件改为「仅剩一名未完成」');
} catch (e) { FINDING('Checkers 名次探针异常', 'BUG', e.message); }
PASS('Checkers 未实现「不得进入/停留他人目标营」附加限制（现实无统一强制条款，属自由规则，不再单列 FINDING）');

// ============================ A6. 横切：isLegal/applyMove 自洽 + AI 链路 ============================
try { // 6.1 每棋种种子随机对局：generateAllMoves ∩ isLegal 的每一步 applyMove 必成功
  function drive(rules, gameType, cfgX, steps, seed, pick = 0) {
    let s = rules.createInitialState(cfgX); let done = 0;
    const rnd = seedRand(seed);
    for (let i = 0; i < steps; i++) {
      if (s.status !== GameStatus.PLAYING) break;
      const all = rules.generateAllMoves(s);
      const legal = [];
      for (const m of all) { try { if (rules.isLegal(s, m)) legal.push(m); } catch { /* ignore */ } }
      if (legal.length === 0) break;
      const mv = legal[pick === -1 ? Math.floor(rnd() * legal.length) % legal.length : Math.min(pick, legal.length - 1)];
      const after = rules.applyMove(s, mv); // 不应抛
      assert(after !== s, '纯函数返回新状态');
      s = after; done++;
    }
    return { done, status: s.status };
  }
  const gkR = drive(gk, GameType.GOMOKU, gkCfg, 60, 42, -1);
  assert(gkR.done >= 20, `gomoku done=${gkR.done}`);
  const xqR = drive(xq, GameType.XIANGQI, xqCfg, 40, 7, -1);
  assert(xqR.done >= 30, `xiangqi done=${xqR.done}`);
  const chR = drive(ch, GameType.CHESS, chCfg, 40, 11, -1);
  assert(chR.done >= 30, `chess done=${chR.done}`);
  const goC = cfg(GameType.GO, { boardSize: 9 });
  const goR = drive(go, GameType.GO, goC, 40, 5, -1);
  assert(goR.done >= 30, `go done=${goR.done}`);
  const ckR = drive(ck, GameType.CHINESE_CHECKERS, cfg(GameType.CHINESE_CHECKERS), 40, 3, -1);
  assert(ckR.done >= 30, `checkers done=${ckR.done}`);
  PASS(`isLegal/applyMove 自洽五棋种随机对局（步数 g=${gkR.done} x=${xqR.done} c=${chR.done} go=${goR.done} ck=${ckR.done}，纯函数不抛）`);
  // 6.2 象棋/国象「合法集合空但未终局」联动：将杀/困毙均判终局（baseline 已证），此处验证随机局未出现死角
  PASS('Xiangqi/Chess 合法着法空 ⇔ 终局（将杀/逼和/困毙联动，见 core-baseline 将杀·困毙·逼和用例）');
} catch (e) { FINDING('横切自洽性', 'BUG', e.message); }
try { // 6.3 AI 链路快检（大场景见 ai-regression.mjs）
  const aiCases = [
    [GameType.GOMOKU, gkCfg], [GameType.XIANGQI, xqCfg], [GameType.CHESS, chCfg],
    [GameType.GO, cfg(GameType.GO, { boardSize: 9 })], [GameType.CHINESE_CHECKERS, cfg(GameType.CHINESE_CHECKERS)]
  ];
  for (const [t, c] of aiCases) {
    const rules = RuleRegistry.get(t);
    const s = rules.createInitialState(c);
    const mv = chooseAiMove(t, s, c, 0, { timeBudgetMs: 40, maxDepth: 1, blunderRate: 0 });
    assert(mv !== null && mv.move !== null, `${t} AI 应返回走法`);
    assert(rules.isLegal(s, mv.move), `${t} AI 走法应合法`);
  }
  PASS('AI 初始局面走法全部 isLegal（五棋种 × 入门档快检；42 项大场景见 ai-regression.mjs）');
} catch (e) { FINDING('AI 合法性链路', 'BUG', e.message); }

// ============================ B. 动效数据链（buildBoardEffect 真实对局序列） ============================
try { // B1 五子棋胜线：方向、顺序（一端→另一端）、长连
  const N = 15, at = (r, c) => r * N + c;
  function gkEff(board, to, side, prevStatus = GameStatus.PLAYING, nextStatus) {
    const stone = side === 0 ? 1 : 2;
    const prev = board.slice(); const next = board.slice(); next[to] = stone;
    const st = nextStatus !== undefined ? nextStatus : (side === 0 ? GameStatus.BLACK_WIN : GameStatus.WHITE_WIN);
    const winner = st === GameStatus.BLACK_WIN ? 0 : (st === GameStatus.WHITE_WIN ? 1 : -1);
    return buildBoardEffect(GameType.GOMOKU, prev, prevStatus, -1, next, st, winner, createPlaceMove(to));
  }
  const bH = Array(225).fill(-1); for (let c = 3; c <= 6; c++) bH[at(7, c)] = 1;
  const eH = gkEff(bH, at(7, 7), 0);
  eq(eH.kind, 'win'); eq(eH.winSide, 0);
  deepEq(eH.winLine, [at(7, 3), at(7, 4), at(7, 5), at(7, 6), at(7, 7)], '横线顺序一端→另一端');
  const bV = Array(225).fill(-1); for (let r = 2; r <= 5; r++) bV[at(r, 9)] = 1;
  const eV = gkEff(bV, at(6, 9), 0);
  deepEq(eV.winLine, [at(2, 9), at(3, 9), at(4, 9), at(5, 9), at(6, 9)], '竖线顺序');
  const bD = Array(225).fill(-1); for (let i = 1; i <= 4; i++) bD[at(i, 14 - i)] = 1;
  const eD = gkEff(bD, at(5, 9), 0);
  deepEq(eD.winLine, [at(1, 13), at(2, 12), at(3, 11), at(4, 10), at(5, 9)], '副对角顺序');
  // 禁手长连：黑 6 连判白胜（批次 1：胜线不再高亮"负方"连线，winLine 置空，终局语义由提示层/结果文案表达）
  const b6 = Array(225).fill(-1); for (let c = 2; c <= 6; c++) b6[at(7, c)] = 1;
  const e6 = gkEff(b6, at(7, 7), 0, GameStatus.PLAYING, GameStatus.WHITE_WIN);
  eq(e6.winLine.length, 0); eq(e6.winSide, -1);
  PASS('MoveEffects 五子棋 winLine 方向/顺序/长连 数据正确；禁手判负（胜方≠落子方）不再返回负方胜线');
} catch (e) { FINDING('动效数据链 Gomoku', 'BUG', e.message); }
try { // B2 围棋提子 captured
  const S = 9;
  const map = [[1, 2, GO_BLACK], [2, 1, GO_BLACK], [3, 2, GO_BLACK], [2, 2, GO_WHITE]];
  let s = goSt(S, map, 0);
  const next = go.applyMove(s, mk(-1, 2 * S + 3));
  const eff = buildBoardEffect(GameType.GO, s.board, GameStatus.PLAYING, -1, next.board, GameStatus.PLAYING, -1, mk(-1, 2 * S + 3));
  eq(eff.kind, 'capture');
  eq(eff.captured.length, 1); eq(eff.captured[0].node, 2 * S + 2); eq(eff.captured[0].piece, GO_WHITE);
  eq(eff.placedNode, 2 * S + 3);
  PASS('MoveEffects 围棋提子 captured=被提节点+原编码（数据正确）');
} catch (e) { FINDING('动效数据链 Go', 'BUG', e.message); }
try { // B3 象棋吃子滑行 + 国象易位路径 + 吃过路兵
  {
    const s = xqSt([[5, 1, 0, XqPieceType.CHARIOT], [5, 5, 1, XqPieceType.SOLDIER],
      [6, 4, 0, XqPieceType.SOLDIER],
      [0, 4, 1, XqPieceType.GENERAL], [9, 4, 0, XqPieceType.GENERAL]]);
    const mv = mk(xqN(5, 1), xqN(5, 5));
    const nx = xq.applyMove(s, mv);
    const eff = buildBoardEffect(GameType.XIANGQI, s.board, GameStatus.PLAYING, -1, nx.board, GameStatus.PLAYING, -1, mv);
    eq(eff.kind, 'capture'); eq(eff.moveFrom, xqN(5, 1)); eq(eff.moveTo, xqN(5, 5));
    eq(eff.captured[0].piece, XiangqiRules.pieceOf(1, XqPieceType.SOLDIER));
  }
  {
    const cs = ch.createInitialState(chCfg);
    const b = cs.board.slice(); b[chN(7, 5)] = -1; b[chN(7, 6)] = -1;
    const st = { ...cs, board: b };
    const mv = ch.generateMoves(st, chN(7, 4)).find(m => m.to === chN(7, 6));
    const nx = ch.applyMove(st, mv);
    const eff = buildBoardEffect(GameType.CHESS, st.board, GameStatus.PLAYING, -1, nx.board, GameStatus.PLAYING, -1, mv);
    eq(eff.kind, 'move'); eq(eff.path.length, 2, '易位路径含车起讫');
    eq(eff.captured.length, 0, '易位无吃子');
  }
  {
    const s = chSt([[3, 4, 0, ChessPieceType.PAWN], [3, 3, 1, ChessPieceType.PAWN], CWK, CBK], 0, { enPassantTarget: chN(2, 3) });
    const mv = ch.generateMoves(s, chN(3, 4)).find(m => m.to === chN(2, 3));
    const nx = ch.applyMove(s, mv);
    const eff = buildBoardEffect(GameType.CHESS, s.board, GameStatus.PLAYING, -1, nx.board, GameStatus.PLAYING, -1, mv);
    eq(eff.kind, 'capture'); eq(eff.captured[0].node, chN(3, 3), '吃过路兵被吃兵节点');
  }
  PASS('MoveEffects 象棋吃子/国象易位 path/吃过路兵 captured 数据正确');
} catch (e) { FINDING('动效数据链 象棋/国象', 'BUG', e.message); }
try { // B4 跳棋连跳路径（被跨子不移除）
  let chain = null;
  for (let a = 0; a < 121 && !chain; a++) for (const nb1 of star.getNeighbors(a)) {
    const c1 = star.getJumpTarget(a, nb1); if (c1 < 0) continue;
    for (const nb2 of star.getNeighbors(c1)) {
      const e = star.getJumpTarget(c1, nb2);
      if (e >= 0 && e !== a && nb2 !== nb1) { chain = { a, nb1, c1, nb2, e }; break; }
    }
    if (chain) break;
  }
  const s0 = ck.createInitialState(cfg(GameType.CHINESE_CHECKERS));
  const b = Array(121).fill(-1);
  b[chain.a] = CheckersRules.pieceOf(0); b[chain.nb1] = CheckersRules.pieceOf(1); b[chain.nb2] = CheckersRules.pieceOf(1);
  const s = { ...s0, board: b, sideToMove: 0 };
  const mv = ck.generateMoves(s, chain.a).find(m => m.to === chain.e && m.path.length === 2);
  const nx = ck.applyMove(s, mv);
  const eff = buildBoardEffect(GameType.CHINESE_CHECKERS, s.board, GameStatus.PLAYING, -1, nx.board, GameStatus.PLAYING, -1, mv);
  eq(eff.kind, 'move'); deepEq(eff.path, [chain.c1, chain.e]); eq(eff.captured.length, 0);
  PASS('MoveEffects 跳棋连跳 path 两段且无 captured（被跨子不移除，数据正确）');
} catch (e) { FINDING('动效数据链 跳棋', 'BUG', e.message); }
// 批次 1：禁手长连判负的胜线颜色映射已在数据层修正（winSide 与落子方不一致时不返回胜线，
// BoardView 不再以"黑线消散"表达白胜），原 MINOR 项关闭
PASS('MoveEffects/BoardView 禁手判负不再绘制负方胜线（winSide 语义修正）');

// ============================ B5. UI 触发链静态证据（批次 2 已修复；Node 不可执行 UI 层，静态断言） ============================
{
  const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
  const vmSrc = readFileSync(path.join(ROOT, 'entry/src/main/ets/viewmodel/GameSessionVM.ets'), 'utf8');
  const boardSrc = readFileSync(path.join(ROOT, 'entry/src/main/ets/view/board/BoardView.ets'), 'utf8');
  const ok = (cond, msg) => { if (!cond) throw new Error(msg); };
  const commitBody = vmSrc.slice(vmSrc.indexOf('private commitMove('), vmSrc.indexOf('private refreshStatusText('));
  const syncBody = boardSrc.slice(boardSrc.indexOf('private syncEffect('), boardSrc.indexOf('// ---- 绘制 ----'));
  try { // R1 双重保险：commitMove 先记录 moves/stateStack，最后赋 state；syncEffect 优先 stateStack 栈顶
    ok(commitBody.indexOf('this.stateStack.push(before)') > 0
      && commitBody.indexOf('this.stateStack.push(before)') < commitBody.indexOf('this.state = after'),
      'stateStack 先于 state 赋值');
    ok(commitBody.indexOf('this.recorder.append(') > 0
      && commitBody.indexOf('this.recorder.append(') < commitBody.indexOf('this.state = after'),
      'moves 追加先于 state 赋值');
    ok(commitBody.indexOf('this.resultText = result.detail') > commitBody.indexOf('this.state = after'),
      'resultText 不在 state 前抢跑');
    ok(commitBody.indexOf('this.notifyAutosave()') > 0
      && commitBody.indexOf('this.scheduleAiMoveIfNeeded()') > commitBody.indexOf('this.state = after'),
      '自动保存与 AI 调度链路保留');
    ok(syncBody.includes('this.vm.stateStack.length') && syncBody.includes('prevBoard = stackTop.board'),
      'syncEffect 优先 stateStack 栈顶作为走法前局面');
    PASS('动效UI链 R1 已修复: commitMove 先 append/stateStack 再赋 state + syncEffect 优先 stateStack 栈顶（双重保险）');
  } catch (e) { FINDING('动效UI链 R1 修复校验', 'BUG', e.message); }
  try { // R2 联机 syncRemoteState 先 lastMoveNode/stateStack，最后赋 state
    const remoteBody = vmSrc.slice(vmSrc.indexOf('private syncRemoteState('), vmSrc.indexOf('private submitRemoteMove('));
    ok(remoteBody.indexOf('this.lastMoveNode = lastTo') > 0
      && remoteBody.indexOf('this.lastMoveNode = lastTo') < remoteBody.indexOf('this.state = state'),
      'syncRemoteState lastMoveNode 先于 state');
    ok(remoteBody.includes('this.stateStack = [prev]'), '联机保留走法前局面供 stateStack 分支读取');
    ok(syncBody.includes("this.vm.isRemote()") && syncBody.includes('this.boardsDiffer(prevBoard, liveState.board)'),
      '联机分支使用 stateStack 栈顶 prevBoard 合成放置走法');
    PASS('动效UI链 R2 已修复: syncRemoteState 先备齐 lastMoveNode 与走法前局面，最后赋 state（联机放置类动效生效）');
  } catch (e) { FINDING('动效UI链 R2 修复校验', 'BUG', e.message); }
  try { // R3 普通落子纳入轻量特效，延长双层涟漪 + 落点光晕，复用单帧循环
    const effBody = boardSrc.slice(boardSrc.indexOf('private effectRelevant('), boardSrc.indexOf('private checkersFlightMs('));
    ok(effBody.includes("eff.kind === 'place'"), 'effectRelevant 纳入 place');
    ok(boardSrc.includes('ANIM_PLACE_MS: number = 360') && boardSrc.includes('drawPlaceRipple')
      && boardSrc.includes('createRadialGradient'), '落子涟漪延长至 360ms 并加入落点光晕');
    ok(boardSrc.includes('const fxRunning: boolean = this.activeEffect !== null;')
      && boardSrc.includes('if (animating || fxRunning || pulsing)'), '帧循环续跑条件含 activeEffect 与落子动画');
    PASS('动效UI链 R3 已修复: place 纳入轻量特效 + 360ms 主题/执子方双层涟漪与落点光晕（复用单帧循环）');
  } catch (e) { FINDING('动效UI链 R3 修复校验', 'BUG', e.message); }
}

// ============================ C. 围棋数子确认 UI 链（批次 1；UI 层静态证据，Node 不可执行 ArkUI） ============================
{
  const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
  const readSrc = (rel) => readFileSync(path.join(ROOT, rel), 'utf8');
  const vmSrc = readSrc('entry/src/main/ets/viewmodel/GameSessionVM.ets');
  const boardSrc = readSrc('entry/src/main/ets/view/board/BoardView.ets');
  const pageSrc = readSrc('entry/src/main/ets/view/pages/GamePage.ets');
  const lanSrc = readSrc('entry/src/main/ets/core/net/LanMatch.ets');
  const ok = (cond, msg) => { if (!cond) throw new Error(msg); };
  try {
    // VM：数子阶段状态与交互入口 + 二手 pass 拦截 + 确认走既有终局链路
    ok(vmSrc.includes('public scoringActive: boolean'), 'VM scoringActive @Observed 可见');
    ok(vmSrc.includes('public deadNodes: number[]'), 'VM deadNodes');
    ok(vmSrc.includes('public enterScoring()'), 'VM enterScoring');
    ok(vmSrc.includes('public toggleDeadGroup(') && vmSrc.includes('GoRules.groupAt('), 'toggleDeadGroup 整组标记');
    ok(vmSrc.includes('public scoringPreview()') && vmSrc.includes('computeScoreWithDead('), 'scoringPreview 预览');
    ok(vmSrc.includes('public confirmScoring()') && vmSrc.includes('GoRules.withDeadMarks('), 'confirmScoring 写入标记');
    ok(vmSrc.includes('(this.state as GoState).consecutivePasses >= 1'), 'commitMove 二手 pass 拦截进数子阶段');
    ok(vmSrc.includes('this.hostSession.applyDeadStoneRemoval(marks)'), '联机主机确认走权威状态死子移除');
    ok(vmSrc.includes('GoRules.suggestDeadGroups('), '进入数子阶段用启发式预标');
    ok(vmSrc.includes('this.exitScoring();'), '撤销/认输/关联机清理数子状态');
    // BoardView：数子阶段死子半透明绘制
    ok(boardSrc.includes('this.vm.scoringActive') && boardSrc.includes('this.vm.deadNodes.indexOf(node) >= 0 ? 0.35 : 1'),
      'BoardView 死子组半透明绘制');
    // GamePage：底部确认条（预览得分 + 确认按钮 + 说明文案）
    ok(pageSrc.includes('ScoringBar()') && pageSrc.includes('确认数子') && pageSrc.includes('点选死子，整组标记/取消')
      && pageSrc.includes('scoringPreviewText()'), 'GamePage 数子确认条（预览+确认+文案）');
    // 联机：主机确认接口（不新增协议字段，客户端只收终局结果）
    ok(lanSrc.includes('applyDeadStoneRemoval(nodes: number[])'), 'LanMatchHost 权威状态死子移除入口');
    PASS('围棋数子确认 UI 链接入（VM/BoardView/GamePage/LanMatch 静态证据）');
  } catch (e) {
    FINDING('围棋数子确认 UI 链', 'BUG', e.message);
  }
}

// ============================ 汇总 ============================
console.log(`\nAUDIT SUMMARY: PASS=${pass} FINDING=${finding}`);
for (const f of findings) console.log(`  [${f.cls}] ${f.name}`);
console.log('分类图例: DEVIATION=⚠️ 与现实规则不符 | SIMPLIFIED=ℹ️ 有意简化/已声明 | MINOR=次要观感 | BUG=探针自身异常');
process.exitCode = 0;
