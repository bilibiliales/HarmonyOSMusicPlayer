import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { fileIo } from '@kit.CoreFileKit'
import { ApiClient } from './ApiClient'
import { DailyExtraService } from './DailyExtraService'
import { ListenDataResponse, ListenReportResponse, LikeListResponse, ApiParam, mapApiSong } from '../models/api'
import { PersonalFmResponse } from '../models/home'
import { songItemType } from '../models/music'
import { VipSignInfo } from '../models/vipSign'
import { buildListeningPeriod, ListeningDay, ListeningPeriod, listeningCurrentPeriodEnd, listeningDateKey } from './ListeningFootprint'
import { FmRoamingApi, FmQuickScene } from './FmRoamingApi'

export class CalendarWidgetContent {
  dayKey: string = ''
  accountId: string = ''
  sign: VipSignInfo = new VipSignInfo()
  fetchedAt: number = 0
  message: string = '打开应用获取今日乐签'
  localCover: string = ''
}

export class RoamingWidgetContent {
  accountId: string = ''
  song: songItemType = { id: '', name: '开启私人漫游', author: '听见适合你的音乐', img: '', url: '' }
  mode: string = 'DEFAULT'
  submode: string = ''
  isPlaying: boolean = false
  isRoaming: boolean = false
  liked: boolean = false
  fetchedAt: number = 0
  localCover: string = ''
  quickScenes: FmQuickScene[] = []
}

export class FootprintWidgetContent {
  accountId: string = ''
  dayKey: string = ''
  month?: ListeningPeriod
  week?: ListeningPeriod
  totalMinutes: number = 0
  totalSongs: number = 0
  totalDays: number = 0
  totalAvailable: boolean = false
  fetchedAt: number = 0
  message: string = '打开应用获取听歌足迹'
}

/** FormExtension 与主进程共享文件快照。卡片不持有播放器或 UIAbility。 */
export class DesktopWidgetContent {
  private static readonly CALENDAR_FILE: string = 'widget_daily_calendar.json'
  private static readonly ROAMING_FILE: string = 'widget_private_roaming.json'
  private static readonly FOOTPRINT_FILE: string = 'widget_listening_footprint.json'
  private static refreshing: Map<string, Promise<void>> = new Map()

  static clear(context: common.Context): void {
    DesktopWidgetContent.save(context, DesktopWidgetContent.CALENDAR_FILE, new CalendarWidgetContent())
    DesktopWidgetContent.save(context, DesktopWidgetContent.ROAMING_FILE, new RoamingWidgetContent())
    DesktopWidgetContent.save(context, DesktopWidgetContent.FOOTPRINT_FILE, new FootprintWidgetContent())
  }

