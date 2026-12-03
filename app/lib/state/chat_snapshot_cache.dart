// The cold-start cache for a conversation's recently rendered content (spec §6.2).
//
// `_transcript` lives only in memory: when the process is killed, re-opening a
// remote session white-screens until the whole tunnel is up and the
// `session/follow` snapshot has landed. This cache persists the durable
// message events so that a cold start can render the conversation's body at
// 0 ms, before any connection. The authoritative snapshot that arrives later
// clears and replaces it (a fresh `SessionSnapshotEvent` is not a resync, so
// `_log.clear()` runs), so the cache never pollutes the live view — it only
// warms the first frame.
//
// Isolation is by account + host + session, exactly the key a snapshot is
// addressed by. One account's conversation is never read into another's. The
// cache is app-private support-directory storage and is sanitized on write:
// high-confidence credential patterns are masked before they touch disk, so a
// leaked or backed-up app directory does not expose a pasted API key or
// bearer token. It holds message content only — never secrets, tokens or
// login state.
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart' show SessionLogEvent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// A cached conversation: its durable events and the metadata the first frame
/// needs to look right before the snapshot takes over.
class ChatSnapshot {
  const ChatSnapshot({
    required this.events,
    this.title,
    this.hasMore = false,
    this.newestSeq,
  });

  /// Durable wire events, ascending by seq. Rehydrated with `SessionLogEvent.fromJson`.
  final List<Map<String, Object?>> events;

  /// The conversation title at save time; the snapshot's own title overrides it.
  final String? title;
  final bool hasMore;

  /// The newest seq in [events]; null when empty.
  final int? newestSeq;

  bool get isEmpty => events.isEmpty;

  Map<String, Object?> toDocument() => {
    'title': ?title,
    'hasMore': hasMore,
    'newestSeq': ?newestSeq,
    'events': events,
  };

  static ChatSnapshot? fromDocument(Object? raw) {
    final map = raw is Map ? raw.cast<String, Object?>() : null;
    if (map == null) return null;
    final events = map['events'];
    if (events is! List) return null;
    final parsed = [
      for (final e in events)
        if (e is Map) e.cast<String, Object?>(),
    ];
    if (parsed.length != events.length) return null;
    if (parsed.isEmpty) return null;
    final newest = map['newestSeq'];
    return ChatSnapshot(
      events: parsed,
      title: map['title'] as String?,
      hasMore: map['hasMore'] == true,
      newestSeq: newest is int ? newest : null,
    );
  }
}

/// Rehydrates a cached event wire map; returns null when it does not parse as
/// a durable session event (a corrupted or foreign file never poisons a view).
SessionLogEvent? parseCachedEvent(Object? raw) {
  if (raw is! Map) return null;
  final event = SessionLogEvent.fromJson(raw);
  // `fromJson` never throws but yields a seq-less placeholder when malformed;
  // a real durable event always carries a positive seq.
  return event.seq > 0 ? event : null;
}

