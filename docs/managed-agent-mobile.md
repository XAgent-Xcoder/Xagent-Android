# Xagent 托管会话接入

入口按 Host 实际能力展示 DSH、Claude Code、Codex。登录 Xagent、选择主机后区分新建和继续原会话。继续时核对主机和会话身份，失败不得静默新建。历史名称 Xcodex 保留用于定位旧协议与代码。当前进展见[任务表](../TODO.md)。

## 协议契约

- `managedAgent/agents` 返回 `items`，每项含 `id/name/icon/agentId/registered/availability/capabilities`；旧 `available` 只表示已注册，不能解释成 CLI 已安装或鉴权成功。`availability: unverified` 表示实际可运行性在启动时确认。
- `managedAgent/create` 传 `workspaceId/agentId/operationId`。工作区必须来自当前 Host；同一创建请求重试复用 operationId，避免断线重复创建。
- 原生 DSH 新建仍调用 `session/create`。旧插件不支持发现时应保留 DSH 功能，不把网络错误伪装为空 Agent 列表。
- 会话身份只认 `projections.values.managedAgent.agentId`，不能根据模型名字或标题猜测。列表和 follow 快照都应携带该投影。
- 托管会话读取自己的 `session/modelCatalog`；模型和推理强度取电脑实际返回目录，不硬编码模型名。监听 `llm/models-updated` 清理缓存；不改变原生 DSH 全局目录语义。
- 聊天、审批、历史、标题事件沿用 `session/*` 与 `$events`；模型摘要标题由插件生成，手机显示和同步。
- 重命名、归档和恢复按会话能力使用现有接口。归档可恢复，不是永久删除。

## 能力边界与界面

能力字段按插件实际实现读取：`textPrompts/imagePrompts/fileAttachments/steering/queueWhileBusy/modelSelection/reasoningEffort/rename/archive/unarchive/pin/move/fork/rewind/compact/threadGoal/contextUsage`。
未声明的高级能力不启用；能力字段缺失的旧插件只使用已确认的兼容基础流程。

当前托管通道不支持图片、文件附件、执行中插话/排队、置顶、移动到另一工作区、分叉、回退、上下文压缩、线程目标、完整上下文用量、永久删除和权限模式切换。客户端不得仅因原生 Host 支持某接口就对托管会话调用。

- 单项及批量操作都要检查能力。批量置顶跳过不支持的托管会话；永久删除在 UI 和执行层双重拦截，混合批次仅原生可删除项执行。
- 归档搜索里的恢复入口按 `unarchive` 能力启用，托管不支持的永久删除入口隐藏。
- 自定义侧栏文件夹是手机本地分类，不等于改变 Host 工作区归属，可继续使用。
- 会话详情的目标/计划展示是只读，不代表允许新建或修改线程目标。
- 底层 CLI 自身具备能力不等于插件已经接通。未知投递结果不可自动重复发送。

## Android 新对话首页与 Agent 选择

侧栏、侧栏文件夹和聊天页右上角的「新对话」都进入同一张空白首页。首页的 Agent 按钮打开选择面板，DSH 与主机已注册的托管 Agent 使用相同的选项样式。工作区在首页选择，文件夹入口继续保留首条消息的本地文件夹归属。

选择 Claude Code 或 Codex 后，手机按当前主机、工作区和 Agent 调用 `managedAgent/create` 准备空会话。界面仍停在首页，右上角通过该会话的 `session/modelCatalog` 读取主机实际支持的模型与推理强度。切换工作区或 Agent 后使用新选择对应的目录。连接恢复或重试同一创建请求沿用 operationId。

首条消息复用准备好的 sessionId。用户显式选择模型时，先等待 `session/selectModel` 成功，再发送消息；失败时保留输入。主机按是否已有用户消息标记 blank，手机历史列表沿用已有过滤规则。原生 DSH 继续使用自己的目录和新建流程。

[早期账号、入口与创建策略的演变](https://github.com/XAgent-Xcoder/Xagent-Android/tree/9d3897c55ed4c5b2bfc5c19786c6198f4ff8ce55/docs/managed-agent-mobile.md)仅供回溯。回归场景见 [AND-TASK-004](../DONE.md)。
