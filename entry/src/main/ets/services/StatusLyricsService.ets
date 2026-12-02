import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { display } from '@kit.ArkUI'
import { StatusLyricsConfig, StatusLyricLine, parseStatusLyrics, statusLyricAt } from '../models/statusLyrics'
import { PlayerStore } from '../stores/PlayerStore'
import { SongMetadataCache } from './SongMetadataCache'

/**
 * 应用内状态栏歌词。
 *
 * 之前用 `TYPE_FLOAT` 系统悬浮窗实现，需要 `ohos.permission.SYSTEM_FLOAT_WINDOW`，
 * 该权限在 phone / tablet 上不可用（system_grant + system_basic，第三方签名拿不到），
 * 所以改成纯应用内实现：
 *  - 这里只负责算出「当前该显示哪一行」，把文字与外观写进 AppStorage；
 *  - 真正的窗口是挂在 Index 顶部的 `StatusLyricBar` 组件，不申请任何权限，
 *    也不会在切到桌面 / 其他应用后残留。
 */
export class StatusLyricsService {
  private static readonly STORE: string = 'status_lyrics_settings'
  private static context?: common.UIAbilityContext
  private static config: StatusLyricsConfig = new StatusLyricsConfig()
  private static store?: PlayerStore
  private static initializing?: Promise<void>
  private static saving: Promise<void> = Promise.resolve()
  private static timer: number = -1
  private static songKey: string = ''
  private static lines: StatusLyricLine[] = []
  private static lyricRequest: number = 0
  private static currentText: string = ''

  static snapshot(): StatusLyricsConfig { return StatusLyricsConfig.normalize(StatusLyricsService.config) }

  static async init(context: common.UIAbilityContext): Promise<void> {
    StatusLyricsService.context = context
    if (!StatusLyricsService.initializing) {
      StatusLyricsService.initializing = StatusLyricsService.load(context)
    }
    await StatusLyricsService.initializing
  }

  private static async load(context: common.UIAbilityContext): Promise<void> {
    try {
      const storage = await preferences.getPreferences(context, StatusLyricsService.STORE)
      const saved = await storage.get('config', '')
      if (typeof saved === 'string' && saved.length > 0) {
        try { StatusLyricsService.config = StatusLyricsConfig.normalize(JSON.parse(saved) as StatusLyricsConfig) } catch (_error) {}
      }
      StatusLyricsService.publishConfig()
      // 应用内歌词不需要任何权限，开启状态直接恢复显示即可。
      if (StatusLyricsService.config.enabled) { StatusLyricsService.startTimer() }
    } catch (error) {
      StatusLyricsService.report(error instanceof Error ? error.message : '状态栏歌词设置读取失败')
    }
  }

  static bind(store: PlayerStore): void {
    StatusLyricsService.store = store
    StatusLyricsService.songKey = ''
    if (StatusLyricsService.config.enabled) { StatusLyricsService.startTimer() }
    StatusLyricsService.tick()
  }

  static async setEnabled(_context: common.UIAbilityContext, enabled: boolean): Promise<void> {
    StatusLyricsService.config.enabled = enabled
    StatusLyricsService.publishConfig()
    StatusLyricsService.report('')
    if (enabled) {
      StatusLyricsService.startTimer()
      StatusLyricsService.tick()
    } else {
      StatusLyricsService.stopTimer()
      StatusLyricsService.showText('')
    }
    await StatusLyricsService.persist()
  }

  /** 回到前台时补一次刷新（定时器在后台会被系统挂起）。 */
  static async refresh(): Promise<void> {
    if (!StatusLyricsService.config.enabled) {
      StatusLyricsService.stopTimer()
      return
    }
    StatusLyricsService.startTimer()
    StatusLyricsService.tick()
  }

  static async setConfig(value: StatusLyricsConfig): Promise<void> {
    const normalized = StatusLyricsConfig.normalize(value)
    // 只有 setEnabled 能改动开关，避免调外观时把歌词打开 / 关掉。
    normalized.enabled = StatusLyricsService.config.enabled
    StatusLyricsService.config = normalized
    StatusLyricsService.publishConfig()
    await StatusLyricsService.persist()
  }

