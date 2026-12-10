import {
  VIRTUAL_HOST,
  VIRTUAL_ORIGIN,
  normalizeBundleMode,
  safeJsonParse,
  type HarmonyBundleMode,
} from "./protocol.js";

export type ServerProfileMode = HarmonyBundleMode;

export interface ServerProfile {
  readonly id: string;
  readonly name: string;
  readonly url: string;
  readonly mode: ServerProfileMode;
  readonly token?: string;
  readonly trustSelfSigned?: boolean;
  readonly isDefault?: boolean;
  readonly lastConnectedAt?: number;
}

export interface PairingLinkInfo {
  readonly host: string;
  readonly token: string;
  readonly label?: string;
}

export type ServerEndpointKind = "loopback" | "tailscale" | "lan" | "remote";

const ALLOWED_SERVER_PROTOCOLS = new Set(["http:", "https:", "ws:", "wss:"]);
const APP_PAIR_PROTOCOL_RE = /^t3code(?:-[a-z\d-]+)?:$/i;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function parseIpv4Octets(hostname: string): [number, number, number, number] | null {
  const parts = hostname.split(".");
  if (parts.length !== 4) {
    return null;
  }
  const octets: number[] = [];
  for (const part of parts) {
    if (!/^\d{1,3}$/.test(part)) {
      return null;
    }
    const num = Number(part);
    if (!Number.isInteger(num) || num < 0 || num > 255) {
      return null;
    }
    octets.push(num);
  }
  return [octets[0]!, octets[1]!, octets[2]!, octets[3]!];
}

function stripIpv6Brackets(hostname: string): string {
  if (hostname.startsWith("[") && hostname.endsWith("]")) {
    return hostname.slice(1, -1);
  }
  return hostname;
}

