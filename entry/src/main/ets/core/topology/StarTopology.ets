// [API 23+] 六角星拓扑（中国跳棋 121 格）
// 位置：entry/src/main/ets/core/topology/StarTopology.ets
//
// 结构：中心六边形（半径 4，61 格）+ 6 个角（各 10 格）= 121 格
// 坐标：cube 坐标 (x, y, z)，恒有 x + y + z = 0
//   中心六边形：max(|x|,|y|,|z|) <= 4
//   角 k：沿方向 dir[k] 延伸 d ∈ [5,8]，宽度 = 9 - d（4/3/2/1），共 10 格
//
// 六个角方向（顺时针）：
//   0: ( 1,-1, 0)  1: ( 1, 0,-1)  2: ( 0, 1,-1)
//   3: (-1, 1, 0)  4: (-1, 0, 1)  5: ( 0,-1, 1)
// 两人对局：玩家 0 从角 0 走向角 3，玩家 1 从角 3 走向角 0
// 六人对局：玩家 k 从角 k 走向角 (k+3) % 6

import type { IBoardTopology, NodeLayout } from './IBoardTopology';

const SQRT3: number = 1.7320508075688772;
const HEX_RADIUS: number = 4;
const CORNER_DEPTH: number = 4;

interface Cube {
  x: number;
  y: number;
  z: number;
}

export class StarTopology implements IBoardTopology {
  readonly nodeCount: number = 121;
  readonly rows: number = 17;
  readonly cols: number = 17;

  private cubes: Cube[] = [];
  private keyToNode: Map<string, number> = new Map();
  private cornerMembers: number[][] = [];
  private minPx: number = 0;
  private maxPx: number = 0;
  private minPy: number = 0;
  private maxPy: number = 0;

  constructor() {
    this.buildCells();
    this.buildCorners();
    this.computeBounds();
  }

  private key(x: number, y: number, z: number): string {
    return `${x},${y},${z}`;
  }

  private buildCells(): void {
    // 1) 中心六边形
    for (let x: number = -HEX_RADIUS; x <= HEX_RADIUS; x++) {
      for (let y: number = -HEX_RADIUS; y <= HEX_RADIUS; y++) {
        const z: number = -x - y;
        if (Math.abs(z) > HEX_RADIUS) {
          continue;
        }
        this.addCell(x, y, z);
      }
    }
    // 2) 六个角
    const dirs: number[][] = [
      [1, -1, 0], [1, 0, -1], [0, 1, -1],
      [-1, 1, 0], [-1, 0, 1], [0, -1, 1]
    ];
    for (let k: number = 0; k < dirs.length; k++) {
      const d: number[] = dirs[k];
      for (let depth: number = HEX_RADIUS + 1; depth <= HEX_RADIUS + CORNER_DEPTH; depth++) {
        const width: number = HEX_RADIUS + CORNER_DEPTH + 1 - depth; // 4,3,2,1
        for (let i: number = 0; i < width; i++) {
          // 沿方向 d 走 depth 步，再沿垂直方向偏移 i
          // 垂直方向取 d 旋转 60°：(x,y,z) -> (-z,-x,-y)
          const px: number = -d[2];
          const py: number = -d[0];
          const pz: number = -d[1];
          const x: number = d[0] * depth + px * i;
          const y: number = d[1] * depth + py * i;
          const z: number = d[2] * depth + pz * i;
          this.addCell(x, y, z);
        }
      }
    }
  }

  private addCell(x: number, y: number, z: number): void {
    const k: string = this.key(x, y, z);
    if (this.keyToNode.has(k)) {
      return;
    }
    const cube: Cube = { x: x, y: y, z: z };
    this.keyToNode.set(k, this.cubes.length);
    this.cubes.push(cube);
  }

  /** 角成员：每个角 10 格 */
  private buildCorners(): void {
    const dirs: number[][] = [
      [1, -1, 0], [1, 0, -1], [0, 1, -1],
      [-1, 1, 0], [-1, 0, 1], [0, -1, 1]
    ];
    for (let k: number = 0; k < dirs.length; k++) {
      const members: number[] = [];
      const d: number[] = dirs[k];
      for (let depth: number = HEX_RADIUS + 1; depth <= HEX_RADIUS + CORNER_DEPTH; depth++) {
        const width: number = HEX_RADIUS + CORNER_DEPTH + 1 - depth;
        for (let i: number = 0; i < width; i++) {
          const px: number = -d[2];
          const py: number = -d[0];
          const pz: number = -d[1];
          const x: number = d[0] * depth + px * i;
          const y: number = d[1] * depth + py * i;
          const z: number = d[2] * depth + pz * i;
          const node: number | undefined = this.keyToNode.get(this.key(x, y, z));
          if (node !== undefined) {
            members.push(node);
          }
        }
      }
      this.cornerMembers.push(members);
    }
  }

