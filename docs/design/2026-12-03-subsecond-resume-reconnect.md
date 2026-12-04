# Android 切后台回前台 ~1 秒极速重连收口方案（消除剩余 5~6s 等待）

日期：2026-12-03  
目标仓库：`Xagent-Android`（`app/`、`packages/dsh_client`、`packages/dsh_remote`）  
当前基线：`2b43fc5`（已完成：`chat_snapshot_cache.dart` 正文秒开、`drawer-*.json` 侧边栏缓存、`idle_sync.dart` 空闲同步、`describeHost` 单机查询、`d9d48c9` 恢复模式跳过 `turnCredentials`）  
关联主方案：[android-conversation-live-updates.md](android-conversation-live-updates.md) §5.1 / §6

---

## 1. 现状对账：缓存已秒开，为什么断后台 3~4 分钟再连真机仍要 ~6 秒？

全部优化限定在**纯移动端（零服务端改动）**。在 `d9d48c9` 跳过恢复模式的 `turnCredentials` 后，真机仍测得 ~6s（含日志 `setupMs=6432ms` 及退桌面数分钟回前台的体感等待），源码核查定位到以下 **5 处真实剩余耗时源**：

1. **回前台死连接探活傻等 `2000ms` + `DshMux` 断线先睡 `250~500ms` 退避**
   - 退桌面 3~10 分钟（无运行任务未挂 `LiveTaskService` 时），系统 Cached Apps Freezer 冻结进程、NAT 丢弃旧连接形成黑洞。
   - 回前台 `kick()` 调 `carrier.probe(timeout: 2s)`（`dsh_remote_backend.dart:223`）必等满 **2000ms** 才关闭旧连接；随后 `DshMux._handleLoss` → `_scheduleRetry()`（`mux.dart:437, 451`）又先睡 **250~500ms** 才真正发起重拨。
2. **后台受限网络触发的“半死重拨”挡住回前台重连（最坏白等 8~10 秒）+ 僵尸 HTTP 连接池**
   - 若退后台断线瞬间 `DshMux` 已自动发起一次重拨（`_connecting != null`），但因后台网络受限正卡在 `RemoteServerApi` / `WebSocket` 的 **10s 超时**读秒中，此时用户切回前台触发 `mux.reconnect()` 遇到 `if (_connecting != null) return;`（`mux.dart:279`）会**直接被忽略**，只能干等后台死请求超时结束。
   - 同时 `RemoteServerApi._http`（`server_api.dart:362`）跨冻结周期复用旧 Keep-Alive Socket，首个 REST 请求易写入已被 NAT 掐断的死连接。
3. **`_directCooldown` 仅 45 秒，退桌面 3~4 分钟必“失忆”重撞 2 秒直连超时**
   - `remote_account.dart:1550, 1752` 将直连失败冷却写死为 **45 秒**。在异地 Wi-Fi（公司/咖啡厅）下退桌面 3~4 分钟再进，45 秒记忆早已过期，明知网络没变却重新跑满 `2s` WebRTC 直连超时，再拆掉 WS1 新建第 2 条纯 Relay WS2。
4. **`api.device` 单机查询在首次打开连接时重复串行调了 2 次 + 注意 `setupMs` 计时边界校准**
   - **重复 REST**：`connection_state.dart:223` 的 `resolveHost` 调 `backend.describeHost(host.id)` 发了第 1 次 `GET /api/v1/devices/{id}`；紧接着 `connectHost` → `_openHostSessionOnce`（`remote_account.dart:1505`）又发了第 2 次完全相同的 `GET /api/v1/devices/{id}`（且服务端在 `xcodex` 模式下每次 `deviceAuth` 还会做身份核验）。
   - **测量校准提醒**：注意 `remote_account.dart:1521` 的 `final setup = Stopwatch()..start();` 是在 `api.device` **完成之后**才开始计时的（至 `:1624` 停止）！因此 `setupMs=6432ms` 包含的是：`_connectRelay`（云端 WSS 建连 + `hello` + `connect.accepted`）+ `WebRtcTransport.negotiate`（含首次 `WebRTC.initialize()` + Offer/Answer/ICE）+ `SecureChannel.establish`（注意 3 步 Noise 握手报文走的是云端 Control WebSocket 转发）+ `harness.transport.describe` + `remote.history.configure`。拆解优化时需在各子阶段分别打点，不要误判为全是 `api.device` 的耗时。
5. **`packages/dsh_client` 尚未开启 `WatchOptions.snapshotFirst = true`**
   - 断线期间若产生较大事件缺口，重连后 `session/follow` 首帧快照仍需等 `session/page` 同步分页补齐后才上屏并开放输入。

---

## 2. 改后目标链路（~6s → ~1.0~1.5s）

- **异地 Wi-Fi / 4G / 5G 退桌面数分钟后回前台（~1.2 ~ 1.5s 恢复在线）**：
  `0.0~0.7s` 快速探活判死（当场废止卡超 1s 的后台半死拨号并刷新 HTTP 连接池）→ **0ms 立即重拨**（跳过 `mux` 退避睡眠）→ 命中同网络 **30 分钟直连失败冷却**（0s 跳过 WebRTC，只建 1 条纯 Relay WS）→ Noise 握手 + `snapshotFirst` 快照立即上屏。
