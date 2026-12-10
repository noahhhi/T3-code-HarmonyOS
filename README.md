# T3 Code for HarmonyOS (`t3code-harmonyos`)

将开源 AI 编程代理控制平面 **[T3 Code](https://github.com/pingdotgg/t3code)** 移植到 **HarmonyOS（HarmonyOS NEXT 手机/折叠屏/平板、HarmonyOS PC 2-in-1 及 OpenHarmony）** 平台的完整工程、原生桥接层、鸿蒙 PC 本地服务端伴侣套件与 Fedora Linux 44 无头自动化构建流水线。

---

## 核心特性

- **统一多端 `.hap` 架构**：单套 ArkTS Stage 模型源码通过 `build-profile.json5` 双 `products` 同步产出：
  - **HarmonyOS NEXT**（`product=default`，`compatibleSdkVersion: "5.0.0(12)"`，`deviceTypes: ["phone", "tablet", "2in1"]`）
  - **OpenHarmony**（`product=openharmony`，`compatibleSdkVersion: 12`，通过 `entry/hvigorfile.ts` 自动映射为 `["default", "tablet", "2in1"]`）
- **零侵入上游复用（Hosted Static Mode）**：
  - 上游 `upstream/t3code`（`pingdotgg/t3code`）**零源码修改**，随时可平滑拉取上游最新提交。
  - 通过 `@kit.ArkWeb` 的 **`WebSchemeHandler`** 在虚拟安全源 `https://t3code.local` 离线托管 `apps/web/dist`（完整支持 ES Modules、`crypto.subtle`、History API SPA 路由回退、`libghostty-vt` WASM 终端、PDF.js、`@pierre/diffs` 代码 Diff、多代理对话与 T3 Connect 配对），其他真实 `https://` 请求零开销透传。
- **原生系统能力 JSBridge (`window.t3HarmonyBridge` + `harmony-bridge.js`)**：
  - 严格保留 `window.desktopBridge === undefined` 以维持上游 `apps/web` 标准托管模式，避免误入 Electron 专属路径。
  - 桥接剪贴板写入（`@kit.BasicServicesKit` `pasteboard`）、**ArkUI `PasteButton` 零权限剪贴板读取**（无需 ACL 受限权限 `READ_PASTEBOARD`）、文件/图片选择器（`DocumentViewPicker` / `PhotoViewPicker`）、本地通知与点击拉起（`@kit.NotificationKit` + `wantAgent`）、外链跳转系统浏览器、深浅色模式自动同步、沉浸式安全区与 `KeyboardAvoidMode.RESIZE` 软键盘避让、`t3code://` 深链配对以及后台 `requestSuspendDelay` 保活与切回前台即时重连。
- **内置原生 Server Hub & 安全加固**：
  - 支持保存/切换多台 T3 Server（本地 PC/DevBox `127.0.0.1:3773`、局域网 LAN、Tailscale `100.x.x.x`、远端 HTTPS/Relay）、在线 HTTP 延迟探测、**内置离线托管模式 / 直连远端页面模式**切换、按主机粒度的受控自签名 TLS 信任白名单。
  - 全链路安全防护：`onLoadIntercept` 阻止第三方外链劫持顶层 WebView、`T3WebBridge` 来源校验阻止跨源访问敏感令牌、`T3SchemeHandler` 防御双编码路径穿越与 userinfo 伪造。
- **HarmonyOS PC (2-in-1) 完整协同**：
  - 2-in-1 自由多窗口自适应与物理键盘快捷键（`Ctrl/Meta+,` 打开/关闭 Server Hub、`Ctrl/Meta+R` / `F5` 刷新）。
  - 配套 `pc-server/` 套件：一键在 **DevBox (Linux VM)**、**Termony** 或远程 Linux/WSL2 上启动标准 `t3` Server（自动输出 `t3code://pair?...` 与 `T3CODE_DEV_ALLOWED_ORIGINS="https://t3code.local"`），并附带实验性 `ohos-hnp` 原生打包清单与架构边界说明。

---

## 目录结构

```text
t3code-harmonyos/
├── PLAN.md                         # 审批通过的移植规划文档
├── PORTING_REPORT.md               # 详细技术报告、架构决策与验证指标
├── DONE.md                         # 交付验收清单
├── package.json                    # 根工作区编排脚本
├── pnpm-workspace.yaml             # 隔离根工作区为 packages/*
├── upstream/t3code/                # pingdotgg/t3code submodule（零修改）
├── packages/harmony-bridge/        # @t3code-harmony/bridge 共享协议、路由与 Web 垫片 + Vitest 单测
├── harmony/                        # Stage 模型 HarmonyOS / OpenHarmony ArkTS 工程
│   ├── AppScope/                   # 应用标识 (dev.t3code.harmonyos) 与图标资源
│   ├── build-profile.json5         # default (HarmonyOS) + openharmony 双产品配置
│   ├── code-linter.json5           # ArkTS 静态检查规则
│   └── entry/                      # EntryAbility + ArkWeb 容器 + Server Hub + 原生服务
├── pc-server/                      # HarmonyOS PC 本地服务端套件
│   ├── devbox-runner/              # DevBox / Linux VM / WSL2 一键启动 t3 Server
│   ├── termony-runner/             # Termony ARM64 子系统安装与启动脚本
│   └── ohos-hnp/                   # 实验性 HNP 清单与交叉编译指南
└── scripts/                        # Fedora Linux 44 全自动无头工具链与构建验证脚本
    ├── setup-toolchain.sh          # 自动下载校验 Temurin JDK 17 + HarmonyOS CLI Tools 6.0.0.858
    ├── env.sh                      # 隔离导出 JAVA_HOME / NODE_HOME / DEVECO_SDK_HOME / OHOS_BASE_SDK_HOME
    ├── build-web.sh                # 构建 @t3code-harmony/bridge 与 upstream apps/web 并注入 rawfile/web/
    ├── build-hap.sh                # 无头编译 HarmonyOS 与 OpenHarmony 双目标 .hap
    ├── sign-openharmony-debug.sh   # 无头生成 OpenHarmony 调试证书并签出可直接安装的 .hap
    ├── verify-all.sh               # 7 关卡端到端自动化验收流水线
    └── deploy-hdc.sh               # WSL2 / Linux 一键 hdc 推送安装与拉起应用
```

---

## 快速开始（Fedora Linux 44 原生环境）

> **注意**：所有构建均在原生 Linux 环境下运行，请勿使用 `/mnt/c/...` 下的 Windows Node/npm。

### 1. 安装无头构建工具链（仅首次执行）

Fedora 44 默认提供 OpenJDK 25（已移除 `java-17-openjdk`），脚本会自动下载并校验 **Eclipse Temurin JDK 17** 与 **HarmonyOS Command Line Tools 6.0.0.858 (API 20)** 至 `~/.local/share/t3code-harmonyos-toolchain`（可通过 `T3_OHOS_TOOLCHAIN_DIR` 覆盖）：

```bash
./scripts/setup-toolchain.sh
```

### 2. 一键全链路构建、签名与验收

```bash
./scripts/verify-all.sh
```

执行完成后，将产出以下可直接使用/分发的构建产物：

| 产物路径 | 目标平台 | 说明 |
| :--- | :--- | :--- |
| `harmony/entry/build/default/outputs/default/entry-default-unsigned.hap` | **HarmonyOS NEXT 5.0+**（Phone / Tablet / PC 2-in-1） | 未签名 HAP；可在 DevEco Studio 或导入 AGC 证书后签名安装到真机 |
| `harmony/entry/build/openharmony/outputs/default/entry-default-unsigned.hap` | **OpenHarmony 5.0+** | 未签名 HAP |
| `harmony/entry/build/openharmony/outputs/default/entry-openharmony-signed.hap` | **OpenHarmony 5.0+ 设备 / 模拟器** | 已由 `hap-sign-tool.jar` 完成本地调试签名并验签通过，可直接 `hdc` 安装 |

### 3. 分步命令参考

```bash
# 仅跑桥接层类型检查与 Vitest 单测
pnpm --filter @t3code-harmony/bridge typecheck
pnpm --filter @t3code-harmony/bridge test

# 仅构建前端资源并打入 harmony/entry/src/main/resources/rawfile/web/
./scripts/build-web.sh

# 仅编译特定目标 .hap（可选 harmonyos | openharmony | all）
./scripts/build-hap.sh harmonyos
./scripts/build-hap.sh openharmony

# OpenHarmony 调试签名
./scripts/sign-openharmony-debug.sh
```

---

## 启动 T3 Server 并连接鸿蒙设备

### 方式 A：在 HarmonyOS PC DevBox / Linux 工作站 / WSL2 启动服务端

```bash
# 仅本机回环（HarmonyOS PC DevBox -> 同机 2-in-1 客户端连接 127.0.0.1:3773）
./pc-server/devbox-runner/start-t3-server.sh

# 局域网 / Tailscale 远程访问（手机/平板/折叠屏跨设备连接，自动生成配对 Token 与 t3code:// 链接）
./pc-server/devbox-runner/start-t3-server.sh --lan --generate-token
```

### 方式 B：在 HarmonyOS PC Termony 子系统中启动

```bash
./pc-server/termony-runner/setup-termony-t3.sh --start
```

详见 [pc-server/README.md](pc-server/README.md)（包含 HarmonyOS PC 沙箱/W^X/ELF 签名技术分析与实验性 HNP 方案）。

---

## 真机与模拟器部署指南

### 1. OpenHarmony 设备 / 开源模拟器（直接安装自签名包）

```bash
# 通过 Wi-Fi 无线调试或 WSL2 连接到 Windows DevEco / OpenHarmony 模拟器
./scripts/deploy-hdc.sh --target 192.168.1.50:5555

# 或自动使用已连接的 hdc 目标
./scripts/deploy-hdc.sh
```

> **WSL2 连接 Windows 模拟器提示**：在 `C:\Users\<用户名>\.wslconfig` 中开启 `networkingMode=mirrored` 后，即可在 Fedora WSL2 中直接 `hdc tconn 127.0.0.1:<端口>` 连接 Windows 侧模拟器。

### 2. 商用 HarmonyOS NEXT 手机 / 平板 / 鸿蒙 PC 签名安装

商用 HarmonyOS NEXT 真机要求使用 AppGallery Connect (AGC) 签发并绑定设备 UDID 的调试证书（`.p12` / `.cer` / `.p7b`）：

1. 在 DevEco Studio 打开 `harmony/` 目录，点击 **File → Project Structure → Signing Configs** 登录华为开发者账号并勾选 **Automatically generate signature**；
2. 点击 Run 直接部署到真机，或将自动生成的 `.p12`/`.cer`/`.p7b` 写入 `harmony/build-profile.json5` 的 `signingConfigs` 后，在 Fedora Linux 下运行 `./scripts/build-hap.sh harmonyos` 无头签出真机 `.hap`。

---

## 许可证

- 本移植层代码（`packages/harmony-bridge`、`harmony`、`pc-server`、`scripts`）遵循 **MIT License**。
- 上游 `upstream/t3code` 遵循其自身 [MIT License](upstream/t3code/LICENSE) 与商标说明。
