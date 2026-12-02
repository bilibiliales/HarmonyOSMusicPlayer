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

  aboutToAppear(): void { this.shuffle() }

  private shuffle(): void {
    const tiles = [0, 1, 2, 3, 4, 5, 6, 7, 8]
    for (let i = 8; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1))
      const temporary = tiles[i]; tiles[i] = tiles[j]; tiles[j] = temporary
    }
    if (tiles.every((value: number, index: number) => value === index)) { const first = tiles[0]; tiles[0] = tiles[1]; tiles[1] = first }
    this.tiles = tiles
    this.dragging = -1
  }

  private drop(index: number): void {
    const edge = this.puzzleEdge / 3
    const column = Math.max(0, Math.min(2, Math.floor(index % 3 + 0.5 + this.moveX / edge)))
    const row = Math.max(0, Math.min(2, Math.floor(Math.floor(index / 3) + 0.5 + this.moveY / edge)))
    const target = row * 3 + column
    const tiles = this.tiles.slice()
    const temporary = tiles[index]; tiles[index] = tiles[target]; tiles[target] = temporary
    this.tiles = tiles
    this.dragging = -1; this.moveX = 0; this.moveY = 0
  }

  build() {
    Column({ space: 12 }) {
      Stack({ alignContent: Alignment.TopStart }) {
        ForEach(this.tiles, (tile: number, index: number) => {
          Stack({ alignContent: Alignment.TopStart }) {
            Image(this.cover).width(this.puzzleEdge).height(this.puzzleEdge).objectFit(ImageFit.Cover)
              .position({ x: -(tile % 3) * this.puzzleEdge / 3, y: -Math.floor(tile / 3) * this.puzzleEdge / 3 })
          }.width(this.puzzleEdge / 3).height(this.puzzleEdge / 3).clip(true)
            .border({ width: 1, color: '#66333333' })
            .position({ x: index % 3 * this.puzzleEdge / 3, y: Math.floor(index / 3) * this.puzzleEdge / 3 })
            .translate({ x: this.dragging === index ? this.moveX : 0, y: this.dragging === index ? this.moveY : 0 })
            .zIndex(this.dragging === index ? 10 : 0)
            .scale({ x: this.dragging === index ? 1.04 : 1, y: this.dragging === index ? 1.04 : 1 })
            .gesture(GestureGroup(GestureMode.Sequence,
              LongPressGesture({ duration: 350 }).onAction(() => this.dragging = index),
              PanGesture({ direction: PanDirection.All, distance: 1 })
                .onActionUpdate((event: GestureEvent) => { this.moveX = event.offsetX; this.moveY = event.offsetY })
                .onActionEnd(() => this.drop(index))
            ).onCancel(() => { this.dragging = -1; this.moveX = 0; this.moveY = 0 }))
        }, (_tile: number, index: number) => String(index))
      }.width(this.puzzleEdge).height(this.puzzleEdge)
      Text(this.tiles.every((tile: number, index: number) => tile === index) ? '拼图完成！' : '长按一块封面，拖到另一块交换位置')
        .fontSize(11).fontColor('#BBBBBB')
      if (this.showLyricShortcut) {
        Text('查看歌词').fontSize(13).fontColor('#FFFFFF').padding({ top: 4, bottom: 4 }).onClick(this.onShowLyrics)
      }
    }.width('100%').justifyContent(FlexAlign.Center)
      .onAreaChange((_oldArea: Area, area: Area) => { this.puzzleEdge = Math.max(90, Math.min(560, Number(area.width) - 36)) })
  }
}
