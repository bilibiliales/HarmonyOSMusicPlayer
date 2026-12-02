import { ApiParam, mapApiSong } from '../models/api'
import { PersonalFmResponse } from '../models/home'
import { songItemType } from '../models/music'
import { ApiClient } from './ApiClient'
import { AppSettings } from './AppSettings'
import { playerController } from './PlayerController'
import { FmRoamingApi, FmSceneOption } from './FmRoamingApi'

/**
 * 私人漫游（原私人 FM）。
 *
 * 和心动模式一样是「按需生成」的队列，不落到服务端的歌单里：
 *  - `/personal_fm` 固定返回一小批歌；
 *  - `/personal/fm/mode` 可以按模式取歌（默认 / 熟悉 / 探索 / 场景）。
 *
 * 队列放到最后一首时由 `refill()` 再取一批并追加到队尾，实现无限漫游；
 * 钩子的挂载与清除都在 `PlayerController.setQueue()` 里，普通歌单不会续歌。
 */
export interface FmModeOption extends FmSceneOption {}

function defaultModes(): FmModeOption[] {
  const basic: FmModeOption[] = [
    { mode: 'DEFAULT', submode: '', title: '默认模式', desc: '沿着目前喜好继续聆听' },
    { mode: 'FAMILIAR', submode: '', title: '熟悉模式', desc: '只推你听过、红心过的歌' },
    { mode: 'EXPLORE', submode: '', title: '探索模式', desc: '多推没听过的新鲜歌' },
    { mode: 'DEFAULT', submode: 'PUZZLE', title: '拼图模式', desc: '边听歌边拼歌曲封面' }
  ]
  return basic.concat(FmRoamingApi.fallbackScenes())
}

export const FM_MODE_OPTIONS: FmModeOption[] = defaultModes()

const DEFAULT_MODE: string = 'DEFAULT'

export class PrivateFmService {
  private static modeRevision: number = 0
  private static options: FmModeOption[] = FM_MODE_OPTIONS

  static async getModes(force: boolean = false): Promise<FmModeOption[]> {
    const scenes = await FmRoamingApi.getScenes(AppSettings.context || undefined, force)
    PrivateFmService.options = FM_MODE_OPTIONS.filter((option: FmModeOption) => option.mode !== 'SCENE_RCMD').concat(scenes)
    return PrivateFmService.options.slice()
  }
  static hasSceneCatalog(): boolean { return FmRoamingApi.hasCatalog() }
  /** 当前选中的模式（读不到时回落默认漫游）。 */
  static current(): FmModeOption {
    const option = PrivateFmService.find(AppSettings.fmMode, AppSettings.fmSubmode)
    if (option.mode === AppSettings.fmMode && option.submode === AppSettings.fmSubmode) { return option }
    const scene = FmRoamingApi.scene(AppSettings.fmSubmode, AppSettings.context || undefined)
    if (AppSettings.fmMode === 'SCENE_RCMD' && scene) { return scene }
    return { mode: AppSettings.fmMode, submode: AppSettings.fmSubmode, title: AppSettings.fmSubmode || '私人漫游', desc: '' }
  }

  private static find(mode: string, submode: string): FmModeOption {
    for (let i = 0; i < PrivateFmService.options.length; i++) {
      const option = PrivateFmService.options[i]
      if (option.mode === mode && option.submode === submode) {
        return option
      }
    }
    return FM_MODE_OPTIONS[0]
  }

  static async saveMode(mode: string, submode: string): Promise<void> {
    await AppSettings.saveFmMode(mode, submode)
    AppStorage.setOrCreate<string>('privateFmMode', `${mode}:${submode}`)
  }

  static async switchMode(mode: string, submode: string, autoPlay: boolean = true): Promise<songItemType[]> {
    const revision = ++PrivateFmService.modeRevision
    await PrivateFmService.getModes()
    if (revision !== PrivateFmService.modeRevision) { return [] }
    const option = PrivateFmService.find(mode, submode)
    if (option.mode !== mode || option.submode !== submode) { throw new Error('不支持的漫游模式') }
    const songs = await PrivateFmService.loadFor(mode, submode, 3)
    if (revision !== PrivateFmService.modeRevision) { return [] }
    if (!songs.length) { throw new Error('该模式暂时没有推荐歌曲') }
    await PrivateFmService.saveMode(mode, submode)
    if (revision !== PrivateFmService.modeRevision) { return [] }
    await playerController.setQueue(songs, 0, autoPlay)
    playerController.setQueueFiller((isActive: () => boolean) => PrivateFmService.refill(isActive))
    return songs
  }

