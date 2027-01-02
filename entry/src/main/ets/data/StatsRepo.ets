// [API 23+] 本机战绩仓库：relationalStore / SQLite（wanyifang_stats.db）
// 位置：entry/src/main/ets/data/StatsRepo.ets
// 设计：
// - 单例，Index 启动时 init(context) 打开数据库（幂等）；任何失败只 hilog 不抛，调用方可回退旧统计
// - 表 match_stats 以 GameRecord.id 为主键：进行中自动保存先 INSERT，终局同 id REPLACE 覆盖为最终结果
// - 首次 init 时从 RecordRepo（index.json + records/{id}.json）一次性回填历史对局（stats_meta.backfilled 标记）
// - 所有 SQL 均参数化（? 占位），禁止拼接外部字符串

import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RecordRepo } from './RecordRepo';
import { GameStatus, GameType } from '../core/model/GameTypes';
import type { GameRecord, RecordSummary } from '../core/model/GameRecord';
import {
  isGameStatusValue, isGameTypeValue, matchStatFromRecord, summarizeStats
} from '../core/stats/StatsCalculator';
import type { MatchStat, StatsSummary } from '../core/stats/StatsCalculator';

const DOMAIN: number = 0x0001;
const TAG: string = 'StatsRepo';
const DB_NAME: string = 'wanyifang_stats.db';
const TABLE: string = 'match_stats';
const META_TABLE: string = 'stats_meta';

const SQL_CREATE_MATCH: string =
  'CREATE TABLE IF NOT EXISTS match_stats ('
    + 'id TEXT PRIMARY KEY, '
    + 'game_type TEXT NOT NULL, '
    + 'mode TEXT, '
    + 'status INTEGER, '
    + 'winner INTEGER, '
    + 'move_count INTEGER, '
    + 'duration_ms INTEGER, '
    + 'ended_at INTEGER)';

const SQL_CREATE_IDX_TYPE: string =
  'CREATE INDEX IF NOT EXISTS idx_match_stats_game_type ON match_stats (game_type)';
const SQL_CREATE_IDX_ENDED: string =
  'CREATE INDEX IF NOT EXISTS idx_match_stats_ended_at ON match_stats (ended_at)';
const SQL_CREATE_META: string =
  'CREATE TABLE IF NOT EXISTS stats_meta (k TEXT PRIMARY KEY, v TEXT NOT NULL)';

const SQL_UPSERT_MATCH: string =
  'INSERT OR REPLACE INTO match_stats '
    + '(id, game_type, mode, status, winner, move_count, duration_ms, ended_at) '
    + 'VALUES (?, ?, ?, ?, ?, ?, ?, ?)';
const SQL_SELECT_ALL: string =
  'SELECT id, game_type, mode, status, winner, move_count, duration_ms, ended_at FROM match_stats';
const SQL_DELETE_ONE: string = 'DELETE FROM match_stats WHERE id = ?';
const SQL_DELETE_ALL: string = 'DELETE FROM match_stats';
const SQL_GET_META: string = 'SELECT v FROM stats_meta WHERE k = ?';
const SQL_SET_META: string = 'INSERT OR REPLACE INTO stats_meta (k, v) VALUES (?, ?)';
const META_BACKFILLED: string = 'backfilled';

/** GameStatus 为字符串枚举，落库为稳定整数码（对应 status INTEGER 列） */
const STATUS_CODES: string[] = [
  GameStatus.PLAYING,
  GameStatus.RED_WIN,
  GameStatus.BLACK_WIN,
  GameStatus.WHITE_WIN,
  GameStatus.DRAW,
  GameStatus.PENDING_SCORING,
  GameStatus.ABORTED
];

function statusToCode(status: GameStatus): number {
  for (let i: number = 0; i < STATUS_CODES.length; i++) {
    if (STATUS_CODES[i] === status) {
      return i;
    }
  }
  return -1;
}

function codeToStatus(code: number): GameStatus | null {
  const idx: number = Math.floor(code);
  if (idx < 0 || idx >= STATUS_CODES.length) {
    return null;
  }
  const s: string = STATUS_CODES[idx];
  if (!isGameStatusValue(s)) {
    return null;
  }
  return s as GameStatus;
}

