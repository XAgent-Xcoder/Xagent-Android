# 灵动岛 / FCM 离线推送与重连缓存收口待办（2026-12-09）

> 背景：2026-12-08 ~ 12-09 多轮真机联调（commit `5c1d7ca`、`55acb8f`）暴露出两块跨层区域因新旧逻辑并存、多真源叠加导致的反复回归。本文档记录后续需要统一收口的架构项，供稳定后集中清理，避免继续以局部补丁叠加复杂度。

---

## 1. 灵动岛与 FCM 离线推送：统一为单一真源

### 当前问题
同一个 Android 通知槽（`LiveActivity.ID = 3083`）背后历史上叠加了三套状态来源，彼此缺少清晰所有权：
1. **新版 Dart 7-state 任务卡**：`app/lib/notify/task_card.dart`、`app/lib/state/live_activity_state.dart`
2. **旧版 Dart 4-state 宠物灵动岛**：`app/lib/notify/live_activity.dart`（`liveActivityProvider`），目前已在 Android 上通过 `livePushProvider` 屏蔽，仅保留给鸿蒙（OHOS）
3. **Android 原生离线存储**：`FcmRunRefStore.kt` + `FcmPushService.kt` + `LiveActivity.kt`

典型冲突：
- `LiveActivity.apply()` 同时读取内存 `taskCard` 与持久化 `FcmRunRefStore`，无法天然区分“冷启动首帧为空”与“Dart 主动撤卡”，以及“进程未杀时后台 FCM 推送比内存 `taskCard` 更新”。
- `FcmRunRefStore.put()` 只做了 `revision < existing.revision` 校验，未与 `FcmPushDecision.stateRank()` 共享同一套单调推进判定。
- `LiveActivity.kt` 锁屏 `publicVersion` 与主通知的 `setOngoing` 策略、以及终态可滑掉 vs Android 16/HyperOS 灵动岛要求 `ongoing=true` 的取舍，目前靠散落约定维护。

### 收口目标
1. **原生侧单一渲染入口**：让 `LiveActivity` 维护带时间戳/版本单调性的统一状态槽，明确区分：
   - Dart 在线推送（显式 `update` / 显式 `dismiss(host, sessionId)`，不再把 `taskCard = null` 既当“冷启动空帧”又当“主动撤卡”）；
   - FCM 离线推送（与在线态共享同一套 `(revision, stateRank)` 单调推进规则，直接覆盖较旧的内存态）。
2. **合并单调校验**：把 `FcmPushDecision.stateRank` 下沉为 `FcmRunRefStore.put()` 与 `FcmPushDecision.decide()` 共用的规则，消除在线 `trackFocus` 与离线 FCM 互写倒退的可能。
3. **清理旧宠物灵动岛耦合**：在鸿蒙端迁到 7-state `taskCard` 后，移除 `LiveContent.pick` 中旧的 4-state `agent` 分支与 `liveActivityProvider`，彻底消灭两套岛并存。
4. **收口 `taskOutcomesProvider` 生命周期**：明确在会话查看（L8）或新轮次开始时清理 `taskOutcomesProvider` 中的过期结果，不留僵尸终态。

### 涉及文件
- `app/lib/notify/task_card.dart`
- `app/lib/state/live_activity_state.dart`
- `app/lib/state/live_activity_track_state.dart`
- `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/LiveActivity.kt`
- `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/LiveContent.kt`
- `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/FcmPushDecision.kt`
- `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/FcmRunRefStore.kt`
- `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/FcmPushService.kt`

---

## 2. 侧边栏重连与离线缓存：解耦在线身份校验

### 当前问题
- `readListIdentityProvider`（`app/lib/state/read_list_identity.dart`）要求 Relay 主机必须从在线 `relayAccountProvider` 的 `hosts` 列表里查到 `pinned` 主机与 `fingerprint`，且将 `host.harnessVersion` 编入缓存 key。
- 重连、冷启动或 `listHosts()` 短暂超时期间，`relayAccountProvider` 处于 `isLoading` 或返回空 `hosts`，导致 `readListIdentityProvider == null`，进而让内存缓存和原先的磁盘缓存一起失效，侧边栏直接退回「正在重新连接…」。
- `55acb8f` 已解除 `persistedDrawerListProvider` 对 `readListIdentityProvider` 的强依赖，但内存缓存与身份 key 的耦合仍在。

### 收口目标
1. **区分“稳定存储域”与“在线鉴权版本”**：
   - 离线可读缓存（侧边栏列表、会话快照）统一以稳定的 `(account, hostKind, hostId, workspace)` 为读取域，仅在明确退出登录或换账号时清空；
   - 不把易变字段（如 `host.harnessVersion`）编入缓存 key，避免电脑端插件升级后缓存整体失效。
2. **`relayAccountProvider` 刷新期间保留上次已知主机列表**：网络抖动或 `listHosts()` 失败时标记 `hostsFailed`，但保留最近一次成功的主机清单，避免依赖方瞬间把已绑定的主机判成不存在。

### 涉及文件
- `app/lib/state/drawer_view_state.dart`
- `app/lib/state/read_list_identity.dart`
- `app/lib/state/hosts_state.dart`
- `app/lib/ui/shell/sessions_drawer.dart`

---

## 3. 跨端审批同步与通知边界（需与 Host / 电脑端协同）

### 当前状态与遗留边界
1. **原生 DSH 会话审批同步**：本轮 `../Xagent` 插件补齐了 ACP / Codex / ManagedAgent 三处 `$events/result` 后的 `cancel` 广播；原生 DSH 主进程侧仍需确认是否在一方回复审批后向其余已连接客户端广播 `cancel` 帧。
2. **电脑端未弹审批通知**：此前反馈“改完代码后审核只出现在手机上、电脑没有审核通知”，该逻辑在电脑端 Host / 前端，需单独排查。
3. **电脑端发起、手机从未打开过的会话**：当前 `FcmPushDecision` 强制校验本地 `FcmRunRefStore` 中存在 `runRef`（`UnknownRunRef` 静默丢弃），属于设计约束；如需支持“手机从未点开过也收审批 FCM”，需在协议层补充自动登记或轻量化摘要。

---

## 4. 工程纪律约定（避免再出现“修一处崩一处”）

1. **先定唯一真源再改代码**：凡是涉及通知、缓存、连接状态的改动，先列出所有读写方，能删旧路径直接删，不靠新增平行 `if` 分支绕开。
2. **单测夹具以真实抓包为准**：协议/事件类回归测试必须对齐真实引擎抓包字段（如 `packages/dsh_client/test/fixtures/`），避免按实现假设手造假数据导致单测假绿。
3. **小步真机闭环**：跨 Dart / Android 原生 / 系统灵动岛 / 弱网重连的改动，每次聚焦 1–2 个问题完成真机验证，不把多条互相干扰的补丁混在一轮里叠加。
