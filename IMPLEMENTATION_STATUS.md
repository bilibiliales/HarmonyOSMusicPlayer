# HarmonyOSMusicPlayer 实现状态

## 已接通

- 全部页面跳转使用 ArkUI `Navigation`、`NavPathStack` 与 `navDestination`，未使用 `router`。
- 登录：手机号密码、短信验证码、二维码扫码三种方式。
- 手机号未注册时在登录页自动进入昵称、验证码和密码补全流程，不提供独立注册入口。
- 推荐歌单、新歌、Banner、搜索、用户资料、用户歌单、歌单详情与歌曲列表。
- 发现页（`/homepage/block/page`）**不解析 `orpheus://` 深链**（`services/OrpheusLink.ets` 已删除）：
  卡片只按 `resourceType` + 纯数字 id 判断能否走原生页面——`song` 直接进播放队列（无歌曲对象时经
  `/song/detail` 补详情），`program`/`djradio` 进电台页，`digitalAlbum` 进数字专辑详情，其余同理。
  认不出的类型（`event_topic / concert / fm_radio / orpheus / 网页 / 小程序`）、缺 id 的死链、
  以及任何必须开网页的入口，由 `Find.isOpenableResource` 在 `normalizeBlock` 阶段整条过滤掉，
  过滤后为空的 creative / block 一并丢弃；区块标题只做展示，没有箭头也不可点击。
  Banner 只保留 `targetType = 1 / 10 / 1000 / 1004 / 1005`，网页类活动整条不显示。
  全程不引入 ArkWeb，也不 `openLink` 跳浏览器。
- 基于 `AVPlayer` 的真实音频播放、进度跳转、上一首/下一首。
- 在线播放与下载均为流式：CDN 支持 Range/206，播放按需分段取数（有界内存），下载分块直接写盘，不再把 100MB+ FLAC 整曲载入内存。
- 流式播放可在设置中关闭（默认开启）；关闭后回退为整曲载入内存再播放的旧策略（`MemoryAudioSource`/`MemoryAudioLoad`），用于兼容无法消费流式 `dataSrc` 的旧设备 / 虚拟机。流式开关是 `playAt` 的**外层分支**：开关 ON 时按 `resource.size` 选择 `StreamingAudioSource`（有界流式）或 `player.url` 直连（直播/电台等无 size 的流）；开关 OFF 时**始终**走 `MemoryAudioLoad` 整曲加载（不受 `resource.size` 影响，绝不走 `player.url`），即“完整加载到内存之前一直是加载状态”。
- 流式能力可复现验证与回归脚本：`entry/src/test/StreamingAudio.regression.cjs`；开关与回退：`entry/src/test/StreamingToggle.regression.cjs`。
- 后台播放开关关闭时，播放模块不加载 AVSession Kit：`MediaSessionContract.ets`（无 Kit 的中立契约）由 `PlayerController` 静态依赖；唯一静态导入 `@kit.AVSessionKit` 的 `MediaSessionBridge.ets` 仅在 `shouldLoadMediaSession()` 放行后通过常量路径动态导入加载。播放状态改用中立数值常量，避免开关关闭时求值 `avSession.*` 枚举触发 Kit 加载。
- AVSession 隔离性静态依赖扫描 + 门控真值表 + 真实门控代码运行时模拟：`entry/src/test/AvSessionIsolation.regression.cjs`。
- 顺序播放、列表循环、单曲循环、随机播放。
- 全局共享播放队列，迷你播放器与详情页状态同步。
- 私人漫游（原「私人 FM」，`services/PrivateFmService.ets`）：推荐页入口、歌单页标题与文案统一改名。
  队列放到最后一首（或手动点下一首到队尾）时，`PrivateFmService.refill()` 再取一批并
  `PlayerController.appendToQueue()` 追加到队尾，实现无限漫游；追加按 id 去重，取不到歌时退回从头循环。
  续歌由 `PlayerController.setQueueFiller()` 挂载，`setQueue()` / `clearQueue()` 自动摘除，
  普通歌单不会被污染。
  歌单页右上角图标（`sys.symbol.wand_and_stars`）打开「私人漫游模式」半屏：默认 / 熟悉 / 探索 /
  运动 / 专注 / 夜间情绪；选择后写入 `AppSettings.saveFmMode()`，默认模式走 `/personal_fm`，
  其余走 `/personal/fm/mode`（场景模式带 `submode`）。`AppSettings.resetLocalSettings()` 会一并复位。
