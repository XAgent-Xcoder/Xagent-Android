# Android 全会话任务卡归约器 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a pure-Dart reducer that maps real session signals (running, pending approval/question, turn outcome) to a 7-state task card for a sticky main target — the foundation the Kotlin renderer and remote tracking build on.

**Architecture:** A new `TaskCard` value + `TaskState` enum + two pure functions in `app/lib/notify/task_card.dart`. `taskStateOf` maps signals for a given target to one of 7 states; `reduceTaskCard` owns the sticky target and decides whether an incoming batch replaces the card (explicit open/switch or re-query only — late events for another session never steal it). It consumes the existing `TurnOutcome` from `chat_alerts.dart`, so the terminal classification is the real one. The pet keeps consuming the same signals untouched; this file only adds a parallel card source.

**Tech Stack:** Dart (Flutter app), Riverpod-free pure functions, `flutter test`.

**Spec:** `docs/design/android-conversation-live-updates.md` — §2 (three execution positions, one state set), §3 (the 7-state table, timer, terminal window), §4 steps 1–2 (wire up online state, unify state ownership).

## Global Constraints

- 7 states, exactly: `running`, `waiting_approval`, `waiting_input`, `done`, `failed`, `stopped`, `ended` (spec §3 table).
- Terminal classification reuses `TurnOutcome` semantics: `completed`/`max-tokens`→`done`, `aborted`→`stopped`, else→`failed`. `ended` is only for "confirmed ended, result unknown" — a network drop itself never produces a terminal state (spec §3: "网络中断本身不能产生终态").
- Timer (`since`) only while non-terminal and a reliable start exists; terminal states carry no `since` (spec §3 running row + iOS `isTerminal` rule).
- Display copy uses NEW `task*` l10n keys, spec-aligned (待审批/待回答/已完成/出错了/已停止/已结束), so the pet's existing `liveChip*` copy is not touched.
- l10n changes go in `app/lib/l10n/parts/live_zh.arb` + `live_en.arb` (both languages, synced), then `python3 app/tool/l10n_merge.py` + `--check`. No hand-editing generated output.
- Pure and synchronous: no `Future`, no I/O, no Riverpod. Testable with `flutter test`.
- This is plan 1 of 3 for the spec. Plan 2 = Kotlin `LiveContent.kt`/`LiveActivity.kt` 7-state render + iOS resource copy + promotion fallback + 15s→1h. Plan 3 = remote `trackLiveActivity` port + native receiver. Do not reach into those here.

## Review Focus

Five input classes / failure modes the spec implies that no task's test exercises yet, most-likely-to-bite first. Each gets a test added to the owning task in that task's step style.

**The reducer's one real input seam (for the executor, not a test):** `runs`/`pending`/`focus` already exist as the global pet signals (`petSignalsProvider` in `pet_signals.dart`). The `outcomes` map (sessionId → last `TurnOutcome`) does NOT exist as a global today — it is computed per-idle-edge inside `HostAlertTracker._onIdle` (`chat_alerts.dart:745-806`). Feeding `reduceTaskCard` a real outcomes map, and bridging its result into the existing `livePushProvider`/`NotifyChannel.live` chain, is the first task of **plan 2** (Kotlin render + iOS resource copy), deliberately kept out of this plan so the pet's behavior and the existing `liveActivityOf` path are untouched until the reducer is proven right.

- **Late terminal for a superseded round.** A `done` arrives for round A after the user opened round B on the same session. Expected: B's card is not repainted green; the late A event is dropped. → test in Task 3.
- **Stale pending after its request was answered on another client.** A `UserQuestionRequestedEvent` is in `pending` but the target already has a newer terminal `TurnOutcome` for the same turn. Expected: terminal wins, no phantom `waiting_input`. → test in Task 2.
- **`max-tokens` shown as success.** Spec §4.1 flags that the existing notification maps `max-tokens`→done and the card must decide its meaning. Expected: `done` is shown (matches iOS green-check), not silently `failed`, and the plan records this choice. → test in Task 2.
- **Network drop with no turn/end record.** The session is no longer running and there is no `TurnOutcome`. Expected: `ended`, never a fabricated `done`/`failed`. → test in Task 2.
- **Two hosts, same session title, one sticky target.** A focus opens a running session on host X; a late running signal for the same title on host Y arrives. Expected: the card stays bound to host X's session; host Y never steals it. → test in Task 3.

