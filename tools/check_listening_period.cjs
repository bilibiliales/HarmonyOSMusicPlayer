// node tools/check_listening_period.cjs <Harmony SDK typescript.js>
//
// 听歌足迹口径回归：
//  - 默认视图（offset 0）走 /listen/data/realtime/report?type=week|month，
//    它就是「当前这一期」，不会像自己推 endTime 那样显示上周 / 上月；
//  - 翻到更早的周期走 /listen/data/report?type=&endTime=，endTime 从当前边界递减
//    （周 −7 天、月 −该月天数），历史周 / 历史月必须还能看；
//  - 周画柱状图、月画日历，逐日分钟数来自 durationDetails；
//  - 完整维度（单曲 / 音乐人 / 曲风）接口不提供，页面写「完整数据收集中…」，
//    副标题是服务端汇总时间「周日下午 3 点更新」；
//  - 桌面卡片只取本周 / 本月。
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
  buildListeningPeriod, listeningCurrentPeriodEnd, listeningDateKey, listeningPeriodEnd,
  listeningPeriodLabel, listeningPeriodOffsetLabel, listeningPeriodStart, listeningPeriodTitle,
  LISTEN_FULL_REPORT_HINT
} = footprint

/** 注释里会解释旧实现，断言只看代码本身。 */
function codeOf(text) {
  return text.split('\n').filter((line) => !/^\s*(\*|\/\/|\/\*)/.test(line)).join('\n')
}

function keyOf(ms) {
  return listeningDateKey(new Date(ms))
}

