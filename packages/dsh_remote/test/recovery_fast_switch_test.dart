// Recovery fast switch (spec §6.2): the mux's automatic redial after a dead
// tunnel treats the direct stage as a wakeup probe — a tight 2 s budget and
// no TURN stage — while the first connection of a Host keeps the standard
// 8 s / TURN ladder. Driven through the fake RTC stack, which records the
// ICE policy of every client peer the data-plane negotiation creates.
import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

import 'support/fake_remote.dart';
import 'support/fake_rtc.dart';

const fastMux = MuxOptions(readyTimeout: Duration(seconds: 3), retryCaps: [Duration(milliseconds: 30)]);

void main() {
  late FakeRemoteServer server;
  late FakeRemoteHost host;
  late FakeRtcNetwork network;
  late RemoteAccount account;

  setUp(() async {
    server = await FakeRemoteServer.start()..webrtc = true;
    network = FakeRtcNetwork();
    host = await FakeRemoteHost.start(server)..webrtc = true..rtcNetwork = network;
    host.handlers['session/list'] = (_) => {'ok': true, 'value': {'items': <Object?>[]}};
    account = RemoteAccount(
      secrets: MemorySecretStore(),
      serverUrl: server.url,
      peerConnector: network.connector,
      directTimeout: const Duration(seconds: 8),
      recoveryDirectTimeout: const Duration(milliseconds: 1200),
    );
  });

  tearDown(() async {
    expect(server.protocolErrors, isEmpty, reason: 'the client never violated the Control protocol');
    await account.close();
    await host.close();
    await server.close();
  });

  Future<DshClient> connect() async {
    await account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
    return account.connectHost((await account.listHosts()).single, muxOptions: fastMux);
  }

  /// Kills the live tunnel (stalled describe + a 200 ms kick probe) and waits
  /// for the mux's automatic redial to settle on a new generation.
  Future<void> recover(DshClient client) async {
    host.stallDescribe = true;
    expect(await client.remoteCarrier!.probe(timeout: const Duration(milliseconds: 200)), isFalse);
    host.stallDescribe = false;
    final recovered = client.mux.generations.firstWhere((g) => g.number > 1);
    await recovered.timeout(const Duration(seconds: 5));
  }

  test('the first connection negotiates direct and TURN with the standard policy', () async {
    final client = await connect();
    // Both stages of the first dial: the direct attempt (all policies) and,
    // if the direct stage had failed, the TURN stage (relay-only). Here the
    // fake opens straight away, so only the direct-stage peer is recorded.
    expect(network.policies, [RemoteIceTransportPolicy.all]);
    await client.close();
  });

  test('a recovery redial keeps direct but never negotiates the TURN stage', () async {
    final client = await connect();
    expect(client.remoteCarrier!.session!.transport, anyOf('lan', 'p2p'), reason: 'the first dial takes the direct path');
    final before = network.policies.length;

    await recover(client);

    // The redial's direct stage uses the standard all-policy peer; the TURN
    // stage (which would record a relay-only peer) is skipped entirely, so
    // no relay-only policy is added past the first dial.
    final recoveryPolicies = network.policies.skip(before).toList();
    expect(recoveryPolicies, isNot(contains(RemoteIceTransportPolicy.relay)));
    expect(client.remoteCarrier!.session!.transport, anyOf('lan', 'p2p'));
    await client.close();
  });

  test('a recovery redial whose direct stage fails takes the Relay without a TURN stage', () async {
    final client = await connect();
    expect(client.remoteCarrier!.session!.transport, anyOf('lan', 'p2p'));

    // Force the recovery's direct stage to stall: the 1.2 s wakeup budget
    // runs out, and the client must fall into the plain Relay — never the
    // TURN stage (no relay-only peer is created).
    network.outcome = FakeRtcOutcome.silent;
    await recover(client);

    expect(network.policies, isNot(contains(RemoteIceTransportPolicy.relay)));
    expect(client.remoteCarrier!.session!.transport, 'relay');
    network.outcome = FakeRtcOutcome.open;
    await client.close();
  });

  test('the Server fallback budget never inflates a recovery redial', () async {
    // Regression for the §6.2 server-timeout inflation trap: the Server's
    // hello.ack webrtcFallbackTimeoutMs (12~15 s in production) used to win
    // over the local negotiation deadline. A recovery redial's wakeup probe
    // must ignore it, or the 2 s budget is silently stretched to 15 s.
    server.webrtcFallbackTimeoutMs = 15000;
    final client = await connect();
    expect(client.remoteCarrier!.session!.transport, anyOf('lan', 'p2p'));

    network.outcome = FakeRtcOutcome.silent; // the recovery's direct stage stalls
    host.stallDescribe = true;
    expect(await client.remoteCarrier!.probe(timeout: const Duration(milliseconds: 200)), isFalse);
    host.stallDescribe = false;
    final recovered = client.mux.generations.firstWhere((g) => g.number > 1);
    final stopwatch = Stopwatch()..start();
    await recovered.timeout(const Duration(seconds: 30));
    stopwatch.stop();
    expect(client.remoteCarrier!.session!.transport, 'relay');
    expect(
      stopwatch.elapsed,
      lessThan(const Duration(seconds: 5)),
      reason: 'a 15 s Server inflation would make the stalled direct stage burn 15 s, not ~2 s',
    );
    network.outcome = FakeRtcOutcome.open;
    await client.close();
  });

  test('a cold start to an already-paired Host takes the recovery path', () async {
    // The redial of a dropped tunnel is not the only recovery: a cold start
    // re-connecting a paired Host gets a fresh carrier (everConnected is
    // false), but the pin is stored — it must not burn the full 30 s+ ladder
    // on a route where direct is dead.
    final first = await connect();
    expect(first.remoteCarrier!.session!.transport, anyOf('lan', 'p2p'));
    await first.close();
    expect((await account.listHosts()).single.trust, RemoteHostTrust.pinned, reason: 'the pin is stored after the first connect');

    network.outcome = FakeRtcOutcome.silent; // direct is dead on this route
    final stopwatch = Stopwatch()..start();
    final client = await connect();
    stopwatch.stop();
    expect(client.remoteCarrier!.session!.transport, 'relay');
    expect(
      stopwatch.elapsed,
      lessThan(const Duration(seconds: 5)),
      reason: 'a paired cold start probes direct for ~2 s, never the standard 8 s + TURN 8 s ladder',
    );
    network.outcome = FakeRtcOutcome.open;
    await client.close();
  });
}
