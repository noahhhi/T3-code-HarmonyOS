#!/usr/bin/env bash
set -euo pipefail

# Launches T3 Code Server (`t3`) for HarmonyOS PC DevBox (127.0.0.1:3773) or
# LAN/Tailscale remote connections (0.0.0.0:3773), printing ready-to-paste HTTP URLs
# and `t3code://pair?host=...&token=...` deep links for the HarmonyOS client.
#
# Usage:
#   ./pc-server/devbox-runner/start-t3-server.sh [options]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
UPSTREAM_DIR="$REPO_ROOT/upstream/t3code"
UPSTREAM_SERVER_BIN="$UPSTREAM_DIR/apps/server/dist/bin.mjs"

HOST="${T3CODE_HOST:-127.0.0.1}"
PORT="${T3CODE_PORT:-3773}"
TOKEN="${T3CODE_DEV_AUTH_TOKEN:-}"
BASE_DIR="${T3CODE_HOME:-}"
GENERATE_TOKEN=0
CHECK_ONLY=0
USE_LAN_FLAG=0

usage() {
  cat <<'EOF'
Usage: ./pc-server/devbox-runner/start-t3-server.sh [options]

Options:
  --host <addr>       Bind address (default: 127.0.0.1; use 0.0.0.0 for LAN/Tailscale)
  --lan               Shorthand for --host 0.0.0.0 and enables `t3 --lan`
  --port <port>       HTTP/WebSocket port (default: 3773)
  --token <secret>    Explicit T3CODE_DEV_AUTH_TOKEN (must be >= 32 characters)
  --generate-token    Auto-generate a secure 48-char hex auth token for this session
  --base-dir <dir>    Explicit T3 Code state/data directory (T3CODE_HOME)
  --check-only        Validate runtime & print connection URLs/deep links without starting
  -h, --help          Show this help message

Examples:
  # Local HarmonyOS PC DevBox (loopback)
  ./pc-server/devbox-runner/start-t3-server.sh

  # Remote Linux / WSL2 / macOS workstation over LAN & Tailscale
  ./pc-server/devbox-runner/start-t3-server.sh --lan --generate-token

  # Verify environment and print deep links without launching
  ./pc-server/devbox-runner/start-t3-server.sh --host 0.0.0.0 --check-only
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --host)
      HOST="${2:-}"
      shift 2
      ;;
    --lan)
      HOST="0.0.0.0"
      USE_LAN_FLAG=1
      shift
      ;;
    --port)
      PORT="${2:-}"
      shift 2
      ;;
    --token)
      TOKEN="${2:-}"
      shift 2
      ;;
    --generate-token)
      GENERATE_TOKEN=1
      shift
      ;;
    --base-dir)
      BASE_DIR="${2:-}"
      shift 2
      ;;
    --check-only)
      CHECK_ONLY=1
      shift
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

