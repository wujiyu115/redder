import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/l10n/app_localizations.dart';

import '../../shared/providers/avatar_style_preference.dart';
import '../../shared/providers/settings_provider.dart';
import '../article_list/swipe_action.dart';
import '../../shared/widgets/reeder_nav_bar.dart';
import '../../shared/widgets/reeder_option_tile.dart';
import '../../shared/widgets/reeder_scaffold.dart';
import 'settings_list.dart';

class TimelineSettingsPage extends ConsumerWidget {
  const TimelineSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    String localize(String zh, String en) => isZh ? zh : en;
    final avatarStyle = ref.watch(avatarStyleProvider);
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
            data: (s) {
              String label(ArticleSwipeAction action) => switch (action) {
                    ArticleSwipeAction.none => l10n.swipeActionNone,
                    ArticleSwipeAction.toggleRead => l10n.swipeActionRead,
                    ArticleSwipeAction.toggleStar => l10n.swipeActionStar,
                    ArticleSwipeAction.later => l10n.swipeActionLater,
                    ArticleSwipeAction.nextArticle => l10n.nextArticle,
                  };
              Future<void> update({
                String? left,
                String? right,
                String? leftLong,
                String? rightLong,
              }) =>
                  notifier.setSwipeActions(
                    left: left ?? s.swipeLeftAction,
                    right: right ?? s.swipeRightAction,
                    leftLong: leftLong ?? s.swipeLeftLongAction,
                    rightLong: rightLong ?? s.swipeRightLongAction,
                  );
              Widget actionSection(
                String title,
                ArticleSwipeAction selected,
                ValueChanged<ArticleSwipeAction> onSelected,
              ) =>
                  SettingsSection(title: title, children: [
                    for (final action in ArticleSwipeAction.values)
                      ReederOptionTile(
                        label: label(action),
                        isSelected: selected == action,
                        onTap: () => onSelected(action),
                      ),
                  ]);
              return SettingsList(children: [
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
              SettingsSection(title: localize('头像样式', 'Avatar Style'), children: [
                for (final style in AvatarStyle.values)
                  ReederOptionTile(
                    key: ValueKey('avatar-style-${style.name}'),
                    label: switch (style) {
                      AvatarStyle.rounded => localize('圆角', 'Rounded'),
                      AvatarStyle.circle => localize('圆形', 'Circle'),
                      AvatarStyle.square => localize('方形', 'Square'),
                    },
                    isSelected: avatarStyle == style,
                    onTap: () => notifier.setAvatarStyle(style.name),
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
              actionSection(
                l10n.swipeLeftAction,
                ArticleSwipeActionCodec.fromValue(s.swipeLeftAction),
                (action) => update(left: action.value),
              ),
              actionSection(
                l10n.swipeLeftLongAction,
                ArticleSwipeActionCodec.fromValue(s.swipeLeftLongAction),
                (action) => update(leftLong: action.value),
              ),
              actionSection(
                l10n.swipeRightAction,
                ArticleSwipeActionCodec.fromValue(s.swipeRightAction),
                (action) => update(right: action.value),
              ),
              actionSection(
                l10n.swipeRightLongAction,
                ArticleSwipeActionCodec.fromValue(s.swipeRightLongAction),
                (action) => update(rightLong: action.value),
              ),
            ]);
          },
      ),
    );
  }
}
