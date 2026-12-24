// The `liveActivity/track` client (docs/design §4.2, Batch 4). The page
// calls [LiveActivityTrackController.trackFocus] when it opens a remote DSH /
// Claude Code / Codex session; the controller asks the Host for the round's
// live snapshot, parses it with the pure module (lib/notify/live_activity_track.dart),
// applies the §4.2 card-switch rule, and — only when the person is still on
// that session and the Host says it has an active turn — writes the
// `runRef ↔ {account, host, sessionId, title}` mapping to `dsh_live` via
// [NotifyChannel.putRunRef]. An offline FCM push later reads that mapping to
// rebuild the card while Flutter is down.
//
// A browse of an idle session, a query failure, or a late answer after the
// person has switched to another session never writes a mapping: the tracked
// round A keeps its card (spec §5 case 5, §4.2).
//
// The controller is a [Notifier] whose `state` is the runRef it currently
// tracks (null: none). It owns the carrier call; the page just drives it.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../notify/live_activity_track.dart';
import '../pets/pet_mood.dart';
import '../pets/pet_signals.dart';
import 'connection_state.dart';
import 'hosts_state.dart';
import 'notify_state.dart';

/// The `liveActivity/track` controller. [state] is the runRef the phone
/// currently tracks (null: none). [trackFocus] asks the active connection's
/// Host for the round snapshot and writes the mapping on success; [stop]
/// drops the mapping (the session ended, the person untracked it, or the
/// account signed out).
class LiveActivityTrackController extends Notifier<String?> {
  /// A generation that increments on every [trackFocus] call; a late answer
  /// from an older generation cannot write the mapping (the person moved on).
  int _generation = 0;

  /// The session this phone last tracked, and the runRef it wrote. The store
  /// is keyed by runRef, but a reconnect that learns the round is over
  /// ([TrackEmpty]) knows the sessionId, not the runRef — this index turns
  /// "session B has no active turn" into "drop B's stored runRef", which is
  /// what clears the zombie card a killed process left (docs/design §4).
  final Map<String, String> _sessionRunRef = {};

  @override
  String? build() => null;

  /// The page's focus signal: the session it opened, the host it runs on, and
  /// the page's title (for the card). Local hosts (PROOT, not relay) skip —
  /// they have no `liveActivity/track`; the local engine's own events feed
  /// the card. Returns the runRef tracked (null: no round to track).
  Future<String?> trackFocus(PetFocus focus) async {
    if (focus.host.isLocal) return null;
    final client = ref.read(activeConnectionProvider).value?.client;
    final carrier = client?.carrier;
    // A local carrier (the PROOT engine) has no `liveActivity/track`.
    if (carrier == null || !carrier.allowsEndpoint('liveActivity/track')) return null;
    final account = ref.read(relayAccountProvider).value;
    final accountKey = account?.user?.id;
    final channel = ref.read(notifyChannelProvider);
    final title = focus.title ?? '';
    final hostEncode = focus.host.encode();
    final sessionId = focus.sessionId;

    final generation = ++_generation;
    // The §4.2 still-on-B guard: the answer is only honored if the page is
    // still on the same session, same host, and the client it answered on is
    // still the active one. A switch to C, a disconnect, or a late answer all
    // drop it.
    bool isCurrent() =>
        generation == _generation &&
        ref.mounted &&
        identical(client, ref.read(activeConnectionProvider).value?.client);

    Object? value;
    try {
      final result = await carrier.call('liveActivity/track', {'sessionId': sessionId});
      value = await _unwrap(result, carrier, sessionId);
      if (value == null) return null;
    } on Object {
      // A carrier refusal (a Host that does not implement the interface) is
      // a skip, not an error: the page falls back to its own events.
      return null;
    }
    if (!isCurrent()) return null;
    final parsed = parseTrack(value);
    // The Host says the round is over (no active turn): a killed process may
    // have left a still-running card in the store. Drop it. With the in-memory
    // session→runRef index, a direct `removeRunRef`; after a cold start that
    // index is empty, so fall back to the native key — drop this session's
    // non-terminal records, leave a terminal card in its result window. A
    // query *failure* (TrackError) does not clear: we do not know the round's
    // fate.
    if (parsed is! TrackActive) {
      // No active round (TURN_NOT_ACTIVE). A foreground reconnect confirming
      // that means the session's card is done — clear every mapping of that
      // session, terminal included. With the in-memory index, drop the
      // remembered runRef directly; after a cold start the index is empty, so
      // fall back to the native (host, sessionId) clear (iOS L8 equivalent).
      final gone = _sessionRunRef.remove(sessionId);
      if (gone != null && gone == state) state = null;
      if (gone != null) {
        unawaited(channel.removeRunRef(gone));
      } else {
        unawaited(channel.clearSessionRunRefs(hostEncode, sessionId));
      }
      if (ref.exists(petRunsProvider)) {
        ref.read(petRunsProvider.notifier).refresh(host: focus.host);
      }
      return null;
    }
    // The §4.2 card-switch rule: a terminal round (done/failed/stopped/ended)
    // is not "active" for the card — a browse of its history keeps the
    // tracked A. Only running / waiting_approval / waiting_input swap.
    if (!decideCardSwitch(candidate: parsed, stillOnB: isCurrent())) return null;
    await channel.putRunRef(
      runRef: parsed.snapshot.runRef,
      account: accountKey ?? '',
      host: hostEncode,
      sessionId: sessionId,
      title: title,
      expiresAt: DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
      revision: parsed.snapshot.revision,
      state: parsed.snapshot.state,
      sinceMs: parsed.snapshot.sinceMs,
    );
    _sessionRunRef[sessionId] = parsed.snapshot.runRef;
    state = parsed.snapshot.runRef;
    return state;
  }

