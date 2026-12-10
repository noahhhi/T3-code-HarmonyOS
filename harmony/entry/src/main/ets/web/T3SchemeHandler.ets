import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { WebNetErrorList } from '@ohos.web.netErrorList';

const LOG_DOMAIN: number = 0x3305;
const LOG_TAG: string = 'T3SchemeHandler';

const VIRTUAL_HOST: string = 't3code.local';
const RAWFILE_WEB_ROOT: string = 'web';

export class T3SchemeHandler {
  private static readonly MIME_TYPES: Map<string, string> = T3SchemeHandler.buildMimeMap();
  private static readonly TEXT_MIMES: Set<string> = new Set<string>([
    'text/html',
    'text/css',
    'text/plain',
    'application/javascript',
    'application/json',
    'application/manifest+json',
    'image/svg+xml'
  ]);

  private static buildMimeMap(): Map<string, string> {
    const map: Map<string, string> = new Map<string, string>();
    map.set('.html', 'text/html');
    map.set('.htm', 'text/html');
    map.set('.js', 'application/javascript');
    map.set('.mjs', 'application/javascript');
    map.set('.css', 'text/css');
    map.set('.json', 'application/json');
    map.set('.webmanifest', 'application/manifest+json');
    map.set('.svg', 'image/svg+xml');
    map.set('.png', 'image/png');
    map.set('.jpg', 'image/jpeg');
    map.set('.jpeg', 'image/jpeg');
    map.set('.webp', 'image/webp');
    map.set('.ico', 'image/x-icon');
    map.set('.wasm', 'application/wasm');
    map.set('.woff', 'font/woff');
    map.set('.woff2', 'font/woff2');
    map.set('.ttf', 'font/ttf');
    map.set('.otf', 'font/otf');
    map.set('.mp3', 'audio/mpeg');
    map.set('.wav', 'audio/wav');
    map.set('.txt', 'text/plain');
    map.set('.map', 'application/json');
    map.set('.pdf', 'application/pdf');
    map.set('.zst', 'application/zstd');
    return map;
  }

