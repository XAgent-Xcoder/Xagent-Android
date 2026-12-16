// The per-session pull decision of a background sync pass (spec §6.2): no
// store → pull; store lags the Host's newest seq → backfill; store is current
// or ahead of it → skip. Pure: it takes the stored newest seq (null when there
// is no store) and the Host's newest seq, and says whether a pull would change
// anything. A Host log rebuilt below the store never reaches it: that snapshot
// is not a resync and replaces the store instead.

import 'package:dsh_app/state/idle_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no store: pull', () {
    expect(idleSyncPull(storedNewestSeq: null, hostNewestSeq: 12), isTrue);
  });

  test('empty log: still pull so the store records the session exists', () {
    expect(idleSyncPull(storedNewestSeq: null, hostNewestSeq: 0), isTrue);
  });

  test('store lags the host: backfill', () {
    expect(idleSyncPull(storedNewestSeq: 3, hostNewestSeq: 7), isTrue);
  });

  test('store is current: skip', () {
    expect(idleSyncPull(storedNewestSeq: 7, hostNewestSeq: 7), isFalse);
  });

  test('store ahead of the host: skip', () {
    expect(idleSyncPull(storedNewestSeq: 9, hostNewestSeq: 7), isFalse);
  });
}
