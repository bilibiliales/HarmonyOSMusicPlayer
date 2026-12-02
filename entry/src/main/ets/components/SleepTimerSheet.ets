import { SleepTimerService } from '../services/SleepTimerService'
import { TC } from '../services/ThemeColors'

const SLEEP_GAP: number = 12

/**
 * 定时关闭面板。
 *
 * 组件化是为了「一处实现、两处使用」：侧边栏的定时关闭半模态和播放页
 * 「更多 → 定时关闭」弹出的半模态用的是同一个面板。
 *
 * 版式硬约束：六个时长必须严格 3 列 × 2 行（columnsTemplate + rowsTemplate
 * 都锁死），圆圈直径按可用宽度算，平板上封顶 96vp 并整体居中。
 */
@Component
export struct SleepTimerSheet {
  onClose: () => void = () => {}
  @State timerEnabled: boolean = false
  @State remainingMs: number = 0
  @State stopAfterSong: boolean = false
  @State selectedMinutes: number = 30
  @State customEditing: boolean = false
  @State customHour: number = 0
  @State customMinute: number = 45
  @State diameter: number = 88
  private ticker: number = -1
  private presets: number[] = [10, 20, 30, 45, 60, 90]

  aboutToAppear(): void {
    this.sync()
    this.ticker = setInterval(() => this.sync(), 1000)
  }

  aboutToDisappear(): void {
    if (this.ticker !== -1) { clearInterval(this.ticker); this.ticker = -1 }
  }

  private sync(): void {
    this.timerEnabled = SleepTimerService.enabled
    this.remainingMs = SleepTimerService.remainingMs
    this.stopAfterSong = SleepTimerService.stopAfterSong
    if (SleepTimerService.enabled) {
      const minutes = Math.round(SleepTimerService.totalMs / 60000)
      this.selectedMinutes = this.presets.includes(minutes) ? minutes : -1
    }
  }

  private statusText(): string {
    if (!this.timerEnabled) { return '选择时长后开始倒计时，仅在播放时递减' }
    if (this.stopAfterSong) { return '倒计时结束后将播完当前歌曲再暂停' }
    return '倒计时归零将立即暂停播放'
  }

  private customActive(): boolean {
    return this.timerEnabled && this.selectedMinutes < 0
  }

  private customLabel(): string {
    if (this.customActive()) {
      const minutes = Math.max(1, Math.round(SleepTimerService.totalMs / 60000))
      return `${Math.floor(minutes / 60)} 小时 ${minutes % 60} 分钟`
    }
    return `${this.customHour} 小时 ${this.customMinute} 分钟`
  }

  private selectMinutes(minutes: number): void {
    this.selectedMinutes = minutes
    SleepTimerService.start(minutes, SleepTimerService.stopAfterSong)
    this.sync()
  }

  private applyCustom(): void {
    const minutes = Math.max(1, this.customHour * 60 + this.customMinute)
    this.selectedMinutes = -1
    this.customEditing = false
    SleepTimerService.startMs(minutes * 60 * 1000, SleepTimerService.stopAfterSong)
    this.sync()
  }

  private toggleEnabled(on: boolean): void {
    if (on) {
      const minutes = this.selectedMinutes > 0 ? this.selectedMinutes : 30
      SleepTimerService.start(minutes, this.stopAfterSong)
      if (this.selectedMinutes <= 0) { this.selectedMinutes = 30 }
    } else {
      SleepTimerService.cancel()
    }
    this.sync()
  }

  private step(isHour: boolean, value: number): void {
    if (isHour) { this.customHour = value } else { this.customMinute = value }
  }

  private circleSize(width: number): void {
    // 网格宽度扣掉两个列间距，三等分就是圆圈直径。
    const usable = Math.max(180, width - SLEEP_GAP * 2)
    const next = Math.max(56, Math.min(96, Math.floor(usable / 3)))
    if (next !== this.diameter) { this.diameter = next }
  }

  @Builder
  private PresetCircle(minutes: number) {
    Column({ space: 1 }) {
      Text(`${minutes}`)
        .fontSize(Math.round(this.diameter * 0.24))
        .fontWeight(FontWeight.Bold)
        .fontColor(this.timerEnabled && this.selectedMinutes === minutes ? TC.textOnAccent() : TC.textPrimary())
      Text('分钟')
        .fontSize(9)
        .fontColor(this.timerEnabled && this.selectedMinutes === minutes ? TC.textOnAccent() : TC.textSecondary())
    }
    .width(this.diameter).height(this.diameter)
    .borderRadius(this.diameter / 2)
    .backgroundColor(this.timerEnabled && this.selectedMinutes === minutes ? TC.accent() : TC.surfaceInset())
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .onClick(() => this.selectMinutes(minutes))
  }

