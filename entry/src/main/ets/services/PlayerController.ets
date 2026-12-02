import { SongMetadataCache } from './SongMetadataCache'
import { SystemMediaImage } from './SystemMediaImage'
import { fileIo } from '@kit.CoreFileKit'
import { LocalLibrary } from './LocalLibrary'
import { audio } from '@kit.AudioKit'
import { ApiClient } from './ApiClient'
import { OperationResponse } from '../models/api'
import { UIContext } from '@kit.ArkUI'
import { common } from '@kit.AbilityKit'
import { media } from '@kit.MediaKit'
import {
  DesktopLyricConfig, MediaSessionApi, MediaSessionRegistry, SessionHandlers,
  SessionLoopMode, SessionMetadata, SessionPlaybackState, shouldLoadMediaSession
} from './MediaSessionContract'
import { PlayMode, songItemType } from '../models/music'
import { PlayerStore } from '../stores/PlayerStore'
import { AppSettings } from './AppSettings'
import { MusicWidgetService, MusicWidgetState } from './MusicWidgetService'
import { LiveViewController } from './LiveViewController'
import { PlaybackAction, PlaybackControlBridge } from './PlaybackControlBridge'
import { ListeningScrobble } from './ListeningScrobble'
import { SleepTimerService } from './SleepTimerService'
import { SongAudioResource, SongQualityService } from './SongQualityService'
import { secureAudioUrl, StreamingAudioSource } from './StreamingAudio'
import { MemoryAudioLoad } from './MemoryAudioSource'
import { RadioService } from './RadioService'
import { CloudService } from './CloudService'
import { nearestPlaybackRate, PLAYBACK_RATES } from './PlaybackRate'
import { AudioEffectService, EffectAudioSource } from './AudioEffectService'
import { StatusLyricsService } from './StatusLyricsService'

export class PlayerController {
  private static instance: PlayerController = new PlayerController()

  static getInstance(): PlayerController { return PlayerController.instance }
  private localFiles: Map<media.AVPlayer, fileIo.File> = new Map()
  private closeLocalFile(player: media.AVPlayer): void {
    const file = this.localFiles.get(player)
    if (file) { this.localFiles.delete(player); try { fileIo.closeSync(file) } catch (_error) {} }
  }

  private player?: media.AVPlayer
  private store?: PlayerStore
  private shouldAutoPlay: boolean = false
  private resumePosition: number = 0
  private playRequestToken: number = 0
  private uiContext?: UIContext
  private lastFailureToastAt: number = 0
  private sourceSongId: string = ''
  private loadingSongId: string = ''
  private playerGeneration: number = 0
  private playerCreation?: Promise<media.AVPlayer>
  private metadataRevision: number = 0
  private desktopSessionEnabled: boolean = false
  private desktopConfiguring: boolean = false
  private metadataWrites: Promise<void> = Promise.resolve()
  private desktopChanging: boolean = false
  private sourceLocalUri: string = ''
  private lyricSongId: string = ''
  private systemLyric: string = ''
  private systemSession?: MediaSessionApi
  private systemSessionCreation?: Promise<MediaSessionApi | undefined>
  private systemSessionGeneration: number = 0
  private lastSystemPositionSync: number = 0
  private lastLiveViewPositionSync: number = 0
  private lastSleepTick: number = 0
  private externalControlInProgress: boolean = false
  private released: boolean = false
  private scrobble: ListeningScrobble = new ListeningScrobble()

  /**
   * 续歌钩子：私人漫游在开始播放最后一首时提前取一批。
   * 返回追加的歌曲数，0 表示没取到（退回原来的从头循环）。
   * 只在 `setQueue` 时挂载/清空，普通歌单不会误触发。
   */
  private queueFiller?: (isActive: () => boolean) => Promise<number>
  /** 提前补歌与队尾切歌共享请求，避免重复获取。 */
  private refillRequest?: Promise<number>

  // The streaming source must outlive the load call: AVPlayer keeps calling its
  // descriptor callback while the song is playing. Cancelled on song switch / teardown.
  private audioStream?: StreamingAudioSource

  // Whole-file (non-streaming) loader, used when the streaming toggle is off. Also
  // outlives the load and is cancelled on song switch / teardown.
  private audioLoad?: MemoryAudioLoad
  private effectSource?: EffectAudioSource
  private effectSubscribed: boolean = false

  private closeAudioStream(): void {
    AudioEffectService.cancelProcessing()
    this.effectSource?.cancel()
    this.effectSource = undefined
    if (this.store) { this.store.effectsApplied = false }
    this.audioStream?.cancel()
    this.audioStream = undefined
    this.audioLoad?.cancel()
    this.audioLoad = undefined
  }

  private foreground: boolean = true
  private favoriteChanging: boolean = false

  async toggleFavorite(assetId: string): Promise<void> {
    if (this.favoriteChanging || !this.store || !this.store.currentSong.id) { return }
    if (!ApiClient.cookie) { throw new Error('请先登录后喜欢歌曲') }
    const song = this.store.currentSong
    if (assetId && assetId !== song.id) { return }
    this.favoriteChanging = true
    try {
      const liked = !song.liked
      const response = await ApiClient.get<OperationResponse>('/like', [
        { key: 'id', value: song.id }, { key: 'like', value: String(liked) }
      ])
      if (response.code !== 200) { throw new Error(response.message || '喜欢操作失败') }
      this.updateLiked(song.id, liked)
    } finally { this.favoriteChanging = false }
  }
  private switchingBackground: boolean = false

  onAppForeground(): void { this.foreground = true }

  /**
   * Gate for the AVSession-backed runtime. The media session is now always
   * available once preferences are loaded (needed by the system cast picker),
   * regardless of the background-playback switch.
   */
  private mediaSessionAllowed(): boolean {
    return shouldLoadMediaSession(AppSettings.settingsLoaded, AppSettings.backgroundPlaybackEnabled,
      this.released)
  }

  async setBackgroundPlayback(context: common.Context, enabled: boolean): Promise<void> {
    if (this.switchingBackground ||
      (AppSettings.settingsLoaded && enabled === AppSettings.backgroundPlaybackEnabled)) { return }
    this.switchingBackground = true
    try {
      await AppSettings.saveBackgroundPlayback(context, enabled)
      if (!enabled) {
        PlaybackControlBridge.unsubscribe()
        if (this.systemSessionCreation) {
          try { await this.systemSessionCreation } catch (_error) {}
        }
        const session = this.systemSession
        this.systemSession = undefined
        ++this.metadataRevision
        ++this.systemSessionGeneration
        this.desktopSessionEnabled = false
        this.desktopConfiguring = false
        if (this.store) { this.store.desktopLyricsVisible = false }
        // Only an already-created session is destroyed here; no new Kit access.
        if (session) { await session.destroy() }
        await LiveViewController.stop()
        if (!this.foreground) { this.onAppBackground() }
      } else {
        this.subscribeSystemControls()
        await this.ensureSystemSession()
        if (this.store?.currentSong.id) {
          await this.syncSystemMetadata(this.store.currentSong)
          await this.syncSystemPlayback(this.store.isPlaying ? SessionPlaybackState.PLAY :
            SessionPlaybackState.PAUSE)
        }
      }
      this.persistState()
    } finally { this.switchingBackground = false }
  }

  private subscribeSystemControls(): void {
    // WantAgent control bridge is Kit-free; it only needs the switch itself,
    // not the media-session readiness gate.
    if (!AppSettings.backgroundPlaybackEnabled || this.released) { return }
    PlaybackControlBridge.subscribe((action: PlaybackAction) => this.handleExternalControl(action)).catch((error: Error) => {
      this.log('CONTROL_BRIDGE_FAILED', error.message)
    })
  }

