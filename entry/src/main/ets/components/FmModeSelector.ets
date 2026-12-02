import { FM_MODE_OPTIONS, FmModeOption, PrivateFmService } from '../services/PrivateFmService'
import { TC } from '../services/ThemeColors'
import { Responsive } from '../services/Responsive'

const BASIC_HEIGHT: number = 66
const SCENE_HEIGHT: number = 50
const MODE_GAP: number = 8

/**
 * 私人漫游模式选择。
 *
 * 版式是「能一屏看到多少就看多少」：
 *  - 全部模式走紧凑网格，不再一行占满一个宽卡片；
 *  - 场景模式只留文字（原来的图标是靠标题猜的，猜错的图标反而误导）；
 *  - 列数按可用宽度自适应，平板一次显示更多，手机上最少两列。
 */
@Component
export struct FmModeSelector {
  @Consume('topAvoidHeight') topAvoidHeight: number
  @StorageProp('privateFmMode') modeKey: string = ''
  @State options: FmModeOption[] = FM_MODE_OPTIONS
  @State loadingModes: boolean = false
  @State modeMessage: string = ''
  @State columns: number = 2
  onSelect: (option: FmModeOption) => void = () => {}
  onClose: () => void = () => {}

  aboutToAppear(): void { this.loadModes() }

  private async loadModes(): Promise<void> {
    this.loadingModes = true
    try { this.options = await PrivateFmService.getModes() }
    catch (error) { this.modeMessage = error instanceof Error ? error.message : '更多场景暂时无法加载' }
    finally { this.loadingModes = false }
  }

  private basicOptions(): FmModeOption[] {
    return this.options.filter((option: FmModeOption) => option.mode !== 'SCENE_RCMD')
  }

  private sceneOptions(): FmModeOption[] {
    return this.options.filter((option: FmModeOption) => option.mode === 'SCENE_RCMD')
  }

  /** 一屏塞下更多：手机 2 列，平板 3~5 列（走全局断点，不写死设备）。 */
  private updateColumns(width: number): void {
    const next = Responsive.columns(width, 2, 3, 5)
    if (next !== this.columns) { this.columns = next }
  }

  private template(): string { return Responsive.waterFlowColumns(this.columns) }

  private gridHeight(count: number, itemHeight: number): number {
    const rows = Math.max(1, Math.ceil(count / this.columns))
    return rows * itemHeight + (rows - 1) * MODE_GAP
  }

  private selected(option: FmModeOption): boolean {
    const current = PrivateFmService.current()
    return option.mode === current.mode && option.submode === current.submode
  }

  @Builder
  private ModeCard(option: FmModeOption) {
    Column({ space: 3 }) {
      Row() {
        Text(option.title).fontSize(15).fontWeight(FontWeight.Medium).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor(this.selected(option) ? TC.accent() : TC.textPrimary())
          .layoutWeight(1)
        if (this.selected(option)) {
          SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(13).fontColor([TC.accent()])
        }
      }.width('100%')
      Text(option.desc).fontSize(10).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        .fontColor(TC.textSecondary()).width('100%')
    }
    .width('100%').height(BASIC_HEIGHT).padding({ left: 13, right: 13 })
    .justifyContent(FlexAlign.Center).alignItems(HorizontalAlign.Start)
    .borderRadius(14)
    .backgroundColor(this.selected(option) ? TC.accentContainer() : TC.surfaceRaised())
    .onClick(() => this.onSelect(option))
  }

  @Builder
  private SceneCard(option: FmModeOption) {
    Text(option.title).fontSize(13).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .fontColor(this.selected(option) ? TC.accent() : TC.textSecondary())
      .fontWeight(this.selected(option) ? FontWeight.Medium : FontWeight.Normal)
      .width('100%').height(SCENE_HEIGHT).textAlign(TextAlign.Center)
      .padding({ left: 8, right: 8 })
      .borderRadius(12)
      .backgroundColor(this.selected(option) ? TC.accentContainer() : TC.surfaceRaised())
      .onClick(() => this.onSelect(option))
  }

  build() {
    Column() {
      Row() {
        SymbolGlyph($r('sys.symbol.xmark')).fontSize(22).fontColor([TC.textPrimary()])
          .width(40).height(40).onClick(this.onClose)
        Column({ space: 1 }) {
          Text('私人漫游').fontSize(17).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary())
          Text('当前 · ' + PrivateFmService.current().title).fontSize(11).fontColor(TC.textSecondary())
        }.layoutWeight(1).alignItems(HorizontalAlign.Center)
        Blank().width(40)
      }.width('100%').height(56).padding({ left: 14, right: 14 }).margin({ top: this.topAvoidHeight })

      Scroll() {
        Column({ space: 10 }) {
          Text('漫游模式').fontSize(12).fontColor(TC.textSecondary()).width('100%')
          Grid() {
            ForEach(this.basicOptions(), (option: FmModeOption) => {
              GridItem() { this.ModeCard(option) }.width('100%').height(BASIC_HEIGHT)
            }, (option: FmModeOption) => option.mode + ':' + option.submode)
          }
          .columnsTemplate(this.template())
          .columnsGap(MODE_GAP)
          .rowsGap(MODE_GAP)
          .width('100%')
          .height(this.gridHeight(this.basicOptions().length, BASIC_HEIGHT))

          if (this.sceneOptions().length > 0) {
            Text('场景模式').fontSize(12).fontColor(TC.textSecondary()).width('100%').margin({ top: 4 })
            Grid() {
              ForEach(this.sceneOptions(), (option: FmModeOption) => {
                GridItem() { this.SceneCard(option) }.width('100%').height(SCENE_HEIGHT)
              }, (option: FmModeOption) => option.mode + ':' + option.submode)
            }
            .columnsTemplate(this.template())
            .columnsGap(MODE_GAP)
            .rowsGap(MODE_GAP)
            .width('100%')
            .height(this.gridHeight(this.sceneOptions().length, SCENE_HEIGHT))
          }

          if (this.loadingModes) {
            Row({ space: 8 }) {
              LoadingProgress().width(16).height(16).color(TC.accent())
              Text('正在加载更多场景…').fontSize(11).fontColor(TC.textSecondary())
            }.width('100%').justifyContent(FlexAlign.Center).margin({ top: 6 })
          }
          if (this.modeMessage) {
            Text(this.modeMessage).fontSize(11).fontColor(TC.textSecondary()).width('100%')
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 2, bottom: 32 })
        .onAreaChange((_oldArea: Area, area: Area) => this.updateColumns(Number(area.width)))
      }
      .width('100%').layoutWeight(1).scrollBar(BarState.Off)
    }
    .width('100%').height('100%').backgroundColor(TC.pageBackground())
  }
}
