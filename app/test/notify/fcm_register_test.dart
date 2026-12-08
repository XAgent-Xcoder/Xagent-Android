// The pure FCM registration decision (lib/notify/fcm_register.dart):
// planFcm decides the operations from the current inputs and the last
// registration, with no Server or a real device needed.

import 'package:dsh_app/notify/fcm_register.dart';
import 'package:flutter_test/flutter_test.dart';

const _prefs = {'enabled': true, 'done': true, 'failed': true, 'approval': true, 'question': true, 'live': true};
const _version = 63; // all six switches on.

FcmRegistration _last(String token, String account, {int version = 63}) =>
    FcmRegistration(token: token, bearer: 'bearer', account: account, prefsVersion: version);

void main() {
  group('planFcm', () {
    test('no last, no token (no GMS) → empty', () {
      expect(planFcm(last: null, signedIn: true, token: null, account: 'a', bearer: 'b', prefs: _prefs, prefsVersion: _version), isEmpty);
    });

    test('no last, signed in, token present → register', () {
      final ops = planFcm(last: null, signedIn: true, token: 'tok', account: 'a', bearer: 'b', prefs: _prefs, prefsVersion: _version);
      expect(ops, hasLength(1));
      final op = ops.single as FcmRegisterOp;
      expect(op.token, 'tok');
      expect(op.account, 'a');
    });

    test('no last, signed out → empty (a signed-out phone cannot register)', () {
      expect(planFcm(last: null, signedIn: false, token: 'tok', account: 'a', bearer: 'b', prefs: _prefs, prefsVersion: _version), isEmpty);
    });

    test('no last, bearer null → empty (cannot authenticate)', () {
      expect(planFcm(last: null, signedIn: true, token: 'tok', account: 'a', bearer: null, prefs: _prefs, prefsVersion: _version), isEmpty);
    });

    test('last matches current token/account, same prefsVersion → empty', () {
      expect(planFcm(last: _last('tok', 'a'), signedIn: true, token: 'tok', account: 'a', bearer: 'b', prefs: _prefs, prefsVersion: _version), isEmpty);
    });

    test('last matches current token/account, prefs changed → register (same token, new prefs)', () {
      final ops = planFcm(last: _last('tok', 'a', version: 1), signedIn: true, token: 'tok', account: 'a', bearer: 'b', prefs: _prefs, prefsVersion: 2);
      expect(ops, hasLength(1));
      expect(ops.single, isA<FcmRegisterOp>());
    });

    test('token rotated, same account → unregister old, register new', () {
      final ops = planFcm(last: _last('tok-old', 'a'), signedIn: true, token: 'tok-new', account: 'a', bearer: 'b', prefs: _prefs, prefsVersion: _version);
      expect(ops, hasLength(2));
      expect(ops.first, isA<FcmUnregisterOp>());
      expect((ops.first as FcmUnregisterOp).token, 'tok-old');
      expect(ops.last, isA<FcmRegisterOp>());
      expect((ops.last as FcmRegisterOp).token, 'tok-new');
    });

    test('account switched, same token → unregister old account, register new account', () {
      final ops = planFcm(last: _last('tok', 'a'), signedIn: true, token: 'tok', account: 'b', bearer: 'b', prefs: _prefs, prefsVersion: _version);
      expect(ops, hasLength(2));
      expect((ops.first as FcmUnregisterOp).account, 'a');
      expect((ops.last as FcmRegisterOp).account, 'b');
    });

    test('signed out after a registration → unregister old', () {
      final ops = planFcm(last: _last('tok', 'a'), signedIn: false, token: 'tok', account: null, bearer: null, prefs: _prefs, prefsVersion: _version);
      expect(ops, hasLength(1));
      expect(ops.single, isA<FcmUnregisterOp>());
      expect((ops.single as FcmUnregisterOp).account, 'a');
    });

    test('bearer gone (long-lived session) → unregister old (drop the pair)', () {
      final ops = planFcm(last: _last('tok', 'a'), signedIn: true, token: 'tok', account: 'a', bearer: null, prefs: _prefs, prefsVersion: _version);
      expect(ops, hasLength(1));
      expect(ops.single, isA<FcmUnregisterOp>());
    });
  });

  group('fcmPrefsVersion', () {
    test('all off → 0', () {
      expect(
        fcmPrefsVersion(enabled: false, done: false, failed: false, approval: false, question: false, live: false),
        0,
      );
    });

    test('all on → 63', () {
      expect(fcmPrefsVersion(enabled: true, done: true, failed: true, approval: true, question: true, live: true), 63);
    });

    test('only enabled → 1', () {
      expect(
        fcmPrefsVersion(enabled: true, done: false, failed: false, approval: false, question: false, live: false),
        1,
      );
    });
  });
}
