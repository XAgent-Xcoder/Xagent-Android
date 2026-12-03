// Idle automatic conversation sync (spec §6.2).
//
// While the Host is connected, the person is on screen, no turn is running
// and nothing is waiting on an approval or a question, the app refreshes the
// local snapshot cache for the most-recently-active sessions it does not
// already hold — so a cold start opens any of the last dozen conversations
// at 0 ms, not just the one the person happened to have open. The pass runs
// serially, each session on its own budget, and yields the instant the person
// opens a session or a turn starts on the host. The first frame of `watch` is
// the host's current snapshot; its newest seq decides, against the cached one,
// whether a pull changes anything. A cache no newer than the host is left
// alone, so the pass cannot thrash the disk.
//
// This file holds the pure gate, the pull decision and the pass. The notifier
// that watches the live signals and invokes the pass lives in the app's state
// graph; every decision here is testable without a connection.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_snapshot_cache.dart';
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

/// Whether a background pass should pull a session's snapshot, given the
/// newest seq already cached for it (null: no cache) and the host's newest
/// seq. A cache that is current or ahead of the host is left alone — re-
/// pulling would only replace a strictly newer cache with a shorter one.
bool idleSyncPull({required int? cachedNewestSeq, required int hostNewestSeq}) =>
    cachedNewestSeq == null || cachedNewestSeq < hostNewestSeq;

/// The throttle a pass must wait before the next.
const idleSyncThrottle = Duration(minutes: 5);

/// How many sessions one pass refreshes, newest first.
const idleSyncLimit = 10;

/// One session's outcome from the pass.
enum IdleSyncOutcome {
  /// The snapshot is no newer than the cache; nothing was written.
  upToDate,

  /// The cache was written (or extended).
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
    this._cache,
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

  final ChatSnapshotCache _cache;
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
    final cached = await _cache.load(_scope, sessionId);
    DshEvent? frame;
    try {
      final stream = _client.watch(sessionId);
      frame = await stream.firstWhere((e) => e is SessionSnapshotEvent).timeout(sessionBudget);
    } on Object {
      return IdleSyncOutcome.budgetExhausted;
    }
    final snapshot = frame as SessionSnapshotEvent;
    if (!idleSyncPull(cachedNewestSeq: cached?.newestSeq, hostNewestSeq: snapshot.cursor)) {
      return IdleSyncOutcome.upToDate;
    }
    await _cache.save(
      _scope,
      sessionId,
      snapshot.events,
      title: snapshot.projections.title,
      hasMore: snapshot.hasMore,
    );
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
    // Relay is the only host kind that has a cross-device conversation body.
    // Local / SSH / Orca sessions live on the device itself or are handled by
    // their own cache (the chat_state warm cache already covers them).
    if (host.kind != HostKind.relay) return;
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
      final relay = ref.read(relayBackendProvider);
      final scope = ChatSnapshotCache.scopeKey(
        accountScope: ChatSnapshotCache.accountScope(host.kind.name, relayServerLabel: relay.serverLabel),
        hostKind: host.kind.name,
        hostId: host.id,
      );
      _passRunning = true;
      state = true;
      unawaited(
        ref.read(chatSnapshotCacheProvider.future).then(
          (cache) {
            final pass = IdleSyncPass(cache, client, scope);
            _pass = pass;
            return pass.run(
              targets,
              yields: (id) =>
                  ref.read(currentSessionProvider) == id || ref.read(petSignalsProvider).runs.isNotEmpty,
            );
          },
        ).whenComplete(() {
          _passRunning = false;
          if (ref.mounted) state = false;
        }),
      );
    }
  }
}

final idleSyncControllerProvider = NotifierProvider<IdleSyncController, bool>(IdleSyncController.new);
