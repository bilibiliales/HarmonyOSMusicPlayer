import { playerController } from './PlayerController'
import { AuthStore } from '../stores/AuthStore'
import { PlayerStore } from '../stores/PlayerStore'
import { AppSettings } from './AppSettings'
import { MusicCardProtocol } from './MusicCardProtocol'
import { MusicWidgetService } from './MusicWidgetService'
import { DesktopWidgetContent } from './DesktopWidgetContent'
import { DailyExtraService } from './DailyExtraService'
import { PrivateFmService } from './PrivateFmService'
import { ApiClient } from './ApiClient'
import { LikeListResponse, OperationResponse } from '../models/api'
import { songItemType } from '../models/music'

export class MusicCardActionBridge {
  private static store?: PlayerStore
  private static auth?: AuthStore
  private static seen: Set<string> = new Set()
  private static tasks: Promise<void> = Promise.resolve()
  static bind(store: PlayerStore, auth: AuthStore): void { MusicCardActionBridge.store = store; MusicCardActionBridge.auth = auth }
  static ready(): boolean { return !!MusicCardActionBridge.store && !!MusicCardActionBridge.auth }
  static unbind(): void { MusicCardActionBridge.store = undefined; MusicCardActionBridge.auth = undefined }
  static execute(action: string, songId: string, requestId: string): Promise<void> {
    if (!MusicCardProtocol.validAction(action)) { return Promise.resolve() }
    if (requestId && MusicCardActionBridge.seen.has(requestId)) { return Promise.resolve() }
    if (requestId) {
      MusicCardActionBridge.seen.add(requestId)
      if (MusicCardActionBridge.seen.size > 100) {
        const first: string | undefined = Array.from(MusicCardActionBridge.seen)[0]
        if (first) { MusicCardActionBridge.seen.delete(first) }
      }
    }
    const task = MusicCardActionBridge.tasks.catch(() => {}).then(async () => {
      const store = MusicCardActionBridge.store
      const auth = MusicCardActionBridge.auth
      if (store && auth) { await MusicCardActionBridge.handle(action, songId, store, auth) }
    })
    MusicCardActionBridge.tasks = task
    return task
  }
  static publish(action: string, songId: string, requestId: string = ''): void {
    if (!MusicCardProtocol.validAction(action) || (requestId && MusicCardActionBridge.seen.has(requestId))) { return }
    AppStorage.setOrCreate<string>('musicCardSongId', songId)
    AppStorage.setOrCreate<string>('musicCardRequestId', requestId)
    AppStorage.setOrCreate<string>('musicCardAction', action)
    AppStorage.setOrCreate<number>('musicCardSeq', (AppStorage.get<number>('musicCardSeq') || 0) + 1)
  }

  static async handle(action: string, songId: string, store: PlayerStore, auth: AuthStore): Promise<void> {
    if (action === 'calendar_play') {
      let sign = AppSettings.context ? DesktopWidgetContent.calendar(AppSettings.context).sign : undefined
      if (!sign?.song.id) { sign = await DailyExtraService.vipSign() }
      if (!sign.song.id) { throw new Error('今日乐签暂无可播放歌曲') }
      if (songId && songId !== sign.song.id) { throw new Error('乐签已更新，请使用今日卡片') }
      if (store.currentSong.id === sign.song.id && store.isPlaying) { return }
      await playerController.setQueue([sign.song], 0, true)
      return
    }
    if (action.startsWith('fm:')) {
      const parts = action.split(':')
      await PrivateFmService.switchMode(parts[1], parts[2] || '', true)
      return
    }
    if (action === 'roaming_toggle') {
      if (store.isRoaming && (!songId || store.currentSong.id === songId)) { await playerController.toggle(); return }
      const preview = AppSettings.context ? DesktopWidgetContent.roaming(AppSettings.context) : undefined
      if (!preview?.song.id) { await PrivateFmService.switchMode(AppSettings.fmMode, AppSettings.fmSubmode, true); return }
      if (songId && songId !== preview.song.id) { throw new Error('漫游歌曲已更新，请使用更新后的卡片') }
      if (preview.mode !== AppSettings.fmMode || preview.submode !== AppSettings.fmSubmode) { throw new Error('漫游模式已更新，请刷新卡片') }
      const next = await PrivateFmService.load()
      const songs: songItemType[] = [preview.song].concat(next.filter((song: songItemType) => song.id !== preview.song.id))
      await playerController.setQueue(songs, 0, true)
      playerController.setQueueFiller((isActive: () => boolean) => PrivateFmService.refill(isActive))
      return
    }
    if (action === 'roaming_like') {
      if (!auth.loggedIn) { throw new Error('请先登录后喜欢歌曲') }
      if (store.isRoaming && store.currentSong.id === songId) { await playerController.toggleFavorite(songId); return }
      if (!AppSettings.context) { throw new Error('卡片数据尚未初始化') }
      const preview = DesktopWidgetContent.roaming(AppSettings.context)
      if (!preview.song.id || (songId && songId !== preview.song.id)) { throw new Error('漫游歌曲已更新，请使用更新后的卡片') }
      const likes = await ApiClient.get<LikeListResponse>('/likelist', [{ key: 'uid', value: auth.userId }])
      if (likes.code !== 200) { throw new Error('喜欢状态获取失败') }
      const liked = !(likes.ids || []).some((id: number) => id.toString() === preview.song.id)
      const response = await ApiClient.get<OperationResponse>('/like', [
        { key: 'id', value: preview.song.id }, { key: 'like', value: String(liked) }
      ])
      if (response.code !== 200) { throw new Error(response.message || '喜欢操作失败') }
      DesktopWidgetContent.setRoamingLiked(AppSettings.context, preview.song.id, liked)
      await MusicWidgetService.updateAll(AppSettings.context)
      return
    }
    if (!store.queue.length) { return }
    if (action === 'previous') { await playerController.previous() }
    else if (action === 'next') { await playerController.next() }
    else if (action === 'toggle') { await playerController.toggle() }
    else if (action === 'mode') { playerController.cycleMode() }
    else if (action === 'like') {
      if (!auth.loggedIn) { throw new Error('请先登录后喜欢歌曲') }
      const song = store.currentSong
      if (songId && song.id !== songId) { throw new Error('歌曲已切换，请使用更新后的卡片') }
      await playerController.toggleFavorite(song.id)
    }
  }
}