---

### Task 1: `TaskState` enum, `TaskCard` value, copy

**Files:**
- Create: `app/lib/notify/task_card.dart`
- Modify: `app/lib/l10n/parts/live_zh.arb`
- Modify: `app/lib/l10n/parts/live_en.arb`
- Test: `app/test/notify/task_card_test.dart`

**Interfaces:**
- Consumes: nothing from later tasks.
- Produces: `enum TaskState { running, waitingApproval, waitingInput, done, failed, stopped, ended }`; `class TaskCard` with fields `state`, `host`, `sessionId`, `title`, `chip`, `publicText`, `since` (`DateTime?`), `eventId` (`String?`), `source` (`String?` — display only: `dsh`/`claude-code`/`codex`), `turn` (`String?` — remote `runRef` / local recoverable turn id); methods `toMap()` (wire shape), `==`, `hashCode`; `bool TaskCard.isTerminal` (done|failed|stopped|ended).
- Produces (copy, used by Task 2): l10n getters `appL10n.taskRunning/taskWaitingApproval/taskWaitingInput/taskDone/taskFailed/taskStopped/taskEnded` and `taskPublic` (brand-only line for the hidden lock screen).

- [ ] **Step 1: Add the 7 `task*` chip words + one public line to both ARB files**

In `app/lib/l10n/parts/live_zh.arb` add:
```json
"taskRunning": "运行中",
"taskWaitingApproval": "待审批",
"taskWaitingInput": "待回答",
"taskDone": "已完成",
"taskFailed": "出错了",
"taskStopped": "已停止",
"taskEnded": "已结束",
"taskPublic": "Xagent 有任务在跑"
```
In `app/lib/l10n/parts/live_en.arb` add:
```json
"taskRunning": "Running",
"taskWaitingApproval": "Approve",
"taskWaitingInput": "Reply",
"taskDone": "Done",
"taskFailed": "Failed",
"taskStopped": "Stopped",
"taskEnded": "Ended",
"taskPublic": "Xagent has a running task"
```

- [ ] **Step 2: Run the l10n generator and check**

Run: `python3 app/tool/l10n_merge.py`
Run: `python3 app/tool/l10n_merge.py --check`
Expected: exit 0, no diff (generated product now includes the new keys).

- [ ] **Step 3: Write the failing test**

Create `app/test/notify/task_card_test.dart`:
```dart
import 'package:dsh_app/notify/task_card.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('TaskCard exposes the seven states and a terminal flag', () {
    expect(TaskState.values.map((s) => s.name),
        containsAll(['running', 'waitingApproval', 'waitingInput', 'done', 'failed', 'stopped', 'ended']));
    expect(const TaskCard(state: TaskState.done, host: 'h', sessionId: 's').isTerminal, isTrue);
    expect(const TaskCard(state: TaskState.running, host: 'h', sessionId: 's').isTerminal, isFalse);
    expect(const TaskCard(state: TaskState.waitingInput, host: 'h', sessionId: 's').isTerminal, isFalse);
  });

  test('toMap carries state, identity, copy and the turn id', () {
    final since = DateTime.fromMillisecondsSinceEpoch(1234);
    final card = TaskCard(
      state: TaskState.waitingApproval,
      host: 'ssh:myhost',
      sessionId: 'sess-1',
      title: '我的会话',
      chip: '待审批',
      publicText: 'Xagent 有任务在跑',
      since: null,
      eventId: 'evt-9',
      source: 'claude-code',
      turn: 'runRef-7',
    );
    final m = card.toMap();
    expect(m['state'], 'waitingApproval');
    expect(m['host'], 'ssh:myhost');
    expect(m['sessionId'], 'sess-1');
    expect(m['chip'], '待审批');
    expect(m['eventId'], 'evt-9');
    expect(m['source'], 'claude-code');
    expect(m['turn'], 'runRef-7');
    expect(m['sinceMs'], isNull);
  });
}
```

