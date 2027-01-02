// [API 23+] 触觉与短音效反馈服务：扫码成功/失败等轻量反馈（静默降级，绝不崩溃）
// 位置：entry/src/main/ets/data/FeedbackService.ets
// 设计：
// - 振动：@kit.SensorServiceKit 的 vibrator.startVibration（time 型短震，usage 'touch'），尊重设置中的「振动」开关
// - 音效：@kit.MediaKit 的 SoundPool 懒加载 rawfile/feedback/*.wav，首次创建池 + load 后复用，不释放直到 release()
// - 音频流使用 STREAM_USAGE_MUSIC（混音模式，不打断其它音频），不强行设置音量，遵循系统静音/勿扰与媒体音量
// - 全部 try/catch + 首次失败 hilog 一次（避免刷屏），无振动能力/无音频设备时自动降级为静默

import { vibrator } from '@kit.SensorServiceKit';
import { media } from '@kit.MediaKit';
import { audio } from '@kit.AudioKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { SettingsStore } from './SettingsStore';

const DOMAIN: number = 0x0001;
const TAG: string = 'FeedbackService';
/** rawfile 路径（相对 resources/rawfile） */
const SOUND_SCAN_OK: string = 'feedback/scan_ok.wav';
const SOUND_SCAN_ERR: string = 'feedback/scan_err.wav';
const SOUND_RESULT_WIN: string = 'feedback/result_win.wav';
const SOUND_RESULT_LOSE: string = 'feedback/result_lose.wav';
const SOUND_RESULT_DRAW: string = 'feedback/result_draw.wav';
const SOUND_POOL_STREAMS: number = 4;
/** 失败提示第二段震动的延迟 */
const ERROR_VIBRATE_GAP_MS: number = 110;

export class FeedbackService {
  private static instance: FeedbackService | null = null;
  /** SoundPool 池（懒创建；null 表示未创建或已释放） */
  private soundPool: media.SoundPool | null = null;
  private poolPromise: Promise<media.SoundPool | null> | null = null;
  /** 已加载音效：rawfile 路径 -> soundID */
  private loadedIds: Map<string, number> = new Map<string, number>();
  /** 加载中的音效：rawfile 路径 -> Promise<soundID>（并发去重） */
  private loadingIds: Map<string, Promise<number>> = new Map<string, Promise<number>>();
  /** 每个失败点只记一次 hilog，避免每次操作刷屏 */
  private loggedOnce: Set<string> = new Set<string>();
  /** 释放代数：release 后旧的异步创建/加载结果不再回写 */
  private generation: number = 0;
  private errorTimer: number = -1;

  public static getInstance(): FeedbackService {
    if (FeedbackService.instance === null) {
      FeedbackService.instance = new FeedbackService();
    }
    return FeedbackService.instance;
  }

  // ---- 触觉反馈 ----

  /** 轻触（约 14ms） */
  public hapticLight(): void {
    this.vibrateOnce(14);
  }

  /** 成功（约 36ms） */
  public hapticSuccess(): void {
    this.vibrateOnce(36);
  }

  /** 失败（双震：45ms + 延迟后再 55ms） */
  public hapticError(): void {
    this.vibrateOnce(45);
    if (!this.isVibrationEnabled()) {
      return;
    }
    if (this.errorTimer >= 0) {
      clearTimeout(this.errorTimer);
    }
    this.errorTimer = setTimeout(() => {
      this.errorTimer = -1;
      this.vibrateOnce(55);
    }, ERROR_VIBRATE_GAP_MS);
  }

  private vibrateOnce(durationMs: number): void {
    if (!this.isVibrationEnabled()) {
      return;
    }
    try {
      const effect: vibrator.VibrateEffect = { type: 'time', duration: durationMs };
      const attribute: vibrator.VibrateAttribute = { id: 0, usage: 'touch' };
      vibrator.startVibration(effect, attribute).then(() => {
      }, () => {
        // 设备无振动马达 / 权限未授予 / 被系统策略拒绝：静默降级
        this.warnOnce('vibrate-reject', 'startVibration rejected, fallback to silent');
      });
    } catch (e) {
      this.warnOnce('vibrate-throw', JSON.stringify(e));
    }
  }

  // ---- 短音效 ----

  /** 扫码成功：上行双音 */
  public playScanOk(context: common.Context): void {
    this.play(context, SOUND_SCAN_OK);
  }

  /** 扫码失败：短促下行低音 */
  public playScanErr(context: common.Context): void {
    this.play(context, SOUND_SCAN_ERR);
  }

  /** 组合反馈：成功（震动 + 音效） */
  public feedbackSuccess(context: common.Context): void {
    this.hapticSuccess();
    this.playScanOk(context);
  }

  /** 组合反馈：失败（双震 + 音效） */
  public feedbackError(context: common.Context): void {
    this.hapticError();
    this.playScanErr(context);
  }

  /** 终局反馈：胜=成功脉冲 + 上行三音；负=错误双震 + 下行两音；和=轻触 + 中性双音 */
  public feedbackResult(context: common.Context, outcome: 'win' | 'lose' | 'draw'): void {
    if (outcome === 'win') {
      this.hapticSuccess();
      this.play(context, SOUND_RESULT_WIN);
    } else if (outcome === 'lose') {
      this.hapticError();
      this.play(context, SOUND_RESULT_LOSE);
    } else {
      this.hapticLight();
      this.play(context, SOUND_RESULT_DRAW);
    }
  }

