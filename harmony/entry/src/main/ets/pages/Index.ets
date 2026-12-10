import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { KeyCode } from '@kit.InputKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AppLifecycleState,
  AppStorageKeys,
  AppThemeMode,
  DeviceFormFactor,
  HealthProbeResult,
  ParsedPairingLink,
  SafeAreaInsets,
  ServerMode,
  ServerProfile
} from '../model/Types';
import { ClipboardService } from '../services/ClipboardService';
import { FilePickerService } from '../services/FilePickerService';
import { NotificationService } from '../services/NotificationService';
import { ServerProfileStore, VIRTUAL_APP_ORIGIN } from '../services/ServerProfileStore';
import { T3SchemeHandler } from '../web/T3SchemeHandler';
import { APP_VERSION_NAME, BRIDGE_VERSION, T3WebBridge, T3WebBridgeCallbacks } from '../web/T3WebBridge';

const LOG_DOMAIN: number = 0x3307;
const LOG_TAG: string = 'T3IndexPage';

interface JsDevicePayload {
  deviceType: DeviceFormFactor;
  windowWidth: number;
  windowHeight: number;
}

interface JsThemePayload {
  colorMode: AppThemeMode;
}

@Entry
@Component
struct Index {
  @StorageProp(AppStorageKeys.SAFE_TOP_VP) @Watch('onInsetsChanged') safeTopVp: number = 0;
  @StorageProp(AppStorageKeys.SAFE_BOTTOM_VP) @Watch('onInsetsChanged') safeBottomVp: number = 0;
  @StorageProp(AppStorageKeys.SAFE_LEFT_VP) @Watch('onInsetsChanged') safeLeftVp: number = 0;
  @StorageProp(AppStorageKeys.SAFE_RIGHT_VP) @Watch('onInsetsChanged') safeRightVp: number = 0;
  @StorageProp(AppStorageKeys.KEYBOARD_HEIGHT_VP) @Watch('onInsetsChanged') keyboardHeightVp: number = 0;
  @StorageProp(AppStorageKeys.THEME_MODE) @Watch('onThemeChanged') themeMode: AppThemeMode = 'dark';
  @StorageProp(AppStorageKeys.DEVICE_FORM_FACTOR) @Watch('onDeviceChanged') deviceFormFactor: DeviceFormFactor = 'phone';
  @StorageProp(AppStorageKeys.WINDOW_WIDTH_VP) windowWidthVp: number = 0;
  @StorageProp(AppStorageKeys.WINDOW_HEIGHT_VP) windowHeightVp: number = 0;
  @StorageProp(AppStorageKeys.LIFECYCLE_STATE) lifecycleState: AppLifecycleState = 'foreground';
  @StorageProp(AppStorageKeys.LIFECYCLE_SEQ) @Watch('onLifecycleChanged') lifecycleSeq: number = 0;
  @StorageProp(AppStorageKeys.PENDING_DEEP_LINK) @Watch('onPendingDeepLinkChanged') pendingDeepLink: string = '';

  @State currentUrl: string = VIRTUAL_APP_ORIGIN;
  @State currentBundleMode: ServerMode = 'bundled';
  @State showServerHub: boolean = false;
  @State profiles: Array<ServerProfile> = [];
  @State activeProfileId: string = '';
  @State webReady: boolean = false;
  @State isPageLoading: boolean = false;
  @State statusMessage: string = '';

  // Health probe state keyed by profile id
  @State probeSummaryById: Map<string, string> = new Map<string, string>();
  @State probeOkById: Map<string, boolean> = new Map<string, boolean>();
  @State probingId: string = '';

  // Add / Pair form state
  @State formName: string = '';
  @State formUrl: string = '';
  @State formToken: string = '';
  @State formMode: ServerMode = 'bundled';
  @State formTrustTls: boolean = false;

  private webController: webview.WebviewController = new webview.WebviewController();
  private schemeHandler: webview.WebSchemeHandler | null = null;
  private abilityContext: common.UIAbilityContext | null = null;
  private bridge: T3WebBridge | null = null;

