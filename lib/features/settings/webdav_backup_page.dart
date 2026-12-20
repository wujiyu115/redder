import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_text_field.dart';
import '../../shared/widgets/reeder_toast.dart';
import 'settings_list.dart';
import '../../data/services/webdav_backup.dart';

class WebDavBackupPage extends ConsumerStatefulWidget {
  const WebDavBackupPage({super.key});

  @override
  ConsumerState<WebDavBackupPage> createState() => _WebDavBackupPageState();
}

class _WebDavBackupPageState extends ConsumerState<WebDavBackupPage> {
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _service = WebDavBackupService();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final config = await _service.loadConfig();
    if (!mounted) return;
    _url.text = config.url;
    _username.text = config.username;
    _password.text = config.password;
    setState(() {});
  }

  WebDavConfig get _config => WebDavConfig(
        url: _url.text.trim(),
        username: _username.text.trim(),
        password: _password.text,
      );

  Future<void> _run(Future<void> Function(int? account) action) async {
    if (_busy) return;
    final config = _config;
    final t = AppLocalizations.of(context)!;
    if (!config.isValid) {
      ReederToast.show(context, t.webDavInvalidUrl, isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await _service.saveConfig(config);
      final account = await ref.read(accountSwitchProvider.notifier).resolve();
      if (!mounted) return;
      await action(account);
      if (mounted) ReederToast.show(context, t.webDavDone);
    } catch (error) {
      if (mounted) {
        ReederToast.show(context, t.errorWithMessage(error.toString()),
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final t = AppLocalizations.of(context)!;
    final confirmed = await ReederDialog.show<bool>(
      context: context,
      builder: (_) => ReederDialog(
        title: t.webDavRestore,
        message: t.webDavRestoreConfirm,
        actions: [
          ReederDialogAction(label: t.cancel),
          ReederDialogAction(label: t.webDavRestore, value: true),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
        (account) => _service.restore(config: _config, accountId: account));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    return ReederScaffold(
      navBar: ReederNavBar(
        title: t.webDavBackup,
        showBackButton: true,
        onBack: () => context.pop(),
      ),
      body: SettingsList(children: [
        SettingsSection(title: t.webDavConnection, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: ReederTextField(
              controller: _url,
              placeholder: t.webDavUrl,
              keyboardType: TextInputType.url,
              prefix: const Icon(CupertinoIcons.link),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: ReederTextField(
              controller: _username,
              placeholder: t.webDavUsername,
              prefix: const Icon(CupertinoIcons.person),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: ReederTextField(
              controller: _password,
              placeholder: t.webDavPassword,
              obscureText: true,
              prefix: const Icon(CupertinoIcons.lock),
            ),
          ),
        ]),
        SettingsSection(title: t.webDavActions, children: [
          ReederListTile(
            title: t.webDavBackupNow,
            subtitle: t.webDavBackupHint,
            leading: const Icon(CupertinoIcons.cloud_upload),
            disabled: _busy,
            onTap: () => _run((account) =>
                _service.backup(config: _config, accountId: account)),
          ),
          ReederListTile(
            title: t.webDavRestore,
            subtitle: t.webDavRestoreHint,
            leading: const Icon(CupertinoIcons.cloud_download),
            disabled: _busy,
            showSeparator: false,
            onTap: _restore,
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
          child: Text(t.webDavPrivacy,
              style: DefaultTextStyle.of(context).style.copyWith(fontSize: 13)),
        ),
        if (_busy)
          const Center(
              child: Padding(
                  padding: EdgeInsets.all(12),
                  child: CupertinoActivityIndicator())),
        const SizedBox(height: 24),
      ]),
    );
  }
}
