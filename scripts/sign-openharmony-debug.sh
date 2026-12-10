#!/usr/bin/env bash
set -euo pipefail

# Generates a reusable local OpenHarmony debug PKI (ECC NIST-P-256) in harmony/signing/debug-certs/
# and signs the compiled OpenHarmony unsigned .hap into entry-openharmony-signed.hap using
# OpenHarmony's official hap-sign-tool.jar under Temurin JDK 17.
#
# Usage:
#   ./scripts/sign-openharmony-debug.sh [--in <unsigned.hap>] [--out <signed.hap>] [--udid <device_udid>] [--force]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
HARMONY_DIR="$REPO_ROOT/harmony"
CERT_DIR="$HARMONY_DIR/signing/debug-certs"

BUNDLE_NAME="${T3_OHOS_BUNDLE_NAME:-dev.t3code.harmonyos}"
KEYSTORE_PWD="${T3_OHOS_DEBUG_KEYSTORE_PWD:-T3CodeDebug123!}"
KEY_PWD="${T3_OHOS_DEBUG_KEY_PWD:-T3CodeDebug123!}"
DEBUG_UDID="${OHOS_DEBUG_UDID:-0000000000000000000000000000000000000000000000000000000000000000}"

INPUT_HAP=""
OUTPUT_HAP=""
FORCE_REGEN=0

while [ $# -gt 0 ]; do
  case "$1" in
    --in)
      INPUT_HAP="${2:-}"
      shift 2
      ;;
    --out)
      OUTPUT_HAP="${2:-}"
      shift 2
      ;;
    --udid)
      DEBUG_UDID="${2:-}"
      shift 2
      ;;
    --force)
      FORCE_REGEN=1
      shift
      ;;
    -h|--help)
      cat <<'EOF'
Usage: ./scripts/sign-openharmony-debug.sh [options]

Options:
  --in <path>      Path to unsigned OpenHarmony .hap (auto-detected if omitted)
  --out <path>     Path to output signed .hap (default: <out_dir>/entry-openharmony-signed.hap)
  --udid <udid>    Optional OpenHarmony debug device UDID to embed in debug-profile.p7b
  --force          Regenerate local debug PKI certificates even if they already exist
  -h, --help       Show this help message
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

JAVA_BIN="${JAVA_HOME:-}/bin/java"
if [ ! -x "$JAVA_BIN" ]; then
  echo "ERROR: Temurin JDK 17 not found at $JAVA_BIN. Run ./scripts/setup-toolchain.sh first." >&2
  exit 1
fi

HAP_SIGN_TOOL="$DEVECO_SDK_HOME/default/openharmony/toolchains/lib/hap-sign-tool.jar"
if [ ! -f "$HAP_SIGN_TOOL" ]; then
  echo "ERROR: hap-sign-tool.jar not found at $HAP_SIGN_TOOL." >&2
  echo "Run ./scripts/setup-toolchain.sh to install HarmonyOS Command Line Tools." >&2
  exit 1
fi

# Resolve input unsigned OpenHarmony .hap
if [ -z "$INPUT_HAP" ]; then
  for candidate in \
    "$HARMONY_DIR/entry/build/openharmony/outputs/default/entry-default-unsigned.hap" \
    "$HARMONY_DIR/entry/build/openharmony/outputs/default/entry-openharmony-unsigned.hap"; do
    if [ -f "$candidate" ]; then
      INPUT_HAP="$candidate"
      break
    fi
  done
  if [ -z "$INPUT_HAP" ] && [ -d "$HARMONY_DIR/entry/build/openharmony/outputs" ]; then
    INPUT_HAP="$(find "$HARMONY_DIR/entry/build/openharmony/outputs" -type f -name '*-unsigned.hap' | sort | head -n 1 || true)"
  fi
fi

if [ -z "$INPUT_HAP" ] || [ ! -f "$INPUT_HAP" ]; then
  echo "ERROR: Unsigned OpenHarmony .hap not found. Build it first via:" >&2
  echo "  ./scripts/build-hap.sh openharmony" >&2
  exit 1
fi

if [ -z "$OUTPUT_HAP" ]; then
  OUTPUT_HAP="$(dirname "$INPUT_HAP")/entry-openharmony-signed.hap"