  /** 屏幕宽度（vp），设置页用来钳住歌词宽度上限。 */
  static screenWidth(): number {
    try {
      const screen = display.getDefaultDisplaySync()
      const width = screen.width / screen.densityPixels
      return width > 0 ? width : 360
    } catch (_error) { return 360 }
  }

  private static publishConfig(): void {
    const config = StatusLyricsService.config
    AppStorage.setOrCreate<boolean>('statusLyricsEnabled', config.enabled)
    AppStorage.setOrCreate<string>('statusLyricColor', config.color)
    AppStorage.setOrCreate<number>('statusLyricFontSize', config.fontSize)
    AppStorage.setOrCreate<number>('statusLyricFontWeight', config.fontWeight)
    AppStorage.setOrCreate<number>('statusLyricOpacity', config.opacity)
    AppStorage.setOrCreate<number>('statusLyricWidth', config.width)
    AppStorage.setOrCreate<number>('statusLyricOffsetX', config.offsetX)
    AppStorage.setOrCreate<number>('statusLyricOffsetY', config.offsetY)
    AppStorage.setOrCreate<number>('statusLyricsVersion', (AppStorage.get<number>('statusLyricsVersion') ?? 0) + 1)
  }

  private static report(message: string): void { AppStorage.setOrCreate<string>('statusLyricsError', message) }

  private static async persist(): Promise<void> {
    const context = StatusLyricsService.context
    if (!context) { return }
    const value = JSON.stringify(StatusLyricsService.config)
    const job = StatusLyricsService.saving.catch(() => {}).then(async () => {
      const storage = await preferences.getPreferences(context, StatusLyricsService.STORE)
      await storage.put('config', value)
      await storage.flush()
    })
    StatusLyricsService.saving = job
    await job
  }

  private static startTimer(): void {
    if (StatusLyricsService.timer >= 0 || !StatusLyricsService.config.enabled) { return }
    // 一行歌词的停留时间远大于 200ms，没必要按帧刷新。
    StatusLyricsService.timer = setInterval(() => StatusLyricsService.tick(), 200)
  }

  private static stopTimer(): void {
    if (StatusLyricsService.timer >= 0) {
      clearInterval(StatusLyricsService.timer)
      StatusLyricsService.timer = -1
    }
  }

  private static tick(): void {
    const store = StatusLyricsService.store
    if (!store || !store.currentSong.id) {
      StatusLyricsService.lyricRequest++
      StatusLyricsService.songKey = ''
      StatusLyricsService.lines = []
      StatusLyricsService.showText('')
      return
    }
    const song = store.currentSong
    const key = song.id + ':' + (song.programId || '') + ':' + (song.localUri || '') + ':' + (song.localLrc || '') + ':' + (song.localYrc || '')
    if (key !== StatusLyricsService.songKey) {
      StatusLyricsService.songKey = key
      StatusLyricsService.lines = []
      const request = ++StatusLyricsService.lyricRequest
      StatusLyricsService.showText(song.name)
      SongMetadataCache.lyrics(song).then((response) => {
        if (request !== StatusLyricsService.lyricRequest || key !== StatusLyricsService.songKey) { return }
        StatusLyricsService.lines = parseStatusLyrics(SongMetadataCache.lrc(response))
        StatusLyricsService.showText(statusLyricAt(StatusLyricsService.lines, StatusLyricsService.store?.position || 0, song.name))
      }).catch(() => {
        if (request === StatusLyricsService.lyricRequest) { StatusLyricsService.showText(song.name) }
      })
    }
    StatusLyricsService.showText(statusLyricAt(StatusLyricsService.lines, store.position, song.name))
  }

  private static showText(value: string): void {
    if (value === StatusLyricsService.currentText) { return }
    StatusLyricsService.currentText = value
    AppStorage.setOrCreate<string>('statusLyricText', value)
  }

  static async release(): Promise<void> {
    StatusLyricsService.stopTimer()
    StatusLyricsService.store = undefined
    StatusLyricsService.context = undefined
    StatusLyricsService.initializing = undefined
    StatusLyricsService.songKey = ''
    StatusLyricsService.lines = []
    StatusLyricsService.currentText = ''
    AppStorage.setOrCreate<string>('statusLyricText', '')
  }
}