- 播放详情页音质半屏切换、评论半屏、收藏到指定歌单半屏。
- 喜欢/取消喜欢、应用沙箱下载、系统分享、歌曲百科。
- 后端服务地址仅在侧边栏“设置”中展示和修改。
- 后端服务地址使用 Preferences 持久化，并且只在“设置”页展示和修改。
  设置页右上角为「更多」菜单（`bindMenu`）：重置后端服务地址（回到 `ApiClient.DEFAULT_BASE_URL`）、
  重置本地设置、清空播放队列、关于本应用；后端服务 / AI 连接输入框统一为胶囊纯圆角。
  「重置本地设置」只清偏好类键（`AppSettings.resetLocalSettings`），不再整库删除——
  登录 cookie 与设备别名同库，旧实现会连带把账号踢下线。
- 关注/粉丝分页列表、关系按钮、取消关注半屏确认、用户主页和歌手身份角标。
  头像统一全圆，认证号在右下角叠 `avatarDetail.identityIconUrl` 圆形角标。
  对方开启隐私保护时（`/user/follows` 返回 `用户隐私无权限查看`）显示拒绝原因，不再误报「还没有用户」。
- 「我的关注」改用 `/user/follow/mixed`：标题下方居中按 全部/歌手/用户 切场景，
  歌手可直接进歌手主页、有乐迷团的显示「乐迷团 Lv.x」入口进乐迷团详情；
  `showContent` 无资源时原文显示在昵称下，带 `boxContent` 的渲染成气泡（笔记 / MV 可点击跳转）。
  笔记气泡不能用 `/event?id=`（服务端当匿名请求拒），改走 `/user/event?uid=<作者>&limit=5`：作者 uid 取自
  `consumeParam` 的 `f`，命中 id 优先、否则取第一条（气泡展示的是该作者最新动态）。
- 歌手主页新增收藏按钮，走 `/artist/sub`（t=1 收藏 / t=0 取消），已收藏显示「已关注」，不涉及互相关注。
- 用户等级、听歌时长、指定用户歌单与动态页面。
- “我的-音乐”三级分栏：创建歌单、收藏歌单、收藏专辑。
- “我的-播客”改用与音乐页同一套居中胶囊分栏：全部 / 播客 / 创建，不再自绘刷新按钮（交给宿主的
  下拉刷新，`refreshKey` 推进来才重新加载）。全部 = 我订阅的播客 → 我创建的播客（为空不显示）→
  近期收听的播客，段落标题沿用「音乐-近期」的小标题样式；播客 = 全部订阅（游标分页）；
  创建 = 我创建的播客。每行右侧菜单为 订阅/取消订阅、播放全部、分享（自建播客是 播放全部/管理声音）。
  底部动作改成正方形图标块：全部与播客页是「添加更多播客」，创建页是「创建播客 / 发布声音」。
  播客分类切换不做转场动画（组件本身已在一个子页面里）。
- 播客与节目详情按专辑页重做：模糊头图 + `DetailTopBar` 悬浮栏 + 操作行到顶后的毛玻璃吸附
  （`frozen` 阈值 = 320 - 54）；操作行是 播放全部 / 订阅（`/dj/sub`）/ 评论 / 分享控件。
  主播名称可进用户主页，节目页的「来自「某播客」」可进播客详情；分享走 `ShareSheet`，
  `SharePageParam.type` 新增 `djradio` / `program`（系统分享链接 + 动态分享 `/share/resource`）。
  封面点击进 `PlaylistCoverPreview`（新增 `contentType = podcast / program`，可保存封面）。
  简介收起态固定三行、展开按钮居左；声音行右侧菜单是 播放节目 / 查看详情 / 分享。
- 发现-播客页顶部只保留两个入口卡片（音乐电台、精选节目），精选节目点进 `pages/RadioPrograms.ets`
  （`/program/recommend?limit=20`，含播放全部与同一套三项菜单）。
- 歌单详情分享/评论/收藏统计操作、歌单内搜索与评论半屏。
- 歌词本（`pages/LyricBook.ets`，侧边栏「歌词本」在「AI 写歌」之上）：走 `/song/lyrics/mark/user/page`
  游标分页（`limit` + 后端返回的 `offset`/`hasMore`），卡片依次渲染摘录时间与歌词时间点、歌词原文、
  译文/音译（`translateType` 1 译文 / 2 音译）、播放组件（封面+歌名+歌手，点击把该歌并入当前队列并播放）。
  手机一行一张卡片、平板一行两张（`Responsive.itemPercent` + `Flex.wrap`，与装扮中心同一套断点）。
  卡片右上角三个操作：分享复用 `ShareSheet`（按歌曲分享）、编辑进 `pages/LyricMarkEditor.ets`
  （原文、译文/音译与时间点，保存走 `/song/lyrics/mark/add` 并带 `markId`）、删除走
  `/song/lyrics/mark/del` 且先弹确认框。
