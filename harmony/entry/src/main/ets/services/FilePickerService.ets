import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { picker } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const LOG_DOMAIN: number = 0x3303;
const LOG_TAG: string = 'T3FilePicker';

export class FilePickerService {
  static handleFileSelector(
    context: common.UIAbilityContext,
    event: OnShowFileSelectorEvent
  ): boolean {
    const acceptTypes: Array<string> = event.fileSelector.getAcceptType();
    const isMultiple: boolean =
      event.fileSelector.getMode() === FileSelectorMode.FileOpenMultipleMode;

    if (FilePickerService.isImageOnlyAccept(acceptTypes)) {
      FilePickerService.pickImages(event, isMultiple);
    } else {
      FilePickerService.pickDocuments(context, event, isMultiple);
    }
    return true;
  }

  private static isImageOnlyAccept(acceptTypes: Array<string>): boolean {
    if (!acceptTypes || acceptTypes.length === 0) {
      return false;
    }
    let hasNonEmpty: boolean = false;
    for (let i: number = 0; i < acceptTypes.length; i++) {
      const raw: string = acceptTypes[i].trim().toLowerCase();
      if (raw.length === 0) {
        continue;
      }
      hasNonEmpty = true;
      const isImage: boolean =
        raw.startsWith('image/') ||
        raw === '.png' ||
        raw === '.jpg' ||
        raw === '.jpeg' ||
        raw === '.webp' ||
        raw === '.gif' ||
        raw === '.bmp' ||
        raw === '.heic';
      if (!isImage) {
        return false;
      }
    }
    return hasNonEmpty;
  }

  private static pickImages(event: OnShowFileSelectorEvent, isMultiple: boolean): void {
    try {
      const options: photoAccessHelper.PhotoSelectOptions =
        new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = isMultiple ? 9 : 1;

      const photoPicker: photoAccessHelper.PhotoViewPicker =
        new photoAccessHelper.PhotoViewPicker();
      photoPicker
        .select(options)
        .then((result: photoAccessHelper.PhotoSelectResult) => {
          const uris: Array<string> =
            result && result.photoUris ? result.photoUris : [];
          event.result.handleFileList(uris);
        })
        .catch((err: BusinessError) => {
          hilog.warn(
            LOG_DOMAIN,
            LOG_TAG,
            'PhotoViewPicker failed (code=%{public}d): %{public}s',
            err.code ?? -1,
            err.message ?? String(err)
          );
          event.result.handleFileList([]);
        });
    } catch (err) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'pickImages threw: %{public}s', String(err));
      event.result.handleFileList([]);
    }
  }

  private static pickDocuments(
    context: common.UIAbilityContext,
    event: OnShowFileSelectorEvent,
    isMultiple: boolean
  ): void {
    try {
      const options: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      options.maxSelectNumber = isMultiple ? 10 : 1;

      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(context);
      docPicker
        .select(options)
        .then((uris: Array<string>) => {
          event.result.handleFileList(uris ? uris : []);
        })
        .catch((err: BusinessError) => {
          hilog.warn(
            LOG_DOMAIN,
            LOG_TAG,
            'DocumentViewPicker failed (code=%{public}d): %{public}s',
            err.code ?? -1,
            err.message ?? String(err)
          );
          event.result.handleFileList([]);
        });
    } catch (err) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'pickDocuments threw: %{public}s', String(err));
      event.result.handleFileList([]);
    }
  }
}
