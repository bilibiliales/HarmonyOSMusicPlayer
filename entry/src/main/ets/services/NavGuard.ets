/**
 * 页面入栈守卫。
 *
 * 点歌的流程一般是「先把队列换成这首歌，再 push 播放页」，中间有 await。
 * 快速连点同一个条目时，几次点击各自的异步流程都会走到底，
 * 于是栈里连续叠了好几个 PlayPage —— 返回时要连按几次才回到上一页。
 *
 * 规则（只针对播放页，其他页面保持原样）：
 * - 栈顶已经是 PlayPage 时，不再重复入栈；
 * - 「播放页 → 百科页 → 播放页」这类中间隔了别的页面的情况照常入栈；
 * - 其余页面（百科、歌单、歌手…）不做去重，允许重复打开。
 */
export class NavGuard {
  static readonly PLAY_PAGE: string = 'PlayPage'

  /** 当前栈顶页面名；拿不到栈信息时返回空串（此时不做拦截，不阻塞用户操作）。 */
  static topName(stack: NavPathStack): string {
    try {
      const names: string[] = stack.getAllPathName()
      return names.length > 0 ? names[names.length - 1] : ''
    } catch (_error) {
      return ''
    }
  }

  static isPlayPageOnTop(stack: NavPathStack): boolean {
    return NavGuard.topName(stack) === NavGuard.PLAY_PAGE
  }

  /**
   * 打开播放页。返回是否真的入栈了（false 表示栈顶已经是播放页，本次被忽略）。
   * 连点时第二次调用时栈顶已经是 PlayPage，因此只会入栈一次。
   */
  static openPlay(stack: NavPathStack): boolean {
    if (NavGuard.isPlayPageOnTop(stack)) { return false }
    stack.pushPathByName(NavGuard.PLAY_PAGE, null)
    return true
  }

  /** 统一入口：只对播放页去重，其他页面原样入栈。 */
  static push(stack: NavPathStack, name: string, param: object | null): void {
    if (name === NavGuard.PLAY_PAGE) {
      NavGuard.openPlay(stack)
      return
    }
    stack.pushPathByName(name, param)
  }
}