- 摘录入口：播放页歌词行**长按**（`LongPressGesture`，480ms）进入 `pages/LyricMarkPick.ets`，
  版式与铃声制作页一致（顶栏、歌曲信息、带边框的歌词列表、底部操作）。
  歌词列表点击选中/取消（选中项高亮 + 勾选），`/song/lyrics/mark` 已摘录的句子按时间容差
  1.2s 自动选中；底部固定「删除歌词 / 复制歌词 / 分享歌词」三个工具（删除先确认、复制走
  `pasteboard`、分享走 `SystemShareService.showText`），主按钮把选中集合同步到服务端：
  新增句子批量提交（`saveMany`，10 句一批），取消选中的已摘录句子逐个 `del`。
  长按打开后 800ms 内忽略该行的 click（避免顺手把歌词页收起）。
- 听歌识曲：麦克风识曲（3 次 × 5 秒）与本机文件识曲（`AudioViewPicker` 选音频文件）。
  指纹在隐藏的离线网页引擎里用官方 wasm 计算（`rawfile/audiofp/index.html` + `AudioFingerprintWeb`），
  文件由网页侧解码、混单声道、重采样到 8kHz 并挑最响的 3 秒，再查 `/audio/match`。

## 当前无法完整实现或需要额外系统能力

- AI 写歌：当前后端没有歌词生成、作曲、演唱合成与任务状态接口。
- 云贝中心、商城、票务、创作者中心：依赖网易云官方活动页、支付或创作者权限接口。
- 动态发布与私信：现有骨架没有对应数据模型和完整交互接口。
- 最近播放持久化：需要增加本地数据库，并定义历史记录清理策略。
- 系统媒体库中的“本地音乐”扫描：需要媒体库读取授权、格式扫描与去重。
- 后台播放、锁屏卡片、耳机按键：需要 AVSession 与后台任务配置。
- 下载到公共“音乐”目录：当前下载到应用沙箱，导出到公共目录需要用户授权和 FilePicker 流程。
- 登录态持久化：当前 Cookie 在本次应用生命周期内有效，正式版应使用 Preferences/KeyStore 加密保存。
- 内录识曲（采集其它应用正在播放的声音）：需要 API 26 的 `playbackCaptureMode` +
  `requestPlaybackCaptureStart()`；当前 SDK 6.1.1(24) 只有已废弃的 `playbackCaptureConfig`，实测拿不到可用音频。
  **功能暂时下线**，代码保留在 `SongRecognitionPage`（`PLAYBACK_CAPTURE_ENABLED = false`），
  等 2027 年初把版本下限抬到 API 26 后改回 `true` 即可接回（页面会自动多出「内录识曲」入口）。

## 平板 / 横屏（全屏）适配

统一断点在 `services/Responsive.ets`：compact(<600vp) / medium(600~900) / expanded(>=900)，
页面各自用 `onAreaChange` 取自身宽高，再按断点取列数或布局，不写死设备类型。

- 底部导航：`Tabs` 显式 `.height('100%')`。之前不设高度时 Tabs 会被内容撑高，
  平板横屏下 5 个 Tab 被顶到屏幕外，需要滑动页面才点得到。
- 侧边栏：宽度由 `84%` 改为 `min(360vp, 84%)`，大屏上保持手机版的窄栏，不再拉成半屏。
- MV 播放页：宽度 ≥840 且宽 > 高时左右分栏——画面缩到左侧约 74% 宽、垂直居中上下留白，
  标题/操作/清晰度落在右侧独立滚动；真全屏仍由右上角全屏按钮调用 `requestFullscreen`。
- 装扮中心：分类卡片 2/3/4 列自适应，列数增加时卡片加高，避免细长条。
- 动态页：发现瀑布流 2/3/4 列；关注流大屏两列（`List.lanes`）。
- 个人主页：歌单在平板/全屏下改为封面卡片 2/3 列，手机端保持原来的行列表。
- 推荐页新歌速递：大屏不再横向拉一条长列表，分类卡保持 200×120 原尺寸换行平铺，一行看全。
- 新歌速递列表页：大屏 `lanes(2)`，一屏展示更多歌曲。

