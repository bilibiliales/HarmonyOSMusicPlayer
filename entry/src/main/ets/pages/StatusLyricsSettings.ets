import { common } from '@kit.AbilityKit'
import { StatusLyricsConfig } from '../models/statusLyrics'
import { StatusLyricsService } from '../services/StatusLyricsService'
import { SkinBackdrop } from '../components/SkinBackdrop'
import { BubbleTip } from '../services/BubbleTip'
import { TC } from '../services/ThemeColors'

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

  aboutToAppear(): void {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    StatusLyricsService.init(context).then(() => {
      this.config = StatusLyricsService.snapshot()
      this.colorDraft = this.config.color
    }).catch((error: Error) => BubbleTip.show(this.getUIContext(), error.message))
  }

  private async changeEnabled(value: boolean): Promise<void> {
    this.busy = true
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      await StatusLyricsService.setEnabled(context, value)
    } catch (error) {
      BubbleTip.show(this.getUIContext(), error instanceof Error ? error.message : '悬浮歌词设置失败')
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
      case 'fontWeight': config.fontWeight = value; break
      case 'opacity': config.opacity = value / 100; break
      case 'offsetX': config.offsetX = value; break
      case 'offsetY': config.offsetY = value; break
    }
    this.config = StatusLyricsConfig.normalize(config)
    if (save) { this.save() }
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

  private place(bottom: boolean): void {
    const config = StatusLyricsConfig.normalize(this.config)
    config.offsetX = 0
    config.offsetY = bottom ? Math.max(0, StatusLyricsService.screenHeight() - config.fontSize * 1.6 - 4) : 0
    this.config = config
    this.save()
  }

  private reset(): void {
    const config = new StatusLyricsConfig()
    config.enabled = this.overlayEnabled
    this.config = config
    this.colorDraft = config.color
    this.save()
  }

  @Builder
  private NumberControl(label: string, key: string, value: number, minimum: number, maximum: number, unit: string, step: number) {
    Column({ space: 4 }) {
      Row() {
        Text(label).fontSize(14).fontColor(TC.textPrimary()).layoutWeight(1)
        TextInput({ text: Math.round(value * 100) / 100 + '' })
          .width(92).height(38).fontSize(13).fontColor(TC.textPrimary()).backgroundColor(TC.surfaceInset())
          .type(key === 'offsetX' || key === 'offsetY' ? InputType.Normal : InputType.Number)
          .textAlign(TextAlign.End).padding({ left: 8, right: 8 })
          .onSubmit((_enter: EnterKeyType, event: SubmitEvent) => {
            if (event.text.trim()) { this.changeNumber(key, Number(event.text), true) }
          })
        Text(unit).width(24).fontSize(12).fontColor(TC.textSecondary()).margin({ left: 6 })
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
          Column({ space: 16 }) {
            Column({ space: 10 }) {
              Row() {
                Text('开启状态栏歌词').layoutWeight(1).fontSize(16).fontColor(TC.textPrimary())
                Toggle({ type: ToggleType.Switch, isOn: this.overlayEnabled }).selectedColor(TC.accent())
                  .enabled(!this.busy).onChange((value: boolean) => this.changeEnabled(value))
              }.width('100%')
              Text('开启时申请悬浮窗权限。歌词默认显示在屏幕顶端，也可移到屏幕底部；浮窗不拦截触摸。')
                .fontSize(12).fontColor(TC.textSecondary()).width('100%')
              if (this.errorMessage) {
                Text(this.errorMessage).fontSize(12).fontColor(TC.accent()).width('100%')
              }
            }.width('100%').padding(18).backgroundColor(TC.surfaceCard()).borderRadius(20)
            Column({ space: 12 }) {
              Text('外观预览').fontSize(13).fontColor(TC.textSecondary()).width('100%')
              Row() {
                Text('每一句歌词，都有属于你的颜色')
                  .fontColor(this.config.color).fontSize(this.config.fontSize).fontWeight(this.config.fontWeight)
                  .opacity(this.config.opacity).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  .width(Math.min(this.config.width, StatusLyricsService.screenWidth() - 72)).textAlign(TextAlign.Center)
              }.width('100%').height(Math.max(56, this.config.fontSize * 1.6 + 4))
                .backgroundColor('#25252A').borderRadius(12).justifyContent(FlexAlign.Center).clip(true)
              Text('歌词颜色').fontSize(14).fontColor(TC.textPrimary()).width('100%')
              Row({ space: 12 }) {
                ForEach(['#FFFFFF', '#000000', '#FF3B30', '#FFCC00', '#34C759', '#5AC8FA'], (color: string) => {
                  Circle().width(30).height(30).fill(color).stroke(this.config.color === color ? TC.accent() : TC.divider()).strokeWidth(2)
                    .onClick(() => this.setColor(color))
                })
              }.width('100%').justifyContent(FlexAlign.SpaceBetween)
              Row({ space: 8 }) {
                TextInput({ text: this.colorDraft, placeholder: '#RRGGBB' }).layoutWeight(1).height(42)
                  .fontColor(TC.textPrimary()).backgroundColor(TC.surfaceInset()).onChange((value: string) => this.colorDraft = value)
                Button('应用').fontSize(12).fontColor(TC.textOnAccent()).backgroundColor(TC.accent()).onClick(() => this.setColor(this.colorDraft))
              }.width('100%')
              this.NumberControl('展示宽度', 'width', this.config.width, 24, Math.max(360, StatusLyricsService.screenWidth()), 'vp', 1)
              this.NumberControl('字体大小', 'fontSize', this.config.fontSize, 6, 128, 'vp', 1)
              this.NumberControl('字体粗细', 'fontWeight', this.config.fontWeight, 100, 900, '', 100)
              this.NumberControl('不透明度', 'opacity', this.config.opacity * 100, 0, 100, '%', 1)
            }.width('100%').padding(18).backgroundColor(TC.surfaceCard()).borderRadius(20)
            Column({ space: 10 }) {
              Text('位置').fontSize(16).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary()).width('100%')
              Row({ space: 12 }) {
                Button('顶部居中').fontSize(13).backgroundColor(TC.chipBackground()).fontColor(TC.textPrimary()).onClick(() => this.place(false))
                Button('屏幕底部').fontSize(13).backgroundColor(TC.chipBackground()).fontColor(TC.textPrimary()).onClick(() => this.place(true))
              }.width('100%')
              this.NumberControl('左右偏移', 'offsetX', this.config.offsetX, -StatusLyricsService.screenWidth(), StatusLyricsService.screenWidth(), 'vp', 1)
              this.NumberControl('上下偏移', 'offsetY', this.config.offsetY, -StatusLyricsService.screenHeight(), StatusLyricsService.screenHeight(), 'vp', 1)
              Text('正数向右或向下，负数向左或向上。数值输入可超出滑块范围；窗口边缘至少保留少量可见区域。系统可能限制悬浮窗覆盖状态栏或锁屏。')
                .fontSize(12).fontColor(TC.textSecondary()).width('100%')
            }.width('100%').padding(18).backgroundColor(TC.surfaceCard()).borderRadius(20)
          }.width('100%').padding({ left: 16, right: 16, bottom: 32 })
        }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
      }.width('100%').height('100%')
    }.hideTitleBar(true)
  }
}
