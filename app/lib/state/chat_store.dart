// The local-first store for a remote conversation's durable events
// (docs/design/local-chat-store.md §4.1): one append-only `events.jsonl` per
// session that keeps the whole log within a global budget, so re-entering a
// session reads its body from disk before any connection and older history
// pages come from disk instead of `session/page`. It is a read-only mirror of
// the host's log: never written back, voided wholesale when corrupt, evicted
// by session-level LRU when over budget. Image bytes a person actually looked
// at are cached beside the events, so scrolling back costs no RPC.
//
// Scope, path safety and credential masking are `ChatSnapshotCache`'s, so the
// drawer list, the conversation bodies and the byte cache share one account
// boundary and one sign-out cleanup.
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dsh_client/dsh_client.dart' show HistoryPage, SessionLogEvent, TurnStartedEvent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'chat_snapshot_cache.dart' show ChatSnapshotCache, maskCredentials;

/// What a session has on disk: its newest events within the render cap, plus
/// the seq range its whole file spans.
class StoredChat {
  const StoredChat({required this.events, required this.firstSeq, required this.lastSeq});

  /// Newest ≤1500 events within 2 MiB of masked line bytes, ascending by seq.
  final List<SessionLogEvent> events;

  /// The oldest seq stored in the file.
  final int firstSeq;

  /// The newest seq stored in the file.
  final int lastSeq;
}

/// One session's write state: the file's `[first, last]` seq range (empty when
/// null) and the offered events not yet contiguous with it.
class _SessionIndex {
  int? first;
  int? last;
  final pending = SplayTreeMap<int, SessionLogEvent>();
}

class ChatStore {
  /// Test seam: a store rooted at an arbitrary directory with its own budget.
  ChatStore.at(this._root, {this._budgetBytes = ChatStore.budgetBytes});

  static const budgetBytes = 1024 * 1024 * 1024;
  static const _tailBytes = 4 * 1024 * 1024;
  static const _maxEvents = 1500;
  static const _maxBytes = 2 * 1024 * 1024;
  static const _pageChunk = 1024 * 1024;
  static const _pageEvents = 500;
  static const _pageMinEvents = 50;

  static ChatStore? _instance;

  /// The process-wide store once [resolve] has run, which the app does before
  /// its first frame; null before that, and nothing is cached.
  static ChatStore? get instance => _instance;

  static Future<void> resolve() async {
    try {
      _instance ??= ChatStore.at(Directory(p.join((await getApplicationSupportDirectory()).path, 'chat_store')));
    } on Exception {
      // No support directory to cache in: conversations come from the Host only.
    }
  }

  /// The store's scope for a host: the key `ChatSnapshotCache` addresses a
  /// conversation by, so one account boundary and one sign-out cover both.
  static String scopeFor({
    required String hostKind,
    required String hostId,
    required String? relayServerLabel,
  }) => ChatSnapshotCache.scopeKey(
    accountScope: ChatSnapshotCache.accountScope(hostKind, relayServerLabel: relayServerLabel),
    hostKind: hostKind,
    hostId: hostId,
  );

  final Directory _root;
  final int _budgetBytes;
  final _index = <String, _SessionIndex>{};
  int? _usedBytes;

