import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:purchase_tracker/models/purchase_group.dart';
import 'package:purchase_tracker/models/purchase_item.dart';
import 'package:purchase_tracker/repositories/purchase_repository.dart';
import 'package:purchase_tracker/screens/github_sync_screen.dart';
import 'package:purchase_tracker/services/github_sync_service.dart';
import 'package:purchase_tracker/utils/formatters.dart';

String _encodeGitHubFileResponse(Map<String, dynamic> payload, {String sha = 'sha_1'}) {
  final jsonText = jsonEncode(payload);
  final b64 = base64.encode(utf8.encode(jsonText));
  return jsonEncode({
    'sha': sha,
    'size': utf8.encode(jsonText).length,
    'content': b64,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await CurrencyManager.saveCurrencySymbol('₹');
  });

  group('GitHubSyncService Unit & Conflict Tests', () {
    test('GHS-01: fetchLatestIfAutoSync pulls web changes and replaces local data without pushing back', () async {
      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Local Old Group')]);
      await repo.saveItems([
        PurchaseItem(
          id: 'i_local',
          groupId: 'g1',
          name: 'Helmet',
          plannedPrice: 1500.0,
          category: 'Riding Gear',
        ),
      ]);

      final methodsCalled = <String>[];
      final remotePayload = {
        'app': 'Purchase Tracker',
        'version': '2.3.5',
        'groups': [
          {
            'id': 'g1',
            'name': 'Web Updated Group',
            'isTemplate': false,
            'isPinned': false,
            'createdAt': DateTime(2026, 1, 1).toIso8601String(),
          }
        ],
        'subGroups': [],
        'items': [
          {
            'id': 'i_local',
            'groupId': 'g1',
            'name': 'Helmet',
            'quantity': 1,
            'plannedPrice': 2200.0,
            'actualPrice': 2000.0,
            'category': 'Riding Gear',
            'purchaseDates': [DateTime(2026, 12, 9).toIso8601String()],
            'isCompleted': true,
          }
        ],
        'categories': ['Riding Gear', 'Other'],
      };

      final client = MockClient((request) async {
        methodsCalled.add(request.method);
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse(remotePayload, sha: 'sha_web'), 200);
        }
        return http.Response('Unexpected PUT', 500);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'user', repo: 'repo', token: 'pat_123', autoSync: true),
      );

      final updated = await syncService.fetchLatestIfAutoSync();
      expect(updated, isTrue);
      expect(methodsCalled, equals(['GET']));
      expect((await repo.getGroups()).single.name, equals('Web Updated Group'));
      final items = await repo.getItems();
      expect(items.single.plannedPrice, equals(2200.0));
      expect(items.single.isCompleted, isTrue);
    });

    test('GHS-02: fetchFromGitHub and pushToGitHub fail fast when offline', () async {
      int httpCalls = 0;
      final client = MockClient((_) async {
        httpCalls++;
        return http.Response('unexpected', 500);
      });
      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => false,
      );
      final creds = GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't');

      await expectLater(
        () => syncService.fetchFromGitHub(creds),
        throwsA(predicate((e) => e.toString().contains('No internet connection'))),
      );
      await expectLater(
        () => syncService.pushToGitHub(creds),
        throwsA(predicate((e) => e.toString().contains('No internet connection'))),
      );
      expect(httpCalls, equals(0));
    });

    test('GHS-03: handles 401 unauthorized, 403 forbidden, and 404 not found appropriately', () async {
      int statusToReturn = 401;
      final client = MockClient((_) async => http.Response('err', statusToReturn));
      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      final creds = GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't');

      statusToReturn = 401;
      await expectLater(
        () => syncService.fetchFromGitHub(creds),
        throwsA(predicate((e) => e.toString().contains('401'))),
      );

      statusToReturn = 403;
      await expectLater(
        () => syncService.fetchFromGitHub(creds),
        throwsA(predicate((e) => e.toString().contains('403'))),
      );

      statusToReturn = 404;
      expect(await syncService.fetchFromGitHub(creds), isNull);
    });

    test('GHS-04: falls back to Git Blobs API when file is >1MB and content field is empty', () async {
      final largePayload = {'groups': [], 'items': [{'id': 'big', 'name': 'Large', 'plannedPrice': 10}]};
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/contents/purchases.json')) {
          return http.Response(
            jsonEncode({'sha': 'blob_sha_1', 'size': 1200000, 'content': ''}),
            200,
          );
        }
        if (request.url.path.endsWith('/git/blobs/blob_sha_1')) {
          expect(request.headers['Accept'], equals('application/vnd.github.raw+json'));
          return http.Response(jsonEncode(largePayload), 200);
        }
        return http.Response('Not found', 404);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      final result = await syncService.fetchFromGitHub(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't'),
      );

      expect(result?['_sha'], equals('blob_sha_1'));
      expect((result?['items'] as List).single['id'], equals('big'));
    });

    test('GHS-05: marks 0-byte empty file cleanly as _empty so isRemoteEmpty returns true', () async {
      final client = MockClient((_) async {
        return http.Response(jsonEncode({'sha': 'sha_empty', 'size': 0, 'content': ''}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      final res = await syncService.fetchFromGitHub(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't'),
      );

      expect(res, equals({'_empty': true, '_sha': 'sha_empty'}));
      expect(GitHubSyncService.isRemoteEmpty(res), isTrue);
      expect(GitHubSyncService.isRemoteEmpty(null), isTrue);
      expect(GitHubSyncService.isRemoteEmpty({'groups': [], 'subGroups': [], 'items': []}), isTrue);
    });

    test('GHS-06: pushToGitHub retries 409 and 422 conflicts by re-fetching latest SHA', () async {
      int getCount = 0;
      int putCount = 0;
      final shasSent = <String?>[];

      final client = MockClient((request) async {
        if (request.method == 'GET') {
          getCount++;
          return http.Response(
            _encodeGitHubFileResponse({'groups': [], 'items': []}, sha: 'sha_$getCount'),
            200,
          );
        }
        if (request.method == 'PUT') {
          putCount++;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          shasSent.add(body['sha'] as String?);
          if (putCount == 1) return http.Response('conflict', 409);
          if (putCount == 2) return http.Response('stale', 422);
          return http.Response(jsonEncode({'content': {'sha': 'sha_final'}}), 200);
        }
        return http.Response('err', 500);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      final result = await syncService.pushToGitHub(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't'),
      );

      expect(result.sha, equals('sha_final'));
      expect(result.pushed, isTrue);
      expect(putCount, equals(3));
      expect(shasSent, equals(['sha_1', 'sha_2', 'sha_3']));
    });

    test('GHS-07: pushToGitHub throws after exhausting 3 conflict retries', () async {
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse({'groups': []}, sha: 's1'), 200);
        }
        return http.Response('conflict', 409);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );

      await expectLater(
        () => syncService.pushToGitHub(GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't')),
        throwsA(predicate((e) => e.toString().contains('Sync conflict (409)'))),
      );
    });

    test('GHS-08: pushIfAutoSyncEnabled keeps changes strictly local when off, pushes when on', () async {
      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'My Group')]);

      int putCount = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse({'groups': [], 'items': []}, sha: 's1'), 200);
        }
        putCount++;
        return http.Response(jsonEncode({'content': {'sha': 's2'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );

      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: false),
      );
      expect((await syncService.pushIfAutoSyncEnabled()).pushed, isFalse);
      expect(putCount, equals(0));

      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true),
      );
      expect((await syncService.pushIfAutoSyncEnabled()).pushed, isTrue);
      expect(putCount, equals(1));
    });

    test('GHS-10: skips unnecessary GitHub PUT when only exportedAt differs from last synced snapshot', () async {
      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'My Group')]);

      int putCount = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse({'groups': [], 'items': []}, sha: 's1'), 200);
        }
        putCount++;
        return http.Response(jsonEncode({'content': {'sha': 's2'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      final creds = GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true);
      await syncService.saveCredentials(creds);

      await syncService.pushToGitHub(creds);
      expect(putCount, equals(1));

      // Second push without data changes (only exportedAt changes) should skip PUT
      await syncService.pushToGitHub(creds);
      expect(putCount, equals(1));
    });

    test('GHS-11: round-trips customCategoryIcons, currencySymbol, and unknown top-level fields across sync', () async {
      final remotePayload = {
        'app': 'Purchase Tracker',
        'version': '2.3.6',
        'exportedAt': '2026-10-01T10:00:00.000',
        'groups': [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false}
        ],
        'subGroups': [],
        'categories': ['Food & Dining', 'Other'],
        'customCategoryIcons': {'Food & Dining': 'restaurant'},
        'currencySymbol': '\$',
        'customExtraField': {'fromWeb': 42},
        'items': [],
      };

      Map<String, dynamic>? pushedPayload;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse(remotePayload, sha: 's1'), 200);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        pushedPayload = jsonDecode(utf8.decode(base64.decode(body['content'] as String)))
            as Map<String, dynamic>;
        return http.Response(jsonEncode({'content': {'sha': 's2'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      final creds = GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true);
      await syncService.saveCredentials(creds);

      // Pull from remote
      final updated = await syncService.fetchLatestIfAutoSync();
      expect(updated, isTrue);
      expect(CurrencyManager.currentSymbol, equals('\$'));

      // Make a local change and push back
      final repo = PurchaseRepository();
      await repo.saveRegularGroups([PurchaseGroup(id: 'g1', name: 'Trip Updated')]);
      await syncService.pushToGitHub(creds);

      expect(pushedPayload, isNotNull);
      expect(pushedPayload!['currencySymbol'], equals('\$'));
      expect(pushedPayload!['customCategoryIcons'], equals({'Food & Dining': 'restaurant'}));
      expect(pushedPayload!['customExtraField'], equals({'fromWeb': 42}));
    });

    test('GHS-12: pushToGitHub uses persisted SHA, merges on 409/422 conflict, applies locally, and pushes with new remote SHA', () async {
      final basePayload = {
        'app': 'Purchase Tracker',
        'version': '2.3.6',
        'exportedAt': '2026-10-01T10:00:00.000',
        'groups': [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false, 'createdAt': '2026-01-01T00:00:00.000'},
        ],
        'subGroups': [],
        'categories': ['Other'],
        'currencySymbol': '₹',
        'items': [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Jacket', 'quantity': 1, 'plannedPrice': 1000.0, 'category': 'Other'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Helmet', 'quantity': 1, 'plannedPrice': 2000.0, 'category': 'Other'},
        ],
      };

      final remoteUpdatedPayload = {
        'app': 'Purchase Tracker',
        'version': '2.3.6',
        'exportedAt': '2026-10-01T11:00:00.000',
        'groups': [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false, 'createdAt': '2026-01-01T00:00:00.000'},
        ],
        'subGroups': [],
        'categories': ['Other'],
        'currencySymbol': '₹',
        'items': [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Jacket', 'quantity': 1, 'plannedPrice': 1000.0, 'category': 'Other'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Helmet Remote Updated', 'quantity': 1, 'plannedPrice': 2500.0, 'category': 'Other'},
        ],
      };

      final requests = <String>[];
      final putShas = <String?>[];
      Map<String, dynamic>? finalPushed;

      final client = MockClient((request) async {
        requests.add(request.method);
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse(remoteUpdatedPayload, sha: 'sha_remote_2'), 200);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        putShas.add(body['sha'] as String?);
        if (putShas.length == 1) {
          return http.Response(jsonEncode({'message': 'sha mismatch'}), 409);
        }
        finalPushed = jsonDecode(utf8.decode(base64.decode(body['content'] as String)))
            as Map<String, dynamic>;
        return http.Response(jsonEncode({'content': {'sha': 'sha_merged_3'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      final creds = GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true);
      await syncService.saveCredentials(creds);

      // Seed local from base and persist SHA + base snapshot
      await syncService.syncWithResolution(
        creds,
        remoteData: {...basePayload, '_sha': 'sha_base_1'},
        mode: ConflictResolution.useRemote,
      );

      // Local edit on i1 only
      final repo = PurchaseRepository();
      final localItems = await repo.getItems();
      final i1 = localItems.firstWhere((i) => i.id == 'i1');
      final i2 = localItems.firstWhere((i) => i.id == 'i2');
      await repo.saveItems([
        i1.copyWith(plannedPrice: 1200.0),
        i2,
      ]);

      final pushResult = await syncService.pushToGitHub(creds);

      expect(pushResult.sha, equals('sha_merged_3'));
      expect(pushResult.pushed, isTrue);
      expect(pushResult.mergedLocally, isTrue);
      // Direct PUT with persisted sha_base_1, then GET on 409, then PUT with sha_remote_2
      expect(requests, equals(['PUT', 'GET', 'PUT']));
      expect(putShas, equals(['sha_base_1', 'sha_remote_2']));
      expect(finalPushed, isNotNull);
      final pushedItems = finalPushed!['items'] as List;
      expect(pushedItems.firstWhere((x) => x['id'] == 'i1')['plannedPrice'], equals(1200.0));
      expect(pushedItems.firstWhere((x) => x['id'] == 'i2')['name'], equals('Helmet Remote Updated'));
      expect(pushedItems.firstWhere((x) => x['id'] == 'i2')['plannedPrice'], equals(2500.0));

      // Local storage and persisted SHA/snapshot are also updated
      final storedItems = await repo.getItems();
      expect(storedItems.firstWhere((x) => x.id == 'i2').name, equals('Helmet Remote Updated'));
      expect(await syncService.loadLastSyncedSha(), equals('sha_merged_3'));
    });

    test('GHS-13: offline edit persists dirty flag and fetchLatestIfAutoSync merges instead of overwriting', () async {
      final basePayload = {
        'app': 'Purchase Tracker',
        'version': '2.3.6',
        'exportedAt': '2026-10-01T10:00:00.000',
        'groups': [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false, 'createdAt': '2026-01-01T00:00:00.000'},
        ],
        'subGroups': [],
        'categories': ['Other'],
        'currencySymbol': '₹',
        'items': [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Jacket', 'quantity': 1, 'plannedPrice': 1000.0, 'category': 'Other'},
        ],
      };
      final remoteWhileOffline = {
        ...basePayload,
        'items': [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Jacket', 'quantity': 1, 'plannedPrice': 1000.0, 'category': 'Other'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Added Remotely', 'quantity': 1, 'plannedPrice': 500.0, 'category': 'Other'},
        ],
      };

      bool isOnline = true;
      Map<String, dynamic>? pushedAfterReconnect;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse(remoteWhileOffline, sha: 'sha_rem_2'), 200);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        pushedAfterReconnect = jsonDecode(utf8.decode(base64.decode(body['content'] as String)))
            as Map<String, dynamic>;
        return http.Response(jsonEncode({'content': {'sha': 'sha_synced_3'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => isOnline,
      );
      final creds = GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true);
      await syncService.saveCredentials(creds);
      await syncService.syncWithResolution(
        creds,
        remoteData: {...basePayload, '_sha': 'sha_base_1'},
        mode: ConflictResolution.useRemote,
      );

      // Go offline and make a local edit
      isOnline = false;
      final repo = PurchaseRepository();
      final items = await repo.getItems();
      await repo.saveItems([
        ...items,
        PurchaseItem(id: 'i_offline', groupId: 'g1', name: 'Offline Item', plannedPrice: 300.0, category: 'Other'),
      ]);

      await expectLater(() => syncService.pushIfAutoSyncEnabled(), throwsException);
      expect(await syncService.hasPendingChanges(), isTrue);

      // New service instance simulates app restart while connectivity returns
      isOnline = true;
      final restartedService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => isOnline,
      );
      expect(await restartedService.hasPendingChanges(), isTrue);

      final updated = await restartedService.fetchLatestIfAutoSync();
      expect(updated, isTrue);
      expect(await restartedService.hasPendingChanges(), isFalse);

      final finalItems = await repo.getItems();
      expect(finalItems.map((i) => i.id), containsAll(['i1', 'i_offline', 'i2']));
      expect(pushedAfterReconnect, isNotNull);
      expect(
        (pushedAfterReconnect!['items'] as List).map((i) => i['id']),
        containsAll(['i1', 'i_offline', 'i2']),
      );
    });

    test('GHS-14: repeated remote changes across conflict and subsequent sync preserve newest remote value via updated base snapshot', () async {
      final basePayload = {
        'app': 'Purchase Tracker',
        'version': '2.3.6',
        'exportedAt': '2026-10-01T10:00:00.000',
        'groups': [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false, 'createdAt': '2026-01-01T00:00:00.000'},
        ],
        'subGroups': [],
        'categories': ['Other'],
        'currencySymbol': '₹',
        'items': [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Jacket', 'quantity': 1, 'plannedPrice': 1000.0, 'category': 'Other'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Helmet v1', 'quantity': 1, 'plannedPrice': 2000.0, 'category': 'Other'},
        ],
      };

      final remoteV2 = {
        ...basePayload,
        'currencySymbol': '\$',
        'items': [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Jacket', 'quantity': 1, 'plannedPrice': 1000.0, 'category': 'Other'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Helmet v2', 'quantity': 1, 'plannedPrice': 2000.0, 'category': 'Other'},
        ],
      };

      final remoteV3 = {
        ...basePayload,
        'currencySymbol': '€',
        'items': [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Jacket', 'quantity': 1, 'plannedPrice': 1000.0, 'category': 'Other'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Helmet v3', 'quantity': 1, 'plannedPrice': 2000.0, 'category': 'Other'},
        ],
      };

      int getCount = 0;
      int putCount = 0;
      final putShas = <String?>[];
      Map<String, dynamic>? finalPushed;

      final client = MockClient((request) async {
        if (request.method == 'GET') {
          getCount++;
          if (getCount == 1) {
            return http.Response(_encodeGitHubFileResponse(remoteV2, sha: 'sha_2'), 200);
          }
          return http.Response(_encodeGitHubFileResponse(remoteV3, sha: 'sha_3'), 200);
        }
        putCount++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        putShas.add(body['sha'] as String?);
        if (putCount <= 2) {
          return http.Response(jsonEncode({'message': 'conflict'}), 409);
        }
        finalPushed = jsonDecode(utf8.decode(base64.decode(body['content'] as String)))
            as Map<String, dynamic>;
        return http.Response(jsonEncode({'content': {'sha': 'sha_4'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      final creds = GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true);
      await syncService.saveCredentials(creds);
      await syncService.syncWithResolution(
        creds,
        remoteData: {...basePayload, '_sha': 'sha_1'},
        mode: ConflictResolution.useRemote,
      );

      // Local edits i1 only
      final repo = PurchaseRepository();
      final items = await repo.getItems();
      await repo.saveItems([
        items.firstWhere((i) => i.id == 'i1').copyWith(plannedPrice: 1200.0),
        items.firstWhere((i) => i.id == 'i2'),
      ]);

      final res = await syncService.pushToGitHub(creds);
      expect(res.sha, equals('sha_4'));
      expect(res.mergedLocally, isTrue);
      expect(putShas, equals(['sha_1', 'sha_2', 'sha_3']));
      expect(finalPushed, isNotNull);
      expect(finalPushed!['currencySymbol'], equals('€'));
      final finalItems = finalPushed!['items'] as List;
      expect(finalItems.firstWhere((i) => i['id'] == 'i1')['plannedPrice'], equals(1200.0));
      expect(finalItems.firstWhere((i) => i['id'] == 'i2')['name'], equals('Helmet v3'));
      expect(await syncService.loadLastSyncedSha(), equals('sha_4'));
    });

    test('GHS-15: does not clear dirty flag when a concurrent local mutation happens during pushToGitHub', () async {
      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Trip')]);

      final putStarted = Completer<void>();
      final allowPutFinish = Completer<void>();

      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse({'groups': [], 'items': []}, sha: 's1'), 200);
        }
        putStarted.complete();
        await allowPutFinish.future;
        return http.Response(jsonEncode({'content': {'sha': 's2'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      final creds = GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true);
      await syncService.saveCredentials(creds);
      await syncService.setPendingChanges(true);

      final pushFuture = syncService.pushToGitHub(creds);
      await putStarted.future;

      // Simulate concurrent local edit while PUT is in flight
      GitHubSyncService.markLocalMutation();
      allowPutFinish.complete();

      final result = await pushFuture;
      expect(result.pushed, isTrue);
      expect(await syncService.hasPendingChanges(), isTrue);
    });

    test('GHS-16: repository edit saved while PUT is in flight survives a 409 conflict merge', () async {
      final basePayload = {
        'app': 'Purchase Tracker',
        'version': '2.3.6',
        'exportedAt': '2026-10-01T10:00:00.000',
        'groups': [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false, 'createdAt': '2026-01-01T00:00:00.000'},
        ],
        'subGroups': [],
        'categories': ['Other'],
        'currencySymbol': '₹',
        'items': [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Jacket', 'quantity': 1, 'plannedPrice': 1000.0, 'category': 'Other'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Helmet Old', 'quantity': 1, 'plannedPrice': 2000.0, 'category': 'Other'},
        ],
      };

      final remoteUpdatedPayload = {
        ...basePayload,
        'items': [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Jacket', 'quantity': 1, 'plannedPrice': 1000.0, 'category': 'Other'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Helmet Remote Updated', 'quantity': 1, 'plannedPrice': 2500.0, 'category': 'Other'},
        ],
      };

      final firstPutStarted = Completer<void>();
      final allowFirstPutFinish = Completer<void>();
      int putCount = 0;
      Map<String, dynamic>? finalPushed;

      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse(remoteUpdatedPayload, sha: 'sha_remote_2'), 200);
        }
        putCount++;
        if (putCount == 1) {
          firstPutStarted.complete();
          await allowFirstPutFinish.future;
          return http.Response(jsonEncode({'message': 'conflict'}), 409);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        finalPushed = jsonDecode(utf8.decode(base64.decode(body['content'] as String)))
            as Map<String, dynamic>;
        return http.Response(jsonEncode({'content': {'sha': 'sha_merged_3'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      final creds = GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true);
      await syncService.saveCredentials(creds);
      await syncService.syncWithResolution(
        creds,
        remoteData: {...basePayload, '_sha': 'sha_base_1'},
        mode: ConflictResolution.useRemote,
      );

      final repo = PurchaseRepository();
      final initialItems = await repo.getItems();
      await repo.saveItems([
        initialItems.firstWhere((i) => i.id == 'i1').copyWith(plannedPrice: 1200.0),
        initialItems.firstWhere((i) => i.id == 'i2'),
      ]);

      final pushFuture = syncService.pushToGitHub(creds);
      await firstPutStarted.future;

      // Save another local edit to the repository while the initial PUT is still in flight
      final currentItems = await repo.getItems();
      await repo.saveItems([
        ...currentItems,
        PurchaseItem(
          id: 'i3',
          groupId: 'g1',
          name: 'In-Flight Addition',
          plannedPrice: 450.0,
          category: 'Other',
        ),
      ]);
      allowFirstPutFinish.complete();

      final result = await pushFuture;
      expect(result.pushed, isTrue);
      expect(result.mergedLocally, isTrue);
      expect(finalPushed, isNotNull);

      final pushedItems = finalPushed!['items'] as List;
      expect(pushedItems.firstWhere((x) => x['id'] == 'i1')['plannedPrice'], equals(1200.0));
      expect(pushedItems.firstWhere((x) => x['id'] == 'i2')['name'], equals('Helmet Remote Updated'));
      expect(pushedItems.any((x) => x['id'] == 'i3' && x['name'] == 'In-Flight Addition'), isTrue);

      final persistedItems = await repo.getItems();
      expect(persistedItems.any((i) => i.id == 'i3' && i.name == 'In-Flight Addition'), isTrue);
      expect(persistedItems.any((i) => i.id == 'i2' && i.name == 'Helmet Remote Updated'), isTrue);
    });

    test('GHS-09: fetchLatestIfAutoSync skips overwriting local data if local mutation happens mid-fetch', () async {
      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Edited Locally')]);

      final getStarted = Completer<void>();
      final allowGetFinish = Completer<void>();

      final client = MockClient((request) async {
        getStarted.complete();
        await allowGetFinish.future;
        return http.Response(
          _encodeGitHubFileResponse({
            'groups': [{'id': 'g1', 'name': 'Stale Remote'}],
            'subGroups': [],
            'items': [],
          }, sha: 's_remote'),
          200,
        );
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true),
      );

      final future = syncService.fetchLatestIfAutoSync();
      await getStarted.future;
      GitHubSyncService.markLocalMutation();
      allowGetFinish.complete();

      expect(await future, isFalse);
      expect((await repo.getGroups()).single.name, equals('Edited Locally'));
    });
  });

  group('GitHubSyncScreen Widget Tests', () {
    testWidgets('GSS-01: validates required connection fields when form is empty', (tester) async {
      final syncService = GitHubSyncService(
        httpClient: MockClient((_) async => http.Response('err', 500)),
        internetCheckerOverride: () async => true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: GitHubSyncScreen(onDataSynced: () {}, syncService: syncService),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Connect Private Repository'));
      await tester.pumpAndSettle();

      expect(find.text('Please enter GitHub username'), findsOneWidget);
      expect(find.text('Please enter Personal Access Token'), findsOneWidget);
    });

    testWidgets('GSS-02: turning on Auto-Sync pushes local data immediately when repo is empty (404)', (tester) async {
      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Local Group')]);
      await repo.saveItems([
        PurchaseItem(id: 'i1', groupId: 'g1', name: 'Local Item', plannedPrice: 300.0, category: 'Other'),
      ]);

      String? uploadedContentJson;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(jsonEncode({'message': 'Not Found'}), 404);
        }
        if (request.method == 'PUT') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          uploadedContentJson = utf8.decode(base64.decode(body['content'] as String));
          return http.Response(jsonEncode({'content': {'sha': 'sha_created'}}), 201);
        }
        return http.Response('Unexpected', 500);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'user', repo: 'repo', token: 'pat_123', autoSync: false),
      );

      await tester.pumpWidget(
        MaterialApp(home: GitHubSyncScreen(onDataSynced: () {}, syncService: syncService)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(find.text('Choose Sync Source'), findsNothing);
      expect(uploadedContentJson, contains('Local Item'));
      expect((await syncService.loadCredentials())?.autoSync, isTrue);
    });

    testWidgets('GSS-03: turning on Auto-Sync asks Repo vs Local and applies chosen Repo data', (tester) async {
      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g_local', name: 'Local Only Group')]);
      await repo.saveItems([
        PurchaseItem(id: 'i_local', groupId: 'g_local', name: 'Local Item', plannedPrice: 100.0, category: 'Other'),
      ]);

      int putCount = 0;
      final remotePayload = {
        'app': 'Purchase Tracker',
        'version': '2.3.5',
        'groups': [
          {'id': 'g_remote', 'name': 'Remote Repo Group', 'isTemplate': false, 'isPinned': false}
        ],
        'subGroups': [],
        'items': [
          {'id': 'i_remote', 'groupId': 'g_remote', 'name': 'Remote Item', 'quantity': 1, 'plannedPrice': 500.0, 'category': 'Other'}
        ],
        'categories': ['Other'],
      };

      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse(remotePayload, sha: 'sha_r'), 200);
        }
        putCount++;
        return http.Response('Unexpected PUT', 500);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'user', repo: 'repo', token: 'pat_123', autoSync: false),
      );

      bool notifiedHome = false;
      await tester.pumpWidget(
        MaterialApp(
          home: GitHubSyncScreen(onDataSynced: () => notifiedHome = true, syncService: syncService),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(find.text('Choose Sync Source'), findsOneWidget);
      await tester.tap(find.text('Enable Auto-Sync'));
      await tester.pumpAndSettle();

      expect(putCount, equals(0));
      expect(notifiedHome, isTrue);
      expect((await repo.getItems()).single.name, equals('Remote Item'));
      expect((await syncService.loadCredentials())?.autoSync, isTrue);
    });

    testWidgets('GSS-04: turning on Auto-Sync and picking Local overwrites GitHub with local data', (tester) async {
      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g_local', name: 'Local Group')]);
      await repo.saveItems([
        PurchaseItem(id: 'i_local', groupId: 'g_local', name: 'Local Keep', plannedPrice: 100.0, category: 'Other'),
      ]);

      String? uploadedJson;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            _encodeGitHubFileResponse({
              'groups': [{'id': 'g_r', 'name': 'Remote'}],
              'subGroups': [],
              'items': [{'id': 'i_r', 'groupId': 'g_r', 'name': 'Remote Old', 'plannedPrice': 50}],
            }, sha: 'sha_r'),
            200,
          );
        }
        if (request.method == 'PUT') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          uploadedJson = utf8.decode(base64.decode(body['content'] as String));
          return http.Response(jsonEncode({'content': {'sha': 'sha_new'}}), 200);
        }
        return http.Response('err', 500);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'user', repo: 'repo', token: 'pat_123', autoSync: false),
      );

      await tester.pumpWidget(
        MaterialApp(home: GitHubSyncScreen(onDataSynced: () {}, syncService: syncService)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pick Local Device Data'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable Auto-Sync'));
      await tester.pumpAndSettle();

      expect(uploadedJson, contains('Local Keep'));
      expect(uploadedJson, isNot(contains('Remote Old')));
      expect((await syncService.loadCredentials())?.autoSync, isTrue);
    });

    testWidgets('GSS-05: cancelling prompt or encountering fetch error leaves Auto-Sync OFF', (tester) async {
      bool failNetwork = false;
      final client = MockClient((_) async {
        if (failNetwork) return http.Response('err', 401);
        return http.Response(
          _encodeGitHubFileResponse({
            'groups': [{'id': 'g_r', 'name': 'Remote'}],
            'items': [],
          }, sha: 'sha_r'),
          200,
        );
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'user', repo: 'repo', token: 'pat_123', autoSync: false),
      );

      await tester.pumpWidget(
        MaterialApp(home: GitHubSyncScreen(onDataSynced: () {}, syncService: syncService)),
      );
      await tester.pumpAndSettle();

      // Cancel dialog
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect((await syncService.loadCredentials())?.autoSync, isFalse);

      // Network/token error
      failNetwork = true;
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect((await syncService.loadCredentials())?.autoSync, isFalse);
      expect(find.textContaining('401'), findsOneWidget);
    });

    testWidgets('GSS-06: turning Auto-Sync OFF and disconnecting updates credentials locally', (tester) async {
      int httpCalls = 0;
      final syncService = GitHubSyncService(
        httpClient: MockClient((_) async {
          httpCalls++;
          return http.Response('err', 500);
        }),
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'user', repo: 'repo', token: 'pat_123', autoSync: true),
      );

      await tester.pumpWidget(
        MaterialApp(home: GitHubSyncScreen(onDataSynced: () {}, syncService: syncService)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect((await syncService.loadCredentials())?.autoSync, isFalse);
      expect(httpCalls, equals(0));

      await tester.tap(find.text('Disconnect Repository'));
      await tester.pumpAndSettle();
      expect(await syncService.loadCredentials(), isNull);
      expect(find.widgetWithText(FilledButton, 'Connect Private Repository'), findsOneWidget);
    });
  });
}
