import { ApiClient } from './ApiClient'
import { OperationResponse } from '../models/api'

export interface EventPrivacyOption {
  value: number
  label: string
  desc: string
  badge: string
}

/**
 * 动态可见范围（/event/privacy?evId=&privacy=）。
 *
 * 上游是原子接口，一次只改一条，且只有作者本人能改；
 * 0 所有人 / 1 我关注的人 / 2 仅自己 / 6 互相关注的人。
 */
export class EventPrivacy {
  static readonly PUBLIC: number = 0
  static readonly FOLLOWING: number = 1
  static readonly PRIVATE: number = 2
  static readonly MUTUAL: number = 6

  static readonly OPTIONS: EventPrivacyOption[] = [
    { value: 0, label: '所有人', desc: '任何人都能看到这条动态', badge: '公' },
    { value: 1, label: '我关注的人', desc: '只有你关注的人能看到', badge: '关' },
    { value: 6, label: '互相关注的人', desc: '只有互关好友能看到', badge: '互' },
    { value: 2, label: '仅自己', desc: '只有自己能看到', badge: '私' }
  ]

  private static option(value: number): EventPrivacyOption | undefined {
    return EventPrivacy.OPTIONS.find((item: EventPrivacyOption) => item.value === value)
  }

  static label(value: number): string {
    return EventPrivacy.option(value)?.label || '所有人'
  }

  /** 动态卡片/详情上的小徽标文字，公开时不显示。 */
  static badge(value: number): string {
    if (value === EventPrivacy.PUBLIC) { return '' }
    return EventPrivacy.option(value)?.badge || '私'
  }

  static async set(eventId: number, privacy: number): Promise<void> {
    if (eventId <= 0) { throw new Error('动态 id 无效') }
    if (EventPrivacy.option(privacy) === undefined) { throw new Error('可见范围参数无效') }
    const response = await ApiClient.get<OperationResponse>('/event/privacy', [
      { key: 'evId', value: eventId.toString() },
      { key: 'privacy', value: privacy.toString() },
      { key: 'timestamp', value: Date.now().toString() }
    ])
    if (response.code !== 200) { throw new Error(response.message || '可见范围修改失败') }
  }
}