## 播放器样式：图层可以压到黑胶上层

- `PlayerLayer` 新增 `above`（旧存档缺省 = false，观感不变）：
  false = 背景层，压在唱片和所有内容后面；true = 前景层，盖在旋转黑胶上面。
- 编辑器的舞台按这个字段拆两段渲染（黑胶之前 / 之后），选中的图层会多一个
  「叠在黑胶唱片上层」开关；图层列表里带「上层」小标。
- 播放页由 `PlayerBackdrop` 只画背景层，新增 `PlayerAboveLayers` 画前景层：
  它是全屏 `hitTestBehavior(None)` 覆盖层，位置与编辑器同坐标系，且仍在半模态之下。
- 顺手修正高度单位：图层的 `h` 和 `w` 一样是「按舞台宽度」的百分比，播放页之前当成
  「屏幕高度百分比」，导致实机比预览矮/扁；改用 `aspectRatio(w / h)` 换算，预览即所得。

## 状态栏歌词：改为应用内实现

- `ohos.permission.SYSTEM_FLOAT_WINDOW` 在 phone / tablet 上不可用（`system_grant` + `system_basic`，
  第三方签名拿不到），已移除该权限声明，也不再创建 `TYPE_FLOAT` 系统窗口。
- `StatusLyricsService` 只算「当前该显示哪一行」，把文字和外观写进 `AppStorage`
  （`statusLyricText` / `statusLyricColor` / `statusLyricFontSize` / …），200 ms 刷一次。
- 新增 `components/StatusLyricBar.ets`，挂在 `Index` 的 Stack 里、状态栏下方居中：
  胶囊底 + 毛玻璃 + 单行省略，`HitTestMode.Transparent` 不抢标题栏点击；
  进详情页由 `NavDestination` 盖住，切到桌面随之不可见，不留任何窗口。
- 设置页只剩「开关 + 外观」：颜色 / 粗细胶囊 / 字号 / 不透明度 / 最大宽度 / 水平偏移 / 向下微调，
  带一个和真机同款的预览卡片；`width` 现在表示「最大宽度」，浮条按文字长度自适应。

## 播放页与设置页的紧凑版式

统一原则：能一屏看到多少就摆多少，平板靠「一次显示更多」而不是把卡片拉宽。

- 私人漫游模式选择（`FmModeSelector`）：全部模式改成紧凑网格（手机 2 列、平板 3~5 列，
  走 `Responsive.columns`），场景模式只留文字——原来按标题猜的图标猜错反而误导；标题字号与留白一起收紧。
- 音效中心（`AudioEffects`）：预设从整行宽列表改成图标 + 名称 + 状态的网格卡片，分类改成可换行胶囊；
  均衡器竖向滑杆、按钮、保存行全部收窄高度，平板一屏能看到更多音效。
- 定时关闭抽成 `components/SleepTimerSheet.ets`：侧边栏与播放页「更多 → 定时关闭」共用同一个面板，
  六个时长用 `columnsTemplate('1fr 1fr 1fr')` + `rowsTemplate('1fr 1fr')` 锁死 3×2，
  圆圈直径按网格宽度算、封顶 96vp，平板上整体居中。
- 「更多」菜单把「播放页底部功能自定义」放到最底下，独立成一颗居中的强调色气泡
  （胶囊 + 下方小尖角，`CustomizeBubble`），与上面的列表行明确区分、不加分隔线；
  自定义面板的选项行左侧加图标，底部展示预览改成「图标为主 + 图标下方一行小字」。

## 播放页重复入栈

- 点歌是「先换队列（await）→ 再 push PlayPage」，连点同一条目时几段异步流程都会 push，
  栈里会叠出多个播放页，返回要按好几次。新增 `services/NavGuard.ets` 统一收口入栈：
  栈顶已经是 `PlayPage` 就直接忽略，其余情况（包括「播放页 → 百科页 → 播放页」）照常入栈，
  其他页面不去重。
- 所有 `pushPathByName('PlayPage', null)` 改为 `NavGuard.openPlay(pageStack)`（19 个文件、23 处），
  桌面快捷方式回调走 `NavGuard.push()`，同样按名字判定。
- 兜底：拿不到栈信息（`getAllPathName` 抛错）时照常入栈，避免把用户卡在列表页。
- 回归脚本 `tools/check_nav_guard.cjs`：连点只入栈一次、播放页-百科-播放页放行、
  其他页面可重复、异常时放行。

## 播放页分享节目时不再跳详情

