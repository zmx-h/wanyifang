// [API 23+] 矩形网格拓扑（象棋/国象/五子棋/围棋共用）
// 位置：entry/src/main/ets/core/topology/RectTopology.ets

import type { IBoardTopology, NodeLayout } from './IBoardTopology';

export class RectTopology implements IBoardTopology {
  readonly nodeCount: number;
  readonly rows: number;
  readonly cols: number;
  private linesCache: number[][] = [];

  constructor(rows: number, cols: number) {
    this.rows = rows;
    this.cols = cols;
    this.nodeCount = rows * cols;
  }

  getLayout(node: number): NodeLayout {
    const row: number = this.getRow(node);
    const col: number = this.getCol(node);
    const x: number = this.cols > 1 ? col / (this.cols - 1) : 0.5;
    const y: number = this.rows > 1 ? row / (this.rows - 1) : 0.5;
    const layout: NodeLayout = { x: x, y: y };
    return layout;
  }

  getAllLayouts(): NodeLayout[] {
    const result: NodeLayout[] = [];
    for (let i: number = 0; i < this.nodeCount; i++) {
      result.push(this.getLayout(i));
    }
    return result;
  }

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

  getNeighbors(node: number): number[] {
    const result: number[] = [];
    const row: number = this.getRow(node);
    const col: number = this.getCol(node);
    const dirs: number[][] = [[-1, 0], [1, 0], [0, -1], [0, 1]];
    for (let i: number = 0; i < dirs.length; i++) {
      const id: number = this.toNode(row + dirs[i][0], col + dirs[i][1]);
      if (id >= 0) {
        result.push(id);
      }
    }
    return result;
  }

  getJumpTarget(node: number, neighbor: number): number {
    return -1; // 矩形棋盘无跳跃概念
  }

  /** 四方向成线（横、竖、主对角、副对角），仅保留长度 >= 5 的线 */
  getLines(): number[][] {
    if (this.linesCache.length > 0) {
      return this.linesCache;
    }
    const lines: number[][] = [];
    const dirs: number[][] = [[0, 1], [1, 0], [1, 1], [1, -1]];
    for (let d: number = 0; d < dirs.length; d++) {
      const dr: number = dirs[d][0];
      const dc: number = dirs[d][1];
      for (let r: number = 0; r < this.rows; r++) {
        for (let c: number = 0; c < this.cols; c++) {
          const prevR: number = r - dr;
          const prevC: number = c - dc;
          if (this.toNode(prevR, prevC) >= 0) {
            continue; // 只从线段起点出发
          }
          const line: number[] = [];
          let cr: number = r;
          let cc: number = c;
          while (this.toNode(cr, cc) >= 0) {
            line.push(this.toNode(cr, cc));
            cr += dr;
            cc += dc;
          }
          if (line.length >= 5) {
            lines.push(line);
          }
        }
      }
    }
    this.linesCache = lines;
    return lines;
  }

  isInCorner(node: number, cornerIndex: number): boolean {
    return false;
  }
}
