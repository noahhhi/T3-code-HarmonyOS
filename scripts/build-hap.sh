#!/usr/bin/env bash
set -euo pipefail

# Builds HarmonyOS NEXT (product=default) and/or OpenHarmony (product=openharmony) .hap packages
# headlessly on Fedora Linux 44 using HarmonyOS Command Line Tools (hvigorw + ohpm + JDK 17).
#
# Usage:
#   ./scripts/build-hap.sh [all|harmonyos|openharmony]
#   BUILD_MODE=release ./scripts/build-hap.sh openharmony

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
HARMONY_DIR="$REPO_ROOT/harmony"
RAWFILE_WEB_DIR="$HARMONY_DIR/entry/src/main/resources/rawfile/web"

TARGET="${1:-all}"
BUILD_MODE="${BUILD_MODE:-debug}"

case "$TARGET" in
  all|harmonyos|openharmony) ;;
  -h|--help)
    cat <<'EOF'
Usage: ./scripts/build-hap.sh [all|harmonyos|openharmony]

Environment variables:
  BUILD_MODE   debug (default) or release
EOF
    exit 0
    ;;
  *)
    echo "ERROR: Invalid target '$TARGET'. Expected one of: all, harmonyos, openharmony" >&2
    exit 1
    ;;
esac

case "$BUILD_MODE" in
  debug|release) ;;
  *)
    echo "ERROR: Invalid BUILD_MODE '$BUILD_MODE'. Expected 'debug' or 'release'." >&2
    exit 1
    ;;
esac

# Build web assets BEFORE sourcing scripts/env.sh so upstream apps/web uses Fedora native Node v22+
# instead of HarmonyOS CLI's bundled Node.
if [ ! -f "$RAWFILE_WEB_DIR/index.html" ] || [ ! -f "$RAWFILE_WEB_DIR/harmony-bridge.js" ]; then
  echo "==> Web assets missing in $RAWFILE_WEB_DIR; running ./scripts/build-web.sh first..."
  "$SCRIPT_DIR/build-web.sh"
fi

if [ ! -f "$SCRIPT_DIR/env.sh" ]; then
  echo "ERROR: $SCRIPT_DIR/env.sh not found." >&2
  exit 1
fi

# shellcheck source=scripts/env.sh
source "$SCRIPT_DIR/env.sh"

echo "==> Verifying HarmonyOS / OpenHarmony CLI toolchain..."
TOOLCHAIN_OK=1
for tool in hvigorw ohpm java; do
  resolved="$(command -v "$tool" 2>/dev/null || true)"
  if [ -z "$resolved" ]; then
    echo "ERROR: '$tool' not found in PATH after sourcing scripts/env.sh." >&2
    TOOLCHAIN_OK=0
  elif [[ "$resolved" == /mnt/* ]]; then
    echo "ERROR: '$tool' resolved to Windows path ($resolved). Only native Linux tools are allowed." >&2
    TOOLCHAIN_OK=0
  fi
done

if [ "$TOOLCHAIN_OK" -ne 1 ] || [ ! -x "${JAVA_HOME:-}/bin/java" ]; then
  echo "" >&2
  echo "HarmonyOS Command Line Tools or Temurin JDK 17 is not installed." >&2
  echo "Run the following command first to install the headless Fedora Linux toolchain:" >&2
  echo "  ./scripts/setup-toolchain.sh" >&2
  exit 1
fi

JAVA_VER="$("$JAVA_HOME/bin/java" -version 2>&1 | head -n 1)"
if [[ "$JAVA_VER" != *"17."* ]]; then
  echo "WARNING: Expected JDK 17 at JAVA_HOME=$JAVA_HOME, got: $JAVA_VER" >&2
fi

echo "    JAVA_HOME : $JAVA_HOME ($JAVA_VER)"
echo "    hvigorw   : $(command -v hvigorw)"
echo "    ohpm      : $(command -v ohpm)"
echo "    Target    : $TARGET (buildMode=$BUILD_MODE)"

if [ ! -d "$HARMONY_DIR" ]; then
  echo "ERROR: HarmonyOS project directory not found at $HARMONY_DIR" >&2
  exit 1
fi

echo "==> Installing OHPM dependencies inside $HARMONY_DIR..."
(
  cd "$HARMONY_DIR"
  ohpm install --all
)

build_product() {
  local product="$1"
  local label="$2"
  echo "==> Assembling $label HAP (product=$product, buildMode=$BUILD_MODE)..."
  (
    cd "$HARMONY_DIR"
    hvigorw assembleHap --mode module -p "product=$product" -p "buildMode=$BUILD_MODE" --no-daemon
  )
}

if [ "$TARGET" = "harmonyos" ] || [ "$TARGET" = "all" ]; then
  build_product "default" "HarmonyOS NEXT"
fi

if [ "$TARGET" = "openharmony" ] || [ "$TARGET" = "all" ]; then
  build_product "openharmony" "OpenHarmony"
fi

echo ""
echo "==> Build Output Summary (.hap artifacts):"
FOUND_HAPS=0
report_product_haps() {
  local product="$1"
  local out_dir="$HARMONY_DIR/entry/build/$product/outputs"
  if [ ! -d "$out_dir" ]; then
    echo "    [$product] WARNING: Output directory not found: $out_dir" >&2
    return 1
  fi
  local found_for_product=0
  while IFS= read -r -d '' hap_file; do
    local hr_size byte_size
    hr_size="$(du -h "$hap_file" | awk '{print $1}')"
    byte_size="$(wc -c < "$hap_file")"
    echo "    [$product] $hap_file ($hr_size, $byte_size bytes)"
    found_for_product=1
    FOUND_HAPS=1
  done < <(find "$out_dir" -type f -name '*.hap' -print0 | sort -z)

  if [ "$found_for_product" -eq 0 ]; then
    echo "    [$product] ERROR: No .hap file found under $out_dir" >&2
    return 1
  fi
  return 0
}

STATUS=0
if [ "$TARGET" = "harmonyos" ] || [ "$TARGET" = "all" ]; then
  report_product_haps "default" || STATUS=1
fi
if [ "$TARGET" = "openharmony" ] || [ "$TARGET" = "all" ]; then
  report_product_haps "openharmony" || STATUS=1
fi

if [ "$STATUS" -ne 0 ] || [ "$FOUND_HAPS" -eq 0 ]; then
  echo "ERROR: Expected .hap artifacts were not produced." >&2
  exit 1
fi

echo "==> HAP build completed successfully!"
