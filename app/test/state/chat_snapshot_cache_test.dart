import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart' show SessionLogEvent;
import 'package:dsh_app/state/chat_snapshot_cache.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _wire(int seq, String type, Map<String, Object?> data) =>
    {'seq': seq, 'time': seq * 1000, 'type': type, 'data': data};

List<SessionLogEvent> _events() => [
  SessionLogEvent.fromJson(_wire(1, 'user/message', {'content': 'hi'})),
  SessionLogEvent.fromJson(_wire(2, 'assistant/message', {'message': {'content': 'hello back'}, 'usage': {}})),
];

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chat_snap_test');
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('a saved conversation loads back as the same durable events', () async {
    final cache = ChatSnapshotCache.at(dir);
    final scope = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h1');
    await cache.save(scope, 's-1', _events(), title: '我的会话');
    final doc = await cache.load(scope, 's-1');
    expect(doc, isNotNull);
    expect(doc!.events, hasLength(2));
    expect(parseCachedEvent(doc.events[0])?.seq, 1);
    expect(parseCachedEvent(doc.events[0]) is SessionLogEvent, isTrue);
    expect(doc.title, '我的会话');
    expect(doc.newestSeq, 2);
  });

  test('a conversation on a different host or account is not read', () async {
    final cache = ChatSnapshotCache.at(dir);
    final a = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h1');
    final b = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h2');
    final c = ChatSnapshotCache.scopeKey(accountScope: 'other-srv', hostKind: 'relay', hostId: 'h1');
    await cache.save(a, 's-1', _events());
    expect(await cache.load(b, 's-1'), isNull, reason: 'a different host has no cache');
    expect(await cache.load(c, 's-1'), isNull, reason: 'a different account has no cache');
    expect(await cache.load(a, 's-2'), isNull, reason: 'a different session has no cache');
  });

  test('credentials are masked before they touch disk', () async {
    final cache = ChatSnapshotCache.at(dir);
    final scope = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h1');
    final withSecrets = [
      SessionLogEvent.fromJson(_wire(1, 'user/message', {'content': 'key is sk-ant-api03-abcdefghijklmnop1234'})),
      SessionLogEvent.fromJson(_wire(2, 'assistant/message', {'message': {'content': 'token ghp_xyzabcdefghij1234'}, 'usage': {}})),
    ];
    await cache.save(scope, 's-1', withSecrets);
    final raw = await File('${dir.path}/${scope}/s-1.json').readAsString();
    expect(raw, isNot(contains('sk-ant-api03-')));
    expect(raw, isNot(contains('ghp_xyzabcdefghij')));
    expect(raw, contains('[已脱敏]'));
    // The masked file still parses into usable events.
    final doc = await cache.load(scope, 's-1');
    expect(doc, isNotNull);
    expect(doc!.events, hasLength(2));
  });

  test('sign-out drops the account\'s entire cache', () async {
    final cache = ChatSnapshotCache.at(dir);
    final scope = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h1');
    await cache.save(scope, 's-1', _events());
    expect(await cache.load(scope, 's-1'), isNotNull);
    await cache.clearAccount('srv');
    expect(await cache.load(scope, 's-1'), isNull);
  });

  test('a corrupted cache file is reported as absent, not as an error', () async {
    final cache = ChatSnapshotCache.at(dir);
    final scope = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h1');
    await cache.save(scope, 's-1', _events());
    await File('${dir.path}/${scope}/s-1.json').writeAsString('not json {');
    expect(await cache.load(scope, 's-1'), isNull);
  });

  test('a non-event map is not parsed into a session event', () async {
    expect(parseCachedEvent({'seq': 0}), isNull);
    expect(parseCachedEvent({'noSeq': 1}), isNull);
    expect(parseCachedEvent(_wire(7, 'turn/start', {}))?.seq, 7);
  });

  test('maskCredentials leaves plain prose intact and JSON structure valid', () {
    final masked = maskCredentials(jsonEncode({'text': 'no secrets here', 'note': 'Bearer abcdefghijklmnop1234'}));
    expect(masked, contains('no secrets here'));
    expect(masked, isNot(contains('abcdefghijklmnop1234')));
    final reparsed = jsonDecode(masked) as Map;
    expect(reparsed['text'], 'no secrets here');
  });
}