  /// The newest events of a session on disk; null when absent or voided. The
  /// file's mtime is the session's last-opened time, so reading refreshes it.
  /// Synchronous: a cold start seeds its transcript from this before the
  /// watch opens.
  StoredChat? load(String scope, String sessionId) {
    final file = _eventsFile(scope, sessionId);
    final RandomAccessFile raf;
    try {
      raf = file.openSync();
    } on FileSystemException {
      return null;
    }
    try {
      final length = raf.lengthSync();
      final start = (length - _tailBytes).clamp(0, length);
      final bytes = _readSync(raf, start, length - start);
      final lastNl = bytes.lastIndexOf(0x0A);
      if (lastNl < 0) return _voided(scope, sessionId);
      // The window may open mid-line; that fragment is not an event.
      var lineStart = start > 0 ? bytes.indexOf(0x0A) + 1 : 0;
      final lines = <(SessionLogEvent, int)>[];
      for (var i = lineStart; i <= lastNl; i++) {
        if (bytes[i] != 0x0A) continue;
        final event = _parseLine(bytes, lineStart, i);
        if (event == null) {
          // Only the last line may be bad: a write that was cut short.
          if (i != lastNl) return _voided(scope, sessionId);
          break;
        }
        lines.add((event, i - lineStart));
        lineStart = i + 1;
      }
      if (lineStart < bytes.length) _truncate(file, start + lineStart);
      if (lines.isEmpty) return null;
      final first = start == 0 ? lines.first.$1 : _firstOf(_readSync(raf, 0, _tailBytes));
      if (first == null) return _voided(scope, sessionId);
      try {
        file.setLastModifiedSync(DateTime.now());
      } on FileSystemException {
        // The recency is advisory; a filesystem that refuses it still reads.
      }
      return StoredChat(
        events: _newest(lines),
        firstSeq: first.seq,
        lastSeq: lines.last.$1.seq,
      );
    } finally {
      raf.closeSync();
    }
  }

  /// The events stored before [beforeSeq], ascending: at most 500, cut at a
  /// `turn/start` once 50 events and two turns remain (as the Host cuts
  /// `session/page`), so the oldest loaded turn keeps its start. Empty when
  /// the store holds nothing before [beforeSeq].
  Future<HistoryPage> pageBefore(String scope, String sessionId, {required int beforeSeq}) async {
    final file = _eventsFile(scope, sessionId);
    final RandomAccessFile raf;
    try {
      raf = file.openSync();
    } on FileSystemException {
      return const HistoryPage([], false);
    }
    try {
      // Read backwards until enough older events are found or the file starts;
      // a block may open mid-line, so lines are cut only once the block before
      // it has been read.
      var buffer = Uint8List(0);
      var end = raf.lengthSync();
      var older = const <SessionLogEvent>[];
      var atStart = false;
      while (end > 0 && older.length <= _pageEvents) {
        final start = (end - _pageChunk).clamp(0, end);
        final block = _readSync(raf, start, end - start);
        buffer = Uint8List(block.length + buffer.length)
          ..setAll(0, block)
          ..setAll(block.length, buffer);
        end = start;
        atStart = start == 0;
        older = _olderLines(buffer, beforeSeq, fromLineStart: atStart);
      }
      final kept = older.length > _pageEvents ? older.sublist(older.length - _pageEvents) : older;
      var turnStarts = 0;
      var cut = -1;
      for (var i = kept.length - 1; i >= 0; i--) {
        if (kept[i] is! TurnStartedEvent) continue;
        turnStarts++;
        if (kept.length - i >= _pageMinEvents && turnStarts >= 2) {
          cut = i;
          break;
        }
      }
      final page = cut < 0 ? kept : kept.sublist(cut);
      return HistoryPage(page, !atStart || page.length < older.length);
    } finally {
      raf.closeSync();
    }
  }

  /// The complete lines of [bytes] holding an event older than [beforeSeq].
  List<SessionLogEvent> _olderLines(Uint8List bytes, int beforeSeq, {required bool fromLineStart}) {
    final older = <SessionLogEvent>[];
    var lineStart = fromLineStart ? 0 : bytes.indexOf(0x0A) + 1;
    for (var i = lineStart; i < bytes.length; i++) {
      if (bytes[i] != 0x0A) continue;
      final event = _parseLine(bytes, lineStart, i);
      if (event != null && event.seq < beforeSeq) older.add(event);
      lineStart = i + 1;
    }
    return older;
  }

