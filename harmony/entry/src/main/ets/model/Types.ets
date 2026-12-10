export type ServerMode = 'bundled' | 'direct';
export type DeviceFormFactor = 'phone' | 'tablet' | '2in1';
export type AppLifecycleState = 'foreground' | 'background';
export type AppThemeMode = 'dark' | 'light';

export class AppStorageKeys {
  static readonly SAFE_TOP_VP: string = 't3_safe_top_vp';
  static readonly SAFE_BOTTOM_VP: string = 't3_safe_bottom_vp';
  static readonly SAFE_LEFT_VP: string = 't3_safe_left_vp';
  static readonly SAFE_RIGHT_VP: string = 't3_safe_right_vp';
  static readonly KEYBOARD_HEIGHT_VP: string = 't3_keyboard_height_vp';
  static readonly THEME_MODE: string = 't3_theme_mode';
  static readonly DEVICE_FORM_FACTOR: string = 't3_device_form_factor';
  static readonly LIFECYCLE_STATE: string = 't3_lifecycle_state';
  static readonly LIFECYCLE_SEQ: string = 't3_lifecycle_seq';
  static readonly PENDING_DEEP_LINK: string = 't3_pending_deep_link';
  static readonly WINDOW_WIDTH_VP: string = 't3_window_width_vp';
  static readonly WINDOW_HEIGHT_VP: string = 't3_window_height_vp';
  static readonly FOLD_STATUS: string = 't3_fold_status';
}

export interface ServerProfileData {
  id: string;
  name: string;
  url: string;
  mode: ServerMode;
  token?: string;
  trustSelfSigned?: boolean;
  lastConnectedAt?: number;
}

export class ServerProfile implements ServerProfileData {
  id: string;
  name: string;
  url: string;
  mode: ServerMode;
  token: string;
  trustSelfSigned: boolean;
  lastConnectedAt: number;

  constructor(
    id: string,
    name: string,
    url: string,
    mode: ServerMode,
    token: string = '',
    trustSelfSigned: boolean = false,
    lastConnectedAt: number = 0
  ) {
    this.id = id;
    this.name = name;
    this.url = url;
    this.mode = mode;
    this.token = token;
    this.trustSelfSigned = trustSelfSigned;
    this.lastConnectedAt = lastConnectedAt;
  }

  static fromData(data: ServerProfileData): ServerProfile {
    const id: string = typeof data.id === 'string' ? data.id : '';
    const name: string = typeof data.name === 'string' ? data.name : '';
    const url: string = typeof data.url === 'string' ? data.url : '';
    const mode: ServerMode = data.mode === 'direct' ? 'direct' : 'bundled';
    const token: string = typeof data.token === 'string' ? data.token : '';
    const trustSelfSigned: boolean = data.trustSelfSigned === true;
    const lastConnectedAt: number =
      typeof data.lastConnectedAt === 'number' && !isNaN(data.lastConnectedAt)
        ? data.lastConnectedAt
        : 0;
    return new ServerProfile(
      id,
      name,
      url,
      mode,
      token,
      trustSelfSigned,
      lastConnectedAt
    );
  }

  clone(): ServerProfile {
    return new ServerProfile(
      this.id,
      this.name,
      this.url,
      this.mode,
      this.token,
      this.trustSelfSigned,
      this.lastConnectedAt
    );
  }
}

export interface SafeAreaInsets {
  top: number;
  bottom: number;
  left: number;
  right: number;
  keyboardHeight: number;
}

export interface PlatformInfo {
  os: string;
  deviceType: DeviceFormFactor;
  sdkApi: number;
  appVersion: string;
  bundleMode: ServerMode;
  bridgeVersion: string;
  osFullName?: string;
  windowWidth?: number;
  windowHeight?: number;
}

export interface NotificationPayload {
  title: string;
  body: string;
  tag?: string;
  threadId?: string;
}

export interface HealthProbeResult {
  ok: boolean;
  statusCode: number;
  latencyMs: number;
  url: string;
  error: string;
}

export interface BridgeActionResult {
  ok: boolean;
  message: string;
}

export interface ParsedPairingLink {
  valid: boolean;
  serverUrl: string;
  token: string;
  label: string;
  rawInput: string;
}
