import 'package:flutter/widgets.dart';

import '../../../core/database/app_database.dart';
import '../../../core/extensions/datetime_ext.dart';
import '../../../data/models/feed_item.dart';
import '../../../l10n/app_localizations.dart';

String articleTimeLabel(BuildContext context, FeedItem item) {
  final age = item.publishedAt.timeAgoCompact;
  final minutes = item.readingTimeMinutes;
  if (minutes == null ||
      minutes <= 0 ||
      item.contentType != ContentType.article ||
      item.audioUrl != null ||
      item.videoUrl != null) {
    return age;
  }
  return '$age · ${AppLocalizations.of(context)!.readingMinutes(minutes)}';
}
