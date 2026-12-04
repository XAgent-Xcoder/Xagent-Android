# Android 全会话实时活动、后台保活与离线推送方案

状态：在线 7 态归约器（`app/lib/notify/task_card.dart`、`live_activity_state.dart`）与 Kotlin 通知渲染、1 小时终态窗口、紧凑胶囊状态词及普通卡降级（`LiveContent.kt`、`LiveActivity.kt`）已合入。**第 1 批已完成**：`LiveTaskService` 任务期前台保活（与 3083 卡合一、终态 `STOP_FOREGROUND_DETACH` 保留 1 小时结果卡）、本机引擎终止/进程重启后残留 running 卡收敛为 `ended`、`DshService` 启动清陈旧卡、卡片可见性真机四修（0×0 图标崩溃、空标题拒绝、`running` 信号缺口、缺 `requestPermission` 通道）与岛顶品牌 X 采纳门（`8dcd70a`、`2094bdb`）；灵动岛表面四项验收通过（锁屏/切 App 卡片存活、一卡两用、终态 `STOP_FOREGROUND_DETACH` 1 小时窗口、引擎终止陈旧卡收敛，§5.1）。**第 2 批已实现**（单测覆盖）：kick 探活 2s 预算与在飞周期探活的预算去重、已配对 Host `describeHost` 单机直查（绕过全量 `listHosts`）、恢复重拨串行快切（蜂窝 0s 直走 Relay、Wi-Fi 2s 直连探针 + 跳过 TURN + `honorServerTimeout:false` 拦截服务端 15s 抬升）、最近活跃会话按 `account + host + sessionId` 隔离的本地脱敏快照缓存（冷启动 0ms 首屏，`chat_snapshot_cache.dart`）、侧边栏会话列表同隔离维度落盘（`drawer-*.json`，断联/冷启动立即显示上次确认的只读列表，`read_list_data.dart` + `drawer_view_state.dart` 离线兜底）、正文暖缓存移到无连接提前返回之前（冷启动无 client 时也能 0ms 渲染正文）、主机状态流先订阅后快照（连接在旧快照与流订阅间隙完成时，广播流的 `connected` 帧不再被丢，底部状态不再卡「正在重连」，对齐 iOS `999ff6d`）及通知设置页后台省电放行入口。**第 2 批已真机验证**（Pixel：杀进程冷启动侧边栏列表 + 最近会话正文 0ms 秒开、底部状态即连即显示「已连接」）；已配对主机恢复重连的 LAN 耗时已定位并修复（恢复模式跳过无用的 ICE 凭据拉取，真机复测 7.7s → 6.4s，§5.1），剩余为探针前 REST 与 WS 握手串行往返，并行化为下一步。**第 2 批剩余**：`snapshotFirst` 网络快照先行（连上 Host 不等历史缺口补齐即可交互，未实现）、空闲自动同步对话记录（需求定稿于 §6.2，代码已完成、单测覆盖、真机待验）。第 3、4 批（Host 插件/Server 跟踪与上报、FCM 离线推送）未开始。

适用范围：Xagent Android 当前支持的所有对话，包括本机 DSH、远程原生 DSH、Claude Code、Codex，以及通过同一会话接口接入的其他来源（本仓 `app/ios` 为上游历史遗留目录，Android 构建不读取，iOS 由独立仓库维护）。[现有 Android 实时活动设计](live-activity.md)记录了早期实现、厂商调研及真机结论。

**分发与区域策略。** 当前采用 APK 侧载分发，不上架国内应用商店；主要面向欧美、新加坡等全球 GMS 市场，同时兼顾国内多厂商 Android 设备：
- **切桌面、切换其他 App、锁屏期间（覆盖全球与国内全部机型）**：通过「任务运行期前台服务 + 实时活动通知合一」（§2.1）保活进程与长连接，保证灵动岛/常驻卡实时更新、返回 App 零等待。
- **进程被系统回收或划掉后台后（面向全球 GMS 机型）**：接入 Google FCM 高优数据推送，在 Flutter 未启动时由原生层直接更新任务卡；无 GMS 的国内设备自动静默降级跳过，不接入需商店上架与企业白名单的国内厂商私有推送（国内用户手动划掉后台暂不作离线唤醒要求）。

## 1. 用户如何使用

用户在手机上的任一会话开始一轮任务，或打开电脑上正在运行的原会话，手机即跟踪这一轮。返回桌面、切换应用或锁屏后能辨认 Xagent、在灵动岛/状态栏胶囊或锁屏卡看见任务实时状态；需要处理时，点通知，解锁后进入原主机的原会话；再次切回 App 时立即可读并快速恢复实时同步，无需长时间等待重连。电脑先处理了审批，手机也同步显示处理后的状态。运行中的本机 DSH 会话享有同样的卡片、审批、回答、结果展示和点击体验。

沿用 Android 的单张主任务卡。手机切换到另一个运行中的会话时转移主卡；其他会话仍按各自的通知偏好投递审批或提问。普通切后台、锁屏不解除跟踪。已绑定主机上、手机从未打开过的新会话是否主动建卡，属于按主机订阅新任务的另一项能力。本方案采用手机发起或打开会话时跟踪的规则，所有 harness 共用该入口。

## 2. 三种执行位置，共用一套状态