  aboutToAppear(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.abilityContext = ctx;
    const store: ServerProfileStore = ServerProfileStore.getInstance();
    store.init(ctx);

    const callbacks: T3WebBridgeCallbacks = {
      onOpenServerHub: (): void => {
        this.refreshProfiles();
        this.showServerHub = true;
      },
      onConnectProfile: (profile: ServerProfile): void => {
        this.connectToProfile(profile);
      },
      getCurrentBundleMode: (): ServerMode => {
        return this.currentBundleMode;
      },
      getCurrentWebUrl: (): string => {
        try {
          const liveUrl: string = this.webController.getUrl();
          if (typeof liveUrl === 'string' && liveUrl.length > 0) {
            return liveUrl;
          }
        } catch (_err) {
          // Controller may not be attached yet
        }
        return this.currentUrl;
      }
    };
    this.bridge = new T3WebBridge(ctx, callbacks);
    this.refreshProfiles();

    const active: ServerProfile | null = store.getActiveProfile();
    if (active !== null) {
      this.currentBundleMode = active.mode;
      this.currentUrl = active.mode === 'direct'
        ? ServerProfileStore.buildTargetWebUrl(active)
        : VIRTUAL_APP_ORIGIN;
    } else {
      this.currentBundleMode = 'bundled';
      this.currentUrl = VIRTUAL_APP_ORIGIN;
    }
  }

