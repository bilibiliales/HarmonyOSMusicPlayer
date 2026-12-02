import { abilityAccessCtrl, bundleManager, common, Permissions } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { display, window } from '@kit.ArkUI'
import { StatusLyricsConfig, StatusLyricLine, parseStatusLyrics, statusLyricAt } from '../models/statusLyrics'
import { PlayerStore } from '../stores/PlayerStore'
import { SongMetadataCache } from './SongMetadataCache'

/** A separate system float window. The system desktop lyrics / AVSession are independent. */
export class StatusLyricsService {
  private static readonly PERMISSION: Permissions = 'ohos.permission.SYSTEM_FLOAT_WINDOW'
  private static readonly STORE: string = 'status_lyrics_settings'
  private static context?: common.UIAbilityContext
  private static config: StatusLyricsConfig = new StatusLyricsConfig()
  private static store?: PlayerStore
  private static floatingWindow?: window.Window
  private static windowStorage: LocalStorage = new LocalStorage()
  private static initializing?: Promise<void>
  private static creating?: Promise<void>
  private static geometry: Promise<void> = Promise.resolve()
  private static saving: Promise<void> = Promise.resolve()
  private static timer: number = -1
  private static generation: number = 0
  private static lyricRequest: number = 0
  private static songKey: string = ''
  private static lines: StatusLyricLine[] = []
  private static currentText: string = ''
  private static listening: boolean = false
  private static accessManager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager()
  private static displayChanged = (_id: number): void => {
    StatusLyricsService.applyGeometry().catch((error: Error) => StatusLyricsService.report(error.message))
  }
  private static permissionChanged = (_info: abilityAccessCtrl.PermissionStateChangeInfo): void => {
    StatusLyricsService.refreshPermission().catch((error: Error) => StatusLyricsService.report(error.message))
  }

  static snapshot(): StatusLyricsConfig { return StatusLyricsConfig.normalize(StatusLyricsService.config) }

  static async init(context: common.UIAbilityContext): Promise<void> {
    StatusLyricsService.context = context
    if (!StatusLyricsService.initializing) {
      StatusLyricsService.initializing = StatusLyricsService.load(context, StatusLyricsService.generation)
    }
    await StatusLyricsService.initializing
  }

  private static async load(context: common.UIAbilityContext, generation: number): Promise<void> {
    try {
      const storage = await preferences.getPreferences(context, StatusLyricsService.STORE)
      const saved = await storage.get('config', '')
      if (generation !== StatusLyricsService.generation || StatusLyricsService.context !== context) { return }
      if (typeof saved === 'string' && saved.length > 0) {
        try { StatusLyricsService.config = StatusLyricsConfig.normalize(JSON.parse(saved) as StatusLyricsConfig) } catch (_error) {}
      }
      StatusLyricsService.publishConfig()
      if (!StatusLyricsService.listening) {
        try { display.on('change', StatusLyricsService.displayChanged) } catch (_error) {}
        try { StatusLyricsService.accessManager.on('selfPermissionStateChange', [StatusLyricsService.PERMISSION], StatusLyricsService.permissionChanged) } catch (_error) {}
        StatusLyricsService.listening = true
      }
      // Restoring preferences must never open a permission prompt on app launch.
      await StatusLyricsService.refreshPermission()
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

  static hasPermission(): boolean {
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_WITH_APPLICATION)
      return StatusLyricsService.accessManager.checkAccessTokenSync(info.appInfo.accessTokenId, StatusLyricsService.PERMISSION) === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED
    } catch (_error) { return false }
  }

