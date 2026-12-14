# Xagent Android

[Back to Xagent Android](../README.en.md) · Android engineering reference. Counts and pinned versions reflect the original snapshot. Check the build files before updating.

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