  /// Persists the events a session's one writer just applied. Events inside the
  /// stored range are already there; the rest waits in memory until it is
  /// contiguous with the range, so the file never holds a gap. A full or
  /// read-only disk drops the write, never the event.
  Future<void> append(String scope, String sessionId, List<SessionLogEvent> events) async {
    if (events.isEmpty) return;
    final key = _key(scope, sessionId);
    final file = _eventsFile(scope, sessionId);
    final index = _index[key] ??= _establish(key, file);
    for (final event in events) {
      final first = index.first;
      final last = index.last;
      if (event.seq < 0 || (first != null && last != null && event.seq >= first && event.seq <= last)) continue;
      index.pending[event.seq] = event;
    }
    if (index.pending.isEmpty) return;
    // An empty store takes the run that starts at the smallest offered seq.
    var written = _writeTail(file, index, index.last ?? index.pending.firstKey()! - 1);
    final first = index.first;
    if (first != null) {
      final head = <SessionLogEvent>[];
      for (var seq = first - 1; index.pending.containsKey(seq); seq--) {
        head.add(index.pending[seq]!);
      }
      if (head.isNotEmpty) written = _rewrite(file, index, head) || written;
    }
    if (written) _enforceBudget(key);
  }

  /// Rewrites the session's file from [events] — the host rebuilt the session —
  /// sorted and deduped by seq; the index restarts from what was written.
  Future<void> replace(String scope, String sessionId, List<SessionLogEvent> events) async {
    final sorted = {
      for (final event in events)
        if (event.seq >= 0) event.seq: event,
    }.values.toList()..sort((a, b) => a.seq.compareTo(b.seq));
    final file = _eventsFile(scope, sessionId);
    if (!_writeAll(file, [for (final event in sorted) _line(event)])) return;
    final key = _key(scope, sessionId);
    final index = _index[key] ??= _SessionIndex();
    index
      ..pending.clear()
      ..first = sorted.firstOrNull?.seq
      ..last = sorted.lastOrNull?.seq;
    _enforceBudget(key);
  }

  /// Drops a session's events and media: it was deleted here or elsewhere.
  Future<void> deleteSession(String scope, String sessionId) async {
    _drop(_key(scope, sessionId), _sessionDir(scope, sessionId));
  }

  /// Drops an account's whole store (a sign-out): its conversations must not
  /// survive into the next account.
  Future<void> clearAccount(String accountScope) async {
    final safe = _safe(accountScope);
    _delete(Directory(p.join(_root.path, safe)));
    _index.removeWhere((scope, _) => scope.startsWith('$safe/'));
  }

  /// Where a viewed image's bytes are cached. Only the path: the file exists
  /// once [putMedia] has written it.
  File mediaFile(String scope, String sessionId, String attachmentId) =>
      File(p.join(_root.path, scope, _safe(sessionId), 'media', _safe(attachmentId)));

  /// Caches the bytes of an image the person actually looked at, so scrolling
  /// back to it costs no `session/attachment` RPC.
  Future<void> putMedia(String scope, String sessionId, String attachmentId, Uint8List bytes) async {
    final file = mediaFile(scope, sessionId, attachmentId);
    final before = file.existsSync() ? file.lengthSync() : 0;
    try {
      file.parent.createSync(recursive: true);
      // Renamed into place: a kill mid-write must not leave a half image that
      // keeps serving as a broken thumbnail.
      final tmp = File('${file.path}.tmp');
      tmp.writeAsBytesSync(bytes, flush: true);
      tmp.renameSync(file.path);
    } on FileSystemException {
      return;
    }
    _addUsed(bytes.length - before);
    _enforceBudget(_key(scope, sessionId));
  }

  /// The index of a session first written to in this process, read from its
  /// file's first and last lines. A corrupt file is voided here as `load`
  /// voids it, and a tail cut before its newline is removed so the next append
  /// starts on a line boundary. Synchronous so an `append` never interleaves.
  _SessionIndex _establish(String key, File file) {
    final index = _SessionIndex();
    final RandomAccessFile raf;
    try {
      raf = file.openSync();
    } on FileSystemException {
      return index;
    }
    try {
      final length = raf.lengthSync();
      if (length == 0) return index;
      final start = (length - _tailBytes).clamp(0, length);
      final tail = _readSync(raf, start, length - start);
      final lastNl = tail.lastIndexOf(0x0A);
      if (lastNl < 0) return _voidedIndex(key, file);
      if (lastNl + 1 < tail.length) _truncate(file, start + lastNl + 1);
      final prevNl = lastNl == 0 ? -1 : tail.lastIndexOf(0x0A, lastNl - 1);
      // The last line began before the window: longer than the read cap.
      if (prevNl < 0 && start > 0) return _voidedIndex(key, file);
      final head = start == 0 ? tail : _readSync(raf, 0, _tailBytes);
      final first = _firstOf(head);
      final last = prevNl < 0 ? first : _parseLine(tail, prevNl + 1, lastNl);
      if (first == null || last == null) return _voidedIndex(key, file);
      index
        ..first = first.seq
        ..last = last.seq;
      return index;
    } finally {
      raf.closeSync();
    }
  }

