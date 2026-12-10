import { describe, expect, it } from "vitest";
import {
  buildVirtualPairUrl,
  classifyServerEndpoint,
  normalizeServerUrl,
  parsePairingLink,
  parseServerProfiles,
  serializeServerProfiles,
  type ServerProfile,
} from "../serverProfiles.js";

describe("normalizeServerUrl", () => {
  it("normalizes bare host:port, http, https, ws, and wss URLs", () => {
    expect(normalizeServerUrl("192.168.1.10:3773")).toBe("http://192.168.1.10:3773");
    expect(normalizeServerUrl("127.0.0.1:3773")).toBe("http://127.0.0.1:3773");
    expect(normalizeServerUrl("localhost:3773")).toBe("http://localhost:3773");
    expect(normalizeServerUrl("[::1]:3773")).toBe("http://[::1]:3773");
    expect(normalizeServerUrl("t3.example.com")).toBe("https://t3.example.com");
    expect(normalizeServerUrl("t3.example.com:443")).toBe("https://t3.example.com");
    expect(normalizeServerUrl("http://192.168.1.10:3773/some/path?x=1#y")).toBe(
      "http://192.168.1.10:3773",
    );
    expect(normalizeServerUrl("https://t3.example.com:8443/chat")).toBe(
      "https://t3.example.com:8443",
    );
    expect(normalizeServerUrl("ws://100.64.0.1:3773/ws")).toBe("http://100.64.0.1:3773");
    expect(normalizeServerUrl("wss://my-mac.tail123.ts.net/ws")).toBe(
      "https://my-mac.tail123.ts.net",
    );
  });

  it("rejects dangerous schemes, credentials, and empty inputs", () => {
    const invalid = [
      "",
      "   ",
      "javascript:alert(1)",
      "file:///etc/passwd",
      "file:/etc/passwd",
      "data:text/html,<script>alert(1)</script>",
      "ftp://files.example.com",
      "http://user:pass@192.168.1.10:3773",
      "http://bad host:3773",
    ];
    for (const input of invalid) {
      expect(() => normalizeServerUrl(input), `Should reject: ${input}`).toThrow();
    }
  });
});

describe("parsePairingLink & buildVirtualPairUrl", () => {
  it("parses direct t3code://pair links with query or hash tokens", () => {
    expect(
      parsePairingLink("t3code://pair?host=192.168.1.10:3773&token=secret-1&label=MacBook"),
    ).toEqual({
      host: "http://192.168.1.10:3773",
      token: "secret-1",
      label: "MacBook",
    });

    expect(
      parsePairingLink("t3code-nightly://pair?host=https://my.ts.net#token=hash-tok"),
    ).toEqual({
      host: "https://my.ts.net",
      token: "hash-tok",
    });
  });

  it("parses upstream wrapped t3code://pair?pairingUrl=... app links", () => {
    const inner =
      "https://app.t3.codes/pair?host=https%3A%2F%2Fdev.tail123.ts.net&label=Work#token=abc999";
    const wrapped = `t3code://pair?pairingUrl=${encodeURIComponent(inner)}`;
    expect(parsePairingLink(wrapped)).toEqual({
      host: "https://dev.tail123.ts.net",
      token: "abc999",
      label: "Work",
    });
  });

  it("parses https hosted and direct server /pair links", () => {
    expect(
      parsePairingLink("https://app.t3.codes/pair?host=http://100.80.1.5:3773&token=tok123"),
    ).toEqual({
      host: "http://100.80.1.5:3773",
      token: "tok123",
    });

    expect(
      parsePairingLink("https://app.t3.codes/pair?host=https://box.ts.net&label=Box#token=tok456"),
    ).toEqual({
      host: "https://box.ts.net",
      token: "tok456",
      label: "Box",
    });

    // Direct server pairing URL (host defaults to URL origin)
    expect(parsePairingLink("http://192.168.1.20:3773/pair#token=direct-tok")).toEqual({
      host: "http://192.168.1.20:3773",
      token: "direct-tok",
    });
  });

  it("returns null for malformed, non-pair, or unsafe links", () => {
    expect(parsePairingLink("")).toBeNull();
    expect(parsePairingLink("t3code://pair?host=192.168.1.10:3773")).toBeNull();
    expect(parsePairingLink("t3code://pair?token=only-token")).toBeNull();
    expect(parsePairingLink("t3code://pair?host=javascript:alert(1)&token=abc")).toBeNull();
    expect(parsePairingLink("t3code://settings?host=127.0.0.1:3773&token=abc")).toBeNull();
    expect(parsePairingLink("https://t3code.local/pair?token=missing-host")).toBeNull();
    expect(parsePairingLink("https://example.com/not-pair?host=127.0.0.1:3773&token=abc")).toBeNull();
  });

  it("builds virtual pair URL cleanly", () => {
    const url = buildVirtualPairUrl({
      host: "192.168.1.10:3773",
      token: "tok-xyz",
      label: "Office PC",
    });
    const parsed = new URL(url);
    expect(parsed.origin).toBe("https://t3code.local");
    expect(parsed.pathname).toBe("/pair");
    expect(parsed.searchParams.get("host")).toBe("http://192.168.1.10:3773");
    expect(parsed.searchParams.get("token")).toBe("tok-xyz");
    expect(parsed.searchParams.get("label")).toBe("Office PC");
  });
});

