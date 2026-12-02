// node tools/check_voice_lyrics.cjs <Harmony SDK typescript.js>
// 校验节目歌词 JSON → YRC 文本：按标点分句、保留逐字时间、异常输入不炸。
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require(process.argv[2] || path.resolve('C:/Users/user/node_modules/typescript/lib/typescript.js'))
const base = path.resolve(__dirname, '../entry/src/main/ets')

function load(file) {
  const source = fs.readFileSync(path.join(base, file + '.ets'), 'utf8')
  const output = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 }
  }).outputText
  const module = { exports: {} }
  vm.runInNewContext(output, { module, exports: module.exports, console, require() { throw new Error('Unexpected import') } }, { filename: file })
  return module.exports
}

const sample = {
  duration: 60000,
  sents: [
    { beg: 560, end: 14110, name: '嗯。谁。', speaker: 'speaker_0',
      sylls: [{ beg: 560, end: 1060, name: '嗯。' }, { beg: 13610, end: 14110, name: '谁。' }] },
    { beg: 22500, end: 30670, name: '能遗忘时光，谁回不去过往？', speaker: 'speaker_1',
      sylls: [{ beg: 22500, end: 24000, name: '能遗忘时光，' }, { beg: 25000, end: 30670, name: '谁回不去过往？' }] },
    { beg: 31000, end: 32000, name: '间奏' },
    { beg: 33000, end: 33400, name: '。', sylls: [{ beg: 33000, end: 33400, name: '。' }] },
    { beg: 34000, end: 40000, name: '一二三四五六七八九十一二三四五六七八九十一二三四五',
      sylls: '一二三四五六七八九十一二三四五六七八九十一二三四五'.split('').map((name, index) => ({
        beg: 34000 + index * 200, end: 34000 + index * 200 + 200, name
      })) }
  ]
}

function textOf(line) {
  return line.replace(/^\[\d+,\d+\]/, '').replace(/\(\d+,\d+,\d+\)/g, '')
}

function run() {
  const { voiceLyricToYrc } = load('services/VoiceLyric')

  // 1. 正常解析：标点分句 → 两句话拆成 2 + 2 行，纯标点行被丢弃，无 sylls 的句子兜底成 1 行
  const yrc = voiceLyricToYrc(JSON.stringify(sample))
  const lines = yrc.split('\n')
  assert.equal(lines.length, 7, '应得到 7 行：2 + 2 + 1 + 0 + 2')
  lines.forEach((line) => {
    assert.match(line, /^\[\d+,\d+\](\(\d+,\d+,0\)[^()]+)+$/, '每行必须是 YRC 行')
    assert.ok(textOf(line).trim().length <= 22, `分句不应超过 22 字：${textOf(line)}`)
  })

  // 2. 首行取第一句的时间，并保留逐字时间
  assert.ok(lines[0].startsWith('[560,500](560,500,0)嗯。'), lines[0])
  assert.ok(lines[1].startsWith('[13610,500](13610,500,0)谁。'), lines[1])
  assert.ok(lines[2].startsWith('[22500,1500](22500,1500,0)能遗忘时光，'), lines[2])
  assert.ok(lines[3].startsWith('[25000,5670](25000,5670,0)谁回不去过往？'), lines[3])

  // 3. 没有逐字时间的句子：整句一行，用整句时间兜底
  assert.equal(lines[4], '[31000,1000](31000,1000,0)间奏')

  // 4. 没有标点的长句：按 22 字上限断开，且不丢字
  assert.equal(textOf(lines[5]), '一二三四五六七八九十一二三四五六七八九十一二')
  assert.equal(textOf(lines[6]), '三四五')

  // 5. 异常与空数据
  assert.equal(voiceLyricToYrc(''), '')
  assert.equal(voiceLyricToYrc('not json'), '')
  assert.equal(voiceLyricToYrc('{"duration":1}'), '')
  assert.equal(voiceLyricToYrc('{"sents":[]}'), '')
  assert.equal(voiceLyricToYrc('{"sents":[{"beg":0,"end":0,"name":"  "}]}'), '')

  console.log('voice lyrics ok')
}

run()
