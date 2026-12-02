import { PLAYER_ACTION_OPTIONS, PlayerActions, PlayerActionOption, playerActionIcon } from '../services/PlayerActions'
import { dragDropIndex } from '../services/DragReorder'
import { TC } from '../services/ThemeColors'

/** 预览卡片尺寸与间距：拖动换位时按「位移 ÷ 步长」算落点，所以必须和布局一致。 */
const CARD_WIDTH: number = 60
const CARD_HEIGHT: number = 62
const CARD_GAP: number = 8
const CARD_STEP: number = CARD_WIDTH + CARD_GAP

/**
 * 播放页底部功能自定义。
 *
 * 上面是可添加的功能列表（点击加减），下面是排列预览（图标为主 + 下方小字）。
 * 排序用「长按 → 拖动 → 松手落位」的自定义手势，而不是系统拖拽：
 *  - 系统 drag 的预览只有一小块，手感割裂；这里让整张卡片跟着手指走；
 *  - 松手时按水平位移除以卡片步长四舍五入，落到最近的槽位交换，
 *    不再依赖 onDrop 的命中判定，避免「拖了但没反应」。
 *  - 拖动中的卡片只用 id 标识（不用 index），ForEach 换位后不会因为
 *    复用节点拿到旧下标而错位。
 */
@Component
export struct PlayerActionCustomizer {
  @Consume('topAvoidHeight') topAvoidHeight: number
  initial: string[] = []
  @State selected: string[] = []
  @State dragId: string = ''
  @State dragFrom: number = -1
  @State dragDx: number = 0
  onSave: (value: string[]) => void = () => {}
  onClose: () => void = () => {}

  aboutToAppear(): void { this.selected = this.initial.slice() }
  private title(id: string): string { return PLAYER_ACTION_OPTIONS.find((option: PlayerActionOption) => option.id === id)?.title || id }

  /** 拖动中的卡片应该落在哪个槽位。 */
  private targetOf(): number {
    if (this.dragFrom < 0) { return -1 }
    return dragDropIndex(this.dragFrom, this.dragDx, CARD_STEP, this.selected.length)
  }

  /** 目标槽位当前是哪一项（用 id 比较，换位后不会指错）。 */
  private targetId(): string {
    const target = this.targetOf()
    return target >= 0 && target < this.selected.length ? this.selected[target] : ''
  }

  private beginDrag(id: string): void {
    const index = this.selected.indexOf(id)
    if (index < 0) { return }
    this.dragId = id
    this.dragFrom = index
    this.dragDx = 0
  }

  private endDrag(): void {
    const from = this.dragFrom
    const to = this.targetOf()
    this.dragId = ''
    this.dragFrom = -1
    this.dragDx = 0
    if (from < 0 || to < 0 || from === to) { return }
    this.move(from, to)
  }

  private move(from: number, to: number): void {
    if (from === to || from < 0 || to < 0 || from >= this.selected.length || to >= this.selected.length) { return }
    const values = this.selected.slice()
    const id = values.splice(from, 1)[0]
    values.splice(to, 0, id)
    this.selected = values
  }

  private toggle(id: string): void {
    if (this.dragId.length > 0) { return }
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
  private PreviewItem(id: string) {
    Column({ space: 5 }) {
      SymbolGlyph(playerActionIcon(id)).fontSize(21)
        .fontColor([this.dragId === id ? TC.accent() : TC.textPrimary()])
      Text(this.title(id)).fontSize(9).fontColor(TC.textSecondary()).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width(CARD_WIDTH).height(CARD_HEIGHT).justifyContent(FlexAlign.Center).borderRadius(14)
    .backgroundColor(this.dragId === id ? TC.surfaceInset() : TC.surfaceRaised())
    .border({
      width: this.dragId.length > 0 && this.targetId() === id ? 1.5 : 0,
      color: TC.accent()
    })
    .translate({ x: this.dragId === id ? this.dragDx : 0 })
    .scale({ x: this.dragId === id ? 1.08 : 1, y: this.dragId === id ? 1.08 : 1 })
    .zIndex(this.dragId === id ? 10 : 0)
    .shadow({
      radius: this.dragId === id ? 14 : 0,
      color: this.dragId === id ? 'rgba(0,0,0,0.32)' : 'rgba(0,0,0,0)',
      offsetY: this.dragId === id ? 5 : 0
    })
    .gesture(
      GestureGroup(GestureMode.Sequence,
        LongPressGesture({ repeat: false, duration: 240 })
          .onAction(() => this.beginDrag(id)),
        PanGesture({ direction: PanDirection.All, distance: 1 })
          .onActionUpdate((event: GestureEvent) => {
            if (this.dragId !== id) { return }
            this.dragDx = event.offsetX
          })
          .onActionEnd(() => this.endDrag())
          .onActionCancel(() => this.endDrag())
      )
    )
    // 只是长按、没有水平位移就抬手：Pan 不会回调，这里兜底复位。
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Up && this.dragId === id && this.dragDx === 0) { this.endDrag() }
    })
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
        Row({ space: CARD_GAP }) {
          ForEach(this.selected, (id: string) => {
            this.PreviewItem(id)
          }, (id: string) => id)
          Column({ space: 5 }) {
            SymbolGlyph($r('sys.symbol.ellipsis_circle')).fontSize(21).fontColor([TC.textTertiary()])
            Text('更多').fontSize(9).fontColor(TC.textTertiary())
          }
          .width(CARD_WIDTH).height(CARD_HEIGHT).justifyContent(FlexAlign.Center).borderRadius(14)
          .backgroundColor(TC.surfaceInset())
        }.padding({ left: 16, right: 16, top: 6, bottom: 12 })
      }
      .width('100%').height(88)
      .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      // 拖动中的卡片会被 translate 到行外，不能裁掉；拖动期间也别让 Scroll 跟着滚。
      .clip(false)
      .enableScrollInteraction(this.dragId.length === 0)
    }.width('100%').height('100%').backgroundColor(TC.pageBackground())
  }
}
