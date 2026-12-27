import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/services/storage_cleanup.dart';
import 'package:reeder/features/podcast_player/listen_plan_schedule.dart';
import 'package:reeder/shared/providers/scheduled_tasks_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(AppDatabase.initializeForTesting);
  tearDown(AppDatabase.shutdown);

  test('scheduled drafts catch up on launch, plan creation and reset exit',
      () async {
    final store = ListenPlanStore(null);
    final other = ListenPlanStore(99);
    await store.save('Morning', 15, [], minuteOfDay: 0);
    await other.save('Other', 15, [], minuteOfDay: 0);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(scheduledTasksProvider, (_, __) {});
    Future<void> waitFor(int count) async {
      final deadline = DateTime.now().add(const Duration(seconds: 6));
      while (DateTime.now().isBefore(deadline)) {
        final plans = await store.list();
        if (plans.length == count && plans.every((p) => p.lastRun != null)) {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      fail('Expected $count generated drafts');
    }

    await waitFor(1);
    await store.save('Afternoon', 20, [], minuteOfDay: 0);
    await waitFor(2);
    container.read(resettingDataProvider.notifier).state = true;
    await container.pump();
    await store.save('Night', 30, [], minuteOfDay: 0);
    await pumpEventQueue();
    expect((await store.list()).first.lastRun, isNull);
    container.read(resettingDataProvider.notifier).state = false;
    await waitFor(3);
    expect((await other.list()).single.lastRun, isNull);
  });
}
