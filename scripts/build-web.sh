#!/usr/bin/env bash
set -euo pipefail

# Builds @t3code-harmony/bridge and upstream @t3tools/web (Hosted Static Mode),
# then packages the web bundle + harmony-bridge.js into harmony/entry/src/main/resources/rawfile/web/.
# Runs strictly on Fedora native Node/pnpm (never Windows /mnt/c tools).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

UPSTREAM_DIR="$REPO_ROOT/upstream/t3code"
UPSTREAM_WEB_DIST="$UPSTREAM_DIR/apps/web/dist"
BRIDGE_DIST_JS="$REPO_ROOT/packages/harmony-bridge/dist/harmony-bridge.js"
TARGET_WEB_DIR="$REPO_ROOT/harmony/entry/src/main/resources/rawfile/web"

HOSTED_APP_URL="${VITE_HOSTED_APP_URL:-https://t3code.local}"
HOSTED_APP_CHANNEL="${VITE_HOSTED_APP_CHANNEL:-latest}"

require_native_linux_cmd() {
  local cmd="$1"
  local resolved
  resolved="$(command -v "$cmd" 2>/dev/null || true)"
  if [ -z "$resolved" ]; then
    echo "ERROR: Required command '$cmd' not found in PATH." >&2
    exit 1
  fi
  if [[ "$resolved" == /mnt/* ]]; then
    echo "ERROR: '$cmd' resolves to Windows path ($resolved). Use Fedora native Linux tools only." >&2
    exit 1
  fi
}

echo "==> Checking Fedora native Linux build tools..."
require_native_linux_cmd node
require_native_linux_cmd pnpm
require_native_linux_cmd python3

NODE_BIN="$(command -v node)"
PNPM_BIN="$(command -v pnpm)"
echo "    node: $NODE_BIN ($(node -v))"
echo "    pnpm: $PNPM_BIN ($(pnpm -v))"

if [ ! -d "$UPSTREAM_DIR" ]; then
  echo "ERROR: Upstream repository not found at $UPSTREAM_DIR" >&2
  exit 1
fi

echo "==> Step 1/4: Building @t3code-harmony/bridge..."
if [ ! -d "$REPO_ROOT/node_modules" ]; then
  echo "    Root workspace node_modules missing; running pnpm install..."
  pnpm --dir "$REPO_ROOT" install --frozen-lockfile || pnpm --dir "$REPO_ROOT" install
fi
pnpm --dir "$REPO_ROOT" --filter @t3code-harmony/bridge build

if [ ! -f "$BRIDGE_DIST_JS" ]; then
  echo "ERROR: Expected bridge bundle not found at $BRIDGE_DIST_JS" >&2
  exit 1
fi
echo "    Built bridge: $BRIDGE_DIST_JS ($(wc -c < "$BRIDGE_DIST_JS") bytes)"

echo "==> Step 2/4: Ensuring upstream/t3code dependencies are installed..."
if [ ! -d "$UPSTREAM_DIR/node_modules" ]; then
  echo "    upstream/t3code/node_modules missing; installing with Fedora native pnpm..."
  pnpm --dir "$UPSTREAM_DIR" install --frozen-lockfile || pnpm --dir "$UPSTREAM_DIR" install
else
  echo "    upstream/t3code/node_modules already present."
fi

echo "==> Step 3/4: Building upstream @t3tools/web in Hosted Static Mode..."
echo "    VITE_HOSTED_APP_URL=$HOSTED_APP_URL"
echo "    VITE_HOSTED_APP_CHANNEL=$HOSTED_APP_CHANNEL"
VITE_HOSTED_APP_URL="$HOSTED_APP_URL" \
VITE_HOSTED_APP_CHANNEL="$HOSTED_APP_CHANNEL" \
  pnpm --dir "$UPSTREAM_DIR" --filter @t3tools/web build

if [ ! -f "$UPSTREAM_WEB_DIST/index.html" ]; then
  echo "ERROR: Upstream web build did not produce $UPSTREAM_WEB_DIST/index.html" >&2
  exit 1
fi

echo "==> Step 4/4: Packaging web assets & injecting harmony-bridge.js into rawfile/web/..."
rm -rf "$TARGET_WEB_DIR"
mkdir -p "$TARGET_WEB_DIR"
cp -a "$UPSTREAM_WEB_DIST/." "$TARGET_WEB_DIR/"
if [ "${T3_KEEP_SOURCEMAPS:-0}" != "1" ]; then
  MAP_COUNT="$(find "$TARGET_WEB_DIR" -type f -name '*.map' | wc -l)"
  find "$TARGET_WEB_DIR" -type f -name '*.map' -delete
  echo "    Stripped $MAP_COUNT sourcemap (*.map) files from rawfile/web/ to keep .hap lean."
fi
cp -f "$BRIDGE_DIST_JS" "$TARGET_WEB_DIR/harmony-bridge.js"

# Idempotently inject <script src="/harmony-bridge.js"></script> right before </head>
# ONLY in the copied rawfile/web/index.html — NEVER modifies upstream/t3code/.
python3 - "$TARGET_WEB_DIR/index.html" <<'PY'
import pathlib
import re
import sys

index_path = pathlib.Path(sys.argv[1])
html = index_path.read_text(encoding="utf-8")
script_tag = '<script src="/harmony-bridge.js"></script>'

if script_tag in html or '/harmony-bridge.js' in html:
    print("    harmony-bridge.js script tag already present in index.html (skipped duplicate).")
else:
    match = re.search(r"</head>", html, flags=re.IGNORECASE)
    if not match:
        print("ERROR: Could not find </head> in rawfile/web/index.html", file=sys.stderr)
        sys.exit(1)
    updated = html[: match.start()] + f"  {script_tag}\n" + html[match.start() :]
    index_path.write_text(updated, encoding="utf-8")
    print("    Injected <script src=\"/harmony-bridge.js\"></script> before </head>.")
PY

# Asset verification
JS_COUNT="$(find "$TARGET_WEB_DIR" -type f \( -name '*.js' -o -name '*.mjs' \) | wc -l)"
CSS_COUNT="$(find "$TARGET_WEB_DIR" -type f -name '*.css' | wc -l)"
WASM_COUNT="$(find "$TARGET_WEB_DIR" -type f -name '*.wasm' | wc -l)"
TOTAL_FILES="$(find "$TARGET_WEB_DIR" -type f | wc -l)"
BUNDLE_SIZE="$(du -sh "$TARGET_WEB_DIR" | awk '{print $1}')"

MISSING=0
for required in "$TARGET_WEB_DIR/index.html" "$TARGET_WEB_DIR/harmony-bridge.js"; do
  if [ ! -f "$required" ]; then
    echo "ERROR: Missing required packaged asset: $required" >&2
    MISSING=1
  fi
done
if [ "$JS_COUNT" -lt 2 ]; then
  echo "ERROR: Expected bundled JS assets in $TARGET_WEB_DIR (found $JS_COUNT)." >&2
  MISSING=1
fi
if [ "$CSS_COUNT" -lt 1 ]; then
  echo "ERROR: Expected bundled CSS assets in $TARGET_WEB_DIR (found $CSS_COUNT)." >&2
  MISSING=1
fi
if [ "$WASM_COUNT" -lt 1 ]; then
  echo "ERROR: Expected bundled WASM assets (e.g., libghostty-vt) in $TARGET_WEB_DIR (found $WASM_COUNT)." >&2
  MISSING=1
fi

echo "==> Packaged Web Bundle Summary:"
echo "    Output Dir : $TARGET_WEB_DIR"
echo "    Total Size : $BUNDLE_SIZE"
echo "    File Count : $TOTAL_FILES (JS: $JS_COUNT, CSS: $CSS_COUNT, WASM: $WASM_COUNT)"
echo "    index.html : present"
echo "    bridge.js  : present"

if [ "$MISSING" -ne 0 ]; then
  exit 1
fi
echo "==> Web bundle build completed successfully!"