| 会话及执行位置 | 在线状态来源 | 断线或进程回收后 |
|---|---|---|
| 本机 DSH，任务在手机引擎运行 | 使用既有 DSH 会话流、待处理请求和轮次结束记录。由本机运行时产生状态，按会话与轮次更新。 | 区分 Activity 退出、App 进程回收、本机引擎终止。`DshService` 存活时进程与单例 `FlutterEngine` 继续运行并刷新原生通知；引擎一并终止时，下次启动回读落盘记录，收敛为真实结果或 `ended`。 |
| 远程原生 DSH，任务在电脑执行 | 把 DSH 的运行、审批、提问、结束事件接入 Host 的轮次跟踪与上报。覆盖手机连接存活和离线两种情况。 | 任务运行期由前台服务保活连接（§2.1）；进程回收后，支持上报的 Host 通过 `agent.xcodex.vip` Server 经 FCM 向 GMS 手机推送。无 GMS 设备、旧 Host 或纯直连 SSH 主机在恢复连接后回读校正。 |
| 远程 Claude Code、Codex 等受管会话 | 复用 Host 已有的轮次快照、状态采集和订阅许可。检查各来源的停止、失败及等待事件。 | 复用相同的运行期前台保活、Android FCM 设备订阅、远程投递和重连校正。能力由连接和协议判断；harness 名只作展示。 |

Android 的 `app/lib/notify/chat_alerts.dart` 负责恢复 pending 请求、读取真实轮次结果（`_onAlert` 写入 `taskOutcomesProvider`），并将 `aborted` 识别为停止、`max-tokens` 归为完成。`app/lib/notify/task_card.dart` 按粘性主任务归约 7 态卡片，与 `app/lib/notify/live_activity.dart` 的宠物状态并行，宠物继续消费相同事件。

iOS 的 `host_live_activity_state.dart` 只对远程 managed 会话调用 `managedAgent/trackLiveActivity`。Android 复用快照格式、重连校正和轮次规则；远程原生 DSH 还需要在 Xagent Host 插件或引擎桥增加等价的跟踪入口、事件采集和离线补报。只移植 iOS 的 managed 判断会漏掉 DSH。

### 2.1 任务运行期前台保活与多厂商适配

**底座条件。** 当前 APK 保持 `targetSdk = 28`（非商店包，不受高 targetSdk 后台启动前台服务拦截及 6 小时超时限制），且 `MainActivity.kt` 已将 `FlutterEngine` 放入进程级单例缓存（`shouldDestroyEngineWithHost = false`）。只要进程不被系统 Freezer 冻结或回收，哪怕 Activity 退后台销毁，Dart 层的长连接、聊天缓存和任务卡状态机仍在内存实时运行。此前纯远程连接（未开启桌宠 `PetOverlayService` 时）缺少前台服务，切后台或锁屏几分钟即被冻结断网。

**前台服务与灵动岛通知合一（`LiveTaskService`）。**
- 当 `LiveContent` 处于非终态（`running`、`waiting_approval`、`waiting_input`、`phone`）时，自动拉起轻量前台服务 `LiveTaskService`（`foregroundServiceType="specialUse"`，持有受限 `PARTIAL_WAKE_LOCK`），直接绑定 `LiveActivity.kt` 现有的 `ID = 3083` 任务卡通知调用 `startForeground`——一卡两用，绝不多出第二条常驻通知。
- 任务一旦进入终态（`done`、`failed`、`stopped`、`ended`）或被取消，立即 `stopForeground(STOP_FOREGROUND_DETACH)`、释放 `WakeLock` 并 `stopSelf()`，将结果卡留在系统通知栏/岛内走 1 小时终态窗口，空闲状态零后台耗电。
- 本机引擎任务运行时与既有 `DshService`（`ID = 3080`）协同；若进程被强杀导致本机引擎终止，下次启动回读会话日志，清理陈旧“运行中”状态。

**多厂商展示表面与后台引导。**
- **标准进岛机型**：只写一套 Android 16 原生 Live Updates（`POST_PROMOTED_NOTIFICATIONS` + `android.requestPromotedOngoing`），不接悬浮窗、不叠多厂商私有 SDK；各家按是否已打通原生映射自动分档。OPPO/一加 ColorOS 16+ 与小米 HyperOS 3.0.300+ 由系统接管并**居中上岛**；原生 Android 16 / Pixel 显示在**状态栏左上角**——这是原生系统的默认排版，不是渲染 bug，同一套代码换到国产已映射 ROM 上即居中。三星 One UI 8 走同一原生 API 居中，但默认被 Now Bar 白名单拦截，需上架后向三星申请。HyperOS 1~3 获准时同步附带 `XiaomiFocus.kt` 焦点通知模板。部分荣耀、vivo 版本未全面映射，按下一档降级。
- **不支持进岛机型**（Android 15 及以下、国行 OriginOS 6 等未开放标准提升的 ROM）：降级为前台服务置顶常驻任务卡展示在锁屏与通知栏顶部，保留品牌图标、7 态着色图标、正计时器与点击回跳。
- **系统开关与省电引导**：对默认关闭“实时活动提升”的 ROM（如部分 ColorOS 16）引导跳转 `ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS`；对国产 ROM 联动 `background_guide_page.dart` 引导开启电池“无限制”及后台联网放行。

## 3. 卡片状态与视觉

| 真实状态 | 显示与图案 | 行为 |
|---|---|---|
| running | 运行中 · 蓝色闪电 | 有可靠开始时间时使用系统计时器。重连和子代理活动沿用主轮开始时间。 |
| waiting_approval | 待审批 · 琥珀色盾牌 | 点击进入对应审批；同一请求只发一次有声或振动提醒。 |
| waiting_input | 待回答 · 紫色问号 | 点击进入对应问题；另一端答完后同步最新状态。 |
| done | 已完成 · 绿色圆圈对勾 | 确认成功（含 `completed` 与 `max-tokens`）后展示。完成提醒消失后仍可点击结果卡。 |
| failed | 出错了 · 珊瑚红叉号 | 查看原会话错误详情。 |
| stopped | 已停止 · 银白停止符 | 由明确中止事件（`aborted`）触发。 |
| ended | 已结束 · 灰色方形停止符 | 已确认结束、具体结果未知时使用。网络中断本身不能产生终态。 |

