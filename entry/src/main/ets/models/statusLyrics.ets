/**
 * 应用内状态栏歌词外观。
 *
 * `width` 现在表示「最大宽度」：歌词条按文字长度自适应，超过这个宽度才省略。
 */
export class StatusLyricsConfig {
  enabled: boolean = false
  color: string = '#FFFFFF'
  width: number = 320
  fontSize: number = 14
  fontWeight: number = 500
  opacity: number = 0.92
  offsetX: number = 0
  offsetY: number = 0

  static normalize(value: StatusLyricsConfig): StatusLyricsConfig {
    const result = new StatusLyricsConfig()
    result.enabled = value.enabled === true
    result.color = typeof value.color === 'string' && /^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(value.color) ? value.color : '#FFFFFF'
    result.width = StatusLyricsConfig.number(value.width, 72, 4096, 320)
    result.fontSize = StatusLyricsConfig.number(value.fontSize, 10, 40, 14)
    result.fontWeight = Math.round(StatusLyricsConfig.number(value.fontWeight, 100, 900, 500) / 100) * 100
    result.opacity = StatusLyricsConfig.number(value.opacity, 0.2, 1, 0.92)
    result.offsetX = StatusLyricsConfig.number(value.offsetX, -4096, 4096, 0)
    // 应用内歌词贴着状态栏，纵向只允许小幅微调，避免飘到页面中间。
    result.offsetY = StatusLyricsConfig.number(value.offsetY, -24, 160, 0)
    return result
  }

  private static number(value: number, minimum: number, maximum: number, fallback: number): number {
    return typeof value === 'number' && Number.isFinite(value) ? Math.max(minimum, Math.min(maximum, value)) : fallback
  }
}

export interface StatusLyricLine { time: number; text: string }

/** Input has already been normalized by SongMetadataCache.lrc, including offset/YRC conversion. */
export function parseStatusLyrics(source: string): StatusLyricLine[] {
  const result: StatusLyricLine[] = []
  for (const raw of source.split('\n')) {
    const match = /^\[(\d+):(\d{2})\.(\d{2})\](.*)$/.exec(raw.trim())
    if (!match) { continue }
    result.push({ time: Number(match[1]) * 60000 + Number(match[2]) * 1000 + Number(match[3]) * 10, text: match[4].trim() })
  }
  return result.sort((left: StatusLyricLine, right: StatusLyricLine) => left.time - right.time)
}

export function statusLyricAt(lines: StatusLyricLine[], position: number, fallback: string): string {
  let low = 0
  let high = lines.length - 1
  let found = -1
  while (low <= high) {
    const mid = Math.floor((low + high) / 2)
    if (lines[mid].time <= position) { found = mid; low = mid + 1 } else { high = mid - 1 }
  }
  return found >= 0 ? lines[found].text : fallback
}
