/** Loaded by a TYPE_FLOAT window with its own LocalStorage, never by Navigation. */
@Entry
@Component
struct StatusLyricOverlay {
  @LocalStorageProp('lyricText') lyricText: string = '暂无播放歌曲'
  @LocalStorageProp('lyricColor') lyricColor: string = '#FFFFFF'
  @LocalStorageProp('lyricFontSize') lyricFontSize: number = 14
  @LocalStorageProp('lyricFontWeight') lyricFontWeight: number = 500
  @LocalStorageProp('lyricOpacity') lyricOpacity: number = 0.9

  build() {
    Row() {
      Text(this.lyricText)
        .fontSize(this.lyricFontSize)
        .fontWeight(this.lyricFontWeight)
        .fontColor(this.lyricColor)
        .opacity(this.lyricOpacity)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .width('100%').height('100%')
    .backgroundColor(Color.Transparent)
    .alignItems(VerticalAlign.Center)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END])
  }
}
