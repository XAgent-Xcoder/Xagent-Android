// The local-first store under the real ChatController: the stored tail seeds
// the transcript before the watch opens, the watch's baseline makes the
// snapshot merge into it, what the person sees is written back, older pages
// come from the store before the Host, and a session deleted on the Host
// takes its mirror with it.
import 'dart:async';
import 'dart:io';

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/chat_store.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _wire(int seq) => {'seq': seq, 'time': seq * 1000, 'type': 'user/message', 'data': {'content': 'hi'}};

SessionLogEvent _event(int seq) => SessionLogEvent.fromJson(_wire(seq));

List<SessionLogEvent> _events(int from, int to) => [for (var seq = from; seq <= to; seq++) _event(seq)];

Map<String, Object?> _snapshot(int cursor, List<SessionLogEvent> events, {bool hasMore = false}) => {
  'cursor': cursor,
  'hasMore': hasMore,
  'records': [
    for (final e in events)
      {'type': 'event', 'event': {'seq': e.seq, 'time': e.time.millisecondsSinceEpoch, 'type': e.type, 'data': e.data}},
  ],
};

class _Mux extends DshMux {
  _Mux(super.carrier);

  @override
  Stream<DshConnectionState> get states => const Stream.empty();
}

class _Client extends DshClient {
  _Client() : super(DshConnection(Uri.parse('http://127.0.0.1:9')));

  late final _mux = _Mux(carrier);
  final frames = StreamController<DshEvent>.broadcast();
  final historyCalls = <int?>[];
  HistoryPage? historyPage;

  @override
  _Mux get mux => _mux;

  int? baselineSeq;
  WatchOptions? lastOptions;
  var watches = 0;

  @override
  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) {
    watches++;
    baselineSeq = options.baselineSeq;
    lastOptions = options;
    return frames.stream;
  }

  @override
  Future<HistoryPage> history(
    String sessionId, {
    required int throughSeq,
    int? beforeSeq,
    int? maxMessages,
    TurnWindow? turnWindow,
  }) async {
    historyCalls.add(beforeSeq);
    return historyPage ?? const HistoryPage([], false);
  }
}

class _FixedHost extends ActiveHostController {
  _FixedHost(this.host);
  HostRef host;

  @override
  HostRef build() => host;
}

class _FixedSession extends CurrentSessionController {
  _FixedSession(this.initial);
  final String? initial;

  @override
  String? build() => initial;
}

