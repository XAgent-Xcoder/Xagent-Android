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
import 'package:dsh_app/pets/pet_signals.dart' show petSignalsProvider;
import 'package:dsh_app/state/hosts_state.dart' show HostRef;
import 'package:dsh_app/state/live_activity_state.dart' show TaskOutcomesController, taskCardOwnerProvider, taskOutcomesProvider;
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

ProviderContainer _container() {
  final c = ProviderContainer(overrides: [
    petSignalsProvider.overrideWith((ref) => ref.watch(_signalsProvider)),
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
}
