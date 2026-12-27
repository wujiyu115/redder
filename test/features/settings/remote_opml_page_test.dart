import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/core/theme/app_theme.dart';
import 'package:reeder/core/theme/light_theme.dart';
import 'package:reeder/data/services/storage_cleanup.dart';
import 'package:reeder/features/article_detail/widgets/article_link_preview_fetch.dart';
import 'package:reeder/features/settings/remote_opml_page.dart';
import 'package:reeder/features/settings/settings_list.dart';
import 'package:reeder/l10n/app_localizations.dart';
import 'package:reeder/shared/providers/account_provider.dart';

const _list = 'https://8.8.8.8/tracked.opml';
const _news = 'https://8.8.4.4/rss';
const _other = 'https://other.example.org/rss';

class _Transport implements LinkPreviewTransport {
  final requests = <String>[];
  bool extra = false;
  Completer<void>? started;
  Completer<void>? pause;

  @override
  Future<LinkPreviewResponse> get(Uri url,
      {required InternetAddress address,
      required int maxBytes,
      required String acceptHeader,
      required Duration timeout}) async {
    requests.add(url.toString());
    started?.complete();
    if (pause != null) await pause!.future;
    return LinkPreviewResponse(
        statusCode: 200,
        body: utf8.encode(url.toString() == _list
            ? '<opml><body><outline title="News" xmlUrl="$_news"/>'
                '<outline title="Other" xmlUrl="$_other"/>'
                '${extra ? '<outline title="Extra" xmlUrl="https://example.org/new"/>' : ''}'
                '</body></opml>'
            : '<rss version="2.0"><channel><title>News</title></channel></rss>'));
  }
}

void main() {
  final account = StateProvider<int?>((_) => null);
  late _Transport transport;
  late ProviderContainer container;

  setUp(() async {
    await AppDatabase.initializeForTesting();
    transport = _Transport();
    container = ProviderContainer(overrides: [
      activeAccountIdProvider.overrideWith((ref) async => ref.watch(account)),
      remoteOpmlTransportProvider.overrideWithValue(transport),
    ]);
    addTearDown(container.dispose);
  });
  tearDown(AppDatabase.shutdown);

  Future<void> pumpTile(WidgetTester tester) async {
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: ReederTheme(
            data: lightTheme,
            child: const CupertinoApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Center(child: RemoteOpmlTile()),
            ))));
    await tester.pumpAndSettle();
  }

  test('old add and import stay invalid after account and reset round trips',
      () async {
    await container.read(activeAccountIdProvider.future);
    final initial = container.read(remoteOpmlServiceProvider);
    transport.started = Completer<void>();
    transport.pause = Completer<void>();
    final adding = initial.check(_list, add: true);
    await transport.started!.future;
    container.read(account.notifier).state = 9;
    await container.read(activeAccountIdProvider.future);
    container.read(account.notifier).state = null;
    await container.read(activeAccountIdProvider.future);
    transport.pause!.complete();
    await expectLater(adding, throwsStateError);
    final current = container.read(remoteOpmlServiceProvider);
    expect(await current.lists(), isEmpty);
    transport.started = transport.pause = null;
    final preview = await current.check(_list, add: true);
    transport.started = Completer<void>();
    transport.pause = Completer<void>();
    final importing = current.importSelected(preview, {_news});
    await transport.started!.future;
    container.read(resettingDataProvider.notifier).state = true;
    container.read(resettingDataProvider.notifier).state = false;
    transport.pause!.complete();
    await expectLater(importing, throwsStateError);
    final fresh = container.read(remoteOpmlServiceProvider);
    expect(fresh.isLocal(), isTrue);
    expect(await fresh.importSelected(preview, {_news}), 0);
    expect(transport.requests, [_list, _list, _news]);
    final db = AppDatabase.instance;
    expect(await db.select(db.feeds).get(), isEmpty);
  });

  test('an account round trip invalidates a running scheduled check', () async {
    await container.read(activeAccountIdProvider.future);
    final service = container.read(remoteOpmlServiceProvider);
    await service.check(_list, add: true);
    await service.setEnabled((await service.watchLists().first).single, true);
    transport.extra = true;
    transport.started = Completer<void>();
    transport.pause = Completer<void>();
    var notified = false;
    final checking = service.checkDue(notify: (_, __, ___) async {
      notified = true;
    });
    await transport.started!.future;
    for (final id in [9, null]) {
      container.read(account.notifier).state = id;
      await container.read(activeAccountIdProvider.future);
    }
    transport.pause!.complete();
    await checking;
    expect(notified, isFalse);
    final current = container.read(remoteOpmlServiceProvider);
    expect((await current.watchLists().first).single.pendingCount, 0);
  });

  testWidgets('daily checks are optional and show new feeds until reviewed',
      (tester) async {
    await pumpTile(tester);
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Remote OPML lists');
    await tester.enterText(find.byType(EditableText), _list);
    await tap('Add list and preview');
    await tap('Cancel');
    final service = container.read(remoteOpmlServiceProvider);
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => false);
    await tap('Check daily for new feeds');
    expect(
        find.text(
            'Notifications are unavailable. New feeds will still appear here.'),
        findsOneWidget);
    transport.extra = true;
    final counts = <int>[];
    await service.checkDue(notify: (_, n, __) async {
      counts.add(n);
    });
    await tester.pumpAndSettle();
    expect(counts, [1]);
    await tap('1 new feed · Tap to review');
    expect(find.text('Extra'), findsOneWidget);
    await tap('Cancel');
    expect(find.text('1 new feed · Tap to review'), findsNothing);
    expect(find.text('Check for updates'), findsOneWidget);
    await tap('Check daily for new feeds');
    expect(tester.widget<SettingsToggle>(find.byType(SettingsToggle)).value,
        isFalse);
    final db = AppDatabase.instance;
    expect(await db.select(db.feeds).get(), isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets(
      'only local accounts can add, cancel, check, select and confirm a remote list',
      (tester) async {
    container.read(account.notifier).state = 9;
    await pumpTile(tester);
    expect(find.text('Remote OPML lists'), findsNothing);
    container.read(account.notifier).state = null;
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Remote OPML lists');
    await tester.enterText(find.byType(EditableText), _list);
    await tap('Add list and preview');
    expect(find.text(_news), findsOneWidget);
    expect(find.text(_other), findsOneWidget);
    expect(transport.requests, [_list]);
    await tap('Cancel');
    expect(find.text(_list), findsOneWidget);
    await tap('Check for updates');
    await tap('Other');
    expect(transport.requests, [_list, _list]);
    Future<void> recheckAfterInvalidation() async {
      await tester.pumpAndSettle();
      expect(find.text(_news), findsNothing);
      expect(find.text('Confirm import (1)'), findsNothing);
      await tap('Check for updates');
      expect(find.text('Confirm import (2)'), findsOneWidget);
      await tap('Other');
    }

    container.read(account.notifier).state = 9;
    await tester.pumpAndSettle();
    container.read(account.notifier).state = null;
    await recheckAfterInvalidation();
    container.read(resettingDataProvider.notifier).state = true;
    container.read(resettingDataProvider.notifier).state = false;
    await recheckAfterInvalidation();
    await tap('Confirm import (1)');
    expect(transport.requests, [_list, _list, _list, _list, _news]);
    expect(find.text('Imported 1 of 1 feeds'), findsOneWidget);
    await tap('Stop tracking and keep local feeds');
    expect(find.text(_list), findsNothing);
    final db = AppDatabase.instance;
    expect((await db.select(db.feeds).getSingle()).feedUrl, _news);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