  static async setEnabled(context: common.UIAbilityContext, enabled: boolean): Promise<void> {
    await StatusLyricsService.init(context)
    if (!enabled) {
      StatusLyricsService.config.enabled = false
      StatusLyricsService.publishConfig()
      await StatusLyricsService.destroyWindow()
      await StatusLyricsService.persist()
      return
    }
    if (!StatusLyricsService.hasPermission()) {
      // Some devices treat this as a user permission; newer releases expose a manual settings entry.
      try { await StatusLyricsService.accessManager.requestPermissionsFromUser(context, [StatusLyricsService.PERMISSION]) } catch (_error) {}
      if (!StatusLyricsService.hasPermission()) {
        try { await StatusLyricsService.accessManager.openPermissionOnSetting(context, StatusLyricsService.PERMISSION) } catch (_error) {}
      }
      if (!StatusLyricsService.hasPermission()) {
        StatusLyricsService.config.enabled = false
        StatusLyricsService.publishConfig()
        throw new Error('未获得悬浮窗权限。请在系统设置的应用权限中允许悬浮窗；若系统不提供开关，需要为应用签名配置授予 SYSTEM_FLOAT_WINDOW 权限。')
      }
    }
    StatusLyricsService.config.enabled = true
    StatusLyricsService.publishConfig()
    try {
      await StatusLyricsService.ensureWindow()
      await StatusLyricsService.persist()
      StatusLyricsService.report('')
    } catch (error) {
      StatusLyricsService.config.enabled = false
      StatusLyricsService.publishConfig()
      await StatusLyricsService.destroyWindow()
      await StatusLyricsService.persist()
      const message = error instanceof Error ? error.message : '创建悬浮歌词窗口失败'
      StatusLyricsService.report(message)
      throw new Error(message)
    }
  }

  static async refreshPermission(): Promise<void> {
    if (!StatusLyricsService.context || !StatusLyricsService.config.enabled) { return }
    if (!StatusLyricsService.hasPermission()) {
      StatusLyricsService.config.enabled = false
      StatusLyricsService.publishConfig()
      await StatusLyricsService.destroyWindow()
      await StatusLyricsService.persist()
      StatusLyricsService.report('悬浮窗权限已关闭，状态栏歌词已停止显示')
      return
    }
    try { await StatusLyricsService.ensureWindow() } catch (error) {
      StatusLyricsService.config.enabled = false
      StatusLyricsService.publishConfig()
      await StatusLyricsService.destroyWindow()
      await StatusLyricsService.persist()
      StatusLyricsService.report(error instanceof Error ? error.message : '悬浮歌词窗口不可用')
    }
  }

  static async setConfig(value: StatusLyricsConfig): Promise<void> {
    const normalized = StatusLyricsConfig.normalize(value)
    // Only setEnabled may request permission and change visibility.
    normalized.enabled = StatusLyricsService.config.enabled
    StatusLyricsService.config = normalized
    StatusLyricsService.publishConfig()
    await StatusLyricsService.persist()
    await StatusLyricsService.applyGeometry()
  }

  static screenWidth(): number {
    try { const screen = display.getDefaultDisplaySync(); return screen.width / screen.densityPixels } catch (_error) { return 360 }
  }

  static screenHeight(): number {
    try { const screen = display.getDefaultDisplaySync(); return screen.height / screen.densityPixels } catch (_error) { return 800 }
  }

