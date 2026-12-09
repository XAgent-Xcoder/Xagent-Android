// The 7-state task card (lib/notify/task_card.dart): one card per
// account+host+session+turn. The pet keeps its own mood; this is a parallel
// source that the Kotlin renderer and remote tracking build on.
//
// Task 1 pins the value type and its wire shape; Task 2 the state mapping;
// Task 3 the sticky target ownership.

import 'package:dsh_app/notify/chat_alerts.dart' show TurnOutcome;
import 'package:dsh_app/notify/task_card.dart';
import 'package:dsh_app/pets/pet_mood.dart' show PetActivity, PetFocus, PetPending, PetRun;
import 'package:dsh_app/state/hosts_state.dart' show HostRef;
import 'package:dsh_client/dsh_client.dart' show TurnEndReason;
import 'package:flutter_test/flutter_test.dart';

const _h1 = HostRef.local;
const _h2 = HostRef.ssh('lab');
final _t = DateTime.fromMillisecondsSinceEpoch(1000);

PetRun _run(HostRef h, String id, {bool subagent = false}) => PetRun(h, id, subagent: subagent, since: _t);
PetPending _req(HostRef h, String id, {bool question = false}) => PetPending(host: h, sessionId: id, key: 'k', question: question);
PetFocus _focus(HostRef h, String id, {bool running = true}) =>
    PetFocus(host: h, sessionId: id, title: 'T', activity: running ? PetActivity.working : PetActivity.none);
TurnOutcome _outcome(String kind, int turn) => TurnOutcome(seq: 1, reason: TurnEndReason(kind), turn: turn);

String _chipName(TaskState s) => s.name;
const _pub = 'P';

