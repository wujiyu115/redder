import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../shared/providers/settings_provider.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_option_tile.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import 'settings_list.dart';

class TimelineSettingsPage extends ConsumerWidget {
  const TimelineSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final notifier = ref.read(settingsProvider.notifier);
    return ReederScaffold(
      navBar: ReederNavBar(
        title: l10n.timelineSettingsTitle,
        showBackButton: true,
        onBack: () => context.pop(),
      ),
      body: ref.watch(settingsProvider).when(
            loading: () => Center(child: Text(l10n.loading)),
            error: (_, __) => Center(child: Text(l10n.failedToLoadSettings)),
            data: (s) => SettingsList(children: [
              SettingsSection(title: l10n.sortOrderSection, children: [
                for (final order in ['newest', 'oldest'])
                  ReederOptionTile(
                    label:
                        order == 'newest' ? l10n.newestFirst : l10n.oldestFirst,
                    isSelected: s.sortOrder == order,
                    onTap: () => notifier.setSortOrder(order),
                  ),
              ]),
              SettingsSection(title: l10n.appearance, children: [
                SettingsToggle(
                  title: l10n.compactMode,
                  subtitle: l10n.compactModeDesc,
                  value: s.compactMode,
                  onChanged: (_) => notifier.toggleCompactMode(),
                ),
                SettingsToggle(
                  title: l10n.showThumbnails,
                  value: !s.compactMode && s.showThumbnails,
                  onChanged: s.compactMode
                      ? null
                      : (_) => notifier.toggleShowThumbnails(),
                ),
                SettingsToggle(
                  title: l10n.showFeedIcons,
                  value: !s.compactMode && s.showAvatars,
                  onChanged: s.compactMode
                      ? null
                      : (_) => notifier.toggleShowAvatars(),
                ),
                SettingsToggle(
                  title: l10n.showFolderIcons,
                  subtitle: l10n.showFolderIconsDesc,
                  value: s.showFolderIcons,
                  onChanged: (_) => notifier.toggleShowFolderIcons(),
                  last: true,
                ),
              ]),
              SettingsSection(title: l10n.behaviorSection, children: [
                SettingsToggle(
                  title: l10n.groupByFeed,
                  subtitle: l10n.groupByFeedDesc,
                  value: s.groupByFeed,
                  onChanged: (_) => notifier.toggleGroupByFeed(),
                ),
                SettingsToggle(
                  title: l10n.markAsReadOnScroll,
                  subtitle: l10n.markAsReadOnScrollDesc,
                  value: s.markReadOnScroll,
                  onChanged: (_) => notifier.toggleMarkReadOnScroll(),
                ),
                SettingsToggle(
                  title: l10n.hideReadArticles,
                  subtitle: l10n.hideReadArticlesDesc,
                  value: s.hideReadArticles,
                  onChanged: (_) => notifier.toggleHideReadArticles(),
                  last: true,
                ),
              ]),
            ]),
          ),
    );
  }
}
