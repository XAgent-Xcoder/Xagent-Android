# Android 任务卡 Kotlin 渲染 + iOS 资源 + 提升兜底 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Wire the 7-state `TaskCard` reducer into the Dart provider chain and Kotlin notification renderer so the live activity card shows real session states (running / waiting approval / waiting input / done / failed / stopped / ended), falls back to a plain notification where promotion is unavailable, keeps a finished card visible for one hour, and displays the brand X + state icons from iOS.

**Architecture:** Dart: a `taskCardOwnerProvider` watches the pet signals and a per-session outcomes map, calling `reduceTaskCard` (plan 1). `LivePush` grows a `taskCard` field alongside the existing `activity` (pet mood); the bridge pushes both. Kotlin: `LiveContent.Kind` gains `WAITING_APPROVAL`, `WAITING_INPUT`, `STOPPED`, `ENDED`; `fromMap` learns to parse the `state` wire key (7-state) in addition to the legacy 4-state `kind`. `LiveActivity.update` prefers `taskCard` over `agent` when both are present. `apply()` no longer cancels when promotion is unavailable — it posts a plain notification. `ENDING_TIMEOUT_MS` goes from 15 s to 1 h. The 8 PNGs from iOS (brand X + 7 state templates) are copied into `res/drawable/`, tinted per-state.

**Tech Stack:** Dart (Flutter), Kotlin (JVM), Android notification APIs, PNG resources.

**Spec:** `docs/design/android-conversation-live-updates.md` §3 (7-state table, visual spec, terminal window), §4 step 3 (update notification + deep-link).

**Plan 1 (reducer):** `docs/superpowers/plans/2026-11-30-android-task-card-reducer.md` — produces `TaskCard`, `TaskCardOwner`, `taskStateOf`, `reduceTaskCard` in `app/lib/notify/task_card.dart`.

## Global Constraints

- 7 states exactly: `running`, `waiting_approval`, `waiting_input`, `done`, `failed`, `stopped`, `ended` (spec §3).
- Terminal window: 1 hour (spec §3: "建议跨端对齐为一小时"). `ENDING_TIMEOUT_MS = 1 * 3_600_000L`.
- Timer only while non-terminal and `since` is present (spec §3 running row; iOS `isTerminal` rule).
- Promotion fallback: when the system cannot promote (no `canPostPromotedNotifications`, no XiaomiFocus), post a plain ongoing notification instead of cancelling (spec §3: "普通通知可用但不能提升时，仍更新一条普通任务卡").
- Phone control still outranks the task card (`LiveContent.pick(phone, agent)` unchanged).
- The pet keeps consuming the same signals (`liveActivityOf` path untouched). `taskCard` is a parallel field.
- Deep-link: reuse `ChatNotifier.sessionIntent` (spec §4 step 3).
- Resource copy: 8 PNGs from `../Xagent-IOS/app/ios/LiveActivityWidget/Assets.xcassets/` — brand `XAgentMark.png` (original, NOT tinted) + 7 state templates (tinted per-state at runtime). Also `xagent_mono.xml` (white adaptive mark) for the notification small icon.
- l10n: the 7 chip words already exist from plan 1 (`taskRunning`, `taskWaitingApproval`, …). Kotlin `AppStrings` needs the corresponding resource IDs or reads them from the Dart wire.
- No OHOS changes (spec is Android-only for now).
- Existing `live_activity_test.dart` and `notify_golden_test.dart` must not regress.

## Review Focus

- **A terminal card persists for one hour.** `ENDING_TIMEOUT_MS=1h` means a `done` card stays visible. If the user locks the phone, walks away, and comes back 45 min later, the green-check card is still there. If they start a new round, the card is replaced. Test: a terminal `TaskCard` with `since=null` must not show a timer and must post with the 1 h timeout.
- **A non-promotable device still gets a plain notification.** The current `apply()` cancels when neither `canPromote` nor `XiaomiFocus.allowed`. After this change, it posts a plain notification (no promotion extras, no chronometer chip) with `VISIBILITY_PRIVATE` and the same deep-link. Test: `LiveContent` with a 7-state kind and no promotion capability must produce a valid `Notification.Builder` call (JVM test with a mocked `Context`).
- **Phone control beats the task card.** `pick(phone, agent)` is unchanged. Test: a `PHONE` content + a `DONE` task card → `PHONE` wins.
- **The state template is tinted per-state, the brand X is not.** `stateRunning.png` → blue, `stateApproval.png` → amber, etc. `XAgentMark.png` → original cyan. Test: resource file existence + the `post()` code applies `setColor` to the state icon and does NOT apply it to the brand mark.
- **A running card shows a chronometer from `since`.** `sinceMs` is set and the notification uses `setUsesChronometer(true)`. A terminal card has `sinceMs=null` and no chronometer. Test: `LiveContent` for `running` carries `sinceMs`; `done` does not.

