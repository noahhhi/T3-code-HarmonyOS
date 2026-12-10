// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  BRIDGE_GLOBAL_NAME,
  HARMONY_EVENTS,
  SHIM_GLOBAL_NAME,
  type T3HarmonyBridgeApi,
} from "../protocol.js";
import {
  installHarmonyWebShim,
  type HarmonyBridgeWindow,
  type HarmonyShimRuntime,
} from "../webShim.js";

function createMockBridge(
  overrides: Partial<T3HarmonyBridgeApi> = {},
): T3HarmonyBridgeApi {
  return {
    getPlatformInfo: vi.fn(() =>
      JSON.stringify({
        os: "HarmonyOS",
        deviceType: "phone",
        sdkApi: 20,
        appVersion: "1.0.0",
        bundleMode: "bundled",
        bridgeVersion: "1.0.0",
      }),
    ),
    getSafeAreaInsets: vi.fn(() =>
      JSON.stringify({
        top: 44,
        right: 0,
        bottom: 28,
        left: 0,
        keyboardHeight: 0,
      }),
    ),
    getColorMode: vi.fn(() => "dark"),
    openServerHub: vi.fn(),
    copyText: vi.fn(async () => true),
    openExternal: vi.fn(async () => true),
    showNotification: vi.fn(async () => true),
    getServerProfiles: vi.fn(async () => "[]"),
    saveServerProfile: vi.fn(async (p) => p),
    deleteServerProfile: vi.fn(async () => true),
    connectServerProfile: vi.fn(async () => true),
    trustHostTls: vi.fn(async () => true),
    getTrustedTlsHosts: vi.fn(async () => "[]"),
    consumePendingDeepLink: vi.fn(async () => ""),
    ...overrides,
  };
}