  /** 按模式取一批歌；默认模式走 /personal_fm，其余走 /personal/fm/mode。 */
  static async fetch(mode: string, submode: string): Promise<songItemType[]> {
    if (mode === 'SCENE_RCMD') {
      await PrivateFmService.getModes()
      const scene = PrivateFmService.options.find((option: FmModeOption) => option.mode === mode && option.submode === submode)
      if (!scene) { throw new Error('该场景尚未在网易目录中开放，请选择可用场景') }
      if (scene.cascade) {
        const response = await FmRoamingApi.songs(scene)
        return PrivateFmService.mapResponse(response, true)
      }
    }
    const params: ApiParam[] = [{ key: 'timestamp', value: Date.now().toString() }]
    let path = '/personal_fm'
    if (mode !== DEFAULT_MODE) {
      path = '/personal/fm/mode'
      params.push({ key: 'mode', value: mode.length > 0 ? mode : DEFAULT_MODE })
      if (mode === 'SCENE_RCMD' && submode.length > 0) {
        params.push({ key: 'submode', value: submode })
      }
    }
    const response = await ApiClient.get<PersonalFmResponse>(path, params)
    return PrivateFmService.mapResponse(response, mode === 'SCENE_RCMD')
  }

  private static mapResponse(response: PersonalFmResponse, scene: boolean): songItemType[] {
    if (response.code !== 200) { throw new Error('私人漫游加载失败') }
    const songs = response.data || []
    if (scene && songs.length && songs.every((song) => song.alg === 'random')) {
      throw new Error('该场景暂时没有有效推荐，请选择其他场景')
    }
    return songs.map((song) => mapApiSong(song))
  }

  /**
   * 取一批歌。接口单次返回的数量不稳定（未登录时往往只有 1 首），
   * 所以按需多取几次凑够 count 首，调用方拿到的是一个不重复的小列表。
   */
  static async load(count: number = 3): Promise<songItemType[]> {
    return PrivateFmService.loadFor(AppSettings.fmMode, AppSettings.fmSubmode, count)
  }

  private static async loadFor(mode: string, submode: string, count: number): Promise<songItemType[]> {
    const result: songItemType[] = []
    const seen: Set<string> = new Set()
    const target = count > 0 ? count : 1
    for (let attempt = 0; attempt < 4 && result.length < target; attempt++) {
      const batch = await PrivateFmService.fetch(mode, submode)
      for (let i = 0; i < batch.length; i++) {
        const song = batch[i]
        if (song.id.length === 0 || seen.has(song.id)) {
          continue
        }
        seen.add(song.id)
        result.push(song)
      }
    }
    return result
  }

  /**
   * 开始播放最后一首时提前取一批：过滤已有的歌，最多取三轮。
   * 返回追加数量，0 表示这次没拿到新歌（播放器会退回从头循环）。
   */
  static async refill(isActive: () => boolean = () => true): Promise<number> {
    const known: Set<string> = new Set()
    const queue = playerController.queueSnapshot()
    for (let i = 0; i < queue.length; i++) {
      known.add(queue[i].id)
    }
    const fresh: songItemType[] = []
    for (let attempt = 0; attempt < 3 && fresh.length < 3; attempt++) {
      let batch: songItemType[] = []
      try {
        batch = await PrivateFmService.fetch(AppSettings.fmMode, AppSettings.fmSubmode)
      } catch (_error) {
        break
      }
      if (!isActive()) {
        return 0
      }
      for (let i = 0; i < batch.length; i++) {
        const song = batch[i]
        if (fresh.length < 3 && song.id.length > 0 && !known.has(song.id)) {
          known.add(song.id)
          fresh.push(song)
        }
      }
    }
    return isActive() && fresh.length > 0 ? playerController.appendToQueue(fresh) : 0
  }
}
