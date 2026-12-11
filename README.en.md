<p align="center">
  <a href="README.md">简体中文</a> · <b>English</b>
</p>

<h1 align="center">Xagent</h1>

<p align="center">
  Native Android client for DeepSeek Harness (DSH): connect remotely to DSH on your computer from anywhere, or run the full DSH engine locally on your phone with on-device phone control.
</p>

<p align="center">
  <a href="https://github.com/XAgent-Xcoder/Xagent-Android/releases/latest"><img alt="Android 8.0+" src="https://img.shields.io/badge/Android-8.0%2B%20(arm64)-4B67B4?style=flat-square&logo=android&logoColor=white&labelColor=2B3245"></a>
  <a href="https://github.com/XAgent-Xcoder/Xagent-Android/releases/latest"><img alt="Latest Release" src="https://img.shields.io/badge/release-v1.1.2-4B67B4?style=flat-square&labelColor=2B3245"></a>
  <a href="LICENSE"><img alt="License AGPL-3.0" src="https://img.shields.io/badge/license-AGPL--3.0-4B67B4?style=flat-square&labelColor=2B3245"></a>
  <a href="https://xcodex.vip"><img alt="Xcodex" src="https://img.shields.io/badge/Xcodex-xcodex.vip-4B67B4?style=flat-square&labelColor=2B3245"></a>
</p>

---

**Xagent** currently targets **Android** (Android 8.0+, `minSdk 26`, `arm64-v8a`; HarmonyOS host directories are retained in the repository for future work).

