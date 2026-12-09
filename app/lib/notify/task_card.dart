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
  const TaskCardOwner({this.card, this.turn, this.born});

  final TaskCard? card;
  final String? turn;

  /// When this tracked card was first adopted (wall clock). An owner the
  /// round has been in a signal gap since is expired by [born], not by
  /// `card.since`: a remote running card built from the page's focus has no
  /// host run and therefore `since == null`, which would defeat a since-based
  /// window forever. Carried across a sticky owner that returns unchanged.
  final DateTime? born;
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
  /// The person is looking at the chat page of a session, foreground
  /// (docs/design pets §2.7 `viewed`): the page is live evidence for the
  /// session on screen.
  bool viewed = false,
  DateTime? now,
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

  // The mirror of the just-sent guard: the page reports the tracked session
  // *stopped* (a non-running focus on it), the host has no run for it, and no
  // request waits on it — positive evidence the round has ended. A result may
  // still be out (the page was not on screen to capture the alert, or the round
  // ended in a signal gap). Without this it reads as `null` and the signal-gap
  // branch below keeps a stuck `running` card the native store rebuilds for an
  // hour (bugs 2 & 3); with it the card is `ended`, terminal, bounded by the
  // 1-hour window and dismissible on view (L8).
  final pageStopped = focus != null && !focus.running && focus.isOf(targetHost, targetSession);

  // A live run supersedes any outcome of the same session, so a late done for
  // round A cannot repaint the running card for round B. The card's turn key
  // then re-derives from the running session on the next call.
  final effective = running ? null : outcome;

  final state = taskStateOf(
    running: running,
    pending: openReq,
    outcome: effective,
    endedUnknown: endedUnknown || (pageStopped && myRun == null && openReq == null),
  );
  if (state == null) {
    // Signal gap: the tracked round is idle but no terminal arrived. The card
    // persists — backgrounding, lock screen, and brief signal absence do not
    // untrack (spec §1).
    final last = owner.card;
    if (last != null && last.host == targetHost.encode() && last.sessionId == targetSession) {
      // L8 (iOS 台账): the person is on screen, looking at exactly this
      // session, and the tracked card is *terminal* — the app shows that
      // result inline in the chat, so the island repeats it. Discard a
      // terminal card only: looking at a running card keeps the round visible
      // (iOS L8 semantics — 「非终态（还在跑）的卡不动」).
      if (viewed && focus != null && focus.isOf(targetHost, targetSession) && last.state.isTerminal) {
        return const TaskCardOwner();
      }
      // L7 (iOS 台账, Android 有界化): a running card that never saw a
      // terminal — backgrounded mid-turn, a process kill, a drop with no
      // follow reconnect — sticks otherwise. iOS leans on the system's 4-hour
      // cap; Android bounds it here to the same 1-hour result window a
      // terminal card gets: after an hour with no run, no request, no result,
      // no signal, the running card is stale, not a task. Expire by the
      // OWNER's birth (now), not `last.since`: a remote running card built
      // from the page's focus has no host run and therefore `since == null`,
      // which would defeat a since-based window forever.
      if (last.state == TaskState.running && now != null &&
          now.difference(owner.born ?? now) >= const Duration(hours: 1)) {
        return const TaskCardOwner();
      }
      return owner;
    }
    return const TaskCardOwner();
  }

  // The card's state is terminal and the person is looking at exactly this
  // session: the app shows the result inline — the island would only repeat
  // it (L8). Discard on the way out, not just in the signal-gap branch above,
  // where a directly-derived terminal (a pending outcome, a redelivered
  // result) is built fresh and would never hit that branch's sticky check.
  if (state.isTerminal && viewed && focus != null && focus.isOf(targetHost, targetSession)) {
    return const TaskCardOwner();
  }

  final turnKey = effective?.turn?.toString() ?? 'live:$targetSession';
  return TaskCardOwner(
    turn: turnKey,
    // A fresh adoption stamps its birth; a card that already exists (the
    // sticky return path, or a re-derivation of the same round) keeps it —
    // the birth is the L7 orphan window's clock.
    born: owner.card != null ? (owner.born ?? now) : now,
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
