// [API 23+] 存档服务：VM <-> GameRecord 转换 + RecordRepo 持久化 + 自动保存接线
// 位置：entry/src/main/ets/data/ArchiveService.ets
// 设计：单例；Index 启动时 init(context)；VM 通过 autoSaveHook 通知变更，
// 此处负责 capture（VM→记录）与 restore（记录→VM，重放走法）。

import { RecordRepo } from './RecordRepo';
import { AutoSaveService } from './AutoSaveService';
import { StatsRepo } from './StatsRepo';
import type { MatchStat } from '../core/stats/StatsCalculator';
import { matchStatFromRecord } from '../core/stats/StatsCalculator';
import type { GameRecord, MoveSnapshot, RecordSummary } from '../core/model/GameRecord';
import { RECORD_SCHEMA_VERSION } from '../core/model/GameRecord';
import { GameSessionVM } from '../viewmodel/GameSessionVM';
import { SessionCarrier } from '../viewmodel/SessionCarrier';
import { GameResult, GameStatus } from '../core/model/GameTypes';
import { RuleRegistry } from '../core/rules/RuleRegistry';
import { SettingsStore } from './SettingsStore';

export class ArchiveService {
  private static instance: ArchiveService | null = null;
  private repo: RecordRepo | null = null;
  private auto: AutoSaveService | null = null;

  public static getInstance(): ArchiveService {
    if (ArchiveService.instance === null) {
      ArchiveService.instance = new ArchiveService();
    }
    return ArchiveService.instance;
  }

  /** App 启动时初始化（Index.aboutToAppear 调用一次） */
  public init(context: Context): void {
    if (this.repo === null) {
      this.repo = new RecordRepo(context.filesDir);
      this.auto = new AutoSaveService(this.repo);
    }
  }

  /** VM → 存档记录 */
  public capture(vm: GameSessionVM): GameRecord | null {
    if (vm.state === null || vm.config === null) {
      return null;
    }
    if (vm.recordId.length === 0) {
      vm.recordId = this.genId();
    }
    const moves: MoveSnapshot[] = [];
    let totalMs: number = 0;
    for (let i: number = 0; i < vm.moves.length; i++) {
      const rec = vm.moves[i];
      const snap: MoveSnapshot = {
        index: rec.index,
        side: rec.side,
        from: rec.from,
        to: rec.to,
        path: rec.path,
        captured: rec.captured,
        promotion: rec.promotion,
        flags: rec.flags,
        notation: rec.notation,
        timestamp: rec.timestamp,
        elapsedMs: rec.elapsedMs
      };
      moves.push(snap);
      totalMs += rec.elapsedMs;
    }
    let result: GameResult | null = null;
    if (vm.state.status !== GameStatus.PLAYING) {
      // 由规则引擎补齐 winner/reason/detail，避免历史棋谱结果元数据缺失
      RuleRegistry.init();
      const r: GameResult | null = RuleRegistry.get(vm.config.gameType).getResult(vm.state);
      if (r !== null) {
        if (vm.resultText.includes('认输')) {
          // 手动认输由 VM 直接改写终局状态，规则引擎无法区分，需按认输还原 reason/detail
          r.reason = 'resign';
          r.detail = vm.resultText;
        } else if (r.detail.length === 0) {
          r.detail = vm.resultText.length > 0 ? vm.resultText : '对局结束';
        }
        result = r;
      } else {
        const fallback: GameResult = {
          status: vm.state.status,
          winner: -1,
          reason: 'game_end',
          detail: vm.resultText.length > 0 ? vm.resultText : '对局结束'
        };
        result = fallback;
      }
    }
    const startedAt: number = vm.startedAt > 0 ? vm.startedAt : Date.now();
    const record: GameRecord = {
      id: vm.recordId,
      schemaVersion: RECORD_SCHEMA_VERSION,
      title: `${vm.displayName} · ${this.fmtDate(startedAt)}`,
      config: vm.config,
      moves: moves,
      result: result,
      status: vm.state.status,
      createdAt: startedAt,
      updatedAt: Date.now(),
      totalElapsedMs: totalMs,
      undoLimit: vm.undoLimit,
      undoUsed: vm.undoUsed,
      snapshot: ''
    };
    // 人机对局写入 AI 配置（本地/联机不写，保持旧档形态与兼容）
    if (vm.aiEnabled) {
      record.aiSide = vm.aiSide;
      record.aiDifficulty = vm.aiDifficulty as number;
    }
    return record;
  }

  /** 手动保存当前局（局内「保存」按钮 / 返回主页前调用） */
  public saveCurrent(vm: GameSessionVM): boolean {
    const repo = this.repo;
    if (repo === null) {
      return false;
    }
    const record = this.capture(vm);
    if (record === null) {
      return false;
    }
    try {
      repo.save(record);
      repo.saveCurrent(record);
      this.syncStats(record, vm);
      return true;
    } catch (e) {
      return false;
    }
  }