/// Masks high-confidence credential patterns in a serialized JSON string so the
/// cache never holds a live secret. The pass replaces the matched value with a
/// placeholder; JSON structure is untouched, so the result still parses.
String maskCredentials(String json) {
  return json
      // PEM private key blocks (RSA / EC / OpenSSH / PKCS8).
      .replaceAll(RegExp(r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----'), '[已脱敏]')
      // Anthropic, then a generic secret-key shape (sk-... long enough to be real).
      .replaceAll(RegExp(r'sk-ant-[A-Za-z0-9_-]{8,}'), '[已脱敏]')
      .replaceAll(RegExp(r'\bsk-[A-Za-z0-9]{20,}'), '[已脱敏]')
      // Bearer tokens on the wire (case-insensitive scheme, matched by class).
      .replaceAll(RegExp(r'[Bb]earer\s+[A-Za-z0-9._~+/=-]{16,}'), 'Bearer [已脱敏]')
      // GitHub personal / app / oauth / refreshing tokens.
      .replaceAll(RegExp(r'\bgh[pousr]_[A-Za-z0-9]{16,}'), '[已脱敏]')
      // AWS access-key ids.
      .replaceAll(RegExp(r'\bAKIA[A-Z0-9]{16}\b'), '[已脱敏]');
}

class ChatSnapshotCache {
  ChatSnapshotCache._(this._root);

  static ChatSnapshotCache? _instance;

  /// The process-wide cache, rooted at the app's private support directory.
  /// Never an export or download directory.
  static Future<ChatSnapshotCache> instance() async {
    return _instance ??= ChatSnapshotCache._(
      Directory(p.join((await getApplicationSupportDirectory()).path, 'chat_snapshots')),
    );
  }

  /// Test seam: a cache rooted at an arbitrary directory.
  factory ChatSnapshotCache.at(Directory dir) => ChatSnapshotCache._(dir);

  final Directory _root;

  static const _maxEvents = 1500;
  static const _maxBytes = 2 * 1024 * 1024;

  /// The cache's account boundary from a host: the relay's server origin (a
  /// list on one server is not another's), or a fixed token for the on-device
  /// engine, SSH and orca hosts, which have no account. One source of truth so
  /// the conversation bodies and the drawer list share a scope and a sign-out
  /// clears both.
  static String accountScope(String hostKind, {String? relayServerLabel}) =>
      switch (hostKind) {
        'relay' => relayServerLabel ?? 'relay',
        'local' => 'local',
        'ssh' => 'ssh',
        'orca' => 'orca',
        _ => hostKind,
      };

  /// A path-safe scope for an account + host. The relay's server origin is the
  /// account boundary (a conversation on one server is not another's); the
  /// host kind and id pin the machine.
  static String scopeKey({required String accountScope, required String hostKind, required String hostId}) =>
      '${_safe(accountScope)}/${_safe(hostKind)}-${_safe(hostId)}';

  /// Persists the conversation's current durable events under [scope]. Trims
  /// to [_maxEvents] / [_maxBytes], masking credentials before they are written.
  Future<void> save(
    String scope,
    String sessionId,
    List<SessionLogEvent> events, {
    String? title,
    bool hasMore = false,
  }) async {
    // Keep the newest: the tail is what a first screen shows.
    final kept = events.length > _maxEvents ? events.sublist(events.length - _maxEvents) : List.of(events);
    var doc = ChatSnapshot(
      events: [
        for (final e in kept)
          {'seq': e.seq, 'time': e.time.millisecondsSinceEpoch, 'type': e.type, 'data': e.data},
      ],
      title: title,
      hasMore: hasMore || kept.length < events.length,
      newestSeq: kept.isEmpty ? null : kept.last.seq,
    );
    // Byte cap: drop the oldest until the masked document fits.
    var docJson = maskCredentials(jsonEncode(doc.toDocument()));
    while (utf8.encode(docJson).length > _maxBytes && doc.events.length > 1) {
      doc = ChatSnapshot(
        events: doc.events.sublist(1),
        title: doc.title,
        hasMore: true,
        newestSeq: doc.newestSeq,
      );
      docJson = maskCredentials(jsonEncode(doc.toDocument()));
    }

    final file = _file(scope, sessionId);
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(docJson, flush: true);
    } on FileSystemException {
      // A full or read-only device degrades to no cache; the snapshot still
      // arrives, only the 0 ms first frame is lost. Never fail the save.
    }
  }

  /// Loads a conversation's cache; null when absent, unreadable or foreign.
  Future<ChatSnapshot?> load(String scope, String sessionId) async {
    final file = _file(scope, sessionId);
    if (!await file.exists()) return null;
    try {
      final raw = jsonDecode(await file.readAsString());
      final doc = ChatSnapshot.fromDocument(raw);
      if (doc == null) return null;
      // Validate every event parses; a single foreign line voids the whole file.
      for (final event in doc.events) {
        if (parseCachedEvent(event) == null) return null;
      }
      return doc;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  /// A display-only projection document (the drawer's session list): the shape
  /// is whatever a `ReadListData`'s `toJson` yields — no message events, no
  /// credentials. Isolated by the same [scopeKey] account + host boundary, so
  /// a sign-out's [clearAccount] drops it alongside the conversation bodies.
  Future<void> saveRaw(String relativePath, Map<String, Object?> doc) async {
    final file = _rawFile(relativePath);
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(maskCredentials(jsonEncode(doc)), flush: true);
    } on FileSystemException {
      // A full or read-only device degrades to no list cache; the live list
      // still loads. Never fail the save.
    }
  }

  /// Reads one [saveRaw] document; null when absent, corrupt or not a map.
  Future<Map<String, Object?>?> loadRaw(String relativePath) async {
    final file = _rawFile(relativePath);
    if (!await file.exists()) return null;
    try {
      final raw = jsonDecode(await file.readAsString());
      return raw is Map ? raw.cast<String, Object?>() : null;
    } on FormatException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  /// [relativePath] is already scope-safe; a leading segment is the scope dir,
  /// the rest is the file. Trailing slashes or `..` are stripped.
  File _rawFile(String relativePath) {
    final cleaned = relativePath.split('/').where((s) => s.isNotEmpty && s != '..').join('/');
    return File(p.join(_root.path, cleaned));
  }

  /// Drops an account's entire cache (a sign-out): its conversations must not
  /// survive into the next account.
  Future<void> clearAccount(String accountScope) async {
    final dir = Directory(p.join(_root.path, _safe(accountScope)));
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } on FileSystemException {}
  }

  File _file(String scope, String sessionId) => File(p.join(_root.path, scope, '${_safe(sessionId)}.json'));

  static String _safe(String segment) {
    var cleaned = segment.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_').replaceAll(RegExp(r'\.{2,}'), '.');
    // Strip leading/trailing dots so the scope cannot escape its directory.
    cleaned = cleaned.replaceFirst(RegExp(r'^\.+'), '').replaceAll(RegExp(r'\.+$'), '');
    return cleaned.length > 80 ? cleaned.substring(cleaned.length - 80) : cleaned;
  }
}

/// The process-wide disk cache as a provider, so a test can redirect it to a
/// temp directory (`overrideWithValue(ChatSnapshotCache.at(dir))`) the same way
/// the in-memory list cache is redirected. The drawer's offline fallback and the
/// live path's write both go through it. The real backing is the same
/// `ChatSnapshotCache.instance()` singleton, so conversation bodies and the
/// session list share one scope and one sign-out cleanup.
final chatSnapshotCacheProvider = FutureProvider<ChatSnapshotCache>((ref) => ChatSnapshotCache.instance());