  private static save(context: common.Context, name: string, value: object): void {
    const file = fileIo.openSync(`${context.filesDir}/${name}`,
      fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
    try { fileIo.writeSync(file.fd, JSON.stringify(value)) } finally { fileIo.closeSync(file.fd) }
  }

  static calendar(context: common.Context): CalendarWidgetContent {
    try {
      const value = JSON.parse(fileIo.readTextSync(`${context.filesDir}/${DesktopWidgetContent.CALENDAR_FILE}`)) as CalendarWidgetContent
      // 跨日不能把昨天的歌曲伪装成今日乐签。
      if (value.dayKey === listeningDateKey(new Date())) { return value }
    } catch (_error) {}
    return new CalendarWidgetContent()
  }

  static roaming(context: common.Context): RoamingWidgetContent {
    try { return JSON.parse(fileIo.readTextSync(`${context.filesDir}/${DesktopWidgetContent.ROAMING_FILE}`)) as RoamingWidgetContent }
    catch (_error) { return new RoamingWidgetContent() }
  }

  static footprint(context: common.Context): FootprintWidgetContent {
    try {
      const value = JSON.parse(fileIo.readTextSync(`${context.filesDir}/${DesktopWidgetContent.FOOTPRINT_FILE}`)) as FootprintWidgetContent
      if (value.dayKey === listeningDateKey(new Date())) { return value }
    } catch (_error) {}
    return new FootprintWidgetContent()
  }

  static syncRoaming(context: common.Context, song: songItemType, isRoaming: boolean,
    isPlaying: boolean, liked: boolean, mode: string, submode: string): void {
    const content = DesktopWidgetContent.roaming(context)
    const changedMode = content.mode !== mode || content.submode !== submode
    content.mode = mode || 'DEFAULT'
    content.submode = submode
    content.isRoaming = isRoaming
    content.isPlaying = isRoaming && isPlaying
    content.quickScenes = FmRoamingApi.quickScenes(context)
    if (isRoaming && song.id) {
      if (content.song.id !== song.id) { content.localCover = '' }
      content.song = song
      if (song.img && !/^https?:/.test(song.img)) { content.localCover = song.img }
      content.liked = liked
      content.fetchedAt = Date.now()
    } else if (changedMode) {
      // 旧模式的预览不能作为新模式的第一首播放。
      content.song = new RoamingWidgetContent().song
      content.liked = false
      content.fetchedAt = 0
    }
    DesktopWidgetContent.save(context, DesktopWidgetContent.ROAMING_FILE, content)
  }

  static cacheCover(context: common.Context, formName: string, songId: string, localCover: string): void {
    if (formName === 'music_calendar') {
      const value = DesktopWidgetContent.calendar(context)
      if (value.sign.song.id !== songId) { return }
      value.localCover = localCover
      DesktopWidgetContent.save(context, DesktopWidgetContent.CALENDAR_FILE, value)
    } else if (formName === 'private_roaming') {
      const value = DesktopWidgetContent.roaming(context)
      if (value.song.id !== songId) { return }
      value.localCover = localCover
      DesktopWidgetContent.save(context, DesktopWidgetContent.ROAMING_FILE, value)
    }
  }

  static setRoamingLiked(context: common.Context, songId: string, liked: boolean): void {
    const value = DesktopWidgetContent.roaming(context)
    if (value.song.id !== songId) { return }
    value.liked = liked
    value.song.liked = liked
    DesktopWidgetContent.save(context, DesktopWidgetContent.ROAMING_FILE, value)
  }

  static refresh(context: common.Context, formName: string, force: boolean = false): Promise<void> {
    const kind = formName === 'music_calendar' ? 'calendar' : formName === 'private_roaming' ? 'roaming' :
      formName.startsWith('listening_') ? 'footprint' : ''
    if (!kind) { return Promise.resolve() }
    const existing = DesktopWidgetContent.refreshing.get(kind)
    if (existing) { return existing }
    const task = DesktopWidgetContent.load(context, kind, force).finally(() => DesktopWidgetContent.refreshing.delete(kind))
    DesktopWidgetContent.refreshing.set(kind, task)
    return task
  }

  private static async load(context: common.Context, kind: string, force: boolean): Promise<void> {
    const store = await preferences.getPreferences(context, 'music_player_settings')
    const cookie = String(await store.get('auth_cookie', ''))
    const accountId = String(await store.get('auth_user_id', ''))
    ApiClient.setBaseUrl(String(await store.get('api_base_url', ApiClient.DEFAULT_BASE_URL)))
    ApiClient.setCookie(cookie)
    if (kind === 'calendar') {
      const cached = DesktopWidgetContent.calendar(context)
      if (!force && cached.accountId === accountId && cached.fetchedAt > 0) { return }
      const value = new CalendarWidgetContent()
      value.dayKey = listeningDateKey(new Date())
      value.accountId = accountId
      try {
        value.sign = await DailyExtraService.vipSign()
        value.fetchedAt = Date.now()
        value.message = value.sign.song.id ? '' : '今日乐签暂无歌曲'
      } catch (_error) {
        if (cached.accountId === accountId && cached.fetchedAt > 0) { return }
        value.message = cookie ? '今日乐签暂不可用，点击重试' : '登录后查看今日乐签'
      }
      DesktopWidgetContent.save(context, DesktopWidgetContent.CALENDAR_FILE, value)
    } else if (kind === 'roaming') {
      const mode = String(await store.get('fm_mode', 'DEFAULT'))
      const submode = String(await store.get('fm_submode', ''))
      await FmRoamingApi.getScenes(context)
      const cached = DesktopWidgetContent.roaming(context)
      if (cached.isRoaming && cached.mode === mode && cached.submode === submode) {
        cached.accountId = accountId
        cached.quickScenes = FmRoamingApi.quickScenes(context)
        DesktopWidgetContent.save(context, DesktopWidgetContent.ROAMING_FILE, cached)
        return
      }
      if (!force && cached.accountId === accountId && cached.mode === mode && cached.submode === submode &&
        cached.song.id && Date.now() - cached.fetchedAt < 3600000) { return }
      const value = new RoamingWidgetContent()
      value.accountId = accountId
      value.mode = mode
      value.submode = submode
      value.quickScenes = FmRoamingApi.quickScenes(context)
      const params: ApiParam[] = [{ key: 'timestamp', value: Date.now().toString() }]
      const apiMode = mode === 'PUZZLE' ? 'DEFAULT' : mode
      let path = '/personal_fm'
      if (apiMode !== 'DEFAULT' || (submode && submode !== 'PUZZLE')) {
        path = '/personal/fm/mode'
        params.push({ key: 'mode', value: apiMode })
        if (apiMode === 'SCENE_RCMD' && submode) { params.push({ key: 'submode', value: submode }) }
      }
      try {
        const scene = apiMode === 'SCENE_RCMD' ? FmRoamingApi.scene(submode, context) : undefined
        if (apiMode === 'SCENE_RCMD' && !scene) { throw new Error('该场景尚未开放') }
        const response = scene?.cascade ? await FmRoamingApi.songs(scene) : await ApiClient.get<PersonalFmResponse>(path, params)
        if (apiMode === 'SCENE_RCMD' && response.data?.length && response.data.every((song) => song.alg === 'random')) {
          throw new Error('场景推荐没有生效')
        }
        if (response.code === 200 && response.data?.length) {
          value.song = mapApiSong(response.data[0])
          if (accountId && cookie) {
            try {
              const likes = await ApiClient.get<LikeListResponse>('/likelist', [{ key: 'uid', value: accountId }])
              if (likes.code === 200) { value.liked = (likes.ids || []).some((id: number) => id.toString() === value.song.id) }
            } catch (_error) {}
          }
          value.fetchedAt = Date.now()
        }
      } catch (_error) {
        if (cached.accountId === accountId && cached.mode === mode && cached.submode === submode) { return }
      }
      // 播放器可能在请求期间切歌，不得用预览覆盖正在漫游的歌曲。
      const latest = DesktopWidgetContent.roaming(context)
      if ((latest.isRoaming || latest.fetchedAt > cached.fetchedAt) && latest.song.id) { return }
      DesktopWidgetContent.save(context, DesktopWidgetContent.ROAMING_FILE, value)
    } else {
      const cached = DesktopWidgetContent.footprint(context)
      if (!force && cached.accountId === accountId && Date.now() - cached.fetchedAt < 900000) { return }
      const value = cached.accountId === accountId ? cached : new FootprintWidgetContent()
      value.accountId = accountId
      value.dayKey = listeningDateKey(new Date())
      if (!cookie) {
        value.message = '登录后查看听歌足迹'
        DesktopWidgetContent.save(context, DesktopWidgetContent.FOOTPRINT_FILE, value)
        return
      }
      // 不带 endTime 接口只回上一个完整周期（卡片会显示上周/上月），
      // 这里显式带上本周 / 本月的边界，哪怕这一周还没过完。
      const now = new Date()
      const reports = await Promise.allSettled([
        DesktopWidgetContent.report('month', listeningCurrentPeriodEnd('month', now)),
        DesktopWidgetContent.report('week', listeningCurrentPeriodEnd('week', now)),
        ApiClient.get<ListenDataResponse>('/listen/data/total')
      ])
      const month = reports[0]
      const week = reports[1]
      const total = reports[2]
      // 接口明确回了 200 但没有数据，说明这个周期确实没听歌——要清掉缓存，
      // 否则卡片会一直挂着上一个周期（上周/上月）的旧数据。
      if (month.status === 'fulfilled') {
        const response = month.value as ListenReportResponse
        if (response.code === 200) {
          value.month = response.data ? buildListeningPeriod(response.data, true) : undefined
        }
      }
      if (week.status === 'fulfilled') {
        const response = week.value as ListenReportResponse
        if (response.code === 200) {
          value.week = response.data ? buildListeningPeriod(response.data, false) : undefined
        }
      }
      if (total.status === 'fulfilled') {
        const response = total.value as ListenDataResponse
        if (response.code === 200 && response.data) {
          const data = response.data
          const raw = data.totalTime || data.totalDuration || data.duration || data.listenTime || 0
          value.totalMinutes = Math.max(0, raw > 100000000 ? raw / 60000 : raw / 60)
          value.totalSongs = Math.max(0, data.songCount || data.count || 0)
          value.totalDays = Math.max(0, data.days || 0)
          value.totalAvailable = true
        }
      }
      value.message = value.month || value.week || value.totalAvailable ? '' : '暂无听歌足迹，点击查看'
      value.fetchedAt = Date.now()
      DesktopWidgetContent.save(context, DesktopWidgetContent.FOOTPRINT_FILE, value)
    }
  }

  /** 取某个周期的听歌报告：毫秒拿不到再退回秒级（有的代理只认秒）。 */
  private static async fetchReport(period: string, endTime: number): Promise<ListenReportResponse> {
    const params: ApiParam[] = [{ key: 'type', value: period }, { key: 'endTime', value: endTime.toString() }]
    const response = await ApiClient.get<ListenReportResponse>('/listen/data/report', params)
    if (response.code === 200 && response.data) { return response }
    return await ApiClient.get<ListenReportResponse>('/listen/data/report', [
      { key: 'type', value: period }, { key: 'endTime', value: Math.floor(endTime / 1000).toString() }
    ])
  }

  /** 当前周期：先用本周六 / 本月最后一天 0 点，取不到再用「此刻」（有的代理只认当前时间）。 */
  private static async report(period: string, endTime: number): Promise<ListenReportResponse> {
    const response = await DesktopWidgetContent.fetchReport(period, endTime)
    if (response.code === 200 && response.data) { return response }
    return await DesktopWidgetContent.fetchReport(period, Date.now())
  }

  /** 无数据也画出当前月份；reported=false，不制造收听记录。 */
  static emptyMonth(): ListeningPeriod {
    return buildListeningPeriod({}, true)
  }

  static emptyWeek(): ListeningDay[] {
    return buildListeningPeriod({}, false).days
  }
}