**展示层级。** 紧凑灵动岛/状态栏胶囊以白色单色品牌标志 `xagent_mono` 为 `smallIcon`，恒显短状态词 `shortCriticalText`（运行中也显示状态词而非仅剩图标）。锁屏与展开通知以染色后的 7 态模板图为 `largeIcon`，有可靠元数据才附加 DSH、Claude Code 等来源。系统允许展示详情时可显示会话标题；隐藏敏感内容时（`publicVersion`）只展示品牌及通用状态。明暗主题、大字体和 TalkBack 下，用户都应能区分待审批与待回答。中英文使用现有本地化入口（`live_zh.arb` / `live_en.arb`）。

**展示位置。** 复用 `LiveActivity.kt`、`LiveContent.kt` 和 `XiaomiFocus.kt`。支持并已允许提升时请求系统 Live Update；小米获准时使用焦点通知模板；普通通知可用但不能提升时，仍发布一条普通任务卡（对原设计“无法提升就取消通知”的明确调整）。保留手机操控优先级、停止按钮以及任务结束后恢复会话卡的行为。

**终态窗口。** 已对齐为一小时（`LiveActivity.ENDING_TIMEOUT_MS = 3_600_000L`）：远程推送携带同一终态的固定过期时间，本机按首次确认终态的时间计算；重复消息不续期。用户关闭活动、手动移除或开始新轮时可提前清理。计时归零和迟到的结束消息均只处理原轮。客户端与服务端使用一致配置。

### 已从 Xagent-IOS 仓库同步的设计资源

来源仓库为同级目录 `../Xagent-IOS/`（核对版本 `62c41a8`），资源已复制到 `app/android/app/src/main/res/drawable/` 随 Android 工程提交：

| 内容 | iOS 仓库路径 | Android 落点与用法 |
|---|---|---|
| 视觉规范及参考图 | `docs/superpowers/specs/2026-11-30-ios-live-activity-visual-design.md` | 对照品牌层级、状态文字、图案和结果保留方式，适配 Android 系统模板。 |
| 已落地视图 | `app/ios/LiveActivityWidget/LiveActivityViews.swift` | 对齐七态文案、状态色（`#5CBFFF` / `#FFC74D` / `#C79AFF` / `#5BE68C` / `#FF8C80` / `#D9D9D9` / `#999999`）、计时及空间取舍。 |
| 青色双色折带 X | `app/ios/LiveActivityWidget/Assets.xcassets/XAgentMark.imageset/XAgentMark.png` | `drawable/xagent_mark.png`，保留原色透明底。 |
| 七态透明图案 | `Assets.xcassets/` 下 `stateRunning`、`stateApproval`、`stateQuestion`、`stateDone`、`stateFailed`、`stateStopped`、`stateEnded` | `drawable/state_*.png`，运行时按状态色 `PorterDuff.Mode.SRC_IN` 着色作为 `largeIcon`。 |
| Android 单色标志 | `Xagent-Logo/04_Android/res/drawable/xagent_mono.xml` | `drawable/xagent_mono.xml`，用作任务卡通知状态栏单色 `smallIcon`。 |

## 4. 客户端、Host 与 Server 的架构契约（与 iOS 四端对齐）

1. **接通在线状态与统一跟踪接口。** Host 新增全会话统一跟踪接口 `liveActivity/track`（输入 `sessionId`，保留 `managedAgent/trackLiveActivity` 兼容旧端；旧 Host 缺少新接口时托管会话回落旧接口），原生 DSH、Claude Code、Codex 统一返回 `{ runRef, state, revision, occurredAt, sinceMs, source }`，无活跃轮次返回明确可识别结果。手机发起、打开运行中会话、连接晚于页面就绪都触发首次取快照；持续更新由真实会话事件或服务器投递触发。
2. **统一状态归属与换卡条件。** 跟踪目标包括账号、本机或远程 Host、会话和轮次，手机和 Host 保留 `sessionId ↔ runRef` 映射。远程由 Host 分配 `runRef` 并递增 `revision`；本机使用可从引擎记录恢复的轮次标识与事件序号。手机从运行中的会话 A 切换到候选会话 B 时，先查询 B 的 Host 快照，**仅在确认 B 有活跃轮次且返回时用户仍停留在 B** 才替换 A；浏览空闲历史、查询失败、查询期间已切到 C 或 B 刚结束的迟到结果均保留当前有效卡。快照和订阅交接按版本校正，补齐注册期间已发生的状态变化。
3. **Android 系统通知、保活与跳转。** 在线事件和原生推送使用同一更新判断，持久化活动归属、已接受版本与过期时间；非终态期间由 `LiveTaskService` 绑定同一通知保活，终态立即解绑停服务。点击复用 `ChatNotifier.sessionIntent` 的主机、会话及可选请求标识（普通推送冷启动后由持久化映射或经授权的 Host 查询解析回原会话）；冷启动先展示本地缓存并恢复账号与连接，再打开原会话核对请求是否仍待处理。已解绑或会话已删除时给出可理解的结果。
4. **远程离线送达与逐设备独立提醒（Server 接口与 iOS 平级隔离）。** 上游采集由 Host 共用一份 `liveActivity/track`，下游推送接口按平台平级分开：iOS 继续走 `/api/v1/ios/liveActivity/*`；Android 独立走 **`POST /api/v1/android/fcm/register`（提交 `{ fcmToken, prefs }`）与 `POST /api/v1/android/fcm/unregister`（提交可选 `{ fcmToken, runRef }`）**，整机只存一个长效 `fcmToken`，每轮任务直接复用 Host 登记的 `(runRef, deviceId)` 订阅许可（手机每轮零额外注册请求）。状态首次跃迁进入 `waiting_approval`、`waiting_input`、`done` 或 `failed` 时，Server 按 `(deviceId, runRef)` 独立判定单次提醒（`alert: "1"`，同状态新 `revision` 为 `"0"` 仅静默刷卡；恢复 `running` 后再进入等待可再次提醒）。Android 端通过单条 **FCM HTTP v1 Data-only Message**（禁止带顶层 `notification` 字段）驱动原生 `FirebaseMessagingService` 在 Flutter 未启动时校验账号与 `(runRef, revision)` 单调性、查本地 `dsh_live` 持久化的 `runRef ↔ { host, sessionId, title }` 映射并刷新 `LiveActivity.kt` 与提醒；无 GMS 的设备静默检测跳过，不报错、不后台轮询重试。严守端到端加密红线：Server 与 FCM 载荷只含脱敏控制字段（`v`、`hostDeviceId`、`runRef`、`revision`、`state`、`source`、`occurredAt`、`sinceMs`、`expiresAt`、`alert`），**绝不传输 `sessionId`、会话标题、提示词、文件路径和审批参数**。
5. **接入设置与恢复。** 通知总开关、实时活动开关、终态偏好和系统权限共同决定展示。关闭时撤卡、停 `LiveTaskService` 并停止对应远程投递；重新开启、回前台或重连时查询当前任务。手机操控通知继续按最高优先级工作。

