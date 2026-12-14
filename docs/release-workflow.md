# Xagent-Android 打包、发版与更新规范

本文档定义 `XAgent-Xcoder/Xagent-Android` 仓库日常的**分支管理、版本号规则、签名密钥、APK 打包、GitHub Releases 发版及 App 内更新**标准流程。发布前后检查见 [docs/release.md](release.md)。

---

## 1. 分支与协作规范

采用**单主干（Trunk-Based）+ 短期分支 + 发版 Tag**模式：

- **`main`（可发布主干）**：始终保持可构建状态，不把未验证的半成品直接堆在 `main` 上。
- 分支与权限遵循 [AGENTS.md](../AGENTS.md)。执行下文命令前分别确认打包、提交、打标签、推送和发布范围。合入后仅清理已确认无未保存工作的本任务临时分支和工作树。
- **发版 Tag**：每次对外发包或真机验收封板，在 `main` 上打不可变 Tag（`vX.Y.Z` 或 `vX.Y.Z-beta.N`），作为排查回归和增量补丁的精确锚点。
- **Hotfix**：仅当旧版本需要紧急修补且 `main` 已包含未就绪新功能时，才从旧 Tag 拉出 `release/X.Y.x` 分支修补并打新 Tag；常规情况直接从 `main` 推进发版。

---

## 2. 版本号与 Tag 规则

| 项目 | 规范 | 示例 |
|---|---|---|
| **版本名（`versionName`）** | SemVer：`X.Y.Z`（正式版）或 `X.Y.Z-beta.N`（测试版） | `1.1.1`、`1.1.2-beta.1` |
| **占位构建号** | [app/pubspec.yaml](../app/pubspec.yaml) 中的 `+1` **不要手改** | `version: 1.1.1+1` |
| **实际构建号（`versionCode`）** | 由 [tooling/build-apk.sh](../tooling/build-apk.sh) 按 UTC+8 构建时间生成，发布前核对严格递增 | `12091930` |
| **Git Tag** | `v` + 版本名（**不带 `+N`**） | `v1.1.1`、`v1.1.2-beta.1` |
| **正式版 APK 文件名** | `xagent-<版本名>-arm64.apk`（由 `release_assets.py` 生成） | `xagent-1.1.1-arm64.apk` |

### 版本号分级与更新规则

- **Patch (`X.Y.Z`)**：缺陷修复、稳定性收口、小幅文案/样式调整。
- **Minor (`X.Y.0`)**：向后兼容的新功能或较大交互改动。
- **Pre-release (`X.Y.Z-beta.N`)**：内测/验证包，发布到 GitHub 时**必须标为 `--prerelease`**；正式版 App 的自动检查更新（`releases/latest`）会自动跳过预发布版，不会误推给正式用户。
- **重要限制**：App 内更新按 SemVer 比对，**同一个版本名重新打包不会被识别为新版本**。只要要向已安装用户推送更新，就必须升级版本名。

---

## 3. 签名密钥与本地构建凭据

Android 仅允许**同一签名证书**的 APK 覆盖安装。发版机器必须准备以下两份**不入库**的本地文件：

1. **正式发布签名**
   - 密钥库位置（仓库外）：`~/keys/xagent-release.jks`（权限 `600`，PKCS12 / RSA 4096）
   - 本地配置（已在 `app/android/.gitignore` 忽略）：`app/android/key.properties`（权限 `600`）
     ```properties
     storeFile=/Users/<user>/keys/xagent-release.jks
     storePassword=<密码>
     keyAlias=xagent
     keyPassword=<密码>
     ```
   - **证书 SHA-256 指纹基线（每次发版验签必须一致）**：
     ```text
     E8:24:5F:8D:04:76:7C:08:8E:C6:B4:6D:D4:96:FE:6F:5F:70:7C:78:68:EA:83:60:46:48:EE:D2:1F:A2:52:0F
     ```
   - **安全与备份红线**：
     - 严禁提交 `.jks`、`key.properties` 或任何密码到 Git 仓库或聊天日志。
     - `xagent-release.jks` 与密码必须**离线备份**；密钥丢失将导致后续版本无法覆盖安装，所有用户只能卸载重装（清空本地数据）。
     - 缺少 `key.properties` 时 Gradle 会回落到 `debug.keystore`，**严禁将 debug 签名包作为正式版发布**。
