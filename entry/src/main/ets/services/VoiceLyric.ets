/**
 * 节目（声音）歌词。
 *
 * `/voice/lyric?id=<节目 id>` 只返回一个 CDN 上的 JSON 地址，例如：
 *   { duration: 214640, sents: [{ beg, end, name, speaker, sylls: [{ beg, end, name }] }] }
 * 时间单位是毫秒，`sylls` 是逐字时间。这里的句子常常一口气包含好几句
 * （"谁在风雨中流浪，擦掉泪光，那是你独行模样。"），直接当一行显示会太长，
 * 所以按标点切成分句，再把结果拼成播放页现成的 YRC 文本：
 *   [行开始,行时长](字开始,字时长,0)字…
 * 这样歌词面板、状态栏歌词、播控歌词都能复用同一条解析链路。
 */

export interface VoiceLyricWord {
  beg?: number
  end?: number
  name?: string
}

export interface VoiceLyricSent {
  beg?: number
  end?: number
  name?: string
  speaker?: string | null
  sylls?: VoiceLyricWord[] | null
}

export interface VoiceLyricDocument {
  duration?: number
  sents?: VoiceLyricSent[] | null
}

export interface VoiceLyricData {
  lyricUrl?: string | null
  source?: string | null
}

export interface VoiceLyricResponse {
  code: number
  message?: string | null
  msg?: string
  data?: VoiceLyricData | null
}

/** 分句标点：遇到这些字符就把当前分句收尾。 */
const CLAUSE_MARKS: string = '，。！？、；：,.!?;:…—'
/** 兜底：没有标点的长句最多这么多个字就断开，避免一整段挤在一行。 */
const MAX_CLAUSE_CHARS: number = 22

interface VoiceClause {
  start: number
  end: number
  text: string
  words: VoiceLyricWord[]
}

function endsClause(text: string): boolean {
  for (let index = text.length - 1; index >= 0; index--) {
    const character = text.charAt(index)
    if (character === ' ' || character === '\t') { continue }
    return CLAUSE_MARKS.indexOf(character) >= 0
  }
  return false
}

/** 去掉标点与空白后是否还有可显示的内容（纯 "。" 这种行直接丢掉）。 */
function hasLyricText(text: string): boolean {
  for (let index = 0; index < text.length; index++) {
    const character = text.charAt(index)
    if (CLAUSE_MARKS.indexOf(character) >= 0 || character === ' ') { continue }
    return true
  }
  return false
}

function hasWordTiming(word: VoiceLyricWord): boolean {
  if (typeof word.beg !== 'number' || typeof word.end !== 'number') { return false }
  return Number.isFinite(word.beg) && Number.isFinite(word.end)
}

/** 把一句话按标点切成若干分句，保留每句的首字时间与逐字时间。 */
function splitClauses(sent: VoiceLyricSent): VoiceClause[] {
  const syllables = sent.sylls
  const words: VoiceLyricWord[] = []
  if (syllables && syllables.length > 0) {
    syllables.forEach((syllable: VoiceLyricWord) => {
      const name = syllable.name || ''
      if (name.length === 0) { return }
      words.push({ beg: syllable.beg, end: syllable.end, name: name })
    })
  }
  if (words.length === 0) {
    // 没有逐字时间就整句当一行，至少保证歌词能显示出来
    const text = (sent.name || '').trim()
    if (!text) { return [] }
    return [{ start: Number(sent.beg) || 0, end: Number(sent.end) || 0, text: text, words: [] }]
  }
  const clauses: VoiceClause[] = []
  let current: VoiceClause | undefined = undefined
  words.forEach((word: VoiceLyricWord) => {
    const text = word.name || ''
    const start = hasWordTiming(word) ? Number(word.beg) : 0
    const end = hasWordTiming(word) ? Number(word.end) : start
    if (!current) {
      current = { start: start, end: end, text: '', words: [] }
    }
    current.text += text
    current.words.push(word)
    if (hasWordTiming(word) && end >= current.end) { current.end = end }
    if (endsClause(text) || current.text.trim().length >= MAX_CLAUSE_CHARS) {
      clauses.push(current)
      current = undefined
    }
  })
  if (current) { clauses.push(current) }
  return clauses
}

/** 节目歌词 JSON → 播放页可解析的 YRC 文本；解析不出内容时返回空串。 */
export function voiceLyricToYrc(raw: string): string {
  if (!raw || raw.length === 0) { return '' }
  let document: VoiceLyricDocument
  try {
    document = JSON.parse(raw) as VoiceLyricDocument
  } catch (_error) {
    return ''
  }
  const sents = document.sents
  if (!sents || sents.length === 0) { return '' }
  const lines: string[] = []
  sents.forEach((sent: VoiceLyricSent) => {
    splitClauses(sent).forEach((clause: VoiceClause) => {
      if (!hasLyricText(clause.text)) { return }
      const start = Math.max(0, Math.round(clause.start))
      const end = Math.max(start + 1, Math.round(clause.end))
      let body = ''
      clause.words.forEach((word: VoiceLyricWord) => {
        // 换行会打断 YRC 行结构，统一压成空格
        const text = (word.name || '').replace(/[\r\n]+/g, ' ')
        if (text.length === 0) { return }
        const wordStart = Math.max(0, Math.round(Number(word.beg) || 0))
        const wordEnd = Math.max(wordStart + 1, Math.round(Number(word.end) || 0))
        body += '(' + wordStart + ',' + (wordEnd - wordStart) + ',0)' + text
      })
      if (body.length === 0) {
        body = '(' + start + ',' + (end - start) + ',0)' + clause.text.trim()
      }
      lines.push('[' + start + ',' + (end - start) + ']' + body)
    })
  })
  return lines.join('\n')
}
