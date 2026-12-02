import { SheetSkinFrame } from '../components/SheetSkin'
import { SkinBackdrop } from '../components/SkinBackdrop'
import {
  ApiParam,
  ApiPlaylist,
  ApiSong,
  DjRadioItem,
  LikeListResponse,
  mapApiSong,
  SearchMvItem,
  SearchResponse,
  SharePageParam,
  ShareResourceResponse,
  SongDetailResponse
} from '../models/api'
import { ApiClient } from '../services/ApiClient'
import { AuthStore } from '../stores/AuthStore'
import { TC } from '../services/ThemeColors'
import { isShareableResource, kindOf, shareTypeOf } from '../services/ShareResourceType'

export interface PublishEventPageParam {
  onPublished?: () => void
  /** 从分享面板「动态分享」进入时预置的资源（歌曲/歌单/MV/播客/节目/专辑）。 */
  resource?: SharePageParam
}

/** 随笔记附带的资源。id 为空表示没有附件。 */
interface PublishAttach {
  id: string
  type: string
  kind: string
  name: string
  subtitle: string
  image: string
}

interface PublishPickItem {
  id: string
  type: string
  kind: string
  name: string
  subtitle: string
  image: string
}

interface PublishPickTab {
  key: string
  label: string
}

interface MentionUser {
  uid: string
  nickname: string
}

/** /get/userids 的返回：昵称 → uid。 */
interface UserIdsResponse {
  code: number
  nicknames?: Record<string, number>
}

/** 服务端 /share/resource 的 140 字限制（含 @昵称），按接口文档截断。 */
const PUBLISH_LIMIT: number = 140

const PICK_TABS: PublishPickTab[] = [
  { key: 'song', label: '单曲' },
  { key: 'playlist', label: '歌单' },
  { key: 'mv', label: 'MV' },
  { key: 'djradio', label: '播客' }
]

function emptyAttach(): PublishAttach {
  return { id: '', type: '', kind: '', name: '', subtitle: '', image: '' }
}

@Component
export struct PublishEventPage {
  @StorageProp('skinVersion') skinVersionObs: number = 0
  @Consume('pageStack') pageStack: NavPathStack
  @Consume('topAvoidHeight') topAvoidHeight: number
  @Consume('authStore') authStore: AuthStore
  pageParam: PublishEventPageParam = {}

  @State content: string = ''
  @State attach: PublishAttach = emptyAttach()
  @State publishing: boolean = false
  @State message: string = ''

  /** '' | 'pick' | 'mention'：同一个半模态按类型换内容，避免重复 bindSheet。 */
  @State activeSheet: string = ''
  private inputController: TextAreaController = new TextAreaController()

  // ---- 资源选择 ----
  @State pickTab: string = 'song'
  @State pickKeyword: string = ''
  @State pickLoading: boolean = false
  @State pickMessage: string = ''
  @State pickItems: PublishPickItem[] = []
  @State likedItems: PublishPickItem[] = []
  @State likedLoading: boolean = false
  private likedLoaded: boolean = false
  private pickToken: number = 0

  // ---- @ 提及 ----
  @State mentionKeyword: string = ''
  @State mentionLoading: boolean = false
  @State mentionMessage: string = ''
  @State mentionResults: MentionUser[] = []
  /** 正文里最后一个 @ 的下标；插入昵称时从它开始替换。 */
  private mentionAnchor: number = -1
  private mentionToken: number = 0

  aboutToAppear(): void {
    if (!this.authStore.loggedIn) {
      this.pageStack.replacePathByName('LoginPage', null)
      return
    }
    const resource = this.pageParam.resource
    if (resource && resource.id.length > 0 && isShareableResource(resource.type)) {
      const prefill: PublishAttach = {
        id: resource.id, type: resource.type, kind: kindOf(resource.type),
        name: resource.name, subtitle: resource.author || '', image: resource.img
      }
      this.attach = prefill
    }
  }

