// L8 dismissed on the foreground-return path: the person is already on the
// session's page, the app goes to the background and the round finishes there
// (no live Flutter event — the FCM push or the host's own state carries the
// done), then the app comes back without the page switching. Neither
// petFocus nor the task card changed, so neither of the existing store-clear
// paths fires, and the zombie done card sticks until the 1-hour system
// timeout.
//
// Fix under test: liveActivityBridgeProvider also watches
// appForegroundProvider. Returning to the foreground with a viewed session
// and no live task card clears that session's store — the same L8 semantics
// as the focus-change path, for the one path where the focus did not change.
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

/// The app starts in the background and is resumed inside the tests.
class _BackgroundForeground extends FlagController {
  _BackgroundForeground() : super(false);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const remote = HostRef.ssh('lab');
  const remoteEncoded = '{"kind":"ssh","id":"lab"}';

  ProviderContainer container(_RecordingChannel channel, {TaskCard? card}) {
    final c = ProviderContainer(
      overrides: [
        notifyPrefsProvider.overrideWith(_Prefs.new),
        operatingSystemProvider.overrideWithValue('android'),
        notifyChannelProvider.overrideWithValue(channel),
        appForegroundProvider.overrideWith(_BackgroundForeground.new),
        taskCardProvider.overrideWithValue(card),
        liveActivityProvider.overrideWithValue(null),
        petStateProvider.overrideWithValue(const PetState(state: PetStateName.idle)),
      ],
    );
    addTearDown(c.dispose);
    c.read(liveActivityBridgeProvider);
    return c;
  }

  test('returning to the foreground on a viewed finished session clears its stored card', () async {
    final channel = _RecordingChannel();
    final c = container(channel);

    // The person is on the session's page, backgrounded. The focus listener
    // fires and clears the store once (the cold-start path). No task card
    // exists: the round finished before the kill and nothing is running.
    c.read(petFocusProvider.notifier).report(
      PetFocus(host: remote, sessionId: 'sess-A', title: 'T', activity: PetActivity.none),
    );
    await Future<void>.delayed(Duration.zero);
    expect(channel.cleared, [(remoteEncoded, 'sess-A')], reason: 'focus change clears the store once');

    // The round finished in the background (no Flutter event: the FCM push or
    // the host carries the done). The app comes back to the foreground without
    // the page switching. petFocus did not change, so the focus listener does
    // not re-fire; the foreground listener must clear the store again.
    channel.cleared.clear();
    c.read(appForegroundProvider.notifier).set(true);
    await Future<void>.delayed(Duration.zero);
    expect(
      channel.cleared,
      contains((remoteEncoded, 'sess-A')),
      reason: 'returning to the foreground with a viewed session and no live card must clear the stored card',
    );
  });

  test('returning to the foreground with no viewed session clears nothing', () async {
    final channel = _RecordingChannel();
    final c = container(channel);

    // No focus: the person was in the list, not on a session page.
    c.read(appForegroundProvider.notifier).set(true);
    await Future<void>.delayed(Duration.zero);
    expect(channel.cleared, isEmpty, reason: 'a foreground return without a viewed session must not clear any store');
  });

  test('returning to the foreground with a live running card clears nothing (it is not a zombie)', () async {
    final channel = _RecordingChannel();
    final c = container(
      channel,
      card: const TaskCard(state: TaskState.running, host: remoteEncoded, sessionId: 'sess-A', title: 'T'),
    );

    // The person is on the session page and a live card is up (the run is
    // real). The foreground return must not clear it: the card is working,
    // and an offline push would rebuild from the very mapping that is live.
    c.read(petFocusProvider.notifier).report(
      PetFocus(host: remote, sessionId: 'sess-A', title: 'T', activity: PetActivity.working),
    );
    await Future<void>.delayed(Duration.zero);
    expect(channel.cleared, isEmpty, reason: 'a live running card is never cleared on view');

    channel.cleared.clear();
    c.read(appForegroundProvider.notifier).set(true);
    await Future<void>.delayed(Duration.zero);
    expect(channel.cleared, isEmpty, reason: 'returning to the foreground with a live card must not clear it');
  });
}
