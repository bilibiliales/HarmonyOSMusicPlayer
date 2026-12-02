import { ListeningDay } from '../services/ListeningFootprint'

const WEEK_LABELS: string[] = ['日', '一', '二', '三', '四', '五', '六']

let footprintStorage = new LocalStorage()

@Entry(footprintStorage)
@Component
struct FootprintCard {
  @LocalStorageProp('cardName') cardName: string = 'listening_month'
  @LocalStorageProp('monthTitle') monthTitle: string = ''
  @LocalStorageProp('monthMinutes') monthMinutes: number = 0
  @LocalStorageProp('monthListenedDays') monthListenedDays: number = 0
  @LocalStorageProp('monthDays') monthDays: number = 0
  @LocalStorageProp('monthRows') monthRows: ListeningDay[][] = []
  @LocalStorageProp('monthAvailable') monthAvailable: boolean = false
  @LocalStorageProp('weekTitle') weekTitle: string = '本周'
  @LocalStorageProp('weekMinutes') weekMinutes: number = 0
  @LocalStorageProp('weekListenedDays') weekListenedDays: number = 0
  @LocalStorageProp('weekDays') weekDays: ListeningDay[] = []
  @LocalStorageProp('weekAvailable') weekAvailable: boolean = false
  @LocalStorageProp('totalMinutes') totalMinutes: number = 0
  @LocalStorageProp('totalSongs') totalSongs: number = 0
  @LocalStorageProp('totalDays') totalDays: number = 0
  @LocalStorageProp('totalAvailable') totalAvailable: boolean = false
  @LocalStorageProp('message') message: string = '打开应用获取听歌足迹'

  private open(): void {
    const action = this.cardName === 'listening_week' ? 'listening_stats_week' :
      this.cardName === 'listening_total' ? 'listening_stats_total' : 'listening_stats'
    postCardAction(this, { action: 'router', abilityName: 'EntryAbility', params: { shortcutAction: action } })
  }

  private durationValue(minutes: number): string { return Math.floor(minutes >= 60 ? minutes / 60 : minutes).toString() }
  private durationUnit(minutes: number): string { return minutes >= 60 ? '小时' : '分钟' }
  private today(day: ListeningDay): boolean {
    const now = new Date()
    return day.key === `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}-${String(now.getDate()).padStart(2, '0')}`
  }
  private maximum(): number { return Math.max(60, ...this.weekDays.map((day: ListeningDay) => day.minutes)) }

  @Builder
  private Brand() {
    Stack() {
      Circle().width(18).height(18).fill('#ef233c')
      // 卡片里的 SymbolGlyph 只认系统符号资源，传 app.media 的 SVG 会画成空白（只剩红圆点），
      // 这里用 Image + fillColor 把图标染成白色。
      Image($r('app.media.ic_recommend')).width(11).height(11).objectFit(ImageFit.Contain).fillColor('#ffffff')
    }.width(18).height(18)
  }

