// The two-island fight: Android pushes the 7-state task card (brand X) and the
// native phone control, while a legacy 4-state pet mood (`activity`) is pushed
// alongside. The native `pick` falls back to `agent` (the pet mood) the moment
// the task card is null — a green-X pet island pops up, and it has no L8 viewed
// dismissal. `livePushProvider` now gates the pet mood off on Android only;
// OHOS's island reads the `activity` field alone and keeps it.
import 'package:dsh_app/notify/task_card.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/live_activity_state.dart';
import 'package:dsh_app/state/notify_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Prefs extends NotifyPrefsController {
  @override
  NotifyPrefs build() => const NotifyPrefs(loaded: true);
}

class _OffPrefs extends NotifyPrefsController {
  @override
  NotifyPrefs build() => const NotifyPrefs(enabled: false, live: true, loaded: true);
}

const _local = HostRef.local;
const _card = TaskCard(state: TaskState.running, host: '{"kind":"local","id":""}', sessionId: 'a', title: 'T');
const _activity = LiveActivity(
  kind: LiveKind.running,
  title: 'T',
  text: 'Thinking',
  chip: 'Thinking',
  publicText: 'Working',
  mood: PetStateName.thinking,
  target: PetTarget(_local, 'a'),
);

/// Both child providers are non-null, so the push's `activity` is the gate
/// under test, not an absence of signals.
ProviderContainer _container(String operatingSystem) {
  final c = ProviderContainer(
    overrides: [
      notifyPrefsProvider.overrideWith(_Prefs.new),
      operatingSystemProvider.overrideWithValue(operatingSystem),
      liveActivityProvider.overrideWithValue(_activity),
      taskCardProvider.overrideWithValue(_card),
      petStateProvider.overrideWithValue(const PetState(state: PetStateName.working, packId: 'cat')),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  test('Android: the legacy pet mood is dropped, the 7-state task card is kept (bug 1)', () {
    final push = _container('android').read(livePushProvider);
    expect(push.taskCard, _card, reason: 'the task card is the island on Android');
    expect(push.activity, isNull, reason: 'the 4-state pet mood must not fight the task card in the same slot');
  });

  test('OHOS: the island reads the pet mood field alone, so it is kept (not Android)', () {
    final push = _container('ohos').read(livePushProvider);
    expect(push.activity, _activity, reason: 'OHOS island consumes the activity field; dropping it would blank the island');
    expect(push.taskCard, _card, reason: 'the task card rides along but is ignored by the OHOS renderer');
  });

  test('notifications off: nothing is pushed on any platform', () {
    for (final os in ['android', 'ohos', 'ios']) {
      final c = ProviderContainer(
        overrides: [
          notifyPrefsProvider.overrideWith(_OffPrefs.new),
          operatingSystemProvider.overrideWithValue(os),
          liveActivityProvider.overrideWithValue(_activity),
          taskCardProvider.overrideWithValue(_card),
          petStateProvider.overrideWithValue(const PetState(state: PetStateName.working, packId: 'cat')),
        ],
      );
      addTearDown(c.dispose);
      final push = c.read(livePushProvider);
      expect(push.enabled, isFalse);
      expect(push.activity, isNull);
      expect(push.taskCard, isNull);
    }
  });
}