  private canPublish(): boolean {
    return !this.publishing && (this.content.trim().length > 0 || this.attach.id.length > 0)
  }

  private openSheet(kind: string): void {
    this.activeSheet = kind
  }

  private closeSheet(): void {
    this.activeSheet = ''
  }

  // ---------------- 正文输入 + @ 提及 ----------------

  private handleInput(value: string): void {
    if (value === this.content) { return }
    const limited = value.length > PUBLISH_LIMIT ? value.substring(0, PUBLISH_LIMIT) : value
    const grew = limited.length > this.content.length
    this.content = limited
    // 只在"刚敲下 @"时唤起半模态；程序化插入昵称不会带 @ 结尾
    if (grew && limited.endsWith('@')) {
      this.mentionAnchor = limited.length - 1
      this.mentionKeyword = ''
      this.mentionResults = []
      this.mentionMessage = ''
      this.openSheet('mention')
      setTimeout(() => {
        try { this.getUIContext().getFocusController().requestFocus('publish_mention_input') } catch (_error) {}
      }, 180)
    }
  }

  private startMention(): void {
    if (this.content.length >= PUBLISH_LIMIT) { return }
    const separator = this.content.length === 0 || this.content.endsWith(' ') ? '' : ' '
    const next = `${this.content}${separator}@`
    if (next.length > PUBLISH_LIMIT) { return }
    this.content = next
    this.mentionAnchor = next.length - 1
    this.mentionKeyword = ''
    this.mentionResults = []
    this.mentionMessage = ''
    this.openSheet('mention')
    setTimeout(() => {
      try { this.getUIContext().getFocusController().requestFocus('publish_mention_input') } catch (_error) {}
    }, 180)
  }

  private async searchMentions(): Promise<void> {
    const keyword = this.mentionKeyword.trim()
    if (keyword.length === 0) {
      this.mentionResults = []
      this.mentionMessage = ''
      return
    }
    const token = ++this.mentionToken
    this.mentionLoading = true
    this.mentionMessage = ''
    try {
      const response = await ApiClient.get<UserIdsResponse>('/get/userids', [
        { key: 'nicknames', value: keyword },
        { key: 'timestamp', value: Date.now().toString() }
      ])
      if (token !== this.mentionToken) { return }
      const map: Record<string, number> = response.nicknames || {}
      const results: MentionUser[] = []
      Object.keys(map).forEach((name: string) => {
        const uid = map[name]
        if (uid && uid > 0) { results.push({ uid: uid.toString(), nickname: name }) }
      })
      this.mentionResults = results.slice(0, 12)
      if (this.mentionResults.length === 0) {
        this.mentionMessage = `没有找到昵称包含「${keyword}」的用户`
      }
    } catch (error) {
      if (token !== this.mentionToken) { return }
      this.mentionResults = []
      this.mentionMessage = error instanceof Error ? error.message : '用户搜索失败'
    } finally {
      if (token === this.mentionToken) { this.mentionLoading = false }
    }
  }

  private insertMention(user: MentionUser): void {
    const anchor = this.mentionAnchor >= 0 && this.mentionAnchor <= this.content.length ?
      this.mentionAnchor : this.content.length
    const head = this.content.substring(0, anchor)
    let next = `${head}@${user.nickname} `
    if (next.length > PUBLISH_LIMIT) { next = next.substring(0, PUBLISH_LIMIT) }
    this.content = next
    this.mentionAnchor = -1
    this.mentionKeyword = ''
    this.mentionResults = []
    this.closeSheet()
    this.inputController.caretPosition(next.length)
  }

  // ---------------- 附件选择 ----------------

  private openPick(): void {
    this.pickKeyword = ''
    this.pickItems = []
    this.pickMessage = ''
    this.openSheet('pick')
    if (this.pickTab === 'song') { this.loadLiked() }
  }

