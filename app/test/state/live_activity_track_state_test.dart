// The `liveActivity/track` controller (lib/state/live_activity_track_state.dart):
// the cross-process zombie-card cleanup (bug 3) and the network-error skip
// (the `_unwrap` null-vs-TrackEmpty distinction) that the pure-function tests
// cannot reach. A scripted fake carrier answers `liveActivity/track`; a
// recording fake channel captures which runRef call the controller makes.

import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/live_activity_track_state.dart';
import 'package:dsh_app/state/notify_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A carrier whose answer to any endpoint is scripted.
class FakeTrackCarrier extends DshCarrier {
  FakeTrackCarrier(this.answer);

  final RpcResult Function(String endpoint) answer;

  @override
  String get kind => 'fake-track';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async =>
      answer(endpoint);

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async => throw UnimplementedError('mux not needed');

  @override
  Future<void> close() async {}
}

/// Records which runRef mapping call the controller made. The default
/// [NotifyChannel] MethodChannel/EventChannels are never invoked because every
/// method the controller uses is overridden here.
class FakeTrackChannel extends NotifyChannel {
  FakeTrackChannel() : super();

  final Map<String, Object?> lastPut = {};
  final List<String> removed = [];
  final List<(String, String)> clearedSessions = [];

  @override
  Future<void> putRunRef({
    required String runRef,
    required String account,
    required String host,
    required String sessionId,
    required String title,
    required int expiresAt,
    required int revision,
    String state = 'done',
    int? sinceMs,
  }) async {
    lastPut
      ..['runRef'] = runRef
      ..['account'] = account
      ..['host'] = host
      ..['sessionId'] = sessionId
      ..['title'] = title
      ..['expiresAt'] = expiresAt
      ..['revision'] = revision
      ..['state'] = state
      ..['sinceMs'] = sinceMs;
  }

  @override
  Future<void> removeRunRef(String runRef) async => removed.add(runRef);

  @override
  Future<void> clearSessionRunRefs(String host, String sessionId) async =>
      clearedSessions.add((host, sessionId));
}

/// A fixed relay account (AsyncNotifier subclass — the only way to override
/// `relayAccountProvider` in Riverpod 3).
class _FixedRelayAccount extends RelayAccountController {
  _FixedRelayAccount(this.initial);

  final RelayAccountState initial;

  @override
  Future<RelayAccountState> build() async => initial;
}

class _NoLocalConnection extends LocalConnectionController {
  @override
  Future<HostConnection?> build() async => null;
}

class _FixedActiveHost extends ActiveHostController {
  _FixedActiveHost(this.initial);

  final HostRef initial;

  @override
  HostRef build() => initial;
}

ProviderContainer container(
  RpcResult Function(String) answer, {
  String? userId,
}) {
  final carrier = FakeTrackCarrier(answer);
  final channel = FakeTrackChannel();
  final c = ProviderContainer(overrides: [
    activeConnectionProvider.overrideWith(
      (ref) => AsyncData(
        HostConnection(client: DshClient.withCarrier(carrier), isLocal: false, kind: HostKind.ssh, hostId: 'lab'),
      ),
    ),
    relayAccountProvider.overrideWith(() => _FixedRelayAccount(
      RelayAccountState(
        available: true,
        server: 's',
        user: userId == null ? null : RelayUser(id: userId, displayName: 'User'),
      ),
    )),
    notifyChannelProvider.overrideWithValue(channel),
  ]);
  addTearDown(c.dispose);
  return c;
}