---

### Task 1: Dart — `taskCardOwnerProvider` + `LivePush.taskCard` + bridge

**Files:**
- Modify: `app/lib/state/live_activity_state.dart` (add the provider, extend `LivePush`)
- Modify: `app/lib/notify/notify_channel.dart` (`LivePush` class: add `taskCard` field, `toMap`)
- Test: `app/test/notify/task_card_provider_test.dart` (new)

**Interfaces:**
- Consumes: `reduceTaskCard`, `TaskCardOwner`, `TaskCard` (plan 1, `app/lib/notify/task_card.dart`); `petSignalsProvider`, `notifyChannelProvider` (existing); `HostRef`, `PetRun`, `PetPending`, `PetFocus` (existing).
- Produces:
  ```dart
  /// The current task-card owner (sticky target). Watched by the bridge.
  final taskCardOwnerProvider = Provider<TaskCardOwner>((ref) { ... });

  /// LivePush now carries taskCard alongside activity (pet mood).
  // In notify_channel.dart:
  class LivePush {
    const LivePush({required this.enabled, this.packId, this.activity, this.taskCard});
    final TaskCard? taskCard;  // NEW
    Map<String, Object?> toMap() => {
      'enabled': enabled,
      'packId': ?packId,
      'activity': ?activity?.toMap(),
      'taskCard': ?taskCard?.toMap(),  // NEW
    };
  }
  ```

- [ ] **Step 1: Write the failing provider test**

Create `app/test/notify/task_card_provider_test.dart`. Use `ProviderContainer` to seed `petSignalsProvider` and the outcomes map, then read `taskCardOwnerProvider`. Test: (a) a running focus produces a `TaskCardOwner` with a `running` card; (b) no signals produce `TaskCardOwner()` (null card); (c) `LivePush.toMap` includes the `taskCard` key when set.

- [ ] **Step 2: Run test to verify it fails**

Run: `DSH_TEST_FONT_DIR=… flutter test test/notify/task_card_provider_test.dart`
Expected: FAIL — `taskCardOwnerProvider` undefined.

- [ ] **Step 3: Implement the provider in `live_activity_state.dart` and extend `LivePush` in `notify_channel.dart`**

