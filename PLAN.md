# T3 Code 移植到 HarmonyOS 平台实施方案 (`PLAN.md`)

> 状态：已批准并执行中（Fedora Linux 44 原生环境全自动无头构建与交付）

## 1. 核心目标

将开源 AI 编程代理控制平面 **T3 Code**（`https://github.com/pingdotgg/t3code`）移植到 **HarmonyOS（HarmonyOS NEXT 手机/折叠屏/平板、HarmonyOS PC 2-in-1 及 OpenHarmony）** 平台，交付：

1. **统一多端鸿蒙应用 `.hap`**（`deviceTypes: ["phone", "tablet", "2in1"]`，通过 `build-profile.json5` 双 `products` 同时产出 `HarmonyOS` 与 `OpenHarmony` 构建产物）。
2. **零侵入上游解耦架构**：基于 ArkTS + `@kit.ArkWeb` (`WebSchemeHandler` 虚拟安全源 `https://t3code.local`) 离线托管上游 `apps/web`（Hosted Static Mode），配合独立命名空间 `window.t3HarmonyBridge` 与 `harmony-bridge.js` 运行时垫片桥接系统原生能力。
3. **HarmonyOS PC (2-in-1) 桌面与本地服务端协同方案**：提供 2-in-1 自由窗口与快捷键适配、DevBox / Termony 一键运行标准 `t3` Server 套件以及实验性 `ohos-hnp` 原生打包清单与技术边界分析。
4. **Fedora Linux 44 100% 无头一键构建与验证流水线**：自动安装 Temurin JDK 17 + HarmonyOS Command Line Tools 6.0.0.858（API 20），覆盖前端构建、Vitest 单测、`codelinter`、`hvigorw` 双目标编译、OpenHarmony 调试自签名及 `hdc` 部署。

---

## 2. 上游架构与社区调研结论

### 2.1 上游 `pingdotgg/t3code` 现状
- **`apps/web` (`@t3tools/web`)**：React 19 + Vite (`vite-plus`/Rolldown) + TanStack Router + Tailwind v4 + TipTap + `@pierre/diffs` + `libghostty-vt` WASM + `@t3tools/client-runtime`。已原生内置 `viewport-fit=cover`、`isHostedStaticApp()` 与 `/pair?host=...&token=...` 配对流程，无 `window.desktopBridge` 时自动降级至标准 Web API。
- **`apps/server` (`t3`)**：Node.js (`dist/bin.mjs`) + `@effect/platform-node` + HTTP/WS RPC + SQLite + `node-pty` + `ffi-rs` + `koffi` + Git/worktree + 多 CLI 代理调度。
- **`apps/desktop`**：Electron **44.10.1** + `@clerk/electron` + `@napi-rs/keyring` + `dbus-next` + `ffi-rs` + `preload.ts`。
- **`apps/mobile` & `apps/mobile-nitro`**：分别绑定 **13 个 Expo Swift/Kotlin 原生模块**与 **8 个 Nitro UI 原生模块**（无鸿蒙渲染后端）。

### 2.2 架构选型矩阵

| 维度 | 选定方案 | 放弃的备选及原因 |
| :--- | :--- | :--- |
| **移动端 / 平板客户端** | ArkTS + `ArkWeb`（`WebSchemeHandler` `https://t3code.local`） | 放弃 RNOH（重写 13 个原生模块维护成本过高）；放弃 Capacitor/Cordova（无官方 HarmonyOS NEXT 支持） |
| **HarmonyOS PC 客户端** | 同包 2-in-1 形态 `.hap`（自由多窗口 + 键鼠快捷键 + `127.0.0.1` 预设） | 放弃 `openharmony-sig/electron`（仅到 Electron 34 vs 上游 44.10.1，且受 musl `.node` 插件与 PC 沙箱限制）；放弃实验性 `tauri-ohos` |
| **HarmonyOS PC 本地服务端** | 主推 DevBox (Linux VM) / Termony 伴侣脚本；辅以实验性 `ohos-hnp` 清单 | 商用鸿蒙 PC 强制全链 ELF 签名 + 严格 `W^X`（Node 被迫 `--jitless`）+ 应用沙箱限制随意 `fork/exec` 未签名第三方 CLI |
| **Fedora 44 无头构建工具链** | Eclipse Temurin JDK 17（Adoptium API）+ HarmonyOS CLI Tools 6.0.0.858（`ErBWs/ohos-sdk` SHA-256 校验，HF 备用源） | Fedora 44 DNF 已移除 JDK 17（仅 OpenJDK 25+）；华为官方下载页需登录授权（无头 `curl` 返回 403） |

