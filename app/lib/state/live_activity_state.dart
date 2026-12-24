// Keeps the live activity (lib/notify/live_activity.dart) fed: the global pet
// state in words, pushed to `dsh/notify` whenever it changes.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../notify/live_activity.dart';
import '../notify/task_card.dart';
import '../pets/pet_mood.dart' show PetSignals;
import '../pets/pet_signals.dart';
import '../pets/pet_state.dart';
import 'android_features.dart';
import 'connection_state.dart';
import 'hosts_state.dart' show HostRef;
import 'live_activity_track_state.dart';
import 'notify_state.dart';

export '../notify/live_activity.dart';
export '../notify/task_card.dart' show TaskCard, TaskCardOwner;

/// Titles seen running or focused, so a finished conversation keeps its name.
final _liveTitlesProvider = Provider<Map<PetTarget, String>>((ref) => <PetTarget, String>{});

/// What the live activity shows now; null: nothing. Reads the pet's own
/// signals, so it sees exactly what the pet sees.
final liveActivityProvider = Provider<LiveActivity?>((ref) {
  final signals = ref.watch(petSignalsProvider);
  final titles = ref.watch(_liveTitlesProvider);
  learnLiveTitles(titles, signals.runs, focus: signals.focus);
  final prefs = ref.watch(notifyPrefsProvider);
  return liveActivityOf(
    pet: ref.watch(petStateProvider),
    runs: signals.runs,
    pending: signals.pending,
    focus: signals.focus,
    titles: titles,
    showDone: prefs.done,
    showFailed: prefs.failed,
  );
});

/// What `dsh/notify` is told: off with notifications or the switch, else the
/// activity and the pet whose pictures it uses.
final livePushProvider = Provider<LivePush>((ref) {
  final enabled = ref.watch(notifyPrefsProvider.select((p) => p.enabled && p.live));
  // Android's island is the 7-state task card (brand X) and the native phone
  // control; the 4-state pet mood is a legacy parallel source that fights the
  // card in the same notification slot (a green-X pet island popping up the
  // moment the task card is null, with no L8 viewed-dismissal). OHOS's island
  // reads the `activity` field only — it keeps the pet mood.
  final androidOnly = ref.watch(operatingSystemProvider) == 'android';
  return LivePush(
    enabled: enabled,
    packId: ref.watch(petStateProvider.select((s) => s.packId == noPetId ? null : s.packId)),
    activity: enabled && !androidOnly ? ref.watch(liveActivityProvider) : null,
    taskCard: enabled ? ref.watch(taskCardProvider) : null,
  );
});

