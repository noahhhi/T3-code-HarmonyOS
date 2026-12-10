import {
  BRIDGE_GLOBAL_NAME,
  BRIDGE_VERSION,
  HARMONY_EVENTS,
  SHIM_GLOBAL_NAME,
  VIRTUAL_ORIGIN,
  normalizeColorMode,
  parsePlatformInfo,
  parseSafeAreaInsets,
  safeJsonParse,
  serializeNotificationPayload,
  type HarmonyColorMode,
  type HarmonyPlatformInfo,
  type HarmonySafeAreaInsets,
  type HarmonyShortcutDetail,
  type T3HarmonyBridgeApi,
} from "./protocol.js";
import { buildVirtualPairUrl, parsePairingLink } from "./serverProfiles.js";

export interface HarmonyWebShimOptions {
  /** Custom navigation hook (defaults to `win.location.assign(url)`). */
  readonly navigate?: (url: string) => void;
  /** Custom reload hook (defaults to `win.location.reload()`). */
  readonly reload?: () => void;
}

export interface HarmonyShimRuntime {
  readonly version: string;
  readonly installed: boolean;
  readonly platformInfo: HarmonyPlatformInfo;
  dispatchNativeEvent(type: string, detailJson?: string): boolean;
  applySafeAreaInsets(insets: HarmonySafeAreaInsets): void;
  applyColorMode(mode: string): HarmonyColorMode;
  applyDeviceType(deviceType: string): string;
  handleDeepLink(rawUrl: string): boolean;
  handlePaste(text: string): boolean;
  handleShortcut(detail: HarmonyShortcutDetail): boolean;
  uninstall(): void;
}

export type HarmonyBridgeWindow = Window &
  typeof globalThis & {
    [BRIDGE_GLOBAL_NAME]?: T3HarmonyBridgeApi;
    [SHIM_GLOBAL_NAME]?: HarmonyShimRuntime;
  };

type WindowWithGlobals = Window & typeof globalThis;

