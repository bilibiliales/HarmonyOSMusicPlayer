import { common } from '@kit.AbilityKit'
import { fileIo } from '@kit.CoreFileKit'
import { formBindingData, formProvider } from '@kit.FormKit'
import { http } from '@kit.NetworkKit'
import { resizeImageUrl } from './ImageUrl'
import { DesktopWidgetContent } from './DesktopWidgetContent'
import { ListeningDay, ListeningPeriod } from './ListeningFootprint'
import { ApiClient } from './ApiClient'
import { FmRoamingApi, FmQuickScene } from './FmRoamingApi'

export interface MusicWidgetState {
  songName: string
  artist: string
  songId: string
  isPlaying: boolean
  liked: boolean
  playMode: number
  cover: string
  isRoaming?: boolean
  fmMode?: string
  fmSubmode?: string
}
class WidgetBinding {
  cardName: string = 'music_card'
  dimension: number = 2
  songName: string = ''
  artist: string = ''
  songId: string = ''
  isPlaying: boolean = false
  liked: boolean = false
  playMode: number = 0
  cover: string = ''
  monthAbbr: string = ''
  dateLabel: string = ''
  wishWords: string = ''
  wishAuthor: string = ''
  message: string = ''
  fmMode: string = 'DEFAULT'
  fmSubmode: string = ''
  fmModeTitle: string = '默认模式'
  fmQuickScenes: FmQuickScene[] = []
  monthTitle: string = ''
  monthMinutes: number = 0
  monthListenedDays: number = 0
  monthDays: number = 0
  monthRows: ListeningDay[][] = []
  monthAvailable: boolean = false
  weekTitle: string = ''
  weekMinutes: number = 0
  weekListenedDays: number = 0
  weekDays: ListeningDay[] = []
  weekAvailable: boolean = false
  totalMinutes: number = 0
  totalSongs: number = 0
  totalDays: number = 0
  totalAvailable: boolean = false
  formImages: Record<string, number> = {}
}
export interface WidgetBindingLease { data: formBindingData.FormBindingData; file?: fileIo.File }

export class MusicWidgetService {
  static readonly STATE_FILE: string = 'player_widget_state.json'
  static readonly IDS_FILE: string = 'music_card_ids.json'
  static readonly DIMENSIONS_FILE: string = 'music_card_dimensions.json'
  static readonly NAMES_FILE: string = 'music_card_names.json'
  private static revision: number = 0
  private static contentCookie: string = ''
  private static contentDay: number = 0
  private static lastContentRefresh: number = 0

  static empty(): MusicWidgetState {
    return { songName: '今天听点什么？', artist: '打开应用开始播放', songId: '', isPlaying: false, liked: false, playMode: 0, cover: '' }
  }

  static read(context: common.Context): MusicWidgetState {
    try {
      const raw = JSON.parse(fileIo.readTextSync(`${context.filesDir}/${MusicWidgetService.STATE_FILE}`)) as MusicWidgetState
      return { songName: raw.songName || '今天听点什么？', artist: raw.artist || '打开应用开始播放',
        songId: raw.songId || '', isPlaying: raw.isPlaying === true, liked: raw.liked === true,
        playMode: raw.playMode === 1 || raw.playMode === 2 ? raw.playMode : 0, cover: raw.cover || '',
        isRoaming: raw.isRoaming === true, fmMode: raw.fmMode || 'DEFAULT', fmSubmode: raw.fmSubmode || '' }
    } catch (_error) { return MusicWidgetService.empty() }
  }

  static dimensions(context: common.Context): Record<string, number> {
    try { return JSON.parse(fileIo.readTextSync(`${context.filesDir}/${MusicWidgetService.DIMENSIONS_FILE}`)) as Record<string, number> }
    catch (_error) { return {} }
  }

  static names(context: common.Context): Record<string, string> {
    try { return JSON.parse(fileIo.readTextSync(`${context.filesDir}/${MusicWidgetService.NAMES_FILE}`)) as Record<string, string> }
    catch (_error) { return {} }
  }

  static validName(name: string): string {
    return ['music_card', 'music_calendar', 'private_roaming', 'listening_month', 'listening_week', 'listening_total'].includes(name) ? name : 'music_card'
  }