  private pixelOf(cube: Cube): number[] {
    // axial: q = x, r = z
    const px: number = SQRT3 * (cube.x + cube.z / 2);
    const py: number = 1.5 * cube.z;
    return [px, py];
  }

  private computeBounds(): void {
    let minPx: number = Number.MAX_VALUE;
    let maxPx: number = -Number.MAX_VALUE;
    let minPy: number = Number.MAX_VALUE;
    let maxPy: number = -Number.MAX_VALUE;
    for (let i: number = 0; i < this.cubes.length; i++) {
      const p: number[] = this.pixelOf(this.cubes[i]);
      if (p[0] < minPx) {
        minPx = p[0];
      }
      if (p[0] > maxPx) {
        maxPx = p[0];
      }
      if (p[1] < minPy) {
        minPy = p[1];
      }
      if (p[1] > maxPy) {
        maxPy = p[1];
      }
    }
    this.minPx = minPx;
    this.maxPx = maxPx;
    this.minPy = minPy;
    this.maxPy = maxPy;
  }

  // ================= IBoardTopology =================

  getLayout(node: number): NodeLayout {
    const layout: NodeLayout = { x: 0.5, y: 0.5 };
    if (node < 0 || node >= this.cubes.length) {
      return layout;
    }
    const p: number[] = this.pixelOf(this.cubes[node]);
    const spanX: number = this.maxPx - this.minPx;
    const spanY: number = this.maxPy - this.minPy;
    // 等比缩放：x/y 必须用同一比例尺，否则三角网格被拉长（星形横跨 16√3、
    // 纵跨 24，各自归一化会把纵轴拉伸 ~15%，行距 ≠ 列距，棋盘不规整）
    const scale: number = Math.max(spanX, spanY);
    if (scale <= 0) {
      return layout;
    }
    const offsetX: number = (scale - spanX) / 2; // 短轴方向居中
    const offsetY: number = (scale - spanY) / 2;
    layout.x = (p[0] - this.minPx + offsetX) / scale;
    layout.y = (p[1] - this.minPy + offsetY) / scale;
    return layout;
  }

  getAllLayouts(): NodeLayout[] {
    const result: NodeLayout[] = [];
    for (let i: number = 0; i < this.nodeCount; i++) {
      result.push(this.getLayout(i));
    }
    return result;
  }

  /** 逻辑行列（仅供 UI 参考，跳棋按 nodeId 使用） */
  toNode(row: number, col: number): number {
    if (row < 0 || row >= this.rows || col < 0 || col >= this.cols) {
      return -1;
    }
    return row * this.cols + col;
  }

  getRow(node: number): number {
    return Math.floor(node / this.cols);
  }

  getCol(node: number): number {
    return node % this.cols;
  }

  /** 六个方向相邻节点 */
  getNeighbors(node: number): number[] {
    const result: number[] = [];
    if (node < 0 || node >= this.cubes.length) {
      return result;
    }
    const c: Cube = this.cubes[node];
    const dirs: number[][] = [
      [1, -1, 0], [1, 0, -1], [0, 1, -1],
      [-1, 1, 0], [-1, 0, 1], [0, -1, 1]
    ];
    for (let i: number = 0; i < dirs.length; i++) {
      const d: number[] = dirs[i];
      const nb: number | undefined = this.keyToNode.get(this.key(c.x + d[0], c.y + d[1], c.z + d[2]));
      if (nb !== undefined) {
        result.push(nb);
      }
    }
    return result;
  }

  /** 跨过 neighbor 的对称落点（隔一子跳） */
  getJumpTarget(node: number, neighbor: number): number {
    if (node < 0 || node >= this.cubes.length || neighbor < 0 || neighbor >= this.cubes.length) {
      return -1;
    }
    const a: Cube = this.cubes[node];
    const b: Cube = this.cubes[neighbor];
    const dx: number = b.x - a.x;
    const dy: number = b.y - a.y;
    const dz: number = b.z - a.z;
    // 必须是相邻方向
    if (Math.abs(dx) > 1 || Math.abs(dy) > 1 || Math.abs(dz) > 1) {
      return -1;
    }
    const target: number | undefined = this.keyToNode.get(this.key(b.x + dx, b.y + dy, b.z + dz));
    return target === undefined ? -1 : target;
  }

  getLines(): number[][] {
    return []; // 跳棋无成线概念
  }

  isInCorner(node: number, cornerIndex: number): boolean {
    if (cornerIndex < 0 || cornerIndex >= this.cornerMembers.length) {
      return false;
    }
    return this.cornerMembers[cornerIndex].includes(node);
  }

  /** 某角的全部节点（初始摆子/胜负判定用） */
  getCornerNodes(cornerIndex: number): number[] {
    if (cornerIndex < 0 || cornerIndex >= this.cornerMembers.length) {
      return [];
    }
    return this.cornerMembers[cornerIndex];
  }

  getCornerCount(): number {
    return this.cornerMembers.length;
  }
}
