// AND-FEAT-007: 本机 without a usable key for the picked model does not
// block the screen — only the send; the dialog explains and the draft stays.
// A remote host never sees this gate.

import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/onboarding/api_key_page.dart';
import 'package:dsh_app/ui/providers/xcodex_key_page.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

/// The drawer's workspace read would open a socket without the native engine.
class _Workspaces extends WorkspacesController {
  @override
  WorkspacesState build() => const WorkspacesState(status: WorkspacesStatus.ready, workspaces: []);
}

/// A catalog with nothing callable: no key yet on a fresh local engine.
const _noModels = ModelCatalog(
  defaultSelection: null,
  routableProviders: [],
  groups: [],
  failures: [],
);

Future<void> _typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(
    find.descendant(of: find.byType(Composer), matching: find.byType(TextField)),
    text,
  );
  await tester.pump();
  await tester.tap(find.byIcon(AppIcons.send));
  await pumpFrames(tester);
}

void main() {
  testWidgets('本机 with no key for the model asks for one and keeps the draft', (tester) async {
    final harness = ChatHarness(catalog: _noModels);
    usePhoneView(tester);
    await tester.pumpWidget(testApp(const _HostedChat(), overrides: [...harness.overrides, workspacesProvider.overrideWith(_Workspaces.new)]));
    await pumpFrames(tester);
    // The active host is 本机 by default (ActiveHostController).
    expect(ProviderScope.containerOf(tester.element(find.byType(_HostedChat))).read(activeHostProvider).isLocal, isTrue);

    await _typeAndSend(tester, '你好');
    // The gate stopped the send; nothing was created or delivered.
    expect(harness.sessions.creates, 0);
    expect(harness.controllers.values.every((c) => c.sent.isEmpty), isTrue);
    expect(find.text('先配置模型密钥'), findsOneWidget);
    // The draft is still in the composer.
    final field = tester.widget<TextField>(
      find.descendant(of: find.byType(Composer), matching: find.byType(TextField)),
    );
    expect(field.controller!.text, '你好');
    // Dismissing the dialog leaves everything as it was.
    await tester.tap(find.text('取消'));
    await pumpFrames(tester);
    expect(find.text('先配置模型密钥'), findsNothing);
    expect(
      tester
          .widget<TextField>(find.descendant(of: find.byType(Composer), matching: find.byType(TextField)))
          .controller!
          .text,
      '你好',
    );
  });

  testWidgets('本机 with no key sends the person to the Xcodex key page, not DeepSeek', (tester) async {
    final harness = ChatHarness(catalog: _noModels);
    usePhoneView(tester);
    await tester.pumpWidget(testApp(const _HostedChat(), overrides: [...harness.overrides, workspacesProvider.overrideWith(_Workspaces.new)]));
    await pumpFrames(tester);

    await _typeAndSend(tester, '你好');
    expect(find.textContaining('Xcodex'), findsOneWidget);
    expect(find.textContaining('DeepSeek'), findsNothing);
    await tester.tap(find.text('填写密钥'));
    await pumpFrames(tester);
    expect(find.byType(XcodexKeyPage), findsOneWidget);
    expect(find.byType(ApiKeyPage), findsNothing);
  });

  testWidgets('本机 with a callable model sends without asking', (tester) async {
    // testCatalog defaults to deepseek-official, which it lists as routable.
    final harness = ChatHarness();
    usePhoneView(tester);
    await tester.pumpWidget(testApp(const _HostedChat(), overrides: [...harness.overrides, workspacesProvider.overrideWith(_Workspaces.new)]));
    await pumpFrames(tester);

    await _typeAndSend(tester, '你好');
    expect(find.text('先配置模型密钥'), findsNothing);
    // It created a session and handed the text to the chat controller.
    expect(harness.sessions.creates, 1);
    expect(harness.controllers.values.any((c) => c.sent.contains('你好')), isTrue);
  });

  testWidgets('a remote host never gates on a local model key', (tester) async {
    final harness = ChatHarness(
      catalog: _noModels,
      extra: [
        // A relay host, which answers through its own account.
        activeHostProvider.overrideWith(() => _RelayHost()),
      ],
    );
    usePhoneView(tester);
    await tester.pumpWidget(testApp(const _HostedChat(), overrides: [...harness.overrides, workspacesProvider.overrideWith(_Workspaces.new)]));
    await pumpFrames(tester);
    expect(
      ProviderScope.containerOf(tester.element(find.byType(_HostedChat))).read(activeHostProvider).isLocal,
      isFalse,
    );

    await _typeAndSend(tester, '你好');
    expect(find.text('先配置模型密钥'), findsNothing);
    expect(harness.sessions.creates, 1);
  });
}

class _RelayHost extends ActiveHostController {
  @override
  HostRef build() => const HostRef.relay('mac');
}

/// ChatScreen needs a MaterialApp/ProviderScope from [testApp]; this is the
/// home it wraps.
class _HostedChat extends StatelessWidget {
  const _HostedChat();

  @override
  Widget build(BuildContext context) => const ChatScreen();
}