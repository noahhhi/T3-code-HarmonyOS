import { VIRTUAL_HOST } from "./protocol.js";

export interface MimeEntry {
  readonly mimeType: string;
  readonly encoding: string | null;
}

export interface ResolvedRawFile {
  readonly rawPath: string;
  readonly isAsset: boolean;
  readonly mimeType: string;
  readonly encoding: string | null;
}

export const RAWFILE_WEB_ROOT = "web" as const;
export const SPA_ENTRY_RAW_PATH = `${RAWFILE_WEB_ROOT}/index.html` as const;

/**
 * Strict MIME map for Vite assets, WASM, PDF.js, audio, fonts, and web manifests.
 * Mirrors `T3SchemeHandler.ets` so Node tests and ArkTS stay 1:1 consistent.
 */
export const MIME_MAP: Readonly<Record<string, MimeEntry>> = {
  ".html": { mimeType: "text/html", encoding: "utf-8" },
  ".js": { mimeType: "application/javascript", encoding: "utf-8" },
  ".mjs": { mimeType: "application/javascript", encoding: "utf-8" },
  ".css": { mimeType: "text/css", encoding: "utf-8" },
  ".json": { mimeType: "application/json", encoding: "utf-8" },
  ".webmanifest": { mimeType: "application/manifest+json", encoding: "utf-8" },
  ".svg": { mimeType: "image/svg+xml", encoding: "utf-8" },
  ".png": { mimeType: "image/png", encoding: null },
  ".jpg": { mimeType: "image/jpeg", encoding: null },
  ".jpeg": { mimeType: "image/jpeg", encoding: null },
  ".webp": { mimeType: "image/webp", encoding: null },
  ".ico": { mimeType: "image/x-icon", encoding: null },
  ".wasm": { mimeType: "application/wasm", encoding: null },
  ".woff": { mimeType: "font/woff", encoding: null },
  ".woff2": { mimeType: "font/woff2", encoding: null },
  ".ttf": { mimeType: "font/ttf", encoding: null },
  ".otf": { mimeType: "font/otf", encoding: null },
  ".mp3": { mimeType: "audio/mpeg", encoding: null },
  ".wav": { mimeType: "audio/wav", encoding: null },
  ".txt": { mimeType: "text/plain", encoding: "utf-8" },
  ".map": { mimeType: "application/json", encoding: "utf-8" },
  ".pdf": { mimeType: "application/pdf", encoding: null },
  ".zst": { mimeType: "application/zstd", encoding: null },
};

const SPA_FALLBACK_RESULT: ResolvedRawFile = {
  rawPath: SPA_ENTRY_RAW_PATH,
  isAsset: false,
  mimeType: "text/html",
  encoding: "utf-8",
};

/**
 * Returns true if and only if `rawUrl` targets the virtual HTTPS origin `https://t3code.local`.
 */
export function isVirtualAppUrl(rawUrl: string): boolean {
  if (typeof rawUrl !== "string") {
    return false;
  }
  const trimmed = rawUrl.trim();
  if (!trimmed) {
    return false;
  }
  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return false;
  }
  return (
    parsed.protocol === "https:" &&
    parsed.hostname.toLowerCase() === VIRTUAL_HOST &&
    parsed.port === ""
  );
}

/**
 * Extracts the raw path segment from a URL before WHATWG URL dot-segment normalization
 * collapses `..`, so path traversal attempts like `/assets/../../etc/passwd` are caught.
 */
function extractRawPathBeforeNormalization(rawUrl: string): string | null {
  const trimmed = rawUrl.trim();
  const schemeIdx = trimmed.indexOf("://");
  if (schemeIdx === -1) {
    return null;
  }
  const afterScheme = trimmed.slice(schemeIdx + 3);
  const pathStart = afterScheme.search(/[/?#\\]/);
  if (pathStart === -1) {
    return "/";
  }
  if (afterScheme[pathStart] === "\\") {
    return null;
  }
  const pathAndRest = afterScheme.slice(pathStart);
  if (pathAndRest.startsWith("?") || pathAndRest.startsWith("#")) {
    return "/";
  }
  const endIdx = pathAndRest.search(/[?#]/);
  return endIdx === -1 ? pathAndRest : pathAndRest.slice(0, endIdx);
}

function hasUnsafePathComponents(segmentInput: string): boolean {
  if (segmentInput.includes("\0") || segmentInput.includes("\\")) {
    return true;
  }
  const lower = segmentInput.toLowerCase();
  if (lower.includes("%00") || lower.includes("%5c")) {
    return true;
  }
  const segments = segmentInput.split("/");
  for (const segment of segments) {
    if (segment === ".." || segment === ".") {
      return true;
    }
  }
  return false;
}

function safeDecodePath(rawPath: string): string | null {
  let current = rawPath;
  if (hasUnsafePathComponents(current)) {
    return null;
  }
  // Decode up to two passes to catch single- and double-encoded traversal (%2e%2e, %252e%252e).
  for (let pass = 0; pass < 2; pass += 1) {
    let decoded: string;
    try {
      decoded = decodeURIComponent(current);
    } catch {
      return null;
    }
    if (hasUnsafePathComponents(decoded)) {
      return null;
    }
    if (decoded === current) {
      break;
    }
    current = decoded;
  }
  return current;
}

export function getMimeEntryForPath(pathname: string): MimeEntry | null {
  const lastSlash = pathname.lastIndexOf("/");
  const fileName = lastSlash >= 0 ? pathname.slice(lastSlash + 1) : pathname;
  if (!fileName) {
    return null;
  }
  const lastDot = fileName.lastIndexOf(".");
  if (lastDot <= 0 || lastDot === fileName.length - 1) {
    return null;
  }
  const ext = fileName.slice(lastDot).toLowerCase();
  return MIME_MAP[ext] ?? null;
}

/**
 * Resolves a virtual app URL (`https://t3code.local/...`) to an ArkTS `rawfile` resource path.
 *
 * - Returns `null` for non-virtual URLs or unsafe path traversal inputs.
 * - Resolves known static asset extensions to `web/<relativePath>` with `isAsset: true`.
 * - Falls back to `web/index.html` (`isAsset: false`, `text/html`, `utf-8`) for root `/`,
 *   empty paths, or SPA client routes without a known static file extension.
 */
export function resolveRawFilePath(rawUrl: string): ResolvedRawFile | null {
  if (!isVirtualAppUrl(rawUrl)) {
    return null;
  }

  const rawPath = extractRawPathBeforeNormalization(rawUrl);
  if (rawPath === null) {
    return null;
  }

  const decodedPath = safeDecodePath(rawPath);
  if (decodedPath === null) {
    return null;
  }

  // Collapse repeated slashes and strip leading/trailing slashes for clean relative path.
  const normalizedSegments = decodedPath
    .split("/")
    .filter((segment) => segment.length > 0);

  if (normalizedSegments.length === 0) {
    return { ...SPA_FALLBACK_RESULT };
  }

  const relativePath = normalizedSegments.join("/");
  const mime = getMimeEntryForPath(relativePath);
  if (!mime) {
    return { ...SPA_FALLBACK_RESULT };
  }

  return {
    rawPath: `${RAWFILE_WEB_ROOT}/${relativePath}`,
    isAsset: true,
    mimeType: mime.mimeType,
    encoding: mime.encoding,
  };
}
