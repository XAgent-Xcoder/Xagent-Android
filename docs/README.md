# Xagent Android 文档导航

使用与安装从[项目首页](../README.md)开始。贡献前读[贡献指南](../CONTRIBUTING.md)。Agent 先读[工作约定](../AGENTS.md)。

| 要解决的问题 | 维护位置 |
| --- | --- |
| 产品方向、跨仓边界 | [路线图](roadmap.md) |
| 判断任务归属与技术取舍 | [范围与交接](development.md#任务归属) · [技术决策](decisions/README.md) |
| 提需求、报错、追踪待验收项 | [当前任务](../TODO.md) · [Android 任务详情](tasks.md) · [开发流程与模板](development.md) |
| 查已解决问题、版本和防回归措施 | [关闭记录](../DONE.md) |
| 本机引擎、Flutter 与协议 | [架构地图](architecture.md) |
| 传输、设备控制、运行时与依赖 | [Android 技术概览](android-engineering.md) · [English](android-engineering.en.md) |
| 远程会话、模型和能力差异 | [托管 Agent](managed-agent-mobile.md) |
| 回前台、离线推送、状态卡 | [恢复与通知](design/android-conversation-live-updates.md) |
| 签名、升级、回滚 | [发布检查](release.md) |

## 其他目录与继承资料

| 目录 | 何时查阅 |
| --- | --- |
| [指南](guide/) · [插件](plugins/) · [测试](testing/) | 修改 App 帮助、插件契约或相关测试时按需查看 |
| [旧设计](design/) · [维护记录](maintenance/) | 追查历史原因。除上表指定的现行专题外，使用前核对当前实现 |
| [鸿蒙设计](design/harmonyos/) · [鸿蒙指南](guide/harmony/) | 继承平台参考，仅在共享改动影响兼容或生成物时检查 |
| [运维](ops/) · [论坛](forum/) · [Live2D](live2d/) · [宠物](pets/) · [手机评估](phone-eval/) | 上游专项资料，不作为本项目部署、路线图或发布指令 |

本仓独立维护 Android，iOS 去 [Xagent-IOS](https://github.com/XAgent-Xcoder/Xagent-IOS)。保留旧平台目录及来源声明不代表承诺交付。

## 历史基线

[二开调研与实施记录](https://github.com/XAgent-Xcoder/Xagent-Android/tree/9d3897c55ed4c5b2bfc5c19786c6198f4ff8ce55/docs/fork)、[Orca、登录、品牌和任务卡施工计划](https://github.com/XAgent-Xcoder/Xagent-Android/tree/9d3897c55ed4c5b2bfc5c19786c6198f4ff8ce55/docs/superpowers)、[重连与实时活动各阶段设计](https://github.com/XAgent-Xcoder/Xagent-Android/tree/9d3897c55ed4c5b2bfc5c19786c6198f4ff8ce55/docs/design)保留在整理前的 Git 快照。离线可用 `git show 9d3897c:docs/原相对路径` 查阅。旧文档中的完成声明只适用于当时的版本。