## 5. 验收用例

基础用例 1、3、4、5、6 分别在本机 DSH、远程原生 DSH、Claude Code、Codex 执行。电脑发起、远程投递与多设备场景按对应执行位置验证。后续新增会话来源沿用同一套契约。

| 用例 | 操作 | 通过标准 |
|---|---|---|
| 1. 手机开始与锁屏保活 | 打开空闲会话，发出任务后返回桌面、切换其他 App 并锁屏 | `LiveTaskService` 共用同一张卡保活连接，不出现第二条常驻通知；灵动岛/任务卡实时显示运行及正确计时，标题和来源相符；进入终态后前台服务与 WakeLock 立即释放。 |
| 2. 电脑开始 | 分别在电脑上的 DSH、Claude Code、Codex 启动任务，稍后用手机打开 | 显示已有消息和原轮已用时间；手机继续发言后电脑原会话可见。 |
| 3. 审批与回答 | 分别触发审批和提问，先在手机处理，再重复一次由电脑或另一已连接客户端处理 | 两种等待容易辨认，手机进入正确请求，已处理的请求不能重复提交。 |
| 4. 四类终态 | 分别触发成功、失败、中止及结果未知的已结束事件 | 文案与真实原因一致，计时停止；完成提醒消失后结果卡在 1 小时窗口内仍可打开，到期撤卡。无法由真实 harness 触发的状态用协议样例补测并标明。 |
| 5. 两轮和子代理 | A 完成后立即发起 B，延迟投递 A 的终态及撤卡，重复 B 的旧版本；启动子代理 | B 的状态、计时和卡片不受影响；重复投递不重复提醒。 |
| 6. 导航与展示 | 分别从前台、后台、冷启动点通知；检查锁屏隐私、长标题、大字体、明暗主题 | 进入原主机与原会话；系统解锁前只显示允许的内容。图案无实心色块、裁切或错色，关键状态可读。 |
| 7. 远程离线送达（GMS/FCM） | 在具备 GMS 的手机上跟踪远程 DSH、Claude Code、Codex，确认 App 进程已被回收，再在电脑上触发审批与完成；另在无 GMS 设备检查降级 | GMS 设备重新打开 App 前任务卡已刷新并提醒，点击恢复原会话；无 GMS 设备无崩溃、无异常重试耗电。系统设置里的强行停止另记。 |
| 8. 本机生命周期 | 分别让页面退出、回收 App 进程、终止本机引擎；记录引擎是否仍运行 | 引擎存活时按其实际事件更新；引擎已停时不虚报远程送达或运行成功。重开后回读并清理陈旧卡片。 |
| 9. 断网与极速重连 | 手机切网或离线期间让远程任务推进/结束；另测 Host 断网后完成再恢复。用旧 Host、纯直连各测一次 | 返回 App 首屏立即展示已有对话，1~2 秒内恢复在线同步并收敛到最新状态，过期请求不再弹出。 |
| 10. 并发与绑定 | 两个 Host 使用相同会话标题，两台手机订阅，切换主卡、轮换 FCM token、解绑其中一台并退出账号 | 主卡与审批各归原任务；解绑后另一台正常接收，旧 token 与旧账号无法恢复已清除的卡。 |
| 11. 系统能力与回归 | 在可提升设备（Pixel / HyperOS 3.1+ / ColorOS 16 / MagicOS 10）、小米焦点通知设备和仅普通通知设备验证；关闭再恢复权限；并发启动手机操控 | 分别看到对应系统表面，关闭即撤卡停服务，重新允许可恢复。手机操控优先且停止按钮只作用于对应操控任务。 |

**交付判定。** 自动化覆盖状态映射、前台服务启停边界、快照与事件交接、乱序、重复、解绑、过期清理及重连探测预算；模拟器覆盖布局与冷启动缓存导航。真机覆盖锁屏保活、GMS 进程回收后 FCM 推送、无 GMS 静默降级、锁屏隐私与通知提升。验收记录附机型与系统版本、Host／App 版本、任务来源、推送通道，以及“远程会话锁屏保活上岛审批”和“GMS 进程回收后 FCM 推送、点回原会话秒开”的录屏。

### 5.1 真机验证点（自动化与模拟器覆盖不到）

自动化只验协议与状态机；系统表面、ROM 后台行为、推送送达只能由真机证明。以下按批次列出，标注当前验证状态。

**第 1 批 · 灵动岛卡片表面（已合入，灵动岛验收通过）**

