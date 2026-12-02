import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { fileIo } from '@kit.CoreFileKit'
import { media } from '@kit.MediaKit'
import { NativeEffects } from 'libmusic_effects.so'
import { AudioEffectConfig, AudioEffectPreset, AudioEffectState, audioEffectCatalog } from '../models/audioEffects'
import { StreamingDownload } from './StreamingAudio'

export interface EffectSourceInput { uri: string; fd: number; length: number; duration: number }
interface EffectJob { id: number; cancelled: boolean; native?: NativeEffects; download?: StreamingDownload }

/** A completed PCM WAV: reads are immediate; AVPlayer never waits on the processing worker. */
export class EffectAudioSource {
  private file: fileIo.File
  private size: number
  private position: number = 0
  private closed: boolean = false
  private path: string
  constructor(path: string) {
    this.path = path
    this.file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY)
    this.size = fileIo.statSync(this.file.fd).size
  }
  descriptor(): media.AVDataSrcDescriptor {
    return { fileSize: this.size, callback: (buffer: ArrayBuffer, length: number, pos?: number): number => {
      if (this.closed) { return 0 }
      const start = pos === undefined ? this.position : Math.max(0, pos)
      const wanted = Math.min(length, buffer.byteLength, this.size - start)
      if (wanted <= 0) { return 0 }
      const received = fileIo.readSync(this.file.fd, buffer, { offset: start, length: wanted })
      this.position = start + received
      return received
    } }
  }
  cancel(): void {
    if (this.closed) { return }
    this.closed = true
    try { fileIo.closeSync(this.file) } catch (_error) {}
    try { fileIo.unlinkSync(this.path) } catch (_error) {}
  }
}

export class AudioEffectService {
  private static readonly STORE: string = 'native_audio_effects'
  private static readonly MAX_BYTES: number = 256 * 1024 * 1024
  private static context?: common.Context
  private static loading?: Promise<void>
  private static library?: Promise<NativeEffects>
  private static state: AudioEffectState = new AudioEffectState()
  private static saving: Promise<void> = Promise.resolve()
  private static listeners: Set<() => void> = new Set()
  private static active?: EffectJob
  private static sequence: number = 0

