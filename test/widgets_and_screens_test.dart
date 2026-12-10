import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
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
import 'package:purchase_tracker/screens/backup_restore_screen.dart';
import 'package:purchase_tracker/screens/calendar_expense_screen.dart';
import 'package:purchase_tracker/screens/home_screen.dart';
import 'package:purchase_tracker/screens/manage_categories_screen.dart';
import 'package:purchase_tracker/screens/manage_templates_screen.dart';
import 'package:purchase_tracker/services/github_sync_service.dart';
import 'package:purchase_tracker/utils/formatters.dart';
import 'package:purchase_tracker/widgets/purchase_form_bottom_sheet.dart';
import 'package:purchase_tracker/widgets/purchase_item_tile.dart';
import 'package:purchase_tracker/widgets/sub_group_card.dart';
import 'package:purchase_tracker/widgets/summary_card.dart';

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
    CategoryConstants.setCustomIcons({});
    await CurrencyManager.saveCurrencySymbol('₹');
  });

  group('UI Widgets', () {
    testWidgets('WDG-01: PurchaseItemTile shows partial badge and +1 button until fully purchased', (tester) async {
      bool addedUnit = false;
      final partialItem = PurchaseItem(
        id: 'p1',
        name: 'Coffee',
        quantity: 5,
        plannedPrice: 20,
        category: 'Food & Dining',
        purchaseDates: [DateTime(2026, 10, 1), DateTime(2026, 10, 2)],
        isCompleted: false,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PurchaseItemTile(
              item: partialItem,
              onTap: () {},
              onTogglePurchased: () {},
              onAddUnitBought: () => addedUnit = true,
            ),
          ),
        ),
      );

      expect(find.text('bought 2 out of 5'), findsWidgets);
      expect(find.byTooltip('Record 1 Bought Today'), findsOneWidget);
      await tester.tap(find.byTooltip('Record 1 Bought Today'));
      expect(addedUnit, isTrue);

      final boughtItem = partialItem.copyWith(
        purchaseDates: List.generate(5, (i) => DateTime(2026, 10, i + 1)),
        isCompleted: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PurchaseItemTile(
              item: boughtItem,
              onTap: () {},
              onTogglePurchased: () {},
              onAddUnitBought: () {},
            ),
          ),
        ),
      );
      expect(find.byTooltip('Record 1 Bought Today'), findsNothing);
      expect(find.text('Purchased'), findsOneWidget);
    });

    testWidgets('WDG-02: SubGroupCard computes Spent, Remaining, and negative Saved', (tester) async {
      final sg = SubGroup(id: 'sg1', groupId: 'g1', name: 'Oct', targetBudget: null);
      final items = [
        PurchaseItem(
          id: '1',
          name: 'Jacket',
          quantity: 1,
          plannedPrice: 1000,
          actualPrice: 1200,
          category: 'Riding Gear',
          purchaseDates: [DateTime(2026, 10, 1)],
          isCompleted: true,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SubGroupCard(subGroup: sg, items: items, onTap: () {}),
          ),
        ),
      );

      expect(find.text('₹1,200'), findsOneWidget);
      expect(find.text('- ₹200'), findsWidgets);
    });

    testWidgets('WDG-03: SummaryCard shows over-budget warning and clamps progress to 1.0', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SummaryCard(
              groupTargetBudget: 1000,
              itemsPlannedTotal: 1500,
              totalActualSpent: 2000,
              remainingBudget: -1000,
              totalSaved: -500,
              purchasedCount: 1,
              totalCount: 1,
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(find.text('Items Planned'), findsOneWidget);
      final indicator = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
      expect(indicator.value, equals(1.0));
    });
  });

  group('PurchaseFormBottomSheet', () {
    testWidgets('FRM-01: enforces case-insensitive duplicate check within same group/subgroup', (tester) async {
      final existing = [
        PurchaseItem(
          id: 'e1',
          groupId: 'g1',
          subGroupId: 'sg1',
          name: 'Helmet',
          plannedPrice: 2000,
          category: 'Riding Gear',
        ),
      ];
      PurchaseItem? saved;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PurchaseFormBottomSheet(
              categories: const ['Riding Gear', 'Other'],
              allItems: existing,
              groupId: 'g1',
              subGroupId: 'sg1',
              onSave: (item) => saved = item,
            ),
          ),
        ),
      );

      await tester.enterText(find.widgetWithText(TextFormField, 'Item Name *'), ' helmet ');
      await tester.enterText(find.widgetWithText(TextFormField, 'Planned Price (₹) *'), '2500');
      await tester.ensureVisible(find.text('Add Purchase'));
      await tester.tap(find.text('Add Purchase'));
      await tester.pumpAndSettle();

      expect(saved, isNull);
      expect(find.textContaining('already exists'), findsOneWidget);
    });

    testWidgets('FRM-02: clamps quantity to 6 digits and price to 2 decimal places', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PurchaseFormBottomSheet(
              categories: const ['Other'],
              onSave: (_) {},
            ),
          ),
        ),
      );

      final qtyField = find.widgetWithText(TextFormField, 'Planned Qty *');
      final priceField = find.widgetWithText(TextFormField, 'Planned Price (₹) *');
      final qtyController = tester.widget<TextFormField>(qtyField).controller!;
      final priceController = tester.widget<TextFormField>(priceField).controller!;

      await tester.enterText(qtyField, '0000023');
      await tester.enterText(priceField, '12.345');
      await tester.pump();

      expect(qtyController.text, equals('000002'));
      expect(priceController.text, equals('12.34'));
    });

    testWidgets('FRM-03: averages unit actual prices with plannedPrice fallback on multi-qty edit', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final existing = PurchaseItem(
        id: 'm1',
        name: 'Coffee',
        quantity: 3,
        plannedPrice: 100,
        category: 'Food & Dining',
      );
      PurchaseItem? saved;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => PurchaseFormBottomSheet(
                      existingItem: existing,
                      categories: const ['Food & Dining', 'Other'],
                      onSave: (item) => saved = item,
                    ),
                  );
                },
                child: const Text('Open Form'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Form'));
      await tester.pumpAndSettle();

      // Check Unit 1 and Unit 2 checkboxes inside unit list
      final checkboxes = find.byType(Checkbox);
      await tester.ensureVisible(checkboxes.at(0));
      await tester.tap(checkboxes.at(0));
      await tester.pumpAndSettle();

      await tester.ensureVisible(checkboxes.at(1));
      await tester.tap(checkboxes.at(1));
      await tester.pumpAndSettle();

      // Unit 1 paid = 90, Unit 2 paid left empty -> defaults to plannedPrice 100 => total 190 / 2 = 95.0
      final paidFields = find.widgetWithText(TextFormField, 'Paid (₹)');
      await tester.enterText(paidFields.at(0), '90');
      await tester.pump();

      await tester.ensureVisible(find.text('Save Changes'));
      await tester.tap(find.text('Save Changes'));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.purchasedQuantity, equals(2));
      expect(saved!.actualPrice, equals(95.0));
      expect(saved!.isCompleted, isFalse);
    });
  });

  group('ManageCategoriesScreen, ManageTemplatesScreen, BackupRestoreScreen, CalendarExpenseScreen', () {
    testWidgets('MGC-01 & MGC-02: blocks deleting last category and renames/deletes categories cleanly', (tester) async {
      String? lastOld;
      String? lastNew;
      List<String>? latestCats;

      await tester.pumpWidget(
        MaterialApp(
          home: ManageCategoriesScreen(
            currentCategories: const ['Other'],
            onCategoriesUpdated: (cats, oldN, newN) {
              latestCats = cats;
              lastOld = oldN;
              lastNew = newN;
            },
          ),
        ),
      );

      await tester.tap(find.byTooltip('Delete Category'));
      await tester.pumpAndSettle();
      expect(find.text('At least one category is required.'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: ManageCategoriesScreen(
            key: const ValueKey('cat_list_2'),
            currentCategories: const ['Fuel', 'Travel', 'Other'],
            onCategoriesUpdated: (cats, oldN, newN) {
              latestCats = cats;
              lastOld = oldN;
              lastNew = newN;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Edit Name').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'Fuel & Petrol');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(lastOld, equals('Fuel'));
      expect(lastNew, equals('Fuel & Petrol'));
      expect(latestCats, contains('Fuel & Petrol'));
    });

    testWidgets('MGT-02: prevents deleting last template preset', (tester) async {
      final repo = PurchaseRepository();
      await repo.getTemplateGroups();

      final syncService = GitHubSyncService(
        httpClient: MockClient((_) async => http.Response('err', 500)),
        internetCheckerOverride: () async => true,
      );

      await tester.pumpWidget(
        MaterialApp(home: ManageTemplatesScreen(syncService: syncService)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Delete Master Template Preset'));
      await tester.pumpAndSettle();
      expect(find.text('At least one master template must remain.'), findsOneWidget);
    });

    testWidgets('MGT-01: blocks duplicate template item in same template preset', (tester) async {
      final repo = PurchaseRepository();
      await repo.getTemplateGroups();
      await repo.saveItems([
        PurchaseItem(id: 'ti1', groupId: 'template_general', name: 'Water', plannedPrice: 20, category: 'Other'),
      ]);

      final syncService = GitHubSyncService(
        httpClient: MockClient((_) async => http.Response('err', 500)),
        internetCheckerOverride: () async => true,
      );

      await tester.pumpWidget(
        MaterialApp(home: ManageTemplatesScreen(syncService: syncService)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Template Item'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Item Name *'), ' water ');
      await tester.enterText(find.widgetWithText(TextFormField, 'Planned Price (₹) *'), '25');
      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();

      expect(find.textContaining('already exists in this template preset'), findsOneWidget);
    });

    testWidgets('BRS-01: BackupRestoreScreen Paste JSON Replace mode replaces local data and calls onDataRestored', (tester) async {
      final repo = PurchaseRepository();
      await repo.saveItems([
        PurchaseItem(id: 'old', groupId: 'bike_touring', name: 'Old Item', plannedPrice: 10, category: 'Other'),
      ]);

      bool restoredCalled = false;
      final syncService = GitHubSyncService(
        httpClient: MockClient((_) async => http.Response('err', 500)),
        internetCheckerOverride: () async => true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: BackupRestoreScreen(
            onDataRestored: () => restoredCalled = true,
            syncService: syncService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(
        find.text('Paste JSON Text Directly'),
        find.byType(ListView),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paste JSON Text Directly'));
      await tester.pumpAndSettle();

      final pasteJson = jsonEncode({
        'groups': [{'id': 'bike_touring', 'name': 'Restored Group'}],
        'subGroups': [],
        'items': [{'id': 'new1', 'groupId': 'bike_touring', 'name': 'Restored Item', 'plannedPrice': 250}],
      });
      await tester.enterText(find.byType(TextField), pasteJson);
      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Replace All Data'));
      await tester.pumpAndSettle();

      expect(restoredCalled, isTrue);
      final items = await repo.getItems();
      expect(items.single.name, equals('Restored Item'));
    });

    testWidgets('CAL-01: CalendarExpenseScreen sums per-unit prices and planned fallback across month and day', (tester) async {
      final now = DateTime.now();
      final d1 = DateTime(now.year, now.month, 10, 12, 0);
      final d2 = DateTime(now.year, now.month, 11, 12, 0);

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Trip')]);
      await repo.saveItems([
        PurchaseItem(
          id: 'c1',
          groupId: 'g1',
          name: 'Snacks',
          quantity: 3,
          plannedPrice: 200,
          unitActualPrices: [100, 150, null],
          purchaseDates: [d1, d1, d2],
          category: 'Food & Dining',
          isCompleted: true,
        ),
      ]);

      await tester.pumpWidget(const MaterialApp(home: CalendarExpenseScreen()));
      await tester.pumpAndSettle();

      // Monthly total: 100 + 150 + 200 = ₹450; 3 items bought
      expect(find.text('₹450'), findsOneWidget);
      expect(find.text('3'), findsWidgets);
      expect(find.text('Items Bought'), findsOneWidget);
    });
  });

  group('HomeScreen Functional & Lifecycle Tests', () {
    testWidgets('HOM-01 & HOM-02: renders accurate summary totals and supports search filtering', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Leh Trip', targetBudget: 10000)]);
      await repo.saveItems([
        PurchaseItem(
          id: '1',
          groupId: 'g1',
          name: 'Riding Jacket',
          quantity: 1,
          plannedPrice: 5000,
          actualPrice: 4500,
          category: 'Riding Gear',
          purchaseDates: [DateTime(2026, 10, 1)],
          isCompleted: true,
        ),
        PurchaseItem(
          id: '2',
          groupId: 'g1',
          name: 'Camping Stove',
          quantity: 1,
          plannedPrice: 1500,
          category: 'Camping',
        ),
      ]);

      final syncService = GitHubSyncService(
        httpClient: MockClient((_) async => http.Response('err', 500)),
        internetCheckerOverride: () async => true,
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      expect(find.text('Riding Jacket'), findsOneWidget);
      expect(find.text('Camping Stove'), findsOneWidget);
      expect(find.text('₹4,500'), findsWidgets); // spent
      expect(find.text('₹5,500'), findsWidgets); // remaining (10000 - 4500)

      // Filter via search
      await tester.tap(find.byTooltip('Search Purchases'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Stove');
      await tester.pumpAndSettle();

      expect(find.text('Camping Stove'), findsOneWidget);
      expect(find.text('Riding Jacket'), findsNothing);
    });

    testWidgets('HOM-03 & HOM-04: protects last group from deletion and moves group to parent as subgroup', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Only Group')]);

      final syncService = GitHubSyncService(
        httpClient: MockClient((_) async => http.Response('err', 500)),
        internetCheckerOverride: () async => true,
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Switch Group'));
      await tester.pumpAndSettle();
      expect(find.text('Only Group'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byIcon(Icons.more_vert),
        ).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete Group'));
      await tester.pumpAndSettle();
      expect(find.text('At least one group must remain.'), findsOneWidget);

      // Seed 2 groups and test moving G1 into G2
      await repo.saveGroups([
        PurchaseGroup(id: 'g1', name: 'Source Group', createdAt: DateTime(2026, 1, 1)),
        PurchaseGroup(id: 'g2', name: 'Target Group', createdAt: DateTime(2026, 1, 2)),
      ]);
      await repo.saveItems([
        PurchaseItem(id: 'm1', groupId: 'g1', name: 'Moved Item', plannedPrice: 100, category: 'Other'),
      ]);

      await tester.pumpWidget(
        MaterialApp(home: HomeScreen(key: const ValueKey('home_move'), syncService: syncService)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Switch Group'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byIcon(Icons.more_vert),
        ).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move Group To...'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move Group'));
      await tester.pumpAndSettle();

      final groupsAfter = await repo.getGroups();
      expect(groupsAfter.map((g) => g.id), equals(['g2']));
      final subsAfter = await repo.getSubGroups(groupId: 'g2');
      expect(subsAfter.single.name, equals('Source Group'));
      final itemsAfter = await repo.getItems(groupId: 'g2');
      expect(itemsAfter.single.subGroupId, equals(subsAfter.single.id));
    });

    testWidgets('HOM-05: pulls latest GitHub data on app resume when Auto-Sync is enabled', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Trip')]);
      await repo.saveItems([
        PurchaseItem(id: 'i1', groupId: 'g1', name: 'Before Resume', plannedPrice: 100, category: 'Other'),
      ]);

      int fetchStage = 0;
      final client = MockClient((request) async {
        fetchStage++;
        final itemName = fetchStage == 1 ? 'On Launch' : 'After Resume';
        return http.Response(
          _encodeGitHubFileResponse({
            'groups': [{'id': 'g1', 'name': 'Trip'}],
            'subGroups': [],
            'items': [{'id': 'i1', 'groupId': 'g1', 'name': itemName, 'plannedPrice': 200}],
          }, sha: 'sha_$fetchStage'),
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
      expect(find.text('On Launch'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('After Resume'), findsOneWidget);
    });

    testWidgets('HOM-06: template groups survive pinning, adding, and editing regular groups', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([
        PurchaseGroup(id: 'g1', name: 'Trip A'),
        PurchaseGroup(id: 'tpl_keep', name: 'Keep Me Template', isTemplate: true),
      ]);

      final syncService = GitHubSyncService(
        httpClient: MockClient((_) async => http.Response('err', 500)),
        internetCheckerOverride: () async => true,
      );

      await tester.pumpWidget(MaterialApp(home: HomeScreen(syncService: syncService)));
      await tester.pumpAndSettle();

      // 1. Pin group
      await tester.tap(find.byTooltip('Switch Group'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byIcon(Icons.more_vert),
        ).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pin Group to Top'));
      await tester.pumpAndSettle();
      expect((await repo.getTemplateGroups()).map((g) => g.id), contains('tpl_keep'));

      // 2. Add group
      await tester.tap(find.byTooltip('Switch Group'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add Group'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Group Name * (Max 30 chars)'), 'Trip B');
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect((await repo.getTemplateGroups()).map((g) => g.id), contains('tpl_keep'));

      // 3. Edit group
      await tester.tap(find.byTooltip('Switch Group'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byIcon(Icons.more_vert),
        ).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit Group'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Group Name * (Max 30 chars)'), 'Trip A Renamed');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final templates = await repo.getTemplateGroups();
      expect(templates.map((g) => g.id), equals(['tpl_keep']));
      expect((await repo.getGroups()).map((g) => g.name), containsAll(['Trip A Renamed', 'Trip B']));
    });

    testWidgets('HOM-07: offline edit persists dirty flag and retries on connectivity restore without losing edits', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = PurchaseRepository();
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Trip')]);
      await repo.saveItems([
        PurchaseItem(id: 'i1', groupId: 'g1', name: 'Offline Helmet', plannedPrice: 1500, category: 'Other'),
      ]);

      bool isOnline = false;
      Map<String, dynamic>? pushedPayload;
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
            _encodeGitHubFileResponse({
              'groups': [{'id': 'g1', 'name': 'Trip'}],
              'subGroups': [],
              'items': [
                {'id': 'i1', 'groupId': 'g1', 'name': 'Offline Helmet', 'plannedPrice': 1500, 'category': 'Other'},
              ],
            }, sha: 'sha_1'),
            200,
          );
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        pushedPayload = jsonDecode(utf8.decode(base64.decode(body['content'] as String)))
            as Map<String, dynamic>;
        return http.Response(jsonEncode({'content': {'sha': 'sha_2'}}), 200);
      });

      final syncService = GitHubSyncService(
        httpClient: client,
        internetCheckerOverride: () async => isOnline,
      );
      await syncService.saveCredentials(
        GitHubSyncCredentials(owner: 'u', repo: 'r', token: 't', autoSync: true),
      );

      final connectivityController = StreamController<List<ConnectivityResult>>.broadcast();
      addTearDown(connectivityController.close);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            syncService: syncService,
            connectivityStream: connectivityController.stream,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Toggle item purchased while offline
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();

      expect(await syncService.hasPendingChanges(), isTrue);
      expect(find.textContaining('Unsynced changes'), findsOneWidget);

      // Restore connectivity -> automatic retry pushes offline edit and clears indicator
      isOnline = true;
      connectivityController.add([ConnectivityResult.wifi]);
      await tester.pumpAndSettle();

      expect(await syncService.hasPendingChanges(), isFalse);
      expect(find.textContaining('Unsynced changes'), findsNothing);
      expect(pushedPayload, isNotNull);
      final pushedItem = (pushedPayload!['items'] as List).single as Map<String, dynamic>;
      expect(pushedItem['isCompleted'], isTrue);
    });

    testWidgets('HOM-08: HomeScreen reloads merged data after conflict so a subsequent edit preserves remote changes', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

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
          {'id': 'i2', 'groupId': 'g1', 'name': 'Helmet From Remote', 'quantity': 1, 'plannedPrice': 2500.0, 'category': 'Other'},
        ],
      };

      int getCount = 0;
      int putCount = 0;
      Map<String, dynamic>? secondEditPushed;

      final client = MockClient((request) async {
        if (request.method == 'GET') {
          getCount++;
          if (getCount == 1) {
            return http.Response(_encodeGitHubFileResponse(basePayload, sha: 'sha_1'), 200);
          }
          return http.Response(_encodeGitHubFileResponse(remoteUpdatedPayload, sha: 'sha_2'), 200);
        }
        putCount++;
        if (putCount == 1) {
          // Simulate conflict on first edit's PUT
          return http.Response(jsonEncode({'message': 'conflict'}), 409);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final decoded = jsonDecode(utf8.decode(base64.decode(body['content'] as String)))
            as Map<String, dynamic>;
        if (putCount == 3) {
          secondEditPushed = decoded;
        }
        return http.Response(jsonEncode({'content': {'sha': 'sha_${putCount + 2}'}}), 200);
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

      final connectivityController = StreamController<List<ConnectivityResult>>.broadcast();
      addTearDown(connectivityController.close);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            syncService: syncService,
            connectivityStream: connectivityController.stream,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // First edit: toggle i2 (or i1) checkbox -> triggers conflict merge + reload
      await tester.tap(find.byType(Checkbox).last);
      await tester.pumpAndSettle();

      // HomeScreen must now display the reloaded remote item name
      expect(find.text('Helmet From Remote'), findsOneWidget);

      // Second edit from HomeScreen: toggle i1 checkbox -> must preserve 'Helmet From Remote'
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();

      expect(secondEditPushed, isNotNull);
      final pushedItems = secondEditPushed!['items'] as List;
      final helmet = pushedItems.firstWhere((x) => x['id'] == 'i2') as Map<String, dynamic>;
      expect(helmet['name'], equals('Helmet From Remote'));
      expect(helmet['plannedPrice'], equals(2500.0));
    });

    testWidgets('HOM-09: HomeScreen reloads merged data even when post-merge retry PUT fails', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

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
          {'id': 'i2', 'groupId': 'g1', 'name': 'Helmet From Remote', 'quantity': 1, 'plannedPrice': 2500.0, 'category': 'Other'},
        ],
      };

      int getCount = 0;
      int putCount = 0;
      Map<String, dynamic>? secondEditPushed;

      final client = MockClient((request) async {
        if (request.method == 'GET') {
          getCount++;
          if (getCount == 1) {
            return http.Response(_encodeGitHubFileResponse(basePayload, sha: 'sha_1'), 200);
          }
          return http.Response(_encodeGitHubFileResponse(remoteUpdatedPayload, sha: 'sha_2'), 200);
        }
        putCount++;
        if (putCount == 1) {
          return http.Response(jsonEncode({'message': 'conflict'}), 409);
        }
        if (putCount == 2) {
          // Post-merge retry PUT fails with 500
          return http.Response('Server Error', 500);
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        secondEditPushed = jsonDecode(utf8.decode(base64.decode(body['content'] as String)))
            as Map<String, dynamic>;
        return http.Response(jsonEncode({'content': {'sha': 'sha_3'}}), 200);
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

      final connectivityController = StreamController<List<ConnectivityResult>>.broadcast();
      addTearDown(connectivityController.close);

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            syncService: syncService,
            connectivityStream: connectivityController.stream,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // First edit: toggle i1 ('Jacket' -> Checkbox.last) -> 409 merge succeeds locally, next PUT fails with 500
      await tester.tap(find.byType(Checkbox).last);
      await tester.pumpAndSettle();

      // Even though push threw after merging, HomeScreen reloaded remote's merged changes
      expect(find.text('Helmet From Remote'), findsOneWidget);
      expect(await syncService.hasPendingChanges(), isTrue);

      // Second edit from HomeScreen: toggle i1 again -> must preserve 'Helmet From Remote'
      await tester.tap(find.byType(Checkbox).last);
      await tester.pumpAndSettle();

      expect(secondEditPushed, isNotNull);
      final pushedItems = secondEditPushed!['items'] as List;
      final helmet = pushedItems.firstWhere((x) => x['id'] == 'i2') as Map<String, dynamic>;
      expect(helmet['name'], equals('Helmet From Remote'));
      expect(helmet['plannedPrice'], equals(2500.0));
    });
  });
}
