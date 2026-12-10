# T3 Code HarmonyOS PC (2-in-1) Local Server Suite

This directory provides companion tooling and architecture documentation for running the **T3 Code Server** (`t3`, upstream `apps/server`) alongside the universal **T3 Code HarmonyOS `.hap`** (`deviceTypes: ["phone", "tablet", "2in1"]`) on **HarmonyOS PC (2-in-1)**, **OpenHarmony PC**, or a remote Linux / macOS / WSL2 workstation.

---

## 1. Why HarmonyOS PC Needs a Companion Server Architecture

Unlike traditional Linux/macOS/Windows desktops where an Electron shell spawns an arbitrary Node.js server and child CLI coding agents (`claude`, `codex`, `opencode`, `git`, `rg`, user toolchains), **commercial HarmonyOS 5 / 6 PC** enforces three OS-level security boundaries:

1. **Mandatory Full-Chain ELF Code Signing (`binary-sign-tool`)**
   - Every executable binary and shared library (`.so`, `.node` N-API addon) executed inside a HarmonyOS PC app sandbox must be signed with a valid HarmonyOS code signature (`hap-sign-tool` / `binary-sign-tool`).
   - Downloading arbitrary npm packages with native addons, Cargo binaries, or third-party AI CLI binaries (`claude`, `codex`, `pi`, `gh`) at runtime fails kernel signature verification unless executed inside a developer container/VM.
2. **Strict `W^X` (Write XOR Execute) Memory Policy**
   - Standard V8 JIT compilers allocate `RWX` pages. On commercial HarmonyOS PC, dynamic JIT page creation is restricted unless the binary holds privileged `wxjit` entitlements (`ohos.permission.kernel.ALLOW_WRITABLE_CODE_MEMORY`), forcing standard Node.js builds into `--jitless` mode (significant CPU/startup penalty on heavy Effect/TypeScript/bundler workloads).
3. **Why `openharmony-sig/electron` Cannot Trivially Wrap Upstream `apps/desktop`**
   - Upstream `pingdotgg/t3code/apps/desktop` targets **Electron 44.10.1** (Chromium 140+ / Node 22+ ABI) and directly depends on Linux/macOS/Windows native integrations:
     - `@clerk/electron` (desktop OAuth custom protocol & native token storage)
     - `@napi-rs/keyring` (macOS Keychain / Windows Credential Manager / `libsecret`)
     - `dbus-next` (Linux Freedesktop D-Bus notifications & theme hooks)
     - `ffi-rs` / `koffi` + `node-pty` + SQLite native modules (glibc ABI vs OpenHarmony musl ABI)
   - Community **`openharmony-sig/electron`** currently lags at **Electron 34** and targets OpenHarmony musl ABI without upstream's Electron 44 APIs or glibc `.node` prebuilts. Maintaining a custom fork of both Electron and `apps/desktop` would create severe upstream drift while still failing to execute unsigned user CLIs in the commercial PC sandbox.

**Our Universal 2-in-1 Solution**:
- **Frontend Client**: The unified HarmonyOS `.hap` runs directly on HarmonyOS PC (`2in1`) with freeform multi-window resizing, desktop keyboard shortcuts, and a built-in `http://127.0.0.1:3773` local server preset.
- **Backend Server (`t3`)**: Choose **Track A** (production-ready today) or **Track B** (experimental native OHOS/HNP).

---

## 2. Track A (Recommended Today): DevBox, Termony, or Remote Workstation

Track A runs the unmodified upstream Linux `t3` Server (`Node.js >= 22.16`) with full PTY, Git/worktree, SQLite, and AI CLI agent (`claude`, `codex`, `opencode`, `cursor`) support, connecting cleanly over loopback (`127.0.0.1:3773`), LAN, or Tailscale (`100.x.x.x`).

| Deployment Mode | Where `t3` Server Runs | Network Path | Best For |
| :--- | :--- | :--- | :--- |
| **HarmonyOS PC DevBox** (Fusion Development Engine / Linux VM) | Local Linux VM inside HarmonyOS PC | `http://127.0.0.1:3773` | Zero-latency local development on HarmonyOS PC |
| **Termony** (`TermonyHQ/Termony` ARM64 rootfs) | Alpine / Ubuntu ARM64 container on HarmonyOS PC | `http://127.0.0.1:3773` | Lightweight local terminal + Node/Git/CLI workflow |
| **Remote Linux / macOS / WSL2 Host** | Developer workstation or cloud VM | LAN IP or Tailscale `100.x.x.x:3773` | Heavy builds, GPU/remote repos, mobile + tablet + PC sync |

### Quick Start: DevBox / Remote Linux / WSL2

```bash
# 1. Local HarmonyOS PC DevBox (loopback only, default port 3773)
./pc-server/devbox-runner/start-t3-server.sh

# 2. Expose to LAN / Tailscale with an auto-generated >=32-char auth token
./pc-server/devbox-runner/start-t3-server.sh --host 0.0.0.0 --generate-token

# 3. Preflight check only (verifies Node, t3 binary, and prints LAN/Tailscale URLs + deep links)
./pc-server/devbox-runner/start-t3-server.sh --host 0.0.0.0 --check-only
```

The script automatically:
- Sets `T3CODE_DEV_ALLOWED_ORIGINS="https://t3code.local"` so our ArkWeb virtual HTTPS origin is accepted cleanly.
- Detects LAN IPv4 addresses and Tailscale Magic/CGNAT IPs (`100.64.0.0/10`).
- Prints ready-to-paste HTTP URLs (`http://<ip>:3773`) and `t3code://pair?host=...&token=...` deep links for the HarmonyOS app's **Server Hub** (paste with one tap via the zero-permission ArkUI `PasteButton`).

### Quick Start: Termony on HarmonyOS PC

Inside your Termony ARM64 shell (Alpine or Ubuntu rootfs):

```bash
# Install Node.js, Git, build essentials, and t3 CLI, then launch on 127.0.0.1:3773
./pc-server/termony-runner/setup-termony-t3.sh --start
```

---

## 3. Track B (Experimental): Native OpenHarmony / HNP (`aarch64-unknown-linux-ohos`)

For OpenHarmony PC builds, developer-unlocked HarmonyOS PCs, or future official **HarmonyOS Native Package (`.hnp`)** / **Harmonybrew** distribution, see [`ohos-hnp/README.md`](./ohos-hnp/README.md) and [`ohos-hnp/hnp.json`](./ohos-hnp/hnp.json).

Track B packages a cross-compiled `aarch64-unknown-linux-ohos` `ohos-node` runtime alongside `t3` (`dist/bin.mjs`) and musl-built native addons (`@ohos-ports/better-sqlite3`, `node-pty`) into `t3code-server.hnp` for bundling under `entry/hnp/arm64-v8a/` with `binary-sign-tool` ELF signing.

---

## Directory Layout

```text
pc-server/
├── README.md                              # Architecture & deployment guide (this file)
├── devbox-runner/
│   └── start-t3-server.sh                 # DevBox / Linux / WSL2 launcher with IP & deep-link helper
├── termony-runner/
│   └── setup-termony-t3.sh                # Termony ARM64 (Alpine/Ubuntu) bootstrap & launcher
└── ohos-hnp/
    ├── hnp.json                           # HarmonyOS Native Package (hnp-config) manifest
    └── README.md                          # Experimental aarch64-unknown-linux-ohos build checklist
```