- 根因：`shareSong()` 第一行就是 `if (this.isNonCatalogAudio()) { this.openAudioDetails(); return }`，
  而节目（`programId`）命中「非曲库音频」，于是点分享被当成「打开详情」。
- 现在节目优先按 `type: 'program'` 走分享面板（链接 `music.163.com/program?id=<programId>`），
  只有本地文件与私人漫游仍回到对应详情页。

## 节目（声音）歌词

- `/voice/lyric?id=<programId>` 返回 `{ data: { lyricUrl } }`（没有歌词时 `data: null`），
  真正的歌词是 CDN 上一份 JSON：`{ duration, sents: [{ beg, end, name, speaker, sylls: [...] }] }`，毫秒时间轴。
- 新增 `services/VoiceLyric.ets`：把 JSON 转成播放页现成的 YRC 文本
  （`[行开始,行时长](字开始,字时长,0)字…`），按标点把 ASR 的长句切成分句（22 字上限兜底），
  这样歌词面板、状态栏歌词、锁屏歌词都复用同一条解析链路。
- `SongMetadataCache.lyrics()` 遇到 `programId` 直接走 `/voice/lyric`，不再查主轨（主轨通常 uncollected）；
  CDN 请求必须带浏览器 UA，否则 403（curl 默认 UA 就会被拒），http 失败再试 https；
  结果按节目 id 落盘缓存（`voice_lyrics_<id>.json`），无歌词的节目记为 `nolyric` 并直接提示「这个节目暂无歌词」。
- 歌词缓存键补上 `programId`（`Play.lyricKey`、`StatusLyricsService`、播控 `lyricSongId`），
  避免两期节目共用同一主轨 id 时串歌词；播控锁屏歌词不再跳过节目。
- 回归脚本 `tools/check_voice_lyrics.cjs`：分句、逐字时间、纯标点行丢弃、长句截断、异常输入。

## 拼图模式拖拽修复

- `ForEach` 的 key 从格子序号改成碎片编号：之前用 index 做 key，交换后 ArkUI 认为节点没变，
  于是数组换了、画面不换，表现为「拖完两块没交换」。
- 拖拽手势从每块碎片移到最外层 `Stack`（`GestureGroup(Sequence, LongPress, Pan)`），
  碎片自身不再挂手势，状态刷新不会打断正在进行的拖拽；长按后按 `fingerList.localX/Y` 定位是哪一块。
- 补了兜底：长按抬起后碎片保持浮起，点另一块也能交换；交换走 180 ms 动画。

## 听歌足迹：默认显示本周 / 本月

- 接口不带 `endTime` 时只回**上一个完整周期**（会出现「本周看到上周、本月看到上月」）。
  现在 offset=0 一律显式带上当前周期的结束边界：周 = 本周周六 0 点，月 = 本月最后一天 0 点，
  哪怕这一周/这一个月还没过完，首屏也直接是本周期（`listeningCurrentPeriodEnd`）。
- 往前翻仍从基准递减（周 −7 天、月 −该月天数），不用本地日期自己推算——
  自算会和接口的周/月切分错位（周起始日、月边界都可能差一天）。
- `endTime` 先按毫秒传（与接口返回同单位），无数据再退回秒；当前周期两次都不行时
  再用「此刻」试一次（有的代理只认当前时间），都拿不到才显示暂无。
- 周期校验保留：返回数据的 `startTime` 必须落在请求的那个周/月里（周给 1.5 天容差），
  否则视为「该周期暂无」，避免「标题是上周、内容是本周」。
- 日期网格优先用接口返回的 `startTime`（这份数据的权威周期）；接口没给时用与 endTime 同源的
  `listeningPeriodStart` 兜底，避免标题是 9 月、格子画成 11 月。
- 下面的整块内容用 `ForEach` + `周期:offset:dataRevision` 做 key 重建，
  避免有参 `@Builder` 复用旧值导致「标题变了、数据没变」。

## 桌面卡片：图标与月卡排版

- 卡片里 `SymbolGlyph` 只认系统符号资源（`sys.symbol.*`），传 `app.media.ic_recommend`
  会画成空白——截图里只剩一颗红圆点。足迹 / 乐签 / 漫游三张卡统一改成
  `Image(...).fillColor('#ffffff')`；漫游的四个快捷场景也换成真实系统符号
  （助眠 `moon`、伤感 `heart`、放松 `waveform`、其余 `music`），不再有空白图标。
