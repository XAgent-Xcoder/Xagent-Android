// The idle-sync controller (spec §6.2) driving the real pass over a genuinely
// connected client: when every gate opens it opens `session/follow` for the
// recent-active sessions and writes each snapshot to the cache. The load-
// bearing check is that the controller saves under the exact scope `chat_state`
// reads on a cold start (relay account scope + host kind + id) — a mismatch
// would write a cache the app never reads and the feature would silently die.
//
// The client is a real loopback mux (FakeDsh), so `mux.state` is connected and
// `watch()` replays a real snapshot frame, exactly the path a phone takes.

import 'dart:io';

import 'package:dsh_app/pets/pet_mood.dart' show PetRun, PetSignals;
import 'package:dsh_app/remote/relay/relay_backend.dart' show UnavailableRelayBackend;
import 'package:dsh_app/state/chat_snapshot_cache.dart';
import 'package:dsh_app/state/connection_state.dart' show HostConnection, activeConnectionProvider;
import 'package:dsh_app/state/drawer_view_state.dart' show DrawerScope, drawerScopeProvider;
import 'package:dsh_app/state/hosts_state.dart'
    show ActiveHostController, HostKind, HostRef, activeHostProvider, relayBackendProvider;
import 'package:dsh_app/state/idle_sync.dart';
import 'package:dsh_app/state/notify_state.dart' show FlagController, appForegroundProvider;
import 'package:dsh_app/state/sessions_state.dart' show CurrentSessionController, currentSessionProvider;
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/dsh_client/test/support/fake_dsh.dart' show FakeDsh;import 'package:dsh_app/pets/pet_signals.dart' show petSignalsProvider;

SessionSummary _summary(String id) => SessionSummary(
  sessionId: id,
  updatedAt: DateTime(2026, 12, 3, 8),
  running: false,
  blank: false,
  agentAvailable: true,
);

/// A relay host pinned to [hostId]; the controller only syncs relay hosts.
class _RelayHost extends ActiveHostController {
  _RelayHost(this.hostId);
  final String hostId;
  @override
  HostRef build() => HostRef.relay(hostId);
}

/// No session on screen; every recent session is syncable.
class _NullCurrent extends CurrentSessionController {
  @override
  String? build() => null;
}

void main() {
  late Directory dir;
  late ChatSnapshotCache cache;
  late FakeDsh host;
  late DshClient client;
  late ProviderContainer container;

  const serverLabel = 'agent.xcodex.vip';
  const hostId = 'r1';

  /// The scope `chat_state._cacheAccountScope` builds for this relay host —
  /// the controller must write under this same key or the cache is unreadable.
  String chatStateScope() => ChatSnapshotCache.scopeKey(
    accountScope: ChatSnapshotCache.accountScope('relay', relayServerLabel: serverLabel),
    hostKind: 'relay',
    hostId: hostId,
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('idle_ctl_test');
    cache = ChatSnapshotCache.at(dir);
    host = await FakeDsh.start();
    final connection = DshConnection(host.baseUri);
    await connection.login(FakeDsh.token);
    client = DshClient.withCarrier(DshHttpCarrier(connection));
    await client.mux.ready();
    host.onOpen = (socket, streamId, endpoint, payload) {
      if (endpoint != r'session/follow') return;
      socket.item(streamId, {
        'type': 'snapshot',
        'header': {'id': 'S', 'version': 1, 'createdAt': 1, 'isSeeded': false},
        'cursor': 1,
        'records': [
          {
            'type': 'event',
            'event': {
              'type': 'assistant/message',
              'seq': 1,
              'time': 1000,
              'data': {'message': {'content': 'idle body'}, 'usage': {}},
            },
          },
        ],
        'hasMore': false,
        'projections': {'asOfSeq': 1, 'values': {'title': 'idle title'}},
        'assistantStream': {'revision': 0},
      });
    };
    container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _RelayHost(hostId)),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: client, isLocal: false, kind: HostKind.relay, hostId: hostId)),
        ),
        appForegroundProvider.overrideWith(() => FlagController(true)),
        petSignalsProvider.overrideWithValue(PetSignals(lastInteraction: DateTime(2026, 12, 3))),
        drawerScopeProvider.overrideWithValue(
          DrawerScope(sessions: [_summary('s0'), _summary('s1')], bots: const [], scoped: true),
        ),
        currentSessionProvider.overrideWith(_NullCurrent.new),
        relayBackendProvider.overrideWithValue(const UnavailableRelayBackend()),
        chatSnapshotCacheProvider.overrideWith((_) async => cache),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await client.close();
    await host.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('the controller opens follows and saves each session under the chat_state scope', () async {
    container.read(idleSyncControllerProvider);
    // The pass is async; poll until both sessions' cache files land under the
    // chat_state scope (a 4 s deadline keeps a hung pass from failing silently).
    final deadline = DateTime.now().add(const Duration(seconds: 4));
    while (true) {
      final a = await cache.load(chatStateScope(), 's0');
      final b = await cache.load(chatStateScope(), 's1');
      if (a != null && b != null) break;
      if (DateTime.now().isAfter(deadline)) {
        fail('Timed out waiting for both sessions to cache under the chat_state scope');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    // Both sessions landed in the cache under the chat_state scope — the
    // controller opened a follow for each and the pass wrote each snapshot.
    // The poll above is the proof; reading the file back confirms the scope
    // is exactly what a cold start's warm cache will read.
    final s0 = await cache.load(chatStateScope(), 's0');
    expect(s0, isNotNull);
    expect(s0!.newestSeq, 1);
    expect(s0.title, 'idle title');
    expect(s0.events, hasLength(1));
  });

  test('a running turn on the host holds the pass', () async {
    // Build the container with a run in the pet signals: the gate closes and
    // no `session/follow` is opened for the recent sessions.
    container.dispose();
    container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _RelayHost(hostId)),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: client, isLocal: false, kind: HostKind.relay, hostId: hostId)),
        ),
        appForegroundProvider.overrideWith(() => FlagController(true)),
        petSignalsProvider.overrideWithValue(PetSignals(
          lastInteraction: DateTime(2026, 12, 3),
          runs: const [PetRun(HostRef.relay(hostId), 's9')],
        )),
        drawerScopeProvider.overrideWithValue(
          DrawerScope(sessions: [_summary('s0'), _summary('s1')], bots: const [], scoped: true),
        ),
        currentSessionProvider.overrideWith(_NullCurrent.new),
        relayBackendProvider.overrideWithValue(const UnavailableRelayBackend()),
        chatSnapshotCacheProvider.overrideWith((_) async => cache),
      ],
    );
    container.read(idleSyncControllerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final follows = [for (final call in host.rpcCalls) if (call['method'] == r'session/follow') call];
    expect(follows, isEmpty, reason: 'a host with a running turn is not idle');
    expect(await cache.load(chatStateScope(), 's0'), isNull);
  });
}