# Validate port
if ! [[ "$PORT" =~ ^[0-9]+$ ]] || [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
  echo "ERROR: Invalid port '$PORT'. Must be an integer between 1 and 65535." >&2
  exit 1
fi

# Verify native Linux Node.js (never /mnt/c Windows Node)
NODE_BIN="$(command -v node 2>/dev/null || true)"
if [ -z "$NODE_BIN" ]; then
  echo "ERROR: 'node' not found in PATH. Install Node.js >= 22.16 first." >&2
  exit 1
fi
if [[ "$NODE_BIN" == /mnt/* ]]; then
  echo "ERROR: 'node' resolves to Windows binary ($NODE_BIN). Use native Linux Node.js." >&2
  exit 1
fi

NODE_VER="$(node -v)"
NODE_MAJOR="$(printf '%s' "$NODE_VER" | sed -E 's/^v([0-9]+).*/\1/')"
if [ "${NODE_MAJOR:-0}" -lt 22 ]; then
  echo "WARNING: Upstream T3 Code Server recommends Node.js >= 22.16 (found $NODE_VER)." >&2
fi

# Token generation / validation (upstream enforces >= 32 chars for T3CODE_DEV_AUTH_TOKEN)
generate_random_token() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 24
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c 'import secrets; print(secrets.token_hex(24))'
  else
    od -An -N24 -tx1 /dev/urandom | tr -d ' \n'
    echo ""
  fi
}

if [ "$GENERATE_TOKEN" -eq 1 ] && [ -z "$TOKEN" ]; then
  TOKEN="$(generate_random_token)"
fi

if [ -n "$TOKEN" ] && [ "${#TOKEN}" -lt 32 ]; then
  echo "ERROR: --token / T3CODE_DEV_AUTH_TOKEN must be at least 32 characters (got ${#TOKEN})." >&2
  echo "Tip: Pass --generate-token to create a compliant 48-character token automatically." >&2
  exit 1
fi

# URL-encode helper (pure bash/python fallback)
urlencode() {
  local raw="$1"
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$raw"
  else
    printf '%s' "$raw" | sed -e 's/%/%25/g' -e 's/:/%3A/g' -e 's/\//%2F/g' -e 's/?/%3F/g' -e 's/&/%26/g' -e 's/=/%3D/g'
  fi
}

# Detect LAN & Tailscale IPv4 addresses
detect_tailscale_ips() {
  local ips=""
  if command -v tailscale >/dev/null 2>&1; then
    ips="$(tailscale ip -4 2>/dev/null | grep -E '^100\.' || true)"
  fi
  if [ -z "$ips" ] && command -v ip >/dev/null 2>&1; then
    ips="$(ip -4 -o addr show 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | grep -E '^100\.(6[4-9]|[7-9][0-9]|1[0-1][0-9]|12[0-7])\.' | sort -u || true)"
  fi
  printf '%s\n' "$ips" | awk 'NF'
}

detect_lan_ips() {
  local ips=""
  if command -v ip >/dev/null 2>&1; then
    ips="$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | cut -d/ -f1 | grep -vE '^(127\.|100\.(6[4-9]|[7-9][0-9]|1[0-1][0-9]|12[0-7])\.|169\.254\.)' | sort -u || true)"
  elif command -v hostname >/dev/null 2>&1; then
    ips="$(hostname -I 2>/dev/null | tr ' ' '\n' | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' | grep -vE '^(127\.|100\.(6[4-9]|[7-9][0-9]|1[0-1][0-9]|12[0-7])\.)' | sort -u || true)"
  fi
  printf '%s\n' "$ips" | awk 'NF'
}

# Resolve how to launch `t3` server
LAUNCHER_DESC=""
declare -a SERVER_CMD=()
if [ -f "$UPSTREAM_SERVER_BIN" ]; then
  LAUNCHER_DESC="upstream built server ($UPSTREAM_SERVER_BIN)"
  SERVER_CMD=(node "$UPSTREAM_SERVER_BIN")
elif command -v t3 >/dev/null 2>&1 && [[ "$(command -v t3)" != /mnt/* ]]; then
  LAUNCHER_DESC="global t3 CLI ($(command -v t3))"
  SERVER_CMD=(t3)
elif [ -d "$UPSTREAM_DIR/apps/server" ] && [ -d "$UPSTREAM_DIR/node_modules" ] && command -v pnpm >/dev/null 2>&1; then
  LAUNCHER_DESC="upstream workspace server (pnpm --dir upstream/t3code --filter t3 exec node src/bin.ts)"
  SERVER_CMD=(pnpm --dir "$UPSTREAM_DIR" --filter t3 exec node src/bin.ts)
elif command -v npx >/dev/null 2>&1 && [[ "$(command -v npx)" != /mnt/* ]]; then
  LAUNCHER_DESC="npx --yes t3"
  SERVER_CMD=(npx --yes t3)
else
  echo "ERROR: Could not find 't3' server binary, upstream build, or native 'npx'." >&2
  echo "Install globally with 'npm install -g t3' or build upstream/t3code/apps/server first." >&2
  exit 1
fi

print_endpoint() {
  local label="$1"
  local ip_addr="$2"
  local http_url="http://${ip_addr}:${PORT}"
  local encoded_host
  encoded_host="$(urlencode "$http_url")"
  local deep_link="t3code://pair?host=${encoded_host}"
  if [ -n "$TOKEN" ]; then
    deep_link="${deep_link}&token=$(urlencode "$TOKEN")"
  fi
  printf "  %-14s %s\n" "[$label]" "$http_url"
  printf "  %-14s %s\n" "Deep Link" "$deep_link"
}

echo "========================================================================"
echo " T3 Code Server — HarmonyOS PC / Remote Companion Launcher"
echo "========================================================================"
echo "  Node.js   : $NODE_BIN ($NODE_VER)"
echo "  Launcher  : $LAUNCHER_DESC"
echo "  Bind Addr : ${HOST}:${PORT}"
if [ -n "$BASE_DIR" ]; then
  echo "  State Dir : $BASE_DIR"
fi
if [ -n "$TOKEN" ]; then
  echo "  Auth      : T3CODE_DEV_AUTH_TOKEN configured (${#TOKEN} chars)"
else
  echo "  Auth      : Server-managed pairing (run \`t3 pair\` or pass --generate-token)"
fi
echo ""
echo "Ready-to-paste HarmonyOS Server Hub endpoints:"

if [ "$HOST" = "127.0.0.1" ] || [ "$HOST" = "localhost" ]; then
  print_endpoint "Local/DevBox" "127.0.0.1"
elif [ "$HOST" = "0.0.0.0" ] || [ "$HOST" = "::" ]; then
  print_endpoint "Local/DevBox" "127.0.0.1"
  while IFS= read -r lan_ip; do
    [ -n "$lan_ip" ] && print_endpoint "LAN" "$lan_ip"
  done < <(detect_lan_ips)
  while IFS= read -r ts_ip; do
    [ -n "$ts_ip" ] && print_endpoint "Tailscale" "$ts_ip"
  done < <(detect_tailscale_ips)
else
  print_endpoint "Configured" "$HOST"
fi

echo "========================================================================"

if [ "$CHECK_ONLY" -eq 1 ]; then
  echo "==> --check-only completed. Server was not started."
  exit 0
fi

# Allow the HarmonyOS ArkWeb virtual HTTPS origin alongside any user-specified origins.
if [ -n "${T3CODE_DEV_ALLOWED_ORIGINS:-}" ]; then
  export T3CODE_DEV_ALLOWED_ORIGINS="${T3CODE_DEV_ALLOWED_ORIGINS},https://t3code.local"
else
  export T3CODE_DEV_ALLOWED_ORIGINS="https://t3code.local"
fi

if [ -n "$TOKEN" ]; then
  export T3CODE_DEV_AUTH_TOKEN="$TOKEN"
fi

if [ -n "$BASE_DIR" ]; then
  export T3CODE_HOME="$BASE_DIR"
fi

declare -a CLI_ARGS=(serve --host "$HOST" --port "$PORT" --no-browser)
if [ "$USE_LAN_FLAG" -eq 1 ] || [ "$HOST" = "0.0.0.0" ]; then
  CLI_ARGS+=(--lan)
fi
if [ -n "$BASE_DIR" ]; then
  CLI_ARGS+=(--base-dir "$BASE_DIR")
fi

echo "==> Starting T3 Code Server: ${SERVER_CMD[*]} ${CLI_ARGS[*]}"
exec "${SERVER_CMD[@]}" "${CLI_ARGS[@]}"
