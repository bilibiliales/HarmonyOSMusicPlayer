import { fileIo, fileUri } from '@kit.CoreFileKit'
import { http } from '@kit.NetworkKit'
import { AppSettings } from './AppSettings'
import { ApiClient } from './ApiClient'
import { LyricResponse, mapApiSong, SongDetailResponse } from '../models/api'
import { songItemType } from '../models/music'
import { SystemLrc } from './SystemLrc'
import { voiceLyricToYrc, VoiceLyricResponse } from './VoiceLyric'

export class SongMetadataCache {
  private static pending: Map<string, Promise<LyricResponse>> = new Map()
  private static voicePending: Map<string, Promise<LyricResponse>> = new Map()
  private static voiceLoaded: Map<string, LyricResponse> = new Map()
  private static coverUrls: Map<string, string> = new Map()

  static lrc(response: LyricResponse): string {
    const standard = SystemLrc.normalize(response.lrc?.lyric || '')
    if (standard) { return standard }
    return SystemLrc.normalize((response.yrc?.lyric || '').split('\n').map((line: string) => {
      const match = /^\[(\d+),(\d+)\](.*)$/.exec(line)
      if (!match) { return '' }
      const time = Number(match[1])
      const stamp = Math.floor(time / 60000).toString().padStart(2, '0') + ':' +
        ((time % 60000) / 1000).toFixed(3).padStart(6, '0')
      return '[' + stamp + ']' + match[3].replace(/\(\d+,\d+,\d+\)/g, '')
    }).filter((line: string) => !!line).join('\n'))
  }

  static async lyrics(song: songItemType): Promise<LyricResponse> {
    // 节目（声音）的歌词和歌曲不是一套接口：主轨通常 uncollected，
    // 真正的歌词在 /voice/lyric 给出的 CDN JSON 里，所以优先走节目接口。
    if (song.programId) { return SongMetadataCache.programLyrics(song.programId) }
    const catalog = /^\d+$/.test(song.id)
    if (song.localLrc || song.localYrc) {
      const local: LyricResponse = {
        code: 200, lrc: { version: 1, lyric: song.localLrc || '' }, yrc: { version: 1, lyric: song.localYrc || '' },
        tlyric: { version: 1, lyric: song.localTranslation || '' }
      }
      // 本地歌词能解析成系统 LRC 就直接用；解析不出时间戳（纯文本）时才回落线上。
      if (!catalog || SongMetadataCache.lrc(local).length > 0) { return local }
    }
    if (!catalog) { return { code: 200, nolyric: true } }
    const path = AppSettings.context ? AppSettings.context.filesDir + '/lyrics_' + song.id + '.json' : ''
    if (path) {
      try {
        const cached = JSON.parse(await fileIo.readText(path)) as LyricResponse
        if (cached.code === 200 && (cached.lrc?.lyric || cached.yrc?.lyric)) { return cached }
      } catch (_error) {}
    }
    // 已匹配到线上歌曲的本地音乐同样可以补歌词（此前在这里直接返回「暂无歌词」，
    // 导致本地播放时播控拿不到 lyric）。
    const existing = SongMetadataCache.pending.get(song.id)
    if (existing) { return await existing }
    const job = SongMetadataCache.fetch(song.id, path)
    SongMetadataCache.pending.set(song.id, job)
    try {
      return await job
    } catch (error) {
      // 本地播放不因联网失败中断：当作「暂无歌词」。
      if (song.localUri) { return { code: 200, nolyric: true } }
      throw new Error(error instanceof Error ? error.message : '歌词获取失败')
    } finally {
      if (SongMetadataCache.pending.get(song.id) === job) { SongMetadataCache.pending.delete(song.id) }
    }
  }

  private static async fetch(id: string, path: string): Promise<LyricResponse> {
    const result = await ApiClient.get<LyricResponse>('/lyric/new', [{ key: 'id', value: id }])
    if (result.code !== 200) { throw new Error('歌词获取失败') }
    if (path && (result.lrc?.lyric || result.yrc?.lyric)) {
      try {
        const file = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
        try { await fileIo.write(file.fd, JSON.stringify(result)) } finally { await fileIo.close(file) }
      } catch (_error) {}
    }
    return result
  }

  /**
   * 节目（声音）歌词：/voice/lyric 只返回一个 CDN JSON 地址（没有歌词时为 data:null），
   * 拉下来转成 YRC 文本，后面的解析、状态栏歌词、播控歌词全部复用现成链路。
   */
  static async programLyrics(programId: string): Promise<LyricResponse> {
    if (!/^\d+$/.test(programId)) { return { code: 200, nolyric: true } }
    const loaded = SongMetadataCache.voiceLoaded.get(programId)
    if (loaded) { return loaded }
    const existing = SongMetadataCache.voicePending.get(programId)
    if (existing) { return await existing }
    const job = SongMetadataCache.loadProgramLyrics(programId)
    SongMetadataCache.voicePending.set(programId, job)
    try {
      return await job
    } finally {
      if (SongMetadataCache.voicePending.get(programId) === job) { SongMetadataCache.voicePending.delete(programId) }
    }
  }

