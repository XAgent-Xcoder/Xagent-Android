<p align="center">
  <img src="app/android/app/src/main/res/drawable/xagent_mark.png" width="80" alt="Xagent 图标">
</p>

<h1 align="center">Xagent for Android</h1>

<p align="center"><strong>任务在电脑继续跑，需要你时手机会提醒。</strong></p>

<p align="center">
  电脑、Android 和 iPhone 打开同一条 Agent 会话，离开电脑也能接着做。<br>
  待审批、待回答或任务完成时收提醒，进行中的任务可在系统任务卡查看。
</p>

<p align="center">
  <a href="#下载与安装">安装 Android</a> ·
  <a href="#快速开始">连接电脑</a> ·
  <a href="https://github.com/XAgent-Xcoder/Xagent">Xagent 桌面插件</a> ·
  <a href="https://github.com/XAgent-Xcoder/Xagent-IOS">iOS 客户端</a> ·
  <a href="#从源码构建android">从源码构建</a>
</p>

<p align="center">
  <b>简体中文</b> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="docs/assets/readme/cross-device-sync.png"><img src="docs/assets/readme/cross-device-sync.png" width="100%" alt="桌面 DSH、iPhone 与 Android 的跨端协作示意"></a>
</p>

## 从电脑开始，在手机继续

### 三端打开同一条会话

在桌面 DeepSeek Harness 安装 Xagent 插件后，Android 和 iPhone 可以选择同一台主机、工作区和会话。在电脑开始的 DSH、Codex 或 Claude Code 会话可以继续在手机查看和追问。Claude Code 和 Codex 由桌面插件托管，模型与操作以主机提供的能力为准。

### 需要处理时，手机会提醒

在桌面 Xagent 插件里选择要通知的设备和事件，并在 Android 上允许 Xagent 发通知。配置完成后，后台通知经 FCM 投递。待审批、待回答或任务完成时，可以点通知回到原主机和会话。

<p align="center">
  <a href="docs/assets/readme/android-execution-and-delivery.png"><img src="docs/assets/readme/android-execution-and-delivery.png" width="100%" alt="在 Android 查看执行轨迹、处理权限审批和预览交付文件"></a>
</p>

### 从通知栏查看任务进度

