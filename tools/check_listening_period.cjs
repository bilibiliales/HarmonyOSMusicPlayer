// node tools/check_listening_period.cjs <Harmony SDK typescript.js>
//
// 听歌足迹口径回归：
//  - 本周 / 本月必须走 /listen/data/realtime/report?type=week|month，
//    它是「当前这一期」，不需要也不应该自己推 endTime（推错就会显示上周 / 上月）；
//  - 周画柱状图、月画日历，逐日分钟数来自 durationDetails；
//  - 完整维度（单曲 / 音乐人 / 曲风）接口不提供，页面写「完整数据收集中…」，
//    副标题是服务端汇总时间「周日下午 3 点更新」；
//  - 桌面卡片同样只取本周 / 本月。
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
const { buildListeningPeriod, listeningDateKey, listeningPeriodLabel, LISTEN_FULL_REPORT_HINT } = footprint

/** 注释里会解释旧实现，断言只看代码本身。 */
function codeOf(text) {
  return text.split('\n').filter((line) => !/^\s*(\*|\/\/|\/\*)/.test(line)).join('\n')
}

function run() {
  // 2026-12-02 周三 21:00，本周 11.29(日) ~ 12.05(六)
  const wednesday = new Date(2026, 11, 2, 21, 0)

  assert.equal(LISTEN_FULL_REPORT_HINT, '周日下午 3 点更新', '副标题口径')
  assert.equal(listeningPeriodLabel('week'), '本周')
  assert.equal(listeningPeriodLabel('month'), '本月')

  // 接口样例（week）：startTime 就是本周日，durationDetails 只有已过去的四天
  const weekReport = {
    type: 'week',
    startTime: new Date(2026, 10, 29).getTime(),
    endTime: new Date(2026, 11, 2, 21, 1).getTime(),
    listenTimeDistributionBlock: {
      playDuration: 765,
      listenDays: 4,
      durationDetails: [
        { period: '2026-11-29', duration: 228, podcastDuration: 0, audiobookDuration: 0, reachLimit: false },
        { period: '2026-11-30', duration: 100, podcastDuration: 0, audiobookDuration: 0, reachLimit: false },
        { period: '2026-12-01', duration: 318, podcastDuration: 2, audiobookDuration: 0, reachLimit: false },
        { period: '2026-12-02', duration: 117, podcastDuration: 0, audiobookDuration: 0, reachLimit: false }
      ]
    }
  }
  const week = buildListeningPeriod(weekReport, false, wednesday)
  assert.equal(week.days.length, 7, '一周固定 7 根柱子')
  assert.equal(week.days[0].key, '2026-11-29', '第一根是周日')
  assert.equal(week.days[0].minutes, 228)
  assert.equal(week.days[3].minutes, 117, '今天的数据要落在今天')
  assert.equal(week.days[4].future, true, '未来日期不算已收听')
  assert.equal(week.days[4].minutes, 0)
  assert.equal(week.totalMinutes, 765, '总时长用接口的 playDuration')
  assert.equal(week.listenedDays, 4)
  assert.equal(week.title, '2026.11.29 — 12.5')

  // 接口样例（month）
  const monthReport = {
    type: 'month',
    startTime: new Date(2026, 11, 1).getTime(),
    endTime: new Date(2026, 11, 2, 21, 1).getTime(),
    listenTimeDistributionBlock: {
      playDuration: 433,
      listenDays: 2,
      durationDetails: [
        { period: '2026-12-01', duration: 318, podcastDuration: 2, audiobookDuration: 0, reachLimit: false },
        { period: '2026-12-02', duration: 113, podcastDuration: 0, audiobookDuration: 0, reachLimit: false }
      ]
    }
  }
  const month = buildListeningPeriod(monthReport, true, wednesday)
  assert.equal(month.days.length, 31)
  assert.equal(month.rows.length, 5, '2026 年 12 月 1 号是周二，5 行足够')
  assert.ok(month.rows.every((row) => row.length === 7), '每行固定 7 格')
  assert.equal(month.rows[0][0].day, 0, '1 号之前补空格子')
  assert.equal(month.rows[0][2].minutes, 318, '12.01 是周二，落在第 1 行第 3 格')
  assert.equal(month.rows[0][3].minutes, 113)
  assert.equal(month.totalMinutes, 433)
  assert.equal(month.listenedDays, 2)
  assert.equal(month.title, '2026年12月')
  assert.equal(month.rows[4][2].future, true, '月末还没到的日期标记 future')
  const lastCell = month.rows[4][4]
  assert.equal(lastCell.day, 31, '31 号不能被裁掉')

  // 空数据也要画出当前月份，不能造收听记录
  const empty = buildListeningPeriod({}, true, wednesday)
  assert.equal(empty.days.length, 31)
  assert.equal(empty.rows.length, 5)
  assert.equal(empty.days.every((day) => day.minutes === 0 && !day.reported), true)

  // 逐日分钟数按 key 对齐，日期串 / 时间戳都要能解析
  const timestampReport = {
    startTime: new Date(2026, 10, 29).getTime(),
    listenTimeDistributionBlock: { durationDetails: [{ period: new Date(2026, 11, 1).getTime(), duration: 42 }] }
  }
  const tsWeek = buildListeningPeriod(timestampReport, false, wednesday)
  assert.equal(tsWeek.days[2].minutes, 42, '时间戳形式的 period 也要能对上')
  assert.equal(listeningDateKey(new Date(2026, 11, 1)), '2026-12-01')

  // 页面：当前周期走 realtime 接口，不再自己推 endTime
  const page = codeOf(fs.readFileSync(path.join(base, 'pages/ListeningStats.ets'), 'utf8'))
  assert.ok(page.includes("'/listen/data/realtime/report'"), '要用 realtime 接口')
  assert.ok(page.includes("{ key: 'type', value: period }"), '必选参数 type')
  assert.equal(/endTime/.test(page), false, 'realtime 接口不需要 endTime')
  assert.equal(/\/listen\/data\/report'/.test(page), false, '不能再走旧的 period 接口')
  assert.equal(/stepPeriod|canGoOlder|canGoNewer/.test(page), false, '不再翻历史周期，点开就是本周/本月')
  assert.ok(page.includes('完整数据收集中'), '图表下面要写完整数据收集中')
  assert.ok(page.includes('LISTEN_FULL_REPORT_HINT'), '副标题用统一的更新时间常量')
  assert.ok(page.includes("this.WeekBars(chart)") && page.includes("this.MonthCalendar(chart)"), '周柱状图 / 月日历都要保留')
  assert.ok(page.includes('realtime'), '注释与实现一致')

  // 桌面卡片：同样只取本周 / 本月
  const widget = codeOf(fs.readFileSync(path.join(base, 'services/DesktopWidgetContent.ets'), 'utf8'))
  assert.ok(widget.includes("'/listen/data/realtime/report'"), '卡片也要用 realtime 接口')
  assert.ok(widget.includes("{ key: 'type', value: 'month' }") && widget.includes("{ key: 'type', value: 'week' }"), '月和周各取一份')
  assert.equal(/endTime/.test(widget), false, '卡片不需要 endTime')
  assert.equal(/listeningCurrentPeriodEnd|listen\/data\/report'/.test(widget), false, '旧的周期推算要删干净')

  // 卡片不能再用 SymbolGlyph 渲染 app.media：它只认 sys.symbol，SVG 会画成空白
  for (const file of ['FootprintCard.ets', 'CalendarCard.ets', 'RoamingCard.ets']) {
    const text = fs.readFileSync(path.join(base, 'musiccard', file), 'utf8')
    assert.equal(/SymbolGlyph\(\$r\(["']app\.media/.test(text), false, `${file} 不能用 SymbolGlyph 渲染 app.media`)
  }
  // 周卡 / 月卡仍然按逐日数据画
  const card = fs.readFileSync(path.join(base, 'musiccard/FootprintCard.ets'), 'utf8')
  assert.ok(card.includes('this.weekDays') && card.includes('this.monthRows'), '卡片按本周柱子 / 本月日历渲染')

  console.log('listening period ok')
}

run()
