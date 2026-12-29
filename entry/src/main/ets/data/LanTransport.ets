// [API 23+] 局域网真机传输层：TCP 对局通道 + UDP 房间发现
// 位置：entry/src/main/ets/data/LanTransport.ets
// 依赖 @ohos.net.socket / @ohos.net.connection；仅真机/模拟器运行，不被 Node 单测加载。
//
// 架构：
//   - LanDiscovery：主机 UDP 周期性广播房间信息；客机 UDP 监听并回包。
//   - LanTcpTransport：实现 ILanTransport。主机开 TCPSocketServer 监听，
//     客机 connect 后建立权威通道；消息按 LanMessage JSON 行传输。
//
// 权限：仅需 ohos.permission.INTERNET（socket 全部接口）；
//   查询 WLAN 网络句柄与 bindSocket 另需 ohos.permission.GET_NETWORK_INFO（system_grant）。
//   纯 TCP/UDP 局域网发现不需要 DISTRIBUTED_DATASYNC。

import { socket, connection } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import type { BusinessError } from '@kit.BasicServicesKit';
import {
  LanProtocol, type LanMessage, type ILanTransport, type LanRoomInfo
} from '../core/net/LanProtocol';

const DOMAIN: number = 0x0001;
const TAG: string = 'LanTransport';
/** UDP 房间发现端口（集中定义，避免多处硬编码漂移） */
export const DISCOVERY_PORT: number = 45678;
/** TCP 对局通道端口（GameSessionVM 复用此常量，避免与广播端配置脱节） */
export const LAN_TCP_PORT: number = 45679;
const PREFIX: string = 'BGM_LAN';     // UDP 报文头

/** 按官方 FAQ「限制 UDPSocket 通过特定网络发送广播」绑定到 WLAN；失败时降级不崩溃 */
async function bindWlanForBroadcast(udp: socket.UDPSocket): Promise<void> {
  try {
    const nets: Array<connection.NetHandle> = await connection.getAllNets();
    for (let i: number = 0; i < nets.length; i++) {
      const net: connection.NetHandle = nets[i];
      try {
        const caps: connection.NetCapabilities = connection.getNetCapabilitiesSync(net);
        if (caps.bearerTypes !== undefined && caps.bearerTypes.includes(connection.NetBearType.BEARER_WIFI)) {
          await new Promise<void>((resolve: (value: void) => void): void => {
            net.bindSocket(udp, (err: BusinessError, _data: void) => {
              if (err !== undefined && err !== null && err.code !== undefined) {
                hilog.warn(DOMAIN, TAG, 'bindSocket wlan failed: %{public}s', JSON.stringify(err));
              } else {
                hilog.info(DOMAIN, TAG, 'UDP broadcast bound to WLAN netId=%{public}d', net.netId);
              }
              resolve();
            });
          });
          return;
        }
      } catch (capErr) {
        hilog.warn(DOMAIN, TAG, 'getNetCapabilitiesSync failed: %{public}s', JSON.stringify(capErr));
      }
    }
    hilog.warn(DOMAIN, TAG, 'WLAN netHandle not found, fallback to default network');
  } catch (e) {
    hilog.warn(DOMAIN, TAG, 'bindWlanForBroadcast failed, fallback: %{public}s', JSON.stringify(e));
  }
}

// ================= UDP 房间发现 =================

export class LanDiscovery {
  private udp: socket.UDPSocket | null = null;
  private peerUdp: socket.UDPSocket | null = null;
  private hostTimer: number = -1;