- [ ] **Step 4: Run the test to verify it fails**

Run: `cd app && flutter test test/notify/task_card_test.dart`
Expected: FAIL — `task_card.dart` does not exist yet (compile error on the import).

- [ ] **Step 5: Implement `TaskState` and `TaskCard` in `app/lib/notify/task_card.dart`**

```dart
import 'package:flutter/foundation.dart';

enum TaskState {
  running,
  waitingApproval,
  waitingInput,
  done,
  failed,
  stopped,
  ended,
}

/// The 7-state main task card (spec §3). One per account+host+session+turn.
/// Pure value: equal cards are not re-rendered. [isTerminal] gates the timer.
@immutable
class TaskCard {
  const TaskCard({
    required this.state,
    required this.host,
    required this.sessionId,
    this.title = '',
    this.chip = '',
    this.publicText = '',
    this.since,
    this.eventId,
    this.source,
    this.turn,
  });

  final TaskState state;
  final String host;
  final String sessionId;
  final String title;
  final String chip;
  final String publicText;
  final DateTime? since;
  final String? eventId;
  final String? source;
  final String? turn;

  /// done | failed | stopped | ended — no timer, terminal window applies.
  bool get isTerminal =>
      state == TaskState.done ||
      state == TaskState.failed ||
      state == TaskState.stopped ||
      state == TaskState.ended;

  Map<String, Object?> toMap() => {
    'state': state.name,
    'host': host,
    'sessionId': sessionId,
    'title': title,
    'chip': chip,
    'publicText': publicText,
    'sinceMs': ?since?.millisecondsSinceEpoch,
    'eventId': ?eventId,
    'source': ?source,
    'turn': ?turn,
  };

  @override
  bool operator ==(Object other) =>
      other is TaskCard &&
      other.state == state &&
      other.host == host &&
      other.sessionId == sessionId &&
      other.title == title &&
      other.chip == chip &&
      other.publicText == publicText &&
      other.since == since &&
      other.eventId == eventId &&
      other.source == source &&
      other.turn == turn;

  @override
  int get hashCode =>
      Object.hash(state, host, sessionId, title, chip, publicText, since, eventId, source, turn);
}
```

- [ ] **Step 6: Run the test to verify it passes**

Run: `cd app && flutter test test/notify/task_card_test.dart`
Expected: PASS (both tests).

- [ ] **Step 7: Commit**

