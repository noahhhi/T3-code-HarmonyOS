#!/usr/bin/env bash
set -euo pipefail

# Installs and launches the T3 Code HarmonyOS / OpenHarmony .hap via hdc.
# Supports WSL2 wireless debugging or Windows DevEco emulator forwarding via --target <ip:port>.
#
# Usage:
#   ./scripts/deploy-hdc.sh [--target <ip:port|device_id>] [--hap <path>] [--no-start]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
HARMONY_DIR="$REPO_ROOT/harmony"

BUNDLE_NAME="${T3_OHOS_BUNDLE_NAME:-dev.t3code.harmonyos}"
ABILITY_NAME="${T3_OHOS_ABILITY_NAME:-EntryAbility}"
TARGET=""
HAP_PATH=""
START_APP=1

while [ $# -gt 0 ]; do
  case "$1" in
    --target|-t)
      TARGET="${2:-}"
      shift 2
      ;;
    --hap)
      HAP_PATH="${2:-}"
      shift 2
      ;;
    --bundle)
      BUNDLE_NAME="${2:-}"
      shift 2
      ;;
    --ability)
      ABILITY_NAME="${2:-}"
      shift 2
      ;;
    --no-start)
      START_APP=0
      shift
      ;;
    -h|--help)
      cat <<'EOF'
Usage: ./scripts/deploy-hdc.sh [options]

Options:
  --target, -t <id|ip:port>  Target device ID or TCP endpoint (auto-runs `hdc tconn` if ip:port)
  --hap <path>               Path to signed .hap file (auto-detected if omitted)
  --bundle <name>            Bundle name to launch (default: dev.t3code.harmonyos)
  --ability <name>           Ability name to launch (default: EntryAbility)
  --no-start                 Install the .hap without launching the ability
  -h, --help                 Show this help message

Examples:
  # Auto-detect connected USB/emulator device and install signed OpenHarmony HAP
  ./scripts/deploy-hdc.sh

  # Connect from WSL2 Fedora to wireless-debugging device or Windows DevEco emulator
  ./scripts/deploy-hdc.sh --target 192.168.1.50:5555

  # Deploy a HarmonyOS NEXT signed .hap built with AGC credentials
  ./scripts/deploy-hdc.sh --target 127.0.0.1:5555 --hap harmony/entry/build/default/outputs/default/entry-default-signed.hap
EOF
      exit 0
      ;;
    *)
      echo "ERROR: Unknown argument '$1'. Use --help for usage." >&2
      exit 1
      ;;
  esac
done

# shellcheck source=scripts/env.sh
source "$SCRIPT_DIR/env.sh"

HDC_BIN="$(command -v hdc 2>/dev/null || true)"
if [ -z "$HDC_BIN" ]; then
  echo "ERROR: 'hdc' not found in PATH. Run ./scripts/setup-toolchain.sh first." >&2
  exit 1
fi
if [[ "$HDC_BIN" == /mnt/* ]]; then
  echo "ERROR: 'hdc' resolved to Windows path ($HDC_BIN). Use Fedora native hdc from toolchain." >&2
  exit 1
fi

# Auto-detect .hap if not explicitly specified (prefer signed HAPs)
if [ -z "$HAP_PATH" ]; then
  for candidate in \
    "$HARMONY_DIR/entry/build/openharmony/outputs/default/entry-openharmony-signed.hap" \
    "$HARMONY_DIR/entry/build/default/outputs/default/entry-default-signed.hap"; do
    if [ -f "$candidate" ]; then
      HAP_PATH="$candidate"
      break
    fi
  done
fi

if [ -z "$HAP_PATH" ] || [ ! -f "$HAP_PATH" ]; then
  echo "ERROR: Signed .hap not found. Specify --hap <path> or build & sign first:" >&2
  echo "  ./scripts/build-hap.sh openharmony && ./scripts/sign-openharmony-debug.sh" >&2
  exit 1
fi

# Connect via TCP if --target looks like host:port
if [ -n "$TARGET" ] && [[ "$TARGET" == *:* ]]; then
  echo "==> Connecting hdc to TCP target $TARGET..."
  hdc tconn "$TARGET"
fi

# Auto-detect connected targets when --target is omitted
if [ -z "$TARGET" ]; then
  echo "==> Detecting connected hdc targets..."
  mapfile -t TARGETS < <(hdc list targets 2>/dev/null | tr -d '\r' | awk 'NF && $1 != "[Empty]" {print $1}')
  if [ "${#TARGETS[@]}" -eq 0 ]; then
    echo "ERROR: No connected hdc devices found." >&2
    echo "Tip (WSL2): Enable wireless debugging on your HarmonyOS/OpenHarmony device or forward" >&2
    echo "Windows DevEco emulator TCP port, then pass: ./scripts/deploy-hdc.sh --target <ip:port>" >&2
    exit 1
  elif [ "${#TARGETS[@]}" -gt 1 ]; then
    echo "ERROR: Multiple hdc targets detected. Re-run with --target <id>:" >&2
    printf '  - %s\n' "${TARGETS[@]}" >&2
    exit 1
  fi
  TARGET="${TARGETS[0]}"
fi

echo "==> Deploying to target: $TARGET"
echo "    HAP     : $HAP_PATH ($(du -h "$HAP_PATH" | awk '{print $1}'))"
echo "    Bundle  : $BUNDLE_NAME"
echo "    Ability : $ABILITY_NAME"

hdc -t "$TARGET" app install -r "$HAP_PATH"

if [ "$START_APP" -eq 1 ]; then
  echo "==> Launching $BUNDLE_NAME/$ABILITY_NAME..."
  hdc -t "$TARGET" shell aa start -a "$ABILITY_NAME" -b "$BUNDLE_NAME"
fi

echo "==> Deployment completed successfully!"
