import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/l10n.dart';
import '../../state/app_info.dart';
import '../../state/engine_settings_state.dart';
import '../../state/model_defaults_state.dart';
import '../../state/models_state.dart';
import '../../state/providers_state.dart';
import '../common/brief_notice.dart';
import '../common/field_paste.dart';
import '../providers/provider_widgets.dart' show FormBottomBar;
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Xcodex API key entry for 本机. Saving asks the service which models the
/// key reaches and writes them onto the Xcodex channel; while no other model
/// is usable, the first of them becomes the new-chat default.
class XcodexKeyPage extends ConsumerStatefulWidget {
  const XcodexKeyPage({super.key});

  @override
  ConsumerState<XcodexKeyPage> createState() => _XcodexKeyPageState();
}

class _XcodexKeyPageState extends ConsumerState<XcodexKeyPage> with FieldPaste<XcodexKeyPage> {
  final _controller = TextEditingController();
  bool _obscure = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final text = normalizeProviderKey(await readClipboard() ?? '');
    if (text.isEmpty || !mounted) return;
    _controller.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }

  Future<void> _openPlatform() async {
    if (await launchUrl(Uri.parse(AppInfo.xcodexKeys), mode: LaunchMode.externalApplication)) return;
    await Clipboard.setData(const ClipboardData(text: AppInfo.xcodexKeys));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.shellBrowserUrlCopied)));
  }

  void _done() {
    FocusScope.of(context).unfocus();
    Navigator.of(context).pop();
    showBriefNotice(context, context.l10n.shellApiKeyUpdated);
  }

  Future<void> _save() async {
    if (_saving) return;
    final key = normalizeProviderKey(_controller.text);
    final keyError = providerKeyError(key, required: true);
    if (keyError != null) {
      setState(() => _error = keyError);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // Read before the save: a default that already works stays as it is.
      final catalog = ref.read(currentModelCatalogProvider);
      final keepsDefault = catalog != null && !modelNeedsCredentials(catalog, catalog.defaultSelection);
      await ref.read(providerActionsProvider).saveXcodexKey(key);
      if (keepsDefault) return _done();
      ref.invalidate(modelCatalogProvider);
      final fresh = await ref.read(modelCatalogProvider.future);
      // The save invalidated the snapshot; wait for the one that has the channel.
      final provider = xcodexProvider(await ref.read(customProvidersProvider.future));
      final first = provider?.models.firstOrNull;
      final model = first == null ? null : findModel(fresh, ModelSelection(provider: provider!.id, model: first.id));
      final settings = await ref.read(engineSettingsProvider.future);
      final controller = ref.read(engineSettingsProvider.notifier);
      // The effort the model sheet would pick, so the default thinks as it does.
      if (settings != null &&
          model != null &&
          await setDefaultModel(
            controller,
            settings,
            ModelSelection(provider: model.provider, model: model.id, reasoningEffort: startingEffort(model)),
          )) {
        _done();
        return;
      }
      if (mounted) setState(() => _error = context.l10n.xcodexKeyDefaultFailed);
    } catch (error) {
      if (mounted) setState(() => _error = describeProviderError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final key = normalizeProviderKey(_controller.text);
    final error = _error;
    return Stack(
      children: [
        AppPage.list(
          title: l10n.xcodexKeyPageTitle,
          subtitle: Text(l10n.xcodexKeyPageHint),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _controller,
                    obscureText: _obscure,
                    obscuringCharacter: '•',
                    autocorrect: false,
                    enableSuggestions: false,
                    enableIMEPersonalizedLearning: false,
                    keyboardType: TextInputType.visiblePassword,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.password],
                    onSubmitted: (_) => _save(),
                    style: AppType.mono(size: 15, color: theme.colorScheme.onSurface, height: 1.4),
                    decoration: InputDecoration(
                      hintText: 'hv_…',
                      hintStyle: AppType.mono(size: 15, color: colors.textTertiary, height: 1.4),
                      contentPadding: const EdgeInsets.fromLTRB(16, 15, 8, 15),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (key.isEmpty)
                            TextButton(onPressed: _paste, child: Text(l10n.commonPaste))
                          else
                            IconButton(
                              tooltip: l10n.shellClearField,
                              icon: const Icon(AppIcons.close, size: 20),
                              onPressed: _controller.clear,
                            ),
                          IconButton(
                            tooltip: _obscure ? l10n.shellShow : l10n.commonHide,
                            icon: Icon(_obscure ? AppIcons.showSecret : AppIcons.hideSecret, size: 20),
                            onPressed: () => setState(() => _obscure = !_obscure),
                          ),
                          const SizedBox(width: 4),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          error == null ? AppIcons.lock : AppIcons.info,
                          size: 15,
                          color: error == null ? colors.textTertiary : colors.warning,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          error ?? l10n.shellApiKeyEncrypted,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: error == null ? colors.textTertiary : colors.warning,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  GlassSurface(
                    tier: GlassTier.card,
                    borderRadius: AppShape.radiusLg,
                    onTap: _openPlatform,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(l10n.shellGetApiKey, style: theme.textTheme.titleSmall),
                              const SizedBox(height: 2),
                              Text('xcodex.vip/keys', style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Icon(AppIcons.openLink, size: 18, color: colors.textTertiary),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: FormBottomBar.height),
          ],
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: MediaQuery.viewInsetsOf(context).bottom,
          child: FormBottomBar(
            child: FilledButton(
              onPressed: key.isNotEmpty && !_saving ? _save : null,
              child: Text(_saving ? l10n.shellSaving : l10n.commonSave),
            ),
          ),
        ),
      ],
    );
  }
}