  /** 主机：周期性广播房间信息（每 2s 一次），直到 stopHostAdvertising */
  async startHostAdvertising(room: LanRoomInfo): Promise<void> {
    if (this.udp === null) {
      const udp: socket.UDPSocket = socket.constructUDPSocketInstance();
      udp.on('error', (err: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'host udp error: %{public}s', JSON.stringify(err));
      });
      await udp.bind({ address: '0.0.0.0', port: 0, family: 1 });
      await udp.setExtraOptions({ broadcast: true });
      await bindWlanForBroadcast(udp);
      this.udp = udp;
    }
    const payload: string = `${PREFIX}|${JSON.stringify(room)}`;
    if (this.hostTimer >= 0) {
      clearInterval(this.hostTimer);
    }
    // 立即广播一次，再周期续播
    this.udp.send({
      data: payload,
      address: { address: '255.255.255.255', port: DISCOVERY_PORT, family: 1 }
    }).catch((err: BusinessError) => { hilog.warn(DOMAIN, TAG, 'broadcast failed: %{public}s', JSON.stringify(err)); });
    this.hostTimer = setInterval(() => {
      if (this.udp !== null) {
        this.udp.send({
          data: payload,
          address: { address: '255.255.255.255', port: DISCOVERY_PORT, family: 1 }
        }).catch((err: BusinessError) => { hilog.warn(DOMAIN, TAG, 'broadcast failed: %{public}s', JSON.stringify(err)); });
      }
    }, 2000);
  }

  /** 客机：持续监听房间广播（进入大厅即调用，由页面控制停止）。
   *  每收到一包回调一次（含周期性重复包，由调用方按键去重/刷新 lastSeen） */
  async startListen(onRoom: (room: LanRoomInfo) => void): Promise<void> {
    if (this.peerUdp !== null) {
      return; // 已在监听
    }
    const udp: socket.UDPSocket = socket.constructUDPSocketInstance();
    // 监听在 await bind 之前注册，避免丢包窗口
    udp.on('message', (value: socket.SocketMessageInfo) => {
      const text: string = this.bufferToString(value.message);
      if (!text.startsWith(PREFIX)) {
        return;
      }
      try {
        const room: LanRoomInfo = JSON.parse(text.slice(PREFIX.length + 1)) as LanRoomInfo;
        if (room !== null && typeof room === 'object' && typeof room.hostAddress === 'string'
          && typeof room.port === 'number' && typeof room.gameType === 'string') {
          onRoom(room);
        }
      } catch (e) {
        // 忽略坏包
      }
    });
    udp.on('error', (err: BusinessError) => {
      hilog.error(DOMAIN, TAG, 'peer udp error: %{public}s', JSON.stringify(err));
    });
    await udp.bind({ address: '0.0.0.0', port: DISCOVERY_PORT, family: 1 });
    this.peerUdp = udp;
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
    const server: socket.TCPSocketServer = socket.constructTCPSocketServerInstance();
    // connect / error 监听在 await listen 之前注册，避免漏掉瞬时接入
    server.on('connect', (conn: socket.TCPSocketConnection) => {
      const seat: number = this.nextSeat++;
      this.clientSockets.set(seat, conn);
      this.hostBuffers.set(seat, new LineBuffer());
      conn.on('message', (info: socket.SocketMessageInfo) => {
        this.handleHostData(seat, info.message);
      });
      conn.on('error', (err: BusinessError) => {
        hilog.error(DOMAIN, TAG, 'host conn error: %{public}s', JSON.stringify(err));
      });
      conn.on('close', () => {
        this.clientSockets.delete(seat);
        this.hostBuffers.delete(seat);
      });
    });
    server.on('error', (err: BusinessError) => {
      hilog.error(DOMAIN, TAG, 'tcp server error: %{public}s', JSON.stringify(err));
    });
    await server.listen({ address: '0.0.0.0', port: port, family: 1 });
    this.server = server;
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
    const client: socket.TCPSocket = socket.constructTCPSocketInstance();
    // message / error 监听在 await connect 之前注册
    client.on('message', (info: socket.SocketMessageInfo) => {
      const lines: string[] = this.myBuffer.push(info.message);
      for (let i: number = 0; i < lines.length; i++) {
        const msg: LanMessage | null = LanProtocol.decode(lines[i]);
        if (msg !== null && this.listener !== null) {
          this.listener(msg.seat, msg);
        }
      }
    });
    client.on('error', (err: BusinessError) => {
      hilog.error(DOMAIN, TAG, 'tcp client error: %{public}s', JSON.stringify(err));
    });
    await client.connect({
      address: { address: address, port: port, family: 1 },
      timeout: 5000
    });
    this.clientSocket = client;
  }

  send(seat: number, message: LanMessage): void {
    // 主机按 seat 定向发给客机；客机发往主机
    if (this.server !== null) {
      this.sendToSeat(seat, message);
      return;
    }
    if (this.clientSocket !== null) {
      this.clientSocket.send({ data: this.framed(message) })
        .catch((err: BusinessError) => { hilog.warn(DOMAIN, TAG, 'send failed: %{public}s', JSON.stringify(err)); });
    }
  }

  /** 主机向指定客机发消息 */
  sendToSeat(seat: number, message: LanMessage): void {
    const conn: socket.TCPSocketConnection | undefined = this.clientSockets.get(seat);
    if (conn !== undefined) {
      conn.send({ data: this.framed(message) })
        .catch((err: BusinessError) => { hilog.warn(DOMAIN, TAG, 'sendToSeat failed: %{public}s', JSON.stringify(err)); });
    }
  }

  /** 主机向所有客机广播 */
  broadcast(message: LanMessage): void {
    const payload: string = this.framed(message);
    this.clientSockets.forEach((conn: socket.TCPSocketConnection) => {
      conn.send({ data: payload })
        .catch((err: BusinessError) => { hilog.warn(DOMAIN, TAG, 'broadcast failed: %{public}s', JSON.stringify(err)); });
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