  @Builder
  private Duration(minutes: number, available: boolean, valueSize: number, flexible: boolean) {
    Row({ space: 3 }) {
      Text(available ? this.durationValue(minutes) : '—').fontSize(valueSize).fontWeight(FontWeight.Bold)
        .fontColor('#252c3c').maxLines(1)
      if (available) {
        Text(this.durationUnit(minutes)).fontSize(Math.round(valueSize * 0.44)).fontWeight(FontWeight.Bold)
          .fontColor('#252c3c').margin({ top: Math.round(valueSize * 0.3) })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    // 月卡把数字行做成弹性高度：卡片再矮也只压缩上下留白，
    // 不会把 42/32 号数字挤成一条黑杠。
    .layoutWeight(flexible ? 1 : 0)
  }

  @Builder
  private MonthGrid() {
    // 卡片只有一百来 vp 高，六行日历必须按剩余高度均分，不能写死行高——
    // 写死就会出现最后一行被裁掉、整块日历比左边的数字还高。
    Column({ space: 2 }) {
      Text(this.monthTitle).fontSize(9).fontWeight(FontWeight.Bold).fontColor('#777d89').maxLines(1)
      Row() {
        ForEach(WEEK_LABELS, (label: string) => {
          Text(label).fontSize(8).fontColor('#777d89').textAlign(TextAlign.Center).layoutWeight(1)
        })
      }.width('100%').height(10)
      ForEach(this.monthRows, (week: ListeningDay[]) => {
        Row() {
          ForEach(week, (day: ListeningDay) => {
            Stack() {
              if (day.day > 0) {
                if (day.minutes > 0 || this.today(day)) {
                  Circle().height('86%').aspectRatio(1).fill('#ff4058')
                }
                Text(this.today(day) ? '今' : day.day.toString()).fontSize(8)
                  .fontWeight(day.minutes > 0 || this.today(day) ? FontWeight.Bold : FontWeight.Regular)
                  .fontColor(day.minutes > 0 || this.today(day) ? '#ffffff' : '#cfd1d8')
              }
            }.layoutWeight(1).height('100%')
          }, (day: ListeningDay) => day.key)
        }.width('100%').layoutWeight(1)
      }, (week: ListeningDay[]) => week.map((day: ListeningDay) => day.key).join(','))
    }.width('100%').height('100%').justifyContent(FlexAlign.Center)
  }

  @Builder
  private Month() {
    Row({ space: 8 }) {
      Column({ space: 3 }) {
        this.Brand()
        Text('本月收听时长').fontSize(11).fontWeight(FontWeight.Bold).fontColor('#c0c3cb').width('100%').margin({ top: 2 })
        this.Duration(this.monthMinutes, this.monthAvailable, 30, true)
        Text(this.monthAvailable ? `本月已听${this.monthListenedDays}/${this.monthDays}天` : (this.message || '本月暂无收听'))
          .fontSize(9).fontColor('#252c3c').width('100%').maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.Center)
      Column() { this.MonthGrid() }.layoutWeight(1.15).height('100%').justifyContent(FlexAlign.Center)
    }.width('100%').height('100%')
  }

  @Builder
  private Week() {
    Row({ space: 12 }) {
      Column({ space: 5 }) {
        this.Brand()
        Text('本周收听时长').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#c0c3cb').width('100%').margin({ top: 8 })
        this.Duration(this.weekMinutes, this.weekAvailable, 42, false)
        Text(this.weekAvailable ? `本周已听${this.weekListenedDays}/7天` : (this.message || '本周暂无收听')).fontSize(10)
          .fontColor('#252c3c').width('100%').maxLines(2)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.Center)
      Column({ space: 7 }) {
        Text(this.weekTitle).fontSize(9).fontColor('#777d89').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 5 }) {
          ForEach(this.weekDays, (day: ListeningDay) => {
            Column({ space: 5 }) {
              Column() {
                Blank()
                Column().width('80%').height(Math.max(2, day.minutes / this.maximum() * 82))
                  .backgroundColor(day.minutes > 0 ? '#ff4058' : '#ececf0').borderRadius(7)
              }.height(82).width('100%')
              Text(day.weekday).fontSize(9).fontColor('#777d89')
            }.layoutWeight(1)
          }, (day: ListeningDay) => day.key)
        }.width('100%').alignItems(VerticalAlign.Bottom)
      }.layoutWeight(1.1).justifyContent(FlexAlign.Center)
    }.width('100%').height('100%')
  }

  @Builder
  private Total() {
    Column({ space: 5 }) {
      Row({ space: 7 }) {
        this.Brand()
        Text('听歌足迹').fontSize(12).fontWeight(FontWeight.Bold).fontColor('#777d89')
      }.width('100%')
      Blank()
      Text('累计收听时长').fontSize(13).fontWeight(FontWeight.Bold).fontColor('#c0c3cb').width('100%')
      this.Duration(this.totalMinutes, this.totalAvailable, 36, false)
      Text(this.totalAvailable ? `听过 ${this.totalSongs} 首歌` : (this.message || '暂无收听记录')).fontSize(10).fontColor('#252c3c').maxLines(2).width('100%')
      if (this.totalDays > 0) { Text(`音乐陪伴 ${this.totalDays} 天`).fontSize(9).fontColor('#777d89').width('100%') }
      Blank()
    }.width('100%').height('100%').alignItems(HorizontalAlign.Start)
  }

  build() {
    Column() {
      if (this.cardName === 'listening_week') { this.Week() }
      else if (this.cardName === 'listening_total') { this.Total() }
      else { this.Month() }
    }.width('100%').height('100%').padding(15).backgroundColor('#ffffff').clip(true).onClick(() => this.open())
  }
}