---

## 3. 关键技术适配设计

1. **`WebSchemeHandler` 虚拟 HTTPS 安全源 (`https://t3code.local`)**：
   - 在 `Web.onControllerAttached` 注册拦截器，仅处理 `t3code.local`，其他真实 `https://` 请求直接 `return false` 透传；
   - 映射至 `rawfile/web/`，补齐严格 MIME（`.js`/`.mjs` → `application/javascript`，`.wasm` → `application/wasm` 等），防御路径穿越，无扩展名/缺失路径回退至 `index.html`。
2. **局域网 / Tailscale 混合内容与受控自签名 TLS**：
   - `<Web>` 启用 `.mixedMode(MixedMode.All)`，`network_config.json` 启用 `cleartextTrafficPermitted: true` 与用户 CA 信任；
   - `.onSslErrorEvent` 仅放行用户显式加入信任白名单的服务器主机，默认 `handleCancel()`。
3. **原生系统能力 JSBridge (`window.t3HarmonyBridge` + `harmony-bridge.js`)**：
   - 保留 `window.desktopBridge === undefined` 以维持 `apps/web` 标准托管模式，避免误入 Electron 专属分支；
   - 剪贴板：写操作直接走 `@kit.BasicServicesKit` `pasteboard.setData()`；读操作在原生 Server Hub 中使用 ArkUI **`PasteButton`** 安全控件零权限粘贴；
   - 文件/图片选择：`onShowFileSelector` 自动分流 `PhotoViewPicker` / `DocumentViewPicker(context)`，并在取消或异常分支**确保调用 `handleFileList([])`** 防止挂起；
   - 通知：`@kit.NotificationKit` `notificationManager` + `wantAgent` 点击拉起应用；
   - 沉浸式与键盘：`setWindowLayoutFullScreen(true)` + `KeyboardAvoidMode.RESIZE`（`expandSafeArea` 仅包含 `SafeAreaType.SYSTEM`）+ 动态注入 `--t3-safe-*` / `--t3-keyboard-height`；
   - 深色模式：`COLOR_MODE_NOT_SET` + `WebDarkMode.Auto` + `forceDarkAccess(false)`；
   - 深链与保活：`launchType: "singleton"`、`t3code://` URI 捕获（`onCreate`/`onNewWant`）、后台 `requestSuspendDelay` 短时宽限期及切回前台触发即时重连。

---

## 4. 分阶段里程碑与验收标准

- **Milestone 1（核心必达）**：
  - 完成 Fedora 44 工具链安装脚本、上游 `apps/web` 生产构建、`packages/harmony-bridge` 协议/垫片与 Vitest 单测；
  - 完成 `harmony/` Stage 模型工程与原生 Server Hub，在 Fedora 44 上真实通过 `codelinter` 与 `hvigorw` 双目标编译，产出 `entry-default-unsigned.hap`、`entry-openharmony-unsigned.hap` 及自签名 `entry-openharmony-signed.hap`，并通过 `.hap` 内容完整性校验。
- **Milestone 2（PC 适配与交付闭环）**：
  - 完善 2-in-1 桌面交互与快捷键、`pc-server/`（DevBox / Termony / 实验性 HNP）套件、一键构建/校验/部署脚本；
  - 交付完整 `README.md`、`PORTING_REPORT.md` 与 `DONE.md`。
