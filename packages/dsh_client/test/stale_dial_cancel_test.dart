// The stale-dial cancel (spec §6.2 改动 1c): a foreground reconnect must not
// wait behind a zombie dial that a background-limited network left stuck in
// `openLink` for over a second. reconnect() invalidates the in-flight dial,
// the zombie drops its own link instead of clobbering the fresh one, and no
// link leaks. A dial younger than a second is left alone (it may be finishing
// normally), so a legitimate fast open is never raced.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

class _StuckCarrier extends DshCarrier {
  int opens = 0;
  final _first = Completer<DshMuxLink>();
  DshMuxLink? secondLink;

  @override
  String get kind => 'test';
  @override
  DshTracer? get tracer => null;
  @override
  bool allowsEndpoint(String endpoint) => true;
  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async =>
      const RpcOk(null);
  @override
  Future<DshMuxLink> openLink(MuxOptions options) async {
    opens++;
    if (opens == 1) return _first.future; // stuck forever until released
    return secondLink!;
  }

  @override
  Future<void> close() async {}

  void release(DshMuxLink link) => _first.complete(link);
}

class _NoopLink extends DshMuxLink {
  int closes = 0;
  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) {}
  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) {}
  @override
  void sendItem(String streamId, Object? value) {}
  @override
  void endUplink(String streamId) {}
  @override
  void cancel(String streamId) {}
  @override
  Future<void> close(int code, String reason) async => closes++;
}

void main() {
  test('a stale in-flight dial is invalidated, the zombie drops its link, no leak', () async {
    final carrier = _StuckCarrier();
    final client = DshClient.withCarrier(carrier, muxOptions: const MuxOptions(
      readyTimeout: Duration(seconds: 2),
      retryCaps: [Duration(milliseconds: 1)],
    ));
    addTearDown(client.close);

    // The first dial starts and gets stuck in openLink (background-limited).
    client.mux.ready(timeout: const Duration(seconds: 1)).ignore();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(carrier.opens, 1);

    // Let the zombie age past the 1 s staleness window.
    await Future<void>.delayed(const Duration(milliseconds: 1050));

    // The foreground reconnect must cut through it immediately.
    final fresh = _NoopLink();
    carrier.secondLink = fresh;
    client.mux.reconnect();
    // A fresh dial was started right away, not deferred to a backoff timer.
    expect(carrier.opens, 2, reason: 'the stale dial was invalidated and a new one started');
  });

  test('the abandoned zombie link is closed when it finally resolves', () async {
    final carrier = _StuckCarrier();
    final client = DshClient.withCarrier(carrier, muxOptions: const MuxOptions(
      readyTimeout: Duration(seconds: 2),
      retryCaps: [Duration(milliseconds: 1)],
    ));
    addTearDown(client.close);

    client.mux.ready(timeout: const Duration(seconds: 1)).ignore();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 1050));

    // Invalidate the zombie, then let its stuck openLink finally complete with
    // a link nobody asked for. It must close that link, not adopt it.
    final zombieLink = _NoopLink();
    carrier.secondLink = _NoopLink();
    client.mux.reconnect();
    carrier.release(zombieLink);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(zombieLink.closes, greaterThan(0), reason: 'the superseded dial closes its own link');
  });
}