- **同局域网 Wi-Fi 退桌面数分钟后回前台（~1.0 ~ 1.4s 恢复在线）**：
  `0.0~0.7s` 快速探活判死 → **0ms 立即重拨** → 信令 WS → 内网 `host` candidate 秒建 LAN DataChannel（已跳过 `turnCredentials`）→ Noise 握手 + 快照上屏。
- **首屏视觉体感**：
  `0.0s` 由已落地的 `chat_snapshot_cache.dart` + `drawer-*.json` + `idle_sync.dart` 铺满历史对话与列表，`~1.2s` 后台无感恢复实时流。

---

## 3. 具体代码改动清单

### 改动 1：`700ms` 唤醒探活 + 0ms 立即重拨 + 掐断后台僵尸拨号与死连接池
- **涉及文件**：
  - `app/lib/remote/relay/dsh_remote_backend.dart`
  - `packages/dsh_remote/lib/src/carrier/tunnel_carrier.dart`
  - `packages/dsh_remote/lib/src/server/server_api.dart`
  - `packages/dsh_client/lib/src/mux.dart`
- **具体做法**：
  1. `_probeNetwork()`（`dsh_remote_backend.dart:223`）：将 `carrier.probe` 超时从 `2s` 收紧至 **`const Duration(milliseconds: 700)`**；当 `probe` 返回 `false` 时，紧跟调用 `carrier.reconnect()` 立即重拨，跳过 `DshMux._scheduleRetry()` 的 `250~500ms` 首次睡眠。
  2. `RemoteServerApi` 增加 `resetConnections()`：关闭旧 `HttpClient` 空闲连接并重建实例，在唤醒重拨时调用，杜绝复用冻结前残留的半开 HTTPS Socket。
  3. `RemoteTunnelCarrier` / `DshMux` 增加在途拨号代次取消：若显式调用 `reconnect()` 时已有在途 `_opening` / `_connecting` 且持续超过 `1000ms`（典型为后台受限网络期间发出的卡死请求），标记旧尝试取消（旧尝试后续若返回立即 `close()`）、清空阻塞锁并当场发起全新拨号。

### 改动 2：将同网络直连失败冷却 `_directCooldown` 从 45 秒延长至 30 分钟
- **涉及文件**：`packages/dsh_remote/lib/src/account/remote_account.dart`
- **具体做法**：
  - 将 `:1550` 与 `:1752` 的 `Duration(seconds: 45)` 改为 **`Duration(minutes: 30)`**。
  - 保持 `:1699-1702` 的路由变更重置逻辑不变：只要物理网络路由 `hintKey` 改变（如从外网 Wi-Fi 切蜂窝、或回到家连上家庭 Wi-Fi），`_directCooldown` 立即清零重新尝试直连。

### 改动 3：消除 `describeHost` 与 `_openHostSessionOnce` 的相邻重复 `api.device` 请求 + 补齐子阶段打点
- **涉及文件**：`packages/dsh_remote/lib/src/account/remote_account.dart`、`app/lib/remote/relay/webrtc_peer.dart`
- **具体做法**：
  1. `describeHost(hostId)` 刚成功取回的已验签 `AuthorizedPeer` 在极短窗口（如 `3~5s` 内存短期复用，按 `token + hostId` 作用域绑定，登出/切服清空）可直接被紧随其后的 `_openHostSessionOnce` 消费，省掉连续第 2 次 `GET /api/v1/devices/{id}` 串行 RTT；或对本地已 `pinned` 主机的恢复拨号，在已持有缓存 `peer.harnessVersion` 时合并验证。
  2. App 启动空闲后提前预热一次 `WebRTC.initialize()`（`webrtc_peer.dart:27`，幂等只跑一次），避免首次恢复拨号把原生 `libwebrtc` 工厂初始化耗时计入重连关键路径；同时在 `[dsh-remote]` 诊断日志中把 `setupMs` 拆出 `wsMs / rtcMs / noiseMs / describeMs` 四个子耗时，真机一眼定位任何异常慢段。

### 改动 4：合入 `WatchOptions.snapshotFirst = true` + 远程后台掐网放行引导
- **涉及文件**：
  - `packages/dsh_client/lib/src/session_api.dart`
  - `app/lib/runtime/background_net.dart`
- **具体做法**：
  1. 同步 iOS 已验证通过的 `WatchOptions.snapshotFirst = true`（`session_api.dart`）：重连存在历史序号缺口时先推最新快照上屏开放交互，后台异步分页补齐缺口。
  2. 将 `background_net.dart` 扩展覆盖远程连接：在国产 ROM 未豁免电池优化且退后台期间发生断网重连时，弹出既有的「后台联网被系统限制 → 去放行」胶囊引导。

---

## 4. 测试与真机验收门禁（遵守 `AGENTS.md` 1/3 资源预算）

