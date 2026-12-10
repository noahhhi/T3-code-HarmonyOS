export const VIRTUAL_HOST = "t3code.local" as const;
export const VIRTUAL_ORIGIN = `https://${VIRTUAL_HOST}` as const;
export const BRIDGE_GLOBAL_NAME = "t3HarmonyBridge" as const;
export const SHIM_GLOBAL_NAME = "__T3_HARMONY__" as const;
export const BRIDGE_VERSION = "1.0.0" as const;

export const HARMONY_EVENTS = {
  FOREGROUND: "t3harmony:foreground",
  BACKGROUND: "t3harmony:background",
  DEEPLINK: "t3harmony:deeplink",
  PASTE: "t3harmony:paste",
  INSETS: "t3harmony:insets",
  THEME: "t3harmony:theme",
  SHORTCUT: "t3harmony:shortcut",
  DEVICE: "t3harmony:device",
} as const;

export type HarmonyEventName = (typeof HARMONY_EVENTS)[keyof typeof HARMONY_EVENTS];

export const HARMONY_EVENT_NAMES: readonly HarmonyEventName[] = [
  HARMONY_EVENTS.FOREGROUND,
  HARMONY_EVENTS.BACKGROUND,
  HARMONY_EVENTS.DEEPLINK,
  HARMONY_EVENTS.PASTE,
  HARMONY_EVENTS.INSETS,
  HARMONY_EVENTS.THEME,
  HARMONY_EVENTS.SHORTCUT,
  HARMONY_EVENTS.DEVICE,
] as const;

export type HarmonyBundleMode = "bundled" | "direct";
export type HarmonyColorMode = "light" | "dark";
export type HarmonyDeviceType =
  | "phone"
  | "tablet"
  | "2in1"
  | "foldable"
  | "wearable"
  | "tv"
  | "unknown"
  | (string & {});

export interface HarmonyPlatformInfo {
  readonly os: string;
  readonly deviceType: HarmonyDeviceType;
  readonly sdkApi: number;
  readonly appVersion: string;
  readonly bundleMode: HarmonyBundleMode;
  readonly bridgeVersion: string;
}

export interface HarmonySafeAreaInsets {
  readonly top: number;
  readonly right: number;
  readonly bottom: number;
  readonly left: number;
  readonly keyboardHeight: number;
}

export interface HarmonyNotificationPayload {
  readonly title: string;
  readonly body?: string;
  readonly tag?: string;
  readonly silent?: boolean;
  readonly threadId?: string;
  readonly url?: string;
}

export type HarmonyShortcutAction =
  | "reload"
  | "server-hub"
  | "new-thread"
  | "focus-composer"
  | "key";

export interface HarmonyShortcutDetail {
  readonly action?: HarmonyShortcutAction;
  readonly key?: string;
  readonly code?: string;
  readonly ctrlKey?: boolean;
  readonly metaKey?: boolean;
  readonly altKey?: boolean;
  readonly shiftKey?: boolean;
}

/**
 * Exact JSBridge contract exposed on `window.t3HarmonyBridge` via ArkTS `javaScriptProxy`.
 * Sync methods return primitives or JSON strings synchronously; async methods return Promises.
 */
export interface T3HarmonyBridgeApi {
  // Sync methods
  getPlatformInfo(): string;
  getSafeAreaInsets(): string;
  getColorMode(): string;
  openServerHub(): void;

  // Async methods
  copyText(text: string): Promise<boolean>;
  openExternal(url: string): Promise<boolean>;
  showNotification(payloadJson: string): Promise<boolean>;
  getServerProfiles(): Promise<string>;
  saveServerProfile(profileJson: string): Promise<string>;
  deleteServerProfile(id: string): Promise<boolean>;
  connectServerProfile(id: string): Promise<boolean>;
  trustHostTls(host: string, trusted: boolean): Promise<boolean>;
  getTrustedTlsHosts(): Promise<string>;
  consumePendingDeepLink(): Promise<string>;
}

export const BRIDGE_SYNC_METHODS = [
  "getPlatformInfo",
  "getSafeAreaInsets",
  "getColorMode",
  "openServerHub",
] as const satisfies readonly (keyof T3HarmonyBridgeApi)[];

export const BRIDGE_ASYNC_METHODS = [
  "copyText",
  "openExternal",
  "showNotification",
  "getServerProfiles",
  "saveServerProfile",
  "deleteServerProfile",
  "connectServerProfile",
  "trustHostTls",
  "getTrustedTlsHosts",
  "consumePendingDeepLink",
] as const satisfies readonly (keyof T3HarmonyBridgeApi)[];

export const DEFAULT_PLATFORM_INFO: HarmonyPlatformInfo = {
  os: "HarmonyOS",
  deviceType: "unknown",
  sdkApi: 0,
  appVersion: "0.0.0",
  bundleMode: "bundled",
  bridgeVersion: BRIDGE_VERSION,
};

export const DEFAULT_SAFE_AREA_INSETS: HarmonySafeAreaInsets = {
  top: 0,
  right: 0,
  bottom: 0,
  left: 0,
  keyboardHeight: 0,
};