2. **Firebase / FCM 配置（可选但推送必需）**
   - 本地文件：`app/android/app/google-services.json`（不入库）。缺失时构建不会失败，但 APK 将不具备 FCM 离线推送能力。

---

## 4. 标准打包与发版流程

### Step 1：版本准备（在 `main` 上）

1. 确认工作树干净且已同步到最新 `origin/main`。
2. 修改 [app/pubspec.yaml](../app/pubspec.yaml) 中的 `version: X.Y.Z+1`（或 `X.Y.Z-beta.N+1`），保持 `+1` 不动。
3. 在 [docs/changelog.md](changelog.md) 顶部新增本版更新日志，格式严格为：
   ```markdown
   ## X.Y.Z · YYYY-MM-DD

   ### 中文
   - ...

   ### English
   - ...
   ```
4. 每次升版都要同步[指南](guide/README.md)和[继承的鸿蒙指南](guide/harmony/README.md)。有界面变化时另更新中英文正文。将两份索引中的 `> dsh-go X.Y.Z` 改为新版本名，然后运行：
   ```bash
   python3 app/tool/guide_sync.py
   python3 app/tool/guide_sync.py --check
   ```

### Step 2：提交候选版本

```bash
git add app/pubspec.yaml docs/changelog.md docs/guide/README.md docs/guide/harmony/README.md
# 仅暂存本次指南正文与生成物。以下命令假定起始工作区干净。
git add -- docs/guide/zh/ docs/guide/en/ app/assets/skills/dsh-go-guide/
git diff --cached --check && git diff --cached --stat &&
git commit -m "chore(release): vX.Y.Z"
git status --short
```

### Step 3：构建 arm64 Release APK

统一使用 [tooling/build-apk.sh](../tooling/build-apk.sh) 构建（正式发版只发 `arm64`，`x64` 仅用于本地模拟器验证）：

```bash
tooling/build-apk.sh
```

构建产物位于：`app/build/app/outputs/flutter-apk/app-arm64-release.apk`。

> 若需要刷新内嵌运行时，构建前先运行 `runtime/build-runtime.sh` 产出 `runtime/out/`。

### Step 4：验签（必做）

使用 Android SDK `build-tools` 中的 `apksigner` 校验签名：

```bash
apksigner verify -v --min-sdk-version 21 --print-certs \
  app/build/app/outputs/flutter-apk/app-arm64-release.apk
```

逐项确认以下全部通过，否则**禁止生成资产或上传**：
- `Verified using v1 scheme (JAR signing): true`
- `Verified using v2 scheme (APK Signature Scheme v2): true`
- `Verified using v3 scheme (APK Signature Scheme v3): true`
- 证书 Subject 为 `CN=XAgent Release, O=XAgent-Xcoder, C=CN`（**不含 `CN=Android Debug`**）
- 证书 `SHA-256 digest` 与第 3 节基线完全一致

### Step 5：生成发版资产（APK + 增量补丁 + 校验和 + 清单）

将本版更新说明（从 `docs/changelog.md` 摘出）写入临时文件 `notes.md`，然后运行：

```bash
python3 tooling/release_assets.py --notes notes.md
```

- 默认会在 `dist/` 生成：
  - `xagent-<版本名>-arm64.apk`
  - `xagent-<版本名>-from-<旧版本>-arm64.dshdelta`（自动基于最近 3 个 GitHub Release 生成，体积超过整包 60% 自动丢弃；首次发版无历史 Release 时传 `--delta-from 0`）
  - `SHA256SUMS`
  - `update.json`

