// The 7-state task card (spec §3): one per account+host+session+turn.
//
// This is a parallel source to the pet's mood: the pet keeps its four-word
// mood (live_activity.dart), and the task card names the real state of the
// round it tracks. The Kotlin renderer (plan 2) and remote tracking (plan 3)
// build on the `TaskState`/`TaskCard`/`reduceTaskCard` triple defined here.
//
// Pure and synchronous. No `Future`, no I/O, no Riverpod.

import 'package:flutter/foundation.dart';

import '../pets/pet_mood.dart' show PetFocus, PetPending, PetRun;
import '../state/hosts_state.dart' show HostRef;
import 'chat_alerts.dart' show AlertKind, TurnOutcome;

/// The seven real states a round passes through (spec §3 table).
enum TaskState {
  running,
  waitingApproval,
  waitingInput,
  done,
  failed,
  stopped,
  ended;

  /// done | failed | stopped | ended — no timer, terminal window applies.
  bool get isTerminal => this == TaskState.done || this == TaskState.failed || this == TaskState.stopped || this == TaskState.ended;
}

/// The card the renderer shows. Equal cards are not re-rendered.
///
/// [host] is the encoded host identity (e.g. `ssh:lab`, the companion local
/// host key) — the same string `PetTarget.toMap()` produces. [source] is the
/// display-only harness name (dsh / claude-code / codex) and [turn] is the
/// remote `runRef` or the local recoverable turn id: neither affects routing.
@immutable
class TaskCard {
  const TaskCard({
    required this.state,
    required this.host,
    required this.sessionId,
    this.title = '',
    this.chip = '',
    this.publicText = '',
    this.since,
    this.eventId,
    this.source,
    this.turn,
  });

  final TaskState state;

  /// The encoded host the conversation runs on.
  final String host;

  /// The session id on that host.
  final String sessionId;

  /// The conversation's title, masked, for the card's headline.
  final String title;

  /// The chip / island's short word.
  final String chip;

  /// The lock screen's line when it hides sensitive content.
  final String publicText;

  /// When the round started: the chip counts up from it. Null while terminal.
  final DateTime? since;

  /// The request the card waits on (approval or question), if any.
  final String? eventId;

  /// Display-only harness name. Routing never depends on it.
  final String? source;

  /// The remote `runRef` or local recoverable turn id: a late event for a
  /// superseded [turn] cannot repaint the card.
  final String? turn;

  /// done | failed | stopped | ended — no timer, terminal window applies.
  bool get isTerminal =>
      state == TaskState.done ||
      state == TaskState.failed ||
      state == TaskState.stopped ||
      state == TaskState.ended;

  /// The wire shape `LiveContent.fromMap` (plan 2) will parse.
  Map<String, Object?> toMap() => {
    'state': state.name,
    'host': host,
    'sessionId': sessionId,
    'title': title,
    'chip': chip,
    'publicText': publicText,
    'sinceMs': ?since?.millisecondsSinceEpoch,
    'eventId': ?eventId,
    'source': ?source,
    'turn': ?turn,
  };

  @override
  bool operator ==(Object other) =>
      other is TaskCard &&
      other.state == state &&
      other.host == host &&
      other.sessionId == sessionId &&
      other.title == title &&
      other.chip == chip &&
      other.publicText == publicText &&
      other.since == since &&
      other.eventId == eventId &&
      other.source == source &&
      other.turn == turn;

  @override
  int get hashCode =>
      Object.hash(state, host, sessionId, title, chip, publicText, since, eventId, source, turn);

  @override
  String toString() => 'TaskCard($state "$title" · $chip)';
}

/// Map one target's signals to its state (spec §3), or null: no card.
///
/// Precedence, first match wins: an open request (the round still waits on the
/// person), then the round's real result, then still-running, then a confirmed
/// end whose result is unknown (a network drop — never a fabricated done or
/// failed). A network drop itself must not mint a terminal: [endedUnknown] is
/// set by the caller only when it has seen the round stop but has no result.
TaskState? taskStateOf({
  required bool running,
  PetPending? pending,
  TurnOutcome? outcome,
  bool endedUnknown = false,
}) {
  if (pending != null) {
    return pending.question ? TaskState.waitingInput : TaskState.waitingApproval;
  }
  if (outcome != null) {
    return switch (outcome.kind) {
      AlertKind.done => TaskState.done,
      AlertKind.stopped => TaskState.stopped,
      _ => TaskState.failed,
    };
  }
  if (running) return TaskState.running;
  if (endedUnknown) return TaskState.ended;
  return null;
}

