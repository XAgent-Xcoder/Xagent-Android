// The 7-state task card (spec §3): one per account+host+session+turn.
//
// This is a parallel source to the pet's mood: the pet keeps its four-word
// mood (live_activity.dart), and the task card names the real state of the
// round it tracks. The Kotlin renderer (plan 2) and remote tracking (plan 3)
// build on the `TaskState`/`TaskCard`/`reduceTaskCard` triple defined here.
//
// Pure and synchronous. No `Future`, no I/O, no Riverpod.

import 'package:flutter/foundation.dart';

import '../pets/pet_mood.dart' show PetPending;
import 'chat_alerts.dart' show AlertKind, TurnOutcome;

/// The seven real states a round passes through (spec §3 table).
enum TaskState {
  running,
  waitingApproval,
  waitingInput,
  done,
  failed,
  stopped,
  ended,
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
