// 万弈坊 · 设计令牌（Design Tokens）
// 位置：entry/src/main/ets/view/theme/DesignTokens.ets
// 统一管理圆角 / 间距 / 动效时长常量，以及棋种视觉、状态胶囊、执子方色点等纯函数映射。
// 说明：颜色型令牌统一走 resources/base|dark/element/color.json 的成对键，
// 本文件只保留「按棋种 / 状态动态取值」的纯函数与布局度量常量。

import { GameStatus, GameType } from '../../core/model/GameTypes';

// ---- 圆角 ----
export const RADIUS_CARD: number = 18;
export const RADIUS_CARD_LG: number = 22;
export const RADIUS_DIALOG: number = 26;
export const RADIUS_INPUT: number = 14;
export const RADIUS_CHIP: number = 12;
export const RADIUS_SMALL: number = 10;
export const RADIUS_FULL: number = 999;

// ---- 间距（4 的倍数） ----
export const SPACE_XS: number = 4;
export const SPACE_SM: number = 8;
export const SPACE_MD: number = 12;
export const SPACE_LG: number = 16;
export const SPACE_XL: number = 20;
export const SPACE_XXL: number = 24;

// ---- 动效时长（毫秒） ----
export const DUR_PRESS: number = 140;
export const DUR_FAST: number = 180;
export const DUR_BASE: number = 260;
export const DUR_SLOW: number = 380;
export const DUR_SHEET: number = 320;
export const DUR_PULSE: number = 900;

/** 卡片错峰入场：每项延迟与上移位移 */
export const STAGGER_MS: number = 50;
export const ENTER_OFFSET_Y: number = 16;

/** 按压缩放反馈 */
export const PRESS_SCALE: number = 0.97;
export const PRESS_SCALE_SMALL: number = 0.92;

/** 触控热区下限 */
export const TOUCH_MIN: number = 40;
export const TOUCH_LG: number = 44;

/** 棋种视觉：渐变起止色、徽章底色、短标签、主卡装饰光晕色 */
export interface GameVisual {
  gradStart: string;
  gradEnd: string;
  badgeBg: string;
  chipBg: string;
  glow: string;
  shortLabel: string;
}

const VISUAL_GOMOKU: GameVisual = {
  gradStart: '#173D2B',
  gradEnd: '#2F7D55',
  badgeBg: 'rgba(255,255,255,0.16)',
  chipBg: 'rgba(255,255,255,0.16)',
  glow: 'rgba(190,240,205,0.20)',
  shortLabel: '五子棋'
};

const VISUAL_XIANGQI: GameVisual = {
  gradStart: '#8E2A22',
  gradEnd: '#C9563C',
  badgeBg: 'rgba(255,255,255,0.16)',
  chipBg: 'rgba(255,255,255,0.18)',
  glow: 'rgba(255,214,190,0.20)',
  shortLabel: '象棋'
};

const VISUAL_CHESS: GameVisual = {
  gradStart: '#3F3527',
  gradEnd: '#8A6A45',
  badgeBg: 'rgba(255,255,255,0.16)',
  chipBg: 'rgba(255,255,255,0.18)',
  glow: 'rgba(255,236,205,0.20)',
  shortLabel: '国象'
};

const VISUAL_GO: GameVisual = {
  gradStart: '#23445C',
  gradEnd: '#4A82A6',
  badgeBg: 'rgba(255,255,255,0.16)',
  chipBg: 'rgba(255,255,255,0.18)',
  glow: 'rgba(200,230,250,0.20)',
  shortLabel: '围棋'
};

const VISUAL_CHECKERS: GameVisual = {
  gradStart: '#4C2F6B',
  gradEnd: '#8F62B5',
  badgeBg: 'rgba(255,255,255,0.16)',
  chipBg: 'rgba(255,255,255,0.18)',
  glow: 'rgba(232,210,250,0.20)',
  shortLabel: '跳棋'
};

/** GameType → 主题视觉（渐变起止 / 徽标 / 短标签） */
export function gameVisual(t: GameType | string): GameVisual {
  if (t === GameType.XIANGQI) {
    return VISUAL_XIANGQI;
  }
  if (t === GameType.CHESS) {
    return VISUAL_CHESS;
  }
  if (t === GameType.GO) {
    return VISUAL_GO;
  }
  if (t === GameType.CHINESE_CHECKERS) {
    return VISUAL_CHECKERS;
  }
  return VISUAL_GOMOKU;
}

/** 状态胶囊配色（前景 + 半透明底，亮暗两套均可读） */
export interface StatusTone {
  fg: string;
  bg: string;
}

export function statusTone(status: GameStatus): StatusTone {
  let t: StatusTone = { fg: '#8B93A1', bg: 'rgba(139,147,161,0.16)' };
  if (status === GameStatus.PLAYING) {
    t = { fg: '#2FA557', bg: 'rgba(47,165,87,0.15)' };
  } else if (status === GameStatus.RED_WIN) {
    t = { fg: '#DC5A46', bg: 'rgba(220,90,70,0.15)' };
  } else if (status === GameStatus.BLACK_WIN || status === GameStatus.WHITE_WIN) {
    t = { fg: '#CF9A35', bg: 'rgba(207,154,53,0.17)' };
  } else if (status === GameStatus.DRAW) {
    t = { fg: '#4C8DE0', bg: 'rgba(76,141,224,0.15)' };
  } else if (status === GameStatus.PENDING_SCORING) {
    t = { fg: '#E09A2B', bg: 'rgba(224,154,43,0.16)' };
  }
  return t;
}

/** 当前执子方色点（棋子本体颜色，白/浅色点需调用方补 hairline 描边） */
export function sideDotColor(t: GameType | string, side: number): string {
  if (t === GameType.XIANGQI) {
    return side === 0 ? '#D9534F' : '#2B2B30';
  }
  if (t === GameType.CHESS) {
    return side === 0 ? '#F7F4EC' : '#22252A';
  }
  if (t === GameType.CHINESE_CHECKERS) {
    const palette: string[] = ['#2F6FB2', '#D9534F', '#4E9A51', '#C9A227', '#8E5BB5', '#2FA3A3'];
    return palette[side % palette.length];
  }
  // 五子棋 / 围棋：先手黑、后手白
  return side === 0 ? '#22252A' : '#F7F4EC';
}

/** 该色点是否为浅色（需要描边以在浅色底上可见） */
export function isLightSideColor(t: GameType | string, side: number): boolean {
  if (t === GameType.XIANGQI) {
    return false;
  }
  if (t === GameType.CHINESE_CHECKERS) {
    return false;
  }
  return side !== 0;
}

/** 棋种短标签 */
export function gameShortLabel(t: GameType | string): string {
  return gameVisual(t).shortLabel;
}

/** 棋种全名 */
export function gameFullName(t: GameType | string): string {
  if (t === GameType.GOMOKU) {
    return '五子棋';
  }
  if (t === GameType.XIANGQI) {
    return '中国象棋';
  }
  if (t === GameType.CHESS) {
    return '国际象棋';
  }
  if (t === GameType.GO) {
    return '围棋';
  }
  if (t === GameType.CHINESE_CHECKERS) {
    return '跳棋';
  }
  return t;
}
