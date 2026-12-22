# 远程对话的本地优先存储（A2）

> 设计稿 · 2026-12-16 · 隶属 [AND-FEAT-009](../tasks.md#and-feat-009) · 已批准（[AND-ADR-002](../decisions/AND-ADR-002.md)），实现步骤见任务详情。
> 相关：[恢复与通知](android-conversation-live-updates.md) · [架构地图](../architecture.md) §5.1 · [refactor-2026-11 D 包](refactor-2026-11.md)（本设计是它的落地，只取远程对话正文部分）

## 1. 目标与背景

远程主机（DSH Remote / SSH）的对话，每次进会话都整窗拉取：`session/follow` 没有「已有到 seq N」的参数（`packages/dsh_client/lib/src/session_api.dart:1137`），主机照发 500 条消息 / 2 轮窗口；滚动旧历史每页都是一次 `session/page` RPC；离线只有尾部 1500 条 / 2 MiB 的渲染缓存（`app/lib/state/chat_snapshot_cache.dart:123-124`）。

目标：

1. 远程对话的持久事件在 App 私有目录存成**本地库**，按「账号 + 主机 + 会话」隔离。
2. 进会话**先读本地库**，把本地最新 seq 作为基线喂给 `session/follow`；主机快照只真正合并新增部分，前向缺口用 `session/page` 补齐——重进已读过的对话不再重画旧窗，且 0 ms 出正文。
3. **滚动旧历史改为本地读**：已入库的历史不再产生 `session/page` RPC。
4. 离线 / 弱网可整段阅读已入库历史。
5. **图片字节看过后落本地盘**：日志里的图片是引用（`models.dart:59`，`bytes` 可空，按需 `session/attachment` 取），今天只在内存活 30 秒（`attachments.dart:379`），滚回去就重下一次。改为按 attachmentId 缓存字节，之后滚动零流量。文件（artifact）保持按需下载，已在做（`artifact_files.dart:60`）。

不目标（v1 明确不做）：

- 不存引擎侧的权威记录——主机 `/root/.dsh/sessions`（relay 则在主机上）仍是唯一事实源，本地库是**只读镜像**，永不向主机回写、不影响任何主机行为。
- 不做本机（PRoot）引擎的本地库：本机流量是回环，现有缓存已覆盖。
- 不做会话列表（抽屉）的本地化——`saveRaw` 那套照旧。
- 不做跨设备同步、分享、导入导出。
- 不碰草稿（SharedPreferences）。

反目标（做成即失败）：

- 本地库与主机分叉出第二个「事实」：UI 永远以主机快照为准，库只暖屏和补读。
- 凭据入库：沿用现有打码（`maskCredentials`）。
- 换账号/退出后残留上一账号的正文：沿用 `clearAccount`。

## 2. 现状证据（约束本设计的事实）

| 事实 | 位置 |
| --- | --- |
| follow 请求只有 `address / assistantStream / maxMessages / turnWindow`，无基线 seq | `session_api.dart:1137-1142` |
| `_lastSeq` 初值 -1；`_lastSeq >= 0` 时首个快照判为 resync | `session_api.dart:1040,1222` |
| resync 快照：transcript 不清日志、按 seq 合并、前向缺口 `session/page` 回填、6 次重试预算 | `session_api.dart:1296-1341`，`transcript.dart:310-327` |
| 非 resync 快照整体 `_log.clear()` | `transcript.dart:314` |
| 滚动旧历史 = `client.history(beforeSeq: oldest)` 每页 500 | `chat_state.dart:2228-2236` |
| 现有渲染缓存：1500 条 / 2 MiB、尾部、打码、按 scope 隔离、退出即删 | `chat_snapshot_cache.dart` |
| 后台空闲补拉只覆盖 `HostKind.relay`，注释把 SSH 当本机——错的，SSH 也是远程 | `idle_sync.dart:197-200` |
| 删除别处的会话：watch 以 `session/not-found` 结束 | `chat_state.dart:1044` 附近 |

推论：本地库只会落后于主机（seq 是主机日志的单调序号，本地是子集）；合并语义 = 按 seq 覆盖/追加，安全。基线注入是**纯客户端改动**，协议未变、任何版本主机兼容（主机仍发 500 窗，客户端把与库重叠的部分按 seq 去重掉）。

## 3. 方案取舍

| 方案 | 内容 | 取舍 |
| --- | --- | --- |
| A1 | 本地库只做暖屏 + 离线归档；快照仍整体重置 | 不省流量、不能读 500 条以前的旧历史，与目标 2/3 冲突 |
| **A2（选定）** | 本地库 + `WatchOptions.baselineSeq`，快照走 resync 合并，滚动历史走库 | 用户选定：增量。多一次 `dsh_client` 加性改动 |
| A3 | 引擎补丁加 `sinceSeq` 推送式增量 | 补丁只对 PRoot 本机引擎生效；远程主机（relay 是别人的服务、SSH 是别人的机器）加不上。排除 |

## 4. 设计

### 4.1 存储

新模块 `app/lib/state/chat_store.dart`（沿用 `ChatSnapshotCache` 的目录与打码，替换其上限逻辑）：

- 路径：`getApplicationSupportDirectory()/chat_store/<scope>/<sessionId>/events.jsonl`，scope 规则同今天（`accountScope/hostKind-hostId`，relay 按 serverLabel 隔离账号）。图片字节放同一会话目录的 `media/<attachmentId>`，整会话淘汰只需删目录，不必扫描事件文件找引用。
- 格式：每行一个持久事件 `{seq, time, type, data}`，文件内按 seq 升序，**按 seq 去重**。尾部事件直接追加；补入更早历史时整文件重排，写临时文件后 rename 原子替换。图片在事件里是 `ImageAttachment` 引用，**日志行不含图片字节**；字节走 4.4 的独立字节缓存。
- 范围与 LRU 不设 meta 行：`firstSeq` / `lastSeq` 由文件首尾行得出，最后打开时间用文件 mtime（打开即刷新）。
- **尾部读取**（4.2 seed 用）：只读文件尾 4 MiB（文件更小则整读），丢弃首个不完整行，取其中最新的 ≤1500 条 / ≤2 MiB——与今天渲染缓存的上限一致，避免冷启动一次构建十万条列表。更早的事件留给 4.3 的 `loadOlder` 本地分页。
- 打码与今天一致（`maskCredentials` 对整行生效；打码后的行仍可按 `SessionLogEvent.fromJson` 解析——占位是纯文本值，结构不变）。
- 预算：全局 **1 GiB**，事件文件与 4.4 字节缓存合计。超限按**会话级 LRU**（会话目录里 `events.jsonl` 的 mtime，打开即刷新）整会话淘汰，字节缓存随会话目录一起删。**低空间保护**以写入失败即停写实现（Dart 无跨平台的剩余空间 API，不为此引入插件）：写入抛 `FileSystemException` 时本次放弃、不重试，行为退化为今天。淘汰不是删除事实，下次打开从主机重建（重开 follow，基线缺省回 -1）。
- **谁读、谁写、何时**：每个会话目录只有一个写者——正在观看它的 `chat_state` 控制器；空闲补拉排除当前会话（`idleSyncTargets` 的 `viewedSessions`），所以不会有两个写者。暖屏读取发生在 watch 打开前、且只读。`append` 只落与已存范围**连续**的事件（范围内去重、尾部按 `lastSeq+1` 顺延、头部按 `firstSeq-1` 顺延），不连续的暂存内存，等下一次 `append` 再试；进程被杀则暂存丢失，下次按基线从主机重补。库内不留缺口，seed 才能等价于一个无缺口的本地快照。
- 损坏文件：非末行解析失败 → 整文件作废（同今天 `load` 的语义），回退到无基线；末行不完整（写入中被杀）→ 丢弃该行，下次写入前截掉。不阻塞读屏。

### 4.2 读路径（进会话）——seed、基线、三种快照情形

> Builder 审查指出：若没有显式的 seed + 基线步骤，`_SessionWatch` 的 `_lastSeq` 每个实例重置 -1，首个快照判为非 resync，`ChatTranscript.apply` 走 `_log.clear()`（`transcript.dart:314`），暖屏正文被抹掉、`baselineSeq` 无人读。所以本节是**新机制**，不是「走现成 resync」。

1. **暖屏 + seed**：从库读全部已存事件（见 4.1 的尾部读取），按 seq 灌入 transcript 的 `_log`，等价于一个无缺口的「本地快照」。今天的 `_warmFromCache`（`chat_state.dart:684`）只取尾部 ≤1500 条，改为取库的**完整范围**（受 1 GiB 预算约束，通常就是全部）。seed 后 transcript 的 `oldestSeq` / `newestSeq` 就是库的范围。
2. **基线与首包窗口规则**：`WatchOptions(baselineSeq: transcript.newestSeq)` 在 watch 打开瞬间从 transcript 读。**不是**「库尾 seq」这个独立量——seed 之后两者相等，但重连场景 transcript 已增长，用 transcript 值才对。fresh 启动 transcript 空 → seed 后 `newestSeq` = 库尾；mux 重连新建 `_SessionWatch` → `newestSeq` = 已增长值。一条规则覆盖两种。2026-12-22（[AND-FEAT-010](../tasks.md#and-feat-010)）补充：非本机主机在已有 `baselineSeq` 时把首包窗口收窄为 `TurnWindow(1, 1)` / `maxMessages: 20`（无基线首次打开为 `TurnWindow(15, 2)` / `200`），空闲补拉（`idle_sync.dart`）同步收窄；本机 PRoot 引擎仍保持 `TurnWindow(50, 2)` / `500`。
3. **主机快照到达后的三种情形**（覆盖 builder 指出的第三情形）：
   - `快照 cursor ≥ baselineSeq`（**常见**：会话仍在活动，窗口第一 seq 在 baseline 之后，库与窗口**不重叠**）→ 判为 resync，前向缺口 `session/page` 回填 `baselineSeq+1 .. 窗口第一seq-1`（`session_api.dart:1298-1324` 的 gap ledger 现成支持），transcript 不清库。**这是主要收益路径**，不是「按 seq 去重」。
   - 窗口与库**重叠**（LRU 裁剪后窗口落在库范围内）→ 同样 resync，`_log[e.seq]=e` 幂等去重（`transcript.dart:322`），重叠部分不产生新 RPC。
   - `快照 cursor < baselineSeq`（主机侧会话被重建/截断）→ 丢弃基线，按非 resync 整体 `_log.clear()`，库文件作废重写。唯一「库错乱恢复路径」，一次重置、不留第二状态机。
4. seed 后的增量持久事件（快照、resync 回填页、assistant 提交消息）追加回库（4.3）。

### 4.3 写路径与滚动历史

- 快照、resync 回填页、`AssistantStreamEnded` 提交的 assistant 消息、增量日志事件：交给 `append` 入库，连续性由库保证（4.1）。
- `loadOlder`（`chat_state.dart:2228`）走库短路的判定，builder 指出原稿「库最早 seq 比 transcript 最早 seq 旧」不够——那只说明库**有**更早事件，不说明它覆盖了**这一页**要的范围。改用一个明确的库元数据：库头记录 `firstSeq`（库内最早 seq）。判定：
  - 要加载的 `beforeSeq` 落在 `[库.firstSeq, transcript.oldestSeq)` 内 → 直接 `prependHistory(本地页)`，零 RPC；
  - `beforeSeq >= 库.firstSeq` 的边界外（更早）→ 回落主机 `history()`，页回来再追加入库。
  - **竞态**：resync 前向缺口回填在飞（`_pendingGaps` ledger）时其落地页会 `prependHistory` 推进 `oldestSeq`。所以 `loadOlder` 的库判定必须在**读 transcript 的 `oldestSeq` 与发请求之间不切换 await**，或统一走 transcript 自己的 `prependHistory`（它按 seq 幂等、去重已覆盖页）。实现取后者：`loadOlder` 不再自己拼页，而是把「从库里取 `[beforeSeq, oldestSeq)`」包成一个本地 `HistoryPage`，交给现成的 `prependHistory` 合并——这样与主机页、缺口回填页共用同一条幂等入口，无额外状态。
- 空闲后台补拉（`idle_sync.dart`）：扩到 `HostKind.ssh`，语义不变（只补 relay/ssh 上最近活跃会话的头部），写同一库。

### 4.4 图片字节缓存与生命周期/隐私

**字节缓存**（新，替代今天 30 秒内存缓存）：
- `sessionImageProvider`（`app/lib/state/attachments.dart:379`）先查 `<chat_store>/<scope>/media/<attachmentId>`，命中直接返回；未命中才 `session/attachment` 拉一次并落盘。字节文件按 attachmentId 命名，与会话文件同 scope，淘汰随会话。
- 只缓存**用户实际看过**的图片（provider 被构建即渲染请求），不预取整个会话的图片——预取会把 1 GiB 预算和流量同时烧掉。
- 文件（artifact）不动：保持 `artifact_files.dart:60` 的按需下载。

**生命周期与隐私**：
- 删除会话（含「别处删除」的 `session/not-found`）→ 删库文件与该会话的字节目录。
- 退出账号 → `clearAccount` 整目录删（已有）。
- 清 App 数据/卸载 → 库随应用私有目录消失（`allowBackup="false"`，不入系统备份），主机数据不受影响。
- 设置项：**不留开关**（用户已确认）。库是缓存性质，坏了作废、超了淘汰、退出即清。

### 4.5 兼容性

- `dsh_client` 改动只有一处加性：`WatchOptions.baselineSeq`（可空，默认 -1 即今天行为）。`packages/dsh_client` 是共享层（iOS/鸿蒙也 import 它），改动必须两端回归：不传 `baselineSeq` 的调用方字节级不变。
- 主机零改动、协议零改动。builder 澄清：「客户端按 seq 去重重叠窗口」只在 LRU 裁剪后库与窗口重叠时成立；**常见情形（会话仍活动、窗口第一 seq > baseline）是前向缺口回填，不是去重**——主机兼容性来自 gap ledger（`session_api.dart:1298-1324`）对任意游标的现成支持，而非「重叠去重」这一窄说法。
- 各主机类型走同一条库路径，不为本机（PRoot）引擎另做分支：它的流量是回环，省流量没有意义，但暖屏行为与今天一致；不为它做专门优化。
- iOS/鸿蒙共用 `app/lib`：新模块对非 relay/ssh 主机同样短路，不产生新行为；两端门禁按 CLAUDE.md 规则跑对照。

### 4.6 代码入口

| 位置 | 改动 |
| --- | --- |
| `app/lib/state/chat_store.dart`（新增） | 事件文件追加/尾读、`#meta`、字节缓存、LRU、低空间保护；接收 `ChatSnapshotCache` 的 scope 与打码 |
| `app/lib/state/chat_state.dart` | `_warmFromCache`/`_saveCacheSnapshot` 改为走 `chat_store`；`_listen` 传 `baselineSeq`，远程主机按有无基线收窄首包窗口（`20` / `200`）；`loadOlder` 先查库；not-found 删库 |
| `app/lib/state/attachments.dart` | `sessionImageProvider` 先查字节缓存，未命中才 `session/attachment` |
| `app/lib/state/idle_sync.dart` | 门禁从 `relay` 扩到 `relay + ssh`，按有无缓存收窄首包窗口（`20` / `200`），写同一库 |
| `packages/dsh_client/lib/src/session_api.dart` | `WatchOptions.baselineSeq`；`_SessionWatch` 用它做首快照 resync 判定与 `_lastSeq` 初值 |
| `app/lib/state/chat_snapshot_cache.dart` | 保留 `saveRaw`/`loadRaw`、scope 规则与打码；删除 `save`/`load`/`ChatSnapshot`（逻辑已迁入 `chat_store`） |
| `app/lib/state/hosts_state.dart` | 退出账号时同时调用 `ChatStore.clearAccount` |

## 5. 验证计划

### 5.0 可观察验收条件（与 AND-FEAT-009 一致）

| 给定 | 执行 | 应看到 |
| --- | --- | --- |
| 远程主机、已开过且 >500 条历史的会话 | 杀进程后重进 | 连通前正文可读；连通后只对本地与窗口之间的缺口发 `session/page` |
| 同一会话已滚到最早一页 | 断网后向上滚 | 已入库历史可读、无错误弹窗；到库首才提示需要连接 |
| 含图片的会话 | 看过一张图后划走再划回 | 第二次不产生 `session/attachment` 请求 |
| 占用超 1 GiB 或多台主机 | 打开最久未用的会话 | 该会话按无缓存重拉，其余会话不受影响 |
| 已退出账号 | 重新进入 | 上一账号的库文件与该会话图片字节均已删除 |

### 5.1 自动化

1. `dsh_client` 单测：`baselineSeq` 有/无时首个快照的 resync 判定、前向缺口回填、**库与窗口不重叠的常见情形**（会话仍活动、窗口第一 seq > baseline，回填 `baseline+1..窗口第一seq-1` 后 transcript 含两段、无重复 seq）、`cursor < baseline` 时重置。只跑 `test/session_api*` 受影响文件。
2. 库单测（`app/test/state/chat_store_test.dart`）：追加去重、LRU 淘汰、打码、scope 隔离、损坏作废、退出清理。
3. `chat_state` 单测：`loadOlder` 走库短路、暖屏尾部、基线注入。
4. 真机（远程 relay + SSH 各一台）：离线进会话读旧历史、重进流量对比（抓包或日志）、滚动到最早、删会话/换账号。桌面测试结果不能替代，需真机确认。
5. 预算实测：图片多看几次后的字节缓存增长、1 GiB LRU 淘汰、低空间保护（可用空间低于阈值时停写）。

## 6. 默认与已确认

| 决定 | 取值 | 状态 |
| --- | --- | --- |
| 全局预算 | 1 GiB（事件 + 图片字节合计） | 用户确认「硬盘大点无所谓，但要做优化」；低空间保护兜底 |
| 图片字节 | 看过才落盘，LRU 随会话淘汰 | 用户确认「图片默认存本地」；文件仍按需下载 |
| 文件 | 保持按需下载 | 已在做（`artifact_files.dart:60`），本设计不改 |
| 淘汰粒度 | 整会话 LRU | 用户已确认 |
| 开关 | 无 | 用户已确认 |
| 库模块 | 新增 `chat_store.dart`；`ChatSnapshotCache` 只留抽屉列表的 `saveRaw`/`loadRaw`、scope 与打码 | 已定（见任务详情步骤 2、4） |

## 7. 边界与未核实项

- relay 主机的窗口参数上限、`session/page` 的 `maxMessages` 上限是否随主机版本变化：以 `dsh_client` 现有常量为准，主机差异不影响合并（只影响每页大小）。
- 1 GiB 预算与 512 MiB 低空间阈值对低端机的实际压力未实测，真机验证项 5 覆盖。
- 「精简历史」开关（`remoteCompactHistory`）打开时主机回摘要窗口：基线合并仍按 seq 工作，摘要页入库后本地读到的也是摘要——与今天主机侧行为一致，不另处理。