describe("installHarmonyWebShim", () => {
  const win = window as HarmonyBridgeWindow;
  let activeRuntime: HarmonyShimRuntime | null = null;

  beforeEach(() => {
    document.body.innerHTML = "";
    document.documentElement.removeAttribute("data-t3-harmony-os");
    document.documentElement.removeAttribute("data-t3-harmony-device");
    document.documentElement.removeAttribute("data-t3-harmony-theme");
    document.documentElement.style.cssText = "";
    delete win[BRIDGE_GLOBAL_NAME];
    delete win[SHIM_GLOBAL_NAME];
    delete (win as unknown as Record<string, unknown>).desktopBridge;
  });

  afterEach(() => {
    activeRuntime?.uninstall();
    activeRuntime = null;
    delete win[BRIDGE_GLOBAL_NAME];
    delete win[SHIM_GLOBAL_NAME];
    delete (win as unknown as Record<string, unknown>).desktopBridge;
  });

  it("does nothing and returns null when window.t3HarmonyBridge is absent", () => {
    const runtime = installHarmonyWebShim(win);
    expect(runtime).toBeNull();
    expect(win[SHIM_GLOBAL_NAME]).toBeUndefined();
    expect("desktopBridge" in win).toBe(false);
  });

  it("applies initial safe-area CSS vars and attributes without touching window.desktopBridge", () => {
    const bridge = createMockBridge();
    win[BRIDGE_GLOBAL_NAME] = bridge;

    activeRuntime = installHarmonyWebShim(win);
    expect(activeRuntime).not.toBeNull();
    expect(activeRuntime?.installed).toBe(true);
    expect(win[SHIM_GLOBAL_NAME]).toBe(activeRuntime);

    // Idempotent second call returns same instance
    expect(installHarmonyWebShim(win)).toBe(activeRuntime);

    // CRITICAL: must NEVER set or touch window.desktopBridge
    expect((win as unknown as Record<string, unknown>).desktopBridge).toBeUndefined();
    expect("desktopBridge" in win).toBe(false);

    const root = document.documentElement;
    expect(root.getAttribute("data-t3-harmony-os")).toBe("HarmonyOS");
    expect(root.getAttribute("data-t3-harmony-device")).toBe("phone");
    expect(root.getAttribute("data-t3-harmony-theme")).toBe("dark");
    expect(root.style.getPropertyValue("--t3-safe-top")).toBe("44px");
    expect(root.style.getPropertyValue("--t3-safe-right")).toBe("0px");
    expect(root.style.getPropertyValue("--t3-safe-bottom")).toBe("28px");
    expect(root.style.getPropertyValue("--t3-safe-left")).toBe("0px");
    expect(root.style.getPropertyValue("--t3-keyboard-height")).toBe("0px");
  });

  it("delegates external http(s) window.open to bridge.openExternal while keeping same-origin calls", () => {
    const originalOpen = vi.fn(() => null);
    win.open = originalOpen;
    const bridge = createMockBridge();
    win[BRIDGE_GLOBAL_NAME] = bridge;

    activeRuntime = installHarmonyWebShim(win);

    // External URL -> openExternal
    win.open("https://github.com/pingdotgg/t3code", "_blank");
    expect(bridge.openExternal).toHaveBeenCalledWith("https://github.com/pingdotgg/t3code");
    expect(originalOpen).not.toHaveBeenCalled();

    // Virtual app URL -> original window.open
    win.open("https://t3code.local/settings", "_self");
    expect(originalOpen).toHaveBeenCalledWith("https://t3code.local/settings", "_self", undefined);

    // Same-origin relative path -> original window.open
    win.open("/threads/123");
    expect(originalOpen).toHaveBeenCalledWith("/threads/123", undefined, undefined);
  });

  it("installs a spec-compatible Notification shim when absent or denied", async () => {
    delete (win as unknown as Record<string, unknown>).Notification;
    const bridge = createMockBridge();
    win[BRIDGE_GLOBAL_NAME] = bridge;

    activeRuntime = installHarmonyWebShim(win);

    expect(win.Notification).toBeDefined();
    expect(win.Notification.permission).toBe("granted");
    expect(await win.Notification.requestPermission()).toBe("granted");

    const onShow = vi.fn();
    const notification = new win.Notification("Task done", {
      body: "Build succeeded",
      tag: "thread-42",
      silent: true,
    });
    notification.addEventListener("show", onShow);

    await vi.waitFor(() => {
      expect(bridge.showNotification).toHaveBeenCalledTimes(1);
    });
    const sentPayload = JSON.parse(
      (bridge.showNotification as ReturnType<typeof vi.fn>).mock.calls[0]![0] as string,
    );
    expect(sentPayload).toEqual({
      title: "Task done",
      body: "Build succeeded",
      tag: "thread-42",
      silent: true,
    });
    await vi.waitFor(() => {
      expect(onShow).toHaveBeenCalledTimes(1);
    });

    const onClose = vi.fn();
    notification.addEventListener("close", onClose);
    notification.close();
    expect(onClose).toHaveBeenCalledTimes(1);
  });

  it("replaces denied native Notification with the HarmonyOS shim", () => {
    class DeniedNotification {
      static permission: NotificationPermission = "denied";
    }
    Object.defineProperty(win, "Notification", {
      value: DeniedNotification,
      configurable: true,
      writable: true,
    });

    const bridge = createMockBridge();
    win[BRIDGE_GLOBAL_NAME] = bridge;

    activeRuntime = installHarmonyWebShim(win);
    expect(win.Notification.permission).toBe("granted");
  });

  it("falls back to bridge.copyText when navigator.clipboard.writeText throws", async () => {
    const failingWriteText = vi.fn(async () => {
      throw new Error("ArkWeb clipboard denied");
    });
    Object.defineProperty(win.navigator, "clipboard", {
      value: { writeText: failingWriteText },
      configurable: true,
    });

    const bridge = createMockBridge();
    win[BRIDGE_GLOBAL_NAME] = bridge;

    activeRuntime = installHarmonyWebShim(win);
    await win.navigator.clipboard.writeText("hello harmony");

    expect(failingWriteText).toHaveBeenCalledWith("hello harmony");
    expect(bridge.copyText).toHaveBeenCalledWith("hello harmony");
  });

  it("handles native events via window.__T3_HARMONY__.dispatchNativeEvent", () => {
    const navigate = vi.fn();
    const reload = vi.fn();
    const bridge = createMockBridge();
    win[BRIDGE_GLOBAL_NAME] = bridge;

    activeRuntime = installHarmonyWebShim(win, { navigate, reload });

    // 1. Insets
    const insetsHandler = vi.fn();
    win.addEventListener(HARMONY_EVENTS.INSETS, insetsHandler);
    activeRuntime!.dispatchNativeEvent(
      HARMONY_EVENTS.INSETS,
      JSON.stringify({ top: 50, right: 8, bottom: 32, left: 8, keyboardHeight: 310 }),
    );
    expect(document.documentElement.style.getPropertyValue("--t3-safe-top")).toBe("50px");
    expect(document.documentElement.style.getPropertyValue("--t3-keyboard-height")).toBe("310px");
    expect(insetsHandler).toHaveBeenCalledTimes(1);

    // 2. Theme
    const themeHandler = vi.fn();
    win.addEventListener(HARMONY_EVENTS.THEME, themeHandler);
    activeRuntime!.dispatchNativeEvent(HARMONY_EVENTS.THEME, JSON.stringify({ colorMode: "light" }));
    expect(document.documentElement.getAttribute("data-t3-harmony-theme")).toBe("light");
    expect(themeHandler).toHaveBeenCalledTimes(1);

    // 3. Device
    activeRuntime!.dispatchNativeEvent(HARMONY_EVENTS.DEVICE, JSON.stringify({ deviceType: "2in1" }));
    expect(document.documentElement.getAttribute("data-t3-harmony-device")).toBe("2in1");

    // 4. Foreground dispatches BOTH window "online" and "t3harmony:foreground"
    const onlineHandler = vi.fn();
    const fgHandler = vi.fn();
    win.addEventListener("online", onlineHandler);
    win.addEventListener(HARMONY_EVENTS.FOREGROUND, fgHandler);
    activeRuntime!.dispatchNativeEvent(HARMONY_EVENTS.FOREGROUND);
    expect(onlineHandler).toHaveBeenCalledTimes(1);
    expect(fgHandler).toHaveBeenCalledTimes(1);

    // 5. Background
    const bgHandler = vi.fn();
    win.addEventListener(HARMONY_EVENTS.BACKGROUND, bgHandler);
    activeRuntime!.dispatchNativeEvent(HARMONY_EVENTS.BACKGROUND);
    expect(bgHandler).toHaveBeenCalledTimes(1);

    // 6. Deep link
    activeRuntime!.dispatchNativeEvent(
      HARMONY_EVENTS.DEEPLINK,
      JSON.stringify({ url: "t3code://pair?host=192.168.1.10:3773&token=t123&label=Home" }),
    );
    expect(navigate).toHaveBeenCalledWith(
      "https://t3code.local/pair?host=http%3A%2F%2F192.168.1.10%3A3773&token=t123&label=Home",
    );

    // 7. Shortcuts (reload, server-hub, and synthetic keydown)
    activeRuntime!.dispatchNativeEvent(
      HARMONY_EVENTS.SHORTCUT,
      JSON.stringify({ action: "reload" }),
    );
    expect(reload).toHaveBeenCalledTimes(1);

    activeRuntime!.dispatchNativeEvent(
      HARMONY_EVENTS.SHORTCUT,
      JSON.stringify({ action: "server-hub" }),
    );
    expect(bridge.openServerHub).toHaveBeenCalledTimes(1);

    const keydownHandler = vi.fn();
    win.addEventListener("keydown", keydownHandler);
    activeRuntime!.dispatchNativeEvent(
      HARMONY_EVENTS.SHORTCUT,
      JSON.stringify({ key: "k", code: "KeyK", ctrlKey: true }),
    );
    expect(keydownHandler).toHaveBeenCalledTimes(1);
    const keyEvent = keydownHandler.mock.calls[0]![0] as KeyboardEvent;
    expect(keyEvent.key).toBe("k");
    expect(keyEvent.ctrlKey).toBe(true);
  });

  it("handles paste into input, textarea, contenteditable, and pairing links", () => {
    const navigate = vi.fn();
    const bridge = createMockBridge();
    win[BRIDGE_GLOBAL_NAME] = bridge;

    activeRuntime = installHarmonyWebShim(win, { navigate });

    // Input insertion at caret
    const input = document.createElement("input");
    input.value = "hello world";
    document.body.appendChild(input);
    input.focus();
    input.setSelectionRange(5, 5);

    const inputSpy = vi.fn();
    input.addEventListener("input", inputSpy);
    activeRuntime!.dispatchNativeEvent(HARMONY_EVENTS.PASTE, JSON.stringify({ text: " Harmony" }));
    expect(input.value).toBe("hello Harmony world");
    expect(inputSpy).toHaveBeenCalledTimes(1);

    // Contenteditable insertion
    const editor = document.createElement("div");
    editor.setAttribute("contenteditable", "true");
    document.body.appendChild(editor);
    editor.focus();
    activeRuntime!.dispatchNativeEvent(HARMONY_EVENTS.PASTE, JSON.stringify({ text: "composer text" }));
    expect(editor.textContent).toContain("composer text");

    // Pasting a t3code:// pair link triggers pairing navigation
    activeRuntime!.dispatchNativeEvent(
      HARMONY_EVENTS.PASTE,
      JSON.stringify({ text: "t3code://pair?host=100.64.1.2:3773&token=pasted-tok" }),
    );
    expect(navigate).toHaveBeenCalledWith(
      "https://t3code.local/pair?host=http%3A%2F%2F100.64.1.2%3A3773&token=pasted-tok",
    );
  });

  it("consumes cold-start pending deep link once on install", async () => {
    const navigate = vi.fn();
    const bridge = createMockBridge({
      consumePendingDeepLink: vi.fn(
        async () => "t3code://pair?host=https://my.ts.net&token=cold-start-tok",
      ),
    });
    win[BRIDGE_GLOBAL_NAME] = bridge;

    activeRuntime = installHarmonyWebShim(win, { navigate });

    await vi.waitFor(() => {
      expect(navigate).toHaveBeenCalledWith(
        "https://t3code.local/pair?host=https%3A%2F%2Fmy.ts.net&token=cold-start-tok",
      );
    });
    expect(bridge.consumePendingDeepLink).toHaveBeenCalledTimes(1);
  });
});
