import { GameSessionVM } from './GameSessionVM';

/** 跨页面传递对局 VM 的载体（pushPathByName 参数的兜底） */
export class SessionCarrier {
  private static vm: GameSessionVM | null = null;

  static set(vm: GameSessionVM): void {
    SessionCarrier.vm = vm;
  }

  static get(): GameSessionVM | null {
    return SessionCarrier.vm;
  }
}
