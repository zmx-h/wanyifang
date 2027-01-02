// 扫码组队回归测试：JoinTicket 纯逻辑编解码/校验/配置转换 + 权限与页面接入静态校验
// 运行：node --no-warnings --import ./.workbuddy/tests/ets-loader.mjs ./.workbuddy/tests/scan-join-regression.mjs
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { createDefaultConfig, GameType } from '../../entry/src/main/ets/core/model/GameTypes.ets';
import { RuleRegistry } from '../../entry/src/main/ets/core/rules/RuleRegistry.ets';
import {
  JOIN_TICKET_PREFIX, JOIN_TICKET_MAX_LENGTH,
  encodeJoinTicket, parseJoinTicket, joinTicketToConfig, isValidJoinTicketHost
} from '../../entry/src/main/ets/core/net/JoinTicket.ets';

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

const ALL_GAMES = [
  GameType.GOMOKU, GameType.XIANGQI, GameType.CHESS, GameType.GO, GameType.CHINESE_CHECKERS
];
const validTicket = (over = {}) => ({
  host: '192.168.1.5', port: 45679, gameType: GameType.GOMOKU, boardSize: 15, hostName: '主机甲', ...over
});
/** 构造合法线格式载荷但替换某字段（绕过 encode，模拟被篡改的二维码内容） */
const rawWith = (fields) => {
  const base = { h: '192.168.1.5', p: 45679, g: 'gomoku', b: 15, n: '主机甲' };
  return `${JOIN_TICKET_PREFIX}${JSON.stringify({ ...base, ...fields })}`;
};

// ============================================================
// 1. encode / parse 往返
// ============================================================
group('邀请码往返');
test('五种棋种 × 不同棋盘尺寸 encode -> parse 无损往返', () => {
  const cases = [
    { gameType: GameType.GOMOKU, boardSize: 15 },
    { gameType: GameType.GOMOKU, boardSize: 9 },
    { gameType: GameType.XIANGQI, boardSize: 10 },
    { gameType: GameType.CHESS, boardSize: 8 },
    { gameType: GameType.GO, boardSize: 19 },
    { gameType: GameType.GO, boardSize: 9 },
    { gameType: GameType.CHINESE_CHECKERS, boardSize: 15 }
  ];
  for (const c of cases) {
    const t = validTicket(c);
    const raw = encodeJoinTicket(t);
    assert(raw.startsWith(JOIN_TICKET_PREFIX), '前缀');
    assert(raw.length < 160, `载荷应远小于 512 字符，实际 ${raw.length}`);
    assert(raw.length <= JOIN_TICKET_MAX_LENGTH, '不超上限');
    const parsed = parseJoinTicket(raw);
    assert(parsed !== null, `${c.gameType} 解析失败`);
    eq(parsed.host, t.host, 'host');
    eq(parsed.port, t.port, 'port');
    eq(parsed.gameType, t.gameType, 'gameType');
    eq(parsed.boardSize, t.boardSize, 'boardSize');
    eq(parsed.hostName, t.hostName, 'hostName');
  }
});

test('parse 容忍前后空白；超长昵称截断到 24 字符', () => {
  const raw = `  \n${rawWith({ n: '这是一个非常非常非常非常非常非常长的玩家昵称超过二十四字符' })}\t `;
  const parsed = parseJoinTicket(raw);
  assert(parsed !== null, '带空白可解析');
  eq(parsed.hostName.length, 24, '昵称截断为 24');
  eq(parsed.port, 45679);
});

test('IPv4 与合法主机名均可作为 host', () => {
  assert(isValidJoinTicketHost('192.168.1.5'), 'IPv4');
  assert(isValidJoinTicketHost('10.0.0.1'), 'IPv4 内网');
  assert(isValidJoinTicketHost('my-host.local'), '主机名');
  assert(!isValidJoinTicketHost('abc'), '单标签主机名拒绝');
  assert(!isValidJoinTicketHost('999.1.1.1'), '非法 IPv4 拒绝');
  assert(!isValidJoinTicketHost('192.168.01.5'), '前导零拒绝');
  assert(!isValidJoinTicketHost('.192.168.1.5'), '点开头拒绝');
  assert(!isValidJoinTicketHost('a'.repeat(42) + '.local'), '超长拒绝');
  const parsed = parseJoinTicket(rawWith({ h: 'my-host.local' }));
  assert(parsed !== null && parsed.host === 'my-host.local', '主机名可解析');
});

