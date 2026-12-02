import { common } from '@kit.AbilityKit'
import { picker } from '@kit.CoreFileKit'
import { AudioEffectConfig, AudioEffectPreset, AudioEffectState, EFFECT_EQ_BANDS } from '../models/audioEffects'
import { AudioEffectService } from '../services/AudioEffectService'
import { SkinBackdrop } from '../components/SkinBackdrop'
import { BubbleTip } from '../services/BubbleTip'
import { TC } from '../services/ThemeColors'
import { Responsive } from '../services/Responsive'

const EFFECT_CARD_HEIGHT: number = 78
const EFFECT_CARD_GAP: number = 10

/**
 * 音效中心。
 *
 * 版式和漫游模式选择同一套原则：预设做成紧凑网格，按宽度自适应列数，
 * 分类换成可换行的胶囊，平板上一屏能看到更多音效，不用一条条往下翻。
 */
@Component
export struct AudioEffectsPage {
  @Consume('pageStack') pageStack: NavPathStack
  @Consume('topAvoidHeight') topAvoidHeight: number
  @StorageProp('skinVersion') skinVersion: number = 0
  @StorageProp('audioEffectsVersion') @Watch('refresh') version: number = 0
  @StorageProp('audioEffectsProcessing') processing: boolean = false
  @StorageProp('audioEffectsError') errorMessage: string = ''
  @State state: AudioEffectState = AudioEffectService.snapshot()
  @State draft: AudioEffectConfig = AudioEffectService.snapshot().config
  @State supported: number[] = []
  @State category: string = '均衡器'
  @State name: string = ''
  @State busy: boolean = false
  @State dirty: boolean = false
  @State columns: number = 2
  private categories: string[] = ['均衡器', '声场', '环境效果', '空间渲染', '声音处理', '人声美化', '纯人声变声', '通用变声', '自定义']

  async aboutToAppear(): Promise<void> {
    try {
      await AudioEffectService.init(this.getUIContext().getHostContext() as common.Context)
      this.refresh()
      this.supported = await AudioEffectService.supportedNodes()
    } catch (error) { this.tip(error) }
  }
  private refresh(): void {
    this.state = AudioEffectService.snapshot()
    this.draft = AudioEffectConfig.normalize(this.state.config)
    this.dirty = false
    this.name = this.state.custom.find((item: AudioEffectPreset) => item.id === this.state.selectedId)?.title || ''
  }
  private tip(error: Object): void {
    BubbleTip.show(this.getUIContext(), error instanceof Error ? error.message : '音效设置失败')
  }
  private selectedTitle(): string { return AudioEffectService.catalog().find((item: AudioEffectPreset) => item.id === this.state.selectedId)?.title || '均衡器' }
  private async enable(value: boolean): Promise<void> {
    this.busy = true
    try { await AudioEffectService.setEnabled(value) } catch (error) { this.tip(error) }
    finally { this.busy = false; this.refresh() }
  }
  private async select(id: string): Promise<void> {
    this.busy = true
    try { await AudioEffectService.select(id) } catch (error) { this.tip(error) }
    finally { this.busy = false }
  }
  private async apply(): Promise<void> {
    this.busy = true
    try { await AudioEffectService.apply(this.draft) } catch (error) { this.tip(error) }
    finally { this.busy = false }
  }
  private async saveCustom(update: boolean): Promise<void> {
    this.busy = true
    try {
      await AudioEffectService.saveCustom(this.name, this.draft, update ? this.state.selectedId : '')
      this.category = '自定义'
    } catch (error) { this.tip(error) }
    finally { this.busy = false }
  }
  private async remove(id: string): Promise<void> {
    this.busy = true
    try { await AudioEffectService.deleteCustom(id) } catch (error) { this.tip(error) }
    finally { this.busy = false }
  }
  private setBand(index: number, value: number): void {
    const next = AudioEffectConfig.normalize(this.draft)
    next.gains = next.gains.map((gain: number, at: number) => at === index ? Math.round(value) : gain)
    this.draft = next; this.dirty = true
  }
  private setNumber(key: string, value: number): void {
    const next = AudioEffectConfig.normalize(this.draft)
    switch (key) {
      case 'vocalMix': next.vocalMix = value; break
      case 'pitch': next.pitch = value; break
      case 'tempo': next.tempo = value; break
      case 'voicePitch': next.voicePitch = value; break
      case 'gender': next.gender = value; break
      case 'direction': next.direction = value; break
      case 'x': next.x = value; break
      case 'y': next.y = value; break
      case 'z': next.z = value; break
      case 'radius': next.radius = value; break
      case 'angle': next.angle = value; break
      case 'rotationTime': next.rotationTime = value; break
    }
    this.draft = AudioEffectConfig.normalize(next); this.dirty = true
  }
  private async chooseMix(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    try {
      const uris = await new picker.AudioViewPicker(context).select({ maxSelectNumber: 1 })
      if (!uris.length) { return }
      this.busy = true
      await AudioEffectService.setMixSource(context, uris[0])
    } catch (error) { this.tip(error) }
    finally { this.busy = false }
  }

