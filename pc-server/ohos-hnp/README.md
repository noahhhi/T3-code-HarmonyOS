# Experimental Native OpenHarmony / HNP Packaging (`aarch64-unknown-linux-ohos`)

> **Status**: Experimental (Track B). For day-to-day HarmonyOS PC usage today, use **Track A** ([`../devbox-runner/start-t3-server.sh`](../devbox-runner/start-t3-server.sh) or [`../termony-runner/setup-termony-t3.sh`](../termony-runner/setup-termony-t3.sh)).

This directory defines the **HarmonyOS Native Package (`.hnp`)** manifest (`hnp.json`) and cross-compilation checklist for bundling `t3` Server (`0.1.15`) natively for `aarch64-unknown-linux-ohos` (OpenHarmony PC / Harmonybrew / HNP-enabled HarmonyOS PC developer devices).

---

## 1. HNP Directory Staging Layout

Before invoking `hnpcli pack`, stage the cross-compiled payload as follows:

```text
build/t3code-server-hnp/
├── hnp.json                           # Copied from pc-server/ohos-hnp/hnp.json
├── bin/
│   ├── node                           # Cross-compiled ohos-node (aarch64-unknown-linux-ohos)
│   └── t3code-server                  # Wrapper script invoking bin/node lib/t3/dist/bin.mjs "$@"
└── lib/
    └── t3/
        ├── dist/
        │   └── bin.mjs                # Bundled upstream apps/server output (`pnpm --filter t3 build:bundle`)
        └── node_modules/
            ├── better-sqlite3/        # Cross-compiled .node addon (musl ARM64)
            └── node-pty/              # Cross-compiled pty.node addon (musl ARM64)
```

Example `bin/t3code-server` launcher wrapper:

```sh
#!/bin/sh
set -eu
ROOT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
export T3CODE_DEV_ALLOWED_ORIGINS="${T3CODE_DEV_ALLOWED_ORIGINS:-https://t3code.local}"
# On commercial HarmonyOS PC without wxjit entitlement, uncomment --jitless:
# exec "$ROOT_DIR/bin/node" --jitless "$ROOT_DIR/lib/t3/dist/bin.mjs" "$@"
exec "$ROOT_DIR/bin/node" "$ROOT_DIR/lib/t3/dist/bin.mjs" "$@"
```

---

## 2. Step-by-Step Cross-Compilation Checklist (Fedora Linux 44 Host)

### Step 1: Source OpenHarmony NDK (`aarch64-unknown-linux-ohos`)

```bash
source scripts/env.sh
export OHOS_NATIVE="$DEVECO_SDK_HOME/default/openharmony/native"
export CC="$OHOS_NATIVE/llvm/bin/aarch64-unknown-linux-ohos-clang"
export CXX="$OHOS_NATIVE/llvm/bin/aarch64-unknown-linux-ohos-clang++"
export AR="$OHOS_NATIVE/llvm/bin/llvm-ar"
export RANLIB="$OHOS_NATIVE/llvm/bin/llvm-ranlib"
export SYSROOT="$OHOS_NATIVE/sysroot"
```

### Step 2: Obtain or Cross-Compile `ohos-node` (Node.js >= 22.16, musl ARM64)

- Prefer community prebuilts from **Harmonybrew** / **OpenHarmony SIG (`ohos-node`)** targeting `aarch64-unknown-linux-ohos` (`musl`).
- If compiling from source:
  - Configure V8 with `v8_enable_webassembly=true`.
  - Test both **JIT** (OpenHarmony PC / HarmonyOS PC with `wxjit`) and **`--jitless`** (restricted commercial sandbox).
  - Verify dynamic linkage (`readelf -d bin/node`) depends only on OHOS system libraries (`libc.so`, `libz.so`, etc., no glibc `libc.so.6`).

### Step 3: Cross-Compile Required Native Addons (`.node`)

Upstream `apps/server` uses native modules that must be rebuilt for `aarch64-unknown-linux-ohos` (ABI matching `ohos-node`):

1. **SQLite (`@ohos-ports/better-sqlite3` or Node 22+ `node:sqlite`)**
   - Cross-compile with `node-gyp rebuild --arch=arm64 --nodedir=<ohos-node-headers>` using `$CC`/`$CXX` and `--sysroot=$SYSROOT`.
2. **Pseudo-terminal (`node-pty`)**
   - Build `pty.node` against OHOS musl (`openpty` / `forkpty` headers in `$SYSROOT/usr/include/pty.h`).
   - Note: Commercial HarmonyOS PC sandboxes may restrict `/dev/ptmx` allocation outside DevBox/Termony; verify target OS ACLs.
3. **Optional Native Addons (`ffi-rs`, `koffi`, `@ff-labs/fff-node`)**
   - Audit whether each addon is required on headless OHOS server mode or gracefully degraded when absent.

### Step 4: Bundle Upstream `apps/server`

```bash
pnpm --dir upstream/t3code --filter t3 build:bundle
cp -a upstream/t3code/apps/server/dist build/t3code-server-hnp/lib/t3/
```

### Step 5: Pack `.hnp` with `hnpcli`

```bash
HNPCLI="$DEVECO_SDK_HOME/default/openharmony/toolchains/hnpcli"
"$HNPCLI" pack -i build/t3code-server-hnp -o build/out/
# Produces: build/out/t3code-server.hnp
```

### Step 6: Mandatory ELF Signing (`binary-sign-tool`)

Every ELF executable (`bin/node`) and native shared object (`*.node`, `*.so`) inside the `.hnp` MUST be code-signed before packaging into a `.hap` for commercial HarmonyOS PC:

```bash
BINARY_SIGN_TOOL="$DEVECO_SDK_HOME/default/openharmony/toolchains/binary-sign-tool"
"$BINARY_SIGN_TOOL" sign \
  -inFile build/t3code-server-hnp/bin/node \
  -outFile build/t3code-server-hnp/bin/node \
  -selfSign 1
# For commercial AGC distribution, replace `-selfSign 1` with your AGC keystore,
# appCertFile, and profileFile flags.
```

### Step 7: Declare HNP in `harmony/entry/src/main/module.json5` (When Ready)

Place `t3code-server.hnp` in `harmony/entry/hnp/arm64-v8a/t3code-server.hnp` and declare `hnpPackages` inside `module.json5`:

```json5
"hnpPackages": [
  {
    "package": "t3code-server.hnp",
    "type": "private"
  }
]
```

---

## 3. Known Platform Constraints

- **Child Agent CLIs**: Even with a signed native `t3code-server.hnp`, spawning external coding agents (`claude`, `codex`, `git`, `rg`, `python3`) requires those binaries to also be installed and signed inside the HNP bundle or system developer path.
- **Worktree / File System Access**: On HarmonyOS PC, `t3` Server workspaces must reside within user-granted directories or the app sandbox unless running in DevBox/Termony.