// ============================================================
// 2. 非法输入全部返回 null 且不抛
// ============================================================
group('非法输入防御');
test('非字符串/空串/错前缀/截断/空载荷全部返回 null 且不抛', () => {
  const badList = [
    null, undefined, 123, {},
    '', '   ',
    'WYF1|', 'WYF2|' + JSON.stringify({ h: '192.168.1.5', p: 45679, g: 'gomoku', b: 15, n: 'x' }),
    '192.168.1.5:45679',
    'WYF1|{bad', 'WYF1|{"h":"192.168.1.5"', 'WYF1|{}',
    'WYF1|null', 'WYF1|123', 'WYF1|[]', 'WYF1|"str"',
    'WYF1|' + 'x'.repeat(JOIN_TICKET_MAX_LENGTH + 10)
  ];
  for (const raw of badList) {
    let parsed = 'THREW';
    try {
      parsed = parseJoinTicket(raw);
    } catch (e) {
      throw new Error(`parseJoinTicket 不应抛异常: ${String(raw).slice(0, 20)}`);
    }
    eq(parsed, null, `非法原始载荷应返回 null: ${String(raw).slice(0, 24)}`);
  }
});

test('缺少任一字段返回 null', () => {
  for (const key of ['h', 'p', 'g', 'b', 'n']) {
    const base = { h: '192.168.1.5', p: 45679, g: 'gomoku', b: 15, n: '主机甲' };
    delete base[key];
    eq(parseJoinTicket(`${JOIN_TICKET_PREFIX}${JSON.stringify(base)}`), null, `缺少 ${key}`);
  }
});

test('host 非法：非 IPv4、越界段、超长、非字符串', () => {
  const badHosts = ['abc', '999.1.1.1', '256.0.0.1', '192.168.1', '192.168.1.5.6',
    'a'.repeat(60) + '.local', 'host name.local', '', '  ', 123, null];
  for (const h of badHosts) {
    eq(parseJoinTicket(rawWith({ h })), null, `host=${String(h).slice(0, 20)}`);
  }
});

test('port 非法：0 / 65536 / 负数 / 小数 / 字符串', () => {
  for (const p of [0, 65536, -1, 45679.5, '45679', null, true, NaN]) {
    eq(parseJoinTicket(rawWith({ p })), null, `port=${String(p)}`);
  }
});

test('gameType 非法字符串 / 非字符串返回 null', () => {
  for (const g of ['shogi', 'GOMOKU', '', 1, null]) {
    eq(parseJoinTicket(rawWith({ g })), null, `gameType=${String(g)}`);
  }
});

test('boardSize 非法：0 / 25 / 字符串 / 小数', () => {
  for (const b of [0, 25, -3, '15', 15.5, null]) {
    eq(parseJoinTicket(rawWith({ b })), null, `boardSize=${String(b)}`);
  }
});

test('hostName 非字符串返回 null', () => {
  for (const n of [123, null, true, [], {}]) {
    eq(parseJoinTicket(rawWith({ n })), null, `hostName=${String(n)}`);
  }
});

// ============================================================
// 3. joinTicketToConfig
// ============================================================
group('配置转换');
test('五种棋种默认配置转换后均通过规则 validateConfig', () => {
  RuleRegistry.init();
  for (const t of ALL_GAMES) {
    const def = createDefaultConfig(t);
    const ticket = validTicket({ gameType: t, boardSize: def.boardSize });
    const cfg = joinTicketToConfig(ticket);
    assert(cfg !== null, `${t} 配置为空`);
    eq(cfg.gameType, t, 'gameType');
    eq(cfg.boardSize, def.boardSize, '默认棋盘保留');
    eq(cfg.playerCount, 2, '两人局');
    const check = RuleRegistry.get(t).validateConfig(cfg);
    assert(check.valid, `${t} validateConfig 未通过: ${check.message}`);
  }
});

