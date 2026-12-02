// node tools/check_playback_contracts.cjs <Harmony SDK typescript.js>
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require(process.argv[2])
const base = path.resolve(__dirname, '../entry/src/main/ets')
function load(file, imports) {
  const source = fs.readFileSync(path.join(base, file + '.ets'), 'utf8')
  const output = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 } }).outputText
  const module = { exports: {} }
  vm.runInNewContext(output, { module, exports: module.exports, console,
    AppStorage: { setOrCreate() {} }, require(name) {
      if (!(name in imports)) { throw new Error('Unexpected import ' + name) }
      return imports[name]
    } }, { filename: file })
  return module.exports
}

async function run() {
  let calls = []
  let respond = async () => ({ code: 200, data: [] })
  const ApiClient = { cookie: 'MUSIC_U=test; os=ios', async get(url, params) { calls.push({ url, params }); return respond(url, params) } }
  const { SongUrlService } = load('services/SongUrlService', { './ApiClient': { ApiClient } })
  respond = async () => ({ code: 200, data: [{ id: 12, url: 'https://cdn/play.mp3', level: 'exhigh', size: 42, freeTrialInfo: { end: 30000 } }] })
  const played = await SongUrlService.resolve('12', 'exhigh')
  assert.equal(calls.at(-1).url, '/song/url/v1')
  assert.equal(played.size, 42)
  assert.equal(played.freeTrialInfo.end, 30000)
  assert.match(calls.at(-1).params.find(p => p.key === 'cookie').value, /os=pc/)
  assert.doesNotMatch(calls.at(-1).params.find(p => p.key === 'cookie').value, /os=ios/)
  respond = async () => ({ code: 200, data: { id: 12, url: 'https://cdn/download.flac', level: 'hires' } })
  assert.equal((await SongUrlService.resolveDownload('12', 'hires')).level, 'hires')
  assert.equal(calls.at(-1).url, '/song/download/url/v1')
  respond = async () => ({ code: 200, data: [{ id: 12, url: null }] })
  assert.equal(await SongUrlService.resolve('12', 'exhigh'), undefined)
  respond = async () => ({ code: 403, data: [] })
  await assert.rejects(() => SongUrlService.resolve('12', 'exhigh'), /403/)

  const AppSettings = { fmMode: 'DEFAULT', fmSubmode: '', async saveFmMode(mode, submode) { this.fmMode = mode; this.fmSubmode = submode } }
  const queues = []
  const playerController = { async setQueue(songs) { queues.push(songs) }, setQueueFiller() {} }
  const { FmRoamingApi } = load('services/FmRoamingApi', {
    '@kit.CryptoArchitectureKit': { cryptoFramework: {} }, '@kit.ArkTS': { util: {} },
    '@kit.NetworkKit': { http: {} }, '@kit.CoreFileKit': { fileIo: {} }, './ApiClient': { ApiClient }
  })
  const parsedScenes = FmRoamingApi.parseScenes({ code: 200, data: { crossPlatformResource: { dslData: {
    currentSceneList: [{ code: 'SLEEP_HELP', title: '助眠' }, { code: 'SLEEP_HELP', title: '重复' }, { code: 'bad code', title: '无效' }],
    privateFmModeExt: { SCENE_RCMD: { SLEEP_HELP: { fmCascadeModeStr: 'real-cascade' } } }
  } } } })
  assert.equal(parsedScenes.length, 1)
  assert.equal(parsedScenes[0].cascade, 'real-cascade')
  assert.equal(FmRoamingApi.fallbackScenes().some(scene => scene.submode === 'SLEEP'), false)
  FmRoamingApi.getScenes = async () => FmRoamingApi.fallbackScenes()
  const { PrivateFmService } = load('services/PrivateFmService', {
    '../models/api': { mapApiSong: item => item }, './ApiClient': { ApiClient },
    './AppSettings': { AppSettings }, './PlayerController': { playerController }, './FmRoamingApi': { FmRoamingApi }
  })
  const songs = tag => [1, 2, 3].map(id => ({ id: tag + id, name: tag, img: '', author: '', url: '' }))
  let releaseSlow
  const slow = new Promise(resolve => { releaseSlow = resolve })
  respond = async (url, params) => {
    if (url === '/personal_fm') { await slow; return { code: 200, data: songs('old') } }
    return { code: 200, data: songs('latest') }
  }
  const first = PrivateFmService.switchMode('DEFAULT', '')
  await PrivateFmService.switchMode('FAMILIAR', '')
  releaseSlow()
  assert.equal((await first).length, 0)
  assert.equal(queues.length, 1)
  assert.equal(queues[0][0].id, 'latest1')
  assert.equal(AppSettings.fmMode, 'FAMILIAR')
  respond = async () => ({ code: 500, data: [] })
  await assert.rejects(() => PrivateFmService.switchMode('SCENE_RCMD', 'FOCUS'), /加载失败/)
  assert.equal(AppSettings.fmMode, 'FAMILIAR')
  respond = async () => ({ code: 200, data: songs('puzzle') })
  calls = []
  await PrivateFmService.switchMode('DEFAULT', 'PUZZLE')
  assert.equal(calls[0].url, '/personal_fm')
  assert.equal(calls[0].params.some(p => p.key === 'submode'), false)
  assert.equal(AppSettings.fmSubmode, 'PUZZLE')
  respond = async () => ({ code: 200, data: songs('random').map(song => ({ ...song, alg: 'random' })) })
  await assert.rejects(() => PrivateFmService.switchMode('SCENE_RCMD', 'FOCUS'), /有效推荐/)
  assert.equal(AppSettings.fmSubmode, 'PUZZLE')

  const names = ['0_75', '1_00', '1_25', '1_75', '2_00', '0_50', '1_50', '3_00', '0_25', '0_125']
  const PlaybackSpeed = Object.fromEntries(names.map((name, value) => ['SPEED_FORWARD_' + name + '_X', value]))
  const { nearestPlaybackRate } = load('services/PlaybackRate', { '@kit.MediaKit': { media: { PlaybackSpeed } } })
  assert.equal(nearestPlaybackRate(1).speed, 1)
  assert.equal(nearestPlaybackRate(1.49).speed, 6)
  assert.equal(nearestPlaybackRate(1.74).speed, 3)
  assert.equal(nearestPlaybackRate(NaN).value, 1)
  console.log('Playback contracts passed: separate URL payloads, entitlement metadata, stale mode requests, failed selection rollback, puzzle requests, speed enums.')
}
run().catch(error => { console.error(error); process.exitCode = 1 })
