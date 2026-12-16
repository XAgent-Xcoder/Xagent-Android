// Disk cache for what the app shows before the Host answers (spec §6.2): the
// drawer's session list, kept per account + host + workspace. Conversation
// bodies live in `ChatStore`, which takes its scope, path safety and credential
// masking from here, so the drawer list, the conversation events and the image
// byte cache share one account boundary and one sign-out cleanup.
//
// The cache is app-private support-directory storage and is sanitized on write:
// high-confidence credential patterns are masked before they touch disk, so a
// leaked or backed-up app directory does not expose a pasted API key or
// bearer token. It holds display projections and message content only — never
// secrets, tokens or login state.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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

  /// The cache's account boundary from a host: the relay's server origin (a
  /// list on one server is not another's), or a fixed token for the on-device
  /// engine, SSH and orca hosts, which have no account. One source of truth so
  /// the drawer list and the conversation store share a scope and a sign-out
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

  /// Drops an account's entire cache (a sign-out): its sessions must not
  /// survive into the next account.
  Future<void> clearAccount(String accountScope) async {
    final dir = Directory(p.join(_root.path, _safe(accountScope)));
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } on FileSystemException {}
  }

  static String _safe(String segment) {
    var cleaned = segment.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_').replaceAll(RegExp(r'\.{2,}'), '.');
    // Strip leading/trailing dots so the scope cannot escape its directory.
    cleaned = cleaned.replaceFirst(RegExp(r'^\.+'), '').replaceAll(RegExp(r'\.+$'), '');
    return cleaned.length > 80 ? cleaned.substring(cleaned.length - 80) : cleaned;
  }
}

/// The process-wide disk cache as a provider, so a test can redirect it to a
/// temp directory (`overrideWithValue(ChatSnapshotCache.at(dir))`) the same way
/// the conversation store is redirected. The drawer's offline fallback and the
/// live path's write both go through it.
final chatSnapshotCacheProvider = FutureProvider<ChatSnapshotCache>((ref) => ChatSnapshotCache.instance());
