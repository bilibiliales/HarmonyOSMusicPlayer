const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const ts = require('D:/Program Files/Huawei/DevEco Studio/sdk/default/openharmony/ets/build-tools/ets-loader/node_modules/typescript');
const memory = new Map();
const settings = new Map([['auth_cookie', 'test-cookie'], ['auth_user_id', 'test-user'], ['fm_mode', 'DEFAULT'], ['fm_submode', 'PUZZLE']]);
const modules = new Map();
const fileIo = {
  OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4, READ_ONLY: 8 },
  openSync: (name, mode) => { if (mode === 8 && !memory.has(name)) { throw Error('Missing'); } return { fd: name }; },
  writeSync: (fd, value) => { memory.set(fd, value); return value.length; },
  readTextSync: name => { if (!memory.has(name)) { throw Error('Missing'); } return memory.get(name); },
  closeSync: () => {}, accessSync: name => memory.has(name), unlinkSync: name => memory.delete(name)
};
const kits = {
  '@kit.AbilityKit': {}, '@kit.CoreFileKit': { fileIo },
  '@kit.FormKit': { formBindingData: { createFormBindingData: value => ({ data: structuredClone(value) }) }, formProvider: { updateForm: async () => {} } },
  '@kit.NetworkKit': { http: {} }, '@kit.ArkData': { preferences: { getPreferences: async () => ({ get: async (key, fallback) => settings.get(key) ?? fallback }) } },
  '@kit.IPCKit': { rpc: {} }
};
function load(file) {
  const filename = path.resolve(file);
  if (modules.has(filename)) { return modules.get(filename).exports; }
  const module = { exports: {} }; modules.set(filename, module);
  const output = ts.transpileModule(fs.readFileSync(filename, 'utf8'), { compilerOptions: { target: ts.ScriptTarget.ES2021, module: ts.ModuleKind.CommonJS } }).outputText;
  const requireLocal = name => name.startsWith('@kit.') ? kits[name] : load(path.resolve(path.dirname(filename), name.endsWith('.ets') ? name : name + '.ets'));
  vm.runInThisContext('(function(require,module,exports){' + output + '\n})', { filename })(requireLocal, module, module.exports);
  return module.exports;
}
async function main() {
  const { DailyExtraService } = load('entry/src/main/ets/services/DailyExtraService.ets');
  const { ApiClient } = load('entry/src/main/ets/services/ApiClient.ets');
  const { MusicCardProtocol } = load('entry/src/main/ets/services/MusicCardProtocol.ets');
  const { DesktopWidgetContent } = load('entry/src/main/ets/services/DesktopWidgetContent.ets');
  const { MusicWidgetService } = load('entry/src/main/ets/services/MusicWidgetService.ets');
  for (const [year, month, day, hour] of [[2026, 11, 2, 16], [2026, 11, 31, 23], [2027, 0, 1, 0], [2028, 1, 29, 23]]) {
    const time = new Date(year, month, day, hour, 59, 59, 999);
    assert.equal(DailyExtraService.todayStart(time), new Date(year, month, day).getTime());
  }
  let requested = [];
  ApiClient.get = async (endpoint, parameters = []) => {
    requested.push({ endpoint, parameters });
    return { code: 200, data: { songInfo: { songId: 123, songName: 'Daily song', artistName: 'Artist' }, wishWords: 'Quote' } };
  };
  const sign = await DailyExtraService.vipSign();
  const timestamp = Number(requested[0].parameters.find(item => item.key === 'timestamp').value);
  assert.equal(timestamp, DailyExtraService.todayStart());
  assert.equal(sign.song.id, '123');
  assert.equal(sign.wishWords, 'Quote');
  assert.equal(MusicCardProtocol.parse('{"musicCardAction":"calendar_play","musicCardSongId":"123","requestId":"a"}').musicCardAction, 'calendar_play');
  assert.equal(MusicCardProtocol.parse('{"params":{"musicCardAction":"fm:DEFAULT:PUZZLE"}}').musicCardAction, 'fm:DEFAULT:PUZZLE');
  assert.equal(MusicCardProtocol.parse('{"musicCardAction":"fm:SCENE_RCMD:SLEEP"}').musicCardAction, 'fm:SCENE_RCMD:SLEEP');
  assert.equal(MusicCardProtocol.parse('{"musicCardAction":"unknown"}'), undefined);
  assert.equal(MusicCardProtocol.parse('not json'), undefined);
  const context = { filesDir: '/widget-check' };
  DesktopWidgetContent.syncRoaming(context, { id: 'current', name: 'Current song', author: 'Artist', img: '', url: '' }, true, false, true, 'DEFAULT', 'PUZZLE');
  requested = [];
  await DesktopWidgetContent.refresh(context, 'private_roaming', true);
  assert.equal(requested.length, 0, 'Refreshing a paused roaming card must preserve the current song without fetching another recommendation');
  const roaming = DesktopWidgetContent.roaming(context);
  assert.equal(roaming.song.id, 'current');
  assert.equal(roaming.isPlaying, false);
  assert.equal(roaming.liked, true);
  const lease = MusicWidgetService.binding(MusicWidgetService.empty(), 3, 'private_roaming', context);
  assert.equal(lease.data.data.fmModeTitle, '拼图模式');
  assert.equal(lease.data.data.songId, 'current');
  assert.equal(lease.data.data.liked, true);
  const month = MusicWidgetService.binding(MusicWidgetService.empty(), 3, 'listening_month', context).data.data;
  assert.equal(month.monthAvailable, false);
  assert.equal(month.monthRows.flat().filter(day => day.day > 0).length, new Date(new Date().getFullYear(), new Date().getMonth() + 1, 0).getDate());
  assert.equal(month.monthRows.flat().filter(day => day.minutes > 0).length, 0);
  const formConfig = JSON.parse(fs.readFileSync('entry/src/main/resources/base/profile/form_config.json', 'utf8'));
  const resources = new Set(JSON.parse(fs.readFileSync('entry/src/main/resources/base/element/string.json', 'utf8')).string.map(item => item.name));
  assert.equal(formConfig.forms.length, 6);
  assert.equal(new Set(formConfig.forms.map(form => form.name)).size, 6);
  for (const form of formConfig.forms) {
    assert.ok(fs.existsSync(path.resolve('entry/src/main', form.src)));
    assert.ok(form.supportDimensions.includes(form.defaultDimension));
    assert.ok(resources.has(form.displayName.replace('$string:', '')));
    assert.ok(resources.has(form.description.replace('$string:', '')));
  }
  assert.deepEqual(formConfig.forms.find(form => form.name === 'music_calendar').supportDimensions, ['2*4', '4*4']);
  console.log('PASS: local-midnight sign requests, card protocol, paused roaming synchronization, empty footprint calendar, six form configurations');
}
main().catch(error => { console.error(error); process.exitCode = 1; });