  /** 释放 SoundPool 与定时器（页面销毁或应用退出时调用；之后再播放会重新懒加载） */
  public release(): void {
    this.generation++;
    if (this.errorTimer >= 0) {
      clearTimeout(this.errorTimer);
      this.errorTimer = -1;
    }
    const pool: media.SoundPool | null = this.soundPool;
    this.soundPool = null;
    this.poolPromise = null;
    this.loadedIds.clear();
    this.loadingIds.clear();
    if (pool !== null) {
      try {
        pool.release().then(() => {
        }, () => {
        });
      } catch (e) {
        this.warnOnce('release-throw', JSON.stringify(e));
      }
    }
  }

  private play(context: common.Context, path: string): void {
    if (!this.isSoundEnabled()) {
      return;
    }
    if (context === null || context === undefined) {
      return;
    }
    this.playAsync(context, path);
  }

  private async playAsync(context: common.Context, path: string): Promise<void> {
    try {
      const soundId: number = await this.loadSound(context, path);
      if (soundId < 0) {
        return;
      }
      const pool: media.SoundPool | null = this.soundPool;
      if (pool === null) {
        return;
      }
      const params: media.PlayParameters = { loop: 0 };
      await pool.play(soundId, params);
    } catch (e) {
      this.warnOnce('play:' + path, JSON.stringify(e));
    }
  }

  private async loadSound(context: common.Context, path: string): Promise<number> {
    const cached: number | undefined = this.loadedIds.get(path);
    if (cached !== undefined && cached >= 0) {
      return cached;
    }
    const pending: Promise<number> | undefined = this.loadingIds.get(path);
    if (pending !== undefined) {
      try {
        return await pending;
      } catch (e) {
        return -1;
      }
    }
    const gen: number = this.generation;
    const task: Promise<number> = this.doLoad(context, path, gen);
    this.loadingIds.set(path, task);
    try {
      const soundId: number = await task;
      this.loadingIds.delete(path);
      if (soundId >= 0 && gen === this.generation) {
        this.loadedIds.set(path, soundId);
      }
      return soundId;
    } catch (e) {
      this.loadingIds.delete(path);
      return -1;
    }
  }

  private async doLoad(context: common.Context, path: string, gen: number): Promise<number> {
    try {
      const pool: media.SoundPool | null = await this.ensurePool(context, gen);
      if (pool === null) {
        return -1;
      }
      const mgr = context.resourceManager;
      const raw = mgr.getRawFdSync(path);
      try {
        const soundId: number = await pool.load(raw.fd, raw.offset, raw.length);
        return soundId;
      } finally {
        try {
          mgr.closeRawFdSync(path);
        } catch (e) {
          this.warnOnce('closeFd:' + path, JSON.stringify(e));
        }
      }
    } catch (e) {
      this.warnOnce('load:' + path, JSON.stringify(e));
      return -1;
    }
  }

  private async ensurePool(context: common.Context, gen: number): Promise<media.SoundPool | null> {
    if (this.soundPool !== null && gen === this.generation) {
      return this.soundPool;
    }
    const pending: Promise<media.SoundPool | null> | null = this.poolPromise;
    if (pending !== null) {
      try {
        return await pending;
      } catch (e) {
        return null;
      }
    }
    const task: Promise<media.SoundPool | null> = this.createPool(gen);
    this.poolPromise = task;
    try {
      return await task;
    } catch (e) {
      return null;
    }
  }

  private async createPool(gen: number): Promise<media.SoundPool | null> {
    try {
      const rendererInfo: audio.AudioRendererInfo = {
        usage: audio.StreamUsage.STREAM_USAGE_MUSIC,
        rendererFlags: 0
      };
      const pool: media.SoundPool = await media.createSoundPool(SOUND_POOL_STREAMS, rendererInfo);
      if (pool === null || pool === undefined) {
        return null;
      }
      if (gen !== this.generation) {
        // 创建期间已 release：立即回收，避免泄漏
        try {
          pool.release().then(() => {
          }, () => {
          });
        } catch (e) {
          this.warnOnce('createPool-stale', JSON.stringify(e));
        }
        return null;
      }
      this.soundPool = pool;
      return pool;
    } catch (e) {
      // 音频服务不可用 / 设备无输出：静默降级
      this.warnOnce('createPool', JSON.stringify(e));
      return null;
    }
  }

  private isSoundEnabled(): boolean {
    try {
      return SettingsStore.getInstance().get().soundEnabled;
    } catch (e) {
      return true;
    }
  }

  private isVibrationEnabled(): boolean {
    try {
      return SettingsStore.getInstance().get().vibrationEnabled;
    } catch (e) {
      return true;
    }
  }

  private warnOnce(key: string, message: string): void {
    if (this.loggedOnce.has(key)) {
      return;
    }
    this.loggedOnce.add(key);
    hilog.warn(DOMAIN, TAG, 'feedback degraded [%{public}s]: %{public}s', key, message);
  }
}
