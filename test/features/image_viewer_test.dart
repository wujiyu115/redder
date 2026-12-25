import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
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

  testWidgets('double tap zooms at the tapped point and restores on double tap',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [cacheImagesProvider.overrideWithValue(false)],
      child: const MaterialApp(
        home: ImageViewerPage(
          imageUrls: ['https://example.invalid/first.jpg'],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final viewer = find.byType(InteractiveViewer);
    final rect = tester.getRect(viewer);
    final tapPoint = rect.center + const Offset(80, 60);
    final local = tapPoint - rect.topLeft;
    final controller =
        tester.widget<InteractiveViewer>(viewer).transformationController!;

    await tester.tapAt(tapPoint);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(tapPoint);
    await tester.pumpAndSettle();

    expect(controller.value.getMaxScaleOnAxis(), closeTo(2.5, 0.01));
    final translation = controller.value.getTranslation();
    expect(translation.x, closeTo(local.dx * (1 - 2.5), 0.5));
    expect(translation.y, closeTo(local.dy * (1 - 2.5), 0.5));
    expect(
      tester.widget<PageView>(find.byType(PageView)).physics,
      isA<NeverScrollableScrollPhysics>(),
    );

    await tester.tapAt(rect.center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(rect.center);
    await tester.pumpAndSettle();

    expect(controller.value.getMaxScaleOnAxis(), closeTo(1, 0.01));
    expect(controller.value.getTranslation().x, closeTo(0, 0.01));
    expect(controller.value.getTranslation().y, closeTo(0, 0.01));
    expect(tester.widget<PageView>(find.byType(PageView)).physics, isNull);
  });

  testWidgets('swipe navigation and close still work after double tap zoom',
      (tester) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () => context.push('/viewer'),
              child: const Text('open'),
            ),
          ),
        ),
        GoRoute(
          path: '/viewer',
          builder: (_, __) => const ImageViewerPage(
            imageUrls: [
              'https://example.invalid/first.jpg',
              'https://example.invalid/second.jpg',
            ],
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(ProviderScope(
      overrides: [cacheImagesProvider.overrideWithValue(false)],
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final viewer = find.byType(InteractiveViewer).hitTestable();
    final center = tester.getCenter(viewer);
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(center);
    await tester.pumpAndSettle();

    await tester.timedDrag(
      find.byType(InteractiveViewer).hitTestable(),
      const Offset(-300, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);

    await tester.tap(find.text('✕'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageViewerPage), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });
}