  static binding(state: MusicWidgetState, dimension: number = 2, formName: string = 'music_card',
    context?: common.Context): WidgetBindingLease {
    const value = new WidgetBinding()
    value.cardName = formName
    value.dimension = dimension
    value.songName = state.songName
    value.artist = state.artist
    value.songId = state.songId
    value.isPlaying = state.isPlaying
    value.liked = state.liked
    value.playMode = state.playMode
    let localCover = state.cover
    if (context) {
      const now = new Date()
      value.monthAbbr = ['Jan.', 'Feb.', 'Mar.', 'Apr.', 'May.', 'Jun.', 'Jul.', 'Aug.', 'Sep.', 'Oct.', 'Nov.', 'Dec.'][now.getMonth()]
      value.dateLabel = `${String(now.getDate()).padStart(2, '0')} 星期${['日', '一', '二', '三', '四', '五', '六'][now.getDay()]}`
      if (formName === 'music_calendar') {
        const content = DesktopWidgetContent.calendar(context)
        value.songName = content.sign.song.name || '今日乐签'
        value.artist = content.sign.song.author || ''
        value.songId = content.sign.song.id || ''
        value.wishWords = content.sign.wishWords
        value.wishAuthor = content.sign.wishAuthor
        value.message = content.message
        value.isPlaying = state.songId === value.songId && state.isPlaying
        localCover = content.localCover
      } else if (formName === 'private_roaming') {
        const content = DesktopWidgetContent.roaming(context)
        value.songName = content.song.name
        value.artist = content.song.author
        value.songId = content.song.id
        value.fmMode = content.mode
        value.fmSubmode = content.submode
        value.fmModeTitle = MusicWidgetService.fmTitle(content.mode, content.submode)
        value.fmQuickScenes = content.quickScenes?.length ? content.quickScenes : FmRoamingApi.quickScenes(context)
        value.isPlaying = content.isPlaying
        value.liked = content.liked
        localCover = content.localCover
      } else if (formName.startsWith('listening_')) {
        const content = DesktopWidgetContent.footprint(context)
        const month = content.month || DesktopWidgetContent.emptyMonth()
        const week = content.week
        value.message = content.message
        // 数据是哪个月就写哪个月：写死本地当月会出现「12 月的日历配 11 月的数据」
        value.monthTitle = MusicWidgetService.monthTitleOf(month)
        value.monthMinutes = month.totalMinutes
        value.monthListenedDays = month.listenedDays
        value.monthDays = month.days.length
        value.monthRows = month.rows
        value.monthAvailable = content.month !== undefined
        value.weekTitle = week?.title || '本周'
        value.weekMinutes = week?.totalMinutes || 0
        value.weekListenedDays = week?.listenedDays || 0
        value.weekDays = week?.days || DesktopWidgetContent.emptyWeek()
        value.weekAvailable = week !== undefined
        value.totalMinutes = content.totalMinutes
        value.totalSongs = content.totalSongs
        value.totalDays = content.totalDays
        value.totalAvailable = content.totalAvailable
        localCover = ''
      }
    }
    let file: fileIo.File | undefined = undefined
    if (localCover && !/^https?:/.test(localCover)) {
      try {
        file = fileIo.openSync(localCover, fileIo.OpenMode.READ_ONLY)
        const key = `music_cover_${value.songId.replace(/[^a-zA-Z0-9_-]/g, '_')}`
        value.cover = `memory://${key}`
        value.formImages[key] = file.fd
      } catch (_error) {}
    }
    return { data: formBindingData.createFormBindingData(value), file: file }
  }

  /** 卡片顶部的「2026/12」取自这份数据的实际月份，不用本地当前月。 */
  private static monthTitleOf(month: ListeningPeriod): string {
    const first = month.days.length > 0 ? month.days[0].key : ''
    const match = /^(\d{4})-(\d{2})/.exec(first)
    if (match) { return `${match[1]}/${match[2]}` }
    return month.title || ''
  }

  private static fmTitle(mode: string, submode: string): string {
    if (mode === 'PUZZLE' || submode === 'PUZZLE') { return '拼图模式' }
    if (mode === 'FAMILIAR') { return '熟悉模式' }
    if (mode === 'EXPLORE') { return '探索模式' }
    if (mode === 'SCENE_RCMD') {
      return FmRoamingApi.scene(submode)?.title || submode
    }
    return '默认模式'
  }

  static async refresh(context: common.Context, formName: string, force: boolean = false): Promise<void> {
    await DesktopWidgetContent.refresh(context, formName, force)
    const song = formName === 'music_calendar' ? DesktopWidgetContent.calendar(context).sign.song :
      formName === 'private_roaming' ? DesktopWidgetContent.roaming(context).song : undefined
    if (!song?.id || !song.img) { return }
    const cover = await MusicWidgetService.cover(context, { songId: song.id, songName: song.name,
      artist: song.author, cover: song.img, isPlaying: false, liked: false, playMode: 0 })
    if (cover) { DesktopWidgetContent.cacheCover(context, formName, song.id, cover) }
  }

