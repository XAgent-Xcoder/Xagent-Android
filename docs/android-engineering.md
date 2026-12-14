# Xagent Android

[返回 Xagent Android](../README.md) · 本文为技术概览，目录数量与固定版本反映整理时的快照，升级前核对实际构建文件。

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
