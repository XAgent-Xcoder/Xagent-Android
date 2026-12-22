// Idle automatic conversation sync (spec §6.2).
//
// While a remote Host (relay or SSH) is connected, the person is on screen, no
// turn is running and nothing is waiting on an approval or a question, the
// app refreshes the local store for the most-recently-active sessions it does
// not already hold — so a cold start opens any of the last dozen conversations
// at 0 ms, not just the one the person happened to have open. The pass runs
// serially, each session on its own budget, and yields the instant the person
// opens a session or a turn starts on the host. The watch opens with the
// stored tail as its baseline, so its first frame already carries everything
// since then; its cursor decides, against the stored one, whether a pull
// changes anything. A store no newer than the host is left alone, so the pass
// cannot thrash the disk.
//
// This file holds the pure gate, the pull decision and the pass. The notifier
// that watches the live signals and invokes the pass lives in the app's state
// graph; every decision here is testable without a connection.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_store.dart';
import 'connection_state.dart' show HostConnection, activeConnectionProvider;
import 'drawer_view_state.dart' show drawerScopeProvider;
import 'hosts_state.dart' show HostKind, activeHostProvider, relayBackendProvider;
import 'notify_state.dart' show appForegroundProvider;
import 'sessions_state.dart' show currentSessionProvider;
import '../pets/pet_signals.dart' show petSignalsProvider;
/// The sessions a background sync pass should refresh, in the order to fetch
/// them. Returns empty when any gate fails or nothing is left to do.
List<String> idleSyncTargets({
  required bool connected,
  required bool foreground,
  required bool anyRunOnHost,
  required bool anyPendingOnHost,
  required List<String> recentSessionIds,
  required Set<String> cachedSessionIds,
  required Set<String> viewedSessions,
  DateTime? lastSync,
  required DateTime now,
  required Duration throttle,
  required int limit,
}) {
  if (!connected || !foreground) return const [];
  if (anyRunOnHost || anyPendingOnHost) return const [];
  if (lastSync != null && now.difference(lastSync) < throttle) return const [];
  return [
    for (final id in recentSessionIds)
      if (!cachedSessionIds.contains(id) && !viewedSessions.contains(id)) id,
  ].take(limit).toList();
}

/// Whether a background pass should append a session's resync snapshot, given
/// the newest seq already stored for it (null: no store) and the host's newest
/// seq. A store that is current is left alone — re-pulling would only replace
/// it with the same events. (A host log rebuilt below the store is not a resync
/// snapshot and replaces the store instead.)
bool idleSyncPull({required int? storedNewestSeq, required int hostNewestSeq}) =>
    storedNewestSeq == null || storedNewestSeq < hostNewestSeq;

/// The throttle a pass must wait before the next.
const idleSyncThrottle = Duration(minutes: 5);

/// How many sessions one pass refreshes, newest first.
const idleSyncLimit = 10;

/// One session's outcome from the pass.
enum IdleSyncOutcome {
  /// The snapshot is no newer than the store; nothing was written.
  upToDate,

  /// The store was written (appended, or replaced when the host rebuilt the
  /// session).
  saved,

  /// The first frame never arrived within [IdleSyncPass.sessionBudget]; the
  /// session is skipped for this pass and not retried until the next.
  budgetExhausted,
}

/// A background sync pass over a fixed set of sessions. The pass is serial:
/// it opens one session's watch, waits for the snapshot on a per-session
/// budget, saves it, and moves on. [yields] is consulted before each session;
/// returning true stops the pass and defers the remaining sessions (spec
/// §6.2 "让路规则").
class IdleSyncPass {
  IdleSyncPass(
    this._store,
    this._client,
    this._scope, {
    this.now = DateTime.now,
    this.sessionBudget = IdleSyncPass.budgetDefault,
  });

  /// The default per-session budget. A snapshot that cannot be fetched within
  /// it does not retry in this pass; the next pass (five minutes later) tries
  /// again. The budget is the difference between "the host is slow" and "the
  /// host is gone", and neither may hold the pass.
  static const budgetDefault = Duration(seconds: 8);

  final ChatStore _store;
  final DshClient _client;
  final String _scope;
  final DateTime Function() now;

  /// The per-session first-frame budget (injectable for tests).
  final Duration sessionBudget;
  DateTime? _lastSync;
  bool _running = false;

  /// The start of the previous pass, null when it has never run. The gate
  /// compares it against [idleSyncThrottle].
  DateTime? get lastSync => _lastSync;

  /// Run one pass over [targets] (already filtered by [idleSyncTargets]).
  /// [yields] is consulted before each session; returning true stops the
  /// pass and defers the remaining sessions to the next one.
  Future<List<IdleSyncOutcome>> run(
    List<String> targets, {
    bool Function(String sessionId)? yields,
  }) async {
    if (_running || targets.isEmpty) return const [];
    _running = true;
    _lastSync = now();
    final outcomes = <IdleSyncOutcome>[];
    try {
      for (final sessionId in targets) {
        if (yields?.call(sessionId) == true) break;
        outcomes.add(await _pullOne(sessionId));
      }
      return outcomes;
    } finally {
      _running = false;
    }
  }

