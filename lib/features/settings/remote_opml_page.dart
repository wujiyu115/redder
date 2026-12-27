import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../data/services/notification_service.dart';
import '../../data/services/remote_opml_service.dart';
import '../../data/services/storage_cleanup.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/providers/account_provider.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../../shared/widgets/reeder_text_field.dart';
import '../article_detail/widgets/article_link_preview_fetch.dart';
import '../article_list/article_list_controller.dart';
import '../source_list/source_list_controller.dart';
import 'settings_list.dart';

final remoteOpmlScheduleRevisionProvider = StateProvider<int>((_) => 0);

final remoteOpmlTransportProvider =
    Provider<LinkPreviewTransport>((_) => const IoLinkPreviewTransport());

final remoteOpmlServiceProvider = Provider((ref) {
  var local = ref.watch(activeAccountIdProvider).asData ==
          const AsyncData<int?>(null) &&
      ref.watch(accountSwitchProvider) == null &&
      !ref.watch(resettingDataProvider);
  // A previous request stays invalid even if the local account becomes active again.
  ref.onDispose(() => local = false);
  return RemoteOpmlService(
      isLocal: () => local, transport: ref.watch(remoteOpmlTransportProvider));
});

class _Text {
  _Text.of(BuildContext context)
      : zh = Localizations.localeOf(context).languageCode == 'zh';
  final bool zh;
  String get title => zh ? '远程 OPML 订阅' : 'Remote OPML lists';
  String get hint => zh
      ? '仅限本地账号。可按清单开启每日检查。只提醒新增源，不会自动导入或删除本地源。'
      : 'Local account only. Turn on daily checks for individual lists. New feeds require confirmation. Local feeds are never removed.';
  String get url => zh
      ? '公开 HTTPS 清单地址（不含查询参数）'
      : 'Public HTTPS list URL without query parameters';
  String get add => zh ? '添加清单并预览' : 'Add list and preview';
  String get check => zh ? '检查更新' : 'Check for updates';
  String get daily => zh ? '每日检查新增源' : 'Check daily for new feeds';
  String get alerts => zh
      ? '发现新增时发送本地通知，需手动确认导入。'
      : 'Notify me about new feeds. Import requires confirmation.';
  String get denied => zh
      ? '未获得通知权限，仍会在此页提示新增源。'
      : 'Notifications are unavailable. New feeds will still appear here.';
  String pending(int n) => zh
      ? '有 $n 个新增源，点按查看'
      : '$n new ${n == 1 ? 'feed' : 'feeds'} · Tap to review';
  String get stop => zh ? '取消跟踪，保留本地源' : 'Stop tracking and keep local feeds';
  String get none => zh ? '暂无可新增的 HTTPS 源' : 'No new HTTPS feeds';
  String get failed => zh
      ? '操作失败，请检查地址、清单格式和网络。'
      : 'Could not complete the request. Check the URL, OPML format and connection.';
  String get preview => zh ? '选择要导入的 HTTPS 源' : 'Choose HTTPS feeds to import';
  String confirm(int n) => zh ? '确认导入（$n）' : 'Confirm import ($n)';
  String result(int n, int total) =>
      zh ? '已导入 $n / $total 个源' : 'Imported $n of $total feeds';
}

class RemoteOpmlTile extends ConsumerWidget {
  const RemoteOpmlTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(remoteOpmlServiceProvider).isLocal()) {
      return const SizedBox.shrink();
    }
    final text = _Text.of(context);
    return ReederListTile(
      title: text.title,
      subtitle: text.hint,
      showDisclosure: true,
      onTap: () => Navigator.of(context).push(CupertinoPageRoute<void>(
          builder: (_) => Consumer(builder: (_, ref, __) {
                final service = ref.watch(remoteOpmlServiceProvider);
                return _RemoteOpmlPage(
                    key: ObjectKey(service), service: service);
              }))),
    );
  }
}

class _RemoteOpmlPage extends StatefulWidget {
  const _RemoteOpmlPage({super.key, required this.service});
  final RemoteOpmlService service;

  @override
  State<_RemoteOpmlPage> createState() => _RemoteOpmlPageState();
}

