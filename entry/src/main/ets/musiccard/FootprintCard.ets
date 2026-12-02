import { ListeningDay } from '../services/ListeningFootprint'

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
      Circle().width(22).height(22).fill('#ef233c')
      SymbolGlyph($r("app.media.ic_recommend")).fontSize(14).fontColor(['#ffffff'])
    }.width(22).height(22)
  }

  @Builder
  private Duration(minutes: number, available: boolean) {
    Row({ space: 4 }) {
      Text(available ? this.durationValue(minutes) : '—').fontSize(42).fontWeight(FontWeight.Bold).fontColor('#252c3c')
      if (available) { Text(this.durationUnit(minutes)).fontSize(19).fontWeight(FontWeight.Bold).fontColor('#252c3c').margin({ top: 12 }) }
    }.width('100%').alignItems(VerticalAlign.Center)
  }

  @Builder
  private MonthGrid() {
    Column({ space: 3 }) {
      Text(this.monthTitle).fontSize(11).fontWeight(FontWeight.Bold).fontColor('#777d89').margin({ bottom: 3 })
      Row() {
        ForEach(['日', '一', '二', '三', '四', '五', '六'], (label: string) => {
          Text(label).fontSize(9).fontColor('#777d89').textAlign(TextAlign.Center).layoutWeight(1)
        })
      }.width('100%').height(16)
      ForEach(this.monthRows, (week: ListeningDay[]) => {
        Row() {
          ForEach(week, (day: ListeningDay) => {
            Stack() {
              if (day.day > 0) {
                if (day.minutes > 0 || this.today(day)) {
                  Circle().width(19).height(19).fill('#ff4058')
                }
                Text(this.today(day) ? '今' : day.day.toString()).fontSize(9)
                  .fontWeight(day.minutes > 0 || this.today(day) ? FontWeight.Bold : FontWeight.Regular)
                  .fontColor(day.minutes > 0 || this.today(day) ? '#ffffff' : '#cfd1d8')
              }
            }.layoutWeight(1).height(19)
          }, (day: ListeningDay) => day.key)
        }.width('100%')
      }, (week: ListeningDay[]) => week.map((day: ListeningDay) => day.key).join(','))
    }.width('100%').justifyContent(FlexAlign.Center)
  }

  @Builder
  private Month() {
    Row({ space: 10 }) {
      Column({ space: 5 }) {
        this.Brand()
        Text('本月收听时长').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#c0c3cb').width('100%').margin({ top: 8 })
        this.Duration(this.monthMinutes, this.monthAvailable)
        Text(this.monthAvailable ? `本月已听${this.monthListenedDays}/${this.monthDays}天` : this.message)
          .fontSize(10).fontColor('#252c3c').width('100%').maxLines(2)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start).justifyContent(FlexAlign.Center)
      Column() { this.MonthGrid() }.layoutWeight(1.1).height('100%').justifyContent(FlexAlign.Center)
    }.width('100%').height('100%')
  }

  @Builder
  private Week() {
    Row({ space: 12 }) {
      Column({ space: 5 }) {
        this.Brand()
        Text('本周收听时长').fontSize(15).fontWeight(FontWeight.Bold).fontColor('#c0c3cb').width('100%').margin({ top: 8 })
        this.Duration(this.weekMinutes, this.weekAvailable)
        Text(this.weekAvailable ? `本周已听${this.weekListenedDays}/7天` : this.message).fontSize(10)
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
      this.Duration(this.totalMinutes, this.totalAvailable)
      Text(this.totalAvailable ? `听过 ${this.totalSongs} 首歌` : this.message).fontSize(10).fontColor('#252c3c').maxLines(2).width('100%')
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
