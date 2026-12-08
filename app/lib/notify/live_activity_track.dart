// The `liveActivity/track` client (docs/design §4.2, Batch 4). The phone
// opens a remote DSH / Claude Code / Codex session and asks its Host for the
// round's live snapshot. The Host returns declassified control fields —
// `{runRef, state, revision, occurredAt, sinceMs, source}` — never a session
// id or title. The phone maps `runRef` to its own `host/sessionId/title` and
// persists it to `dsh_live` so an offline push can rebuild the card later.
//
// Pure and synchronous: [parseTrack] turns the wire map into a [TrackSnapshot]
// (or recognizes a no-active-turn error), and [decideCardSwitch] applies the
// §4.2 sticky rule. A thin controller reaches the carrier and writes the
// mapping via [NotifyChannel.putRunRef].

/// The wire error the Host returns when the session has no active turn.
/// `TURN_NOT_ACTIVE` is the new interface's code; the older
/// `managedAgent/trackLiveActivity` used `MANAGED_TURN_NOT_ACTIVE`.
const trackNoneCodes = {'TURN_NOT_ACTIVE', 'MANAGED_TURN_NOT_ACTIVE'};

/// One round snapshot the Host reports for a session. [runRef] identifies the
/// round; [revision] is the Host's monotonic counter. [state] is the 7-state
/// name the card renders from.
class TrackSnapshot {
  const TrackSnapshot({
    required this.runRef,
    required this.state,
    required this.revision,
    required this.occurredAt,
    this.sinceMs,
    this.source,
  });

  final String runRef;
  final String state;
  final int revision;
  final int occurredAt;
  final int? sinceMs;
  final String? source;
}

/// The outcome of one `liveActivity/track` call.
sealed class TrackResult {
  const TrackResult();
}

/// An active (or terminal, not yet ended) round the card can show.
class TrackActive extends TrackResult {
  const TrackActive(this.snapshot);

  final TrackSnapshot snapshot;
}

/// No active turn — a late result or an idle browse never steals the card.
class TrackEmpty extends TrackResult {
  const TrackEmpty();
}

/// The Host refused (no new interface and no fallback, or a real error). The
/// card keeps the tracked round A.
class TrackError extends TrackResult {
  const TrackError(this.code);

  final String code;
}

/// Parse one `liveActivity/track` response value into a [TrackResult]. A map
/// with a non-empty `state` and a `runRef` is an active round; a map (or null)
/// whose `state` is empty is a no-active-turn; anything else is an error.
TrackResult parseTrack(Object? value) {
  if (value is! Map) return const TrackEmpty();
  final runRef = value['runRef'];
  final state = value['state'];
  if (state is String && state.isNotEmpty && runRef is String && runRef.isNotEmpty) {
    return TrackActive(
      TrackSnapshot(
        runRef: runRef,
        state: state,
        revision: (value['revision'] as num?)?.toInt() ?? 0,
        occurredAt: (value['occurredAt'] as num?)?.toInt() ?? 0,
        sinceMs: (value['sinceMs'] as num?)?.toInt(),
        source: value['source'] as String?,
      ),
    );
  }
  // A map whose `state` is empty (or whose `runRef` is missing) is the
  // no-active-turn case: the Host answered, it just has nothing active.
  return const TrackEmpty();
}

/// Map a Host `rpc.error` code to a [TrackResult]. A recognized no-active-turn
/// code is a [TrackEmpty] (not an error); anything else is a [TrackError] the
/// card treats as "keep the tracked round".
TrackResult parseTrackError(String code) =>
    trackNoneCodes.contains(code) ? const TrackEmpty() : TrackError(code);

/// The §4.2 card-switch decision. The phone is tracking session A. The person
/// opens candidate session B and the Host answers with [candidate].
/// [stillOnB] says the person has not switched to C in the time it took B's
/// answer to arrive.
///
/// Returns `true` only when B has an **active turn** (running or waiting — a
/// terminal B is not active) AND the person is still on B when the answer
/// lands. Every other outcome keeps the current card A: a browse of idle
/// history (B has no round), a query failure, the person having switched to C
/// meanwhile, or a late answer of a B round that has just ended.
bool decideCardSwitch({required TrackResult candidate, required bool stillOnB}) {
  if (!stillOnB) return false;
  if (candidate is! TrackActive) return false;
  return candidate.snapshot.state == 'running' ||
      candidate.snapshot.state == 'waiting_approval' ||
      candidate.snapshot.state == 'waiting_input';
}