void main() {
  test('TaskCard exposes the seven states and a terminal flag', () {
    expect(
      TaskState.values.map((s) => s.name),
      containsAll(['running', 'waitingApproval', 'waitingInput', 'done', 'failed', 'stopped', 'ended']),
    );
    expect(const TaskCard(state: TaskState.done, host: 'h', sessionId: 's').isTerminal, isTrue);
    expect(const TaskCard(state: TaskState.failed, host: 'h', sessionId: 's').isTerminal, isTrue);
    expect(const TaskCard(state: TaskState.stopped, host: 'h', sessionId: 's').isTerminal, isTrue);
    expect(const TaskCard(state: TaskState.ended, host: 'h', sessionId: 's').isTerminal, isTrue);
    expect(const TaskCard(state: TaskState.running, host: 'h', sessionId: 's').isTerminal, isFalse);
    expect(const TaskCard(state: TaskState.waitingInput, host: 'h', sessionId: 's').isTerminal, isFalse);
  });

  test('toMap carries state, identity, copy, the request id and the turn id', () {
    final card = TaskCard(
      state: TaskState.waitingApproval,
      host: 'ssh:myhost',
      sessionId: 'sess-1',
      title: '我的会话',
      chip: '待审批',
      publicText: 'Xagent 有任务在跑',
      eventId: 'evt-9',
      source: 'claude-code',
      turn: 'runRef-7',
    );
    final m = card.toMap();
    expect(m['state'], 'waitingApproval');
    expect(m['host'], 'ssh:myhost');
    expect(m['sessionId'], 'sess-1');
    expect(m['chip'], '待审批');
    expect(m['publicText'], 'Xagent 有任务在跑');
    expect(m['eventId'], 'evt-9');
    expect(m['source'], 'claude-code');
    expect(m['turn'], 'runRef-7');
    expect(m['sinceMs'], isNull);
    expect(m['title'], '我的会话');
  });

  test('a card with a start moment carries sinceMs', () {
    final since = DateTime.fromMillisecondsSinceEpoch(1234);
    final card = TaskCard(state: TaskState.running, host: 'h', sessionId: 's', since: since);
    expect(card.toMap()['sinceMs'], 1234);
  });

  test('equal cards compare equal and hash equal', () {
    const a = TaskCard(state: TaskState.running, host: 'h', sessionId: 's');
    const b = TaskCard(state: TaskState.running, host: 'h', sessionId: 's');
    expect(a, equals(b));
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(equals(TaskCard(state: TaskState.done, host: 'h', sessionId: 's'))));
  });

  group('taskStateOf precedence', () {
    test('an open approval beats a stale terminal outcome', () {
      expect(taskStateOf(running: false, pending: _req(_h1, 's', question: false), outcome: _outcome('completed', 1)), TaskState.waitingApproval);
    });

    test('an open question maps to waitingInput', () {
      expect(taskStateOf(running: false, pending: _req(_h1, 's', question: true)), TaskState.waitingInput);
    });

    test('a terminal outcome wins when no request is open', () {
      expect(taskStateOf(running: false, outcome: _outcome('completed', 1)), TaskState.done);
      expect(taskStateOf(running: false, outcome: _outcome('aborted', 1)), TaskState.stopped);
      expect(taskStateOf(running: false, outcome: _outcome('error', 1)), TaskState.failed);
    });

    test('max-tokens is shown as done, not failed (spec §4.1)', () {
      expect(taskStateOf(running: false, outcome: _outcome('max-tokens', 1)), TaskState.done);
    });

    test('a network drop with no result is ended, never a fake done', () {
      expect(taskStateOf(running: false, endedUnknown: true), TaskState.ended);
    });

    test('running with nothing else is running', () {
      expect(taskStateOf(running: true), TaskState.running);
    });

    test('nothing at all is no card', () {
      expect(taskStateOf(running: false), isNull);
    });
  });

  group('reduceTaskCard sticky target', () {
    TaskCardOwner step(
      TaskCardOwner owner, {
      List<PetRun> runs = const [],
      List<PetPending> pending = const [],
      PetFocus? focus,
      Map<String, TurnOutcome> outcomes = const {},
      bool endedUnknown = false,
      String? Function(HostRef, String)? sourceOf,
      bool viewed = false,
      DateTime? now,
    }) =>
        reduceTaskCard(
          owner: owner,
          runs: runs,
          pending: pending,
          focus: focus,
          outcomes: outcomes,
          chipOf: _chipName,
          publicText: _pub,
          sourceOf: sourceOf,
          endedUnknown: endedUnknown,
          viewed: viewed,
          now: now,
        );

    test('adopts a running focus when there is no owner yet', () {
      final o = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      expect(o.card?.sessionId, 's1');
      expect(o.card?.state, TaskState.running);
      expect(o.card?.host, _h1.encode());
      expect(o.card?.chip, 'running');
    });

    test('adopts a session the phone opened that the host reports running, even when the page has not flagged it (spec §1 本机 DSH 同样卡片)', () {
      // The page transcript lags (or the run is the host's, seen by the pet's
      // clock already): the card must adopt on the host-level run, not only on
      // the page-level focus.running — else the island shows the pet paw, not
      // the brand X, for a running session the phone opened.
      final o = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1', running: false));
      expect(o.card?.sessionId, 's1');
      expect(o.card?.state, TaskState.running);
      expect(o.card?.host, _h1.encode());
    });

    test('an opened-but-idle session the host does not run never adopts (the 从未打开 boundary is preserved)', () {
      // No host run for the focused session: the page's idle focus must not
      // mint a card on its own, and a host run elsewhere (never opened here)
      // must not adopt either.
      final o = step(const TaskCardOwner(), runs: [_run(_h1, 'other')], focus: _focus(_h1, 's1', running: false));
      expect(o.card, isNull);
      final o2 = step(const TaskCardOwner(), focus: _focus(_h1, 's1', running: false));
      expect(o2.card, isNull);
    });

    test('transfers to another running session when the phone switches (spec §1)', () {
      final o1 = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      final o2 = step(o1, runs: [_run(_h1, 's1'), _run(_h1, 's2')], focus: _focus(_h1, 's2'));
      expect(o2.card?.sessionId, 's2');
      expect(o2.card?.state, TaskState.running);
    });

    test('stays on the owner when the user looks at an idle chat (spec §1)', () {
      final o1 = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      final o2 = step(o1, focus: _focus(_h1, 'idle', running: false));
      expect(o2.card?.sessionId, 's1', reason: 'a non-running focus must not abandon the tracked round');
    });

    test('a live run supersedes a stale terminal of the same session (Review Focus)', () {
      final o1 = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      // round A's done arrives while round B is already running
      final o2 = step(
        o1,
        runs: [_run(_h1, 's1')],
        focus: _focus(_h1, 's1'),
        outcomes: {'s1': _outcome('completed', 1)},
      );
      expect(o2.card?.state, TaskState.running, reason: 'the late done for round A must not repaint running round B');
    });

    test('a terminal outcome sticks once the run is gone', () {
      final o1 = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      final o2 = step(o1, outcomes: {'s1': _outcome('completed', 1)});
      expect(o2.card?.sessionId, 's1');
      expect(o2.card?.state, TaskState.done);
      expect(o2.card?.since, isNull, reason: 'terminal cards carry no timer');
      // and it stays done
      final o3 = step(o2, outcomes: {'s1': _outcome('completed', 1)});
      expect(o3.card?.state, TaskState.done);
    });

    test('an open approval on the target wins over a running turn', () {
      final o = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], pending: [_req(_h1, 's1')], focus: _focus(_h1, 's1'));
      expect(o.card?.state, TaskState.waitingApproval);
      expect(o.card?.eventId, 'k');
      expect(o.card?.isTerminal, isFalse);
    });

    test('a same-title running session on another host never steals (Review Focus)', () {
      final o = step(
        const TaskCardOwner(),
        runs: [_run(_h1, 'sX'), _run(_h2, 'sX')],
        focus: _focus(_h1, 'sX'),
      );
      expect(o.card?.host, _h1.encode());
    });

    test('source is display-only metadata carried through to the card', () {
      final o = step(
        const TaskCardOwner(),
        runs: [_run(_h1, 's1')],
        focus: _focus(_h1, 's1'),
        sourceOf: (h, id) => 'claude-code',
      );
      expect(o.card?.source, 'claude-code');
      expect(o.card?.sessionId, 's1');
    });

    test('a confirmed end with no result and no run is ended', () {
      final o = step(const TaskCardOwner(), focus: _focus(_h1, 's1'), endedUnknown: true);
      expect(o.card?.state, TaskState.ended);
    });

    test('L8: a terminal card is discarded the moment the person views its session (iOS ledger L8)', () {
      // The round ran, then the outcome landed with the focus now idle: the
      // card is done. The user is foregrounded on exactly that session: the
      // chat shows the result inline, the island only repeats it.
      final o1 = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      final o2 = step(o1, outcomes: {'s1': _outcome('completed', 1)}, focus: _focus(_h1, 's1', running: false));
      expect(o2.card?.state, TaskState.done);
      final o3 = step(o2, outcomes: {'s1': _outcome('completed', 1)}, viewed: true, focus: _focus(_h1, 's1', running: false));
      expect(o3.card, isNull, reason: 'viewing the finished session inline dismisses the card');
    });

    test('L8 boundary: viewing a different idle session keeps the terminal card of another', () {
      // A running card on s1, its done outcome landed. The user looks at a
      // *different idle* session: spec §1 says a non-running focus does not
      // abandon the tracked round, and L8's viewed rule must not discard a
      // terminal card of a session the person is not looking at.
      final o1 = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      final o2 = step(o1, outcomes: {'s1': _outcome('completed', 1)}, focus: _focus(_h1, 's1', running: false));
      expect(o2.card?.state, TaskState.done);
      final o3 = step(
        o2,
        outcomes: {'s1': _outcome('completed', 1)},
        viewed: true,
        focus: _focus(_h1, 'other', running: false),
      );
      expect(o3.card?.sessionId, 's1', reason: 'a non-running focus must not abandon the tracked round');
      expect(o3.card?.state, TaskState.done);
    });

    test('L8 boundary: viewing a running session does not dismiss its card', () {
      final o = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      expect(o.card?.state, TaskState.running);
      final o2 = step(o, runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'), viewed: true);
      expect(o2.card?.state, TaskState.running, reason: 'looking at a running card must not hide the running round');
    });

    test('L7: a running orphan card expires after the 1-hour result window', () {
      // The app was backgrounded mid-turn; the connection dropped and no
      // terminal ever landed. The run is gone (no host signal), but the card
      // still says running. Adopted with a known birth (now), it sticks under
      // an hour (a signal gap is not a dead task); after one it is discarded.
      final o = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'), now: _t);
      expect(o.card?.state, TaskState.running);
      expect(o.born, _t);
      final o2 = step(o, now: _t.add(const Duration(minutes: 59)));
      expect(o2.card?.state, TaskState.running, reason: 'a 59-minute signal gap keeps the card');
      final o3 = step(o, now: _t.add(const Duration(minutes: 61)));
      expect(o3.card, isNull, reason: 'after an hour with no signal the running orphan is stale');
    });

    test('L7 boundary: a fresh orphan keeps the running card', () {
      final o = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      final o2 = step(o, now: _t.add(const Duration(seconds: 10)));
      expect(o2.card?.state, TaskState.running);
    });

    // ── The stuck-running card (bugs 2 & 3) ───────────────────────────────
    // The round runs on the tracked session, then the page reports it stopped
    // (focus non-running) but the host's run list already dropped it and no
    // terminal outcome landed (the page was not on screen to capture the
    // done/failed alert, or the round ended in a signal gap). The card must
    // become `ended` (a terminal, bound by the 1-hour result window) — never
    // a stuck `running` that the native store keeps rebuilding for an hour.

    test('a tracked session the page reports stopped, with no run and no outcome, is ended not stuck running (bug 3)', () {
      final o1 = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      expect(o1.card?.state, TaskState.running);
      // The page now reports the session stopped; the host run is gone.
      final o2 = step(o1, focus: _focus(_h1, 's1', running: false));
      expect(o2.card?.state, TaskState.ended, reason: 'a stopped tracked session without a result is ended, never a stuck running');
      expect(o2.card?.isTerminal, isTrue);
    });

    test('viewing the ended session dismisses the card so the native store clears (bug 2)', () {
      final o1 = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      final o2 = step(o1, focus: _focus(_h1, 's1', running: false));
      expect(o2.card?.state, TaskState.ended);
      // The person is foregrounded on exactly that session: the app shows the
      // result inline, so the island only repeats it. The card drops, which is
      // what triggers the native clearSessionRunRefs (previous card != null,
      // next card == null).
      final o3 = step(o2, viewed: true, focus: _focus(_h1, 's1', running: false));
      expect(o3.card, isNull, reason: 'viewing the ended session inline dismisses the card');
    });

    test('a live host run on the stopped session supersedes the ended (still running on the host)', () {
      final o1 = step(const TaskCardOwner(), runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1'));
      // The host still lists the run, but the page lags and reports it stopped:
      // the host run wins, the card stays running (it truly is).
      final o2 = step(o1, runs: [_run(_h1, 's1')], focus: _focus(_h1, 's1', running: false));
      expect(o2.card?.state, TaskState.running, reason: 'a live host run supersedes a stale stopped page signal');
    });
  });
}
