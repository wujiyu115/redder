import 'package:drift/drift.dart' hide Column;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/extensions/string_ext.dart';
import '../../../core/theme/app_theme.dart';
import '../../../l10n/app_localizations.dart';
import '../../../shared/providers/account_provider.dart';
import '../../../shared/widgets/reeder_button.dart';
import '../../../shared/widgets/reeder_toast.dart';
import '../../source_list/source_list_controller.dart';

final suggestReaderProvider =
    FutureProvider.autoDispose.family<bool, int>((ref, feedId) async {
  final db = AppDatabase.instance;
  final account = ref.watch(accountSwitchProvider);
  final feed = await (db.select(db.feeds)..where((f) => f.id.equals(feedId)))
      .getSingleOrNull();
  if (feed == null || feed.accountId != account || feed.autoReaderView) {
    return false;
  }
  final ignored = await (db.select(db.homeEntries)
        ..where((e) =>
            e.scope.equals(account ?? 0) & e.name.equals('reader:$feedId')))
      .getSingleOrNull();
  if (ignored != null) return false;
  final rows = await db.customSelect(
      '''SELECT substr(content,1,1500) AS body, substr(summary,1,1500) AS summary
    FROM feed_items WHERE feed_id=$feedId AND account_id IS ${account ?? 'NULL'} AND content_type=0
    AND audio_url IS NULL AND video_url IS NULL ORDER BY published_at DESC,id DESC LIMIT 5''').get();
  if (rows.length < 3) return false;
  final cutoff = RegExp(r'(…|\.{3}|阅读全文|阅读原文|read more|continue reading)\s*$',
      caseSensitive: false);
  final count = rows.where((row) {
    final body = row.readNullable<String>('body')?.plainText ?? '';
    final summary = row.readNullable<String>('summary')?.plainText ?? '';
    final value = body.isEmpty ? summary : body;
    return value.isNotEmpty &&
        value.length < 450 &&
        (body.isEmpty || cutoff.hasMatch(value));
  }).length;
  return count * 4 >= rows.length * 3;
});

class ReaderSuggestion extends ConsumerWidget {
  final FeedItem item;
  final VoidCallback onEnabled;
  const ReaderSuggestion(
      {super.key, required this.item, required this.onEnabled});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final show = ref.watch(suggestReaderProvider(item.feedId)).asData?.value;
    if (show != true) return const SizedBox.shrink();
    final text = AppLocalizations.of(context)!;
    Future<void> choose(bool enable) async {
      final db = AppDatabase.instance;
      try {
        await db.transaction(() async {
          if (!context.mounted ||
              ref.read(accountSwitchProvider) != item.accountId) {
            return;
          }
          if (enable) {
            await (db.update(db.feeds)
                  ..where((f) =>
                      f.id.equals(item.feedId) &
                      (item.accountId == null
                          ? f.accountId.isNull()
                          : f.accountId.equals(item.accountId!))))
                .write(FeedsCompanion(
                    autoReaderView: const Value(true),
                    updatedAt: Value(DateTime.now())));
          }
          await db.into(db.homeEntries).insertOnConflictUpdate(
              HomeEntriesCompanion.insert(
                  scope: item.accountId ?? 0, name: 'reader:${item.feedId}'));
        });
        if (!context.mounted ||
            ref.read(accountSwitchProvider) != item.accountId) {
          return;
        }
        ref.invalidate(suggestReaderProvider(item.feedId));
        if (enable) {
          ref.invalidate(sourceListControllerProvider);
          onEnabled();
        }
      } catch (_) {
        if (context.mounted) {
          ReederToast.show(context, text.homeSaveFailed, isError: true);
        }
      }
    }

    return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(children: [
          Text(text.readerSuggestion,
              style: ReederTheme.of(context).typography.summary),
          Wrap(children: [
            ReederButton.text(
                label: text.enableReader, onPressed: () => choose(true)),
            ReederButton.text(
                label: text.ignoreReader, onPressed: () => choose(false))
          ]),
        ]));
  }
}
