/**
 * 长按拖动换位的落点计算。
 *
 * 队列（竖向）和「底部功能自定义」预览（横向）都用同一套规则：
 * 把手指位移除以行/卡片步长后四舍五入，再钳到列表两端。
 * 抽成纯函数是为了能用脚本直接验证边界（越界、反向、步长为 0）。
 */
export function dragDropIndex(from: number, offset: number, step: number, count: number): number {
  if (count <= 0 || from < 0 || from >= count || step <= 0 || !Number.isFinite(offset)) {
    return from
  }
  const next = Math.round(from + offset / step)
  return Math.max(0, Math.min(count - 1, next))
}
