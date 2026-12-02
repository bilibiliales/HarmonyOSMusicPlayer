import { common } from '@kit.AbilityKit'
import { StatusLyricsConfig } from '../models/statusLyrics'
import { StatusLyricsService } from '../services/StatusLyricsService'
import { SkinBackdrop } from '../components/SkinBackdrop'
import { BubbleTip } from '../services/BubbleTip'
import { TC } from '../services/ThemeColors'

/**
 * 状态栏歌词设置。
 *
 * 歌词条现在画在应用内部（播放器之外的所有页面顶部），
 * 不再申请悬浮窗权限，所以这里只保留「开关 + 外观」。
 */
@Component
export struct StatusLyricsSettingsPage {
  @Consume('pageStack') pageStack: NavPathStack
  @Consume('topAvoidHeight') topAvoidHeight: number
  @StorageProp('skinVersion') skinVersion: number = 0
  @StorageProp('statusLyricsEnabled') overlayEnabled: boolean = false
  @StorageProp('statusLyricsError') errorMessage: string = ''
  @State config: StatusLyricsConfig = StatusLyricsService.snapshot()
  @State busy: boolean = false
  @State colorDraft: string = StatusLyricsService.snapshot().color
  private weightOptions: number[] = [300, 400, 500, 700, 900]
  private weightTitles: string[] = ['细', '常规', '中', '粗', '特粗']

  aboutToAppear(): void {
    StatusLyricsService.init(this.getUIContext().getHostContext() as common.UIAbilityContext).then(() => {
      this.config = StatusLyricsService.snapshot()
      this.colorDraft = this.config.color
    }).catch((error: Error) => BubbleTip.show(this.getUIContext(), error.message))
  }

  private async changeEnabled(value: boolean): Promise<void> {
    this.busy = true
    try {
      await StatusLyricsService.setEnabled(this.getUIContext().getHostContext() as common.UIAbilityContext, value)
    } catch (error) {
      BubbleTip.show(this.getUIContext(), error instanceof Error ? error.message : '状态栏歌词设置失败')
    } finally {
      this.config = StatusLyricsService.snapshot()
      this.busy = false
    }
  }

  private async save(): Promise<void> {
    try { await StatusLyricsService.setConfig(this.config) } catch (error) {
      BubbleTip.show(this.getUIContext(), error instanceof Error ? error.message : '歌词外观保存失败')
    }
  }

  private changeNumber(key: string, value: number, save: boolean): void {
    if (!Number.isFinite(value)) { return }
    const config = StatusLyricsConfig.normalize(this.config)
    switch (key) {
      case 'width': config.width = value; break
      case 'fontSize': config.fontSize = value; break
      case 'opacity': config.opacity = value / 100; break
      case 'offsetX': config.offsetX = value; break
      case 'offsetY': config.offsetY = value; break
    }
    this.config = StatusLyricsConfig.normalize(config)
    if (save) { this.save() }
  }

  private setWeight(value: number): void {
    const config = StatusLyricsConfig.normalize(this.config)
    config.fontWeight = value
    this.config = config
    this.save()
  }

  private setColor(value: string): void {
    if (!/^#(?:[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(value)) {
      BubbleTip.show(this.getUIContext(), '请输入 #RRGGBB 或 #AARRGGBB 格式的颜色')
      return
    }
    const config = StatusLyricsConfig.normalize(this.config)
    config.color = value
    this.config = config
    this.colorDraft = value
    this.save()
  }

  private reset(): void {
    const config = new StatusLyricsConfig()
    config.enabled = this.overlayEnabled
    this.config = config
    this.colorDraft = config.color
    this.save()
  }

  private maxWidth(): number {
    return Math.max(160, Math.min(560, Math.round(StatusLyricsService.screenWidth() - 24)))
  }

  @Builder
  private PillPreview() {
    Row({ space: 6 }) {
      SymbolGlyph($r('sys.symbol.music'))
        .fontSize(Math.max(9, Math.round(this.config.fontSize - 3)))
        .fontColor([this.config.color]).opacity(this.config.opacity * 0.62)
      Text('每一句歌词，都有属于你的颜色')
        .fontSize(this.config.fontSize).fontWeight(this.config.fontWeight).fontColor(this.config.color)
        .opacity(this.config.opacity).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
    }
    .constraintSize({ maxWidth: Math.min(this.config.width, this.maxWidth()), minHeight: this.config.fontSize + 13 })
    .padding({ left: 13, right: 14, top: 3, bottom: 3 })
    .backgroundColor('rgba(16,16,20,0.52)')
    .borderRadius((this.config.fontSize + 13) / 2)
    .border({ width: 1, color: 'rgba(255,255,255,0.14)' })
    .translate({ x: this.config.offsetX })
  }

  @Builder
  private SliderRow(label: string, key: string, value: number, minimum: number, maximum: number, step: number, suffix: string) {
    Column({ space: 2 }) {
      Row() {
        Text(label).fontSize(13).fontColor(TC.textPrimary()).layoutWeight(1)
        Text(Math.round(Math.max(minimum, Math.min(maximum, value))) + suffix).fontSize(12).fontColor(TC.accent())
      }.width('100%')
      Slider({ value: Math.max(minimum, Math.min(maximum, value)), min: minimum, max: maximum, step: step })
        .width('100%').selectedColor(TC.accent())
        .onChange((next: number, mode: SliderChangeMode) => this.changeNumber(key, next, mode === SliderChangeMode.End || mode === SliderChangeMode.Click))
    }.width('100%')
  }

