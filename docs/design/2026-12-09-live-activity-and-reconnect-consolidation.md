# 灵动岛 / FCM 离线推送与重连缓存收口清理任务书（2026-12-09）

> **用途**：本文件是可直接交接给执行 Agent 的清理规格书。针对 2026-12-08 ~ 12-09 多轮真机联调（`5c1d7ca`、`55acb8f`）暴露的“多真源打架、补丁叠补丁”问题，明确**清理哪些内容、具体怎么清理、分步执行顺序与验收标准**。

---

## 执行前置约束（必读）

1. **按 Batch 顺序逐批推进**：每完成一个 Batch 就跑对应单测并单独提交，不要把多个 Batch 混在一次大改里。
2. **禁止破坏的红线**：
   - **鸿蒙（OHOS）行为不变**：`operatingSystemProvider == 'ohos'` 的灵动岛路径在鸿蒙未迁移到 7-state `taskCard` 之前，不得删除或清空其 `activity` 字段。
   - **Android 16 / HyperOS 灵动岛系统约束**：通知槽 `LiveActivity.ID = 3083` 必须保持 `.setOngoing(true)`，否则终态会被系统踢出灵动岛；终态消失靠进 App / 查看会话主动撤卡 + `setTimeoutAfter(ENDING_TIMEOUT_MS)` 超时兜底。
   - **不做无关重构**：只清理下方清单列出的文件与符号，不顺手格式化或改动其他模块。
   - **测试夹具对齐真实协议**：涉及审批/事件/FCM payload 的单测，字段格式必须对齐 `packages/dsh_client/test/fixtures/` 与 `FcmPushDecision` 真实线格式，禁止按假设手造假字段。

---

## Batch 1：灵动岛与 FCM 离线推送收口（最高优先级）

### 背景与根因
当前 Android 3083 通知槽背后同时存在内存 `LiveActivity.taskCard`、原生持久化 `FcmRunRefStore` 和遗留宠物 `agent` 三个来源，导致“撤卡被 store 复活”“后台 FCM 推送被内存旧 `taskCard` 压死”“在线 `trackFocus` 与离线 FCM 互写倒退”等问题反复出现。

### 具体清理清单与改法

#### 1.1 明确区分“主动撤卡（dismiss）”与“冷启动空帧”，消灭 `content == null` 歧义
- **涉及文件**：
  - `app/lib/notify/notify_channel.dart`
  - `app/lib/state/live_activity_state.dart`（`liveActivityBridgeProvider`）
  - `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/NotifyPlugin.kt`
  - `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/LiveActivity.kt`
- **怎么清理**：
  1. 在 `LiveActivity.kt` 中增加明确的状态区分：冷启动未收到过 Dart 有效帧前才允许 `apply()` 从 `FcmRunRefStore.latestLiveCard()` 兜底重建；一旦 Dart 发来显式撤卡或 `clearSessionRunRefs`，直接清理对应 `(host, sessionId)` 并同步 `cancel(ID)`，不再靠“先 `await clearSessionRunRefs` 再 `live(null)`”这种隐式时序竞态来维持正确性。
  2. 清理 `live_activity_state.dart` 中分散在 `livePushProvider`、`petFocusProvider`、`appForegroundProvider` 三处监听器里的重复 `clearSessionRunRefs` 调用，收口为一个私有 helper（例如 `_dismissSessionCard(host, sessionId)`），统一保证“清 store + 通知原生”的顺序一致。
  3. 统一 `LiveActivity.kt` 中主通知（L314）与锁屏 `publicVersion`（L342）的 `setOngoing(true)` 及 `smallIcon` 策略，避免锁屏与解锁态行为不一致。

#### 1.2 把 `stateRank` 单调推进规则下沉到 `FcmRunRefStore.put()`
- **涉及文件**：
  - `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/FcmPushDecision.kt`（`stateRank`、`decide`）
  - `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/FcmRunRefStore.kt`（`put`）
  - `app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/notify/FcmRunRefStoreTest.kt`
- **怎么清理**：
  1. 当前 `FcmRunRefStore.put()` 只检查了 `revision < existing.revision`，未检查同 `revision` 下的 `stateRank`；若延迟的在线 `trackFocus` 写入同 `revision` 的 `running`，可能覆盖已写入的 `waiting_approval` / `done`。
  2. 在 `FcmRunRefStore.put()` 中复用 `FcmPushDecision.stateRank()`：当 `revision == existing.revision` 且新状态的 `stateRank < existingRank` 时直接 `return existing` 拒绝倒退覆盖。
  3. 在 `FcmRunRefStoreTest.kt` 补一条同 `revision` 下 `done -> running` / `waiting_approval -> running` 被拒绝的单元测试。

#### 1.3 清理 `taskOutcomesProvider` 僵尸终态与 `FcmPlanQueue` 残留
- **涉及文件**：
  - `app/lib/state/live_activity_state.dart`（`TaskOutcomesController` / `taskOutcomesProvider`）
  - `app/lib/state/fcm_register_state.dart`（`FcmPlanQueue`、L80-81 重复注释）
- **怎么清理**：
  1. 目前 `taskOutcomesProvider.notifier.record(sessionId, null)` 全仓库几乎未被调用，导致旧终态一直留在内存 map 里。在 L8 查看会话撤卡以及新轮次启动时，主动调用 `record(sessionId, null)` 清理对应会话的旧结果。
  2. 在 `FcmPlanQueue.enqueue()` 内部补上 `.catchError((Object _) {})` 兜底，防止未来 `_planBody()` 中任何未包裹的新增调用再次毒化整个串行队列；同时删掉 `fcm_register_state.dart` 第 80-81 行的重复注释。

