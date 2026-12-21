// AND-FEAT-007: whether a send needs a model credential, from the engine's
// own catalog — not a copy of the key logic.

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/ui/chat/model_sheet.dart';
import 'package:flutter/material.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../shell/golden_harness.dart' show goldenApp, loadGoldenFonts;

void main() {
  const catalog = ModelCatalog(
    defaultSelection: ModelSelection(provider: 'deepseek-official', model: 'deepseek-v4-pro'),
    routableProviders: ['deepseek-official', 'openai-codex'],
    groups: [ProviderGroup('deepseek-official', 'DeepSeek', [
      ModelInfo(provider: 'deepseek-official', id: 'deepseek-v4-pro', name: 'DeepSeek-V4-Pro'),
    ])],
    failures: [],
  );
  const noCatalog = null;
  const emptyCatalog = ModelCatalog(defaultSelection: null, routableProviders: [], groups: [], failures: []);
  const deepseek = ModelSelection(provider: 'deepseek-official', model: 'deepseek-v4-pro');
  const chatgpt = ModelSelection(provider: 'openai-codex', model: 'gpt-5');
  const custom = ModelSelection(provider: 'my-channel', model: 'm1');

  test('a routable provider needs no credential', () {
    expect(modelNeedsCredentials(catalog, deepseek), isFalse);
    expect(modelNeedsCredentials(catalog, chatgpt), isFalse, reason: 'the subscription grant counts as a credential');
  });

  test('a provider the engine does not list needs a credential', () {
    expect(modelNeedsCredentials(catalog, custom), isTrue);
  });

  test('no catalog is not "missing" (still listing, or no engine)', () {
    expect(modelNeedsCredentials(noCatalog, deepseek), isFalse);
  });

  test('nothing picked: an engine with no callable provider needs a credential', () {
    expect(modelNeedsCredentials(emptyCatalog, null), isTrue, reason: 'fresh local engine, no key yet');
    expect(modelNeedsCredentials(catalog, null), isFalse, reason: 'a provider is callable, nothing to block');
    expect(modelNeedsCredentials(noCatalog, null), isFalse);
  });

  group('the default shown when nothing is picked', () {
    const unkeyed = ModelCatalog(
      defaultSelection: ModelSelection(provider: 'deepseek-official', model: 'deepseek-flash'),
      routableProviders: [],
      groups: [],
      failures: [],
    );

    test('a default the engine still lists is the current model', () {
      expect(servedDefaultSelection(catalog), deepseek);
    });

    test('a default without a usable credential is no model at all', () {
      expect(servedDefaultSelection(unkeyed), isNull, reason: 'fresh local engine: DeepSeek Flash is not offered');
      expect(servedDefaultSelection(noCatalog), isNull);
      expect(servedDefaultSelection(emptyCatalog), isNull);
    });

    Widget chipApp(ModelCatalog catalog) => goldenApp(
      home: Scaffold(body: ModelChip(selection: null, onSelected: (_) {})),
      brightness: Brightness.light,
      overrides: [modelCatalogProvider.overrideWith((ref) async => catalog)],
    );

    testWidgets('the header chip says 选择模型 while the default has no usable credential', (tester) async {
      await tester.runAsync(loadGoldenFonts);
      await tester.pumpWidget(chipApp(unkeyed));
      await tester.pumpAndSettle();
      expect(find.text(appL10n.viewModelSelect), findsOneWidget);
    });

    testWidgets('the header chip names the default once the Host can serve it', (tester) async {
      await tester.runAsync(loadGoldenFonts);
      await tester.pumpWidget(chipApp(catalog));
      await tester.pumpAndSettle();
      expect(find.text('V4 Pro'), findsOneWidget);
    });
  });
}
