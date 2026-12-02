import { SkinBackdrop } from '../components/SkinBackdrop'
import { ApiParam, ListenDataResponse, ListenDataValue, ListenReportData, ListenReportResponse } from '../models/api'
import { ApiClient } from '../services/ApiClient'
import { AuthStore } from '../stores/AuthStore'
import {
  buildListeningPeriod, ListeningDay, ListeningPeriod, listeningCurrentPeriodEnd, listeningDayBackground,
  listeningDayColor, listeningPeriodEnd, listeningPeriodLabel, listeningPeriodOffsetLabel,
  listeningPeriodStart, listeningPeriodTitle, listeningTimeValue, LISTEN_FULL_REPORT_HINT
} from '../services/ListeningFootprint'
import { TC } from '../services/ThemeColors'

/**
 * 听歌足迹。
 *
 * 「本周 / 本月」走 `/listen/data/realtime/report?type=week|month`：接口返回的就是当前这一期
 * （startTime = 周日或 1 号，durationDetails = 逐日分钟数），所以点开就是本周 / 本月，
 * 不会像自己推 endTime 那样翻到上周 / 上月。
 *
 * 翻到更早的周期时退回 `/listen/data/report?type=&endTime=`，endTime 由当前周期边界
 * 逐级递减得到（周 −7 天、月 −该月天数），与接口的周日~周六 / 自然月切分保持一致。
 *
 * 两个接口都只有「收听时长分布」，单曲 / 音乐人 / 曲风这些完整维度要等服务端
 * 每周日下午 3 点汇总，所以图表下面只放一句「完整数据收集中…」。
 */
@Component
export struct ListeningStatsPage {
  @StorageProp('skinVersion') skinVersionObs: number = 0
  @Consume('pageStack') pageStack: NavPathStack
  @Consume('topAvoidHeight') topAvoidHeight: number
  @Consume('authStore') authStore: AuthStore
  @State total: ListenDataValue | null = null
  @State loading: boolean = true
  @State message: string = ''
  @State currentPeriod: string = 'week'
  @State weekChart: ListeningPeriod | null = null
  @State monthChart: ListeningPeriod | null = null
  @State selectedDay: string = ''
  @State weekMessage: string = ''
  @State monthMessage: string = ''
  /** 0 = 本周/本月；负数 = 往前翻了几个周期。周、月各自独立。 */
  @State weekOffset: number = 0
  @State monthOffset: number = 0
  @State switching: boolean = false
  /** 本周 / 本月的周期结束边界（毫秒），作为翻页基准。 */
  @State weekBaseEnd: number = 0
  @State monthBaseEnd: number = 0
  /** 每次数据落到界面上自增：用来重建下面的整块内容，避免参数化 @Builder 复用到旧值。 */
  @State dataRevision: number = 0

  /** 已翻过的周期缓存，来回切换不再重复请求。 */
  private reportCache: Map<string, ListenReportData> = new Map<string, ListenReportData>()
  private emptyCache: Map<string, string> = new Map<string, string>()

  private cacheKey(period: string, offset: number): string { return `${period}:${offset}` }

  private offsetFor(period: string): number { return period === 'week' ? this.weekOffset : this.monthOffset }

  private activeOffset(): number { return this.offsetFor(this.currentPeriod) }

  /** 翻页基准：接口还没回来时先用本地算出的本周六 / 本月最后一天，翻页不用等首屏。 */
  private baseEndFor(period: string): number {
    const stored = period === 'week' ? this.weekBaseEnd : this.monthBaseEnd
    return stored > 0 ? stored : listeningCurrentPeriodEnd(period)
  }

  private endTimeFor(period: string, offset: number): number {
    return listeningPeriodEnd(period, this.baseEndFor(period), offset)
  }

  /** 该周期第一天（画日期网格用），与 endTime 同源。 */
  private periodStartFor(period: string, offset: number): Date | null {
    return listeningPeriodStart(period, this.baseEndFor(period), offset)
  }

