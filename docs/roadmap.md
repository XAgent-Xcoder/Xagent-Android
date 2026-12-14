# Android 产品方向

[主仓](https://github.com/XAgent-Xcoder/Xagent)维护产品方向、DSH 插件、Host 和 Server。本仓维护 Android 安装、交互、后台行为和验收。[iOS](https://github.com/XAgent-Xcoder/Xagent-IOS)独立维护平台说明、截图和发布。外部贡献与自部署场景都必须能从各自 README 找到入口。

- **当前**。保留本机 DSH 与 SSH，优先保障跨设备继续原会话。覆盖 DSH、Claude Code、Codex，按 Host 能力展示模型、附件与审批。远程重连、任务卡和升级验收见[关闭记录](../DONE.md)。
- **下一阶段**。从统一入口派发任务，由平台选择受管 Agent。可同期用角色、职责和界面区分设计、开发等数字员工。记录派发目标与结果归属，允许用户核对。
- **后续**。逐步扩展主流 Agent。长期保留 DSH 插件路径。直接接管任意外部进程不在当前范围。二维码绑定需等待 Xagent 自有登录态支持。现有通知规则维持不变。

以上方向不代表已上线或承诺日期。[上游路线图快照](https://github.com/XAgent-Xcoder/Xagent-Android/tree/9d3897c55ed4c5b2bfc5c19786c6198f4ff8ce55/docs/roadmap.md)仅供追溯。