```bash
git add app/lib/notify/task_card.dart app/test/notify/task_card_test.dart \
        app/lib/l10n/parts/live_zh.arb app/lib/l10n/parts/live_en.arb
git commit -m "feat(live): 7-state TaskCard value + copy

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 2: `taskStateOf` — the 7-state mapping for one target

**Files:**
- Modify: `app/lib/notify/task_card.dart` (add the function)
- Test: `app/test/notify/task_card_test.dart` (extend `main`)

**Interfaces:**
- Consumes: `TaskState`, `TaskCard` (Task 1); `TurnOutcome` from `chat_alerts.dart` (its `kind` ∈ {done, failed, stopped}, `reason.kind` ∈ TurnEndReason vocabulary); `PetPending` from `pet_mood.dart` (`target`, `question`, `key`); `PetRun` from `pet_mood.dart` (`host`, `root`, `since`).
- Produces:
  ```dart
  /// Map one target's signals to its state (spec §3). [pending]/[runs] are the
  /// global lists; [outcome] is the target's last turn result; [running] is
  /// whether the target currently has a run. Returns null when there is no
  /// card (nothing running, no request, no outcome).
  TaskState? taskStateOf({
    required bool running,
    required PetPending? pending,      // the target's open approval/question
    TurnOutcome? outcome,              // the target's last terminal result
    bool endedUnknown = false,
  });
  ```
  Precedence (first match wins): open request → `waitingApproval`/`waitingInput`; else terminal `outcome` → `done`/`failed`/`stopped`; else `running` → `running`; else `endedUnknown` → `ended`; else `null`.

- [ ] **Step 1: Write the failing tests**

Append to `app/test/notify/task_card_test.dart` `main`:
```dart
group('taskStateOf precedence', () {
  test('open approval beats a stale terminal outcome', () {
    final p = PetPending(target: const PetTarget('h', 's'), question: false, key: 'e1');
    final o = TurnOutcome(kind: AlertKind.done, reason: const TurnEndReason(kind: 'completed'));
    expect(taskStateOf(running: false, pending: p, outcome: o), TaskState.waitingApproval);
  });

  test('open question maps to waitingInput', () {
    final p = PetPending(target: const PetTarget('h', 's'), question: true, key: 'e2');
    expect(taskStateOf(running: false, pending: p), TaskState.waitingInput);
  });

  test('terminal outcome wins when no request is open', () {
    expect(taskStateOf(running: false, outcome: TurnOutcome(kind: AlertKind.done, reason: const TurnEndReason(kind: 'completed'))), TaskState.done);
    expect(taskStateOf(running: false, outcome: TurnOutcome(kind: AlertKind.stopped, reason: const TurnEndReason(kind: 'aborted'))), TaskState.stopped);
    expect(taskStateOf(running: false, outcome: TurnOutcome(kind: AlertKind.failed, reason: const TurnEndReason(kind: 'error'))), TaskState.failed);
  });

  test('max-tokens is shown as done, not failed (spec §4.1)', () {
    expect(taskStateOf(running: false, outcome: TurnOutcome(kind: AlertKind.done, reason: const TurnEndReason(kind: 'max-tokens'))), TaskState.done);
  });

  test('network drop with no result is ended, never a fake done', () {
    expect(taskStateOf(running: false, endedUnknown: true), TaskState.ended);
  });

  test('running with nothing else is running', () {
    expect(taskStateOf(running: true), TaskState.running);
  });

  test('nothing at all is no card', () {
    expect(taskStateOf(running: false), isNull);
  });
});
```
(`PetTarget`/`PetPending` are from `pet_mood.dart`; `AlertKind`/`TurnOutcome` from `chat_alerts.dart`; `TurnEndReason` from `package:dsh_client` — add the imports to the test if not already present.)

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd app && flutter test test/notify/task_card_test.dart`
Expected: FAIL — `taskStateOf` undefined.

- [ ] **Step 3: Implement `taskStateOf` in `app/lib/notify/task_card.dart`**