  /// Drop the tracked round's mapping (the session ended, the person
  /// untracked it, or the account signed out). [runRef] is the key; a null or
  /// empty runRef drops whatever the controller currently tracks.
  Future<void> stop({String? runRef}) async {
    final key = (runRef == null || runRef.isEmpty) ? state : runRef;
    if (key == null) return;
    _generation++;
    await ref.read(notifyChannelProvider).removeRunRef(key);
    if (key == state) state = null;
  }

  /// The Host may answer either endpoint: `liveActivity/track` (the new,
  /// all-harness interface) or `managedAgent/trackLiveActivity` (the old
  /// managed-agent-only interface, kept for old Hosts). Unwrap the `RpcOk`
  /// value, or on a `METHOD_NOT_ALLOWED` from the new endpoint, try the old
  /// one.
  ///
  /// `null` means "skip, do not clear" (a query failure: no fallback, the Host
  /// supports neither, or a real transport timeout). The caller keeps the
  /// tracked card A — the round's fate is unknown. An empty `{state: ''}` map
  /// means the Host *answered* "no active round" (a `TURN_NOT_ACTIVE`); only
  /// that is a `TrackEmpty` and only that clears a zombie card.
  Future<Object?> _unwrap(RpcResult result, DshCarrier carrier, String sessionId) async {
    if (result is RpcOk) return result.value;
    final error = (result as RpcError).error;
    if (error.code == 'METHOD_NOT_ALLOWED' && carrier.allowsEndpoint('managedAgent/trackLiveActivity')) {
      final fallback = await carrier.call('managedAgent/trackLiveActivity', {'sessionId': sessionId});
      if (fallback is RpcOk) return fallback.value;
      // The old endpoint answered. MANAGED_TURN_NOT_ACTIVE is a real "no
      // round" signal (clear the zombie card); METHOD_NOT_ALLOWED means the
      // Host supports neither endpoint (skip — the round's fate is unknown).
      final fallbackError = (fallback as RpcError).error;
      if (fallbackError.code == 'MANAGED_TURN_NOT_ACTIVE' || fallbackError.code == 'TURN_NOT_ACTIVE') {
        return const <String, Object?>{'state': ''};
      }
      return null;
    }
    // Recognize the no-active-turn code so parseTrack sees an empty state.
    if (error.code == 'TURN_NOT_ACTIVE' || error.code == 'MANAGED_TURN_NOT_ACTIVE') {
      return const <String, Object?>{'state': ''};
    }
    // Any other error (transport, timeout, a real Host failure): skip — the
    // card keeps the tracked round A. Do not fake a no-active-turn answer.
    return null;
  }
}

final liveActivityTrackProvider =
    NotifierProvider<LiveActivityTrackController, String?>(LiveActivityTrackController.new);
