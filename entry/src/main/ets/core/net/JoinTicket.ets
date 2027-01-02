// [API 23+] 局域网扫码组队邀请码：编解码与对局配置转换（纯逻辑，仅依赖 core，可被 Node 单测直接加载）
// 位置：entry/src/main/ets/core/net/JoinTicket.ets
// 载荷格式：WYF1| + 紧凑 JSON { h: host, p: port, g: gameType, b: boardSize, n: hostName }
// 设计：encode/parse 自洽；parse 对任何非法输入（空串/错前缀/截断/缺字段/类型不符/越界）均返回 null，绝不抛出。

import { createDefaultConfig, GameType } from '../model/GameTypes';
import type { GameConfig, ValidationResult } from '../model/GameTypes';
import { RuleRegistry } from '../rules/RuleRegistry';
import type { GameRules } from '../rules/IGameRules';
import type { BaseGameState } from '../model/GameState';

/** 邀请码前缀（版本化：后续载荷结构变更时升级为 WYF2|） */
export const JOIN_TICKET_PREFIX: string = 'WYF1|';
/** 二维码内容长度上限（ScanKit 二维码最多 512 字符） */
export const JOIN_TICKET_MAX_LENGTH: number = 512;
/** 主机昵称最大长度（超长截断） */
export const JOIN_TICKET_HOST_NAME_MAX: number = 24;
/** 棋盘尺寸合法区间（各棋种细则再由 validateConfig 收口） */
const BOARD_SIZE_MIN: number = 1;
const BOARD_SIZE_MAX: number = 19;

/** 紧凑线格式：字段名单字母以压缩二维码内容 */
interface JoinTicketWire {
  h: string;
  p: number;
  g: string;
  b: number;
  n: string;
}

/** 编解码往返的邀请码结构 */
export interface JoinTicket {
  host: string;
  port: number;
  gameType: GameType;
  boardSize: number;
  hostName: string;
}

/** 编码：前缀 + 紧凑 JSON（字段顺序固定，便于长度可预期） */
export function encodeJoinTicket(t: JoinTicket): string {
  const wire: JoinTicketWire = {
    h: t.host,
    p: t.port,
    g: t.gameType,
    b: t.boardSize,
    n: t.hostName
  };
  return JOIN_TICKET_PREFIX + JSON.stringify(wire);
}

/** 解析：显式类型断言 + 逐字段校验，任何异常返回 null */
export function parseJoinTicket(raw: string): JoinTicket | null {
  if (typeof raw !== 'string') {
    return null;
  }
  const text: string = raw.trim();
  if (text.length === 0 || text.length > JOIN_TICKET_MAX_LENGTH
    || !text.startsWith(JOIN_TICKET_PREFIX)) {
    return null;
  }
  const body: string = text.slice(JOIN_TICKET_PREFIX.length);
  if (body.length === 0) {
    return null;
  }
  let wire: JoinTicketWire | null = null;
  try {
    const parsed: JoinTicketWire = JSON.parse(body) as JoinTicketWire;
    if (parsed === null || parsed === undefined || typeof parsed !== 'object') {
      return null;
    }
    wire = parsed;
  } catch (e) {
    return null;
  }
  if (wire === null) {
    return null;
  }
  // 逐字段校验：不信任 JSON.parse 结果
  if (typeof wire.h !== 'string' || !isValidJoinTicketHost(wire.h)) {
    return null;
  }
  if (typeof wire.p !== 'number' || !Number.isInteger(wire.p)
    || wire.p < 1 || wire.p > 65535) {
    return null;
  }
  if (typeof wire.g !== 'string') {
    return null;
  }
  const gameType: GameType | null = toJoinTicketGameType(wire.g);
  if (gameType === null) {
    return null;
  }
  if (typeof wire.b !== 'number' || !Number.isInteger(wire.b)
    || wire.b < BOARD_SIZE_MIN || wire.b > BOARD_SIZE_MAX) {
    return null;
  }
  if (typeof wire.n !== 'string') {
    return null;
  }
  let hostName: string = wire.n.trim();
  if (hostName.length > JOIN_TICKET_HOST_NAME_MAX) {
    hostName = hostName.slice(0, JOIN_TICKET_HOST_NAME_MAX);
  }
  const ticket: JoinTicket = {
    host: wire.h.trim(),
    port: wire.p,
    gameType: gameType,
    boardSize: wire.b,
    hostName: hostName
  };
  return ticket;
}