  async release(): Promise<void> {
    this.released = true
    PlaybackControlBridge.unsubscribe()
    await this.stopAndClearSource()
    await LiveViewController.stop()
    if (this.systemSessionCreation) {
      try { await this.systemSessionCreation } catch (_error) {}
    }
    const session = this.systemSession
    this.systemSession = undefined
    if (session) {
      try { await session.destroy() } catch (_error) {}
    }
    this.store = undefined
  }

  bind(store: PlayerStore, uiContext?: UIContext): void {
    const previous = this.store
    // 卡片可先在后台启动播放；首页绑定时采用正在运行的播放器状态。
    if (previous && previous !== store) {
      store.setQueue(previous.queue, previous.currentIndex)
      store.currentSong = previous.currentSong
      store.position = previous.position
      store.duration = previous.duration
      store.isPlaying = previous.isPlaying
      store.isLoading = previous.isLoading
      store.isRoaming = previous.isRoaming
      store.playMode = previous.playMode
      store.playbackSpeed = previous.playbackSpeed
      store.effectsApplied = previous.effectsApplied
      store.quality = previous.quality
      store.actualQuality = previous.actualQuality
      store.errorMessage = previous.errorMessage
    }
    this.store = store
    StatusLyricsService.bind(store)
    if (!this.effectSubscribed) {
      this.effectSubscribed = true
      AudioEffectService.subscribe(() => {
        if (this.released || !this.store?.hasQueue()) { return }
        this.resumePosition = this.store.isLoading ? this.resumePosition : this.store.position
        this.playAt(this.store.currentIndex, this.store.isLoading ? this.shouldAutoPlay : this.store.isPlaying, true).catch((error: Error) => this.log('EFFECT_RELOAD_FAILED', error.message))
      })
    }
    LiveViewController.setPlaybackMode(store.playMode)
    this.uiContext = uiContext
    this.released = false
    this.subscribeSystemControls()
    this.ensureSystemSession().catch(() => {})
  }

  setPlaybackSpeed(value: number): void {
    if (!this.store) { return }
    const option = nearestPlaybackRate(value)
    if (this.player && ['prepared', 'playing', 'paused', 'completed'].includes(this.player.state)) {
      this.player.setSpeed(option.speed)
    } else { this.store.playbackSpeed = option.value }
  }

  onAppBackground(): void {
    this.foreground = false
    if (!this.mediaSessionAllowed()) {
      this.shouldAutoPlay = false
      ++this.playRequestToken
      // Keep the streaming source alive: a paused AVPlayer still reads from its
      // dataSrc callback when the user resumes in the foreground.
      this.loadingSongId = ''
      if (this.store) { this.store.isLoading = false }
      this.pause().catch((error: Error) => this.log('FOREGROUND_PAUSE_FAILED', error.message))
      return
    }
    if (!this.store || this.store.queue.length === 0 || !this.store.currentSong.id) {
      return
    }
    const song = this.store.currentSong
    const isPlaying = this.store.isPlaying
    const position = this.store.position
    const duration = this.store.duration || song.duration || 0
    this.ensureSystemSession().then((session: MediaSessionApi | undefined) => {
      if (session) {
        session.activate().catch(() => {
        })
      }
    }).catch(() => {
    })
    this.syncSystemMetadata(song)
    this.syncSystemPlayback(isPlaying ? SessionPlaybackState.PLAY :
      SessionPlaybackState.PAUSE, position)
    LiveViewController.refresh(song, isPlaying, position, duration).catch((error: Error) => {
      this.log('LIVE_VIEW_BACKGROUND_REFRESH_FAILED', error.message)
    })
  }

  private handleExternalControl(action: PlaybackAction): void {
    this.log('EXTERNAL_CONTROL', `action=${action} playerState=${this.player ? this.player.state : 'none'} storePlaying=${this.store?.isPlaying || false}`)
    this.performExternalControl(action).catch((error: Error) => {
      this.log('EXTERNAL_CONTROL_FAILED', error.message)
    })
  }

  private async performExternalControl(action: PlaybackAction): Promise<void> {
    if (!AppSettings.backgroundPlaybackEnabled) { return }
    if (this.released || (!AppSettings.backgroundPlaybackEnabled && !this.foreground)) { return }
    if (this.externalControlInProgress || !this.store || this.store.queue.length === 0) {
      return
    }
    this.externalControlInProgress = true
    try {
      const player = this.player
      if (action === 'favorite') {
        await this.toggleFavorite(this.store.currentSong.id)
        return
      }
      if (action === 'desktopLyrics') {
        await this.setDesktopLyrics(!AppSettings.desktopLyricsEnabled, AppSettings.desktopLyricsLocked)
        return
      }
      if (action === 'mode') {
        this.cycleMode()
        return
      }
      if (action === 'pause') {
        if (player && this.sourceSongId === this.store.currentSong.id && player.state === 'playing') {
          await player.pause()
        }
      } else if (player && this.sourceSongId === this.store.currentSong.id &&
        (player.state === 'paused' || player.state === 'prepared')) {
        await player.play()
      } else if (!player || player.state !== 'playing') {
        await this.resumeFromExternalControl()
      }
      await this.wait(120)
      if (this.store.currentSong.id) {
        const actualPlaying = this.player?.state === 'playing'
        this.store.isPlaying = actualPlaying
        await LiveViewController.refresh(this.store.currentSong, actualPlaying, this.store.position,
          this.store.duration || this.store.currentSong.duration || 0)
      }
    } finally {
      this.externalControlInProgress = false
    }
  }