  build() {
    NavDestination() {
      SkinBackdrop()
      Column() {
        Column().width('100%').height(this.topAvoidHeight)
        Row() {
          SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(24).fontColor([TC.textPrimary()])
            .width(40).height(44).onClick(() => this.pageStack.pop())
          Text('状态栏歌词').layoutWeight(1).fontSize(18).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary())
          Button('重置外观').fontSize(12).fontColor(TC.accent()).backgroundColor(Color.Transparent).onClick(() => this.reset())
        }.width('100%').height(56).padding({ left: 12, right: 12 })
        Scroll() {
          Column({ space: 14 }) {
            Column({ space: 10 }) {
              Row() {
                Text('开启状态栏歌词').layoutWeight(1).fontSize(16).fontColor(TC.textPrimary())
                Toggle({ type: ToggleType.Switch, isOn: this.overlayEnabled }).selectedColor(TC.accent())
                  .enabled(!this.busy).onChange((value: boolean) => this.changeEnabled(value))
              }.width('100%')
              Text('在应用内的页面顶部显示当前这一句歌词。不申请系统悬浮窗权限，切到桌面或其他应用时不会残留。')
                .fontSize(12).fontColor(TC.textSecondary()).width('100%')
              if (this.errorMessage) {
                Text(this.errorMessage).fontSize(12).fontColor(TC.accent()).width('100%')
              }
            }.width('100%').padding(18).backgroundColor(TC.surfaceCard()).borderRadius(20)

            Column({ space: 12 }) {
              Text('外观预览').fontSize(13).fontColor(TC.textSecondary()).width('100%')
              Stack({ alignContent: Alignment.Top }) {
                Column({ space: 10 }) {
                  Row() {
                    Text('推荐').fontSize(16).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary())
                    Blank()
                    Circle().width(20).height(20).fill(TC.chipBackground())
                  }.width('100%').height(40)
                  Row({ space: 8 }) {
                    ForEach([0, 1, 2], (index: number) => {
                      Column().layoutWeight(1).height(46).backgroundColor(TC.chipBackground()).borderRadius(10)
                    }, (index: number) => String(index))
                  }.width('100%')
                }.width('100%').padding({ left: 14, right: 14, top: 44 })
                this.PillPreview()
              }
              .width('100%').height(140).padding({ top: 4 })
              .backgroundColor(TC.surfaceInset()).borderRadius(16).clip(true)

              Text('歌词颜色').fontSize(13).fontColor(TC.textPrimary()).width('100%')
              Row({ space: 12 }) {
                ForEach(['#FFFFFF', '#000000', '#FF3B30', '#FFCC00', '#34C759', '#5AC8FA'], (color: string) => {
                  Circle().width(28).height(28).fill(color)
                    .stroke(this.config.color === color ? TC.accent() : TC.divider()).strokeWidth(2)
                    .onClick(() => this.setColor(color))
                })
              }.width('100%').justifyContent(FlexAlign.SpaceBetween)
              Row({ space: 8 }) {
                TextInput({ text: this.colorDraft, placeholder: '#RRGGBB' }).layoutWeight(1).height(40)
                  .fontSize(13).fontColor(TC.textPrimary()).backgroundColor(TC.surfaceInset())
                  .onChange((value: string) => this.colorDraft = value)
                Button('应用').fontSize(12).fontColor(TC.textOnAccent()).backgroundColor(TC.accent())
                  .onClick(() => this.setColor(this.colorDraft))
              }.width('100%')

              Text('字体粗细').fontSize(13).fontColor(TC.textPrimary()).width('100%')
              Row({ space: 8 }) {
                ForEach(this.weightOptions, (weight: number, index: number) => {
                  Text(this.weightTitles[index]).fontSize(12)
                    .fontWeight(weight === 300 ? FontWeight.Lighter : weight === 900 ? FontWeight.Bolder : FontWeight.Normal)
                    .fontColor(this.config.fontWeight === weight ? TC.textOnAccent() : TC.textSecondary())
                    .textAlign(TextAlign.Center).layoutWeight(1).height(32)
                    .backgroundColor(this.config.fontWeight === weight ? TC.accent() : TC.chipBackground())
                    .borderRadius(16)
                    .onClick(() => this.setWeight(weight))
                }, (weight: number) => String(weight))
              }.width('100%')

              this.SliderRow('字体大小', 'fontSize', this.config.fontSize, 10, 40, 1, ' vp')
              this.SliderRow('不透明度', 'opacity', Math.round(this.config.opacity * 100), 20, 100, 1, '%')
              this.SliderRow('最大宽度', 'width', this.config.width, 120, this.maxWidth(), 4, ' vp')
              this.SliderRow('水平偏移', 'offsetX', this.config.offsetX, -160, 160, 1, ' vp')
              this.SliderRow('向下微调', 'offsetY', this.config.offsetY, 0, 80, 1, ' vp')
              Text('歌词条按内容自适应宽度，超过「最大宽度」才省略。正数水平偏移向右、向下微调向下。')
                .fontSize(11).fontColor(TC.textSecondary()).width('100%')
            }.width('100%').padding(18).backgroundColor(TC.surfaceCard()).borderRadius(20)
          }.width('100%').padding({ left: 16, right: 16, bottom: 32 })
        }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
      }.width('100%').height('100%')
    }.hideTitleBar(true)
  }
}
