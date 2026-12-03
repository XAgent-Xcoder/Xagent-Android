// The idle-sync pass (spec §6.2) against a fake DshClient whose watch() plays
// back scripted snapshots and a real ChatSnapshotCache in a temp dir. The
// pure gate and pull decision are tested in idle_sync_gate_test.dart and
// idle_sync_decision_test.dart; here the pass must open a watch, read the
// first snapshot frame, decide against the cache, and write — or yield.

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/state/chat_snapshot_cache.dart';
import 'package:dsh_app/state/idle_sync.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeClient extends DshClient {
  _FakeClient(this._snapshots) : super(DshConnection(Uri.parse('http://127.0.0.1:9')));

  /// sessionId → the snapshot frame watch() will replay (first and only frame).
  /// A null value means watch() never emits a snapshot (the budget path).
  final Map<String, SessionSnapshotEvent?> _snapshots;
  final watched = <String>[];

  @override
  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) {
    watched.add(sessionId);
    final snap = _snapshots[sessionId];
    return Stream<DshEvent>.fromIterable(snap == null ? <DshEvent>[] : [snap]);
  }
}

SessionLogEvent _event(int seq, String content) => SessionLogEvent.fromJson({
  'seq': seq,
  'time': seq * 1000,
  'type': 'assistant/message',
  'data': {'message': {'content': content}, 'usage': {}},
});

SessionSnapshotEvent _snapshot(String sessionId, int cursor, List<SessionLogEvent> events, [String? title]) =>
    SessionSnapshotEvent(
      sessionId: sessionId,
      header: SessionHeader(
        id: sessionId,
        version: 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(cursor * 1000),
        isSeeded: false,
      ),
      cursor: cursor,
      events: events,
      hasMore: false,
      projections: title == null ? const SessionProjections(-1, {}) : SessionProjections(-1, {'title': title}),
      assistantRevision: null,
    );

void main() {
  late Directory dir;
  late ChatSnapshotCache cache;
  const scope = 'srv/relay-h1';
  final t0 = DateTime(2026, 12, 3, 8);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('idle_pass_test');
    cache = ChatSnapshotCache.at(dir);
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  IdleSyncPass buildPass(Map<String, SessionSnapshotEvent?> snapshots) =>
      IdleSyncPass(cache, _FakeClient(snapshots), scope, now: () => t0, sessionBudget: const Duration(seconds: 1));

  test('a fresh session is pulled and saved', () async {
    final pass = buildPass({'s0': _snapshot('s0', 2, [_event(1, 'hi'), _event(2, 'hello back')], '标题')});
    final outcomes = await pass.run(['s0']);
    expect(outcomes, [IdleSyncOutcome.saved]);
    final doc = await cache.load(scope, 's0');
    expect(doc, isNotNull);
    expect(doc!.newestSeq, 2);
    expect(doc.isEmpty, isFalse);
    expect(doc.events, hasLength(2));
  });

  test('a session already at the host newest seq is skipped, not re-saved', () async {
    // Pre-seed the cache at the same cursor the host will report.
    await cache.save(scope, 's0', [_event(1, 'a'), _event(2, 'b')]);
    final fake = _FakeClient({'s0': _snapshot('s0', 2, [_event(1, 'a'), _event(2, 'b')])});
    final pass = IdleSyncPass(cache, fake, scope, now: () => t0, sessionBudget: const Duration(seconds: 1));
    final outcomes = await pass.run(['s0']);
    expect(outcomes, [IdleSyncOutcome.upToDate]);
    // watch() is still opened (the pass must look), but the cache is unchanged.
    expect(fake.watched, ['s0']);
    final doc = await cache.load(scope, 's0');
    expect(doc!.newestSeq, 2);
  });

  test('the person opens a session mid-pass: the rest is deferred', () async {
    final snapshots = {
      's0': _snapshot('s0', 1, [_event(1, 'a')]),
      's1': _snapshot('s1', 1, [_event(1, 'b')]),
      's2': _snapshot('s2', 1, [_event(1, 'c')]),
    };
    final fake = _FakeClient(snapshots);
    final pass = IdleSyncPass(cache, fake, scope, now: () => t0, sessionBudget: const Duration(seconds: 1));
    final outcomes = await pass.run(['s0', 's1', 's2'], yields: (id) => id == 's1');
    expect(outcomes, [IdleSyncOutcome.saved], reason: 's0 saved, then yielded before s1');
    expect(fake.watched, ['s0'], reason: 'the pass stops opening watches at the yield');
    expect(await cache.load(scope, 's1'), isNull);
    expect(await cache.load(scope, 's2'), isNull);
  });

  test('a session whose watch never emits a snapshot is budgetExhausted', () async {
    final fake = _FakeClient({'s0': null});
    final pass = IdleSyncPass(cache, fake, scope, now: () => t0, sessionBudget: const Duration(seconds: 1));
    final outcomes = await pass.run(['s0']);
    expect(outcomes, [IdleSyncOutcome.budgetExhausted]);
    expect(await cache.load(scope, 's0'), isNull);
  });

  test('a second run while the first is in flight is rejected', () async {
    final pass = buildPass({'s0': _snapshot('s0', 1, [_event(1, 'a')])});
    final first = pass.run(['s0']);
    final second = pass.run(['s0']);
    expect(await second, isEmpty, reason: 're-entrancy guard');
    expect(await first, [IdleSyncOutcome.saved]);
  });

  test('the pass records its start as the throttle reference', () async {
    final pass = buildPass({'s0': _snapshot('s0', 1, [_event(1, 'a')])});
    expect(pass.lastSync, isNull);
    await pass.run(['s0']);
    expect(pass.lastSync, t0);
  });
}
