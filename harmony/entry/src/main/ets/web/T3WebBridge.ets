import { common, Want } from '@kit.AbilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AppStorageKeys,
  AppThemeMode,
  DeviceFormFactor,
  HealthProbeResult,
  NotificationPayload,
  ParsedPairingLink,
  PlatformInfo,
  SafeAreaInsets,
  ServerMode,
  ServerProfile,
  ServerProfileData
} from '../model/Types';
import { ClipboardService } from '../services/ClipboardService';
import { NotificationService } from '../services/NotificationService';
import { ServerProfileStore } from '../services/ServerProfileStore';

const LOG_DOMAIN: number = 0x3306;
const LOG_TAG: string = 'T3WebBridge';

export const APP_VERSION_NAME: string = '0.1.15-harmony.1';
export const BRIDGE_VERSION: string = '1.0.0';

export interface T3WebBridgeCallbacks {
  onOpenServerHub: () => void;
  onConnectProfile: (profile: ServerProfile) => void;
  getCurrentBundleMode: () => ServerMode;
  getCurrentWebUrl: () => string;
}

export class T3WebBridge {
  static readonly SYNC_METHOD_LIST: Array<string> = [
    'getPlatformInfo',
    'getSafeAreaInsets',
    'getColorMode',
    'openServerHub'
  ];

  static readonly ASYNC_METHOD_LIST: Array<string> = [
    'copyText',
    'openExternal',
    'showNotification',
    'getServerProfiles',
    'saveServerProfile',
    'deleteServerProfile',
    'connectServerProfile',
    'trustHostTls',
    'getTrustedTlsHosts',
    'consumePendingDeepLink'
  ];

  private context: common.UIAbilityContext;
  private callbacks: T3WebBridgeCallbacks;

  constructor(context: common.UIAbilityContext, callbacks: T3WebBridgeCallbacks) {
    this.context = context;
    this.callbacks = callbacks;
  }

  private isTrustedBridgeOrigin(): boolean {
    const currentUrl: string = this.callbacks.getCurrentWebUrl();
    if (typeof currentUrl !== 'string' || currentUrl.trim().length === 0) {
      return false;
    }
    return ServerProfileStore.isAllowedOrigin(currentUrl);
  }

  // --- Sync methods ---

  getPlatformInfo(): string {
    const formFactor: DeviceFormFactor =
      (AppStorage.get<DeviceFormFactor>(AppStorageKeys.DEVICE_FORM_FACTOR) ?? 'phone');
    const winW: number = AppStorage.get<number>(AppStorageKeys.WINDOW_WIDTH_VP) ?? 0;
    const winH: number = AppStorage.get<number>(AppStorageKeys.WINDOW_HEIGHT_VP) ?? 0;
    const osName: string = deviceInfo.osFullName && deviceInfo.osFullName.length > 0
      ? deviceInfo.osFullName
      : 'HarmonyOS';

    const info: PlatformInfo = {
      os: osName.indexOf('OpenHarmony') >= 0 ? 'OpenHarmony' : 'HarmonyOS',
      deviceType: formFactor,
      sdkApi: deviceInfo.sdkApiVersion,
      appVersion: APP_VERSION_NAME,
      bundleMode: this.callbacks.getCurrentBundleMode(),
      bridgeVersion: BRIDGE_VERSION,
      osFullName: osName,
      windowWidth: winW,
      windowHeight: winH
    };
    return JSON.stringify(info);
  }

  getSafeAreaInsets(): string {
    const insets: SafeAreaInsets = {
      top: AppStorage.get<number>(AppStorageKeys.SAFE_TOP_VP) ?? 0,
      right: AppStorage.get<number>(AppStorageKeys.SAFE_RIGHT_VP) ?? 0,
      bottom: AppStorage.get<number>(AppStorageKeys.SAFE_BOTTOM_VP) ?? 0,
      left: AppStorage.get<number>(AppStorageKeys.SAFE_LEFT_VP) ?? 0,
      keyboardHeight: AppStorage.get<number>(AppStorageKeys.KEYBOARD_HEIGHT_VP) ?? 0
    };
    return JSON.stringify(insets);
  }