function shouldDefaultToHttp(hostPart: string): boolean {
  // Strip any trailing path/query/hash before checking host/port.
  const authority = hostPart.split(/[/?#]/, 1)[0] ?? "";
  if (!authority) {
    return false;
  }

  // Extract port if present (handling IPv6 brackets like [::1]:3773).
  let hostname = authority;
  let port = "";
  if (authority.startsWith("[")) {
    const closeIdx = authority.indexOf("]");
    if (closeIdx !== -1) {
      hostname = authority.slice(0, closeIdx + 1);
      const rest = authority.slice(closeIdx + 1);
      if (rest.startsWith(":")) {
        port = rest.slice(1);
      }
    }
  } else {
    const colonIdx = authority.lastIndexOf(":");
    if (colonIdx !== -1) {
      hostname = authority.slice(0, colonIdx);
      port = authority.slice(colonIdx + 1);
    }
  }

  if (port === "443") {
    return false;
  }
  if (port.length > 0) {
    return true;
  }

  const lower = stripIpv6Brackets(hostname).toLowerCase();
  if (
    lower === "localhost" ||
    lower.endsWith(".localhost") ||
    lower.endsWith(".local") ||
    lower.endsWith(".lan") ||
    lower.endsWith(".internal") ||
    lower.endsWith(".home.arpa") ||
    lower === "::1" ||
    parseIpv4Octets(lower) !== null
  ) {
    return true;
  }
  return false;
}

/**
 * Normalizes a T3 Server URL to an `http://` or `https://` origin (no path, query, hash, or credentials).
 * Accepts bare `host:port` (e.g. `192.168.1.10:3773`), `http://`, `https://`, `ws://`, and `wss://`.
 * Rejects empty strings, `javascript:`, `file:`, `data:`, and other unsupported schemes.
 */
export function normalizeServerUrl(input: string): string {
  if (typeof input !== "string") {
    throw new Error("Server URL must be a string.");
  }
  const trimmed = input.trim();
  if (!trimmed) {
    throw new Error("Server URL cannot be empty.");
  }
  if (/[\s\0]/.test(trimmed)) {
    throw new Error("Server URL contains invalid whitespace or control characters.");
  }

  let candidate: string;
  if (/^[a-zA-Z][a-zA-Z\d+.-]*:\/\//.test(trimmed)) {
    candidate = trimmed;
  } else {
    // Reject non-URL schemes such as `javascript:alert(1)`, `file:/etc/passwd`, `data:...`
    // while allowing `host:port` (where the token after `:` is digits).
    const schemeMatch = /^([a-zA-Z][a-zA-Z\d+.-]*):(.*)$/.exec(trimmed);
    if (schemeMatch) {
      const afterColon = schemeMatch[2] ?? "";
      const isHostPort = /^\d{1,5}(?:[/?#].*)?$/.test(afterColon);
      if (!isHostPort) {
        throw new Error(`Unsupported server URL scheme: ${schemeMatch[1]}:`);
      }
    }
    const defaultScheme = shouldDefaultToHttp(trimmed) ? "http://" : "https://";
    candidate = `${defaultScheme}${trimmed}`;
  }

  let parsed: URL;
  try {
    parsed = new URL(candidate);
  } catch {
    throw new Error(`Invalid server URL: ${input}`);
  }

  if (!ALLOWED_SERVER_PROTOCOLS.has(parsed.protocol)) {
    throw new Error(`Unsupported server URL protocol: ${parsed.protocol}`);
  }

  if (!parsed.hostname) {
    throw new Error(`Server URL is missing a hostname: ${input}`);
  }

  if (parsed.username || parsed.password) {
    throw new Error("Server URL must not contain embedded credentials.");
  }

  if (parsed.protocol === "ws:") {
    parsed.protocol = "http:";
  } else if (parsed.protocol === "wss:") {
    parsed.protocol = "https:";
  }

  return parsed.origin;
}

function readHashParams(url: URL): URLSearchParams {
  const hash = url.hash.startsWith("#") ? url.hash.slice(1) : url.hash;
  return new URLSearchParams(hash);
}

function readTokenFromUrl(url: URL): string {
  const hashToken = readHashParams(url).get("token")?.trim() ?? "";
  if (hashToken.length > 0) {
    return hashToken;
  }
  return url.searchParams.get("token")?.trim() ?? "";
}

function parsePairingLinkInternal(raw: string, depth: number): PairingLinkInfo | null {
  if (depth > 2 || typeof raw !== "string") {
    return null;
  }
  const trimmed = raw.trim();
  if (!trimmed) {
    return null;
  }

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return null;
  }

  // Case 1: `t3code://pair?...` (or `t3code-nightly://pair?...`)
  if (APP_PAIR_PROTOCOL_RE.test(parsed.protocol)) {
    const target = parsed.hostname.toLowerCase();
    const cleanPath = parsed.pathname.replace(/^\/+|\/+$/g, "").toLowerCase();
    const isPairTarget =
      (target === "pair" && cleanPath === "") ||
      (target === "" && cleanPath === "pair");
    if (!isPairTarget) {
      return null;
    }

    // Upstream T3 Code wrapped app link: `t3code://pair?pairingUrl=<encoded https://.../pair?...>`
    const wrappedPairingUrl = parsed.searchParams.get("pairingUrl")?.trim() ?? "";
    if (wrappedPairingUrl.length > 0) {
      return parsePairingLinkInternal(wrappedPairingUrl, depth + 1);
    }

    const rawHost = parsed.searchParams.get("host")?.trim() ?? "";
    const token = readTokenFromUrl(parsed);
    const label = parsed.searchParams.get("label")?.trim() ?? "";
    if (!rawHost || !token) {
      return null;
    }

    let normalizedHost: string;
    try {
      normalizedHost = normalizeServerUrl(rawHost);
    } catch {
      return null;
    }

    return {
      host: normalizedHost,
      token,
      ...(label ? { label } : {}),
    };
  }

  // Case 2: `https://.../pair?host=...&token=...` or `#token=...`
  if (parsed.protocol === "http:" || parsed.protocol === "https:") {
    const cleanPath = parsed.pathname.replace(/\/+$/, "");
    if (cleanPath !== "/pair") {
      return null;
    }

    const token = readTokenFromUrl(parsed);
    if (!token) {
      return null;
    }

    const explicitHost = parsed.searchParams.get("host")?.trim() ?? "";
    const label = parsed.searchParams.get("label")?.trim() ?? "";

    let rawHost = explicitHost;
    if (!rawHost) {
      // Direct server pairing link: `https://my-server:3773/pair#token=...`
      // Never treat the virtual local host itself as a backend server.
      if (parsed.hostname.toLowerCase() === VIRTUAL_HOST) {
        return null;
      }
      rawHost = parsed.origin;
    }

    let normalizedHost: string;
    try {
      normalizedHost = normalizeServerUrl(rawHost);
    } catch {
      return null;
    }

    return {
      host: normalizedHost,
      token,
      ...(label ? { label } : {}),
    };
  }

  return null;
}

/**
 * Parses T3 Code pairing deep links and web pairing URLs:
 * - `t3code://pair?host=...&token=...&label=...`
 * - `t3code://pair?pairingUrl=https%3A%2F%2F...`
 * - `https://.../pair?host=...&token=...` or `#token=...`
 * - `https://<server>/pair?token=...` or `#token=...`
 */
export function parsePairingLink(raw: string): PairingLinkInfo | null {
  return parsePairingLinkInternal(raw, 0);
}

/**
 * Builds the in-app virtual pairing URL `https://t3code.local/pair?host=...&token=...`.
 */
export function buildVirtualPairUrl(input: PairingLinkInfo): string {
  const normalizedHost = normalizeServerUrl(input.host);
  const token = input.token.trim();
  if (!token) {
    throw new Error("Pairing token cannot be empty.");
  }

  const url = new URL("/pair", VIRTUAL_ORIGIN);
  url.searchParams.set("host", normalizedHost);
  url.searchParams.set("token", token);

  const label = input.label?.trim();
  if (label) {
    url.searchParams.set("label", label);
  }
  return url.toString();
}

/**
 * Classifies a server URL or host into `"loopback" | "tailscale" | "lan" | "remote"`.
 */
export function classifyServerEndpoint(url: string): ServerEndpointKind {
  const normalized = normalizeServerUrl(url);
  const parsed = new URL(normalized);
  const hostname = stripIpv6Brackets(parsed.hostname).toLowerCase();

  // Loopback
  if (
    hostname === "localhost" ||
    hostname.endsWith(".localhost") ||
    hostname === "::1" ||
    hostname === "0:0:0:0:0:0:0:1"
  ) {
    return "loopback";
  }

  // IPv4-mapped IPv6 address (e.g. ::ffff:127.0.0.1 or ::ffff:7f00:1)
  const ipv4Mapped = /^::ffff:(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})$/.exec(hostname);
  const ipv4 = parseIpv4Octets(ipv4Mapped ? ipv4Mapped[1]! : hostname);
  if (ipv4) {
    const [a, b] = ipv4;
    // 127.0.0.0/8 loopback
    if (a === 127) {
      return "loopback";
    }
    // 100.64.0.0/10 Tailscale CGNAT
    if (a === 100 && b >= 64 && b <= 127) {
      return "tailscale";
    }
    // RFC1918 LAN: 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, plus 169.254.0.0/16 link-local
    if (
      a === 10 ||
      (a === 172 && b >= 16 && b <= 31) ||
      (a === 192 && b === 168) ||
      (a === 169 && b === 254)
    ) {
      return "lan";
    }
    return "remote";
  }

  // Tailscale MagicDNS or IPv6 ULA prefix (fd7a:115c:a1e0::/48)
  if (hostname.endsWith(".ts.net") || hostname.startsWith("fd7a:115c:a1e0:")) {
    return "tailscale";
  }

  // IPv6 ULA (fc00::/7) and link-local (fe80::/10)
  if (
    hostname.includes(":") &&
    (hostname.startsWith("fc") ||
      hostname.startsWith("fd") ||
      /^fe[89ab][0-9a-f]:/.test(hostname))
  ) {
    return "lan";
  }

  // Local mDNS / LAN hostnames
  if (
    hostname.endsWith(".local") ||
    hostname.endsWith(".lan") ||
    hostname.endsWith(".internal") ||
    hostname.endsWith(".home.arpa")
  ) {
    return "lan";
  }

  return "remote";
}

export function parseServerProfile(raw: string | unknown): ServerProfile | null {
  const source: unknown = typeof raw === "string" ? safeJsonParse<unknown>(raw) : raw;
  if (!isRecord(source)) {
    return null;
  }
  const id = typeof source.id === "string" ? source.id.trim() : "";
  const name = typeof source.name === "string" ? source.name.trim() : "";
  const rawUrl = typeof source.url === "string" ? source.url.trim() : "";
  if (!id || !name || !rawUrl) {
    return null;
  }

  let normalizedUrl: string;
  try {
    normalizedUrl = normalizeServerUrl(rawUrl);
  } catch {
    return null;
  }

  const profile: ServerProfile = {
    id,
    name,
    url: normalizedUrl,
    mode: normalizeBundleMode(source.mode),
    ...(typeof source.token === "string" && source.token.trim().length > 0
      ? { token: source.token.trim() }
      : {}),
    ...(typeof source.trustSelfSigned === "boolean"
      ? { trustSelfSigned: source.trustSelfSigned }
      : {}),
    ...(typeof source.isDefault === "boolean" ? { isDefault: source.isDefault } : {}),
    ...(typeof source.lastConnectedAt === "number" && Number.isFinite(source.lastConnectedAt)
      ? { lastConnectedAt: source.lastConnectedAt }
      : {}),
  };

  return profile;
}

export function parseServerProfiles(raw: string | null | undefined): ServerProfile[] {
  const parsed = safeJsonParse<unknown>(raw);
  if (!Array.isArray(parsed)) {
    return [];
  }
  const result: ServerProfile[] = [];
  for (const item of parsed) {
    const profile = parseServerProfile(item);
    if (profile) {
      result.push(profile);
    }
  }
  return result;
}

export function serializeServerProfile(profile: ServerProfile): string {
  return JSON.stringify(profile);
}

export function serializeServerProfiles(profiles: readonly ServerProfile[]): string {
  return JSON.stringify(profiles);
}
