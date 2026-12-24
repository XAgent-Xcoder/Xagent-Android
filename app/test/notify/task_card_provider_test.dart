// The task-card provider chain: petSignalsProvider + taskOutcomesProvider →
// taskCardOwnerProvider → LivePush.taskCard. The pet mood (liveActivityOf) is
// untouched — this is a parallel card source the Kotlin renderer consumes.
//
// Pure Riverpod logic, no widget binding, no real engine. The providers are
// overridden at their real identifiers so the production wiring is what's
// under test. The one new stateful thing the provider adds over the pure
// reducer is holding the sticky owner across reads, so the signals and the
// outcomes are mutable overrides read twice in one container.

import 'package:dsh_app/notify/chat_alerts.dart' show TurnOutcome;
import 'package:dsh_app/notify/notify_channel.dart' show LivePush;
import 'package:dsh_app/notify/task_card.dart' show TaskCard, TaskState;
import 'package:dsh_app/pets/pet_mood.dart' show PetActivity, PetFocus, PetPending, PetRun, PetSignals;
import 'package:dsh_app/pets/pet_signals.dart' show petClockProvider, petSignalsProvider;
import 'package:dsh_app/state/hosts_state.dart' show HostRef;
import 'package:dsh_app/state/live_activity_state.dart'
    show localEngineDeadProvider, taskCardOwnerProvider, taskOutcomesProvider;
import 'package:dsh_client/dsh_client.dart' show TurnEndReason;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _h = HostRef.local;
final _t = DateTime.fromMillisecondsSinceEpoch(0);

PetRun _run(String id, {String? title}) => PetRun(_h, id, since: _t, title: title);
PetFocus _focus(String id, {PetActivity activity = PetActivity.working}) =>
    PetFocus(host: _h, sessionId: id, title: 'T', activity: activity);
TurnOutcome _done() => TurnOutcome(seq: 1, reason: TurnEndReason('completed'), turn: 1);

class _Signals extends Notifier<PetSignals> {
  @override
  PetSignals build() => PetSignals(lastInteraction: _t);
  void set(PetSignals next) => state = next;
}
final _signalsProvider = NotifierProvider<_Signals, PetSignals>(_Signals.new);