  private static async cover(context: common.Context, state: MusicWidgetState): Promise<string> {
    if (!state.cover || !/^https?:/.test(state.cover)) { return state.cover }
    const safeId = state.songId.replace(/[^a-zA-Z0-9_-]/g, '_').slice(0, 80)
    if (!safeId) { return '' }
    const path = `${context.filesDir}/widget_cover_${safeId}.jpg`
    try { if (fileIo.accessSync(path)) { return path } } catch (_error) {}
    const client = http.createHttp()
    try {
      const response = await client.request(resizeImageUrl(state.cover, 480, 480), {
        method: http.RequestMethod.GET, expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 5000, readTimeout: 10000
      })
      if (response.responseCode !== 200) { return '' }
      const bytes = response.result as ArrayBuffer
      if (!bytes.byteLength) { return '' }
      const file = fileIo.openSync(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
      try {
        let offset = 0
        while (offset < bytes.byteLength) {
          const count = fileIo.writeSync(file.fd, bytes.slice(offset))
          if (count <= 0) { throw new Error('封面写入失败') }
          offset += count
        }
      } finally { fileIo.closeSync(file.fd) }
      return path
    } catch (_error) {
      try { fileIo.unlinkSync(path) } catch (_ignored) {}
      return ''
    } finally { client.destroy() }
  }

  static async publish(context: common.Context, state: MusicWidgetState): Promise<void> {
    const revision = ++MusicWidgetService.revision
    MusicWidgetService.scheduleContentRefresh(context)
    const roaming = DesktopWidgetContent.roaming(context)
    DesktopWidgetContent.syncRoaming(context, { id: state.songId, name: state.songName,
      author: state.artist, img: state.cover, url: '' }, state.isRoaming === true,
      state.isPlaying, state.liked, state.fmMode || roaming.mode, state.fmSubmode ?? roaming.submode)
    let local = !/^https?:/.test(state.cover) ? state.cover : ''
    if (!local && state.cover) {
      const previous = MusicWidgetService.read(context)
      if (previous.songId === state.songId) { local = previous.cover }
      if (!local) {
        const path = `${context.filesDir}/widget_cover_${state.songId.replace(/[^a-zA-Z0-9_-]/g, '_').slice(0, 80)}.jpg`
        try { if (fileIo.accessSync(path)) { local = path } } catch (_error) {}
      }
    }
    // 状态先推送，网络封面不阻塞暂停/切歌按钮的更新。
    const initial: MusicWidgetState = { songName: state.songName, artist: state.artist, songId: state.songId,
      isPlaying: state.isPlaying, liked: state.liked, playMode: state.playMode, cover: local,
      isRoaming: state.isRoaming, fmMode: state.fmMode, fmSubmode: state.fmSubmode }
    await MusicWidgetService.deliver(context, initial, revision)
    if (!/^https?:/.test(state.cover)) { return }
    const cover = await MusicWidgetService.cover(context, state)
    if (revision !== MusicWidgetService.revision) { return }
    if (state.isRoaming && cover) { DesktopWidgetContent.cacheCover(context, 'private_roaming', state.songId, cover) }
    const current: MusicWidgetState = { songName: state.songName, artist: state.artist, songId: state.songId,
      isPlaying: state.isPlaying, liked: state.liked, playMode: state.playMode, cover: cover,
      isRoaming: state.isRoaming, fmMode: state.fmMode, fmSubmode: state.fmSubmode }
    await MusicWidgetService.deliver(context, current, revision)
  }

  static async updateAll(context: common.Context): Promise<void> {
    await MusicWidgetService.deliver(context, MusicWidgetService.read(context), MusicWidgetService.revision)
  }

  private static scheduleContentRefresh(context: common.Context): void {
    const now = new Date()
    const day = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime()
    const accountChanged = MusicWidgetService.contentCookie !== ApiClient.cookie
    if (!accountChanged && MusicWidgetService.contentDay === day && Date.now() - MusicWidgetService.lastContentRefresh < 900000) { return }
    if (accountChanged) { DesktopWidgetContent.clear(context) }
    MusicWidgetService.contentCookie = ApiClient.cookie
    MusicWidgetService.contentDay = day
    MusicWidgetService.lastContentRefresh = Date.now()
    const names = MusicWidgetService.names(context)
    const kinds: string[] = []
    for (const id of Object.keys(names)) {
      const name = names[id].startsWith('listening_') ? 'listening_month' : names[id]
      if (name !== 'music_card' && !kinds.includes(name)) { kinds.push(name) }
    }
    Promise.allSettled(kinds.map((name: string) => MusicWidgetService.refresh(context, name, accountChanged)))
      .then(() => MusicWidgetService.updateAll(context)).catch(() => {})
  }

  private static async deliver(context: common.Context, current: MusicWidgetState, revision: number): Promise<void> {
    if (revision !== MusicWidgetService.revision) { return }
    const file = fileIo.openSync(`${context.filesDir}/${MusicWidgetService.STATE_FILE}`,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
    try { fileIo.writeSync(file.fd, JSON.stringify(current)) } finally { fileIo.closeSync(file.fd) }
    let ids: string[] = []
    try { ids = JSON.parse(fileIo.readTextSync(`${context.filesDir}/${MusicWidgetService.IDS_FILE}`)) as string[] }
    catch (_error) { return }
    const dimensions = MusicWidgetService.dimensions(context)
    const names = MusicWidgetService.names(context)
    for (const id of ids) {
      if (revision !== MusicWidgetService.revision) { break }
      const lease = MusicWidgetService.binding(current, dimensions[id] || 2, names[id] || 'music_card', context)
      try { await formProvider.updateForm(id, lease.data) } catch (_error) {}
      finally { if (lease.file) { fileIo.closeSync(lease.file.fd) } }
    }
  }
}
