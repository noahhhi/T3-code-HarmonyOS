# T3 Code 移植到 HarmonyOS 平台技术报告 (`PORTING_REPORT.md`)

> 报告生成时间：2026-12-11
> 构建验证环境：Fedora Linux 44 (WSL2 x86_64, `6.18.58.1-microsoft-standard-WSL2`, glibc 2.43)
> 上游基线：`pingdotgg/t3code` @ `64387ca6` (`2026-12-10`, `fix(web): preserve unpaired delimiter runs in the rich composer (#52858)`)

---

## 1. 项目总结

本项目完成了开源 AI 编程代理控制平面 **T3 Code** 向 **HarmonyOS（HarmonyOS NEXT 手机/折叠屏/平板、HarmonyOS PC 2-in-1 及 OpenHarmony）** 平台的系统化移植与全自动无头构建验证。

在 Fedora Linux 44 原生环境下，项目交付了：
- 零上游源码侵入的离线托管 Web 封装流水线（完整打包 `apps/web` + 15 个 WASM 模块，含 `libghostty-vt` 终端与 PDF.js）；
- 覆盖手机、平板、2-in-1 鸿蒙电脑的统一 Stage 模型 ArkTS 工程（支持 `HarmonyOS` 与 `OpenHarmony` 双目标编译）；
- 具备完整单元测试（33/33 通过）与跨源安全加固的 `window.t3HarmonyBridge` 原生桥接协议与运行期垫片；
- 面向 HarmonyOS PC 的 DevBox / Termony 本地服务端一键运行套件与实验性 HNP 原生打包脚手架；
- 7 关卡端到端自动化验证流水线（`./scripts/verify-all.sh` 全部 PASS）。

---

## 2. 上游架构评估与移植路线对比

### 2.1 上游 `pingdotgg/t3code` 核心事实
实测上游仓库（`64387ca6`）包含 7 个子应用与 30+ 共享包：
- **`apps/web`**：React 19 + Vite (`vite-plus`/Rolldown) + TanStack Router + Tailwind v4 + TipTap + `@pierre/diffs` + `libghostty-vt` WASM。原生具备 `isHostedStaticApp()`、`/pair?host=...&token=...` 配对机制、`viewport-fit=cover` 与浏览器级回退（`localApi.ts`）。
- **`apps/server` (`t3`)**：Node.js + `@effect/platform-node` + HTTP/WS RPC + SQLite + `node-pty` + `ffi-rs` + `koffi` + Git/worktree + 多 CLI 代理调度。
- **`apps/desktop`**：Electron **44.10.1** + `@clerk/electron` + `@napi-rs/keyring` + `dbus-next` + `ffi-rs` + `playwright-core`。
- **`apps/mobile` & `apps/mobile-nitro`**：分别强依赖 **13 个 Expo Swift/Kotlin 原生模块** 与 **8 个 Nitro UI 原生模块**（无鸿蒙后端）。

### 2.2 技术路线决策记录

| 平台场景 | 最终选型 | 放弃方案与工程依据 |
| :--- | :--- | :--- |
| **HarmonyOS NEXT 手机 / 折叠屏 / 平板** | **ArkTS + `@kit.ArkWeb` (`WebSchemeHandler` 虚拟源 `https://t3code.local`)** | 放弃 `react-native-harmony` (RNOH)：需重写上游 13 个 Swift/Kotlin 自研模块并承受高昂追更成本；放弃 Capacitor/Cordova：无 HarmonyOS NEXT 官方支持。 |
| **HarmonyOS PC (2-in-1) 客户端** | **统一 2-in-1 `.hap`（自由窗口 + 键鼠快捷键 + Server Hub）** | 放弃 `openharmony-sig/electron`：社区仅推进至 Electron 34，与上游 Electron 44.10.1 存在 10 个大版本代差，且受 musl `.node` 重编与沙箱约束；放弃 `tauri-ohos`：未合入上游且 T3 Code 无 Rust 后端。 |
| **HarmonyOS PC 本地服务端** | **主推 DevBox (Linux VM) / Termony 伴侣脚本；辅以实验性 `ohos-hnp` 清单** | 商用 HarmonyOS 5/6 PC 强制全链 ELF 签名 + 严格 `W^X`（Node.js 被迫 `--jitless` 性能下降 ~10x）+ 沙箱禁止普通 `.hap` 随意 `fork/exec` 未签名第三方 CLI（`git`/`claude`/`codex`）。DevBox/Termony 方案今日即可 100% 稳定运行完整工具链。 |

---

## 3. 核心架构与关键技术实现