  Future<IdleSyncOutcome> _pullOne(String sessionId) async {
    final stored = _store.load(_scope, sessionId);
    DshEvent? frame;
    try {
      // The stored tail is the baseline, so the first frame is a resync that
      // already holds everything since it; a passive reader never activates.
      // Tighten the initial window on remote hosts: a minimal tail window when
      // resuming from a stored cursor, and a bounded first-screen window on an
      // uncached session.
      final hasStored = stored != null;
      final stream = _client.watch(
        sessionId,
        options: WatchOptions(
          baselineSeq: stored?.lastSeq,
          snapshotFirst: false,
          turnWindow: hasStored ? const TurnWindow(1, 1) : const TurnWindow(15, 2),
          maxMessages: hasStored ? 20 : 200,
        ),
      );
      frame = await stream.firstWhere((e) => e is SessionSnapshotEvent).timeout(sessionBudget);
    } on Object {
      return IdleSyncOutcome.budgetExhausted;
    }
    final snapshot = frame as SessionSnapshotEvent;
    if (!snapshot.isResync) {
      // The host's log no longer reaches the stored tail: what was stored is void.
      await _store.replace(_scope, sessionId, snapshot.events);
      return IdleSyncOutcome.saved;
    }
    if (!idleSyncPull(storedNewestSeq: stored?.lastSeq, hostNewestSeq: snapshot.cursor)) {
      return IdleSyncOutcome.upToDate;
    }
    await _store.append(_scope, sessionId, snapshot.events);
    return IdleSyncOutcome.saved;
  }
}

// ── The controller ──────────────────────────────────────────────────────────
// Watches the live signals and fires a pass when the gate opens. The pass is
// [IdleSyncPass]; the controller only reads signals and invokes it. A pass
// runs at most once in flight; signal changes that land mid-pass are picked
// up on the next gate evaluation (the pass itself is not interrupted — only
// its `yields` callback is, which is how the person opening a session stops
// the remaining sessions from being pulled).

class IdleSyncController extends Notifier<bool> {
  IdleSyncPass? _pass;
  bool _passRunning = false;

  /// True while a pass is in flight (the UI could show a tiny "syncing" chip).
  /// Watching the signals here is what re-evaluates the gate the instant one
  /// of them changes — a turn starting, the screen dimming, the drawer list
  /// refreshing — and build() re-runs on each.
  @override
  bool build() {
    ref.watch(activeHostProvider);
    ref.watch(activeConnectionProvider);
    ref.watch(appForegroundProvider);
    ref.watch(petSignalsProvider);
    ref.watch(drawerScopeProvider);
    ref.watch(currentSessionProvider);
    state = _passRunning;
    _evaluate();
    return state;
  }

  /// Reads the live signals, runs the gate, and fires the pass if the gate
  /// opens. A pass runs at most once in flight; signal changes that land
  /// mid-pass are picked up on the next gate evaluation (the pass itself is
  /// not interrupted — only its `yields` callback is, which is how the person
  /// opening a session stops the remaining sessions from being pulled).
  void _evaluate() {
    if (_passRunning) return;
    final host = ref.read(activeHostProvider);
    // Relay and SSH hosts keep their conversation bodies on another machine;
    // the on-device engine's log is already local.
    if (host.kind != HostKind.relay && host.kind != HostKind.ssh) return;
    final store = ref.read(chatStoreProvider);
    if (store == null) return;
    final conn = ref.read(activeConnectionProvider);
    if (conn is AsyncData<HostConnection?> && conn.value != null) {
      final client = conn.value!.client;
      final foreground = ref.read(appForegroundProvider);
      final signals = ref.read(petSignalsProvider);
      final drawer = ref.read(drawerScopeProvider);
      final current = ref.read(currentSessionProvider);
      final recents = drawer?.sessions.map((s) => s.sessionId).toList() ?? const <String>[];
      final targets = idleSyncTargets(
        connected: client.mux.state == DshConnectionState.connected,
        foreground: foreground,
        anyRunOnHost: signals.runs.isNotEmpty,
        anyPendingOnHost: signals.pending.isNotEmpty,
        recentSessionIds: recents,
        cachedSessionIds: const {},
        viewedSessions: current == null ? const {} : {current},
        lastSync: _pass?.lastSync,
        now: DateTime.now(),
        throttle: idleSyncThrottle,
        limit: idleSyncLimit,
      );
      if (targets.isEmpty) return;
      final scope = ChatStore.scopeFor(
        hostKind: host.kind.name,
        hostId: host.id,
        relayServerLabel: host.kind == HostKind.relay ? ref.read(relayBackendProvider).serverLabel : null,
      );
      _passRunning = true;
      state = true;
      final pass = _pass = IdleSyncPass(store, client, scope);
      unawaited(
        pass
            .run(
              targets,
              yields: (id) => ref.read(currentSessionProvider) == id || ref.read(petSignalsProvider).runs.isNotEmpty,
            )
            .whenComplete(() {
              _passRunning = false;
              if (ref.mounted) state = false;
            }),
      );
    }
  }
}

final idleSyncControllerProvider = NotifierProvider<IdleSyncController, bool>(IdleSyncController.new);
