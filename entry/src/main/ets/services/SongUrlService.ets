import { ApiParam, SongDownloadUrlData, SongDownloadUrlResponse, SongUrlData, SongUrlResponse } from '../models/api'
import { ApiClient } from './ApiClient'

/** 播放使用 /song/url/v1，下载使用 /song/download/url/v1；两者分别解析数组和单条返回。 */
export class SongUrlService {
  static readonly PATH: string = '/song/url/v1'
  static readonly DOWNLOAD_PATH: string = '/song/download/url/v1'

  static params(id: string, level: string): ApiParam[] {
    const params: ApiParam[] = [
      { key: 'id', value: id },
      { key: 'level', value: level },
      { key: 'timestamp', value: Date.now().toString() }
    ]
    if (ApiClient.cookie) {
      const cookie = ApiClient.cookie.split(';')
        .filter((part: string) => part.trim().split('=')[0] !== 'os')
        .join(';')
      params.push({ key: 'cookie', value: `${cookie}; os=pc;` })
    }
    return params
  }

  /**
   * 解析某一档位的音频地址；返回 undefined 表示该档位没有可用地址，
   * 调用方可以继续降级到下一档。
   */
  static async resolve(id: string, level: string): Promise<SongUrlData | undefined> {
    const response = await ApiClient.get<SongUrlResponse>(SongUrlService.PATH, SongUrlService.params(id, level))
    if (response.code !== 200) { throw new Error(`获取播放地址失败 (${response.code})`) }
    const item = (response.data || []).find((resource: SongUrlData) => String(resource.id) === id) || response.data?.[0]
    return item?.url ? item : undefined
  }

  static async resolveDownload(id: string, level: string): Promise<SongDownloadUrlData | undefined> {
    const response = await ApiClient.get<SongDownloadUrlResponse>(SongUrlService.DOWNLOAD_PATH,
      SongUrlService.params(id, level))
    if (response.code !== 200) {
      throw new Error(`获取播放地址失败 (${response.code})`)
    }
    const item = response.data
    if (!item || !item.url) { return undefined }
    if (String(item.id) !== id) {
      // 云盘 / 电台的部分 id 会被服务端映射成另一个内部 id，只要地址有效就继续用。
      console.info(`[SongUrl] id mismatch requested=${id} returned=${item.id} level=${level}`)
    }
    return item
  }
}