test('合法自定义 boardSize 生效（五子棋 13 路、围棋 9 路）', () => {
  const g = joinTicketToConfig(validTicket({ gameType: GameType.GOMOKU, boardSize: 13 }));
  assert(g !== null);
  eq(g.boardSize, 13);
  const go = joinTicketToConfig(validTicket({ gameType: GameType.GO, boardSize: 9 }));
  assert(go !== null);
  eq(go.boardSize, 9);
});

test('非法/校验不通过的 boardSize 回退该棋种默认棋盘', () => {
  // 围棋仅支持 9/13/19：15 路校验失败 -> 回退 19
  const go = joinTicketToConfig(validTicket({ gameType: GameType.GO, boardSize: 15 }));
  assert(go !== null);
  eq(go.boardSize, 19, '围棋回退 19 路');
  // 五子棋 9~19：5 路校验失败 -> 回退 15
  const gomoku = joinTicketToConfig(validTicket({ gameType: GameType.GOMOKU, boardSize: 5 }));
  assert(gomoku !== null);
  eq(gomoku.boardSize, 15, '五子棋回退 15 路');
  // 越界/非数字：不覆盖默认尺寸
  const zero = joinTicketToConfig(validTicket({ gameType: GameType.GOMOKU, boardSize: 0 }));
  assert(zero !== null);
  eq(zero.boardSize, 15, 'boardSize=0 回退默认');
  const str = joinTicketToConfig(validTicket({ gameType: GameType.GOMOKU, boardSize: '13' }));
  assert(str !== null);
  eq(str.boardSize, 15, '字符串 boardSize 回退默认');
});

test('非法 gameType / null 票据返回 null', () => {
  eq(joinTicketToConfig(validTicket({ gameType: 'shogi' })), null);
  eq(joinTicketToConfig(validTicket({ gameType: '' })), null);
  eq(joinTicketToConfig(validTicket({ gameType: null })), null);
  eq(joinTicketToConfig(null), null);
  eq(joinTicketToConfig(undefined), null);
});

// ============================================================
// 4. 静态校验：权限声明 / 服务封装 / 页面接入
// ============================================================
group('静态校验');
test('module.json5 声明 CAMERA（user_grant）且 reason 指向 $string:camera_reason', () => {
  const mod = src('entry/src/main/module.json5');
  assert(mod.includes('"ohos.permission.CAMERA"'), '缺少 CAMERA 声明');
  assert(mod.includes('"$string:camera_reason"'), 'reason 未指向 camera_reason');
  const idx = mod.indexOf('"ohos.permission.CAMERA"');
  const block = mod.slice(idx, idx + 260);
  assert(block.includes('"usedScene"'), '缺少 usedScene');
  assert(block.includes('"EntryAbility"'), 'usedScene 未含 EntryAbility');
  assert(block.includes('"inuse"'), 'usedScene when 应为 inuse');
  assert(mod.includes('ohos.permission.INTERNET') && mod.includes('ohos.permission.GET_NETWORK_INFO'), '既有权限保留');
});

test('string.json 存在 camera_reason 中文说明', () => {
  const json = JSON.parse(src('entry/src/main/resources/base/element/string.json'));
  const item = (json.string || []).find((s) => s.name === 'camera_reason');
  assert(item !== undefined, '缺少 camera_reason');
  assert(typeof item.value === 'string' && item.value.length > 0, 'camera_reason 为空');
  assert(item.value.includes('二维码') && item.value.includes('扫描'), '说明文案应提及扫描与二维码');
});

test('QrCodeService 封装 ScanKit：startScanForResult / createBarcode 均在 try/catch 内', () => {
  const text = src('entry/src/main/ets/data/QrCodeService.ets');
  assert(text.includes("from '@kit.ScanKit'"), '引入 @kit.ScanKit');
  assert(text.includes('scanCore.ScanType.QR_CODE'), '使用 QR_CODE 枚举');
  assert(text.includes('startScanForResult('), '调用 startScanForResult');
  assert(text.includes('createBarcode('), '调用 createBarcode');
  assert(text.includes('requestPermissionsFromUser('), '申请相机权限');
  assert(text.includes("'ohos.permission.CAMERA'"), '权限名为 CAMERA');
  for (const call of ['startScanForResult(', 'createBarcode(', 'requestPermissionsFromUser(']) {
    const at = text.indexOf(call);
    assert(at > 0, `缺少 ${call}`);
    const tryAt = text.lastIndexOf('try {', at);
    const catchAt = text.indexOf('catch', at);
    assert(tryAt >= 0 && catchAt > at, `${call} 未包裹在 try/catch 中`);
  }
  // 返回类型为 null 降级而非抛异常
  assert(text.includes('Promise<string | null>') && text.includes('Promise<image.PixelMap | null>'), '返回可空类型');
  assert(text.includes('Promise<boolean>'), '权限返回 boolean');
});

