import { SkinBackdrop } from '../components/SkinBackdrop'
import { ListenDataResponse, ListenDataValue, ListenReportData, ListenReportResponse } from '../models/api'
import { ApiClient } from '../services/ApiClient'
import { AuthStore } from '../stores/AuthStore'
import {
  buildListeningPeriod, ListeningDay, ListeningPeriod, listeningDayBackground, listeningDayColor,
  LISTEN_FULL_REPORT_HINT, listeningPeriodLabel
} from '../services/ListeningFootprint'
import { TC } from '../services/ThemeColors'

/**
 * 听歌足迹。
 *
 * 「本周 / 本月」的收听时长走 `/listen/data/realtime/report?type=week|month`：
 * 接口返回的就是当前这一期（startTime = 周日或 1 号，durationDetails = 逐日分钟数），
 * 不再需要自己推 endTime，也就不会出现「点开显示上周/上月」。
 *
 * 该接口只有「收听时长分布」，单曲 / 音乐人 / 曲风等完整维度要等服务端每周日下午
 * 3 点汇总，所以图表下面只放一句「完整数据收集中…」。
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
  /** 每次数据落到界面上自增：用来重建下面的整块内容，避免参数化 @Builder 复用到旧值。 */
  @State dataRevision: number = 0

  private activeChart(): ListeningPeriod | null { return this.currentPeriod === 'week' ? this.weekChart : this.monthChart }

  private activeMessage(): string { return this.currentPeriod === 'week' ? this.weekMessage : this.monthMessage }

  private periodLabel(): string { return listeningPeriodLabel(this.currentPeriod) }

  private switchPeriod(period: string): void {
    if (this.currentPeriod === period) { return }
    this.currentPeriod = period
    this.selectedDay = ''
  }

  /** 当前这一期的收听时长分布（周 / 月各自一份，互不影响）。 */
  private async fetchPeriod(period: string): Promise<ListenReportData | null> {
    const response = await ApiClient.get<ListenReportResponse>('/listen/data/realtime/report', [
      { key: 'type', value: period }
    ])
    if (response.code !== 200) { throw new Error(response.message || '听歌足迹加载失败') }
    return response.data || null
  }

  private applyReport(period: string, data: ListenReportData | null, reportMessage: string): void {
    const monthly = period === 'month'
    const chart = data ? buildListeningPeriod(data, monthly) : null
    if (period === 'week') {
      this.weekChart = chart
      this.weekMessage = reportMessage
    } else {
      this.monthChart = chart
      this.monthMessage = reportMessage
    }
    this.dataRevision++
  }

  private async loadPeriod(period: string): Promise<void> {
    try {
      const data = await this.fetchPeriod(period)
      this.applyReport(period, data, data ? '' : `${listeningPeriodLabel(period)}还没有收听记录`)
    } catch (error) {
      this.applyReport(period, null, error instanceof Error ? error.message : '听歌足迹加载失败')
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
    await Promise.all([this.loadTotal(), this.loadPeriod('week'), this.loadPeriod('month')])
    if (!this.total && !this.weekChart && !this.monthChart) {
      this.message = this.activeMessage() || '暂无听歌足迹'
    }
    this.loading = false
  }

  private async retryCurrent(): Promise<void> {
    this.loading = true
    await this.loadPeriod(this.currentPeriod)
    if (!this.total) { await this.loadTotal() }
    this.loading = false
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

  /** 副标题：完整报告的服务端产出时间。 */
  @Builder
  private UpdateHint() {
    Row({ space: 6 }) {
      SymbolGlyph($r('sys.symbol.clock')).fontSize(12).fontColor([TC.textTertiary()])
      Text(LISTEN_FULL_REPORT_HINT).fontSize(11).fontColor(TC.textTertiary())
    }.width('100%').justifyContent(FlexAlign.Center).padding({ top: 8, bottom: 4 })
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

  /** realtime 接口只有时长分布：单曲 / 音乐人 / 曲风要等完整报告汇总。 */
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
              // 用周期 + 数据版本做 key：换周期或新数据到达时整块重建，
              // 避免有参 @Builder 复用旧值导致「标题变了、下面还是上一份数据」。
              ForEach([`${this.currentPeriod}:${this.dataRevision}`], (token: string) => {
                Column({ space: 16 }) {
                  if (this.activeChart()) {
                    if (this.currentPeriod === 'week' && this.weekChart) {
                      this.DurationCard(this.weekChart, this.periodLabel())
                    } else if (this.currentPeriod === 'month' && this.monthChart) {
                      this.DurationCard(this.monthChart, this.periodLabel())
                    }
                    this.FullReportPending()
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
