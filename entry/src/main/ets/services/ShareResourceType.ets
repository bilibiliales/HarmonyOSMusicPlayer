/**
 * 站内分享参数 → /share/resource 的 type 参数。
 *
 * 客户端内部对播客节目一直用 'program'（页面路由、系统分享链接都这么叫），
 * 但开放接口要的是 'djprogram'，这里做唯一一处转换，避免各处手写漏掉。
 * 歌手/用户主页、动态转发不是可分享资源，返回 'noresource'（纯文本动态）。
 */
export function shareTypeOf(type: string): string {
  if (type === 'program') { return 'djprogram' }
  if (type === 'song' || type === 'playlist' || type === 'mv' || type === 'djradio' || type === 'album') {
    return type
  }
  return 'noresource'
}

/** 资源类型的中文短标签，发布页附件卡片与搜索列表共用。 */
export function kindOf(type: string): string {
  if (type === 'song') { return '单曲' }
  if (type === 'playlist') { return '歌单' }
  if (type === 'mv') { return 'MV' }
  if (type === 'djradio') { return '播客' }
  if (type === 'program') { return '节目' }
  if (type === 'album') { return '专辑' }
  return '内容'
}

/** 该类型能否直接作为附件发到动态（动态/歌手/用户不行）。 */
export function isShareableResource(type: string): boolean {
  return shareTypeOf(type) !== 'noresource'
}