- 月卡日历不再写死 19vp 行高（六行会顶出卡片、最后一行被裁）：改成
  「标题 + 星期行固定，日期行 `layoutWeight(1)` 均分剩余高度」，圆圈按行高
  `height('86%') + aspectRatio(1)` 自适应，圈内字号 8；左边信息同步收紧
  （品牌 18、标题 11、数字 30），数字不再被压成一条黑杠。
- 月卡顶部的「2026/12」改为取这份数据的实际月份（原先写死本地当月，
  接口回上月数据时会出现「12 月的日历配 11 月的数据」）；接口明确回 200 但没有数据时
  清掉缓存的上个周期，避免卡片一直挂着旧数据。

## 播客：分享面板、分类切换与入口样式

- 分享面板从「模态（`bindContentCover`）」改成**页面内联**：`RadioDetail`/`RadioProgram`、
  `RadioPrograms`、`PodcastVoices` 都在根 `Stack` 里 `if (shareVisible) { ShareSheet(...) }`。
  原因：从 `bindMenu` 菜单项里点「分享」时，同时 dismiss 菜单 + present 模态，模态会被吞掉，
  表现为「点了没反应」。`PodcastLibrary` 是嵌在「我的」滚动区里的组件，改用
  `onShareRequest` 回调把 `SharePageParam` 交给宿主页（`Mine`/`PodcastLibraryPage`）渲染面板。
  `ShareSheet` 根节点加了 `zIndex(20)`，内联时能盖住悬浮顶栏和吸附操作行。
- 发现-播客页不再用 `SecondaryTabContent` 做整页左右滑动：分类、推荐/热门/新晋/节目榜
  只是换数据 + 列表回到顶部，页头与分类行不重建。播客声音页的状态筛选同样去掉转场。
- 「我的-播客」底部入口从方形图标块改成整行条目（56 图标 + 一行文字，高 72），
  与「我的-音乐」的「新建歌单 / 导入外部歌单」一致：添加更多播客 / 创建播客 / 发布声音。

## 用户主页：互关判定与歌手入口

- 互相关注不再信 `/user/mutualfollow/get`：它对歌手类账号会误报 `data: true`（对方并未回关）。
  改为以 `/user/detail` 的 `profile.followed` / `mutual` / `followMe` 为准，
  只有列表页传进来的 `followsTarget`/`followedByTarget` 提示才覆盖；接口旧字段缺失时才回落旧逻辑。
- `profile.artistId > 0` 时主页多一个「歌手主页」按钮，直接跳 `ArtistPage`（此前只能点头像区的昵称）。

## 联调说明

后端默认端口为 `3000`。电脑本机预览可尝试 `http://127.0.0.1:3000`，模拟器通常使用
`http://10.0.2.2:3000`，真机需填写电脑的局域网地址并确保防火墙允许访问。

## 私人漫游：减少推荐、桌面卡片图标

- 「更多」菜单新增**减少推荐**（`services/RecommendTrash.ets` → `GET /fm_trash?id=`），放在
  「设为铃声」之后、「播放页底部功能自定义」气泡之前，即菜单**倒数第二项**。
  只有服务端返回 `code = 200` 才把歌曲 id 写进 `filesDir/fm_trash_reduced.json`
  （最近 200 条），菜单文案随即变成「已减少推荐 / 已记录」；本地音频、电台节目不走该接口，
  直接提示不支持。切歌时只读本地记录，不发请求。
- 桌面漫游卡片的四个场景换成**打包进 `app.media` 的实心图标**（伤感 / 助眠 / 运动 / 通勤，
  未选中的三个还有一套灰色 `_dim` 变体）。7 个场景图标（含专注、欢快、治愈）都已随包，
  卡片按标题 + `submode` 在 `musiccard/FmSceneIcon.ets` 里本地映射，**不再为图标请求 CDN**。
  注意 PNG 的 `fillColor` 不保证生效，所以选中/未选中用两套图而不是运行时染色；
  卡片里依旧不能用 `SymbolGlyph` 渲染 `app.media`（会空白）。
- `FmRoamingApi.quickScenes()` 的四个快捷场景改为「伤感 / 助眠 / 运动 / 通勤」优先
  （这四类都有本地图标），目录里缺哪个就用剩余场景补齐。

## 动态：发布笔记焕新、@ 提及、可见范围