### 3.1 `WebSchemeHandler` 虚拟安全源（`https://t3code.local`）
- **文件**：[T3SchemeHandler.ets](harmony/entry/src/main/ets/web/T3SchemeHandler.ets)、[urlRouting.ts](packages/harmony-bridge/src/urlRouting.ts)
- 在 `Web.onControllerAttached` 绑定 `https` 拦截器，严格校验证书与主机名：仅拦截 `https://t3code.local`（默认端口 443，剔除 `@` userinfo 防伪造），其他所有外部 `https://` 请求直接 `return false` 透传至 Chromium 原生网络栈。
- 映射 `rawfile/web/` 下的全部静态资源，覆盖 23 种严格 MIME（含 `.js`/`.mjs` → `application/javascript`、`.wasm` → `application/wasm`、`.zst` → `application/zstd`），仅对文本类 MIME 设置 `utf-8` 编码；双轮 URL 解码拦截 `%2e%2e`/`%252e%252e`/反斜杠/空字节路径穿越；无扩展名路径自动回退 `web/index.html` 支持 TanStack Router SPA 刷新。

### 3.2 原生能力桥接层（`window.t3HarmonyBridge` + `harmony-bridge.js`）
- **文件**：[protocol.ts](packages/harmony-bridge/src/protocol.ts)、[webShim.ts](packages/harmony-bridge/src/webShim.ts)、[T3WebBridge.ets](harmony/entry/src/main/ets/web/T3WebBridge.ets)
- **零侵入设计**：构建期仅向拷贝后的 `rawfile/web/index.html` 注入 `<script src="/harmony-bridge.js"></script>`，**绝不定义 `window.desktopBridge`**，确保上游 `apps/web` 维持 `isElectron === false` 与标准 Hosted Static Mode。
- **14 个桥接方法（4 同步 + 10 异步）**：
  - 同步：`getPlatformInfo`、`getSafeAreaInsets`、`getColorMode`、`openServerHub`
  - 异步：`copyText`、`openExternal`、`showNotification`、`getServerProfiles`、`saveServerProfile`、`deleteServerProfile`、`connectServerProfile`、`trustHostTls`、`getTrustedTlsHosts`、`consumePendingDeepLink`
- **系统能力适配细节**：
  - **剪贴板**：写操作走 `@kit.BasicServicesKit` `pasteboard.setData`；读操作在原生 Server Hub 内采用 ArkUI **`PasteButton`** 安全控件（高度 `40vp` 防 SecComp 裁切），无需敏感 ACL 权限 `ohos.permission.READ_PASTEBOARD`。
  - **文件/图片上传**：[FilePickerService.ets](harmony/entry/src/main/ets/services/FilePickerService.ets) 根据 `acceptType` 自动路由 `PhotoViewPicker` / `DocumentViewPicker(context)`，并在成功、取消、异常全路径保证回调 `event.result.handleFileList(...)` 杜绝 ArkWeb 挂起。
  - **本地通知**：[NotificationService.ets](harmony/entry/src/main/ets/services/NotificationService.ets) 使用 `@kit.NotificationKit` + `wantAgent` 实现点击通知直达应用前台。
  - **沉浸式与键盘避让**：[EntryAbility.ets](harmony/entry/src/main/ets/entryability/EntryAbility.ets) 启用 `setWindowLayoutFullScreen(true)` + `KeyboardAvoidMode.RESIZE`，`<Web>` 仅在 `expandSafeArea` 声明 `SafeAreaType.SYSTEM`（刻意排除 `KEYBOARD` 避免布局错乱），动态监听 `avoidAreaChange`、`keyboardHeightChange`、`windowSizeChange` 与折叠态 `foldStatusChange` 并以 `px2vp` 注入 CSS 变量。
  - **深链与保活**：`launchType: "singleton"`、`onCreate`/`onNewWant` 双入口捕获 `t3code://` 与 `t3code-nightly://`；后台通过 `canIUse` 保护调用 `backgroundTaskManager.requestSuspendDelay`，切回前台派发 `t3harmony:foreground` + `online` 事件触发即时重连。

### 3.3 双目标（HarmonyOS + OpenHarmony）单工程构建技巧
1. **`deviceTypes` 差异化解**：HarmonyOS NEXT 要求手机类型为 `"phone"`，而 OpenHarmony `SyscapTransform` 要求 `"default"`。本项目在 [harmony/entry/hvigorfile.ts](harmony/entry/hvigorfile.ts) 中编写了轻量 `openHarmonyDeviceTypesPlugin()`，仅在构建 `product=openharmony` 时动态将 `deviceTypes` 映射为 `["default", "tablet", "2in1"]`，而源码 `module.json5` 始终保持标准 HarmonyOS NEXT 的 `["phone", "tablet", "2in1"]`。
2. **`OHOS_BASE_SDK_HOME` 目录视图**：`hvigor` 在 `runtimeOS: "OpenHarmony"` 下按 `$OHOS_BASE_SDK_HOME/<compileSdkVersion>/` 检索组件。[scripts/env.sh](scripts/env.sh) 与 [scripts/setup-toolchain.sh](scripts/setup-toolchain.sh) 自动维护 `ohos-sdk/20 -> command-line-tools/sdk/default/openharmony` 符号链接，免去重复下载 2.5 GB 独立 SDK。
3. **Fedora 44 JDK 17 兼容处理**：Fedora 44 DNF 已移除 JDK 17（仅提供 OpenJDK 25+），`scripts/setup-toolchain.sh` 自动从 Adoptium API 拉取 **Temurin JDK 17.0.21.1** 与 `hvigor`/`hap-sign-tool.jar` 隔离绑定，而前端构建继续使用 Fedora 原生 `/usr/sbin/node` (`v22.23.4`) 与 `pnpm` (`12.28.0`)。

