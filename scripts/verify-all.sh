#!/usr/bin/env bash
set -euo pipefail

# End-to-end headless verification gate for t3code-harmonyos on Fedora Linux 44.
# Runs toolchain checks, bridge typecheck + Vitest tests, web build, codelinter,
# dual-target HAP build, OpenHarmony debug signing, HAP archive content inspection,
# and bash syntax validation.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
HARMONY_DIR="$REPO_ROOT/harmony"
RAWFILE_WEB_DIR="$HARMONY_DIR/entry/src/main/resources/rawfile/web"

# Capture initial PATH so Node/pnpm steps always run with Fedora native tools.
NATIVE_PATH="$PATH"

declare -a GATE_NAMES=()
declare -a GATE_RESULTS=()
OVERALL_FAIL=0

record_gate() {
  local name="$1"
  local status="$2"
  GATE_NAMES+=("$name")
  GATE_RESULTS+=("$status")
  if [ "$status" != "PASS" ]; then
    OVERALL_FAIL=1
  fi
}

run_gate() {
  local name="$1"
  shift
  echo ""
  echo "========================================================================"
  echo "==> [GATE] $name"
  echo "========================================================================"
  if "$@"; then
    echo "==> [PASS] $name"
    record_gate "$name" "PASS"
  else
    echo "==> [FAIL] $name" >&2
    record_gate "$name" "FAIL"
  fi
}