fi

# PKI paths inside harmony/signing/debug-certs/
KEYSTORE_FILE="$CERT_DIR/debug.p12"
ROOT_CA_CER="$CERT_DIR/rootCA.cer"
APP_SUB_CA_CER="$CERT_DIR/appSubCA.cer"
PROFILE_SUB_CA_CER="$CERT_DIR/profileSubCA.cer"
APP_CERT_CER="$CERT_DIR/debug-app-cert.cer"
PROFILE_CERT_CER="$CERT_DIR/debug-profile-cert.cer"
UNSIGNED_PROFILE_JSON="$CERT_DIR/unsigned-debug-profile.json"
SIGNED_PROFILE_P7B="$CERT_DIR/debug-profile.p7b"

ROOT_CA_ALIAS="t3code-debug-root-ca"
APP_SUB_CA_ALIAS="t3code-debug-app-sub-ca"
PROFILE_SUB_CA_ALIAS="t3code-debug-profile-sub-ca"
APP_KEY_ALIAS="t3code-debug-app-key"
PROFILE_KEY_ALIAS="t3code-debug-profile-key"

ROOT_CA_DN="C=CN,O=T3CodeHarmonyOS,OU=OpenHarmonyDebug,CN=T3Code OpenHarmony Debug Root CA"
APP_SUB_CA_DN="C=CN,O=T3CodeHarmonyOS,OU=OpenHarmonyDebug,CN=T3Code OpenHarmony Application Sub CA"
PROFILE_SUB_CA_DN="C=CN,O=T3CodeHarmonyOS,OU=OpenHarmonyDebug,CN=T3Code OpenHarmony Profile Sub CA"
APP_CERT_DN="C=CN,O=T3CodeHarmonyOS,OU=OpenHarmonyDebug,CN=T3Code Debug Application"
PROFILE_CERT_DN="C=CN,O=T3CodeHarmonyOS,OU=OpenHarmonyDebug,CN=T3Code Debug Profile Release"

run_sign_tool() {
  "$JAVA_BIN" -jar "$HAP_SIGN_TOOL" "$@"
}

if [ "$FORCE_REGEN" -eq 1 ]; then
  echo "==> --force specified; cleaning existing debug PKI in $CERT_DIR..."
  rm -rf "$CERT_DIR"
fi

mkdir -p "$CERT_DIR"

