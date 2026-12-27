import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:reeder/core/database/app_database.dart';
import 'package:reeder/data/repositories/sync_repository.dart';
import 'package:reeder/data/services/article_archive_service.dart';
import 'package:reeder/data/services/podcast_chapter_service.dart';
import 'package:reeder/data/services/sync/sync_models.dart';
import '../../test_mocks.mocks.dart';

void main() {
  group('SyncRepository', () {
    late MockSyncLocalDataSource mockLocalDs;
    late MockAuthService mockAuthService;
    late SyncRepository repository;

    setUp(() {
      mockLocalDs = MockSyncLocalDataSource();
      mockAuthService = MockAuthService();
      repository = SyncRepository(
        localDs: mockLocalDs,
        authService: mockAuthService,
      );
    });

    group('getAccounts()', () {
      test('should correctly convert SyncAccount to SyncAccountInfo', () async {
        final accounts = [
          SyncAccount(
            id: 1,
            serviceType: 1,
            serverUrl: null,
            username: 'test@example.com',
            isActive: true,
            lastSyncAt: null,
            syncState: null,
            createdAt: DateTime(2024, 1, 1),
          ),
          SyncAccount(
            id: 2,
            serviceType: 2,
            serverUrl: null,
            username: 'user2@example.com',
            isActive: false,
            lastSyncAt: DateTime(2024, 1, 2),
            syncState: null,
            createdAt: DateTime(2024, 1, 1),
          ),
        ];

        when(mockLocalDs.getAllAccounts()).thenAnswer((_) async => accounts);

        final result = await repository.getAccounts();

        expect(result, hasLength(2));
        expect(result[0].id, 1);
        expect(result[0].serviceType, SyncServiceType.feedbin);
        expect(result[0].username, 'test@example.com');
        expect(result[0].isActive, isTrue);
        expect(result[1].id, 2);
        expect(result[1].serviceType, SyncServiceType.feedly);
        expect(result[1].username, 'user2@example.com');
        expect(result[1].isActive, isFalse);
      });
    });

    group('getActiveAccount()', () {
      test('should return SyncAccountInfo when active account exists', () async {
        final account = SyncAccount(
          id: 1,
          serviceType: 1,
          serverUrl: null,
          username: 'test@example.com',
          isActive: true,
          lastSyncAt: null,
          syncState: null,
          createdAt: DateTime(2024, 1, 1),
        );

        when(mockLocalDs.getActiveAccount()).thenAnswer((_) async => account);

        final result = await repository.getActiveAccount();

        expect(result, isNotNull);
        expect(result!.id, 1);
        expect(result.serviceType, SyncServiceType.feedbin);
        expect(result.username, 'test@example.com');
        expect(result.isActive, isTrue);
      });

      test('should return null when no active account exists', () async {
        when(mockLocalDs.getActiveAccount()).thenAnswer((_) async => null);

        final result = await repository.getActiveAccount();

        expect(result, isNull);
      });
    });

    group('addAccount()', () {
      test('should call upsertAccount', () async {
        when(mockLocalDs.upsertAccount(any))
            .thenAnswer((_) async => 1);

        final result = await repository.addAccount(
          SyncServiceType.feedbin,
          username: 'test@example.com',
        );

        expect(result, 1);
        verify(mockLocalDs.upsertAccount(any)).called(1);
      });
    });

    group('removeAccount()', () {
      test('a chapter storage failure prevents account removal', () async {
        final failing = SyncRepository(
          localDs: mockLocalDs,
          authService: mockAuthService,
          chapters: PodcastChapterService(
              directory: () async => throw const FileSystemException('denied')),
        );
        await expectLater(failing.removeAccount(1), throwsA(isA<FileSystemException>()));
        verifyNever(mockLocalDs.deleteAccount(1));
        verifyNever(mockAuthService.deleteCredentials(1));
      });

      test('should delete credentials first then delete account', () async {
        when(mockAuthService.deleteCredentials(any))
            .thenAnswer((_) async {});
        when(mockLocalDs.deleteAccount(any))
            .thenAnswer((_) async => true);

        final directory = await Directory.systemTemp.createTemp('archives-');
        addTearDown(() => directory.delete(recursive: true));
        final snapshots = await Directory('${directory.path}/snapshots').create();
        final removed = await Directory('${snapshots.path}/account-1').create();
        final kept = await Directory('${snapshots.path}/account-2').create();
        repository = SyncRepository(
          localDs: mockLocalDs,
          authService: mockAuthService,
          archives: ArticleArchiveService(directory: directory),
          chapters: PodcastChapterService(directory: () async => directory),
        );
        await repository.removeAccount(1);
        expect(await removed.exists(), isFalse);
        expect(await kept.exists(), isTrue);

        verifyInOrder([
          mockAuthService.deleteCredentials(1),
          mockLocalDs.deleteAccount(1),
        ]);
      });
    });

    group('setActiveAccount()', () {
      test('should call localDs.setActiveAccount', () async {
        when(mockLocalDs.setActiveAccount(any))
            .thenAnswer((_) async {});

        await repository.setActiveAccount(1);

        verify(mockLocalDs.setActiveAccount(1)).called(1);
      });
    });

    group('updateLastSyncAt()', () {
      test('should update only the sync watermark', () async {
        when(mockLocalDs.updateLastSyncAt(any, any)).thenAnswer((_) async {});

        await repository.updateLastSyncAt(1);

        // Delegates to the UPDATE statement: a partial `upsertAccount`
        // companion is rejected by Drift at runtime.
        verify(mockLocalDs.updateLastSyncAt(1, any)).called(1);
        verifyNever(mockLocalDs.upsertAccount(any));
      });
    });

    group('getAccountById()', () {
      test('should return SyncAccountInfo when account exists', () async {
        final account = SyncAccount(
          id: 1,
          serviceType: 1,
          serverUrl: null,
          username: 'test@example.com',
          isActive: true,
          lastSyncAt: null,
          syncState: null,
          createdAt: DateTime(2024, 1, 1),
        );

        when(mockLocalDs.getAccountById(1)).thenAnswer((_) async => account);

        final result = await repository.getAccountById(1);

        expect(result, isNotNull);
        expect(result!.id, 1);
        expect(result.serviceType, SyncServiceType.feedbin);
        expect(result.username, 'test@example.com');
      });

      test('should return null when account does not exist', () async {
        when(mockLocalDs.getAccountById(999)).thenAnswer((_) async => null);

        final result = await repository.getAccountById(999);

        expect(result, isNull);
      });
    });

    group('updateAccount()', () {
      SyncAccount existing() => SyncAccount(
            id: 1,
            serviceType: 3,
            serverUrl: 'https://old.example.com',
            username: 'olduser',
            isActive: true,
            lastSyncAt: DateTime(2024, 1, 2),
            syncState: null,
            createdAt: DateTime(2024, 1, 1),
          );

      test('preserves username when only serverUrl is updated (regression)',
          () async {
        when(mockLocalDs.getAccountById(1))
            .thenAnswer((_) async => existing());
        when(mockLocalDs.upsertAccount(any)).thenAnswer((_) async => 1);

        await repository.updateAccount(1, serverUrl: 'https://new.example.com');

        final captured = verify(mockLocalDs.upsertAccount(captureAny))
            .captured
            .single as SyncAccountsCompanion;
        expect(captured.serverUrl.value, 'https://new.example.com');
        // Previously username would be clobbered to null here.
        expect(captured.username.value, 'olduser');
      });

      test('preserves serverUrl when only username is updated (regression)',
          () async {
        when(mockLocalDs.getAccountById(1))
            .thenAnswer((_) async => existing());
        when(mockLocalDs.upsertAccount(any)).thenAnswer((_) async => 1);

        await repository.updateAccount(1, username: 'newuser');

        final captured = verify(mockLocalDs.upsertAccount(captureAny))
            .captured
            .single as SyncAccountsCompanion;
        expect(captured.username.value, 'newuser');
        expect(captured.serverUrl.value, 'https://old.example.com');
      });

      test('Feedbin cannot change the username of an existing account',
          () async {
        final feedbin =
            existing().copyWith(serviceType: SyncServiceType.feedbin.index);
        when(mockLocalDs.getAccountById(1)).thenAnswer((_) async => feedbin);

        await expectLater(
            repository.updateAccount(1, username: 'newuser'), throwsStateError);
        verifyNever(mockLocalDs.upsertAccount(any));
      });

      test('throws StateError when the account does not exist', () async {
        when(mockLocalDs.getAccountById(42)).thenAnswer((_) async => null);

        expect(
          () => repository.updateAccount(42, username: 'x'),
          throwsA(isA<StateError>()),
        );
      });
    });
  });
}