// [API 23+] 对局记录仓库：文件持久化（棋谱 JSON）
// 位置：entry/src/main/ets/data/RecordRepo.ets
// 设计：
// - 元信息索引 index.json（列表页读取，避免遍历大文件）
// - 每局棋谱独立文件 records/{id}.json（体量大，避免单文件膨胀）
// - 后续可平滑迁移到 RDB（接口不变）

import fs from '@ohos.file.fs';
import util from '@ohos.util';
import { hilog } from '@kit.PerformanceAnalysisKit';
import type { GameRecord, RecordSummary } from '../core/model/GameRecord';

const DOMAIN: number = 0x0001;
const TAG: string = 'RecordRepo';
const RECORDS_DIR: string = 'records';
const INDEX_FILE: string = 'index.json';
const CURRENT_FILE: string = 'current.json';

interface RecordIndex {
  summaries: RecordSummary[];
}

export class RecordRepo {
  private baseDir: string = '';

  constructor(filesDir: string) {
    this.baseDir = filesDir;
    this.ensureDir();
  }

  private ensureDir(): void {
    const dir: string = `${this.baseDir}/${RECORDS_DIR}`;
    if (!fs.accessSync(dir)) {
      fs.mkdirSync(dir);
    }
  }

  private indexPath(): string {
    return `${this.baseDir}/${INDEX_FILE}`;
  }

  private recordPath(id: string): string {
    return `${this.baseDir}/${RECORDS_DIR}/${id}.json`;
  }

  // ---- 文本读写 ----

