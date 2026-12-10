// The serial FCM plan queue (lib/state/fcm_register_state.dart) is the P0 of
// "no approval FCM push after the refactor": if one plan body rejects, the
// `.then` chain the queue is built on rejects forever, and every later token
// rotation and account change is skipped — the device never registers. The
// controller's body now guards its register/unregister calls (swallowing a
// network failure), so the queue itself only needs to prove the serial
// ordering and that a swallowed failure does not poison it.

import 'dart:async';

import 'package:dsh_app/state/fcm_register_state.dart' show FcmPlanQueue;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FcmPlanQueue', () {
    test('runs bodies strictly one after another, in trigger order', () async {
      final q = FcmPlanQueue();
      final order = <String>[];
      q.enqueue(() async {
        order.add('a');
        await Future<void>.delayed(const Duration(milliseconds: 10));
        order.add('a-done');
      });
      q.enqueue(() async {
        order.add('b');
      });
      q.enqueue(() async {
        order.add('c');
      });
      await q.pending;
      expect(order, ['a', 'a-done', 'b', 'c']);
    });

    test('a body that swallows its own failure keeps the queue alive for later plans', () async {
      final q = FcmPlanQueue();
      // The controller's _planBody now guards its register/unregister calls:
      // a network failure is caught and the body returns normally instead of
      // rejecting. This simulates exactly that shape, so the next rotation
      // (the one that re-registers after the network comes up) must run.
      final ran = <String>[];
      q.enqueue(() async {
        try {
          throw StateError('network down at boot');
        } on Object {
          // swallowed, like _planBody's try/catch around register()
        }
        ran.add('first-plan-failed-but-contained');
      });
      q.enqueue(() async => ran.add('next-rotation'));
      await q.pending;
      expect(ran, ['first-plan-failed-but-contained', 'next-rotation']);
    });

    test('an unguarded rejecting body no longer poisons the chain (the 1.3 backstop)', () async {
      // The 2026-12-09 收口 task (1.3) added a .catchError backstop in enqueue()
      // so a future _planBody that forgets to wrap a new call cannot reject the
      // queue. An unguarded body is swallowed: pending completes and the next
      // rotation still runs.
      final q = FcmPlanQueue();
      q.enqueue(() async => throw StateError('unguarded'));
      final ran = <String>[];
      q.enqueue(() async => ran.add('still-runs'));
      await q.pending;
      expect(ran, ['still-runs'], reason: 'the backstop keeps the queue alive after an unguarded body');
    });
  });
}
