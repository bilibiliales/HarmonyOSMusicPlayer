import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'

export interface PlayerActionOption { id: string; title: string }
export const PLAYER_ACTION_OPTIONS: PlayerActionOption[] = [
  { id: 'cast', title: '设备' }, { id: 'collect', title: '收藏' }, { id: 'download', title: '下载' },
  { id: 'wiki', title: '歌曲百科' }, { id: 'album', title: '专辑' }, { id: 'effects', title: '音效' },
  { id: 'similar', title: '插播相似歌曲' }, { id: 'style', title: '播放器样式' },
  { id: 'heart', title: '红心动效' }, { id: 'timer', title: '定时关闭' },
  { id: 'rate', title: '倍速播放' }, { id: 'landscape', title: '横屏' },
  { id: 'lyrics', title: '歌词设置' }, { id: 'share', title: '分享' }, { id: 'ringtone', title: '设为铃声' },
  { id: 'reload', title: '重新加载' }, { id: 'cover', title: '保存封面' }, { id: 'settings', title: '播放与显示设置' }
]

/** 播放页底部工具栏与「底部功能自定义」共用同一套图标。 */
export function playerActionIcon(id: string): Resource {
  switch (id) {
    case 'cast': return $r('sys.symbol.media_center')
    case 'collect': return $r('sys.symbol.folder_badge_plus')
    case 'download': return $r('sys.symbol.arrow_down_circle')
    case 'wiki': return $r('sys.symbol.info_circle')
    case 'album': case 'style': return $r('sys.symbol.opticaldisc')
    case 'effects': return $r('sys.symbol.waveform')
    case 'similar': return $r('sys.symbol.plus_circle')
    case 'heart': return $r('sys.symbol.heart')
    case 'timer': return $r('sys.symbol.clock')
    case 'rate': return $r('sys.symbol.forward_end_fill')
    case 'landscape': return $r('sys.symbol.arrow_up_left_and_arrow_down_right')
    case 'lyrics': return $r('sys.symbol.textformat')
    case 'share': return $r('sys.symbol.share')
    case 'ringtone': return $r('sys.symbol.bell_fill')
    case 'reload': return $r('sys.symbol.arrow_clockwise')
    case 'cover': return $r('sys.symbol.arrow_down_circle')
    case 'settings': return $r('sys.symbol.gearshape')
    default: return $r('sys.symbol.plus_circle')
  }
}

export class PlayerActions {
  static defaults(): string[] { return ['cast', 'collect', 'wiki', 'download'] }
  static normalize(value: string[]): string[] {
    const result: string[] = []
    for (const id of value) {
      if (!result.includes(id) && PLAYER_ACTION_OPTIONS.some((option: PlayerActionOption) => option.id === id)) { result.push(id) }
    }
    return result
  }
  static async load(context: common.Context): Promise<string[]> {
    const store = await preferences.getPreferences(context, 'player_actions')
    const raw = await store.get('actions', '')
    if (typeof raw !== 'string' || !raw) { return PlayerActions.defaults() }
    try { return PlayerActions.normalize(JSON.parse(raw) as string[]) } catch (_error) { return PlayerActions.defaults() }
  }
  static async save(context: common.Context, actions: string[]): Promise<void> {
    const store = await preferences.getPreferences(context, 'player_actions')
    await store.put('actions', JSON.stringify(PlayerActions.normalize(actions)))
    await store.flush()
  }
}