Add imports for `TurnOutcome`/`AlertKind` (`chat_alerts.dart`) and `PetPending` (`../pets/pet_mood.dart`). Body:
```dart
TaskState? taskStateOf({
  required bool running,
  PetPending? pending,
  TurnOutcome? outcome,
  bool endedUnknown = false,
}) {
  if (pending != null) {
    return pending.question ? TaskState.waitingInput : TaskState.waitingApproval;
  }
  if (outcome != null) {
    return switch (outcome.kind) {
      AlertKind.done => TaskState.done,
      AlertKind.stopped => TaskState.stopped,
      AlertKind.failed => TaskState.failed,
      _ => TaskState.done,
    };
  }
  if (running) return TaskState.running;
  if (endedUnknown) return TaskState.ended;
  return null;
}
```

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd app && flutter test test/notify/task_card_test.dart`
Expected: PASS (the whole file, including Task 1's tests).

- [ ] **Step 5: Commit**

```bash
git add app/lib/notify/task_card.dart app/test/notify/task_card_test.dart
git commit -m "feat(live): taskStateOf maps signals to the seven states

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```

---

### Task 3: `reduceTaskCard` — sticky-target ownership

**Files:**
- Modify: `app/lib/notify/task_card.dart` (add `TaskCardOwner` + `reduceTaskCard`)
- Test: `app/test/notify/task_card_test.dart` (extend `main`)

**Interfaces:**
- Consumes: `TaskState`, `TaskCard`, `taskStateOf` (Tasks 1–2); `PetRun`, `PetPending`, `PetFocus` from `pet_mood.dart` / `pet_state.dart`; `TurnOutcome` from `chat_alerts.dart`.
- Produces:
  ```dart
  /// The current main card and the round it belongs to. [turn] pins the round
  /// so a late event for a superseded round cannot repaint it (spec §4.2).
  @immutable
  class TaskCardOwner {
    const TaskCardOwner({this.card, this.turn});
    final TaskCard? card;
    final String? turn;
  }

  /// Evaluate signals against the sticky target. The target is [owner.card]'s
  /// session, UNLESS [focus] opens a different RUNNING session — that explicit
  /// switch (or re-query) is the only thing that replaces it. Late signals for
  /// other sessions never steal the card.
  TaskCardOwner reduceTaskCard({
    required TaskCardOwner owner,
    required List<PetRun> runs,
    required List<PetPending> pending,
    PetFocus? focus,
    Map<String, TurnOutcome> outcomes,   // sessionId -> last result
    String host,
    DateTime Function(PetRun) sinceOf,
    String Function(TaskState) chipOf,
    String publicText,
    bool endedUnknown = false,
  });
  ```
  Rules the tests pin: (a) opening a running session via `focus` moves the target; (b) a terminal outcome stays until a NEW run on the same session; (c) a late terminal for a superseded `turn` is dropped; (d) a same-title running session on another host does not steal.

- [ ] **Step 1: Write the failing tests**

Append to `main`:
```dart
group('reduceTaskCard sticky target', () {
  PetRun run(String host, String root, [DateTime? since]) =>
      PetRun(host: host, root: root, title: 'T', since: since, subagent: false);
  PetPending req(String host, String root, bool q) =>
      PetPending(target: PetTarget(host, root), question: q, key: 'k', subagent: false);
  const chip = (TaskState s) => s.name; // no l10n: chip copy is supplied, so no binding needed

  test('opening a running session via focus moves the target', () {
    final owner = reduceTaskCard(
      owner: const TaskCardOwner(),
      runs: [run('h1', 's1')],
      pending: const [],
      focus: const PetFocus(target: PetTarget('h1', 's1'), title: 'T'),
      outcomes: const {},
      host: 'h1',
      sinceOf: (r) => DateTime.fromMillisecondsSinceEpoch(1000),
      chipOf: chip,
      publicText: 'P',
    );
    expect(owner.card?.sessionId, 's1');
    expect(owner.card?.state, TaskState.running);
  });

  test('a terminal outcome stays until a NEW run on the same session', () {
    var o = reduceTaskCard(
      owner: const TaskCardOwner(),
      runs: [run('h1', 's1')],
      pending: const [],
      focus: const PetFocus(target: PetTarget('h1', 's1'), title: 'T'),
      outcomes: {}, host: 'h1',
      sinceOf: (r) => DateTime.fromMillisecondsSinceEpoch(1000),
      chipOf: chip, publicText: 'P',
    );
    o = reduceTaskCard(
      owner: o, runs: const [], pending: const [],
      focus: const PetFocus(target: PetTarget('h1', 's1'), title: 'T'),
      outcomes: {'s1': TurnOutcome(kind: AlertKind.done, reason: const TurnEndReason(kind: 'completed'))},
      host: 'h1', sinceOf: (r) => DateTime.fromMillisecondsSinceEpoch(1000),
      chipOf: chip, publicText: 'P',
    );
    expect(o.card?.state, TaskState.done);
    // still done with no new run
    o = reduceTaskCard(
      owner: o, runs: const [], pending: const [],
      focus: const PetFocus(target: PetTarget('h1', 's1'), title: 'T'),
      outcomes: {'s1': TurnOutcome(kind: AlertKind.done, reason: const TurnEndReason(kind: 'completed'))},
      host: 'h1', sinceOf: (r) => DateTime.fromMillisecondsSinceEpoch(1000),
      chipOf: chip, publicText: 'P',
    );
    expect(o.card?.state, TaskState.done);
    // a new run on the same session resets to running
    o = reduceTaskCard(
      owner: o, runs: [run('h1', 's1')], pending: const [],
      focus: const PetFocus(target: PetTarget('h1', 's1'), title: 'T'),
      outcomes: const {}, host: 'h1',
      sinceOf: (r) => DateTime.fromMillisecondsSinceEpoch(2000),
      chipOf: chip, publicText: 'P',
    );
    expect(o.card?.state, TaskState.running);
  });

  test('a late terminal for a superseded round does not repaint (Review Focus)', () {
    var o = reduceTaskCard(
      owner: const TaskCardOwner(), runs: [run('h1', 's1')], pending: const [],
      focus: const PetFocus(target: PetTarget('h1', 's1'), title: 'T'),
      outcomes: {}, host: 'h1',
      sinceOf: (r) => DateTime.fromMillisecondsSinceEpoch(1000),
      chipOf: chip, publicText: 'P',
    );
    o = reduceTaskCard(
      owner: o, runs: [run('h1', 's1')], pending: const [],
      focus: const PetFocus(target: PetTarget('h1', 's1'), title: 'T'),
      outcomes: {'s1': TurnOutcome(kind: AlertKind.done, reason: const TurnEndReason(kind: 'completed'), turn: 'turnA')},
      host: 'h1',
      sinceOf: (r) => DateTime.fromMillisecondsSinceEpoch(2000),
      chipOf: chip, publicText: 'P',
    );
    o = reduceTaskCard(
      owner: o, runs: [run('h1', 's1')], pending: const [],
      focus: const PetFocus(target: PetTarget('h1', 's1'), title: 'T'),
      outcomes: {}, host: 'h1',
      sinceOf: (r) => DateTime.fromMillisecondsSinceEpoch(2000),
      chipOf: chip, publicText: 'P',
    );
    // now a late done for turnA arrives while a newer run is active
    o = reduceTaskCard(
      owner: o, runs: [run('h1', 's1')], pending: const [],
      focus: const PetFocus(target: PetTarget('h1', 's1'), title: 'T'),
      outcomes: {'s1': TurnOutcome(kind: AlertKind.done, reason: const TurnEndReason(kind: 'completed'), turn: 'turnA')},
      host: 'h1',
      sinceOf: (r) => DateTime.fromMillisecondsSinceEpoch(2000),
      chipOf: chip, publicText: 'P',
    );
    expect(o.card?.state, TaskState.running, reason: 'late turnA done must not override the active round');
  });

  test('a same-title running session on another host never steals (Review Focus)', () {
    final o = reduceTaskCard(
      owner: const TaskCardOwner(),
      runs: [run('h1', 'sX'), run('h2', 'sX')],
      pending: const [],
      focus: const PetFocus(target: PetTarget('h1', 'sX'), title: 'T'),
      outcomes: const {}, host: 'h1',
      sinceOf: (r) => DateTime.fromMillisecondsSinceEpoch(1000),
      chipOf: chip, publicText: 'P',
    );
    expect(o.card?.host, 'h1');
  });
});
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `cd app && flutter test test/notify/task_card_test.dart`
Expected: FAIL — `TaskCardOwner`/`reduceTaskCard` undefined.

