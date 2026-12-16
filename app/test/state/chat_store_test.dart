import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_app/state/attachments.dart' show sessionImageProvider;
import 'package:dsh_app/state/chat_snapshot_cache.dart';
import 'package:dsh_app/state/chat_store.dart';
import 'package:dsh_app/state/connection_state.dart' show HostConnection, activeConnectionProvider;
import 'package:dsh_app/state/hosts_state.dart' show ActiveHostController, HostRef, activeHostProvider;
import 'package:dsh_client/dsh_client.dart'
    show DshCarrier, DshClient, DshMuxLink, DshTracer, ImageAttachment, MuxOptions, RpcResult, SessionLogEvent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _scope = 'srv/relay-h1';

Map<String, Object?> _wire(int seq, String type, Map<String, Object?> data) =>
    {'seq': seq, 'time': seq * 1000, 'type': type, 'data': data};

String _wireLine(int seq) => jsonEncode(_wire(seq, 'user/message', {'content': 'hi'}));

SessionLogEvent _event(int seq, [String content = 'hi']) =>
    SessionLogEvent.fromJson(_wire(seq, 'user/message', {'content': content}));

List<SessionLogEvent> _events(int from, int to) => [for (var seq = from; seq <= to; seq++) _event(seq)];

List<int> _seqRange(int from, int to) => [for (var seq = from; seq <= to; seq++) seq];

int _seqOf(String line) => SessionLogEvent.fromJson(jsonDecode(line)).seq;

File _eventsFile(Directory root, String sessionId) => File('${root.path}/$_scope/$sessionId/events.jsonl');

Future<List<int>> _seqs(Directory root, String sessionId) async =>
    [for (final line in await _eventsFile(root, sessionId).readAsLines()) _seqOf(line)];

class _FixedHost extends ActiveHostController {
  _FixedHost(this.host);
  final HostRef host;
  @override
  HostRef build() => host;
}

class _NoopCarrier extends DshCarrier {
  @override
  String get kind => 'noop';
  @override
  DshTracer? get tracer => null;
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async =>
      throw StateError('noop');
  @override
  Future<DshMuxLink> openLink(MuxOptions options) async => throw StateError('noop');
  @override
  Future<void> close() async {}
}

/// A connected client whose only answer is the image bytes it hands out.
class _ImageClient extends DshClient {
  _ImageClient(this.bytes) : super.withCarrier(_NoopCarrier());
  final Uint8List bytes;
  int fetches = 0;