Future<void> _until(FutureOr<bool> Function() ready, String reason) async {
  final deadline = DateTime.now().add(const Duration(seconds: 4));
  while (!await ready()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting for $reason');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late Directory dir;
  late ChatStore store;
  const scope = 'ssh/ssh-h1';

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('store_seed_test');
    store = ChatStore.at(dir);
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<(ProviderContainer, _Client)> open(_Client client) async {
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(const HostRef.ssh('h1'))),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: client, label: 'SSH', isLocal: true)),
        ),
        chatStoreProvider.overrideWithValue(store),
        currentSessionProvider.overrideWith(() => _FixedSession('s')),
      ],
    );
    addTearDown(container.dispose);
    container.listen(chatProvider('s'), (_, _) {});
    await _until(() => client.watches > 0, 'the watch opened');
    return (container, client);
  }

  List<int> seqs(ProviderContainer c) => [for (final e in c.read(chatProvider('s').notifier).events) e.seq];

  test('the stored tail seeds the transcript before the watch opens, as its baseline', () async {
    await store.append(scope, 's', _events(1, 3));
    final (container, client) = await open(_Client());
    expect(seqs(container), [1, 2, 3]);
    expect(container.read(chatProvider('s')).hasMoreHistory, isTrue, reason: 'the store starts after seq 0');
    expect(client.baselineSeq, 3);
    expect(client.lastOptions?.maxMessages, 20);
    expect(client.lastOptions?.turnWindow?.minMessages, 1);
    expect(client.lastOptions?.turnWindow?.minTurns, 1);
  });

  test('an uncached remote session opens with a bounded 200-message first window', () async {
    final (_, client) = await open(_Client());
    expect(client.baselineSeq, isNull);
    expect(client.lastOptions?.maxMessages, 200);
    expect(client.lastOptions?.turnWindow?.minMessages, 15);
    expect(client.lastOptions?.turnWindow?.minTurns, 2);
  });

  test('a local host keeps the full 500-message loopback window even when seeded', () async {
    await store.append('local/local-local', 's', _events(1, 3));
    final client = _Client();
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(HostRef.local)),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: client, label: '本机', isLocal: true)),
        ),
        chatStoreProvider.overrideWithValue(store),
        currentSessionProvider.overrideWith(() => _FixedSession('s')),
      ],
    );
    addTearDown(container.dispose);
    container.listen(chatProvider('s'), (_, _) {});
    await _until(() => client.watches > 0, 'the watch opened');
    expect(client.baselineSeq, 3);
    expect(client.lastOptions?.maxMessages, 500);
    expect(client.lastOptions?.turnWindow?.minMessages, 50);
    expect(client.lastOptions?.turnWindow?.minTurns, 2);
  });

  test('a resync snapshot merges into the seeded tail and is written back', () async {
    await store.append(scope, 's', _events(1, 3));
    final (container, client) = await open(_Client());
    client.frames.add(SessionSnapshotEvent.fromJson('s', _snapshot(5, _events(3, 5)), isResync: true));
    await _until(() => seqs(container).contains(5), 'the snapshot merged');
    expect(seqs(container), [1, 2, 3, 4, 5]);
    await _until(() => store.load(scope, 's')?.lastSeq == 5, 'the snapshot was appended');
    expect((store.load(scope, 's'))!.events.map((e) => e.seq), [1, 2, 3, 4, 5]);
  });

  test('a snapshot below the baseline rebuilds the transcript and the store', () async {
    await store.append(scope, 's', _events(1, 5));
    final (container, client) = await open(_Client());
    // The Host rebuilt the session: its cursor trails the stored tail.
    client.frames.add(SessionSnapshotEvent.fromJson('s', _snapshot(2, _events(1, 2))));
    await _until(() => store.load(scope, 's')?.lastSeq == 2, 'the store was replaced');
    expect(seqs(container), [1, 2]);
    expect(store.load(scope, 's'), isNotNull);
  });

  test('a live event is appended to the store', () async {
    final (container, client) = await open(_Client());
    client.frames.add(SessionSnapshotEvent.fromJson('s', _snapshot(1, _events(1, 1))));
    await _until(() => store.load(scope, 's')?.lastSeq == 1, 'the snapshot was written');
    client.frames.add(_event(2));
    await _until(() => store.load(scope, 's')?.lastSeq == 2, 'the live event was appended');
    expect(seqs(container), [1, 2]);
  });

  test('loadOlder reads a page the store already holds without asking the Host', () async {
    await store.append(scope, 's', _events(50, 150));
    final (container, client) = await open(_Client());
    // Older history reached the store since (a background sync); the
    // transcript still starts at the seeded tail.
    await store.append(scope, 's', _events(1, 49));
    await container.read(chatProvider('s').notifier).loadOlder();
    expect(seqs(container), List.generate(150, (i) => i + 1));
    expect(client.historyCalls, isEmpty);
    expect(container.read(chatProvider('s')).hasMoreHistory, isFalse, reason: 'the store starts at this page');
  });

  test('loadOlder falls back to the Host beyond the store and writes the page back', () async {
    await store.append(scope, 's', _events(50, 150));
    final (container, client) = await open(_Client());
    client.historyPage = HistoryPage(_events(1, 49), false);
    await container.read(chatProvider('s').notifier).loadOlder();
    expect(client.historyCalls, [50]);
    expect(seqs(container), List.generate(150, (i) => i + 1));
    await _until(() => store.load(scope, 's')?.firstSeq == 1, 'the Host page was written');
  });

  test('a host switch seeds the other host\'s store, not the previous transcript', () async {
    await store.append(scope, 's', _events(1, 3));
    await store.append('ssh/ssh-h2', 's', _events(10, 11));
    final client = _Client();
    final host = _FixedHost(const HostRef.ssh('h1'));
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => host),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: client, label: 'SSH', isLocal: true)),
        ),
        chatStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    container.listen(chatProvider('s'), (_, _) {});
    await _until(() => client.watches > 0, 'the watch opened');
    expect(seqs(container), [1, 2, 3]);

    host.host = const HostRef.ssh('h2');
    container.invalidate(activeHostProvider);
    await _until(() => seqs(container).contains(11), 'the other host\'s store seeded the transcript');
    expect(seqs(container), [10, 11]);
    expect(client.baselineSeq, 11);
  });

  test('a session the Host no longer knows loses its store', () async {
    await store.append(scope, 's', _events(1, 3));
    final (container, client) = await open(_Client());
    client.frames.addError(DshRemoteException('session/not-found', 'gone'));
    await _until(() => store.load(scope, 's') == null, 'the store was dropped');
    expect(File('${dir.path}/$scope/s/events.jsonl').existsSync(), isFalse);
    expect(container.read(currentSessionProvider), isNull, reason: 'back to a new chat');
  });
}