- [ ] **Step 3: Implement `TaskCardOwner` and `reduceTaskCard` in `app/lib/notify/task_card.dart`**

Key behavior: resolve the sticky target; only `focus` on a *different running* session moves it. A terminal card persists while `owner.turn` matches the outcome's turn; a late outcome for an older `turn` is ignored; a new run on the same session starts a new round.

```dart
TaskCardOwner reduceTaskCard({
  required TaskCardOwner owner,
  required List<PetRun> runs,
  required List<PetPending> pending,
  PetFocus? focus,
  Map<String, TurnOutcome> outcomes = const {},
  required String host,
  required DateTime Function(PetRun) sinceOf,
  required String Function(TaskState) chipOf,
  required String publicText,
  bool endedUnknown = false,
}) {
  // Target: the sticky session, moved only by an explicit open of a running one.
  String? targetId = owner.card?.sessionId;
  String? targetHost = owner.card?.host;
  if (focus != null && (targetId == null || focus.target.host != targetHost || focus.target.sessionId != targetId)) {
    final isRunning = runs.any((r) => r.host == focus.target.host && r.root == focus.target.sessionId && !r.subagent);
    if (isRunning) {
      targetId = focus.target.sessionId;
      targetHost = focus.target.host;
    }
  }
  if (targetId == null || targetHost == null) return const TaskCardOwner();

  final openReq = pending.where((p) => p.target.host == targetHost && p.target.sessionId == targetId && !p.subagent).firstOrNull;
  final myRun = runs.where((r) => r.host == targetHost && r.root == targetId && !r.subagent).firstOrNull;
  final running = myRun != null;
  final outcome = outcomes[targetId];

  // A late terminal for a round the owner already superseded is dropped.
  final superseded =
      owner.turn != null && outcome != null && outcome.turn != null && outcome.turn != owner.turn;
  final effective = superseded ? null : outcome;

  final state = taskStateOf(running: running, pending: openReq, outcome: effective, endedUnknown: endedUnknown);
  if (state == null) return const TaskCardOwner();

  final since = (running || state == TaskState.waitingApproval || state == TaskState.waitingInput) && myRun != null
      ? sinceOf(myRun)
      : null;
  final turn = effective?.turn ?? (running ? 'round-$targetId' : owner.turn);
  return TaskCardOwner(
    card: TaskCard(
      state: state,
      host: targetHost,
      sessionId: targetId,
      title: (myRun?.title ?? focus?.title ?? '').trim(),
      chip: chipOf(state),
      publicText: publicText,
      since: since,
      eventId: ?openReq?.key,
      turn: turn,
    ),
    turn: turn,
  );
}
```
Note: if `PetRun`/`PetPending`/`PetFocus`/`PetTarget` have a different field spelling than assumed (the probe reported `PetPending(target, question, key)` and `PetRun(host, root, since, title, subagent)`), match the real constructors and adjust `subagent` to the real name. Verify against `app/lib/pets/pet_mood.dart` before finalizing.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd app && flutter test test/notify/task_card_test.dart`
Expected: PASS (whole file). If a `PetRun`/`PetPending`/`PetFocus`/`PetTarget` constructor mismatch surfaces, correct the implementation and the test fixtures to the real signatures, then re-run.

- [ ] **Step 5: Run the full app test + analyze to catch collateral**

Run: `cd app && flutter analyze && flutter test`
Expected: analyze clean; existing tests still pass (no pet-behavior regression).

- [ ] **Step 6: Commit**

```bash
git add app/lib/notify/task_card.dart app/test/notify/task_card_test.dart
git commit -m "feat(live): reduceTaskCard owns the sticky main target

Co-Authored-By: Claude Code <noreply@anthropic.com>"
```
