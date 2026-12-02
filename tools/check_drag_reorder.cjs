// node tools/check_drag_reorder.cjs <Harmony SDK typescript.js>
//
// 拖动交互回归：
//  1. 落点计算的纯函数（长按拖到哪一格/哪一行）边界正确；
//  2. 拼图只保留「长按拖动松手交换」，点击交换已移除；
//  3. 底部功能自定义的排序不再依赖系统 drag / onDrop，改为整卡跟手；
//  4. 播放队列整行跟手，松手按行高换算目标行；
//  5. 底部「播放页底部功能自定义」入口是半透明灰底白字、无小尖角。
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require(process.argv[2])

const base = path.resolve(__dirname, '../entry/src/main/ets')
const read = (file) => fs.readFileSync(path.join(base, file + '.ets'), 'utf8')

// 1. 落点函数
const source = read('services/DragReorder')
const output = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021 } }).outputText
const mod = { exports: {} }
vm.runInNewContext(output, { module: mod, exports: mod.exports }, { filename: 'DragReorder.ets' })
const { dragDropIndex } = mod.exports

assert.equal(dragDropIndex(0, 0, 58, 6), 0, '没位移不换位')
assert.equal(dragDropIndex(2, 28, 58, 6), 2, '不足半格回到原位')
assert.equal(dragDropIndex(2, 30, 58, 6), 3, '超过半格落到下一行')
assert.equal(dragDropIndex(2, -30, 58, 6), 1, '向上拖落到上一行')
assert.equal(dragDropIndex(0, -999, 58, 6), 0, '顶部越界钳住')
assert.equal(dragDropIndex(5, 999, 58, 6), 5, '底部越界钳住')
assert.equal(dragDropIndex(0, 58, 58, 1), 0, '只有一行时钳到 0')
assert.equal(dragDropIndex(3, 0, 0, 6), 3, '步长为 0 时不换位')
assert.equal(dragDropIndex(0, 58, 58, 0), 0, '空列表不换位')
assert.equal(dragDropIndex(1, NaN, 58, 6), 1, '异常位移不换位')
assert.equal(dragDropIndex(-1, 58, 58, 6), -1, '非法起点原样返回')

// 2. 拼图：点击不再参与交换，只保留长按拖动
const puzzle = read('components/CoverPuzzle')
assert.equal(/tapTile/.test(puzzle), false, '点击选中/点击交换的逻辑要删掉')
assert.equal(/clickGuard/.test(puzzle), false, '不再需要吞补发的 click')
assert.equal(/\.onClick\(\) => this\.tapTile/.test(puzzle), false, '拼图格子不能再挂点击交换')
assert.ok(puzzle.includes('GestureGroup(GestureMode.Sequence'), '仍然是「先长按后平移」的顺序手势')
assert.ok(/LongPressGesture\(\{ repeat: false, duration: 280 \}\)/.test(puzzle), '长按 280ms 起拖')
assert.ok(puzzle.includes('this.targetOf(index)'), '松手按落点格子交换')
assert.ok(puzzle.includes('this.targetOf(this.dragging) === position'), '拖动中高亮将要落到的格子')
assert.ok(puzzle.includes('dragDropIndex(index % 3, this.moveX, edge, 3)'), '列按位移换算并钳在 0-2')
assert.ok(puzzle.includes('dragDropIndex(Math.floor(index / 3), this.moveY, edge, 3)'), '行同理')
assert.ok(puzzle.includes('长按一块拼图后拖动'), '提示文案要说明长按拖动交换')
assert.ok(puzzle.includes('TouchType.Up && this.dragging >= 0 && !this.panned'), '长按后没拖动就抬手要收回浮起状态')

// 3. 底部功能自定义：整卡跟手排序，不再用系统 drag
const customizer = read('components/PlayerActionCustomizer')
assert.equal(/\.draggable\(/.test(customizer), false, '系统 draggable 的预览只有一小块，改掉')
assert.equal(/\.onDrop\(/.test(customizer), false, '系统 onDrop 命中判定不可靠，改掉')
assert.ok(customizer.includes('GestureGroup(GestureMode.Sequence'), '自定义「长按 + 平移」手势')
assert.ok(customizer.includes('beginDrag(id)'), '长按开始拖动')
assert.ok(customizer.includes('dragDropIndex(this.dragFrom, this.dragDx, CARD_STEP, this.selected.length)'), '按卡片步长换算落点')
assert.ok(customizer.includes('ForEach(this.selected, (id: string) =>'), '换位不能依赖 ForEach 的 index 参数')
assert.ok(customizer.includes('.translate({ x: this.dragId === id ? this.dragDx : 0 })'), '整张卡片跟着手指走')
assert.ok(customizer.includes('.enableScrollInteraction(this.dragId.length === 0)'), '拖动时禁止横向 Scroll 抢手势')
assert.ok(customizer.includes('.clip(false)'), '拖动中的卡片不能被 Scroll 裁掉')
assert.ok(customizer.includes('TouchType.Up && this.dragId === id && this.dragDx === 0'), '长按未拖动抬手要复位')

// 4. 播放队列：整行跟手
const play = read('pages/Play')
assert.equal(/finishQueueDrag/.test(play), false, '旧的 onDrop 落位逻辑要删掉')
assert.equal(/QueueDragPreview/.test(play), false, '不再用小块 drag 预览')
assert.equal(/\.onDrop\(/.test(play), false, '队列不再依赖 onDrop')
assert.ok(play.includes('dragDropIndex(from, offset, QUEUE_ROW_HEIGHT, this.playerStore.queue.length)'), '按行高换算目标行')
assert.ok(play.includes('.translate({ y: this.queueDragIndex === index ? this.queueDragOffset : 0 })'), '整行跟着手指走')
assert.ok(play.includes('.enableScrollInteraction(this.queueDragIndex < 0)'), '拖动时禁止列表滚动')
assert.ok(play.includes('playerController.moveQueueItem(from, to)'), '松手真正换位')
assert.ok(play.includes('TouchType.Up && this.queueDragIndex === index && this.queueDragOffset === 0'), '长按未拖动抬手要复位')
const queueStart = play.indexOf('private QueueSheet()')
const queue = play.slice(queueStart, play.indexOf('private closeSheet', queueStart) > 0 ? undefined : undefined)
assert.ok(/GestureGroup\(GestureMode\.Sequence,\s*LongPressGesture/.test(queue), '抓手挂「长按 + 纵向平移」手势')
assert.ok(queue.includes('PanDirection.Vertical'), '队列只响应纵向拖动')

// 5. 底部入口：半透明灰底 + 白字，无尖角
const bubbleStart = play.indexOf('private CustomizeBubble()')
assert.ok(bubbleStart > 0, '菜单底部仍要有自定义入口')
const bubble = play.slice(bubbleStart, play.indexOf('private PlaybackRateSheet()', bubbleStart))
assert.ok(bubble.includes("backgroundColor('rgba(118,118,128,0.58)')"), '入口用半透明灰底')
assert.equal(/rotate\(\{ angle: 45 \}\)/.test(bubble), false, '不要再有小尖角')
assert.equal(/TC\.accent\(\)/.test(bubble), false, '不要用强调色，不抢视线')
assert.ok(bubble.includes("Text('播放页底部功能自定义').fontSize(13).fontColor('#FFFFFF')"), '文字始终白色')
assert.ok(bubble.includes("SymbolGlyph($r('sys.symbol.list_bullet')).fontSize(15).fontColor(['#FFFFFF'])"), '图标也是白色')

console.log('Drag reorder passed: drop index bounds, puzzle long-press only, whole-card/row follow finger, subtle customize entry.')