| 验证点 | 真机观察 | 状态 |
|---|---|---|
| Pixel（Android 16 原生）卡片位置 | 状态栏**左上角**，AOSP 默认排版，非 bug | ✅ 已验 |
| 国产 ROM（ColorOS 16+ / HyperOS 3.0.300+）卡片位置 | 系统接管后**居中上岛**，同一套代码 | ⬜ 待验（需对应 ROM 真机） |
| 锁屏 / 切 App 期间卡片存活 | 息屏或按 Home 后灵动岛/锁屏卡仍在、计时继续走（`LiveTaskService` 保活） | ✅ 已验（带正常保活服务的包，切后台与锁屏数分钟卡存活、计时不中断） |
| 卡片可见性（真机丢卡/必崩四修） | `tintStateIcon` 0×0 位图崩溃被 `runCatching` 吞掉（通知完全发不出）、空标题被 `isNotBlank` 拒绝、`running` 信号仅经 `myRun` 识别、缺 `requestPermission` 插件通道（`2094bdb`）；岛顶品牌 X 而非宠物爪印——采纳门桥到主机级 run 信号（`8dcd70a`） | ✅ 已验（修复后真机可见品牌 X 卡片） |
| 一卡两用 | 任务运行期只有一条常驻卡；终态后不再新增第二条通知 | ✅ 已验（运行期单条常驻，终态后无新增通知） |
| 终态 `STOP_FOREGROUND_DETACH` | 结果卡保留 1 小时，前台服务停止不吞卡 | ✅ 已验（终态后结果卡驻留，前台服务与 WakeLock 释放） |
| 本机引擎终止 / 进程强杀 | 残留 running 卡收敛为 `ended`；重启后 `DshService` 清陈旧卡 | ✅ 已验（强杀后残留 running 卡收敛为已结束，重启清陈旧卡） |

**第 2 批 · 冷启动与恢复重连（已合入，部分已验）**

| 验证点 | 真机观察 | 状态 |

| 验证点 | 真机观察 | 状态 |
|---|---|---|
| 杀进程冷启动 · 侧边栏列表 | 0ms 显示上次确认的会话（`drawer-*.json` 离线兜底），不显示「正在重连」空态 | ✅ 已验 |
| 杀进程冷启动 · 会话正文 | 打开**已缓存**（打开过）的会话，正文 0ms 可读，不等隧道建连 | ✅ 已验 |
| **正文缓存覆盖范围（实测缺口）** | 杀掉后台后冷启动，只有最新打开过的会话正文秒开；连接建立前点击侧边栏进入其他会话，正文不展示、仍白屏等待。正文缓存目前按会话写入（打开过才有），列表投影与正文是两层。由 §6.2「空闲自动同步对话记录」需求补齐：空闲窗口为最近活跃的前 N 个会话后台落盘正文 | ✅ 代码已完成、单测覆盖、真机待验——空闲同步器已实现（`idle_sync.dart`：触发门 + 拉取决策 + 单会话 pass + Riverpod 控制器，26 条单测全过，控制器端到端证明缓存落到冷启动会读的同一 relay scope）；真机验收待装新包后复测（杀进程冷启动、打开**从未在本机打开过**但最近活跃前 10 内的会话，正文 0ms 可读；同步期间锁屏/切后台即停且不留半成品缓存；退出账号后目录清空） |
| 冷启动底部主机状态 | 连接建立后立即显示「已连接」，`connected` 帧不再丢失（对齐 iOS `999ff6d`） | ✅ 已验 |
| 已配对主机恢复重连（LAN/Wi-Fi） | direct 探针 2s、跳过 TURN、超时即 Relay，总连接 ~4s 内 | ✅ 已修已验——原 7.7s 根因是恢复模式仍调 REST `turnCredentials` 拉 ICE 凭据（同 LAN 用 host 候选即可），改为恢复模式跳过；真机复测 **6432ms**，直连探针在预算内成功（路径 LAN 非 Relay，2s 预算未烧满），剩余耗时是探针前的 `api.device` REST 与 WS 控制通道握手两段串行往返，下一步并行化两者。首次连接全阶梯（20s）仍属设计内 |
| **20s 连接耗时排查** | 截图 `LAN/P2P 直连超时 → Relay`、20012ms（≈8s direct + 10s TURN + 2s relay）。TURN 在路径里说明那一刻 `isRecovery==false`，即**首次连接**（尚未 pin、`trust != pinned`）——首次走设计内全阶梯（8s 直连 + TURN 打洞），配对后下次才快切。结论：**非 bug，行为符合设计**。真正的快切路径是已配对恢复重连（上一条，7.7s → 已修待验） | ✅ 已结案（首次连接全阶梯，设计内） |
| 蜂窝路由恢复重连 | 无 LAN 候选，direct 0s 直走 Relay | ⬜ 待验（需蜂窝环境） |

**第 3/4 批 · 离线推送（未实现，真机预置）**

| 验证点 | 预期 | 状态 |
|---|---|---|
| GMS 设备进程回收后 FCM 更新卡片 | 划掉后台/系统回收，远程任务跃迁到等待审批/完成时由 FCM 刷新卡片，点击回原会话秒开 | ⬜ 未实现 |
| 无 GMS 设备静默降级 | 不报错、不后台轮询重试 | ⬜ 未实现 |
| 锁屏隐私与通知提升 | 系统解锁前只显示允许内容；`POST_PROMOTED_NOTIFICATIONS` 授予后上岛 | ⬜ 待验 |

## 6. 长时间离开后恢复远程原会话（秒开缓存与极速重连）

> **~1s 极速重连收口子方案（2026-12-03）**：针对真机复测剩余 ~6s 耗时的逐毫秒拆解与四项收口改动（`700ms` 探活 + 立即重拨掐断后台僵尸拨号、`_directCooldown` 延长至 30 分钟、消除相邻重复 `api.device` 请求与 `setupMs` 子阶段拆解、合入 `snapshotFirst = true`），详见 [2026-12-03-subsecond-resume-reconnect.md](2026-12-03-subsecond-resume-reconnect.md)。

