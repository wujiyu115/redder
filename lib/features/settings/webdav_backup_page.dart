import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../article_detail/reading_store.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_dialog.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_text_field.dart';
import '../../shared/widgets/reeder_toast.dart';
import 'settings_list.dart';
import '../../data/services/reading_position_auto_sync.dart';
import '../../data/services/reading_position_sync.dart';
import '../../data/services/webdav_backup.dart';

final _progressSettings = FutureProvider.autoDispose((ref) async {
  final service = ref.watch(readingPositionSyncProvider);
  final id = await ref.watch(activeAccountIdProvider.future);
  final config = await WebDavBackupService().loadConfig();
  return (
    id: id,
    config: config,
    identity: await service.configuredIdentity(id),
    enabled: await service.isEnabled(id, config: config),
    timelines: await service.timelineEnabled(id),
    automatic: await service.isEnabled(id, config: config, automatic: true),
  );
});

class WebDavBackupPage extends ConsumerStatefulWidget {
  const WebDavBackupPage({super.key});

  @override
  ConsumerState<WebDavBackupPage> createState() => _WebDavBackupPageState();
}

class _WebDavBackupPageState extends ConsumerState<WebDavBackupPage> {
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _identity = TextEditingController();
  final _service = WebDavBackupService();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    ref.listenManual(_progressSettings, (_, state) {
      _identity.text = state.asData?.value.identity ?? '';
    }, fireImmediately: true);
  }

  @override
  void dispose() {
    _url.dispose();
    _username.dispose();
    _password.dispose();
    _identity.dispose();
    super.dispose();
  }

  bool _current(int? id) {
    if (!mounted) return false;
    final state = ref.read(activeAccountIdProvider);
    return !state.isLoading &&
        state.asData != null &&
        state.requireValue == id &&
        ref.read(accountSwitchProvider) == id;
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

  Future<void> _run(Future<void> Function(WebDavConfig, int?) action,
      {(int?,)? progressAccount}) async {
    if (_busy) return;
    final config = _config;
    final t = AppLocalizations.of(context)!;
    if (Uri.tryParse(config.url)?.host.isNotEmpty != true ||
        !config.isValid ||
        (progressAccount != null &&
            !ReadingPositionSyncService.isValidEndpoint(config))) {
      ReederToast.show(context, t.webDavInvalidUrl, isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final account = progressAccount == null
          ? await ref.read(accountSwitchProvider.notifier).resolve()
          : await ref.read(activeAccountIdProvider.future);
      if (!mounted) return;
      if (progressAccount != null &&
          (account != progressAccount.$1 || !_current(account))) {
        return;
      }
      await _service.saveConfig(config);
      if (!mounted) return;
      ref.invalidate(_progressSettings);
      await action(config, account);
      if (mounted) ReederToast.show(context, t.webDavDone);
    } catch (error) {
      if (mounted) {
        ReederToast.show(
            context,
            progressAccount == null
                ? t.errorWithMessage(error.toString())
                : t.syncError,
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleProgressSync(int? id, bool enabled,
      {bool automatic = false, bool? timelines}) async {
    if (_busy || !_current(id)) return;
    final t = AppLocalizations.of(context)!;
    final config = _config;
    if (enabled && !ReadingPositionSyncService.isValidEndpoint(config)) {
      ReederToast.show(context, t.webDavInvalidUrl, isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      final service = ref.read(readingPositionSyncProvider);
      if (timelines != null) {
        await service.setTimelineEnabled(timelines, accountId: id);
        return;
      }
      if (enabled) {
        await service.setIdentity(_identity.text, accountId: id);
        if (!_current(id)) return;
        await _service.saveConfig(config);
      }
      if (_current(id)) {
        await service.setEnabled(enabled,
            accountId: id, config: config, automatic: automatic);
      }
    } catch (_) {
      if (mounted) ReederToast.show(context, t.syncError, isError: true);
    } finally {
      if (mounted) {
        ref.invalidate(_progressSettings);
        setState(() => _busy = false);
      }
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
    await _run((config, account) =>
        _service.restore(config: config, accountId: account));
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final account = ref.watch(activeAccountIdProvider);
    final accountId = account.asData?.value;
    final settings = ref.watch(_progressSettings).asData?.value;
    final switched = ref.watch(accountSwitchProvider);
    final ready = !account.isLoading &&
        account.asData != null &&
        settings != null &&
        settings.id == accountId &&
        switched == accountId;
    final enabled = ready &&
        settings.enabled &&
        settings.config.url == _config.url &&
        settings.config.username == _config.username;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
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
              onChanged: (_) => setState(() {}),
              placeholder: t.webDavUrl,
              keyboardType: TextInputType.url,
              prefix: const Icon(CupertinoIcons.link),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: ReederTextField(
              controller: _username,
              onChanged: (_) => setState(() {}),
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
            onTap: () => _run((config, account) =>
                _service.backup(config: config, accountId: account)),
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
        SettingsSection(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: ReederTextField(
              controller: _identity,
              placeholder: zh
                  ? '跨设备同步标识（本机或无用户名时必填）'
                  : 'Sync ID (required for local or unnamed accounts)',
              readOnly: !ready || enabled || _busy,
              showClearButton: ready && !enabled && !_busy,
              prefix: const Icon(CupertinoIcons.person),
            ),
          ),
          SettingsToggle(
            title: t.webDavReadingSync,
            subtitle: zh
                ? '各设备为同一账号填写相同标识，不同账号请使用不同标识。仅通过 HTTPS 同步文章哈希、进度、阅读模式和时间戳。'
                : 'Use the same ID on each device and a different ID for each account. Only article hashes, progress, view mode and timestamps sync over HTTPS.',
            value: enabled,
            onChanged: _busy || !ready
                ? null
                : (value) => _toggleProgressSync(accountId, value),
          ),
          SettingsToggle(
            title: zh ? '同时同步时间线位置' : 'Include timeline positions',
            subtitle: zh
                ? '在其他设备上从同一篇继续浏览。另存列表、订阅源和文章的哈希、显示选项及时间，不传标题和网址。两端需使用相同的排序和筛选。'
                : 'Resume at the same article with matching filters and sort order. Stores list, feed and article hashes, view options and timestamps separately, without titles or URLs.',
            value: enabled && settings.timelines,
            onChanged: _busy || !enabled
                ? null
                : (value) =>
                    _toggleProgressSync(accountId, true, timelines: value),
          ),
          SettingsToggle(
            title: zh ? '自动同步阅读位置' : 'Automatically sync reading positions',
            subtitle: zh
                ? '仅当前账号，在启动、返回前台和停止阅读后同步。'
                : 'For this account on launch, on resume and after reading.',
            value: enabled && settings.automatic,
            onChanged: _busy || !enabled
                ? null
                : (value) =>
                    _toggleProgressSync(accountId, true, automatic: value),
          ),
          ReederListTile(
            title: t.webDavReadingSyncNow,
            subtitle: t.webDavReadingSyncHint,
            leading: const Icon(CupertinoIcons.arrow_up_arrow_down),
            disabled: _busy || !enabled,
            showSeparator: false,
            onTap: () => _run((config, id) async {
              final result = await ref.read(readingPositionSyncProvider).sync(
                  config: config, accountId: id, isCurrent: () => _current(id));
              if (mounted && result.applied > 0) {
                ref.invalidate(continueReadingProvider(id));
              }
            }, progressAccount: (accountId,)),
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
