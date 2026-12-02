// node tools/check_component_members.cjs
//
// ArkTS 里自定义组件的成员名不能和 CustomComponent 自带的通用属性方法重名，
// 否则编译直接报 10505001：
//   Property 'enabled' in type 'X' is not assignable to the same property
//   in base type 'CustomComponent'.
// 这类错误只在 DevEco 编译时才暴露（脚本转译不会碰到），所以这里做静态拦截：
// 所有被状态装饰器修饰的成员名都不许出现在通用属性方法表里。
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')

const base = path.resolve(__dirname, '../entry/src/main/ets')

// 只放「一定会和 CustomComponent 属性方法撞名」的名字，避免误报。
const RESERVED = [
  'enabled', 'visibility', 'opacity', 'id', 'key', 'clip', 'mask', 'zIndex',
  'focusable', 'hitTestBehavior', 'position', 'offset', 'scale', 'rotate',
  'translate', 'width', 'height', 'size', 'margin', 'padding', 'border',
  'shadow', 'blur', 'background', 'backgroundColor', 'animation', 'transition',
  'align', 'constraintSize', 'layoutWeight', 'flexGrow', 'flexShrink'
]

// @State xxx / @Prop xxx / @StorageProp('k') xxx / @Watch('a') xxx ...
const DECORATED = /^\s*@(State|Prop|Link|Provide|Consume|StorageProp|StorageLink|LocalStorageProp|LocalStorageLink|Watch|Track)\b(\([^)]*\))?\s+([A-Za-z_$][\w$]*)\s*[?!]?\s*:/

function walk(dir) {
  const files = []
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name)
    if (entry.isDirectory()) { files.push(...walk(full)) }
    else if (entry.name.endsWith('.ets')) { files.push(full) }
  }
  return files
}

const offenders = []
for (const file of walk(base)) {
  const lines = fs.readFileSync(file, 'utf8').split('\n')
  lines.forEach((line, index) => {
    if (/^\s*(\*|\/\/|\/\*)/.test(line)) { return }
    const match = DECORATED.exec(line)
    if (!match) { return }
    const name = match[3]
    if (RESERVED.includes(name)) {
      offenders.push(`${path.relative(base, file)}:${index + 1} 成员 ${name} 与通用属性方法重名，需改名（例如 timerEnabled / lyricEnabled）`)
    }
  })
}

assert.equal(offenders.length, 0, '组件成员与通用属性方法重名：\n' + offenders.join('\n'))

// 这两个曾经踩坑的组件，确认改名生效。
const sleep = fs.readFileSync(path.join(base, 'components/SleepTimerSheet.ets'), 'utf8')
const bar = fs.readFileSync(path.join(base, 'components/StatusLyricBar.ets'), 'utf8')
assert.equal(/@State\s+enabled\s*:/.test(sleep), false, 'SleepTimerSheet 不能声明 enabled 成员')
assert.ok(/@State\s+timerEnabled\s*:\s*boolean/.test(sleep), 'SleepTimerSheet 用 timerEnabled')
assert.equal(/@StorageProp\([^)]*\)\s+enabled\s*:/.test(bar), false, 'StatusLyricBar 不能声明 enabled 成员')
assert.ok(/@StorageProp\('statusLyricsEnabled'\)\s+lyricEnabled\s*:\s*boolean/.test(bar), 'StatusLyricBar 用 lyricEnabled')

console.log(`Component members passed: ${RESERVED.length} reserved attribute names, no struct field collides.`)
