import {
  AbilityConstant,
  Configuration,
  ConfigurationConstant,
  UIAbility,
  Want
} from '@kit.AbilityKit';
import { display, KeyboardAvoidMode, window } from '@kit.ArkUI';
import { backgroundTaskManager } from '@kit.BackgroundTasksKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  AppLifecycleState,
  AppStorageKeys,
  AppThemeMode,
  DeviceFormFactor
} from '../model/Types';
import { ServerProfileStore } from '../services/ServerProfileStore';

const LOG_DOMAIN: number = 0x3300;
const LOG_TAG: string = 'T3EntryAbility';

export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | null = null;
  private suspendDelayId: number = -1;
  private foldListenerRegistered: boolean = false;
  private densityPixels: number = 3;

  private readonly onAvoidAreaChange = (_data: window.AvoidAreaOptions): void => {
    this.syncAvoidAreas();
  };

  private readonly onKeyboardHeightChange = (heightPx: number): void => {
    const vp: number = this.toVp(heightPx);
    AppStorage.setOrCreate<number>(AppStorageKeys.KEYBOARD_HEIGHT_VP, vp);
  };

  private readonly onWindowSizeChange = (size: window.Size): void => {
    this.syncWindowMetrics(size.width, size.height);
  };

  private readonly onFoldStatusChange = (status: display.FoldStatus): void => {
    AppStorage.setOrCreate<number>(AppStorageKeys.FOLD_STATUS, status as number);
    if (this.mainWindow !== null) {
      try {
        const rect: window.Rect = this.mainWindow.getWindowProperties().windowRect;
        this.syncWindowMetrics(rect.width, rect.height);
      } catch (_err) {
        // Ignore transient display transition errors
      }
    }
  };

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onCreate');
    this.initAppStorageDefaults();
    ServerProfileStore.getInstance().init(this.context);

    try {
      this.context
        .getApplicationContext()
        .setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'setColorMode failed: %{public}s', String(err));
    }

    this.syncThemeFromColorMode(this.context.config.colorMode);
    this.captureDeepLink(want);
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onNewWant');
    this.captureDeepLink(want);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onWindowStageCreate');
    this.refreshDensity();

    windowStage.getMainWindow((err: BusinessError, win: window.Window) => {
      if (err && err.code !== 0) {
        hilog.error(LOG_DOMAIN, LOG_TAG, 'getMainWindow failed: %{public}s', err.message);
        return;
      }
      this.mainWindow = win;
      this.configureWindow(win);

      windowStage.loadContent('pages/Index', (loadErr: BusinessError) => {
        if (loadErr && loadErr.code !== 0) {
          hilog.error(LOG_DOMAIN, LOG_TAG, 'loadContent failed: %{public}s', loadErr.message);
          return;
        }
        try {
          win.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
        } catch (kbErr) {
          hilog.warn(LOG_DOMAIN, LOG_TAG, 'setKeyboardAvoidMode failed: %{public}s', String(kbErr));
        }
        this.syncAvoidAreas();
        this.applySystemBarColors();
      });
    });
  }

  onWindowStageDestroy(): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onWindowStageDestroy');
    if (this.mainWindow !== null) {
      try {
        this.mainWindow.off('avoidAreaChange', this.onAvoidAreaChange);
      } catch (_err) {
        // Ignore cleanup errors on shutdown
      }
      try {
        this.mainWindow.off('keyboardHeightChange', this.onKeyboardHeightChange);
      } catch (_err) {
        // Ignore cleanup errors on shutdown
      }
      try {
        this.mainWindow.off('windowSizeChange', this.onWindowSizeChange);
      } catch (_err) {
        // Ignore cleanup errors on shutdown
      }
      this.mainWindow = null;
    }
    if (this.foldListenerRegistered) {
      try {
        display.off('foldStatusChange', this.onFoldStatusChange);
      } catch (_err) {
        // Ignore cleanup errors
      }
      this.foldListenerRegistered = false;
    }
    this.cancelSuspendDelaySafely();
  }

  onConfigurationUpdate(newConfig: Configuration): void {
    this.syncThemeFromColorMode(newConfig.colorMode);
    this.applySystemBarColors();
  }

  onForeground(): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onForeground');
    this.cancelSuspendDelaySafely();
    this.publishLifecycleState('foreground');
  }

  onBackground(): void {
    hilog.info(LOG_DOMAIN, LOG_TAG, 'EntryAbility onBackground');
    this.requestSuspendDelaySafely();
    this.publishLifecycleState('background');
  }

  private initAppStorageDefaults(): void {
    AppStorage.setOrCreate<number>(AppStorageKeys.SAFE_TOP_VP, 0);
    AppStorage.setOrCreate<number>(AppStorageKeys.SAFE_BOTTOM_VP, 0);
    AppStorage.setOrCreate<number>(AppStorageKeys.SAFE_LEFT_VP, 0);
    AppStorage.setOrCreate<number>(AppStorageKeys.SAFE_RIGHT_VP, 0);
    AppStorage.setOrCreate<number>(AppStorageKeys.KEYBOARD_HEIGHT_VP, 0);
    AppStorage.setOrCreate<AppThemeMode>(AppStorageKeys.THEME_MODE, 'dark');
    AppStorage.setOrCreate<DeviceFormFactor>(
      AppStorageKeys.DEVICE_FORM_FACTOR,
      this.detectFormFactor(0)
    );
    AppStorage.setOrCreate<AppLifecycleState>(AppStorageKeys.LIFECYCLE_STATE, 'foreground');
    AppStorage.setOrCreate<number>(AppStorageKeys.LIFECYCLE_SEQ, 0);
    AppStorage.setOrCreate<string>(AppStorageKeys.PENDING_DEEP_LINK, '');
    AppStorage.setOrCreate<number>(AppStorageKeys.WINDOW_WIDTH_VP, 0);
    AppStorage.setOrCreate<number>(AppStorageKeys.WINDOW_HEIGHT_VP, 0);
    AppStorage.setOrCreate<number>(AppStorageKeys.FOLD_STATUS, 0);
  }

  private configureWindow(win: window.Window): void {
    win.setWindowLayoutFullScreen(true).catch((err: BusinessError) => {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'setWindowLayoutFullScreen failed: %{public}s', err.message);
    });

    try {
      const rect: window.Rect = win.getWindowProperties().windowRect;
      this.syncWindowMetrics(rect.width, rect.height);
    } catch (_err) {
      // Ignore if window rect is not ready yet
    }

    try {
      win.on('avoidAreaChange', this.onAvoidAreaChange);
      win.on('keyboardHeightChange', this.onKeyboardHeightChange);
      win.on('windowSizeChange', this.onWindowSizeChange);
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Window listener registration failed: %{public}s', String(err));
    }

    try {
      if (display.isFoldable()) {
        display.on('foldStatusChange', this.onFoldStatusChange);
        this.foldListenerRegistered = true;
      }
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Foldable listener registration skipped: %{public}s', String(err));
    }
  }

  private refreshDensity(): void {
    try {
      const defDisplay: display.Display = display.getDefaultDisplaySync();
      if (defDisplay && defDisplay.densityPixels > 0) {
        this.densityPixels = defDisplay.densityPixels;
      }
    } catch (_err) {
      this.densityPixels = 3;
    }
  }

  private toVp(px: number): number {
    if (px <= 0) {
      return 0;
    }
    const density: number = this.densityPixels > 0 ? this.densityPixels : 3;
    return Math.round((px / density) * 10) / 10;
  }

  private syncAvoidAreas(): void {
    if (this.mainWindow === null) {
      return;
    }
    this.refreshDensity();
    try {
      const sysArea: window.AvoidArea = this.mainWindow.getWindowAvoidArea(
        window.AvoidAreaType.TYPE_SYSTEM
      );
      const navArea: window.AvoidArea = this.mainWindow.getWindowAvoidArea(
        window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR
      );

      const topPx: number = sysArea.topRect.height;
      const bottomPx: number = Math.max(sysArea.bottomRect.height, navArea.bottomRect.height);
      const leftPx: number = sysArea.leftRect.width;
      const rightPx: number = sysArea.rightRect.width;

      AppStorage.setOrCreate<number>(AppStorageKeys.SAFE_TOP_VP, this.toVp(topPx));
      AppStorage.setOrCreate<number>(AppStorageKeys.SAFE_BOTTOM_VP, this.toVp(bottomPx));
      AppStorage.setOrCreate<number>(AppStorageKeys.SAFE_LEFT_VP, this.toVp(leftPx));
      AppStorage.setOrCreate<number>(AppStorageKeys.SAFE_RIGHT_VP, this.toVp(rightPx));
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'syncAvoidAreas failed: %{public}s', String(err));
    }
  }

  private syncWindowMetrics(widthPx: number, heightPx: number): void {
    this.refreshDensity();
    const widthVp: number = this.toVp(widthPx);
    const heightVp: number = this.toVp(heightPx);
    AppStorage.setOrCreate<number>(AppStorageKeys.WINDOW_WIDTH_VP, widthVp);
    AppStorage.setOrCreate<number>(AppStorageKeys.WINDOW_HEIGHT_VP, heightVp);
    AppStorage.setOrCreate<DeviceFormFactor>(
      AppStorageKeys.DEVICE_FORM_FACTOR,
      this.detectFormFactor(widthVp)
    );
  }

  private detectFormFactor(widthVp: number): DeviceFormFactor {
    const rawType: string = (deviceInfo.deviceType ?? '').toLowerCase();
    if (rawType === '2in1' || rawType === 'pc') {
      return '2in1';
    }
    if (rawType === 'tablet') {
      return 'tablet';
    }
    if (widthVp >= 1024) {
      return '2in1';
    }
    if (widthVp >= 600) {
      return 'tablet';
    }
    return 'phone';
  }

  private syncThemeFromColorMode(colorMode: ConfigurationConstant.ColorMode | undefined): void {
    const isLight: boolean = colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT;
    const theme: AppThemeMode = isLight ? 'light' : 'dark';
    AppStorage.setOrCreate<AppThemeMode>(AppStorageKeys.THEME_MODE, theme);
  }

  private applySystemBarColors(): void {
    if (this.mainWindow === null) {
      return;
    }
    const theme: AppThemeMode =
      AppStorage.get<AppThemeMode>(AppStorageKeys.THEME_MODE) ?? 'dark';
    const isDark: boolean = theme === 'dark';
    const props: window.SystemBarProperties = {
      statusBarColor: '#00000000',
      statusBarContentColor: isDark ? '#F1F5F9' : '#0F172A',
      navigationBarColor: '#00000000',
      navigationBarContentColor: isDark ? '#F1F5F9' : '#0F172A'
    };
    this.mainWindow.setWindowSystemBarProperties(props).catch((err: BusinessError) => {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'setWindowSystemBarProperties failed: %{public}s', err.message);
    });
  }

  private captureDeepLink(want: Want): void {
    if (!want || typeof want.uri !== 'string') {
      return;
    }
    const uri: string = want.uri.trim();
    const lower: string = uri.toLowerCase();
    if (lower.startsWith('t3code://') || lower.startsWith('t3code-nightly://')) {
      hilog.info(LOG_DOMAIN, LOG_TAG, 'Captured deep link URI');
      AppStorage.setOrCreate<string>(AppStorageKeys.PENDING_DEEP_LINK, uri);
    }
  }

  private publishLifecycleState(state: AppLifecycleState): void {
    const prevSeq: number = AppStorage.get<number>(AppStorageKeys.LIFECYCLE_SEQ) ?? 0;
    AppStorage.setOrCreate<AppLifecycleState>(AppStorageKeys.LIFECYCLE_STATE, state);
    AppStorage.setOrCreate<number>(AppStorageKeys.LIFECYCLE_SEQ, prevSeq + 1);
  }

  private requestSuspendDelaySafely(): void {
    if (
      this.suspendDelayId >= 0 ||
      !canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.TransientTask')
    ) {
      return;
    }
    try {
      const delayInfo: backgroundTaskManager.DelaySuspendInfo =
        backgroundTaskManager.requestSuspendDelay('T3 Code active session grace period', () => {
          this.cancelSuspendDelaySafely();
        });
      this.suspendDelayId = delayInfo.requestId;
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'requestSuspendDelay unavailable: %{public}s', String(err));
      this.suspendDelayId = -1;
    }
  }

  private cancelSuspendDelaySafely(): void {
    if (
      this.suspendDelayId < 0 ||
      !canIUse('SystemCapability.ResourceSchedule.BackgroundTaskManager.TransientTask')
    ) {
      return;
    }
    const reqId: number = this.suspendDelayId;
    this.suspendDelayId = -1;
    try {
      backgroundTaskManager.cancelSuspendDelay(reqId);
    } catch (_err) {
      // Already cancelled or expired
    }
  }
}
