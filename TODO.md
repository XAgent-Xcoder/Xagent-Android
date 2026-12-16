# Android 当前任务

[登记模板与关闭标准](docs/development.md) · [已验收与关闭记录](DONE.md) · [任务归属](docs/development.md#任务归属)

新增任务从 008 起编号。只列未关闭事项，进度写入链接的章节或 Issue。

| 编号 | 主题 | 下一步 | 详情链接 |
| --- | --- | --- | --- |
| AND-BUG-006 | P1 登录后返回原页面 | App 内收尾已修待真机；Google 外部回跳暂未复现，挂起保留 | [详情](docs/tasks.md#and-bug-006) |
| AND-FEAT-007 | P1 本机模式按需配置 Key | 模拟器已验无账号/无 Key 路径；真机验账号相关路径 | [详情](docs/tasks.md#and-feat-007) |
| AND-BUG-008 | P1 新桌面 0.3.0 被错判为旧协议 v1，手机拒绝连接 | 证据链已闭合；修桌面插件 `harnessSessionGeneration`，本仓改误导文案 | [详情](docs/tasks.md#and-bug-008) |
| AND-FEAT-009 | P2 远程对话本地持久化（本地优先读取、只补增量） | 实现中：dsh_client 基线与 chat_store 并行，随后 chat_state 接线 | [详情](docs/tasks.md#and-feat-009) |