/// Watch it to keep the live activity fed (with the pet overlay's bridge, in
/// both 原生 and 网页 modes). Equal pushes are not sent twice.
final liveActivityBridgeProvider = Provider<void>((ref) {
  // Only OH owns an ordinary fallback here. Android keeps its original
  // native live-activity lifecycle and receives no extra disposal message.
  if (ref.read(operatingSystemProvider) == 'ohos') {
    final channel = ref.read(notifyChannelProvider);
    ref.onDispose(() => unawaited(channel.live(const LivePush(enabled: false))));
  }
  var livePushEpoch = 0;
  ref.listen<LivePush>(livePushProvider, (previous, next) async {
    if (previous == next) return;
    final epoch = ++livePushEpoch;
    final channel = ref.read(notifyChannelProvider);
    // L8/L7 (docs/design 2026-12-09 收口 task, 1.1 sub 2): the tracked card was
    // dropped (the person viewed the finished session inline, or a running
    // orphan expired after its 1-hour window). The native FcmRunRefStore must
    // lose its mapping BEFORE `live(null)` reaches LiveActivity.apply(): apply()
    // cannot tell a Dart "dismiss" from a cold-start "first empty frame", so it
    // reads the store and would rebuild the card from it. This is the half of
    // the dismiss the reducer alone does not own. The card's host/session are
    // the native (host, sessionId) key — its `turn` is a turn number (`1`, `2`),
    // never the stored runRef. The await serializes the clear ahead of the live
    // push; a new card (next.taskCard non-null) is a different round and must
    // not be cleared.
    final dropped = previous?.taskCard;
    if (dropped != null && next.taskCard == null) {
      await channel.clearSessionRunRefs(dropped.host, dropped.sessionId);
      // Bail if disposed or a newer push superseded this dismiss while awaiting
      // the platform channel — otherwise a late `live(null)` would wipe it.
      if (!ref.mounted || epoch != livePushEpoch) return;
      // 1.3 (docs/design 2026-12-09 收口 task): the dropped card was terminal
      // (L8 viewed) or an expired running orphan (L7) — either way that round is
      // over and the stored outcome no longer describes the session. Without this
      // the entry sat in taskOutcomesProvider until a new running round overwrote
      // it; clear it here at the moment the card leaves.
      ref.read(taskOutcomesProvider.notifier).record(dropped.sessionId, null);
    } else if (next.taskCard?.state == TaskState.running) {
      // 1.3 (docs/design 2026-12-09 收口 task, P0 review): the tracked session
      // just started a NEW running round — the previous round's done/failed
      // outcome no longer describes it. The reducer's "a live run supersedes any
      // outcome of the same session" already hides it from the card while it is
      // there, but nothing ever removed the map entry, so it lingered. Clear it
      // on the exact edge where a non-running (or absent) previous card becomes a
      // running card on the same session. Done here in the listen callback, NOT
      // in TaskCardOwnerController.build() — modifying a provider that build()
      // watches, during build(), re-enters Riverpod mid-build and throws
      // "Tried to modify a provider while the widget tree was building".
      final wasRunning =
          dropped != null && dropped.sessionId == next.taskCard!.sessionId && dropped.state == TaskState.running;
      if (!wasRunning) ref.read(taskOutcomesProvider.notifier).record(next.taskCard!.sessionId, null);
    }
    unawaited(channel.live(next));
  }, fireImmediately: true);
  // Remote `liveActivity/track` (docs/design §4.2): every time the page
  // opens a remote DSH / Claude Code / Codex session, ask the Host for the
  // round's live snapshot and persist the `runRef` mapping so an offline
  // push can rebuild the card while Flutter is down. A local session (PROOT
  // engine) feeds the card from its own events; it has no remote track.
  // Leaving the session (focus → null) does not stop the track: the round
  // is still running on the host, and the mapping must persist so an
  // offline push finds it.
  ref.listen(petFocusProvider, (previous, next) async {
    if (next == null) return;
    // L8 cold start (bug 2, path 2): the process was killed while a terminal
    // card was live. The native store holds it, but Dart's owner is empty, so
    // the `dropped` path above (previous.taskCard != null) never fires. When
    // the person opens that session the island's `apply()` reads the store and
    // rebuilds the done card, which sticks because the reducer never adopts a
    // card with no run and no owner. Clear the viewed session's store mapping
    // now: `clearSession` drops every record for the (host, sessionId) pair.
    // A running session has a live owner (card non-null) so it is never
    // cleared here; a not-yet-adopted running one is cleared, then immediately
    // re-put by `trackFocus` below — the `await` guarantees that order, so the
    // running card keeps its mapping for an offline push.
    final card = ref.read(taskCardProvider);
    if (card == null) {
      await ref.read(notifyChannelProvider).clearSessionRunRefs(next.host.encode(), next.sessionId);
    }
    if (next.host.isLocal) return;
    unawaited(ref.read(liveActivityTrackProvider.notifier).trackFocus(next));
  }, fireImmediately: true);
  // Returning to the foreground while staying on the same session does not
  // change `petFocusProvider`. If a background FCM push left a finished card in
  // the native store while Dart's taskCard is null, clear it now on resume.
  ref.listen(appForegroundProvider, (_, foreground) async {
    if (!foreground) return;
    final focus = ref.read(petFocusProvider);
    if (focus == null) return;
    final card = ref.read(taskCardProvider);
    if (card == null) {
      await ref.read(notifyChannelProvider).clearSessionRunRefs(focus.host.encode(), focus.sessionId);
    }
    if (focus.host.isLocal) return;
    unawaited(ref.read(liveActivityTrackProvider.notifier).trackFocus(focus));
  });
  // A connection that is ready *after* the page opened (a cold start that
  // renders the cached screen instantly, the tunnel not yet up) re-fires the
  // track: the first call exited early on a null carrier. A reconnect likewise
  // re-queries and re-writes the mapping with the Host's newer revision —
  // idempotent, and the §4.2 still-on-B guard drops a late answer. (design §4.1:
  // 手机发起、打开运行中会话、连接晚于页面就绪都触发首次取快照.)
  ref.listen(activeConnectionProvider, (previous, next) {
    if (next.value?.client == null) return;
    final focus = ref.read(petFocusProvider);
    if (focus == null || focus.host.isLocal) return;
    unawaited(ref.read(liveActivityTrackProvider.notifier).trackFocus(focus));
  });
});

// ── The task card (7-state, parallel to the pet mood) ──────────────────────
// lib/notify/task_card.dart defines the value and the pure reducer; these two
// controllers wire it to the app's signals and to `dsh/notify`.

/// Each connected session's last real turn result, keyed by sessionId.
/// Written by `ChatAlertsController._onAlert` (the one alert choke point)
/// and read by [taskCardOwnerProvider]: without it, a finished round would
/// look like "still running" to the card.
class TaskOutcomesController extends Notifier<Map<String, TurnOutcome>> {
  @override
  Map<String, TurnOutcome> build() => const {};

  /// Record one session's turn result; `null` clears it (a new round starts).
  void record(String sessionId, TurnOutcome? outcome) {
    if (outcome == null) {
      // No-op when the session was never recorded: an unconditional
      // `Map.of(state)..remove` would hand Riverpod a fresh map every time and
      // re-notify [taskCardOwnerProvider] for nothing.
      if (!state.containsKey(sessionId)) return;
      state = Map.of(state)..remove(sessionId);
    } else {
      state = {...state, sessionId: outcome};
    }
  }
}

