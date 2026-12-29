// [API 23+] 局域网真机传输层：TCP 对局通道 + UDP 房间发现
// 位置：entry/src/main/ets/data/LanTransport.ets
// 依赖 @ohos.net.socket；仅真机/模拟器运行，不被 Node 单测拷贝。
//
// 架构：
//   - LanDiscovery：主机 UDP 周期性广播房间信息；客机 UDP 组播扫描并回包。
//   - LanTcpTransport：实现 ILanTransport。主机开 TCPSocketServer 监听，
//     客机 connect 后建立权威通道；消息按 LanMessage JSON 行传输。
//
// ⚠️ 真机需要权限：ohos.permission.INTERNET + ohos.permission.DISTRIBUTED_DATASYNC
//   （同账号分布式能力可选）。module.json5 需加 INTERNET 权限。

import { socket } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import {
  LanMessageType, LanProtocol, type LanMessage, type ILanTransport, type LanRoomInfo
} from '../core/net/LanProtocol';

const DISCOVERY_PORT: number = 45678; // UDP 房间发现端口
const PREFIX: string = 'BGM_LAN';     // UDP 报文头

// ================= UDP 房间发现 =================

export class LanDiscovery {
  private udp: socket.UDPSocket | null = null;
  private peerUdp: socket.UDPSocket | null = null;
  private hostTimer: number = -1;

  /** 主机：周期性广播房间信息（每 2s 一次），直到 stopHostAdvertising */
  async startHostAdvertising(room: LanRoomInfo): Promise<void> {
    if (this.udp === null) {
      this.udp = socket.constructUDPSocketInstance();
      await this.udp.bind({ address: '0.0.0.0', port: 0, family: 1 });
      await this.udp.setExtraOptions({ broadcast: true });
    }
    const payload: string = `${PREFIX}|${JSON.stringify(room)}`;
    if (this.hostTimer >= 0) {
      clearInterval(this.hostTimer);
    }
    // 立即广播一次，再周期续播
    this.udp.send({
      data: payload,
      address: { address: '255.255.255.255', port: DISCOVERY_PORT, family: 1 }
    }).catch(() => { /* 忽略单次广播失败 */ });
    this.hostTimer = setInterval(() => {
      if (this.udp !== null) {
        this.udp.send({
          data: payload,
          address: { address: '255.255.255.255', port: DISCOVERY_PORT, family: 1 }
        }).catch(() => { /* 忽略单次广播失败 */ });
      }
    }, 2000);
  }

  /** 客机：持续监听房间广播（进入大厅即调用，由页面控制停止）。
   *  每收到一包回调一次（含周期性重复包，由调用方按键去重/刷新 lastSeen） */
  async startListen(onRoom: (room: LanRoomInfo) => void): Promise<void> {
    if (this.peerUdp !== null) {
      return; // 已在监听
    }
    this.peerUdp = socket.constructUDPSocketInstance();
    await this.peerUdp.bind({ address: '0.0.0.0', port: DISCOVERY_PORT, family: 1 });
    this.peerUdp.on('message', (value: socket.SocketMessageInfo) => {
      const text: string = this.bufferToString(value.message);
      if (!text.startsWith(PREFIX)) {
        return;
      }
      try {
        const room: LanRoomInfo = JSON.parse(text.slice(PREFIX.length + 1)) as LanRoomInfo;
        onRoom(room);
      } catch (e) {
        // 忽略坏包
      }
    });
  }

  stopListen(): void {
    if (this.peerUdp !== null) {
      this.peerUdp.close();
      this.peerUdp = null;
    }
  }

  private bufferToString(buf: ArrayBuffer): string {
    try {
      // @ohos 的 message 是 ArrayBuffer
      const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
      return decoder.decodeToString(new Uint8Array(buf));
    } catch (e) {
      return '';
    }
  }

  stopHostAdvertising(): void {
    if (this.hostTimer >= 0) {
      clearInterval(this.hostTimer);
      this.hostTimer = -1;
    }
    if (this.udp !== null) {
      this.udp.close();
      this.udp = null;
    }
  }
}

// ================= 内存字节缓冲（按行切分消息） =================