用户痛点：在手机上打开电脑会话，按 Home、切换应用或锁屏，离开较久或网络切换后再次进入 App，界面长时间显示“重新连接”，无法马上看到实时同步的消息。适用于远程 DSH、Claude Code、Codex 等会话。

### 6.1 已定位的代码级耗时根因

1. **唤醒探活超时过长（干等 10 秒）**：回前台或切网时 `network_watch.dart` 触发 `kick()` → `relay_backend.dart` 调 `probe()` → `packages/dsh_remote` 的 `tunnel_carrier.dart` 在旧隧道发送 `harness.transport.describe`，默认 `healthTimeout = 10s`。锁屏期间底层 Socket/NAT 失效后，必须傻等 10 秒超时才判定断开并启动重连。
2. **重连前冗余串行查全量主机**：`RelayHostLink._connectOnce` 的 `resolveHost` 每次刷新整表，且冷启动时 `DshRemoteRelayBackend._hosts` 内存表为空会再次触发 `listHosts()`（先拉列表再并发查全部设备描述），随后 `remote_account.dart` 的 `_openHostSessionOnce` 第一步又按目标 ID 单独调一次 `api.device(token, host.id)` 核验角色、公钥格式、固定公钥与在线状态，造成重复串行 RTT。
3. **选路串行等待 ICE 超时与 Server 抬升陷阱（异地 Wi-Fi 最坏可达 30s+）**：同一客户端 `deviceId` 受服务端单控制连接限制（并发拨 WebRTC 与纯 Relay 会触发 `4003 CONNECTION_REPLACED` 互踢），协议未改前只能串行回落。串行耗时叠加有三层原因：
   - 直连与 TURN 阶段共用 `directTimeout = 8s`（`remote_account.dart`），且每轮协商前还先跑默认 `iceServersTimeout = 10s` 的 `turnCredentials` 请求；
   - **Server 超时抬升陷阱**：`webrtc_transport.dart`（`_negotiate`）读取 `hello.ack.webrtcFallbackTimeoutMs`（线上 Server 下发 `12000~15000ms`），当服务端值大于本地 `timeout` 时会直接把本地值抬高至最高 **15s**。注意测试桩 `FakeRemoteServer.webrtcFallbackTimeoutMs` 默认为 `null`——若只改 `RemoteAccount` 侧超时而不改 `WebRtcTransport`，单测全绿但连线上真实 Server 仍会被抬回 12~15s；
   - 串行走完 `直连 15s → 重建控制通道 → TURN 15s` 后才落回几百毫秒即可接通的纯 Relay，累计等待可达 **30s+**。
4. **冷启动缺少本地会话持久化快照与自动回连**：`chat_state.dart` 的 `_transcript` 仅驻留内存（热恢复时已有保留，并在后台满 30 秒切 `_quiet` 停 token 流、回前台自动重订阅）；一旦进程被回收，冷启动既不会自动连回上次活跃主机，进入会话也必须白屏等待整条远程隧道建连并拉完 `session/follow` 快照。

### 6.2 改造方案与测量要求

- **缩短唤醒探活预算并按底层 session 去重**：同步共享包按底层 `RemoteHostSession` 合并在途探活 RPC（避免与 25s 周期健康检查预算互吞），前后台切换与网络变化触发的 `kick()` 使用 `1.5~2s` 探活预算并合并重复触发；超时即关闭失效旧通道切入重建，迟到的旧回包不得关闭新连接。
- **已配对 Host 单机恢复拨号与自适应串行快切**：
  - **按 ID 单机直查**：已知账号下已配对的 Host（含冷启动从持久化账号与 `hostId` 恢复）直接走 `describeHost(hostId)` 单机恢复入口，绕过 `RelayHostLink.resolveHost` 全表刷新与 `DshRemoteRelayBackend._hosts` 内存表未命中时的全量 `listHosts()`，保留单机 `api.device` 授权查询、固定公钥校验与明确 `offline → HOST_OFFLINE` 判定（`online` 字段缺省时单机路径继续尝试连接，旧列表路径可读 `listing.online`）；首次发现设备仍走列表。同时持久化上次活跃主机，冷启动自动发起重连。
  - **按路由与配对状态自适应串行快切（替代手动 `relayPreferred` 二元开关）**：实测同局域网直连（~1.1s）比纯 Relay（~4.7s）快约 4 倍，不能全局强开 Relay。快切触发条件**必须判定「已配对主机（本地已有 pinned 公钥 `alreadyPaired`，或 `alreadyPaired || carrier.everConnected`）」**，不能只看运行期 `carrier.everConnected`（否则异地咖啡厅 Wi-Fi **冷启动**连已配对主机时 `everConnected == false`，仍会卡满 30s+）；仅首次未配对主机保留完整 `8~15s + TURN` 跨网打洞阶梯：
    1. **蜂窝路由（`RemoteNetworkRoute.remote`，无 `lan` 候选）**：直接走纯 Relay，**0s 等待**；
    2. **Wi-Fi 路由（`RemoteNetworkRoute.local`）**：保留 LAN/P2P 直连探针（保住同局域网 ~1s 体验），将预算压至 `recoveryDirectTimeout = 2s`、`recoveryIceServersTimeout = 2s`，且**跳过 TURN 阶段（`wantTurn = false`）**，探针超时立即新建独立 `connectionId` 的纯 Relay 连接完成 Noise 握手（Server 在 WebRTC 阶段仅做无状态 `signal.*` 转发，客户端提前断旧连拨新连无协议副作用）；
    3. **截断 Server 超时抬升（必改 `webrtc_transport.dart`）**：给 `WebRtcTransport.negotiate` 增加显式参数（如 `bool honorServerTimeout = true`），快切路径传 `false`，禁止 `hello.ack.webrtcFallbackTimeoutMs` 将本地 `2s` 抬回 `12~15s`；**回归单测必须显式设置 `server.webrtcFallbackTimeoutMs = 15000`** 验证未发生抬升；
    4. **保护 45s 失败冷却表（`_directCooldown`）**：快切策略只作用于 `wantDirect / wantTurn / timeout`，**严禁改写用于计算 `hintKey` 的 `preferred` 列表**，防止首次拨号与恢复拨号切换时误清 45s 直连失败冷却。
