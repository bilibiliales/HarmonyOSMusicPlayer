// node tools/check_share_compose.cjs <Harmony SDK typescript.js>
// 覆盖：减少推荐入口与位置、桌面漫游卡片本地图标、发布笔记 @/喜欢列表/资源类型、动态可见范围。
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require(process.argv[2] || path.resolve('C:/Users/user/node_modules/typescript/lib/typescript.js'))
const base = path.resolve(__dirname, '../entry/src/main/ets')
const media = path.resolve(__dirname, '../entry/src/main/resources/base/media')

function read(file) {
  return fs.readFileSync(path.join(base, file + '.ets'), 'utf8')
}

function load(file, globals = {}) {
  const source = read(file)
  const output = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 }
  }).outputText
  const module = { exports: {} }
  const sandbox = Object.assign({ module, exports: module.exports, console, require() { throw new Error('Unexpected import') } }, globals)
  vm.runInNewContext(output, sandbox, { filename: file })
  return module.exports
}

// 1. /share/resource 的 type 映射：节目必须转 djprogram，动态/歌手不是资源
const share = load('services/ShareResourceType')
assert.equal(share.shareTypeOf('program'), 'djprogram', '节目要转成 djprogram')
assert.equal(share.shareTypeOf('song'), 'song')
assert.equal(share.shareTypeOf('album'), 'album')
assert.equal(share.shareTypeOf('djradio'), 'djradio')
assert.equal(share.shareTypeOf('event'), 'noresource', '动态转发不能当成资源分享')
assert.equal(share.shareTypeOf('artist'), 'noresource')
assert.equal(share.isShareableResource('mv'), true)
assert.equal(share.isShareableResource('user'), false)
assert.equal(share.kindOf('program'), '节目')
assert.equal(share.kindOf('playlist'), '歌单')

// 2. 桌面卡片：7 个场景图标必须打包在 app.media，且按标题映射
const iconModule = load('musiccard/FmSceneIcon', { $r: (value) => value })
assert.equal(iconModule.fmSceneIcon('伤感', 'NIGHT_EMO'), 'app.media.fm_scene_emo')
assert.equal(iconModule.fmSceneIcon('助眠', 'SLEEP_HELP'), 'app.media.fm_scene_sleep')
assert.equal(iconModule.fmSceneIcon('运动', 'EXERCISE'), 'app.media.fm_scene_sport')
assert.equal(iconModule.fmSceneIcon('通勤', 'COMMUTE'), 'app.media.fm_scene_commute')
assert.equal(iconModule.fmSceneIcon('专注', 'FOCUS'), 'app.media.fm_scene_focus')
assert.equal(iconModule.fmSceneIcon('欢快', 'UPBEAT'), 'app.media.fm_scene_happy')
assert.equal(iconModule.fmSceneIcon('治愈', 'HEALING'), 'app.media.fm_scene_heal')
assert.equal(iconModule.fmSceneIcon('放松', 'RELAX'), 'app.media.fm_scene_heal')
assert.equal(iconModule.fmSceneIcon('未知场景', 'UNKNOWN'), 'app.media.fm_scene_happy')
assert.equal(iconModule.fmSceneIcon('助眠', 'SLEEP_HELP', false), 'app.media.fm_scene_sleep_dim', '未选中用灰色那套')
assert.equal(iconModule.fmSceneIcon('治愈', 'HEALING', false), 'app.media.fm_scene_heal_dim')

const iconIds = ['fm_scene_emo', 'fm_scene_sleep', 'fm_scene_sport', 'fm_scene_commute',
  'fm_scene_focus', 'fm_scene_happy', 'fm_scene_heal']
for (const id of iconIds) {
  for (const suffix of ['', '_dim']) {
    const file = path.join(media, `${id}${suffix}.png`)
    assert.ok(fs.existsSync(file), `${id}${suffix}.png 必须随包提供`)
    const head = Array.from(fs.readFileSync(file).subarray(0, 8))
    assert.deepEqual(head, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a], `${id}${suffix}.png 必须是合法 PNG`)
  }
}

const card = read('musiccard/RoamingCard')
assert.ok(card.includes('fmSceneIcon(scene.title'), '卡片图标要走本地映射')
assert.ok(/Image\(icon\)/.test(card), '卡片图标用 Image + fillColor 渲染')
assert.ok(!/SymbolGlyph\(icon\)/.test(card), 'SymbolGlyph 渲染 app.media 会空白，卡片里禁止再出现')
const roaming = read('services/FmRoamingApi')
assert.ok(roaming.includes("['伤感', '助眠', '运动', '通勤']"), '卡片四个快捷场景优先挑有本地图标的')