Android 的任务卡可显示运行中、待审批、待回答等状态。系统和设置允许时，Android 16 Live Updates 可在状态栏显示实时状态，支持的厂商系统也可能显示自己的胶囊样式。通知栏是查看任务卡的入口。 [Android Live Updates 说明](https://developer.android.com/develop/ui/views/notifications/live-update)

<p align="center">
  <a href="docs/assets/readme/android-live-updates.jpg"><img src="docs/assets/readme/android-live-updates.jpg" width="100%" alt="Android 实时任务胶囊、锁屏与通知栏示意"></a>
</p>

<p align="center"><sub>界面样式以系统版本、机型和通知设置为准。</sub></p>

手机也可以用内置运行时独立运行 DSH。相关配置见[快速开始](#快速开始)。

## 目录

- [下载与安装](#下载与安装)
- [快速开始](#快速开始)
- [核心功能](#核心功能)
- [系统架构](#系统架构)
- [核心技术设计](#核心技术设计)
  - [1. 客户端协议与多路复用（dsh_client）](#1-客户端协议与多路复用dsh_client)
  - [2. 端到端加密远程传输（dsh_remote 与 SSH）](#2-端到端加密远程传输dsh_remote-与-ssh)
  - [3. Android 本机引擎运行时与三模式启动](#3-android-本机引擎运行时与三模式启动)
  - [4. 零模糊补丁体系与主机桥接（runtime）](#4-零模糊补丁体系与主机桥接runtime)
  - [5. 手机操控与多层安全护栏](#5-手机操控与多层安全护栏)
- [仓库布局与依赖边界](#仓库布局与依赖边界)
- [从源码构建（Android）](#从源码构建android)
- [工程质量与发版体系](#工程质量与发版体系)
- [插件 SDK 与生态](#插件-sdk-与生态)
- [文档索引](#文档索引)
- [安全、上游、许可与反馈](#安全上游许可与反馈)

---

## 下载与安装

前往 [GitHub Releases](https://github.com/XAgent-Xcoder/Xagent-Android/releases/latest) 下载 `xagent-<版本>-arm64.apk`（v1.1.2 约 220 MiB，含完整离线运行时）。

- **系统要求**：Android 8.0（API 26）及以上，ARM64 架构设备（模拟器构建提供 `x86_64`）。
- **应用内更新**：在「设置 → 关于」检查更新，优先走 GitHub Releases，回落至 [agent.xcodex.vip](https://agent.xcodex.vip)，支持 `DSHDLT01` 差分补丁与 SHA-256 校验，提供系统安装、Shizuku 与自连 ADB 三种安装路径。

---

## 快速开始

### 1. 连接电脑上的 DSH（推荐）

**方式 A · 通过 Xcodex 连接**

1. 在电脑的 DSH 插件管理中输入 `https://github.com/XAgent-Xcoder/Xagent.git`，安装后重启 DSH。
2. 打开桌面 Xagent 插件页并登录 Xcodex。在 Android 的「管理远程主机」里登录同一账号，默认服务是 [agent.xcodex.vip](https://agent.xcodex.vip)。也可以扫描电脑上的配对二维码并核对 48 位密钥指纹。
3. 在手机上选择电脑和工作区，打开已有会话，或选一个可用 Agent 发起新任务。Claude Code 和 Codex 需要在电脑上先完成 CLI 配置。

连接时会自动协商 LAN、WebRTC P2P、TURN 或中继，并使用 Noise IK 加密会话。选路与 SSH 的区别见[核心技术设计](#核心技术设计)。

**方式 B：通过 SSH 连接**
1. 电脑或服务器已安装 DSH（`npm i -g @deepseek-ai/dsh`）并开启 SSH。
2. 在「管理远程主机」中添加 SSH 主机，支持密码或私钥认证、首次主机指纹确认与 SSH 压缩，可选 **托管启动**（自动拉起 `dsh web`）或 **只连接**（复用已有本地端口与启动令牌）。

### 2. 在 Android 本机运行 DSH

直接选择本机引擎即可在手机上解压并启动内置运行时（首次初始化完成后常驻前台服务，支持安全模式自动回退与非破坏性分层升级）。开启「设置 → 手机操控」并授予无障碍权限后，即可让本机 DSH 替你操作手机应用。

### 3. 配置模型（Xcodex / DeepSeek / 自定义）

在当前主机的模型设置中：
- **Xcodex 模型**：在 [xcodex.vip](https://xcodex.vip) 获取你的模型接入配置，添加为兼容服务商即可使用。
- **DeepSeek 与订阅**：支持 DeepSeek 账号登录或 API Key（可实时查询余额），以及 ChatGPT / Claude 订阅登录（视引擎支持）。
- **自定义服务商**：支持 OpenAI Chat Completions、OpenAI Responses 与 Anthropic Messages 协议，支持自动发现模型及按模型配置上下文窗口（32K–1M）、最大输出、视觉能力与推理强度。

---

## 核心功能

| 模块 | 能力说明 | 关键源码 |
|---|---|---|
| **对话与审批** | 流式对话、最多 9 附件（单文件 200 MB）、斜杠命令（`/compact` `/export` `/plan` `/goal` `/permission` `/model`）、`@` 引用文件/会话、生成中插话/排队、分叉/重发、会话分组与彻底删除、工具与定时任务显式审批卡片 | `app/lib/ui/chat/` `app/lib/ui/session/` |
| **多主机与工作区** | 本机引擎、Xcodex 远程主机、SSH 主机一键切换；按主机管理工作区目录、浏览工作区与产物文件 | `app/lib/remote/` `app/lib/ui/workspace/` `app/lib/ui/files/` |
| **手机操控（Android）** | 无障碍树 + 端侧 ML Kit OCR + 可选 Shizuku/自连 ADB Shell + 后台虚拟屏无打扰执行；内置分级确认、应用黑名单（金融默认禁止、微信逐步）、密码/验证码/系统设置硬护栏（长按 1.5s 解锁）、锁屏或空闲 3 分钟自动停止与悬浮胶囊随时中断 | `app/lib/phone/` `app/android/.../phone/` |
| **多智能体与终端** | 子智能体调用树追踪、主机端 Agent Teams（成员/任务板/写范围冲突提示/协作消息）、多标签交互式终端（支持后台保活与触控修饰键栏） | `app/lib/ui/agents/` `app/lib/ui/terminal/` |
| **定时任务与 Web 模式** | 主机时区一次性/周期性定时提示（强制独立授权）；内置移动端适配的完整 DSH Web 视图，与原生界面无损切换（本机与 SSH 主机） | `app/lib/ui/web/` `docs/guide/zh/18-schedules.md` |
| **语音与通知** | 流式语音输入（DeepSeek / 端侧离线 Sherpa-ONNX / 系统 / 云端）、TTS 朗读与可打断实时语音通话；Android 16 Live Updates、HyperOS/ColorOS/MagicOS 状态色灵动胶囊与 FCM 离线推送 | `app/lib/speech/` `app/lib/voice/` `app/lib/notify/` |
| **分享与回放** | 托管加密链接（`https://agent.xcodex.vip/c/<id>#k=<key>`，端侧 AES-256-GCM 加密，密钥仅留 URL `#k=` 片段，自动脱敏凭据）、分享码、图片/HTML/Markdown 导出及应用内回放续聊 | `app/lib/share_hosted/` `app/lib/share_code/` |
| **插件、工坊与生态** | 插件市场（官方/适配分层、npm 摘要校验、风险标记）、社区桌宠/Live2D 创意工坊、DS Bots 群聊、SillyTavern 1.19 兼容离线酒馆引擎（`dsh_tavern`）、桌面悬浮宠物与 Live2D 伙伴小屋 | `app/lib/plugins/` `app/lib/workshop/` `packages/dsh_tavern/` `app/lib/companion/` |
| **外观与多语言** | 明暗主题、Material You 取色、自定义启动图/壁纸、自定义 GLSL 着色器特效（`app/shaders/fx/`）；完整简体中文 / 英文双语界面（8,339 条文案） | `app/lib/ui/theme/` `app/lib/l10n/` |

---

## 系统架构

### 容器视图（C4 Container）

```mermaid
flowchart LR
    user([用户]) --> app

    subgraph phone["Android 手机（com.xcoder.xagent）"]
        app["Flutter App<br/>app/lib（Riverpod 状态 + 原生 UI）"]
        client["dsh_client（纯 Dart）<br/>HTTP RPC + WS Mux + watch()"]
        remote["dsh_remote + dartssh2<br/>Noise IK · WebRTC · Relay · SSH"]
        native["Android 原生宿主（Kotlin）<br/>27 个插件 · 运行时看护 · 手机操控"]
        engine["本机 DSH 引擎 dsh web<br/>+ dsh-go-bridge（/dsh-go/v1/*）<br/>PRoot / Direct / tawcroot"]
    end

    relay["Xcodex 远程中转<br/>agent.xcodex.vip<br/>信令 · TURN · 中继 · 分享 · 更新回落"]
    host["电脑上的 DSH 主机<br/>dsh web + remote 插件 / SSH"]
    llm["模型服务<br/>Xcodex（xcodex.vip）· DeepSeek · 自定义"]

    app --> client
    app --> remote
    app <-->|"Platform Channels"| native
    native -->|"启动 · 监控 · 凭据注入"| engine
    client -->|"本机 127.0.0.1 HTTP/WS"| engine
    remote -->|"Noise IK 端到端加密（WebRTC/Relay）"| relay
    relay <-->|"信令 / 密文中继"| host
    remote -.->|"P2P / LAN / SSH 隧道"| host
    app -->|"AES-256-GCM 分享 · 工坊 · 更新"| relay
    engine --> llm
    host --> llm
```

### 一次对话与审批的数据流

```mermaid
sequenceDiagram
    participant UI as Flutter UI / ChatState
    participant C as DshClient + DshMux
    participant T as 本机 127.0.0.1 / Noise IK 隧道 / SSH
    participant E as DSH 引擎（dsh web）

    UI->>C: prompt(sessionId, text, requestId=UUIDv4)
    C->>T: POST /api/session/prompt（RPC 信封，幂等去重）
    T->>E: 转发请求
    E-->>C: WS /api/remote.mux $events（世代快照 + 连续 seq 增量）
    C-->>UI: ChatTranscript.apply() → 流式渲染
    E-->>C: approval/request 或 user-questions/request（eventId）
    UI->>C: 用户审批 / 回答
    C->>E: $events/result（绑定当前 clientId，断线按 eventId 重投不重放）
```

---

## 核心技术设计

### 1. 客户端协议与多路复用（`packages/dsh_client`）

`dsh_client` 是完全独立于 Flutter 的纯 Dart 客户端库，通过可插拔的 `DshCarrier` 抽象（`packages/dsh_client/lib/src/carrier.dart`）将上层业务与底层传输解耦：无论是本机 `127.0.0.1`、Noise IK 远程隧道还是 SSH 端口转发，上层看到的都是同一个 `DshClient` 实例。

- **一元 RPC + 多路复用流**：一元调用走 `POST /api/<endpoint>`（`client-request` / `server-response` 统一信封），流式订阅走 WebSocket `/api/remote.mux`。登录时通过 `GET /?token=<launch>` 换取 30 天主机绑定的会话 Cookie，显式校验 `Host` 且不带 `Origin`。
- **强一致的 `watch()` 状态机**（`session_api.dart`）：
  - 每个连接世代强制先下发 `SessionSnapshotEvent` 快照；
  - 持久化事件 `SessionLogEvent` 严格校验 `seq == previous + 1`：重复包丢弃，空洞自动调用 `session/page` 后台补齐；
  - 流式增量 revision 跳跃时强制触发重同步；
  - 重连退避采用 `0.5s–10s` + `50%–100%` 抖动，连续 6 次未拿到快照或干净帧即终止；遇 401/403 立即停在 `unauthorized` 等待重新认证。
- **幂等发送与审批重投**：`prompt()` 携带 UUIDv4 `requestId`（由主机回显去重）；审批/提问请求按 `eventId` 去重，断线重连后在 3 秒宽限期（`hostRequestGrace`）内自动对账，已结算请求不会重放。

### 2. 端到端加密远程传输（`packages/dsh_remote` 与 SSH）

远程连接基于开源协议 [ds-harness-remote](https://github.com/liguobao/ds-harness-remote)（MIT，李国宝）实现纯 Dart 协议栈，并由 `RemoteTunnelCarrier` 桥接为标准 `DshCarrier`：

- **端到端加密**：使用 **`Noise_IK_25519_ChaChaPoly_SHA256`**（Noise rev 34：X25519 + ChaCha20-Poly1305 + SHA-256）。配对阶段校对 48-bit 十六进制指纹并钉死主机公钥，后续密钥变化直接 fail-closed 报错（`PEER_IDENTITY_MISMATCH`）。中转服务器（`https://agent.xcodex.vip`）仅可见信令、在线状态与密文，无法解密会话内容。
- **多路径自动择优**：优先尝试 `flutter_webrtc` 有序 DataChannel（`dsh`，超过 8 KiB 自动 `RTCH` 分片）直连局域网 / P2P，其次走动态凭据 TURN（`/api/v1/turn/credentials`），最终无感回落至 Control WS 或独立 Relay 数据通道（`transport.relay.attach`）。
- **大文件分块与白名单隔离**：`RemoteTunnelCarrier` 仅允许白名单内的 `harness.remote.*` 方法，单连接并发流上限 16，超过 2 MiB 自动按 512 KiB 分块传输（单文件上限 288 MiB）。
- **SSH 链路**：基于 vendored `dartssh2 4.1.0`（`packages/dartssh2/`），打了认证后 `zlib@openssh.com` 压缩与序列化刷新补丁，支持托管启动与纯端口转发。
- **凭据隔离**：所有 X25519 私钥、主机公钥钉扎、SSH 凭据与 API Key 均存于 Android Keystore（`AppSecureStorage`），远程主机密钥按源地址哈希隔离且绝不写入 `SharedPreferences` 或日志。

### 3. Android 本机引擎运行时与三模式启动

本机运行时（`RUNTIME_REVISION=r15`，`runtime/build-runtime.sh`）打包了 **Ubuntu Base 24.04.5 + Node.js 24.22.1 + Python 3.12.15 + pnpm 11.28.5 + DSH 0.2.2-rc.1**，上游 tarball 与 `.deb` 全部在构建期钉死 SHA-256。

- **为什么 `targetSdk = 28`**：遵循 Termux 模型，避免 Android 10+（API 29+）对应用私有目录执行 `exec` 的 W^X 限制，同时开启 `useLegacyPackaging = true` 将 `lib{proot,proot-loader,talloc,android-shmem,tawcroot}.so` 解压至 `nativeLibraryDir`。
- **三种启动模式**（`DshProcess.kt`，优先级 `tawcroot` > `direct` > `proot`，失败自动回退 PRoot）：
  1. **PRoot（默认 & 安全模式强制）**：Termux `proot 5.1.107.104` ptrace 系统调用翻译，兼容性最好；配合 `--import boot-cache.mjs` 在启动阶段缓存只读目录的 `lstat`/`realpath`/`package.json`，大幅减少 ptrace 陷入次数，引擎就绪后自动透传回原生 `node:fs`。
  2. **Direct Launch（可选）**：直接调用 rootfs 内 glibc `ld-linux-*.so` + `direct/preload.mjs` 执行，启动前自动将 PRoot 伪硬链接（`.l2s`）迁移为真实文件（因部分机型 seccomp 会以 `SIGSYS` 杀 glibc，默认关闭）。
  3. **tawcroot（可选，API 29+）**：基于 `libtawcroot.so` 的 seccomp + `SIGSYS` 路径翻译，无需 ptrace。
- **分层原子升级与故障恢复**：
  - 支持 schema 2 分层包（`base` + `engine`），`EngineUpgrade.kt` 通过前向持久事务（`engine.prepare` → `engine.upgrade` → 原子替换 `opt/dsh`、`opt/node`、`opt/dsh-go` 等固定路径 → `rootfs.version` → `engine.done`）升级引擎而不动 `/root` 用户数据，中断可续跑，ABI/OS/Python 不匹配直接拦截。
  - 正常运行满 2 分钟后由 `LastKnownGood.kt` 快照当前 bundle 与依赖状态；`CrashClassifier.kt` 区分 `launchFailed` / `startupFailed` / `crashedEarly`（<120s）/ `crashedLate` / `killed` / `noSpace`，仅启动失败与早期崩溃计入安全模式触发条件，避免系统后台查杀误触安全模式。

### 4. 零模糊补丁体系与主机桥接（`runtime/`）

- **192 个有序补丁与 SHA-256 锁链**（`runtime/patches/`）：包含 150 个 Android 通用补丁与 42 个鸿蒙覆盖补丁。`pins.json`（schema 2）为每个补丁、每个 DSH 版本、每个目标文件记录精确的 `{before, after}` SHA-256 链与 `targetSets`（`android` / `ohos`）；构建工具 `rtbuild.py` 强制零模糊匹配，任何未登记或哈希漂移的补丁都会直接阻断构建。
  - 代表性补丁：`route-guard.diff`（所有命名 HTTP/WS 路由强制 Host/Origin 与凭据校验，fail-closed 503）、`zzzzzz-session-deletion.diff`（围栏式 JSONL 会话删除，阻断并发打开/写入）、`zz-direct-runtime.diff`（Direct 模式路径翻译）、`install-log-redaction.diff`（过滤 pnpm 日志中的 URL 凭据）、`fs-create-exclusive.diff`（Android 共享存储不支持硬链接时回退 `open("wx")`）。
- **主机桥接插件**（`runtime/bridge/dsh-go-bridge/`）：零依赖 Cordis 插件，在 `/dsh-go/v1/*` 下暴露能力探测、插件清单、原生插件协议 v1（`/contributions`、`/views/*`、`/invoke`、WS `/stream`）、语音与伙伴路由，以及围栏式会话删除（`POST /dsh-go/v1/sessions/delete`，返回稳定错误码 `session-active` / `writer-held` / `not-found` 等）。若宿主引擎未打 `route-guard.diff`，桥接会自动安装兜底守卫并通过 `/dsh-go-guard-canary` 自检未授权拦截。

### 5. 手机操控与多层安全护栏

Android 原生宿主（`MainActivity.kt` 注册 27 个 `FlutterPlugin`）通过 `dsh/phone` 通道和内置 `McpServer` 暴露手机操控能力（仅本机引擎可用，安全模式下不加载）：

- **感知与执行**：无障碍服务提取界面树 + 端侧 ML Kit OCR 识别屏幕文字 + 可选 Shizuku / 自连 ADB Shell；支持通过 `IPrivilegedDisplay` 创建后台虚拟屏，在不抢占前台屏幕的情况下完成任务。
- **硬安全门禁（`SafetyGate`）**：三级确认模式（每步 / 每任务 / 自动）；按应用策略隔离（支付与银行类应用默认禁止、微信默认逐步确认）；密码框、验证码、系统敏感设置触发硬拦截（需用户长按 1.5 秒显式解锁）；息屏或 3 分钟无活动自动停机，悬浮胶囊与通知栏随时一键暂停/中止。

---

## 仓库布局与依赖边界

```text
app/                         Flutter 主应用 + Android Kotlin 原生宿主（lib/main.dart, android/）
app/ohos/                    鸿蒙 ArkTS 宿主工程（保留供后续鸿蒙适配，Android 构建不读）
packages/dsh_client/         纯 Dart 客户端：HTTP RPC、WS Mux、watch() 状态机、各域 API
packages/dsh_remote/         纯 Dart 远程传输：Noise IK、WebRTC DataChannel、Relay、隧道 carrier
packages/dsh_tavern/         纯 Dart SillyTavern 1.19 兼容角色扮演引擎
packages/dartssh2/           Vendored dartssh2 4.1.0 + 压缩/刷新补丁
runtime/                     Android 引擎运行时构建脚本、192 个锁定补丁、dsh-go-bridge、启动缓存、测试
runtime/ohos/                鸿蒙进程内 Node 引擎与虚拟进程层（保留供后续鸿蒙适配）
sdk/plugin-kit/              零依赖原生插件作者 SDK（JSON Schema、check/preview CLI、作者技能）
examples/plugins/            10 个原生插件示例与 e2e 测试
tooling/                     APK 构建、UTC+8 构建号、JNI/Runtime 校验、差分补丁与发版脚本
docs/                        架构地图、设计文档、用户指南（中英 18 篇）、发版与测试手册
services/share-worker/       Cloudflare Worker：端到端加密分享链接、工坊目录、下载与更新接口
market/                      插件市场目录源码、静态安全/许可证审核脚本与策略（policy.json）
site/                        静态落地页与会话回放查看器
```

**架构约束（由单元测试强制守卫）**：
- **单向依赖**：`app/lib/ui/` 可以导入其他层，但 `ui/` 之外的业务代码禁止反向导入 `ui/`（`main.dart`/`app.dart` 除外），由 `app/test/arch/import_direction_test.dart` 配合只减不增的白名单在 CI 中强制检查。
- **单一状态所有权**：应用级状态统一收口在 `app/lib/state/`；危险操作（删除会话、权限、凭据）一律以引擎/主机返回为准，不做本地乐观推断。
- **禁止手改生成物**：l10n 产物、用户指南内置技能等必须改源文件后运行对应生成器，CI 校验 `git diff --exit-code`。

---

## 从源码构建（Android）

### 环境要求

- **Flutter** `3.47.7`（Dart SDK `^3.13.4`）
- **JDK** `17`（Gradle `9.3.1`）
- **Android SDK**（cmdline-tools、platform、build-tools、NDK）
- **Node.js** `24.22.1`（或 `>= 22.19` 用于插件 SDK 与运行时测试）
- **Python** `3.10+`（`tooling/build_number.py` 使用 3.10 类型联合语法；注意 macOS 系统自带 `python3` 为 3.9，需使用 Homebrew 等 Python 3.10+）

### 一键工具链（仅 Linux x86_64）与构建命令

```bash
git clone git@github.com:XAgent-Xcoder/Xagent-Android.git
cd Xagent-Android

# 仅 Linux x86_64：免 sudo 安装 JDK 17 + Flutter 3.47.7 + Android SDK 到 $DEV_ROOT（默认 ~/dev）
tooling/setup-toolchain.sh

# 先检查构建命令与环境（不执行实际编译）
tooling/build-apk.sh --dry-run

# 构建 release arm64 APK（产物位于 app/build/app/outputs/flutter-apk/）
tooling/build-apk.sh
```

常用构建选项：
- `tooling/build-apk.sh -f x64`：构建 x86_64 模拟器包；`-f all` 同时构建两套 ABI。
- `tooling/build-apk.sh --debug`：构建调试包；真机界面热重载可用 `tooling/dev-run.sh`（使用 `adb install -r` + `flutter attach`，避免清空手机数据）。
- 完整 Android 运行时（Ubuntu rootfs + Node + Python + 补丁版 DSH）构建见 `runtime/build-runtime.sh`。

---

## 工程质量与发版体系

- **多层次自动化测试**（共 2,190+ 个测试文件）：
  - `app/test`：1,315 个 Flutter 单元/组件/架构测试
  - `packages/`：`dsh_client` 106 个、`dsh_remote` 33 个、`dsh_tavern` 228 个、以及对接真实 `openssh-server` 的 `dartssh2` 测试
  - `runtime/tests`：429 个 `.test.mjs`（含补丁链路、桥接守卫、宿主实测）
  - `services/share-worker/test` 50 个、`sdk/plugin-kit/test` 16 个、`tooling/test_*.py` 10 个、`market/test` 3 个
- **CI 门禁（`.github/workflows/ci.yml`）**：同仓 PR 按路径过滤增量运行，推送 `main` 运行全量（Flutter 3 分片 + 钉死字体的黄金图比对、Dart 包、Runtime 补丁与真实桥接、Android Gradle 单测、生成物同步检查），统一汇总到 `CI OK`。另有 `runtime.yml` 构建并校验运行时产物。
- **发版工程（`tooling/`、`docs/release.md`）**：
  - **可读单调构建号**（`tooling/build_number.py`）：按固定 UTC+8 分钟生成 `(year - 2026) * 10^8 + MMDDhhmm`，开发包与正式包共享单调序列，支持 `--decode` 反查构建时间。
  - **产物完整性门禁**：构建前由 `check_runtime_bundle.py` 校验 `manifest.json`、层哈希与 4 个必需 JNI 库；构建后由 `check_apk_jni.py` 解析 `classes*.dex` 确保 R8 未误删 ONNX Runtime JNI 类；发版签名强制验证 v1/v2/v3 签名。
  - **差分更新包**（`tooling/apk_delta.py`）：针对近期历史版本生成 `DSHDLT01` ZIP 条目级差分补丁（仅保留体积小于完整包 60% 的补丁），随 `SHA256SUMS` 与 `update.json` 一同发布。
- **文案与文档同步**：`app/tool/l10n_merge.py` 合并 76 组中英文分片 ARB（共 8,339 条键）并强校验占位符与 ICU 复数结构；`app/tool/guide_sync.py` 校验 18 篇中英文用户指南与界面文案一致性并生成内置指南技能。

### 常用验证命令

```bash
(cd app && flutter pub get && flutter analyze && flutter test)
(cd packages/dsh_client && dart pub get && dart analyze && dart test)
(cd packages/dsh_remote && dart pub get && dart analyze && dart test)
(cd packages/dsh_tavern && dart pub get && dart analyze && dart test)
(cd sdk/plugin-kit && npm install && npm test)
node --test runtime/tests/*.test.mjs
python3 app/tool/l10n_merge.py --check
python3 app/tool/guide_sync.py --check
```

> 手机操控、PRoot 运行时、更新安装与系统通知相关改动必须在 Android 真机验证，CI 无法替代真机。

---

## 插件 SDK 与生态

- **`sdk/plugin-kit/`**（MIT 协议，零运行时依赖，Node.js ≥ 22.19）：提供 5 份原生插件协议 JSON Schema（`manifest`、`contributions`、`view`、`invoke`、`stream`）、`check`/`preview` 校验命令行工具与插件编写技能。
- **`examples/plugins/`**：内置 10 个完整插件示例（天气、用量、相册、文件、浮层、朗读、工作台等）及端到端测试。
- **插件市场审核（`market/`）**：`policy.json` 严格管控官方包与封禁版本；`market/scripts/check.mjs` 在不执行包脚本的前提下重下 npm tarball、校验 SHA-512、OSI 许可证、50 MiB 体积上限与高危漏洞公告。

---

## 文档索引

| 目标 | 文档 |
|---|---|
| 使用 Xagent（18 篇指南） | [docs/guide/zh/](docs/guide/zh/) |
| 深入理解代码与协议 | [docs/architecture.md](docs/architecture.md) |
| 发版与构建号规范 | [docs/release.md](docs/release.md) |
| 开发与验证契约 | [CONTRIBUTING.md](CONTRIBUTING.md) |
| 编写原生插件 | [sdk/plugin-kit/README.md](sdk/plugin-kit/README.md) |
| 路线图 | [docs/roadmap.md](docs/roadmap.md) |
| 安全报告指南 | [SECURITY.md](SECURITY.md) |
| 第三方许可声明 | [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) |

---

## 安全、上游、许可与反馈

**Xagent-Android**由 `XAgent-Xcoder` 维护，源于 [ccch1mneyyy/dsh-go](https://github.com/ccch1mneyyy/dsh-go)，是独立维护的社区 Android 衍生版本。

- **许可证与上游署名**：主体代码采用 **AGPL-3.0**（[LICENSE](LICENSE)），派生代码保留上游版权与许可声明（`sdk/plugin-kit/` 采用 MIT 协议）。第三方代码、字体、图标和运行时组件见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。上游鱼尾标识、Deepy、鲸娘等品牌和美术素材不在 AGPL-3.0 授权范围内，适用各自的权利条款（[ASSETS.md](ASSETS.md)）。
- **衍生发布要求**：公开发布衍生版本前，请按上游 fork 条款联系原作者，并在仓库说明、应用「关于」页和发布页保留主仓库与作者署名。
- **匿名使用统计**：Release 构建默认向 `https://agent.xcodex.vip/api/usage/v1` 上报匿名使用统计（Debug 构建默认关闭）；自定义构建可通过 `--dart-define=DSH_USAGE_ENDPOINT=<URL>` 指定上报端点。
- **端到端加密与安全披露**：远程连接走 Noise IK 端到端加密；托管分享链接在手机端以 AES-256-GCM 加密（密钥仅在 `#k=` 片段中，不发送给服务器）；凭据存放于 Android Keystore，日志自动脱敏。发现安全漏洞请按 [SECURITY.md](SECURITY.md) 通过 GitHub Security Advisories 私密报告，切勿在公开 Issue 中贴出凭据或原始诊断包。
- **反馈与参与**：Android 客户端的问题与建议可提交到 [GitHub Issues](https://github.com/XAgent-Xcoder/Xagent-Android/issues)。欢迎提交 Pull Request，文档、翻译、测试、修复和功能改进都欢迎。 [贡献指南](CONTRIBUTING.md)
