#!/usr/bin/env bash
# Environment helper for HarmonyOS / OpenHarmony headless CLI builds on Fedora Linux 44.
# Usage: source scripts/env.sh

T3_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export T3_OHOS_TOOLCHAIN_DIR="${T3_OHOS_TOOLCHAIN_DIR:-$HOME/.local/share/t3code-harmonyos-toolchain}"

export JAVA_HOME="$T3_OHOS_TOOLCHAIN_DIR/jdk-17"
export HARMONY_CLI_HOME="$T3_OHOS_TOOLCHAIN_DIR/command-line-tools"
export NODE_HOME="$HARMONY_CLI_HOME/tool/node"
export DEVECO_SDK_HOME="$HARMONY_CLI_HOME/sdk"
export OHOS_BASE_SDK_HOME="$DEVECO_SDK_HOME"
export OHOS_NDK_HOME="$DEVECO_SDK_HOME/default/openharmony"
export HDC_HOME="$DEVECO_SDK_HOME/default/openharmony/toolchains"
export OHPM_HOME="$HARMONY_CLI_HOME/ohpm"
export HVIGOR_HOME="$HARMONY_CLI_HOME/hvigor"

# Prepend HarmonyOS toolchain binaries ONLY when sourced for OHOS builds.
# Note: apps/web builds use Fedora native /usr/bin/node (v22+) + pnpm directly.
export PATH="$HARMONY_CLI_HOME/bin:$NODE_HOME/bin:$JAVA_HOME/bin:$HDC_HOME:$PATH"