- `PublishEvent` 整页重排：纯圆角卡片式编辑器（26/22/18 三档圆角 + 胶囊按钮），
  正文 140 字（`/share/resource` 的 `msg` 上限），附件从「只能加歌曲」扩展到
  **单曲 / 歌单 / MV / 播客**，并支持分享面板带进来的节目、专辑预置。
  发布参数统一走 `services/ShareResourceType.ets`：`program → djprogram`，
  纯文字必须显式 `type=noresource`（缺 id 时服务端按 song 解析会失败）。
- 选歌半模态在没有关键词时**默认展示「我喜欢的音乐」**（`/likelist` + `/song/detail` 前 40 首），
  搜索时按分类走 `/search`（1 / 1000 / 1004 / 1009）；不再需要先打一个字才能选歌。
- 正文输入 `@` 立即弹出半模态选人：`/get/userids?nicknames=` 取「昵称 → uid」，
  选中后从正文里最后一个 `@` 处替换成 `@昵称 `（自动补空格），输入框自动聚焦，
  插入后光标落到末尾。工具栏另有「提到」胶囊，等价于在文末敲 `@`。
- 分享面板的「动态分享」不再静默发一条空文案：除动态转发（仍走 `/event/forward`）外，
  统一进发布笔记页，先补文字、@ 好友再发布；`onPublished` 回调把分享数回写给来源页。
- 本人发布的动态（动态流卡片与动态详情）的「更多」菜单新增**修改可见范围**
  （`services/EventPrivacy.ets` → `/event/privacy?evId=&privacy=`，0 所有人 / 1 我关注的人 /
  6 互相关注的人 / 2 仅自己）。半模态四选一，成功后回写列表并显示可见性徽标，失败保持原值。
  `UserEventItem` 补了可选 `privacy` 字段，`EventPresentation.copy` 同步透传，避免点赞/删除后被抹掉。

## 编译修复：组件成员不能叫 enabled

ArkTS 的自定义组件继承 `CustomComponent`，它的通用属性方法（`enabled` / `visibility` /
`opacity` / `id` / `width` ...）已经占用了这些名字。struct 里再声明同名成员会直接编译失败：

```
10505001 Property 'enabled' in type 'SleepTimerSheet' is not assignable
to the same property in base type 'CustomComponent'.
```

- `components/SleepTimerSheet.ets`：`@State enabled` → `@State timerEnabled`（`this.enabled` 9 处同步改名）。
- `components/StatusLyricBar.ets`：`@StorageProp('statusLyricsEnabled') enabled` → `lyricEnabled`。
  AppStorage 的 key 仍是 `statusLyricsEnabled`，服务端写入口不用改。
- 新增 `tools/check_component_members.cjs`：扫描全仓 `@State/@Prop/@Link/@StorageProp/...`
  成员，命中 32 个通用属性名即失败，顺带锁定这两个组件的改名。这类问题脚本转译发现不了，
  只有 DevEco 编译才报，所以必须静态拦。

## 拖动交互改版：拼图 / 底部功能排序 / 播放队列

三个地方统一用「长按 → 拖动 → 按位移算落点」的自定义手势，落点计算抽成
`services/DragReorder.ets` 的 `dragDropIndex(from, offset, step, count)`（纯函数，脚本可测）。

- **拼图（`components/CoverPuzzle.ets`）**：删掉点击选中 / 点击交换（`tapTile`、
  `clickGuard` 一并移除），只剩长按拖动。拖动过程中把「将要落到的格子」描一圈强调色，
  松手按碎片中心落点四舍五入换位；长按后没拖动直接抬手会收回浮起状态（`onTouch` 的 Up 兜底，
  不能挂在 LongPress 的 `onActionEnd` 上——Sequence 里它可能提前触发把拖动打断）。
- **底部功能自定义（`components/PlayerActionCustomizer.ets`）**：系统 `draggable` + `onDrop`
  的预览只有一小块，而且 `onDrop` 命中不稳定，表现为「拖了没反应」。改成整卡跟手的
  Sequence 手势，卡片按 `dragId`（不按 index）标识，避免 ForEach 换位后拿到旧下标；
  松手按 `CARD_STEP = 60 + 8` 换算槽位，拖动时高亮目标槽位、禁止横向 Scroll 抢手势。
- **播放队列（`pages/Play.ets`）**：同样从 onDrop 换成整行跟手，`translate` 挂在 ListItem 上，
  行高 58 作为换算步长，`List.clip(false)` 让浮起的那一行不被裁掉，
  `enableScrollInteraction(false)` 防止拖动时列表跟着滚；目标行高亮，松手才真正 `moveQueueItem`。
