# Android 会话恢复与任务卡

适用于本机 DSH、远程 DSH、Claude Code、Codex。在线事件、后台投递、系统是否展示通知是三个独立检查点。历史验收见[关闭记录](../../DONE.md)。

## 1. 回前台与缓存

同账号同 Host 的历史会话可用于首屏。缓存可见不能证明通道健康，也不能据此批准操作。切换身份后丢弃旧异步结果，刷新失败与主机确认列表为空分别处理。

依次记录回到前台、缓存可见、探活结果、通道可用、主机数据追平的时间。复用健康连接。失败时区分探测超时、真正断链和主机离线，核查在途探测复用、单机查询次数及重复握手。按冷启动、短暂切屏、长时间后台与换网分别测量。旧方案中的秒级目标与超时参数不能充当实测。

## 2. 在线任务

从 [TaskCard](../../app/lib/notify/task_card.dart) 和 [状态归约](../../app/lib/state/live_activity_state.dart) 追踪运行、等待审批、等待输入、完成、失败、停止和结束。核对 Host、会话、轮次和事件顺序。旧轮终态不能覆盖新轮，同轮待审批处理后可恢复运行。多会话切换时核对点击目标。

## 3. Android 展示

沿 LiveTaskService、LiveContent.kt、LiveActivity.kt 检查前台服务、卡片内容和通知权限。主动撤卡与冷启动无数据分开处理。核对终态保留窗口、进程重启后的残留卡和普通通知降级。HyperOS 样式单独验收。鸿蒙旧渲染路径需先核对调用方再移除。

## 4. 后台推送

### 4.4 FCM 登记与投递

[Server API](../../packages/dsh_remote/lib/src/server/server_api.dart) 的 `POST /api/v1/android/fcm/register` 登记设备令牌与偏好。依次确认授权、令牌轮换、登记队列、远程任务跟踪、Server 投递、Android 数据消息处理与最终渲染。不要记录令牌原文。收到通知不能证明审批状态已同步。分别验证在线与离线、撤销授权、迟到事件和重复投递。

回归入口在 `app/test/notify/` 的 fcm_register、live_activity、live_activity_track，以及 `app/test/state/` 的 fcm_register_queue 和 live_activity_track_state。单测不能证明服务器已部署或系统允许后台投递。
