// AND-FEAT-007: whether a send needs a model credential, from the engine's
// own catalog — not a copy of the key logic.

import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
