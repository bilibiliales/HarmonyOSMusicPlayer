import { common } from '@kit.AbilityKit'
import { fileIo } from '@kit.CoreFileKit'
import { ApiClient } from './ApiClient'
import { OperationResponse } from '../models/api'

interface TrashSnapshot {
  ids: string[]
}

/**
 * 「减少推荐」(/fm_trash?id=)。
 *
 * 语义：告诉漫游/推荐算法"少推这首歌"，不会取消收藏、也不会从歌单里删掉。
 * 服务端没有回显接口，所以本地记一份已提交过的歌曲 id（filesDir 里的 JSON），
 * 用来在同一次会话和下次启动时把菜单项的文案切成「已减少推荐」。
 * 只缓存最近 200 条，避免文件无限膨胀。
 */
export class RecommendTrash {
  private static readonly FILE: string = 'fm_trash_reduced.json'
  private static readonly LIMIT: number = 200
  private static ids: string[] = []
  private static loaded: boolean = false
  private static busy: boolean = false

  static load(context?: common.Context): void {
    if (RecommendTrash.loaded || !context) { return }
    RecommendTrash.loaded = true
    try {
      const snapshot = JSON.parse(fileIo.readTextSync(`${context.filesDir}/${RecommendTrash.FILE}`)) as TrashSnapshot
      RecommendTrash.ids = (snapshot.ids || []).filter((id: string) => /^\d+$/.test(id))
    } catch (_error) {
      // 文件不存在或损坏：当作从未减少过推荐，不影响接口调用
    }
  }

  static reduced(songId: string): boolean {
    return songId.length > 0 && RecommendTrash.ids.includes(songId)
  }

  /** 只在服务端明确返回 code=200 后落本地记录，避免失败也被标成「已减少」。 */
  static async reduce(songId: string, context?: common.Context): Promise<void> {
    if (!/^\d+$/.test(songId)) { throw new Error('本地音频暂不支持减少推荐') }
    if (RecommendTrash.busy) { return }
    RecommendTrash.busy = true
    try {
      const response = await ApiClient.get<OperationResponse>('/fm_trash', [
        { key: 'id', value: songId },
        { key: 'timestamp', value: Date.now().toString() }
      ])
      if (response.code !== 200) { throw new Error(response.message || '减少推荐失败') }
      RecommendTrash.load(context)
      if (!RecommendTrash.ids.includes(songId)) {
        RecommendTrash.ids = RecommendTrash.ids.concat([songId]).slice(-RecommendTrash.LIMIT)
        RecommendTrash.persist(context)
      }
    } finally {
      RecommendTrash.busy = false
    }
  }

  private static persist(context?: common.Context): void {
    if (!context) { return }
    try {
      const snapshot: TrashSnapshot = { ids: RecommendTrash.ids }
      const file = fileIo.openSync(`${context.filesDir}/${RecommendTrash.FILE}`,
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
      try { fileIo.writeSync(file.fd, JSON.stringify(snapshot)) } finally { fileIo.closeSync(file.fd) }
    } catch (_error) {
      // 落盘失败只影响下次启动的文案回显，不向上抛
    }
  }
}