test('JoinTicket 纯逻辑：不引 @kit，仅依赖 core', () => {
  const text = src('entry/src/main/ets/core/net/JoinTicket.ets');
  assert(!text.includes('@kit'), '不得引入 @kit');
  assert(!text.includes("from '@ohos"), '不得引入 @ohos');
  assert(text.includes("from '../model/GameTypes'"), '依赖 core 模型');
  assert(text.includes('export const JOIN_TICKET_PREFIX'), '导出前缀常量');
  assert(text.includes('export function encodeJoinTicket') && text.includes('export function parseJoinTicket')
    && text.includes('export function joinTicketToConfig'), '导出核心 API');
});

test('LanPage 接入扫码加入：权限 -> 扫码 -> parseJoinTicket -> joinTicketToConfig -> joinRemote', () => {
  const text = src('entry/src/main/ets/view/pages/LanPage.ets');
  const start = text.indexOf('private async doScanJoin');
  assert(start > 0, '存在 doScanJoin');
  const fnBody = text.slice(start);
  const steps = [
    'QrCodeService.requestCameraPermission(',
    'QrCodeService.scanQrCode(',
    'parseJoinTicket(',
    'joinTicketToConfig(',
    'vm.joinRemote('
  ];
  let prev = -1;
  for (const s of steps) {
    const at = fnBody.indexOf(s);
    assert(at > prev, `步骤顺序缺失或错位: ${s}`);
    prev = at;
  }
  assert(text.includes('this.stopScan()'), '扫码前停止雷达/UDP 扫描');
  assert(text.includes('this.startScan()'), '失败回到本页恢复扫描');
  assert(text.includes('SessionCarrier.set(vm)') && text.includes("pushPathByName('GamePage', vm)"), '进房跳转与 doJoin 一致');
  assert(text.includes('需要相机权限才能扫码加入'), '权限拒绝提示');
  assert(text.includes('二维码无效'), '无效码提示');
  assert(text.includes('this.scanning'), '防重复点击守卫');
  assert(text.includes('private disposed'), '页面销毁后不重启扫描');
});

test('GamePage 主机侧邀请二维码：encodeJoinTicket + generateQrPixelMap + release', () => {
  const text = src('entry/src/main/ets/view/pages/GamePage.ets');
  assert(text.includes('encodeJoinTicket('), '使用 encodeJoinTicket');
  assert(text.includes('QrCodeService.generateQrPixelMap('), '调用 generateQrPixelMap');
  assert(text.includes("this.vm.remoteRole === 'host'"), '仅主机显示邀请入口');
  assert(text.includes('GameSessionVM.getLocalIp()'), '动态获取本机 IP');
  assert(text.includes('GameSessionVM.LAN_PORT'), '端口取集中常量');
  assert(!text.includes('45679'), '不硬编码主机端口');
  assert(text.includes('.release()'), 'PixelMap 关闭/销毁时 release');
  assert(text.includes('@Watch(\'onInviteDialogChange\')'), '关闭弹窗释放二维码');
  assert(text.includes('扫码加入房间') && text.includes('扫码加入'), '弹窗标题与引导文案');
  assert(text.includes('二维码生成失败'), '生成失败降级文案');
  assert(text.includes('this.inviteToken'), '异步令牌防串台');
  assert(text.includes("import { image } from '@kit.ImageKit'"), 'PixelMap 类型来源');
});

const passed = results.filter(r => r.ok).length;
console.log(`\nSCAN JOIN REGRESSION SUMMARY: total=${results.length} pass=${passed} fail=${results.length - passed}`);
if (results.length - passed > 0) {
  process.exitCode = 1;
}