The provider watches `petSignalsProvider`, maintains a `TaskCardOwner` (seeded once, sticky), and calls `reduceTaskCard` on each change. `LivePush` gains the `taskCard` field; `livePushProvider` passes it through.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/notify/task_card_provider_test.dart`
Expected: PASS.

- [ ] **Step 5: Run the existing notify test suite to catch regressions**

Run: `flutter test test/notify/`
Expected: all existing tests still pass.

- [ ] **Step 6: Commit**

```bash
git add app/lib/state/live_activity_state.dart app/lib/notify/notify_channel.dart app/test/notify/task_card_provider_test.dart
git commit -m "feat(live): taskCardOwnerProvider + LivePush.taskCard bridge"
```

---

### Task 2: Kotlin — `LiveContent` 7-state + `LiveActivity` taskCard preference + promotion fallback + 1 h window

**Files:**
- Modify: `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/LiveContent.kt` (new `Kind`s, `fromMap` state parsing)
- Modify: `app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/LiveActivity.kt` (`update` signature, `apply` fallback, `ENDING_TIMEOUT_MS`, `post` chronometer)
- Test: `app/android/app/src/test/kotlin/…/notify/LiveContentTest.kt` (extend with 7-state parsing)
- Test: `app/android/app/src/test/kotlin/…/notify/LiveActivityPromotionTest.kt` (new: fallback behavior)

**Interfaces:**
- Consumes: `LiveContent.fromMap` (existing), the wire shape from Task 1's `TaskCard.toMap()`.
- Produces:
  - `LiveContent.Kind` gains `WAITING_APPROVAL("waitingApproval")`, `WAITING_INPUT("waitingInput")`, `STOPPED("stopped")`, `ENDED("ended")`.
  - `LiveContent.fromMap` parses both the legacy `kind` key (4-state) and the new `state` key (7-state); `state` wins when present.
  - `LiveActivity.update(context, enabled, packId, agent, taskCard)` — 5-arg; `taskCard` (a `Map<*,*>?` parsed via `fromMap`) is preferred over `agent`.
  - `apply()` posts a plain notification when promotion is unavailable (no cancel).
  - `ENDING_TIMEOUT_MS = 3_600_000L`.

- [ ] **Step 1: Extend `LiveContentTest` with 7-state parsing**

Add test cases: `fromMap({'state': 'waitingApproval', …})` → `Kind.WAITING_APPROVAL`; `fromMap({'state': 'ended', …})` → `Kind.ENDED`; a legacy `{'kind': 'running', …}` → `Kind.RUNNING` (backward compat). A `state` key present alongside a `kind` key → `state` wins.

- [ ] **Step 2: Run test to verify it fails**

Run: `cd app/android && ./gradlew :app:testDebugUnitTest --tests "…LiveContentTest"`
Expected: FAIL — `WAITING_APPROVAL` enum not found.

- [ ] **Step 3: Implement the new `Kind`s + `fromMap` in `LiveContent.kt`**

Add 4 enum entries; extend `fromMap` to check `m["state"]` first (7-state), fall back to `m["kind"]` (4-state). `ending` getter: `DONE || FAILED || STOPPED || ENDED` (all 4 terminal states carry the 1 h timeout).

- [ ] **Step 4: Run test to verify it passes**

Run: `./gradlew :app:testDebugUnitTest --tests "…LiveContentTest"`
Expected: PASS.

- [ ] **Step 5: Write the promotion-fallback test**

`LiveActivityPromotionTest`: with a mocked `Context` where `canPostPromotedNotifications()` is false and `XiaomiFocus.allowed` is false, `apply()` must still call `nm.notify()` (not `nm.cancel()`). The notification must have `VISIBILITY_PRIVATE`, no `EXTRA_REQUEST_PROMOTED_ONGOING`, and a valid content intent.

- [ ] **Step 6: Run test to verify it fails**

Run: `./gradlew :app:testDebugUnitTest --tests "…LiveActivityPromotionTest"`
Expected: FAIL — current `apply()` cancels.

- [ ] **Step 7: Implement the fallback in `LiveActivity.kt`**

Change `apply()`: when `enabled(ctx)` is true but promotion is unavailable, post a plain notification (strip the promotion extras, strip the chronometer chip, keep `VISIBILITY_PRIVATE` and the deep-link). Change `ENDING_TIMEOUT_MS` to 3600000. Add the `taskCard` parameter to `update()` and prefer it over `agent` when both are non-null.

- [ ] **Step 8: Run test to verify it passes**

Run: `./gradlew :app:testDebugUnitTest --tests "…LiveActivityPromotionTest"`
Expected: PASS.

- [ ] **Step 9: Run all existing notify tests**

Run: `./gradlew :app:testDebugUnitTest --tests "…notify.*"`
Expected: all pass.

- [ ] **Step 10: Commit**

```bash
git add app/android/app/src/main/kotlin/…/notify/LiveContent.kt app/android/app/src/main/kotlin/…/notify/LiveActivity.kt app/android/app/src/test/kotlin/…/notify/LiveContentTest.kt app/android/app/src/test/kotlin/…/notify/LiveActivityPromotionTest.kt
git commit -m "feat(live): 7-state LiveContent, promotion fallback, 1h terminal window"
```

---

### Task 3: iOS resource copy — brand X, 7 state templates, mono adaptive mark

**Files:**
- Create: `app/android/app/src/main/res/drawable/xagent_mark.png` (brand X, original)
- Create: `app/android/app/src/main/res/drawable/state_running.png` … `state_ended.png` (7 templates)
- Create: `app/android/app/src/main/res/drawable-xhdpi/ic_stat_dsh.png` (replace the current small icon with the white mono mark, or keep the existing and add the brand mark as the large icon)
- Modify: `app/android/app/src/main/kotlin/…/notify/LiveActivity.kt` (`post()` uses the brand X as `largeIcon`, the state template as `smallIcon` or in the chip area, tinted per-state)
- Test: `app/android/app/src/test/kotlin/…/notify/LiveActivityResourcesTest.kt` (resource existence + correct tint application)

**Interfaces:**
- Consumes: `XAgentMark.png` (512×402, original cyan), `stateRunning/Approval/Question/Done/Failed/Stopped/Ended.png` (256×256 templates), `xagent_mono.xml` (108dp white vector) from `../Xagent-IOS/app/ios/LiveActivityWidget/Assets.xcassets/` and `../Xagent-IOS/Xagent-Logo/04_Android/res/drawable/`.
- Produces: resource files in `res/drawable/` and `res/drawable-xhdpi/`. `post()` applies `setColor(statusColor)` to the state template and leaves `XAgentMark` original.

- [ ] **Step 1: Copy the 8 PNGs + the mono vector from iOS**

```bash
IOS_ASSETS=../Xagent-IOS/app/ios/LiveActivityWidget/Assets.xcassets
ANDROID_RES=app/android/app/src/main/res
# Brand X (original, NOT template)
cp "$IOS_ASSETS/XAgentMark.imageset/XAgentMark.png" "$ANDROID_RES/drawable/xagent_mark.png"
# 7 state templates (will be tinted at runtime)
for s in Running Approval Question Done Failed Stopped Ended; do
  cp "$IOS_ASSETS/state$s.imageset/state$s.png" "$ANDROID_RES/drawable/state_${s,,}.png"