function asGlobals(win: Window): WindowWithGlobals {
  return win as WindowWithGlobals;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function safeCall<T>(fn: () => T, fallback: T): T {
  try {
    return fn();
  } catch {
    return fallback;
  }
}

function decodeDetailJson(detailJson: string | undefined): unknown {
  if (typeof detailJson !== "string") {
    return undefined;
  }
  const parsed = safeJsonParse<unknown>(detailJson);
  if (parsed !== null) {
    return parsed;
  }
  // Preserve non-JSON plain strings (e.g., raw deep link URL, pasted text, or "dark").
  return detailJson;
}

function isEditableInputElement(
  el: Element | null,
  win: Window,
): el is HTMLInputElement | HTMLTextAreaElement {
  if (!el) {
    return false;
  }
  const tag = el.tagName?.toUpperCase();
  if (tag === "TEXTAREA") {
    const textarea = el as HTMLTextAreaElement;
    return !textarea.disabled && !textarea.readOnly;
  }
  if (tag === "INPUT") {
    const input = el as HTMLInputElement;
    if (input.disabled || input.readOnly) {
      return false;
    }
    const nonTextTypes = new Set([
      "button",
      "checkbox",
      "color",
      "file",
      "hidden",
      "image",
      "radio",
      "range",
      "reset",
      "submit",
    ]);
    return !nonTextTypes.has((input.type || "text").toLowerCase());
  }
  // Handle cross-realm constructors if available
  const InputCtor = (win as unknown as { HTMLInputElement?: unknown }).HTMLInputElement;
  const TextAreaCtor = (win as unknown as { HTMLTextAreaElement?: unknown }).HTMLTextAreaElement;
  if (
    (typeof InputCtor === "function" && el instanceof (InputCtor as typeof HTMLInputElement)) ||
    (typeof TextAreaCtor === "function" &&
      el instanceof (TextAreaCtor as typeof HTMLTextAreaElement))
  ) {
    const field = el as HTMLInputElement | HTMLTextAreaElement;
    return !field.disabled && !field.readOnly;
  }
  return false;
}

function isContentEditableElement(el: Element | null): el is HTMLElement {
  if (!el) {
    return false;
  }
  const htmlEl = el as HTMLElement;
  if (htmlEl.isContentEditable === true) {
    return true;
  }
  const attr = el.getAttribute?.("contenteditable");
  return attr !== null && attr !== undefined && attr.toLowerCase() !== "false";
}

function setNativeInputValue(
  el: HTMLInputElement | HTMLTextAreaElement,
  nextValue: string,
  win: Window,
): void {
  const proto =
    el.tagName.toUpperCase() === "TEXTAREA"
      ? (win as unknown as { HTMLTextAreaElement?: { prototype?: object } }).HTMLTextAreaElement
          ?.prototype
      : (win as unknown as { HTMLInputElement?: { prototype?: object } }).HTMLInputElement
          ?.prototype;
  const descriptor = proto ? Object.getOwnPropertyDescriptor(proto, "value") : undefined;
  if (descriptor?.set) {
    descriptor.set.call(el, nextValue);
  } else {
    el.value = nextValue;
  }
}

function insertTextIntoElement(doc: Document, win: WindowWithGlobals, text: string): boolean {
  const active = doc.activeElement;
  if (!active) {
    return false;
  }

  if (isEditableInputElement(active, win)) {
    const current = active.value ?? "";
    const start = typeof active.selectionStart === "number" ? active.selectionStart : current.length;
    const end = typeof active.selectionEnd === "number" ? active.selectionEnd : start;
    const nextValue = current.slice(0, start) + text + current.slice(end);
    setNativeInputValue(active, nextValue, win);
    const nextCursor = start + text.length;
    try {
      active.setSelectionRange(nextCursor, nextCursor);
    } catch {
      // Some input types (e.g., email/number) disallow setSelectionRange.
    }
    const InputEventCtor = win.InputEvent;
    const EventCtor = win.Event ?? globalThis.Event;
    const inputEvt =
      typeof InputEventCtor === "function"
        ? new InputEventCtor("input", {
            bubbles: true,
            data: text,
            inputType: "insertFromPaste",
          })
        : new EventCtor("input", { bubbles: true });
    active.dispatchEvent(inputEvt);
    return true;
  }

  if (isContentEditableElement(active)) {
    const EventCtor = win.Event ?? globalThis.Event;
    // Prefer execCommand("insertText") when available (TipTap / ProseMirror friendly).
    if (typeof doc.execCommand === "function") {
      try {
        if (doc.execCommand("insertText", false, text)) {
          return true;
        }
      } catch {
        // Fallback to Selection/Range insertion below.
      }
    }

    const selection = win.getSelection?.();
    if (selection && selection.rangeCount > 0) {
      const range = selection.getRangeAt(0);
      if (active.contains(range.commonAncestorContainer)) {
        range.deleteContents();
        const textNode = doc.createTextNode(text);
        range.insertNode(textNode);
        range.setStartAfter(textNode);
        range.collapse(true);
        selection.removeAllRanges();
        selection.addRange(range);
        active.dispatchEvent(new EventCtor("input", { bubbles: true }));
        return true;
      }
    }

    active.appendChild(doc.createTextNode(text));
    active.dispatchEvent(new EventCtor("input", { bubbles: true }));
    return true;
  }

  return false;
}

function createNotificationShimClass(
  win: WindowWithGlobals,
  bridge: T3HarmonyBridgeApi,
): typeof Notification {
  const BaseEventTarget = win.EventTarget ?? globalThis.EventTarget;
  const EventCtor = win.Event ?? globalThis.Event;

  class HarmonyNotification extends BaseEventTarget {
    static get permission(): NotificationPermission {
      return "granted";
    }

    static readonly maxActions = 0;

    static requestPermission(
      deprecatedCallback?: NotificationPermissionCallback,
    ): Promise<NotificationPermission> {
      const result: NotificationPermission = "granted";
      if (typeof deprecatedCallback === "function") {
        try {
          deprecatedCallback(result);
        } catch {
          // Ignore callback errors to keep Promise contract intact.
        }
      }
      return Promise.resolve(result);
    }

    readonly title: string;
    readonly body: string;
    readonly tag: string;
    readonly silent: boolean | null;
    readonly data: unknown;
    readonly dir: NotificationDirection;
    readonly lang: string;
    readonly icon: string;
    readonly badge: string;
    readonly requireInteraction: boolean;

    onclick: ((this: Notification, ev: Event) => unknown) | null = null;
    onshow: ((this: Notification, ev: Event) => unknown) | null = null;
    onclose: ((this: Notification, ev: Event) => unknown) | null = null;
    onerror: ((this: Notification, ev: Event) => unknown) | null = null;

    constructor(title: string, options: NotificationOptions = {}) {
      super();
      this.title = String(title);
      this.body = typeof options.body === "string" ? options.body : "";
      this.tag = typeof options.tag === "string" ? options.tag : "";
      this.silent = typeof options.silent === "boolean" ? options.silent : null;
      this.data = options.data ?? null;
      this.dir = options.dir ?? "auto";
      this.lang = typeof options.lang === "string" ? options.lang : "";
      this.icon = typeof options.icon === "string" ? options.icon : "";
      this.badge = "";
      this.requireInteraction = Boolean(options.requireInteraction);

      const payloadJson = serializeNotificationPayload({
        title: this.title,
        ...(this.body ? { body: this.body } : {}),
        ...(this.tag ? { tag: this.tag } : {}),
        ...(typeof this.silent === "boolean" ? { silent: this.silent } : {}),
      });

      void Promise.resolve()
        .then(() => bridge.showNotification(payloadJson))
        .then((shown) => {
          const eventName = shown === false ? "error" : "show";
          const ev = new EventCtor(eventName);
          this.dispatchEvent(ev);
          if (eventName === "show") {
            this.onshow?.call(this as unknown as Notification, ev);
          } else {
            this.onerror?.call(this as unknown as Notification, ev);
          }
        })
        .catch(() => {
          const ev = new EventCtor("error");
          this.dispatchEvent(ev);
          this.onerror?.call(this as unknown as Notification, ev);
        });
    }

    close(): void {
      const ev = new EventCtor("close");
      this.dispatchEvent(ev);
      this.onclose?.call(this as unknown as Notification, ev);
    }
  }

  return HarmonyNotification as unknown as typeof Notification;
}

/**
 * Installs the HarmonyOS ArkWeb runtime shim on `win`.
 *
 * IMPORTANT: This shim intentionally NEVER sets or touches `window.desktopBridge`
 * so upstream `apps/web` stays in standard hosted web mode (`isElectron === false`).
 */
export function installHarmonyWebShim(
  win: Window = window,
  options: HarmonyWebShimOptions = {},
): HarmonyShimRuntime | null {
  const harmonyWin = win as HarmonyBridgeWindow;
  const gWin = asGlobals(win);
  const EventCtor = gWin.Event ?? globalThis.Event;
  const CustomEventCtor = gWin.CustomEvent ?? globalThis.CustomEvent;
  const KeyboardEventCtor = gWin.KeyboardEvent ?? globalThis.KeyboardEvent;
  const PopStateEventCtor = gWin.PopStateEvent ?? globalThis.PopStateEvent;

  // Idempotent return if already installed.
  if (harmonyWin[SHIM_GLOBAL_NAME]?.installed) {
    return harmonyWin[SHIM_GLOBAL_NAME];
  }

  const bridge = harmonyWin[BRIDGE_GLOBAL_NAME];
  if (!bridge) {
    return null;
  }

  const doc = win.document;
  const rootEl = doc?.documentElement ?? null;

  const platformInfo = parsePlatformInfo(safeCall(() => bridge.getPlatformInfo(), ""));
  const initialInsets = parseSafeAreaInsets(safeCall(() => bridge.getSafeAreaInsets(), ""));
  const initialColorMode = normalizeColorMode(safeCall(() => bridge.getColorMode(), "light"));

  const applySafeAreaInsets = (insets: HarmonySafeAreaInsets): void => {
    if (!rootEl) {
      return;
    }
    const normalized = parseSafeAreaInsets(insets);
    rootEl.style.setProperty("--t3-safe-top", `${normalized.top}px`);
    rootEl.style.setProperty("--t3-safe-right", `${normalized.right}px`);
    rootEl.style.setProperty("--t3-safe-bottom", `${normalized.bottom}px`);
    rootEl.style.setProperty("--t3-safe-left", `${normalized.left}px`);
    rootEl.style.setProperty("--t3-keyboard-height", `${normalized.keyboardHeight}px`);
  };

  const applyColorMode = (mode: string): HarmonyColorMode => {
    const normalized = normalizeColorMode(mode);
    if (rootEl) {
      rootEl.setAttribute("data-t3-harmony-theme", normalized);
    }
    return normalized;
  };

  const applyDeviceType = (deviceType: string): string => {
    const normalized = deviceType.trim() || "unknown";
    if (rootEl) {
      rootEl.setAttribute("data-t3-harmony-device", normalized);
    }
    return normalized;
  };

  // 1. Apply initial platform attributes & safe-area CSS variables.
  if (rootEl) {
    rootEl.setAttribute("data-t3-harmony-os", platformInfo.os);
    rootEl.setAttribute("data-t3-harmony-device", platformInfo.deviceType);
    rootEl.setAttribute("data-t3-harmony-theme", initialColorMode);
  }
  applySafeAreaInsets(initialInsets);

  // Navigation & reload helpers (overridable for unit tests).
  const navigateTo = (targetUrl: string): void => {
    if (options.navigate) {
      options.navigate(targetUrl);
      return;
    }
    try {
      win.location.assign(targetUrl);
    } catch {
      try {
        const parsed = new URL(targetUrl);
        if (parsed.origin === win.location.origin) {
          win.history.pushState({}, "", `${parsed.pathname}${parsed.search}${parsed.hash}`);
          win.dispatchEvent(new PopStateEventCtor("popstate"));
        }
      } catch {
        // Ignore navigation errors in constrained environments.
      }
    }
  };

  const reloadPage = (): void => {
    if (options.reload) {
      options.reload();
      return;
    }
    try {
      win.location.reload();
    } catch {
      // Ignore reload errors in non-browser test runners.
    }
  };

  // 2. Wrap `window.open` to route external http(s) URLs to HarmonyOS system browser.
  const originalOpenDescriptor = Object.getOwnPropertyDescriptor(win, "open");
  const originalOpen = typeof win.open === "function" ? win.open.bind(win) : undefined;
  const wrappedOpen: typeof win.open = (
    url?: string | URL,
    target?: string,
    features?: string,
  ): Window | null => {
    if (url !== undefined && url !== null) {
      const rawUrl = typeof url === "string" ? url.trim() : url.toString();
      if (rawUrl.length > 0) {
        try {
          const baseHref = win.location?.href || `${VIRTUAL_ORIGIN}/`;
          const parsed = new URL(rawUrl, baseHref);
          const currentOrigin = win.location?.origin || VIRTUAL_ORIGIN;
          const isHttp = parsed.protocol === "http:" || parsed.protocol === "https:";
          const isExternal =
            isHttp && parsed.origin !== VIRTUAL_ORIGIN && parsed.origin !== currentOrigin;
          if (isExternal) {
            void Promise.resolve(bridge.openExternal(parsed.toString())).catch(() => undefined);
            return null;
          }
        } catch {
          // Fall through to original open if URL parsing fails.
        }
      }
    }
    return originalOpen ? originalOpen(url, target, features) : null;
  };
  try {
    win.open = wrappedOpen;
  } catch {
    Object.defineProperty(win, "open", {
      value: wrappedOpen,
      configurable: true,
      writable: true,
    });
  }

  // 3. Bridge `window.Notification` if absent or denied.
  const originalNotificationDescriptor = Object.getOwnPropertyDescriptor(win, "Notification");
  let installedNotificationShim = false;
  const existingNotification = (win as unknown as { Notification?: typeof Notification })
    .Notification;
  if (!existingNotification || existingNotification.permission === "denied") {
    const HarmonyNotification = createNotificationShimClass(gWin, bridge);
    try {
      Object.defineProperty(win, "Notification", {
        value: HarmonyNotification,
        configurable: true,
        writable: true,
      });
      installedNotificationShim = true;
    } catch {
      // Ignore if window.Notification is non-configurable.
    }
  }

  // 4. Enhance `navigator.clipboard.writeText` with fallback to `bridge.copyText`.
  let restoreClipboard: (() => void) | null = null;
  if (win.navigator) {
    const nav = win.navigator as Navigator & {
      clipboard?: { writeText?: (text: string) => Promise<void> };
    };
    const existingClipboard = nav.clipboard;
    if (existingClipboard && typeof existingClipboard.writeText === "function") {
      const originalWriteText = existingClipboard.writeText.bind(existingClipboard);
      const originalWriteTextDesc = Object.getOwnPropertyDescriptor(existingClipboard, "writeText");
      const wrappedWriteText = async (text: string): Promise<void> => {
        try {
          await originalWriteText(text);
          return;
        } catch {
          const ok = await bridge.copyText(text);
          if (!ok) {
            throw new Error("HarmonyOS clipboard copy failed.");
          }
        }
      };

      try {
        existingClipboard.writeText = wrappedWriteText;
        restoreClipboard = () => {
          if (originalWriteTextDesc) {
            Object.defineProperty(existingClipboard, "writeText", originalWriteTextDesc);
          } else {
            existingClipboard.writeText = originalWriteText;
          }
        };
      } catch {
        const originalClipboardDesc = Object.getOwnPropertyDescriptor(nav, "clipboard");
        try {
          const fallbackClipboard = Object.create(existingClipboard, {
            writeText: {
              value: wrappedWriteText,
              configurable: true,
              writable: true,
            },
          });
          Object.defineProperty(nav, "clipboard", {
            value: fallbackClipboard,
            configurable: true,
          });
          restoreClipboard = () => {
            if (originalClipboardDesc) {
              Object.defineProperty(nav, "clipboard", originalClipboardDesc);
            }
          };
        } catch {
          // Ignore if navigator.clipboard is completely locked down.
        }
      }
    } else if (!existingClipboard) {
      const originalClipboardDesc = Object.getOwnPropertyDescriptor(nav, "clipboard");
      const shimClipboard = {
        writeText: async (text: string): Promise<void> => {
          const ok = await bridge.copyText(text);
          if (!ok) {
            throw new Error("HarmonyOS clipboard copy failed.");
          }
        },
      };
      try {
        Object.defineProperty(nav, "clipboard", {
          value: shimClipboard,
          configurable: true,
        });
        restoreClipboard = () => {
          if (originalClipboardDesc) {
            Object.defineProperty(nav, "clipboard", originalClipboardDesc);
          } else {
            delete (nav as unknown as Record<string, unknown>).clipboard;
          }
        };
      } catch {
        // Ignore if navigator.clipboard cannot be defined.
      }
    }
  }

  // 5. Event handlers & receiver exposed on `window.__T3_HARMONY__`.
  const handleDeepLink = (rawUrl: string): boolean => {
    const trimmed = typeof rawUrl === "string" ? rawUrl.trim() : "";
    if (!trimmed) {
      return false;
    }
    const parsed = parsePairingLink(trimmed);
    if (!parsed) {
      return false;
    }
    const virtualPairUrl = buildVirtualPairUrl(parsed);
    navigateTo(virtualPairUrl);
    return true;
  };

  const handlePaste = (text: string): boolean => {
    if (typeof text !== "string" || text.length === 0) {
      return false;
    }
    // If pasted text is a T3 Code pairing link, jump directly to pairing flow.
    if (parsePairingLink(text) !== null) {
      return handleDeepLink(text);
    }
    if (!doc) {
      return false;
    }
    return insertTextIntoElement(doc, gWin, text);
  };

  const handleShortcut = (detail: HarmonyShortcutDetail): boolean => {
    if (detail.action === "reload") {
      reloadPage();
      return true;
    }
    if (detail.action === "server-hub") {
      safeCall(() => bridge.openServerHub(), undefined);
      return true;
    }
    if (typeof detail.key === "string" && detail.key.length > 0) {
      const target = doc?.activeElement || doc?.body || win;
      const evt = new KeyboardEventCtor("keydown", {
        key: detail.key,
        code: detail.code ?? "",
        ctrlKey: Boolean(detail.ctrlKey),
        metaKey: Boolean(detail.metaKey),
        altKey: Boolean(detail.altKey),
        shiftKey: Boolean(detail.shiftKey),
        bubbles: true,
        cancelable: true,
      });
      target.dispatchEvent(evt);
      return true;
    }
    return false;
  };

  const dispatchNativeEvent = (type: string, detailJson?: string): boolean => {
    if (typeof type !== "string" || type.trim().length === 0) {
      return false;
    }
    const eventType = type.trim();
    const rawDetail = decodeDetailJson(detailJson);

    switch (eventType) {
      case HARMONY_EVENTS.INSETS: {
        const insets = parseSafeAreaInsets(
          typeof rawDetail === "string"
            ? rawDetail
            : isRecord(rawDetail)
              ? (rawDetail as Partial<HarmonySafeAreaInsets>)
              : null,
        );
        applySafeAreaInsets(insets);
        win.dispatchEvent(new CustomEventCtor(HARMONY_EVENTS.INSETS, { detail: insets }));
        return true;
      }

      case HARMONY_EVENTS.THEME: {
        const rawMode =
          typeof rawDetail === "string"
            ? rawDetail
            : isRecord(rawDetail)
              ? String(rawDetail.colorMode ?? rawDetail.theme ?? "")
              : "";
        const colorMode = applyColorMode(rawMode);
        win.dispatchEvent(
          new CustomEventCtor(HARMONY_EVENTS.THEME, { detail: { colorMode } }),
        );
        return true;
      }

      case HARMONY_EVENTS.DEVICE: {
        const rawDevice =
          typeof rawDetail === "string"
            ? rawDetail
            : isRecord(rawDetail)
              ? String(rawDetail.deviceType ?? rawDetail.device ?? "")
              : "";
        const deviceType = applyDeviceType(rawDevice);
        win.dispatchEvent(
          new CustomEventCtor(HARMONY_EVENTS.DEVICE, { detail: { deviceType } }),
        );
        return true;
      }

      case HARMONY_EVENTS.FOREGROUND: {
        win.dispatchEvent(new EventCtor("online"));
        win.dispatchEvent(
          new CustomEventCtor(HARMONY_EVENTS.FOREGROUND, { detail: rawDetail ?? null }),
        );
        return true;
      }

      case HARMONY_EVENTS.BACKGROUND: {
        win.dispatchEvent(
          new CustomEventCtor(HARMONY_EVENTS.BACKGROUND, { detail: rawDetail ?? null }),
        );
        return true;
      }

      case HARMONY_EVENTS.DEEPLINK: {
        const url =
          typeof rawDetail === "string"
            ? rawDetail
            : isRecord(rawDetail) && typeof rawDetail.url === "string"
              ? rawDetail.url
              : "";
        win.dispatchEvent(new CustomEventCtor(HARMONY_EVENTS.DEEPLINK, { detail: { url } }));
        if (url) {
          handleDeepLink(url);
        }
        return true;
      }

      case HARMONY_EVENTS.PASTE: {
        const text =
          typeof rawDetail === "string"
            ? rawDetail
            : isRecord(rawDetail) && typeof rawDetail.text === "string"
              ? rawDetail.text
              : "";
        win.dispatchEvent(new CustomEventCtor(HARMONY_EVENTS.PASTE, { detail: { text } }));
        if (text) {
          handlePaste(text);
        }
        return true;
      }

      case HARMONY_EVENTS.SHORTCUT: {
        const detail: HarmonyShortcutDetail =
          typeof rawDetail === "string"
            ? rawDetail === "reload" ||
              rawDetail === "server-hub" ||
              rawDetail === "new-thread" ||
              rawDetail === "focus-composer"
              ? { action: rawDetail }
              : { key: rawDetail }
            : isRecord(rawDetail)
              ? (rawDetail as HarmonyShortcutDetail)
              : {};
        win.dispatchEvent(new CustomEventCtor(HARMONY_EVENTS.SHORTCUT, { detail }));
        handleShortcut(detail);
        return true;
      }

      default: {
        win.dispatchEvent(new CustomEventCtor(eventType, { detail: rawDetail ?? null }));
        return true;
      }
    }
  };

  let isInstalled = true;
  const uninstall = (): void => {
    if (!isInstalled) {
      return;
    }
    isInstalled = false;

    if (originalOpenDescriptor) {
      Object.defineProperty(win, "open", originalOpenDescriptor);
    } else if (originalOpen) {
      win.open = originalOpen;
    }

    if (installedNotificationShim) {
      if (originalNotificationDescriptor) {
        Object.defineProperty(win, "Notification", originalNotificationDescriptor);
      } else {
        delete (win as unknown as Record<string, unknown>).Notification;
      }
    }

    restoreClipboard?.();
    delete harmonyWin[SHIM_GLOBAL_NAME];
  };

  const runtime: HarmonyShimRuntime = {
    version: BRIDGE_VERSION,
    get installed() {
      return isInstalled;
    },
    platformInfo,
    dispatchNativeEvent,
    applySafeAreaInsets,
    applyColorMode,
    applyDeviceType,
    handleDeepLink,
    handlePaste,
    handleShortcut,
    uninstall,
  };

  harmonyWin[SHIM_GLOBAL_NAME] = runtime;

  // 6. Consume any cold-start pending deep link once on load.
  if (typeof bridge.consumePendingDeepLink === "function") {
    void Promise.resolve()
      .then(() => bridge.consumePendingDeepLink())
      .then((pendingUrl) => {
        if (isInstalled && typeof pendingUrl === "string" && pendingUrl.trim().length > 0) {
          handleDeepLink(pendingUrl);
        }
      })
      .catch(() => undefined);
  }

  return runtime;
}