### 验签并核对资产后冻结版本

确认工作区无未提交的版本文件，产物来自相同 HEAD。分别取得推送和打标签授权后再逐条执行。任一步失败立即停止，不覆盖已有标签。

```bash
git push origin main
git tag -a vX.Y.Z -m "Release vX.Y.Z" HEAD
git push origin vX.Y.Z
```

### Step 6：发布到 GitHub Releases

- **正式版（`vX.Y.Z`）**：
  ```bash
  gh release create vX.Y.Z --verify-tag \
    dist/xagent-X.Y.Z-arm64.apk \
    dist/SHA256SUMS \
    dist/update.json \
    dist/*.dshdelta \
    --repo XAgent-Xcoder/Xagent-Android \
    --title "XAgent X.Y.Z" \
    --notes-file notes.md
  ```
  *(若无 `.dshdelta` 文件，去掉 `dist/*.dshdelta` 一行即可。)*
- **测试版 / 预发布（`vX.Y.Z-beta.N`）**：将标签、标题和文件名中的版本全部换成候选版本，再在命令末尾加上 `--prerelease`。

---

## 5. App 内更新机制与镜像扩展

App 更新配置位于 [app/lib/update/update_config.dart](../app/lib/update/update_config.dart)，当前锁定仓库为 `XAgent-Xcoder/Xagent-Android`：

1. **当前模式（GitHub Releases 优先）**
   - 检查更新顺序：`GitHub Releases (update.json)` → 公共加速镜像（`ghfast.top`、`gh-proxy.com`）→ 自托管镜像（`agent.xcodex.vip/update.json`）→ GitHub API（兜底）。
   - 下载 APK 顺序：`GitHub` → 公共加速镜像 → `agent.xcodex.vip/download/<版本名>/<文件>`。
   - 公开仓库的 GitHub Release 发布后，App 冷启动 6 秒后自动检查（成功后 24 小时节流，失败后 4 小时重试），也可在「设置 → 关于 → 检查更新」手动触发。
   - 检测到更高 SemVer 版本且未被用户「跳过」后，弹窗展示更新说明；用户确认后自动下载增量补丁或整包 APK，校验 `SHA-256` 与签名一致性，调用系统 `PackageInstaller` 完成覆盖安装。
2. **预留扩展：后续接入 `agent.xcodex.vip` 自托管镜像**
   - `update_config.dart` 已内置 `updateDownloadOrigin = 'https://agent.xcodex.vip'` 作为回落源；一旦未来将文件部署到 `agent.xcodex.vip`，无法直连 GitHub 的设备会自动回落至该镜像，且命中一次后会被记住为优先源，**无需强制用户升级 App**：
     - 文件目录：`https://agent.xcodex.vip/download/<版本名>/<文件>`（APK、`.dshdelta`、`SHA256SUMS`）
     - 清单文件：生成带 `--base-url https://agent.xcodex.vip/download/<版本名>/` 的 `update.json`，上传至 `https://agent.xcodex.vip/download/<版本名>/update.json` 并更新根目录 `https://agent.xcodex.vip/update.json`（仅正式版更新根目录清单，预发布版不覆盖）。

---

## 6. 发版后验证与回滚

- **首次切换正式签名**：此前装过 debug 签名包的设备需要**卸载重装一次**；之后所有版本均可直接通过 App 内更新覆盖安装。
- **每次正式发版验收**：在装有上一正式版的真机上打开「设置 → 关于 → 检查更新」，验证能检测到新版本、完成下载校验并覆盖安装成功。
- **紧急回滚**：若新版本存在严重阻塞问题，在 GitHub Releases 中将该 Release 设为 `Draft` 或 `Pre-release`（若已同步 `agent.xcodex.vip`，同时把根目录 `update.json` 恢复为上一版清单），新检查到的用户将不再收到该版本推送；修复后必须**升新版本号**（如 `1.1.2`）重新发布。
