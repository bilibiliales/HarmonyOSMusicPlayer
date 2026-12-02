/**
 * 应用内「状态栏歌词」浮条。
 *
 * 挂在首页 Stack 的最上层（Navigation 内容区，被详情页覆盖），
 * 不申请系统悬浮窗权限，也不拦截触摸：整条歌词只是纯展示，
 * 手指可以直接点到下面的标题栏 / 按钮。
 */
@Component
export struct StatusLyricBar {
  @Consume('topAvoidHeight') topAvoidHeight: number
  @StorageProp('statusLyricsEnabled') lyricEnabled: boolean = false
  @StorageProp('statusLyricText') text: string = ''
  @StorageProp('statusLyricColor') lyricColor: string = '#FFFFFF'
  @StorageProp('statusLyricFontSize') lyricFontSize: number = 14
  @StorageProp('statusLyricFontWeight') lyricFontWeight: number = 500
  @StorageProp('statusLyricOpacity') lyricOpacity: number = 0.92
  @StorageProp('statusLyricWidth') lyricMaxWidth: number = 320
  @StorageProp('statusLyricOffsetX') lyricOffsetX: number = 0
  @StorageProp('statusLyricOffsetY') lyricOffsetY: number = 0

  private visible(): boolean {
    return this.lyricEnabled && this.text.length > 0
  }

  private pillHeight(): number {
    return Math.round(this.lyricFontSize + 13)
  }

  build() {
    Column() {
      if (this.visible()) {
        Row({ space: 6 }) {
          SymbolGlyph($r('sys.symbol.music'))
            .fontSize(Math.max(9, Math.round(this.lyricFontSize - 3)))
            .fontColor([this.lyricColor])
            .opacity(this.lyricOpacity * 0.62)
          Text(this.text)
            .fontSize(this.lyricFontSize)
            .fontWeight(this.lyricFontWeight)
            .fontColor(this.lyricColor)
            .opacity(this.lyricOpacity)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
        }
        .constraintSize({ maxWidth: this.lyricMaxWidth, minHeight: this.pillHeight() })
        .padding({ left: 13, right: 14, top: 3, bottom: 3 })
        .backgroundColor('rgba(16,16,20,0.52)')
        .backdropBlur(20)
        .borderRadius(this.pillHeight() / 2)
        .border({ width: 1, color: 'rgba(255,255,255,0.14)' })
        .shadow({ radius: 14, color: 'rgba(0,0,0,0.26)', offsetY: 3 })
        .margin({ top: this.topAvoidHeight + 2 + this.lyricOffsetY })
        .translate({ x: this.lyricOffsetX })
        .transition(TransitionEffect.opacity(0).combine(TransitionEffect.translate({ y: -8 })))
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 12, right: 12 })
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Start)
    // 只做展示：触摸事件穿透到下面的页面，不抢标题栏的点击。
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
