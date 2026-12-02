import { NativeEffectConfig } from 'libmusic_effects.so'

export class AudioEffectConfig implements NativeEffectConfig {
  nodeType: number = 201
  variant: number = 0
  gains: number[] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
  vocalMix: number = 0.5
  pitch: number = 1
  tempo: number = 1
  x: number = 0
  y: number = 0
  z: number = 1
  radius: number = 2
  angle: number = 90
  rotationTime: number = 10
  direction: number = 1
  gender: number = 1
  voicePitch: number = 0
  mixUri: string = ''

  static normalize(value: AudioEffectConfig): AudioEffectConfig {
    const result = new AudioEffectConfig()
    if (!value || typeof value !== 'object') { return result }
    result.nodeType = Math.round(AudioEffectConfig.number(value.nodeType, 201, 211, 201))
    result.variant = Math.round(AudioEffectConfig.number(value.variant, 0, 10, 0))
    result.gains = result.gains.map((_gain: number, index: number) => Math.round(AudioEffectConfig.number(value.gains?.[index], -12, 12, 0)))
    result.vocalMix = AudioEffectConfig.number(value.vocalMix, 0, 1, 0.5)
    result.pitch = AudioEffectConfig.number(value.pitch, 0.1, 5, 1)
    result.tempo = AudioEffectConfig.number(value.tempo, 0.5, 10, 1)
    result.x = AudioEffectConfig.number(value.x, -5, 5, 0)
    result.y = AudioEffectConfig.number(value.y, -5, 5, 0)
    result.z = AudioEffectConfig.number(value.z, -5, 5, 1)
    result.radius = AudioEffectConfig.number(value.radius, 1, 5, 2)
    result.angle = Math.round(AudioEffectConfig.number(value.angle, 1, 359, 90))
    result.rotationTime = Math.round(AudioEffectConfig.number(value.rotationTime, 2, 40, 10))
    result.direction = value.direction === 0 ? 0 : 1
    result.gender = value.gender === 2 ? 2 : 1
    result.voicePitch = value.voicePitch === 0 || value.voicePitch === undefined ? 0 : AudioEffectConfig.number(value.voicePitch, 0.3, 3, 1)
    result.mixUri = typeof value.mixUri === 'string' ? value.mixUri : ''
    return result
  }

  private static number(value: number, min: number, max: number, fallback: number): number {
    return typeof value === 'number' && Number.isFinite(value) ? Math.max(min, Math.min(max, value)) : fallback
  }
}

export interface AudioEffectPreset { id: string; title: string; category: string; config: AudioEffectConfig }
export const EFFECT_EQ_BANDS: string[] = ['31', '62', '125', '250', '500', '1k', '2k', '4k', '8k', '16k']

function preset(id: string, title: string, category: string, type: number, variant: number = 0, gains?: number[]): AudioEffectPreset {
  const config = new AudioEffectConfig()
  config.nodeType = type; config.variant = variant
  if (gains) { config.gains = gains.slice() }
  return { id: id, title: title, category: category, config: config }
}

export function audioEffectCatalog(): AudioEffectPreset[] {
  const result: AudioEffectPreset[] = [
    preset('eq-default', '均衡器 · 平直', '均衡器', 201),
    preset('eq-ballads', '民谣', '均衡器', 201, 0, [3, 5, 2, -4, 1, 2, -3, 1, 4, 5]),
    preset('eq-chinese', '中国风', '均衡器', 201, 0, [0, 0, 2, 0, 0, 4, 4, 2, 2, 5]),
    preset('eq-classical', '古典', '均衡器', 201, 0, [2, 3, 2, 1, 0, 0, -5, -5, -5, -6]),
    preset('eq-dance', '舞曲', '均衡器', 201, 0, [4, 3, 2, -3, 0, 0, 5, 4, 2, 0]),
    preset('eq-jazz', '爵士', '均衡器', 201, 0, [2, 0, 2, 3, 6, 5, -1, 3, 4, 4]),
    preset('eq-pop', '流行', '均衡器', 201, 0, [5, 2, 1, -1, -5, -5, -2, 1, 2, 4]),
    preset('eq-rb', 'R&B', '均衡器', 201, 0, [1, 4, 5, 3, -2, -2, 2, 3, 5, 5]),
    preset('eq-rock', '摇滚', '均衡器', 201, 0, [6, 4, 4, 2, 0, 1, 3, 3, 5, 4]),
    preset('noise', '降噪', '声音处理', 202),
    preset('separation', '音源分离', '声音处理', 204),
    preset('mixer', '音频混音', '声音处理', 207),
    preset('tempo-pitch', '音调与节奏', '声音处理', 211),
    preset('space-position', '声源位置', '空间渲染', 208, 0),
    preset('space-rotation', '旋转环绕', '空间渲染', 208, 1),
    preset('space-extension', '声场扩展', '空间渲染', 208, 2)
  ]
  const field = ['正面', '宏大', '近场', '宽广']
  const environment = ['广播', '听筒', '水下', '留声机']
  const beauty = ['清澈', '剧院', 'CD', '录音棚']
  const pure = ['卡通', '可爱', '女声', '男声', '怪兽', '机器人', '成熟']
  const general = ['可爱', '赛博朋克', '女声', '男声', '混合', '怪兽', '成熟', '合成器', '颤音', '战争']
  field.forEach((title: string, index: number) => result.push(preset('field-' + index, title, '声场', 203, index + 1)))
  environment.forEach((title: string, index: number) => result.push(preset('environment-' + index, title, '环境效果', 206, index + 1)))
  beauty.forEach((title: string, index: number) => result.push(preset('beauty-' + index, title, '人声美化', 205, index + 1)))
  pure.forEach((title: string, index: number) => result.push(preset('pure-' + index, title, '纯人声变声', 209, index + 1)))
  general.forEach((title: string, index: number) => result.push(preset('general-' + index, title, '通用变声', 210, index + 1)))
  return result
}

export class AudioEffectState {
  enabled: boolean = false
  selectedId: string = 'eq-default'
  config: AudioEffectConfig = new AudioEffectConfig()
  custom: AudioEffectPreset[] = []
  mixPath: string = ''
  mixName: string = ''
}