if [ ! -f "$KEYSTORE_FILE" ] || [ ! -f "$ROOT_CA_CER" ] || [ ! -f "$APP_CERT_CER" ] || [ ! -f "$SIGNED_PROFILE_P7B" ]; then
  echo "==> Generating local OpenHarmony debug PKI in $CERT_DIR (bundle: $BUNDLE_NAME)..."
  rm -f "$KEYSTORE_FILE" "$ROOT_CA_CER" "$APP_SUB_CA_CER" "$PROFILE_SUB_CA_CER" \
        "$APP_CERT_CER" "$PROFILE_CERT_CER" "$UNSIGNED_PROFILE_JSON" "$SIGNED_PROFILE_P7B"

  # 1. Generate ECC NIST-P-256 keypairs in debug.p12
  echo "    [1/6] Generating ECC NIST-P-256 keypairs..."
  for alias in "$ROOT_CA_ALIAS" "$APP_SUB_CA_ALIAS" "$PROFILE_SUB_CA_ALIAS" "$APP_KEY_ALIAS" "$PROFILE_KEY_ALIAS"; do
    run_sign_tool generate-keypair \
      -keyAlias "$alias" \
      -keyAlg "ECC" \
      -keySize "NIST-P-256" \
      -keystoreFile "$KEYSTORE_FILE" \
      -keystorePwd "$KEYSTORE_PWD" \
      -keyPwd "$KEY_PWD"
  done

  # 2. Generate Root CA
  echo "    [2/6] Generating Root CA ($ROOT_CA_CER)..."
  run_sign_tool generate-ca \
    -keyAlias "$ROOT_CA_ALIAS" \
    -keyAlg "ECC" \
    -keySize "NIST-P-256" \
    -subject "$ROOT_CA_DN" \
    -validity "3650" \
    -signAlg "SHA256withECDSA" \
    -basicConstraintsPathLen "1" \
    -keystoreFile "$KEYSTORE_FILE" \
    -keystorePwd "$KEYSTORE_PWD" \
    -keyPwd "$KEY_PWD" \
    -outFile "$ROOT_CA_CER"

  # 3. Generate Application & Profile Sub-CAs signed by Root CA
  echo "    [3/6] Generating Application and Profile Sub-CAs..."
  run_sign_tool generate-ca \
    -keyAlias "$APP_SUB_CA_ALIAS" \
    -keyAlg "ECC" \
    -keySize "NIST-P-256" \
    -issuer "$ROOT_CA_DN" \
    -issuerKeyAlias "$ROOT_CA_ALIAS" \
    -issuerKeyPwd "$KEY_PWD" \
    -subject "$APP_SUB_CA_DN" \
    -validity "3650" \
    -signAlg "SHA256withECDSA" \
    -basicConstraintsPathLen "0" \
    -keystoreFile "$KEYSTORE_FILE" \
    -keystorePwd "$KEYSTORE_PWD" \
    -keyPwd "$KEY_PWD" \
    -outFile "$APP_SUB_CA_CER"

  run_sign_tool generate-ca \
    -keyAlias "$PROFILE_SUB_CA_ALIAS" \
    -keyAlg "ECC" \
    -keySize "NIST-P-256" \
    -issuer "$ROOT_CA_DN" \
    -issuerKeyAlias "$ROOT_CA_ALIAS" \
    -issuerKeyPwd "$KEY_PWD" \
    -subject "$PROFILE_SUB_CA_DN" \
    -validity "3650" \
    -signAlg "SHA256withECDSA" \
    -basicConstraintsPathLen "0" \
    -keystoreFile "$KEYSTORE_FILE" \
    -keystorePwd "$KEYSTORE_PWD" \
    -keyPwd "$KEY_PWD" \
    -outFile "$PROFILE_SUB_CA_CER"

  # 4. Generate App Signing Certificate Chain and Profile Signing Certificate Chain
  echo "    [4/6] Generating App Cert ($APP_CERT_CER) and Profile Cert ($PROFILE_CERT_CER)..."
  run_sign_tool generate-app-cert \
    -keyAlias "$APP_KEY_ALIAS" \
    -keyPwd "$KEY_PWD" \
    -issuer "$APP_SUB_CA_DN" \
    -issuerKeyAlias "$APP_SUB_CA_ALIAS" \
    -issuerKeyPwd "$KEY_PWD" \
    -subject "$APP_CERT_DN" \
    -validity "3650" \
    -signAlg "SHA256withECDSA" \
    -keystoreFile "$KEYSTORE_FILE" \
    -keystorePwd "$KEYSTORE_PWD" \
    -subCaCertFile "$APP_SUB_CA_CER" \
    -rootCaCertFile "$ROOT_CA_CER" \
    -outForm "certChain" \
    -outFile "$APP_CERT_CER"

  run_sign_tool generate-profile-cert \
    -keyAlias "$PROFILE_KEY_ALIAS" \
    -keyPwd "$KEY_PWD" \
    -issuer "$PROFILE_SUB_CA_DN" \
    -issuerKeyAlias "$PROFILE_SUB_CA_ALIAS" \
    -issuerKeyPwd "$KEY_PWD" \
    -subject "$PROFILE_CERT_DN" \
    -validity "3650" \
    -signAlg "SHA256withECDSA" \
    -keystoreFile "$KEYSTORE_FILE" \
    -keystorePwd "$KEYSTORE_PWD" \
    -subCaCertFile "$PROFILE_SUB_CA_CER" \
    -rootCaCertFile "$ROOT_CA_CER" \
    -outForm "certChain" \
    -outFile "$PROFILE_CERT_CER"

  # 5. Build unsigned debug provisioning profile JSON embedding the leaf app certificate
  echo "    [5/6] Building unsigned debug provisioning profile ($UNSIGNED_PROFILE_JSON)..."
  python3 - "$APP_CERT_CER" "$UNSIGNED_PROFILE_JSON" "$BUNDLE_NAME" "$DEBUG_UDID" <<'PY'
