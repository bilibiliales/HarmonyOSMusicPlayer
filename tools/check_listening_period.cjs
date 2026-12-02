// node tools/check_listening_period.cjs <Harmony SDK typescript.js>
// 校验听歌足迹的周期口径：默认视图必须是「本周/本月」，哪怕这一周/这一个月还没过完。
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

const footprint = load('services/ListeningFootprint')
const {
  listeningCurrentPeriodEnd, listeningPeriodEnd, listeningPeriodStart, listeningPeriodTitle, buildListeningPeriod, listeningDateKey
} = footprint

function keyOf(ms) {
  return listeningDateKey(new Date(ms))
}

function run() {
  // 2026-12-02 是周三：本周 = 11.29(日) ~ 12.05(六)
  const wednesday = new Date(2026, 11, 2, 20, 16)
  const weekEnd = listeningCurrentPeriodEnd('week', wednesday)
  assert.equal(keyOf(weekEnd), '2026-12-05', '周的结束边界是本周六')
  assert.equal(new Date(weekEnd).getHours(), 0, '边界取 0 点')

  // 月：本月最后一天 0 点
  const monthEnd = listeningCurrentPeriodEnd('month', wednesday)
  assert.equal(keyOf(monthEnd), '2026-12-31')

  // 默认视图（offset 0）不能落到上一个周期：没有基准时按本地今天算当前边界
  assert.equal(keyOf(listeningPeriodEnd('week', 0, 0, wednesday)), '2026-12-05', '首屏就是本周')
  assert.equal(keyOf(listeningPeriodEnd('month', 0, 0, wednesday)), '2026-12-31', '首屏就是本月')

  // 有接口基准时用基准（服务端的周/月切分优先）
  const baseWeek = new Date(2026, 11, 5).getTime()
  assert.equal(listeningPeriodEnd('week', baseWeek, 0, wednesday), baseWeek)

  // 往前翻：周 -7 天，月 -该月天数
  assert.equal(keyOf(listeningPeriodEnd('week', baseWeek, -1)), '2026-11-28')
  assert.equal(keyOf(listeningPeriodEnd('week', baseWeek, -2)), '2026-11-21')
  const baseMonth = new Date(2026, 11, 31).getTime()
  assert.equal(keyOf(listeningPeriodEnd('month', baseMonth, -1)), '2026-11-30')
  assert.equal(keyOf(listeningPeriodEnd('month', baseMonth, -2)), '2026-10-31')

  // 日期网格：本周从周日开始，本月从 1 号开始
  assert.equal(listeningDateKey(listeningPeriodStart('week', 0, 0, wednesday)), '2026-11-29')
  assert.equal(listeningDateKey(listeningPeriodStart('month', 0, 0, wednesday)), '2026-12-01')

  // 导航条标题
  assert.equal(listeningPeriodTitle('week', 0, 0, wednesday), '2026.11.29 — 12.5')
  assert.equal(listeningPeriodTitle('month', 0, 0, wednesday), '2026年12月')

  // 当前这一周还没过完：只统计到 12.02，未来几天标记 future，网格仍是 7 天
  const report = {
    startTime: '2026-11-29', endTime: '2026-12-05',
    listenTimeBlock: { playDuration: 300 },
    listenTimeDistributionBlock: {
      durationDetails: [
        { period: '2026-11-29', duration: 120 },
        { period: '2026-12-01', duration: 60 },
        { period: '2026-12-02', duration: 120 }
      ]
    }
  }
  const week = buildListeningPeriod(report, false, wednesday)
  assert.equal(week.days.length, 7)
  assert.equal(week.title, '2026.11.29 — 12.5')
  assert.equal(week.totalMinutes, 300)
  assert.equal(week.listenedDays, 3)
  assert.equal(week.days[0].minutes, 120)
  assert.equal(week.days[4].future, true, '未来日期不能算成已收听')
  assert.equal(week.days[4].minutes, 0)

  // 本月：格子按周日~周六补齐，最后一行不会被裁掉也不会缺行
  const monthReport = {
    startTime: '2026-12-01', endTime: '2026-12-31',
    listenTimeBlock: { playDuration: 300 },
    listenTimeDistributionBlock: { durationDetails: [{ period: '2026-12-01', duration: 300 }] }
  }
  const month = buildListeningPeriod(monthReport, true, wednesday)
  assert.equal(month.days.length, 31)
  assert.equal(month.rows.length, 5, '2026 年 12 月 1 号是周二，5 行足够')
  assert.equal(month.rows[4][4].day, 31, '最后一行最后一个有内容的格子是 31 号')
  assert.ok(month.rows.every((row) => row.length === 7), '每行固定 7 格')
  assert.equal(month.title, '2026年12月')
  assert.equal(month.rows[0][0].day, 0, '1 号之前补空格子')

  // 跨年：1 月的月卡不会把上一年算错
  const january = new Date(2027, 0, 15)
  assert.equal(keyOf(listeningCurrentPeriodEnd('month', january)), '2027-01-31')
  assert.equal(keyOf(listeningPeriodEnd('month', new Date(2027, 0, 31).getTime(), -1)), '2026-12-31')

  // 卡片不能再用 SymbolGlyph 渲染 app.media：它只认 sys.symbol，SVG 会画成空白
  for (const file of ['FootprintCard.ets', 'CalendarCard.ets', 'RoamingCard.ets']) {
    const text = fs.readFileSync(path.join(base, 'musiccard', file), 'utf8')
    assert.equal(/SymbolGlyph\(\$r\(["']app\.media/.test(text), false, `${file} 不能用 SymbolGlyph 渲染 app.media`)
  }

  // 卡片请求必须显式带 endTime，否则接口只会回上一个周期
  const widget = fs.readFileSync(path.join(base, 'services/DesktopWidgetContent.ets'), 'utf8')
  assert.ok(/listeningCurrentPeriodEnd\('month'/.test(widget), '月卡要传本月 endTime')
  assert.ok(/listeningCurrentPeriodEnd\('week'/.test(widget), '周卡要传本周 endTime')

  console.log('listening period ok')
}

run()