  aboutToDisappear(): void {
    this.webReady = false;
    try {
      this.webController.clearWebSchemeHandler();
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'clearWebSchemeHandler failed: %{public}s', String(err));
    }
    this.schemeHandler = null;
  }

  private refreshProfiles(): void {
    const store: ServerProfileStore = ServerProfileStore.getInstance();
    this.profiles = store.listProfiles();
    this.activeProfileId = store.getActiveProfileId();
  }

  private isDarkTheme(): boolean {
    return this.themeMode === 'dark';
  }

  private showToast(message: string): void {
    this.statusMessage = message;
    try {
      this.getUIContext().getPromptAction().showToast({
        message: message,
        duration: 2000
      });
    } catch (_err) {
      // Ignore if UIContext toast is unavailable during teardown
    }
  }

  private runJsSafe(script: string): void {
    if (!this.webReady) {
      return;
    }
    try {
      this.webController.runJavaScript(script).catch((err: BusinessError) => {
        hilog.warn(
          LOG_DOMAIN,
          LOG_TAG,
          'runJavaScript rejected (code=%{public}d): %{public}s',
          err.code ?? -1,
          err.message ?? String(err)
        );
      });
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'runJavaScript failed: %{public}s', String(err));
    }
  }

  private dispatchWebEvent(eventName: string, detailJson: string): void {
    const escapedEvent: string = JSON.stringify(eventName);
    const escapedDetail: string = JSON.stringify(detailJson);
    const script: string =
      `(function(){try{` +
      `if(window.__T3_HARMONY__&&typeof window.__T3_HARMONY__.dispatchNativeEvent==='function'){` +
      `window.__T3_HARMONY__.dispatchNativeEvent(${escapedEvent},${escapedDetail});` +
      `}else{` +
      `var parsedDetail=null;` +
      `try{parsedDetail=JSON.parse(${escapedDetail});}catch(_parseErr){parsedDetail=${escapedDetail};}` +
      `window.dispatchEvent(new CustomEvent(${escapedEvent},{detail:parsedDetail}));` +
      `}}catch(e){}})();`;
    this.runJsSafe(script);
  }

  private syncWebSafeAreaAndInsets(): void {
    const insets: SafeAreaInsets = {
      top: this.safeTopVp,
      right: this.safeRightVp,
      bottom: this.safeBottomVp,
      left: this.safeLeftVp,
      keyboardHeight: this.keyboardHeightVp
    };
    const script: string =
      `(function(){try{var r=document.documentElement.style;` +
      `r.setProperty('--t3-safe-top','${insets.top}px');` +
      `r.setProperty('--t3-safe-bottom','${insets.bottom}px');` +
      `r.setProperty('--t3-safe-left','${insets.left}px');` +
      `r.setProperty('--t3-safe-right','${insets.right}px');` +
      `r.setProperty('--t3-keyboard-height','${insets.keyboardHeight}px');` +
      `window.dispatchEvent(new CustomEvent('t3harmony:insets',{detail:${JSON.stringify(insets)}}));` +
      `}catch(e){}})();`;
    this.runJsSafe(script);
  }

  private syncWebTheme(): void {
    const payload: JsThemePayload = { colorMode: this.themeMode };
    this.dispatchWebEvent('t3harmony:theme', JSON.stringify(payload));
  }

  private syncWebDevice(): void {
    const payload: JsDevicePayload = {
      deviceType: this.deviceFormFactor,
      windowWidth: this.windowWidthVp,
      windowHeight: this.windowHeightVp
    };
    this.dispatchWebEvent('t3harmony:device', JSON.stringify(payload));
  }

  private onInsetsChanged(): void {
    this.syncWebSafeAreaAndInsets();
  }

  private onThemeChanged(): void {
    this.syncWebTheme();
  }

  private onDeviceChanged(): void {
    this.syncWebDevice();
  }

  private onLifecycleChanged(): void {
    const eventName: string =
      this.lifecycleState === 'foreground' ? 't3harmony:foreground' : 't3harmony:background';
    this.dispatchWebEvent(eventName, '{}');
  }

  private onPendingDeepLinkChanged(): void {
    if (this.pendingDeepLink.length > 0 && this.webReady) {
      this.consumeAndApplyDeepLink();
    }
  }

  private consumeAndApplyDeepLink(): void {
    const rawUri: string = AppStorage.get<string>(AppStorageKeys.PENDING_DEEP_LINK) ?? '';
    if (rawUri.length === 0) {
      return;
    }
    AppStorage.setOrCreate<string>(AppStorageKeys.PENDING_DEEP_LINK, '');

    const parsed: ParsedPairingLink = ServerProfileStore.parsePairingInput(rawUri);
    if (parsed.valid) {
      const store: ServerProfileStore = ServerProfileStore.getInstance();
      const label: string = parsed.label.length > 0 ? parsed.label : parsed.serverUrl;
      const profile: ServerProfile = store.saveProfile(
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
      store.setActiveProfileId(profile.id);
      this.refreshProfiles();
      this.connectToProfile(profile);
      this.showToast(`Paired: ${profile.name}`);
    }
  }

  private connectToProfile(profile: ServerProfile): void {
    const store: ServerProfileStore = ServerProfileStore.getInstance();
    store.setActiveProfileId(profile.id);
    this.refreshProfiles();
    this.currentBundleMode = profile.mode;
    const targetUrl: string = ServerProfileStore.buildTargetWebUrl(profile);
    this.currentUrl = targetUrl;
    this.showServerHub = false;
    try {
      this.webController.loadUrl(targetUrl);
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'loadUrl failed: %{public}s', String(err));
    }
  }

  private openHostedMode(): void {
    this.currentBundleMode = 'bundled';
    this.currentUrl = VIRTUAL_APP_ORIGIN;
    this.showServerHub = false;
    try {
      this.webController.loadUrl(VIRTUAL_APP_ORIGIN);
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'loadUrl hosted mode failed: %{public}s', String(err));
    }
  }

  private reloadWebView(): void {
    try {
      this.webController.refresh();
      this.showToast('Reloading T3 Code...');
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'refresh failed: %{public}s', String(err));
    }
  }

  private async runHealthProbe(profile: ServerProfile): Promise<void> {
    this.probingId = profile.id;
    const result: HealthProbeResult = await T3WebBridge.probeHealth(profile.url);
    const nextSummary: Map<string, string> = new Map<string, string>(this.probeSummaryById);
    const nextOk: Map<string, boolean> = new Map<string, boolean>(this.probeOkById);
    if (result.ok) {
      nextSummary.set(profile.id, `HTTP ${result.statusCode} · ${result.latencyMs}ms`);
      nextOk.set(profile.id, true);
    } else {
      nextSummary.set(profile.id, `${result.error} (${result.latencyMs}ms)`);
      nextOk.set(profile.id, false);
    }
    this.probeSummaryById = nextSummary;
    this.probeOkById = nextOk;
    this.probingId = '';
  }

  private toggleProfileTlsTrust(profile: ServerProfile, trusted: boolean): void {
    const updated: ServerProfile = profile.clone();
    updated.trustSelfSigned = trusted;
    ServerProfileStore.getInstance().saveProfile(updated);
    this.refreshProfiles();
    const host: string = ServerProfileStore.extractHost(updated.url);
    this.showToast(trusted ? `Trusted self-signed TLS for ${host}` : `Revoked TLS trust for ${host}`);
  }

  private deleteProfile(profile: ServerProfile): void {
    ServerProfileStore.getInstance().deleteProfile(profile.id);
    this.refreshProfiles();
    this.showToast(`Removed ${profile.name}`);
  }

  private async handleZeroPermissionPaste(): Promise<void> {
    const pastedText: string = await ClipboardService.readFromPasteButtonClick();
    if (pastedText.trim().length === 0) {
      this.showToast('Clipboard is empty');
      return;
    }
    const parsed: ParsedPairingLink = ServerProfileStore.parsePairingInput(pastedText);
    if (parsed.valid) {
      this.formUrl = parsed.serverUrl;
      if (parsed.token.length > 0) {
        this.formToken = parsed.token;
      }
      if (this.formName.trim().length === 0 && parsed.label.length > 0) {
        this.formName = parsed.label;
      }
      this.showToast('Parsed server URL from clipboard');
    } else {
      this.formUrl = pastedText.trim();
      this.showToast('Pasted text into Server URL');
    }
  }

  private saveFormProfileAndConnect(): void {
    const rawUrl: string = this.formUrl.trim();
    if (rawUrl.length === 0) {
      this.showToast('Enter a Server URL or pairing link first');
      return;
    }
    const parsed: ParsedPairingLink = ServerProfileStore.parsePairingInput(rawUrl);
    const finalUrl: string = parsed.valid
      ? parsed.serverUrl
      : ServerProfileStore.normalizeServerUrl(rawUrl);
    if (finalUrl.length === 0) {
      this.showToast('Invalid Server URL (use http:// or https://)');
      return;
    }
    const finalToken: string = this.formToken.trim().length > 0
      ? this.formToken.trim()
      : parsed.token;
    const defaultLabel: string = parsed.label.length > 0
      ? parsed.label
      : ServerProfileStore.extractHost(finalUrl);
    const finalName: string = this.formName.trim().length > 0 ? this.formName.trim() : defaultLabel;

    const newProfile: ServerProfile = new ServerProfile(
      `srv-${Date.now()}`,
      finalName,
      finalUrl,
      this.formMode,
      finalToken,
      this.formTrustTls,
      Date.now()
    );
    const saved: ServerProfile = ServerProfileStore.getInstance().saveProfile(newProfile);
    this.formName = '';
    this.formUrl = '';
    this.formToken = '';
    this.formTrustTls = false;
    this.connectToProfile(saved);
    this.showToast(`Connected to ${saved.name}`);
  }

  private async requestNotifications(): Promise<void> {
    if (this.abilityContext === null) {
      return;
    }
    const granted: boolean = await NotificationService.ensurePermission(this.abilityContext);
    this.showToast(granted ? 'Notifications enabled' : 'Notification permission declined');
  }

  private handlePhysicalKeyEvent(event: KeyEvent): boolean {
    if (event.type !== KeyType.Down) {
      return false;
    }
    const hasCtrl: boolean =
      event.getModifierKeyState !== undefined && event.getModifierKeyState(['Ctrl']);
    const hasMeta: boolean =
      event.getModifierKeyState !== undefined && event.getModifierKeyState(['Meta']);
    const hasPrimaryMod: boolean = hasCtrl || hasMeta;

    if (hasPrimaryMod && event.keyCode === KeyCode.KEYCODE_COMMA) {
      this.refreshProfiles();
      this.showServerHub = !this.showServerHub;
      return true;
    }

    if (
      (hasPrimaryMod && event.keyCode === KeyCode.KEYCODE_R) ||
      event.keyCode === KeyCode.KEYCODE_F5
    ) {
      this.reloadWebView();
      return true;
    }

    return false;
  }

  private getActiveProfileLabel(): string {
    for (let i: number = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].id === this.activeProfileId) {
        return this.profiles[i].name;
      }
    }
    return 'T3 Hub';
  }

  @Builder
  ServerHubSheet() {
    Scroll() {
      Column({ space: 16 }) {
        // Header
        Row() {
          Column({ space: 2 }) {
            Text('T3 Code Server Hub')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.isDarkTheme() ? '#F1F5F9' : '#0F172A')
            Text(`Active: ${this.getActiveProfileLabel()} (${this.currentBundleMode})`)
              .fontSize(12)
              .fontColor(this.isDarkTheme() ? '#94A3B8' : '#475569')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Button('Done')
            .type(ButtonType.Capsule)
            .height(32)
            .fontSize(13)
            .backgroundColor(this.isDarkTheme() ? '#1E293B' : '#E2E8F0')
            .fontColor(this.isDarkTheme() ? '#F8FAFC' : '#0F172A')
            .onClick(() => {
              this.showServerHub = false;
            })
        }
        .width('100%')

        // Quick Actions Row
        Row({ space: 8 }) {
          Button('Reload')
            .type(ButtonType.Capsule)
            .height(34)
            .fontSize(12)
            .layoutWeight(1)
            .backgroundColor(this.isDarkTheme() ? '#1E293B' : '#E2E8F0')
            .fontColor(this.isDarkTheme() ? '#E2E8F0' : '#0F172A')
            .onClick(() => {
              this.showServerHub = false;
              this.reloadWebView();
            })

          Button('Hosted Mode')
            .type(ButtonType.Capsule)
            .height(34)
            .fontSize(12)
            .layoutWeight(1)
            .backgroundColor(this.isDarkTheme() ? '#1E293B' : '#E2E8F0')
            .fontColor(this.isDarkTheme() ? '#38BDF8' : '#0369A1')
            .onClick(() => {
              this.openHostedMode();
            })

          Button('Notifications')
            .type(ButtonType.Capsule)
            .height(34)
            .fontSize(12)
            .layoutWeight(1)
            .backgroundColor(this.isDarkTheme() ? '#1E293B' : '#E2E8F0')
            .fontColor(this.isDarkTheme() ? '#A5B4FC' : '#4338CA')
            .onClick(() => {
              this.requestNotifications();
            })
        }
        .width('100%')

        // Saved Server Profiles Section
        Text('Saved Servers')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.isDarkTheme() ? '#CBD5E1' : '#334155')
          .width('100%')

        ForEach(
          this.profiles,
          (profile: ServerProfile) => {
            Column({ space: 10 }) {
              Row() {
                Column({ space: 3 }) {
                  Row({ space: 6 }) {
                    Text(profile.name)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.isDarkTheme() ? '#F8FAFC' : '#0F172A')
                      .maxLines(1)
                    Text(profile.mode === 'direct' ? 'Direct' : 'Bundled')
                      .fontSize(10)
                      .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                      .borderRadius(8)
                      .backgroundColor(profile.mode === 'direct' ? '#312E81' : '#0C4A6E')
                      .fontColor('#E0F2FE')
                  }
                  Text(profile.url)
                    .fontSize(12)
                    .fontColor(this.isDarkTheme() ? '#94A3B8' : '#64748B')
                    .maxLines(1)
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Button(profile.id === this.activeProfileId ? 'Active' : 'Connect')
                  .type(ButtonType.Capsule)
                  .height(30)
                  .fontSize(12)
                  .backgroundColor(profile.id === this.activeProfileId ? '#0284C7' : '#2563EB')
                  .fontColor('#FFFFFF')
                  .onClick(() => {
                    this.connectToProfile(profile);
                  })
              }
              .width('100%')

              if (this.probeSummaryById.has(profile.id)) {
                Text(this.probeSummaryById.get(profile.id) ?? '')
                  .fontSize(11)
                  .fontColor(this.probeOkById.get(profile.id) === true ? '#22C55E' : '#F87171')
                  .width('100%')
              }

              Row({ space: 8 }) {
                Button(this.probingId === profile.id ? 'Probing...' : 'Probe Health')
                  .type(ButtonType.Capsule)
                  .height(28)
                  .fontSize(11)
                  .backgroundColor(this.isDarkTheme() ? '#0F172A' : '#F1F5F9')
                  .fontColor(this.isDarkTheme() ? '#38BDF8' : '#0284C7')
                  .onClick(() => {
                    this.runHealthProbe(profile);
                  })

                Row({ space: 4 }) {
                  Text('Trust TLS')
                    .fontSize(11)
                    .fontColor(this.isDarkTheme() ? '#94A3B8' : '#475569')
                  Toggle({ type: ToggleType.Switch, isOn: profile.trustSelfSigned })
                    .selectedColor('#38BDF8')
                    .onChange((isOn: boolean) => {
                      if (isOn !== profile.trustSelfSigned) {
                        this.toggleProfileTlsTrust(profile, isOn);
                      }
                    })
                }
                .layoutWeight(1)
                .justifyContent(FlexAlign.End)

                Button('Delete')
                  .type(ButtonType.Capsule)
                  .height(28)
                  .fontSize(11)
                  .backgroundColor(this.isDarkTheme() ? '#3F1D2B' : '#FEE2E2')
                  .fontColor(this.isDarkTheme() ? '#FDA4AF' : '#B91C1C')
                  .onClick(() => {
                    this.deleteProfile(profile);
                  })
              }
              .width('100%')
            }
            .width('100%')
            .padding(14)
            .borderRadius(14)
            .backgroundColor(this.isDarkTheme() ? '#161B22' : '#F8FAFC')
            .border({
              width: 1,
              color: profile.id === this.activeProfileId
                ? '#38BDF8'
                : (this.isDarkTheme() ? '#30363D' : '#CBD5E1')
            })
          },
          (profile: ServerProfile) => `${profile.id}_${profile.url}_${profile.mode}_${profile.trustSelfSigned}`
        )

        // Add / Pair New Server Card
        Column({ space: 10 }) {
          Row() {
            Text('Add / Pair Server')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.isDarkTheme() ? '#F8FAFC' : '#0F172A')
              .layoutWeight(1)

            // Zero-permission ArkUI PasteButton for URL or t3code://pair?... links
            PasteButton({
              icon: PasteIconStyle.LINES,
              text: PasteDescription.PASTE,
              buttonType: ButtonType.Capsule
            })
              .height(40)
              .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                if (result === PasteButtonOnClickResult.SUCCESS) {
                  this.handleZeroPermissionPaste();
                } else {
                  this.showToast('Paste permission not granted');
                }
              })
          }
          .width('100%')

          TextInput({ placeholder: 'Display Name (e.g. Home Workstation)', text: this.formName })
            .height(40)
            .fontSize(13)
            .backgroundColor(this.isDarkTheme() ? '#0D1117' : '#FFFFFF')
            .fontColor(this.isDarkTheme() ? '#F8FAFC' : '#0F172A')
            .placeholderColor('#64748B')
            .onChange((val: string) => {
              this.formName = val;
            })

          TextInput({
            placeholder: 'Server URL or t3code://pair?host=...&token=...',
            text: this.formUrl
          })
            .height(40)
            .fontSize(13)
            .backgroundColor(this.isDarkTheme() ? '#0D1117' : '#FFFFFF')
            .fontColor(this.isDarkTheme() ? '#F8FAFC' : '#0F172A')
            .placeholderColor('#64748B')
            .onChange((val: string) => {
              this.formUrl = val;
            })

          TextInput({ placeholder: 'Optional Pairing Token', text: this.formToken })
            .height(40)
            .fontSize(13)
            .backgroundColor(this.isDarkTheme() ? '#0D1117' : '#FFFFFF')
            .fontColor(this.isDarkTheme() ? '#F8FAFC' : '#0F172A')
            .placeholderColor('#64748B')
            .onChange((val: string) => {
              this.formToken = val;
            })

          Row({ space: 10 }) {
            Button('Bundled (Offline UI)')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .layoutWeight(1)
              .backgroundColor(this.formMode === 'bundled' ? '#0284C7' : (this.isDarkTheme() ? '#1E293B' : '#E2E8F0'))
              .fontColor(this.formMode === 'bundled' ? '#FFFFFF' : (this.isDarkTheme() ? '#94A3B8' : '#334155'))
              .onClick(() => {
                this.formMode = 'bundled';
              })

            Button('Direct (Remote UI)')
              .type(ButtonType.Capsule)
              .height(32)
              .fontSize(12)
              .layoutWeight(1)
              .backgroundColor(this.formMode === 'direct' ? '#4F46E5' : (this.isDarkTheme() ? '#1E293B' : '#E2E8F0'))
              .fontColor(this.formMode === 'direct' ? '#FFFFFF' : (this.isDarkTheme() ? '#94A3B8' : '#334155'))
              .onClick(() => {
                this.formMode = 'direct';
              })
          }
          .width('100%')

          Row() {
            Text('Trust self-signed TLS certificate for this host')
              .fontSize(12)
              .fontColor(this.isDarkTheme() ? '#94A3B8' : '#475569')
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.formTrustTls })
              .selectedColor('#38BDF8')
              .onChange((isOn: boolean) => {
                this.formTrustTls = isOn;
              })
          }
          .width('100%')

          Button('Save & Connect')
            .type(ButtonType.Capsule)
            .width('100%')
            .height(40)
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor('#2563EB')
            .fontColor('#FFFFFF')
            .onClick(() => {
              this.saveFormProfileAndConnect();
            })
        }
        .width('100%')
        .padding(14)
        .borderRadius(14)
        .backgroundColor(this.isDarkTheme() ? '#161B22' : '#F8FAFC')
        .border({ width: 1, color: this.isDarkTheme() ? '#30363D' : '#CBD5E1' })

        // Diagnostics Footer
        Column({ space: 4 }) {
          Text('Platform & Bridge Diagnostics')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.isDarkTheme() ? '#94A3B8' : '#475569')
          Text(
            `Form Factor: ${this.deviceFormFactor} · SDK API: ${deviceInfo.sdkApiVersion} · App: ${APP_VERSION_NAME} · Bridge: v${BRIDGE_VERSION}`
          )
            .fontSize(11)
            .fontColor(this.isDarkTheme() ? '#64748B' : '#64748B')
          Text(
            `Window: ${this.windowWidthVp}×${this.windowHeightVp} vp · Safe Top/Bottom: ${this.safeTopVp}/${this.safeBottomVp} vp · Shortcuts: Ctrl+, / Ctrl+R / F5`
          )
            .fontSize(11)
            .fontColor(this.isDarkTheme() ? '#64748B' : '#64748B')
          if (this.statusMessage.length > 0) {
            Text(`Status: ${this.statusMessage}`)
              .fontSize(11)
              .fontColor('#38BDF8')
          }
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ top: 4, bottom: 20 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 24 })
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Web({ src: this.currentUrl, controller: this.webController })
        .width('100%')
        .height('100%')
        .backgroundColor(this.isDarkTheme() ? '#0D1117' : '#FFFFFF')
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .databaseAccess(true)
        .fileAccess(true)
        .onlineImageAccess(true)
        .mixedMode(MixedMode.All)
        .darkMode(WebDarkMode.Auto)
        .forceDarkAccess(false)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .javaScriptProxy({
          object: this.bridge as object,
          name: 't3HarmonyBridge',
          methodList: T3WebBridge.SYNC_METHOD_LIST,
          asyncMethodList: T3WebBridge.ASYNC_METHOD_LIST,
          controller: this.webController
        })
        .onControllerAttached(() => {
          if (this.abilityContext !== null) {
            this.schemeHandler = T3SchemeHandler.attach(this.webController, this.abilityContext);
          }
        })
        .onLoadIntercept((event: OnLoadInterceptEvent): boolean => {
          if (!event || !event.data || !event.data.isMainFrame()) {
            return false;
          }
          const targetUrl: string = event.data.getRequestUrl();
          const trimmed: string = targetUrl.trim();
          const lower: string = trimmed.toLowerCase();
          if (lower === 'about:blank' || ServerProfileStore.isAllowedOrigin(trimmed)) {
            return false;
          }
          if (lower.startsWith('http://') || lower.startsWith('https://')) {
            hilog.info(LOG_DOMAIN, LOG_TAG, 'Redirecting external navigation to system browser');
            if (this.bridge !== null) {
              this.bridge.openExternal(trimmed);
            }
            return true;
          }
          return false;
        })
        .onPageBegin(() => {
          this.isPageLoading = true;
        })
        .onPageEnd((_event?: OnPageEndEvent) => {
          this.isPageLoading = false;
          this.webReady = true;
          this.syncWebSafeAreaAndInsets();
          this.syncWebTheme();
          this.syncWebDevice();
          if (this.pendingDeepLink.length > 0) {
            this.consumeAndApplyDeepLink();
          }
        })
        .onShowFileSelector((event?: OnShowFileSelectorEvent): boolean => {
          if (!event || this.abilityContext === null) {
            return false;
          }
          return FilePickerService.handleFileSelector(this.abilityContext, event);
        })
        .onSslErrorEvent((event: SslErrorEvent) => {
          const host: string = ServerProfileStore.extractHost(event.url);
          if (host.length > 0 && ServerProfileStore.getInstance().isHostTrusted(host)) {
            hilog.info(LOG_DOMAIN, LOG_TAG, 'Allowing user-trusted self-signed TLS for %{public}s', host);
            event.handler.handleConfirm();
          } else {
            hilog.warn(LOG_DOMAIN, LOG_TAG, 'Rejected untrusted TLS certificate for %{public}s', host);
            event.handler.handleCancel();
          }
        })

      // Subtle floating corner pill to open the Native Server Hub
      Row({ space: 6 }) {
        Circle()
          .width(7)
          .height(7)
          .fill(this.isPageLoading ? '#F59E0B' : '#22C55E')
        Text('T3 Hub')
          .fontSize(11)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.isDarkTheme() ? '#E2E8F0' : '#0F172A')
      }
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .borderRadius(16)
      .backgroundColor(this.isDarkTheme() ? '#CC161B22' : '#CCF1F5F9')
      .border({ width: 1, color: this.isDarkTheme() ? '#4038BDF8' : '#400284C7' })
      .margin({ top: this.safeTopVp + 8, right: 12 })
      .onClick(() => {
        this.refreshProfiles();
        this.showServerHub = true;
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.isDarkTheme() ? '#0D1117' : '#FFFFFF')
    .focusable(true)
    .onKeyEvent((event: KeyEvent): boolean => {
      return this.handlePhysicalKeyEvent(event);
    })
    .bindSheet($$this.showServerHub, this.ServerHubSheet(), {
      height: SheetSize.LARGE,
      dragBar: true,
      backgroundColor: this.isDarkTheme() ? '#0D1117' : '#FFFFFF'
    })
  }
}