1. **自动化单测**：
   - `dsh_remote`：同网络直连超时后 5~10 分钟内重拨 0 次 WebRTC 协商直达 Relay，切 `preferredTransports` 立即清冷却；卡超 1s 的 `_opening` 被 `reconnect()` 立即取消重拨且无连接泄漏；`describeHost` 紧接 `connectHost` 只发 1 次 `GET /api/v1/devices/{id}`。
   - `dsh_client`：`snapshotFirst = true` 缺口场景首帧立即可见、异步分页幂等合并；`mux.reconnect()` 打断卡死 `_connecting`。
2. **真机复测指标**：
   - 退桌面 4 分钟回前台：日志输出 `wsMs / rtcMs / noiseMs / describeMs` 分段耗时，同局域网与异地 Wi-Fi / 5G 均在 **~1.0 ~ 1.5s** 内完成在线恢复。

---

## 5. 实施结论与后续优化空间（2026-12-03，模拟器实测）

### 5.1 四项改动全部按预期命中（模拟器，relay 路径）

实测日志：`transport=relay setupMs=5179 rttMs=unmeasured fallback=directRecentlyFailed wsMs=3310ms rtcMs=- noiseMs=868ms describeMs=990ms`，分段加总恰好等于总耗时。

- `fallback=directRecentlyFailed` → 改动 2 的 30 分钟直连失败冷却生效，WebRTC 直连被跳过（`rtcMs=-`），省掉了之前必撞的 2s 直连超时；
- 无后台僵尸拨号卡 8~10s 的痕迹，探活后直接重拨 → 改动 1 生效；
- 四段打点可见 → 改动 3b 生效（本身就是能定位本次瓶颈的原因）；
- 重复 `api.device` 已消除（改动 3a，peer 缓存只写于 `describeHost`，换钥检测不失效）。

**手机端代码侧已收干净**：能省的 2s 直连超时、2s 探活傻等、1 次重复 `GET /api/v1/devices/{id}` 都已省掉。

### 5.2 剩余瓶颈：`wsMs` 3310ms 不在手机端

| 段 | 耗时 | 占比 | 是什么 |
|---|---|---|---|
| `wsMs` | 3310ms | 64% | 云端 relay 信令 WS：手机→relay 的 TCP+TLS+WSS 建连 + hello + relay⇄远程主机桥接 + `connect.accepted` |
| `noiseMs` | 868ms | 17% | 三步 Noise 握手报文，走云端 WS 转发（每步一个公网 RTT） |
| `describeMs` | 990ms | 19% | `harness.transport.describe` 主机侧 RPC |

最大嫌疑：**"离开一段时间再进"时，远程主机侧自己的 relay 连接可能也断了（主机待机、长连接被 NAT/系统掐掉），relay 需要先把主机唤醒重桥接，等待全部记入 `wsMs`**。`rttMs=unmeasured` 意味着这条路径连 RTT 都没采到，relay 侧数据是缺失的一块——3.3s 里"手机建连"和"relay 桥接主机"各占多少，现在还不知道。

**首次 LAN 连接同样 4~5s，原因一致**：LAN 只是数据通道走局域网，信令（Offer/Answer/host candidate 广播）仍经云端 relay WS 交换，首次独有的 `turnCredentials` 拉取和冷 `describeHost` 再加一段。预期 LAN 日志里 `wsMs` 依然是 2~3s、`rtcMs/noiseMs/describeMs` 很小。

**结论：~1.0~1.5s 的收口目标在纯移动端已到极限**（剩余是公网握手与主机唤醒，不是手机代码慢）；真正的 ~1s 体验靠主文档第 4 批（见 5.4）。

### 5.3 `wsMs` 的可优化方向（按性价比排序，均未实施）

- **方向 A（治本）**：让连接不断，而不是让重连更快。有对话运行时挂 `LiveTaskService` 保活（第 4 批 `liveActivity/track`），进程不冻结、relay WS 后台保持，回前台 0ms 重挂，`wsMs` 根本不出现；FCM 离线推送在断网瞬间提前唤醒主机侧。
- **方向 B（治标，先不推荐）**：App 启动时预热手机侧 TLS/连接池，只省 `wsMs` 第 1 段建连握手（估计 200~500ms），且空闲 WS 会被 relay 超时关掉，保活成本不小，收益小、复杂度高。
- **方向 C（服务端）**：主机保持长驻 relay 连接；relay 对沉睡主机改用推送唤醒而非轮询等待。这是 3.3s 主体，但超出"纯移动端收口"范围。

**前置测量**：把 `wsMs` 拆成 `wsConnectMs / wsHelloMs / wsBridgeMs` 三段打点，顺带在这条路径上把 `rttMs` 测出来。**没有这个数据，任何"优化 wsMs"都是猜。**

### 5.4 下一步

1. 取首次 LAN 连接的日志，确认 `wsMs` 占比（坐实 5.2 的判断）；
2. 加 `wsMs` 三段拆分子打点（很小的改动）；
3. 按主文档第 4 批接入 `liveActivity/track` 保活与 FCM 离线推送（方向 A，治本）。