  /** 首屏（realtime）成功后用它给的 startTime 校准基准，保证后续翻页与接口口径一致。 */
  private calibrateBase(period: string, data: ListenReportData): void {
    const start = listeningTimeValue(data.startTime)
    if (start <= 0) { return }
    const d = new Date(start)
    const end = period === 'week' ? start + 6 * 24 * 60 * 60 * 1000 :
      new Date(d.getFullYear(), d.getMonth() + 1, 0).getTime()
    if (end <= 0) { return }
    if (period === 'week') { this.weekBaseEnd = end } else { this.monthBaseEnd = end }
  }

  /**
   * 返回的数据是否就是请求的那个周期。
   * 服务端万一忽略 endTime 又回了默认周期，界面会出现「标题是上周、数据是本周」，
   * 所以按 startTime 校验一次（拿不到 startTime 时只能信任服务端）。
   */
  private matchesPeriod(period: string, offset: number, data: ListenReportData): boolean {
    const start = listeningTimeValue(data.startTime)
    if (start <= 0) { return true }
    const expected = this.periodStartFor(period, offset)
    if (!expected) { return true }
    const actual = new Date(start)
    if (period === 'month') {
      return actual.getFullYear() === expected.getFullYear() && actual.getMonth() === expected.getMonth()
    }
    // 周边界可能因时区 / 零点差一天，给 1.5 天容差
    return Math.abs(actual.getTime() - expected.getTime()) <= 36 * 60 * 60 * 1000
  }

  private activeChart(): ListeningPeriod | null { return this.currentPeriod === 'week' ? this.weekChart : this.monthChart }

  private activeMessage(): string { return this.currentPeriod === 'week' ? this.weekMessage : this.monthMessage }

  private activeChartTitle(): string {
    const chart = this.activeChart()
    return chart ? chart.title :
      listeningPeriodTitle(this.currentPeriod, this.baseEndFor(this.currentPeriod), this.activeOffset())
  }

  private periodLabel(): string { return listeningPeriodOffsetLabel(this.currentPeriod, this.activeOffset()) }

  /** 下一周期：最多回到最新的本周 / 本月，不能翻到未来。 */
  private canGoNewer(): boolean { return this.activeOffset() < 0 }

  /** 上一周期：限制最大回溯范围，并保证时间戳仍有效。 */
  private canGoOlder(): boolean {
    const next = this.activeOffset() - 1
    if (this.currentPeriod === 'week' ? next < -104 : next < -60) { return false }
    return this.endTimeFor(this.currentPeriod, next) > 0
  }

  private switchPeriod(period: string): void {
    if (this.currentPeriod === period) { return }
    this.currentPeriod = period
    this.selectedDay = ''
  }

  /** delta = -1 上一周期，+1 下一周期。 */
  private async stepPeriod(delta: number): Promise<void> {
    if (this.switching || this.loading) { return }
    if (delta < 0 && !this.canGoOlder()) { return }
    if (delta > 0 && !this.canGoNewer()) { return }
    const period = this.currentPeriod
    const next = this.offsetFor(period) + delta
    if (period === 'week') { this.weekOffset = next } else { this.monthOffset = next }
    this.selectedDay = ''
    this.switching = true
    await this.loadReport(period, next)
    this.switching = false
  }

  /** 当前这一期：realtime 接口直接返回本周 / 本月。 */
  private async fetchCurrent(period: string): Promise<ListenReportData | null> {
    const response = await ApiClient.get<ListenReportResponse>('/listen/data/realtime/report', [
      { key: 'type', value: period }
    ])
    if (response.code !== 200) { throw new Error(response.message || '听歌足迹加载失败') }
    return response.data || null
  }