void main() {
  const remote = HostRef.ssh('lab');
  // HostRef.encode() is the JSON form the card store matches on — both put and
  // clear use the same encoded string, so they must match the controller's.
  const encodedRemote = '{"kind":"ssh","id":"lab"}';
  PetFocus focus(String sessionId, {String? title}) =>
      PetFocus(host: remote, sessionId: sessionId, title: title, activity: PetActivity.none);

  test('an active round still on B writes the runRef mapping', () async {
    final c = container((_) => const RpcOk({
      'runRef': 'run-7', 'state': 'running', 'revision': 2, 'occurredAt': 1000, 'sinceMs': 500,
    }));
    final tracked = await c.read(liveActivityTrackProvider.notifier).trackFocus(focus('sess-A', title: '标题'));
    expect(tracked, 'run-7');
    final channel = c.read(notifyChannelProvider) as FakeTrackChannel;
    expect(channel.lastPut['runRef'], 'run-7');
    expect(channel.lastPut['sessionId'], 'sess-A');
    expect(channel.lastPut['host'], encodedRemote);
    expect(channel.lastPut['state'], 'running');
    expect(channel.lastPut['revision'], 2);
  });

  test('TURN_NOT_ACTIVE with a remembered runRef removes it directly (same process)', () async {
    // First call answers active; second call answers not-active.
    var first = true;
    final c = container((endpoint) {
      if (first) {
        first = false;
        return const RpcOk({'runRef': 'run-9', 'state': 'running', 'revision': 1});
      }
      return const RpcError(DshRemoteException('TURN_NOT_ACTIVE', 'no round'));
    });
    final notifier = c.read(liveActivityTrackProvider.notifier);
    await notifier.trackFocus(focus('sess-A', title: 'T'));
    await notifier.trackFocus(focus('sess-A', title: 'T'));
    final channel = c.read(notifyChannelProvider) as FakeTrackChannel;
    expect(channel.removed, ['run-9'], reason: 'remembered runRef removed directly');
    expect(channel.clearedSessions, isEmpty, reason: 'no cross-process clear when the index is warm');
  });

  test('TURN_NOT_ACTIVE after a cold start clears by (host, sessionId), not a runRef (bug 3)', () async {
    // The process was killed: _sessionRunRef is empty. The reconnect learns the
    // round is over (TURN_NOT_ACTIVE). It must NOT removeRunRef a runRef it
    // never knew — it must clearSessionRunRefs(host, sessionId) instead.
    final c = container((_) => const RpcError(DshRemoteException('TURN_NOT_ACTIVE', 'no round')));
    await c.read(liveActivityTrackProvider.notifier).trackFocus(focus('sess-A', title: 'T'));
    final channel = c.read(notifyChannelProvider) as FakeTrackChannel;
    expect(channel.removed, isEmpty, reason: 'no remembered runRef, so removeRunRef must not fire');
    expect(channel.clearedSessions, [(encodedRemote, 'sess-A')], reason: 'cross-process cleanup by (host, sessionId)');
  });

  test('a network error (no TURN_NOT_ACTIVE code) clears nothing and writes nothing', () async {
    // _unwrap must return null for a plain transport failure, NOT a TrackEmpty —
    // a faked TrackEmpty here would wrongly wipe a still-running card.
    final c = container((_) => const RpcError(DshRemoteException('RPC_TIMEOUT', 'host unreachable')));
    await c.read(liveActivityTrackProvider.notifier).trackFocus(focus('sess-A', title: 'T'));
    final channel = c.read(notifyChannelProvider) as FakeTrackChannel;
    expect(channel.removed, isEmpty);
    expect(channel.clearedSessions, isEmpty);
    expect(channel.lastPut, isEmpty);
  });

  test('the old managed-agent endpoint is tried when the new one is refused', () async {
    // The Host supports neither `liveActivity/track` but does support the old
    // `managedAgent/trackLiveActivity`; a MANAGED_TURN_NOT_ACTIVE from the old
    // endpoint still clears by (host, sessionId) on a cold start.
    final c = container((endpoint) {
      if (endpoint == 'liveActivity/track') {
        return const RpcError(DshRemoteException('METHOD_NOT_ALLOWED', 'no such endpoint'));
      }
      return const RpcError(DshRemoteException('MANAGED_TURN_NOT_ACTIVE', 'no round'));
    });
    await c.read(liveActivityTrackProvider.notifier).trackFocus(focus('sess-B', title: 'T'));
    final channel = c.read(notifyChannelProvider) as FakeTrackChannel;
    expect(channel.clearedSessions, [(encodedRemote, 'sess-B')]);
  });

  test('PetRunsController refreshes session list on foreground resume and clears stale running', () async {
    var listCalls = 0;
    var stillRunning = true;
    final carrier = FakeTrackCarrier((endpoint) {
      if (endpoint == 'session/list') {
        listCalls++;
        return RpcOk({
          'items': [
            {
              'sessionId': 'sess-stale',
              'title': 'Stale',
              'running': stillRunning,
            },
          ],
        });
      }
      return const RpcError(DshRemoteException('TURN_NOT_ACTIVE', 'no round'));
    });
    final c = ProviderContainer(overrides: [
      localConnectionProvider.overrideWith(_NoLocalConnection.new),
      activeHostProvider.overrideWith(() => _FixedActiveHost(remote)),
      activeConnectionProvider.overrideWith(
        (ref) => AsyncData(
          HostConnection(client: DshClient.withCarrier(carrier), isLocal: false, kind: HostKind.ssh, hostId: 'lab'),
        ),
      ),
      notifyChannelProvider.overrideWithValue(FakeTrackChannel()),
    ]);
    addTearDown(c.dispose);

    // Trigger initial build and manually populate via refresh so the carrier answers session/list.
    c.read(petRunsProvider);
    c.read(petRunsProvider.notifier).refresh();
    await Future<void>.delayed(Duration.zero);
    expect(listCalls, 1);
    expect(c.read(petRunsProvider).map((r) => r.sessionId), ['sess-stale']);

    // Host finishes in background while the phone missed the status edge.
    stillRunning = false;
    c.read(appForegroundProvider.notifier).set(false);
    c.read(appForegroundProvider.notifier).set(true);
    await Future<void>.delayed(Duration.zero);
    expect(listCalls, 2);
    expect(c.read(petRunsProvider), isEmpty);
  });

  test('TURN_NOT_ACTIVE triggers petRunsProvider refresh when mounted', () async {
    var listCalls = 0;
    final carrier = FakeTrackCarrier((endpoint) {
      if (endpoint == 'session/list') {
        listCalls++;
        return const RpcOk({'items': <Object?>[]});
      }
      return const RpcError(DshRemoteException('TURN_NOT_ACTIVE', 'no round'));
    });
    final channel = FakeTrackChannel();
    final c = ProviderContainer(overrides: [
      localConnectionProvider.overrideWith(_NoLocalConnection.new),
      activeHostProvider.overrideWith(() => _FixedActiveHost(remote)),
      activeConnectionProvider.overrideWith(
        (ref) => AsyncData(
          HostConnection(client: DshClient.withCarrier(carrier), isLocal: false, kind: HostKind.ssh, hostId: 'lab'),
        ),
      ),
      relayAccountProvider.overrideWith(() => _FixedRelayAccount(
        const RelayAccountState(available: true, server: 's'),
      )),
      notifyChannelProvider.overrideWithValue(channel),
    ]);
    addTearDown(c.dispose);

    // Mount petRunsProvider first.
    c.read(petRunsProvider);
    expect(listCalls, 0);

    await c.read(liveActivityTrackProvider.notifier).trackFocus(focus('sess-A', title: 'T'));
    await Future<void>.delayed(Duration.zero);
    expect(listCalls, 1, reason: 'TURN_NOT_ACTIVE must reconcile petRunsProvider');
  });
}