/// What the phone tracks: one [TaskCard] and the round it belongs to.
///
/// [turn] is the round identity (local turn id or remote runRef). The reducer
/// uses it to reject late terminal events from a superseded round: a `done`
/// for round A arrives after the phone opened round B, it must not repaint B
/// green (spec §5 case 5, Review Focus).
@immutable
class TaskCardOwner {
  const TaskCardOwner({this.card, this.turn});

  final TaskCard? card;
  final String? turn;
}

/// Evaluate the global signals against the current [owner], returning the
/// next owner.
///
/// Sticky-target rules (spec §1, §4.2):
///
/// - When there is no owner yet, the first running [focus] adopts it.
/// - A running [focus] on a *different* session transfers the main card.
/// - A non-running [focus] (the user looked at an idle chat) does **not**
///   abandon the tracked round.
/// - The owner's session keeps the card through terminals; a terminal outcome
///   sticks until the session's next run.
/// - A live run on the target supersedes any outcome of the same session: the
///   card goes back to running and the outcome is ignored.
/// - A same-title running session on another host never steals.
///
/// [sourceOf] is the display-only harness label (dsh / claude-code / codex).
/// [endedUnknown] is the caller's word for "I saw the round stop but have no
/// result yet" — it yields `ended`, never a fabricated `done`.
TaskCardOwner reduceTaskCard({
  required TaskCardOwner owner,
  required List<PetRun> runs,
  required List<PetPending> pending,
  PetFocus? focus,
  Map<String, TurnOutcome> outcomes = const {},
  required String Function(TaskState) chipOf,
  required String publicText,
  String? Function(HostRef, String)? sourceOf,
  bool endedUnknown = false,
}) {
  // Resolve the sticky target.
  HostRef? targetHost = owner.card != null ? HostRef.decode(owner.card!.host) : null;
  String? targetSession = owner.card?.sessionId;

  // A focus the phone opened is tracked for the whole session lifecycle, not
  // only while the page flags it running. The chat page's `s.running` lags the
  // host's own `SessionStatusEvent` (a remote session that was already running
  // when the phone opened it, a run surfaced by a subagent root, a turn that
  // has ended but a terminal outcome is not yet in), so the page alone can
  // never adopt the card — the island would fall back to the pet paw. The
  // host-level `runs` already knows this conversation, so adopt on it; the
  // pending and outcome signals carry the rest. An opened session that
  // neither runs on the host nor waits on a request nor has a result yields no
  // card: the 从未打开 boundary is the `focus != null` guard, not `running`.
  final focusKnown = focus != null && (focus.running || runs.any((r) => r.root == focus.sessionId && r.host == focus.host));
  if (focusKnown) {
    targetHost = focus.host;
    targetSession = focus.sessionId;
  }
  if (targetHost == null || targetSession == null) return const TaskCardOwner();

  // Signals scoped to the target session only.
  final myRun = runs.where((r) => r.host == targetHost && r.root == targetSession && !r.subagent).firstOrNull;
  final openReq = pending.where((p) => p.host == targetHost && p.sessionId == targetSession).firstOrNull;
  final outcome = outcomes[targetSession];
  // Running is a live host run OR the page reporting this session running. The
  // adoption gate already pinned the target to a running focus, so a just-sent
  // turn (page knows, host's list not yet propagated) must not drop to null.
  // `endedUnknown` supersedes that page flag: it is the caller's explicit "the
  // round has stopped, result unknown", so a stopped-but-unresolved round reads
  // as `ended`, never back to `running` on a stale page signal.
  final running =
      myRun != null ||
      (!endedUnknown && focus != null && focus.running && focus.isOf(targetHost, targetSession));

  // A live run supersedes any outcome of the same session, so a late done for
  // round A cannot repaint the running card for round B. The card's turn key
  // then re-derives from the running session on the next call.
  final effective = running ? null : outcome;

  final state = taskStateOf(running: running, pending: openReq, outcome: effective, endedUnknown: endedUnknown);
  if (state == null) {
    // Signal gap: the tracked round is idle but no terminal arrived. The card
    // persists — backgrounding, lock screen, and brief signal absence do not
    // untrack (spec §1).
    final last = owner.card;
    if (last != null && last.host == targetHost.encode() && last.sessionId == targetSession) {
      return owner;
    }
    return const TaskCardOwner();
  }

  final turnKey = effective?.turn?.toString() ?? 'live:$targetSession';
  return TaskCardOwner(
    turn: turnKey,
    card: TaskCard(
      state: state,
      host: targetHost.encode(),
      sessionId: targetSession,
      title: (myRun?.title ?? focus?.title ?? '').trim(),
      chip: chipOf(state),
      publicText: publicText,
      since: !state.isTerminal && myRun != null ? myRun.since : null,
      eventId: openReq?.key,
      source: sourceOf?.call(targetHost, targetSession),
      turn: turnKey,
    ),
  );
}