final taskOutcomesProvider = NotifierProvider<TaskOutcomesController, Map<String, TurnOutcome>>(
  TaskOutcomesController.new,
);

/// The on-device engine has loaded and no local connection is up: it stopped
/// or died mid-round. While it loads (the engine is starting) this is false —
/// nothing is known yet, so no round is reported dead.
final localEngineDeadProvider = Provider<bool>((ref) =>
    ref.watch(localConnectionProvider).maybeWhen(data: (c) => c == null, orElse: () => false));

/// The 7-state card for the tracked (sticky) session. Reduces [TaskCardOwner]
/// over the pet's own signals; the target only moves when the phone opens
/// another running session (spec §1) — a late event never steals the card.
///
/// The sticky owner is kept in [_owner], not [state], because a Riverpod
/// Notifier's build() runs before its state exists — reading it there throws.
class TaskCardOwnerController extends Notifier<TaskCardOwner> {
  static const _orphanWindow = Duration(hours: 1);

  TaskCardOwner _owner = const TaskCardOwner();
  Timer? _orphanTimer;

  void _cancelOrphanTimer() {
    _orphanTimer?.cancel();
    _orphanTimer = null;
  }

  void _scheduleOrphanTimer(TaskCardOwner owner, PetSignals signals, DateTime now) {
    _cancelOrphanTimer();
    final card = owner.card;
    final born = owner.born;
    if (card == null || card.state != TaskState.running || born == null) return;
    final targetHost = HostRef.decode(card.host);
    final hasRun = signals.runs.any((r) => r.host == targetHost && r.root == card.sessionId && !r.subagent);
    final hasPending = signals.pending.any((p) => p.host == targetHost && p.sessionId == card.sessionId);
    final focus = signals.focus;
    final focusRunning = focus != null && focus.running && focus.isOf(targetHost, card.sessionId);
    if (hasRun || hasPending || focusRunning) return;
    final remaining = born.add(_orphanWindow).difference(now);
    final wait = remaining.isNegative ? Duration.zero : remaining;
    _orphanTimer = Timer(wait + const Duration(milliseconds: 1), () {
      _orphanTimer = null;
      if (ref.mounted) ref.invalidateSelf();
    });
  }

  @override
  TaskCardOwner build() {
    ref.onDispose(_cancelOrphanTimer);
    ref.watch(petSignalsProvider);
    ref.watch(taskOutcomesProvider);
    ref.watch(localEngineDeadProvider);
    final signals = ref.read(petSignalsProvider);
    // `endedUnknown` applies only to a local session: the on-device engine is
    // dead, and the tracked (sticky) target is on the local host. A sticky
    // remote card is unaffected by the local engine's death — the remote host
    // still owns that round. The focus's host is the target unless a sticky
    // card already owns it (focus non-running keeps the owner).
    final engineDead = ref.read(localEngineDeadProvider);
    final targetHost = _owner.card != null
        ? HostRef.decode(_owner.card!.host)
        : signals.focus?.host;
    final endedUnknown = engineDead && targetHost?.isLocal == true;
    final now = ref.read(petClockProvider)();
    _owner = reduceTaskCard(
      owner: _owner,
      runs: signals.runs,
      pending: signals.pending,
      focus: signals.focus,
      outcomes: ref.read(taskOutcomesProvider),
      chipOf: (s) => switch (s) {
        TaskState.running => appL10n.taskRunning,
        TaskState.waitingApproval => appL10n.taskWaitingApproval,
        TaskState.waitingInput => appL10n.taskWaitingInput,
        TaskState.done => appL10n.taskDone,
        TaskState.failed => appL10n.taskFailed,
        TaskState.stopped => appL10n.taskStopped,
        TaskState.ended => appL10n.taskEnded,
      },
      publicText: appL10n.taskPublic,
      endedUnknown: endedUnknown,
      // L8/L7 (iOS ledger): the page on screen is live evidence — a tracked
      // card with no run, no request and no result gets discarded when the
      // person is looking at exactly that session, and a running orphan
      // expires after the 1-hour result window (now: the pet clock).
      viewed: signals.viewed,
      now: now,
    );
    _scheduleOrphanTimer(_owner, signals, now);
    return _owner;
  }
}

final taskCardOwnerProvider = NotifierProvider<TaskCardOwnerController, TaskCardOwner>(
  TaskCardOwnerController.new,
);

/// The 7-state task card to ship with [livePushProvider]; null: nothing.
final taskCardProvider = Provider<TaskCard?>((ref) => ref.watch(taskCardOwnerProvider).card);

/// What the phone offers; re-read with `ref.invalidate` when the app comes back.
final liveSystemStatusProvider = FutureProvider<LiveSystemStatus>(
  (ref) => ref.watch(notifyChannelProvider).liveStatus(),
);