// 3. 减少推荐：接口、状态回写与菜单位置（倒数第二，最后是自定义气泡）
const trash = read('services/RecommendTrash')
assert.ok(trash.includes("'/fm_trash'"), '必须调用 /fm_trash')
assert.ok(trash.includes("{ key: 'id', value: songId }"), 'id 参数不能少')
const codeCheck = trash.indexOf('response.code !== 200')
const mark = trash.indexOf('RecommendTrash.ids = RecommendTrash.ids.concat')
assert.ok(codeCheck > 0 && mark > codeCheck, '只有服务端返回 200 才能标记为已减少推荐')

const play = read('pages/Play')
assert.ok(play.includes("case 'trash': this.reduceRecommendation()"), '菜单动作要接上')
assert.ok(play.includes("this.performAction('trash'))"), '更多菜单要有减少推荐')
const ringtone = play.indexOf("this.performAction('ringtone'))")
const reduce = play.indexOf("this.performAction('trash'))")
const bubble = play.indexOf('this.CustomizeBubble()')
assert.ok(ringtone > 0 && reduce > ringtone, '减少推荐放在设为铃声之后')
assert.ok(bubble > reduce, '减少推荐必须是倒数第二项，最后一项是底部功能自定义气泡')
assert.ok(play.indexOf("hand_thumbsdown") > 0, '减少推荐用拇指向下图标')

// 4. 发布笔记：@ 提及、喜欢列表兜底、140 字、纯文本 noresource
const publish = read('pages/PublishEvent')
assert.ok(publish.includes("'/get/userids'"), '要按文档调用 /get/userids')
assert.ok(publish.includes("{ key: 'nicknames', value: keyword }"), '昵称参数名必须是 nicknames')
assert.ok(publish.includes("endsWith('@')"), '输入 @ 要自动唤起选人')
assert.ok(publish.includes("'publish_mention_input'"), '半模态搜索框要能主动聚焦')
assert.ok(publish.includes('insertMention'), '选中用户后要插入 @昵称')
assert.ok(publish.includes("'/likelist'"), '没有搜索词时默认展示我喜欢的音乐')
assert.ok(publish.includes('我喜欢的音乐'), '喜欢列表要有分组标题')
assert.ok(publish.includes('PUBLISH_LIMIT: number = 140'), '按接口文档限制 140 字')
assert.ok(publish.includes("value: 'noresource'"), '纯文本动态必须显式 noresource')
assert.ok(publish.includes('shareTypeOf(this.attach.type)'), '附件类型要走统一映射')
for (const tab of ["key: 'song'", "key: 'playlist'", "key: 'mv'", "key: 'djradio'"]) {
  assert.ok(publish.includes(tab), `资源选择要有 ${tab} 分类`)
}
assert.ok(publish.includes("'/search'"), '资源搜索沿用 /search')

// 5. 动态可见范围：本人动态菜单 + 接口参数
const privacy = read('services/EventPrivacy')
assert.ok(privacy.includes("'/event/privacy'"), '必须调用 /event/privacy')
assert.ok(privacy.includes("{ key: 'evId'") && privacy.includes("{ key: 'privacy'"), 'evId/privacy 都是必选参数')
for (const value of ['value: 0', 'value: 1', 'value: 2', 'value: 6']) {
  assert.ok(privacy.includes(value), `要覆盖可见范围 ${value}`)
}
for (const file of ['components/EventCard', 'pages/EventDetail']) {
  const source = read(file)
  assert.ok(source.includes('修改可见范围'), `${file} 的更多菜单要有修改可见范围`)
  assert.ok(source.includes('EventPrivacy.set'), `${file} 要真的调用接口`)
  assert.ok(source.includes('EventPrivacy.label'), `${file} 要显示当前可见范围`)
}
const sheet = read('components/ShareSheet')
assert.ok(sheet.includes("pushPathByName('PublishEventPage'"), '动态分享改为进发布页补文字/@')
assert.ok(!sheet.includes("'/share/resource'"), '分享面板不再直接发布，避免绕过 @ 与字数校验')

console.log('share & compose ok')