- **Primary workflow — remote connection to DSH on your computer.** Sign in with your [Xcodex](https://xcodex.vip) account to connect via the remote relay at [agent.xcodex.vip](https://agent.xcodex.vip) (auto-selecting LAN / WebRTC P2P / TURN / Relay) or over an SSH tunnel to `dsh web`, with end-to-end encryption.
- **Local engine & phone control.** Ships a complete Ubuntu + Node.js + Python + DSH runtime inside the Android app so it works standalone without a computer, and lets DSH inspect the screen, tap, type, or run tasks on a background virtual display under explicit permissions and hard safety guards. Open to all users.
- **Flexible model access.** Connect [Xcodex](https://xcodex.vip) models, DeepSeek accounts / API keys, ChatGPT / Claude subscriptions, or any OpenAI Chat Completions / OpenAI Responses / Anthropic Messages compatible endpoint.

---

## Contents

- [Download & Install](#download--install)
- [Quick Start](#quick-start)
- [Core Features](#core-features)
- [System Architecture](#system-architecture)
- [Core Technical Design](#core-technical-design)
  - [1. Client Protocol & Multiplexing (dsh_client)](#1-client-protocol--multiplexing-dsh_client)
  - [2. End-to-End Encrypted Remote Transport (dsh_remote & SSH)](#2-end-to-end-encrypted-remote-transport-dsh_remote--ssh)
  - [3. Android On-Device Engine Runtime & Three Launch Modes](#3-android-on-device-engine-runtime--three-launch-modes)
  - [4. Zero-Fuzz Patch System & Host Bridge (runtime)](#4-zero-fuzz-patch-system--host-bridge-runtime)
  - [5. Phone Control & Multi-Layer Safety Guards](#5-phone-control--multi-layer-safety-guards)
- [Repository Layout & Architectural Boundaries](#repository-layout--architectural-boundaries)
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

**Option A — Xcodex Remote Connection (NAT traversal)**
1. Install DSH and the remote plugin on your computer and sign in with your [Xcodex](https://xcodex.vip) account.
2. Open Xagent on Android, go to **Switch Host → Manage Remote Hosts** (or **Settings → Remote Hosts**), and sign in with the same Xcodex account (default relay `https://agent.xcodex.vip`), or scan the computer's pairing QR code and verify the 48-bit key fingerprint.
3. Xagent negotiates **LAN / WebRTC P2P → TURN → Relay** automatically, end-to-end encrypted with `Noise_IK_25519_ChaChaPoly_SHA256`.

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

```mermaid
flowchart LR
    user([User]) --> app

    subgraph phone["Android Phone (com.xcoder.xagent)"]
        app["Flutter App<br/>app/lib (Riverpod state + native UI)"]
        client["dsh_client (pure Dart)<br/>HTTP RPC + WS Mux + watch()"]
        remote["dsh_remote + dartssh2<br/>Noise IK · WebRTC · Relay · SSH"]
        native["Android Native Host (Kotlin)<br/>27 plugins · runtime supervisor · phone control"]
        engine["Local DSH Engine dsh web<br/>+ dsh-go-bridge (/dsh-go/v1/*)<br/>PRoot / Direct / tawcroot"]
    end

    relay["Xcodex Remote Relay<br/>agent.xcodex.vip<br/>signaling · TURN · relay · sharing · update fallback"]
    host["DSH on Your Computer<br/>dsh web + remote plugin / SSH"]
    llm["Model Services<br/>Xcodex (xcodex.vip) · DeepSeek · Custom"]

    app --> client
    app --> remote
    app <-->|"Platform Channels"| native
    native -->|"launch · supervise · inject credentials"| engine
    client -->|"local 127.0.0.1 HTTP/WS"| engine
    remote -->|"Noise IK E2EE (WebRTC/Relay)"| relay
    relay <-->|"signaling / ciphertext relay"| host
    remote -.->|"P2P / LAN / SSH tunnel"| host
    app -->|"AES-256-GCM share · workshop · updates"| relay
    engine --> llm
    host --> llm
```

### Prompt & Approval Data Flow

```mermaid
sequenceDiagram
    participant UI as Flutter UI / ChatState
    participant C as DshClient + DshMux
    participant T as Local 127.0.0.1 / Noise IK Tunnel / SSH
    participant E as DSH Engine (dsh web)

    UI->>C: prompt(sessionId, text, requestId=UUIDv4)
    C->>T: POST /api/session/prompt (RPC envelope, idempotent dedup)
    T->>E: forward request
    E-->>C: WS /api/remote.mux $events (generation snapshot + contiguous seq deltas)
    C-->>UI: ChatTranscript.apply() → streaming render
    E-->>C: approval/request or user-questions/request (eventId)
    UI->>C: user approval / answer
    C->>E: $events/result (tagged with clientId; redelivered on reconnect without replay)
```

---

## Core Technical Design

### 1. Client Protocol & Multiplexing (`packages/dsh_client`)

`dsh_client` is a pure-Dart client with zero Flutter dependency. A pluggable `DshCarrier` interface (`packages/dsh_client/lib/src/carrier.dart`) decouples application logic from transport so local `127.0.0.1`, Noise IK remote tunnels, and SSH port forwards all expose the exact same `DshClient`.

- **Unary RPC + Multiplexed Streams**: Unary calls use `POST /api/<endpoint>` with a unified `client-request` / `server-response` envelope; streaming events run over WebSocket `/api/remote.mux`. Session auth mints a 30-day authority-bound cookie via `GET /?token=<launch>` with explicit `Host` validation and no `Origin`.
- **Consistent `watch()` State Machine** (`session_api.dart`):
  - Every follow generation begins with a `SessionSnapshotEvent`;
  - Durable `SessionLogEvent` entries enforce strict `seq == previous + 1` continuity (duplicates are dropped; gaps trigger background `session/page` repair);
  - Assistant-stream revision skips force a resync;
  - Reconnect backoff spans `0.5s–10s` with `50%–100%` jitter, terminating after 6 consecutive failures/resyncs without a clean frame or snapshot; HTTP 401/403 halts in `unauthorized` until re-authentication.
- **Idempotent Prompts & Approval Reconciliation**: `prompt()` tags each send with a UUIDv4 `requestId` echoed by the host for deduplication; pending approval/question requests deduplicate by `eventId` and reconcile across reconnects within a 3-second `hostRequestGrace` window without replaying settled decisions.

### 2. End-to-End Encrypted Remote Transport (`packages/dsh_remote` & SSH)

Built on the open [ds-harness-remote](https://github.com/liguobao/ds-harness-remote) protocol (MIT, 李国宝), `dsh_remote` implements a pure-Dart transport stack bridged to `DshCarrier` via `RemoteTunnelCarrier`:

- **End-to-End Encryption**: **`Noise_IK_25519_ChaChaPoly_SHA256`** (Noise rev 34: X25519 + ChaCha20-Poly1305 + SHA-256). Pairing verifies a 48-bit hex identity fingerprint and pins the host public key; subsequent key changes fail closed with `PEER_IDENTITY_MISMATCH`. The relay (`https://agent.xcodex.vip`) sees only signaling metadata, presence, and ciphertext.
- **Automatic Path Selection**: Attempts an ordered `flutter_webrtc` DataChannel (`dsh`, `RTCH`-chunked above 8 KiB) over LAN/P2P first, falls back to dynamic-credential TURN (`/api/v1/turn/credentials`), and finally falls back to the Control WS or dedicated Relay data socket (`transport.relay.attach`).
- **Chunked Transfer & Allowlist Isolation**: `RemoteTunnelCarrier` restricts calls to `harnessRemoteAllowlist`, caps concurrent streams at 16, and chunks payloads above 2 MiB into 512 KiB frames (up to 288 MiB).
- **SSH Transport**: Uses vendored `dartssh2 4.1.0` (`packages/dartssh2/`) patched with post-auth `zlib@openssh.com` compression and serialized sink flushes, supporting managed `dsh web` launch or attach-only tunnels.
- **Credential Isolation**: X25519 keys, pinned host keys, SSH credentials, and API keys are stored in Android Keystore (`AppSecureStorage`), namespaced by origin hash for remote hosts and never written to `SharedPreferences` or logs.

### 3. Android On-Device Engine Runtime & Three Launch Modes

The bundled runtime (`RUNTIME_REVISION=r15`, `runtime/build-runtime.sh`) packages **Ubuntu Base 24.04.5 + Node.js 24.22.1 + Python 3.12.15 + pnpm 11.28.5 + DSH 0.2.2-rc.1**, with every upstream tarball and `.deb` SHA-256 pinned at build time.

- **Why `targetSdk = 28`**: Follows the Termux model to avoid Android 10+ (API 29+) W^X restrictions on `exec` from app-private storage, paired with `useLegacyPackaging = true` to extract `lib{proot,proot-loader,talloc,android-shmem,tawcroot}.so` into `nativeLibraryDir`.
- **Three Launch Modes** (`DshProcess.kt`, priority `tawcroot` > `direct` > `proot`, auto-falling back to PRoot on failure):
  1. **PRoot (default & forced in safe mode)**: Termux `proot 5.1.107.104` ptrace syscall translation; preloads `--import boot-cache.mjs` to cache `lstat`/`realpath`/`package.json` under read-only `/opt/{dsh,node,dsh-go}/` during startup (cutting ptrace traps) and passes through to native `node:fs` once ready.
  2. **Direct Launch (opt-in)**: Invokes rootfs glibc `ld-linux-*.so` directly with `direct/preload.mjs` after migrating PRoot fake hard links (`.l2s`) into real files (off by default because some devices' seccomp filters kill glibc with `SIGSYS`).
  3. **tawcroot (opt-in, API 29+)**: Seccomp + `SIGSYS` path translation via `libtawcroot.so` without ptrace.
- **Layered Atomic Upgrades & Recovery**:
  - Schema-2 layered bundles (`base` + `engine`) upgrade through a forward-only durable transaction (`EngineUpgrade.kt`: `engine.prepare` → `engine.upgrade` → swap fixed engine paths → `rootfs.version` → `engine.done`), preserving `/root` user data, resuming on interruption, and blocking ABI/OS/Python mismatches.
  - After 2 minutes of healthy execution, `LastKnownGood.kt` snapshots bundle and dependency state. `CrashClassifier.kt` distinguishes `launchFailed`, `startupFailed`, `crashedEarly` (<120 s), `crashedLate`, `killed`, and `noSpace` so OS background kills never falsely trigger safe mode.

### 4. Zero-Fuzz Patch System & Host Bridge (`runtime/`)

- **192 Ordered Patches & SHA-256 Chains** (`runtime/patches/`): 150 common/Android patches plus 42 HarmonyOS-only overlays. `pins.json` (schema 2) records exact `{before, after}` SHA-256 chains per patch, DSH version, and file alongside `targetSets` (`android` / `ohos`). `rtbuild.py` enforces zero-fuzz matching and rejects unpinned or unregistered diffs.
  - Representative patches: `route-guard.diff` (Host/Origin + credential enforcement on all named HTTP/WS routes, fail-closed 503), `zzzzzz-session-deletion.diff` (fenced JSONL deletion seam blocking concurrent open/write), `zz-direct-runtime.diff` (Direct mode path translation), `install-log-redaction.diff` (strips URL credentials from pnpm logs), and `fs-create-exclusive.diff` (`open("wx")` fallback when Android shared storage rejects hard links).
- **Host Bridge Plugin** (`runtime/bridge/dsh-go-bridge/`): Zero-dependency Cordis plugin exposing `/dsh-go/v1/*` routes for capabilities, plugin inventory, native plugin protocol v1 (`/contributions`, `/views/*`, `/invoke`, WS `/stream`), speech/companion endpoints, and fenced session deletion (`POST /dsh-go/v1/sessions/delete` with stable error codes like `session-active` and `writer-held`). On unpatched hosts, it installs a fallback guard and self-tests unauthenticated rejection via `/dsh-go-guard-canary`.

### 5. Phone Control & Multi-Layer Safety Guards

The Android native host (`MainActivity.kt` registers 27 `FlutterPlugin`s) exposes phone control over `dsh/phone` and an embedded `McpServer` (local engine only; disabled in safe mode):

- **Perception & Execution**: Android Accessibility Service UI tree + on-device ML Kit OCR + optional Shizuku / self-ADB shell, plus a "Do Not Disturb" background virtual display (`IPrivilegedDisplay`) that runs tasks off the foreground screen.
- **Hard Safety Gate (`SafetyGate`)**: Three confirmation tiers (per-step / per-task / auto); per-app policies (banking/payment blocked by default, WeChat step-by-step); hard blocks on passwords, OTPs, and sensitive system settings (requiring a 1.5-second hold to unlock); automatic stop on screen-off or 3 minutes idle; and instant pause/abort from the floating capsule or notification.

---

## Repository Layout & Architectural Boundaries

```text
app/                         Flutter app + Android Kotlin native host (lib/main.dart, android/)
app/ohos/                    HarmonyOS ArkTS host (retained for future work; ignored by Android builds)
packages/dsh_client/         Pure-Dart client: HTTP RPC, WS Mux, watch() state machine, domain APIs
packages/dsh_remote/         Pure-Dart remote transport: Noise IK, WebRTC DataChannel, Relay, tunnel carrier
packages/dsh_tavern/         Pure-Dart SillyTavern 1.19-compatible roleplay engine
packages/dartssh2/           Vendored dartssh2 4.1.0 + compression/flush patches
runtime/                     Android runtime builder, 192 pinned patches, dsh-go-bridge, boot cache, tests
runtime/ohos/                HarmonyOS in-process Node host & virtual process layer (retained for future work)
sdk/plugin-kit/              Zero-dependency native plugin SDK (JSON Schemas, check/preview CLI, author skill)
examples/plugins/            10 example native plugins + e2e tests
tooling/                     APK build, UTC+8 build numbers, JNI/runtime validators, delta patches, release scripts
docs/                        Architecture map, design specs, user guides (18 zh/en pages), release & test docs
services/share-worker/       Cloudflare Worker: E2EE share links, workshop catalog, download & update endpoints
market/                      Plugin market catalog, static security/license verification scripts & policy.json
site/                        Static landing page & conversation replay viewer
```

**Enforced Architectural Constraints**:
- **One-way dependencies**: `app/lib/ui/` may import other layers, but non-UI code must not import `ui/` (except `main.dart`/`app.dart`), enforced in CI by `app/test/arch/import_direction_test.dart` with a shrink-only allowlist.
- **Single state owner**: App state lives in `app/lib/state/`; destructive operations (session deletion, permissions, credentials) trust the host/engine response with stable error codes rather than local inference.
- **No hand-edited generated files**: L10n outputs and bundled guide skills are regenerated from source and checked via `git diff --exit-code` in CI.

---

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

- **Automated Test Suite** (2,190+ test files):
  - `app/test`: 1,315 Flutter unit, widget, and architecture tests
  - `packages/`: 106 in `dsh_client`, 33 in `dsh_remote`, 228 in `dsh_tavern`, plus `dartssh2` tests against a live `openssh-server`
  - `runtime/tests`: 429 `.test.mjs` files covering patches, bridge guards, and live host behavior
  - `services/share-worker/test`: 50 tests, `sdk/plugin-kit/test`: 16, `tooling/test_*.py`: 10, `market/test`: 3
- **CI Gates (`.github/workflows/ci.yml`)**: Path-filtered on PRs, full suite on `main` (3-shard Flutter suite with pinned Noto fonts for goldens, Dart packages, patched runtime & bridge tests, Android Gradle unit tests, and generated-file sync checks), aggregated under `CI OK`. `runtime.yml` builds and validates the Android runtime bundle; `pr-gate.yml` enforces the external PR policy.
- **Release Engineering (`tooling/`, `docs/release.md`)**:
  - **Monotonic Readable Build Numbers** (`tooling/build_number.py`): fixed UTC+8 minute encoding `(year - 2026) * 10^8 + MMDDhhmm`, shared across dev and release builds and decodable via `--decode`.
  - **Artifact Verification**: `check_runtime_bundle.py` validates `manifest.json`, layer SHA-256s, and required JNI libs; `check_apk_jni.py` inspects `classes*.dex` to ensure R8 kept ONNX Runtime JNI classes; release signing verifies v1, v2, and v3 signatures.
  - **Binary Delta Updates** (`tooling/apk_delta.py`): generates `DSHDLT01` ZIP-entry delta patches against recent releases (retaining patches under 60% of full APK size), shipped alongside `SHA256SUMS` and `update.json`.
- **L10n & Docs Sync**: `app/tool/l10n_merge.py` merges 76 zh/en ARB part pairs (8,339 keys) with strict placeholder and ICU plural/select validation; `app/tool/guide_sync.py` checks all 18 bilingual user guides against UI labels and builds the bundled guide skill.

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
- **Feedback & contributing**: Report issues or feature suggestions for the Android client via [GitHub Issues](https://github.com/XAgent-Xcoder/Xagent-Android/issues). This repository does not accept external pull requests (enforced by `.github/workflows/pr-gate.yml`).
