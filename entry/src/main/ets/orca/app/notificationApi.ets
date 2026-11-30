import { common } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from './ConnectionService';
import { appearanceStore } from '../../pages/AppearancePrefs';
import { OrcaRpcClient, RpcCallResult, RpcEnvelope } from '../protocol/rpc';

// notifications.subscribe frames: {type:'ready',subscriptionId,epoch} then dispatch/dismiss events,
// and {type:'end'} on cleanup. Wire: src/main/runtime/push/notifications/
// runtime-mobile-notification-controller.ts, src/main/runtime/rpc/methods/notifications/notifications.ts.
const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const NOTIFICATION_ID_BASE: number = 7100;

/** Subset of MobileNotificationDispatchEvent this client reads. */
interface WireNotification {
  type?: string;
  source?: string;
  agentState?: string;
  title?: string;
  body?: string;
  notificationId?: string;
  notificationSeq?: number;
  notificationEpoch?: string;
  desktopAllowed?: boolean;
  legacySocketAllowed?: boolean;
}

interface WireReady {
  type?: string;
  epoch?: string;
}

interface MissedReply {
  notifications?: WireNotification[];
  epoch?: string;
}

class SubscribeParams {
  includeDesktopSuppressed: boolean = false;
}

class MissedParams {
  lastSeenSeq: number = 0;
  epoch: string | undefined = undefined;
  includeDesktopSuppressed: boolean = false;
}

let streamId: string = '';
let lastSeenSeq: number = 0;
let epoch: string = '';
let notified: string[] = [];
let enabled: boolean = false;
/** Asked once per launch; a refusal is not re-prompted on every reconnect. */
let permissionAsked: boolean = false;

function remember(key: string): boolean {
  if (key.length === 0 || notified.indexOf(key) >= 0) {
    return key.length === 0;
  }
  notified.push(key);
  if (notified.length > 100) {
    notified.shift();
  }
  return true;
}

function wanted(source: string, agentState: string): boolean {
  const prefs = appearanceStore();
  // The one-time channel probe is not a real reminder; it must not depend on the switches.
  if (source === 'test') {
    return true;
  }
  if (!prefs.notifyEnabled) {
    return false;
  }
  if (source === 'agent-task-complete') {
    // Blocked / waiting agents are the ones a person must answer; those follow the approval switch.
    const needsInput = agentState === 'blocked' || agentState === 'waiting' || agentState === 'needs-input';
    return needsInput ? prefs.notifyApprovals : prefs.notifyTasksDone;
  }
  if (source === 'terminal-bell' || source === 'plugin') {
    return prefs.notifyApprovals;
  }
  return false;
}

/** The host's own words, clipped; the system notification card is narrow. */
function clip(value: string, max: number): string {
  const flat = value.replace(/\s+/g, ' ').trim();
  return flat.length > max ? flat.substring(0, max - 1) + '…' : flat;
}

async function publish(event: WireNotification): Promise<void> {
  const source = event.source !== undefined ? event.source : '';
  const agentState = event.agentState !== undefined ? event.agentState : '';
  // A suppressed event belongs to the desktop's own banner.
  if (event.desktopAllowed === false || event.legacySocketAllowed === false) {
    return;
  }
  if (!wanted(source, agentState)) {
    return;
  }
  const title = event.title !== undefined ? event.title : '';
  const body = event.body !== undefined ? event.body : '';
  if (title.length === 0 && body.length === 0) {
    return;
  }
  const seq = event.notificationSeq;
  if (!remember(event.notificationId !== undefined ? event.notificationId : `${epoch}:${seq}`)) {
    return;
  }
  const id = NOTIFICATION_ID_BASE + (seq !== undefined ? seq % 800 : 0);
  const request: notificationManager.NotificationRequest = {
    id: id,
    content: {
      notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
      normal: { title: clip(title, 60), text: clip(body, 180) }
    }
  };
  try {
    await notificationManager.publish(request);
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'publish failed: %{public}s', err instanceof Error ? err.message : 'unknown');
  }
}

/** Sequences missed while the socket was reaped; the host replays them by watermark. */
function catchUp(client: OrcaRpcClient): void {
  // No watermark yet means a first connect: the live stream covers it, and seq 0 would replay the
  // host's whole retained log as system banners.
  if (lastSeenSeq <= 0) {
    return;
  }
  const params = new MissedParams();
  params.lastSeenSeq = lastSeenSeq;
  if (epoch.length > 0) {
    params.epoch = epoch;
  }
  client.call<MissedReply>('notifications.getMissedSince', params, '').then(
    (reply: RpcCallResult<MissedReply>): void => {
      const missed = reply.result.notifications;
      if (missed === undefined) {
        return;
      }
      for (let i = 0; i < missed.length; i++) {
        const event = missed[i];
        if (event.notificationSeq !== undefined && event.notificationSeq > lastSeenSeq) {
          lastSeenSeq = event.notificationSeq;
        }
        publish(event);
      }
    }, (): void => {});
}

/** Opens the host's notification stream; a reconnect replaces it rather than stacking a second one. */
export function startNotifications(service: ConnectionService, context: common.UIAbilityContext): void {
  stopNotifications(service);
  // Subscribed even with the master switch off: the switch is read per event, so turning it on in
  // Settings takes effect without a reconnect.
  if (!service.isConnected()) {
    return;
  }
  let client: OrcaRpcClient;
  try {
    client = service.rpcClient('');
  } catch (err) {
    hilog.warn(DOMAIN, TAG, 'notification stream unavailable: %{public}s',
      err instanceof Error ? err.message : 'unknown');
    return;
  }
  enabled = true;
  if (!permissionAsked) {
    permissionAsked = true;
    notificationManager.requestEnableNotification(context).then((): void => {
      hilog.info(DOMAIN, TAG, 'notifications enabled');
      // The API resolves success even when the answer was No, so this probe is the only proof the
      // channel works; it also tells the user the switch took effect.
      const probe: WireNotification = {
        source: 'test',
        title: 'Orca 通知已开启',
        body: 'Agent 需要你批准、任务完成时会在这里提醒。可在设置里关掉。'
      };
      publish(probe);
    }).catch((err: Error): void => {
      // A refusal sticks; the user turns it on for this app in Settings.
      hilog.warn(DOMAIN, TAG, 'notifications not enabled: %{public}s', err.message);
    });
  }
  streamId = client.subscribe('notifications.subscribe', new SubscribeParams(),
    (envelope: RpcEnvelope): void => {
      if (!enabled || !envelope.ok) {
        return;
      }
      const frame = envelope.result as WireNotification;
      if (frame === undefined || frame.type === 'ready') {
        const ready = envelope.result as WireReady;
        if (ready.epoch !== undefined && ready.epoch.length > 0) {
          epoch = ready.epoch;
        }
        catchUp(client);
        return;
      }
      if (frame.type !== 'notification') {
        return;
      }
      if (frame.notificationSeq !== undefined) {
        lastSeenSeq = frame.notificationSeq;
      }
      if (frame.notificationEpoch !== undefined) {
        epoch = frame.notificationEpoch;
      }
      publish(frame);
    });
}

export function stopNotifications(service: ConnectionService): void {
  enabled = false;
  if (streamId.length === 0) {
    return;
  }
  try {
    service.rpcClient('').unsubscribeStream(streamId);
  } catch (err) {
    // Socket already gone: nothing to detach from.
  }
  streamId = '';
}