export class StatsRepo {
  private static instance: StatsRepo | null = null;
  private store: relationalStore.RdbStore | null = null;
  private openPromise: Promise<relationalStore.RdbStore | null> | null = null;
  private context: common.Context | null = null;

  public static getInstance(): StatsRepo {
    if (StatsRepo.instance === null) {
      StatsRepo.instance = new StatsRepo();
    }
    return StatsRepo.instance;
  }

  /** App 启动时初始化（幂等，可重复调用；失败静默降级，isAvailable() 为 false） */
  public init(context: common.Context): void {
    if (context === null || context === undefined) {
      return;
    }
    if (this.context === null) {
      this.context = context;
    }
    if (this.openPromise === null) {
      this.openPromise = this.openAndPrepare(context);
    }
  }

  /** 数据库是否已就绪（未 init 或打开失败返回 false） */
  public isAvailable(): boolean {
    return this.store !== null;
  }

  /** 新增或覆盖一局战绩（INSERT OR REPLACE，同 id 天然覆盖进行中 -> 终局） */
  public async upsertMatch(stat: MatchStat): Promise<void> {
    try {
      if (!this.isValidStat(stat)) {
        return;
      }
      const store: relationalStore.RdbStore | null = await this.ensureStore();
      if (store === null) {
        return;
      }
      await this.upsertWithStore(store, stat);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'upsertMatch failed: %{public}s', JSON.stringify(e));
    }
  }

  /** 读取全部战绩（坏行跳过） */
  public async listAll(): Promise<MatchStat[]> {
    const out: MatchStat[] = [];
    try {
      const store: relationalStore.RdbStore | null = await this.ensureStore();
      if (store === null) {
        return out;
      }
      const rs: relationalStore.ResultSet = await store.querySql(SQL_SELECT_ALL);
      try {
        const iId: number = rs.getColumnIndex('id');
        const iType: number = rs.getColumnIndex('game_type');
        const iMode: number = rs.getColumnIndex('mode');
        const iStatus: number = rs.getColumnIndex('status');
        const iWinner: number = rs.getColumnIndex('winner');
        const iMoves: number = rs.getColumnIndex('move_count');
        const iDur: number = rs.getColumnIndex('duration_ms');
        const iEnded: number = rs.getColumnIndex('ended_at');
        while (rs.goToNextRow()) {
          const id: string = rs.getString(iId);
          const typeRaw: string = rs.getString(iType);
          const modeRaw: string = rs.getString(iMode);
          const status: GameStatus | null = codeToStatus(rs.getLong(iStatus));
          if (typeof id !== 'string' || id.length === 0 || status === null || !isGameTypeValue(typeRaw)) {
            continue;
          }
          const stat: MatchStat = {
            id: id,
            gameType: typeRaw as GameType,
            mode: typeof modeRaw === 'string' ? modeRaw : '',
            status: status,
            winner: rs.getLong(iWinner),
            moveCount: rs.getLong(iMoves),
            durationMs: rs.getLong(iDur),
            endedAt: rs.getLong(iEnded)
          };
          out.push(stat);
        }
      } finally {
        rs.close();
      }
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'listAll failed: %{public}s', JSON.stringify(e));
    }
    return out;
  }

  /** 聚合统计（不可用返回 null，由调用方回退旧统计逻辑） */
  public async summary(): Promise<StatsSummary | null> {
    try {
      const store: relationalStore.RdbStore | null = await this.ensureStore();
      if (store === null) {
        return null;
      }
      const list: MatchStat[] = await this.listAll();
      return summarizeStats(list);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'summary failed: %{public}s', JSON.stringify(e));
      return null;
    }
  }

  /** 删除单局战绩（存档删除 / 放弃当前局时同步移除） */
  public async removeMatch(id: string): Promise<void> {
    try {
      if (typeof id !== 'string' || id.length === 0) {
        return;
      }
      const store: relationalStore.RdbStore | null = await this.ensureStore();
      if (store === null) {
        return;
      }
      const args: Array<relationalStore.ValueType> = [id];
      await store.executeSql(SQL_DELETE_ONE, args);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'removeMatch failed: %{public}s', JSON.stringify(e));
    }
  }

  /** 清空全部战绩（不清除回填标记，避免下次启动又从旧存档回填） */
  public async clearAll(): Promise<void> {
    try {
      const store: relationalStore.RdbStore | null = await this.ensureStore();
      if (store === null) {
        return;
      }
      await store.executeSql(SQL_DELETE_ALL);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'clearAll failed: %{public}s', JSON.stringify(e));
    }
  }

  // ---- 内部实现 ----

  private async ensureStore(): Promise<relationalStore.RdbStore | null> {
    if (this.store !== null) {
      return this.store;
    }
    const pending: Promise<relationalStore.RdbStore | null> | null = this.openPromise;
    if (pending === null) {
      return null;
    }
    try {
      return await pending;
    } catch (e) {
      return null;
    }
  }

  private async openAndPrepare(context: common.Context): Promise<relationalStore.RdbStore | null> {
    try {
      const config: relationalStore.StoreConfig = {
        name: DB_NAME,
        securityLevel: relationalStore.SecurityLevel.S1
      };
      const store: relationalStore.RdbStore = await relationalStore.getRdbStore(context, config);
      await store.executeSql(SQL_CREATE_MATCH);
      await store.executeSql(SQL_CREATE_IDX_TYPE);
      await store.executeSql(SQL_CREATE_IDX_ENDED);
      await store.executeSql(SQL_CREATE_META);
      this.store = store;
      await this.backfillIfNeeded(context, store);
      return store;
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'open rdb failed: %{public}s', JSON.stringify(e));
      return null;
    }
  }

  private isValidStat(stat: MatchStat | null | undefined): boolean {
    if (stat === null || stat === undefined || typeof stat !== 'object') {
      return false;
    }
    if (typeof stat.id !== 'string' || stat.id.length === 0) {
      return false;
    }
    if (!isGameTypeValue(stat.gameType) || !isGameStatusValue(stat.status)) {
      return false;
    }
    if (statusToCode(stat.status) < 0) {
      return false;
    }
    if (typeof stat.winner !== 'number' || !Number.isFinite(stat.winner)) {
      return false;
    }
    if (typeof stat.moveCount !== 'number' || !Number.isFinite(stat.moveCount)
      || typeof stat.durationMs !== 'number' || !Number.isFinite(stat.durationMs)
      || typeof stat.endedAt !== 'number' || !Number.isFinite(stat.endedAt)) {
      return false;
    }
    return true;
  }

  private async upsertWithStore(store: relationalStore.RdbStore, stat: MatchStat): Promise<void> {
    const mode: string = typeof stat.mode === 'string' ? stat.mode : '';
    const args: Array<relationalStore.ValueType> = [
      stat.id,
      stat.gameType,
      mode,
      statusToCode(stat.status),
      Math.floor(stat.winner),
      Math.floor(stat.moveCount),
      Math.round(stat.durationMs),
      Math.round(stat.endedAt)
    ];
    await store.executeSql(SQL_UPSERT_MATCH, args);
  }

  /** 首次 init 时把 RecordRepo 中的历史对局一次性迁移进 DB（按 id 去重；坏档跳过；失败不影响使用） */
  private async backfillIfNeeded(context: common.Context, store: relationalStore.RdbStore): Promise<void> {
    try {
      const rs: relationalStore.ResultSet = await store.querySql(SQL_GET_META, [META_BACKFILLED]);
      let done: boolean = false;
      try {
        if (rs.goToNextRow()) {
          const v: string = rs.getString(rs.getColumnIndex('v'));
          done = v === '1';
        }
      } finally {
        rs.close();
      }
      if (done) {
        return;
      }
      const repo: RecordRepo = new RecordRepo(context.filesDir);
      const summaries: RecordSummary[] = repo.list();
      for (let i: number = 0; i < summaries.length; i++) {
        try {
          const rec: GameRecord | null = repo.load(summaries[i].id);
          if (rec === null) {
            continue;
          }
          const stat: MatchStat | null = matchStatFromRecord(rec, 'local');
          if (stat === null || !this.isValidStat(stat)) {
            continue;
          }
          await this.upsertWithStore(store, stat);
        } catch (e) {
          hilog.warn(DOMAIN, TAG, 'backfill skip %{public}s: %{public}s', summaries[i].id, JSON.stringify(e));
        }
      }
      await store.executeSql(SQL_SET_META, [META_BACKFILLED, '1']);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'backfill failed: %{public}s', JSON.stringify(e));
    }
  }
}
