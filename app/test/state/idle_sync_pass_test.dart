// The idle-sync pass (spec §6.2) against a fake DshClient whose watch() plays
// back scripted snapshots like the real watcher (a baseline makes the first
// frame a resync, unless the host's log was rebuilt below it) and a real
// ChatStore in a temp dir. The pure gate and pull decision are tested in
// idle_sync_gate_test.dart and idle_sync_decision_test.dart; here the pass must
// open a watch on the stored tail, read the first snapshot frame, decide against
// the store, and write — or yield.

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/state/chat_store.dart';
import 'package:dsh_app/state/idle_sync.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeClient extends DshClient {
  _FakeClient(this._snapshots) : super(DshConnection(Uri.parse('http://127.0.0.1:9')));

  /// sessionId → the snapshot frame watch() will replay (first and only frame).
  /// A null value means watch() never emits a snapshot (the budget path).
  final Map<String, SessionSnapshotEvent?> _snapshots;
  final watched = <String>[];

  /// The baseline each watch was opened with, by session id.
  final baselines = <String, int?>{};
  final watchOptions = <String, WatchOptions>{};

  @override
  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) {
    watched.add(sessionId);
    baselines[sessionId] = options.baselineSeq;
    watchOptions[sessionId] = options;
    final snap = _snapshots[sessionId];
    if (snap == null) return const Stream<DshEvent>.empty();
    // As `_SessionWatch` reads its first frame: a baseline turns it into a
    // resync unless the host's log no longer reaches it.
    final baseline = options.baselineSeq;
    final resync = baseline != null && snap.cursor >= baseline;
    return Stream<DshEvent>.value(
      SessionSnapshotEvent(
        sessionId: snap.sessionId,
        header: snap.header,
        cursor: snap.cursor,
        events: snap.events,
        hasMore: snap.hasMore,
        projections: snap.projections,
        assistantRevision: snap.assistantRevision,
        isResync: resync,
      ),
    );
  }
}

SessionLogEvent _event(int seq, String content) => SessionLogEvent.fromJson({
  'seq': seq,
  'time': seq * 1000,
  'type': 'assistant/message',
  'data': {'message': {'content': content}, 'usage': {}},
});

SessionSnapshotEvent _snapshot(String sessionId, int cursor, List<SessionLogEvent> events) => SessionSnapshotEvent(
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
  projections: const SessionProjections(-1, {}),
  assistantRevision: null,
);

void main() {
  late Directory dir;
  late ChatStore store;
  const scope = 'srv/relay-h1';
  final t0 = DateTime(2026, 12, 3, 8);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('idle_pass_test');
    store = ChatStore.at(dir);
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  IdleSyncPass buildPass(Map<String, SessionSnapshotEvent?> snapshots) =>
      IdleSyncPass(store, _FakeClient(snapshots), scope, now: () => t0, sessionBudget: const Duration(seconds: 1));

  test('a fresh session is pulled and saved without a baseline', () async {
    final fake = _FakeClient({'s0': _snapshot('s0', 2, [_event(1, 'hi'), _event(2, 'hello back')])});
    final outcomes = await IdleSyncPass(store, fake, scope).run(['s0']);
    expect(outcomes, [IdleSyncOutcome.saved]);
    expect(fake.baselines, {'s0': isNull});
    expect(fake.watchOptions['s0']?.maxMessages, 200);
    expect(fake.watchOptions['s0']?.turnWindow?.minMessages, 15);
    expect(fake.watchOptions['s0']?.turnWindow?.minTurns, 2);
    final stored = store.load(scope, 's0');
    expect(stored, isNotNull);
    expect(stored!.lastSeq, 2);
    expect([for (final e in stored.events) e.seq], [1, 2]);
  });

  test('newer host events are appended on the stored tail', () async {
    await store.replace(scope, 's0', [_event(1, 'a'), _event(2, 'b')]);
    final fake = _FakeClient({'s0': _snapshot('s0', 4, [_event(3, 'c'), _event(4, 'd')])});
    final outcomes = await IdleSyncPass(store, fake, scope).run(['s0']);
    expect(outcomes, [IdleSyncOutcome.saved]);
    expect(fake.baselines, {'s0': 2});
    expect(fake.watchOptions['s0']?.maxMessages, 20);
    expect(fake.watchOptions['s0']?.turnWindow?.minMessages, 1);
    expect(fake.watchOptions['s0']?.turnWindow?.minTurns, 1);
    final stored = store.load(scope, 's0');
    expect(stored!.firstSeq, 1);
    expect([for (final e in stored.events) e.seq], [1, 2, 3, 4]);
  });

  test('a host log rebuilt below the stored tail replaces the store', () async {
    await store.replace(scope, 's0', [for (var seq = 1; seq <= 5; seq++) _event(seq, 'old')]);
    final fake = _FakeClient({'s0': _snapshot('s0', 3, [_event(1, 'new'), _event(2, 'new'), _event(3, 'new')])});
    final outcomes = await IdleSyncPass(store, fake, scope).run(['s0']);
    expect(outcomes, [IdleSyncOutcome.saved]);
    final stored = store.load(scope, 's0')!;
    expect(stored.firstSeq, 1);
    expect(stored.lastSeq, 3);
    expect([for (final e in stored.events) e.seq], [1, 2, 3]);
    expect((stored.events.last.data['message'] as Map)['content'], 'new');
  });

  test('a session already at the host newest seq is skipped, not re-saved', () async {
    await store.replace(scope, 's0', [_event(1, 'a'), _event(2, 'b')]);
    final fake = _FakeClient({'s0': _snapshot('s0', 2, [_event(1, 'a'), _event(2, 'b')])});
    final pass = IdleSyncPass(store, fake, scope, now: () => t0, sessionBudget: const Duration(seconds: 1));
    final outcomes = await pass.run(['s0']);
    expect(outcomes, [IdleSyncOutcome.upToDate]);
    // watch() is still opened (the pass must look), but the store is unchanged.
    expect(fake.watched, ['s0']);
    expect(store.load(scope, 's0')!.lastSeq, 2);
  });

  test('the person opens a session mid-pass: the rest is deferred', () async {
    final snapshots = {
      's0': _snapshot('s0', 1, [_event(1, 'a')]),
      's1': _snapshot('s1', 1, [_event(1, 'b')]),
      's2': _snapshot('s2', 1, [_event(1, 'c')]),
    };
    final fake = _FakeClient(snapshots);
    final pass = IdleSyncPass(store, fake, scope, now: () => t0, sessionBudget: const Duration(seconds: 1));
    final outcomes = await pass.run(['s0', 's1', 's2'], yields: (id) => id == 's1');
    expect(outcomes, [IdleSyncOutcome.saved], reason: 's0 saved, then yielded before s1');
    expect(fake.watched, ['s0'], reason: 'the pass stops opening watches at the yield');
    expect(store.load(scope, 's1'), isNull);
    expect(store.load(scope, 's2'), isNull);
  });

  test('a session whose watch never emits a snapshot is budgetExhausted', () async {
    final fake = _FakeClient({'s0': null});
    final pass = IdleSyncPass(store, fake, scope, now: () => t0, sessionBudget: const Duration(seconds: 1));
    final outcomes = await pass.run(['s0']);
    expect(outcomes, [IdleSyncOutcome.budgetExhausted]);
    expect(store.load(scope, 's0'), isNull);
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
