#!/usr/bin/env bash
set -euo pipefail

# Setup & launcher for T3 Code Server inside Termony (TermonyHQ/Termony)
# Alpine or Ubuntu/Debian ARM64 Linux rootfs on HarmonyOS PC (2-in-1).
#
# Usage:
#   ./pc-server/termony-runner/setup-termony-t3.sh [--install-only | --start | --check-only] [--host 127.0.0.1] [--port 3773] [--token <secret>]

HOST="${T3CODE_HOST:-127.0.0.1}"
PORT="${T3CODE_PORT:-3773}"
TOKEN="${T3CODE_DEV_AUTH_TOKEN:-}"
MODE="install"
SKIP_PKG_INSTALL=0

usage() {
  cat <<'EOF'
Usage: ./pc-server/termony-runner/setup-termony-t3.sh [options]

Options:
  --install-only      Install OS prerequisites and global `t3` CLI (default)
  --start             Install/verify prerequisites and launch `t3 serve` immediately
  --check-only        Inspect Termony ARM64 environment without installing or launching
  --skip-pkgs         Skip apk/apt system package installation (use existing Node/Git)
  --host <addr>       Bind address when using --start (default: 127.0.0.1)
  --port <port>       Port when using --start (default: 3773)
  --token <secret>    Optional >=32-char T3CODE_DEV_AUTH_TOKEN
  -h, --help          Show this help message
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --install-only)
      MODE="install"
      shift
      ;;
    --start)
      MODE="start"
      shift
      ;;
    --check-only)
      MODE="check"
      shift
      ;;
    --skip-pkgs)
      SKIP_PKG_INSTALL=1
      shift
      ;;
    --host)
      HOST="${2:-}"
      shift 2
      ;;
    --port)
      PORT="${2:-}"
      shift 2
      ;;
    --token)
      TOKEN="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "ERROR: Unknown argument '$1'. Use --help for usage." >&2
      exit 1
      ;;
  esac
done

ARCH="$(uname -m)"
DISTRO_ID="unknown"
if [ -f /etc/os-release ]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  DISTRO_ID="${ID:-unknown}"
fi

echo "==> Termony Environment Inspection"
echo "    Architecture : $ARCH"
echo "    OS / Rootfs  : $DISTRO_ID"
echo "    User         : $(id -un) (uid=$(id -u))"

if [ "$ARCH" != "aarch64" ] && [ "$ARCH" != "arm64" ]; then
  echo "    NOTE: Expected aarch64/arm64 inside HarmonyOS PC Termony; detected '$ARCH' (continuing anyway)."
fi

check_cmd() {
  local label="$1"
  local cmd="$2"
  if command -v "$cmd" >/dev/null 2>&1; then
    echo "    [OK]   $label: $(command -v "$cmd")"
  else
    echo "    [MISS] $label ($cmd)"
  fi
}

check_cmd "Node.js" node
check_cmd "npm" npm
check_cmd "Git" git
check_cmd "Python 3" python3
check_cmd "t3 CLI" t3
check_cmd "Claude CLI" claude
check_cmd "Codex CLI" codex
check_cmd "OpenCode CLI" opencode

if [ "$MODE" = "check" ]; then
  echo "==> --check-only finished."
  exit 0
fi

run_as_root() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  else
    echo "ERROR: Root privileges required to run: $*" >&2
    exit 1
  fi
}

if [ "$SKIP_PKG_INSTALL" -eq 0 ]; then
  if command -v apk >/dev/null 2>&1; then
    echo "==> Installing prerequisites via Alpine apk..."
    run_as_root apk update
    run_as_root apk add --no-cache \
      bash curl ca-certificates git openssh-client \
      nodejs npm python3 make g++ linux-headers
  elif command -v apt-get >/dev/null 2>&1; then
    echo "==> Installing prerequisites via Debian/Ubuntu apt-get..."
    run_as_root apt-get update
    run_as_root apt-get install -y --no-install-recommends \
      bash curl ca-certificates git openssh-client \
      python3 make g++ build-essential
    if ! command -v node >/dev/null 2>&1; then
      echo "==> Installing Node.js 22 LTS from NodeSource..."
      curl -fsSL https://deb.nodesource.com/setup_22.x | run_as_root bash -
      run_as_root apt-get install -y nodejs
    fi
  else
    echo "WARNING: Neither 'apk' nor 'apt-get' found. Assuming Node.js >= 22.16 and Git are pre-installed." >&2
  fi
fi

if ! command -v node >/dev/null 2>&1 || ! command -v npm >/dev/null 2>&1; then
  echo "ERROR: Node.js and npm must be installed before installing 't3'." >&2
  exit 1
fi

NODE_VER="$(node -v)"
NODE_MAJOR="$(printf '%s' "$NODE_VER" | sed -E 's/^v([0-9]+).*/\1/')"
echo "==> Detected Node.js $NODE_VER"
if [ "${NODE_MAJOR:-0}" -lt 22 ]; then
  echo "ERROR: T3 Code Server requires Node.js >= 22.16 (found $NODE_VER)." >&2
  echo "       On Alpine, enable the 'edge/main' or 'v3.21+' repository for Node 22+." >&2
  exit 1
fi

# Use a user-local npm prefix when not root to avoid permission issues in Termony rootfs
if [ "$(id -u)" -ne 0 ]; then
  export NPM_CONFIG_PREFIX="${NPM_CONFIG_PREFIX:-$HOME/.local}"
  export PATH="$NPM_CONFIG_PREFIX/bin:$PATH"
  mkdir -p "$NPM_CONFIG_PREFIX/bin"
fi

echo "==> Installing / updating T3 Code Server CLI ('t3')..."
npm install -g t3@latest

if ! command -v t3 >/dev/null 2>&1; then
  echo "ERROR: 't3' binary not found in PATH after npm install -g." >&2
  echo "Ensure '$HOME/.local/bin' is in your PATH." >&2
  exit 1
fi

echo "==> Installed t3 CLI: $(command -v t3)"
echo ""
echo "Connection URL for HarmonyOS PC T3 Code app (2-in-1):"
echo "  HTTP URL  : http://${HOST}:${PORT}"
echo "  Deep Link : t3code://pair?host=http%3A%2F%2F${HOST}%3A${PORT}"
echo ""

if [ "$MODE" = "install" ]; then
  echo "Setup complete! Start the server anytime with:"
  echo "  T3CODE_DEV_ALLOWED_ORIGINS='https://t3code.local' t3 serve --host ${HOST} --port ${PORT} --no-browser"
  exit 0
fi

if [ -n "$TOKEN" ]; then
  if [ "${#TOKEN}" -lt 32 ]; then
    echo "ERROR: --token must be at least 32 characters (got ${#TOKEN})." >&2
    exit 1
  fi
  export T3CODE_DEV_AUTH_TOKEN="$TOKEN"
fi

export T3CODE_DEV_ALLOWED_ORIGINS="${T3CODE_DEV_ALLOWED_ORIGINS:+${T3CODE_DEV_ALLOWED_ORIGINS},}https://t3code.local"

declare -a ARGS=(serve --host "$HOST" --port "$PORT" --no-browser)
if [ "$HOST" = "0.0.0.0" ]; then
  ARGS+=(--lan)
fi

echo "==> Starting T3 Code Server in Termony..."
exec t3 "${ARGS[@]}"
