// The per-session pull decision of a background sync pass (spec §6.2): no
// cache → pull; cache lags the Host's newest seq → backfill; cache is current
// or ahead of it → skip. Pure: it takes the cached newest seq (null when there
// is no cache) and the Host's newest seq, and says whether a pull would change
// anything.

import 'package:dsh_app/state/idle_sync.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no cache: pull', () {
    expect(idleSyncPull(cachedNewestSeq: null, hostNewestSeq: 12), isTrue);
  });

  test('empty log: still pull so the cache records the session exists', () {
    expect(idleSyncPull(cachedNewestSeq: null, hostNewestSeq: 0), isTrue);
  });

  test('cache lags the host: backfill', () {
    expect(idleSyncPull(cachedNewestSeq: 3, hostNewestSeq: 7), isTrue);
  });

  test('cache is current: skip', () {
    expect(idleSyncPull(cachedNewestSeq: 7, hostNewestSeq: 7), isFalse);
  });

  test('cache ahead of the host: skip', () {
    expect(idleSyncPull(cachedNewestSeq: 9, hostNewestSeq: 7), isFalse);
  });
}
