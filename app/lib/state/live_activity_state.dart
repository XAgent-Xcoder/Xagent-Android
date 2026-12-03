// Keeps the live activity (lib/notify/live_activity.dart) fed: the global pet
// state in words, pushed to `dsh/notify` whenever it changes.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../notify/chat_alerts.dart' show TurnOutcome;
import '../notify/live_activity.dart';
import '../notify/task_card.dart';
import '../pets/pet_signals.dart';
import '../pets/pet_state.dart';
import 'android_features.dart';
import 'connection_state.dart';
import 'hosts_state.dart' show HostRef;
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
  return LivePush(
    enabled: enabled,
    packId: ref.watch(petStateProvider.select((s) => s.packId == noPetId ? null : s.packId)),
    activity: enabled ? ref.watch(liveActivityProvider) : null,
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
  ref.listen<LivePush>(livePushProvider, (previous, next) {
    if (previous == next) return;
    unawaited(ref.read(notifyChannelProvider).live(next));
  }, fireImmediately: true);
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
  TaskCardOwner _owner = const TaskCardOwner();

  @override
  TaskCardOwner build() {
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
    );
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
