import { FmQuickScene } from '../services/FmRoamingApi'
import { fmSceneIcon } from './FmSceneIcon'

let roamingStorage = new LocalStorage()

@Entry(roamingStorage)
@Component
struct RoamingCard {
  @LocalStorageProp('songName') songName: string = '开启私人漫游'
  @LocalStorageProp('artist') artist: string = '听见适合你的音乐'
  @LocalStorageProp('songId') songId: string = ''
  @LocalStorageProp('cover') cover: string = ''
  @LocalStorageProp('isPlaying') isPlaying: boolean = false
  @LocalStorageProp('liked') liked: boolean = false
  @LocalStorageProp('fmModeTitle') fmModeTitle: string = '默认模式'
  @LocalStorageProp('fmMode') fmMode: string = 'DEFAULT'
  @LocalStorageProp('fmSubmode') fmSubmode: string = ''
  @LocalStorageProp('fmQuickScenes') fmQuickScenes: FmQuickScene[] = [
    { title: '伤感', submode: 'NIGHT_EMO' }, { title: '助眠', submode: 'SLEEP_HELP' },
    { title: '运动', submode: 'EXERCISE' }, { title: '通勤', submode: 'COMMUTE' }
  ]
  private actionSeq: number = 0

  private control(action: string): void {
    const requestId = `${Date.now()}-${++this.actionSeq}-${action}`
    postCardAction(this, { action: 'message', params: {
      musicCardAction: action, musicCardSongId: this.songId, requestId: requestId
    } })
    postCardAction(this, { action: 'call', abilityName: 'EntryAbility', params: {
      method: 'musicCardControl', musicCardAction: action, musicCardSongId: this.songId, requestId: requestId
    } })
  }

  private open(): void {
    postCardAction(this, { action: 'router', abilityName: 'EntryAbility', params: {
      musicCardAction: this.isPlaying ? '' : 'roaming_toggle', musicCardSongId: this.songId,
      requestId: `${Date.now()}-${++this.actionSeq}-roaming`, shortcutAction: 'open_player'
    } })
  }

  /** 场景图标走打包进 app.media 的两套 PNG（白色选中 / 灰色未选中）。 */
  private sceneIcon(scene: FmQuickScene): Resource {
    const active = this.fmMode === 'SCENE_RCMD' && this.fmSubmode === scene.submode
    return fmSceneIcon(scene.title, scene.submode, active)
  }

  @Builder
  private Mode(icon: Resource, title: string, submode: string) {
    Column({ space: 5 }) {
      Image(icon).width(24).height(24).objectFit(ImageFit.Contain)
      Text(title).fontSize(11).fontWeight(this.fmMode === 'SCENE_RCMD' && this.fmSubmode === submode ? FontWeight.Bold : FontWeight.Regular)
        .fontColor(this.fmMode === 'SCENE_RCMD' && this.fmSubmode === submode ? '#ffffff' : '#bfc0c8')
    }.layoutWeight(1).height('100%').justifyContent(FlexAlign.Center)
      .onClick(() => this.control(`fm:SCENE_RCMD:${submode}`))
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Row({ space: 10 }) {
          if (this.cover) {
            Image(this.cover).width(50).height(50).objectFit(ImageFit.Cover).borderRadius(6)
          } else {
            Stack() {
              Column().width(50).height(50).backgroundColor('#6f7180').borderRadius(6)
              Image($r('app.media.ic_recommend')).width(26).height(26)
                .objectFit(ImageFit.Contain).fillColor('#ffffff')
            }.width(50).height(50)
          }
          Column({ space: 5 }) {
            Text(`私人漫游 · ${this.fmModeTitle}`).fontSize(10).fontColor('#c9cad1').width('100%')
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.songName).fontSize(15).fontWeight(FontWeight.Bold).fontColor('#ffffff').width('100%')
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(this.artist).fontSize(10).fontColor('#c9cad1').width('100%').maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        }.layoutWeight(1).onClick(() => this.open())
        SymbolGlyph(this.liked ? $r('sys.symbol.heart_fill') : $r('sys.symbol.heart')).fontSize(25)
          .fontColor([this.liked ? '#ff4058' : '#ffffff']).width(30).height(38).onClick(() => this.control('roaming_like'))
        SymbolGlyph(this.isPlaying ? $r('sys.symbol.pause_fill') : $r('sys.symbol.play_fill')).fontSize(25)
          .fontColor(['#ffffff']).width(30).height(38).onClick(() => this.control('roaming_toggle'))
      }.width('100%').layoutWeight(1).padding({ left: 15, right: 15, top: 9, bottom: 9 })
      Divider().color('#72737e').opacity(0.5)
      Row() {
        ForEach(this.fmQuickScenes, (scene: FmQuickScene) => {
          this.Mode(this.sceneIcon(scene), scene.title, scene.submode)
        }, (scene: FmQuickScene) => scene.submode)
      }.width('100%').height(60).backgroundColor('rgba(255,255,255,0.05)')
    }.width('100%').height('100%').backgroundColor('#555764').clip(true)
  }
}
