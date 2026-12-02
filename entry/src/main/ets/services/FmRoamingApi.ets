import { cryptoFramework } from '@kit.CryptoArchitectureKit'
import { util } from '@kit.ArkTS'
import { http } from '@kit.NetworkKit'
import { common } from '@kit.AbilityKit'
import { fileIo } from '@kit.CoreFileKit'
import { ApiClient } from './ApiClient'
import { PersonalFmResponse } from '../models/home'

export interface FmSceneOption {
  mode: string
  submode: string
  title: string
  desc: string
  cascade?: string
  icon?: string
}

export interface FmQuickScene { title: string; submode: string }
interface FmCascade { fmCascadeModeStr?: string }
interface FmCatalogRow { code?: string; title?: string; subTitle?: string; icon?: string; fmCascadeModeStr?: string }
interface FmCatalogDsl {
  currentSceneList?: FmCatalogRow[]
  privateFmModeExt?: Record<string, Record<string, FmCascade>>
}
interface FmCatalogResource { dslData?: FmCatalogDsl | string }
interface FmCatalogData extends FmCatalogDsl { crossPlatformResource?: FmCatalogResource; dslData?: FmCatalogDsl | string }
interface FmCatalogResponse { code: number; data?: FmCatalogData; message?: string }
interface FmEapiHeader { os: string; appver: string; deviceId: string; requestId: string; MUSIC_U: string; MUSIC_A: string }
interface FmCatalogPayload { positionCode: string; extJson: string; e_r: boolean; header?: FmEapiHeader }
interface FmSongPayload {
  mode: string
  subMode: string
  limit: string
  unplaySongIds: string
  entranceType: string
  fmCascadeModeStr: string
  openAidj: string
  aidjReqTimes: string
  e_r: boolean
  header?: FmEapiHeader
}
interface FmCatalogSnapshot { accountScope?: string; fetchedAt: number; scenes: FmSceneOption[] }

/** 目录下发的 code 和级联条件是场景的真实协议，不能由中文标题猜测。 */
export class FmRoamingApi {
  private static readonly FILE: string = 'private_fm_scene_catalog.json'
  private static scenes: FmSceneOption[] = FmRoamingApi.fallbackScenes()
  private static fetchedAt: number = 0
  private static accountScope: string = ''
  private static snapshotRead: boolean = false
  private static attemptedAt: number = 0
  private static fetching?: Promise<FmSceneOption[]>

  /** 已由公开取歌响应的 fmScene 算法标记验证过的场景。 */
  static fallbackScenes(): FmSceneOption[] {
    return [
      { mode: 'SCENE_RCMD', submode: 'NIGHT_EMO', title: '伤感', desc: '陪伴心绪的旋律' },
      { mode: 'SCENE_RCMD', submode: 'EXERCISE', title: '运动', desc: '适合运动的节奏' },
      { mode: 'SCENE_RCMD', submode: 'SLEEP_HELP', title: '助眠', desc: '安静地进入梦乡' },
      { mode: 'SCENE_RCMD', submode: 'RELAX', title: '放松', desc: '给自己一点放松时间' },
      { mode: 'SCENE_RCMD', submode: 'FOCUS', title: '专注', desc: '专注时的背景音乐' },
      { mode: 'SCENE_RCMD', submode: 'RAP', title: '说唱', desc: '流动的节拍与韵律' },
      { mode: 'SCENE_RCMD', submode: 'ELECTRONIC', title: '电音', desc: '电子音乐的律动' },
      { mode: 'SCENE_RCMD', submode: 'COMMUTE', title: '出行', desc: '路途中的音乐' }
    ]
  }

  private static scopeKey(): string {
    const cookie = ApiClient.cookie
    if (!cookie) { return 'anonymous' }
    let first = 2166136261
    let second = 2654435769
    for (let index = 0; index < cookie.length; index++) {
      first = Math.imul(first ^ cookie.charCodeAt(index), 16777619)
      second = Math.imul(second ^ cookie.charCodeAt(index), 2246822519)
    }
    // Cache identity only; credentials themselves are never copied into this file.
    return (first >>> 0).toString(16) + '-' + (second >>> 0).toString(16)
  }