ProviderContainer _container({bool localEngineDead = false}) {
  final c = ProviderContainer(overrides: [
    petSignalsProvider.overrideWith((ref) => ref.watch(_signalsProvider)),
    // The engine is alive in the default bed: the real provider watches the
    // whole runtime bridge, which dies in a bare test container. The dead-engine
    // tests override it to true.
    localEngineDeadProvider.overrideWithValue(localEngineDead),
  ]);
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('a running focus with a live run adopts the target', () {
    final c = _container();
    c.read(_signalsProvider.notifier).set(
      PetSignals(runs: [_run('s1')], focus: _focus('s1'), lastInteraction: _t),
    );
    final owner = c.read(taskCardOwnerProvider);
    expect(owner.card?.sessionId, 's1');
    expect(owner.card?.state, TaskState.running);
    expect(owner.card?.host, _h.encode());
    expect(owner.card?.since, _t, reason: 'a running card counts from the run start');
  });

  test('no signals produce an empty owner', () {
    final c = _container();
    c.read(_signalsProvider.notifier).set(PetSignals(lastInteraction: _t));
    final owner = c.read(taskCardOwnerProvider);
    expect(owner.card, isNull);
  });

  test('the card settles on the real result once the run is gone (sticky)', () {
    final c = _container();
    c.read(_signalsProvider.notifier).set(
      PetSignals(runs: [_run('s1')], focus: _focus('s1'), lastInteraction: _t),
    );
    final o1 = c.read(taskCardOwnerProvider);
    expect(o1.card?.state, TaskState.running);
    expect(o1.card?.sessionId, 's1');

    // The run ends, the real result is recorded, focus goes idle. The sticky
    // target must stay on s1 and show the real outcome — not drop the card,
    // not repaint it running.
    c.read(taskOutcomesProvider.notifier).record('s1', _done());
    c.read(_signalsProvider.notifier).set(
      PetSignals(focus: _focus('s1', activity: PetActivity.none), lastInteraction: _t),
    );
    final o2 = c.read(taskCardOwnerProvider);
    expect(o2.card?.sessionId, 's1');
    expect(o2.card?.state, TaskState.done);
    expect(o2.card?.since, isNull, reason: 'a terminal card carries no timer');
  });

  test('an approval on the target shows waiting, not running', () {
    final c = _container();
    c.read(_signalsProvider.notifier).set(
      PetSignals(
        runs: [_run('s1')],
        pending: [PetPending(host: _h, sessionId: 's1', key: 'k')],
        focus: _focus('s1'),
        lastInteraction: _t,
      ),
    );
    final owner = c.read(taskCardOwnerProvider);
    expect(owner.card?.state, TaskState.waitingApproval);
    expect(owner.card?.eventId, 'k');
  });

  test('LivePush.toMap carries taskCard when set', () {
    const card = TaskCard(state: TaskState.running, host: 'local', sessionId: 's1', chip: '运行中', publicText: 'P');
    final push = LivePush(enabled: true, taskCard: card);
    final m = push.toMap();
    expect(m['taskCard'], isNotNull);
    expect((m['taskCard'] as Map)['state'], 'running');
    expect((m['taskCard'] as Map)['sessionId'], 's1');
  });

  test('a dead local engine converges the tracked local round to ended, not stuck running', () {
    // The engine stops while a local round was running (spec §5 case 8). No run
    // remains, no outcome was recorded (the engine died, no turn-end event), no
    // pending request. The sticky target must not keep an old running card
    // forever — it converges to `ended` via `endedUnknown`, never a fake done.
    final c = _container(localEngineDead: true);

    c.read(_signalsProvider.notifier).set(
      PetSignals(runs: [_run('s1')], focus: _focus('s1'), lastInteraction: _t),
    );
    expect(c.read(taskCardOwnerProvider).card?.state, TaskState.running);

    // Engine stops: the local run is gone, the chat page drops to idle.
    c.read(_signalsProvider.notifier).set(
      PetSignals(focus: _focus('s1', activity: PetActivity.none), lastInteraction: _t),
    );
    final owner = c.read(taskCardOwnerProvider);
    expect(owner.card?.sessionId, 's1');
    expect(owner.card?.state, TaskState.ended, reason: 'a dead local engine yields ended, not a stuck running card');
    expect(owner.card?.since, isNull, reason: 'a terminal card carries no timer');
  });

  test('a dead local engine does not converge a tracked remote round', () {
    // The same dead local connection, but the sticky target is a remote host:
    // the remote round is unaffected by the on-device engine dying. The run
    // is still on the remote host's list, so the card keeps counting.
    final c = _container(localEngineDead: true);
    const remote = HostRef.ssh('lab');
    c.read(_signalsProvider.notifier).set(
      PetSignals(
        runs: [PetRun(remote, 's1', since: _t)],
        focus: PetFocus(host: remote, sessionId: 's1', title: 'T', activity: PetActivity.working),
        lastInteraction: _t,
      ),
    );
    final owner = c.read(taskCardOwnerProvider);
    expect(owner.card?.sessionId, 's1');
    expect(owner.card?.state, TaskState.running, reason: 'a remote round is unaffected by the local engine dying');
  });

  test('a dead local engine does not mint an ended card for a session that never ran', () {
    // The inverse boundary of the dead-engine rule: `endedUnknown` only
    // converges a round the card already tracks. A page that sits on a local
    // session which never started a round (no run, no outcome, no request) must
    // not be turned into a "已结束" card by the engine being dead.
    final c = _container(localEngineDead: true);
    c.read(_signalsProvider.notifier).set(
      PetSignals(focus: _focus('s1', activity: PetActivity.none), lastInteraction: _t),
    );
    expect(c.read(taskCardOwnerProvider).card, isNull);
  });

  test('a live local engine does not mark a tracked local round ended', () {
    // The inverse: the engine is up, but the tracked local session lost its run
    // with no outcome and no pending request. That is a signal gap the engine
    // will fill (the host reports the status), not a confirmed death: no card
    // is minted from `endedUnknown`, and no sticky card is repainted.
    final c = _container();
    c.read(_signalsProvider.notifier).set(
      PetSignals(focus: _focus('s1', activity: PetActivity.none), lastInteraction: _t),
    );
    expect(c.read(taskCardOwnerProvider).card, isNull);
  });

  testWidgets('an orphaned running card expires automatically after 1 hour with no new signals', (tester) async {
    final start = DateTime(2026, 12, 23, 12);
    var elapsed = Duration.zero;
    final c = ProviderContainer(overrides: [
      petSignalsProvider.overrideWith((ref) => ref.watch(_signalsProvider)),
      localEngineDeadProvider.overrideWithValue(false),
      petClockProvider.overrideWithValue(() => start.add(elapsed)),
    ]);
    addTearDown(c.dispose);

    // Adopt s1 as running, then drop its run while focus moves to an idle s2
    // (signal gap: no run, no pending, no outcome, not viewing s1).
    c.read(_signalsProvider.notifier).set(
      PetSignals(runs: [_run('s1')], focus: _focus('s1'), lastInteraction: start),
    );
    expect(c.read(taskCardOwnerProvider).card?.state, TaskState.running);

    c.read(_signalsProvider.notifier).set(
      PetSignals(focus: _focus('s2', activity: PetActivity.none), lastInteraction: start),
    );
    expect(c.read(taskCardOwnerProvider).card?.state, TaskState.running);

    // Just before 1 hour: still held across the signal gap.
    elapsed = const Duration(minutes: 59);
    await tester.pump(const Duration(minutes: 59));
    expect(c.read(taskCardOwnerProvider).card?.state, TaskState.running);

    // Past 1 hour with zero external signals: the one-shot timer fires and clears the card.
    elapsed = const Duration(minutes: 61);
    await tester.pump(const Duration(minutes: 2));
    expect(c.read(taskCardOwnerProvider).card, isNull);
  });
}
