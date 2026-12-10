# T3 Code 移植到 HarmonyOS 平台项目指南

## 1. 核心目标
在 `noah-desktop` 的 **Fedora Linux 44 (WSL2)** 原生环境中，将开源 AI 编程代理控制平面 **T3 Code**（`https://github.com/pingdotgg/t3code`）移植到 **HarmonyOS（鸿蒙 / OpenHarmony / HarmonyOS NEXT / HarmonyOS PC）** 平台，交付可编译、可运行、文档完善的鸿蒙工程与一键构建流水线。

## 2. 运行环境与权限说明
- **操作系统**：Fedora Linux 44 (WSL2)，**所有工作必须在 Fedora 原生 Linux 环境中进行**，严禁混用 `/mnt/c/...` 下的 Windows Node/npm/Python 二进制（确保使用 `/usr/bin/node`、`/usr/bin/npm`、`pnpm`、Linux 原生工具链）。
- **硬件配置**：47 GB RAM、~760 GB 可用磁盘，支持多线程大型编译（LLVM/Rust/Node/ArkTS）。
- **包管理与权限**：
  - 已允许 **YOLO 模式**，且拥有免密 `sudo`。缺失的系统包直接用 `sudo dnf install -y ...` 安装（如 `rust`、`cargo`、`clang`、`lld`、`cmake`、`ninja-build`、`python3`、`java-17-openjdk` 等）。
  - 可在 Linux (Fedora) 下直接下载安装 OpenHarmony SDK / HarmonyOS Command Line Tools for Linux（含 `ohpm`、`hvigorw`、`hdc`、NDK/toolchains）以实现全自动无 GUI 构建 `.hap` / `.app`。
- **算力与模型额度**：
  - **GPT (`codex` CLI 位于 `~/.local/bin/codex`) 与 Neon (`agy` 自身及子代理) 额度均不限，可以无限使用**。
  - 充分利用并行子代理分别研究 T3 Code 源码、HarmonyOS 工具链、社区移植方案与代码实现，也可以调用 `codex` 进行架构审查。

## 3. 必须遵守的工作流：先 Plan + 社区调研，再具体实现
### 阶段一：Plan 模式规划与社区已有工作调研
在动手改代码之前，先彻底调研并产出 `PLAN.md`：
1. **上游 T3 Code (`pingdotgg/t3code`) 深度剖析**：
   - Clone 上游仓库，完整梳理 monorepo 结构：
     - `apps/server`（Node.js WebSocket/RPC 后端，管理本地工作区、Git/worktree、CLI Agent 进程）
     - `apps/web`（React/Vite Web 客户端）
     - `apps/desktop`（Electron 桌面壳）
     - 移动端（如有 Expo/React Native 客户端）与 `packages/*` 共享运行时/协议层。
   - 明确各模块依赖的平台原生能力（WebSocket、剪贴板、文件选择、通知、深色模式、窗口控制、本地进程/PTY、T3 Connect 远程连接等）。
2. **HarmonyOS / OpenHarmony 社区已有移植工作调研**：
   - **移动端 / 平板（HarmonyOS NEXT）路线**：
     - 调研 **ArkTS + ArkWeb 容器封装 `apps/web`**（离线打包静态资源 + JSBridge 桥接系统原生能力 + WebSocket / Tailscale / T3 Connect 远程连接 T3 Server + 键盘/安全区/状态栏适配）。
     - 若上游已有 React Native / Expo 移动端，同步评估 **`react-native-harmony` (RNOH / `openharmony-sig/ohos_react_native`)** 移植可行性与维护成本对比。
   - **桌面端（HarmonyOS PC / OpenHarmony PC）路线**：
     - 调研社区 **`openharmony-sig/electron`**（鸿蒙 PC Electron 适配进展）、**Tauri v2 OpenHarmony (`richerfu` / `tauri-ohos`)** 以及 **Node.js / Bun / Rust 交叉编译到 `aarch64-unknown-linux-ohos` / `x86_64-unknown-linux-ohos`** 的社区方案，评估如何在 HarmonyOS PC 上运行完整桌面客户端及（如可行）本地 `t3code` Server。
   - **Linux 无头构建工具链调研**：
     - 确认在 Fedora Linux 下获取并配置 OpenHarmony SDK / HarmonyOS Command Line Tools (`commandline-tools-linux`)、`ohpm`、`hvigorw` 的最佳可用方式，确保能在 Fedora 上真实编译产出 `.hap`（或对应目标构建产物）并运行静态检查/单元测试。
3. **制定 `PLAN.md`**：
   - 对比各移植路线，给出清晰的分阶段交付计划（例如：Milestone 1 完成可编译/可运行的 HarmonyOS NEXT 应用 `.hap`，支持连接本地/远程 T3 Server 与原生桥接；Milestone 2 推进 HarmonyOS PC 桌面端/服务端适配与打包脚本；完善自动化构建与测试验证）。

### 阶段二：自主实施与端到端构建验证
完成 `PLAN.md` 后，立即进入自主执行：
1. 初始化 git 仓库，按计划引入上游 `t3code`（submodule 或清晰隔离目录）并配置 Fedora 下的 Node/pnpm/OpenHarmony Linux CLI 工具链。
2. 逐步实现鸿蒙移植工程（UI 容器/原生桥接/连接管理/桌面适配/服务端兼容层等），保持代码整洁、模块化。
3. 在 Fedora 上跑通完整构建与自动化测试（前端 `apps/web` 构建、JSBridge / 协议单测、鸿蒙 `hvigorw` 编译产物验证，以及真机/模拟器部署指南）。
4. 交付一键构建脚本、完整 `README.md` 和详细的 `PORTING_REPORT.md`。
