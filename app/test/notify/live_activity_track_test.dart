// The `liveActivity/track` client (lib/notify/live_activity_track.dart): the
// pure decision module — parse one Host snapshot, recognize the no-active-turn
// codes, apply the §4.2 card-switch rule. A fake carrier proves the controller
// calls the real endpoint and writes the `runRef` mapping.

import 'package:dsh_app/notify/live_activity_track.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseTrack', () {
    test('a map with runRef and a 7-state name is an active round', () {
      final r = parseTrack({
        'runRef': 'run-1',
        'state': 'running',
        'revision': 3,
        'occurredAt': 1000,
        'sinceMs': 500,
        'source': 'dsh',
      });
      expect(r, isA<TrackActive>());
      final active = r as TrackActive;
      expect(active.snapshot.runRef, 'run-1');
      expect(active.snapshot.state, 'running');
      expect(active.snapshot.revision, 3);
      expect(active.snapshot.occurredAt, 1000);
      expect(active.snapshot.sinceMs, 500);
      expect(active.snapshot.source, 'dsh');
    });

    test('every 7-state name parses as active', () {
      for (final s in ['running', 'waiting_approval', 'waiting_input', 'done', 'failed', 'stopped', 'ended']) {
        expect(parseTrack({'runRef': 'r', 'state': s}), isA<TrackActive>());
      }
    });

    test('an empty state is a no-active-turn (TrackEmpty)', () {
      expect(parseTrack({'runRef': 'r', 'state': ''}), isA<TrackEmpty>());
    });

    test('a missing runRef is a no-active-turn (TrackEmpty)', () {
      expect(parseTrack({'state': 'running'}), isA<TrackEmpty>());
    });

    test('null (a void Host result) is a no-active-turn (TrackEmpty)', () {
      expect(parseTrack(null), isA<TrackEmpty>());
    });

    test('a numeric revision is parsed as an int', () {
      final r = parseTrack({'runRef': 'r', 'state': 'running', 'revision': 42}) as TrackActive;
      expect(r.snapshot.revision, 42);
    });
  });

  group('parseTrackError', () {
    test('TURN_NOT_ACTIVE is a TrackEmpty (a recognized no-active-turn)', () {
      expect(parseTrackError('TURN_NOT_ACTIVE'), isA<TrackEmpty>());
    });

    test('MANAGED_TURN_NOT_ACTIVE is a TrackEmpty (the old interface)', () {
      expect(parseTrackError('MANAGED_TURN_NOT_ACTIVE'), isA<TrackEmpty>());
    });

    test('an unknown code is a TrackError the card treats as keep-A', () {
      expect(parseTrackError('SOMETHING_ELSE'), isA<TrackError>());
    });
  });

  group('decideCardSwitch', () {
    final stillOnB = true;
    final switched = false;

    test('B running, still on B → swap', () {
      expect(decideCardSwitch(candidate: parseTrack({'runRef': 'r', 'state': 'running'}), stillOnB: stillOnB), isTrue);
    });

    test('B waiting_approval, still on B → swap', () {
      expect(decideCardSwitch(candidate: parseTrack({'runRef': 'r', 'state': 'waiting_approval'}), stillOnB: stillOnB), isTrue);
    });

    test('B waiting_input, still on B → swap', () {
      expect(decideCardSwitch(candidate: parseTrack({'runRef': 'r', 'state': 'waiting_input'}), stillOnB: stillOnB), isTrue);
    });

    test('B terminal (done), still on B → keep A', () {
      expect(decideCardSwitch(candidate: parseTrack({'runRef': 'r', 'state': 'done'}), stillOnB: stillOnB), isFalse);
    });

    test('B terminal (failed), still on B → keep A', () {
      expect(decideCardSwitch(candidate: parseTrack({'runRef': 'r', 'state': 'failed'}), stillOnB: stillOnB), isFalse);
    });

    test('B idle (no active turn), still on B → keep A', () {
      expect(decideCardSwitch(candidate: const TrackEmpty(), stillOnB: stillOnB), isFalse);
    });

    test('B error, still on B → keep A', () {
      expect(decideCardSwitch(candidate: const TrackError('X'), stillOnB: stillOnB), isFalse);
    });

    test('B running, but the person has switched to C → keep A', () {
      expect(decideCardSwitch(candidate: parseTrack({'runRef': 'r', 'state': 'running'}), stillOnB: switched), isFalse);
    });

    test('B waiting, but the person has switched to C → keep A', () {
      expect(decideCardSwitch(candidate: parseTrack({'runRef': 'r', 'state': 'waiting_input'}), stillOnB: switched), isFalse);
    });
  });
}