- 菜单最底部的「播放页底部功能自定义」入口改为**半透明灰底 `rgba(118,118,128,0.58)` + 白字**，
  去掉旋转 45° 的小尖角，不再使用强调色——它不常用，不该抢视线。

回归：`tools/check_drag_reorder.cjs`（落点函数边界 + 三处手势/复位/整行跟手/入口配色）。

## 听歌足迹改用 realtime 接口

之前用 `/listen/data/report` 自己推 `endTime` 去凑「本周/本月」，口径和接口不一致（还容易翻到上周/上月）。
现在统一走 `/listen/data/realtime/report?type=week|month`——它返回的就是当前这一期：

```
{ code, data: { type, startTime, endTime,
    listenTimeDistributionBlock: { playDuration, listenDays, durationDetails: [{ period, duration, ... }] } } }
```

- `services/ListeningFootprint.ets` 精简：删掉 `listeningCurrentPeriodEnd` / `listeningPeriodEnd` /
  `listeningPeriodStart` / `listeningPeriodTitle` / `listeningPeriodOffsetLabel`（周期推算全部不需要了），
  只保留 `buildListeningPeriod` + 日期/配色工具，新增常量 `LISTEN_FULL_REPORT_HINT = '周日下午 3 点更新'`。
  `buildListeningPeriod` 直接用接口的 `startTime` 作为这一期第一天（周日 / 1 号），逐日分钟数取
  `durationDetails`，总时长取 `playDuration`，`listenDays` 只做兜底。
- `pages/ListeningStats.ets`：只保留「周报 / 月报」两个 tab，点开默认本周，没有左右翻页
  （realtime 只有当前周期）。周画柱状图、月画日历；图表下面是「完整数据收集中…」提示卡片，
  副标题写「周日下午 3 点更新」——因为单曲/音乐人/曲风这些维度 realtime 接口不返回，
  要等服务端每周日下午 3 点汇总。整块详情（Top 单曲、音乐人、曲风、年代、语言、时段分布）随之删除。
- `services/DesktopWidgetContent.ets`：卡片同样改成 realtime 接口取本月 + 本周，删掉 `fetchReport` /
  `report` 的 endTime 与秒级重试逻辑；`code=200` 但无 data 时仍然清空对应缓存，避免挂着旧周期。
  周卡继续画 7 根柱子、月卡继续画日历，只展示本周/本月。
- 回归 `tools/check_listening_period.cjs` 重写：用接口样例（week 765 分钟 4 天 / month 433 分钟 2 天）
  验证 7 根柱子、5 行日历、future 标记、总时长与已听天数，并静态断言页面/卡片只用 realtime、
  不再出现 `endTime` 与旧接口。

## 修复：听歌足迹的历史周 / 历史月要能继续看

上一版为了修「点开显示上周 / 上月」，把周期翻页整套删掉了，结果前面的若干周、若干月都看不了。
现在改成两条通道并存：

- **当前这一期（offset = 0）**：`GET /listen/data/realtime/report?type=week|month`。
  它返回的就是本周 / 本月（`startTime` = 周日或 1 号），不存在推错 `endTime` 的问题。
- **历史周期（offset < 0）**：`GET /listen/data/report?type=&endTime=`，`endTime` 由当前周期边界
  逐级递减（周 −7 天、月 −该月天数）。边界基准优先用 realtime 返回的 `startTime` 推算
  （周 +6 天、月取当月最后一天），接口没回来时用本地算出的本周六 / 本月最后一天兜底，
  所以首屏还没加载完也能直接往前翻。
- realtime 请求失败时退回同一个 `endTime` 的旧接口，不会因为一个接口挂了就整页空白。

`services/ListeningFootprint.ets` 重新导出 `listeningCurrentPeriodEnd` / `listeningPeriodEnd` /
`listeningPeriodStart` / `listeningPeriodTitle` / `listeningPeriodOffsetLabel`，
`pages/ListeningStats.ets` 恢复 `weekOffset` / `monthOffset`（各自独立）、`PeriodNavigator`
（左右箭头，首尾置灰）、`period:offset` 的请求缓存，以及 `startTime` 的 `matchesPeriod` 校验
（服务端忽略 `endTime` 时宁可显示暂无，也不张冠李戴）。标题按偏移显示「本周 / 上周 / N 周前」
「本月 / 上月 / N 个月前」。

页面形状仍是上一轮定的：周只画柱状图、月只画日历，「完整数据收集中…」只出现在当前周期
（历史周期的完整维度这一版没有铺开）。桌面卡片不变，只取本周 + 本月。
