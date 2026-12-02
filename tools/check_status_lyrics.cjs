// node tools/check_status_lyrics.cjs <Harmony SDK typescript.js>
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require(process.argv[2])
const base = path.resolve(__dirname, '../entry/src/main/ets')
const appStorage = new Map()
const localStorage = new Map()
let tick
function load(file, imports) {
  const source = fs.readFileSync(path.join(base, file + '.ets'), 'utf8')
  const output = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 } }).outputText
  const module = { exports: {} }
  vm.runInNewContext(output, {
    module, exports: module.exports,
    AppStorage: { setOrCreate: (key, value) => appStorage.set(key, value), get: key => appStorage.get(key) },
    LocalStorage: class { setOrCreate(key, value) { localStorage.set(key, value) } },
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
  const invalid = Object.assign(new StatusLyricsConfig(), { fontSize: NaN, color: 'bad', opacity: -1, fontWeight: 2000 })
  const normalized = StatusLyricsConfig.normalize(invalid)
  assert.equal(normalized.fontSize, 14)
  assert.equal(normalized.fontWeight, 900)
  assert.equal(normalized.opacity, 0)
  assert.equal(normalized.color, '#FFFFFF')

  let granted = false
  let prompts = 0
  let settingPrompts = 0
  let failCreate = false
  const values = new Map()
  const windows = []
  const pending = new Map()
  const manager = {
    checkAccessTokenSync: () => granted ? 0 : -1,
    async requestPermissionsFromUser() { prompts++ },
    async openPermissionOnSetting() { settingPrompts++ }, on() {}, off() {}
  }
  const { StatusLyricsService: service } = load('services/StatusLyricsService', {
    '@kit.AbilityKit': { abilityAccessCtrl: { createAtManager: () => manager, GrantStatus: { PERMISSION_GRANTED: 0 } },
      bundleManager: { BundleFlag: { GET_BUNDLE_INFO_WITH_APPLICATION: 1 }, getBundleInfoForSelfSync: () => ({ appInfo: { accessTokenId: 7 } }) } },
    '@kit.ArkData': { preferences: { async getPreferences() { return { async get(key, fallback) { return values.get(key) ?? fallback }, async put(key, value) { values.set(key, value) }, async flush() {} } } } },
    '@kit.ArkUI': { display: { getDefaultDisplaySync: () => ({ width: 1080, height: 2400, densityPixels: 3 }), on() {}, off() {} },
      window: { WindowType: { TYPE_FLOAT: 8 }, async createWindow() {
        if (failCreate) throw new Error('profile denied')
        const result = { destroyed: false, async loadContent(path) { this.path = path }, setWindowBackgroundColor(color) { this.color = color },
          async setWindowFocusable(value) { this.focusable = value }, async setWindowTouchable(value) { this.touchable = value },
          async setWindowLayoutFullScreen() {}, async resize(width, height) { this.width = width; this.height = height },
          async moveWindowTo(x, y) { this.x = x; this.y = y }, async showWindow() { this.shown = true }, async destroyWindow() { this.destroyed = true } }
        windows.push(result); return result
      } } },
    '../models/statusLyrics': model,
    './SongMetadataCache': { SongMetadataCache: { lyrics(song) { return new Promise(resolve => pending.set(song.id, resolve)) }, lrc: value => value } }
  })
  const context = {}
  await service.init(context)
  assert.equal(prompts, 0, 'Restoring settings must not request permission')
  await assert.rejects(() => service.setEnabled(context, true), /未获得悬浮窗权限/)
  assert.equal(prompts, 1)
  assert.equal(settingPrompts, 1)
  assert.equal(service.snapshot().enabled, false)
  granted = true
  await service.setEnabled(context, true)
  assert.equal(windows[0].path, 'pages/StatusLyricOverlay')
  assert.equal(windows[0].color, '#00000000')
  assert.equal(windows[0].touchable, false)
  assert.equal(windows[0].focusable, false)
  const store = { currentSong: { id: 'first', name: 'first title' }, position: 2000 }
  service.bind(store)
  store.currentSong = { id: 'second', name: 'second title' }
  tick()
  pending.get('second')('[00:00.00]new line\n[00:02.50]next line')
  await flush()
  pending.get('first')('[00:00.00]stale line')
  await flush()
  assert.equal(localStorage.get('lyricText'), 'new line', 'An old request cannot replace current lyrics')
  store.position = 2500; tick()
  assert.equal(localStorage.get('lyricText'), 'next line')
  await service.setEnabled(context, false)
  assert.equal(windows[0].destroyed, true)
  assert.equal(tick, undefined)
  await service.setEnabled(context, true)
  assert.equal(localStorage.get('lyricText'), 'second title', 'Reenabling invalidates the previous song request')
  pending.get('second')('[00:00.00]reloaded')
  await flush()
  assert.equal(localStorage.get('lyricText'), 'reloaded')
  const moved = service.snapshot()
  moved.width = 8192; moved.offsetY = 65536
  await service.setConfig(moved)
  assert.equal(windows[1].width, 1080)
  assert.equal(windows[1].y, 2376)
  granted = false
  await service.refreshPermission()
  assert.equal(windows[1].destroyed, true)
  assert.equal(service.snapshot().enabled, false)
  assert.equal(tick, undefined)
  assert.match(appStorage.get('statusLyricsError'), /权限已关闭/)
  granted = true; failCreate = true
  await assert.rejects(() => service.setEnabled(context, true), /profile denied/)
  assert.equal(service.snapshot().enabled, false)
  await service.release()
  console.log('Status lyrics passed: line/seek timing, permission denial, transparent click-through window, stale requests, disable/re-enable, geometry, revoked permission and failed creation cleanup.')
}
run().catch(error => { console.error(error); process.exitCode = 1 })
