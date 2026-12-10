import { describe, expect, it } from "vitest";
import { MIME_MAP, isVirtualAppUrl, resolveRawFilePath } from "../urlRouting.js";

describe("isVirtualAppUrl", () => {
  it("matches exact https://t3code.local URLs", () => {
    expect(isVirtualAppUrl("https://t3code.local")).toBe(true);
    expect(isVirtualAppUrl("https://t3code.local/")).toBe(true);
    expect(isVirtualAppUrl("https://T3CODE.LOCAL/assets/index.js")).toBe(true);
    expect(isVirtualAppUrl("https://t3code.local:443/pair?host=a")).toBe(true);
  });

  it("rejects non-https, other hosts, non-default ports, and invalid URLs", () => {
    expect(isVirtualAppUrl("http://t3code.local/")).toBe(false);
    expect(isVirtualAppUrl("https://t3code.local:8443/")).toBe(false);
    expect(isVirtualAppUrl("https://t3code.local.evil.com/")).toBe(false);
    expect(isVirtualAppUrl("https://sub.t3code.local/")).toBe(false);
    expect(isVirtualAppUrl("https://192.168.1.10:3773/")).toBe(false);
    expect(isVirtualAppUrl("javascript:alert(1)")).toBe(false);
    expect(isVirtualAppUrl("")).toBe(false);
  });
});

describe("resolveRawFilePath", () => {
  it("resolves root and SPA routes to web/index.html", () => {
    const expectedSpa = {
      rawPath: "web/index.html",
      isAsset: false,
      mimeType: "text/html",
      encoding: "utf-8",
    };

    expect(resolveRawFilePath("https://t3code.local")).toEqual(expectedSpa);
    expect(resolveRawFilePath("https://t3code.local/")).toEqual(expectedSpa);
    expect(resolveRawFilePath("https://t3code.local/?foo=bar#baz")).toEqual(expectedSpa);
    expect(resolveRawFilePath("https://t3code.local/pair?host=http%3A%2F%2F127.0.0.1%3A3773&token=abc")).toEqual(
      expectedSpa,
    );
    expect(resolveRawFilePath("https://t3code.local/threads/env_1/thread_2")).toEqual(expectedSpa);
    // Dots inside route params with unknown extensions fall back to SPA entry
    expect(resolveRawFilePath("https://t3code.local/projects/my.workspace")).toEqual(expectedSpa);
  });

  it("resolves all supported static extensions with strict MIME types and encodings", () => {
    for (const [ext, entry] of Object.entries(MIME_MAP)) {
      const resolved = resolveRawFilePath(`https://t3code.local/assets/file-123${ext}?v=1`);
      expect(resolved).toEqual({
        rawPath: `web/assets/file-123${ext}`,
        isAsset: true,
        mimeType: entry.mimeType,
        encoding: entry.encoding,
      });
    }

    expect(resolveRawFilePath("https://t3code.local/harmony-bridge.js")).toEqual({
      rawPath: "web/harmony-bridge.js",
      isAsset: true,
      mimeType: "application/javascript",
      encoding: "utf-8",
    });

    expect(resolveRawFilePath("https://t3code.local/assets/ghostty.wasm")).toEqual({
      rawPath: "web/assets/ghostty.wasm",
      isAsset: true,
      mimeType: "application/wasm",
      encoding: null,
    });

    expect(resolveRawFilePath("https://t3code.local/assets/worker.MJS")).toEqual({
      rawPath: "web/assets/worker.MJS",
      isAsset: true,
      mimeType: "application/javascript",
      encoding: "utf-8",
    });
  });

  it("blocks path traversal, encoded traversal, backslashes, and null bytes", () => {
    const attacks = [
      "https://t3code.local/../secret.txt",
      "https://t3code.local/assets/../../etc/passwd",
      "https://t3code.local/%2e%2e/secret.json",
      "https://t3code.local/%2E%2E/%2e%2e/etc/passwd",
      "https://t3code.local/assets/%252e%252e/secret.js",
      "https://t3code.local/assets/..\\..\\secret.js",
      "https://t3code.local/assets/%5c..%5csecret.js",
      "https://t3code.local/assets/index.js%00.png",
      "https://t3code.local/./assets/index.js",
      "https://t3code.local/assets/%E0%A4%A/bad.js",
    ];

    for (const attack of attacks) {
      expect(resolveRawFilePath(attack), `Expected null for ${attack}`).toBeNull();
    }
  });

  it("returns null for non-virtual URLs", () => {
    expect(resolveRawFilePath("https://example.com/assets/index.js")).toBeNull();
    expect(resolveRawFilePath("http://192.168.1.10:3773/index.html")).toBeNull();
  });
});
