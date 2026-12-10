import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const LOG_DOMAIN: number = 0x3302;
const LOG_TAG: string = 'T3Clipboard';

export class ClipboardService {
  static async copyText(text: string): Promise<boolean> {
    try {
      const pasteData: pasteboard.PasteData = pasteboard.createData(
        pasteboard.MIMETYPE_TEXT_PLAIN,
        text
      );
      const systemPasteboard: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      await systemPasteboard.setData(pasteData);
      return true;
    } catch (err) {
      const bErr: BusinessError = err as BusinessError;
      hilog.error(
        LOG_DOMAIN,
        LOG_TAG,
        'copyText failed (code=%{public}d): %{public}s',
        bErr.code ?? -1,
        bErr.message ?? String(err)
      );
      return false;
    }
  }

  /**
   * MUST only be invoked inside an ArkUI PasteButton.onClick handler
   * when result === PasteButtonOnClickResult.SUCCESS.
   */
  static async readFromPasteButtonClick(): Promise<string> {
    try {
      const systemPasteboard: pasteboard.SystemPasteboard = pasteboard.getSystemPasteboard();
      const pasteData: pasteboard.PasteData = await systemPasteboard.getData();
      const primaryText: string = pasteData.getPrimaryText();
      return primaryText ?? '';
    } catch (err) {
      const bErr: BusinessError = err as BusinessError;
      hilog.error(
        LOG_DOMAIN,
        LOG_TAG,
        'readFromPasteButtonClick failed (code=%{public}d): %{public}s',
        bErr.code ?? -1,
        bErr.message ?? String(err)
      );
      return '';
    }
  }
}
