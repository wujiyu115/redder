import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/database/app_database.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/providers/account_provider.dart';
import '../../../shared/providers/settings_provider.dart';
import '../../../shared/widgets/reeder_toast.dart';
import '../../article_detail/widgets/reading_shortcuts.dart';
import '../../media/media_launcher.dart';
import '../../podcast_player/podcast_controller.dart';
import '../../source_list/source_list_controller.dart';
import '../article_list_controller.dart';

// Returning from a replacement article cannot rely on the first push's result.
final timelineJumpProvider = StateProvider.autoDispose
    .family<TimelineJump?, String>((ref, timelineId) => null);

void returnToTimeline(
    BuildContext context, WidgetRef ref, String timelineId, TimelineJump jump) {
  final path = '/timeline/$timelineId';
  final stack = GoRouter.of(context).routerDelegate.currentConfiguration;
  if (stack.remove(stack.last).lastOrNull?.matchedLocation == path) {
    final request = ref.read(timelineJumpProvider(timelineId).notifier);
    context.pop();
    request.state = jump;
    request.state = null;
  } else {
    // Articles can also be opened directly from search or history.
    context.pushReplacement(path, extra: jump);
  }
}

Future<void> openArticleExternally(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  try {
    if (uri != null &&
        uri.host.isNotEmpty &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      return;
    }
  } on PlatformException {
    // Some devices have no external browser.
  }
  if (context.mounted) {
    ReederToast.show(
        context, AppLocalizations.of(context)!.browserExternalOpenFailed,
        isError: true);
  }
}

void playArticleMedia(BuildContext context, WidgetRef ref, FeedItem item,
    String timelineId, String? feedTitle) {
  if (resolveMediaKind(item) == MediaKind.audio) {
    final player = ref.read(podcastControllerProvider);
    if (player.hasEpisode && player.audioUrl == item.audioUrl) {
      ref.read(podcastControllerProvider.notifier).togglePlayPause();
      return;
    }
  }
  launchMedia(context, ref, item, timelineId: timelineId, feedTitle: feedTitle);
}

void showArticleNavigationMessage(BuildContext context,
    {required bool previous, bool failed = false}) {
  final l10n = AppLocalizations.of(context)!;
  final message = previous
      ? failed
          ? readingText(
              context, '无法打开上一篇文章', 'Could not open the previous article')
          : readingText(
              context, '已到达时间线开头', 'You’ve reached the start of this timeline')
      : failed
          ? l10n.nextArticleFailed
          : l10n.endOfTimeline;
  ReederToast.show(context, message, isError: failed);
}

/// Reversing the repository cursor keeps the same timeline and visibility filters.
Future<int?> adjacentArticleId(WidgetRef ref, String timelineId, int itemId,
    {required bool newer}) async {
  final tagId = timelineId.startsWith('tag_')
      ? int.tryParse(timelineId.substring(4))
      : null;
  final tag = tagId == null
      ? null
      : await ref.read(tagRepositoryProvider).getTagById(tagId);
  if (!ref.context.mounted) return null;
  final accountId = tag?.isBuiltIn == true
      ? null
      : await ref.read(accountSwitchProvider.notifier).resolve();
  if (!ref.context.mounted) return null;
  final list = articleListControllerProvider(timelineId);
  return ref.read(articleRepositoryProvider).getNextArticleId(
        itemId,
        timelineId: timelineId,
        accountId: accountId,
        oldestFirst: newer,
        unreadOnly: ref.read(hideReadArticlesProvider),
        since: ref.read(timelineSinceProvider),
        recentAsOf: timelineId == 'recent'
            ? (ref.exists(list) ? ref.read(list.notifier).recentAsOf : null) ??
                ref.read(timelineClockProvider)()
            : null,
        readingLength: ref.read(readingLengthProvider(timelineId)),
      );
}