class _RemoteOpmlPageState extends State<_RemoteOpmlPage> {
  final _url = TextEditingController();
  final _selected = <String>{};
  RemoteOpmlPreview? _preview;
  List<RemoteOpmlList> _lists = [];
  StreamSubscription<List<RemoteOpmlList>>? _subscription;
  String? _message;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!widget.service.isLocal()) return;
    _subscription = widget.service.watchLists().listen(
          (lists) => setState(() => _lists = lists),
          onError: (_) => setState(() => _message = _Text.of(context).failed),
        );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _url.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(RemoteOpmlService) action) async {
    if (_busy) return;
    final service = widget.service;
    if (!service.isLocal()) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action(service);
    } catch (_) {
      if (mounted) _message = _Text.of(context).failed;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _scheduleChanged() {
    if (!mounted || !widget.service.isLocal()) return;
    ProviderScope.containerOf(context, listen: false)
        .read(remoteOpmlScheduleRevisionProvider.notifier).state++;
  }

  void _setEnabled(RemoteOpmlList list, bool enabled) {
    _run((service) async {
      await service.setEnabled(list, enabled);
      _scheduleChanged();
      if (enabled && mounted) {
        final granted = await NotificationService.instance.requestPermissions();
        if (!granted && mounted) _message = _Text.of(context).denied;
      }
    });
  }

  void _check(String url, {bool add = false}) {
    FocusScope.of(context).unfocus();
    _run((service) async {
      final preview = await service.check(url, add: add);
      if (!mounted) return;
      if (add) _url.clear();
      _selected
        ..clear()
        ..addAll(preview.additions.map((feed) => feed.feedUrl));
      if (_selected.isEmpty) {
        _message = _Text.of(context).none;
      } else {
        _preview = preview;
      }
    });
  }

  void _import(RemoteOpmlPreview preview) {
    _run((service) async {
      final container = ProviderScope.containerOf(context, listen: false);
      final n = await service.importSelected(preview, _selected);
      if (n > 0) {
        container.invalidate(sourceListControllerProvider);
        container.invalidate(articleListControllerProvider);
      }
      if (!mounted) return;
      _message = _Text.of(context).result(n, _selected.length);
      _preview = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = _Text.of(context);
    final t = AppLocalizations.of(context)!;
    final preview = _preview;
    final local = widget.service.isLocal();
    return ReederScaffold(
      navBar: ReederNavBar(
        title: text.title,
        showBackButton: true,
        onBack: () => Navigator.of(context).pop(),
      ),
      body: !local
          ? Center(child: Text(text.hint))
          : SettingsList(children: [
              if (_busy || _message != null)
                ReederListTile(
                    title: _busy ? t.loading : _message!, showSeparator: false),
              if (preview == null) ...[
                SettingsSection(title: text.url, children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: ReederTextField(
                      controller: _url,
                      placeholder: 'https://example.org/feeds.opml',
                      keyboardType: TextInputType.url,
                      readOnly: _busy,
                      onSubmitted: (value) => _check(value, add: true),
                    ),
                  ),
                  ReederListTile(
                    title: text.add,
                    disabled: _busy,
                    showSeparator: false,
                    onTap: () => _check(_url.text, add: true),
                  ),
                ]),
                for (final list in _lists)
                  SettingsSection(children: [
                    ReederListTile(
                      title: list.pendingCount > 0
                          ? text.pending(list.pendingCount)
                          : text.check,
                      subtitle: list.url,
                      disabled: _busy,
                      onTap: () => _check(list.url),
                    ),
                    SettingsToggle(
                      title: text.daily,
                      subtitle: text.alerts,
                      value: list.enabled,
                      onChanged: _busy
                          ? null
                          : (enabled) => _setEnabled(list, enabled),
                    ),
                    ReederListTile(
                      title: text.stop,
                      disabled: _busy,
                      titleColor: ReederTheme.of(context).destructiveColor,
                      showSeparator: false,
                      onTap: () => _run((service) async {
                        await service.stop(list.url);
                        _scheduleChanged();
                      }),
                    ),
                  ]),
              ] else ...[
                SettingsSection(children: [
                  ReederListTile(title: text.preview, subtitle: preview.list),
                  for (final feed in preview.additions)
                    SettingsToggle(
                      title: feed.title,
                      subtitle: feed.feedUrl,
                      value: _selected.contains(feed.feedUrl),
                      onChanged: _busy
                          ? null
                          : (value) => setState(() {
                                if (value) {
                                  _selected.add(feed.feedUrl);
                                } else {
                                  _selected.remove(feed.feedUrl);
                                }
                              }),
                    ),
                  ReederListTile(
                    title: text.confirm(_selected.length),
                    disabled: _busy || _selected.isEmpty,
                    onTap: () => _import(preview),
                  ),
                  ReederListTile(
                    title: t.cancel,
                    disabled: _busy,
                    showSeparator: false,
                    onTap: () => setState(() => _preview = null),
                  ),
                ]),
              ],
            ]),
    );
  }
}
