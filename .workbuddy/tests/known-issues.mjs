// 历史源码缺陷探针（已修复：本脚本转为修复后行为验证，不计入 47 项核心基线）
// 运行：node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/known-issues.mjs
import { createDefaultConfig, GameType, GameStatus } from '../../entry/src/main/ets/core/model/GameTypes.ets';
import { createPlaceMove } from '../../entry/src/main/ets/core/model/GameMove.ets';
import { LanMatchHost, LanMatchClient, MemoryTransport } from '../../entry/src/main/ets/core/net/LanMatch.ets';
import { LanMessageType, LanProtocol } from '../../entry/src/main/ets/core/net/LanProtocol.ets';
import { GomokuRules } from '../../entry/src/main/ets/core/rules/gomoku/GomokuRules.ets';

const noop = () => {};
const cfg = { ...createDefaultConfig(GameType.GOMOKU), boardSize: 15, playerCount: 2 };

// ISSUE-1（已修复）：LanMatchHost.localUndo 回滚权威状态并广播带 stateJson 的 UNDO_ACK
{
  const [ht, ct] = MemoryTransport.pair();
  const host = new LanMatchHost(cfg, ht, { onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop });
  let clientState = null;
  const clientNotices = [];
  const client = new LanMatchClient(ct, {
    onStateUpdated: (s) => { clientState = s; }, onStatus: noop,
    onGameOver: noop, onNotice: (t) => clientNotices.push(t)
  });
  await client.join('127.0.0.1', 12345, GameType.GOMOKU);
  const sideBeforeMove = clientState.sideToMove;
  host.localMove(createPlaceMove(112));
  const sideAfterMove = clientState.sideToMove;
  const ok = host.localUndo();
  console.log('FIX-1 LanMatchHost.localUndo:', { returned: ok, sideBeforeMove, sideAfterMove,
    sideAfterUndo: clientState.sideToMove, boardCleared: clientState.board[112] === -1,
    notices: clientNotices.join(';') });
  if (!ok || sideAfterMove !== 1 || clientState.sideToMove !== sideBeforeMove
    || clientState.board[112] !== -1) {
    process.exitCode = 1;
  }
  host.close(); client.close();
}

// ISSUE-2（已修复）：满员房间返回 -1 并发送 JOIN_REJECT
{
  const [ht, ct] = MemoryTransport.pair();
  const welcomes = [];
  const rejects = [];
  ct.onMessage((_f, m) => {
    if (m.type === LanMessageType.WELCOME) welcomes.push(JSON.parse(m.payload).seat);
    if (m.type === LanMessageType.JOIN_REJECT) rejects.push(JSON.parse(m.payload).reason);
  });
  const host = new LanMatchHost(cfg, ht, { onStateUpdated: noop, onStatus: noop, onGameOver: noop, onNotice: noop });
  for (let i = 1; i <= 3; i++) {
    ht.listener(-1, LanProtocol.create(LanMessageType.HELLO, -1, i, JSON.stringify({ nickname: 'g' + i })));
  }
  console.log('FIX-2 2 人局连续 3 个 HELLO:', { welcomes, rejects });
  if (welcomes.length !== 1 || welcomes[0] !== 1 || rejects.length === 0) {
    process.exitCode = 1;
  }
  host.close();
}

// ISSUE-3（已修复）：禁手开关随 state / config 传递，不再使用进程级静态变量
{
  const r = new GomokuRules();
  const b = r.createInitialState({ ...cfg, forbiddenEnabled: false }).board.slice();
  for (let c = 2; c <= 6; c++) b[7 * 15 + c] = GomokuRules.BLACK;
  const mv = createPlaceMove(7 * 15 + 7);
  const off = r.applyMove({ ...r.createInitialState({ ...cfg, forbiddenEnabled: false }), board: b, sideToMove: 0 }, mv);
  const on = r.applyMove({ ...r.createInitialState({ ...cfg, forbiddenEnabled: true }), board: b, sideToMove: 0 }, mv);
  console.log('FIX-3 禁手随 state 生效:', { off: off.status, on: on.status, staticRemoved: !('forbiddenEnabledStatic' in GomokuRules) });
  if (off.status !== GameStatus.BLACK_WIN || on.status !== GameStatus.WHITE_WIN || ('forbiddenEnabledStatic' in GomokuRules)) {
    process.exitCode = 1;
  }
}