  // ---------------------------------------------------------------- 网格布局

  private presets(): AudioEffectPreset[] {
    return AudioEffectService.catalog().filter((item: AudioEffectPreset) => item.category === this.category)
  }

  private updateColumns(width: number): void {
    const next = Responsive.columns(width, 2, 3, 5)
    if (next !== this.columns) { this.columns = next }
  }

  private template(): string { return Responsive.waterFlowColumns(this.columns) }

  private gridHeight(): number {
    const rows = Math.max(1, Math.ceil(this.presets().length / this.columns))
    return rows * EFFECT_CARD_HEIGHT + (rows - 1) * EFFECT_CARD_GAP
  }

  private status(item: AudioEffectPreset): string {
    if (!this.supported.includes(item.config.nodeType)) { return '当前设备不可用' }
    return this.state.selectedId === item.id ? '当前选用' : '点击选用'
  }

  @Builder
  private PresetCard(item: AudioEffectPreset) {
    Column({ space: 4 }) {
      Row() {
        SymbolGlyph($r('sys.symbol.waveform')).fontSize(19)
          .fontColor([this.state.selectedId === item.id ? TC.accent() : TC.textSecondary()])
        Blank()
        if (item.id.startsWith('custom-')) {
          SymbolGlyph($r('sys.symbol.trash')).fontSize(15).fontColor([TC.textTertiary()])
            .onClick(() => this.remove(item.id))
        } else if (this.state.selectedId === item.id) {
          SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(15).fontColor([TC.accent()])
        }
      }.width('100%')
      Text(item.title).fontSize(12).fontWeight(FontWeight.Medium).fontColor(TC.textPrimary())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      Text(this.status(item)).fontSize(9).fontColor(TC.textSecondary())
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
    }
    .width('100%').height(EFFECT_CARD_HEIGHT).padding({ left: 11, right: 11, top: 9, bottom: 9 })
    .alignItems(HorizontalAlign.Start)
    .borderRadius(14)
    .backgroundColor(this.state.selectedId === item.id ? TC.accentContainer() : TC.surfaceCard())
    .enabled(!this.busy)
    .opacity(this.supported.includes(item.config.nodeType) ? 1 : 0.5)
    .onClick(() => { if (this.supported.includes(item.config.nodeType)) { this.select(item.id) } })
  }

  @Builder
  private CategoryChip(category: string) {
    Text(category).fontSize(12)
      .fontColor(this.category === category ? TC.textOnAccent() : TC.textSecondary())
      .fontWeight(this.category === category ? FontWeight.Medium : FontWeight.Normal)
      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .backgroundColor(this.category === category ? TC.accent() : TC.chipBackground())
      .borderRadius(14)
      .margin({ right: 8, bottom: 8 })
      .onClick(() => this.category = category)
  }

  @Builder
  private NumberEditor(title: string, key: string, value: number, min: number, max: number, step: number, unit: string = '', immediate: boolean = false) {
    Column({ space: 3 }) {
      Row() {
        Text(title).fontSize(14).fontColor(TC.textPrimary()).layoutWeight(1)
        Text(unit === '%' ? Math.round(value * 100) + '%' : value.toFixed(step < 1 ? 2 : 0) + unit).fontSize(13).fontColor(TC.accent())
      }.width('100%')
      Slider({ value: value, min: min, max: max, step: step }).width('100%').selectedColor(TC.accent())
        .onChange((next: number, mode: SliderChangeMode) => {
          this.setNumber(key, next)
          if (immediate && mode === SliderChangeMode.End) { this.apply() }
        })
    }.width('100%')
  }

