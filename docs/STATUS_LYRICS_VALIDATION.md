# 状态栏歌词（应用内）验证

## 实现

`ohos.permission.SYSTEM_FLOAT_WINDOW` 在 phone / tablet 上不可用（`system_grant` + `system_basic`，
第三方签名拿不到），因此状态栏歌词不再创建 `TYPE_FLOAT` 系统悬浮窗，`module.json5` 也不再申请该权限。

现在是一条纯应用内的浮条：

- `services/StatusLyricsService.ets` 只负责算「当前该显示哪一行」——歌词来自 `SongMetadataCache`
  的缓存 / 线上 / 本地 LRC、YRC，按 `PlayerStore.position` 每 200 ms 选取当前行，
  文字与外观写进 `AppStorage`（`statusLyricText` / `statusLyricColor` / …）。
- `components/StatusLyricBar.ets` 是真正的窗口：挂在首页 `Index` 的 Stack 里，
  贴在状态栏下方、水平居中，胶囊底 + 毛玻璃 + 单行省略；`HitTestMode.Transparent`
  保证它不抢下面标题栏的点击。进入详情页后由 `NavDestination` 自然盖住，
  切到桌面或其他应用时随应用一起不可见，不会残留任何窗口。
- 外观设置仍走 `pages/StatusLyricsSettings.ets`：颜色、字号、粗细、不透明度、
  最大宽度、水平偏移、向下微调；`StatusLyricsConfig.width` 是「最大宽度」，
  浮条按文字长度自适应，超过才省略。

## 真机检查

1. 开启后首页顶部出现歌词条，播放 / 暂停 / 拖动进度 / 连续切歌都同步到正确的行；
   快速切歌时旧歌词请求不能覆盖当前歌。
2. 歌词条不遮挡点击：它下方的标题栏按钮仍可正常响应；进入任意详情页后歌词条不重复出现。
3. 改颜色、字号 10–40 vp、粗细、不透明度 20–100%、最大宽度、水平 / 纵向偏移后立即生效，
   关闭再开启、进程重启后保留。
4. 关闭开关后立刻消失；没有播放歌曲时整条隐藏，不显示占位文字。
5. 全程不弹任何权限申请，`module.json5` 中不再出现 `SYSTEM_FLOAT_WINDOW`。

## 自动回归

`node tools/check_status_lyrics.cjs <Harmony SDK typescript.js>` 覆盖：

- 时间戳行选择与 seek；
- 开启不申请权限、不创建系统窗口（源码层断言没有 `createWindow` / `TYPE_FLOAT` / `SYSTEM_FLOAT_WINDOW`）；
- 旧请求淘汰；
- 外观写入 AppStorage 且不会改动开关；
- 关闭停表并清空文字、重新开启重新取词。
