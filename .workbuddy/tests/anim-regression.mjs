// 棋局动效回归：MoveEffects 纯逻辑（真实规则前后局面对照）+ 静态接入校验
// 运行：node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/anim-regression.mjs
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { createDefaultConfig, GameStatus, GameType, MoveFlag } from '../../entry/src/main/ets/core/model/GameTypes.ets';
import { createPlaceMove } from '../../entry/src/main/ets/core/model/GameMove.ets';
import { GomokuRules } from '../../entry/src/main/ets/core/rules/gomoku/GomokuRules.ets';
import { GoRules, GO_BLACK, GO_WHITE, GO_EMPTY } from '../../entry/src/main/ets/core/rules/go/GoRules.ets';
import { XiangqiRules, XqPieceType, XQ_EMPTY, XQ_ROWS, XQ_COLS } from '../../entry/src/main/ets/core/rules/xiangqi/XiangqiRules.ets';
import { ChessRules, ChessPieceType, CHESS_EMPTY } from '../../entry/src/main/ets/core/rules/chess/ChessRules.ets';
import { CheckersRules, CK_EMPTY } from '../../entry/src/main/ets/core/rules/checkers/CheckersRules.ets';
import { StarTopology } from '../../entry/src/main/ets/core/topology/StarTopology.ets';
import {
  buildBoardEffect,
  EFFECT_MOVE_MS,
  EFFECT_CAPTURE_MS,
  EFFECT_GO_CAPTURE_MS,
  GOMOKU_WIN_MS,
  GOMOKU_WIN_BAND_MS,
  GOMOKU_WIN_DISSOLVE_END_MS,
  GOMOKU_WIN_PIECE_MS,
  GOMOKU_WIN_STAGGER_MS,
  CHECKERS_HOP_MS,
  EFFECT_CHECKERS_MAX_MS
} from '../../entry/src/main/ets/core/anim/MoveEffects.ets';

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
  if (actual !== expected) throw new Error(`${msg} expected=${JSON.stringify(expected)} actual=${JSON.stringify(actual)}`);
}
function assert(cond, msg = 'assertion failed') {
  if (!cond) throw new Error(msg);
}
function deepEq(actual, expected, msg = '') {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${msg} expected=${JSON.stringify(expected)} actual=${JSON.stringify(actual)}`);
  }
}
const cfg = (type, extra = {}) => ({ ...createDefaultConfig(type), ...extra });
const blank = (n) => Array(n).fill(-1);
const isEmptyEffect = (e) => e.kind === 'none' && e.placedNode === -1 && e.moveFrom === -1
  && e.moveTo === -1 && e.winLine.length === 0 && e.winSide === -1 && e.captured.length === 0 && e.path.length === 0;

// ============================================================
// 1. 五子棋胜线（真实 GomokuRules.applyMove 生成前后局面）
// ============================================================
group('五子棋胜线');
const gomoku = new GomokuRules();
const gCfg = cfg(GameType.GOMOKU, { boardSize: 15, forbiddenEnabled: false });
const gNode = (r, c) => r * 15 + c;

function gomokuWinCase(blackNodes, moveTo, color = GomokuRules.BLACK) {
  const s0 = gomoku.createInitialState(gCfg);
  const b = blank(225);
  for (const n of blackNodes) b[n] = color;
  const prev = { ...s0, board: b, sideToMove: color === GomokuRules.BLACK ? 0 : 1 };
  const mv = createPlaceMove(moveTo);
  const next = gomoku.applyMove(prev, mv);
  const prevWinner = -1;
  const nextWinner = next.status === GameStatus.BLACK_WIN ? 0 : (next.status === GameStatus.WHITE_WIN ? 1 : -1);
  const eff = buildBoardEffect(GameType.GOMOKU, prev.board, prev.status, prevWinner,
    next.board, next.status, nextWinner, mv);
  return { eff, next };
}

test('横向连五：winLine 从左到右顺序正确，winner=0', () => {
  const nodes = [gNode(7, 3), gNode(7, 4), gNode(7, 5), gNode(7, 6)];
  const { eff, next } = gomokuWinCase(nodes, gNode(7, 7));
  eq(next.status, GameStatus.BLACK_WIN);
  eq(eff.kind, 'win');
  eq(eff.winSide, 0);
  eq(eff.placedNode, gNode(7, 7));
  deepEq(eff.winLine, [gNode(7, 3), gNode(7, 4), gNode(7, 5), gNode(7, 6), gNode(7, 7)]);
});

test('竖向连五：winLine 从上到下顺序正确', () => {
  const nodes = [gNode(2, 5), gNode(3, 5), gNode(4, 5), gNode(5, 5)];
  const { eff } = gomokuWinCase(nodes, gNode(6, 5));
  eq(eff.winSide, 0);
  deepEq(eff.winLine, [gNode(2, 5), gNode(3, 5), gNode(4, 5), gNode(5, 5), gNode(6, 5)]);
});

test('主对角线连五：winLine 从左上到右下顺序正确', () => {
  const nodes = [gNode(3, 3), gNode(4, 4), gNode(5, 5), gNode(6, 6)];
  const { eff } = gomokuWinCase(nodes, gNode(7, 7));
  deepEq(eff.winLine, [gNode(3, 3), gNode(4, 4), gNode(5, 5), gNode(6, 6), gNode(7, 7)]);
});

test('副对角线连五：winLine 从右上到左下顺序正确（白方胜 winner=1）', () => {
  const nodes = [gNode(3, 11), gNode(4, 10), gNode(5, 9), gNode(6, 8)];
  const { eff, next } = gomokuWinCase(nodes, gNode(7, 7), GomokuRules.WHITE);
  eq(next.status, GameStatus.WHITE_WIN);
  eq(eff.winSide, 1);
  deepEq(eff.winLine, [gNode(3, 11), gNode(4, 10), gNode(5, 9), gNode(6, 8), gNode(7, 7)]);
});

test('长连（六连）返回全部 6 个节点', () => {
  const nodes = [gNode(7, 2), gNode(7, 3), gNode(7, 4), gNode(7, 5), gNode(7, 6)];
  const { eff, next } = gomokuWinCase(nodes, gNode(7, 7));
  eq(next.status, GameStatus.BLACK_WIN);
  eq(eff.kind, 'win');
  eq(eff.winLine.length, 6);
  deepEq(eff.winLine, [gNode(7, 2), gNode(7, 3), gNode(7, 4), gNode(7, 5), gNode(7, 6), gNode(7, 7)]);
});

test('未成五 / 终局其余情况 / 落点不在胜线上：winLine 为空', () => {
  // 普通落子：对局仍进行
  const s0 = gomoku.createInitialState(gCfg);
  const b = blank(225);
  b[gNode(7, 3)] = GomokuRules.BLACK;
  const prev = { ...s0, board: b, sideToMove: 1 };
  const mv = createPlaceMove(gNode(7, 4));
  const next = gomoku.applyMove(prev, mv);
  const e1 = buildBoardEffect(GameType.GOMOKU, prev.board, prev.status, -1, next.board, next.status, -1, mv);
  eq(e1.kind, 'place');
  eq(e1.winLine.length, 0);
  eq(e1.winSide, -1);
  // 终局但胜线不在落点（手工：棋盘上有五连但最后落子在别处 / 胜方无效）
  const b2 = blank(225);
  for (let c = 1; c <= 5; c++) b2[gNode(1, c)] = GomokuRules.BLACK;
  b2[gNode(9, 9)] = GomokuRules.WHITE;
  const e2 = buildBoardEffect(GameType.GOMOKU, b2, GameStatus.PLAYING, -1,
    b2, GameStatus.BLACK_WIN, 0, { from: -1, to: gNode(9, 9), path: [], captured: [], promotion: 0, flags: MoveFlag.NONE });
  eq(e2.winLine.length, 0, '落点不在连线上不返回胜线');
  // 和棋终局（无胜方）
  const b3 = blank(9 * 9);
  const e3 = buildBoardEffect(GameType.GOMOKU, b3, GameStatus.PLAYING, -1,
    b3, GameStatus.DRAW, -1, createPlaceMove(40));
  eq(e3.winLine.length, 0, '和棋无胜线');
  eq(e3.winSide, -1);
  // 非五子棋棋种不产生胜线
  const e4 = buildBoardEffect(GameType.GO, b3, GameStatus.PLAYING, -1,
    b3, GameStatus.BLACK_WIN, 0, createPlaceMove(40));
  eq(e4.winLine.length, 0, '非五子棋不产生胜线');
});

// ============================================================
// 2. 围棋提子 / pass
// ============================================================
group('围棋提子');
const go = new GoRules();
const goCfg = cfg(GameType.GO, { boardSize: 9, komi: 7.5 });
const goNode = (r, c) => r * 9 + c;
function goStateExcept(map, sideToMove = 0) {
  const b = blank(81);
  for (const [r, c, stone] of map) b[goNode(r, c)] = stone;
  return { ...go.createInitialState(goCfg), board: b, sideToMove };
}

test('围棋提 1 子：captured 含被提节点与白子编码，placedNode 正确', () => {
  const prev = goStateExcept([
    [1, 2, GO_BLACK], [2, 1, GO_BLACK], [3, 2, GO_BLACK], [2, 2, GO_WHITE]
  ], 0);
  const mv = createPlaceMove(goNode(2, 3));
  assert(go.isLegal(prev, mv), '提子走法合法');
  const next = go.applyMove(prev, mv);
  const eff = buildBoardEffect(GameType.GO, prev.board, prev.status, -1,
    next.board, next.status, -1, mv);
  eq(eff.placedNode, goNode(2, 3));
  eq(eff.kind, 'capture');
  eq(eff.captured.length, 1);
  eq(eff.captured[0].node, goNode(2, 2));
  eq(eff.captured[0].piece, GO_WHITE);
});

test('围棋整块提多子：captured 节点集合完整', () => {
  const prev = goStateExcept([
    [2, 2, GO_WHITE], [2, 3, GO_WHITE],
    [1, 2, GO_BLACK], [2, 1, GO_BLACK], [3, 2, GO_BLACK],
    [3, 3, GO_BLACK], [2, 4, GO_BLACK]
  ], 0);
  const mv = createPlaceMove(goNode(1, 3));
  assert(go.isLegal(prev, mv), '整块提子合法');
  const next = go.applyMove(prev, mv);
  const eff = buildBoardEffect(GameType.GO, prev.board, prev.status, -1,
    next.board, next.status, -1, mv);
  eq(eff.kind, 'capture');
  eq(eff.captured.length, 2);
  const nodes = eff.captured.map(c => c.node).sort((a, b) => a - b);
  deepEq(nodes, [goNode(2, 2), goNode(2, 3)]);
  assert(eff.captured.every(c => c.piece === GO_WHITE), '全部为白子编码');
});

test('围棋 pass 无落点无提子；普通落子 kind=place', () => {
  const prev = goStateExcept([[0, 0, GO_BLACK], [8, 8, GO_WHITE]], 0);
  const passMove = { from: -1, to: -1, path: [], captured: [], promotion: 0, flags: MoveFlag.PASS };
  const next = go.applyMove(prev, passMove);
  const eff = buildBoardEffect(GameType.GO, prev.board, prev.status, -1,
    next.board, next.status, -1, passMove);
  eq(eff.kind, 'none');
  eq(eff.placedNode, -1);
  eq(eff.captured.length, 0);
  // 普通落子
  const mv = createPlaceMove(goNode(4, 4));
  const next2 = go.applyMove(prev, mv);
  const eff2 = buildBoardEffect(GameType.GO, prev.board, prev.status, -1,
    next2.board, next2.status, -1, mv);
  eq(eff2.kind, 'place');
  eq(eff2.placedNode, goNode(4, 4));
  eq(eff2.captured.length, 0);
});

test('围棋 diff 手工兜底：prev 有子 next 为空即捕获（含多子）', () => {
  const prevBoard = blank(25);
  prevBoard[2] = GO_WHITE; prevBoard[3] = GO_WHITE;
  const nextBoard = prevBoard.slice();
  nextBoard[1] = GO_BLACK; nextBoard[2] = GO_EMPTY; nextBoard[3] = GO_EMPTY;
  const eff = buildBoardEffect(GameType.GO, prevBoard, GameStatus.PLAYING, -1,
    nextBoard, GameStatus.PLAYING, -1, createPlaceMove(1));
  eq(eff.captured.length, 2);
  deepEq(eff.captured.map(c => c.node), [2, 3]);
  eq(eff.placedNode, 1);
});

// ============================================================
// 3. 中国象棋 / 国际象棋：移动 + 吃子
// ============================================================
group('象棋/国象吃子');
const xq = new XiangqiRules();
const xqNode = (r, c) => r * XQ_COLS + c;
function xqState(pieces, sideToMove = 0) {
  const b = blank(XQ_ROWS * XQ_COLS);
  for (const [r, c, side, type] of pieces) b[xqNode(r, c)] = XiangqiRules.pieceOf(side, type);
  const s = xq.createInitialState(cfg(GameType.XIANGQI));
  return { ...s, board: b, sideToMove };
}

test('象棋吃子：captured 含目标节点、不含起点，moveFrom/moveTo 正确', () => {
  const prev = xqState([
    [9, 3, 0, XqPieceType.GENERAL], [0, 5, 1, XqPieceType.GENERAL],
    [5, 0, 0, XqPieceType.CHARIOT], [5, 8, 1, XqPieceType.SOLDIER]
  ], 0);
  const from = xqNode(5, 0);
  const to = xqNode(5, 8);
  const mv = xq.generateMoves(prev, from).find(m => m.to === to);
  assert(mv, '存在车吃子走法');
  const next = xq.applyMove(prev, mv);
  const eff = buildBoardEffect(GameType.XIANGQI, prev.board, prev.status, -1,
    next.board, next.status, -1, mv);
  eq(eff.moveFrom, from);
  eq(eff.moveTo, to);
  eq(eff.kind, 'capture');
  eq(eff.captured.length, 1);
  eq(eff.captured[0].node, to);
  eq(eff.captured[0].piece, XiangqiRules.pieceOf(1, XqPieceType.SOLDIER));
  assert(!eff.captured.some(c => c.node === from), '不含起点');
  eq(eff.movePiece, XiangqiRules.pieceOf(0, XqPieceType.CHARIOT));
});

test('象棋不吃子：captured 为空、kind=move', () => {
  const prev = xqState([
    [9, 3, 0, XqPieceType.GENERAL], [0, 5, 1, XqPieceType.GENERAL],
    [5, 0, 0, XqPieceType.CHARIOT]
  ], 0);
  const from = xqNode(5, 0);
  const to = xqNode(5, 4);
  const mv = xq.generateMoves(prev, from).find(m => m.to === to);
  assert(mv, '存在车平移走法');
  const next = xq.applyMove(prev, mv);
  const eff = buildBoardEffect(GameType.XIANGQI, prev.board, prev.status, -1,
    next.board, next.status, -1, mv);
  eq(eff.moveFrom, from);
  eq(eff.moveTo, to);
  eq(eff.kind, 'move');
  eq(eff.captured.length, 0);
});

const chess = new ChessRules();
const chNode = (r, c) => r * 8 + c;
function chessState(pieces, sideToMove = 0, extra = {}) {
  const b = blank(64);
  for (const [r, c, side, type] of pieces) b[chNode(r, c)] = ChessRules.pieceOf(side, type);
  const s = chess.createInitialState(cfg(GameType.CHESS));
  return { ...s, board: b, sideToMove, ...extra };
}

test('国象吃子：captured 含目标节点、不含起点；moveFrom/moveTo 正确', () => {
  const prev = chessState([
    [7, 4, 0, ChessPieceType.KING], [0, 3, 1, ChessPieceType.KING],
    [4, 4, 0, ChessPieceType.ROOK], [4, 6, 1, ChessPieceType.PAWN]
  ], 0);
  const from = chNode(4, 4);
  const to = chNode(4, 6);
  const mv = chess.generateMoves(prev, from).find(m => m.to === to);
  assert(mv, '存在白车吃兵走法');
  const next = chess.applyMove(prev, mv);
  const eff = buildBoardEffect(GameType.CHESS, prev.board, prev.status, -1,
    next.board, next.status, -1, mv);
  eq(eff.moveFrom, from);
  eq(eff.moveTo, to);
  eq(eff.kind, 'capture');
  eq(eff.captured.length, 1);
  eq(eff.captured[0].node, to);
  eq(eff.captured[0].piece, ChessRules.pieceOf(1, ChessPieceType.PAWN));
  assert(!eff.captured.some(c => c.node === from), '不含起点');
});

test('国象不吃子：captured 为空；吃过路兵捕获的是被吃兵节点而非目标格', () => {
  const prev = chessState([
    [7, 4, 0, ChessPieceType.KING], [0, 3, 1, ChessPieceType.KING],
    [4, 4, 0, ChessPieceType.ROOK]
  ], 0);
  const from = chNode(4, 4);
  const to = chNode(4, 5);
  const mv = chess.generateMoves(prev, from).find(m => m.to === to);
  assert(mv);
  const next = chess.applyMove(prev, mv);
  const eff = buildBoardEffect(GameType.CHESS, prev.board, prev.status, -1,
    next.board, next.status, -1, mv);
  eq(eff.kind, 'move');
  eq(eff.captured.length, 0);
  // 吃过路兵
  const epPrev = chessState([
    [3, 4, 0, ChessPieceType.PAWN], [3, 3, 1, ChessPieceType.PAWN],
    [7, 4, 0, ChessPieceType.KING], [0, 3, 1, ChessPieceType.KING]
  ], 0, { enPassantTarget: chNode(2, 3) });
  const epMv = chess.generateMoves(epPrev, chNode(3, 4)).find(m => m.to === chNode(2, 3));
  assert(epMv && (epMv.flags & MoveFlag.EN_PASSANT) !== 0, '存在吃过路兵走法');
  const epNext = chess.applyMove(epPrev, epMv);
  const epEff = buildBoardEffect(GameType.CHESS, epPrev.board, epPrev.status, -1,
    epNext.board, epNext.status, -1, epMv);
  eq(epEff.moveFrom, chNode(3, 4));
  eq(epEff.moveTo, chNode(2, 3));
  eq(epEff.captured.length, 1);
  eq(epEff.captured[0].node, chNode(3, 3), '捕获被吃兵原节点');
});

test('国象易位：path 保留且车起点不被误判为被吃', () => {
  const s = chess.createInitialState(cfg(GameType.CHESS));
  const b = s.board.slice();
  b[chNode(7, 5)] = CHESS_EMPTY;
  b[chNode(7, 6)] = CHESS_EMPTY;
  const prev = { ...s, board: b };
  const mv = chess.generateMoves(prev, chNode(7, 4)).find(m => m.to === chNode(7, 6));
  assert(mv && (mv.flags & MoveFlag.CASTLE_KING_SIDE) !== 0, '存在短易位');
  const next = chess.applyMove(prev, mv);
  const eff = buildBoardEffect(GameType.CHESS, prev.board, prev.status, -1,
    next.board, next.status, -1, mv);
  eq(eff.moveFrom, chNode(7, 4));
  eq(eff.moveTo, chNode(7, 6));
  eq(eff.captured.length, 0, '易位不吃子');
  deepEq(eff.path, [chNode(7, 7), chNode(7, 5)]);
});

// ============================================================
// 4. 中国跳棋：连跳路径与 diff 兜底
// ============================================================
group('跳棋连跳');
const ck = new CheckersRules();
const star = new StarTopology();

function findTwoJumpChain() {
  for (let a = 0; a < 121; a++) {
    for (const nb1 of star.getNeighbors(a)) {
      const c = star.getJumpTarget(a, nb1);
      if (c < 0) continue;
      for (const nb2 of star.getNeighbors(c)) {
        const e = star.getJumpTarget(c, nb2);
        if (e >= 0 && e !== a && e !== c && nb2 !== nb1 && nb2 !== c) {
          return { a, nb1, c, nb2, e };
        }
      }
    }
  }
  return null;
}

test('跳棋两连跳：moveTo/path 正确，movePiece 为起点棋子；跨过棋子不移除故 captured 为空', () => {
  const chain = findTwoJumpChain();
  assert(chain, '找到两连跳拓扑链');
  const s0 = ck.createInitialState(cfg(GameType.CHINESE_CHECKERS, { playerCount: 2 }));
  const b = blank(121);
  b[chain.a] = CheckersRules.pieceOf(0);
  b[chain.nb1] = CheckersRules.pieceOf(1);
  b[chain.nb2] = CheckersRules.pieceOf(1);
  const prev = { ...s0, board: b, sideToMove: 0 };
  const mv = ck.generateMoves(prev, chain.a).find(m => m.to === chain.e && m.path.length === 2);
  assert(mv, '存在两连跳走法');
  const next = ck.applyMove(prev, mv);
  eq(next.board[chain.nb1], CheckersRules.pieceOf(1), '被跨棋子仍在');
  const eff = buildBoardEffect(GameType.CHINESE_CHECKERS, prev.board, prev.status, -1,
    next.board, next.status, -1, mv);
  eq(eff.moveFrom, chain.a);
  eq(eff.moveTo, chain.e);
  eq(eff.movePiece, CheckersRules.pieceOf(0));
  deepEq(eff.path, [chain.c, chain.e]);
  eq(eff.kind, 'move');
  eq(eff.captured.length, 0, '中国跳棋不吃子');
});

test('跳棋 diff 兜底可合并多子捕获（不含起点与路径节点）', () => {
  const prevBoard = blank(121);
  prevBoard[0] = CheckersRules.pieceOf(0);
  prevBoard[5] = CheckersRules.pieceOf(1);
  prevBoard[9] = CheckersRules.pieceOf(2);
  const nextBoard = prevBoard.slice();
  nextBoard[0] = CK_EMPTY;
  nextBoard[2] = CheckersRules.pieceOf(0);
  nextBoard[5] = CK_EMPTY;
  nextBoard[9] = CK_EMPTY;
  const move = { from: 0, to: 2, path: [1, 2], captured: [], promotion: 0, flags: MoveFlag.MULTI_JUMP };
  const eff = buildBoardEffect(GameType.CHINESE_CHECKERS, prevBoard, GameStatus.PLAYING, -1,
    nextBoard, GameStatus.PLAYING, -1, move);
  eq(eff.moveFrom, 0);
  eq(eff.moveTo, 2);
  eq(eff.kind, 'capture');
  deepEq(eff.captured.map(c => c.node), [5, 9]);
  eq(eff.captured[0].piece, CheckersRules.pieceOf(1));
  deepEq(eff.path, [1, 2]);
});

// ============================================================
// 5. 容错与时间常量
// ============================================================
group('容错');
test('move=null / 空输入不抛，返回全空安全效果', () => {
  const e1 = buildBoardEffect(GameType.GOMOKU, blank(225), GameStatus.PLAYING, -1,
    blank(225), GameStatus.PLAYING, -1, null);
  assert(isEmptyEffect(e1), 'move=null 返回空效果');
  const e2 = buildBoardEffect(GameType.GOMOKU, [], GameStatus.PLAYING, -1,
    [], GameStatus.PLAYING, -1, createPlaceMove(0));
  eq(e2.kind, 'none');
  let threw = false;
  try {
    const e3 = buildBoardEffect(null, null, null, null, null, null, null, undefined);
    assert(isEmptyEffect(e3), '全 null 返回空效果');
    const e4 = buildBoardEffect();
    assert(isEmptyEffect(e4), '无参返回空效果');
  } catch (err) {
    threw = true;
  }
  assert(!threw, '非法入参不得抛异常');
});

test('数组长度不一致 / 越界节点：忽略对应部分且不抛', () => {
  const e1 = buildBoardEffect(GameType.GOMOKU, blank(10), GameStatus.PLAYING, -1,
    blank(25), GameStatus.PLAYING, -1, createPlaceMove(24));
  eq(e1.placedNode, 24);
  eq(e1.kind, 'place');
  eq(e1.captured.length, 0, '长度不一致不做 diff');
  const e2 = buildBoardEffect(GameType.GOMOKU, blank(25), GameStatus.PLAYING, -1,
    blank(25), GameStatus.BLACK_WIN, 0, createPlaceMove(999));
  eq(e2.kind, 'none');
  eq(e2.winLine.length, 0);
  const e3 = buildBoardEffect(GameType.XIANGQI, blank(90), GameStatus.PLAYING, -1,
    blank(90), GameStatus.PLAYING, -1, { from: 500, to: 999, path: [1, 999], captured: [999], promotion: 0, flags: 0 });
  eq(e3.moveFrom, 500);
  eq(e3.moveTo, 999);
  eq(e3.captured.length, 0);
});

test('动效时间常量存在且区间合理', () => {
  eq(EFFECT_MOVE_MS, 260);
  eq(EFFECT_CAPTURE_MS, 360);
  eq(EFFECT_GO_CAPTURE_MS, 440);
  assert(GOMOKU_WIN_MS >= 1500 && GOMOKU_WIN_MS <= 1600, `GOMOKU_WIN_MS=${GOMOKU_WIN_MS}`);
  assert(GOMOKU_WIN_BAND_MS > 0 && GOMOKU_WIN_BAND_MS < GOMOKU_WIN_DISSOLVE_END_MS, '阶段顺序');
  assert(GOMOKU_WIN_DISSOLVE_END_MS < GOMOKU_WIN_MS, '阶段顺序');
  assert(GOMOKU_WIN_PIECE_MS > 0 && GOMOKU_WIN_STAGGER_MS > 0, '消散/错峰常量');
  assert(CHECKERS_HOP_MS > 0 && EFFECT_CHECKERS_MAX_MS >= CHECKERS_HOP_MS, '跳棋跳跃常量');
});

// ============================================================
// 6. 静态接入校验
// ============================================================
group('静态接入');
test('MoveEffects 不依赖 @kit/@ohos，导出 buildBoardEffect', () => {
  const me = src('entry/src/main/ets/core/anim/MoveEffects.ets');
  assert(!me.includes('@kit') && !me.includes('@ohos'), '纯逻辑无系统 Kit 依赖');
  assert(me.includes('export function buildBoardEffect('), '导出 buildBoardEffect');
  assert(me.includes("import type { GameMove }") || me.includes('import type { GameMove }'), 'GameMove 类型导入');
});

test('BoardView 接入 buildBoardEffect：动效清理 + 单帧循环 + 隐藏真实棋子', () => {
  const bv = src('entry/src/main/ets/view/board/BoardView.ets');
  assert(bv.includes('buildBoardEffect('), '调用 buildBoardEffect');
  assert(bv.includes('activeEffect'), '持有 activeEffect');
  assert(bv.includes('this.activeEffect = null'), '清理 activeEffect');
  assert(bv.includes("this.vm.replayActive"), '复盘期间取消/不触发');
  assert(bv.includes('prevMovesLen'), '按 moves 增量触发');
  assert(bv.includes('GOMOKU_WIN_MS') && bv.includes('GOMOKU_WIN_BAND_MS')
    && bv.includes('GOMOKU_WIN_DISSOLVE_END_MS'), '五子棋胜利阶段常量参与绘制');
  assert(bv.includes('winLine'), '使用胜线');
  assert(bv.includes('isWinStoneHidden('), '胜线真实棋子隐藏');
  assert(bv.includes('isFlightTargetHidden('), '飞行终点真实棋子隐藏');
  assert(bv.includes('drawEffectGhosts(') && bv.includes('drawEffectFlights(') && bv.includes('drawEffectWin('), '特效层齐全');
  assert(bv.includes('drawSparkleParticles('), '粒子为纯几何小点');
  assert(bv.includes('clearTimeout(this.animTimer)'), '销毁清理定时器');
  assert(bv.includes('if (this.destroyed)'), '销毁守卫');
  assert(bv.includes('fxRunning'), '动效纳入帧循环继续条件');
  assert(bv.includes('buildBoardEffect(\n        this.vm.gameType as GameType'), '只读调用不改 VM 状态');
});

test('MinimapView 重做：无蓝色触手/GRIP_W/红框，保留导出与复盘跟随', () => {
  const mm = src('entry/src/main/ets/view/board/MinimapView.ets');
  assert(!mm.includes('GRIP_W'), '移除 GRIP_W');
  assert(!mm.includes('⠿'), '移除 ⠿ 把手符号');
  assert(!mm.includes('brand_blue'), '移除蓝色把手底色');
  assert(!mm.includes('#E04040'), '移除红色视口框');
  assert(mm.includes('export const MINIMAP_W: number ='), '保留 MINIMAP_W 导出');
  assert(mm.includes('export const MINIMAP_H: number ='), '保留 MINIMAP_H 导出');
  assert(mm.includes('const state = this.vm.getDisplayState();'), 'draw 使用 getDisplayState');
  assert(mm.includes("Text('小地图')"), '标题为小地图');
  assert(mm.includes('onUserMove'), '拖动开始通知父级');
  assert(mm.includes('rgba(64,128,224'), '视口强调色描边');
  assert(mm.includes('rgba(0,0,0,0.12)'), '轻遮罩');
});

test('GamePage 棋谱自适应布局 + 棋盘卡面 + 小地图棋盘右上角停靠 + 无 emoji 按钮', () => {
  const gp = src('entry/src/main/ets/view/pages/GamePage.ets');
  assert(!gp.includes('.height(160)'), '棋谱不再固定 160 高');
  assert(gp.includes('layoutWeight(1)'), '棋谱面板吃剩余高度');
  assert(gp.includes('onBoardArea('), '记录棋盘区域');
  assert(gp.includes('applyMinimapPlacement('), '默认停靠逻辑');
  assert(gp.includes('boardX + this.boardW - MINIMAP_W - 8'), '停靠棋盘右上角内缩 8vp');
  assert(gp.includes('minimapUserMoved'), '用户拖动后不再重置');
  assert(gp.includes('onUserMove:'), 'MinimapView 拖动回调接入');
  assert(gp.includes('board_card_border') && gp.includes('clip(true)'), '棋盘卡面化');
  assert(!gp.includes('💾'), '移除 💾 emoji 按钮');
  assert(!gp.includes('🪷'), '移除 🪷 空态 emoji');
  assert(gp.includes("Text('保存')"), '保存按钮文字可辨');
  assert(gp.includes("Text('棋谱')"), '棋谱标题行');
  assert(gp.includes('落子后将在此生成棋谱') && gp.includes('轻点任意一手可进入复盘'), '空态主次文案');
  assert(gp.includes('disabled_bg') && gp.includes('disabled_text'), '禁用态使用专用令牌');
  assert(!gp.includes('opacity(0.55)'), '不再用 opacity(0.55) 压暗禁用按钮');
});

test('颜色令牌亮/暗成对新增', () => {
  const base = JSON.parse(src('entry/src/main/resources/base/element/color.json'));
  const dark = JSON.parse(src('entry/src/main/resources/dark/element/color.json'));
  const baseMap = new Map(base.color.map(c => [c.name, c.value]));
  const darkMap = new Map(dark.color.map(c => [c.name, c.value]));
  const keys = ['board_card_border', 'disabled_bg', 'disabled_text', 'stone_black', 'stone_black_edge',
    'stone_white', 'stone_white_edge', 'minimap_viewport', 'gold_line'];
  for (const k of keys) {
    assert(baseMap.has(k), `base 缺少 ${k}`);
    assert(darkMap.has(k), `dark 缺少 ${k}`);
    assert(/^#[0-9A-Fa-f]{6}$|^#[0-9A-Fa-f]{8}$/.test(baseMap.get(k)), `base ${k} 色值格式`);
    assert(/^#[0-9A-Fa-f]{6}$|^#[0-9A-Fa-f]{8}$/.test(darkMap.get(k)), `dark ${k} 色值格式`);
  }
});

const passed = results.filter(r => r.ok).length;
console.log(`\nANIM REGRESSION SUMMARY: total=${results.length} pass=${passed} fail=${results.length - passed}`);
if (results.length - passed > 0) process.exitCode = 1;
