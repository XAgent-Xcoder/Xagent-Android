// FCM device registration wired to the app's live seams (docs/design §4.4,
// Batch 4). The phone registers its one long-lived FCM token with the Server
// only when the token, the signed-in relay account, or the notification prefs
// change; a rotation or a sign-out first drops the remembered pair so the old
// token does not keep receiving. The decision is [planFcm] (pure, in
// lib/notify/fcm_register.dart); this Notifier is the seam that feeds it the
// real token, the real account, the real prefs and the real bearer.
//
// [fcmRegisterProvider] is mounted once at boot and runs for the app's
// lifetime: it listens the token stream (which emits the current token on
// listen, then each rotation) and re-plans on every account or prefs change.
// The remembered registration lives in the Notifier's `state`, which persists
// because `build()` runs exactly once — every input is observed with
// `ref.listen`, never `ref.watch`, so nothing rebuilds it.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:dsh_remote/dsh_remote.dart' show RemoteServerApi;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../notify/fcm_register.dart';
import '../notify/notify_channel.dart';
import '../remote/relay/relay_backend.dart';
import 'hosts_state.dart';
import 'notify_state.dart';

/// Applies the operations [planFcm] decided. Production wraps the Server REST
/// pair and the native `dsh_live` account; tests inject a recording fake.
class FcmRegistrarImpl implements FcmRegistrar {
  FcmRegistrarImpl(this.api, this.channel);

  final RemoteServerApi api;
  final NotifyChannel channel;

  @override
  Future<void> register(FcmRegisterOp op, {required String bearer}) async {
    // The native layer must know which account its offline cards belong to
    // before a push can rebuild one. A failed setFcmAccount is a skip, not an
    // error: no push can arrive for a card this phone never mapped.
    unawaited(channel.setFcmAccount(op.account));
    await api.fcmRegister(fcmToken: op.token, prefs: op.prefs, bearer: bearer);
  }

  @override
  Future<void> unregister(FcmUnregisterOp op) async {
    await api.fcmUnregister(fcmToken: op.token, bearer: op.bearer);
    // The native mappings for this account go with the token it covered: a
    // later sign-in to a different account must not surface the old one's
    // cards (FcmPushDecision.WrongAccount is the second, independent gate).
    unawaited(channel.clearRunRefs(op.account));
  }
}

/// Registers this phone's FCM token for offline push. `build()` runs once; all
/// inputs are observed, never watched, so the remembered registration
/// ([Notifier.state]) persists across account switches and prefs changes.
class FcmRegisterController extends Notifier<FcmRegistration?> {
  FcmRegistrar? _registrar;
  RelayFcmBackend? _relay;
  String? _lastToken;

  /// Plans run strictly one after another in the order they were triggered, so
  /// each reads `state` fresh and no account change interleaves a token
  /// rotation mid-`register`. A later plan never observes an earlier plan's
  /// incomplete write.
  Future<void>? _pending;

  @override
  FcmRegistration? build() {
    if (Platform.operatingSystem != 'android') return null;
    final channel = ref.read(notifyChannelProvider);
    final relay = ref.read(relayBackendProvider);
    RelayFcmBackend? fcm;
    if (relay is RelayFcmBackend) fcm = relay as RelayFcmBackend;
    _relay = fcm;
    final api = fcm?.fcmApi;
    if (api == null) return null;
    _registrar = FcmRegistrarImpl(api, channel);

    final sub = channel.fcmTokens.listen((token) {
      _lastToken = token;
      _schedulePlan();
    });
    ref.onDispose(() => unawaited(sub.cancel()));
    // Account changes move the pair the token covers (a sign-out drops it).
    ref.listen(relayAccountProvider, (_, _) => _schedulePlan());
    // A prefs change re-registers with the same token and account.
    ref.listen(notifyPrefsProvider, (_, _) => _schedulePlan());
    // The initial registration: run once the token stream emits.
    _schedulePlan();
    return null;
  }

  void _schedulePlan() {
    _pending = (_pending ?? Future<void>.value()).then((_) => _planBody());
  }

  Future<void> _planBody() async {
    final registrar = _registrar;
    final relay = _relay;
    if (registrar == null || relay == null) return;
    final accountState = ref.read(relayAccountProvider);
    // `.value` is null while loading/errored — the plan then skips.
    final acct = accountState.value;
    final signedIn = acct?.signedIn ?? false;
    final account = acct?.user?.id;
    final token = _lastToken;
    String? bearer;
    if (signedIn && account != null) bearer = await relay.fcmBearer();
    // A bearer that cannot be read right now is a skip, not an error: the next
    // sign-in / token rotation re-plans the registration.
    final p = ref.read(notifyPrefsProvider);
    final version = fcmPrefsVersion(
      enabled: p.enabled, done: p.done, failed: p.failed,
      approval: p.approval, question: p.question, live: p.live,
    );
    final map = fcmPrefsMap(
      enabled: p.enabled, done: p.done, failed: p.failed,
      approval: p.approval, question: p.question, live: p.live,
    );
    final ops = planFcm(
      last: state, signedIn: signedIn, token: token, account: account,
      bearer: bearer, prefs: map, prefsVersion: version,
    );
    for (final op in ops) {
      if (!ref.mounted) break;
      if (op is FcmRegisterOp && bearer != null) {
        await registrar.register(op, bearer: bearer);
        state = FcmRegistration(token: op.token, bearer: bearer, account: op.account, prefsVersion: version);
      } else if (op is FcmUnregisterOp) {
        try {
          await registrar.unregister(op);
        } on Object {
          // The cached bearer has since expired (a long-lived session): the
          // Server rejects the drop and the token lingers until it expires
          // server-side. Nothing to do but note it — the pair is dead, and a
          // later re-register supersedes it.
          debugPrint('[fcm-register] unregister ${op.account} failed (stale bearer)');
        }
        state = null;
      }
    }
  }
}

final fcmRegisterProvider = NotifierProvider<FcmRegisterController, FcmRegistration?>(
  FcmRegisterController.new,
);