  @override
  Future<({ImageAttachment attachment, Uint8List bytes})> attachment(String sessionId, ImageAttachment reference) async {
    fetches++;
    return (attachment: reference, bytes: bytes);
  }
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chat_store_test');
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('appended events load back in seq order with the whole file\'s range', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', _events(1, 3));
    final stored = store.load(_scope, 's-1');
    expect(stored!.events.map((e) => e.seq), [1, 2, 3]);
    expect(stored.firstSeq, 1);
    expect(stored.lastSeq, 3);
    expect(jsonDecode((await _eventsFile(dir, 's-1').readAsLines()).first), _wire(1, 'user/message', {'content': 'hi'}));
    expect(store.load(_scope, 's-2'), isNull, reason: 'another session has no file');
    expect(store.load('other/relay-h1', 's-1'), isNull, reason: 'another account has no file');
  });

  test('load refreshes the file\'s mtime, the session\'s last-opened time', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', _events(1, 2));
    final file = _eventsFile(dir, 's-1');
    final opened = DateTime.now().subtract(const Duration(hours: 3));
    file.setLastModifiedSync(opened);
    store.load(_scope, 's-1');
    expect(file.lastModifiedSync(), isNot(opened));
  });

  test('events inside the stored range are not written twice', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', _events(1, 3));
    await store.append(_scope, 's-1', [..._events(2, 3), _event(4)]);
    await store.append(_scope, 's-1', _events(1, 3));
    expect(await _seqs(dir, 's-1'), [1, 2, 3, 4]);
  });

  test('a gap stays pending until the missing events are offered', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', [_event(1), _event(2), _event(5)]);
    expect((store.load(_scope, 's-1'))!.lastSeq, 2);
    await store.append(_scope, 's-1', [_event(4)]);
    expect((store.load(_scope, 's-1'))!.lastSeq, 2, reason: 'seq 3 is still missing');
    await store.append(_scope, 's-1', [_event(3)]);
    final stored = (store.load(_scope, 's-1'))!;
    expect(stored.events.map((e) => e.seq), [1, 2, 3, 4, 5]);
    expect(stored.firstSeq, 1);
    expect(stored.lastSeq, 5);
  });

  test('a head extension rewrites the file in ascending seq order', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', _events(5, 6));
    await store.append(_scope, 's-1', [_event(3)]);
    expect(await _seqs(dir, 's-1'), [5, 6], reason: 'seq 4 is still missing ahead of 3');
    await store.append(_scope, 's-1', [_event(4)]);
    var stored = (store.load(_scope, 's-1'))!;
    expect(stored.events.map((e) => e.seq), [3, 4, 5, 6]);
    expect(stored.firstSeq, 3);
    expect(await _seqs(dir, 's-1'), [3, 4, 5, 6]);
    await store.append(_scope, 's-1', [_event(7)]);
    stored = (store.load(_scope, 's-1'))!;
    expect(await _seqs(dir, 's-1'), [3, 4, 5, 6, 7]);
    expect(stored.lastSeq, 7);
    expect(_eventsFile(dir, 's-1').parent.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('load returns only the newest 1500 events while the range spans the file', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', _events(1, 1600));
    final stored = (store.load(_scope, 's-1'))!;
    expect(stored.events, hasLength(1500));
    expect(stored.events.first.seq, 101);
    expect(stored.events.last.seq, 1600);
    expect(stored.firstSeq, 1);
    expect(stored.lastSeq, 1600);
  });

  test('load caps the tail at 2 MiB of masked lines', () async {
    final store = ChatStore.at(dir);
    final big = 'x' * (10 * 1024);
    await store.append(_scope, 's-1', [for (var seq = 1; seq <= 250; seq++) _event(seq, big)]);
    final file = _eventsFile(dir, 's-1');
    expect(await file.length(), greaterThan(2 * 1024 * 1024));
    final stored = (store.load(_scope, 's-1'))!;
    final lines = await file.readAsLines();
    expect(stored.events.length, lessThan(lines.length));
    expect(stored.events.last.seq, 250);
    expect(stored.firstSeq, 1);
    expect(stored.lastSeq, 250);
    final kept = lines.skip(lines.length - stored.events.length);
    expect([for (final line in kept) _seqOf(line)], stored.events.map((e) => e.seq));
    var bytes = 0;
    for (final line in kept) {
      bytes += utf8.encode(line).length;
    }
    expect(bytes, lessThanOrEqualTo(2 * 1024 * 1024));
  });

  test('a malformed line before the last voids the session directory', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', _events(1, 3));
    await store.putMedia(_scope, 's-1', 'a-1', Uint8List.fromList([1, 2, 3]));
    final file = _eventsFile(dir, 's-1');
    await file.writeAsString('${_wireLine(1)}\nnot json {\n${_wireLine(3)}\n');
    expect(store.load(_scope, 's-1'), isNull);
    expect(file.parent.existsSync(), isFalse, reason: 'events and media go together');
    // A line that is JSON but not a durable event counts as malformed too.
    await store.append(_scope, 's-2', _events(1, 2));
    final other = _eventsFile(dir, 's-2');
    await other.writeAsString('${_wireLine(1)}\n{"type":"user/message"}\n${_wireLine(2)}\n');
    expect(store.load(_scope, 's-2'), isNull);
    expect(other.parent.existsSync(), isFalse);
  });

  test('a torn last line is dropped, truncated, and the next append lands cleanly', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', _events(1, 2));
    final file = _eventsFile(dir, 's-1');
    await file.writeAsString('${await file.readAsString()}{"seq":3,"time":3000,"ty');
    var stored = store.load(_scope, 's-1');
    expect(stored!.events.map((e) => e.seq), [1, 2]);
    expect(stored.lastSeq, 2);
    expect(await _seqs(dir, 's-1'), [1, 2]);
    // A complete line cut before its newline is just as torn.
    await file.writeAsString('${await file.readAsString()}${_wireLine(3)}');
    stored = store.load(_scope, 's-1');
    expect(stored!.lastSeq, 2);
    expect(await _seqs(dir, 's-1'), [1, 2]);
    await store.append(_scope, 's-1', [_event(3)]);
    expect(await _seqs(dir, 's-1'), [1, 2, 3]);
    expect((store.load(_scope, 's-1'))!.events, hasLength(3));
  });

  test('a torn tail left by a killed process is cut before the next append', () async {
    await ChatStore.at(dir).append(_scope, 's-1', _events(1, 2));
    final file = _eventsFile(dir, 's-1');
    await file.writeAsString('${await file.readAsString()}{"seq":3,"ti');
    await ChatStore.at(dir).append(_scope, 's-1', [_event(3)]);
    expect(await _seqs(dir, 's-1'), [1, 2, 3]);
  });

  test('pageBefore returns the stored events before a seq, cut at a turn start', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', [
      for (var seq = 1; seq <= 120; seq++)
        SessionLogEvent.fromJson(_wire(seq, seq % 20 == 1 ? 'turn/start' : 'user/message', {'content': 'hi'})),
    ]);
    var page = await store.pageBefore(_scope, 's-1', beforeSeq: 121);
    expect(page.events.map((e) => e.seq), _seqRange(61, 120), reason: '50 events and two turn starts back');
    expect(page.hasMore, isTrue);
    page = await store.pageBefore(_scope, 's-1', beforeSeq: 61);
    expect(page.events.map((e) => e.seq), _seqRange(1, 60));
    expect(page.hasMore, isFalse, reason: 'the store starts at this page');
    page = await store.pageBefore(_scope, 's-1', beforeSeq: 1);
    expect(page.events, isEmpty);
    expect(page.hasMore, isFalse);
  });

  test('pageBefore caps a page at 500 events', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', [
      for (var seq = 1; seq <= 1000; seq++)
        SessionLogEvent.fromJson(_wire(seq, seq % 10 == 1 ? 'turn/start' : 'user/message', {'content': 'hi'})),
    ]);
    final page = await store.pageBefore(_scope, 's-1', beforeSeq: 1001);
    expect(page.events.map((e) => e.seq), _seqRange(951, 1000));
    expect(page.hasMore, isTrue);
  });

  test('pageBefore reads across block boundaries and skips a torn last line', () async {
    final store = ChatStore.at(dir);
    final big = 'x' * (10 * 1024);
    await store.append(_scope, 's-1', [for (var seq = 1; seq <= 300; seq++) _event(seq, big)]);
    final file = _eventsFile(dir, 's-1');
    expect(await file.length(), greaterThan(2 * 1024 * 1024));
    await file.writeAsString('${await file.readAsString()}${jsonEncode(_wire(301, 'user/message', {'content': big})).substring(0, 5000)}');
    final page = await store.pageBefore(_scope, 's-1', beforeSeq: 301);
    expect(page.events.map((e) => e.seq), _seqRange(1, 300));
    expect(page.hasMore, isFalse);
  });

  test('replace rewrites the file sorted, deduped, and restarts the range', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', _events(3, 5));
    await store.append(_scope, 's-1', [_event(8)]);
    await store.replace(_scope, 's-1', [_event(2), _event(1), _event(2, 'dup')]);
    var stored = (store.load(_scope, 's-1'))!;
    expect(await _seqs(dir, 's-1'), [1, 2]);
    expect(stored.firstSeq, 1);
    expect(stored.lastSeq, 2);
    await store.append(_scope, 's-1', [_event(3)]);
    stored = (store.load(_scope, 's-1'))!;
    expect(stored.events.map((e) => e.seq), [1, 2, 3], reason: 'the index follows the rewritten range');
    expect(await _seqs(dir, 's-1'), [1, 2, 3], reason: 'the event pending before the replace is dropped');
  });

  test('deleteSession drops the session directory and its write state', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', _events(1, 2));
    await store.putMedia(_scope, 's-1', 'a-1', Uint8List.fromList([1, 2, 3]));
    await store.append(_scope, 's-2', _events(1, 2));
    await store.deleteSession(_scope, 's-1');
    expect(_eventsFile(dir, 's-1').parent.existsSync(), isFalse);
    expect(store.load(_scope, 's-1'), isNull);
    expect(store.load(_scope, 's-2'), isNotNull);
    await store.append(_scope, 's-1', _events(1, 2));
    expect((store.load(_scope, 's-1'))!.events, hasLength(2), reason: 'not skipped as already stored');
  });

  test('clearAccount removes only that account\'s store and write state', () async {
    final store = ChatStore.at(dir);
    await store.append('srv/relay-h1', 's-1', _events(1, 2));
    await store.append('srv/ssh-h9', 's-1', _events(1, 2));
    await store.append('other/relay-h1', 's-1', _events(1, 2));
    await store.putMedia('srv/relay-h1', 's-1', 'a-1', Uint8List.fromList([1, 2, 3]));
    await store.clearAccount('srv');
    expect(Directory('${dir.path}/srv').existsSync(), isFalse);
    expect(store.load('srv/relay-h1', 's-1'), isNull);
    expect(store.load('srv/ssh-h9', 's-1'), isNull);
    expect(store.load('other/relay-h1', 's-1'), isNotNull);
    await store.append('srv/relay-h1', 's-1', _events(1, 2));
    expect((store.load('srv/relay-h1', 's-1'))!.events, hasLength(2), reason: 'the index went with the directory');
  });

  test('scopeFor is the snapshot cache\'s scope for the same host', () {
    expect(
      ChatStore.scopeFor(hostKind: 'relay', hostId: 'dev 1', relayServerLabel: 'relay.example'),
      ChatSnapshotCache.scopeKey(accountScope: 'relay.example', hostKind: 'relay', hostId: 'dev 1'),
    );
    expect(
      ChatStore.scopeFor(hostKind: 'ssh', hostId: 'mac', relayServerLabel: null),
      ChatSnapshotCache.scopeKey(accountScope: 'ssh', hostKind: 'ssh', hostId: 'mac'),
    );
  });

  test('putMedia caches bytes where mediaFile points', () async {
    final store = ChatStore.at(dir);
    final bytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
    expect(store.mediaFile(_scope, 's-1', 'a/1').existsSync(), isFalse);
    await store.putMedia(_scope, 's-1', 'a/1', bytes);
    final file = store.mediaFile(_scope, 's-1', 'a/1');
    expect(file.path, '${dir.path}/$_scope/s-1/media/a_1');
    expect(file.readAsBytesSync(), bytes);
  });

  test('eviction drops the least recently opened sessions, media included', () async {
    final store = ChatStore.at(dir, budgetBytes: 1000);
    final big = 'x' * 400;
    // A session holding only media has no events.jsonl and goes first.
    File('${dir.path}/$_scope/orphan/media/big').createSync(recursive: true);
    File('${dir.path}/$_scope/orphan/media/big').writeAsBytesSync(Uint8List(300));
    await store.append(_scope, 'old', [_event(1, big)]);
    await store.putMedia(_scope, 'old', 'a-1', Uint8List(300));
    expect(Directory('${dir.path}/$_scope/orphan').existsSync(), isFalse, reason: 'no events, evicted first');
    expect(store.load(_scope, 'old'), isNotNull, reason: 'back within budget after the orphan');
    expect(store.mediaFile(_scope, 'old', 'a-1').existsSync(), isTrue);
    // The next write is over budget again: the oldest opened session goes.
    _eventsFile(dir, 'old').setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 2)));
    await store.append(_scope, 'new', [_event(1, big)]);
    expect(_eventsFile(dir, 'old').parent.existsSync(), isFalse, reason: 'the oldest opened session goes next');
    expect(store.mediaFile(_scope, 'old', 'a-1').existsSync(), isFalse, reason: 'its media goes with it');
    expect(store.load(_scope, 'new'), isNotNull);
  });

  test('eviction never drops the session just written', () async {
    final store = ChatStore.at(dir, budgetBytes: 1000);
    final big = 'x' * 400;
    await store.append(_scope, 'future', [_event(1, big)]);
    _eventsFile(dir, 'future').setLastModifiedSync(DateTime.now().add(const Duration(hours: 1)));
    await store.append(_scope, 'now', [_event(1, big)]);
    expect(store.load(_scope, 'future'), isNotNull, reason: 'within budget so far');
    await store.putMedia(_scope, 'now', 'a-1', Uint8List(200));
    expect(Directory('${dir.path}/$_scope/future').existsSync(), isFalse);
    expect(store.mediaFile(_scope, 'now', 'a-1').existsSync(), isTrue);
  });

  test('credentials are masked on disk and the masked lines still parse', () async {
    final store = ChatStore.at(dir);
    await store.append(_scope, 's-1', [
      _event(1, 'key is sk-ant-api03-abcdefghijklmnop1234'),
      _event(2, 'token ghp_xyzabcdefghij1234'),
    ]);
    final raw = await _eventsFile(dir, 's-1').readAsString();
    expect(raw, isNot(contains('sk-ant-api03-')));
    expect(raw, isNot(contains('ghp_xyzabcdefghij')));
    expect(raw, contains('[已脱敏]'));
    final lines = raw.split('\n')..removeLast();
    expect([for (final line in lines) _seqOf(line)], [1, 2]);
    final stored = (store.load(_scope, 's-1'))!;
    expect(stored.events.map((e) => e.seq), [1, 2]);
    expect(stored.events[1].data['content'], contains('[已脱敏]'));
  });

  test('sessionImageProvider serves cached bytes without a connection', () async {
    final store = ChatStore.at(dir);
    final bytes = Uint8List.fromList([1, 2, 3]);
    final scope = ChatStore.scopeFor(hostKind: 'ssh', hostId: 'h1', relayServerLabel: null);
    await store.putMedia(scope, 's-1', 'a-1', bytes);
    final container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(const HostRef.ssh('h1'))),
        activeConnectionProvider.overrideWithValue(const AsyncData(null)),
        chatStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    final image = ImageAttachment(attachmentId: 'a-1', mediaType: 'image/png');
    expect(await container.read(sessionImageProvider(('s-1', image)).future), bytes);
    await expectLater(
      container.read(sessionImageProvider(('s-1', ImageAttachment(attachmentId: 'a-2', mediaType: 'image/png'))).future),
      throwsStateError,
    );
  });

  test('sessionImageProvider fetches a missing image once and then reads it from disk', () async {
    final store = ChatStore.at(dir);
    final fetched = Uint8List.fromList([4, 5, 6]);
    final client = _ImageClient(fetched);
    final image = ImageAttachment(attachmentId: 'a-1', mediaType: 'image/png');
    final common = [
      activeHostProvider.overrideWith(() => _FixedHost(const HostRef.ssh('h1'))),
      chatStoreProvider.overrideWithValue(store),
    ];
    final online = ProviderContainer(
      overrides: [
        ...common,
        activeConnectionProvider.overrideWithValue(AsyncData(HostConnection(client: client, isLocal: false))),
      ],
    );
    addTearDown(online.dispose);
    expect(await online.read(sessionImageProvider(('s-1', image)).future), fetched);
    expect(client.fetches, 1);
    expect(store.mediaFile('ssh/ssh-h1', 's-1', 'a-1').readAsBytesSync(), fetched);

    final offline = ProviderContainer(
      overrides: [
        ...common,
        activeConnectionProvider.overrideWithValue(const AsyncData(null)),
      ],
    );
    addTearDown(offline.dispose);
    expect(await offline.read(sessionImageProvider(('s-1', image)).future), fetched);
    expect(client.fetches, 1, reason: 'the second read came from disk');
  });
}