class LineBuffer {
  private acc: string = '';
  /** 追加字节，切出完整 JSON 行（以 \n 分隔） */
  push(buf: ArrayBuffer): string[] {
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
    this.acc += decoder.decodeToString(new Uint8Array(buf));
    const lines: string[] = [];
    let idx: number = this.acc.indexOf('\n');
    while (idx >= 0) {
      const line: string = this.acc.slice(0, idx).trim();
      if (line.length > 0) {
        lines.push(line);
      }
      this.acc = this.acc.slice(idx + 1);
      idx = this.acc.indexOf('\n');
    }
    return lines;
  }
}

// ================= TCP 传输 =================

export class LanTcpTransport implements ILanTransport {
  private server: socket.TCPSocketServer | null = null;
  private clientSocket: socket.TCPSocket | null = null;
  /** seat -> 连接 */
  private clientSockets: Map<number, socket.TCPSocketConnection> = new Map();
  private nextSeat: number = 1;
  private listener: ((fromSeat: number, message: LanMessage) => void) | null = null;
  private hostBuffers: Map<number, LineBuffer> = new Map();
  private myBuffer: LineBuffer = new LineBuffer();

  async startHost(port: number): Promise<void> {
    this.server = socket.constructTCPSocketServerInstance();
    await this.server.listen({ address: '0.0.0.0', port: port, family: 1 });
    this.server.on('connect', (conn: socket.TCPSocketConnection) => {
      const seat: number = this.nextSeat++;
      this.clientSockets.set(seat, conn);
      this.hostBuffers.set(seat, new LineBuffer());
      conn.on('message', (info: socket.SocketMessageInfo) => {
        this.handleHostData(seat, info.message);
      });
      conn.on('close', () => {
        this.clientSockets.delete(seat);
        this.hostBuffers.delete(seat);
      });
    });
  }

  private handleHostData(seat: number, buf: ArrayBuffer): void {
    const lb: LineBuffer | undefined = this.hostBuffers.get(seat);
    if (lb === undefined) {
      return;
    }
    const lines: string[] = lb.push(buf);
    for (let i: number = 0; i < lines.length; i++) {
      const msg: LanMessage | null = LanProtocol.decode(lines[i]);
      if (msg !== null && this.listener !== null) {
        this.listener(seat, msg);
      }
    }
  }

  async join(address: string, port: number): Promise<void> {
    this.clientSocket = socket.constructTCPSocketInstance();
    await this.clientSocket.connect({
      address: { address: address, port: port, family: 1 },
      timeout: 5000
    });
    this.clientSocket.on('message', (info: socket.SocketMessageInfo) => {
      const lines: string[] = this.myBuffer.push(info.message);
      for (let i: number = 0; i < lines.length; i++) {
        const msg: LanMessage | null = LanProtocol.decode(lines[i]);
        if (msg !== null && this.listener !== null) {
          this.listener(msg.seat, msg);
        }
      }
    });
  }

  send(_seat: number, message: LanMessage): void {
    // 双人场景客机发往主机；主机回复用 sendToSeat
    if (this.clientSocket !== null) {
      this.clientSocket.send({ data: this.framed(message) }).catch(() => { });
    }
  }

  /** 主机向指定客机发消息 */
  sendToSeat(seat: number, message: LanMessage): void {
    const conn: socket.TCPSocketConnection | undefined = this.clientSockets.get(seat);
    if (conn !== undefined) {
      conn.send({ data: this.framed(message) }).catch(() => { });
    }
  }

  /** 主机向所有客机广播 */
  broadcast(message: LanMessage): void {
    const payload: string = this.framed(message);
    this.clientSockets.forEach((conn: socket.TCPSocketConnection) => {
      conn.send({ data: payload }).catch(() => { });
    });
  }

  private framed(message: LanMessage): string {
    return LanProtocol.encode(message) + '\n';
  }

  onMessage(listener: (fromSeat: number, message: LanMessage) => void): void {
    this.listener = listener;
  }

  close(): void {
    if (this.clientSocket !== null) {
      this.clientSocket.close();
      this.clientSocket = null;
    }
    this.clientSockets.forEach((conn: socket.TCPSocketConnection) => {
      conn.close();
    });
    this.clientSockets.clear();
    if (this.server !== null) {
      this.server.close();
      this.server = null;
    }
  }
}
