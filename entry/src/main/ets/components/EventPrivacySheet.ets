import { EventPrivacy, EventPrivacyOption } from '../services/EventPrivacy'
import { TC } from '../services/ThemeColors'

/**
 * 「修改可见范围」半模态内容。
 * 只负责选一个值，接口调用与本地回写留在页面，方便失败时保持原值。
 */
@Component
export struct EventPrivacySheet {
  @StorageProp('skinVersion') skinVersionObs: number = 0
  @Prop current: number = 0
  @Prop busy: boolean = false
  onPick: (privacy: number) => void = () => {}
  onClose: () => void = () => {}

  @Builder
  private OptionRow(option: EventPrivacyOption) {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        Column().width(36).height(36).borderRadius(18)
          .backgroundColor(this.current === option.value ? TC.accent() : TC.surfaceRaised())
        Text(option.badge).fontSize(14).fontWeight(FontWeight.Bold)
          .fontColor(this.current === option.value ? TC.textOnAccent() : TC.textSecondary())
      }.width(36).height(36)
      Column({ space: 3 }) {
        Text(option.label).fontSize(14).fontWeight(FontWeight.Medium).fontColor(TC.textPrimary())
        Text(option.desc).fontSize(10).fontColor(TC.textTertiary())
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.current === option.value) {
        SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(21).fontColor([TC.accent()])
      }
    }
    .width('100%').padding(12)
    .backgroundColor(this.current === option.value ? TC.accentContainer() : TC.surfaceInset())
    .borderRadius(20)
    .enabled(!this.busy)
    .onClick(() => this.onPick(option.value))
  }

  build() {
    Column({ space: 10 }) {
      Row() {
        Column({ space: 4 }) {
          Text('谁可以看到').fontSize(18).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary())
          Text('只有你自己发布的动态可以修改可见范围').fontSize(10).fontColor(TC.textTertiary())
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        Stack({ alignContent: Alignment.Center }) {
          Column().width(30).height(30).borderRadius(15).backgroundColor(TC.surfaceInset())
          SymbolGlyph($r('sys.symbol.xmark')).fontSize(15).fontColor([TC.textSecondary()])
        }.width(30).height(30).onClick(() => this.onClose())
      }.width('100%').padding({ bottom: 4 })

      ForEach(EventPrivacy.OPTIONS, (option: EventPrivacyOption) => {
        this.OptionRow(option)
      }, (option: EventPrivacyOption) => option.value.toString())

      if (this.busy) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color(TC.accent())
          Text('正在保存…').fontSize(11).fontColor(TC.textTertiary())
        }.width('100%').justifyContent(FlexAlign.Center).padding({ top: 6 })
      }
    }
    .width('100%').height('100%').padding({ left: 18, right: 18, top: 10, bottom: 22 })
  }
}
