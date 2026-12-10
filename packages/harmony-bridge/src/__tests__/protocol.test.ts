import { describe, expect, it } from "vitest";
import {
  BRIDGE_ASYNC_METHODS,
  BRIDGE_GLOBAL_NAME,
  BRIDGE_SYNC_METHODS,
  BRIDGE_VERSION,
  DEFAULT_PLATFORM_INFO,
  DEFAULT_SAFE_AREA_INSETS,
  HARMONY_EVENTS,
  HARMONY_EVENT_NAMES,
  SHIM_GLOBAL_NAME,
  VIRTUAL_HOST,
  VIRTUAL_ORIGIN,
  normalizeBundleMode,
  normalizeColorMode,
  parseNotificationPayload,
  parsePlatformInfo,
  parseSafeAreaInsets,
  parseTrustedTlsHosts,
  serializeNotificationPayload,
  serializePlatformInfo,
  serializeSafeAreaInsets,
  serializeTrustedTlsHosts,
} from "../protocol.js";

describe("protocol constants and helpers", () => {
  it("exports expected virtual origin and bridge constants", () => {
    expect(VIRTUAL_HOST).toBe("t3code.local");
    expect(VIRTUAL_ORIGIN).toBe("https://t3code.local");
    expect(BRIDGE_GLOBAL_NAME).toBe("t3HarmonyBridge");
    expect(SHIM_GLOBAL_NAME).toBe("__T3_HARMONY__");
    expect(BRIDGE_VERSION).toBe("1.0.0");
    expect(HARMONY_EVENT_NAMES).toEqual([
      HARMONY_EVENTS.FOREGROUND,
      HARMONY_EVENTS.BACKGROUND,
      HARMONY_EVENTS.DEEPLINK,
      HARMONY_EVENTS.PASTE,
      HARMONY_EVENTS.INSETS,
      HARMONY_EVENTS.THEME,
      HARMONY_EVENTS.SHORTCUT,
      HARMONY_EVENTS.DEVICE,
    ]);
    expect(BRIDGE_SYNC_METHODS).toEqual([
      "getPlatformInfo",
      "getSafeAreaInsets",
      "getColorMode",
      "openServerHub",
    ]);
    expect(BRIDGE_ASYNC_METHODS).toEqual([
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
    ]);
  });

  it("parses and serializes platform info safely", () => {
    const info = {
      os: "HarmonyOS",
      deviceType: "2in1",
      sdkApi: 20,
      appVersion: "1.2.3",
      bundleMode: "bundled" as const,
      bridgeVersion: "1.0.0",
    };
    const serialized = serializePlatformInfo(info);
    expect(parsePlatformInfo(serialized)).toEqual(info);

    expect(parsePlatformInfo("not-json")).toEqual(DEFAULT_PLATFORM_INFO);
    expect(parsePlatformInfo(null)).toEqual(DEFAULT_PLATFORM_INFO);
    expect(
      parsePlatformInfo(JSON.stringify({ os: "OpenHarmony", sdkApi: -5, bundleMode: "direct" })),
    ).toEqual({
      ...DEFAULT_PLATFORM_INFO,
      os: "OpenHarmony",
      sdkApi: 0,
      bundleMode: "direct",
    });
  });

  it("parses and serializes safe area insets safely", () => {
    const insets = {
      top: 44,
      right: 0,
      bottom: 34,
      left: 0,
      keyboardHeight: 280,
    };
    expect(parseSafeAreaInsets(serializeSafeAreaInsets(insets))).toEqual(insets);
    expect(parseSafeAreaInsets("{bad")).toEqual(DEFAULT_SAFE_AREA_INSETS);
    expect(parseSafeAreaInsets({ top: -10, bottom: 20, keyboardHeight: Number.NaN })).toEqual({
      top: 0,
      right: 0,
      bottom: 20,
      left: 0,
      keyboardHeight: 0,
    });
  });

  it("normalizes color mode and bundle mode", () => {
    expect(normalizeColorMode("dark")).toBe("dark");
    expect(normalizeColorMode("  DARK ")).toBe("dark");
    expect(normalizeColorMode("light")).toBe("light");
    expect(normalizeColorMode("invalid")).toBe("light");
    expect(normalizeColorMode(undefined)).toBe("light");

    expect(normalizeBundleMode("direct")).toBe("direct");
    expect(normalizeBundleMode("DIRECT")).toBe("direct");
    expect(normalizeBundleMode("bundled")).toBe("bundled");
    expect(normalizeBundleMode("other")).toBe("bundled");
  });

  it("serializes and parses notification payloads", () => {
    const payload = {
      title: "Agent finished",
      body: "PR ready for review",
      tag: "thread-1",
      silent: false,
      threadId: "t_123",
    };
    const json = serializeNotificationPayload(payload);
    expect(parseNotificationPayload(json)).toEqual(payload);
    expect(parseNotificationPayload(JSON.stringify({ title: "  " }))).toBeNull();
    expect(parseNotificationPayload("invalid")).toBeNull();
  });

  it("deduplicates and normalizes trusted TLS hosts", () => {
    const raw = serializeTrustedTlsHosts(["192.168.1.10", "MY-MAC.LOCAL", "my-mac.local", "  "]);
    expect(parseTrustedTlsHosts(raw)).toEqual(["192.168.1.10", "my-mac.local"]);
    expect(parseTrustedTlsHosts("invalid")).toEqual([]);
  });
});
