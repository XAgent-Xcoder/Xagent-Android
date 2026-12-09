// The island-dismiss gap on cold start (bug 2, path 2):
//
// The process was killed while a terminal card was live. The native
// FcmRunRefStore holds it, but Dart's owner is empty this boot, so the
// `dropped` logic in liveActivityBridgeProvider (previous.taskCard != null &&
// next.taskCard == null) never fires — previous is null. When the person
// opens that session, the island's apply() reads the store and rebuilds the
// done card, which sticks because the reducer never adopts a card with no
// run and no owner.
//
// Fix under test: the bridge's petFocus listener clears the viewed session's
// store mapping when the live task card is null (the zombie case). A running
// session has a non-null card (the reducer adopts it from the host run) and
// is never cleared. clearSessionRunRefs is idempotent, so an empty store is
// a harmless no-op.
import 'package:dsh_app/notify/task_card.dart';
import 'package:dsh_app/pets/pet_mood.dart';
import 'package:dsh_app/pets/pet_signals.dart';
import 'package:dsh_app/pets/pet_state.dart';
import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/live_activity_state.dart';
import 'package:dsh_app/state/notify_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingChannel extends NotifyChannel {
  _RecordingChannel() : super();
  final cleared = <(String, String)>[];
  final livePushes = <LivePush>[];

  @override
  Future<void> clearSessionRunRefs(String host, String sessionId) async =>
      cleared.add((host, sessionId));

  @override
  Future<void> live(LivePush push) async => livePushes.add(push);

  @override
  Future<NotifySystemStatus> status() async => const NotifySystemStatus();
}

class _Prefs extends NotifyPrefsController {
  @override
  NotifyPrefs build() => const NotifyPrefs(loaded: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const remote = HostRef.ssh('lab');

  ProviderContainer container(_RecordingChannel channel) {
    final c = ProviderContainer(
      overrides: [
        notifyPrefsProvider.overrideWith(_Prefs.new),
        operatingSystemProvider.overrideWithValue('android'),
        notifyChannelProvider.overrideWithValue(channel),
        // Cold start: no owner was ever set, so the live task card is null.
        taskCardProvider.overrideWithValue(null),
        liveActivityProvider.overrideWithValue(null),
        petStateProvider.overrideWithValue(const PetState(state: PetStateName.idle)),
      ],
    );
    addTearDown(c.dispose);
    // Attach the bridge listeners (fireImmediately pushes the first frame).
    c.read(liveActivityBridgeProvider);
    return c;
  }

  test('opening a finished session on cold start clears its stored card (the zombie case)', () async {
    final channel = _RecordingChannel();
    final c = container(channel);
    // No focus yet: the bridge's fireImmediately saw a null focus, so it has
    // not cleared anything.
    expect(channel.cleared, isEmpty);
    // The person opens the session that ended before the kill.
    c.read(petFocusProvider.notifier).report(
      PetFocus(host: remote, sessionId: 'sess-A', title: 'T', activity: PetActivity.none),
    );
    await Future<void>.delayed(Duration.zero);
    expect(
      channel.cleared,
      contains((remote.encode(), 'sess-A')),
      reason: 'viewing a session with no live card must clear its stored card',
    );
  });

  test('opening a running session does not clear its stored card (the card is live)', () async {
    final channel = _RecordingChannel();
    // The running session adopts a card from the host run, so the bridge sees
    // a non-null task card and must not clear the store (an offline push
    // rebuilds from it).
    final c = ProviderContainer(
      overrides: [
        notifyPrefsProvider.overrideWith(_Prefs.new),
        operatingSystemProvider.overrideWithValue('android'),
        notifyChannelProvider.overrideWithValue(channel),
        taskCardProvider.overrideWithValue(
          const TaskCard(state: TaskState.running, host: '{"kind":"ssh","id":"lab"}', sessionId: 'sess-A', title: 'T'),
        ),
        liveActivityProvider.overrideWithValue(null),
        petStateProvider.overrideWithValue(const PetState(state: PetStateName.working)),
      ],
    );
    addTearDown(c.dispose);
    c.read(liveActivityBridgeProvider);
    c.read(petFocusProvider.notifier).report(
      PetFocus(host: remote, sessionId: 'sess-A', title: 'T', activity: PetActivity.working),
    );
    await Future<void>.delayed(Duration.zero);
    expect(channel.cleared, isEmpty, reason: 'a live running card is never cleared on view');
  });
}
