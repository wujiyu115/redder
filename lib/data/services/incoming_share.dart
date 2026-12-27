import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/database/app_database.dart';
import '../../data/models/feed.dart';
import '../repositories/tag_repository.dart';

class IncomingShareResult {
  const IncomingShareResult(
      {required this.articleId, required this.laterTagId});

  final int articleId;
  final int laterTagId;
}

class IncomingShareService {
  static const channel = MethodChannel('reeder/incoming_share');
  static const openLater = 'openLater';
  static const openContinueReading = 'openContinueReading';
  static const openUnread = 'openUnread';
  static const share = 'share';
  static const reedLink = 'reedLink';
  static const _feedUrl = 'reeder://shared-links';
  static const _feedTitle = 'Shared links';

  /// Null clears the old account's count on both mobile widgets.
  static Future<void> updateShortcuts(int? unreadCount) async {
    if (unreadCount == null &&
        defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    try {
      await channel.invokeMethod<void>(
        'updateShortcuts',
        {'unreadCount': unreadCount},
      );
    } on MissingPluginException {
      // Widget tests and unsupported platforms have no native share channel.
    } on PlatformException {
      // A shortcut update failure must not interrupt reading or syncing.
    }
  }

  static String? extractUrl(String? text) {
    if (text == null || text.trim().isEmpty) return null;
    final match =
        RegExp(r'https?://[^\s<>"\u0000-\u001f]+', caseSensitive: false)
            .firstMatch(text);
    return match?.group(0)?.replaceFirst(RegExp(r'[.,;:!?)]$'), '');
  }

  static Future<IncomingShareResult?> saveUrl(
      String? text, int? accountId) async {
    final url = extractUrl(text);
    if (url == null) return null;
    final db = AppDatabase.instance;
    final now = DateTime.now();
    final feedQuery = db.select(db.feeds)
      ..where((row) => row.feedUrl.equals(_feedUrl));
    feedQuery.where(accountId == null
        ? (row) => row.accountId.isNull()
        : (row) => row.accountId.equals(accountId));
    final feed = await feedQuery.getSingleOrNull();
    final feedId = feed?.id ??
        await db.into(db.feeds).insert(FeedsCompanion.insert(
              title: _feedTitle,
              feedUrl: _feedUrl,
              siteUrl: const Value(_feedUrl),
              defaultViewer: const Value(ViewerType.browser),
              accountId: Value(accountId),
              createdAt: now,
              updatedAt: now,
            ));
    final itemQuery = db.select(db.feedItems)
      ..where((row) => row.feedId.equals(feedId) & row.url.equals(url));
    itemQuery.where(accountId == null
        ? (row) => row.accountId.isNull()
        : (row) => row.accountId.equals(accountId));
    final existing = await itemQuery.getSingleOrNull();
    final articleId = existing?.id ??
        await db.into(db.feedItems).insert(FeedItemsCompanion.insert(
              feedId: feedId,
              title: url,
              summary: Value(text == url ? null : text),
              url: url,
              publishedAt: now,
              fetchedAt: now,
              createdAt: now,
              accountId: Value(accountId),
            ));
    final later = await TagRepository().getLaterTag(accountId: accountId);
    if (later == null) return null;
    await TagRepository().tagItem(later.id, articleId, accountId: accountId);
    return IncomingShareResult(articleId: articleId, laterTagId: later.id);
  }
}
