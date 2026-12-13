import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../focus/focusable_button.dart';
import '../../focus/focusable_text_field.dart';
import '../../i18n/strings.g.dart';
import '../../mixins/controller_disposer_mixin.dart';
import '../../services/nas/synology_connection_store.dart';
import '../../services/nas/synology_file_station.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/focused_scroll_scaffold.dart';
import '../../widgets/loading_indicator_box.dart';
import 'async_form_state_mixin.dart';

/// Connects the Synology NAS the media is on, so that deleting a video can
/// take the folder around it along. The connection is only kept once the NAS
/// accepted it and listed its shares.
class SynologySettingsScreen extends StatefulWidget {
  const SynologySettingsScreen({super.key, this.openNas = SynologyFileStation.new});

  final SynologyFileStation Function(SynologyConnection connection) openNas;

  @override
  State<SynologySettingsScreen> createState() => _SynologySettingsScreenState();
}

class _SynologySettingsScreenState extends State<SynologySettingsScreen>
    with AsyncFormStateMixin, ControllerDisposerMixin {
  static const _store = SynologyConnectionStore();

  late final _urlController = createTextEditingController();
  late final _accountController = createTextEditingController();
  late final _passwordController = createTextEditingController();
  final _accountFocus = FocusNode(debugLabel: 'Synology:Account');
  final _passwordFocus = FocusNode(debugLabel: 'Synology:Password');
  final _formKey = GlobalKey<FormState>();

  SynologyConnection? _saved;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _accountFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final saved = await _store.load();
    if (!mounted || saved == null) return;
    setState(() => _saved = saved);
    _urlController.text = saved.baseUrl;
    _accountController.text = saved.account;
  }

  Future<void> _connect() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final connected = await runAsync<bool>(() async {
      final connection = SynologyConnection(
        baseUrl: SynologyConnection.normalizeBaseUrl(_urlController.text)!,
        account: _accountController.text.trim(),
        password: _passwordController.text,
      );
      final nas = widget.openNas(connection);
      try {
        if ((await nas.listShares()).isEmpty) throw const _NoSharesException();
      } finally {
        await nas.close();
      }
      await _store.save(connection);
      return true;
    }, errorMapper: _describeError);
    if (connected == true && mounted) Navigator.of(context).pop();
  }

  Future<void> _disconnect() async {
    await _store.clear();
    if (mounted) Navigator.of(context).pop();
  }

  String _describeError(Object error) => switch (error) {
    _NoSharesException() => t.synology.noShares,
    SynologyException(needsTwoFactor: true) => t.synology.twoFactor,
    SynologyException(isLoginRefused: true) => t.synology.loginRefused,
    _ => t.addServer.couldNotReachServer(error: error.toString()),
  };

  String? _required(String? value) => value == null || value.trim().isEmpty ? t.addServer.required : null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FocusedScrollScaffold(
      title: Text(t.synology.title),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.all(16),
          sliver: SliverToBoxAdapter(
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    t.synology.description,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  FocusableTextFormField(
                    controller: _urlController,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    enabled: !busy,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.next,
                    onFieldSubmitted: (_) => _accountFocus.requestFocus(),
                    decoration: InputDecoration(
                      labelText: t.synology.address,
                      // URL example, intentionally not localized.
                      hintText: 'https://nas.local:5001',
                      prefixIcon: const AppIcon(Symbols.link_rounded, fill: 1),
                    ),
                    validator: (value) =>
                        SynologyConnection.normalizeBaseUrl(value ?? '') == null ? t.addServer.required : null,
                  ),
                  const SizedBox(height: 12),
                  FocusableTextFormField(
                    controller: _accountController,
                    focusNode: _accountFocus,
                    autocorrect: false,
                    enableSuggestions: false,
                    enabled: !busy,
                    textInputAction: TextInputAction.next,
                    onFieldSubmitted: (_) => _passwordFocus.requestFocus(),
                    decoration: InputDecoration(
                      labelText: t.addServer.username,
                      prefixIcon: const AppIcon(Symbols.person_rounded, fill: 1),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 12),
                  FocusableTextFormField(
                    controller: _passwordController,
                    focusNode: _passwordFocus,
                    obscureText: true,
                    enabled: !busy,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: busy ? null : (_) => _connect(),
                    decoration: InputDecoration(
                      labelText: t.addServer.password,
                      prefixIcon: const AppIcon(Symbols.lock_rounded, fill: 1),
                    ),
                    validator: _required,
                  ),
                  const SizedBox(height: 16),
                  FocusableButton(
                    useBackgroundFocus: true,
                    onPressed: busy ? null : _connect,
                    child: FilledButton.icon(
                      onPressed: busy ? null : _connect,
                      icon: busy ? const LoadingIndicatorBox() : const AppIcon(Symbols.login_rounded, fill: 1),
                      label: Text(t.synology.connect),
                    ),
                  ),
                  if (_saved != null) ...[
                    const SizedBox(height: 12),
                    FocusableButton(
                      useBackgroundFocus: true,
                      onPressed: busy ? null : _disconnect,
                      child: OutlinedButton(onPressed: busy ? null : _disconnect, child: Text(t.synology.disconnect)),
                    ),
                  ],
                  ...buildInlineError(theme),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _NoSharesException implements Exception {
  const _NoSharesException();
}