- **最近活跃会话本地快照缓存 + `snapshotFirst` 默认开启**：`snapshotFirst` 在无历史缺口时与原逻辑完全一致，有缺口时先渲染最新进展并开放交互、后台异步分页补洞，直接设为默认开启（`true`）。同时按 `account + host + sessionId` 隔离持久化近期可渲染内容与连续历史位置（切换账号隔离、退出账号清理，严禁写入密钥或原始凭据），实现冷启动 **0ms 打开即有正文可读**；已过期审批按 Host 最新快照校正，断网、电脑休眠或授权失效时明确显示原因与操作入口。
- **空闲自动同步对话记录（代码已完成，单测覆盖，真机待验）**：实现于 `app/lib/state/idle_sync.dart`，由 `pet_overlay_bridge.dart` 的 `petOverlayBridgeProvider` 挂载（App 常驻 shell）。当前正文缓存只在"打开过某个会话"时写盘，冷启动打开一个没打开过的会话仍是白屏，要等隧道与快照落地。空闲同步器把缓存覆盖范围从"最近看过"扩到"最近活跃的一组会话"：
  - **触发条件（全满足才跑）**：Host 已连接且 mux 处于 `connected`（非 reconnecting）；App 在前台、屏幕亮；该 Host 上没有正在运行的轮次（`focus.running == false` 且无待审批/待回答）；距上次同步超过节流间隔（建议 5 分钟）。切后台、息屏、锁屏、断线期间一律不跑——它们既无系统保证、又会和恢复快切抢带宽。
  - **同步范围**：按侧边栏列表的最近活跃顺序取前 N 个会话（N 建议 10，可随 2MiB 缓存上限自动收窄），逐个判断：无缓存则拉快照，有缓存则只在其 `newestSeq` 落后于 Host 当前进度时增量补拉。只拉正文与标题，不拉审批参数、不拉文件内容。
  - **落盘**：复用 `chat_snapshot_cache.dart` 全套约定——同一 `account + host + sessionId` 隔离、写盘前凭据脱敏、单会话 2MiB 上限、退出账号清目录。
  - **让路规则**：任何时刻用户打开一个会话，该会话的实时 `follow` 流优先，空闲同步立即中止并对该会话让位；同步进行中来了新的用户输入或轮次开始，剩余会话顺延到下一次空闲。串行执行、每会话设预算（超时即跳过、不重试），永不阻塞输入框。
  - **验收**：杀进程冷启动，打开一个**从未在本设备打开过**、但在最近活跃列表前 N 内的会话，正文立即可读（0ms 首屏）；同步期间锁屏或切后台，同步停止且不留半成品缓存（要么整会话完整，要么保持旧版）；退出账号后目录被清空。
- **真机基准与复测**：固定 Host 在线，分别测试同一 Wi-Fi 短暂切后台、锁屏 5 分钟与 30 分钟、异地 Wi-Fi 冷启动与回前台、进程被回收后冷启动，以及 Wi-Fi 切蜂窝。以回前台或冷启动为起点，记录 T0–T7 各阶段耗时（冷启动另记外部启动 L→T0 开销），重点对照可读时间、Host 连通时间与可交互时间。

## 7. 分批实施计划（Android 客户端 + Host 插件 + Server）

前置已完成基础：
- **已完成（归约层）**：`app/lib/notify/task_card.dart`、`live_activity_state.dart`、`notify_state.dart`（7 态 `TaskCard`、粘性主任务归约、`_onAlert` 终态写入，见 `docs/superpowers/plans/2026-11-30-android-task-card-reducer.md`）。
- **已完成（渲染层）**：`LiveContent.kt`、`LiveActivity.kt`、iOS 品牌与 7 态图标资源、不支持提升机型的普通卡降级、1 小时终态窗口、紧凑胶囊恒显状态词（见 `docs/superpowers/plans/2026-11-30-android-task-card-kotlin-render.md`）。

后续分四批落地（进度：第 1 批代码已完成、灵动岛表面真机验收通过（§5.1）；第 2 批代码全部实现、单测通过，真机验证部分完成（§5.1），空闲自动同步已实现（代码完成、单测覆盖、真机待验），剩 `snapshotFirst`；已配对主机恢复重连的 LAN 耗时已修复（真机复测 7.7s → 6.4s，§5.1），探针前 REST 与 WS 握手并行化为下一步；第 3/4 批未开始）：

