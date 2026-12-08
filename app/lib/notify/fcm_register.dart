// FCM device registration for offline push (docs/design §4.4, Batch 4).
//
// The phone holds one long-lived FCM token (native `fcmToken`). A successful
// `liveActivity/track` round already registered its `(runRef, deviceId)`
// subscription with the Host, so the phone makes no per-round register call —
// only this one, and only when the token, the signed-in relay account, or the
// notification prefs change. The Server then delivers an offline FCM data
// message addressed to this `(deviceId, fcmToken)` pair.
//
// The end-to-end encryption red line holds here too: the register payload
// carries the FCM token and the declassified prefs, never a session id, title
// or prompt. The `runRef ↔ {account, host, sessionId, title}` mapping a later
// push rebuilds from lives in the native `dsh_live` prefs, written by Dart on a
// successful track (see [NotifyChannel.putRunRef]).
//
// [planFcm] is pure and synchronous: it decides the operations (register /
// unregister) from the current inputs and the last registration, and a
// [FcmRegistrar] applies them. The production registrar wraps a
// `RemoteServerApi` and a `NotifyChannel`; tests wrap a recording fake, so no
// live Server or a real device is needed to prove the decision.

/// A successful registration the phone remembers: which token for which
/// account it told the Server about, with the bearer captured at the moment it
/// was made. Replaying that bearer later lets the phone unregister an old
/// account's token even after signing in to a different one.
class FcmRegistration {
  const FcmRegistration({required this.token, required this.bearer, required this.account, required this.prefsVersion});

  final String token;

  /// The Server bearer as it was when [register] succeeded.
  final String bearer;

  /// The relay account key (the signed-in `RelayUser.id`).
  final String account;

  /// The prefs signature at register time; a change re-registers with the same token.
  final int prefsVersion;
}

/// The operations [planFcm] returns; the registrar applies them in order.
sealed class FcmOp {
  const FcmOp();
}

/// Tell the Server this (token, account) pair is live with these prefs.
class FcmRegisterOp extends FcmOp {
  const FcmRegisterOp({required this.token, required this.account, required this.prefs, required this.prefsVersion});

  final String token;
  final String account;
  final Map<String, Object?> prefs;
  final int prefsVersion;
}

/// Drop a remembered registration (its token rotated or its account signed
/// out). The bearer is the one captured at register time, so the call still
/// authenticates to the right account after a later switch.
class FcmUnregisterOp extends FcmOp {
  const FcmUnregisterOp({required this.token, required this.bearer, required this.account});

  final String token;
  final String bearer;
  final String account;
}

/// What a change means: register a new pair, drop an old one, or do nothing.
List<FcmOp> planFcm({
  FcmRegistration? last,
  required bool signedIn,
  required String? token,
  required String? account,
  required String? bearer,
  required Map<String, Object?> prefs,
  required int prefsVersion,
}) {
  // No GMS build (null token) or a signed-out / bearer-less phone cannot
  // register. It never retries or polls: it silently skips, and drops any
  // registration it remembers (so a previous account's token does not linger
  // on the Server after a sign-out).
  if (!signedIn || token == null || account == null || bearer == null) {
    return last == null ? const [] : [FcmUnregisterOp(token: last.token, bearer: last.bearer, account: last.account)];
  }
  if (last == null) return [FcmRegisterOp(token: token, account: account, prefs: prefs, prefsVersion: prefsVersion)];
  // Same token and same account: only a prefs change re-registers (the Server
  // overwrites the pair's prefs keyed by token). A rotation or account switch
  // below first drops the old pair, else it would linger and keep receiving.
  if (last.token == token && last.account == account) {
    return last.prefsVersion == prefsVersion
        ? const []
        : [FcmRegisterOp(token: token, account: account, prefs: prefs, prefsVersion: prefsVersion)];
  }
  return [
    FcmUnregisterOp(token: last.token, bearer: last.bearer, account: last.account),
    FcmRegisterOp(token: token, account: account, prefs: prefs, prefsVersion: prefsVersion),
  ];
}

/// Applies the operations [planFcm] decided. The production side wraps a
/// `RemoteServerApi` and a `NotifyChannel`; tests inject a recording fake.
abstract interface class FcmRegistrar {
  /// Register a (token, account) pair with [bearer].
  Future<void> register(FcmRegisterOp op, {required String bearer});

  /// Drop a remembered pair using the bearer captured at its register.
  Future<void> unregister(FcmUnregisterOp op);
}

/// A stable signature of the notification prefs, so a change re-registers with
/// the same token. Only the six switches that affect offline delivery matter.
int fcmPrefsVersion({
  required bool enabled,
  required bool done,
  required bool failed,
  required bool approval,
  required bool question,
  required bool live,
}) {
  return (enabled ? 1 : 0) +
      2 * (done ? 1 : 0) +
      4 * (failed ? 1 : 0) +
      8 * (approval ? 1 : 0) +
      16 * (question ? 1 : 0) +
      32 * (live ? 1 : 0);
}

/// The declassified prefs the Server uses to decide whether to push. Never a
/// session id, title or prompt.
Map<String, Object?> fcmPrefsMap({
  required bool enabled,
  required bool done,
  required bool failed,
  required bool approval,
  required bool question,
  required bool live,
}) =>
    {
      'enabled': enabled,
      'done': done,
      'failed': failed,
      'approval': approval,
      'question': question,
      'live': live,
    };