import json
import pathlib
import re
import sys
import time
import uuid

app_cert_path = pathlib.Path(sys.argv[1])
out_json_path = pathlib.Path(sys.argv[2])
bundle_name = sys.argv[3]
debug_udid = sys.argv[4]

pem_text = app_cert_path.read_text(encoding="utf-8")
certs = re.findall(
    r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----",
    pem_text,
    flags=re.DOTALL,
)
if not certs:
    print(f"ERROR: No PEM certificate block found in {app_cert_path}", file=sys.stderr)
    sys.exit(1)

leaf_cert = certs[0].strip() + "\n"
now_ts = int(time.time())
valid_to_ts = now_ts + 3650 * 24 * 3600

profile = {
    "version-name": "1.0.0",
    "version-code": 1,
    "uuid": str(uuid.uuid4()),
    "type": "debug",
    "validity": {
        "not-before": now_ts,
        "not-after": valid_to_ts,
    },
    "bundle-info": {
        "developer-id": "T3CodeHarmonyOSDebug",
        "development-certificate": leaf_cert,
        "bundle-name": bundle_name,
        "apl": "normal",
        "app-feature": "hos_normal_app",
    },
    "acls": {
        "allowed-acls": [],
    },
    "permissions": {
        "restricted-permissions": [],
    },
    "debug-info": {
        "device-id-type": "udid",
        "device-ids": [debug_udid],
    },
    "issuer": "t3code-openharmony-local-debug-ca",
}

out_json_path.write_text(json.dumps(profile, indent=2) + "\n", encoding="utf-8")
PY

  # 6. Sign provisioning profile into debug-profile.p7b
  echo "    [6/6] Signing provisioning profile ($SIGNED_PROFILE_P7B)..."
  run_sign_tool sign-profile \
    -mode "localSign" \
    -keyAlias "$PROFILE_KEY_ALIAS" \
    -keyPwd "$KEY_PWD" \
    -keystoreFile "$KEYSTORE_FILE" \
    -keystorePwd "$KEYSTORE_PWD" \
    -profileCertFile "$PROFILE_CERT_CER" \
    -signAlg "SHA256withECDSA" \
    -inFile "$UNSIGNED_PROFILE_JSON" \
    -outFile "$SIGNED_PROFILE_P7B"
else
  echo "==> Reusing existing OpenHarmony debug PKI in $CERT_DIR."
fi

echo "==> Signing OpenHarmony HAP..."
echo "    Input  : $INPUT_HAP"
echo "    Output : $OUTPUT_HAP"
run_sign_tool sign-app \
  -mode "localSign" \
  -keyAlias "$APP_KEY_ALIAS" \
  -keyPwd "$KEY_PWD" \
  -appCertFile "$APP_CERT_CER" \
  -profileFile "$SIGNED_PROFILE_P7B" \
  -keystoreFile "$KEYSTORE_FILE" \
  -keystorePwd "$KEYSTORE_PWD" \
  -signAlg "SHA256withECDSA" \
  -inFile "$INPUT_HAP" \
  -outFile "$OUTPUT_HAP"

if [ ! -f "$OUTPUT_HAP" ]; then
  echo "ERROR: Signed .hap was not created at $OUTPUT_HAP" >&2
  exit 1
fi

echo "==> Verifying signed HAP signature..."
VERIFY_DIR="$(mktemp -d)"
trap 'rm -rf "$VERIFY_DIR"' EXIT
run_sign_tool verify-app \
  -inFile "$OUTPUT_HAP" \
  -outCertChain "$VERIFY_DIR/cert-chain.cer" \
  -outProfile "$VERIFY_DIR/profile.p7b"

HR_SIZE="$(du -h "$OUTPUT_HAP" | awk '{print $1}')"
BYTE_SIZE="$(wc -c < "$OUTPUT_HAP")"
echo ""
echo "==> OpenHarmony Debug Signing Summary:"
echo "    Signed HAP : $OUTPUT_HAP ($HR_SIZE, $BYTE_SIZE bytes)"
echo "    Bundle     : $BUNDLE_NAME"
echo "    PKI Dir    : $CERT_DIR"
echo "==> OpenHarmony debug signing completed successfully!"
