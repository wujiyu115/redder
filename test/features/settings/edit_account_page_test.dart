import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import 'package:reeder/features/settings/edit_account_page.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/sync_provider.dart';

void main() {
  setUp(AppDatabase.initializeForTesting);
  tearDown(AppDatabase.shutdown);

  testWidgets('Feedbin shows a fixed email and opens a separate login',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    const email = 'alice@example.test';
    final id = await container
        .read(syncRepositoryProvider)
        .addAccount(SyncServiceType.feedbin, username: email);
    await container.read(syncAccountsProvider.notifier).refreshAccounts();
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (_, __) => EditAccountPage(accountId: id)),
      GoRoute(
        path: '/settings/accounts/login/feedbin',
        builder: (_, __) => const Text('New Feedbin login'),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: ReederTheme(
        data: lightTheme,
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text(email), findsOneWidget);
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.obscureText, isTrue);
    expect(field.readOnly, isFalse);
    await tester.tap(find.text('Add Account'));
    await tester.pumpAndSettle();
    expect(find.text('New Feedbin login'), findsOneWidget);
  });
}
