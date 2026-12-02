import { FM_MODE_OPTIONS, FmModeOption, PrivateFmService } from '../services/PrivateFmService'
import { TC } from '../services/ThemeColors'

@Component
export struct FmModeSelector {
  @Consume('topAvoidHeight') topAvoidHeight: number
  @StorageProp('privateFmMode') modeKey: string = ''
  @State options: FmModeOption[] = FM_MODE_OPTIONS
  @State loadingModes: boolean = false
  @State modeMessage: string = ''
  onSelect: (option: FmModeOption) => void = () => {}
  onClose: () => void = () => {}

  aboutToAppear(): void { this.loadModes() }

  private async loadModes(): Promise<void> {
    this.loadingModes = true
    try { this.options = await PrivateFmService.getModes() }
    catch (error) { this.modeMessage = error instanceof Error ? error.message : '更多场景暂时无法加载' }
    finally { this.loadingModes = false }
  }

  private sceneIcon(option: FmModeOption): Resource {
    const title = option.title
    if (title.includes('眠') || title.includes('夜')) { return $r('sys.symbol.moon') }
    if (title.includes('雨')) { return $r('sys.symbol.cloud') }
    if (title.includes('情') || title.includes('伤') || title.includes('治愈')) { return $r('sys.symbol.heart') }
    if (title.includes('说唱')) { return $r('sys.symbol.mic_fill') }
    if (title.includes('专注')) { return $r('sys.symbol.bookmark_fill') }
    if (title.includes('电音') || title.includes('运动')) { return $r('sys.symbol.waveform') }
    return $r('sys.symbol.music')
  }

  private selected(option: FmModeOption): boolean {
    const current = PrivateFmService.current()
    return option.mode === current.mode && option.submode === current.submode
  }

  build() {
    Column({ space: 18 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.xmark')).fontSize(24).fontColor([TC.textPrimary()]).onClick(this.onClose)
        Text('私人漫游 · ' + PrivateFmService.current().title).fontSize(18).fontColor(TC.textPrimary())
          .layoutWeight(1).textAlign(TextAlign.Center)
        Blank().width(24)
      }.width('100%').height(56).padding({ left: 22, right: 22 }).margin({ top: this.topAvoidHeight })
      Scroll() {
        Column({ space: 14 }) {
          ForEach(this.options.filter((option: FmModeOption) => option.mode !== 'SCENE_RCMD'), (option: FmModeOption) => {
            Column({ space: 7 }) {
              Text(option.title).fontSize(23).fontWeight(FontWeight.Medium).fontColor(TC.textPrimary())
              Text(option.desc).fontSize(14).fontColor(TC.textSecondary())
            }.width('100%').padding(22).borderRadius(20)
              .backgroundColor(this.selected(option) ? TC.accentContainer() : TC.surfaceRaised())
              .onClick(() => this.onSelect(option))
          }, (option: FmModeOption) => option.mode + ':' + option.submode)
          if (this.loadingModes) { LoadingProgress().width(25).height(25).color(TC.accent()) }
          if (this.modeMessage) { Text(this.modeMessage).fontSize(12).fontColor(TC.textSecondary()) }
          Text('场景模式').width('100%').fontSize(17).fontColor(TC.textSecondary()).margin({ top: 14, bottom: 4 })
          Grid() {
            ForEach(this.options.filter((option: FmModeOption) => option.mode === 'SCENE_RCMD'), (option: FmModeOption) => {
              GridItem() {
                Column({ space: 10 }) {
                  SymbolGlyph(this.sceneIcon(option)).fontSize(30)
                    .fontColor([this.selected(option) ? TC.accent() : TC.textSecondary()])
                  Text(option.title).fontSize(14).fontColor(this.selected(option) ? TC.accent() : TC.textSecondary())
                }.width('100%').height(96).justifyContent(FlexAlign.Center).borderRadius(14)
                  .backgroundColor(this.selected(option) ? TC.accentContainer() : TC.surfaceRaised())
                  .onClick(() => this.onSelect(option))
              }
            }, (option: FmModeOption) => option.submode)
          }.columnsTemplate('1fr 1fr 1fr 1fr').columnsGap(8).rowsGap(8)
            .height(Math.ceil(this.options.filter((option: FmModeOption) => option.mode === 'SCENE_RCMD').length / 4) * 104)
        }.width('100%').padding({ left: 18, right: 18, bottom: 32 })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
    }.width('100%').height('100%').backgroundColor(TC.pageBackground())
  }
}