  @Builder
  private Stepper(label: string, value: number, minimum: number, maximum: number, isHour: boolean) {
    Row() {
      Text(label).fontSize(12).fontColor(TC.textSecondary()).layoutWeight(1)
      Row({ space: 12 }) {
        SymbolGlyph($r('sys.symbol.minus')).fontSize(15).fontColor([TC.textSecondary()])
          .width(28).height(28)
          .onClick(() => this.step(isHour, Math.max(minimum, value - 1)))
        Text(`${value}`).fontSize(15).fontColor(TC.textPrimary()).width(30).textAlign(TextAlign.Center)
        SymbolGlyph($r('sys.symbol.plus')).fontSize(15).fontColor([TC.textSecondary()])
          .width(28).height(28)
          .onClick(() => this.step(isHour, Math.min(maximum, value + 1)))
      }
    }.width('100%')
  }

  build() {
    Scroll() {
      Column() {
        Column({ space: 14 }) {
          Column({ space: 4 }) {
            Row({ space: 10 }) {
              Text('定时关闭').fontSize(17).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary()).layoutWeight(1)
              if (this.timerEnabled) {
                Text(SleepTimerService.format(this.remainingMs))
                  .fontSize(20).fontWeight(FontWeight.Bold).fontColor(TC.accent())
              }
              SymbolGlyph($r('sys.symbol.xmark')).fontSize(18).fontColor([TC.textQuaternary()])
                .width(28).height(28).onClick(this.onClose)
            }.width('100%')
            Text(this.statusText()).fontSize(11).fontColor(TC.textSecondary()).width('100%')
          }.width('100%')

          Grid() {
            ForEach(this.presets, (minutes: number) => {
              GridItem() { this.PresetCircle(minutes) }
            }, (minutes: number) => `${minutes}`)
          }
          .columnsTemplate('1fr 1fr 1fr')
          .rowsTemplate('1fr 1fr')
          .columnsGap(SLEEP_GAP)
          .rowsGap(SLEEP_GAP)
          .width('100%')
          .height(this.diameter * 2 + SLEEP_GAP)
          .onAreaChange((_oldArea: Area, area: Area) => this.circleSize(Number(area.width)))

          Column({ space: 10 }) {
            Row({ space: 10 }) {
              SymbolGlyph($r('sys.symbol.clock')).fontSize(17).fontColor([TC.textBody()])
              Text('自定义时长').fontSize(14).fontColor(TC.textBody())
              Blank()
              Text(this.customLabel()).fontSize(12).fontColor(this.customActive() ? TC.accent() : TC.textSecondary())
              SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(14).fontColor([TC.textQuaternary()])
                .rotate({ angle: this.customEditing ? 90 : 0 })
                .animation({ duration: 150 })
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 11, bottom: 11 })
            .backgroundColor(TC.surfaceInset())
            .borderRadius(14)
            .onClick(() => this.customEditing = !this.customEditing)

            if (this.customEditing) {
              Column({ space: 10 }) {
                this.Stepper('小时', this.customHour, 0, 23, true)
                this.Stepper('分钟', this.customMinute, 1, 59, false)
                Button('使用此时长')
                  .width('100%').height(36).fontSize(13)
                  .backgroundColor(TC.accent()).fontColor(TC.textOnAccent()).borderRadius(10)
                  .onClick(() => this.applyCustom())
              }
              .width('100%').padding(12).backgroundColor(TC.surfaceInset()).borderRadius(14)
            }
          }.width('100%')

          Column({ space: 8 }) {
            Row({ space: 12 }) {
              Column({ space: 2 }) {
                Text('开启定时关闭').fontSize(13).fontColor(TC.textBody())
                Text('倒计时仅在播放时递减').fontSize(10).fontColor(TC.textQuaternary())
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Toggle({ type: ToggleType.Switch, isOn: this.timerEnabled })
                .selectedColor(TC.accent())
                .onChange((on: boolean) => this.toggleEnabled(on))
            }
            .width('100%').padding({ left: 14, right: 14, top: 9, bottom: 9 })
            .backgroundColor(TC.surfaceInset()).borderRadius(14)

            Row({ space: 12 }) {
              Column({ space: 2 }) {
                Text('播完整首歌后停止').fontSize(13).fontColor(TC.textBody())
                Text('等待当前歌曲自然结束后暂停').fontSize(10).fontColor(TC.textQuaternary())
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Toggle({ type: ToggleType.Switch, isOn: this.stopAfterSong })
                .selectedColor(TC.accent())
                .onChange((on: boolean) => {
                  SleepTimerService.stopAfterSong = on
                  this.sync()
                })
            }
            .width('100%').padding({ left: 14, right: 14, top: 9, bottom: 9 })
            .backgroundColor(TC.surfaceInset()).borderRadius(14)
          }.width('100%')

          if (this.timerEnabled) {
            Button('取消定时关闭')
              .width('100%').height(42).fontSize(13)
              .backgroundColor(TC.accentContainer()).fontColor(TC.accentSoft()).borderRadius(14)
              .onClick(() => {
                SleepTimerService.cancel()
                this.sync()
              })
          }
        }
        .width('100%')
        .constraintSize({ maxWidth: 560 })
        .padding({ left: 20, right: 20, top: 14, bottom: 24 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}
