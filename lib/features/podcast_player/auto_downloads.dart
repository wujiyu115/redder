import 'package:drift/drift.dart' show Variable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/app_database.dart';
import '../../data/services/article_prefetch.dart';
import '../../data/services/episode_downloads.dart';
import '../../data/services/storage_cleanup.dart';
import '../../data/services/podcast_service.dart';
import '../../shared/providers/account_provider.dart';
import 'podcast_controller.dart';

final autoDownloadsProvider = FutureProvider<void>((ref) async {
  if (ref.watch(resettingDataProvider)) return;
  final account = ref.watch(activeAccountIdProvider);
  final activeId = ref.watch(accountSwitchProvider);
  if (account is! AsyncData<int?> || account.value != activeId) return;
  var stopped = false;
  final manager = ref.read(episodeDownloadsProvider);
  ref.onDispose(() {
    stopped = true;
    manager.stopAutomatic();
  });
  await manageDownloads(manager, activeId,
      active: () => !stopped,
      wifi: onWifi,
      playing: (url) {
        if (!ref.exists(podcastControllerProvider)) return false;
        final player = ref.read(podcastControllerProvider);
        return player.audioUrl == url &&
            (player.isActive || player.status == PlaybackStatus.loading);
      });
});

Future<void> manageDownloads(EpisodeDownloads manager, int? account,
    {required bool Function() active,
    required Future<bool> Function() wifi,
    required bool Function(String) playing}) async {
  final db = AppDatabase.instance;
  final prefs = await db.customSelect(
      '''SELECT p.feed_id, p.download_limit, p.clean_played
    FROM podcast_preferences p JOIN feeds f ON f.id=p.feed_id
    WHERE f.account_id IS ? AND p.download_limit>0''',
      variables: [Variable<int>(account)]).get();
  for (final pref in prefs) {
    if (!active()) return;
    final feed = pref.read<int>('feed_id');
    final limit = pref.read<int>('download_limit');
    final clean = pref.read<int>('clean_played') == 1;
    final records = await db.customSelect('''WITH recent AS (
      SELECT id FROM feed_items WHERE feed_id=? AND account_id IS ?
        AND audio_url IS NOT NULL AND audio_url!='' ORDER BY published_at DESC,id DESC LIMIT ?)
      SELECT a.id,a.audio_url,a.is_starred,d.manual,d.bytes,l.completed,r.id AS recent_id
      FROM feed_items a LEFT JOIN episode_downloads d ON d.article_id=a.id
      LEFT JOIN listening_positions l ON l.article_id=a.id LEFT JOIN recent r ON r.id=a.id
      WHERE a.feed_id=? AND a.account_id IS ? AND a.audio_url IS NOT NULL
      AND (d.article_id IS NOT NULL OR r.id IS NOT NULL)
      ORDER BY a.published_at DESC,a.id DESC''', variables: [
      Variable(feed),
      Variable<int>(account),
      Variable(limit),
      Variable(feed),
      Variable<int>(account)
    ]).get();
    final pending = <int>[];
    for (final row in records) {
      if (!active()) return;
      final id = row.read<int>('id');
      final url = row.read<String>('audio_url');
      if (row.readNullable<int>('manual') == 1 || playing(url)) continue;
      final finished = row.readNullable<int>('completed') == 1;
      if (row.readNullable<int>('recent_id') == null || (finished && clean)) {
        if (row.readNullable<int>('manual') == 0 &&
            row.read<int>('is_starred') == 0) {
          await manager.remove(id);
        }
      } else if (!finished && row.readNullable<int>('bytes') == null) {
        pending.add(id);
      }
    }
    for (final id in pending) {
      if (!active() || !await wifi() || !active()) break;
      final item = await (db.select(db.feedItems)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (item == null ||
          item.audioUrl == null ||
          item.accountId != account ||
          !active() ||
          playing(item.audioUrl!)) {
        continue;
      }
      await manager.start(item, manual: false);
    }
  }
}
