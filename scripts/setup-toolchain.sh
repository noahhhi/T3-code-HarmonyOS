#!/usr/bin/env bash
set -euo pipefail

# Installs a 100% headless Linux CLI build toolchain for HarmonyOS NEXT / OpenHarmony on Fedora 44:
#   1. Eclipse Temurin JDK 17 (Fedora 44 DNF no longer ships OpenJDK 17, required by hvigor/hap-sign-tool)
#   2. HarmonyOS Command Line Tools 6.0.0.858 (API 20, includes hvigorw, ohpm, codelinter, hdc, Node, openharmony+hms SDKs)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLCHAIN_DIR="${T3_OHOS_TOOLCHAIN_DIR:-$HOME/.local/share/t3code-harmonyos-toolchain}"
SDK_VERSION="${T3_OHOS_CLI_VERSION:-6.0.0.858}"

mkdir -p "$TOOLCHAIN_DIR/downloads"
cd "$TOOLCHAIN_DIR"

echo "==> Toolchain directory: $TOOLCHAIN_DIR"

# 1. Install Eclipse Temurin JDK 17 if missing
if [ ! -x "$TOOLCHAIN_DIR/jdk-17/bin/java" ]; then
  echo "==> Downloading Eclipse Temurin JDK 17 (Linux x64)..."
  JDK_TAR="$TOOLCHAIN_DIR/downloads/temurin-jdk17.tar.gz"
  curl -fL --retry 3 --retry-delay 3 \
    "https://api.adoptium.net/v3/binary/latest/17/ga/linux/x64/jdk/hotspot/normal/eclipse" \
    -o "$JDK_TAR"
  rm -rf "$TOOLCHAIN_DIR/jdk-17" "$TOOLCHAIN_DIR/jdk-17.tmp"
  mkdir -p "$TOOLCHAIN_DIR/jdk-17.tmp"
  tar -xzf "$JDK_TAR" -C "$TOOLCHAIN_DIR/jdk-17.tmp" --strip-components=1
  mv "$TOOLCHAIN_DIR/jdk-17.tmp" "$TOOLCHAIN_DIR/jdk-17"
  rm -f "$JDK_TAR"
  echo "==> Installed Temurin JDK 17: $("$TOOLCHAIN_DIR/jdk-17/bin/java" -version 2>&1 | head -n 1)"
else
  echo "==> Temurin JDK 17 already installed."
fi

# 2. Install HarmonyOS Command Line Tools (with SHA-256 verification)
if [ ! -x "$TOOLCHAIN_DIR/command-line-tools/bin/hvigorw" ]; then
  echo "==> Downloading HarmonyOS Command Line Tools $SDK_VERSION (ErBWs/ohos-sdk mirror)..."
  DL_DIR="$TOOLCHAIN_DIR/downloads"
  BASE_URL="https://github.com/ErBWs/ohos-sdk/releases/download/${SDK_VERSION}"

  curl -fL --retry 3 --retry-delay 5 -C - \
    "${BASE_URL}/ohos-sdk-linux-amd64.tar.gz.aa" -o "${DL_DIR}/ohos-sdk-linux-amd64.tar.gz.aa"
  curl -fL --retry 3 --retry-delay 5 -C - \
    "${BASE_URL}/ohos-sdk-linux-amd64.tar.gz.ab" -o "${DL_DIR}/ohos-sdk-linux-amd64.tar.gz.ab"
  curl -fL --retry 3 --retry-delay 5 \
    "${BASE_URL}/ohos-sdk-linux-amd64.tar.gz.sha256" -o "${DL_DIR}/ohos-sdk-linux-amd64.tar.gz.sha256"

  echo "==> Combining and verifying SHA-256 checksum..."
  (
    cd "$DL_DIR"
    cat ohos-sdk-linux-amd64.tar.gz.aa ohos-sdk-linux-amd64.tar.gz.ab > ohos-sdk-linux-amd64.tar.gz
    sha256sum -c ohos-sdk-linux-amd64.tar.gz.sha256
  )

  echo "==> Extracting command-line-tools..."
  rm -rf "$TOOLCHAIN_DIR/command-line-tools"
  tar -xzf "${DL_DIR}/ohos-sdk-linux-amd64.tar.gz" -C "$TOOLCHAIN_DIR"

  # Normalize extracted directory name if needed
  if [ ! -d "$TOOLCHAIN_DIR/command-line-tools" ] && [ -d "$TOOLCHAIN_DIR/commandline-tools" ]; then
    mv "$TOOLCHAIN_DIR/commandline-tools" "$TOOLCHAIN_DIR/command-line-tools"
  fi

  chmod +x "$TOOLCHAIN_DIR/command-line-tools/bin/"* 2>/dev/null || true
  chmod +x "$TOOLCHAIN_DIR/command-line-tools/sdk/default/openharmony/toolchains/hdc" 2>/dev/null || true
  rm -f "${DL_DIR}/ohos-sdk-linux-amd64.tar.gz" "${DL_DIR}/ohos-sdk-linux-amd64.tar.gz.aa" "${DL_DIR}/ohos-sdk-linux-amd64.tar.gz.ab"
else
  echo "==> HarmonyOS Command Line Tools already installed."
fi

# 3. Create OpenHarmony API 20 SDK symlink view required by hvigor for runtimeOS="OpenHarmony"
mkdir -p "$TOOLCHAIN_DIR/ohos-sdk"
ln -sfn "$TOOLCHAIN_DIR/command-line-tools/sdk/default/openharmony" "$TOOLCHAIN_DIR/ohos-sdk/20"

# 4. Configure OHPM public registry
source "$SCRIPT_DIR/env.sh"
echo "==> Configuring OHPM registry..."
ohpm config set registry https://ohpm.openharmony.cn/ohpm/
ohpm config set strict_ssl true

echo "==> Toolchain verification:"
java -version 2>&1 | head -n 2
echo "hvigorw: $(hvigorw -v)"
echo "ohpm: $(ohpm -v)"
echo "codelinter: $(codelinter -v 2>&1 || true)"
echo "hdc: $(hdc -v 2>&1 || true)"
echo "==> Toolchain setup completed successfully!"
