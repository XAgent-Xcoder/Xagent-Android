import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/chat_snapshot_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late ChatSnapshotCache cache;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('chat_snap_test');
    cache = ChatSnapshotCache.at(dir);
  });
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('a scope separates accounts, hosts and host kinds', () {
    final a = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h1');
    final b = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h2');
    final c = ChatSnapshotCache.scopeKey(accountScope: 'other-srv', hostKind: 'relay', hostId: 'h1');
    final d = ChatSnapshotCache.scopeKey(accountScope: 'ssh', hostKind: 'ssh', hostId: 'h1');
    expect({a, b, c, d}, hasLength(4));
    expect(ChatSnapshotCache.accountScope('relay', relayServerLabel: 'agent.example'), 'agent.example');
    expect(ChatSnapshotCache.accountScope('relay'), 'relay');
    expect(ChatSnapshotCache.accountScope('local'), 'local');
    expect(ChatSnapshotCache.accountScope('ssh'), 'ssh');
  });

  test('a saved document loads back under its scope only', () async {
    final a = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h1');
    final b = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h2');
    final doc = {'sessions': [{'sessionId': 's-1', 'title': '我的会话'}]};
    await cache.saveRaw('$a/drawer-all.json', doc);
    expect(await cache.loadRaw('$a/drawer-all.json'), doc);
    expect(await cache.loadRaw('$b/drawer-all.json'), isNull, reason: 'a different host has no cache');
    expect(await cache.loadRaw('$a/drawer-w2.json'), isNull, reason: 'a different workspace has no cache');
  });

  test('credentials are masked before they touch disk', () async {
    final scope = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h1');
    await cache.saveRaw('$scope/drawer-all.json', {
      'text': 'key is sk-ant-api03-abcdefghijklmnop1234',
      'note': 'token ghp_xyzabcdefghij1234',
    });
    final raw = await File('${dir.path}/$scope/drawer-all.json').readAsString();
    expect(raw, isNot(contains('sk-ant-api03-')));
    expect(raw, isNot(contains('ghp_xyzabcdefghij')));
    expect(raw, contains('[已脱敏]'));
    expect(await cache.loadRaw('$scope/drawer-all.json'), isNotNull);
  });

  test('sign-out drops the account\'s entire cache', () async {
    final scope = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h1');
    await cache.saveRaw('$scope/drawer-all.json', const {});
    expect(await cache.loadRaw('$scope/drawer-all.json'), isNotNull);
    await cache.clearAccount('srv');
    expect(await cache.loadRaw('$scope/drawer-all.json'), isNull);
  });

  test('a corrupted cache file is reported as absent, not as an error', () async {
    final scope = ChatSnapshotCache.scopeKey(accountScope: 'srv', hostKind: 'relay', hostId: 'h1');
    final file = File('${dir.path}/$scope/drawer-all.json');
    await file.parent.create(recursive: true);
    await file.writeAsString('not json {');
    expect(await cache.loadRaw('$scope/drawer-all.json'), isNull);
  });

  test('maskCredentials leaves plain prose intact and JSON structure valid', () {
    final masked = maskCredentials(jsonEncode({'text': 'no secrets here', 'note': 'Bearer abcdefghijklmnop1234'}));
    expect(masked, contains('no secrets here'));
    expect(masked, isNot(contains('abcdefghijklmnop1234')));
    final reparsed = jsonDecode(masked) as Map;
    expect(reparsed['text'], 'no secrets here');
  });
}