  private switchPickTab(key: string): void {
    if (this.pickTab === key) { return }
    this.pickTab = key
    this.pickKeyword = ''
    this.pickItems = []
    this.pickMessage = ''
    if (key === 'song') {
      this.loadLiked()
    } else {
      this.pickMessage = `输入关键词搜索${key === 'playlist' ? '歌单' : key === 'mv' ? ' MV' : '播客'}`
    }
  }

  /** 没有关键词时默认给「我喜欢的音乐」，省掉一次输入。 */
  private async loadLiked(): Promise<void> {
    if (this.likedLoaded || this.likedLoading) { return }
    if (!this.authStore.loggedIn || this.authStore.userId.length === 0) {
      this.pickMessage = '登录后可以直接从「我喜欢的音乐」里挑'
      return
    }
    this.likedLoading = true
    try {
      const likeResponse = await ApiClient.get<LikeListResponse>('/likelist', [
        { key: 'uid', value: this.authStore.userId }
      ])
      if (likeResponse.code === 200 && likeResponse.ids.length > 0) {
        const ids = likeResponse.ids.slice(0, 40)
        const detailResponse = await ApiClient.get<SongDetailResponse>('/song/detail', [
          { key: 'ids', value: ids.join(',') }
        ])
        if (detailResponse.code === 200) {
          this.likedItems = (detailResponse.songs || []).map((song: ApiSong) => {
            const item = mapApiSong(song)
            const pick: PublishPickItem = { id: item.id, type: 'song', kind: '单曲',
              name: item.name, subtitle: item.author, image: item.img }
            return pick
          })
          this.likedLoaded = true
        }
      }
      if (this.likedItems.length === 0) {
        this.pickMessage = '还没有喜欢的歌曲，直接搜索添加吧'
      }
    } catch (error) {
      this.pickMessage = error instanceof Error ? error.message : '喜欢的歌曲加载失败'
    } finally {
      this.likedLoading = false
    }
  }

  private searchTypeCode(): string {
    if (this.pickTab === 'playlist') { return '1000' }
    if (this.pickTab === 'mv') { return '1004' }
    if (this.pickTab === 'djradio') { return '1009' }
    return '1'
  }

  private async searchPick(): Promise<void> {
    const keyword = this.pickKeyword.trim()
    if (keyword.length === 0) {
      this.pickItems = []
      this.pickMessage = ''
      if (this.pickTab === 'song') { this.loadLiked() }
      return
    }
    if (this.pickLoading) { return }
    const token = ++this.pickToken
    this.pickLoading = true
    this.pickMessage = ''
    this.pickItems = []
    try {
      const response = await ApiClient.get<SearchResponse>('/search', [
        { key: 'keywords', value: keyword },
        { key: 'type', value: this.searchTypeCode() },
        { key: 'limit', value: '30' },
        { key: 'timestamp', value: Date.now().toString() }
      ])
      if (token !== this.pickToken) { return }
      if (response.code === 200 && response.result) {
        this.pickItems = this.mapPick(response)
      }
      if (this.pickItems.length === 0) { this.pickMessage = '没有找到相关内容' }
    } catch (error) {
      if (token !== this.pickToken) { return }
      this.pickMessage = error instanceof Error ? error.message : '搜索失败'
    } finally {
      if (token === this.pickToken) { this.pickLoading = false }
    }
  }

