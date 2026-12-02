import { TC } from '../services/ThemeColors'
import { dragDropIndex } from '../services/DragReorder'

/**
 * 拼图模式：9 块封面碎片拼回原图。
 *
 * 交互只保留一种：**长按后拖动，松手时按碎片中心落点大致所在的格子交换**。
 * 点击不再参与交换（此前「长按浮起 + 再点另一块」会显得生硬，用户已否决）。
 *
 * 实现要点：
 *  - 拖拽手势只挂在最外层 Stack 上（Sequence：长按成功后才轮到平移），
 *    九块碎片自身不带手势，状态刷新不会打断正在进行的拖拽；
 *  - ForEach 用「格子序号」做 key（位置永远不变），格子里的图块按 `tiles[序号]`
 *    从 @State 读取——这样交换后画面才会跟着换；
 *  - 拖动过程中实时高亮「将要落到的格子」，松手前就能看清会和哪一块换。
 */
@Component
export struct CoverPuzzle {
  @Prop @Watch('shuffle') songKey: string = ''
  @Prop cover: string = ''
  showLyricShortcut: boolean = false
  onShowLyrics: () => void = () => {}
  @State tiles: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8]
  @State puzzleEdge: number = 300
  @State dragging: number = -1
  @State moveX: number = 0
  @State moveY: number = 0
  /** 长按之后是否真的平移过：没动过就当作取消，不做交换。 */
  private panned: boolean = false
  private cells: number[] = [0, 1, 2, 3, 4, 5, 6, 7, 8]

  aboutToAppear(): void { this.shuffle() }

  private shuffle(): void {
    const tiles = [0, 1, 2, 3, 4, 5, 6, 7, 8]
    for (let i = 8; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1))
      const temporary = tiles[i]; tiles[i] = tiles[j]; tiles[j] = temporary
    }
    if (tiles.every((value: number, index: number) => value === index)) { const first = tiles[0]; tiles[0] = tiles[1]; tiles[1] = first }
    this.tiles = tiles
    this.cancelDrag()
  }

  private cell(): number { return this.puzzleEdge / 3 }

  /** 某个格子当前放的是哪一块（读 @State，交换后自动刷新）。 */
  private piece(position: number): number {
    return position >= 0 && position < this.tiles.length ? this.tiles[position] : position
  }

  private cancelDrag(): void {
    this.dragging = -1
    this.moveX = 0
    this.moveY = 0
    this.panned = false
  }

  private swap(from: number, to: number): void {
    if (from === to || from < 0 || to < 0 || from > 8 || to > 8) { this.cancelDrag(); return }
    const tiles = this.tiles.slice()
    const temporary = tiles[from]; tiles[from] = tiles[to]; tiles[to] = temporary
    this.tiles = tiles
    this.cancelDrag()
  }

  /** 拖动中的碎片中心落在哪个格子：按位移除以格宽四舍五入，越界钳到边上。 */
  private targetOf(index: number): number {
    if (index < 0 || index > 8) { return index }
    const edge = this.cell()
    if (edge <= 0) { return index }
    const column = dragDropIndex(index % 3, this.moveX, edge, 3)
    const row = dragDropIndex(Math.floor(index / 3), this.moveY, edge, 3)
    return row * 3 + column
  }

  /** 松手：落到哪个格就和哪一块交换。 */
  private drop(index: number): void {
    const target = this.targetOf(index)
    if (target === index) { this.cancelDrag(); return }
    this.swap(index, target)
  }

  build() {
    Column({ space: 10 }) {
      Stack({ alignContent: Alignment.TopStart }) {
        ForEach(this.cells, (position: number) => {
          Stack({ alignContent: Alignment.TopStart }) {
            Image(this.cover)
              .width(this.puzzleEdge).height(this.puzzleEdge).objectFit(ImageFit.Cover)
              .position({
                x: -(this.piece(position) % 3) * this.cell(),
                y: -Math.floor(this.piece(position) / 3) * this.cell()
              })
          }
          .width(this.cell()).height(this.cell()).clip(true)
          // 拖动时把「将要落到的格子」描一圈强调色，松手前就知道会和哪一块换。
          .border({
            width: this.dragging >= 0 && this.targetOf(this.dragging) === position ? 2 : 1,
            color: this.dragging >= 0 && this.targetOf(this.dragging) === position ? TC.accent() : '#66333333'
          })
          .position({ x: position % 3 * this.cell(), y: Math.floor(position / 3) * this.cell() })
          .translate({ x: this.dragging === position ? this.moveX : 0, y: this.dragging === position ? this.moveY : 0 })
          .scale({ x: this.dragging === position ? 1.06 : 1, y: this.dragging === position ? 1.06 : 1 })
          .zIndex(this.dragging === position ? 10 : 0)
          .shadow({
            radius: this.dragging === position ? 16 : 0,
            color: this.dragging === position ? 'rgba(0,0,0,0.45)' : 'rgba(0,0,0,0)',
            offsetX: 0,
            offsetY: this.dragging === position ? 6 : 0
          })
        }, (position: number) => String(position))
      }
      .width(this.puzzleEdge).height(this.puzzleEdge)
      .gesture(
        GestureGroup(GestureMode.Sequence,
          LongPressGesture({ repeat: false, duration: 280 })
            .onAction((event: GestureEvent) => {
              const finger = event.fingerList.length > 0 ? event.fingerList[0] : undefined
              if (!finger) { return }
              const edge = this.cell()
              if (edge <= 0) { return }
              const column = Math.floor(finger.localX / edge)
              const row = Math.floor(finger.localY / edge)
              if (column < 0 || column > 2 || row < 0 || row > 2) { return }
              this.dragging = row * 3 + column
              this.moveX = 0
              this.moveY = 0
              this.panned = false
            }),
          PanGesture({ direction: PanDirection.All, distance: 1 })
            .onActionUpdate((event: GestureEvent) => {
              if (this.dragging < 0) { return }
              this.panned = true
              this.moveX = event.offsetX
              this.moveY = event.offsetY
            })
            .onActionEnd(() => {
              if (this.dragging >= 0 && this.panned) { this.drop(this.dragging) } else { this.cancelDrag() }
            })
            .onActionCancel(() => { this.cancelDrag() })
        )
      )
      // 只是长按没拖动就抬手：Sequence 里 Pan 不会触发，这里兜底收回浮起状态。
      .onTouch((event: TouchEvent) => {
        if (event.type === TouchType.Up && this.dragging >= 0 && !this.panned) { this.cancelDrag() }
      })

      Text(this.tiles.every((piece: number, index: number) => piece === index) ? '拼图完成！' :
        this.dragging >= 0 ? '松手后与高亮的那一块交换' : '长按一块拼图后拖动，松手即与落点处的拼图交换')
        .fontSize(11).fontColor('#BBBBBB')
      if (this.showLyricShortcut) {
        Text('查看歌词').fontSize(13).fontColor('#FFFFFF').padding({ top: 4, bottom: 4 }).onClick(this.onShowLyrics)
      }
    }.width('100%').justifyContent(FlexAlign.Center)
      .onAreaChange((_oldArea: Area, area: Area) => {
        const next = Math.max(90, Math.min(560, Number(area.width) - 36))
        if (Math.abs(next - this.puzzleEdge) > 0.5) { this.puzzleEdge = next }
      })
  }
}
