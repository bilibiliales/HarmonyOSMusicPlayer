import { PLAYER_ACTION_OPTIONS, PlayerActions, PlayerActionOption } from '../services/PlayerActions'
import { TC } from '../services/ThemeColors'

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

  build() {
    Column({ space: 12 }) {
      Row() {
        Text('取消').fontSize(16).fontColor(TC.textSecondary()).onClick(this.onClose)
        Text('播放页底部功能自定义').fontSize(18).fontColor(TC.textPrimary()).textAlign(TextAlign.Center).layoutWeight(1)
        Text('确定').fontSize(16).fontColor(TC.accent()).onClick(() => this.onSave(PlayerActions.normalize(this.selected)))
      }.width('100%').height(56).padding({ left: 18, right: 18 }).margin({ top: this.topAvoidHeight })
      Scroll() {
        Column() {
          ForEach(PLAYER_ACTION_OPTIONS, (option: PlayerActionOption) => {
            Row() {
              Text(option.title).fontSize(16).fontColor(TC.textPrimary()).layoutWeight(1)
              Text(this.selected.includes(option.id) ? '已添加 −' : '添加 ＋').fontSize(14)
                .fontColor(this.selected.includes(option.id) ? TC.textTertiary() : TC.accent())
            }.width('100%').height(54).padding({ left: 20, right: 20 })
              .onClick(() => { this.selected = this.selected.includes(option.id) ? this.selected.filter((id: string) => id !== option.id) : this.selected.concat([option.id]) })
          }, (option: PlayerActionOption) => option.id)
        }.width('100%')
      }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
      Text('底部展示内容 · 长按拖动排序').fontSize(13).fontColor(TC.textSecondary()).width('100%').padding({ left: 20 })
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.selected, (id: string, index: number) => {
            Text(this.title(id)).fontSize(13).fontColor(TC.textPrimary()).padding(18).backgroundColor(TC.surfaceRaised()).borderRadius(12)
              .draggable(true).onDragStart(() => { this.dragging = index; return { extraInfo: id } })
              .onDrop(() => this.move(index)).onDragEnd(() => this.dragging = -1)
          }, (id: string) => id)
          Text('更多').fontSize(13).fontColor(TC.textTertiary()).padding(18).backgroundColor(TC.surfaceRaised()).borderRadius(12)
        }.padding(18)
      }.width('100%').height(90).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
    }.width('100%').height('100%').backgroundColor(TC.pageBackground())
  }
}