  static async init(context: common.Context): Promise<void> {
    AudioEffectService.context = context
    if (!AudioEffectService.loading) { AudioEffectService.loading = AudioEffectService.load(context) }
    await AudioEffectService.loading
  }
  private static async load(context: common.Context): Promise<void> {
    const store = await preferences.getPreferences(context, AudioEffectService.STORE)
    const raw = await store.get('state', '')
    if (typeof raw === 'string' && raw) {
      try { AudioEffectService.state = AudioEffectService.normalize(JSON.parse(raw) as AudioEffectState) } catch (_error) {}
    }
    const dir = AudioEffectService.directory(context)
    try {
      for (const file of fileIo.listFileSync(dir)) {
        if (/^(effect|source)-\d+-\d+\.(wav|audio)$/.test(file)) { try { fileIo.unlinkSync(dir + '/' + file) } catch (_error) {} }
      }
    } catch (_error) {}
    AudioEffectService.publish()
  }
  private static normalize(value: AudioEffectState): AudioEffectState {
    const next = new AudioEffectState()
    if (!value || typeof value !== 'object') { return next }
    next.enabled = value.enabled === true
    next.selectedId = typeof value.selectedId === 'string' ? value.selectedId : 'eq-default'
    next.config = AudioEffectConfig.normalize(value.config)
    next.mixPath = typeof value.mixPath === 'string' ? value.mixPath : ''
    next.mixName = typeof value.mixName === 'string' ? value.mixName : ''
    for (const custom of value.custom || []) {
      if (!custom || typeof custom.id !== 'string' || !custom.id.startsWith('custom-') || !custom.title || next.custom.some((item: AudioEffectPreset) => item.id === custom.id)) { continue }
      next.custom.push({ id: custom.id, title: custom.title.slice(0, 40), category: '自定义', config: AudioEffectConfig.normalize(custom.config) })
    }
    if (!audioEffectCatalog().concat(next.custom).some((item: AudioEffectPreset) => item.id === next.selectedId)) {
      next.selectedId = 'eq-default'; next.config = new AudioEffectConfig()
    }
    next.config.mixUri = next.mixPath
    return next
  }
  static snapshot(): AudioEffectState { return AudioEffectService.normalize(AudioEffectService.state) }
  static catalog(): AudioEffectPreset[] { return audioEffectCatalog().concat(AudioEffectService.snapshot().custom) }
  static enabled(): boolean { return AudioEffectService.state.enabled }
  static subscribe(listener: () => void): void { AudioEffectService.listeners.add(listener) }
  private static publish(): void {
    AppStorage.setOrCreate<number>('audioEffectsVersion', (AppStorage.get<number>('audioEffectsVersion') || 0) + 1)
    AppStorage.setOrCreate<boolean>('audioEffectsEnabled', AudioEffectService.state.enabled)
  }
  private static async native(): Promise<NativeEffects> {
    if (!AudioEffectService.library) { AudioEffectService.library = import('libmusic_effects.so').then((module) => module.default) }
    try { return await AudioEffectService.library } catch (_error) {
      AudioEffectService.library = undefined
      throw new Error('这台设备暂时无法加载音效组件，普通播放仍可使用')
    }
  }
  static async supportedNodes(): Promise<number[]> {
    try { return (await AudioEffectService.native()).supportedNodes() } catch (error) {
      AudioEffectService.report(error instanceof Error ? error.message : '无法查询设备音效能力')
      return []
    }
  }
  private static report(message: string): void { AppStorage.setOrCreate<string>('audioEffectsError', message) }
  private static async save(next: AudioEffectState): Promise<void> {
    const context = AudioEffectService.context
    if (!context) { throw new Error('音效设置尚未初始化') }
    const normalized = AudioEffectService.normalize(next)
    const job = AudioEffectService.saving.catch(() => {}).then(async () => {
      const store = await preferences.getPreferences(context, AudioEffectService.STORE)
      await store.put('state', JSON.stringify(normalized)); await store.flush()
      const shouldReload = AudioEffectService.state.enabled !== normalized.enabled ||
        (normalized.enabled && JSON.stringify(AudioEffectService.state.config) !== JSON.stringify(normalized.config))
      AudioEffectService.state = normalized
      AudioEffectService.publish()
      if (shouldReload) {
        AudioEffectService.cancelProcessing()
        for (const listener of AudioEffectService.listeners) { try { listener() } catch (_error) {} }
      }
    })
    AudioEffectService.saving = job
    await job
  }
  static async setEnabled(enabled: boolean): Promise<void> {
    const next = AudioEffectService.snapshot()
    if (enabled && !(await AudioEffectService.supportedNodes()).includes(next.config.nodeType)) { throw new Error('这台设备不支持所选音效，请选择其他效果') }
    next.enabled = enabled; await AudioEffectService.save(next)
    AudioEffectService.report('')
  }
  static async select(id: string): Promise<void> {
    const preset = AudioEffectService.catalog().find((item: AudioEffectPreset) => item.id === id)
    if (!preset) { throw new Error('音效已删除，请重新选择') }
    const next = AudioEffectService.snapshot()
    if (next.enabled && !(await AudioEffectService.supportedNodes()).includes(preset.config.nodeType)) { throw new Error('这台设备不支持该音效') }
    next.selectedId = id; next.config = AudioEffectConfig.normalize(preset.config); next.config.mixUri = next.mixPath
    await AudioEffectService.save(next)
  }
  static async apply(config: AudioEffectConfig): Promise<void> {
    const next = AudioEffectService.snapshot(); next.config = AudioEffectConfig.normalize(config)
    next.config.mixUri = next.mixPath; await AudioEffectService.save(next)
  }
  static async saveCustom(name: string, config: AudioEffectConfig, id: string = ''): Promise<void> {
    const title = name.trim().slice(0, 40)
    if (!title) { throw new Error('请填写音效名称') }
    const next = AudioEffectService.snapshot()
    const customId = id.startsWith('custom-') ? id : 'custom-' + Date.now() + '-' + (++AudioEffectService.sequence)
    const preset: AudioEffectPreset = { id: customId, title: title, category: '自定义', config: AudioEffectConfig.normalize(config) }
    next.custom = next.custom.filter((item: AudioEffectPreset) => item.id !== customId).concat([preset])
    next.selectedId = customId; next.config = preset.config
    await AudioEffectService.save(next)
  }
  static async deleteCustom(id: string): Promise<void> {
    const next = AudioEffectService.snapshot(); next.custom = next.custom.filter((item: AudioEffectPreset) => item.id !== id)
    if (next.selectedId === id) { next.selectedId = 'eq-default'; next.config = new AudioEffectConfig() }
    await AudioEffectService.save(next)
  }
  static async setMixSource(context: common.Context, uri: string): Promise<void> {
    const dir = context.filesDir + '/audio_effects'
    try { fileIo.mkdirSync(dir, true) } catch (_error) {}
    const source = await fileIo.open(uri, fileIo.OpenMode.READ_ONLY)
    const destination = dir + '/mix-' + Date.now() + '.audio'
    try {
      const size = (await fileIo.stat(source.fd)).size
      if (size <= 0 || size > AudioEffectService.MAX_BYTES) { throw new Error('请选择小于 256 MB 的音频') }
      await fileIo.copyFile(source.fd, destination)
    } finally { await fileIo.close(source) }
    const next = AudioEffectService.snapshot(); const old = next.mixPath
    next.mixPath = destination; next.mixName = uri.slice(uri.lastIndexOf('/') + 1)
    try { next.mixName = decodeURIComponent(next.mixName) } catch (_error) {}
    next.config.mixUri = destination
    try { await AudioEffectService.save(next) } catch (error) { try { fileIo.unlinkSync(destination) } catch (_error) {}; throw new Error(error instanceof Error ? error.message : '音效处理失败') }
    if (old.startsWith(dir + '/mix-')) { try { fileIo.unlinkSync(old) } catch (_error) {} }
  }
  static async clearMixSource(): Promise<void> {
    const next = AudioEffectService.snapshot(); const old = next.mixPath
    next.mixPath = ''; next.mixName = ''; next.config.mixUri = ''
    await AudioEffectService.save(next)
    const context = AudioEffectService.context
    if (context && old.startsWith(context.filesDir + '/audio_effects/mix-')) { try { fileIo.unlinkSync(old) } catch (_error) {} }
  }
  static cancelProcessing(): void {
    const active = AudioEffectService.active
    if (!active) { return }
    active.cancelled = true; active.download?.cancel()
    try { active.native?.cancel(active.id) } catch (_error) {}
    if (AudioEffectService.active === active) { AudioEffectService.active = undefined }
    AppStorage.setOrCreate<boolean>('audioEffectsProcessing', false)
  }
  private static directory(context: common.Context): string {
    const dir = context.cacheDir + '/audio_effects'
    try { fileIo.mkdirSync(dir, true) } catch (_error) {}
    return dir
  }
  static async processSource(context: common.Context, input: EffectSourceInput): Promise<EffectAudioSource> {
    await AudioEffectService.init(context)
    AudioEffectService.cancelProcessing()
    const job: EffectJob = { id: ++AudioEffectService.sequence, cancelled: false }
    AudioEffectService.active = job
    const dir = AudioEffectService.directory(context)
    const stamp = Date.now() + '-' + job.id
    const sourcePath = dir + '/source-' + stamp + '.audio'
    const output = dir + '/effect-' + stamp + '.wav'
    const config = AudioEffectConfig.normalize(AudioEffectService.state.config)
    config.mixUri = AudioEffectService.state.mixPath
    let downloaded: fileIo.File | undefined
    AppStorage.setOrCreate<boolean>('audioEffectsProcessing', true)
    AudioEffectService.report('')
    try {
      job.native = await AudioEffectService.native()
      if (job.cancelled) { throw new Error('音效处理已取消') }
      if (!job.native.supportedNodes().includes(config.nodeType)) { throw new Error('这台设备不支持所选音效') }
      let sourceFd = input.fd; let size = input.length
      if (sourceFd < 0 && /^https?:\/\//.test(input.uri)) {
        if (size > AudioEffectService.MAX_BYTES) { throw new Error('这首歌超过音效缓存上限，使用原音播放') }
        job.download = new StreamingDownload()
        downloaded = await fileIo.open(sourcePath, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
        size = await job.download.run(input.uri, downloaded.fd, size, (received: number) => {
          if (received > AudioEffectService.MAX_BYTES) { throw new Error('音效缓存超过 256 MB 上限') }
        })
        sourceFd = downloaded.fd
      }
      if (job.cancelled) { throw new Error('音效处理已取消') }
      await job.native.process(job.id, input.uri, sourceFd, size, output, config)
      if (job.cancelled) { throw new Error('音效处理已取消') }
      return new EffectAudioSource(output)
    } catch (error) {
      try { fileIo.unlinkSync(output) } catch (_error) {}
      if (!job.cancelled) { AudioEffectService.report(error instanceof Error ? error.message : '音效处理失败，已恢复普通播放') }
      throw new Error(error instanceof Error ? error.message : '音效处理失败')
    } finally {
      if (downloaded) { try { await fileIo.close(downloaded) } catch (_error) {} }
      try { fileIo.unlinkSync(sourcePath) } catch (_error) {}
      if (AudioEffectService.active === job) {
        AudioEffectService.active = undefined; AppStorage.setOrCreate<boolean>('audioEffectsProcessing', false)
      }
    }
  }
}
