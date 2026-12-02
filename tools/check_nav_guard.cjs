// node tools/check_nav_guard.cjs <Harmony SDK typescript.js>
// 校验「同一首歌曲连点只入栈一个播放页」的规则，且不误伤其他页面。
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

class FakeStack {
  constructor(names) { this.names = names || [] }
  getAllPathName() { return this.names.slice() }
  pushPathByName(name) { this.names.push(name) }
}

function run() {
  const { NavGuard } = load('services/NavGuard')

  // 1. 空栈：正常入栈一次
  const stack = new FakeStack([])
  assert.equal(NavGuard.openPlay(stack), true)
  assert.deepEqual(stack.names, ['PlayPage'])

  // 2. 连点：栈顶已经是播放页，不再叠第二个
  assert.equal(NavGuard.openPlay(stack), false)
  assert.equal(NavGuard.openPlay(stack), false)
  assert.deepEqual(stack.names, ['PlayPage'])

  // 3. 播放页 → 百科页 → 播放页：允许
  const mixed = new FakeStack(['PlayPage', 'SongWikiPage'])
  assert.equal(NavGuard.openPlay(mixed), true)
  assert.deepEqual(mixed.names, ['PlayPage', 'SongWikiPage', 'PlayPage'])

  // 4. 首页 → 播放页 → 百科页 → 播放页：同样允许
  const deep = new FakeStack(['Index', 'PlayPage', 'SongWikiPage'])
  assert.equal(NavGuard.openPlay(deep), true)
  assert.equal(deep.names.length, 4)

  // 5. 其他页面不去重，重复打开照常入栈
  const wiki = new FakeStack(['PlayPage'])
  NavGuard.push(wiki, 'SongWikiPage', null)
  NavGuard.push(wiki, 'SongWikiPage', null)
  assert.deepEqual(wiki.names, ['PlayPage', 'SongWikiPage', 'SongWikiPage'])

  // 6. push 统一入口同样拦住重复播放页
  const viaPush = new FakeStack(['PlayPage'])
  NavGuard.push(viaPush, 'PlayPage', null)
  assert.deepEqual(viaPush.names, ['PlayPage'])

  // 7. 拿不到栈信息时放行，不把用户卡在列表页
  const broken = { getAllPathName() { throw new Error('stack not ready') }, pushPathByName(name) { (this.pushed = this.pushed || []).push(name) } }
  assert.equal(NavGuard.openPlay(broken), true)
  assert.deepEqual(broken.pushed, ['PlayPage'])

  // 8. 源码里不允许再出现裸的 PlayPage 入栈，必须统一走 NavGuard
  const offenders = []
  const walk = (dir) => {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name)
      if (entry.isDirectory()) { walk(full); continue }
      if (!entry.name.endsWith('.ets')) { continue }
      const text = fs.readFileSync(full, 'utf8')
      if (/pushPathByName\(\s*'PlayPage'/.test(text)) { offenders.push(path.relative(base, full)) }
    }
  }
  walk(base)
  assert.deepEqual(offenders, [], '播放页入栈必须统一走 NavGuard.openPlay')

  console.log('nav guard ok')
}

run()