/** 字符串 -> 合法棋种枚举（非法值返回 null） */
export function toJoinTicketGameType(value: string): GameType | null {
  if (value === GameType.GOMOKU) {
    return GameType.GOMOKU;
  }
  if (value === GameType.XIANGQI) {
    return GameType.XIANGQI;
  }
  if (value === GameType.CHESS) {
    return GameType.CHESS;
  }
  if (value === GameType.GO) {
    return GameType.GO;
  }
  if (value === GameType.CHINESE_CHECKERS) {
    return GameType.CHINESE_CHECKERS;
  }
  return null;
}

/** 主机地址校验：合法 IPv4 点分十进制，或带点的合法主机名（≤45 字符，仅字母数字点横线） */
export function isValidJoinTicketHost(host: string): boolean {
  if (typeof host !== 'string') {
    return false;
  }
  const h: string = host.trim();
  if (h.length === 0 || h.length > 45) {
    return false;
  }
  if (isIpv4(h)) {
    return true;
  }
  return isHostname(h);
}

/** IPv4：4 段十进制 0~255（拒绝 999.x、前导零与非数字段） */
function isIpv4(host: string): boolean {
  const parts: string[] = host.split('.');
  if (parts.length !== 4) {
    return false;
  }
  for (let i: number = 0; i < parts.length; i++) {
    const part: string = parts[i];
    if (part.length === 0 || part.length > 3) {
      return false;
    }
    if (part.length > 1 && part.charAt(0) === '0') {
      return false;
    }
    for (let j: number = 0; j < part.length; j++) {
      const c: string = part.charAt(j);
      if (c < '0' || c > '9') {
        return false;
      }
    }
    const n: number = Number(part);
    if (!Number.isInteger(n) || n < 0 || n > 255) {
      return false;
    }
  }
  return true;
}

/** 主机名：至少两段标签，每段 1~63 字符且不以横线开头结尾，纯数字点分（形如 999.1.1.1）不放行 */
function isHostname(host: string): boolean {
  if (host.indexOf('.') < 0) {
    return false;
  }
  if (host.startsWith('.') || host.endsWith('.') || host.indexOf('..') >= 0) {
    return false;
  }
  const labels: string[] = host.split('.');
  if (labels.length < 2) {
    return false;
  }
  let allNumeric: boolean = true;
  for (let i: number = 0; i < labels.length; i++) {
    const lb: string = labels[i];
    if (lb.length === 0 || lb.length > 63) {
      return false;
    }
    if (lb.startsWith('-') || lb.endsWith('-')) {
      return false;
    }
    for (let j: number = 0; j < lb.length; j++) {
      const c: string = lb.charAt(j);
      const isDigit: boolean = c >= '0' && c <= '9';
      const isLower: boolean = c >= 'a' && c <= 'z';
      const isUpper: boolean = c >= 'A' && c <= 'Z';
      if (!(isDigit || isLower || isUpper || c === '-')) {
        return false;
      }
      if (!isDigit) {
        allNumeric = false;
      }
    }
  }
  return !allNumeric;
}

/** 邀请码 -> 对局配置：以棋种默认配置为底覆盖 boardSize，非法/校验不通过回退默认棋盘；非法棋种返回 null */
export function joinTicketToConfig(t: JoinTicket): GameConfig | null {
  if (t === null || t === undefined) {
    return null;
  }
  if (typeof t.gameType !== 'string') {
    return null;
  }
  const gameType: GameType | null = toJoinTicketGameType(t.gameType);
  if (gameType === null) {
    return null;
  }
  const base: GameConfig = createDefaultConfig(gameType);
  const size: number = t.boardSize;
  if (typeof size === 'number' && Number.isInteger(size)
    && size >= BOARD_SIZE_MIN && size <= BOARD_SIZE_MAX) {
    base.boardSize = size;
  }
  const config: GameConfig = {
    gameType: gameType,
    firstPlayer: base.firstPlayer,
    boardSize: base.boardSize,
    komi: base.komi,
    forbiddenEnabled: base.forbiddenEnabled,
    repetitionRule: base.repetitionRule,
    playerCount: base.playerCount
  };
  if (!isConfigValid(config, gameType)) {
    // 例：围棋 15 路、五子棋 5 路 —— 规则校验不通过时回退该棋种默认棋盘
    return createDefaultConfig(gameType);
  }
  return config;
}

/** 用规则引擎的 validateConfig 收口（棋种差异规则：围棋 9/13/19、五子棋 9~19、人数等） */
function isConfigValid(config: GameConfig, gameType: GameType): boolean {
  try {
    RuleRegistry.init();
    if (!RuleRegistry.has(gameType)) {
      return false;
    }
    const rules: GameRules<BaseGameState> = RuleRegistry.get(gameType);
    const check: ValidationResult = rules.validateConfig(config);
    return check.valid;
  } catch (e) {
    return false;
  }
}
