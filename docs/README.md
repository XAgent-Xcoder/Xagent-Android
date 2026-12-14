# Xagent Android 文档导航

使用与安装从[项目首页](../README.md)开始。贡献前读[贡献指南](../CONTRIBUTING.md)。Agent 先读[工作约定](../AGENTS.md)。

| 要解决的问题 | 维护位置 |
| --- | --- |
| 产品方向、跨仓边界 | [路线图](roadmap.md) |
| 提需求、报错、追踪待验收项 | [当前任务](../TODO.md) · [开发流程与模板](development.md) |
| 查已解决问题、版本和防回归措施 | [关闭记录](../DONE.md) |
| 本机引擎、Flutter、鸿蒙与协议 | [架构地图](architecture.md) |
| 远程会话、模型和能力差异 | [托管 Agent](managed-agent-mobile.md) |
| 回前台、离线推送、状态卡 | [恢复与通知](design/android-conversation-live-updates.md) |
| 签名、升级、回滚 | [发布检查](release.md) |

`guide/` 是应用帮助内容，按仓库同步规则维护。`plugins/` 保留插件契约，`testing/` 保留专项验证方法，`maintenance/` 保留维护记录。查阅 `design/` 下其他历史专题时先核对适用平台、版本与最新实现，勿直接执行旧命令。

## 历史基线

[二开调研与实施记录](https://github.com/XAgent-Xcoder/Xagent-Android/tree/9d3897c55ed4c5b2bfc5c19786c6198f4ff8ce55/docs/fork)、[Orca、登录、品牌和任务卡施工计划](https://github.com/XAgent-Xcoder/Xagent-Android/tree/9d3897c55ed4c5b2bfc5c19786c6198f4ff8ce55/docs/superpowers)、[重连与实时活动各阶段设计](https://github.com/XAgent-Xcoder/Xagent-Android/tree/9d3897c55ed4c5b2bfc5c19786c6198f4ff8ce55/docs/design)保留在整理前的 Git 快照。离线可用 `git show 9d3897c:docs/原相对路径` 查阅。旧文档中的完成声明只适用于当时的版本。
