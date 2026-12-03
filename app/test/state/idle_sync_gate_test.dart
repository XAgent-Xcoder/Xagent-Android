// The idle-sync trigger gate (spec §6.2): which sessions a background pass
// refreshes. All gates must pass, or the pass returns nothing; when they pass,
// the most-recent-active sessions that still lack a cache doc are returned, up
// to the cap, excluding the conversation the person is looking at (its live
// follow owns it) and respecting the throttle.

import 'package:dsh_app/state/idle_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 12, 3, 8, 0);
  final recent = List.generate(12, (i) => 's$i'); // s0 newest

  List<String> gate({
    bool connected = true,
    bool foreground = true,
    bool anyRun = false,
    bool anyPending = false,
    List<String>? recents,
    Set<String> cached = const {},
    Set<String> viewed = const {},
    DateTime? lastSync,
    DateTime? now,
    int limit = 10,
  }) =>
      idleSyncTargets(
        connected: connected,
        foreground: foreground,
        anyRunOnHost: anyRun,
        anyPendingOnHost: anyPending,
        recentSessionIds: recents ?? recent,
        cachedSessionIds: cached,
        viewedSessions: viewed,
        lastSync: lastSync,
        now: now ?? t0,
        throttle: const Duration(minutes: 5),
        limit: limit,
      );

  test('idle and fresh: the newest uncached sessions, capped', () {
    expect(gate(), ['s0', 's1', 's2', 's3', 's4', 's5', 's6', 's7', 's8', 's9']);
  });

  test('already-cached sessions are skipped', () {
    expect(gate(cached: {'s0', 's1'}), ['s2', 's3', 's4', 's5', 's6', 's7', 's8', 's9', 's10', 's11']);
  });

  test('the conversation on screen is excluded (its live follow owns it)', () {
    expect(gate(viewed: {'s3'}), ['s0', 's1', 's2', 's4', 's5', 's6', 's7', 's8', 's9', 's10']);
  });

  test('a running turn on the host stops the pass', () {
    expect(gate(anyRun: true), isEmpty);
  });

  test('a pending approval or question on the host stops the pass', () {
    expect(gate(anyPending: true), isEmpty);
  });

  test('disconnected stops the pass', () {
    expect(gate(connected: false), isEmpty);
  });

  test('background (screen off) stops the pass', () {
    expect(gate(foreground: false), isEmpty);
  });

  test('inside the throttle window nothing is synced', () {
    expect(gate(lastSync: t0.subtract(const Duration(minutes: 4, seconds: 59))), isEmpty);
  });

  test('the throttle expires after five minutes', () {
    expect(gate(lastSync: t0.subtract(const Duration(minutes: 5, seconds: 1))), isNotEmpty);
  });

  test('no prior sync (never run) is not throttled', () {
    expect(gate(lastSync: null), isNotEmpty);
  });

  test('the cap narrows when there are more sessions', () {
    expect(gate(limit: 3), ['s0', 's1', 's2']);
  });

  test('cached plus viewed overlap: viewed wins, cached fills the rest', () {
    // s0 viewed, s1 cached → s2..s11 (ten, capped).
    expect(gate(viewed: {'s0'}, cached: {'s1'}), ['s2', 's3', 's4', 's5', 's6', 's7', 's8', 's9', 's10', 's11']);
  });

  test('every session is cached or viewed: nothing to do', () {
    final all = recent.toSet();
    expect(gate(cached: all.difference({'s0'}), viewed: {'s0'}), isEmpty);
  });
}