#### 1.4 清理旧 4-state 宠物灵动岛（待鸿蒙迁到 7-state `taskCard` 后执行）
- **前置条件**：确认鸿蒙端不再读取 `LivePush.activity`。
- **涉及文件**：
  - `app/lib/notify/live_activity.dart`
  - `app/lib/state/live_activity_state.dart`（`liveActivityProvider`、`livePushProvider`）
  - `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/LiveContent.kt`（`pick` 中的 `agent` 参数与 legacy `kind` 解析分支）
  - `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/LiveActivity.kt`（`agent` 字段）
- **怎么清理**：删除 `liveActivityProvider` 与 `LiveContent.pick` 的 `agent` 回退路径，只保留 `phone ?: taskCard` 两个来源。**（鸿蒙未迁移前跳过 1.4，保持当前 `activity: enabled && !androidOnly` 门控即可。）**

### Batch 1 验收
- 桌面单测：
  - `(cd app && flutter test test/notify/ test/state/fcm_register_queue_test.dart)`
  - Android Kotlin 单测：`FcmPushDecisionTest`、`FcmRunRefStoreTest`、`LiveContentTest`
- 真机验证：
  1. 切后台（不杀进程）→ 收到审批 / 完成 FCM 推送 → 灵动岛立即切换为「待审批」/「已完成」；
  2. 点进 App 查看该会话（含：从列表点进、停在同会话切回前台、杀进程冷启动点进）→ 灵动岛立即消失，切回桌面不复活；
  3. 无任何运行中任务时返回桌面 → 不出现「运行中」孤儿岛，也不出现绿色 X 宠物岛。

---

## Batch 2：侧边栏重连与离线缓存解耦

### 背景与根因
`readListIdentityProvider` 强依赖在线 `relayAccountProvider` 的 `hosts` 列表和 `host.harnessVersion`；断网/重连时 `relayAccountProvider` 处于 `isLoading` 或 `listHosts()` 失败返回空列表，导致内存缓存 key 失效，且 `55acb8f` 仅解耦了磁盘缓存 `persistedDrawerListProvider`，内存缓存与 `hosts` 保留逻辑尚未收口。

### 具体清理清单与改法

#### 2.1 `relayAccountProvider` 刷新失败时保留上次已知主机列表
- **涉及文件**：
  - `app/lib/state/hosts_state.dart`（`RelayAccountController.build` / `refresh`）
- **怎么清理**：
  1. 检查 `RelayAccountController` 在网络失败（`catch` 设置 `hostsFailed: true`）或重新刷新的路径：若内存已有同一账号上一次成功拉取的 `hosts`，不要清成 `const []`，改为保留旧 `hosts` 并标记 `hostsFailed: true`。
  2. 仅在明确退出登录或切换账号时清空 `hosts`。

#### 2.2 把易变字段移出缓存身份 key，统一离线读取域
- **涉及文件**：
  - `app/lib/state/read_list_identity.dart`（`HostKind.relay` 分支，L238-247）
  - `app/lib/state/drawer_view_state.dart`（`_drawerDiskPath`、`persistedDrawerListProvider`、`drawerScopeProvider`）
- **怎么清理**：
  1. 将 `host.harnessVersion` 从 `ReadListIdentity` 中移除（插件升级不应导致本地对话列表缓存整体失效）。
  2. 核对内存缓存 `cache.get<CachedSessions>(key)` 与磁盘缓存 `persistedDrawerListProvider` 的作用域，确保两者在断网/重连期间使用一致的 `(account, hostKind, hostId, workspace)` 逻辑，不再出现“磁盘能读、内存读不到”或重连瞬间闪烁「正在重新连接…」。

### Batch 2 验收
- 桌面单测：
  - `(cd app && flutter test test/state/ test/ui/shell/)`（侧边栏与 read-list 缓存相关测试）
- 真机验证：
  1. 连上远程主机并打开侧边栏确认有对话列表；
  2. 断网 / 切飞行模式 / 杀进程冷启动后在重连期间打开侧边栏 → 应立即显示上一次的对话列表（只读态），而不是整页退回「正在重新连接…」。

---

## Batch 3：跨端审批同步与电脑端通知（单独仓库，勿混入 Android 清理）

> 本 Batch 涉及电脑端 / 引擎仓库（`../Xagent` 与 DSH 主进程），**不要在 Android 仓库里硬做绕行补丁**。

### 待排查与清理项
1. **原生 DSH 主进程审批 `cancel` 广播**：`../Xagent`（commit `1600197`）已补齐 ACP / Codex / ManagedAgent 三处 `$events/result` 后的 `cancel` 广播；需核查原生 DSH 主进程在一方回复审批后是否向其余客户端广播 `cancel`，若缺失则在 DSH 主进程补齐。
2. **电脑端未弹审批通知**：排查此前“改完代码后审核只出现在手机上、电脑没有审核通知”的问题，定位电脑端 Host 插件或前端在多客户端连接时的通知触发条件。
3. **未在手机打开过会话的 FCM 审批推送**：目前 `FcmPushDecision` 要求本地 `FcmRunRefStore` 已记录该 `runRef`（由打开会话触发 `liveActivity/track` 写入），否则按 `UnknownRunRef` 丢弃。若产品需要“电脑发起任务、手机从未点开过也收审批推送”，需在 Server + Host + Android 三端统一扩展协议，而不是绕过 `UnknownRunRef` 安全校验。
