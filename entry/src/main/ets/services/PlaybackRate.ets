import { media } from '@kit.MediaKit'

export interface PlaybackRateOption { value: number; speed: media.PlaybackSpeed }

export const PLAYBACK_RATES: PlaybackRateOption[] = [
  { value: 0.125, speed: media.PlaybackSpeed.SPEED_FORWARD_0_125_X },
  { value: 0.25, speed: media.PlaybackSpeed.SPEED_FORWARD_0_25_X },
  { value: 0.5, speed: media.PlaybackSpeed.SPEED_FORWARD_0_50_X },
  { value: 0.75, speed: media.PlaybackSpeed.SPEED_FORWARD_0_75_X },
  { value: 1, speed: media.PlaybackSpeed.SPEED_FORWARD_1_00_X },
  { value: 1.25, speed: media.PlaybackSpeed.SPEED_FORWARD_1_25_X },
  { value: 1.5, speed: media.PlaybackSpeed.SPEED_FORWARD_1_50_X },
  { value: 1.75, speed: media.PlaybackSpeed.SPEED_FORWARD_1_75_X },
  { value: 2, speed: media.PlaybackSpeed.SPEED_FORWARD_2_00_X },
  { value: 3, speed: media.PlaybackSpeed.SPEED_FORWARD_3_00_X }
]

export function nearestPlaybackRate(value: number): PlaybackRateOption {
  let selected = PLAYBACK_RATES[4]
  if (!Number.isFinite(value)) { return selected }
  for (const option of PLAYBACK_RATES) {
    if (Math.abs(option.value - value) < Math.abs(selected.value - value)) { selected = option }
  }
  return selected
}