  private static voicePath(programId: string): string {
    return AppSettings.context ? AppSettings.context.filesDir + '/voice_lyrics_' + programId + '.json' : ''
  }

  private static async loadProgramLyrics(programId: string): Promise<LyricResponse> {
    const path = SongMetadataCache.voicePath(programId)
    if (path) {
      try {
        const cached = JSON.parse(await fileIo.readText(path)) as LyricResponse
        if (cached.code === 200 && !!(cached.lrc?.lyric || cached.yrc?.lyric)) {
          SongMetadataCache.voiceLoaded.set(programId, cached)
          return cached
        }
      } catch (_error) {}
    }
    const meta = await ApiClient.get<VoiceLyricResponse>('/voice/lyric', [{ key: 'id', value: programId }])
    const url = meta.code === 200 && meta.data?.lyricUrl ? meta.data.lyricUrl : ''
    if (!url) {
      const empty: LyricResponse = { code: 200, nolyric: true }
      SongMetadataCache.voiceLoaded.set(programId, empty)
      return empty
    }
    const yrc = voiceLyricToYrc(await SongMetadataCache.voiceText(url))
    if (!yrc) {
      const empty: LyricResponse = { code: 200, nolyric: true }
      SongMetadataCache.voiceLoaded.set(programId, empty)
      return empty
    }
    const result: LyricResponse = { code: 200, yrc: { version: 1, lyric: yrc } }
    SongMetadataCache.voiceLoaded.set(programId, result)
    if (path) {
      try {
        const file = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
        try { await fileIo.write(file.fd, JSON.stringify(result)) } finally { await fileIo.close(file) }
      } catch (_error) {}
    }
    return result
  }

  /**
   * 歌词 JSON 放在网易 CDN 上，不带浏览器 UA 会直接 403（curl 默认 UA 就会被拒）。
   * http 失败时再试 https，两个都失败才算失败。
   */
  private static async voiceText(url: string): Promise<string> {
    const userAgent = 'Mozilla/5.0 (Phone; OpenHarmony 5.0) AppleWebKit/537.36 (KHTML, like Gecko) ' +
      'Chrome/114.0.0.0 Safari/537.36 ArkWeb/4.1.6.1'
    const candidates: string[] = [url]
    if (url.startsWith('http://')) { candidates.push('https://' + url.slice(7)) }
    let lastCode = 0
    for (let index = 0; index < candidates.length; index++) {
      const client = http.createHttp()
      try {
        const response = await client.request(candidates[index], {
          method: http.RequestMethod.GET,
          header: { 'User-Agent': userAgent, 'Accept': 'application/json,text/plain,*/*' },
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: 5000,
          readTimeout: 15000,
          usingCache: false
        })
        lastCode = response.responseCode
        const text = response.result as string
        if (response.responseCode === 200 && text && text.length > 0) { return text }
      } catch (_error) {
      } finally { client.destroy() }
    }
    throw new Error(lastCode > 0 ? `节目歌词下载失败 (${lastCode})` : '节目歌词下载失败')
  }

  /**
   * 按歌曲 id 取线上封面地址（本地音乐只存了沙箱封面文件时，
   * 播控需要一份系统可访问的网图地址做兜底）。
   */
  static async remoteCover(id: string): Promise<string> {
    if (!/^\d+$/.test(id)) { return '' }
    const cached = SongMetadataCache.coverUrls.get(id)
    if (cached !== undefined) { return cached }
    try {
      const response = await ApiClient.get<SongDetailResponse>('/song/detail', [{ key: 'ids', value: id }])
      const songs = response.songs
      const url = songs && songs.length > 0 ? mapApiSong(songs[0]).img : ''
      const value = /^https?:\/\//.test(url) ? url : ''
      SongMetadataCache.coverUrls.set(id, value)
      return value
    } catch (_error) {
      return ''
    }
  }

  static async cover(id: string, url: string): Promise<string> {
    if (!AppSettings.context || !/^\d+$/.test(id) || !/^https?:\/\//.test(url)) { return '' }
    const path = AppSettings.context.filesDir + '/cover_' + id + '.jpg'
    try { if (await fileIo.access(path)) { return fileUri.getUriFromPath(path) } } catch (_error) {}
    const client = http.createHttp()
    try {
      const result = await client.request(url, { method: http.RequestMethod.GET,
        expectDataType: http.HttpDataType.ARRAY_BUFFER, connectTimeout: 5000, readTimeout: 10000 })
      if (result.responseCode !== 200) { return '' }
      const file = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC)
      try { await fileIo.write(file.fd, result.result as ArrayBuffer) } finally { await fileIo.close(file) }
      return fileUri.getUriFromPath(path)
    } finally { client.destroy() }
  }
}