  getColorMode(): string {
    const theme: AppThemeMode =
      AppStorage.get<AppThemeMode>(AppStorageKeys.THEME_MODE) ?? 'dark';
    return theme;
  }

  openServerHub(): void {
    this.callbacks.onOpenServerHub();
  }

  // --- Async methods ---

  async copyText(text: string): Promise<boolean> {
    if (typeof text !== 'string') {
      return false;
    }
    return await ClipboardService.copyText(text);
  }

  async openExternal(url: string): Promise<boolean> {
    if (typeof url !== 'string') {
      return false;
    }
    const trimmed: string = url.trim();
    const lower: string = trimmed.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Blocked non-http(s) external URL: %{public}s', trimmed);
      return false;
    }
    try {
      const want: Want = {
        action: 'ohos.want.action.viewData',
        entities: ['entity.system.browsable'],
        uri: trimmed
      };
      await this.context.startAbility(want);
      return true;
    } catch (err) {
      const bErr: BusinessError = err as BusinessError;
      hilog.error(
        LOG_DOMAIN,
        LOG_TAG,
        'openExternal failed (code=%{public}d): %{public}s',
        bErr.code ?? -1,
        bErr.message ?? String(err)
      );
      return false;
    }
  }

  async showNotification(payloadJson: string): Promise<boolean> {
    if (typeof payloadJson !== 'string' || payloadJson.trim().length === 0) {
      return false;
    }
    try {
      const parsed: NotificationPayload = JSON.parse(payloadJson) as NotificationPayload;
      const payload: NotificationPayload = {
        title: typeof parsed.title === 'string' ? parsed.title : 'T3 Code',
        body: typeof parsed.body === 'string' ? parsed.body : '',
        tag: typeof parsed.tag === 'string' ? parsed.tag : '',
        threadId: typeof parsed.threadId === 'string' ? parsed.threadId : ''
      };
      return await NotificationService.publish(this.context, payload);
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'showNotification parse failed: %{public}s', String(err));
      return false;
    }
  }

  async getServerProfiles(): Promise<string> {
    if (!this.isTrustedBridgeOrigin()) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Blocked getServerProfiles from untrusted origin');
      return '[]';
    }
    const store: ServerProfileStore = ServerProfileStore.getInstance();
    const profiles: Array<ServerProfile> = store.listProfiles();
    return JSON.stringify(profiles);
  }

  async saveServerProfile(profileJson: string): Promise<string> {
    if (!this.isTrustedBridgeOrigin()) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Blocked saveServerProfile from untrusted origin');
      return '';
    }
    if (typeof profileJson !== 'string' || profileJson.trim().length === 0) {
      return '';
    }
    try {
      const data: ServerProfileData = JSON.parse(profileJson) as ServerProfileData;
      if (!data || typeof data !== 'object') {
        return '';
      }
      const profile: ServerProfile = ServerProfile.fromData(data);
      const normalizedUrl: string = ServerProfileStore.normalizeServerUrl(profile.url);
      if (normalizedUrl.length === 0) {
        hilog.warn(LOG_DOMAIN, LOG_TAG, 'Rejected saveServerProfile with invalid server URL');
        return '';
      }
      const store: ServerProfileStore = ServerProfileStore.getInstance();
      const saved: ServerProfile = store.saveProfile(profile);
      return JSON.stringify(saved);
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'saveServerProfile failed: %{public}s', String(err));
      return '';
    }
  }

  async deleteServerProfile(id: string): Promise<boolean> {
    if (!this.isTrustedBridgeOrigin()) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Blocked deleteServerProfile from untrusted origin');
      return false;
    }
    if (typeof id !== 'string' || id.trim().length === 0) {
      return false;
    }
    return ServerProfileStore.getInstance().deleteProfile(id.trim());
  }

  async connectServerProfile(id: string): Promise<boolean> {
    if (!this.isTrustedBridgeOrigin()) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Blocked connectServerProfile from untrusted origin');
      return false;
    }
    if (typeof id !== 'string' || id.trim().length === 0) {
      return false;
    }
    const store: ServerProfileStore = ServerProfileStore.getInstance();
    const profile: ServerProfile | null = store.getProfileById(id.trim());
    if (profile === null) {
      return false;
    }
    store.setActiveProfileId(profile.id);
    this.callbacks.onConnectProfile(profile);
    return true;
  }

  async trustHostTls(host: string, trusted: boolean): Promise<boolean> {
    if (!this.isTrustedBridgeOrigin()) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Blocked trustHostTls from untrusted origin');
      return false;
    }
    if (typeof host !== 'string' || host.trim().length === 0) {
      return false;
    }
    ServerProfileStore.getInstance().setHostTrusted(host.trim(), trusted === true);
    return true;
  }

  async getTrustedTlsHosts(): Promise<string> {
    if (!this.isTrustedBridgeOrigin()) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Blocked getTrustedTlsHosts from untrusted origin');
      return '[]';
    }
    const hosts: Array<string> = ServerProfileStore.getInstance().getTrustedTlsHosts();
    return JSON.stringify(hosts);
  }

  async consumePendingDeepLink(): Promise<string> {
    if (!this.isTrustedBridgeOrigin()) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Blocked consumePendingDeepLink from untrusted origin');
      return '';
    }
    const pending: string = AppStorage.get<string>(AppStorageKeys.PENDING_DEEP_LINK) ?? '';
    if (pending.length > 0) {
      AppStorage.setOrCreate<string>(AppStorageKeys.PENDING_DEEP_LINK, '');
      const parsed: ParsedPairingLink = ServerProfileStore.parsePairingInput(pending);
      if (parsed.valid) {
        const store: ServerProfileStore = ServerProfileStore.getInstance();
        const label: string = parsed.label.length > 0 ? parsed.label : parsed.serverUrl;
        const saved: ServerProfile = store.saveProfile(
          new ServerProfile(
            `pair-${Date.now()}`,
            label,
            parsed.serverUrl,
            'bundled',
            parsed.token,
            false,
            Date.now()
          )
        );
        store.setActiveProfileId(saved.id);
      }
    }
    return pending;
  }

  // --- Native helper used by Server Hub UI ---

  async probeServerHealth(url: string): Promise<HealthProbeResult> {
    return await T3WebBridge.probeHealth(url);
  }

  static async probeHealth(rawUrl: string): Promise<HealthProbeResult> {
    const normalized: string = ServerProfileStore.normalizeServerUrl(rawUrl);
    if (normalized.length === 0) {
      const invalidResult: HealthProbeResult = {
        ok: false,
        statusCode: 0,
        latencyMs: 0,
        url: '',
        error: 'Invalid server URL'
      };
      return invalidResult;
    }
    const startedAt: number = Date.now();
    const httpClient: http.HttpRequest = http.createHttp();
    try {
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        connectTimeout: 5000,
        readTimeout: 5000,
        expectDataType: http.HttpDataType.STRING
      };
      const resp: http.HttpResponse = await httpClient.request(normalized, options);
      const latencyMs: number = Math.max(1, Date.now() - startedAt);
      const statusCode: number = resp.responseCode as number;
      const ok: boolean = statusCode >= 200 && statusCode < 500;
      const result: HealthProbeResult = {
        ok: ok,
        statusCode: statusCode,
        latencyMs: latencyMs,
        url: normalized,
        error: ok ? '' : `HTTP ${statusCode}`
      };
      return result;
    } catch (err) {
      const bErr: BusinessError = err as BusinessError;
      const latencyMs: number = Math.max(1, Date.now() - startedAt);
      const result: HealthProbeResult = {
        ok: false,
        statusCode: 0,
        latencyMs: latencyMs,
        url: normalized,
        error: bErr.message && bErr.message.length > 0 ? bErr.message : `Error ${bErr.code ?? -1}`
      };
      return result;
    } finally {
      httpClient.destroy();
    }
  }
}
