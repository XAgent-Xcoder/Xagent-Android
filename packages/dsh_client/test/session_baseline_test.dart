import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

import 'support/fake_dsh.dart';
import 'support/history_fill_harness.dart';

const fastMux = MuxOptions(readyTimeout: Duration(seconds: 2), retryCaps: [Duration(milliseconds: 20)]);

List<int> _seqs(int from, int to) => [for (var seq = from; seq <= to; seq++) seq];

/// The fake Host's durable log: `session/follow` opens with the window
/// [from..cursor]; `session/page` answers each `beforeSeq` from [pages].
class _FakeLog {
  _FakeLog(this.host, {required this.from, required this.cursor, this.pages = const {}});

  final FakeDsh host;
  final int from;
  final int cursor;
  final Map<int, List<Map<String, Object?>>> pages;
  final followRequests = <Map<String, Object?>>[];
  final pageRequests = <Map<String, Object?>>[];
  late FakeMuxSocket _socket;
  late String _streamId;

  void serve() {
    host.onOpen = (socket, streamId, endpoint, payload) {
      if (endpoint != 'session/follow') return;
      followRequests.add(payload);
      _socket = socket;
      _streamId = streamId;
      socket.item(streamId, historySnapshot(cursor, [for (var seq = from; seq <= cursor; seq++) historyFrame(seq)]));
    };
    host.handlers['session/page'] = (args) {
      final request = Map<String, Object?>.from(args['request']! as Map);
      pageRequests.add(request);
      return {
        'ok': true,
        'value': {'records': pages[request['beforeSeq']] ?? [], 'hasMore': false},
      };
    };
  }

  /// Pushes one live durable event on the follow stream.
  void push(int seq) => _socket.item(_streamId, historyFrame(seq));
}

void main() {
  late FakeDsh host;

  setUp(() async => host = await FakeDsh.start());
  tearDown(() async => host.close());

  Future<DshClient> connect() =>
      DshClient.connect(baseUri: host.baseUri, token: FakeDsh.token, muxOptions: fastMux);

  /// A transcript that already holds the durable events [1..upTo].
  ChatTranscript holding(int upTo) {
    final transcript = ChatTranscript();
    for (var seq = 1; seq <= upTo; seq++) {
      transcript.apply(SessionLogEvent.fromJson(historyFrame(seq)['event']));
    }
    return transcript;
  }

  /// Watches `s`, applying every emitted event to [transcript]; returns the
  /// raw events.
  List<DshEvent> watchInto(DshClient client, ChatTranscript transcript, WatchOptions options) {
    final events = <DshEvent>[];
    final sub = client
        .watch('s', options: options)
        .listen((event) {
          events.add(event);
          transcript.apply(event);
        });
    addTearDown(sub.cancel);
    return events;
  }

  Iterable<int> logged(ChatTranscript transcript) => transcript.events.map((e) => e.seq);

  test('a forward gap after the baseline is filled in the background under snapshot-first', () async {
    final log = _FakeLog(host, from: 21, cursor: 30, pages: {21: [for (var seq = 11; seq <= 20; seq++) historyFrame(seq)]});
    log.serve();
    final client = await connect();
    addTearDown(client.close);
    final transcript = holding(10);
    final events = watchInto(client, transcript, const WatchOptions(baselineSeq: 10));

    await _until(() => events.whereType<SessionLogEvent>().length == 10);
    final snapshot = events.whereType<SessionSnapshotEvent>().single;
    expect(snapshot.isResync, isTrue);
    expect(snapshot.events.map((e) => e.seq), _seqs(21, 30));
    expect(log.pageRequests.single['beforeSeq'], 21);
    expect(log.pageRequests.single['throughSeq'], 30);
    expect(events.whereType<SessionLogEvent>().map((e) => e.seq), _seqs(11, 20));
    expect(logged(transcript), _seqs(1, 30));
  });

  test('a window overlapping the baseline is a resync without a history request', () async {
    final log = _FakeLog(host, from: 6, cursor: 15);
    log.serve();
    final client = await connect();
    addTearDown(client.close);
    final transcript = holding(10);
    final events = watchInto(client, transcript, const WatchOptions(baselineSeq: 10));

    await _until(() => events.whereType<SessionSnapshotEvent>().isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final snapshot = events.whereType<SessionSnapshotEvent>().single;
    expect(snapshot.isResync, isTrue);
    expect(snapshot.events.map((e) => e.seq), _seqs(6, 15));
    expect(log.pageRequests, isEmpty);
    expect(logged(transcript), _seqs(1, 15));
  });

  test('a Host log below the baseline replaces the stale local log', () async {
    final log = _FakeLog(host, from: 1, cursor: 7);
    log.serve();
    final client = await connect();
    addTearDown(client.close);
    final transcript = holding(10);
    final events = watchInto(client, transcript, const WatchOptions(baselineSeq: 10));

    await _until(() => events.whereType<SessionSnapshotEvent>().isNotEmpty);
    final snapshot = events.whereType<SessionSnapshotEvent>().single;
    expect(snapshot.isResync, isFalse);
    expect(snapshot.events.map((e) => e.seq), _seqs(1, 7));
    expect(logged(transcript), _seqs(1, 7));

    log.push(8);
    await _until(() => events.whereType<SessionLogEvent>().isNotEmpty);
    expect(events.whereType<SessionLogEvent>().single.seq, 8);
    expect(log.pageRequests, isEmpty);
    expect(logged(transcript), _seqs(1, 8));
  });

  test('without a baseline the first snapshot replaces and the request is unchanged', () async {
    final log = _FakeLog(host, from: 1, cursor: 5);
    log.serve();
    final client = await connect();
    addTearDown(client.close);
    final transcript = holding(10);
    final events = watchInto(client, transcript, const WatchOptions());

    await _until(() => events.whereType<SessionSnapshotEvent>().isNotEmpty);
    expect(events.whereType<SessionSnapshotEvent>().single.isResync, isFalse);
    expect(logged(transcript), _seqs(1, 5));
    expect(log.followRequests.single, {
      'args': {
        'request': {
          'address': {'kind': 'session', 'sessionId': 's'},
          'assistantStream': true,
          'maxMessages': 500,
          'turnWindow': {'minMessages': 50, 'minTurns': 2},
        },
      },
    });
  });

  test('a forward gap after the baseline is filled before the snapshot when snapshot-first is off', () async {
    final log = _FakeLog(host, from: 21, cursor: 30, pages: {21: [for (var seq = 11; seq <= 20; seq++) historyFrame(seq)]});
    log.serve();
    final client = await connect();
    addTearDown(client.close);
    final transcript = holding(10);
    final events = watchInto(client, transcript, const WatchOptions(baselineSeq: 10, snapshotFirst: false));

    await _until(() => events.whereType<SessionSnapshotEvent>().isNotEmpty);
    final snapshot = events.whereType<SessionSnapshotEvent>().single;
    expect(snapshot.isResync, isTrue);
    expect(snapshot.events.map((e) => e.seq), _seqs(11, 30));
    expect(log.pageRequests.single['beforeSeq'], 21);
    expect(log.pageRequests.single['throughSeq'], 30);
    expect(events.whereType<SessionLogEvent>(), isEmpty);
    expect(logged(transcript), _seqs(1, 30));
  });
}

Future<void> _until(bool Function() condition, {Duration timeout = const Duration(seconds: 5)}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) throw TimeoutException('condition not met');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