  private async fetchReport(period: string, endTime: number, seconds: boolean): Promise<ListenReportResponse> {
    const params: ApiParam[] = [{ key: 'type', value: period }]
    if (endTime > 0) {
      // 先按毫秒传（与接口返回的 endTime 同单位），空数据时再退回秒
      params.push({ key: 'endTime', value: (seconds ? Math.floor(endTime / 1000) : endTime).toString() })
    }
    return await ApiClient.get<ListenReportResponse>('/listen/data/report', params)
  }

  /**
   * 历史周期：毫秒、秒各试一次，并且必须确实是这个周期。
   * 返回 null 表示这个 endTime 拿不到可信的数据。
   */
  private async fetchHistory(period: string, offset: number): Promise<ListenReportData | null> {
    const endTime = this.endTimeFor(period, offset)
    if (endTime <= 0) { return null }
    const attempts: boolean[] = [false, true]
    for (const seconds of attempts) {
      const response = await this.fetchReport(period, endTime, seconds)
      if (response.code === 200 && response.data && this.matchesPeriod(period, offset, response.data)) {
        return response.data
      }
    }
    return null
  }

  private applyReport(period: string, offset: number, data: ListenReportData | null, errorMessage: string): void {
    // 异步返回时用户可能已翻到别的周期，此时结果只留在缓存里，不覆盖当前展示
    if (this.offsetFor(period) !== offset) { return }
    const monthly = period === 'month'
    // 网格优先用接口返回的 startTime（那是这份数据的权威周期）；
    // 只有接口没给 startTime 时，才用与 endTime 同源的周期起点兜底，保证不会画错周期。
    const hasApiStart = data !== null && listeningTimeValue(data.startTime) > 0
    const start = !hasApiStart && offset !== 0 ? this.periodStartFor(period, offset) : null
    const chart = data ? buildListeningPeriod(data, monthly, new Date(), start ?? undefined) : null
    if (period === 'week') {
      this.weekChart = chart
      this.weekMessage = errorMessage
    } else {
      this.monthChart = chart
      this.monthMessage = errorMessage
    }
    this.dataRevision++
  }

  private async loadReport(period: string, offset: number): Promise<void> {
    const key = this.cacheKey(period, offset)
    if (this.reportCache.has(key)) {
      this.applyReport(period, offset, this.reportCache.get(key) ?? null, '')
      return
    }
    if (this.emptyCache.has(key)) {
      this.applyReport(period, offset, null, this.emptyCache.get(key) || '该周期暂无听歌足迹')
      return
    }
    let currentError = ''
    try {
      let data: ListenReportData | null = null
      if (offset === 0) {
        try {
          data = await this.fetchCurrent(period)
        } catch (error) {
          currentError = error instanceof Error ? error.message : '听歌足迹加载失败'
        }
        // realtime 挂了就退回旧接口，endTime 用本周六 / 本月最后一天，同样是当前这一期
        if (!data) { data = await this.fetchHistory(period, 0) }
      } else {
        data = await this.fetchHistory(period, offset)
      }
      if (!data) {
        throw new Error(currentError ||
          (offset === 0 ? `${listeningPeriodLabel(period)}还没有收听记录` : '该周期暂无听歌足迹'))
      }
      if (offset === 0) { this.calibrateBase(period, data) }
      this.reportCache.set(key, data)
      this.applyReport(period, offset, data, '')
    } catch (error) {
      const text = error instanceof Error ? error.message : '听歌报告加载失败'
      this.emptyCache.set(key, text)
      this.applyReport(period, offset, null, text)
    }
  }

  private async loadTotal(): Promise<void> {
    try {
      const response = await ApiClient.get<ListenDataResponse>('/listen/data/total')
      if (response.code === 200) { this.total = response.data || null }
    } catch (_error) {}
  }

  aboutToAppear(): void {
    this.loadData()
  }