function run() {
  // 2026-12-02 是周三：本周 = 11.29(日) ~ 12.05(六)
  const wednesday = new Date(2026, 11, 2, 21, 0)

  assert.equal(LISTEN_FULL_REPORT_HINT, '周日下午 3 点更新', '副标题口径')
  assert.equal(listeningPeriodLabel('week'), '本周')

  // 当前边界：周 = 本周六 0 点，月 = 本月最后一天 0 点
  const weekEnd = listeningCurrentPeriodEnd('week', wednesday)
  assert.equal(keyOf(weekEnd), '2026-12-05', '周的结束边界是本周六')
  assert.equal(new Date(weekEnd).getHours(), 0, '边界取 0 点')
  assert.equal(keyOf(listeningCurrentPeriodEnd('month', wednesday)), '2026-12-31')
  assert.equal(keyOf(listeningPeriodEnd('week', 0, 0, wednesday)), '2026-12-05', '首屏就是本周')
  assert.equal(keyOf(listeningPeriodEnd('month', 0, 0, wednesday)), '2026-12-31', '首屏就是本月')

  // 有接口基准时用基准（服务端的周 / 月切分优先）
  const baseWeek = new Date(2026, 11, 5).getTime()
  assert.equal(listeningPeriodEnd('week', baseWeek, 0, wednesday), baseWeek)

  // 历史周期：周 −7 天，月 −该月天数（这一条就是「前几周 / 前几个月还能看」的保证）
  assert.equal(keyOf(listeningPeriodEnd('week', baseWeek, -1)), '2026-11-28')
  assert.equal(keyOf(listeningPeriodEnd('week', baseWeek, -2)), '2026-11-21')
  assert.equal(keyOf(listeningPeriodEnd('week', baseWeek, -8)), '2026-10-10')
  const baseMonth = new Date(2026, 11, 31).getTime()
  assert.equal(keyOf(listeningPeriodEnd('month', baseMonth, -1)), '2026-11-30')
  assert.equal(keyOf(listeningPeriodEnd('month', baseMonth, -2)), '2026-10-31')
  assert.equal(keyOf(listeningPeriodEnd('month', baseMonth, -11)), '2026-01-31')
  // 不会翻到未来
  assert.ok(listeningPeriodEnd('week', baseWeek, -1) < baseWeek, '历史周期必须早于基准')

  // 日期网格与导航标题
  assert.equal(listeningDateKey(listeningPeriodStart('week', baseWeek, 0, wednesday)), '2026-11-29')
  assert.equal(listeningDateKey(listeningPeriodStart('week', baseWeek, -1, wednesday)), '2026-11-22')
  assert.equal(listeningDateKey(listeningPeriodStart('month', baseMonth, -1, wednesday)), '2026-11-01')
  assert.equal(listeningPeriodTitle('week', baseWeek, 0, wednesday), '2026.11.29 — 12.5')
  assert.equal(listeningPeriodTitle('week', baseWeek, -1, wednesday), '2026.11.22 — 11.28')
  assert.equal(listeningPeriodTitle('month', baseMonth, -1, wednesday), '2026年11月')

  // 导航条文案
  assert.equal(listeningPeriodOffsetLabel('week', 0), '本周')
  assert.equal(listeningPeriodOffsetLabel('week', -1), '上周')
  assert.equal(listeningPeriodOffsetLabel('week', -3), '3 周前')
  assert.equal(listeningPeriodOffsetLabel('month', 0), '本月')
  assert.equal(listeningPeriodOffsetLabel('month', -1), '上月')
  assert.equal(listeningPeriodOffsetLabel('month', -5), '5 个月前')

  // 跨年：1 月的月卡不会把上一年算错
  const january = new Date(2027, 0, 15)
  assert.equal(keyOf(listeningCurrentPeriodEnd('month', january)), '2027-01-31')
  assert.equal(keyOf(listeningPeriodEnd('month', new Date(2027, 0, 31).getTime(), -1)), '2026-12-31')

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
  assert.equal(month.rows[4][4].day, 31, '31 号不能被裁掉')

  // 历史周（/listen/data/report 常见的是日期串 + listenTimeBlock）也要能画
  const historyWeek = {
    startTime: '2026-11-22', endTime: '2026-11-28',
    listenTimeBlock: { playDuration: 240 },
    listenTimeDistributionBlock: {
      durationDetails: [{ period: '2026-11-23', duration: 240 }]
    }
  }
  const pastWeek = buildListeningPeriod(historyWeek, false, wednesday,
    listeningPeriodStart('week', baseWeek, -1, wednesday) ?? undefined)
  assert.equal(pastWeek.days.length, 7)
  assert.equal(pastWeek.title, '2026.11.22 — 11.28', '历史周标题按 endTime 推出来的周期算')
  assert.equal(pastWeek.days[1].minutes, 240, '11.23 是周一，落在第 2 根柱子')
  assert.equal(pastWeek.totalMinutes, 240)
  assert.equal(pastWeek.days.every((day) => !day.future), true, '历史周不该有 future')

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

  // 页面：默认本期走 realtime，历史周期走 /listen/data/report?endTime=
  const page = codeOf(fs.readFileSync(path.join(base, 'pages/ListeningStats.ets'), 'utf8'))
  assert.ok(page.includes("'/listen/data/realtime/report'"), '默认本期要用 realtime 接口')
  assert.ok(page.includes("{ key: 'type', value: period }"), 'realtime 必选参数 type')
  assert.ok(page.includes("'/listen/data/report'"), '历史周期要能退回旧接口')
  assert.ok(page.includes("{ key: 'endTime', value:"), '历史周期必须带 endTime')
  assert.ok(page.includes('stepPeriod(-1)') && page.includes('stepPeriod(1)'), '左右箭头要能翻周期')
  assert.ok(page.includes('canGoOlder') && page.includes('canGoNewer'), '首尾要禁用箭头')
  assert.ok(page.includes('this.weekOffset = next') && page.includes('this.monthOffset = next'),
    '周 / 月偏移各自独立')
  assert.ok(/@State weekOffset: number = 0/.test(page) && /@State monthOffset: number = 0/.test(page),
    '点开默认是本周 / 本月')
  assert.ok(page.includes('listeningPeriodOffsetLabel'), '卡片标题按偏移显示上周 / 上月')
  assert.ok(page.includes('完整数据收集中'), '图表下面要写完整数据收集中')
  assert.ok(page.includes('LISTEN_FULL_REPORT_HINT'), '副标题用统一的更新时间常量')
  assert.ok(page.includes('this.WeekBars(chart)') && page.includes('this.MonthCalendar(chart)'),
    '周柱状图 / 月日历都要保留')

  // 桌面卡片：只取本周 / 本月，不翻历史
  const widget = codeOf(fs.readFileSync(path.join(base, 'services/DesktopWidgetContent.ets'), 'utf8'))
  assert.ok(widget.includes("'/listen/data/realtime/report'"), '卡片也要用 realtime 接口')
  assert.ok(widget.includes("{ key: 'type', value: 'month' }") && widget.includes("{ key: 'type', value: 'week' }"),
    '月和周各取一份')
  assert.equal(/endTime/.test(widget), false, '卡片不需要 endTime')
  assert.equal(/listeningCurrentPeriodEnd|listen\/data\/report'/.test(widget), false, '卡片不翻历史周期')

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