  @Builder
  private Equalizer() {
    Column({ space: 12 }) {
      Row() {
        Text('十频段均衡器').fontSize(17).fontWeight(FontWeight.Medium).fontColor(TC.textPrimary()).layoutWeight(1)
        Text('+12 至 −12 dB').fontSize(12).fontColor(TC.textSecondary())
      }.width('100%')
      Row() {
        ForEach(EFFECT_EQ_BANDS, (band: string, index: number) => {
          Column({ space: 5 }) {
            Text((this.draft.gains[index] > 0 ? '+' : '') + this.draft.gains[index]).fontSize(10).fontColor(TC.accent())
            Slider({ value: this.draft.gains[index], min: -12, max: 12, step: 1, direction: Axis.Vertical, reverse: true })
              .width(24).height(160).selectedColor(TC.accent()).trackColor(TC.divider()).blockSize({ width: 16, height: 16 })
              .onChange((value: number) => this.setBand(index, value))
            Text(band).fontSize(9).fontColor(TC.textSecondary())
          }.layoutWeight(1)
        }, (band: string) => band)
      }.width('100%')
      Button('全部归零').fontSize(13).backgroundColor(TC.surfaceRaised()).fontColor(TC.textPrimary())
        .onClick(() => { const next = AudioEffectConfig.normalize(this.draft); next.gains = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]; this.draft = next; this.dirty = true })
    }.width('100%')
  }

  @Builder
  private Editor() {
    Column({ space: 14 }) {
      if (this.draft.nodeType === 201) { this.Equalizer() }
      else if (this.draft.nodeType === 204) {
        Text('音源分离').fontSize(17).fontWeight(FontWeight.Medium).fontColor(TC.textPrimary()).width('100%')
        this.NumberEditor('人声比例', 'vocalMix', this.draft.vocalMix, 0, 1, 0.01, '%', true)
        Row() { Text('纯伴奏').fontSize(12).fontColor(TC.textSecondary()); Blank(); Text('纯人声').fontSize(12).fontColor(TC.textSecondary()) }.width('100%')
      } else if (this.draft.nodeType === 207) {
        Text('音频混音').fontSize(17).fontColor(TC.textPrimary()).width('100%')
        Text(this.state.mixName || '默认使用延迟叠加效果，也可选择另一段音频').fontSize(12).fontColor(TC.textSecondary()).width('100%').maxLines(2)
        Row({ space: 10 }) {
          Button('选择混音音频').fontSize(12).height(34).backgroundColor(TC.accent()).onClick(() => this.chooseMix())
          if (this.state.mixPath) { Button('移除').fontSize(12).height(34).onClick(() => AudioEffectService.clearMixSource().catch((error: Error) => this.tip(error))) }
        }
        this.NumberEditor('原曲比例', 'vocalMix', this.draft.vocalMix, 0, 1, 0.01, '%', true)
      } else if (this.draft.nodeType === 208) {
        if (this.draft.variant !== 2) {
          this.NumberEditor('左右位置', 'x', this.draft.x, -5, 5, 0.1, ' m')
          this.NumberEditor('上下位置', 'y', this.draft.y, -5, 5, 0.1, ' m')
          this.NumberEditor('前后位置', 'z', this.draft.z, -5, 5, 0.1, ' m')
        }
        if (this.draft.variant === 1) {
          this.NumberEditor('环绕周期', 'rotationTime', this.draft.rotationTime, 2, 40, 1, ' 秒')
          Row({ space: 10 }) {
            Button('顺时针').fontSize(12).height(34).backgroundColor(this.draft.direction === 1 ? TC.accent() : TC.surfaceRaised()).onClick(() => this.setNumber('direction', 1))
            Button('逆时针').fontSize(12).height(34).backgroundColor(this.draft.direction === 0 ? TC.accent() : TC.surfaceRaised()).onClick(() => this.setNumber('direction', 0))
          }
        } else if (this.draft.variant === 2) {
          this.NumberEditor('扩展半径', 'radius', this.draft.radius, 1, 5, 0.1, ' m')
          this.NumberEditor('扩展角度', 'angle', this.draft.angle, 1, 359, 1, '°')
        }
      } else if (this.draft.nodeType === 209) {
        Text('原始人声').fontSize(14).fontColor(TC.textPrimary()).width('100%')
        Row({ space: 10 }) {
          Button('女声').fontSize(12).height(34).backgroundColor(this.draft.gender === 1 ? TC.accent() : TC.surfaceRaised()).onClick(() => this.setNumber('gender', 1))
          Button('男声').fontSize(12).height(34).backgroundColor(this.draft.gender === 2 ? TC.accent() : TC.surfaceRaised()).onClick(() => this.setNumber('gender', 2))
        }
        this.NumberEditor('自定义音高', 'voicePitch', this.draft.voicePitch === 0 ? 1 : this.draft.voicePitch, 0.3, 3, 0.1, '×')
        Button(this.draft.voicePitch === 0 ? '已使用自动音高' : '恢复自动音高').fontSize(12).height(34).onClick(() => this.setNumber('voicePitch', 0))
      } else if (this.draft.nodeType === 211) {
        this.NumberEditor('节奏', 'tempo', this.draft.tempo, 0.5, 10, 0.1, '×')
        this.NumberEditor('音高', 'pitch', this.draft.pitch, 0.1, 5, 0.1, '×')
      }
      if (this.dirty) {
        Button('应用调整').width('100%').height(38).fontSize(13).backgroundColor(TC.accent()).enabled(!this.busy).onClick(() => this.apply())
      }
      Row({ space: 8 }) {
        TextInput({ text: this.name, placeholder: '为自定义音效取个名字' }).layoutWeight(1).height(38).fontSize(13).fontColor(TC.textPrimary())
          .backgroundColor(TC.surfaceInset()).maxLength(40).onChange((value: string) => this.name = value)
        Button('保存').fontSize(12).height(38).backgroundColor(TC.accent()).enabled(!this.busy).onClick(() => this.saveCustom(false))
        if (this.state.selectedId.startsWith('custom-')) {
          Button('更新').fontSize(12).height(38).enabled(!this.busy).onClick(() => this.saveCustom(true))
        }
      }.width('100%')
    }.width('100%').padding(16).backgroundColor(TC.surfaceCard()).borderRadius(18)
  }

  build() {
    NavDestination() {
      Stack() {
        SkinBackdrop()
        Column({ space: 10 }) {
          Row({ space: 12 }) {
            SymbolGlyph($r('sys.symbol.chevron_left')).fontSize(24).fontColor([TC.textPrimary()])
              .width(36).height(40).onClick(() => this.pageStack.pop())
            Text('音效中心').fontSize(20).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary()).layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.state.enabled }).selectedColor(TC.accent()).enabled(!this.busy)
              .onChange((enabled: boolean) => this.enable(enabled))
          }.width('100%').height(54).padding({ left: 14, right: 16 }).margin({ top: this.topAvoidHeight })
          Row() {
            Text(this.state.enabled ? '已选用：' + this.selectedTitle() : '音效已关闭').fontSize(13).fontColor(TC.textPrimary()).layoutWeight(1)
            if (this.processing) { LoadingProgress().width(20).height(20).color(TC.accent()) }
          }.width('100%').padding({ left: 16, right: 16 })
          if (this.processing) {
            Text('正在准备音效，完成后继续播放').fontSize(11).fontColor(TC.textSecondary()).width('100%').padding({ left: 16 })
          }
          if (this.errorMessage) {
            Text(this.errorMessage).fontSize(11).fontColor(TC.accent()).width('100%').padding({ left: 16, right: 16 })
          }
          Scroll() {
            Column({ space: 14 }) {
              Flex({ wrap: FlexWrap.Wrap }) {
                ForEach(this.categories, (category: string) => {
                  this.CategoryChip(category)
                }, (category: string) => category)
              }.width('100%')

              Grid() {
                ForEach(this.presets(), (item: AudioEffectPreset) => {
                  GridItem() { this.PresetCard(item) }
                    .width('100%').height(EFFECT_CARD_HEIGHT)
                }, (item: AudioEffectPreset) => item.id)
              }
              .columnsTemplate(this.template())
              .columnsGap(EFFECT_CARD_GAP)
              .rowsGap(EFFECT_CARD_GAP)
              .width('100%')
              .height(this.gridHeight())
              .scrollBar(BarState.Off)

              if (this.category === '自定义' && !this.state.custom.length) {
                Text('调节下方参数后，保存你的第一款音效').fontSize(12).fontColor(TC.textSecondary()).width('100%')
              }
              this.Editor()
              Text('音效处理输出为 48 kHz / 16 bit 双声道。关闭音效可恢复歌曲的原始音质。')
                .fontSize(10).fontColor(TC.textSecondary()).width('100%')
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 32 })
            .onAreaChange((_oldArea: Area, area: Area) => this.updateColumns(Number(area.width)))
          }.width('100%').layoutWeight(1).scrollBar(BarState.Off)
        }.width('100%').height('100%')
      }.width('100%').height('100%').backgroundColor(TC.pageBackground())
    }.hideTitleBar(true)
  }
}