  private mapPick(response: SearchResponse): PublishPickItem[] {
    const items: PublishPickItem[] = []
    const result = response.result
    if (!result) { return items }
    if (this.pickTab === 'song') {
      (result.songs || []).forEach((song: ApiSong) => {
        const item = mapApiSong(song)
        const pick: PublishPickItem = { id: item.id, type: 'song', kind: '单曲',
          name: item.name, subtitle: item.author, image: item.img }
        items.push(pick)
      })
    } else if (this.pickTab === 'playlist') {
      (result.playlists || []).forEach((playlist: ApiPlaylist) => {
        const pick: PublishPickItem = { id: playlist.id.toString(), type: 'playlist', kind: '歌单',
          name: playlist.name, subtitle: playlist.creator?.nickname || '',
          image: playlist.coverImgUrl || playlist.picUrl || '' }
        items.push(pick)
      })
    } else if (this.pickTab === 'mv') {
      (result.mvs || []).forEach((mv: SearchMvItem) => {
        const pick: PublishPickItem = { id: mv.id.toString(), type: 'mv', kind: 'MV',
          name: mv.name, subtitle: mv.artistName || '', image: mv.cover || '' }
        items.push(pick)
      })
    } else {
      (result.djRadios || []).forEach((radio: DjRadioItem) => {
        const pick: PublishPickItem = { id: radio.id.toString(), type: 'djradio', kind: '播客',
          name: radio.name, subtitle: radio.dj?.nickname || radio.creator?.nickname || '',
          image: radio.picUrl || '' }
        items.push(pick)
      })
    }
    return items
  }

  private selectPick(item: PublishPickItem): void {
    const picked: PublishAttach = { id: item.id, type: item.type, kind: item.kind,
      name: item.name, subtitle: item.subtitle, image: item.image }
    this.attach = picked
    this.closeSheet()
  }

  private clearAttach(): void {
    this.attach = emptyAttach()
  }

  // ---------------- 发布 ----------------

  private async publish(): Promise<void> {
    if (!this.canPublish()) { return }
    if (!this.authStore.loggedIn) {
      this.pageStack.pushPathByName('LoginPage', null)
      return
    }
    this.publishing = true
    this.message = ''
    const account = this.authStore.userId
    try {
      const params: ApiParam[] = [
        { key: 'msg', value: this.content.trim() },
        { key: 'timestamp', value: Date.now().toString() }
      ]
      if (this.attach.id.length > 0) {
        params.push({ key: 'type', value: shareTypeOf(this.attach.type) })
        params.push({ key: 'id', value: this.attach.id })
      } else {
        // 纯文本动态必须显式 noresource，否则服务端按 song 解析缺 id 会失败
        params.push({ key: 'type', value: 'noresource' })
      }
      const response = await ApiClient.get<ShareResourceResponse>('/share/resource', params)
      if (account !== this.authStore.userId) { return }
      if (response.code !== 200) { throw new Error(response.message || '笔记发布失败') }
      this.pageParam.onPublished?.()
      this.pageStack.pop()
    } catch (error) {
      this.message = error instanceof Error ? error.message : '笔记发布失败'
    } finally {
      this.publishing = false
    }
  }

  // ---------------- UI ----------------

  @Builder
  private ToolChip(icon: Resource, label: string, action: () => void) {
    Row({ space: 6 }) {
      SymbolGlyph(icon).fontSize(16).fontColor([TC.textBody()])
      Text(label).fontSize(12).fontColor(TC.textBody())
    }
    .height(36).padding({ left: 14, right: 14 })
    .backgroundColor(TC.surfaceInset()).borderRadius(18)
    .onClick(action)
  }

  @Builder
  private AtChip(action: () => void) {
    Row({ space: 5 }) {
      Text('@').fontSize(16).fontWeight(FontWeight.Bold).fontColor(TC.textBody())
      Text('提到').fontSize(12).fontColor(TC.textBody())
    }
    .height(36).padding({ left: 14, right: 14 })
    .backgroundColor(TC.surfaceInset()).borderRadius(18)
    .onClick(action)
  }

  @Builder
  private Avatar() {
    if (this.authStore.avatarUrl.length > 0) {
      Image(this.authStore.avatarUrl).width(40).height(40).borderRadius(20).objectFit(ImageFit.Cover)
    } else {
      Stack({ alignContent: Alignment.Center }) {
        Column().width(40).height(40).borderRadius(20).backgroundColor(TC.surfaceInset())
        SymbolGlyph($r('sys.symbol.person_fill')).fontSize(20).fontColor([TC.textQuaternary()])
      }.width(40).height(40)
    }
  }

