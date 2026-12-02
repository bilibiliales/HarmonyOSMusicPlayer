// node tools/check_audio_effects.cjs <Harmony SDK typescript.js>
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require(process.argv[2])
const base = path.resolve(__dirname, '../entry/src/main/ets')
function load(file, imports, appStorage) {
  const source = fs.readFileSync(path.join(base, file + '.ets'), 'utf8')
  const output = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 } }).outputText
  const module = { exports: {} }
  vm.runInNewContext(output, { module, exports: module.exports, console,
    AppStorage: { get: key => appStorage.get(key), setOrCreate: (key, value) => appStorage.set(key, value) },
    require(name) { if (!(name in imports)) throw new Error('Unexpected import ' + name); return imports[name] }
  }, { filename: file })
  return module.exports
}

async function run() {
  const appStorage = new Map()
  const model = load('models/audioEffects', {}, appStorage)
  const catalog = model.audioEffectCatalog()
  assert.equal(new Set(catalog.map(item => item.id)).size, catalog.length)
  assert.equal(new Set(catalog.map(item => item.config.nodeType)).size, 11)
  assert.equal(catalog.length, 45)
  const config = model.AudioEffectConfig.normalize({ nodeType: 201, gains: [50, -50, NaN], rotationTime: 60, radius: 0, angle: 360 })
  assert.deepEqual(Array.from(config.gains), [12, -12, 0, 0, 0, 0, 0, 0, 0, 0])
  assert.equal(config.rotationTime, 40)
  assert.equal(config.radius, 1)
  assert.equal(config.angle, 359)

  const files = new Map([['/music.wav', new Uint8Array(64)]])
  const handles = new Map([[11, '/music.wav']])
  let sequence = 11, nativeLoads = 0, deferred
  const stored = new Map()
  const fileIo = {
    OpenMode: { READ_ONLY: 0, READ_WRITE: 2, CREATE: 4, TRUNC: 8 }, mkdirSync() {}, listFileSync() { return [] },
    openSync(name, mode) { if (!files.has(name)) { if (!(mode & 4)) throw Error('Missing file'); files.set(name, new Uint8Array(64)) }; const fd = ++sequence; handles.set(fd, name); return { fd } },
    async open(name, mode) { return this.openSync(name, mode) },
    statSync(fd) { const name = typeof fd === 'string' ? fd : handles.get(fd); return { size: files.get(name).length } },
    async stat(fd) { return this.statSync(fd) },
    closeSync(file) { handles.delete(typeof file === 'number' ? file : file.fd) }, async close(file) { this.closeSync(file) },
    unlinkSync(name) { files.delete(name) },
    readSync(fd, buffer, options) { const bytes = files.get(handles.get(fd)).slice(options.offset, options.offset + options.length); new Uint8Array(buffer).set(bytes); return bytes.length },
    async copyFile(fd, destination) { files.set(destination, files.get(handles.get(fd)).slice()) }
  }
  const calls = [], cancelled = []
  const native = {
    supportedNodes() { nativeLoads++; return Array.from({ length: 11 }, (_, index) => index + 201) },
    async process(id, uri, fd, length, output, config) {
      calls.push({ id, config, output });
      if (deferred) await deferred.promise
      files.set(output, Uint8Array.from({ length: 100 }, (_, index) => index))
      return output
    }, cancel(id) { cancelled.push(id) }
  }
  const { AudioEffectService } = load('services/AudioEffectService', {
    '@kit.ArkData': { preferences: { async getPreferences() { return { async get(key, fallback) { return stored.get(key) ?? fallback }, async put(key, value) { stored.set(key, value) }, async flush() {} } } } },
    '@kit.CoreFileKit': { fileIo }, '../models/audioEffects': model,
    './StreamingAudio': { StreamingDownload: class { cancel() {} } }, 'libmusic_effects.so': { default: native }
  }, appStorage)
  const context = { filesDir: '/files', cacheDir: '/cache' }
  await AudioEffectService.init(context)
  assert.equal(nativeLoads, 0, 'ordinary startup must not load native effects')
  await AudioEffectService.saveCustom('我的音效', config)
  const id = AudioEffectService.snapshot().selectedId
  const changed = model.AudioEffectConfig.normalize(config); changed.gains[0] = 4
  await AudioEffectService.saveCustom('修改后的音效', changed, id)
  assert.equal(AudioEffectService.snapshot().custom.length, 1)
  assert.equal(AudioEffectService.snapshot().custom[0].config.gains[0], 4)
  await AudioEffectService.deleteCustom(id)
  assert.equal(AudioEffectService.snapshot().selectedId, 'eq-default')
  await AudioEffectService.setEnabled(true)
  await AudioEffectService.select('separation')
  const separate = AudioEffectService.snapshot().config; separate.vocalMix = 0.25
  await AudioEffectService.apply(separate)
  const source = await AudioEffectService.processSource(context, { uri: '/music.wav', fd: 11, length: 64, duration: 1000 })
  assert.equal(calls.at(-1).config.nodeType, 204)
  assert.equal(calls.at(-1).config.vocalMix, 0.25)
  const buffer = new ArrayBuffer(8), descriptor = source.descriptor()
  assert.equal(descriptor.callback(buffer, 8, 25), 8)
  assert.deepEqual(Array.from(new Uint8Array(buffer)), [25, 26, 27, 28, 29, 30, 31, 32])
  assert.equal(descriptor.callback(buffer, 8, 98), 2)
  const output = calls.at(-1).output
  source.cancel(); source.cancel()
  assert.equal(files.has(output), false)
  assert.equal(descriptor.callback(buffer, 8, 0), 0)
  deferred = {}; deferred.promise = new Promise(resolve => deferred.resolve = resolve)
  const pending = AudioEffectService.processSource(context, { uri: '/music.wav', fd: 11, length: 64, duration: 1000 })
  const rejection = assert.rejects(pending, /取消/)
  while (!appStorage.get('audioEffectsProcessing') || calls.length < 2) await Promise.resolve()
  AudioEffectService.cancelProcessing()
  assert.equal(appStorage.get('audioEffectsProcessing'), false)
  deferred.resolve(); await rejection
  assert.ok(cancelled.length > 0)
  assert.equal(files.has(calls.at(-1).output), false)
  console.log('Audio effects passed: 45 presets / 11 node types, SDK bounds, lazy loading, custom CRUD, separation mix, random reads and cancellation cleanup.')
}
run().catch(error => { console.error(error); process.exitCode = 1 })