  private readText(path: string): string {
    if (!fs.accessSync(path)) {
      return '';
    }
    const stat = fs.statSync(path);
    const buf = new ArrayBuffer(stat.size);
    const file = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      fs.readSync(file.fd, buf);
    } finally {
      fs.closeSync(file);
    }
    const decoder = util.TextDecoder.create('utf-8');
    return decoder.decodeToString(new Uint8Array(buf));
  }

  private writeText(path: string, content: string): void {
    const encoder = new util.TextEncoder();
    const data: Uint8Array = encoder.encodeInto(content);
    const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    try {
      fs.writeSync(file.fd, data.buffer);
    } finally {
      fs.closeSync(file);
    }
  }

  // ---- 索引 ----

  /** 显式类型断言 + 字段校验：坏档返回 null，避免列表/复盘访问 undefined 崩溃 */
  private isValidRecord(rec: GameRecord | null): boolean {
    if (rec === null || typeof rec !== 'object' || typeof rec.id !== 'string'
      || rec.id.length === 0 || rec.config === null || typeof rec.config !== 'object'
      || typeof rec.config.gameType !== 'string' || !Array.isArray(rec.moves)) {
      return false;
    }
    return true;
  }

  private loadIndex(): RecordIndex {
    const raw: string = this.readText(this.indexPath());
    if (raw.length === 0) {
      const empty: RecordIndex = { summaries: [] };
      return empty;
    }
    try {
      const parsed: RecordIndex = JSON.parse(raw) as RecordIndex;
      if (!this.isValidIndex(parsed)) {
        const empty: RecordIndex = { summaries: [] };
        return empty;
      }
      return parsed;
    } catch (e) {
      hilog.error(DOMAIN, TAG, `索引解析失败: ${e}`);
      const empty: RecordIndex = { summaries: [] };
      return empty;
    }
  }

  private isValidIndex(index: RecordIndex | null): boolean {
    return index !== null && typeof index === 'object' && Array.isArray(index.summaries);
  }

  private saveIndex(index: RecordIndex): void {
    this.writeText(this.indexPath(), JSON.stringify(index));
  }

  private toSummary(record: GameRecord): RecordSummary {
    const summary: RecordSummary = {
      id: record.id,
      title: record.title,
      gameType: record.config.gameType,
      moveCount: record.moves.length,
      status: record.status,
      createdAt: record.createdAt,
      updatedAt: record.updatedAt,
      totalElapsedMs: record.totalElapsedMs,
      undoLimit: record.undoLimit,
      undoUsed: record.undoUsed
    };
    return summary;
  }

  // ---- 对外接口 ----

  /** 保存（新增或覆盖） */
  save(record: GameRecord): void {
    this.writeText(this.recordPath(record.id), JSON.stringify(record));
    const index: RecordIndex = this.loadIndex();
    const summaries: RecordSummary[] = index.summaries.filter((s: RecordSummary): boolean => s.id !== record.id);
    summaries.unshift(this.toSummary(record));
    const next: RecordIndex = { summaries: summaries };
    this.saveIndex(next);
  }

  load(id: string): GameRecord | null {
    const raw: string = this.readText(this.recordPath(id));
    if (raw.length === 0) {
      return null;
    }
    try {
      const parsed: GameRecord = JSON.parse(raw) as GameRecord;
      return this.isValidRecord(parsed) ? parsed : null;
    } catch (e) {
      hilog.error(DOMAIN, TAG, `棋谱解析失败 ${id}: ${e}`);
      return null;
    }
  }

  list(): RecordSummary[] {
    const index: RecordIndex = this.loadIndex();
    // 旧索引摘要缺 gameType：从棋谱文件回填并持久化（仅补一次）
    let dirty: boolean = false;
    const out: RecordSummary[] = [];
    for (let i: number = 0; i < index.summaries.length; i++) {
      const s: RecordSummary = index.summaries[i];
      if (s.gameType === undefined) {
        const rec: GameRecord | null = this.load(s.id);
        if (rec !== null) {
          out.push(this.toSummary(rec));
          dirty = true;
        } else {
          out.push(s);
        }
      } else {
        out.push(s);
      }
    }
    if (dirty) {
      const fixed: RecordIndex = { summaries: out };
      this.saveIndex(fixed);
    }
    return out;
  }

  listByStatus(status: string): RecordSummary[] {
    return this.loadIndex().summaries.filter((s: RecordSummary): boolean => s.status === status);
  }

  /** 重命名：只改标题，保持列表顺序与原保存时间（updatedAt）不变 */
  rename(id: string, title: string): boolean {
    const record: GameRecord | null = this.load(id);
    if (record === null) {
      return false;
    }
    record.title = title;
    this.writeText(this.recordPath(id), JSON.stringify(record));
    const index: RecordIndex = this.loadIndex();
    for (let i: number = 0; i < index.summaries.length; i++) {
      if (index.summaries[i].id === id) {
        index.summaries[i].title = title;
        break;
      }
    }
    this.saveIndex(index);
    return true;
  }

  remove(id: string): boolean {
    const path: string = this.recordPath(id);
    if (fs.accessSync(path)) {
      fs.unlinkSync(path);
    }
    const index: RecordIndex = this.loadIndex();
    const next: RecordIndex = {
      summaries: index.summaries.filter((s: RecordSummary): boolean => s.id !== id)
    };
    this.saveIndex(next);
    return true;
  }

  // ---- 进行中对局（断点续玩） ----

  saveCurrent(record: GameRecord): void {
    this.writeText(`${this.baseDir}/${CURRENT_FILE}`, JSON.stringify(record));
  }

  loadCurrent(): GameRecord | null {
    const raw: string = this.readText(`${this.baseDir}/${CURRENT_FILE}`);
    if (raw.length === 0) {
      return null;
    }
    try {
      const parsed: GameRecord = JSON.parse(raw) as GameRecord;
      return this.isValidRecord(parsed) ? parsed : null;
    } catch (e) {
      return null;
    }
  }

  clearCurrent(): void {
    const path: string = `${this.baseDir}/${CURRENT_FILE}`;
    if (fs.accessSync(path)) {
      fs.unlinkSync(path);
    }
  }

  /** 导出为纯文本棋谱（首期格式） */
  exportText(record: GameRecord): string {
    const lines: string[] = [];
    lines.push(`# ${record.title}`);
    lines.push(`棋种: ${record.config.gameType}  棋盘: ${record.config.boardSize}  贴目: ${record.config.komi}`);
    lines.push(`创建: ${new Date(record.createdAt).toISOString()}  更新: ${new Date(record.updatedAt).toISOString()}`);
    lines.push('');
    for (let i: number = 0; i < record.moves.length; i++) {
      const m = record.moves[i];
      lines.push(`${i + 1}. ${m.side === 0 ? '先手' : '后手'} ${m.notation}`);
    }
    if (record.result !== null) {
      lines.push('');
      lines.push(`结果: ${record.result.detail}`);
    }
    return lines.join('\n');
  }
}
