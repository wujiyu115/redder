import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reeder/data/datasources/remote/feedly_remote_ds.dart';
import 'package:reeder/data/datasources/remote/inoreader_remote_ds.dart';
import 'package:reeder/data/services/sync/feedly_sync_service.dart';
import 'package:reeder/data/services/sync/inoreader_sync_service.dart';
import 'package:reeder/data/services/sync/subscription_move.dart';
import 'package:reeder/data/services/sync/sync_service.dart';

void main() {
  for (final feedly in [true, false]) {
    group(feedly ? 'FeedlySyncService' : 'InoreaderSyncService', () {
      const id = 'feed/987';
      const title = 'My custom title';
      final prefix = feedly ? 'user/42/category/' : 'user/42/label/';
      final old = '${prefix}Old';
      final target = '${prefix}News/技术';
      final other = '${prefix}Other';
      final requests = <RequestOptions>[];
      late SyncService service;
      late List<String> before;
      late List<String> after;
      late bool failWrite;
      late String updatedTitle;

      setUp(() {
        before = [old];
        after = [target];
        failWrite = false;
        updatedTitle = title;
        requests.clear();
        final dio = Dio();
        if (feedly) {
          final client = FeedlyRemoteDataSource(dio: dio)
            ..setAccessToken('token');
          service = FeedlySyncService(remoteDataSource: client);
        } else {
          final client = InoreaderRemoteDataSource(dio: dio)
            ..setAccessToken('token');
          service = InoreaderSyncService(remoteDataSource: client);
        }
        dio.interceptors.add(InterceptorsWrapper(onRequest: (request, handler) {
          requests.add(request);
          Object data = 'OK';
          if (request.method == 'GET') {
            final categories = requests.length == 1 ? before : after;
            final subscriptions = [
              {
                'id': id,
                'title': requests.length == 1 ? title : updatedTitle,
                'categories': [
                  for (final category in categories)
                    {'id': category, 'label': 'Name'}
                ],
              },
            ];
            data = feedly ? subscriptions : {'subscriptions': subscriptions};
          } else if (failWrite) {
            handler.reject(DioException(requestOptions: request));
            return;
          }
          handler.resolve(
              Response(requestOptions: request, data: data, statusCode: 200));
        }));
      });

      void expectEdit({String? add, String? remove}) {
        expect(
            requests.map((request) => request.method), ['GET', 'POST', 'GET']);
        final edit = requests[1];
        expect(edit.headers['Authorization'], 'Bearer token');
        if (feedly) {
          expect(edit.uri.path, '/v3/subscriptions');
          expect(edit.data, [
            {
              'id': id,
              'title': updatedTitle,
              'categories': [
                for (final category in after) {'id': category}
              ],
            },
          ]);
        } else {
          expect(edit.uri.path, '/reader/api/0/subscription/edit');
          expect(edit.data, {
            's': id,
            'ac': 'edit',
            if (add != null) 'a': add,
            if (remove != null) 'r': remove,
            'T': 'token',
          });
        }
      }

      if (feedly) {
        test('renameFeed edits the existing ID and retains all folders',
            () async {
          before = after = [old, other];
          updatedTitle = 'New title';
          await service.renameFeed(id, updatedTitle);
          expectEdit();
        });

        test('renameFeed fails without unsubscribing if a write fails',
            () async {
          failWrite = true;
          await expectLater(service.renameFeed(id, 'New title'),
              throwsA(isA<DioException>()));
          expect(requests.map((request) => request.method), ['GET', 'POST']);
        });

        test('renameFeed checks the title after writing', () async {
          after = before;
          await expectLater(service.renameFeed(id, 'New title'),
              throwsA(SubscriptionMoveFailure.unconfirmed));
        });

        test('an explicit removeFeed still deletes the subscription', () async {
          await service.removeFeed(id);
          expect(requests.single.method, 'DELETE');
          expect(requests.single.uri.path, '/v3/subscriptions/$id');
        });
      } else {
        test('new labels can resolve to canonical IDs on readback', () async {
          const label = 'user/-/label/News/技术';
          await service.moveFeed(id, label);
          expectEdit(add: label, remove: old);
        });

        test('a label alias cannot remove the current folder', () async {
          await service.moveFeed(id, 'user/-/label/Old');
          expect(requests.single.method, 'GET');
        });
      }

      test('replaces the primary folder and retains other memberships',
          () async {
        before = [old, other];
        after = [target, other];
        await service.moveFeed(id, target);
        expectEdit(add: target, remove: old);
      });

      test('moving to an existing secondary folder does not duplicate it',
          () async {
        before = [old, target];
        await service.moveFeed(id, target);
        expectEdit(remove: old);
      });

      test('moves from the root without removing a label', () async {
        before = [];
        await service.moveFeed(id, target);
        expectEdit(add: target);
      });

      test('moves to root without removing the subscription', () async {
        after = [];
        await service.moveFeed(id, null);
        expectEdit(remove: old);
      });

      test('rejects moving multiple folders to root before writing', () async {
        before = [old, other];
        await expectLater(service.moveFeed(id, null),
            throwsA(SubscriptionMoveFailure.multipleFolders));
        expect(requests.single.method, 'GET');
      });

      test('rejects an unrecognizable primary folder before writing', () async {
        before = ['', other];
        await expectLater(service.moveFeed(id, target),
            throwsA(SubscriptionMoveFailure.unknownFolder));
        expect(requests.single.method, 'GET');
      });

      test('a missing subscription cannot be recreated by a move', () async {
        await expectLater(
            service.moveFeed('feed/missing', target), throwsStateError);
        expect(requests.single.method, 'GET');
      });

      test('no write for the current folder', () async {
        await service.moveFeed(id, old);
        expect(requests.single.method, 'GET');
      });

      test('a failed edit propagates without destructive fallback', () async {
        failWrite = true;
        await expectLater(
            service.moveFeed(id, target), throwsA(isA<DioException>()));
        expect(requests.map((request) => request.method), ['GET', 'POST']);
        if (!feedly) expect(requests.last.data['ac'], 'edit');
      });

      test('a successful response without a category change is rejected',
          () async {
        after = [old];
        await expectLater(service.moveFeed(id, target),
            throwsA(SubscriptionMoveFailure.unconfirmed));
        expect(
            requests.map((request) => request.method), ['GET', 'POST', 'GET']);
      });
    });
  }
}