---

## 4. 代码与安全审查发现及修复记录

在首次 7 关卡跑通后，我们执行了一轮独立代码与安全审计并修复了全部发现的隐患：

1. **跨源 `javaScriptProxy` 安全加固（Critical）**：新增 `<Web>.onLoadIntercept` 拦截第三方顶层导航并强制跳转系统浏览器；同时在 `T3WebBridge` 对全部敏感方法（配置读取、保存、TLS 信任、深链消费）校验当前 WebView 来源必须为 `https://t3code.local` 或已保存服务器源。
2. **`T3SchemeHandler` URL 解析加固（High/Medium）**：修复 `extractHost` 在分割端口前先剥离 `@` userinfo 且强制限定 443 默认端口；修复 `extractPathname` 先截断 `?`/`#` 再匹配 `/` 防止查询串内含 URL 导致 404。
3. **TLS 信任撤销一致性（High）**：`ServerProfileStore.setHostTrusted(host, false)` 同步清除匹配配置上的 `trustSelfSigned` 标志，消除撤销后仍放行自签名证书的残留。
4. **快捷键与深链双重触发修复**：修复 `Ctrl+,`（关闭 Server Hub 时被垫片重新打开）、`Ctrl+R`/`F5`（原生刷新 + 垫片 `location.reload()` 双重刷新）及深链双导航/冷启动竞态问题。
5. **SecComp 与生命周期清理**：`PasteButton` 高度由 `32vp` 调整为 `40vp` 防止安全控件裁切导致授权失败；`Index.ets` 新增 `aboutToDisappear()` 释放 `WebSchemeHandler` 并为 `runJavaScript` 补齐 `.catch()`；`dispatchWebEvent` 回退分支消除非 JSON 载荷插值风险。

---

## 5. 自动化构建与验收指标（实测数据）

运行 `./scripts/verify-all.sh`（耗时 **45s**）全量输出汇总：

| 验收关卡 | 状态 | 实测结果与指标 |
| :--- | :---: | :--- |
| **1. Fedora Native & HarmonyOS Toolchain** | **PASS** | `node v22.23.4`、`pnpm 12.28.0`、Temurin `JDK 17.0.21.1`、`hvigorw 6.0.6`、`ohpm 5.3.2`、`codelinter 6.0.140`、`hdc 3.2.0b` |
| **2. Bridge Typecheck & Vitest Unit Tests** | **PASS** | `tsc --noEmit` 0 错误；**4 个测试套件 / 33/33 用例通过**（protocol、urlRouting、serverProfiles、webShim jsdom） |
| **3. Web Bundle Build & `rawfile/web/`** | **PASS** | `apps/web` (Hosted Static Mode) 构建成功；剔除 `.map` 源码映射后 `rawfile/web/` 净体积 **156 MB**（较原始 279 MB 减少 44%）；成功注入 31.7 KB `harmony-bridge.js` |
| **4. ArkTS Static Analysis (`codelinter`)** | **PASS** | **0 defects**（`No defects found in your code.`） |
| **5. Dual-Target HAP Build & OHOS Signing** | **PASS** | 双产品 `hvigorw assembleHap --no-daemon` 均 **BUILD SUCCESSFUL**；`hap-sign-tool.jar` 本地 ECC NIST-P-256 签名并 `verify-app success` |
| **6. HAP Archive Integrity (`unzip -Z1`)** | **PASS** | 全部 3 个 `.hap`（各 **154 MB**）均包含 `ets/modules.abc`、`resources.index`、`module.json`、`resources/rawfile/web/index.html`、`harmony-bridge.js`、**911 个 JS**、**2 个 CSS**、**15 个 WASM** |
| **7. Shell Script Syntax (`bash -n`)** | **PASS** | `scripts/` 与 `pc-server/` 全部 **9 个脚本**语法零错误 |

---

## 6. 已知限制与后续演进方向

1. **包体积优化空间**：当前 154 MB 的 `.hap` 体积主要来自上游 `apps/web/dist` 内嵌的多国语言包、`@betteroffice/*` 字体压缩包（`.zst`）与多套 Shiki/PDF.js 资源；后续可按需裁剪非必要语言包或提供"轻量纯直连壳（Lightweight Shell）"构建变体（体积 < 500 KB）专用于直连远端 Server。
2. **真机与模拟器运行态实测**：当前环境为无头 Fedora WSL2，已完成全部静态编译、字节码打包、签名验签与 jsdom 行为单测；真机（HarmonyOS NEXT 手机/平板/鸿蒙 PC）交互手势、软键盘动画与 AGC 正式签名发布需在物理设备或 Windows DevEco 模拟器中按 `README.md` 指南完成端到端验收。
3. **HarmonyOS PC 原生 HNP 服务端**：已在 `pc-server/ohos-hnp/` 给出清单模板与交叉编译路径，待社区 `ohos-node` + `wxjit` 与 `node-pty` 预编译生态进一步成熟后可直接接入自动化打包。