  private static publishConfig(): void {
    const config = StatusLyricsService.config
    AppStorage.setOrCreate<boolean>('statusLyricsEnabled', config.enabled)
    AppStorage.setOrCreate<number>('statusLyricsVersion', (AppStorage.get<number>('statusLyricsVersion') ?? 0) + 1)
    StatusLyricsService.windowStorage.setOrCreate<string>('lyricColor', config.color)
    StatusLyricsService.windowStorage.setOrCreate<number>('lyricFontSize', config.fontSize)
    StatusLyricsService.windowStorage.setOrCreate<number>('lyricFontWeight', config.fontWeight)
    StatusLyricsService.windowStorage.setOrCreate<number>('lyricOpacity', config.opacity)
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

  private static async ensureWindow(): Promise<void> {
    if (StatusLyricsService.floatingWindow) { StatusLyricsService.startTimer(); return }
    if (!StatusLyricsService.context || !StatusLyricsService.config.enabled) { return }
    if (!StatusLyricsService.creating) {
      StatusLyricsService.creating = StatusLyricsService.create(StatusLyricsService.context, StatusLyricsService.generation)
    }
    const job = StatusLyricsService.creating
    try { await job } finally { if (StatusLyricsService.creating === job) { StatusLyricsService.creating = undefined } }
  }

  private static async create(context: common.UIAbilityContext, generation: number): Promise<void> {
    let created: window.Window | undefined
    try {
      created = await window.createWindow({ name: 'status_lyrics_overlay', windowType: window.WindowType.TYPE_FLOAT, ctx: context })
      if (generation !== StatusLyricsService.generation || !StatusLyricsService.config.enabled) { await created.destroyWindow(); return }
      StatusLyricsService.floatingWindow = created
      StatusLyricsService.publishConfig()
      StatusLyricsService.tick()
      await created.loadContent('pages/StatusLyricOverlay', StatusLyricsService.windowStorage)
      created.setWindowBackgroundColor('#00000000')
      await created.setWindowFocusable(false)
      await created.setWindowTouchable(false)
      // Keep the float window out of the application's safe-area layout.
      await created.setWindowLayoutFullScreen(true).catch(() => {})
      await StatusLyricsService.applyGeometry()
      if (generation !== StatusLyricsService.generation || !StatusLyricsService.config.enabled) {
        await created.destroyWindow().catch(() => {})
        if (StatusLyricsService.floatingWindow === created) { StatusLyricsService.floatingWindow = undefined }
        return
      }
      await created.showWindow()
      StatusLyricsService.startTimer()
    } catch (error) {
      if (created) { await created.destroyWindow().catch(() => {}) }
      if (StatusLyricsService.floatingWindow === created) { StatusLyricsService.floatingWindow = undefined }
      throw new Error('状态栏歌词悬浮窗创建失败：' + (error instanceof Error ? error.message : String(error)))
    }
  }

  private static async applyGeometry(): Promise<void> {
    const target = StatusLyricsService.floatingWindow
    if (!target) { return }
    const config = StatusLyricsService.snapshot()
    const job = StatusLyricsService.geometry.catch(() => {}).then(async () => {
      if (target !== StatusLyricsService.floatingWindow) { return }
      const screen = display.getDefaultDisplaySync()
      const density = screen.densityPixels > 0 ? screen.densityPixels : 1
      const width = Math.max(1, Math.round(Math.min(config.width * density, screen.width)))
      const height = Math.max(1, Math.round((config.fontSize * 1.6 + 4) * density))
      // Large positive/negative offsets are accepted. Leave a small sliver visible so recovery remains possible.
      const visible = Math.max(1, Math.round(8 * density))
      const x = Math.round(Math.max(-width + visible, Math.min(screen.width - visible, (screen.width - width) / 2 + config.offsetX * density)))
      const y = Math.round(Math.max(-height + visible, Math.min(screen.height - visible, config.offsetY * density)))
      await target.resize(width, height)
      await target.moveWindowTo(x, y)
    })
    StatusLyricsService.geometry = job
    await job
  }

  private static startTimer(): void {
    if (StatusLyricsService.timer >= 0 || !StatusLyricsService.config.enabled) { return }
    StatusLyricsService.timer = setInterval(() => StatusLyricsService.tick(), 100)
  }

  private static tick(): void {
    const store = StatusLyricsService.store
    if (!store || !store.currentSong.id) {
      StatusLyricsService.lyricRequest++
      StatusLyricsService.songKey = ''
      StatusLyricsService.lines = []
      StatusLyricsService.showText('暂无播放歌曲')
      return
    }
    const song = store.currentSong
    const key = song.id + ':' + (song.localUri || '') + ':' + (song.localLrc || '') + ':' + (song.localYrc || '')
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
    StatusLyricsService.windowStorage.setOrCreate<string>('lyricText', value)
  }

  private static async destroyWindow(): Promise<void> {
    StatusLyricsService.generation++
    StatusLyricsService.lyricRequest++
    StatusLyricsService.songKey = ''
    StatusLyricsService.lines = []
    if (StatusLyricsService.timer >= 0) { clearInterval(StatusLyricsService.timer); StatusLyricsService.timer = -1 }
    const target = StatusLyricsService.floatingWindow
    StatusLyricsService.floatingWindow = undefined
    if (target) { await target.destroyWindow().catch(() => {}) }
  }

  static async release(): Promise<void> {
    await StatusLyricsService.destroyWindow()
    if (StatusLyricsService.listening) {
      try { display.off('change', StatusLyricsService.displayChanged) } catch (_error) {}
      try { StatusLyricsService.accessManager.off('selfPermissionStateChange', [StatusLyricsService.PERMISSION], StatusLyricsService.permissionChanged) } catch (_error) {}
    }
    StatusLyricsService.listening = false
    StatusLyricsService.store = undefined
    StatusLyricsService.context = undefined
    StatusLyricsService.initializing = undefined
    StatusLyricsService.songKey = ''
    StatusLyricsService.lines = []
    StatusLyricsService.currentText = ''
  }
}
