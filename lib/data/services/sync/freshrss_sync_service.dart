import '../../datasources/remote/freshrss_remote_ds.dart';
import 'reader_sync_service.dart';
import 'sync_models.dart';

/// FreshRSS uses the Reader protocol and the same account-scoped local store.
class FreshRssSyncService extends ReaderSyncService {
  @override
  SyncServiceType get serviceType => SyncServiceType.freshRss;

  @override
  String get serviceName => 'FreshRSS';

  @override
  String get serviceIcon => 'freshrss';

  @override
  FreshRssRemoteDataSource createRemote(String serverUrl) =>
      FreshRssRemoteDataSource(serverUrl: serverUrl);
}
