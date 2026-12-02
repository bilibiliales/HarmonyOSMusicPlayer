let calendarStorage = new LocalStorage()

@Entry(calendarStorage)
@Component
struct CalendarCard {
  @LocalStorageProp('dimension') dimension: number = 3
  @LocalStorageProp('monthAbbr') monthAbbr: string = ''
  @LocalStorageProp('dateLabel') dateLabel: string = ''
  @LocalStorageProp('wishWords') wishWords: string = ''
  @LocalStorageProp('wishAuthor') wishAuthor: string = ''
  @LocalStorageProp('songName') songName: string = '今日乐签'
  @LocalStorageProp('artist') artist: string = ''
  @LocalStorageProp('songId') songId: string = ''
  @LocalStorageProp('cover') cover: string = ''
  @LocalStorageProp('isPlaying') isPlaying: boolean = false
  @LocalStorageProp('message') message: string = '打开应用获取今日乐签'
  private actionSeq: number = 0

  private large(): boolean { return this.dimension === 4 }

  private play(): void {
    postCardAction(this, { action: 'router', abilityName: 'EntryAbility', params: {
      musicCardAction: 'calendar_play', musicCardSongId: this.songId,
      requestId: `${Date.now()}-${++this.actionSeq}-calendar`, shortcutAction: 'open_player'
    } })
  }

  @Builder
  private Cover() {
    Stack() {
      Circle().width(this.large() ? 44 : 30).height(this.large() ? 44 : 30).fill('#222222')
      if (this.cover) {
        Image(this.cover).width(this.large() ? 32 : 22).height(this.large() ? 32 : 22)
          .objectFit(ImageFit.Cover).borderRadius(22)
      } else {
        // SymbolGlyph 不认 app.media 的 SVG，卡片里会渲染成空白，改用 Image
        Image($r('app.media.ic_recommend')).width(this.large() ? 22 : 16).height(this.large() ? 22 : 16)
          .objectFit(ImageFit.Contain).fillColor('#ffffff')
      }
    }.width(this.large() ? 44 : 30).height(this.large() ? 44 : 30)
  }

  build() {
    Column() {
      Row({ space: 8 }) {
        Text(this.monthAbbr).fontSize(this.large() ? 32 : 22).fontWeight(FontWeight.Bold).fontColor('#de122a')
        Text(this.dateLabel).fontSize(this.large() ? 16 : 11).fontWeight(FontWeight.Medium).fontColor('#de122a')
        Blank()
        Stack() {
          Circle().width(22).height(22).fill('#ef233c')
          Image($r('app.media.ic_recommend')).width(13).height(13).objectFit(ImageFit.Contain).fillColor('#ffffff')
        }.width(22).height(22)
      }.width('100%')
      Blank().layoutWeight(this.large() ? 1 : 0.2)
      Column({ space: this.large() ? 12 : 5 }) {
        Text(this.wishWords || this.message).fontSize(this.large() ? 24 : 15)
          .fontColor('#17171b').fontWeight(FontWeight.Medium).lineHeight(this.large() ? 36 : 22)
          .maxLines(this.large() ? 6 : 3).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        if (this.wishAuthor) {
          Text(`来自${this.wishAuthor}的评论`).fontSize(this.large() ? 13 : 10).fontColor('#77777f')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
        }
      }.width('100%').alignItems(HorizontalAlign.Start)
      Blank().layoutWeight(this.large() ? 1.2 : 0.4)
      Row({ space: 9 }) {
        this.Cover()
        Row({ space: 3 }) {
          Text(this.songName).fontSize(this.large() ? 16 : 12).fontWeight(FontWeight.Medium)
            .fontColor('#17171b').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
          if (this.artist) {
            Text(`- ${this.artist}`).fontSize(this.large() ? 14 : 10).fontColor('#77777f')
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '35%' })
          }
        }.layoutWeight(1)
        SymbolGlyph($r('sys.symbol.play_fill')).fontSize(this.large() ? 21 : 17).fontColor(['#17171b'])
          .width(30).height(30)
      }.width('100%').height(this.large() ? 48 : 34)
    }.width('100%').height('100%').padding(this.large() ? 22 : 14)
      .backgroundColor('#ffffff').clip(true).onClick(() => this.play())
  }
}
