import { common, Want, wantAgent, WantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { NotificationPayload } from '../model/Types';

const LOG_DOMAIN: number = 0x3304;
const LOG_TAG: string = 'T3Notification';

const BUNDLE_NAME: string = 'dev.t3code.harmonyos';
const ABILITY_NAME: string = 'EntryAbility';

export class NotificationService {
  private static nextNotificationId: number = 2000;

  static async ensurePermission(context: common.UIAbilityContext): Promise<boolean> {
    try {
      const enabled: boolean = await notificationManager.isNotificationEnabled();
      if (enabled) {
        return true;
      }
      await notificationManager.requestEnableNotification(context);
      return await notificationManager.isNotificationEnabled();
    } catch (err) {
      const bErr: BusinessError = err as BusinessError;
      hilog.warn(
        LOG_DOMAIN,
        LOG_TAG,
        'ensurePermission failed (code=%{public}d): %{public}s',
        bErr.code ?? -1,
        bErr.message ?? String(err)
      );
      return false;
    }
  }

  static async publish(
    context: common.UIAbilityContext,
    payload: NotificationPayload
  ): Promise<boolean> {
    try {
      const enabled: boolean = await notificationManager.isNotificationEnabled();
      if (!enabled) {
        const granted: boolean = await NotificationService.ensurePermission(context);
        if (!granted) {
          return false;
        }
      }

      const notifId: number = NotificationService.nextNotificationId;
      NotificationService.nextNotificationId += 1;

      const targetWant: Want = {
        bundleName: BUNDLE_NAME,
        abilityName: ABILITY_NAME
      };

      const wantAgentInfo: wantAgent.WantAgentInfo = {
        wants: [targetWant],
        actionType: wantAgent.OperationType.START_ABILITY,
        requestCode: notifId,
        actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      };
      const agentObj: WantAgent = await wantAgent.getWantAgent(wantAgentInfo);

      const titleText: string = payload.title.trim().length > 0 ? payload.title.trim() : 'T3 Code';
      const bodyText: string = payload.body.trim().length > 0 ? payload.body.trim() : 'Task update';

      const request: notificationManager.NotificationRequest = {
        id: notifId,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: titleText,
            text: bodyText
          }
        },
        wantAgent: agentObj
      };

      await notificationManager.publish(request);
      return true;
    } catch (err) {
      const bErr: BusinessError = err as BusinessError;
      hilog.error(
        LOG_DOMAIN,
        LOG_TAG,
        'publish failed (code=%{public}d): %{public}s',
        bErr.code ?? -1,
        bErr.message ?? String(err)
      );
      return false;
    }
  }
}
