import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/models/feed_item.dart';
import 'package:reeder/data/services/article_archive_service.dart';
import 'package:reeder/features/article_detail/article_archive_page.dart';
import 'package:reeder/features/article_detail/widgets/article_action_bar.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';

final _item = FeedItem(
    id: 1,
    feedId: 2,
    title: 'Private title',
    url: 'https://example.test/article',
    publishedAt: DateTime(2026),
    fetchedAt: DateTime(2026),
    createdAt: DateTime(2026),
    contentType: ContentType.article,
    isRead: false,
    isStarred: false);

class _Archive extends ArticleArchiveService {
  String? saved;
  List<ArchivedArticle> entries = [];

  @override
  Future<bool> save(int? account, FeedItem item, String text,
      {String? source}) async {
    saved = text;
    return true;
  }

  @override
  Future<List<ArchivedArticle>> list(int? account) async => entries;

  @override
  Future<String> read(int? account, ArchivedArticle entry) async =>
      'Offline paragraph';

  @override
  Future<void> delete(int? account, ArchivedArticle entry) async =>
      entries = [];
}

void main() {
  late _Archive archive;
  late ProviderContainer container;
  final account = StateProvider<int?>((_) => null);

  setUp(() {
    archive = _Archive();
    container = ProviderContainer(overrides: [
      articleArchiveServiceProvider.overrideWithValue(archive),
      activeAccountIdProvider.overrideWith((ref) async => ref.watch(account)),
    ]);
  });
  tearDown(() => container.dispose());

  Future<void> show(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: ReederTheme(
            data: lightTheme,
            child: CupertinoApp(
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Center(child: child)))));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  testWidgets('archive requires confirmation and saves only displayed text',
      (tester) async {
    await show(
        tester,
        Consumer(
            builder: (context, ref, _) => ArticleActionBar(
                  readingAloud: false,
                  isStarred: false,
                  isRead: true,
                  tagStates: const {},
                  onToggleStar: () {},
                  onToggleTag: (_) {},
                  onMarkAsUnread: () {},
                  onShare: () {},
                  onNextArticle: null,
                  onArchive: () => archiveCurrentText(context, ref,
                      item: _item,
                      content:
                          '<p>One &amp; two</p><script>ignore</script><img src="https://example.test/image"><p>Three</p>'),
                )));
    expect(find.text('Archive current text'), findsNothing);
    await tap(tester, 'More actions');
    await tap(tester, 'Archive current text');
    expect(find.textContaining('WebDAV'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(archive.saved, isNull);
    await tap(tester, 'More actions');
    await tap(tester, 'Archive current text');
    await tap(tester, 'Save');
    expect(archive.saved, 'One & two\n\nThree');
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'independent archive shows bytes, hides old account and confirms deletion',
      (tester) async {
    await tester.runAsync(() async {
      final dir =
          await Directory.systemTemp.createTemp('article_archive_widget');
      try {
        final service = ArticleArchiveService(directory: dir);
        await service.save(null, _item, 'Offline paragraph');
        archive.entries = await service.list(null);
      } finally {
        await dir.delete(recursive: true);
      }
    });
    await show(tester, const ArticleArchiveTile(account: null));
    expect(find.text('${archive.entries.single.bytes} B'), findsOneWidget);
    await tap(tester, 'Local article archive');
    await tap(tester, 'Private title');
    expect(find.text('Offline paragraph'), findsOneWidget);
    container.read(account.notifier).state = 7;
    await tester.pumpAndSettle();
    expect(find.text('Private title'), findsNothing);
    expect(find.text('Offline paragraph'), findsNothing);
    container.read(account.notifier).state = null;
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('Offline paragraph'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(CupertinoIcons.trash));
    await tester.pumpAndSettle();
    await tap(tester, 'Cancel');
    expect(archive.entries, hasLength(1));
    await tester.tap(find.byIcon(CupertinoIcons.trash));
    await tester.pumpAndSettle();
    await tap(tester, 'Delete');
    expect(archive.entries, isEmpty);
    expect(find.textContaining('No snapshots yet'), findsOneWidget);
  });
}