  private wait(milliseconds: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(resolve, milliseconds)
    })
  }

  private async resumeFromExternalControl(): Promise<void> {
    if (!this.store || this.store.queue.length === 0) {
      return
    }
    const targetIndex = this.store.currentIndex
    const targetSongId = this.store.currentSong.id
    const storedPosition = Math.max(0, this.store.position)
    const session = await this.ensureSystemSession()
    if (session) {
      try {
        await session.activate()
      } catch (error) {
        this.log('EXTERNAL_SESSION_ACTIVATE_FAILED', error instanceof Error ? error.message : 'unknown error')
      }
    }
    await this.syncSystemPlayback(SessionPlaybackState.PAUSE, storedPosition)
    const player = this.player
    if (player && this.sourceSongId === targetSongId) {
      try {
        if (player.state === 'paused' || player.state === 'prepared') {
          await player.play()
        } else if (player.state === 'completed') {
          this.scrobble.restart()
          player.seek(0)
          await player.play()
        } else if (player.state === 'playing') {
          return
        }
      } catch (error) {
        this.log('EXTERNAL_RESUME_PLAY_FAILED', error instanceof Error ? error.message : 'unknown error')
      }
      await this.wait(320)
      if (this.isCurrentPlayer(player, this.playerGeneration) && this.sourceSongId === targetSongId &&
        player.state === 'playing') {
        return
      }
      this.log('EXTERNAL_RESUME_NOT_PLAYING', `songId=${targetSongId} state=${player.state}`)
    }
    this.resumePosition = player?.state === 'completed' ? 0 : storedPosition
    await this.playAt(targetIndex, true, true)
  }

  /** Kit-free callbacks wired into the optionally loaded media session. */
  private sessionHandlers(): SessionHandlers {
    // A stale (already destroyed) session must not be able to drive the player
    // or overwrite preferences after the switch is turned off / a new session
    // is created.
    const generation = ++this.systemSessionGeneration
    const active = (): boolean => generation === this.systemSessionGeneration && this.mediaSessionAllowed()
    return {
      onPlay: () => { if (active()) { this.handleSystemPlay() } },
      onPause: () => { if (active()) { this.handleSystemPause() } },
      onNext: () => { if (active()) { this.next() } },
      onPrevious: () => { if (active()) { this.previous() } },
      onSeek: (time: number) => { if (active()) { this.seek(time) } },
      onToggleFavorite: (assetId: string) => {
        if (active()) { this.toggleFavorite(assetId).catch((error: Error) => this.log('SYSTEM_FAVORITE_FAILED', error.message)) }
      },
      onCycleLoopMode: () => { if (active()) { this.cycleMode() } },
      onSetLoopMode: (mode: number) => {
        if (active()) {
          this.setMode(mode === SessionLoopMode.SINGLE ? PlayMode.SINGLE :
            mode === SessionLoopMode.SHUFFLE ? PlayMode.SHUFFLE : PlayMode.LOOP)
        }
      },
      onDesktopLyricVisibilityChanged: (visible: boolean) => {
        if (!active()) { return }
        this.desktopSessionEnabled = visible
        if (this.store) { this.store.desktopLyricsVisible = visible }
        if (!this.desktopChanging && !this.desktopConfiguring) {
          AppSettings.desktopLyricsEnabled = visible
          AppSettings.saveFeature('desktop_lyrics_enabled', visible).catch(() => {})
          if (this.store) { LiveViewController.sync(this.store.currentSong, this.store.isPlaying, this.store.position, this.store.duration).catch(() => {}) }
        }
      },
      onDesktopLyricStateChanged: (locked: boolean) => {
        if (!active()) { return }
        if (this.store) { this.store.desktopLyricsLocked = locked }
        if (!this.desktopChanging && !this.desktopConfiguring) {
          AppSettings.desktopLyricsLocked = locked
          AppSettings.saveFeature('desktop_lyrics_locked', locked).catch(() => {})
        }
      }
    }
  }

  /**
   * The place in the application that resolves AVSession Kit.
   * Reachable from ensureSystemSession() after mediaSessionAllowed() returns true.
   */
  private async createSystemSession(context: common.Context): Promise<MediaSessionApi> {
    const bridge: ESObject = await import('./MediaSessionBridge')
    const factory = MediaSessionRegistry.factory
    if (!bridge || !factory) {
      throw new Error('媒体会话模块加载失败')
    }
    this.log('MEDIA_SESSION_MODULE_LOADED', 'background playback enabled')
    this.desktopConfiguring = true
    try {
      const initial: DesktopLyricConfig = {
        enabled: AppSettings.desktopLyricsEnabled,
        locked: AppSettings.desktopLyricsLocked
      }
      const session = await factory(context, this.sessionHandlers(), initial)
      this.log('MEDIA_SESSION_READY', `sessionId=${session.sessionId()}`)
      return session
    } finally {
      this.desktopConfiguring = false
    }
  }

  private async ensureSystemSession(): Promise<MediaSessionApi | undefined> {
    // Hard gate: with the switch off (or before preferences are read) nothing
    // below runs, so no dynamic import and no session API can be reached.
    if (!this.mediaSessionAllowed()) { return undefined }
    if (this.systemSession) { return this.systemSession }
    if (this.systemSessionCreation) {
      const pending = await this.systemSessionCreation
      return this.mediaSessionAllowed() ? pending : undefined
    }
    const hostContext = this.uiContext?.getHostContext()
    if (!hostContext) { return undefined }
    const context = hostContext as common.Context
    const creation = (async (): Promise<MediaSessionApi | undefined> => {
      const session = await this.createSystemSession(context)
      if (!this.mediaSessionAllowed()) {
        // Switch was turned off while the module was loading. Tear the session
        // down and never hand it out.
        await session.destroy()
        return undefined
      }
      this.systemSession = session
      this.desktopSessionEnabled = AppSettings.desktopLyricsEnabled
      return session
    })().catch((error: Error): MediaSessionApi | undefined => {
      this.log('MEDIA_SESSION_CREATE_FAILED', error.message)
      return undefined
    })
    this.systemSessionCreation = creation
    try {
      return await creation
    } finally {
      if (this.systemSessionCreation === creation) { this.systemSessionCreation = undefined }
    }
  }

  async refreshDesktopLyrics(): Promise<void> {
    const session = this.systemSession
    if (!this.mediaSessionAllowed() || !session || !this.desktopSessionEnabled || !this.store) {
      if (this.store) { this.store.desktopLyricsVisible = false }
      return
    }
    const status = await session.refreshDesktopLyrics()
    if (session !== this.systemSession) { return }
    this.store.desktopLyricsVisible = status.visible
    this.store.desktopLyricsLocked = status.locked
  }

  async setDesktopLyrics(enabled: boolean, locked: boolean): Promise<void> {
    if (this.desktopChanging) { return }
    if (enabled && !AppSettings.backgroundPlaybackEnabled) {
      throw new Error('请先开启后台播放以使用系统桌面歌词')
    }
    // Switch off: persist the preference only, without touching the media session
    // (not even reading it). This guarantees zero Kit access in this state.
    if (!this.mediaSessionAllowed()) {
      await AppSettings.saveFeature('desktop_lyrics_enabled', enabled)
      await AppSettings.saveFeature('desktop_lyrics_locked', locked)
      AppSettings.desktopLyricsEnabled = enabled
      AppSettings.desktopLyricsLocked = locked
      if (this.store) { this.store.desktopLyricsVisible = false }
      return
    }
    this.desktopChanging = true
    try {
      const session = await this.ensureSystemSession()
      if (!session) {
        if (enabled) { throw new Error('媒体会话尚未就绪') }
      } else {
        this.desktopConfiguring = true
        try { await session.configureDesktopLyrics(enabled, locked) }
        finally { this.desktopConfiguring = false }
        this.desktopSessionEnabled = enabled
      }
      await AppSettings.saveFeature('desktop_lyrics_enabled', enabled)
      await AppSettings.saveFeature('desktop_lyrics_locked', locked)
      AppSettings.desktopLyricsEnabled = enabled
      AppSettings.desktopLyricsLocked = locked
      if (enabled && this.store?.currentSong.id) {
        this.syncSystemMetadata(this.store.currentSong)
        await this.syncSystemPlayback(this.store.isPlaying ? SessionPlaybackState.PLAY :
          SessionPlaybackState.PAUSE, this.store.position)
      }
      if (this.store?.currentSong.id) {
        LiveViewController.sync(this.store.currentSong, this.store.isPlaying, this.store.position, this.store.duration).catch(() => {})
      }
    } finally {
      try { await this.refreshDesktopLyrics() } catch (_error) {}
      this.desktopChanging = false
    }
  }

  async setEffects(enabled: boolean): Promise<void> {
    const mode = enabled ? audio.AudioEffectMode.EFFECT_DEFAULT : audio.AudioEffectMode.EFFECT_NONE
    const supported = await audio.getAudioManager().getStreamManager().getAudioEffectInfoArray(audio.StreamUsage.STREAM_USAGE_MUSIC)
    if (!supported.includes(mode)) { throw new Error('当前输出设备不支持该音效模式') }
    if (this.player && ['prepared', 'playing', 'paused', 'completed'].includes(this.player.state)) {
      this.player.audioEffectMode = mode
    }
    await AppSettings.saveFeature('effects_enabled', enabled)
    AppSettings.effectsEnabled = enabled
  }

  private handleSystemPlay(): void {
    if (!this.mediaSessionAllowed()) { return }
    if (this.released || (!AppSettings.backgroundPlaybackEnabled && !this.foreground)) { return }
    if (this.externalControlInProgress || !this.store || this.store.queue.length === 0) {
      return
    }
    this.externalControlInProgress = true
    this.resumeFromExternalControl().catch((error: Error) => {
      this.log('SYSTEM_RESUME_FAILED', error.message)
      if (this.store) {
        this.store.isPlaying = false
        this.syncSystemPlayback(SessionPlaybackState.PAUSE, this.store.position)
      }
    }).finally(() => {
      this.externalControlInProgress = false
    })
  }

  private handleSystemPause(): void {
    if (!this.mediaSessionAllowed()) { return }
    if (this.player && this.player.state === 'playing') {
      this.player.pause().catch(() => {
      })
    }
  }

  private sessionLoopMode(): number {
    if (!this.store || this.store.playMode === PlayMode.LOOP) {
      return SessionLoopMode.LIST
    }
    if (this.store.playMode === PlayMode.SINGLE) {
      return SessionLoopMode.SINGLE
    }
    return SessionLoopMode.SHUFFLE
  }

  private metadataCurrent(revision: number, song: songItemType, session: MediaSessionApi): boolean {
    return revision === this.metadataRevision && !this.released && session === this.systemSession &&
      this.store?.currentSong.id === song.id && this.store?.currentSong.localUri === song.localUri
  }

  /** 歌词缓存键：节目共用主轨 id 的情况要带上 programId，否则两期节目会串歌词。 */
  private static lyricKeyOf(song: songItemType): string {
    return song.id + (song.localUri || '') + (song.programId || '')
  }

  private async writeMetadata(revision: number, song: songItemType, session: MediaSessionApi,
    metadata: SessionMetadata): Promise<void> {
    const job = this.metadataWrites.catch(() => {}).then(async () => {
      if (this.metadataCurrent(revision, song, session)) { await session.setMetadata(metadata) }
    })
    this.metadataWrites = job
    await job
  }

  refreshLocalMetadata(song: songItemType): void {
    if (!song.localUri || !this.store) { return }
    this.store.queue = this.store.queue.map((item: songItemType) => item.localUri === song.localUri ? song : item)
    if (this.store.currentSong.localUri === song.localUri) {
      this.store.currentSong = song
      this.sourceSongId = song.id
      this.syncSystemMetadata(song)
      LiveViewController.refresh(song, this.store.isPlaying, this.store.position, this.store.duration).catch(() => {})
    }
    this.persistState()
  }

  private async syncSystemMetadata(song: songItemType): Promise<void> {
    if (!this.mediaSessionAllowed()) { return }
    const revision = ++this.metadataRevision
    try {
      const session = await this.ensureSystemSession()
      if (!session) {
        return
      }
      if (!this.metadataCurrent(revision, song, session)) { return }
      // 封面：线上歌走 https url；本地/沙箱封面必须换成 PixelMap，
      // 否则播控（锁屏、灵动岛）读不到应用沙箱文件，只会显示空封面。
      const mediaImage = await SystemMediaImage.resolve(song)
      if (!this.metadataCurrent(revision, song, session)) { return }
      const metadata: SessionMetadata = {
        assetId: song.id,
        title: song.name,
        artist: song.author,
        album: song.album || '',
        duration: song.duration || this.store?.duration || 0,
        mediaImage: mediaImage,
        lyric: this.lyricSongId === PlayerController.lyricKeyOf(song) ? this.systemLyric : '',
        previousAssetId: this.store && this.store.queue.length > 1 ? 'previous' : undefined,
        nextAssetId: this.store && this.store.queue.length > 1 ? 'next' : undefined
      }
      await this.writeMetadata(revision, song, session, metadata)
      // 节目（programId）现在也能取到歌词（/voice/lyric），锁屏歌词一并写入
      if (!song.isDifm) {
        try {
          const response = await SongMetadataCache.lyrics(song)
          if (!this.metadataCurrent(revision, song, session)) { return }
          this.lyricSongId = PlayerController.lyricKeyOf(song)
          this.systemLyric = SongMetadataCache.lrc(response)
          metadata.lyric = this.systemLyric
          await this.writeMetadata(revision, song, session, metadata)
          if (this.metadataCurrent(revision, song, session) && metadata.lyric) {
            const readback = await session.readLyricMetadata()
            this.log('SYSTEM_LRC_READBACK', 'songId=' + readback.assetId + ' chars=' +
              readback.lyric.length + ' lines=' + readback.lyric.split('\n').length)
          }
        } catch (error) { this.log('DESKTOP_LYRIC_LOAD_FAILED', error instanceof Error ? error.message : 'unknown') }
      }
    } catch (error) {
      this.log('MEDIA_SESSION_METADATA_FAILED', error instanceof Error ? error.message : 'unknown error')
    }
  }

  private async syncSystemPlayback(state: number, position?: number): Promise<void> {
    // Guard before any work: callers pass neutral numbers, but the session (and
    // therefore AVSession Kit) must only be touched when the switch is on.
    if (!this.mediaSessionAllowed()) { return }
    try {
      const session = await this.ensureSystemSession()
      if (!session) {
        return
      }
      const elapsedTime = Math.max(0, position !== undefined ? position : (this.store?.position || 0))
      await session.setPlaybackState(state, elapsedTime, this.sessionLoopMode(), this.store?.currentSong.liked || false, this.store?.playbackSpeed || 1)
    } catch (error) {
      this.log('MEDIA_SESSION_STATE_FAILED', error instanceof Error ? error.message : 'unknown error')
    }
  }

  private log(event: string, detail: string): void {
    console.info(`[PlayerController][${event}] ${detail}`)
  }

  private isCurrentPlayer(player: media.AVPlayer, generation: number): boolean {
    return this.player === player && this.playerGeneration === generation
  }

  private notifyPlaybackFailure(detail: string): void {
    console.error(`[PlayerController] ${detail}`)
    if (this.store) {
      this.store.errorMessage = detail
    }
    const now = Date.now()
    if (now - this.lastFailureToastAt < 800) {
      return
    }
    this.lastFailureToastAt = now
    try {
      this.uiContext?.getPromptAction().showToast({
        message: '播放失败，请稍后重试',
        duration: 2200
      })
    } catch (error) {
      console.error(`[PlayerController] toast failed: ${error instanceof Error ? error.message : 'unknown error'}`)
    }
  }

  private async ensurePlayer(): Promise<media.AVPlayer> {
    if (this.player) {
      return this.player
    }
    if (this.playerCreation) {
      return await this.playerCreation
    }
    const creation = media.createAVPlayer()
    this.playerCreation = creation
    let player: media.AVPlayer
    try {
      player = await creation
    } finally {
      if (this.playerCreation === creation) {
        this.playerCreation = undefined
      }
    }
    if (this.player) {
      try {
        await player.release()
        this.closeLocalFile(player)
      } catch (_error) {
      }
      return this.player
    }
    const generation = ++this.playerGeneration
    this.player = player
    this.log('CREATE_PLAYER', `generation=${generation} state=${player.state}`)
    player.on('stateChange', (state: media.AVPlayerState) => {
      this.handleStateChange(player, generation, state)
    })
    player.on('speedDone', (speed: number) => {
      if (!this.isCurrentPlayer(player, generation) || !this.store) { return }
      const option = PLAYBACK_RATES.find((rate) => rate.speed === speed)
      if (option) {
        this.store.playbackSpeed = option.value
        this.syncSystemPlayback(this.store.isPlaying ? SessionPlaybackState.PLAY : SessionPlaybackState.PAUSE)
      }
    })
    player.on('timeUpdate', (time: number) => {
      if (this.isCurrentPlayer(player, generation) && this.store &&
        this.sourceSongId === this.store.currentSong.id) {
        this.store.position = Math.max(0, time)
        this.scrobble.update(time, this.store.isPlaying)
        const now = Date.now()
        const sleepDelta = now - this.lastSleepTick
        this.lastSleepTick = now
        if (this.store.isPlaying && sleepDelta > 0 && sleepDelta < 5000) {
          SleepTimerService.tick(sleepDelta)
          if (SleepTimerService.enabled && SleepTimerService.remainingMs <= 0 && !SleepTimerService.stopAfterSong) {
            SleepTimerService.cancel()
            this.pause().catch((error: Error) => this.log('SLEEP_TIMER_PAUSE_FAILED', error.message))
          }
        }
        if (now - this.lastSystemPositionSync >= 2000) {
          this.lastSystemPositionSync = now
          this.syncSystemPlayback(this.store.isPlaying ? SessionPlaybackState.PLAY :
            SessionPlaybackState.PAUSE, time)
        }
        if (now - this.lastLiveViewPositionSync >= 2000) {
          this.lastLiveViewPositionSync = now
          LiveViewController.sync(this.store.currentSong, this.store.isPlaying, time, this.store.duration)
        }
      }
    })
    player.on('durationUpdate', (duration: number) => {
      if (this.isCurrentPlayer(player, generation) && this.store &&
        this.sourceSongId === this.store.currentSong.id) {
        this.store.duration = Math.max(0, duration)
        LiveViewController.sync(this.store.currentSong, this.store.isPlaying, this.store.position, duration)
      }
    })
    player.on('error', (error) => {
      if (!this.isCurrentPlayer(player, generation)) {
        this.log('STALE_PLAYER_ERROR', `generation=${generation} message=${error.message}`)
        return
      }
      const activeSongId = this.loadingSongId || this.sourceSongId
      this.log('PLAYBACK_ERROR', `generation=${generation} songId=${activeSongId} state=${player.state} message=${error.message}`)
      if (this.store && activeSongId.length > 0 && activeSongId === this.store.currentSong.id) {
        this.store.isLoading = false
        this.store.isPlaying = false
        this.sourceSongId = ''
        this.loadingSongId = ''
        this.shouldAutoPlay = false
        this.syncSystemPlayback(SessionPlaybackState.ERROR)
        LiveViewController.stop()
        this.notifyPlaybackFailure(`AVPlayer error: ${error.message}`)
      }
    })
    return player
  }

  private handleStateChange(player: media.AVPlayer, generation: number, state: media.AVPlayerState): void {
    if (!this.isCurrentPlayer(player, generation)) {
      this.log('STALE_PLAYER_STATE', `generation=${generation} state=${state} activeGeneration=${this.playerGeneration}`)
      return
    }
    if (!this.store) {
      return
    }
    this.log('STATE_CHANGE', `generation=${generation} state=${state} sourceSongId=${this.sourceSongId} loadingSongId=${this.loadingSongId} storeSongId=${this.store.currentSong.id}`)
    if (state === 'initialized') {
      if (this.sourceSongId.length === 0 || this.sourceSongId !== this.store.currentSong.id) {
        return
      }
      const preparingSongId = this.sourceSongId
      this.syncSystemPlayback(SessionPlaybackState.PREPARE)
      player.prepare().catch(() => {
        if (this.isCurrentPlayer(player, generation) && this.store && preparingSongId === this.store.currentSong.id) {
          this.store.isLoading = false
          this.store.isPlaying = false
          this.sourceSongId = ''
          this.loadingSongId = ''
          this.shouldAutoPlay = false
          this.notifyPlaybackFailure('audio resource prepare failed')
        }
      })
    } else if (state === 'prepared') {
      if (this.sourceSongId.length === 0 || this.sourceSongId !== this.store.currentSong.id) {
        return
      }
      const expectedDuration = this.store.currentSong.duration
      player.loop = false
      try { player.setSpeed(nearestPlaybackRate(this.store.playbackSpeed).speed) }
      catch (error) { this.store.playbackSpeed = 1; this.log('SPEED_FAILED', String(error)) }
      try { player.audioEffectMode = !this.effectSource && AppSettings.effectsEnabled ? audio.AudioEffectMode.EFFECT_DEFAULT : audio.AudioEffectMode.EFFECT_NONE }
      catch (error) { this.log('AUDIO_EFFECT_FAILED', String(error)) }
      this.store.duration = Math.max(0, player.duration)
      this.store.isLoading = false
      this.loadingSongId = ''
      this.syncSystemMetadata(this.store.currentSong)
      this.syncSystemPlayback(SessionPlaybackState.PAUSE)
      LiveViewController.sync(this.store.currentSong, false, this.store.position, this.store.duration)
      this.log('PREPARED', `generation=${generation} songId=${this.sourceSongId} expectedDuration=${expectedDuration} actualDuration=${player.duration} autoPlay=${this.shouldAutoPlay}`)
      if (this.resumePosition > 0) {
        player.seek(this.resumePosition)
        this.resumePosition = 0
      }
      if (this.shouldAutoPlay && (AppSettings.backgroundPlaybackEnabled || this.foreground)) {
        player.play().catch(() => {
          if (this.isCurrentPlayer(player, generation) && this.store) {
            this.store.isPlaying = false
            this.notifyPlaybackFailure('audio resource play failed')
          }
        })
      }
    } else if (state === 'playing') {
      if (!AppSettings.backgroundPlaybackEnabled && !this.foreground) {
        this.shouldAutoPlay = false
        player.pause().catch((error: Error) => this.log('FOREGROUND_PAUSE_FAILED', error.message))
        return
      }
      if (this.sourceSongId !== this.store.currentSong.id) {
        return
      }
      player.loop = false
      this.store.isPlaying = true
      this.prefetchQueueTail()
      this.scrobble.update(Math.max(0, player.currentTime), true)
      this.store.isLoading = false
      this.syncSystemPlayback(SessionPlaybackState.PLAY)
      LiveViewController.sync(this.store.currentSong, true, this.store.position, this.store.duration)
      this.persistState()
      this.log('PLAYING_CONFIRMED', `generation=${generation} songId=${this.sourceSongId} duration=${player.duration}`)
    } else if (state === 'paused') {
      this.scrobble.update(Math.max(0, player.currentTime), this.store.isPlaying)
      this.scrobble.discontinuity()
      if (this.sourceSongId === this.store.currentSong.id) {
        this.store.isPlaying = false
        this.syncSystemPlayback(SessionPlaybackState.PAUSE)
        this.store.position = Math.max(0, player.currentTime)
        LiveViewController.sync(this.store.currentSong, false, this.store.position, this.store.duration)
        this.persistState()
      }
    } else if (state === 'completed') {
      if (this.sourceSongId !== this.store.currentSong.id) {
        return
      }
      // 定时关闭：播完整首歌后停止
      if (SleepTimerService.consumePendingStop()) {
        this.pause().catch((error: Error) => this.log('SLEEP_TIMER_PENDING_STOP_FAILED', error.message))
        return
      }
      this.store.isPlaying = false
      this.syncSystemPlayback(SessionPlaybackState.COMPLETED)
      this.store.position = this.store.duration
      this.scrobble.update(this.store.duration, true)
      this.scrobble.completed(this.store.currentSong, this.store.duration).catch((error: Error) => {
        this.log('SCROBBLE_FAILED', error.message)
      })
      LiveViewController.sync(this.store.currentSong, false, this.store.position, this.store.duration)
      this.handleCompleted()
    } else if (state === 'error') {
      const activeSongId = this.loadingSongId || this.sourceSongId
      if (activeSongId === this.store.currentSong.id) {
        this.store.isPlaying = false
        this.store.isLoading = false
        this.sourceSongId = ''
        this.loadingSongId = ''
        this.shouldAutoPlay = false
        this.resumePosition = 0
        this.syncSystemPlayback(SessionPlaybackState.ERROR)
        LiveViewController.stop()
      }
    }
  }

  private persistState(): void {
    if (!this.store) {
      return
    }
    LiveViewController.setPlaybackMode(this.store.playMode)
    if (AppSettings.context) {
      const song = this.store.currentSong
      const state: MusicWidgetState = this.store.queue.length ? { songName: song.name, artist: song.author, songId: song.id,
        isPlaying: this.store.isPlaying, liked: song.liked || false, playMode: this.store.playMode,
        cover: song.img || song.remoteImg || '', isRoaming: this.store.isRoaming,
        fmMode: AppSettings.fmMode, fmSubmode: AppSettings.fmSubmode } : MusicWidgetService.empty()
      MusicWidgetService.publish(AppSettings.context, state).catch(() => {})
    }
    AppSettings.savePlayerState(this.store).catch(() => {
    })
  }

  private async replacePlayerForSongSwitch(requestToken: number): Promise<media.AVPlayer | undefined> {
    const player = this.player
    const oldGeneration = this.playerGeneration
    this.sourceSongId = ''
    this.loadingSongId = ''
    this.shouldAutoPlay = false
    if (this.store) {
      this.store.isPlaying = false
    }
    if (player) {
      this.player = undefined
      ++this.playerGeneration
      this.log('RELEASE_OLD_PLAYER', `requestToken=${requestToken} generation=${oldGeneration} state=${player.state}`)
      try {
        await player.release()
        this.closeLocalFile(player)
        this.log('OLD_PLAYER_RELEASED', `requestToken=${requestToken} generation=${oldGeneration}`)
      } catch (error) {
        this.closeLocalFile(player)
        this.log('OLD_PLAYER_RELEASE_FAILED', `requestToken=${requestToken} generation=${oldGeneration} message=${error instanceof Error ? error.message : 'unknown error'}`)
      }
    }
    if (requestToken !== this.playRequestToken) {
      this.log('STALE_REQUEST', `stage=afterRelease requestToken=${requestToken} activeToken=${this.playRequestToken}`)
      return undefined
    }
    return await this.ensurePlayer()
  }

  private hasReusableSource(songId: string): boolean {
    return songId.length > 0 && (this.sourceSongId === songId || this.loadingSongId === songId)
  }

  private async resolveSongResource(song: songItemType, requestToken: number): Promise<SongAudioResource> {
    let resource: SongAudioResource | undefined
    if (song.isCloud) {
      resource = await CloudService.playback(song.id)
    } else if (song.isDifm) {
      if (!/^https?:\/\//i.test(song.url)) { throw new Error('频道音源已失效，请返回音乐电台刷新曲目') }
      resource = { url: song.url, requestedLevel: '', selectedLevel: '', actualLevel: '',
        size: 0, type: '', encodeType: '', trial: false }
    } else if (song.programId) {
      resource = await RadioService.audio(song.id)
    } else if (song.isVoice) {
      resource = await SongQualityService.playbackAtLevel(song.id, 'standard')
      if (!resource && song.url) {
        resource = { url: song.url, requestedLevel: '', selectedLevel: '', actualLevel: '',
          size: 0, type: '', encodeType: '', trial: false }
      }
    } else {
      resource = await SongQualityService.playback(song.id, this.store?.quality || 'exhigh')
    }
    if (!resource) { throw new Error('暂无可播放音源') }
    if (requestToken === this.playRequestToken && this.store) {
      this.store.actualQuality = resource.actualLevel
      this.scrobble.setTrial(resource.trial)
      this.log('QUALITY_RESOLVED', `songId=${song.id} requested=${resource.requestedLevel} selected=${resource.selectedLevel} actual=${resource.actualLevel}`)
    }
    return resource
  }

  private async attachEffects(player: media.AVPlayer, requestToken: number, song: songItemType,
    uri: string, fd: number, length: number): Promise<boolean> {
    const context = AppSettings.context
    if (!context) { return false }
    try {
      await AudioEffectService.init(context)
      if (!AudioEffectService.enabled()) { return false }
      const processed = await AudioEffectService.processSource(context, {
        uri: uri, fd: fd, length: length, duration: song.duration || this.store?.duration || 0
      })
      if (requestToken !== this.playRequestToken || this.player !== player || this.store?.currentSong.id !== song.id) {
        processed.cancel()
        return true
      }
      this.effectSource = processed
      this.store.effectsApplied = true
      this.sourceSongId = song.id
      player.dataSrc = processed.descriptor()
      return true
    } catch (error) {
      if (requestToken !== this.playRequestToken || this.player !== player) { return true }
      this.effectSource?.cancel()
      this.effectSource = undefined
      if (this.store) { this.store.effectsApplied = false }
      const message = error instanceof Error ? error.message : '音效处理失败'
      this.log('EFFECT_FALLBACK', message)
      if (this.store) { this.store.errorMessage = '音效未应用，正在播放原音：' + message }
      return false
    }
  }

  async playAt(index: number, autoPlay: boolean = true, forceReload: boolean = false): Promise<void> {
    if (this.released || (!AppSettings.backgroundPlaybackEnabled && !this.foreground)) { return }
    if (!this.store || this.store.queue.length === 0) {
      this.log('PLAY_AT_IGNORED', 'reason=emptyQueue')
      return
    }
    const safeIndex = Math.max(0, Math.min(index, this.store.queue.length - 1))
    const song = this.store.queue[safeIndex]
    this.log('PLAY_AT_START', `targetSongId=${song.id} targetName=${song.name} index=${safeIndex} autoPlay=${autoPlay} forceReload=${forceReload} sourceSongId=${this.sourceSongId} loadingSongId=${this.loadingSongId}`)
    if (!forceReload && this.hasReusableSource(song.id) && this.sourceLocalUri === (song.localUri || '')) {
      this.log('REUSE_SOURCE', `songId=${song.id} index=${safeIndex} playerState=${this.player ? this.player.state : 'none'}`)
      this.store.selectAt(safeIndex, true)
      this.store.errorMessage = ''
      this.persistState()
      this.syncSystemMetadata(song)
      if (autoPlay && this.loadingSongId.length === 0) {
        const reusablePlayer = await this.ensurePlayer()
        if (reusablePlayer.state === 'paused' || reusablePlayer.state === 'prepared') {
          await reusablePlayer.play()
        } else if (reusablePlayer.state === 'completed') {
          this.scrobble.restart()
          reusablePlayer.seek(0)
          await reusablePlayer.play()
        }
      }
      return
    }

    const requestToken = ++this.playRequestToken
    this.sourceLocalUri = song.localUri || ''
    if (!forceReload) {
      // 切歌前：若上一首实际听歌时长 > 60s，补打卡（submit 已同步置位，与随后的 reset 不冲突）
      this.scrobble.switchOut(this.store.currentSong, this.store.duration)
        .catch((error: Error) => this.log('SCROBBLE_SWITCH_FAILED', error.message))
      this.scrobble.reset()
    }
    this.store.actualQuality = ''
    if (!forceReload) {
      this.resumePosition = 0
    }
    this.store.selectAt(safeIndex, forceReload)
    this.store.isLoading = true
    this.store.isPlaying = false
    this.store.errorMessage = ''
    this.persistState()
    this.syncSystemMetadata(song)
    this.syncSystemPlayback(SessionPlaybackState.PREPARE, forceReload ? this.store.position : 0)
    let player: media.AVPlayer | undefined
    try {
      player = await this.replacePlayerForSongSwitch(requestToken)
    } catch (error) {
      if (requestToken === this.playRequestToken) {
        this.store.isLoading = false
        this.store.isPlaying = false
        this.notifyPlaybackFailure(error instanceof Error ? error.message : 'player initialization failed')
      }
      return
    }
    if (!player || requestToken !== this.playRequestToken) {
      this.log('STALE_REQUEST', `stage=playerReady requestToken=${requestToken} activeToken=${this.playRequestToken}`)
      return
    }
    // The previous AVPlayer is released by now, so its descriptor is no longer read.
    this.closeAudioStream()
    const generation = this.playerGeneration
    this.loadingSongId = song.id
    this.shouldAutoPlay = autoPlay
    try {
      if (song.localUri) {
        const file = await LocalLibrary.open(song.localUri, song.localManaged)
        let attached = false
        try {
          const stat = await fileIo.stat(file.fd)
          if (requestToken !== this.playRequestToken || !this.isCurrentPlayer(player, generation)) { return }
          if (!stat.size) { throw new Error('本地音频文件为空') }
          if (await this.attachEffects(player, requestToken, song, song.localUri, file.fd, stat.size)) { return }
          this.sourceSongId = song.id
          this.localFiles.set(player, file)
          attached = true
          player.fdSrc = { fd: file.fd, offset: 0, length: stat.size }
        } finally { if (!attached) { await fileIo.close(file) } }
        return
      }
      const resource = await this.resolveSongResource(song, requestToken)
      if (requestToken !== this.playRequestToken || this.store.currentSong.id !== song.id ||
        !this.isCurrentPlayer(player, generation)) {
        this.log('STALE_REQUEST', `stage=urlResolved requestToken=${requestToken} activeToken=${this.playRequestToken} targetSongId=${song.id} storeSongId=${this.store?.currentSong.id} generation=${generation} activeGeneration=${this.playerGeneration}`)
        return
      }
      if (await this.attachEffects(player, requestToken, song, resource.url, -1, resource.size)) { return }
      if (AppSettings.streamingPlaybackEnabled) {
        if (resource.size > 0) {
          // Range-backed streaming: only a bounded window is resident, so a 100 MB+
          // FLAC starts playing after ~1 MB instead of being materialised in RAM first.
          const stream = new StreamingAudioSource(resource.url, resource.size)
          this.audioStream = stream
          await stream.preload()
          if (requestToken !== this.playRequestToken || this.store.currentSong.id !== song.id ||
            !this.isCurrentPlayer(player, generation)) {
            if (this.audioStream === stream) { this.audioStream = undefined }
            stream.cancel()
            return
          }
          this.sourceSongId = song.id
          this.log('SET_STREAMING_SOURCE', `requestToken=${requestToken} generation=${generation} songId=${song.id} ${stream.stats()}`)
          player.dataSrc = stream.descriptor()
        } else {
          // Live radio / programme / voice streams have no declared size and cannot
          // be range-requested; let AVPlayer stream the network source directly.
          this.sourceSongId = song.id
          this.log('SET_NETWORK_SOURCE', `requestToken=${requestToken} generation=${generation} songId=${song.id}`)
          player.url = secureAudioUrl(resource.url)
        }
      } else {
        // Non-streaming (original) strategy: materialise the COMPLETE file in memory
        // before handing it to AVPlayer, exactly as the pre-streaming code did. The
        // whole song is resident in RAM before playback begins, so the loading state
        // persists until the download finishes — there is never a "load while playing"
        // window. This is the required fallback for devices / VMs whose AVPlayer
        // cannot consume the Range-backed dataSrc. size is forwarded only for the
        // completeness check, not to branch into a streaming path.
        const load = new MemoryAudioLoad()
        this.audioLoad = load
        const source = await load.load(resource.url, resource.size)
        if (requestToken !== this.playRequestToken || this.store.currentSong.id !== song.id ||
          !this.isCurrentPlayer(player, generation)) {
          if (this.audioLoad === load) { this.audioLoad = undefined }
          return
        }
        this.audioLoad = undefined
        this.sourceSongId = song.id
        this.log('SET_MEMORY_SOURCE', `requestToken=${requestToken} generation=${generation} songId=${song.id} bytes=${source.size}`)
        // The descriptor reads from the in-memory chunks; AVPlayer never touches the
        // network again until this player is released.
        player.dataSrc = source.descriptor()
      }
    } catch (error) {
      if (requestToken !== this.playRequestToken) {
        return
      }
      this.store.isLoading = false
      this.store.isPlaying = false
      this.sourceSongId = ''
      this.loadingSongId = ''
      this.shouldAutoPlay = false
      this.resumePosition = 0
      this.closeAudioStream()
      this.store.actualQuality = ''
      this.notifyPlaybackFailure(error instanceof Error ? error.message : 'unable to load audio')
    }
  }

  async setQueue(queue: songItemType[], index: number = 0, autoPlay: boolean = true): Promise<void> {
    if (!this.store) {
      return
    }
    // 换队列时先摘掉续歌钩子，避免上个场景（私人漫游）继续给新队列续歌
    this.queueFiller = undefined
    this.store.isRoaming = false
    this.refillRequest = undefined
    if (queue.length === 0) {
      await this.clearQueue()
      return
    }
    const safeIndex = Math.max(0, Math.min(index, queue.length - 1))
    const targetSong = queue[safeIndex]
    const preservePlayback = this.hasReusableSource(targetSong.id)
    this.store.setQueue(queue, safeIndex, preservePlayback)
    this.persistState()
    await this.playAt(this.store.currentIndex, autoPlay)
  }

  /** 挂载后若已经在播放最后一首，立即开始补歌。 */
  setQueueFiller(filler?: (isActive: () => boolean) => Promise<number>): void {
    this.queueFiller = filler
    if (this.store) {
      this.store.isRoaming = !!filler
      if (filler && this.store.playMode === PlayMode.SHUFFLE) { this.store.playMode = PlayMode.LOOP }
      this.persistState()
    }
    this.refillRequest = undefined
    this.prefetchQueueTail()
  }

  private prefetchQueueTail(): void {
    if (this.queueFiller && this.store?.isPlaying &&
      this.store.currentIndex === this.store.queue.length - 1) {
      this.requestQueueRefill().catch(() => {})
    }
  }

  private requestQueueRefill(): Promise<number> {
    if (this.refillRequest) {
      return this.refillRequest
    }
    const filler = this.queueFiller
    if (!filler) {
      return Promise.resolve(0)
    }
    const request = filler(() => this.queueFiller === filler)
    this.refillRequest = request
    request.finally(() => {
      if (this.refillRequest === request) {
        this.refillRequest = undefined
      }
    }).catch(() => {})
    return request
  }

  /** 当前队列快照（续歌去重、页面展示用）。 */
  queueSnapshot(): songItemType[] {
    return this.store ? this.store.queue.slice() : []
  }

  /** 喜欢状态在应用与桌面卡片之间保持一致。 */
  updateLiked(songId: string, liked: boolean): void {
    if (!this.store) { return }
    this.store.queue.forEach((song: songItemType) => { if (song.id === songId) { song.liked = liked } })
    if (this.store.currentSong.id === songId) {
      this.store.currentSong.liked = liked
      this.persistState()
      this.syncSystemPlayback(this.store.isPlaying ? SessionPlaybackState.PLAY : SessionPlaybackState.PAUSE)
      LiveViewController.sync(this.store.currentSong, this.store.isPlaying, this.store.position, this.store.duration).catch(() => {})
    }
  }

  /** 往队尾追加歌曲，不改当前播放位置；返回实际追加数量。 */
  appendToQueue(songs: songItemType[]): number {
    if (!this.store || songs.length === 0) {
      return 0
    }
    const queue = this.store.queue.concat(songs)
    this.store.setQueue(queue, this.store.currentIndex, true)
    this.persistState()
    return songs.length
  }

  async insertNext(songs: songItemType[]): Promise<void> {
    if (!this.store || songs.length === 0) { return }
    if (!this.store.hasQueue()) {
      this.store.setQueue(songs, 0, false)
      this.persistState()
      return
    }
    const queue = this.store.queue.slice()
    queue.splice(this.store.currentIndex + 1, 0, ...songs)
    this.store.setQueue(queue, this.store.currentIndex, true)
    this.persistState()
  }

  async toggle(): Promise<void> {
    if (this.released || (!AppSettings.backgroundPlaybackEnabled && !this.foreground)) { return }
    if (!this.store || this.store.queue.length === 0 || this.store.isLoading) {
      return
    }
    const player = await this.ensurePlayer()
    if (player.state === 'playing') {
      await player.pause()
    } else if (player.state === 'paused' || player.state === 'prepared') {
      await player.play()
    } else if (player.state === 'completed') {
      this.scrobble.restart()
      player.seek(0)
      await player.play()
    } else {
      await this.playAt(this.store.currentIndex, true)
    }
  }

  async pause(): Promise<void> {
    if (this.player && this.player.state === 'playing') {
      await this.player.pause()
    }
  }

  async previous(): Promise<void> {
    if (!this.store || this.store.queue.length === 0) {
      return
    }
    if (this.store.position > 5000) {
      this.seek(0)
      return
    }
    let index = this.store.currentIndex <= 0 ? this.store.queue.length - 1 : this.store.currentIndex - 1
    if (!this.queueFiller && this.store.playMode === PlayMode.SHUFFLE && this.store.queue.length > 1) {
      index = this.randomIndex()
    }
    await this.playAt(index, true)
  }

  private randomIndex(): number {
    if (!this.store || this.store.queue.length <= 1) {
      return 0
    }
    let index = this.store.currentIndex
    while (index === this.store.currentIndex) {
      index = Math.floor(Math.random() * this.store.queue.length)
    }
    return index
  }

  async next(): Promise<void> {
    if (!this.store || this.store.queue.length === 0) {
      return
    }
    let index = this.store.currentIndex + 1
    if (!this.queueFiller && this.store.playMode === PlayMode.SHUFFLE && this.store.queue.length > 1) {
      index = this.randomIndex()
    } else if (index >= this.store.queue.length) {
      // 私人漫游：手动点下一首到队尾时也续歌，而不是回到第一首
      if (this.queueFiller) {
        await this.advancePastEnd()
        return
      }
      index = 0
    }
    await this.playAt(index, true)
  }

  /**
   * 播到队列末尾：挂了续歌钩子（私人漫游）就先取一批追加，再从下一首继续；
   * 钩子缺失或没取到歌时退回原来的「从头循环」。
   */
  private async advancePastEnd(): Promise<void> {
    const token = this.playRequestToken
    const filler = this.queueFiller
    if (!filler) {
      await this.playAt(0, true)
      return
    }
    try {
      const added = await this.requestQueueRefill()
      if (added > 0 && token === this.playRequestToken && this.queueFiller === filler && this.store) {
        await this.playAt(this.store.currentIndex + 1, true)
        return
      }
    } catch (_error) {
    }
    if (token === this.playRequestToken && this.queueFiller === filler && this.store) {
      await this.playAt(0, true)
    }
  }

  private handleCompleted(): void {
    if (this.released || (!AppSettings.backgroundPlaybackEnabled && !this.foreground)) { return }
    if (!this.store || this.store.queue.length === 0) {
      return
    }
    if (this.store.playMode === PlayMode.SINGLE) {
      this.scrobble.restart()
      this.seek(0)
      this.player?.play()
      return
    }
    if (this.store.playMode === PlayMode.SHUFFLE) {
      this.next()
      return
    }
    if (this.store.currentIndex >= this.store.queue.length - 1) {
      // 私人漫游等无限队列在这里续歌，其余场景保持从头循环
      this.advancePastEnd()
    } else {
      this.playAt(this.store.currentIndex + 1, true)
    }
  }

  seek(position: number): void {
    this.scrobble.discontinuity()
    if (!this.player || !this.store || this.store.queue.length === 0 || this.sourceSongId !== this.store.currentSong.id) {
      return
    }
    const safePosition = Math.max(0, Math.min(position, this.store.duration))
    this.player.seek(safePosition)
    this.store.position = safePosition
    this.syncSystemPlayback(this.store.isPlaying ? SessionPlaybackState.PLAY :
      SessionPlaybackState.PAUSE, safePosition)
    LiveViewController.sync(this.store.currentSong, this.store.isPlaying, safePosition, this.store.duration)
  }

  cycleMode(): void {
    if (!this.store) {
      return
    }
    const next = this.store.playMode === PlayMode.LOOP ? PlayMode.SINGLE :
      this.store.playMode === PlayMode.SINGLE && !this.queueFiller ? PlayMode.SHUFFLE : PlayMode.LOOP
    this.setMode(next)
  }

  setMode(mode: PlayMode): void {
    if (!this.store) { return }
    this.store.playMode = this.queueFiller && mode === PlayMode.SHUFFLE ? PlayMode.LOOP : mode
    this.persistState()
    this.syncSystemPlayback(this.store.isPlaying ? SessionPlaybackState.PLAY :
      SessionPlaybackState.PAUSE)
    if (this.player) {
      const validStates: media.AVPlayerState[] = ['prepared', 'playing', 'paused', 'completed']
      if (validStates.indexOf(this.player.state) >= 0) {
        this.player.loop = false
      }
    }
  }

  async changeQuality(level: string): Promise<void> {
    if (!this.store) { return }
    if (this.store.quality === level && this.store.actualQuality === level &&
      this.sourceSongId === this.store.currentSong.id) { return }
    const wasPlaying = this.store.isPlaying
    this.resumePosition = this.store.position
    this.store.quality = level
    await this.playAt(this.store.currentIndex, wasPlaying, true)
  }

  async removeAt(index: number): Promise<void> {
    await this.removeMany([index])
  }

  moveQueueItem(from: number, to: number): boolean {
    if (!this.store || from < 0 || to < 0 || from >= this.store.queue.length || to >= this.store.queue.length) { return false }
    if (from === to) { return true }
    const queue = this.store.queue.slice()
    const moved = queue.splice(from, 1)[0]
    queue.splice(to, 0, moved)
    let current = this.store.currentIndex
    if (current === from) { current = to }
    else if (from < current && to >= current) { current-- }
    else if (from > current && to <= current) { current++ }
    this.store.setQueue(queue, current, true)
    this.persistState()
    this.prefetchQueueTail()
    return true
  }

  async removeMany(indices: number[]): Promise<void> {
    if (!this.store) { return }
    const selected = new Set(indices.filter((index: number) => index >= 0 && index < this.store!.queue.length))
    if (!selected.size) { return }
    const current = this.store.currentIndex
    const playing = this.store.isPlaying
    const queue = this.store.queue.filter((_song: songItemType, index: number) => !selected.has(index))
    if (!queue.length) { await this.clearQueue(); return }
    const nextIndex = Math.min(current - indices.filter((index: number) => index < current && selected.has(index))
      .filter((index: number, position: number, list: number[]) => list.indexOf(index) === position).length, queue.length - 1)
    this.store.setQueue(queue, Math.max(0, nextIndex), !selected.has(current))
    this.persistState()
    if (selected.has(current)) { await this.playAt(this.store.currentIndex, playing) }
    if (this.queueFiller && this.store.queue.length === 1) { this.requestQueueRefill().catch(() => {}) }
  }

  private async stopAndClearSource(): Promise<void> {
    const requestToken = ++this.playRequestToken
    ++this.metadataRevision
    this.lyricSongId = ''
    this.systemLyric = ''
    this.sourceLocalUri = ''
    this.sourceSongId = ''
    this.loadingSongId = ''
    this.shouldAutoPlay = false
    this.resumePosition = 0
    if (!this.player && this.playerCreation) {
      try {
        await this.playerCreation
      } catch (_error) {
      }
    }
    const player = this.player
    const generation = this.playerGeneration
    if (player) {
      this.player = undefined
      ++this.playerGeneration
      this.log('RELEASE_PLAYER_FOR_CLEAR', `requestToken=${requestToken} generation=${generation} state=${player.state}`)
      try {
        await player.release()
        this.closeLocalFile(player)
      } catch (error) {
        this.closeLocalFile(player)
        this.log('RELEASE_PLAYER_FOR_CLEAR_FAILED', `generation=${generation} message=${error instanceof Error ? error.message : 'unknown error'}`)
      }
    }
    this.closeAudioStream()
    this.syncSystemPlayback(SessionPlaybackState.STOP, 0)
    LiveViewController.stop()
  }

  async clearQueue(): Promise<void> {
    if (!this.store) {
      return
    }
    this.queueFiller = undefined
    this.refillRequest = undefined
    this.store.isRoaming = false
    this.store.clearQueue()
    await this.stopAndClearSource()
    this.persistState()
  }
}

export const playerController = PlayerController.getInstance()
