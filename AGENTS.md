# Xagent Android · Agent 工作入口

仅维护 Xagent Android。上游仓库不参与本仓 PR 或发布。鸿蒙、内嵌 iOS 和其他继承项目不在日常二开范围。共享代码须评估兼容性，保留平台检查、许可证和包标识，不主动同步上游。iOS 交付归 Xagent-IOS。

## 每次接手

默认只在本仓交付。开工先按[范围与交接](docs/development.md#任务归属)判断范围，查阅相关[技术决策](docs/decisions/README.md)。参考别端或调用既有接口无需对方建单。只有需要别仓实际交付或独立验证才关联，超出授权先确认。业务归属仓负责整体验收，系统级需求与公共契约归 Xagent。各仓独立发布。

1. 确认用户目标、仓库、分支和已有差异。只读请求不落盘。先按编号、模块、文件名检索 [TODO](TODO.md) 和 [DONE](DONE.md)，再读[对应专题](docs/README.md)和源码。历史计划不构成当前授权。
2. 开工时提醒同模块尚未验收的事项，给出操作、预期、缺少的证据。修 Bug 时纳入关联回归。无关项不提醒，同一对话不反复催促；提醒不阻塞正常开发。无定时任务。用户已确认通过的事项不重复提醒。出现回归或验收范围变化时，关联原编号并仅提醒新增部分。
3. 需跟踪的需求和缺陷在 TODO 登记索引，进度写入链接的详情。先写可观察的完成条件。一般功能先简述方案，小修直接处理。身份权限、跨端协议、持久数据、签名和架构变更先说明影响、兼容、恢复办法，等用户确认。
4. 单 Agent 的小改动可直接在 main 做。大改动或多 Agent 并行时各用独立分支，工作目录有交叉时用不同 worktree。范围拿不准先问用户。不得覆盖或暂存他人工作。禁止把凭据、账号、会话正文、设备标识和未脱敏日志入库。
5. 开发者自己审查差异和验证，无独立审查 Agent。临时探针记录删除条件、负责人和清理节点。按[交付流程](docs/development.md)更新任务；每个可验证工作单元与记录同次提交。默认中文本地提交，只提交本任务。推送、合并、升版打包、上传、发布与生产操作按用户明确授权分别执行。
6. 交付时按「结论 → 证据 → 未验证项 → 下一步」汇报。推断明确标注。需要真机配合时先告知用户打开哪里、执行什么、观察什么。开发结束提醒剩余人工项。阶段总结优先列长期停滞、已发布未验证和需要用户操作的任务。发布前按[发布清单](docs/release.md)汇总风险。
7. 优先修改已有章节。开发中问题写入 TODO 所链接的详情，根因与防回归措施保留在详情，关闭后在 DONE 链接原文。不要为每次对话、测量或修复新建计划文件。所有适用条件通过才关闭，未验证保持打开。

## 测试资源约定（2026-11-23，用户最新要求）

- 今后所有测试的资源预算，按测试启动时空闲 CPU 与可用内存的三分之一到二分之一设置，默认采用三分之一，需要时可提高，但不得超过二分之一。
- 同时运行的测试按进程树合计计算，不能让每个测试各自占用这一比例；资源变化时重新评估并调整预算。
- 测试结束释放进程及资源，不影响现有生产服务。本约定取代历史验证记录中不同的资源预算规则；历史记录保留当时实际执行情况。

Xagent Android 基于 dsh-Go 二次开发：Flutter 原生界面 + 纯 Dart 客户端 + 打过补丁的 DSH 引擎运行时。Android 版在 PRoot 里运行 `dsh web`；鸿蒙版共用同一套 Dart，宿主是 ArkTS（`app/ohos/`），引擎跑在 App 进程内的 Node 里（`runtime/ohos/`，见 [docs/architecture.md §3B](docs/architecture.md)）。改动前先读 [CONTRIBUTING.md](CONTRIBUTING.md)（贡献与验证契约）与 [docs/architecture.md](docs/architecture.md)。

## 仓库布局

```
app/                         Flutter App：原生界面、Riverpod 状态、l10n、手机操控
app/lib/l10n/parts/          界面文案的中英文 ARB 输入
app/ohos/                    鸿蒙 ArkTS 宿主工程（Android 不读）
packages/dsh_client/         纯 Dart 客户端：HTTP/SSE、mux、会话与删除 API
packages/dsh_remote/         远程传输：WebRTC / LAN / TURN / 中继
runtime/                     打补丁的 DSH 引擎运行时
runtime/bridge/dsh-go-bridge/  App ↔ 引擎的 HTTP 桥（/dsh-go/v1/*，含会话删除路由）
runtime/patches/             引擎补丁及其 pins.json（补丁与版本钉死，targetSets 分 android / ohos）
runtime/ohos/                鸿蒙本机引擎：Node 宿主、虚拟进程、生命周期、运行时组成
sdk/plugin-kit/              插件 SDK
tooling/                     APK 构建与构建号脚本；tooling/ohos/ 是鸿蒙构建、ArkTS 检查与门禁
docs/                        架构、发布、路线图、用户指南（鸿蒙版在 docs/guide/harmony/，设计在 docs/design/harmonyos/）
```

## 命令

按改动面选择验证，只跑受本次改动影响的测试文件，在 PR/报告里写实际执行的命令和结果。完整说明见 [CONTRIBUTING.md](CONTRIBUTING.md)。

**不要在本机跑全量测试**（`flutter test`、`dart test` 不带路径，或 `--concurrency` 全项目）。全量由 CI 在 `main` 和 PR 上执行；本机全量既慢又混入大量 golden/网络类环境失败，无法据此判断改动是否正确。本机只跑直接相关的测试文件，例如：

```bash
(cd app && flutter analyze && flutter test test/<受影响目录或文件>)   # Flutter：只跑受影响用例
(cd packages/dsh_client && dart analyze && dart test test/<受影响文件>)
(cd packages/dsh_remote && dart analyze && dart test test/<受影响文件>)
(cd sdk/plugin-kit && npm install && npm test)
node --test runtime/tests/*.test.mjs                               # 引擎桥/补丁测试
python3 app/tool/l10n_merge.py --check                             # 文案生成检查
python3 app/tool/guide_sync.py --check                             # 用户指南同步检查
tooling/build-apk.sh --build-name <x.y.z>                          # 构建 APK
tooling/ohos/check-arkts.sh --sdk <OpenHarmony SDK> --hms-stubs    # 鸿蒙严格 ArkTS 编译
bash tooling/ohos/run-gates.sh --config <inputs.json> --out <dir>  # 鸿蒙全量门禁（tooling/ohos/GATES.zh.md）
```

CI（`.github/workflows/ci.yml`）在同仓 PR 上跑通用检查和改动涉及的部分，在 `main` 上跑全量，结果看 `CI OK`。它不碰真机和真实账号，绿了不等于手机上没问题。

## 硬规则

### 社区 Pull Request

- 欢迎外部贡献。处理 PR 时，按 [贡献指南](CONTRIBUTING.md) 审阅改动和验证结果。
- 替用户创建、合并或关闭 PR 前，须获得当次授权。

### 源码、生成物与运行时补丁

- 不手改生成物：`app/build/`、`.dart_tool/`、生成的 l10n 产物等；改输入后运行对应生成器。
- 界面文案改 `app/lib/l10n/parts/*.arb`，中英文同步，再跑 `python3 app/tool/l10n_merge.py`；不要手改生成结果。
- 用户指南改 `docs/guide/`，再跑 `python3 app/tool/guide_sync.py`。鸿蒙版指南在 `docs/guide/harmony/`，功能在鸿蒙上有差异时两套都要改。
- 引擎补丁在 `runtime/patches/`：补丁文件与 `pins.json` 保持同步，不手改正被补丁覆盖的产物。新补丁要登记进 `pins.json` 的 `targetSets`（`android`、`ohos` 或两者），没登记的补丁 rtbuild 拒绝构建。
- 插件教学技能改 `sdk/plugin-kit/skill/` 或 SDK 对应输入，再跑 `node sdk/plugin-kit/scripts/sync-skill.mjs`。

### 行为与契约

- 客户端、桥接、插件协议的改动，同时检查另一端的调用方与向后兼容。
- 危险操作（删除会话、权限、凭据）以主机/引擎的实际回答为准，不用本地推断代替；失败要有稳定错误码，不静默吞掉。
- 界面文案中英两版同步（`app/lib/l10n/parts/*.arb` 与对应 `.en.arb`）。
- 双语文档同步：README、CONTRIBUTING、SECURITY、docs/guide 中英两版同步。

### 鸿蒙

- 鸿蒙和 Android 功能一致是目标，前端优先。能实现的功能走同一套 UI；做不到的才用 `androidSystemFeaturesProvider` / `operatingSystemProvider`（`app/lib/state/android_features.dart`）按功能隐藏，不全局放开或关闭，并在鸿蒙指南里写明替代。
- `androidSystemFeaturesProvider` 在鸿蒙和 iOS 上都是 false。只属于鸿蒙的分支判断 `operatingSystemProvider == 'ohos'`，不要用它的 false 代指鸿蒙。
- 鸿蒙改动不能改变 Android 的运行时字节和行为；门禁的 Android 对照（`android-targets`、`android-version-tree`）以 main 为基线。
- ArkTS 按严格模式写：for-of 变量显式类型、子类传给 `Error` 参数要 `as Error`、静态方法不用 `this`。改了 `app/ohos/` 就跑 `check-arkts.sh`。
- 签名材料（`.p12`、证书、profile）只放仓库外（`DSH_OHOS_SIGN`），不入库、不回显。

### 凭据与隐私

- 不记录、不回显、不持久化完整 API key、token、cookie、登录态。
- 诊断包和日志外发前人工检查；自动打码不能当成保证。

### Git 安全

- 先检查当前分支与基线差异。未经授权不合并、不清理其他任务的工作树。
- 只暂存明确路径，不用 `git add .` / `git add -A`。
- 遵守开篇授权边界。打 tag 也需明确授权。
- 不 force push `main` 或重写共享历史，除非用户在当前对话里明确要求；重写后必须重建受影响的分支与 PR。

### 真机验证

- Flutter widget 测试需要对应架构的 Flutter 引擎；只有桌面端（x86_64）而设备是 arm64 时，明确写"未运行"及原因。
- 手机操控、PRoot、直接启动、更新安装相关改动必须在真机上验证；桌面结果不能替代。
- 鸿蒙的系统能力（HMS、后台、通知、语音、卡片）只有真机能证明；`--hms-stubs` 只是让调用方编得过的非官方声明，编过不等于能用。

## 代码审查原则

审查 PR 或改动时，以**不引入新 Bug、最小必要改动、保持代码简洁**为核心：

1. **防止回归**：优先检查新增 Bug、竞态、资源泄漏、性能退化、兼容性问题，特别关注共享层（`packages/dsh_client`、bridge、runtime 补丁）对既有主机连接方式的影响。
2. **避免过度设计**：识别重复实现、无必要的抽象、冗余封装和过度防御性编程；只在存在更简单等效方案时报告，不误判必要的安全校验和错误处理。
3. **严格控制范围**：改动应围绕目标与关联 issue，不夹带无关重构、格式化、依赖升级或其他功能修改；必要的测试和文档同步除外。
4. **保证实质价值**：关注无效代码、重复逻辑、无意义拆分和缺乏有效断言的测试；不以代码行数或提交次数判断贡献，不推测贡献者动机。
5. **审查必须有据**：只报告本次改动引入的实质问题，说明具体位置、触发条件和实际影响，优先给最小修复建议。

### 过度防御也是缺陷（写代码时就按这个判）

防御不是越多越好。判断只有一条：**这个分支挡住的事情，真的会发生吗。**

- 只对能说出触发条件的失败加防御；说不出触发条件的分支删掉。
- 能用类型、单点入口或既有调用顺序保证的，不加运行时校验、不加兜底重试、不加多层状态机。
- 错误处理只有两种出口：可恢复的给出可执行结果，不可恢复的明确失败。不许静默吞、不许无限重试、不许为了「更安全」把功能锁死。
- 安全边界（权限、资源收尾、外部输入校验）该严就严，但必须留恢复路径：拒绝之后用户要走得回来，不能永久卡住。
- 新增的状态标记、门禁、握手，必须写清「谁置位、谁清除、清不掉会怎样」；写不清就别加。

### 先做最短能跑通的

- 需求没写的防护不加：多层重试、兜底回退、冗余校验、层层判空、功能开关。
- 不为自己造流程：冻结清单、签名台账、状态快照、验收报告，除非用户要求。
- 不建 v1 / v2 / final 这类并行目录；直接改原文件，历史交给 git。
- 出问题先读真实输出定位根因，不靠加重试掩盖；改一处就重跑确认，通过后再跑几次看稳定。
- 本节与上面硬规则冲突时以硬规则为准（Git 安全、外部 PR 政策、真机验证、双语同步）。

## 技能与流程

- 内部 PR：走 `.agents/skills/pr`（流程、模板、验证记录）。
- 代码审查：走 `.agents/skills/review`（证据优先，只报本次改动引入的实质问题）。
- 缺陷报告：`.agents/skills/bug`；安全审计：`.agents/skills/vuln-check`；大范围审计：`.agents/skills/audit`。

## 编辑本文件

`CLAUDE.md` 是指向 `AGENTS.md` 的符号链接；编辑真身。每条规则保持自包含，细节链接到权威文档。
