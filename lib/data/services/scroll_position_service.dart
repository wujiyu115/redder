import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../core/utils/app_logger.dart';

import 'reading_position_auto_sync.dart';

final scrollPositionServiceProvider = Provider((ref) => ScrollPositionService(
      onSaved: (accountId) =>
          ref.read(readingPositionAutoSyncProvider).timelineSaved(accountId),
    ));

/// A scope key includes the account, timeline, sort order and active filters.
class ScrollPositionService {
  ScrollPositionService({this.onSaved});
  final void Function(int?)? onSaved;
  static const _log = AppLogger('ScrollPosition');

  Future<void> savePosition({
    required String timelineId,
    required int? accountId,
    required FeedItem item,
    required double itemOffset,
    required double pixels,
  }) async {
    final db = AppDatabase.instance;
    final row = ScrollPositionsCompanion.insert(
      timelineId: timelineId,
      accountId: Value(accountId),
      scrollOffset: Value(pixels),
      lastItemId: Value(item.id),
      itemDate: Value(item.publishedAt),
      itemOffset: Value(itemOffset),
      savedAt: DateTime.now(),
    );
    try {
      await db.into(db.scrollPositions).insert(row,
          onConflict:
              DoUpdate((_) => row, target: [db.scrollPositions.timelineId]));
      onSaved?.call(accountId);
    } catch (error) {
      _log.error('Cannot save timeline position', error: error);
    }
  }

  Future<ScrollPosition?> getPosition(String timelineId) async {
    try {
      final db = AppDatabase.instance;
      return await (db.select(db.scrollPositions)
            ..where((row) => row.timelineId.equals(timelineId)))
          .getSingleOrNull();
    } catch (error) {
      _log.error('Cannot read timeline position', error: error);
      return null;
    }
  }
}
