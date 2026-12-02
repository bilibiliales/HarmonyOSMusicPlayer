/**
 * 桌面漫游卡片的场景图标。
 *
 * 卡片进程里不能用 SymbolGlyph 渲染 app.media（会画成空白），也不适合为了四个
 * 小图标去请求 CDN，所以把 7 个场景图标（伤感/助眠/运动/通勤/专注/欢快/治愈）
 * 直接打包进 app.media：白色（选中）与灰色（未选中）各一套，
 * 避免依赖 PNG 的 fillColor（fillColor 只保证对 SVG 生效）。
 */
function iconOf(name: string, active: boolean): Resource {
  if (name === 'emo') { return active ? $r('app.media.fm_scene_emo') : $r('app.media.fm_scene_emo_dim') }
  if (name === 'sleep') { return active ? $r('app.media.fm_scene_sleep') : $r('app.media.fm_scene_sleep_dim') }
  if (name === 'sport') { return active ? $r('app.media.fm_scene_sport') : $r('app.media.fm_scene_sport_dim') }
  if (name === 'commute') { return active ? $r('app.media.fm_scene_commute') : $r('app.media.fm_scene_commute_dim') }
  if (name === 'focus') { return active ? $r('app.media.fm_scene_focus') : $r('app.media.fm_scene_focus_dim') }
  if (name === 'heal') { return active ? $r('app.media.fm_scene_heal') : $r('app.media.fm_scene_heal_dim') }
  return active ? $r('app.media.fm_scene_happy') : $r('app.media.fm_scene_happy_dim')
}

/** 按标题 / submode 选场景图标；active 决定用白色还是灰色那一套。 */
export function fmSceneIcon(title: string, submode: string, active: boolean = true): Resource {
  const text = (title || '').trim()
  if (submode === 'SLEEP_HELP' || text.includes('助眠') || text.includes('睡眠')) {
    return iconOf('sleep', active)
  }
  if (submode === 'NIGHT_EMO' || text.includes('伤感') || text.includes('难过')) {
    return iconOf('emo', active)
  }
  if (submode === 'COMMUTE' || text.includes('通勤') || text.includes('出行')) {
    return iconOf('commute', active)
  }
  if (submode === 'EXERCISE' || text.includes('运动') || text.includes('跑步')) {
    return iconOf('sport', active)
  }
  if (submode === 'FOCUS' || text.includes('专注') || text.includes('学习')) {
    return iconOf('focus', active)
  }
  if (submode === 'RELAX' || text.includes('治愈') || text.includes('放松') || text.includes('舒缓')) {
    return iconOf('heal', active)
  }
  // 欢快 / 说唱 / 电音等节奏型场景，以及未知场景，统一落到跳跃图标
  return iconOf('happy', active)
}
