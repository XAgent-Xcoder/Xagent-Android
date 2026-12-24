# Android 任务详情

[返回索引](../TODO.md) · [关闭记录](../DONE.md)

## AND-BUG-006

- P1 · Android 登录开发待认领 · 2026-12-14 · 基线 `761f97c`。关联 [AND-BUG-002](../DONE.md#and-bug-002--恢复与账号隔离) 和 [AND-TASK-004](../DONE.md#and-task-004--远程入口与身份)，只跟踪新增回跳场景。
- 用户反馈登录后返回不顺畅，Google 更明显。真机从未登录页发起 Google 授权，对照邮箱验证码，记录成功后停留页面、是否需手动切回、登录态和返回栈。分别记录浏览器是否回到 App、设备授权何时完成、页面何时关闭。禁止记录回调完整 URL 或凭据。
- 验收用真实账号。两种方式成功后自动回到 App 发起页并刷新登录态，无需手动切回或重复登录。覆盖后台恢复、重复回调仅导航一次、取消或失败可重试且不误登录。记录设备、系统、浏览器、版本及修复前后结果。若需改服务端回调契约，先确认兼容与回退方案。
- 开发完成（2026-12-14，`main`，改动集中在 `app/lib/state/hosts_state.dart`、`app/lib/ui/remote/remote_screen.dart`）· 部分测试已过 · 真机验收通过（用户 2026-12-17 确认已不再出现，未附逐项记录）· 发布待发布 · 上线验证待验证。已关闭，见 [DONE](../DONE.md)。

### 进展

- 2026-12-14 步骤 2–3、6 已在桌面测试实现并验证：
  - `RelayAccountController._startLogin` 在 `session.completed` 并通过 epoch/backend 校验后立即公布 `user`、结束 `loggingIn`、清空 `loginUrl`/`inAppLogin`，再异步 `listHosts(refresh: true)`。列表刷新失败只置 `hostsFailed`，不回登录、不报登录错误。列表写回前再核对 epoch/backend。
  - `RemoteScreen` 记录本次尝试推入的 Route 与 `loginUrl`，授权落定时只 `removeRoute` 该 Route，不再对根栈盲目 `maybePop`。用户主动关闭仍在等待的尝试才 `cancelLogin`；被取代的旧尝试晚关闭不误取消新尝试。
  - 登录后刷新窗口隐藏「还没有主机」，避免暂无列表被误报为空。
  - 新增测试：releases-before-list、列表超时仍登录、只关本次页面、刷新窗口无空行。`relay_login_lifecycle_test.dart` 与 `remote_widgets_test.dart` 新增用例通过。
- 步骤 4–5（Google 外部浏览器回跳）未实施：本仓无可确认的 `DSH_DEVICE_LOGIN_REDIRECT_URIS` 回跳地址，按任务要求保留轮询与手动返回，标记**外部回跳未完成**。
- 2026-12-15 Google 外部回跳**暂未复现，挂起保留**：模拟器无真实 Xcodex 账号，未实际走 Google 授权，因此没有可用的回跳域名证据。当前不臆造地址，也不据此改代码。已核实现有基础设施：`AndroidManifest.xml` 已注册 `dshgo` scheme，`app/lib/links/app_links.dart` 的 `LinkHost` 有分发机制，`packages/dsh_remote/lib/src/server/server_api.dart:519` 的 `startDeviceLogin` 已支持可选 `redirectUri`。待复现或用户提供已确认的回跳地址与服务端白名单条目后再实施。
- 「缺 Key → 去创建 API Key」与 Google 登录回跳无关：实测 Intent 为 `https://xcodex.vip/keys`，Chrome 随后跳 `xcodex.vip/login`，不是设备登录的 OAuth 回跳域名，不能作为回跳依据。
- 基线遗留，非本次引入：`relay_login_lifecycle_test.dart`/`hosts_state_test.dart` 的 3 个 logout 用例在整文件运行时因 `ChatSnapshotCache.instance()` 调 `path_provider` 抛 `MissingPluginException`（单独运行通过）。属既有测试环境缺口，未夹带修复。

### 修改步骤

1. 从 `app/lib/ui/remote/remote_screen.dart` 的登录卡片跟到 `app/lib/state/hosts_state.dart` 的 `startDeviceLogin → _startLogin`。这是 Xcodex 设备流。`account_state.dart` 负责 DeepSeek，保持原样。分别复现 Google 和邮箱，先判断是授权未完成、外部浏览器仍在前台，还是 App 内登录页未关闭。
2. **先修 App 内收尾。** 当前 `session.completed` 成功后还要等 `backend.listHosts(refresh: true)` 才清空 loginUrl。用延迟返回的主机列表写测试。通过当前 epoch 和 backend 校验后先公布已登录用户、结束 loggingIn、清空 loginUrl 和 inAppLogin，清除旧账号主机列表，再异步刷新。刷新失败只提示重试，不回到登录。刷新写回前再次核对账号、epoch 和本次请求，避免覆盖退出或换号后的状态。
3. **只关闭本次登录页。** `RemoteScreen._openSignInWeb` 保存推入的 Route 和本次尝试标识。监听授权结束时先清理标识，再关闭对应的 Route，避免对根导航栈盲目 maybePop。用户主动关闭且当前尝试仍待授权时才 cancelLogin。处理页面已销毁、旧回调和快速二次登录，保留发起页面。回到前台不代表登录成功。
4. **单独处理 Google 外部浏览器。** 若停在外部浏览器，关闭 Flutter 路由不足以唤回 App。`packages/dsh_remote/lib/src/account/remote_account.dart` 当前未传 redirectUri，`src/server/server_api.dart` 已支持该可选参数。先确认部署允许的 Android 回跳地址及浏览器路径。主仓 `apps/server/src/device-login.ts` 要求精确匹配 `DSH_DEVICE_LOGIN_REDIRECT_URIS`，`DeviceLoginComplete.tsx` 才能按返回值跳转。不得自行改生产配置。没有已确认地址时保留轮询与手动返回，标记外部回跳未完成。
5. **确认回跳方案后实施。** 仅在支持的服务端从 `app/lib/remote/relay/dsh_remote_backend.dart` 向 RemoteAccount 透传固定地址。优先使用已验证的应用链接。核对 AndroidManifest、冷启动和热启动分发，在 `app/lib/links/app_links.dart` 的 LinkHost 注册专用处理器并注销。严格校验目标、当前请求 requestId 和 state，回跳仅唤醒页面，沿用原有轮询、PKCE 交换和身份校验。不从链接直接写登录态，不重复兑换。无匹配尝试时忽略，进程被回收且无法恢复则提示重新登录。Google 若拒绝内嵌页面，在受支持的系统浏览器中从设备登录起始页完成整轮授权，保留邮箱现有路径。
6. 补授权成功而列表超时、主动取消、重复或过期回跳、退出后旧请求返回的测试。真实 Google 和验证码分别验证 App 内、切后台再返回。回退时撤销可选 redirectUri，保留旧设备轮询。

## AND-FEAT-007

- P1 · 已关闭 · 2026-12-21 用户确认真机验收通过（记录见下）· 2026-12-14 立项，基线 `761f97c`。复用 [AND-BUG-006](#and-bug-006) 的回跳验证。
- 选择本机模式，使用 Xcodex 账号登录即可进入。已有登录态直接复用，进入和浏览不强制填写 DeepSeek API Key。首次调用需要 Key 的模型时，缺少可用配置才引导注册并配置 Key。注册入口与支持的服务商待确认。
- 已定位安装完成后的 ConnectPage 跳转。账号凭据与模型 Key 分开，保留已有配置，实施前确认身份边界与回退方案。回退时恢复旧引导，不清除配置。
- 验收覆盖新装无 Key、已登录重启、已有有效配置、取消申请后仍可浏览、补齐后在原会话成功调用且不重复发送。远程主机不触发本机 Key 引导。记录真实账号和设备结果。
- 开发完成（2026-12-20，`main`，`853a914`）· 桌面测试通过 · 模拟器实测通过 · 真机验收通过（用户 2026-12-20 确认）· 发布待发布 · 上线验证待验证。
- 2026-12-20 追加：本机改用 Xcodex 渠道，DeepSeek 入口在本机隐藏（见下方「Xcodex 渠道」）。

### 确认的身份边界（2026-12-14）

- 进入本机**不要求登录 Xcodex**，不弹 Key；只有发送到「当前模型没有可用凭据」时才提示。
- 缺 Key 时引导到自有建 Key 页面 `https://xcodex.vip/keys`（`AppInfo.xcodexKeys`）；DeepSeek 可复用 `ApiKeyPage(onboarding:false)` 填写，订阅走订阅登录，其他渠道进渠道配置。取消后草稿保留。

### Xcodex 渠道（2026-12-20，用户拍板）

- 问题：本机引擎的默认模型是 DeepSeek Flash，引擎里没有 Xcodex 的模型渠道，所以本机配置 API Key 只能落到 DeepSeek；弹窗的「去创建 API Key」却去 xcodex.vip/keys，创建出来的 Key 在 DeepSeek 页面用不了。
- 用户确认：`https://api.xcodex.vip/v1` 是线上正式的模型服务；模型清单在填写 Key 后自动拉取，不写死；DeepSeek 只隐藏前端配置入口，逻辑保留，入口只留 Xcodex。
- 实现：
  - `providers_state.dart`：`xcodexModelBaseUrl`、`xcodexProviderName`、`xcodexProvider(snapshot)`（按 Base URL 的主机查找本机已有的 Xcodex 渠道）、`ProviderActions.saveXcodexKey`（先 `llm/discoverModels` 拉模型，再新建或更新渠道并保存 Key；拉不到模型时不保存）。
  - `ui/providers/xcodex_key_page.dart`：Xcodex Key 页面。保存前若当前默认模型不可用，保存后把 Xcodex 的第一个模型写成新对话默认（`model_defaults_state.setDefaultModel`）；已可用的默认模型不动。
  - 入口：本机的「模型与服务商」页用 Xcodex 卡片替换 DeepSeek 卡片，统计随之改变；发送拦截弹窗在本机把 DeepSeek 路由引到 Xcodex；模型选择面板为空时，本机的「填写 API Key」进 Xcodex Key 页。远程主机不变。
  - 本机的「自定义」卡片不再重复列出内置 Xcodex 渠道，顶部统计只算一次；远程主机不受影响。
  - 未配置任何 Key 时不预置模型：没有手动选过模型时，引擎的默认模型只有在主机当前列得出（有可用凭据）时才算「当前模型」，否则右上角显示「选择模型」（`models_state.servedDefaultSelection`）。同一条规则用于输入框旁的模型标签、会话概览和「模型」页的默认模型卡片。手动选过的模型照常显示，发送时的拦截提示才能指名它。
  - 未改：DeepSeek 的 Key 页、账号页、酒馆对 DeepSeek Key 的使用、对话内错误提示行里的「去设置」（仍可能进 DeepSeek Key 页）、订阅与自定义渠道。
- 完成条件：本机全新安装无 Key 时发送，弹窗写 Xcodex，「填写密钥」进 Xcodex Key 页；保存 `hv_` Key 后渠道出现且模型为服务返回的清单；再发一次消息成功；「模型与服务商」页本机不出现 DeepSeek 行；连接远程主机时 DeepSeek 行照旧。
- 验证（2026-12-20，macOS arm64，Flutter 3.50.0，`DSH_TEST_FONT_DIR` 指向本机已有的 Noto Sans CJK 目录）：`flutter analyze` 改动文件无问题，全项目仍只有基线那 1 个 error。`flutter test --concurrency=1` 跑 `test/providers/providers_logic_test.dart`、`providers_pages_test.dart`、`test/chat/model_key_gate_test.dart`、`model_credentials_test.dart` 共 71 个用例全部通过（含最后改动后的复跑）。与未修改的 HEAD 对照跑 `model_sheet_test`、`local_optional_test`、`provider_form_test`、`providers/failures`：HEAD 13 个失败、本树 12 个，本树没有新增失败（既有失败为金色图与本机字体环境不符、`initialOnboardingStep` 恒为 null 的引导用例）。`l10n_merge.py --check`、`guide_sync.py --check` 通过。
- 模拟器实测（2026-12-20，emulator-5554，Pixel_10，arm64，Android 17，非真机；构建 12211409 / 12211419，1.1.2）：
  - 本机「模型」页：官方下只有 Xcodex 一行，无 DeepSeek；模型面板只列 Xcodex / Xcoder1.0；统计为「3 个渠道 · 1 个可用」，Xcodex 不在「自定义」里重复出现。
  - 填 Key 后模型清单由服务返回（Xcoder1.0），渠道地址为 `https://api.xcodex.vip/v1`；删除渠道的确认与删除流程可用（当时渠道尚未从「自定义」隐藏）。
  - 实测发现并修复两个缺陷：① 输入 Key 后「保存」一直不可点（缺少输入框监听），已补并加回归用例；② 从对话页进入时保存后报「默认模型没有改成 Xcodex」（引擎设置尚未加载，且读到的是保存前的渠道快照），改为等待设置和新快照后再切换默认。
  - 渠道已存在时重新保存：页面自动返回，渠道保持已配置，默认模型为 Xcoder1.0。
  - 发现：模型清单接口不校验 Key，无效的测试 Key 也能保存成功，错误要到发送时才出现。保存时是否增加校验待用户决定。
  - 未覆盖：修复后的「首次创建渠道并切换默认」路径没有在模拟器上重跑——测试渠道已存在，而内置渠道在本机没有删除入口；需在干净安装的真机上确认。
- 真机实测（2026-12-20，PKR110，Android 16，构建 12211419，1.1.2，覆盖安装；本机未登录 xcodex 账号、无任何 Key）：
  - 模型面板为空：「需要 API Key / 填写 Xcodex 的 API Key 后即可发送」，无 DeepSeek。
  - 「模型」页：「3 个渠道 · 0 个可用」，官方下只有 Xcodex（填写 API Key 后可用），无 DeepSeek 行。
  - 无 Key 点发送：弹「先配置模型密钥」，正文为「Xcodex」，取消后草稿保留；「填写密钥」进入 Xcodex Key 页面。
  - Xcodex Key 页面：输入前「保存」不可用，输入后可用，清空后恢复不可用（未保存任何内容）。
  - 右上角模型标签（构建 12211515）：未配置 Key 时显示「选择模型」，不再显示引擎预置的 Flash（用户在真机上确认）。
  - 用户在真机填入真实 Key，反馈成功并确认验收通过（2026-12-20，未附拉模型、默认模型切换、发送结果的逐项记录）。
- 验收后仍保留的已知限制（不在完成条件内，是否处理待用户决定）：
  - 模型清单接口不校验 Key，无效的 Key 也能保存，错误到发送时才出现；保存时是否增加校验未定。
  - 本机没有内置 Xcodex 渠道的「清除 Key」入口。
  - 对话内错误提示行的「去设置」仍可能进 DeepSeek Key 页。
  - Xcoder 模型的思考内容与回复格式是否被引擎完整解析，验收时未单独记录；鸿蒙未验证。
- 下一位执行者：用户决定是否发布；打包、上传、发布需用户明确授权。

### 进展

- 步骤 2：`LocalInstallPage._done` 不再在安装后强制跳 `ConnectPage`、不再写 `keySkipped`；安装完成直接回到发起页并选中本机。取消/失败保留原主机。
- 步骤 1/3：本机连接无需账号（现状），新增发送前检查 `modelNeedsCredentials(catalog, selection)`——用引擎 `routableProviders`（有可用凭据才列出该 provider）作为权威，仅本机生效；远程主机与外部 Agent 不触发。`_send` 与 `_resend` 均先查。
- 步骤 4：缺 Key 弹窗显示所选服务商 + 「去创建 API Key」（开 `xcodex.vip/keys`）+ 配置入口 + 取消；不消费草稿/附件/会话，配置后由用户再点发送，不自动重投。
- 测试：新增 `test/chat/model_credentials_test.dart`（判定逻辑）与 `test/chat/model_key_gate_test.dart`（本机无 Key 拦截并留草稿、有可用模型直接发送、远程主机不拦）。更新 `local_optional_test.dart` 安装完成用例。
- 2026-12-15 模拟器实测（Pixel_10，arm64-v8a，Android 模拟器，非真机）：
  - 进入本机与浏览：启动引擎后直接停在对话页，顶部显示「本机」与「模型：Flash」，**全程无 Xcodex 登录、无 DeepSeek Key 提示**，可正常浏览建议卡片。→ 进入本机不强制登录/不弹 Key 已确认。
  - 首次发送：未配置任何凭据时点发送，弹「先配置模型密钥」「「DeepSeek」还没有可用的密钥，配置后才能发送。消息已留在输入框。」，提供取消 / 去创建 API Key / 填写密钥。
  - 去创建 API Key：启动 `android.intent.action.VIEW`，系统日志记录 `capturedLink=https://xcodex.vip/keys`，进入 Chrome。→ 与 `AppInfo.xcodexKeys` 一致。
  - 返回 App 后草稿「hello」仍在输入框，未自动重发；再次点发送仍被拦截。
  - 填写密钥：进入 `ApiKeyPage(onboarding:false)`（输入 API Key / 粘贴 / 获取 API Key / 保存），返回后草稿保留。→ 「取消或离开后保留输入」已确认。
- 未做/待真机：真实账号与设备的进入本机、首次调用、补齐后原会话发送；「已登录重启」「换账号」「订阅登录」在真机核对。模拟器已覆盖无账号、无 Key 路径，账号相关路径仍需真机。

### 修改步骤

以下路径相对 `app/lib/`。将「能否进入本机」和「当前模型能否调用」拆成两个判断，先测进入，再测发送。

1. **统一进入本机的判断。** 在 `ui/remote/host_switcher.dart` 的本机行处理 `installLocal`、`pick(HostRef.local)` 两个分支。检查 `ui/onboarding/local_install.dart` 的 `openLocalInstall` 以及恢复上次本机的入口。复用同一异步登录检查，等待 relayAccountProvider 恢复完成，已登录直接继续，未登录复用 RemoteScreen 的 Xcodex 设备登录。登录成功只恢复一次原操作，取消后保持原主机。不要要求账号下已有远程电脑。核查切换面板关闭后 context 仍有效。
2. **移除安装后的强制连接页。** 在 `LocalInstallPage._done` 保留 EngineControl.ensureStarted 与 useWhenDone 条件选中本机，已满足登录条件后退出安装页。去掉该路径的 hasModelAccess / keySkipped 分支、ConnectPage 跳转和 setKeySkipped 写入。不要伪造已配置状态。`ui/shell/root_gate.dart` 的 initialOnboardingStep 当前直接返回 null，仅检查旧安装恢复路径，别重新开启整套引导。
3. **发送前按模型检查。** 在 `ui/chat/chat_screen.dart` 的 _send 做完空输入判断、尚未建会话或清草稿时调用共用检查，覆盖 _resend，并核对 `state/chat_state.dart` 的 send 及其他直接调用。只对本机且确需凭据的模型生效。按当前 provider 判断已有登录、Key 或自定义配置。`settings_state.dart` 的 hasModelAccess 仅代表存在 Key 或任意自定义渠道，不能证明当前模型可用。不要拿 Xcodex 登录令牌当模型密钥。
4. **缺 Key 时保留输入。** 显示所选服务商、申请和配置入口、取消。DeepSeek 可复用 `ui/onboarding/api_key_page.dart` 的 ApiKeyPage(onboarding: false)，其他渠道进入相应配置页。避免并发弹窗。取消或配置失败时保留文本、附件和会话，成功后重新检查主机、模型及草稿，由用户再次点击发送，防止自动重复投递。
5. 补未登录取消、已登录无 Key 完成安装、已有本机切换、重启、已配置模型、换账号、远程模式绕过检查的测试。真实设备记录进入本机和首次调用各自结果。若涉及账号间已有 Key 的归属变化，先确认迁移和回退，不清除旧配置。

## AND-REL-002

- Android 发布 · 已发布至 GitHub Releases（待发版后真机覆盖升级核验） · 2026-12-23 · 上一个 Tag `v1.1.2`，本版 Tag `v1.1.3`（提交 `0abb897`，构建 `1.1.3+12241041`）。
- 范围（`v1.1.2` 之后的提交）：
  - [AND-FEAT-007](#and-feat-007) 本机模式按需配置 Key：`853a914`、`51fa8ae`。
  - [AND-FEAT-009](#and-feat-009) 远程对话本地持久化：`6b733bd`、`c900bb0`、`8b04751`、`cbc6368`、`56819e1`、`fe520eb`、`41ad1ad`、`e57b34b`、`69455b4`。
  - [AND-FEAT-010](#and-feat-010) 远程会话续连与空闲同步收窄首包窗口：`cebaffe`。
  - [AND-BUG-009](#and-bug-009) 灵动岛小图标：`4d1e306`。
  - [AND-BUG-011](#and-bug-011) 灵动岛「正在运行」卡住不退岛：`4ed7034`。
  - 原生文案 DSH 改为 Xagent：`cd40042`；版本准备与指南同步：`0abb897`。
- 发布与核验（2026-12-23）：
  - APK 验签通过：`apksigner verify` v1/v2/v3 全部 `true`，Subject `CN=XAgent Release, O=XAgent-Xcoder, C=CN`，SHA-256 指纹 `e8245f8d04767c088ec6b46dd496fe6f5f707c7868ea83604648eed21fa2520f` 与基线一致；`aapt2 dump resources` 确认 `drawable/xagent_mono` 存在。
  - GitHub Release：`https://github.com/XAgent-Xcoder/Xagent-Android/releases/tag/v1.1.3`，已上传 `xagent-1.1.3-arm64.apk`（230,296,675 B，sha256 `89fb0541...`）、`xagent-1.1.3-from-1.1.2-arm64.dshdelta`（25,121,520 B，sha256 `ef8de2bc...`）、`SHA256SUMS`、`update.json`。
- 未验证项（待用户真机核验后关闭）：
  - 在装有 `v1.1.2` 的真机上打开「设置 → 关于 → 检查更新」，验证检测到 `1.1.3`、增量/整包下载校验并覆盖安装成功（保留账号与会话）。
  - 自托管镜像 `agent.xcodex.vip` 本次未同步（因 `ecs-HK` SSH 超时未连上）；如需国内直连兜底，后续同步 `dist/` 到 `agent.xcodex.vip/download/1.1.3/` 和 `/update.json`。

## AND-BUG-011

- P2 · 已关闭 · 2026-12-23 · 基线 `cebaffe`。用户反馈：灵动岛上的「正在运行」有时不退岛，一直挂在上面，点击进去后依然挂着（弱网、跨区延迟、大陆收不到 FCM 推送或 VPN 抖动时易出现）。
- 根因：
  1. **后台漏事件后回前台不主动对账**：`PetRunsController` 仅依赖 `HostReadyEvent` 或 `SessionStatusEvent` 更新运行中会话名单，回前台不主动重拉 `session/list`；远程 `liveActivity/track` 明确返回 `TURN_NOT_ACTIVE` 时也只清除了离线缓存，未同步刷新 `PetRunsController`，导致残留的 `myRun` 持续将任务卡按在 `running`。
  2. **兜底超时无定时器且原生无限续命**：`reduceTaskCard` 的 1 小时 L7 过期逻辑没有定时器主动触发，且原生 `LiveActivity` 每 4 分钟 `repost` 无限续命，信号空窗或 Dart 冻结时僵尸 `running` 卡永不退岛。
- 修复：
  1. `app/lib/pets/pet_signals.dart`：`PetRunsController` 新增 `refresh({HostRef? host})` 并在 `appForegroundProvider` 切回前台时主动刷新运行列表；`app/lib/state/live_activity_track_state.dart` 在 `TURN_NOT_ACTIVE` 时同步调用 `petRunsProvider.notifier.refresh(host: focus.host)`。
  2. `app/lib/state/live_activity_state.dart`：`TaskCardOwnerController` 对无实时运行信号的 `running` 空窗态挂一次性 1 小时定时器，到期自动重新归约撤卡（有新信号或销毁时取消）。
  3. `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/LiveActivity.kt`：`repost` 续命增加 `MAX_STALE_REPOST_MS`（1 小时）上限，超过 1 小时无真实内容更新则停止续命并释放 `LiveTaskService` 前台服务。
- 防回归：新增 Dart 与 Kotlin 单测覆盖回前台对账、`TURN_NOT_ACTIVE` 联动刷新、1 小时无信号自动过期及原生 1 小时停止续命边界。
- 验证（2026-12-23）：
  - `flutter analyze` 检查改动文件 0 issues。
  - Flutter 受影响单测（macOS arm64，`--concurrency=1`，`DSH_TEST_FONT_DIR=/Users/joseph/projects/Xagent-iOS/.dsh-test-fonts`）：`task_card_test`、`task_card_provider_test`、`live_activity_test`、`live_activity_track_test`、`live_activity_track_state_test` 73/73 通过；关联回归 `live_bridge_foreground_test`、`live_bridge_cold_start_test`、`live_resume_test`、`live_push_android_test`、`live_focus_title_test`、`import_direction_test` 22/22 通过。
  - Kotlin 单测（`-Xmx768m` / Kotlin `-Xmx640m` / `--max-workers=2`）：`./gradlew :app:testArm64DebugUnitTest --tests 'io.github.ccch1mneyyy.dsh_app.notify.*'` 全部通过。
  - 真机（PKR110，arm64 release `1.1.3+12240948`）：用户实测确认验收通过。

## AND-BUG-009

- P2 · 已关闭 · 2026-12-21 · 基线 `51fa8ae`。用户确认真机上可以了；下列真机截图为 Agent 取证。用户反馈：本机模式下灵动岛显示的不是 Xagent 的图标，而是原来 dsh-go 的图标，发生在手机操控时。
- 根因（真机取证确认）：ColorOS 的灵动岛左侧画的是实时活动通知的小图标。`LiveActivity.smallIconFor` 只给 7 态任务卡用品牌 X（`xagent_mono`），手机操控等其他卡片用上游 DSH 图形（`ic_stat_dsh`）。PKR110（ColorOS 16.1）上截到两种形态：对话任务卡为白色 X 加「运行中」，手机操控卡为白色 DSH 图形加「操作中」。
- 修复：主卡和锁屏公开版的小图标统一为品牌 X，删除按卡片类型切换的 `smallIconFor`。对话任务卡的显示不变。
- 修复过程中引入并已纠正的回归：第一版（12211618）把图标写成 `private const val SMALL_ICON = R.drawable.xagent_mono`，发布包的资源压缩因此把 `xagent_mono` 当作未引用资源删除，`notify()` 抛 `IllegalArgumentException: Invalid notification (no valid small icon)`，被 `apply()` 的 `runCatching` 静默吞掉，结果本机模式下灵动岛完全不出现。改为函数 `smallIcon()` 直接返回 `R.drawable.xagent_mono`（与改动前任务卡的引用方式一致），用 `aapt2 dump resources` 确认发布包（12211717）里 `drawable/xagent_mono` 存在。
- 防回归：通知小图标不要放进 `const val`；改 `LiveActivity` 的图标引用后，用 `aapt2 dump resources` 核对发布包里对应资源仍在。
- 完成条件：本机模式下手机操控时，灵动岛左侧显示品牌 X；对话运行中仍显示品牌 X 加「运行中」；通知栏和锁屏上的同一张卡不再出现 DSH 图形。
- 验证（2026-12-21）：`./gradlew :app:testArm64DebugUnitTest --tests 'io.github.ccch1mneyyy.dsh_app.notify.*'` 55 个用例全部通过（最终代码上运行）。测试按可用内存的三分之一到二分之一限制（Gradle 768m、Kotlin 640m、并发 2）。真机（PKR110，Android 16，12211717）：对话一轮结束时灵动岛为 X 加「已完成」（17:23 截图）；操控手机时灵动岛为 X 加「操作中」（17:24 截图），通知记录里 `oplus_small_icon` 为 `xagent_mono` 资源（`0x7f0700a5`），并带 `requestPromotedOngoing`。运行中的卡片没有单独截到：该轮很短，截到时已是「已完成」。
- 观察到但未改动，是否处理待用户决定：
  - 原生文案把应用称作 DSH（悬浮条、无障碍说明、引擎通知等）。2026-12-21 按用户要求已改为 Xagent：中英文资源文案 102 行，Kotlin 文案默认值和给模型的操作提示 46 行，两处测试断言同步。环境变量名、进程间协议标记、剪贴板标签等标识符和实际输出目录 `Download/DSH-Go` 未改；Dart 界面文案里的 DSH 字样未改，是否处理待用户决定。受影响的 Android 单元测试通过（`phone.*`、`notify.*`、`Issue24LaunchFailureTest`）；`runtime.*` 中 9 个依赖 Linux `/proc` 和管道文件的用例在本机失败，修改前的代码上同样失败。真机未验证。
  - 本机模式下通知栏会同时出现两条手机操控通知：实时活动卡，以及引擎常驻通知（标题 Xagent，正文「DSH 正在操作手机」，带「停止手机操控」「停止引擎」）。远程模式没有引擎常驻通知。
  - 品牌 X 作为小图标时偏小，约占图标区域高度的一半；对话任务卡一直如此。

## AND-BUG-008

- P1 · 2026-12-15 · 本机排查。新桌面 DeepSeek Harness 0.3.0-rc.2 升级后，手机连接报「主机上的 DSH 或远程插件需要更新」；旧桌面 0.1.5-rc.2 不存在此问题。
- 根因（已核源码，证据链闭合）：桌面 xagent 远程插件 `~/.dsh/profiles/desktop/node_modules/xagent/packages/plugin/dist/index.js` 内 `harnessSessionGeneration(version)`（约 :126277）只把 `0.1.5+` 与 `0.2.x` 认作 v3，`0.3.x` 落入 `"legacy"`；握手处（约 :144111）据此上报 `harness.remote.v1`。手机客户端 `packages/dsh_remote/lib/src/account/remote_account.dart:1618` 收到 v1 即抛 `HARNESS_VERSION_INCOMPATIBLE`，文案「pre-0.1.5 DSH (Session format v1)」把 0.3.x 主机错称成旧版。
- 影响：任何 harness 0.3.0-rc.x 桌面配新版手机 App 无法远程连接，且报错文案误导用户以为主机需要「更新」到 0.2.x——实际方向相反，是插件版本判定漏了 0.3。
- 修复归属：① 桌面/harness 侧 `harnessSessionGeneration` 需把 `0.3.x` 纳入 v3（`minor >= 2` 或显式加 `minor === 3`），跨端协议变更，按 Xagent 公共契约流程在桌面仓处理；② 本仓仅改 `remote_account.dart:1623` 文案，把误导性的「pre-0.1.5」改为「该主机上报旧版会话格式（v1），与本客户端（Session V3）不兼容」。
- 临时绕过（已验证有效）：桌面降回 0.1.5-rc.2 或保持 0.2.x，手机可正常连接。
- 2026-12-16 本仓文案已改（`remote_account.dart:1623`）：不再把 v1 主机称作「pre-0.1.5」或要求「升到 0.2.x」，改为「该主机上报旧版会话格式（v1），与本客户端（Session V3）不兼容」。界面按错误码显示的 `remoteErrVersionIncompatible`（「主机上的 DSH 或远程插件需要更新」）未改：它对真正的旧主机仍然正确，0.3.x 被误判的根因在桌面插件。
- 2026-12-17 桌面仓已修 `harnessSessionGeneration`（Xagent `036834b`，0.3.x 判为 v3）；用户确认真机上已不再出现，未附复验记录。已关闭，见 [DONE](../DONE.md)。

## AND-FEAT-009

- P2 · 已关闭 · 2026-12-21 用户确认真机验收通过 · 2026-12-16 立项，基线 `768bf14`。方案与代码入口见[远程对话本地优先存储](design/local-chat-store.md)。
- 场景与范围：仅 Android。远程主机（DSH Remote / SSH）的对话事件在 App 私有目录持久化，进会话先读本地、只补主机新增，滚动旧历史不再发 `session/page`；本机 PRoot 引擎与 iOS/鸿蒙行为不变。
- 非目标：不替换主机 `/root/.dsh/sessions` 的权威地位（本地只读镜像）；不做会话列表本地化、跨设备同步、分享导入导出；不碰草稿。
- 验收条件（给定/执行/应看到）：
  - 给定一台远程主机和一个已打开过、有 500 条以上历史的会话。执行：杀进程后重进。应看到：正文在连通前已可读；连通后只对本地与窗口之间的缺口发 `session/page`，不重拉已存范围。
  - 给定同一会话已滚到最早一页。执行：断网后向上滚动。应看到：已入库历史继续可读，无错误弹窗；到库首才提示需要连接。
  - 给定含图片的会话。执行：看过一张图后划走再划回。应看到：第二次不产生 `session/attachment` 请求（真机抓包或日志核对）。
  - 给定磁盘占用超过 1 GiB 或多台主机。执行：打开最久未用的会话。应看到：该会话按无缓存处理（重拉窗口），其余会话不受影响。
  - 给定退出账号。执行：重新进入。应看到：上一账号的库文件与该会话图片字节均已删除。
- 兼容与恢复：`dsh_client` 只加 `WatchOptions.baselineSeq`（可空，默认 -1 即现行为），不传的调用方字节级不变；主机与协议零改动。库损坏整文件作废、回退无基线；淘汰后重开从主机重建。无开关，用户无配置项。
- 开发完成，验收通过（2026-12-16，`main`，基线 `768bf14`）· 步骤 1–6 已完成，本机受影响测试通过 · 真机验收通过（第 4 条未在真机验证，以单元测试为准）· 发布待发布 · 上线验证待验证。

### 修改步骤

路径相对仓库根目录。步骤 1（`packages/dsh_client`）与步骤 2（`app/lib/state/chat_store.dart`）无文件交叉，并行；步骤 3 起依赖两者，串行。

1. **`dsh_client` 加基线。** `packages/dsh_client/lib/src/session_api.dart`：`WatchOptions.baselineSeq`（`int?`，null 视为 -1，即今天行为）。`_SessionWatch._lastSeq` 以它初始化，首快照照 `_lastSeq >= 0` 判 resync，前向缺口走现成 gap ledger 回填。新增一条：传了基线且首快照 `cursor < _lastSeq`（主机日志已重建或截断）时按非 resync 发出，调用方整体重建。不传基线的路径不经过新分支。测试 `packages/dsh_client/test/session_baseline_test.dart` 覆盖：基线之后有缺口的常见情形（先发窗口，再 `session/page` 回填 `baseline+1 .. firstSeq-1`，合并后无重复 seq）；窗口与基线重叠（resync，无 RPC）；`cursor < baseline`（非 resync）；不传基线与非 resync 首快照一致。验证：`cd packages/dsh_client && dart analyze && dart test --concurrency=1 test/session_baseline_test.dart test/client_test.dart`。
2. **新增本地库。** `app/lib/state/chat_store.dart`：根目录 `getApplicationSupportDirectory()/chat_store/`，每个会话一个目录 `<scope>/<sessionId>/`，事件写 `events.jsonl`（每行 `{seq, time, type, data}`，写前 `maskCredentials`，文件内按 seq 升序），图片字节写 `media/<attachmentId>`。`load` 只读文件尾 4 MiB 并返回最新 ≤1500 条 / ≤2 MiB（与现渲染缓存上限一致）及 `firstSeq`/`lastSeq`；`append` 只落与已存范围连续的事件（范围内去重、尾部追加、头部补页时整文件重排后临时文件 + rename），不连续的暂存内存等下一次 `append`；`replace` 整文件重写（主机重建）；`deleteSession`、`clearAccount`；预算 1 GiB 全局（事件 + 字节），超出按文件 mtime 最旧的会话整体淘汰，低空间以写入失败即停写实现。测试 `app/test/state/chat_store_test.dart` 覆盖追加去重与连续性、尾部 seed、坏文件作废与末行不完整丢弃、replace、删除、退出清理、LRU、字节缓存、打码。验证：`cd app && flutter analyze && flutter test --concurrency=1 test/state/chat_store_test.dart`。
3. **图片字节缓存。** `app/lib/state/attachments.dart` 的 `sessionImageProvider` 先查库的 `media/<attachmentId>`，命中直接返回（未连接也可读）；未命中才 `session/attachment`，取到后落盘，写失败忽略。
4. **对话接线。** `app/lib/state/chat_state.dart`：暖屏改为读库尾部并灌入 transcript，`hasMoreHistory` 置真；远程/本机统一走库，watch 打开时传 `baselineSeq: transcript.newestSeq`（暖屏完成后才打开 watch）；快照、回填页、增量事件、`loadOlder` 回落主机的旧页都追加进库；`loadOlder` 在库里有更早事件时直接用本地页（最新 ≤500 条，凑满 50 条后到最近的 `turn/start` 截止）`prependHistory`，零 RPC；`session/not-found` 删该会话目录。删除 `ChatSnapshotCache.save/load/ChatSnapshot`（`saveRaw/loadRaw`、scope 与打码保留），`hosts_state.dart` 退出账号时同时清库。
5. **空闲补拉。** `app/lib/state/idle_sync.dart`：门禁从 `relay` 扩到 `relay + ssh`；`IdleSyncPass` 改用 `WatchOptions(baselineSeq: 库尾, snapshotFirst: false)` 拿完整首快照，`cursor` 不超过库尾判 upToDate，非 resync 快照 `replace`，否则 `append`。相关测试迁到 `ChatStore`。
6. **回归。** 只跑受影响文件：`packages/dsh_client` 的 `client_test`、`watch_*`、`session_baseline_test`；`app/test/state` 的 `chat_store_test`、`chat_snapshot_cache_test`、`idle_sync_*`、`read_list_refresh_test`、`session_deletion_test`；`app/test/chat` 中覆盖 `loadOlder` 的用例。真机按验收条件逐条核对，桌面结果不能替代。

### 进展

- 2026-12-16 步骤 1 完成（`c900bb0`）：`WatchOptions.baselineSeq`（可空）作为 `_lastSeq` 初值；首快照按 `_lastSeq >= 0` 判 resync，前向缺口由现成 gap ledger 回填；传了基线且首快照 `cursor < _lastSeq` 时以 `asInitial()` 发出非 resync 快照。`session/follow` 请求体不变。新增 `packages/dsh_client/test/session_baseline_test.dart` 5 个用例（缺口后台回填、重叠无 RPC、主机重建后整体替换、无基线行为与请求体不变、`snapshotFirst: false` 同步回填）。`dart analyze` 无新增问题；`dart test --concurrency=1 test/session_baseline_test.dart test/client_test.dart test/watch_generation_recovery_test.dart` 31 个全部通过。`packages/dsh_remote/test/remote_client_test.dart` 35 个通过。
- 2026-12-16 步骤 2、3 完成（`8b04751`）：新增 `app/lib/state/chat_store.dart`（`ChatStore`：每会话 `events.jsonl` 追加、尾部 4 MiB seed、只落连续事件、头部补页原子重排、`replace`、`deleteSession`、`clearAccount`、`media/<attachmentId>` 字节缓存、1 GiB 全局 LRU；作用域与打码复用 `ChatSnapshotCache`）。审查时修了两处：`_establish` 改同步，避免同一会话首次两次 `append` 并发时后一次覆盖前一次的索引；`sessionImageProvider` 的主机改为 `watch`，主机切换时字节缓存作用域随之重算。`sessionImageProvider` 先查字节缓存（未连接也可读），未命中才 `session/attachment` 并落盘。新增 `app/test/state/chat_store_test.dart` 20 个用例，`flutter test --concurrency=1 test/state/chat_store_test.dart` 全部通过（测试需 `DSH_TEST_FONT_DIR` 指向 Noto Sans CJK 目录）。`flutter analyze` 本改动无新增问题；基线已有 1 个 error（`test/remote/traffic/fake_host.dart:680` 未实现 `RelayBackend.describeHost`，HEAD 即存在，未夹带修复）。
- 2026-12-16 步骤 4 完成（`cbc6368`）：`chat_state.dart` 打开会话先读库尾灌入 transcript（`hasMoreHistory` 置真），再以 `baselineSeq: transcript.newestSeq` 打开 watch；resync 快照、回填页、增量事件与 `loadOlder` 回落主机取到的旧页都写库，非 resync 快照整库替换；`loadOlder` 库内有更早事件时直接取本地页（≤500 条，满 50 条后到最近 `turn/start` 截止）零 RPC 前插，库首才向主机取；`session/not-found` 删该会话目录；退出账号同时清库。同一作用域的 mux 重连不重复灌入；主机切换重置 transcript 与命令日志后按新作用域灌入。`ChatStore` 为此改为启动时 `resolve()` 一次（`main()` 的启动等待里），`chatStoreProvider` 改为同步可空，避免 `getApplicationSupportDirectory()` 在测试假异步里不返回。审查时修了两处测试夹具，设计不变：两个 approval 测试文件以 relay 主机驱动真实 `ChatController`，作用域读取会构造 `DshRemoteRelayBackend`，其 WebRTC 预热在测试里抛出未捕获错误（原先被异步 `catchError` 吞掉），改为覆盖 `FakeRelayBackend()`；`command_completion_owner_test` 原先两台假主机共用同一作用域（同一作用域换服务端、同游标），基线使第二台的同游标快照被当作 resync 合并，改为每台假主机是独立 Host（`HostRef.ssh`），经真实的 `ActiveHostController.select` 切换。新增 `app/test/chat/store_seed_test.dart` 8 个用例（库尾先于 watch 灌入并作基线、resync 快照合并回写、低于基线的快照整体替换、增量事件追加、本地页零 RPC、库首回落主机并回写、主机切换读新作用域、not-found 删库）。`flutter test --concurrency=1` 跑 `test/chat` 与 `test/state` 共 50 个文件：本树 `+564 ~100 -80`，HEAD 基线 `+570 ~100 -74`；本树多出的失败全部来自 `chat_host_approval_test` 的上述 relay 后端问题（13 个），修夹具后 23 个全部通过；HEAD 多出的 6 个失败是 `regenerate_image_owner_test` 在 HEAD 偶发失败、本树通过；其余失败两树相同（harness 不接受 `workspace/follow` 的环境错误与 golden 不匹配）。修夹具后 `command_completion_owner_test` 11 个、`approval_completion_owner_test` 10 个全部通过。
- 2026-12-16 步骤 5 完成（`56819e1`）：`idle_sync.dart` 门禁从 relay 扩到 relay 与 SSH（两者正文都在另一台机器上），写入 `ChatStore` 同一作用域；`IdleSyncPass` 以 `WatchOptions(baselineSeq: 库尾, snapshotFirst: false)` 取完整首快照，`cursor` 不超过库尾判 upToDate，非 resync 快照整库替换，否则追加。库未解析（`chatStoreProvider` 为空）时不启动。`chat_snapshot_cache.dart` 删除对话正文接口（`save`、`load`、`ChatSnapshot`、`parseCachedEvent`），只保留抽屉列表缓存与作用域、打码；`hosts_state.dart` 退出账号时同时清库。测试迁到 `ChatStore`：`idle_sync_pass_test` 8 个、`idle_sync_decision_test` 5 个、`idle_sync_controller_test` 3 个（relay 与 SSH 各按 `chat_state` 读取的同一作用域落库；SSH 路径读取 relay 后端即失败；主机有运行中的回合不启动），`idle_sync_gate_test` 13 个、`chat_snapshot_cache_test` 精简为 6 个、`read_list_refresh_test` 与 `chat_store_test` 不变。`flutter test --concurrency=1` 以上 8 个文件共 82 个全部通过。
- 2026-12-16 步骤 6（本机回归）完成：`flutter test --concurrency=1` 另跑引用 `loadOlder` 或 `session/not-found` 的 16 个文件（`session_deletion`、`history_operation_owner`、`command_history`、`chat_top_boundary`、`chat_prepend_anchor`、`chat_lifecycle`、`chat_error_text`、`session_error_diagnostics`、`turn_end_race`、`drawer_state`、`session_created_owner`、`feature_failures`、`schedule_request_error`、`companion_session_owner`、`gateway_consumer_error_text`、`engine_gateway_error_text`）与 `cordis_page_test`：除 `cordis_page_test` 的 6 个 golden 外全部通过，这 6 个在 HEAD 基线同样不匹配（本机字体环境），非回归。`pets`、`notify`、`share` 目录与 HEAD 基线逐项对比，失败集合相同（均为 golden 不匹配）。`packages/dsh_client` 自步骤 1 后未再改动，未重跑。`flutter analyze` 无新增问题，仍只有基线那 1 个 error。验证环境：macOS 26.6.2 arm64 本机，Flutter 3.50.0 stable，`flutter test --concurrency=1` 单进程，`DSH_TEST_FONT_DIR` 指向 Noto Sans CJK 目录；未在真机或模拟器运行。真机验收结果见下一条。
- 2026-12-16 真机验收通过：设备 PKR110（Android 16，arm64），release 1.1.2 build `12171057`（`41ad1ad` 的代码），远程主机走 DSH Remote 局域网连接，联调期间 logcat 无 Flutter 异常、无崩溃、无 ANR。逐条结果：
  1. 杀进程后重进，正文在连通前可读——通过。「只补缺口、不重拉已存范围」在日志里看不到单个请求，按断网仍能翻到首屏窗口以前的旧历史推断。
  2. 飞行模式下重进，正文可读、旧历史可继续翻、到库首提示需要连接、无报错弹窗——通过。
  3. 看过的图片离线可打开——通过。气泡渲染时就会下载原图并缓存（原有行为），所以只要图片上过屏，即使没点开也能离线打开；真正的「第二次不发 `session/attachment`」日志不可见，按离线可打开推断。
  4. 磁盘超过 1 GiB 的淘汰——未在真机验证（手动造不出该占用），以 `chat_store_test` 的 LRU 用例为准。
  5. 退出账号、重新登录后断网进入同一会话，正文不再显示——通过（只清手机本地库，主机记录不受影响，联网后会重新加载）。系统设置里 App 的存储占用在退出账号后随之变小，佐证库文件已从磁盘删除。

### 交接

- 真机验收已完成（见进展）。下一位执行者：用户决定是否发布；打包、上传、发布需用户明确授权。
- 操作与预期，按上方验收条件逐条：
  1. 远程主机上打开一个已打开过、历史超过 500 条的会话，等正文加载完；杀掉 App 进程后重进。预期：正文在连通前即可读；连通后主机日志里只有本地末尾到窗口之间的 `session/page`，没有重拉已存范围。
  2. 同一会话向上滚到最早一页，开飞行模式后继续向上滚。预期：已入库历史继续可读，无错误弹窗；到库首才提示需要连接。
  3. 打开含图片的会话，看过一张图后划走再划回。预期：主机日志里没有第二次 `session/attachment`。
  4. 让库占用超过 1 GiB（或多台主机各自打开会话），打开最久未用的会话。预期：该会话重新从主机拉窗口，其余会话仍能离线读。
  5. 退出账号后重新登录。预期：上一账号的 `chat_store/<账号>/` 目录已删除，该账号会话的图片不再能离线打开。
- 需要用户配合的部分：以上 5 条全部需要真机；桌面测试结果不能替代。失败时按验收条件编号重开缺陷并关联本条。

## AND-FEAT-010

- P2 · 已关闭 · 2026-12-22 用户真机验收通过 · 2026-12-22 立项，基线 `69455b4`。关联 [AND-FEAT-009](#and-feat-009) 与 [远程对话本地优先存储](design/local-chat-store.md)。参考设计：`Xagent-iOS` 提交 `cbc7a59`（最小尾窗续连）与 `192a22d`（空闲同步收窄窗口），iOS 侧无额外工作，不建跨仓任务。
- 场景与范围：仅 Android。此前远程会话（Relay / SSH / Orca）进会话与空闲补拉均沿用默认窗口 `TurnWindow(50, 2)` / `maxMessages: 500`，导致已有本地缓存时仍重复下载尾部大包，弱网下加载耗时偏长、峰值流量大甚至触发连接失败。本次按主机类型与本地基线收窄首包窗口，不改协议与主机，本机 PRoot 引擎保持 `TurnWindow(50, 2)` / `500`。
- 方案与代码入口：
  - `app/lib/state/chat_state.dart`（`_listen`）：非本机主机（`HostKind != HostKind.local`）已有本地基线（`baselineSeq != null`）时，以 `TurnWindow(1, 1)` / `maxMessages: 20` 打开 `session/follow`，超出 20 条的缺口由 `_SessionWatch` 既有 gap ledger 自动通过 `session/page` 补齐；首次打开无缓存的远程会话收窄为 `TurnWindow(15, 2)` / `maxMessages: 200`（`loadOlder` 仍按 500 条分页）。本机保持 `TurnWindow(50, 2)` / `500`。
  - `app/lib/state/idle_sync.dart`（`IdleSyncPass._pullOne`）：已有本地库时用 `TurnWindow(1, 1)` / `20`，无本地库时用 `TurnWindow(15, 2)` / `200`，保持 `snapshotFirst: false` 与 `baselineSeq` 语义不变。
- 兼容与恢复：纯客户端请求参数调整，不改 `packages/dsh_client` 公共接口与主机协议；缺口回填依赖既有 `_pendingGaps` 与 `ChatStore` 连续性校验，不会漏消息或落入残缺空洞。回退只需恢复 `chat_state.dart` 与 `idle_sync.dart` 的默认 `WatchOptions` 窗口。
- 验收条件（给定/执行/应看到）：
  - 给定已缓存的远程长会话，切后台/杀进程后重进，首包走最小尾窗、加载收敛更快且不丢消息；
  - 给定离开期间新增超过 20 条事件的远程会话，重进后缺口自动补齐、消息连续；
  - 给定未缓存的远程长会话，首次打开首包受 200 条约束，向上滚动仍可正常分页；本机模式窗口行为不变。
- 开发完成（2026-12-22，`main`，`cebaffe`）· 桌面单测通过 · 真机验收通过（PKR110，release `1.1.2+12221856`）· 发布待发布（`AND-REL-002`）· 上线验证待验证。
- 证据：
  - 实现提交：`cebaffe`（`收窄远程会话续连与空闲同步的首包窗口`）。
  - 静态检查：`cd app && flutter analyze --no-fatal-infos lib/state/chat_state.dart lib/state/idle_sync.dart test/chat/store_seed_test.dart test/state/idle_sync_pass_test.dart` 零新增错误/警告（仅 `chat_state.dart:1019` 存在既有 info）。
  - 自动化测试（macOS arm64，Flutter 3.50.0，单进程 `--concurrency=1`）：`DSH_TEST_FONT_DIR=/Users/joseph/projects/Xagent-iOS/.dsh-test-fonts flutter test --concurrency=1 test/chat/store_seed_test.dart test/chat/window_fold_test.dart test/state/idle_sync_pass_test.dart test/state/idle_sync_controller_test.dart`，23/23 全部通过（覆盖远程有基线 20 条、远程无缓存 200 条、本机保持 500 条、空闲同步有/无基线窗口）。
  - 真机验收（2026-12-22，PKR110，`1e9913e6`，`com.xcoder.xagent` `1.1.2` / `versionCode=12221856`，覆盖安装）：用户实测反馈「加载速度确实是快了一些」，确认通过（未附逐项弱网抓包与超过 20 条缺口补齐的单独日志，作为后续回归参考）。
- 交接：已纳入 [AND-REL-002](#and-rel-002) 待发布范围；推送、打包发布与打 Tag 待用户单独授权。