gate_toolchain() {
  local ok=1
  for cmd in node pnpm python3 unzip bash; do
    local p
    p="$(PATH="$NATIVE_PATH" command -v "$cmd" 2>/dev/null || true)"
    if [ -z "$p" ]; then
      echo "ERROR: Missing Fedora native tool: $cmd" >&2
      ok=0
    elif [[ "$p" == /mnt/* ]]; then
      echo "ERROR: Tool '$cmd' resolves to Windows path ($p)." >&2
      ok=0
    else
      echo "    native $cmd: $p"
    fi
  done
  echo "    native node version: $(PATH="$NATIVE_PATH" node -v)"
  echo "    native pnpm version: $(PATH="$NATIVE_PATH" pnpm -v)"

  (
    # shellcheck source=scripts/env.sh
    source "$SCRIPT_DIR/env.sh"
    for tool in java hvigorw ohpm codelinter; do
      local tp
      tp="$(command -v "$tool" 2>/dev/null || true)"
      if [ -z "$tp" ]; then
        echo "ERROR: Missing HarmonyOS CLI tool: $tool (run ./scripts/setup-toolchain.sh)" >&2
        exit 1
      fi
      if [[ "$tp" == /mnt/* ]]; then
        echo "ERROR: HarmonyOS tool '$tool' resolves to Windows path ($tp)." >&2
        exit 1
      fi
      echo "    ohos $tool: $tp"
    done
    echo "    JAVA_HOME: $JAVA_HOME ($("$JAVA_HOME/bin/java" -version 2>&1 | head -n 1))"
    echo "    hvigorw  : $(hvigorw -v)"
    echo "    ohpm     : $(ohpm -v)"
  ) || ok=0

  [ "$ok" -eq 1 ]
}

gate_bridge_tests() {
  (
    export PATH="$NATIVE_PATH"
    cd "$REPO_ROOT"
    if [ ! -d "$REPO_ROOT/node_modules" ]; then
      pnpm install --frozen-lockfile || pnpm install
    fi
    pnpm --filter @t3code-harmony/bridge typecheck
    pnpm --filter @t3code-harmony/bridge test
  )
}

gate_web_build() {
  (
    export PATH="$NATIVE_PATH"
    "$SCRIPT_DIR/build-web.sh"
  )

  local ok=1
  for f in "$RAWFILE_WEB_DIR/index.html" "$RAWFILE_WEB_DIR/harmony-bridge.js"; do
    if [ ! -f "$f" ]; then
      echo "ERROR: Missing required file: $f" >&2
      ok=0
    fi
  done

  if ! grep -q '/harmony-bridge.js' "$RAWFILE_WEB_DIR/index.html"; then
    echo "ERROR: rawfile/web/index.html does not reference /harmony-bridge.js" >&2
    ok=0
  fi

  local js_n css_n wasm_n
  js_n="$(find "$RAWFILE_WEB_DIR" -type f \( -name '*.js' -o -name '*.mjs' \) | wc -l)"
  css_n="$(find "$RAWFILE_WEB_DIR" -type f -name '*.css' | wc -l)"
  wasm_n="$(find "$RAWFILE_WEB_DIR" -type f -name '*.wasm' | wc -l)"
  echo "    Verified rawfile/web assets -> JS=$js_n, CSS=$css_n, WASM=$wasm_n"
  [ "$js_n" -ge 2 ] || { echo "ERROR: Missing JS bundle assets." >&2; ok=0; }
  [ "$css_n" -ge 1 ] || { echo "ERROR: Missing CSS bundle assets." >&2; ok=0; }
  [ "$wasm_n" -ge 1 ] || { echo "ERROR: Missing WASM bundle assets." >&2; ok=0; }
  [ "$ok" -eq 1 ]
}

gate_codelinter() {
  (
    # shellcheck source=scripts/env.sh
    source "$SCRIPT_DIR/env.sh"
    cd "$HARMONY_DIR"
    local log_file
    log_file="$(mktemp)"
    trap 'rm -f "$log_file"' EXIT

    set +e
    codelinter "$HARMONY_DIR" >"$log_file" 2>&1
    local rc=$?
    set -e

    cat "$log_file"

    # Fail on non-zero exit code OR explicit Error count > 0 in codelinter summary
    if [ "$rc" -ne 0 ]; then
      echo "ERROR: codelinter exited with code $rc." >&2
      exit "$rc"
    fi
    if grep -Eq 'Error:[[:space:]]*[1-9][0-9]*|[1-9][0-9]*[[:space:]]+error' "$log_file"; then
      echo "ERROR: codelinter reported error-level diagnostics." >&2
      exit 1
    fi
  )
}

gate_build_and_sign_haps() {
  (
    export PATH="$NATIVE_PATH"
    "$SCRIPT_DIR/build-hap.sh" all
    "$SCRIPT_DIR/sign-openharmony-debug.sh"
  )
}

inspect_hap() {
  local hap_path="$1"
  echo "    Inspecting HAP archive: $hap_path"
  if [ ! -f "$hap_path" ]; then
    echo "    ERROR: HAP file does not exist: $hap_path" >&2
    return 1
  fi

  local tmp_list
  tmp_list="$(mktemp)"
  unzip -Z1 "$hap_path" > "$tmp_list"
  local ok=1

  for required_entry in \
    "ets/modules.abc" \
    "resources.index" \
    "module.json" \
    "resources/rawfile/web/index.html" \
    "resources/rawfile/web/harmony-bridge.js"; do
    if ! grep -Fxq "$required_entry" "$tmp_list"; then
      echo "    ERROR: Missing required entry '${required_entry}' in $hap_path" >&2
      ok=0
    fi
  done

  if ! grep -Eq '^resources/rawfile/web/assets/.*\.(js|mjs)$' "$tmp_list"; then
    echo "    ERROR: Missing .js/.mjs asset under resources/rawfile/web/assets/ in $hap_path" >&2
    ok=0
  fi
  if ! grep -Eq '^resources/rawfile/web/assets/.*\.css$' "$tmp_list"; then
    echo "    ERROR: Missing .css asset under resources/rawfile/web/assets/ in $hap_path" >&2
    ok=0
  fi
  if ! grep -Eq '^resources/rawfile/web/.*\.wasm$' "$tmp_list"; then
    echo "    ERROR: Missing .wasm asset under resources/rawfile/web/ in $hap_path" >&2
    ok=0
  fi

  local js_cnt css_cnt wasm_cnt
  js_cnt="$(grep -cE '^resources/rawfile/web/assets/.*\.(js|mjs)$' "$tmp_list" || true)"
  css_cnt="$(grep -cE '^resources/rawfile/web/assets/.*\.css$' "$tmp_list" || true)"
  wasm_cnt="$(grep -cE '^resources/rawfile/web/.*\.wasm$' "$tmp_list" || true)"
  rm -f "$tmp_list"

  if [ "$ok" -eq 1 ]; then
    echo "    OK: All required ArkTS & rawfile/web entries verified ($(du -h "$hap_path" | awk '{print $1}'), JS: $js_cnt, CSS: $css_cnt, WASM: $wasm_cnt)."
  fi
  return $((ok == 1 ? 0 : 1))
}

gate_hap_archive_integrity() {
  local default_hap ohos_unsigned_hap ohos_signed_hap
  default_hap="$(find "$HARMONY_DIR/entry/build/default/outputs" -type f -name '*.hap' 2>/dev/null | sort | head -n 1 || true)"
  ohos_unsigned_hap="$(find "$HARMONY_DIR/entry/build/openharmony/outputs" -type f -name '*-unsigned.hap' 2>/dev/null | sort | head -n 1 || true)"
  ohos_signed_hap="$(find "$HARMONY_DIR/entry/build/openharmony/outputs" -type f -name '*signed.hap' ! -name '*-unsigned.hap' 2>/dev/null | sort | head -n 1 || true)"

  local ok=1
  if [ -z "$default_hap" ]; then
    echo "ERROR: HarmonyOS NEXT default .hap not found under harmony/entry/build/default/outputs" >&2
    ok=0
  else
    inspect_hap "$default_hap" || ok=0
  fi

  if [ -z "$ohos_unsigned_hap" ]; then
    echo "ERROR: OpenHarmony unsigned .hap not found under harmony/entry/build/openharmony/outputs" >&2
    ok=0
  else
    inspect_hap "$ohos_unsigned_hap" || ok=0
  fi

  if [ -z "$ohos_signed_hap" ]; then
    echo "ERROR: OpenHarmony signed .hap not found under harmony/entry/build/openharmony/outputs" >&2
    ok=0
  else
    inspect_hap "$ohos_signed_hap" || ok=0
  fi

  [ "$ok" -eq 1 ]
}

gate_shell_syntax() {
  local ok=1
  local count=0
  while IFS= read -r -d '' sh_file; do
    count=$((count + 1))
    if bash -n "$sh_file"; then
      echo "    bash -n OK: ${sh_file#"$REPO_ROOT/"}"
    else
      echo "    bash -n FAIL: ${sh_file#"$REPO_ROOT/"}" >&2
      ok=0
    fi
  done < <(find "$REPO_ROOT/scripts" "$REPO_ROOT/pc-server" -type f -name '*.sh' -print0 2>/dev/null | sort -z)

  if [ "$count" -eq 0 ]; then
    echo "ERROR: No .sh files found under scripts/ or pc-server/" >&2
    return 1
  fi
  echo "    Validated $count shell scripts."
  [ "$ok" -eq 1 ]
}

# Execute all verification gates
run_gate "1. Fedora Native & HarmonyOS Toolchain" gate_toolchain
run_gate "2. Bridge Typecheck & Vitest Unit Tests" gate_bridge_tests
run_gate "3. Web Bundle Build & rawfile/web Assets" gate_web_build
run_gate "4. ArkTS Static Analysis (codelinter)" gate_codelinter
run_gate "5. Dual-Target HAP Build & OHOS Signing" gate_build_and_sign_haps
run_gate "6. HAP Archive Integrity (unzip -l)" gate_hap_archive_integrity
run_gate "7. Shell Script Syntax Validation (bash -n)" gate_shell_syntax

echo ""
echo "========================================================================"
echo "                    VERIFICATION SUMMARY TABLE                          "
echo "========================================================================"
printf "%-50s | %s\n" "Gate" "Result"
printf "%-50s-+-%s\n" "--------------------------------------------------" "------"
for i in "${!GATE_NAMES[@]}"; do
  printf "%-50s | %s\n" "${GATE_NAMES[$i]}" "${GATE_RESULTS[$i]}"
done
echo "========================================================================"

if [ "$OVERALL_FAIL" -ne 0 ]; then
  echo "RESULT: FAILED — one or more verification gates did not pass." >&2
  exit 1
fi

echo "RESULT: ALL GATES PASSED!"
