import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_dimensions.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/reeder_list_tile.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import '../source_list/source_list_controller.dart';
import 'settings_list.dart';

typedef OpmlImportResult = ({int count, int total});

class LocalOpmlPreviewPage extends ConsumerStatefulWidget {
  const LocalOpmlPreviewPage({super.key, required this.preview});

  final LocalOpmlPreview preview;

  @override
  ConsumerState<LocalOpmlPreviewPage> createState() =>
      _LocalOpmlPreviewPageState();
}

class _LocalOpmlPreviewPageState extends ConsumerState<LocalOpmlPreviewPage> {
  late final _selected = widget.preview.selectableUrls.toSet();
  bool _busy = false;

  Future<void> _confirm() async {
    if (_busy || _selected.isEmpty) return;
    setState(() => _busy = true);
    final route = ModalRoute.of(context)!;
    final preview = widget.preview;
    var count = 0;
    try {
      count = await preview.owner.importOpml(preview, _selected);
    } catch (_) {
      // The settings page reports a failed import when the count is zero.
    }
    if (!mounted || !route.isActive) return;
    final result = (count: count, total: _selected.length);
    if (route.isCurrent) {
      Navigator.of(context).pop(result);
    } else {
      Navigator.of(context).removeRoute(route, result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context)!;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final preview = widget.preview;
    final active = ref.watch(localOpmlImportProvider) == preview.owner;
    final urls = preview.selectableUrls;
    final existing = preview.feeds.length - urls.length;
    final summary = [
      zh
          ? '可导入 ${urls.length} · 已订阅 $existing'
          : '${urls.length} available · $existing already subscribed',
      if (preview.skipped > 0)
        zh
            ? '已跳过 ${preview.skipped} 个重复或无效的源'
            : 'Skipped ${preview.skipped} duplicate or invalid feeds',
      if (preview.owner.accountId != null)
        zh
            ? '确认后将在当前账号的同步服务上订阅所选源。'
            : 'Confirming subscribes to the selected feeds on this account’s sync service.',
    ].join('\n');
    return PopScope(
      canPop: !_busy,
      child: ReederScaffold(
        navBar: ReederNavBar(
          title: zh ? 'OPML 导入预览' : 'Preview OPML import',
          showBackButton: !_busy,
          onBack: () => Navigator.of(context).pop(),
        ),
        body: !active
            ? Center(child: Text(t.opmlImportFailed))
            : Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                      maxWidth: AppDimensions.maxContentWidth),
                  child: ListView.builder(
                    itemCount: preview.feeds.length + 1,
                    itemBuilder: (_, index) {
                      if (index == 0) {
                        return SettingsToggle(
                          title: zh ? '全选' : 'Select all',
                          subtitle: summary,
                          value: urls.isNotEmpty &&
                              urls.length == _selected.length,
                          onChanged: _busy || urls.isEmpty
                              ? null
                              : (value) => setState(() {
                                    _selected.clear();
                                    if (value) _selected.addAll(urls);
                                  }),
                        );
                      }
                      final feed = preview.feeds[index - 1];
                      final url = feed.feedUrl;
                      final subscribed = !urls.contains(url);
                      return SettingsToggle(
                        title: feed.title,
                        subtitle: [
                          if (subscribed) zh ? '已订阅' : 'Already subscribed',
                          if (feed.folderName != null) feed.folderName!,
                          url,
                        ].join(' · '),
                        value: _selected.contains(url),
                        onChanged: subscribed || _busy
                            ? null
                            : (value) => setState(() {
                                  if (value) {
                                    _selected.add(url);
                                  } else {
                                    _selected.remove(url);
                                  }
                                }),
                      );
                    },
                  ),
                ),
              ),
        bottomBar: Column(mainAxisSize: MainAxisSize.min, children: [
          if (active)
            ReederListTile(
              title: _busy
                  ? t.loading
                  : zh
                      ? '确认导入（${_selected.length}）'
                      : 'Confirm import (${_selected.length})',
              disabled: _busy || _selected.isEmpty,
              onTap: _confirm,
            ),
          ReederListTile(
            title: t.cancel,
            disabled: _busy,
            showSeparator: false,
            onTap: () => Navigator.of(context).pop(),
          ),
        ]),
      ),
    );
  }
}
