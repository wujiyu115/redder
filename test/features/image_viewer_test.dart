import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reeder/features/image_viewer/image_viewer_page.dart';
import 'package:reeder/shared/providers/settings_provider.dart';

void main() {
  testWidgets('shows the current image caption in the gallery', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [cacheImagesProvider.overrideWithValue(false)],
      child: const MaterialApp(
        home: ImageViewerPage(
          imageUrls: ['https://example.invalid/first.jpg'],
          imageCaptions: ['A useful caption'],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('A useful caption'), findsOneWidget);
  });

  testWidgets('continuous mode keeps the index and loads images lazily',
      (tester) async {
    final urls = List.generate(
      30,
      (index) => 'https://example.invalid/image_$index.jpg',
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [cacheImagesProvider.overrideWithValue(false)],
      child: MaterialApp(
        home: ImageViewerPage(
          imageUrls: urls,
          initialIndex: 4,
          imageCaptions: [
            for (var index = 0; index < urls.length; index++) 'Caption $index',
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('5 / 30'), findsOneWidget);

    await tester.tap(find.text('↕'));
    await tester.pumpAndSettle();

    expect(find.byType(ListView), findsOneWidget);
    expect(find.text('5 / 30'), findsOneWidget);
    expect(find.text('Caption 4'), findsOneWidget);

    final loadedUrls = tester
        .widgetList<Image>(find.byType(Image))
        .map((image) => (image.image as NetworkImage).url)
        .toList();
    expect(loadedUrls, contains(urls[4]));
    expect(loadedUrls, isNot(contains(urls[0])));
    expect(loadedUrls.length, lessThan(8));
  });

  testWidgets('switching from continuous mode back to paged keeps the index',
      (tester) async {
    final urls = List.generate(
      30,
      (index) => 'https://example.invalid/image_$index.jpg',
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [cacheImagesProvider.overrideWithValue(false)],
      child: MaterialApp(
        home: ImageViewerPage(
          imageUrls: urls,
          initialIndex: 4,
          imageCaptions: [
            for (var index = 0; index < urls.length; index++) 'Caption $index',
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('↕'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -1200));
    await tester.pumpAndSettle();
    expect(find.text('7 / 30'), findsOneWidget);
    expect(find.text('Caption 6'), findsOneWidget);

    await tester.tap(find.text('↕'));
    await tester.pumpAndSettle();

    final pageView = tester.widget<PageView>(find.byType(PageView));
    expect(pageView.controller!.page, 6.0);
    expect(find.text('7 / 30'), findsOneWidget);
  });

  testWidgets('grid selection returns to continuous mode at the chosen image',
      (tester) async {
    final urls = List.generate(
      30,
      (index) => 'https://example.invalid/image_$index.jpg',
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [cacheImagesProvider.overrideWithValue(false)],
      child: MaterialApp(
        home: ImageViewerPage(
          imageUrls: urls,
          initialIndex: 4,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('↕'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('▦'));
    await tester.pumpAndSettle();
    expect(find.byType(GridView), findsOneWidget);

    final gridTiles = find.descendant(
      of: find.byType(GridView),
      matching: find.byType(GestureDetector),
    );
    await tester.tap(gridTiles.at(2));
    await tester.pumpAndSettle();

    expect(find.byType(ListView), findsOneWidget);
    expect(find.text('3 / 30'), findsOneWidget);
  });
}
