import { PLAYER_ACTION_OPTIONS, PlayerActions, PlayerActionOption, playerActionIcon } from '../services/PlayerActions'
import { TC } from '../services/ThemeColors'

/**
 * 播放页底部功能自定义。
 *
 * 列表里的每一项都带图标（有图标就不该只摆文字），
 * 下面的排列预览以图标为主、图标下方再给一行小字，
 * 长按拖动仍然按「先拖后落」的旧逻辑换位。
 */
@Component
export struct PlayerActionCustomizer {
  @Consume('topAvoidHeight') topAvoidHeight: number
  initial: string[] = []
  @State selected: string[] = []
  private dragging: number = -1
  onSave: (value: string[]) => void = () => {}
  onClose: () => void = () => {}

  aboutToAppear(): void { this.selected = this.initial.slice() }
  private title(id: string): string { return PLAYER_ACTION_OPTIONS.find((option: PlayerActionOption) => option.id === id)?.title || id }
  private move(index: number): void {
    if (this.dragging < 0 || index === this.dragging) { return }
    const values = this.selected.slice()
    const id = values.splice(this.dragging, 1)[0]
    values.splice(index, 0, id)
    this.selected = values; this.dragging = -1
  }
  private toggle(id: string): void {
    this.selected = this.selected.includes(id)
      ? this.selected.filter((item: string) => item !== id)
      : this.selected.concat([id])
  }

  @Builder
  private OptionRow(option: PlayerActionOption) {
    Row({ space: 13 }) {
      SymbolGlyph(playerActionIcon(option.id)).fontSize(20)
        .fontColor([this.selected.includes(option.id) ? TC.accent() : TC.textSecondary()])
      Text(option.title).fontSize(15).fontColor(TC.textPrimary()).layoutWeight(1)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.selected.includes(option.id) ? '已添加 −' : '添加 ＋').fontSize(13)
        .fontColor(this.selected.includes(option.id) ? TC.textTertiary() : TC.accent())
    }
    .width('100%').height(50).padding({ left: 18, right: 18 })
    .onClick(() => this.toggle(option.id))
  }

  @Builder
  private PreviewItem(id: string, index: number) {
    Column({ space: 5 }) {
      SymbolGlyph(playerActionIcon(id)).fontSize(21).fontColor([TC.textPrimary()])
      Text(this.title(id)).fontSize(9).fontColor(TC.textSecondary()).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width(60).height(62).justifyContent(FlexAlign.Center).borderRadius(14)
    .backgroundColor(TC.surfaceRaised())
    .draggable(true)
    .onDragStart(() => { this.dragging = index; return { extraInfo: id } })
    .onDrop(() => this.move(index))
    .onDragEnd(() => this.dragging = -1)
  }

  build() {
    Column() {
      Row() {
        Text('取消').fontSize(16).fontColor(TC.textSecondary()).onClick(this.onClose)
        Text('播放页底部功能自定义').fontSize(17).fontColor(TC.textPrimary()).textAlign(TextAlign.Center).layoutWeight(1)
        Text('确定').fontSize(16).fontColor(TC.accent()).onClick(() => this.onSave(PlayerActions.normalize(this.selected)))
      }.width('100%').height(56).padding({ left: 18, right: 18 }).margin({ top: this.topAvoidHeight })

      Scroll() {
        Column() {
          ForEach(PLAYER_ACTION_OPTIONS, (option: PlayerActionOption) => {
            this.OptionRow(option)
          }, (option: PlayerActionOption) => option.id)
        }.width('100%').padding({ bottom: 12 })
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off)

      Divider().color(TC.divider())
      Row() {
        Text('底部展示内容').fontSize(13).fontColor(TC.textPrimary())
        Text('· 长按拖动排序').fontSize(11).fontColor(TC.textTertiary())
        Blank()
        Text(`${this.selected.length} 项`).fontSize(11).fontColor(TC.textTertiary())
      }.width('100%').padding({ left: 20, right: 20, top: 12, bottom: 8 })
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.selected, (id: string, index: number) => {
            this.PreviewItem(id, index)
          }, (id: string) => id)
          Column({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.ellipsis_circle')).fontSize(21).fontColor([TC.textTertiary()])
            Text('更多').fontSize(9).fontColor(TC.textTertiary())
          }
          .width(60).height(62).justifyContent(FlexAlign.Center).borderRadius(14)
          .backgroundColor(TC.surfaceInset())
        }.padding({ left: 16, right: 16, top: 4, bottom: 10 })
      }.width('100%').height(80).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
    }.width('100%').height('100%').backgroundColor(TC.pageBackground())
  }
}
