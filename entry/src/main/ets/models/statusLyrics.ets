export class StatusLyricsConfig {
  enabled: boolean = false
  color: string = '#FFFFFF'
  width: number = 280
  fontSize: number = 14
  fontWeight: number = 500
  opacity: number = 0.9
  offsetX: number = 0
  offsetY: number = 0

  static normalize(value: StatusLyricsConfig): StatusLyricsConfig {
    const result = new StatusLyricsConfig()
    result.enabled = value.enabled === true
    result.color = typeof value.color === 'string' && /^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(value.color) ? value.color : '#FFFFFF'
    result.width = StatusLyricsConfig.number(value.width, 24, 8192, 280)
    result.fontSize = StatusLyricsConfig.number(value.fontSize, 6, 128, 14)
    result.fontWeight = Math.round(StatusLyricsConfig.number(value.fontWeight, 100, 900, 500) / 100) * 100
    result.opacity = StatusLyricsConfig.number(value.opacity, 0, 1, 0.9)
    result.offsetX = StatusLyricsConfig.number(value.offsetX, -65536, 65536, 0)
    result.offsetY = StatusLyricsConfig.number(value.offsetY, -65536, 65536, 0)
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