  static cached(context?: common.Context): FmSceneOption[] {
    const scope = FmRoamingApi.scopeKey()
    if (scope !== FmRoamingApi.accountScope) {
      FmRoamingApi.accountScope = scope
      FmRoamingApi.scenes = FmRoamingApi.fallbackScenes()
      FmRoamingApi.fetchedAt = 0
      FmRoamingApi.attemptedAt = 0
      FmRoamingApi.snapshotRead = false
      FmRoamingApi.fetching = undefined
    }
    if (context && !FmRoamingApi.snapshotRead) {
      FmRoamingApi.snapshotRead = true
      try {
        const snapshot = JSON.parse(fileIo.readTextSync(`${context.filesDir}/${FmRoamingApi.FILE}`)) as FmCatalogSnapshot
        const scenes = FmRoamingApi.validate(snapshot.scenes)
        if (scenes.length && snapshot.accountScope === scope) { FmRoamingApi.scenes = scenes; FmRoamingApi.fetchedAt = snapshot.fetchedAt || 0 }
      } catch (_error) {}
    }
    return FmRoamingApi.scenes.slice()
  }

  static async getScenes(context?: common.Context, force: boolean = false): Promise<FmSceneOption[]> {
    FmRoamingApi.cached(context)
    if (!force && Date.now() - FmRoamingApi.fetchedAt < 86400000) { return FmRoamingApi.scenes.slice() }
    if (!force && Date.now() - FmRoamingApi.attemptedAt < 300000) { return FmRoamingApi.scenes.slice() }
    if (FmRoamingApi.fetching) { return FmRoamingApi.fetching }
    const task = FmRoamingApi.load(context)
    FmRoamingApi.fetching = task
    try { return await task } finally { if (FmRoamingApi.fetching === task) { FmRoamingApi.fetching = undefined } }
  }

  private static async load(context?: common.Context): Promise<FmSceneOption[]> {
    FmRoamingApi.attemptedAt = Date.now()
    const scope = FmRoamingApi.accountScope
    try {
      const payload: FmCatalogPayload = { positionCode: 'FMTopModeDialog',
        extJson: '{"clientLibraAbTest":{},"isHomePageNewFramework":true,"userSetFMMode":false,"enableAutoPlay":false}', e_r: false }
      const response = await FmRoamingApi.request<FmCatalogResponse>('/api/link/position/show/resource', payload)
      if (scope !== FmRoamingApi.scopeKey()) { return FmRoamingApi.cached(context) }
      const scenes = FmRoamingApi.parseScenes(response)
      if (scenes.length) {
        FmRoamingApi.scenes = scenes
        FmRoamingApi.fetchedAt = Date.now()
        if (context) {
          const snapshot: FmCatalogSnapshot = { accountScope: scope, fetchedAt: FmRoamingApi.fetchedAt, scenes: scenes }
          const file = fileIo.openSync(`${context.filesDir}/${FmRoamingApi.FILE}`,
            fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
          try { fileIo.writeSync(file.fd, JSON.stringify(snapshot)) } finally { fileIo.closeSync(file.fd) }
        }
      }
    } catch (_error) {
      // 目录不可用时仅保留已验证的协议码，不把服务端随机回退冒充场景。
    }
    return FmRoamingApi.scenes.slice()
  }

  static hasCatalog(): boolean { return FmRoamingApi.fetchedAt > 0 }

  static parseScenes(response: FmCatalogResponse): FmSceneOption[] {
    if (response.code !== 200 || !response.data) { return [] }
    const data = response.data
    const raw = data.crossPlatformResource?.dslData || data.dslData || data
    const dsl = typeof raw === 'string' ? JSON.parse(raw) as FmCatalogDsl : raw as FmCatalogDsl
    const scenes: FmSceneOption[] = []
    for (const row of dsl.currentSceneList || []) {
      const code = row.code || ''
      if (!/^[a-zA-Z0-9_-]{1,80}$/.test(code) || !row.title) { continue }
      const cascade = row.fmCascadeModeStr || dsl.privateFmModeExt?.['SCENE_RCMD']?.[code]?.fmCascadeModeStr || ''
      scenes.push({ mode: 'SCENE_RCMD', submode: code, title: row.title, desc: row.subTitle || '',
        cascade: cascade, icon: row.icon || '' })
    }
    return FmRoamingApi.validate(scenes)
  }

  private static validate(scenes: FmSceneOption[]): FmSceneOption[] {
    const result: FmSceneOption[] = []
    for (const scene of scenes || []) {
      if (scene.mode !== 'SCENE_RCMD' || !/^[a-zA-Z0-9_-]{1,80}$/.test(scene.submode) || !scene.title ||
        result.some((value: FmSceneOption) => value.submode === scene.submode)) { continue }
      result.push(scene)
    }
    return result
  }

  static scene(code: string, context?: common.Context): FmSceneOption | undefined {
    return FmRoamingApi.cached(context).find((scene: FmSceneOption) => scene.submode === code)
  }

  static quickScenes(context?: common.Context): FmQuickScene[] {
    const options = FmRoamingApi.cached(context)
    const selected: FmQuickScene[] = []
    // 桌面卡片只放 4 个：优先挑有本地图标（已打包进 app.media）的四个高频场景。
    for (const title of ['伤感', '助眠', '运动', '通勤']) {
      const scene = options.find((option: FmSceneOption) => option.title.includes(title))
      if (scene) { selected.push({ title: scene.title, submode: scene.submode }) }
    }
    for (const scene of options) {
      if (selected.length >= 4) { break }
      if (!selected.some((item: FmQuickScene) => item.submode === scene.submode)) {
        selected.push({ title: scene.title, submode: scene.submode })
      }
    }
    return selected
  }

  static async songs(option: FmSceneOption): Promise<PersonalFmResponse> {
    const payload: FmSongPayload = { mode: option.mode, subMode: option.submode, limit: '3',
      unplaySongIds: '', entranceType: '', fmCascadeModeStr: option.cascade || '', openAidj: 'false', aidjReqTimes: '0', e_r: false }
    return FmRoamingApi.request<PersonalFmResponse>('/api/v1/radio/get', payload)
  }

  private static bytes(value: string): Uint8Array { return new util.TextEncoder().encodeInto(value) }
  private static hex(value: Uint8Array): string { return Array.from(value).map((byte: number) => byte.toString(16).padStart(2, '0')).join('') }

  static async encrypt(path: string, payload: object): Promise<string> {
    const text = JSON.stringify(payload)
    const md = cryptoFramework.createMd('MD5')
    await md.update({ data: FmRoamingApi.bytes(`nobody${path}use${text}md5forencrypt`) })
    const digest = FmRoamingApi.hex((await md.digest()).data)
    const key = await cryptoFramework.createSymKeyGenerator('AES128').convertKey({ data: FmRoamingApi.bytes('e82ckenh8dichen8') })
    const cipher = cryptoFramework.createCipher('AES128|ECB|PKCS7')
    await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, key, null)
    const result = await cipher.doFinal({ data: FmRoamingApi.bytes(`${path}-36cd479b6b5-${text}-36cd479b6b5-${digest}`) })
    return FmRoamingApi.hex(result.data).toUpperCase()
  }

