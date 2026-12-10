import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:purchase_tracker/constants/categories.dart';
import 'package:purchase_tracker/models/purchase_group.dart';
import 'package:purchase_tracker/models/purchase_item.dart';
import 'package:purchase_tracker/models/sub_group.dart';
import 'package:purchase_tracker/repositories/purchase_repository.dart';
import 'package:purchase_tracker/screens/home_screen.dart';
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

Map<String, dynamic> _decodeUploadedBody(http.Request request) {
  final body = jsonDecode(request.body) as Map<String, dynamic>;
  final raw = utf8.decode(base64.decode(body['content'] as String));
  return jsonDecode(raw) as Map<String, dynamic>;
}

Future<void> _flushAsync(WidgetTester tester) async {
  for (int i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    CategoryConstants.setCustomIcons({});
    await CurrencyManager.saveCurrencySymbol('₹');
  });

  group('Cross-File Integration Tests', () {
    testWidgets('INT-01: HomeScreen startup fetches remote updates and deletions cleanly without pushing back', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Trip')]);
      await repo.saveItems([
        PurchaseItem(id: 'i1', groupId: 'g1', name: 'Item A', plannedPrice: 100, category: 'Other'),
        PurchaseItem(id: 'i2', groupId: 'g1', name: 'Item B (Deleted on Web)', plannedPrice: 200, category: 'Other'),
      ]);

      int putCount = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            _encodeGitHubFileResponse({
              'groups': [{'id': 'g1', 'name': 'Trip'}],
              'subGroups': [],
              'items': [
                {'id': 'i1', 'groupId': 'g1', 'name': 'Item A', 'plannedPrice': 350, 'category': 'Other'}
              ],
            }),
            200,
          );
        }
        putCount++;
        return http.Response('unexpected put', 500);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true),
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      expect(putCount, equals(0));
      expect(find.text('Item A'), findsOneWidget);
      expect(find.text('₹350'), findsWidgets);
      expect(find.text('Item B (Deleted on Web)'), findsNothing);
    });

    testWidgets('INT-02: enabling Auto-Sync via Home -> GitHubSyncScreen with Repo choice updates Home and enables direct push', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g_local', name: 'Local Group')]);
      await repo.saveItems([
        PurchaseItem(id: 'i_local', groupId: 'g_local', name: 'Local Old', plannedPrice: 10, category: 'Other'),
      ]);

      final putPayloads = <Map<String, dynamic>>[];
      Map<String, dynamic> remoteState = <String, dynamic>{
        'groups': [{'id': 'g_web', 'name': 'Web Group'}],
        'subGroups': <dynamic>[],
        'items': [
          {'id': 'i_web', 'groupId': 'g_web', 'name': 'Web Jacket', 'plannedPrice': 400, 'category': 'Other'}
        ],
      };

      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse(remoteState, sha: 'sha_1'), 200);
        }
        final decoded = _decodeUploadedBody(request);
        putPayloads.add(decoded);
        remoteState = decoded;
        return http.Response(jsonEncode({'content': {'sha': 'sha_2'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: false),
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();
      expect(find.text('Local Old'), findsOneWidget);

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('GitHub Cloud Sync'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable Auto-Sync'));
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.text('Web Jacket'), findsOneWidget);
      expect(putPayloads, isEmpty);

      // Now edit by toggling purchased checkbox -> should push directly
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();

      expect(putPayloads.length, equals(1));
      final pushedItem = (putPayloads.single['items'] as List).single as Map<String, dynamic>;
      expect(pushedItem['name'], equals('Web Jacket'));
      expect(pushedItem['isCompleted'], isTrue);
    });

    testWidgets('INT-03: when Auto-Sync is OFF, item, sub-group pin, and template edits stay local only', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Trip')]);
      await repo.saveSubGroups([SubGroup(id: 'sg1', groupId: 'g1', name: 'Oct')]);
      await repo.saveItems([
        PurchaseItem(id: 'i1', groupId: 'g1', subGroupId: 'sg1', name: 'Item 1', plannedPrice: 50, category: 'Other'),
      ]);

      int putCount = 0;
      final syncService = GitHubSyncService(
        httpClient: MockClient((_) async {
          putCount++;
          return http.Response('unexpected', 500);
        }),
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: false),
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      // Toggle pin on SubGroupCard
      await tester.tap(find.byTooltip('Pin Sub-Group to Top'));
      await tester.pumpAndSettle();

      // Open template screen and add item
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage Master Templates'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Template Item'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Item Name *'), 'Local Tpl');
      await tester.enterText(find.widgetWithText(TextFormField, 'Planned Price (₹) *'), '99');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(putCount, equals(0));
      expect((await repo.getTemplateItems()).map((i) => i.name), contains('Local Tpl'));
    });

    testWidgets('INT-04: moving item to another group updates target group before auto-sync push', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([
        PurchaseGroup(id: 'g1', name: 'Group 1', createdAt: DateTime(2026, 1, 1)),
        PurchaseGroup(id: 'g2', name: 'Group 2', createdAt: DateTime(2026, 1, 2)),
      ]);
      await repo.saveItems([
        PurchaseItem(id: 'x1', groupId: 'g1', name: 'Portable Charger', plannedPrice: 500, category: 'Other'),
      ]);

      final putPayloads = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            _encodeGitHubFileResponse({
              'groups': [
                {'id': 'g1', 'name': 'Group 1', 'createdAt': DateTime(2026, 1, 1).toIso8601String()},
                {'id': 'g2', 'name': 'Group 2', 'createdAt': DateTime(2026, 1, 2).toIso8601String()},
              ],
              'subGroups': [],
              'items': [
                {'id': 'x1', 'groupId': 'g1', 'name': 'Portable Charger', 'plannedPrice': 500, 'category': 'Other'},
              ],
            }),
            200,
          );
        }
        final decoded = _decodeUploadedBody(request);
        putPayloads.add(decoded);
        return http.Response(jsonEncode({'content': {'sha': 'sha_moved'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true),
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Portable Charger'));
      await tester.pumpAndSettle();

      // Switch Group dropdown from Group 1 -> Group 2
      await tester.tap(find.text('Group 1').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Group 2').last);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Save Changes'));
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();
      await _flushAsync(tester);

      expect(putPayloads.length, equals(1));
      final pushedItems = putPayloads.single['items'] as List;
      expect(pushedItems.length, equals(1));
      expect((pushedItems.single as Map<String, dynamic>)['groupId'], equals('g2'));
    });

    testWidgets('INT-05: renaming category in ManageCategoriesScreen updates Home items and pushes to GitHub', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Trip')]);
      await repo.saveItems([
        PurchaseItem(id: 'i1', groupId: 'g1', name: 'Gloves', plannedPrice: 800, category: 'Gear'),
      ]);
      await CategoryManager.saveCategories(['Gear', 'Other']);

      final putPayloads = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            _encodeGitHubFileResponse({
              'groups': [{'id': 'g1', 'name': 'Trip'}],
              'subGroups': [],
              'items': [{'id': 'i1', 'groupId': 'g1', 'name': 'Gloves', 'plannedPrice': 800, 'category': 'Gear'}],
              'categories': ['Gear', 'Other'],
            }),
            200,
          );
        }
        final decoded = _decodeUploadedBody(request);
        putPayloads.add(decoded);
        return http.Response(jsonEncode({'content': {'sha': 'sha_cat'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true),
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage Categories'));
      await tester.pumpAndSettle();

      final gearTile = find.widgetWithText(ListTile, 'Gear');
      await tester.dragUntilVisible(gearTile, find.byType(ListView), const Offset(0, -200));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: gearTile, matching: find.byTooltip('Edit Name')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Custom Gear');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await _flushAsync(tester);

      expect(putPayloads.length, equals(1));
      final pushedItem = (putPayloads.single['items'] as List).single as Map<String, dynamic>;
      expect(pushedItem['category'], equals('Custom Gear'));
      expect(putPayloads.single['categories'], contains('Custom Gear'));
    });

    testWidgets('INT-06: ManageTemplates -> Copy from Template -> UNDO pushes every sync step cleanly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([
        PurchaseGroup(id: 'g1', name: 'Trip'),
        PurchaseGroup(id: 'template_general', name: 'General Master Template', isTemplate: true),
      ]);

      final putPayloads = <Map<String, dynamic>>[];
      Map<String, dynamic> remoteState = <String, dynamic>{
        'groups': [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false},
          {'id': 'template_general', 'name': 'General Master Template', 'isTemplate': true},
        ],
        'subGroups': <dynamic>[],
        'items': <dynamic>[],
        'categories': ['Other'],
      };

      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(_encodeGitHubFileResponse(remoteState, sha: 'sha_${putPayloads.length}'), 200);
        }
        final decoded = _decodeUploadedBody(request);
        putPayloads.add(decoded);
        remoteState = decoded;
        return http.Response(jsonEncode({'content': {'sha': 'sha_next'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true),
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      // 1. Add template item in ManageTemplatesScreen
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage Master Templates'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Template Item'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Item Name *'), 'First Aid Kit');
      await tester.enterText(find.widgetWithText(TextFormField, 'Planned Price (₹) *'), '300');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      await _flushAsync(tester);

      expect(putPayloads.length, equals(1));
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 2. Copy from Template in HomeScreen
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy Items from Template'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Copy to Selected Sub-Group'));
      await tester.pumpAndSettle();
      await _flushAsync(tester);

      expect(putPayloads.length, equals(2));
      expect(find.text('First Aid Kit'), findsOneWidget);

      // 3. UNDO copy
      await tester.tap(find.text('UNDO'));
      await tester.pumpAndSettle();
      await _flushAsync(tester);

      expect(putPayloads.length, equals(3));
      final finalItems = putPayloads.last['items'] as List;
      expect(finalItems.where((i) => i['groupId'] == 'g1'), isEmpty);
    });

    testWidgets('INT-07: BackupRestoreScreen Paste JSON pushes restored data to GitHub and refreshes HomeScreen', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Trip')]);

      final putPayloads = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            _encodeGitHubFileResponse({
              'groups': [{'id': 'g1', 'name': 'Trip'}],
              'subGroups': [],
              'items': [],
            }),
            200,
          );
        }
        final decoded = _decodeUploadedBody(request);
        putPayloads.add(decoded);
        return http.Response(jsonEncode({'content': {'sha': 'sha_bkp'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true),
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Backup & Restore Data'));
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(
        find.text('Paste JSON Text Directly'),
        find.byType(ListView),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paste JSON Text Directly'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        jsonEncode({
          'groups': [{'id': 'g1', 'name': 'Trip'}],
          'subGroups': [],
          'items': [{'id': 'rest1', 'groupId': 'g1', 'name': 'Imported Tent', 'plannedPrice': 4500}],
        }),
      );
      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replace All Data'));
      await tester.pumpAndSettle();
      await _flushAsync(tester);

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(putPayloads.length, equals(1));
      expect((putPayloads.single['items'] as List).single['name'], equals('Imported Tent'));
      expect(find.text('Imported Tent'), findsOneWidget);
    });

    testWidgets('INT-08: currency change and +1 unit purchase reflect accurately in CalendarExpenseScreen', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'US Trip')]);
      await repo.saveItems([
        PurchaseItem(
          id: 'u1',
          groupId: 'g1',
          name: 'Energy Bar',
          quantity: 2,
          plannedPrice: 15,
          category: 'Food & Dining',
        ),
      ]);

      final syncService = GitHubSyncService(
        httpClient: MockClient((_) async => http.Response('err', 500)),
        internetCheckerOverride: () async => true,
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      // Change currency to USD ($)
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Currency Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('US Dollar (\$)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();

      // Record 1 unit bought today
      await tester.tap(find.byTooltip('Record 1 Bought Today'));
      await tester.pumpAndSettle();

      // Navigate to Expense Calendar
      await tester.tap(find.byTooltip('Expense Calendar'));
      await tester.pumpAndSettle();

      expect(find.text('\$15'), findsWidgets);
      expect(find.text('1'), findsWidgets);
      expect(find.text('Items Bought'), findsOneWidget);
    });

    testWidgets('INT-09: renaming or deleting a category rewrites items across all groups including templates and persists tracking', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([
        PurchaseGroup(id: 'g1', name: 'Active Trip', isTemplate: false),
        PurchaseGroup(id: 'g2', name: 'Other Trip', isTemplate: false),
        PurchaseGroup(id: 'tpl1', name: 'Master Template', isTemplate: true),
      ]);
      await repo.saveItems([
        PurchaseItem(id: 'i1', groupId: 'g1', name: 'Stove', plannedPrice: 100, category: 'Camping'),
        PurchaseItem(id: 'i2', groupId: 'g2', name: 'Lantern', plannedPrice: 200, category: 'Camping'),
        PurchaseItem(id: 'i3', groupId: 'tpl1', name: 'Template Tent', plannedPrice: 500, category: 'Camping'),
      ]);
      await CategoryManager.saveCategories(['Camping', 'Other']);

      final putPayloads = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            _encodeGitHubFileResponse({
              'groups': [
                {'id': 'g1', 'name': 'Active Trip', 'isTemplate': false},
                {'id': 'g2', 'name': 'Other Trip', 'isTemplate': false},
                {'id': 'tpl1', 'name': 'Master Template', 'isTemplate': true},
              ],
              'subGroups': [],
              'items': [
                {'id': 'i1', 'groupId': 'g1', 'name': 'Stove', 'plannedPrice': 100, 'category': 'Camping'},
                {'id': 'i2', 'groupId': 'g2', 'name': 'Lantern', 'plannedPrice': 200, 'category': 'Camping'},
                {'id': 'i3', 'groupId': 'tpl1', 'name': 'Template Tent', 'plannedPrice': 500, 'category': 'Camping'},
              ],
              'categories': ['Camping', 'Other'],
            }),
            200,
          );
        }
        putPayloads.add(_decodeUploadedBody(request));
        return http.Response(jsonEncode({'content': {'sha': 'sha_renamed'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => true,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true),
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage Categories'));
      await tester.pumpAndSettle();

      final campingTile = find.widgetWithText(ListTile, 'Camping');
      await tester.dragUntilVisible(campingTile, find.byType(ListView), const Offset(0, -200));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: campingTile, matching: find.byTooltip('Edit Name')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Backcountry');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      await _flushAsync(tester);

      final allItemsAfterRename = await repo.getItems();
      expect(allItemsAfterRename.every((i) => i.category == 'Backcountry'), isTrue);
      expect(putPayloads.length, equals(1));
      expect(putPayloads.single['categoryRenames'], equals({'Camping': 'Backcountry'}));
      expect(putPayloads.single['removedDefaultCategories'], equals(['Camping']));

      // Now delete Backcountry -> items across all groups move to 'Other'
      final backcountryTile = find.widgetWithText(ListTile, 'Backcountry');
      await tester.dragUntilVisible(backcountryTile, find.byType(ListView), const Offset(0, -200));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: backcountryTile, matching: find.byTooltip('Delete Category')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await _flushAsync(tester);

      final allItemsAfterDelete = await repo.getItems();
      expect(allItemsAfterDelete.every((i) => i.category == 'Other'), isTrue);
      expect(putPayloads.length, equals(2));
      expect(putPayloads.last['categoryRenames'], equals({'Camping': 'Other', 'Backcountry': 'Other'}));
    });

    testWidgets('INT-10: ManageCategoriesScreen refreshes latest remote categories when opened from HomeScreen', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Trip')]);
      await repo.saveItems([
        PurchaseItem(id: 'i1', groupId: 'g1', name: 'GoPro', plannedPrice: 500, category: 'Camera / Electronics'),
      ]);

      int getCount = 0;
      final client = MockClient((request) async {
        getCount++;
        if (getCount == 1) {
          return http.Response(
            _encodeGitHubFileResponse({
              'groups': [{'id': 'g1', 'name': 'Trip', 'isTemplate': false}],
              'subGroups': [],
              'items': [{'id': 'i1', 'groupId': 'g1', 'name': 'GoPro', 'plannedPrice': 500, 'category': 'Camera / Electronics'}],
              'categories': ['Camera / Electronics', 'Other'],
            }, sha: 'sha_1'),
            200,
          );
        }
        return http.Response(
          _encodeGitHubFileResponse({
            'groups': [{'id': 'g1', 'name': 'Trip', 'isTemplate': false}],
            'subGroups': [],
            'items': [{'id': 'i1', 'groupId': 'g1', 'name': 'GoPro', 'plannedPrice': 500, 'category': 'Electronics'}],
            'categories': ['Electronics', 'Other'],
            'categoryRenames': {'Camera / Electronics': 'Electronics'},
            'removedDefaultCategories': ['Camera / Electronics'],
          }, sha: 'sha_2'),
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

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      // Now open Manage Categories -> triggers refresh & pulls Electronics from sha_2
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage Categories'));
      await tester.pumpAndSettle();
      await _flushAsync(tester);

      expect(find.widgetWithText(ListTile, 'Electronics'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Camera / Electronics'), findsNothing);
    });
  });
}