describe("classifyServerEndpoint", () => {
  it("classifies loopback addresses", () => {
    expect(classifyServerEndpoint("http://127.0.0.1:3773")).toBe("loopback");
    expect(classifyServerEndpoint("http://127.0.1.5:3773")).toBe("loopback");
    expect(classifyServerEndpoint("localhost:3773")).toBe("loopback");
    expect(classifyServerEndpoint("http://app.localhost:3773")).toBe("loopback");
    expect(classifyServerEndpoint("http://[::1]:3773")).toBe("loopback");
  });

  it("classifies Tailscale CGNAT, IPv6 ULA, and MagicDNS endpoints", () => {
    expect(classifyServerEndpoint("http://100.64.0.1:3773")).toBe("tailscale");
    expect(classifyServerEndpoint("http://100.100.100.100:3773")).toBe("tailscale");
    expect(classifyServerEndpoint("http://100.127.255.254:3773")).toBe("tailscale");
    expect(classifyServerEndpoint("https://macbook.tail9a1b.ts.net")).toBe("tailscale");
    expect(classifyServerEndpoint("http://[fd7a:115c:a1e0::1]:3773")).toBe("tailscale");
  });

  it("classifies RFC1918 LAN and local mDNS endpoints", () => {
    expect(classifyServerEndpoint("http://10.0.0.2:3773")).toBe("lan");
    expect(classifyServerEndpoint("http://172.16.0.1:3773")).toBe("lan");
    expect(classifyServerEndpoint("http://172.31.255.254:3773")).toBe("lan");
    expect(classifyServerEndpoint("http://192.168.1.10:3773")).toBe("lan");
    expect(classifyServerEndpoint("http://169.254.10.20:3773")).toBe("lan");
    expect(classifyServerEndpoint("http://workstation.local:3773")).toBe("lan");
    expect(classifyServerEndpoint("http://[fd12:3456:789a::1]:3773")).toBe("lan");
    expect(classifyServerEndpoint("http://[fe80::1]:3773")).toBe("lan");
  });

  it("classifies public remote endpoints including CGNAT/RFC1918 boundary neighbors", () => {
    expect(classifyServerEndpoint("https://t3.example.com")).toBe("remote");
    expect(classifyServerEndpoint("http://100.63.255.255:3773")).toBe("remote");
    expect(classifyServerEndpoint("http://100.128.0.1:3773")).toBe("remote");
    expect(classifyServerEndpoint("http://172.15.255.255:3773")).toBe("remote");
    expect(classifyServerEndpoint("http://172.32.0.1:3773")).toBe("remote");
    expect(classifyServerEndpoint("http://8.8.8.8:3773")).toBe("remote");
  });
});

describe("server profile serialization", () => {
  it("serializes and parses valid server profiles while filtering invalid entries", () => {
    const profiles: ServerProfile[] = [
      {
        id: "local-1",
        name: "DevBox Local",
        url: "http://127.0.0.1:3773",
        mode: "bundled",
        isDefault: true,
        lastConnectedAt: 1730000000000,
      },
      {
        id: "ts-1",
        name: "MacBook Pro",
        url: "https://mac.tail123.ts.net",
        mode: "direct",
        token: "secret",
        trustSelfSigned: false,
      },
    ];
    const json = serializeServerProfiles(profiles);
    expect(parseServerProfiles(json)).toEqual(profiles);

    const mixed = JSON.stringify([
      profiles[0],
      { id: "", name: "Bad", url: "http://127.0.0.1:3773" },
      { id: "bad-url", name: "Evil", url: "javascript:alert(1)" },
    ]);
    expect(parseServerProfiles(mixed)).toEqual([profiles[0]]);
  });
});