  /// Appends every pending event that continues the stored range at its tail.
  bool _writeTail(File file, _SessionIndex index, int after) {
    RandomAccessFile? raf;
    var written = 0;
    try {
      file.parent.createSync(recursive: true);
      raf = file.openSync(mode: FileMode.append);
      var seq = after;
      while (index.pending.containsKey(seq + 1)) {
        final event = index.pending[seq + 1]!;
        final line = utf8.encode('${_line(event)}\n');
        final at = raf.positionSync();
        try {
          raf.writeFromSync(line);
        } on FileSystemException {
          // A short write would leave half a line for the next append to glue onto.
          raf.truncateSync(at);
          rethrow;
        }
        written += line.length;
        index.pending.remove(event.seq);
        index.first ??= event.seq;
        index.last = seq = event.seq;
      }
      raf.flushSync();
    } on FileSystemException {
      // A full or read-only disk degrades to no cache; the lines stay pending.
    } finally {
      raf?.closeSync();
    }
    _addUsed(written);
    return written > 0;
  }

  /// Older events go in front of everything stored, so the whole file is
  /// rewritten through a sibling temp file renamed into place.
  bool _rewrite(File file, _SessionIndex index, List<SessionLogEvent> head) {
    try {
      final lines = [for (final event in head.reversed) _line(event), ...file.readAsLinesSync()];
      if (!_writeAll(file, lines)) return false;
    } on FileSystemException {
      return false;
    }
    for (final event in head) {
      index.pending.remove(event.seq);
    }
    index.first = head.last.seq;
    return true;
  }

  bool _writeAll(File file, List<String> lines) {
    final before = file.existsSync() ? file.lengthSync() : 0;
    try {
      file.parent.createSync(recursive: true);
      final tmp = File('${file.path}.tmp');
      tmp.writeAsStringSync(lines.isEmpty ? '' : '${lines.join('\n')}\n', flush: true);
      tmp.renameSync(file.path);
    } on FileSystemException {
      return false;
    }
    _addUsed(file.lengthSync() - before);
    return true;
  }