done
# Mono adaptive mark (white, for the notification small icon)
cp ../Xagent-IOS/Xagent-Logo/04_Android/res/drawable/xagent_mono.xml "$ANDROID_RES/drawable/"
```

- [ ] **Step 2: Write the resource test**

`LiveActivityResourcesTest`: verify the 8 PNG files exist in the built APK's res (or in the source tree for unit tests), and that `xagent_mark.png` is NOT a template (original rendering) while the 7 state PNGs ARE templates. The tint colors match the iOS spec: running `#5CBFFF`, approval `#FFC74D`, question `#C79AFF`, done `#5BE68C`, failed `#FF8C80`, stopped `#D9D9D9`, ended `#999999`.

- [ ] **Step 3: Run test to verify it fails (no resources yet)**

Run: `./gradlew :app:testDebugUnitTest --tests "…LiveActivityResourcesTest"`
Expected: FAIL — resources not found.

- [ ] **Step 4: Implement the tint in `post()`**

In `LiveActivity.post()`: load `xagent_mark.png` as the `largeIcon` (original, no tint). Load the state template (e.g. `state_running.png`) as the `smallIcon` or as a chip-area icon, apply `setColor(statusColor)` where `statusColor` maps the 7 states to the exact hex values from the iOS spec.

- [ ] **Step 5: Run test to verify it passes**

Run: `./gradlew :app:testDebugUnitTest --tests "…LiveActivityResourcesTest"`
Expected: PASS.

- [ ] **Step 6: Build the APK to confirm resources compile**

Run: `cd app && flutter build apk --debug` (or `./gradlew :app:assembleDebug`)
Expected: build succeeds, no missing-resource errors.

- [ ] **Step 7: Commit**

```bash
git add app/android/app/src/main/res/drawable/ app/android/app/src/main/kotlin/…/notify/LiveActivity.kt app/android/app/src/test/kotlin/…/notify/LiveActivityResourcesTest.kt
git commit -m "feat(live): copy iOS brand + 7-state resources, tint per-state"
```

---

### Task 4: Deep-link — reuse `ChatNotifier.sessionIntent` for the task card

**Files:**
- Modify: `app/android/app/src/main/kotlin/…/notify/LiveActivity.kt` (`openIntent()` already calls `ChatNotifier.sessionIntent` — verify it passes the correct host/sessionId/eventId from the 7-state `LiveContent`)
- Test: `app/android/app/src/test/kotlin/…/notify/LiveActivityDeepLinkTest.kt` (verify the intent carries the right parameters)

**Interfaces:**
- Consumes: `ChatNotifier.sessionIntent(session, host, "live", eventId, ID)` (existing).
- Produces: a `PendingIntent` that opens the correct session on the correct host, with the optional request ID.

- [ ] **Step 1: Write the deep-link test**

Verify that `openIntent` for a `LiveContent` with `host="ssh:lab"`, `sessionId="sess-1"`, `eventId="evt-9"` produces an intent with those exact parameters.

- [ ] **Step 2: Run test to verify it fails (if the current code doesn't pass the 7-state fields through)**

- [ ] **Step 3: Implement / verify the pass-through**

- [ ] **Step 4: Run test to verify it passes**

- [ ] **Step 5: Commit**

```bash
git commit -m "feat(live): deep-link carries the 7-state task card identity"
```

---

### Task 5: Wire the Dart bridge to the Kotlin `update` 5-arg signature

**Files:**
- Modify: `app/android/app/src/main/kotlin/…/notify/NotifyPlugin.kt` (the method channel handler for `live`: parse `taskCard` from the wire and pass it to `LiveActivity.update`)
- Test: `app/test/notify/notify_channel_test.dart` (verify the `live` method sends `taskCard` in the map)

**Interfaces:**
- Consumes: `LivePush.toMap()` (Task 1, includes `taskCard`).
- Produces: `LiveActivity.update(context, enabled, packId, agent, taskCard)` called with the parsed task card.

- [ ] **Step 1: Write the channel test**

Verify that `NotifyChannel.live(LivePush(enabled: true, taskCard: someCard))` sends a map with `taskCard` key.

- [ ] **Step 2: Run test to verify it fails**

- [ ] **Step 3: Implement in `NotifyPlugin.kt`**

Parse `args["taskCard"]` as a `Map<*,*>?`, pass it to `LiveActivity.update`.

- [ ] **Step 4: Run test to verify it passes**

- [ ] **Step 5: Commit**

```bash
git commit -m "feat(live): NotifyPlugin passes taskCard to LiveActivity.update"
```