  static attach(
    controller: webview.WebviewController,
    context: common.UIAbilityContext
  ): webview.WebSchemeHandler {
    const handler: webview.WebSchemeHandler = new webview.WebSchemeHandler();
    handler.onRequestStart(
      (
        request: webview.WebSchemeHandlerRequest,
        resourceHandler: webview.WebResourceHandler
      ): boolean => {
        return T3SchemeHandler.handleRequest(request, resourceHandler, context);
      }
    );
    try {
      controller.setWebSchemeHandler('https', handler);
      hilog.info(LOG_DOMAIN, LOG_TAG, 'Attached WebSchemeHandler for https://%{public}s', VIRTUAL_HOST);
    } catch (err) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'setWebSchemeHandler failed: %{public}s', String(err));
    }
    return handler;
  }

  private static handleRequest(
    request: webview.WebSchemeHandlerRequest,
    resourceHandler: webview.WebResourceHandler,
    context: common.UIAbilityContext
  ): boolean {
    const url: string = request.getRequestUrl();
    const host: string = T3SchemeHandler.extractHost(url);
    if (host !== VIRTUAL_HOST) {
      return false;
    }

    const pathname: string = T3SchemeHandler.extractPathname(url);
    const safeRelPath: string | null = T3SchemeHandler.sanitizePath(pathname);
    if (safeRelPath === null) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Blocked invalid virtual path: %{public}s', pathname);
      T3SchemeHandler.failSafely(resourceHandler, WebNetErrorList.ERR_FILE_NOT_FOUND);
      return true;
    }

    const relPath: string = safeRelPath.length === 0 ? 'index.html' : safeRelPath;
    const rawPath: string = `${RAWFILE_WEB_ROOT}/${relPath}`;
    const ext: string = T3SchemeHandler.getExtension(relPath);

    try {
      const bytes: Uint8Array = context.resourceManager.getRawFileContentSync(rawPath);
      const mime: string = T3SchemeHandler.lookupMimeType(ext);
      T3SchemeHandler.sendSuccess(resourceHandler, bytes, mime);
      return true;
    } catch (_missingErr) {
      // SPA fallback for extensionless routes (e.g., /pair, /threads/abc, /settings)
      if (ext.length === 0 || ext === '.html') {
        try {
          const indexBytes: Uint8Array = context.resourceManager.getRawFileContentSync(
            `${RAWFILE_WEB_ROOT}/index.html`
          );
          T3SchemeHandler.sendSuccess(resourceHandler, indexBytes, 'text/html');
          return true;
        } catch (fallbackErr) {
          hilog.error(
            LOG_DOMAIN,
            LOG_TAG,
            'Fallback index.html missing: %{public}s',
            String(fallbackErr)
          );
          T3SchemeHandler.failSafely(resourceHandler, WebNetErrorList.ERR_FILE_NOT_FOUND);
          return true;
        }
      }

      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Static asset not found: %{public}s', rawPath);
      T3SchemeHandler.sendNotFound(resourceHandler);
      return true;
    }
  }

  private static failSafely(
    resourceHandler: webview.WebResourceHandler,
    errorCode: WebNetErrorList
  ): void {
    try {
      resourceHandler.didFail(errorCode);
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'didFail failed: %{public}s', String(err));
    }
  }

  private static sendSuccess(
    resourceHandler: webview.WebResourceHandler,
    bytes: Uint8Array,
    mime: string
  ): void {
    try {
      const response: webview.WebSchemeHandlerResponse = new webview.WebSchemeHandlerResponse();
      response.setNetErrorCode(WebNetErrorList.NET_OK);
      response.setStatus(200);
      response.setStatusText('OK');
      response.setMimeType(mime);
      if (T3SchemeHandler.TEXT_MIMES.has(mime)) {
        response.setEncoding('utf-8');
      }
      response.setHeaderByName('Cache-Control', 'no-cache', true);
      response.setHeaderByName('Cross-Origin-Resource-Policy', 'same-origin', true);

      resourceHandler.didReceiveResponse(response);
      const buffer: ArrayBuffer = bytes.buffer.slice(
        bytes.byteOffset,
        bytes.byteOffset + bytes.byteLength
      );
      if (buffer.byteLength > 0) {
        resourceHandler.didReceiveResponseBody(buffer);
      }
      resourceHandler.didFinish();
    } catch (err) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'sendSuccess failed: %{public}s', String(err));
      T3SchemeHandler.failSafely(resourceHandler, WebNetErrorList.ERR_FAILED);
    }
  }

  private static sendNotFound(resourceHandler: webview.WebResourceHandler): void {
    try {
      const response: webview.WebSchemeHandlerResponse = new webview.WebSchemeHandlerResponse();
      response.setNetErrorCode(WebNetErrorList.NET_OK);
      response.setStatus(404);
      response.setStatusText('Not Found');
      response.setMimeType('text/plain');
      response.setEncoding('utf-8');
      response.setHeaderByName('Cache-Control', 'no-store', true);
      resourceHandler.didReceiveResponse(response);
      resourceHandler.didFinish();
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'sendNotFound failed: %{public}s', String(err));
    }
  }

  private static extractHost(url: string): string {
    const schemeIdx: number = url.indexOf('://');
    if (schemeIdx <= 0) {
      return '';
    }
    const scheme: string = url.substring(0, schemeIdx).toLowerCase();
    if (scheme !== 'https') {
      return '';
    }

    const rest: string = url.substring(schemeIdx + 3);
    let endIdx: number = rest.length;
    for (let i: number = 0; i < rest.length; i++) {
      const ch: string = rest.charAt(i);
      if (ch === '/' || ch === '?' || ch === '#' || ch === '\\') {
        endIdx = i;
        break;
      }
    }

    const authority: string = rest.substring(0, endIdx);
    const atIdx: number = authority.lastIndexOf('@');
    const hostPort: string = atIdx >= 0 ? authority.substring(atIdx + 1) : authority;
    if (hostPort.length === 0) {
      return '';
    }

    let host: string = '';
    let port: string = '';
    if (hostPort.startsWith('[')) {
      const closeBracket: number = hostPort.indexOf(']');
      if (closeBracket <= 1) {
        return '';
      }
      host = hostPort.substring(0, closeBracket + 1);
      const afterBracket: string = hostPort.substring(closeBracket + 1);
      if (afterBracket.length > 0) {
        if (!afterBracket.startsWith(':')) {
          return '';
        }
        port = afterBracket.substring(1);
      }
    } else {
      const colonIdx: number = hostPort.indexOf(':');
      if (colonIdx >= 0) {
        if (hostPort.indexOf(':', colonIdx + 1) >= 0) {
          return '';
        }
        host = hostPort.substring(0, colonIdx);
        port = hostPort.substring(colonIdx + 1);
      } else {
        host = hostPort;
      }
    }

    if (host.length === 0 || (port !== '' && port !== '443')) {
      return '';
    }
    return host.toLowerCase();
  }

  private static extractPathname(url: string): string {
    const schemeIdx: number = url.indexOf('://');
    if (schemeIdx < 0) {
      return '/';
    }
    const rest: string = url.substring(schemeIdx + 3);
    let firstDelimIdx: number = -1;
    for (let i: number = 0; i < rest.length; i++) {
      const ch: string = rest.charAt(i);
      if (ch === '/' || ch === '?' || ch === '#') {
        firstDelimIdx = i;
        break;
      }
    }
    if (firstDelimIdx < 0 || rest.charAt(firstDelimIdx) !== '/') {
      return '/';
    }
    let path: string = rest.substring(firstDelimIdx);
    const hashIdx: number = path.indexOf('#');
    if (hashIdx >= 0) {
      path = path.substring(0, hashIdx);
    }
    const queryIdx: number = path.indexOf('?');
    if (queryIdx >= 0) {
      path = path.substring(0, queryIdx);
    }
    return path;
  }

  private static sanitizePath(pathname: string): string | null {
    let current: string = pathname;
    if (T3SchemeHandler.hasUnsafeSegment(current)) {
      return null;
    }
    for (let pass: number = 0; pass < 2; pass++) {
      let decoded: string = current;
      try {
        decoded = decodeURIComponent(current);
      } catch (_err) {
        return null;
      }
      if (T3SchemeHandler.hasUnsafeSegment(decoded)) {
        return null;
      }
      if (decoded === current) {
        break;
      }
      current = decoded;
    }

    const segments: Array<string> = current.split('/');
    const cleanSegments: Array<string> = [];
    for (let i: number = 0; i < segments.length; i++) {
      const seg: string = segments[i];
      if (seg.length === 0) {
        continue;
      }
      cleanSegments.push(seg);
    }
    return cleanSegments.join('/');
  }

  private static hasUnsafeSegment(raw: string): boolean {
    if (raw.indexOf('\0') >= 0 || raw.indexOf('\\') >= 0) {
      return true;
    }
    const lower: string = raw.toLowerCase();
    if (lower.indexOf('%00') >= 0 || lower.indexOf('%5c') >= 0) {
      return true;
    }
    const parts: Array<string> = raw.split('/');
    for (let i: number = 0; i < parts.length; i++) {
      if (parts[i] === '..' || parts[i] === '.') {
        return true;
      }
    }
    return false;
  }

  private static getExtension(relPath: string): string {
    const lastSlash: number = relPath.lastIndexOf('/');
    const fileName: string = lastSlash >= 0 ? relPath.substring(lastSlash + 1) : relPath;
    const lastDot: number = fileName.lastIndexOf('.');
    if (lastDot <= 0 || lastDot === fileName.length - 1) {
      return '';
    }
    return fileName.substring(lastDot).toLowerCase();
  }

  private static lookupMimeType(ext: string): string {
    const found: string | undefined = T3SchemeHandler.MIME_TYPES.get(ext);
    return found !== undefined ? found : 'application/octet-stream';
  }
}
