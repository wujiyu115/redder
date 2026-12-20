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
}
