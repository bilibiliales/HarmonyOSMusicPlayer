/**
 * 拼图模式：9 块封面碎片拼回原图。
 *
 * 交互保留「长按拖动交换」，并补上「点两块直接交换」的兜底：
 *  - 拖拽手势只挂在最外层 Stack 上（顺序识别：长按成功后才轮到平移），
 *    九块碎片自身不带手势，状态刷新不会打断正在进行的拖拽；
 *  - ForEach 用「格子序号」做 key（位置永远不变），格子里的图块按 `tiles[序号]`
 *    从 @State 读取——这样交换后画面才会跟着换。之前把 `tile` 作为 ForEach
 *    参数捕获进去，节点被复用、参数不会更新，就会出现「拖了但两块没变」。
 *  - 长按抬起后碎片保持浮起，再点另一块也能交换。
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
  /** 长按之后是否真的平移过：抬起时用它决定「落在目标格」还是「保持浮起」。 */
  private panned: boolean = false
  /** 长按 / 落子之后系统还会补一次 click，用它把这期间的点击吞掉。 */
  private clickGuardUntil: number = 0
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

  /** 松手时按位移把碎片落到最近的格子上。 */
  private drop(index: number): void {
    const edge = this.cell()
    if (edge <= 0) { this.cancelDrag(); return }
    const column = Math.max(0, Math.min(2, Math.round(index % 3 + this.moveX / edge)))
    const row = Math.max(0, Math.min(2, Math.round(Math.floor(index / 3) + this.moveY / edge)))
    const target = row * 3 + column
    if (target === index) {
      // 没真正移动：回到原位，但仍保持选中，方便再点另一块交换。
      this.moveX = 0
      this.moveY = 0
      this.panned = false
      return
    }
    // 拖拽落子后系统还会补一次 click，这里吞掉，避免碎片又被「选中」浮起。
    this.clickGuardUntil = Date.now() + 250
    this.swap(index, target)
  }

  /** 点一下：选中自己，或与已浮起的那块交换。 */
  private tapTile(position: number): void {
    if (Date.now() < this.clickGuardUntil) { return }
    if (this.dragging === position) { this.cancelDrag(); return }
    if (this.dragging >= 0) { this.swap(this.dragging, position); return }
    this.dragging = position
    this.moveX = 0
    this.moveY = 0
    this.panned = false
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
          .border({ width: 1, color: '#66333333' })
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
          .onClick(() => this.tapTile(position))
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
              this.clickGuardUntil = Date.now() + 400
            }),
          PanGesture({ direction: PanDirection.All, distance: 1 })
            .onActionUpdate((event: GestureEvent) => {
              if (this.dragging < 0) { return }
              this.panned = true
              this.moveX = event.offsetX
              this.moveY = event.offsetY
            })
            .onActionEnd(() => {
              if (this.dragging >= 0 && this.panned) { this.drop(this.dragging) }
            })
            .onActionCancel(() => { if (this.dragging >= 0 && this.panned) { this.drop(this.dragging) } })
        )
      )

      Text(this.tiles.every((piece: number, index: number) => piece === index) ? '拼图完成！' :
        this.dragging >= 0 ? '再点另一块即可交换位置' : '长按拖动交换位置，也可以点两块直接交换')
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
