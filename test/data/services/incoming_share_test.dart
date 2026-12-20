import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/repositories/tag_repository.dart';
import 'package:reeder/data/services/incoming_share.dart';

void main() {
  setUp(() async => AppDatabase.initializeForTesting());
  tearDown(() => AppDatabase.shutdown());

  test('extracts a URL and saves it once to Later', () async {
    final db = AppDatabase.instance;
    await TagRepository(db: db).initializeBuiltInTags();

    final first = await IncomingShareService.saveUrl(
        'Read this https://example.com/article.', null);
    final second = await IncomingShareService.saveUrl(
        'Read this https://example.com/article.', null);

    expect(first, isNotNull);
    expect(second?.articleId, first?.articleId);
    expect((await db.select(db.feedItems).get()), hasLength(1));
    expect(IncomingShareService.extractUrl('plain text'), isNull);
  });
}
