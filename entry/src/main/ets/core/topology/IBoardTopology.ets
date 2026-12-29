// [API 23+] 棋盘拓扑接口：规则层与渲染层的坐标契约
// 位置：entry/src/main/ets/core/topology/IBoardTopology.ets

export interface NodeLayout {
  /** 归一化坐标 0~1，UI 乘画布尺寸得像素 */
  x: number;
  y: number;
}

export interface IBoardTopology {
  readonly nodeCount: number;
  readonly rows: number;
  readonly cols: number;

  /** 节点 -> 归一化布局 */
  getLayout(node: number): NodeLayout;
  getAllLayouts(): NodeLayout[];

  /** 行列 <-> 节点（非法返回 -1） */
  toNode(row: number, col: number): number;
  getRow(node: number): number;
  getCol(node: number): number;

  /** 相邻节点（走一步） */
  getNeighbors(node: number): number[];

  /** 跳跃对称点：跨过 neighbor 后的落点，非法返回 -1（跳棋用） */
  getJumpTarget(node: number, neighbor: number): number;

  /** 成线（五子棋/围棋判定用） */
  getLines(): number[][];

  /** 是否属于某方星角（跳棋用） */
  isInCorner(node: number, cornerIndex: number): boolean;
}