  @Builder
  private AttachCard() {
    Row({ space: 12 }) {
      if (this.attach.image.length > 0) {
        Image(this.attach.image).width(58).height(58).borderRadius(16).objectFit(ImageFit.Cover)
      } else {
        Stack({ alignContent: Alignment.Center }) {
          Column().width(58).height(58).borderRadius(16).backgroundColor(TC.surfaceRaised())
          SymbolGlyph($r('sys.symbol.music')).fontSize(24).fontColor([TC.textTertiary()])
        }.width(58).height(58)
      }
      Column({ space: 5 }) {
        Text(this.attach.kind).fontSize(9).fontColor(TC.textOnAccent())
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .backgroundColor(TC.accent()).borderRadius(9)
        Text(this.attach.name).width('100%').fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor(TC.textPrimary()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.attach.subtitle.length > 0) {
          Text(this.attach.subtitle).width('100%').fontSize(10).fontColor(TC.textTertiary()).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      SymbolGlyph($r('sys.symbol.xmark_circle_fill')).fontSize(22).fontColor([TC.textQuaternary()])
        .padding(4).onClick(() => this.clearAttach())
    }
    .width('100%').padding(12).backgroundColor(TC.surfaceInset()).borderRadius(22)
  }

  @Builder
  private EmptyAttachTile() {
    Row({ space: 12 }) {
      Stack({ alignContent: Alignment.Center }) {
        Column().width(44).height(44).borderRadius(22).backgroundColor(TC.accentContainer())
        SymbolGlyph($r('sys.symbol.plus')).fontSize(20).fontColor([TC.accentSoft()])
      }.width(44).height(44)
      Column({ space: 4 }) {
        Text('添加歌曲、歌单、MV 或播客').fontSize(13).fontWeight(FontWeight.Medium).fontColor(TC.textBody())
        Text('随笔记一起分享，也可以只发文字').fontSize(10).fontColor(TC.textTertiary())
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(16).fontColor([TC.textQuaternary()])
    }
    .width('100%').padding({ left: 14, right: 14, top: 13, bottom: 13 })
    .border({ width: 1, color: TC.borderSubtle(), style: BorderStyle.Dashed, radius: 22 })
    .onClick(() => this.openPick())
  }

  @Builder
  private PickRow(item: PublishPickItem) {
    Row({ space: 11 }) {
      Image(item.image).width(50).height(50).borderRadius(15).objectFit(ImageFit.Cover)
      Column({ space: 4 }) {
        Text(item.name).width('100%').fontSize(13).fontWeight(FontWeight.Medium).fontColor(TC.textBody())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(item.subtitle.length > 0 ? item.subtitle : item.kind).width('100%').fontSize(10)
          .fontColor(TC.textTertiary()).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.attach.id === item.id) {
        SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(21).fontColor([TC.accent()])
      } else {
        Text(item.kind).fontSize(10).fontColor(TC.accentSoft())
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .backgroundColor(TC.accentContainer()).borderRadius(10)
      }
    }
    .width('100%').padding(9).backgroundColor(TC.surfaceCardAlt()).borderRadius(20)
    .onClick(() => this.selectPick(item))
  }

  @Builder
  private MentionRow(user: MentionUser) {
    Row({ space: 11 }) {
      Stack({ alignContent: Alignment.Center }) {
        Column().width(40).height(40).borderRadius(20).backgroundColor(TC.accentContainer())
        Text(user.nickname.substring(0, 1)).fontSize(15).fontWeight(FontWeight.Bold).fontColor(TC.accentSoft())
      }.width(40).height(40)
      Column({ space: 3 }) {
        Text(user.nickname).width('100%').fontSize(13).fontWeight(FontWeight.Medium).fontColor(TC.textBody())
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`用户 ID ${user.uid}`).fontSize(10).fontColor(TC.textTertiary())
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text('@ TA').fontSize(11).fontColor(TC.textOnAccent())
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .backgroundColor(TC.accent()).borderRadius(14)
    }
    .width('100%').padding(9).backgroundColor(TC.surfaceCardAlt()).borderRadius(20)
    .onClick(() => this.insertMention(user))
  }

  @Builder
  private SheetHeader(title: string, subtitle: string) {
    Row() {
      Column({ space: 4 }) {
        Text(title).fontSize(18).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary())
        Text(subtitle).fontSize(10).fontColor(TC.textTertiary())
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Stack({ alignContent: Alignment.Center }) {
        Column().width(30).height(30).borderRadius(15).backgroundColor(TC.surfaceInset())
        SymbolGlyph($r('sys.symbol.xmark')).fontSize(15).fontColor([TC.textSecondary()])
      }.width(30).height(30).onClick(() => this.closeSheet())
    }.width('100%')
  }

  @Builder
  private PickSheet() {
    Column({ space: 12 }) {
      this.SheetHeader('添加内容', '选中的内容会随笔记一起发到动态')

      Row({ space: 8 }) {
        ForEach(PICK_TABS, (tab: PublishPickTab) => {
          Text(tab.label).fontSize(12)
            .fontWeight(this.pickTab === tab.key ? FontWeight.Bold : FontWeight.Regular)
            .fontColor(this.pickTab === tab.key ? TC.textOnAccent() : TC.textSecondary())
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .backgroundColor(this.pickTab === tab.key ? TC.accent() : TC.chipBackground())
            .borderRadius(16)
            .onClick(() => this.switchPickTab(tab.key))
        }, (tab: PublishPickTab) => tab.key)
      }.width('100%')

      Row({ space: 8 }) {
        TextInput({ text: this.pickKeyword, placeholder: '搜索歌曲名、歌手或歌单' })
          .layoutWeight(1).height(44).fontSize(13).fontColor(TC.textPrimary())
          .placeholderColor(TC.textQuaternary()).backgroundColor(TC.surfaceInset())
          .borderRadius(22).padding({ left: 16, right: 16 })
          .enterKeyType(EnterKeyType.Search)
          .onChange((value: string) => {
            this.pickKeyword = value
            if (value.length === 0) { this.pickItems = []; this.pickMessage = '' }
          })
          .onSubmit(() => this.searchPick())
        Text('搜索').fontSize(12).fontColor(TC.textOnAccent())
          .padding({ left: 18, right: 18, top: 13, bottom: 13 })
          .backgroundColor(TC.accent()).borderRadius(22)
          .onClick(() => this.searchPick())
      }.width('100%')

      if (this.pickLoading || (this.likedLoading && this.pickKeyword.trim().length === 0)) {
        Row({ space: 8 }) {
          LoadingProgress().width(22).height(22).color(TC.accent())
          Text(this.pickKeyword.trim().length === 0 ? '正在读取我喜欢的音乐…' : '正在搜索…')
            .fontSize(12).fontColor(TC.textTertiary())
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else if (this.pickKeyword.trim().length === 0 && this.pickTab === 'song') {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Stack({ alignContent: Alignment.Center }) {
              Column().width(24).height(24).borderRadius(12).backgroundColor(TC.accentContainer())
              SymbolGlyph($r('sys.symbol.heart_fill')).fontSize(13).fontColor([TC.accentSoft()])
            }.width(24).height(24)
            Text('我喜欢的音乐').fontSize(13).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary())
            Blank()
            Text(`${this.likedItems.length} 首`).fontSize(10).fontColor(TC.textTertiary())
          }.width('100%')
          if (this.likedItems.length > 0) {
            List({ space: 8 }) {
              ForEach(this.likedItems, (item: PublishPickItem) => {
                ListItem() { this.PickRow(item) }
              }, (item: PublishPickItem) => `liked-${item.id}`)
            }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
          } else {
            Column({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.music_note_list')).fontSize(34).fontColor([TC.textQuaternary()])
              Text(this.pickMessage.length > 0 ? this.pickMessage : '还没有喜欢的歌曲，搜索添加一首吧')
                .fontSize(11).fontColor(TC.textTertiary()).textAlign(TextAlign.Center)
            }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
          }
        }.layoutWeight(1).width('100%').alignItems(HorizontalAlign.Start)
      } else if (this.pickItems.length > 0) {
        List({ space: 8 }) {
          ForEach(this.pickItems, (item: PublishPickItem) => {
            ListItem() { this.PickRow(item) }
          }, (item: PublishPickItem) => `${item.type}-${item.id}`)
        }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
      } else {
        Column({ space: 8 }) {
          SymbolGlyph(this.pickTab === 'mv' ? $r('sys.symbol.play_circle') :
            this.pickTab === 'playlist' ? $r('sys.symbol.list_bullet') : $r('sys.symbol.music_note_list'))
            .fontSize(34).fontColor([TC.textQuaternary()])
          Text(this.pickMessage.length > 0 ? this.pickMessage : '输入关键词开始搜索')
            .fontSize(11).fontColor(TC.textTertiary()).textAlign(TextAlign.Center)
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      }
    }
    .width('100%').height('100%').padding({ left: 18, right: 18, top: 8, bottom: 22 })
  }

  @Builder
  private MentionSheet() {
    Column({ space: 12 }) {
      this.SheetHeader('提到好友', '选中后会以 @昵称 插入正文，记得留一个空格')

      Row({ space: 8 }) {
        TextInput({ text: this.mentionKeyword, placeholder: '输入昵称，例如：打小就123帅' })
          .id('publish_mention_input')
          .layoutWeight(1).height(44).fontSize(13).fontColor(TC.textPrimary())
          .placeholderColor(TC.textQuaternary()).backgroundColor(TC.surfaceInset())
          .borderRadius(22).padding({ left: 16, right: 16 })
          .enterKeyType(EnterKeyType.Search)
          .onChange((value: string) => {
            this.mentionKeyword = value
            if (value.length === 0) { this.mentionResults = []; this.mentionMessage = '' }
          })
          .onSubmit(() => this.searchMentions())
        Text('搜索').fontSize(12).fontColor(TC.textOnAccent())
          .padding({ left: 18, right: 18, top: 13, bottom: 13 })
          .backgroundColor(TC.accent()).borderRadius(22)
          .onClick(() => this.searchMentions())
      }.width('100%')

      if (this.mentionLoading) {
        Row({ space: 8 }) {
          LoadingProgress().width(22).height(22).color(TC.accent())
          Text('正在查找用户…').fontSize(12).fontColor(TC.textTertiary())
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      } else if (this.mentionResults.length > 0) {
        List({ space: 8 }) {
          ForEach(this.mentionResults, (user: MentionUser) => {
            ListItem() { this.MentionRow(user) }
          }, (user: MentionUser) => user.uid)
        }.layoutWeight(1).width('100%').scrollBar(BarState.Off)
      } else {
        Column({ space: 10 }) {
          Stack({ alignContent: Alignment.Center }) {
            Column().width(56).height(56).borderRadius(28).backgroundColor(TC.surfaceInset())
            Text('@').fontSize(26).fontWeight(FontWeight.Bold).fontColor(TC.textQuaternary())
          }.width(56).height(56)
          Text(this.mentionMessage.length > 0 ? this.mentionMessage : '输入昵称即可搜索要 @ 的人')
            .fontSize(11).fontColor(TC.textTertiary()).textAlign(TextAlign.Center)
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      }
    }
    .width('100%').height('100%').padding({ left: 18, right: 18, top: 8, bottom: 22 })
  }

  @Builder
  private SheetContent() {
    if (this.activeSheet === 'mention') {
      this.MentionSheet()
    } else {
      this.PickSheet()
    }
  }

  @Builder
  private skin_Sheet() {
    SheetSkinFrame() {
      this.SheetContent()
    }
  }

  build() {
    NavDestination() {
      SkinBackdrop()
      Column() {
        Column().width('100%').height(this.topAvoidHeight)
        Stack({ alignContent: Alignment.Center }) {
          Text('发布笔记').fontSize(17).fontWeight(FontWeight.Bold).fontColor(TC.textPrimary())
          Row() {
            Text('取消').fontSize(13).fontColor(TC.textSecondary())
              .padding({ left: 14, right: 14, top: 8, bottom: 8 })
              .backgroundColor(TC.chipBackground()).borderRadius(17)
              .onClick(() => this.pageStack.pop())
            Blank()
            Text(this.publishing ? '发布中…' : '发布').fontSize(13)
              .fontColor(this.canPublish() ? TC.textOnAccent() : TC.textQuaternary())
              .padding({ left: 20, right: 20, top: 9, bottom: 9 })
              .backgroundColor(this.canPublish() ? TC.accent() : TC.surfaceRaised()).borderRadius(18)
              .onClick(() => this.publish())
          }.width('100%').padding({ left: 14, right: 14 })
        }.width('100%').height(58)

        Scroll() {
          Column({ space: 14 }) {
            // 正文卡片：纯圆角，头像 + 输入 + 工具胶囊
            Column({ space: 12 }) {
              Row({ space: 10 }) {
                this.Avatar()
                Column({ space: 3 }) {
                  Text(this.authStore.nickname).fontSize(13).fontWeight(FontWeight.Medium).fontColor(TC.textPrimary())
                    .maxLines(1)
                  Text('分享到动态').fontSize(10).fontColor(TC.textTertiary())
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                Text(`${this.content.length}/${PUBLISH_LIMIT}`).fontSize(10)
                  .fontColor(this.content.length >= PUBLISH_LIMIT ? TC.accentSoft() : TC.textQuaternary())
              }.width('100%')

              TextArea({ text: this.content, placeholder: '分享此刻的音乐与心情，输入 @ 可以提到好友…',
                controller: this.inputController })
                .constraintSize({ minHeight: 150 })
                .width('100%').fontSize(15).lineHeight(23).fontColor(TC.textBody())
                .placeholderColor(TC.textQuaternary()).backgroundColor(Color.Transparent)
                .padding(0).borderRadius(18)
                .onChange((value: string) => this.handleInput(value))

              Row({ space: 8 }) {
                this.ToolChip($r('sys.symbol.music_note_list'), '音乐', () => this.openPick())
                this.AtChip(() => this.startMention())
                Blank()
              }.width('100%')
            }
            .width('100%').padding({ left: 16, right: 16, top: 16, bottom: 14 })
            .backgroundColor(TC.surfaceCard()).borderRadius(26)

            if (this.attach.id.length > 0) {
              this.AttachCard()
            } else {
              this.EmptyAttachTile()
            }

            if (this.message.length > 0) {
              Text(this.message).width('100%').padding(12).fontSize(11).lineHeight(18)
                .fontColor(TC.accentSoft()).textAlign(TextAlign.Center)
                .backgroundColor(TC.accentContainer()).borderRadius(18)
            }

            Row({ space: 8 }) {
              SymbolGlyph($r('sys.symbol.info_circle')).fontSize(15).fontColor([TC.textTertiary()])
              Text('可以只发文字，也可以带一首歌、一个歌单、MV 或播客；@ 好友时昵称后会自动留空格。')
                .layoutWeight(1).fontSize(11).lineHeight(17).fontColor(TC.textTertiary())
            }.width('100%').padding(13).backgroundColor(TC.surfaceCardAlt()).borderRadius(18)
          }.width('100%').padding({ left: 14, right: 14, top: 10, bottom: 36 })
        }.layoutWeight(1).scrollBar(BarState.Off)
      }.width('100%').height('100%').backgroundColor(TC.pageBackground())
      .bindSheet(this.activeSheet.length > 0, this.skin_Sheet(), {
        height: this.activeSheet === 'mention' ? 520 : '74%',
        backgroundColor: TC.sheetBackground(), showClose: false, dragBar: true,
        onDisappear: () => this.activeSheet = ''
      })
    }.hideTitleBar(true)
  }
}