  private async loadData(): Promise<void> {
    if (!this.authStore.loggedIn) {
      this.loading = false
      this.message = '登录后才能获取听歌足迹'
      return
    }
    this.loading = true
    this.message = ''
    this.weekMessage = ''
    this.monthMessage = ''
    await Promise.all([
      this.loadTotal(),
      this.loadReport('week', this.weekOffset),
      this.loadReport('month', this.monthOffset)
    ])
    if (!this.total && !this.weekChart && !this.monthChart) {
      this.message = this.activeMessage() || '暂无听歌足迹'
    }
    this.loading = false
  }

  private async retryCurrent(): Promise<void> {
    if (this.switching) { return }
    const period = this.currentPeriod
    const offset = this.activeOffset()
    const key = this.cacheKey(period, offset)
    this.reportCache.delete(key)
    this.emptyCache.delete(key)
    this.switching = true
    await this.loadReport(period, offset)
    this.switching = false
    if (!this.total) { await this.loadTotal() }
  }

  private totalDuration(): number {
    if (!this.total) { return 0 }
    return this.total.totalTime || this.total.totalDuration || this.total.duration || this.total.listenTime || 0
  }

  private formatDuration(raw: number): string {
    if (raw <= 0) { return '0 分钟' }
    const milliseconds = raw > 100000000 ? raw : raw * 1000
    const hours = Math.floor(milliseconds / 3600000)
    const minutes = Math.floor(milliseconds % 3600000 / 60000)
    if (hours > 0) { return `${hours} 小时 ${minutes} 分钟` }
    return `${minutes} 分钟`
  }

  /** 时长统一按「分钟」处理：接口的 playDuration / duration 都是分钟。 */
  private formatPlayDuration(value: number | undefined): string {
    if (!value || value <= 0) { return '0 分钟' }
    const minutes = Math.floor(value)
    if (minutes === 0) { return '不足 1 分钟' }
    if (minutes >= 60) {
      const h = Math.floor(minutes / 60)
      const m = minutes % 60
      return m > 0 ? `${h} 小时 ${m} 分钟` : `${h} 小时`
    }
    return `${minutes} 分钟`
  }

  @Builder
  private CardHeading(title: string) {
    Text(title).width('100%').fontSize(28).fontWeight(FontWeight.Bold).fontColor(TC.textQuaternary())
  }

