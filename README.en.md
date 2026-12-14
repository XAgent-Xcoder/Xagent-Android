<p align="center">
  <img src="app/android/app/src/main/res/drawable/xagent_mark.png" width="80" alt="Xagent icon">
</p>

<h1 align="center">Xagent for Android</h1>

<p align="center"><strong>Leave the task running on your computer. Your phone will let you know when it needs you.</strong></p>

<p align="center">
  Open the same agent conversation on your desktop, Android phone, and iPhone.<br>
  Get notified when a task needs approval or an answer, or when it finishes.
</p>

<p align="center">
  <a href="#download--install">Install Android</a> ·
  <a href="#quick-start">Connect your computer</a> ·
  <a href="https://github.com/XAgent-Xcoder/Xagent">Xagent desktop plugin</a> ·
  <a href="https://github.com/XAgent-Xcoder/Xagent-IOS">iOS client</a> ·
  <a href="#build-from-source-android">Build from source</a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <b>English</b>
</p>

<p align="center">
  <a href="docs/assets/readme/cross-device-sync.png"><img src="docs/assets/readme/cross-device-sync.png" width="100%" alt="Cross-device workflow on desktop DSH, iPhone, and Android"></a>
</p>

> Independently maintained Android client. Inherited HarmonyOS and iOS sources are outside the active product scope. [iOS repository](https://github.com/XAgent-Xcoder/Xagent-IOS).

## Start on your computer, continue on your phone

### Open the same conversation on all three devices

Install the Xagent plugin in desktop DeepSeek Harness, then select the same computer, workspace, and conversation on Android and iOS. You can continue the original DSH, Codex, or Claude Code conversation from either phone. The desktop plugin hosts Codex and Claude Code sessions. Models and supported actions depend on the host.

### Get notified when the task needs you

Choose the devices and events to notify in the desktop plugin, and allow notifications for Xagent on Android. Once configured, background notifications are delivered through FCM. Tap an approval, question, or completion notification to return to the original host and conversation.

<p align="center">
  <a href="docs/assets/readme/android-execution-and-delivery.png"><img src="docs/assets/readme/android-execution-and-delivery.png" width="100%" alt="Execution trace, permission approval, and file preview on Android"></a>
</p>

### Track progress from the system task card

The Android task card shows states such as running, waiting for approval, and waiting for an answer. On eligible Android 16 devices, Live Updates can surface the current state in the status bar. Some manufacturers provide their own capsule presentation. Use the notification shade to open the task card. [Android Live Updates documentation](https://developer.android.com/develop/ui/views/notifications/live-update)

<p align="center">
  <a href="docs/assets/readme/android-live-updates.jpg"><img src="docs/assets/readme/android-live-updates.jpg" width="100%" alt="Illustration of Android Live Updates, Lock Screen, and notifications"></a>
</p>

<p align="center"><sub>Presentation depends on the device, Android version, and notification settings.</sub></p>

Android can also run DSH locally with its bundled runtime. See [Quick Start](#quick-start).

## Contents

- [Download & Install](#download--install)
- [Quick Start](#quick-start)
- [Core Features](#core-features)
- [System Architecture](#system-architecture)
- [Android internals and layout](docs/android-engineering.en.md)
- [Build from Source (Android)](#build-from-source-android)
- [Engineering Quality & Release Pipeline](#engineering-quality--release-pipeline)
- [Plugin SDK & Ecosystem](#plugin-sdk--ecosystem)
- [Documentation](#documentation)
- [Upstream, Security, License & Feedback](#upstream-security-license--feedback)

---

## Download & Install

Download `xagent-<version>-arm64.apk` from [GitHub Releases](https://github.com/XAgent-Xcoder/Xagent-Android/releases/latest) (v1.1.2 is ~220 MiB, including the full offline runtime).

- **Requirements**: Android 8.0 (API 26) or newer, ARM64 device (`x86_64` is available for emulator builds).
- **In-app updates**: Check under **Settings → About**. Uses GitHub Releases first with fallback to [agent.xcodex.vip](https://agent.xcodex.vip), verifies SHA-256, applies `DSHDLT01` binary delta patches when available, and supports standard, Shizuku, or self-ADB installation.

---

## Quick Start

### 1. Connect to DSH on Your Computer (Recommended)

**Option A · Connect with Xcodex**

1. Install `https://github.com/XAgent-Xcoder/Xagent.git` from the DSH plugin manager and restart DSH.
2. Open the desktop Xagent plugin and sign in. On Android, sign in to the same Xcodex account under **Manage Remote Hosts**. The default service is [agent.xcodex.vip](https://agent.xcodex.vip). You can also scan the host's pairing QR code and verify its 48-bit key fingerprint.
3. Select the computer and workspace on Android. Open an existing conversation or choose an available agent to start a task. Claude Code and Codex require their CLIs to be configured on the computer.

Xagent negotiates LAN, WebRTC P2P, TURN, or relay and encrypts the session with Noise IK. See [Core Technical Design](docs/android-engineering.en.md) for transport details.

**Option B — SSH Host**
1. Ensure DSH (`npm i -g @deepseek-ai/dsh`) and SSH are available on your computer or server.
2. Add an SSH host under **Manage Remote Hosts** with password or private key auth, first-contact host fingerprint verification, and SSH compression. Choose **Managed launch** (starts `dsh web`) or **Attach only** (tunnels to an existing port and launch token).

### 2. Run DSH Locally on Your Phone

Select the local engine to extract and start the bundled runtime on-device (supervised by a foreground service with automatic safe-mode fallback and non-destructive layered upgrades). Enable **Settings → Phone Control** and grant Accessibility permission to let the local DSH operate apps on your phone.

### 3. Configure Models (Xcodex / DeepSeek / Custom)

In the active host's model settings:
- **Xcodex models**: Get your model endpoint and key from [xcodex.vip](https://xcodex.vip) and add it as a compatible provider.
- **DeepSeek & subscriptions**: Sign in with a DeepSeek account or API key (with live balance checks), or use ChatGPT / Claude subscriptions when supported by the engine.
- **Custom providers**: Supports OpenAI Chat Completions, OpenAI Responses, and Anthropic Messages protocols, with model discovery and per-model context window (32K–1M), max output, vision, and reasoning-effort settings.

---

## Core Features

| Area | Capabilities | Primary Code |
|---|---|---|
| **Chat & Approvals** | Streaming chat, up to 9 attachments (200 MB/file), slash commands (`/compact`, `/export`, `/plan`, `/goal`, `/permission`, `/model`), `@` file/chat references, steer/interrupt/queue while generating, fork/resend, folder/pin/archive/permanent-delete sessions, and explicit approval cards for tools and schedules | `app/lib/ui/chat/` `app/lib/ui/session/` |
| **Multi-Host & Workspaces** | Switch between local engine, Xcodex remote hosts, and SSH hosts; per-host workspace directory management and file/artifact browsing | `app/lib/remote/` `app/lib/ui/workspace/` `app/lib/ui/files/` |
| **Phone Control (Android)** | Accessibility tree + on-device ML Kit OCR + optional Shizuku/self-ADB shell + "Do Not Disturb" background virtual display; tiered confirmations, per-app rules (banking/payment blocked by default, WeChat step-by-step), hard guards for passwords/OTPs/system settings (1.5 s hold to unlock), auto-stop on screen-off or 3 min idle, and instant floating capsule stop | `app/lib/phone/` `app/android/.../phone/` |
| **Multi-Agent & Terminal** | Sub-agent tree tracking, host-side Agent Teams (members, task board with write-scope overlap alerts, inter-agent messages), and persistent multi-tab interactive terminal with touch modifier bar | `app/lib/ui/agents/` `app/lib/ui/terminal/` |
| **Schedules & Web Mode** | One-off or recurring host-timezone scheduled prompts (mandatory per-task authorization); mobile-adapted embedded DSH Web UI with state-preserving native↔web switching (local & SSH hosts) | `app/lib/ui/web/` `docs/guide/en/18-schedules.md` |
| **Voice & Notifications** | Streaming speech-to-text (DeepSeek, offline on-device Sherpa-ONNX, system, or cloud), TTS read-aloud, and hands-free barge-in voice calls; Android 16 Live Updates, HyperOS/ColorOS/MagicOS semantic-color capsules, and FCM offline push | `app/lib/speech/` `app/lib/voice/` `app/lib/notify/` |
| **Sharing & Replay** | Hosted links (`https://agent.xcodex.vip/c/<id>#k=<key>`) encrypted client-side with AES-256-GCM (key kept strictly in `#k=`, auto-redacting credentials), share codes, image/HTML/Markdown exports, and in-app replay & continue | `app/lib/share_hosted/` `app/lib/share_code/` |
| **Plugins, Workshop & RP** | Plugin marketplace (official/adapted tiers, npm digest check, risk labels), Creative Workshop for community pixel pets & Live2D companions, DS Bots group chats, standalone SillyTavern 1.19-compatible RP engine (`dsh_tavern`), floating pets, and Live2D Companion Room | `app/lib/plugins/` `app/lib/workshop/` `packages/dsh_tavern/` `app/lib/companion/` |
| **Appearance & i18n** | Light/dark themes, Material You dynamic colors, custom splash/wallpapers, custom GLSL fragment shaders (`app/shaders/fx/`); full Simplified Chinese and English localization (8,339 keys) | `app/lib/ui/theme/` `app/lib/l10n/` |

---

## System Architecture

### Container View (C4 Container)

<p align="center">
  <a href="docs/assets/readme/android-container-architecture.jpg"><img src="docs/assets/readme/android-container-architecture.jpg" width="100%" alt="Android container architecture showing Flutter, the native host, the local DSH engine, and the remote host"></a>
</p>

### Prompt & Approval Data Flow

<p align="center">
  <a href="docs/assets/readme/android-prompt-approval-flow.jpg"><img src="docs/assets/readme/android-prompt-approval-flow.jpg" width="100%" alt="Android prompt and approval sequence across Flutter, DshClient / DshMux, transport, and the DSH engine"></a>
</p>

---

[Android internals and layout](docs/android-engineering.en.md)

## Build from Source (Android)

### Prerequisites

- **Flutter** `3.47.7` (Dart SDK `^3.13.4`)
- **JDK** `17` (Gradle `9.3.1`)
- **Android SDK** (cmdline-tools, platform, build-tools, NDK)
- **Node.js** `24.22.1` (or `>= 22.19` for the plugin SDK and runtime tests)
- **Python** `3.10+` (`tooling/build_number.py` uses Python 3.10 union syntax; note that macOS's system `python3` is 3.9, so use Homebrew Python 3.10+)

### Toolchain Setup (Linux x86_64) & Build Commands

```bash
git clone git@github.com:XAgent-Xcoder/Xagent-Android.git
cd Xagent-Android

# Linux x86_64 only: installs JDK 17 + Flutter 3.47.7 + Android SDK to $DEV_ROOT (default ~/dev), no sudo
tooling/setup-toolchain.sh

# Dry run to verify environment and print commands
tooling/build-apk.sh --dry-run

# Build release arm64 APK (output in app/build/app/outputs/flutter-apk/)
tooling/build-apk.sh
```

Useful flags:
- `tooling/build-apk.sh -f x64`: build x86_64 emulator APK (`-f all` builds both ABIs).
- `tooling/build-apk.sh --debug`: debug build; for hot reload on a device, use `tooling/dev-run.sh` (`adb install -r` + `flutter attach`, preserving app data).
- Full Android runtime builds (Ubuntu rootfs + Node + Python + patched DSH) are handled by `runtime/build-runtime.sh`.

---

## Engineering Quality & Release Pipeline

See [CI](.github/workflows/ci.yml) for current checks, [contributing](CONTRIBUTING.en.md) for test selection and [release checks](docs/release.md) for signing and upgrades.

### Verification Commands

```bash
(cd app && flutter pub get && flutter analyze && flutter test)
(cd packages/dsh_client && dart pub get && dart analyze && dart test)
(cd packages/dsh_remote && dart pub get && dart analyze && dart test)
(cd packages/dsh_tavern && dart pub get && dart analyze && dart test)
(cd sdk/plugin-kit && npm install && npm test)
node --test runtime/tests/*.test.mjs
python3 app/tool/l10n_merge.py --check
python3 app/tool/guide_sync.py --check
```

> Changes touching phone control, PRoot runtime, update installation, or system notifications must be verified on a real Android device; CI cannot replace hardware testing.

---

## Plugin SDK & Ecosystem

- **`sdk/plugin-kit/`** (MIT, zero runtime dependencies, Node.js ≥ 22.19): 5 JSON Schemas (`manifest`, `contributions`, `view`, `invoke`, `stream`), `check`/`preview` CLI tools, and an author skill.
- **`examples/plugins/`**: 10 complete example plugins (weather, usage, album, files, overlay, read-aloud, workbench, etc.) with e2e tests.
- **Market Verification (`market/`)**: `policy.json` controls official packages and blocked versions; `market/scripts/check.mjs` fetches exact npm tarballs without running scripts, verifying SHA-512, OSI licenses, 50 MiB limits, and high/critical advisories.

---

## Documentation

| Goal | Document |
|---|---|
| Use Xagent (18 guides) | [docs/guide/en/](docs/guide/en/) |
| Development, acceptance and issue history (Chinese) | [docs/README.md](docs/README.md) |
| Deep-dive architecture & protocols | [docs/architecture.md](docs/architecture.md) (Chinese) |
| Release & build-number spec | [docs/release.md](docs/release.md) (Chinese) |
| Development & verification contract | [CONTRIBUTING.en.md](CONTRIBUTING.en.md) |
| Build native plugins | [sdk/plugin-kit/README.en.md](sdk/plugin-kit/README.en.md) |
| Roadmap | [docs/roadmap.md](docs/roadmap.md) (Chinese) |
| Security reporting | [SECURITY.en.md](SECURITY.en.md) |
| Third-party notices | [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) |

---

## Upstream, Security, License & Feedback

**Xagent (Android)** is maintained by `XAgent-Xcoder`, derived from [ccch1mneyyy/dsh-go](https://github.com/ccch1mneyyy/dsh-go) as an independently maintained community Android fork.

- **License & upstream attribution**: Core code is licensed under **AGPL-3.0** ([LICENSE](LICENSE)), preserving upstream copyright and license notices (`sdk/plugin-kit/` is MIT). Third-party code, fonts, icons, and runtime components are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Upstream brand and artwork assets (fishtail mark, Deepy, Whale-girl, etc.) are outside AGPL-3.0 and remain subject to their respective rights ([ASSETS.md](ASSETS.md)).
- **Public redistribution**: Before publishing a public derivative release, contact the original author per upstream fork terms and preserve attribution to the main repository and author in the repository README, the app's About page, and release pages.
- **Anonymous usage statistics**: Release builds report anonymous usage statistics to `https://agent.xcodex.vip/api/usage/v1` by default (disabled in debug builds). Custom builds can point elsewhere via `--dart-define=DSH_USAGE_ENDPOINT=<URL>`.
- **End-to-end encryption & security reporting**: Remote host traffic is encrypted with Noise IK; hosted share links are encrypted client-side with AES-256-GCM (the key stays in `#k=` and never hits the server); secrets live in Android Keystore and logs are redacted. Report vulnerabilities privately via GitHub Security Advisories as described in [SECURITY.en.md](SECURITY.en.md).
- **Feedback & contributing**: Report issues or feature suggestions for the Android client via [GitHub Issues](https://github.com/XAgent-Xcoder/Xagent-Android/issues). Pull requests are welcome, including documentation, translations, tests, bug fixes and new features. [Contributing guide](CONTRIBUTING.en.md)