| 批次 | 范围 | 核心改动 | 交付效果 |
|---|---|---|---|
| **第 1 批（代码完成，灵动岛表面验收通过，§5.1）** | 纯 Android 客户端 | 1. 运行期前台服务 `LiveTaskService`（`specialUse` + 受限 `PARTIAL_WAKE_LOCK`），非终态复用 `LiveActivity.ID (3083)` 通知做 `startForeground`，终态 `STOP_FOREGROUND_DETACH` 释放锁但保留 1 小时结果卡；<br>2. 本机引擎终止（`localEngineDeadProvider` → `endedUnknown`）与进程重启后 `DshService` 启动清陈旧"运行中"卡；<br>3. 多厂商通知提升开关（`ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS`）与后台省电放行引导联动（已接入通知设置页）；<br>4. 卡片可见性真机四修（`tintStateIcon` 0×0 位图崩溃被 `runCatching` 吞掉、空标题被 `isNotBlank` 拒绝、`running` 信号仅经 `myRun` 识别、缺 `requestPermission` 插件通道，`2094bdb`）与岛顶品牌 X 采纳门桥到主机级 run 信号（`8dcd70a`）。 | 不改服务端，直接解决国内外所有安卓机型在返回桌面、切换 App、锁屏期间断连与灵动岛不刷新的问题；任务运行期回 App 零重连。 |
| **第 2 批（剩 snapshotFirst、空闲自动同步）** | Android 客户端 + 共享包 `dsh_client` / `dsh_remote` | 1. ✅ 已配对 Host 按 ID 单机恢复拨号（`describeHost` 绕过 `_hosts` 空表全量 `listHosts`；自动重连上次活跃主机沿用既有 `activeHostProvider` 恢复链）；<br>2. ✅ 共享包按 session 合并探活 + `2s` kick 预算 + 在飞周期探活预算去重（严预算不被 10s 顶掉）；已配对 Host 恢复重拨串行快切（蜂窝 0s 直走 Relay；Wi-Fi `2s` 直连探针 + `2s` 凭据超时 + 跳过 TURN + `WebRtcTransport` `honorServerTimeout: false` 拦截服务端 15s 抬升，单测显式设 `webrtcFallbackTimeoutMs = 15000`）；<br>3. ✅ 最近活跃会话按 `account + host + sessionId` 隔离的本地脱敏消息快照缓存（冷启动 0ms 首屏，`chat_snapshot_cache.dart`；暖缓存移到无连接提前返回之前，冷启动无 client 也渲染正文）；侧边栏会话列表同维度落盘（断联/冷启动即显上次确认的只读列表，`drawer-*.json` + `drawer_view_state.dart` 离线兜底）；主机状态流先订阅后快照，连接在间隙完成不再丢 `connected` 帧、底部不卡「正在重连」（对齐 iOS `999ff6d`）；项 3 真机验证通过。项 1/2 恢复快切已修复（恢复模式跳过无用的 ICE 凭据拉取，`fetchIce` 同 LAN 走 host 候选无需 STUN；20s 连接耗时排查结案为首次连接全阶梯、设计内，§5.1），恢复快切真机行为仍待复测。`snapshotFirst` 网络快照先行 ⬜ 未做。<br>4. ✅ 空闲自动同步对话记录（需求已定稿于 §6.2，代码已完成、单测覆盖、真机待验）：实现于 `app/lib/state/idle_sync.dart`（触发门 + 拉取决策 + 单会话 pass + Riverpod 控制器，由 `pet_overlay_bridge.dart` 的 `petOverlayBridgeProvider` 挂载），Host 连接稳定、前台亮屏且无运行轮次时，按最近活跃顺序为前 10 个会话后台拉取/增量补正文并脱敏落盘，让用户打开任一最近会话都 0ms 可读；切后台/息屏/断线即停，用户打开会话时让位实时流。 | 电梯断网、异地 Wi-Fi、切 5G、长时间离开或进程被杀冷启动回 App 时，首屏 0ms 秒开已缓存历史消息（已验）；设计预期 ~0~2 秒内连上即显最新进展并恢复交互（恢复快切已修复、待真机复测 + `snapshotFirst` 落地后验证）；最近活跃的一组会话不要求事先打开过（空闲自动同步已实现，待装新包后真机复测）。 |
| **第 3 批（代码已在 Xagent 仓库就位，待部署）** | 电脑端 Host 插件 + `agent.xcodex.vip` Server | 1. ✅ Host 插件已在 `Xagent` 落地统一 `liveActivity/track`（兼容旧 `managedAgent/trackLiveActivity`，并在 `HARNESS_REMOTE_ALLOWLIST` 放行），将原生 DSH、Claude Code、Codex 统一纳入 `runRef + revision + sinceMs + source` 7 态采集、设备许可登记与上报；<br>2. ✅ Server 已在 `Xagent` 平行新增 `/api/v1/android/fcm/register \| unregister`、`fcm.ts`（内置 `node:crypto` RS256 OAuth2 + HTTP v1 Data-only 发送器）、逐设备单次跃迁提醒去重与 `store.revoke` 解绑级联清理（见 `../Xagent/docs/design/2026-12-03-live-activity-native-dsh-and-android-fcm.md`）。 | 打通四端统一的离线状态上报与独立 Android FCM 推送后端底座（待服务端配置凭据上线联调）。 |
| **第 4 批 ⬜** | 纯 Android 客户端 + `dsh_remote` 白名单 | 1. 在 `packages/dsh_remote/lib/src/carrier/tunnel_carrier.dart` 的 `harnessRemoteAllowlist` 放行 `'liveActivity/track'` 与 `'managedAgent/trackLiveActivity'`；在 `server_api.dart` 对接 `/api/v1/android/fcm/register \| unregister`；<br>2. Dart 侧接入 `liveActivity/track`（无活跃轮次兼容识别 `TURN_NOT_ACTIVE` / `MANAGED_TURN_NOT_ACTIVE`；浏览候选会话 B 时仅当确认 B 有活跃轮次且仍停留于 B 才换卡），在 `track` 成功时向原生 `dsh_live` SharedPreferences 持久化 `runRef ↔ { account, host, sessionId, title }` 映射；<br>3. 接入 `firebase-messaging` 实现 `FcmPushService.kt`（无 GMS 设备自动静默跳过），在 Flutter 未启动时于纯 Kotlin 层校验 `(runRef, revision)` 单调性、查本地映射拼装卡片并调 `LiveActivity.kt` 刷新与按 `alert=="1"` 单次提醒；**注意修复 `NotifyPlugin.kt` `onAttachedToEngine` 冷启动挂载引擎时 `taskCard==null` 误清离线 FCM 卡片的问题**（先从 `dsh_live` 回读保留有效未过期卡片，待 Dart 重连校正后再接管）。 | 欧美、新加坡等全球 GMS 用户即使手动划掉后台或进程被系统回收，仍能实时收到灵动岛/任务卡更新并点击秒回原会话。 |
