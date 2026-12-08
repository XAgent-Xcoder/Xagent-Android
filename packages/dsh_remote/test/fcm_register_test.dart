import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

// The Android FCM register / unregister REST calls (docs/design §4.4). Only
// the wire shape is asserted here: the request path, the JSON body, and the
// AUTH_REQUIRED failure. No device, no token store, no GMS — those are the
// native and integration layers on top of this.
void main() {
  late HttpServer server;
  late RemoteServerApi api;
  final requests = <(String, String, String)>[]; // (method, path, bodyText)

  Future<void> handle() async {
    server.listen((req) async {
      final body = await utf8.decodeStream(req);
      requests.add((req.method, req.uri.path, body));
      // No bearer: the server answers AUTH_REQUIRED, as agent.xcodex.vip does.
      final ok = req.headers.value(HttpHeaders.authorizationHeader) == 'Bearer tk';
      final response = {if (ok) 'ok': true else 'error': {'code': 'AUTH_REQUIRED', 'message': 'AUTH_REQUIRED'}};
      final res = req.response;
      res.statusCode = ok ? 200 : 401;
      res.write(jsonEncode(response));
      unawaited(res.close());
    });
  }

  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    await handle();
    api = RemoteServerApi('http://127.0.0.1:${server.port}');
  });

  tearDown(() async {
    api.close();
    await server.close(force: true);
  });

  test('register sends { fcmToken, prefs } on POST /api/v1/android/fcm/register', () async {
    await api.fcmRegister(fcmToken: 'token-abc', prefs: {'card': true, 'sound': false}, bearer: 'tk');
    expect(requests.single.$1, 'POST');
    expect(requests.single.$2, '/api/v1/android/fcm/register');
    expect(jsonDecode(requests.single.$3), {
      'fcmToken': 'token-abc',
      'prefs': {'card': true, 'sound': false},
    });
  });

  test('register with empty prefs omits the field', () async {
    await api.fcmRegister(fcmToken: 't', prefs: const {}, bearer: 'tk');
    expect(jsonDecode(requests.single.$3), {'fcmToken': 't'});
  });

  test('unregister sends { fcmToken, runRef } on POST /api/v1/android/fcm/unregister', () async {
    await api.fcmUnregister(fcmToken: 't', runRef: 'run-1', bearer: 'tk');
    expect(requests.single.$2, '/api/v1/android/fcm/unregister');
    expect(jsonDecode(requests.single.$3), {'fcmToken': 't', 'runRef': 'run-1'});
  });

  test('unregister with no runRef sends { fcmToken } only', () async {
    await api.fcmUnregister(fcmToken: 't', bearer: 'tk');
    expect(jsonDecode(requests.single.$3), {'fcmToken': 't'});
  });

  test('a missing bearer surfaces AUTH_REQUIRED', () async {
    try {
      await api.fcmRegister(fcmToken: 't', prefs: const {}, bearer: '');
      fail('should have thrown');
    } on RemoteApiException catch (e) {
      expect(e.code, 'AUTH_REQUIRED');
      expect(e.isAuthFailure, isTrue);
    }
  });
}