  @Builder
  private DayBubble(day: ListeningDay) {
    Column({ space: 5 }) {
      Text(day.key.replace(/-/g, '.')).fontSize(12).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary())
      Text(day.future ? '尚未到来' : !day.reported ? '暂无数据' : `听歌 ${this.formatPlayDuration(day.minutes)}`)
        .fontSize(14).fontColor(TC.textBody())
    }.padding(12)
  }

  private peakDay(chart: ListeningPeriod): ListeningDay | undefined {
    return chart.days.filter((day: ListeningDay) => day.minutes > 0)
      .sort((a: ListeningDay, b: ListeningDay) => b.minutes - a.minutes)[0]
  }

  @Builder
  private PeriodTabs() {
    Row() {
      ForEach(['week', 'month'], (period: string) => {
        Column({ space: 7 }) {
          Text(period === 'week' ? '周报' : '月报').fontSize(15)
            .fontWeight(this.currentPeriod === period ? FontWeight.Bold : FontWeight.Regular)
            .fontColor(this.currentPeriod === period ? TC.textPrimary() : TC.textTertiary())
          Column().width(24).height(3).borderRadius(2)
            .backgroundColor(this.currentPeriod === period ? TC.accent() : 'transparent')
        }.layoutWeight(1).height(48).justifyContent(FlexAlign.Center)
          .onClick(() => this.switchPeriod(period))
      })
    }.width('100%')
  }

  private navigatorHint(): string {
    if (this.switching) { return '正在加载该周期…' }
    return `${listeningPeriodOffsetLabel(this.currentPeriod, this.activeOffset())} · 左右箭头切换周期`
  }

  /** 左箭头 = 上一周期，右箭头 = 下一周期；周 / 月各自独立，最多回到最新的一期。 */
  @Builder
  private PeriodNavigator() {
    Row({ space: 12 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(20).fontColor([TC.textPrimary()])
      }
      .width(38).height(38).borderRadius(19)
      .backgroundColor(TC.surfaceRaised())
      .justifyContent(FlexAlign.Center)
      .opacity(this.canGoOlder() && !this.switching ? 1 : 0.35)
      .onClick(() => this.stepPeriod(-1))

      Column({ space: 3 }) {
        Text(this.activeChartTitle()).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor(TC.textPrimary()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.navigatorHint())
          .fontSize(10).fontColor(TC.textTertiary()).maxLines(1)
      }.layoutWeight(1).alignItems(HorizontalAlign.Center)

      Row() {
        SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(20).fontColor([TC.textPrimary()])
      }
      .width(38).height(38).borderRadius(19)
      .backgroundColor(TC.surfaceRaised())
      .justifyContent(FlexAlign.Center)
      .opacity(this.canGoNewer() && !this.switching ? 1 : 0.35)
      .onClick(() => this.stepPeriod(1))
    }
    .width('100%').height(58).padding({ left: 16, right: 16 })
  }

  /** 副标题：完整报告的服务端产出时间。 */
  @Builder
  private UpdateHint() {
    Row({ space: 6 }) {
      SymbolGlyph($r('sys.symbol.clock')).fontSize(12).fontColor([TC.textTertiary()])
      Text(LISTEN_FULL_REPORT_HINT).fontSize(11).fontColor(TC.textTertiary())
    }.width('100%').justifyContent(FlexAlign.Center).padding({ top: 2, bottom: 4 })
  }

  @Builder
  private WeekBars(chart: ListeningPeriod) {
    Row({ space: 8 }) {
      Column() {
        Text(this.formatPlayDuration(chart.axisMinutes)).fontSize(9).fontColor(TC.textTertiary())
        Blank()
        Text(this.formatPlayDuration(chart.axisMinutes / 2)).fontSize(9).fontColor(TC.textTertiary())
        Blank()
        Text('0分钟').fontSize(9).fontColor(TC.textTertiary())
      }.width(38).height(190).margin({ bottom: 30 })
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          Divider().color(TC.surfaceRaised())
          Blank()
          Divider().color(TC.surfaceRaised())
          Blank()
          Divider().color(TC.surfaceRaised())
        }.width('100%').height(190).margin({ bottom: 30 })
        Row({ space: 6 }) {
          ForEach(chart.days, (day: ListeningDay) => {
            Column({ space: 10 }) {
              Column() {
                Blank()
                Column().width('100%').height(day.minutes > 0 ? Math.max(8, day.minutes / chart.axisMinutes * 190) : 2)
                  .backgroundColor(listeningDayBackground(day)).borderRadius(24)
                  .linearGradient({ angle: 180, colors: [
                    [day.minutes >= 60 ? '#ef233c' : listeningDayBackground(day), 0],
                    [day.minutes >= 60 ? '#ff6577' : listeningDayBackground(day), 1]
                  ] })
                  .bindPopup(this.selectedDay === day.key, {
                    builder: () => { this.DayBubble(day) }, placement: Placement.Top, popupColor: TC.sheetBackground(),
                    onStateChange: (event) => { if (!event.isVisible && this.selectedDay === day.key) { this.selectedDay = '' } }
                  })
              }.width('100%').height(190)
              Text(day.weekday).fontSize(12).fontColor(TC.textSecondary()).height(20)
            }.layoutWeight(1).onClick(() => this.selectedDay = this.selectedDay === day.key ? '' : day.key)
          }, (day: ListeningDay) => day.key)
        }.width('100%').alignItems(VerticalAlign.Bottom)
      }.layoutWeight(1).height(220)
    }.width('100%').alignItems(VerticalAlign.Bottom).margin({ top: 28 })
  }

  @Builder
  private MonthCalendar(chart: ListeningPeriod) {
    Column({ space: 12 }) {
      Row() {
        ForEach(['日', '一', '二', '三', '四', '五', '六'], (label: string) => {
          Text(label).layoutWeight(1).fontSize(12).fontColor(TC.textTertiary()).textAlign(TextAlign.Center)
        })
      }.width('100%')
      ForEach(chart.rows, (week: ListeningDay[]) => {
        Row() {
          ForEach(week, (day: ListeningDay) => {
            Stack() {
              if (day.day > 0) {
                Circle().width(32).height(32).fill(listeningDayBackground(day))
                  .stroke(day.minutes > 0 ? 'transparent' : TC.textTertiary()).strokeWidth(1).strokeDashArray([2, 2])
                Text(day.day.toString()).fontSize(14).fontWeight(FontWeight.Bold).fontColor(listeningDayColor(day))
              }
            }.layoutWeight(1).height(38)
              .onClick(() => { if (day.day > 0) { this.selectedDay = this.selectedDay === day.key ? '' : day.key } })
              .bindPopup(day.day > 0 && this.selectedDay === day.key, {
                builder: () => { this.DayBubble(day) }, placement: Placement.Top, popupColor: TC.sheetBackground(),
                onStateChange: (event) => { if (!event.isVisible && this.selectedDay === day.key) { this.selectedDay = '' } }
              })
          }, (day: ListeningDay) => day.key)
        }.width('100%').height(38)
      }, (week: ListeningDay[]) => week.map((day: ListeningDay) => day.key).join(','))
    }.width('100%').margin({ top: 14 })
  }

  @Builder
  private DurationCard(chart: ListeningPeriod, label: string) {
    Column({ space: 12 }) {
      this.CardHeading(`${label}收听时长`)
      Text() {
        if (chart.totalMinutes >= 60) {
          Span(Math.floor(chart.totalMinutes / 60).toString()).fontSize(44).fontWeight(FontWeight.Bold)
          Span('小时').fontSize(21).fontWeight(FontWeight.Medium)
        }
        Span(Math.floor(chart.totalMinutes % 60).toString()).fontSize(44).fontWeight(FontWeight.Bold)
        Span('分').fontSize(21).fontWeight(FontWeight.Medium)
      }.width('100%').fontColor(TC.textPrimary()).textAlign(TextAlign.End).margin({ top: 12 })
      Text(`已听 ${chart.listenedDays}/${chart.days.length} 天`).width('100%')
        .fontSize(13).fontColor(TC.textSecondary()).textAlign(TextAlign.End)
      if (this.currentPeriod === 'week') { this.WeekBars(chart) } else { this.MonthCalendar(chart) }
      Row({ space: 16 }) {
        Column({ space: 7 }) {
          Text('收听日均').fontSize(12).fontColor(TC.textSecondary())
          Text(this.formatPlayDuration(chart.listenedDays > 0 ? chart.totalMinutes / chart.listenedDays : 0))
            .fontSize(20).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary())
          Text('按有收听记录的天数计算').fontSize(10).fontColor(TC.textTertiary())
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Column({ space: 7 }) {
          Text('单日最长').fontSize(12).fontColor(TC.textSecondary())
          Text(this.formatPlayDuration(this.peakDay(chart)?.minutes))
            .fontSize(20).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary())
          Text(this.peakDay(chart)?.key.replace(/-/g, '.') || '暂无收听记录').fontSize(10).fontColor(TC.textTertiary())
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.width('100%').padding({ top: 14, bottom: 4 })
    }.width('100%').padding(20).backgroundColor(TC.surfaceCard()).borderRadius(22)
  }

  /** 当前周期只有时长分布：单曲 / 音乐人 / 曲风要等完整报告汇总。 */
  @Builder
  private FullReportPending() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        SymbolGlyph($r('sys.symbol.clock')).fontSize(18).fontColor([TC.textTertiary()])
        Text('完整数据收集中…').fontSize(15).fontWeight(FontWeight.Bold).fontColor(TC.textBody())
      }.width('100%')
      Text(`${LISTEN_FULL_REPORT_HINT}，届时展示单曲、音乐人、曲风等完整维度`)
        .fontSize(11).lineHeight(18).fontColor(TC.textTertiary()).width('100%')
    }.width('100%').padding(20).backgroundColor(TC.surfaceCard()).borderRadius(22).alignItems(HorizontalAlign.Start)
  }

  build() {
    NavDestination() {
      SkinBackdrop()
      Column() {
        Column().width('100%').height(this.topAvoidHeight)
        Row() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(24).fontColor([TC.textPrimary()]).onClick(() => this.pageStack.pop())
          Column({ space: 3 }) {
            Text('听歌足迹').fontSize(18).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary())
            Text(`总时长 ${this.formatDuration(this.totalDuration())}`).fontSize(11).fontColor(TC.textSecondary())
          }.layoutWeight(1)
          Column().width(24)
        }
        .height(56).width('100%').padding({ left: 16, right: 16 })

        this.PeriodTabs()
        this.PeriodNavigator()
        this.UpdateHint()

        if (this.loading) {
          LoadingProgress().layoutWeight(1).width(46).color(TC.accent())
        } else if (!this.total && !this.weekChart && !this.monthChart) {
          Column({ space: 14 }) {
            SymbolGlyph($r('sys.symbol.clock')).fontSize(44).fontColor([TC.textQuaternary()])
            Text(this.message).fontSize(13).fontColor(TC.textTertiary()).textAlign(TextAlign.Center)
            if (!this.authStore.loggedIn) {
              Button('去登录').fontColor(TC.textOnAccent()).backgroundColor(TC.accent())
                .onClick(() => this.pageStack.pushPathByName('LoginPage', null))
            } else {
              Button('重新加载').fontColor(TC.textOnAccent()).backgroundColor(TC.accent())
                .onClick(() => this.retryCurrent())
            }
          }
          .layoutWeight(1).justifyContent(FlexAlign.Center).padding(24)
        } else {
          Scroll() {
            // Scroll 只允许一个子组件，ForEach 包一层 Column 再放进去
            Column() {
              // 用周期 + 偏移 + 数据版本做 key：换周期或新数据到达时整块重建，
              // 避免有参 @Builder 复用旧值导致「标题变了、下面还是上一份数据」。
              ForEach([`${this.currentPeriod}:${this.activeOffset()}:${this.dataRevision}`], (token: string) => {
                Column({ space: 16 }) {
                  if (this.activeChart()) {
                    if (this.currentPeriod === 'week' && this.weekChart) {
                      this.DurationCard(this.weekChart, this.periodLabel())
                    } else if (this.currentPeriod === 'month' && this.monthChart) {
                      this.DurationCard(this.monthChart, this.periodLabel())
                    }
                    // 历史周期来自 /listen/data/report，这一版只展示时长分布，不再铺完整维度
                    if (this.activeOffset() === 0) { this.FullReportPending() }
                  } else {
                    Text(this.activeMessage() || '暂无该周期的听歌数据').width('100%').fontSize(13)
                      .fontColor(TC.textSecondary()).textAlign(TextAlign.Center).padding(24)
                    Button('重新加载').fontColor(TC.textOnAccent()).backgroundColor(TC.accent())
                      .onClick(() => this.retryCurrent())
                  }
                }
                .width('100%')
                .padding({ left: 16, right: 16, top: 12, bottom: 32 })
              }, (token: string) => token)
            }
            .width('100%')
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
        }
      }
      .width('100%').height('100%').backgroundColor(TC.pageBackground())
    }
    .hideTitleBar(true)
    .onReady((context: NavDestinationContext) => {
      const parameter = context.pathInfo.param as Record<string, string> | undefined
      if (parameter?.['period'] === 'month' || parameter?.['period'] === 'week') { this.currentPeriod = parameter['period'] }
    })
  }
}
