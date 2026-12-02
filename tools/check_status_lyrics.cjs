// node tools/check_status_lyrics.cjs <Harmony SDK typescript.js>
//
// 应用内状态栏歌词回归：不再创建系统悬浮窗、不再申请权限，
// 只校验「算哪一行 → 写 AppStorage → 组件读」这条链路。
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require(process.argv[2])
const base = path.resolve(__dirname, '../entry/src/main/ets')
const appStorage = new Map()
let tick
function load(file, imports) {
  const source = fs.readFileSync(path.join(base, file + '.ets'), 'utf8')
  const output = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 } }).outputText
  const module = { exports: {} }
  vm.runInNewContext(output, {
    module, exports: module.exports,
    AppStorage: { setOrCreate: (key, value) => appStorage.set(key, value), get: key => appStorage.get(key) },
    setInterval(callback) { tick = callback; return 1 }, clearInterval() { tick = undefined },
    require(name) { if (!(name in imports)) throw new Error('Unexpected import ' + name); return imports[name] }
  }, { filename: file })
  return module.exports
}
const flush = async () => { for (let index = 0; index < 8; index++) await Promise.resolve() }
async function run() {
  const model = load('models/statusLyrics', {})
  const { StatusLyricsConfig, parseStatusLyrics, statusLyricAt } = model
  const lines = parseStatusLyrics('[00:01.00]one\n[00:02.50]two\n[00:04.00]\ninvalid')
  assert.equal(statusLyricAt(lines, 999, 'title'), 'title')
  assert.equal(statusLyricAt(lines, 1000, 'title'), 'one')
  assert.equal(statusLyricAt(lines, 2500, 'title'), 'two')
  assert.equal(statusLyricAt(lines, 4500, 'title'), '')
  const invalid = Object.assign(new StatusLyricsConfig(), { fontSize: NaN, color: 'bad', opacity: -1, fontWeight: 2000, offsetY: 9999 })
  const normalized = StatusLyricsConfig.normalize(invalid)
  assert.equal(normalized.fontSize, 14)
  assert.equal(normalized.fontWeight, 900)
  assert.equal(normalized.opacity, 0.2)
  assert.equal(normalized.offsetY, 160, '应用内歌词的纵向微调有上限')
  assert.equal(normalized.color, '#FFFFFF')

  const values = new Map()
  const pending = new Map()
  const { StatusLyricsService: service } = load('services/StatusLyricsService', {
    '@kit.AbilityKit': { common: {} },
    '@kit.ArkData': { preferences: { async getPreferences() { return { async get(key, fallback) { return values.get(key) ?? fallback }, async put(key, value) { values.set(key, value) }, async flush() {} } } } },
    '@kit.ArkUI': { display: { getDefaultDisplaySync: () => ({ width: 1080, height: 2400, densityPixels: 3 }) } },
    '../models/statusLyrics': model,
    './SongMetadataCache': { SongMetadataCache: { lyrics(song) { return new Promise(resolve => pending.set(song.id, resolve)) }, lrc: value => value } }
  })
  const context = {}
  await service.init(context)
  assert.equal(appStorage.get('statusLyricText'), undefined, '启动恢复不能凭空显示歌词')
  assert.equal(tick, undefined, '未开启时不启动计时器')

  // 没有权限申请、没有悬浮窗，开启就是打开播放器顶部的那一条。
  await service.setEnabled(context, true)
  assert.equal(service.snapshot().enabled, true)
  assert.equal(appStorage.get('statusLyricsEnabled'), true)
  assert.equal(typeof tick, 'function', '开启后开始刷新当前歌词行')

  const store = { currentSong: { id: 'first', name: 'first title' }, position: 2000 }
  service.bind(store)
  store.currentSong = { id: 'second', name: 'second title' }
  tick()
  pending.get('second')('[00:00.00]new line\n[00:02.50]next line')
  await flush()
  pending.get('first')('[00:00.00]stale line')
  await flush()
  assert.equal(appStorage.get('statusLyricText'), 'new line', 'An old request cannot replace current lyrics')
  store.position = 2500; tick()
  assert.equal(appStorage.get('statusLyricText'), 'next line')

  const styled = service.snapshot()
  styled.color = '#FFCC00'; styled.fontSize = 20; styled.opacity = 0.5; styled.width = 900
  await service.setConfig(styled)
  assert.equal(appStorage.get('statusLyricColor'), '#FFCC00')
  assert.equal(appStorage.get('statusLyricFontSize'), 20)
  assert.equal(appStorage.get('statusLyricOpacity'), 0.5)
  assert.equal(appStorage.get('statusLyricWidth'), 900, '最大宽度按配置存下来，由组件自己钳')
  assert.equal(service.snapshot().enabled, true, '改外观不能改开关')

  await service.setEnabled(context, false)
  assert.equal(tick, undefined, '关闭后停掉计时器')
  assert.equal(appStorage.get('statusLyricText'), '')
  await service.setEnabled(context, true)
  // 重新开启直接用已经取到的歌词行，不会重复请求
  assert.equal(appStorage.get('statusLyricText'), 'next line', '重新开启立刻恢复当前行')
  await service.release()
  assert.equal(tick, undefined)
  assert.equal(appStorage.get('statusLyricText'), '')

  // 架构约束：不能再出现系统悬浮窗 / 该权限
  const source = fs.readFileSync(path.join(base, 'services/StatusLyricsService.ets'), 'utf8')
  // 注释里会提到旧方案，断言只看代码本身
  const code = source.split('\n')
    .filter((line) => !/^\s*(\*|\/\/|\/\*)/.test(line))
    .join('\n')
  assert.equal(/SYSTEM_FLOAT_WINDOW/.test(code), false, '不能声明 SYSTEM_FLOAT_WINDOW')
  assert.equal(/createWindow|TYPE_FLOAT|window\.Window/.test(code), false, '不能创建系统悬浮窗')
  const moduleJson = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/module.json5'), 'utf8')
  assert.equal(/SYSTEM_FLOAT_WINDOW/.test(moduleJson), false, 'module.json5 不能申请 SYSTEM_FLOAT_WINDOW')
  const index = fs.readFileSync(path.join(base, 'pages/Index.ets'), 'utf8')
  assert.equal(/StatusLyricBar/.test(index), true, '首页必须挂载应用内歌词条')
  console.log('Status lyrics passed: in-app line selection, no permission prompt, no float window, stale requests, style publishing, disable/re-enable cleanup.')
}
run().catch(error => { console.error(error); process.exitCode = 1 })
