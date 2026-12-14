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

> 本仓独立维护 Android 客户端。继承的鸿蒙与 iOS 目录不属于当前二开范围。[iOS 独立仓库](https://github.com/XAgent-Xcoder/Xagent-IOS)。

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
- [Android 技术设计与仓库布局](docs/android-engineering.md)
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

连接时会自动协商 LAN、WebRTC P2P、TURN 或中继，并使用 Noise IK 加密会话。选路与 SSH 的区别见[核心技术设计](docs/android-engineering.md)。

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

<p align="center">
  <a href="docs/assets/readme/android-container-architecture.jpg"><img src="docs/assets/readme/android-container-architecture.jpg" width="100%" alt="Android 容器视图，展示 Flutter、原生宿主、本机 DSH 引擎和远程主机"></a>
</p>

### 一次对话与审批的数据流

<p align="center">
  <a href="docs/assets/readme/android-prompt-approval-flow.jpg"><img src="docs/assets/readme/android-prompt-approval-flow.jpg" width="100%" alt="Android 对话与审批数据流，展示 Flutter、DshClient / DshMux、传输与 DSH 引擎之间的消息"></a>
</p>

---

[Android 技术设计与仓库布局](docs/android-engineering.md)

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

按[贡献指南](CONTRIBUTING.md)选择测试，实际检查以 [CI 配置](.github/workflows/ci.yml)为准。签名、升级与回退见[发布检查](docs/release.md)。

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
| 开发流程、待验收任务与问题复盘 | [docs/README.md](docs/README.md) |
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
