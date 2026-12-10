import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  ParsedPairingLink,
  ServerMode,
  ServerProfile,
  ServerProfileData
} from '../model/Types';

const LOG_DOMAIN: number = 0x3301;
const LOG_TAG: string = 'T3ProfileStore';

const PREF_NAME: string = 't3code_profiles';
const KEY_PROFILES_JSON: string = 'profiles_json';
const KEY_ACTIVE_PROFILE_ID: string = 'active_profile_id';
const KEY_TRUSTED_HOSTS_JSON: string = 'trusted_tls_hosts_json';
const KEY_INITIALIZED: string = 'initialized_v1';

export const VIRTUAL_APP_ORIGIN: string = 'https://t3code.local';

export class ServerProfileStore {
  private static instance: ServerProfileStore | null = null;
  private pref: preferences.Preferences | null = null;
  private profiles: Array<ServerProfile> = [];
  private activeProfileId: string = 'local-devbox';
  private trustedHosts: Array<string> = [];

  private constructor() {}

  static getInstance(): ServerProfileStore {
    if (ServerProfileStore.instance === null) {
      ServerProfileStore.instance = new ServerProfileStore();
    }
    return ServerProfileStore.instance;
  }

  init(context: common.Context): void {
    if (this.pref !== null) {
      return;
    }
    try {
      const options: preferences.Options = { name: PREF_NAME };
      this.pref = preferences.getPreferencesSync(context, options);
      const initialized: boolean = this.pref.getSync(KEY_INITIALIZED, false) as boolean;
      if (!initialized) {
        this.profiles = this.createDefaultProfiles();
        this.activeProfileId = this.profiles[0].id;
        this.trustedHosts = [];
        this.persistAll();
        this.pref.putSync(KEY_INITIALIZED, true);
        this.flushSafely();
      } else {
        this.loadFromPreferences();
      }
    } catch (err) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'init failed: %{public}s', String(err));
      this.profiles = this.createDefaultProfiles();
      this.activeProfileId = this.profiles[0].id;
    }
  }

  private createDefaultProfiles(): Array<ServerProfile> {
    return [
      new ServerProfile(
        'local-devbox',
        'Local PC / DevBox (127.0.0.1:3773)',
        'http://127.0.0.1:3773',
        'bundled',
        '',
        false,
        0
      ),
      new ServerProfile(
        'lan-default',
        'Workstation (LAN / Tailscale)',
        'http://192.168.1.100:3773',
        'bundled',
        '',
        false,
        0
      )
    ];
  }

  private loadFromPreferences(): void {
    if (this.pref === null) {
      return;
    }
    const loaded: Array<ServerProfile> = [];
    try {
      const profilesRaw: string = this.pref.getSync(KEY_PROFILES_JSON, '[]') as string;
      const parsed: Array<ServerProfileData> = JSON.parse(profilesRaw) as Array<ServerProfileData>;
      if (Array.isArray(parsed)) {
        for (let i: number = 0; i < parsed.length; i++) {
          const item: ServerProfileData = parsed[i];
          if (item && typeof item.id === 'string' && typeof item.url === 'string') {
            loaded.push(ServerProfile.fromData(item));
          }
        }
      }
    } catch (err) {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'Failed to load profiles JSON: %{public}s', String(err));
    }
    this.profiles = loaded.length > 0 ? loaded : this.createDefaultProfiles();

    try {
      const activeId: string = this.pref.getSync(KEY_ACTIVE_PROFILE_ID, this.profiles[0].id) as string;
      this.activeProfileId = activeId.length > 0 ? activeId : this.profiles[0].id;
    } catch (_err) {
      this.activeProfileId = this.profiles[0].id;
    }

    try {
      const hostsRaw: string = this.pref.getSync(KEY_TRUSTED_HOSTS_JSON, '[]') as string;
      const parsedHosts: Array<string> = JSON.parse(hostsRaw) as Array<string>;
      this.trustedHosts = Array.isArray(parsedHosts) ? parsedHosts : [];
    } catch (_err) {
      this.trustedHosts = [];
    }
  }

  private persistAll(): void {
    if (this.pref === null) {
      return;
    }
    try {
      this.pref.putSync(KEY_PROFILES_JSON, JSON.stringify(this.profiles));
      this.pref.putSync(KEY_ACTIVE_PROFILE_ID, this.activeProfileId);
      this.pref.putSync(KEY_TRUSTED_HOSTS_JSON, JSON.stringify(this.trustedHosts));
      this.flushSafely();
    } catch (err) {
      hilog.error(LOG_DOMAIN, LOG_TAG, 'persistAll failed: %{public}s', String(err));
    }
  }

  private flushSafely(): void {
    if (this.pref === null) {
      return;
    }
    this.pref.flush().catch((err: Error) => {
      hilog.warn(LOG_DOMAIN, LOG_TAG, 'preferences flush failed: %{public}s', err.message);
    });
  }

  listProfiles(): Array<ServerProfile> {
    const copy: Array<ServerProfile> = [];
    for (let i: number = 0; i < this.profiles.length; i++) {
      copy.push(this.profiles[i].clone());
    }
    return copy;
  }

  getProfileById(id: string): ServerProfile | null {
    for (let i: number = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].id === id) {
        return this.profiles[i].clone();
      }
    }
    return null;
  }

  getActiveProfileId(): string {
    return this.activeProfileId;
  }

  getActiveProfile(): ServerProfile | null {
    const found: ServerProfile | null = this.getProfileById(this.activeProfileId);
    if (found !== null) {
      return found;
    }
    return this.profiles.length > 0 ? this.profiles[0].clone() : null;
  }

  setActiveProfileId(id: string): boolean {
    const found: ServerProfile | null = this.getProfileById(id);
    if (found === null) {
      return false;
    }
    this.activeProfileId = id;
    for (let i: number = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].id === id) {
        this.profiles[i].lastConnectedAt = Date.now();
        break;
      }
    }
    this.persistAll();
    return true;
  }

  saveProfile(profile: ServerProfile): ServerProfile {
    const normalizedUrl: string = ServerProfileStore.normalizeServerUrl(profile.url);
    if (normalizedUrl.length === 0) {
      throw new Error('Invalid server URL');
    }
    const id: string = profile.id.trim().length > 0 ? profile.id.trim() : `srv-${Date.now()}`;
    const name: string = profile.name.trim().length > 0 ? profile.name.trim() : normalizedUrl;
    const mode: ServerMode = profile.mode === 'direct' ? 'direct' : 'bundled';

    const clean: ServerProfile = new ServerProfile(
      id,
      name,
      normalizedUrl,
      mode,
      profile.token.trim(),
      profile.trustSelfSigned,
      profile.lastConnectedAt
    );

    let replaced: boolean = false;
    for (let i: number = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].id === clean.id) {
        this.profiles[i] = clean;
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      this.profiles.push(clean);
    }

    const host: string = ServerProfileStore.extractHost(normalizedUrl);
    if (host.length > 0) {
      this.setHostTrusted(host, clean.trustSelfSigned);
    } else {
      this.persistAll();
    }
    return clean.clone();
  }

  deleteProfile(id: string): boolean {
    const next: Array<ServerProfile> = [];
    let removed: boolean = false;
    for (let i: number = 0; i < this.profiles.length; i++) {
      if (this.profiles[i].id === id) {
        removed = true;
      } else {
        next.push(this.profiles[i]);
      }
    }
    if (!removed) {
      return false;
    }
    this.profiles = next.length > 0 ? next : this.createDefaultProfiles();
    if (this.activeProfileId === id) {
      this.activeProfileId = this.profiles[0].id;
    }
    this.persistAll();
    return true;
  }

  getTrustedTlsHosts(): Array<string> {
    const copy: Array<string> = [];
    for (let i: number = 0; i < this.trustedHosts.length; i++) {
      copy.push(this.trustedHosts[i]);
    }
    return copy;
  }

  setHostTrusted(host: string, trusted: boolean): void {
    const rawHost: string = host.indexOf('://') >= 0 ? ServerProfileStore.extractHost(host) : host;
    const normalized: string = rawHost.trim().toLowerCase();
    if (normalized.length === 0) {
      return;
    }
    const next: Array<string> = [];
    for (let i: number = 0; i < this.trustedHosts.length; i++) {
      if (this.trustedHosts[i] !== normalized) {
        next.push(this.trustedHosts[i]);
      }
    }
    if (trusted) {
      next.push(normalized);
    } else {
      for (let i: number = 0; i < this.profiles.length; i++) {
        const profileHost: string = ServerProfileStore.extractHost(this.profiles[i].url).toLowerCase();
        if (profileHost === normalized && this.profiles[i].trustSelfSigned) {
          this.profiles[i].trustSelfSigned = false;
        }
      }
    }
    this.trustedHosts = next;
    this.persistAll();
  }

  isHostTrusted(host: string): boolean {
    const normalized: string = host.trim().toLowerCase();
    if (normalized.length === 0) {
      return false;
    }
    for (let i: number = 0; i < this.trustedHosts.length; i++) {
      if (this.trustedHosts[i] === normalized) {
        return true;
      }
    }
    for (let i: number = 0; i < this.profiles.length; i++) {
      const profileHost: string = ServerProfileStore.extractHost(this.profiles[i].url).toLowerCase();
      if (this.profiles[i].trustSelfSigned && profileHost === normalized) {
        return true;
      }
    }
    return false;
  }

  hasProfileOrigin(origin: string): boolean {
    if (origin.length === 0) {
      return false;
    }
    for (let i: number = 0; i < this.profiles.length; i++) {
      const profileOrigin: string = ServerProfileStore.extractOrigin(this.profiles[i].url);
      if (profileOrigin.length > 0 && profileOrigin === origin) {
        return true;
      }
    }
    return false;
  }

  static isAllowedOrigin(url: string): boolean {
    const origin: string = ServerProfileStore.extractOrigin(url);
    if (origin.length === 0) {
      return false;
    }
    if (origin === VIRTUAL_APP_ORIGIN) {
      return true;
    }
    return ServerProfileStore.getInstance().hasProfileOrigin(origin);
  }

  private static isValidPort(port: string): boolean {
    if (port.length === 0 || port.length > 5) {
      return false;
    }
    for (let i: number = 0; i < port.length; i++) {
      const ch: string = port.charAt(i);
      if (ch < '0' || ch > '9') {
        return false;
      }
    }
    const parsedPort: number = Number(port);
    return parsedPort >= 1 && parsedPort <= 65535;
  }

  private static hasInvalidControlOrSpace(value: string): boolean {
    for (let i: number = 0; i < value.length; i++) {
      const code: number = value.charCodeAt(i);
      if (code <= 32 || code === 127) {
        return true;
      }
    }
    return false;
  }

  private static parseAuthorityOrigin(scheme: string, rest: string): string {
    let endIdx: number = rest.length;
    for (let i: number = 0; i < rest.length; i++) {
      const ch: string = rest.charAt(i);
      if (ch === '/' || ch === '?' || ch === '#' || ch === '\\') {
        endIdx = i;
        break;
      }
    }
    const authority: string = rest.substring(0, endIdx);
    if (
      authority.length === 0 ||
      authority.indexOf('@') >= 0 ||
      ServerProfileStore.hasInvalidControlOrSpace(authority)
    ) {
      return '';
    }

    let host: string = '';
    let port: string = '';
    if (authority.startsWith('[')) {
      const closeBracket: number = authority.indexOf(']');
      if (closeBracket <= 1) {
        return '';
      }
      host = authority.substring(0, closeBracket + 1).toLowerCase();
      const afterBracket: string = authority.substring(closeBracket + 1);
      if (afterBracket.length > 0) {
        if (!afterBracket.startsWith(':')) {
          return '';
        }
        port = afterBracket.substring(1);
        if (port.length > 0 && !ServerProfileStore.isValidPort(port)) {
          return '';
        }
      }
    } else {
      const colonIdx: number = authority.indexOf(':');
      if (colonIdx >= 0) {
        if (authority.indexOf(':', colonIdx + 1) >= 0) {
          return '';
        }
        host = authority.substring(0, colonIdx).toLowerCase();
        port = authority.substring(colonIdx + 1);
        if (port.length > 0 && !ServerProfileStore.isValidPort(port)) {
          return '';
        }
      } else {
        host = authority.toLowerCase();
      }
    }

    if (host.length === 0) {
      return '';
    }
    if ((scheme === 'http' && port === '80') || (scheme === 'https' && port === '443')) {
      port = '';
    }
    return port.length > 0 ? `${scheme}://${host}:${port}` : `${scheme}://${host}`;
  }

  static extractOrigin(url: string): string {
    const trimmed: string = url.trim();
    if (trimmed.length === 0) {
      return '';
    }
    const schemeSep: number = trimmed.indexOf('://');
    if (schemeSep <= 0) {
      return '';
    }
    const scheme: string = trimmed.substring(0, schemeSep).toLowerCase();
    if (scheme !== 'http' && scheme !== 'https') {
      return '';
    }
    return ServerProfileStore.parseAuthorityOrigin(scheme, trimmed.substring(schemeSep + 3));
  }

  static normalizeServerUrl(raw: string): string {
    const trimmed: string = raw.trim();
    if (trimmed.length === 0) {
      return '';
    }
    const lower: string = trimmed.toLowerCase();
    if (
      lower.startsWith('javascript:') ||
      lower.startsWith('file:') ||
      lower.startsWith('data:') ||
      lower.startsWith('blob:')
    ) {
      return '';
    }

    const schemeSep: number = trimmed.indexOf('://');
    let normalizedScheme: string = 'http';
    let rest: string = trimmed;
    if (schemeSep >= 0) {
      const rawScheme: string = trimmed.substring(0, schemeSep).toLowerCase();
      if (rawScheme === 'http' || rawScheme === 'ws') {
        normalizedScheme = 'http';
      } else if (rawScheme === 'https' || rawScheme === 'wss') {
        normalizedScheme = 'https';
      } else {
        return '';
      }
      rest = trimmed.substring(schemeSep + 3);
    }
    return ServerProfileStore.parseAuthorityOrigin(normalizedScheme, rest);
  }

  static extractHost(url: string): string {
    const schemeIdx: number = url.indexOf('://');
    if (schemeIdx < 0) {
      return '';
    }
    const afterScheme: string = url.substring(schemeIdx + 3);
    let endIdx: number = afterScheme.length;
    for (let i: number = 0; i < afterScheme.length; i++) {
      const ch: string = afterScheme.charAt(i);
      if (ch === '/' || ch === '?' || ch === '#' || ch === '\\') {
        endIdx = i;
        break;
      }
    }
    const authority: string = afterScheme.substring(0, endIdx);
    const atIdx: number = authority.lastIndexOf('@');
    const hostPort: string = atIdx >= 0 ? authority.substring(atIdx + 1) : authority;
    if (hostPort.startsWith('[')) {
      const closeBracket: number = hostPort.indexOf(']');
      return closeBracket > 0 ? hostPort.substring(0, closeBracket + 1) : hostPort;
    }
    const colonIdx: number = hostPort.indexOf(':');
    return colonIdx >= 0 ? hostPort.substring(0, colonIdx) : hostPort;
  }

  static parseQueryParams(queryString: string): Map<string, string> {
    const params: Map<string, string> = new Map<string, string>();
    let clean: string = queryString;
    if (clean.startsWith('?') || clean.startsWith('#')) {
      clean = clean.substring(1);
    }
    if (clean.length === 0) {
      return params;
    }
    const pairs: Array<string> = clean.split('&');
    for (let i: number = 0; i < pairs.length; i++) {
      const pair: string = pairs[i];
      if (pair.length === 0) {
        continue;
      }
      const eqIdx: number = pair.indexOf('=');
      if (eqIdx < 0) {
        params.set(ServerProfileStore.safeDecode(pair), '');
      } else {
        const key: string = ServerProfileStore.safeDecode(pair.substring(0, eqIdx));
        const value: string = ServerProfileStore.safeDecode(pair.substring(eqIdx + 1));
        params.set(key, value);
      }
    }
    return params;
  }

  private static safeDecode(value: string): string {
    try {
      return decodeURIComponent(value.replace(/\+/g, ' '));
    } catch (_err) {
      return value;
    }
  }

  static parsePairingInput(rawInput: string): ParsedPairingLink {
    return ServerProfileStore.parsePairingInputInternal(rawInput, 0);
  }

  private static parsePairingInputInternal(rawInput: string, depth: number): ParsedPairingLink {
    const trimmed: string = rawInput.trim();
    const invalid: ParsedPairingLink = {
      valid: false,
      serverUrl: '',
      token: '',
      label: '',
      rawInput: trimmed
    };
    if (trimmed.length === 0 || depth > 2) {
      return invalid;
    }

    const hashIdx: number = trimmed.indexOf('#');
    const withoutHash: string = hashIdx >= 0 ? trimmed.substring(0, hashIdx) : trimmed;
    const hashStr: string = hashIdx >= 0 ? trimmed.substring(hashIdx + 1) : '';
    const qIdx: number = withoutHash.indexOf('?');
    const beforeQuery: string = qIdx >= 0 ? withoutHash.substring(0, qIdx) : withoutHash;
    const queryStr: string = qIdx >= 0 ? withoutHash.substring(qIdx + 1) : '';

    const queryParams: Map<string, string> = ServerProfileStore.parseQueryParams(queryStr);
    const hashParams: Map<string, string> = ServerProfileStore.parseQueryParams(hashStr);

    const hashToken: string = (hashParams.get('token') ?? '').trim();
    const queryToken: string = (queryParams.get('token') ?? '').trim();
    const tokenParam: string = hashToken.length > 0 ? hashToken : queryToken;
    const labelParam: string = (
      queryParams.get('label') ??
      queryParams.get('name') ??
      hashParams.get('label') ??
      hashParams.get('name') ??
      ''
    ).trim();
    const wrappedPairingUrl: string = (
      queryParams.get('pairingUrl') ??
      hashParams.get('pairingUrl') ??
      ''
    ).trim();

    const lower: string = trimmed.toLowerCase();
    if (lower.startsWith('t3code://') || lower.startsWith('t3code-nightly://')) {
      if (wrappedPairingUrl.length > 0) {
        const unwrapped: ParsedPairingLink =
          ServerProfileStore.parsePairingInputInternal(wrappedPairingUrl, depth + 1);
        if (!unwrapped.valid) {
          return invalid;
        }
        return {
          valid: true,
          serverUrl: unwrapped.serverUrl,
          token: unwrapped.token.length > 0 ? unwrapped.token : tokenParam,
          label: unwrapped.label.length > 0 ? unwrapped.label : labelParam,
          rawInput: trimmed
        };
      }
      const hostParam: string = (
        queryParams.get('host') ??
        queryParams.get('url') ??
        queryParams.get('server') ??
        hashParams.get('host') ??
        hashParams.get('url') ??
        hashParams.get('server') ??
        ''
      ).trim();
      if (hostParam.length === 0) {
        return invalid;
      }
      const normalized: string = ServerProfileStore.normalizeServerUrl(hostParam);
      if (normalized.length === 0) {
        return invalid;
      }
      return {
        valid: true,
        serverUrl: normalized,
        token: tokenParam,
        label: labelParam.length > 0 ? labelParam : ServerProfileStore.extractHost(normalized),
        rawInput: trimmed
      };
    }

    if (
      lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('ws://') ||
      lower.startsWith('wss://')
    ) {
      if (wrappedPairingUrl.length > 0) {
        const unwrapped: ParsedPairingLink =
          ServerProfileStore.parsePairingInputInternal(wrappedPairingUrl, depth + 1);
        if (unwrapped.valid) {
          return {
            valid: true,
            serverUrl: unwrapped.serverUrl,
            token: unwrapped.token.length > 0 ? unwrapped.token : tokenParam,
            label: unwrapped.label.length > 0 ? unwrapped.label : labelParam,
            rawInput: trimmed
          };
        }
      }
      const hostParam: string = (
        queryParams.get('host') ??
        queryParams.get('server') ??
        hashParams.get('host') ??
        hashParams.get('server') ??
        ''
      ).trim();
      if (hostParam.length > 0) {
        const normalizedHost: string = ServerProfileStore.normalizeServerUrl(hostParam);
        if (normalizedHost.length === 0) {
          return invalid;
        }
        return {
          valid: true,
          serverUrl: normalizedHost,
          token: tokenParam,
          label: labelParam.length > 0 ? labelParam : ServerProfileStore.extractHost(normalizedHost),
          rawInput: trimmed
        };
      }
      // Standard direct server URL or https://host:3773/pair?token=... / #token=...
      const normalizedUrl: string = ServerProfileStore.normalizeServerUrl(beforeQuery);
      if (normalizedUrl.length === 0) {
        return invalid;
      }
      return {
        valid: true,
        serverUrl: normalizedUrl,
        token: tokenParam,
        label: labelParam.length > 0 ? labelParam : ServerProfileStore.extractHost(normalizedUrl),
        rawInput: trimmed
      };
    }

    // Bare host:port string such as 192.168.1.50:3773 or devbox.ts.net:3773
    if (trimmed.indexOf(' ') < 0 && (trimmed.indexOf('.') >= 0 || trimmed.indexOf(':') >= 0)) {
      const normalizedBare: string = ServerProfileStore.normalizeServerUrl(beforeQuery);
      if (normalizedBare.length === 0) {
        return invalid;
      }
      return {
        valid: true,
        serverUrl: normalizedBare,
        token: tokenParam,
        label: labelParam.length > 0 ? labelParam : ServerProfileStore.extractHost(normalizedBare),
        rawInput: trimmed
      };
    }

    return invalid;
  }

  static buildTargetWebUrl(profile: ServerProfile): string {
    const normalized: string = ServerProfileStore.normalizeServerUrl(profile.url);
    if (normalized.length === 0) {
      return VIRTUAL_APP_ORIGIN;
    }
    if (profile.mode === 'direct') {
      if (profile.token.length > 0) {
        return `${normalized}/pair?token=${encodeURIComponent(profile.token)}`;
      }
      return normalized;
    }
    // Bundled mode: serve offline apps/web via https://t3code.local and pair with backend URL
    const encodedHost: string = encodeURIComponent(normalized);
    if (profile.token.length > 0) {
      return `${VIRTUAL_APP_ORIGIN}/pair?host=${encodedHost}&token=${encodeURIComponent(profile.token)}`;
    }
    return `${VIRTUAL_APP_ORIGIN}/pair?host=${encodedHost}`;
  }
}