export function safeJsonParse<T>(raw: string | null | undefined): T | null {
  if (typeof raw !== "string") {
    return null;
  }
  const trimmed = raw.trim();
  if (!trimmed) {
    return null;
  }
  try {
    return JSON.parse(trimmed) as T;
  } catch {
    return null;
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function toNonNegativeFiniteNumber(value: unknown, fallback = 0): number {
  if (typeof value === "number" && Number.isFinite(value) && value >= 0) {
    return value;
  }
  if (typeof value === "string" && value.trim().length > 0) {
    const parsed = Number(value);
    if (Number.isFinite(parsed) && parsed >= 0) {
      return parsed;
    }
  }
  return fallback;
}

function toNonEmptyString(value: unknown, fallback: string): string {
  if (typeof value === "string") {
    const trimmed = value.trim();
    if (trimmed.length > 0) {
      return trimmed;
    }
  }
  return fallback;
}

export function normalizeColorMode(raw: string | null | undefined): HarmonyColorMode {
  if (typeof raw !== "string") {
    return "light";
  }
  const normalized = raw.trim().toLowerCase();
  return normalized === "dark" ? "dark" : "light";
}

export function normalizeBundleMode(raw: unknown): HarmonyBundleMode {
  if (typeof raw === "string" && raw.trim().toLowerCase() === "direct") {
    return "direct";
  }
  return "bundled";
}

export function parsePlatformInfo(raw: string | null | undefined): HarmonyPlatformInfo {
  const parsed = safeJsonParse<unknown>(raw);
  if (!isRecord(parsed)) {
    return { ...DEFAULT_PLATFORM_INFO };
  }
  return {
    os: toNonEmptyString(parsed.os, DEFAULT_PLATFORM_INFO.os),
    deviceType: toNonEmptyString(parsed.deviceType, DEFAULT_PLATFORM_INFO.deviceType),
    sdkApi: Math.floor(toNonNegativeFiniteNumber(parsed.sdkApi, DEFAULT_PLATFORM_INFO.sdkApi)),
    appVersion: toNonEmptyString(parsed.appVersion, DEFAULT_PLATFORM_INFO.appVersion),
    bundleMode: normalizeBundleMode(parsed.bundleMode),
    bridgeVersion: toNonEmptyString(parsed.bridgeVersion, BRIDGE_VERSION),
  };
}

export function serializePlatformInfo(info: HarmonyPlatformInfo): string {
  return JSON.stringify({
    os: toNonEmptyString(info.os, DEFAULT_PLATFORM_INFO.os),
    deviceType: toNonEmptyString(info.deviceType, DEFAULT_PLATFORM_INFO.deviceType),
    sdkApi: Math.floor(toNonNegativeFiniteNumber(info.sdkApi, 0)),
    appVersion: toNonEmptyString(info.appVersion, DEFAULT_PLATFORM_INFO.appVersion),
    bundleMode: normalizeBundleMode(info.bundleMode),
    bridgeVersion: toNonEmptyString(info.bridgeVersion, BRIDGE_VERSION),
  });
}

export function parseSafeAreaInsets(
  raw: string | Partial<HarmonySafeAreaInsets> | null | undefined,
): HarmonySafeAreaInsets {
  const source: unknown = typeof raw === "string" ? safeJsonParse<unknown>(raw) : raw;
  if (!isRecord(source)) {
    return { ...DEFAULT_SAFE_AREA_INSETS };
  }
  return {
    top: toNonNegativeFiniteNumber(source.top, 0),
    right: toNonNegativeFiniteNumber(source.right, 0),
    bottom: toNonNegativeFiniteNumber(source.bottom, 0),
    left: toNonNegativeFiniteNumber(source.left, 0),
    keyboardHeight: toNonNegativeFiniteNumber(source.keyboardHeight, 0),
  };
}

export function serializeSafeAreaInsets(insets: HarmonySafeAreaInsets): string {
  const normalized = parseSafeAreaInsets(insets);
  return JSON.stringify(normalized);
}

export function serializeNotificationPayload(payload: HarmonyNotificationPayload): string {
  const normalized: Record<string, unknown> = {
    title: String(payload.title ?? ""),
  };
  if (typeof payload.body === "string") {
    normalized.body = payload.body;
  }
  if (typeof payload.tag === "string" && payload.tag.length > 0) {
    normalized.tag = payload.tag;
  }
  if (typeof payload.silent === "boolean") {
    normalized.silent = payload.silent;
  }
  if (typeof payload.threadId === "string" && payload.threadId.length > 0) {
    normalized.threadId = payload.threadId;
  }
  if (typeof payload.url === "string" && payload.url.length > 0) {
    normalized.url = payload.url;
  }
  return JSON.stringify(normalized);
}

export function parseNotificationPayload(
  raw: string | null | undefined,
): HarmonyNotificationPayload | null {
  const parsed = safeJsonParse<unknown>(raw);
  if (!isRecord(parsed) || typeof parsed.title !== "string") {
    return null;
  }
  const title = parsed.title.trim();
  if (!title) {
    return null;
  }
  return {
    title,
    ...(typeof parsed.body === "string" ? { body: parsed.body } : {}),
    ...(typeof parsed.tag === "string" && parsed.tag.length > 0 ? { tag: parsed.tag } : {}),
    ...(typeof parsed.silent === "boolean" ? { silent: parsed.silent } : {}),
    ...(typeof parsed.threadId === "string" && parsed.threadId.length > 0
      ? { threadId: parsed.threadId }
      : {}),
    ...(typeof parsed.url === "string" && parsed.url.length > 0 ? { url: parsed.url } : {}),
  };
}

export function parseTrustedTlsHosts(raw: string | null | undefined): string[] {
  const parsed = safeJsonParse<unknown>(raw);
  if (!Array.isArray(parsed)) {
    return [];
  }
  const unique = new Set<string>();
  for (const item of parsed) {
    if (typeof item === "string") {
      const normalized = item.trim().toLowerCase();
      if (normalized.length > 0) {
        unique.add(normalized);
      }
    }
  }
  return [...unique];
}

export function serializeTrustedTlsHosts(hosts: readonly string[]): string {
  const unique = new Set<string>();
  for (const host of hosts) {
    const normalized = host.trim().toLowerCase();
    if (normalized.length > 0) {
      unique.add(normalized);
    }
  }
  return JSON.stringify([...unique]);
}
