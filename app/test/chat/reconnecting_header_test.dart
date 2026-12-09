// The chat header's connection state comes from `transcript.connectionState`,
// written only by `ConnectionStateEvent`. That event rides the mux's
// NON-REPLAY broadcast stream, so a watch that attaches after the mux is
// already connected never sees the `connected` event — it keeps the state from
// when the page opened. A keep-alive session (a running conversation opened
// from the list) retains its watch subscription across a reconnect without
// ever rebuilding, so the `_mirrorConnection` that runs at the start of
// `_listen` is skipped. Without re-mirroring on every event, a `reconnecting`
// left over from before the reconnect sticks in the header forever (bug 4).
import 'dart:async';

import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A client whose session stream and approval answers are scripted; the mux's
/// state can be driven by hand so the test can set the header's real state.
class ScriptedClient extends DshClient {
  ScriptedClient() : super(DshConnection(Uri.parse('http://127.0.0.1:9')));

  final events = StreamController<DshEvent>.broadcast();
  DshConnectionState muxState = DshConnectionState.connected;

  @override
  DshMux get mux => _mux;

  late final _mux = _ScriptedMux(this);

  @override
  Stream<DshEvent> watch(String sessionId, {WatchOptions options = const WatchOptions()}) => events.stream;
}

/// The only members of [DshMux] the chat header path reads: `state` (mirrored
/// into the transcript), `states` (a no-op broadcast here) and `generation`.
class _ScriptedMux implements DshMux {
  _ScriptedMux(this._client);
  final ScriptedClient _client;

  @override
  DshConnectionState get state => _client.muxState;

  @override
  Stream<DshConnectionState> get states => const Stream.empty();

  @override
  MuxGeneration? get generation => null;

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Lets the stream deliver and the 32 ms publish timer fire.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 80));

void main() {
  late ScriptedClient client;
  late ProviderContainer container;

  setUp(() {
    client = ScriptedClient();
    container = ProviderContainer(
      overrides: [
        activeConnectionProvider.overrideWithValue(
          AsyncData<HostConnection?>(HostConnection(client: client, label: 'lab', isLocal: false)),
        ),
      ],
    );
    container.listen(chatProvider('s'), (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await client.events.close();
  });

  ChatState state() => container.read(chatProvider('s'));

  test('a keep-alive session that reconnected does not stick on 「重新连接中」', () async {
    // The page opened and reported the tunnel down when it opened: the
    // header reads that `reconnecting` off the transcript.
    client.events.add(const ConnectionStateEvent(DshConnectionState.reconnecting));
    await settle();
    expect(state().connection, DshConnectionState.reconnecting, reason: 'the page saw the tunnel down when it opened');

    // The session is keep-alive (running): the reconnected follow delivers a
    // streaming event on the SAME watch, which re-mirrors the live mux state.
    // The header leaves 「重新连接中」.
    client.events.add(TurnStartedEvent(1, DateTime(2026, 11, 4), {'sessionId': 's'}, turn: 1));
    await settle();
    expect(state().connection, DshConnectionState.connected, reason: 'a keep-alive event re-mirrors the live mux state');
  });
}
