// [API 23+] 应用设置：模型 + Preferences 持久化（ArkTS 严格模式安全）
// 位置：entry/src/main/ets/data/SettingsStore.ets

import preferences from '@ohos.data.preferences';

export interface AppSettings {
  /** 撤销上限：0~50，-1 = 无限 */
  undoLimit: number;
  /** 落子确认（两段式：先点目标再点一次确认） */
  moveConfirm: boolean;
  /** 音效 */
  soundEnabled: boolean;
  /** 振动 */
  vibrationEnabled: boolean;
  /** 棋盘主题：wood 经典木纹 / dark 深色 / light 浅色 */
  boardTheme: string;
  /** 显示坐标 */
  showCoordinates: boolean;
  /** 自动保存 */
  autoSave: boolean;
  /** 复盘自动播放间隔（毫秒） */
  replaySpeedMs: number;
  /** 小地图默认开关 */
  minimapDefault: boolean;
}

/** 局部更新：所有字段可选 */
export interface SettingsPatch {
  undoLimit?: number;
  moveConfirm?: boolean;
  soundEnabled?: boolean;
  vibrationEnabled?: boolean;
  boardTheme?: string;
  showCoordinates?: boolean;
  autoSave?: boolean;
  replaySpeedMs?: number;
  minimapDefault?: boolean;
}

export const DEFAULT_SETTINGS: AppSettings = {
  undoLimit: 10,
  moveConfirm: false,
  soundEnabled: true,
  vibrationEnabled: true,
  boardTheme: 'wood',
  showCoordinates: false,
  autoSave: true,
  replaySpeedMs: 1200,
  minimapDefault: true
};

const PREF_NAME: string = 'boardgames_settings';

export class SettingsStore {
  private static instance: SettingsStore | null = null;
  private prefs: preferences.Preferences | null = null;
  private cache: AppSettings = DEFAULT_SETTINGS;

  public static getInstance(): SettingsStore {
    if (SettingsStore.instance === null) {
      SettingsStore.instance = new SettingsStore();
    }
    return SettingsStore.instance;
  }

  /** 异步加载（App 启动时调用一次；失败时用默认值） */
  public async load(context: Context): Promise<void> {
    try {
      this.prefs = await preferences.getPreferences(context, PREF_NAME);
      const raw: string = await this.prefs.get('settings', '') as string;
      if (raw.length > 0) {
        this.cache = this.merge(this.parsePatch(raw));
      }
    } catch (e) {
      this.cache = DEFAULT_SETTINGS;
    }
  }

  /** JSON.parse 后逐字段类型校验，防止坏档/手工篡改的 Preferences 写入非法类型 */
  private parsePatch(raw: string): SettingsPatch {
    const patch: SettingsPatch = {};
    try {
      const parsed: SettingsPatch = JSON.parse(raw) as SettingsPatch;
      if (parsed === null || typeof parsed !== 'object') {
        return patch;
      }
      if (typeof parsed.undoLimit === 'number' && Number.isFinite(parsed.undoLimit)) {
        patch.undoLimit = parsed.undoLimit;
      }
      if (typeof parsed.moveConfirm === 'boolean') {
        patch.moveConfirm = parsed.moveConfirm;
      }
      if (typeof parsed.soundEnabled === 'boolean') {
        patch.soundEnabled = parsed.soundEnabled;
      }
      if (typeof parsed.vibrationEnabled === 'boolean') {
        patch.vibrationEnabled = parsed.vibrationEnabled;
      }
      if (typeof parsed.boardTheme === 'string') {
        patch.boardTheme = parsed.boardTheme;
      }
      if (typeof parsed.showCoordinates === 'boolean') {
        patch.showCoordinates = parsed.showCoordinates;
      }
      if (typeof parsed.autoSave === 'boolean') {
        patch.autoSave = parsed.autoSave;
      }
      if (typeof parsed.replaySpeedMs === 'number' && Number.isFinite(parsed.replaySpeedMs)) {
        patch.replaySpeedMs = parsed.replaySpeedMs;
      }
      if (typeof parsed.minimapDefault === 'boolean') {
        patch.minimapDefault = parsed.minimapDefault;
      }
    } catch (e) {
      return patch;
    }
    return patch;
  }

  /** 读取当前设置（同步，读缓存） */
  public get(): AppSettings {
    return this.cache;
  }

  /** 修改并持久化（局部字段） */
  public async update(patch: SettingsPatch): Promise<void> {
    this.cache = this.merge(patch);
    if (this.prefs !== null) {
      await this.prefs.put('settings', JSON.stringify(this.cache));
      await this.prefs.flush();
    }
  }

  private merge(patch: SettingsPatch): AppSettings {
    const merged: AppSettings = {
      undoLimit: patch.undoLimit ?? this.cache.undoLimit,
      moveConfirm: patch.moveConfirm ?? this.cache.moveConfirm,
      soundEnabled: patch.soundEnabled ?? this.cache.soundEnabled,
      vibrationEnabled: patch.vibrationEnabled ?? this.cache.vibrationEnabled,
      boardTheme: patch.boardTheme ?? this.cache.boardTheme,
      showCoordinates: patch.showCoordinates ?? this.cache.showCoordinates,
      autoSave: patch.autoSave ?? this.cache.autoSave,
      replaySpeedMs: patch.replaySpeedMs ?? this.cache.replaySpeedMs,
      minimapDefault: patch.minimapDefault ?? this.cache.minimapDefault
    };
    if (merged.undoLimit < -1) {
      merged.undoLimit = -1;
    }
    if (merged.undoLimit > 50) {
      merged.undoLimit = 50;
    }
    if (merged.replaySpeedMs < 200) {
      merged.replaySpeedMs = 200;
    }
    if (merged.replaySpeedMs > 5000) {
      merged.replaySpeedMs = 5000;
    }
    return merged;
  }
}