  private static cookieValue(cookie: string, key: string): string {
    for (const part of cookie.split(';')) {
      const separator = part.indexOf('=')
      if (separator >= 0 && part.substring(0, separator).trim() === key) { return part.substring(separator + 1).trim() }
    }
    return ''
  }

  private static async request<T>(path: string, payload: FmCatalogPayload | FmSongPayload): Promise<T> {
    const cookie = ApiClient.cookie
    payload.header = { os: 'android', appver: '9.4.76', deviceId: '', requestId: `${Date.now()}_0`,
      MUSIC_U: FmRoamingApi.cookieValue(cookie, 'MUSIC_U'), MUSIC_A: FmRoamingApi.cookieValue(cookie, 'MUSIC_A') }
    const params = await FmRoamingApi.encrypt(path, payload)
    if (cookie !== ApiClient.cookie) { throw new Error('登录账号已变化，请重新加载漫游目录') }
    const client = http.createHttp()
    try {
      const response = await client.request(`https://music.163.com${path.replace(/^\/api\//, '/eapi/')}`, {
        method: http.RequestMethod.POST,
        header: { 'Content-Type': 'application/x-www-form-urlencoded', 'Cookie': `${cookie}; os=android; appver=9.4.76`,
          'Referer': 'https://music.163.com/', 'User-Agent': 'NeteaseMusic/9.4.76 (Android)' },
        extraData: `params=${params}`, expectDataType: http.HttpDataType.STRING,
        connectTimeout: 5000, readTimeout: 10000, usingCache: false, maxRedirects: 0
      })
      if (cookie !== ApiClient.cookie) { throw new Error('登录账号已变化，请重新加载漫游目录') }
      if (response.responseCode !== 200) { throw new Error('漫游目录请求失败') }
      return JSON.parse(response.result as string) as T
    } finally { client.destroy() }
  }
}