  /** 自动保存（VM 变更钩子调用；受设置 autoSave 开关控制；终局转正式归档） */
  public scheduleAuto(vm: GameSessionVM): void {
    const repo = this.repo;
    const auto = this.auto;
    if (repo === null || auto === null) {
      return;
    }
    const record = this.capture(vm);
    if (record === null) {
      return;
    }
    // 战绩库独立于 autoSave 开关：进行中 upsert，终局同 id 覆盖为最终结果（关闭自动保存也计入本机战绩）
    this.syncStats(record, vm);
    if (!SettingsStore.getInstance().get().autoSave) {
      return;
    }
    if (record.status !== GameStatus.PLAYING) {
      auto.finish(record);
    } else {
      auto.schedule(record);
    }
  }

  /** 立即落盘未写入的自动保存（对局页销毁时调用） */
  public flushAuto(): void {
    const auto = this.auto;
    if (auto !== null) {
      auto.flush();
    }
  }

  /** 跨设备接续：取当前活动对局的 GameRecord JSON；无活动对局返回空串 */
  public captureActiveJson(): string {
    this.flushAuto();
    const vm: GameSessionVM | null = SessionCarrier.get();
    let record: GameRecord | null = null;
    if (vm !== null) {
      record = this.capture(vm);
    }
    if (record === null && this.repo !== null) {
      record = this.repo.loadCurrent();
    }
    return record === null ? '' : JSON.stringify(record);
  }

  /**
   * 从存档恢复对局 VM（含人机对局：loadFromRecord 恢复 aiSide/aiDifficulty 并继续 AI 调度）。
   * 跨设备接续（Index）与历史继续（HistoryPage）均走此处。
   */
  public restore(record: GameRecord): GameSessionVM | null {
    const vm: GameSessionVM = new GameSessionVM();
    if (!vm.loadFromRecord(record)) {
      return null;
    }
    return vm;
  }

  /** 历史列表（摘要） */
  public listSummaries(): RecordSummary[] {
    const repo = this.repo;
    return repo === null ? [] : repo.list();
  }

  /** 读取完整存档 */
  public loadRecord(id: string): GameRecord | null {
    const repo = this.repo;
    return repo === null ? null : repo.load(id);
  }

  /** 删除存档（同步移除对应战绩行） */
  public removeRecord(id: string): boolean {
    const repo = this.repo;
    if (repo === null) {
      return false;
    }
    const ok: boolean = repo.remove(id);
    StatsRepo.getInstance().removeMatch(id);
    return ok;
  }

  /** 存档记录 -> 本机战绩库（单局 upsert；同一 recordId 覆盖进行中行；失败静默降级） */
  private syncStats(record: GameRecord, vm: GameSessionVM): void {
    try {
      const mode: string = vm.aiEnabled ? 'ai' : (vm.isRemote() ? 'remote' : 'local');
      const stat: MatchStat | null = matchStatFromRecord(record, mode);
      if (stat === null) {
        return;
      }
      StatsRepo.getInstance().upsertMatch(stat);
    } catch (e) {
      // 统计失败不影响存档主链路
    }
  }

  /** 开新局前清理断点指针：取消未落盘自动保存并删除 current.json，但不删除已归档历史 */
  public clearCurrentGame(): void {
    const auto: AutoSaveService | null = this.auto;
    if (auto !== null) {
      auto.cancel();
    }
    if (this.repo !== null) {
      this.repo.clearCurrent();
    }
  }

  /** 放弃当前局（退出时选择“不保存”）：取消未落盘的自动保存并删除该局存档 */
  public discardCurrent(vm: GameSessionVM): void {
    const repo = this.repo;
    const auto = this.auto;
    if (repo === null) {
      return;
    }
    if (auto !== null) {
      auto.cancel();
    }
    if (vm.recordId.length > 0) {
      repo.remove(vm.recordId);
      StatsRepo.getInstance().removeMatch(vm.recordId);
    }
    repo.clearCurrent();
  }

  /** 重命名存档（空名拒绝） */
  public renameRecord(id: string, title: string): boolean {
    const repo = this.repo;
    const t: string = title.trim();
    if (repo === null || t.length === 0) {
      return false;
    }
    return repo.rename(id, t);
  }

  private genId(): string {
    return Date.now().toString(36) + Math.random().toString(36).substring(2, 8);
  }

  private fmtDate(ts: number): string {
    const d: Date = new Date(ts);
    const m: number = d.getMonth() + 1;
    const day: number = d.getDate();
    return `${m}/${day} ${this.pad(d.getHours())}:${this.pad(d.getMinutes())}`;
  }

  private pad(n: number): string {
    return n < 10 ? `0${n}` : `${n}`;
  }
}
