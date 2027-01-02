// 修复批次 2 UX 回归：动效触发时序 R1/R2/R3 + 终局结算弹窗 + 终局音效震动 + 战绩/复盘引导
// 运行：node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/ux-regression.mjs
import { readFileSync, existsSync, statSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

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
function assert(cond, msg = 'assertion failed') { if (!cond) throw new Error(msg); }
function eq(a, b, msg = '') { if (a !== b) throw new Error(`${msg} expected=${JSON.stringify(b)} actual=${JSON.stringify(a)}`); }

const vm = src('entry/src/main/ets/viewmodel/GameSessionVM.ets');
const board = src('entry/src/main/ets/view/board/BoardView.ets');
const page = src('entry/src/main/ets/view/pages/GamePage.ets');
const fb = src('entry/src/main/ets/data/FeedbackService.ets');

const commitBody = vm.slice(vm.indexOf('private commitMove('), vm.indexOf('private refreshStatusText('));
const remoteBody = vm.slice(vm.indexOf('private syncRemoteState('), vm.indexOf('private submitRemoteMove('));
const syncBody = board.slice(board.indexOf('private syncEffect('), board.indexOf('// ---- 绘制 ----'));

// ============================================================
// 1. 动效时序 R1 / R2 / R3
// ============================================================
group('动效时序');
test('commitMove：moves/recorder.append 与 stateStack 均在 this.state = after 之前', () => {
  assert(commitBody.indexOf('this.stateStack.push(before)') > 0, 'stateStack.push 存在');
  assert(commitBody.indexOf('this.recorder.append(') > 0, 'recorder.append 存在');
  assert(commitBody.indexOf('this.stateStack.push(before)') < commitBody.indexOf('this.state = after'),
    'stateStack 先于 state');
  assert(commitBody.indexOf('this.recorder.append(') < commitBody.indexOf('this.state = after'),
    'moves 追加先于 state');
  assert(commitBody.indexOf('this.resultText = result.detail') > commitBody.indexOf('this.state = after'),
    'resultText 不在 state 赋值前触发 @Watch');
  assert(commitBody.includes('this.notifyAutosave()') && commitBody.includes('this.scheduleAiMoveIfNeeded()'),
    '自动保存与 AI 调度保留');
});
test('syncRemoteState：lastMoveNode 与走法前局面先于 this.state = state', () => {
  assert(remoteBody.indexOf('this.lastMoveNode = lastTo') > 0
    && remoteBody.indexOf('this.lastMoveNode = lastTo') < remoteBody.indexOf('this.state = state'),
    'lastMoveNode 先于 state');
  assert(remoteBody.includes('this.stateStack = [prev]'), '联机维护走法前局面栈');
  assert(vm.includes('if (this.state !== null && this.state.status === GameStatus.PLAYING) {\n            this.state.status = r.status;'),
    'onGameOver 补齐 state.status 触发终局跃迁');
});
test('BoardView.syncEffect：优先 stateStack 栈顶作为 prevBoard/prevStatus/prevWinner', () => {
  assert(syncBody.includes('this.vm.stateStack.length') && syncBody.includes('stackTop'), '读取 stateStack 栈顶');
  assert(syncBody.includes('prevBoard = stackTop.board'), 'prevBoard 来自栈顶');
  assert(syncBody.includes('prevStatus = stackTop.status') && syncBody.includes('prevWinner = winnerOfStatus(stackTop.status)'),
    'prevStatus/prevWinner 来自栈顶');
  assert(syncBody.includes('this.snapshotLive(liveState, curLen, key, winner)'), '栈不可用时回退内部快照');
  assert(syncBody.includes('this.boardsDiffer(prevBoard, liveState.board)'), '联机分支使用栈顶快照');
});
test('BoardView：effectRelevant 含 place，落子涟漪 360ms + 光晕 + 帧循环续跑条件', () => {
  const effBody = board.slice(board.indexOf('private effectRelevant('), board.indexOf('private checkersFlightMs('));
  assert(effBody.includes("eff.kind === 'place'"), 'place 纳入轻量特效');
  assert(effBody.includes("if (eff.kind === 'place') {\n      return ANIM_PLACE_MS;"), 'place 动画时长');
  assert(board.includes('ANIM_PLACE_MS: number = 360'), '落子动画 360ms');
  assert(board.includes('drawPlaceRipple') && board.includes('rippleRgb') && board.includes('createRadialGradient'),
    '主题/执子方双层涟漪 + 落点光晕');
  assert(board.includes('const fxRunning: boolean = this.activeEffect !== null;')
    && board.includes('if (animating || fxRunning || pulsing)'), '帧循环续跑含 effect 与落子动画');
  assert(!/setTimeout\([^)]*anim/i.test(board.slice(board.indexOf('private startPlaceAnim('), board.indexOf('private drawPendingMarker('))),
    '落子动效未引入新定时器');
});

// ============================================================
// 2. 终局结算弹窗（P0）
// ============================================================
group('终局结算弹窗');
test('GamePage 含 showResultDialog 与一次性终局状态跃迁守卫 lastStatus', () => {
  assert(page.includes('@State showResultDialog: boolean = false;'), 'GamePage 外层持有弹窗状态');
  assert(page.includes('@Link showResultDialog: boolean;'), 'GameContent 通过 @Link 共享');
  assert(page.includes('private lastStatus: GameStatus | null = null;'), '缓存上一状态');
  assert(page.includes("@ObjectLink @Watch('onVmChanged') vm: GameSessionVM;"), '@Watch 监听 VM 变更');
  assert(page.includes('this.syncResultDialog();'), 'aboutToAppear 初始化 + 变更时校验');
  assert(page.includes('if (this.lastStatus === null) {\n      this.lastStatus = cur;\n      return;'),
    '首次挂载（含历史终局棋谱）只初始化不弹窗');
  assert(page.includes('if (prev !== GameStatus.PLAYING || cur === GameStatus.PLAYING) {\n      return;'),
    '仅 PLAYING → 非 PLAYING 触发且只弹一次');
  assert(page.includes('this.showResultDialog = true;'), '设置弹窗可见');
});
test('弹窗内容：标题/原因/统计/战绩提示与三按钮条件', () => {
  assert(page.includes('ResultDialog()'), 'ResultDialog @Builder');
  assert(page.includes("this.ResultDialog()") && page.includes('hitTestBehavior(HitTestMode.None)'),
    '沿用玻璃卡片遮罩与零节点不拦截触摸');
  assert(page.includes('TransitionEffect.OPACITY.animation') && page.includes('TransitionEffect.scale'),
    '沿用既有过渡风格');
  assert(page.includes('gameVisual(this.vm.gameType).shortLabel') && page.includes('this.resultBadgeFill()'),
    '顶部棋种/结果徽标');
  assert(page.includes('this.resultTitle()') && page.includes('红方胜') && page.includes('黑方胜')
    && page.includes('白方胜') && page.includes('和棋'), '按 GameStatus 输出标题');
  assert(page.includes('this.resultReasonText()') && page.includes('this.vm.resultText'), '原因与 detail');
  assert(page.includes('this.vm.moves.length') && page.includes('this.resultElapsedText()')
    && page.includes('this.resultModeText()'), '手数/总耗时/模式统计');
  assert(page.includes('本地双人') && page.includes('人机 · ') && page.includes('局域网联机'), '模式文案');
  assert(page.includes('本局已自动计入本机战绩'), '战绩入库引导');
  const dlg = page.slice(page.indexOf('@Builder\n  ResultDialog()'), page.indexOf('// ---- 邀请二维码（主机侧） ----'));
  assert(dlg.includes("Button('再来一局')") && dlg.includes('if (!this.vm.isRemote())'), '再来一局仅本地/人机显示');
  assert(dlg.includes('ArchiveService.getInstance().clearCurrentGame();') && dlg.includes('this.vm.restartGame();'),
    '再来一局先清断点再重启并保留 AI 设置');
  assert(dlg.includes("Button('复盘')") && dlg.includes('if (this.canReplay())'), '复盘按 canReplay 条件显示');
  assert(dlg.includes('this.stopAutoPlay();') && dlg.includes('this.vm.enterReplay();'), '复盘先停自动播放再进复盘');
  assert(dlg.includes("Button('返回主页')") && dlg.includes('this.goHome();'), '返回主页按钮');
  assert(dlg.includes('.height(46)') && dlg.includes('.height(42)'), '热区 >=40vp');
});
test('返回键拦截顺序与终局返回主页不弹退出确认', () => {
  const back = page.slice(page.indexOf('.onBackPressed('), page.indexOf('.hideTitleBar(true)'));
  assert(back.indexOf('if (this.showResultDialog)') < back.indexOf('if (vm.isFullscreen)'),
    '优先关闭结算弹窗');
  assert(back.indexOf('if (this.showResultDialog)') < back.indexOf('if (this.showExitDialog)'),
    '结算弹窗优先于退出确认');
  assert(page.includes('if (this.vm.state !== null && this.vm.state.status === GameStatus.PLAYING\n      && this.vm.moves.length > 0)'),
    'goHome 仅进行中弹退出确认');
});
test('现有终局路径保留（commitMove/resign/confirmScoring/onGameOver 与状态栏）', () => {
  assert(vm.includes('this.resultText = result.detail;') && vm.includes('this.refreshStatusText();'), 'commitMove 终局文案');
  assert(vm.includes('public resign(side: number): void') && vm.includes('this.notifyAutosave();'), '认输链路');
  assert(vm.includes('public confirmScoring(): void') && vm.includes('this.commitMove(pass);'), '围棋数子确认终局链路');
  assert(page.includes('this.statusLine()') && page.includes('$r(\'app.color.danger\')'), '状态栏终局文案保留');
});

// ============================================================
// 3. 终局音效与震动（P1）
// ============================================================
group('终局音效与震动');
test('FeedbackService.feedbackResult 覆盖 win/lose/draw 并复用 vibrator + SoundPool', () => {
  assert(fb.includes('public feedbackResult(context: common.Context, outcome: \'win\' | \'lose\' | \'draw\'): void'),
    'feedbackResult 签名');
  assert(fb.includes("const SOUND_RESULT_WIN: string = 'feedback/result_win.wav';")
    && fb.includes("const SOUND_RESULT_LOSE: string = 'feedback/result_lose.wav';")
    && fb.includes("const SOUND_RESULT_DRAW: string = 'feedback/result_draw.wav';"), '三条 rawfile 路径');
  assert(fb.includes('this.hapticSuccess();') && fb.includes('this.hapticError();') && fb.includes('this.hapticLight();'),
    '胜/负/和三种震动');
  assert(fb.includes('this.play(context, SOUND_RESULT_WIN);') && fb.includes('this.play(context, SOUND_RESULT_LOSE);')
    && fb.includes('this.play(context, SOUND_RESULT_DRAW);'), '三种短音效');
  assert(fb.includes('vibrator.startVibration(') && fb.includes('media.createSoundPool(')
    && fb.includes('getRawFdSync(path)') && fb.includes('pool.play(soundId, params)'), '复用既有 vibrator + SoundPool');
  assert(fb.includes('vibrationEnabled') && fb.includes('soundEnabled') && !fb.includes('setVolume'),
    '遵循开关与系统静音，不强行设音量');
  assert(fb.includes('warnOnce(') && fb.includes('catch (e)') && fb.includes('public release(): void')
    && fb.includes('this.loadedIds.clear();'), 'try/catch 降级 + release 覆盖新音效池');
});
test('GamePage 在终局跃迁守卫内调用一次 feedbackResult', () => {
  const guard = page.slice(page.indexOf('private syncResultDialog(): void'), page.indexOf('private winnerSideOf('));
  assert(guard.includes('FeedbackService.getInstance().feedbackResult(ctx, this.resultOutcome(cur));'),
    '与弹窗同一守卫，只触发一次');
  assert(page.includes('this.getUIContext().getHostContext()'), '获取 context');
  assert(page.includes("private resultOutcome(status: GameStatus): 'win' | 'lose' | 'draw'"), '胜负和口径');
  assert(page.includes('this.vm.isAi()') && page.includes('this.vm.humanSide()')
    && page.includes('this.vm.remoteRole === \'host\' ? 0 : 1'), '人机/联机本机视角');
});
test('三个 result WAV 文件存在、RIFF/WAVE 头、16-bit PCM / 44100Hz / 单声道 / <25KB', () => {
  const dir = 'entry/src/main/resources/rawfile/feedback';
  for (const name of ['result_win.wav', 'result_lose.wav', 'result_draw.wav']) {
    const p = path.join(ROOT, dir, name);
    assert(existsSync(p), `缺少 ${name}`);
    const size = statSync(p).size;
    assert(size > 44 && size < 25 * 1024, `${name} 大小 ${size} 应在 (44, 25KB)`);
    const buf = readFileSync(p);
    eq(buf.toString('ascii', 0, 4), 'RIFF', `${name} RIFF 头`);
    eq(buf.toString('ascii', 8, 12), 'WAVE', `${name} WAVE 头`);
    eq(buf.toString('ascii', 12, 16), 'fmt ', `${name} fmt 块`);
    eq(buf.readUInt16LE(20), 1, `${name} PCM`);
    eq(buf.readUInt16LE(22), 1, `${name} 单声道`);
    eq(buf.readUInt32LE(24), 44100, `${name} 采样率`);
    eq(buf.readUInt16LE(34), 16, `${name} 16-bit`);
    eq(buf.toString('ascii', 36, 40), 'data', `${name} data 块`);
  }
});

const passed = results.filter(r => r.ok).length;
console.log(`\nUX REGRESSION SUMMARY: total=${results.length} pass=${passed} fail=${results.length - passed}`);
if (results.length - passed > 0) process.exitCode = 1;
