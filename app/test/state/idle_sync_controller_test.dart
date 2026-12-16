// The idle-sync controller (spec §6.2) driving the real pass over a genuinely
// connected client: when every gate opens it opens `session/follow` for the
// recent-active sessions and writes each snapshot to the store. The load-
// bearing check is that the controller saves under the exact scope `chat_state`
// seeds from on a cold start (relay account scope + host kind and id) — a
// mismatch would write a store the app never reads and the feature would
// silently die. The gate covers relay and SSH hosts alike.
//
// The client is a real loopback mux (FakeDsh), so `mux.state` is connected and
// `watch()` replays a real snapshot frame, exactly the path a phone takes.

import 'dart:io';

import 'package:dsh_app/pets/pet_mood.dart' show PetRun, PetSignals;
import 'package:dsh_app/pets/pet_signals.dart' show petSignalsProvider;
import 'package:dsh_app/remote/relay/relay_backend.dart' show UnavailableRelayBackend;
import 'package:dsh_app/state/chat_store.dart';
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

import '../../../packages/dsh_client/test/support/fake_dsh.dart' show FakeDsh;

SessionSummary _summary(String id) => SessionSummary(
  sessionId: id,
  updatedAt: DateTime(2026, 12, 3, 8),
  running: false,
  blank: false,
  agentAvailable: true,
);

/// A host pinned to [hostId] of [kind]; the controller syncs relay and SSH hosts.
class _FixedHost extends ActiveHostController {
  _FixedHost(this.kind, this.hostId);
  final HostKind kind;
  final String hostId;
  @override
  HostRef build() => switch (kind) {
    HostKind.relay => HostRef.relay(hostId),
    HostKind.ssh => HostRef.ssh(hostId),
    _ => throw StateError('unsupported $kind'),
  };
}

/// No session on screen; every recent session is syncable.
class _NullCurrent extends CurrentSessionController {
  @override
  String? build() => null;
}

void main() {
  late Directory dir;
  late ChatStore store;
  late FakeDsh host;
  late DshClient client;
  late ProviderContainer container;

  const serverLabel = 'agent.xcodex.vip';
  const hostId = 'r1';

  /// The scope `chat_state` seeds this host's conversations from: the
  /// controller must write under this same key or the store is never read.
  String chatStateScope(HostKind kind, String? relayServerLabel) => ChatStore.scopeFor(
    hostKind: kind.name,
    hostId: hostId,
    relayServerLabel: relayServerLabel,
  );

  ProviderContainer buildContainer(HostKind kind, {PetSignals? signals}) => ProviderContainer(
    overrides: [
      activeHostProvider.overrideWith(() => _FixedHost(kind, hostId)),
      activeConnectionProvider.overrideWithValue(
        AsyncData(HostConnection(client: client, isLocal: false, kind: kind, hostId: hostId)),
      ),
      appForegroundProvider.overrideWith(() => FlagController(true)),
      petSignalsProvider.overrideWithValue(signals ?? PetSignals(lastInteraction: DateTime(2026, 12, 3))),
      drawerScopeProvider.overrideWithValue(
        DrawerScope(sessions: [_summary('s0'), _summary('s1')], bots: const [], scoped: true),
      ),
      currentSessionProvider.overrideWith(_NullCurrent.new),
      relayBackendProvider.overrideWithValue(const UnavailableRelayBackend()),
      chatStoreProvider.overrideWithValue(store),
    ],
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('idle_ctl_test');
    store = ChatStore.at(dir);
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
    container = buildContainer(HostKind.relay);
  });

  tearDown(() async {
    container.dispose();
    await client.close();
    await host.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  /// Polls until both sessions' stores land under [scope] (a 4 s deadline
  /// keeps a hung pass from failing silently).
  Future<void> untilBothSynced(String scope) async {
    final deadline = DateTime.now().add(const Duration(seconds: 4));
    while (store.load(scope, 's0') == null || store.load(scope, 's1') == null) {
      if (DateTime.now().isAfter(deadline)) {
        fail('Timed out waiting for both sessions to be stored under the chat_state scope');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('the controller opens follows and saves each session under the chat_state scope', () async {
    container.read(idleSyncControllerProvider);
    final scope = chatStateScope(HostKind.relay, serverLabel);
    await untilBothSynced(scope);
    // Both sessions landed in the store under the chat_state scope — the
    // controller opened a follow for each and the pass wrote each snapshot.
    final s0 = store.load(scope, 's0');
    expect(s0, isNotNull);
    expect(s0!.lastSeq, 1);
    expect([for (final e in s0.events) e.seq], [1]);
  });

  test('an SSH host is synced under its own scope, without a relay backend', () async {
    const backend = _ThrowingRelayBackend();
    container.dispose();
    container = ProviderContainer(
      overrides: [
        activeHostProvider.overrideWith(() => _FixedHost(HostKind.ssh, hostId)),
        activeConnectionProvider.overrideWithValue(
          AsyncData(HostConnection(client: client, isLocal: false, kind: HostKind.ssh, hostId: hostId)),
        ),
        appForegroundProvider.overrideWith(() => FlagController(true)),
        petSignalsProvider.overrideWithValue(PetSignals(lastInteraction: DateTime(2026, 12, 3))),
        drawerScopeProvider.overrideWithValue(
          DrawerScope(sessions: [_summary('s0'), _summary('s1')], bots: const [], scoped: true),
        ),
        currentSessionProvider.overrideWith(_NullCurrent.new),
        relayBackendProvider.overrideWithValue(backend),
        chatStoreProvider.overrideWithValue(store),
      ],
    );
    container.read(idleSyncControllerProvider);
    final scope = chatStateScope(HostKind.ssh, null);
    await untilBothSynced(scope);
    expect(store.load(scope, 's0')!.lastSeq, 1);
  });

  test('a running turn on the host holds the pass', () async {
    // Build the container with a run in the pet signals: the gate closes and
    // no `session/follow` is opened for the recent sessions.
    container.dispose();
    container = buildContainer(
      HostKind.relay,
      signals: PetSignals(
        lastInteraction: DateTime(2026, 12, 3),
        runs: const [PetRun(HostRef.relay(hostId), 's9')],
      ),
    );
    container.read(idleSyncControllerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final follows = [for (final call in host.rpcCalls) if (call['method'] == r'session/follow') call];
    expect(follows, isEmpty, reason: 'a host with a running turn is not idle');
    expect(store.load(chatStateScope(HostKind.relay, serverLabel), 's0'), isNull);
  });
}

/// Fails the test if the SSH path reads the relay backend: an SSH host's
/// store scope has no account boundary to resolve.
class _ThrowingRelayBackend extends UnavailableRelayBackend {
  const _ThrowingRelayBackend();

  @override
  String get serverLabel => throw StateError('an SSH host must not read the relay backend');
}