  /// Evicts whole sessions, least recently opened first, until the root fits
  /// the budget; the session just written is what the person is reading.
  void _enforceBudget(String keepKey) {
    final used = _usedBytes ??= _measure(_root);
    if (used <= _budgetBytes) return;
    final never = DateTime.fromMillisecondsSinceEpoch(0);
    final sessions = [
      for (final (key, dir) in _sessions())
        if (key != keepKey) (_opened(dir, never), key, dir),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, key, dir) in sessions) {
      if (_usedBytes! <= _budgetBytes) break;
      _drop(key, dir);
    }
  }

  /// Every session directory under the root, keyed `scope/sessionId` like the
  /// write index. A session without `events.jsonl` (media only) counts as
  /// never opened, so it is evicted first.
  Iterable<(String, Directory)> _sessions() sync* {
    for (final account in _root.listSync()) {
      if (account is! Directory) continue;
      for (final scope in account.listSync()) {
        if (scope is! Directory) continue;
        for (final session in scope.listSync()) {
          if (session is! Directory) continue;
          yield (
            '${p.basename(account.path)}/${p.basename(scope.path)}/${p.basename(session.path)}',
            session,
          );
        }
      }
    }
  }

  DateTime _opened(Directory session, DateTime never) {
    final events = File(p.join(session.path, 'events.jsonl'));
    return events.existsSync() ? events.lastModifiedSync() : never;
  }

  int _measure(Directory dir) {
    if (!dir.existsSync()) return 0;
    var total = 0;
    for (final entry in dir.listSync()) {
      if (entry is File) {
        total += entry.lengthSync();
      } else if (entry is Directory) {
        total += _measure(entry);
      }
    }
    return total;
  }

  void _addUsed(int delta) {
    final used = _usedBytes;
    if (used != null) _usedBytes = used + delta;
  }

  /// A corrupt session is deleted outright, events and media, and reported absent.
  StoredChat? _voided(String scope, String sessionId) {
    _drop(_key(scope, sessionId), _sessionDir(scope, sessionId));
    return null;
  }

  _SessionIndex _voidedIndex(String key, File file) {
    _drop(key, file.parent);
    return _SessionIndex();
  }

  void _drop(String key, Directory dir) {
    _delete(dir);
    _index.remove(key);
  }

  void _delete(Directory dir) {
    try {
      if (!dir.existsSync()) return;
      final bytes = _measure(dir);
      dir.deleteSync(recursive: true);
      _addUsed(-bytes);
    } on FileSystemException {
      // Not removable now; the next write's budget check tries again.
    }
  }

  /// Cutting a torn tail needs a writable handle; the read handle stays open.
  void _truncate(File file, int length) {
    file.openSync(mode: FileMode.append)
      ..truncateSync(length)
      ..closeSync();
  }

  Uint8List _readSync(RandomAccessFile raf, int position, int count) {
    raf.setPositionSync(position);
    final out = BytesBuilder(copy: false);
    while (out.length < count) {
      final chunk = raf.readSync(count - out.length);
      if (chunk.isEmpty) break;
      out.add(chunk);
    }
    return out.takeBytes();
  }

  SessionLogEvent? _firstOf(Uint8List bytes) {
    final nl = bytes.indexOf(0x0A);
    return nl < 0 ? null : _parseLine(bytes, 0, nl);
  }

  /// null when the line is not a durable event: `fromJson` answers -1 for a
  /// line without a seq, while the host's log does start at seq 0.
  SessionLogEvent? _parseLine(Uint8List bytes, int start, int end) {
    try {
      final event = SessionLogEvent.fromJson(jsonDecode(utf8.decode(Uint8List.sublistView(bytes, start, end))));
      return event.seq >= 0 ? event : null;
    } on FormatException {
      return null;
    }
  }

  /// The newest events until 1500 events or 2 MiB of masked lines is reached,
  /// keeping the newest event even when it alone exceeds the cap.
  List<SessionLogEvent> _newest(List<(SessionLogEvent, int)> lines) {
    var bytes = 0;
    var start = lines.length;
    while (start > 0) {
      final next = lines[start - 1].$2;
      if (start < lines.length && (lines.length - start == _maxEvents || bytes + next > _maxBytes)) break;
      bytes += next;
      start--;
    }
    return [for (final (event, _) in lines.skip(start)) event];
  }

  String _line(SessionLogEvent event) => maskCredentials(jsonEncode({
    'seq': event.seq,
    'time': event.time.millisecondsSinceEpoch,
    'type': event.type,
    'data': event.data,
  }));

  File _eventsFile(String scope, String sessionId) => File(p.join(_root.path, scope, _safe(sessionId), 'events.jsonl'));

  Directory _sessionDir(String scope, String sessionId) => Directory(p.join(_root.path, scope, _safe(sessionId)));

  static String _key(String scope, String sessionId) => '$scope/${_safe(sessionId)}';

  static String _safe(String segment) {
    var cleaned = segment.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_').replaceAll(RegExp(r'\.{2,}'), '.');
    cleaned = cleaned.replaceFirst(RegExp(r'^\.+'), '').replaceAll(RegExp(r'\.+$'), '');
    return cleaned.length > 80 ? cleaned.substring(cleaned.length - 80) : cleaned;
  }
}

/// The process-wide store as a provider, so a test can redirect it to a temp
/// directory the same way the snapshot cache is redirected. Null until the
/// app has resolved the store, in which case nothing is cached.
final chatStoreProvider = Provider<ChatStore?>((ref) => ChatStore.instance);
