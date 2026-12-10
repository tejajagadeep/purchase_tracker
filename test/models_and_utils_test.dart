import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:purchase_tracker/constants/app_constants.dart';
import 'package:purchase_tracker/constants/categories.dart';
import 'package:purchase_tracker/models/purchase_group.dart';
import 'package:purchase_tracker/models/purchase_item.dart';
import 'package:purchase_tracker/models/sub_group.dart';
import 'package:purchase_tracker/repositories/purchase_repository.dart';
import 'package:purchase_tracker/services/backup_service.dart';
import 'package:purchase_tracker/utils/formatters.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    CategoryConstants.setCustomIcons({});
    await CurrencyManager.saveCurrencySymbol('₹');
  });

  group('PurchaseItem Model', () {
    test('ITM-01: computes plannedTotal, actualTotal, effectiveTotal for unpurchased multi-qty item', () {
      final item = PurchaseItem(
        id: '1',
        name: 'Coat',
        quantity: 2,
        plannedPrice: 500.0,
        category: 'Other',
      );

      expect(item.plannedTotal, equals(1000.0));
      expect(item.purchasedQuantity, equals(0));
      expect(item.isPurchased, isFalse);
      expect(item.actualTotal, equals(0.0));
      expect(item.effectiveTotal, equals(1000.0));
      expect(item.datePurchased, isNull);
    });

    test('ITM-02: falls back to plannedPrice for null entries in unitActualPrices', () {
      final item = PurchaseItem(
        id: '2',
        name: 'Filter',
        quantity: 3,
        plannedPrice: 100.0,
        category: 'Other',
        purchaseDates: [DateTime(2026, 10, 1), DateTime(2026, 10, 2)],
        unitActualPrices: [90.0, null],
      );

      expect(item.purchasedQuantity, equals(2));
      expect(item.actualTotal, equals(190.0));
      expect(item.effectiveTotal, equals(190.0));
    });

    test('ITM-03: round-trips toMap/fromMap with mixed unitActualPrices and nullable fields', () {
      final item = PurchaseItem(
        id: '3',
        groupId: 'g_1',
        subGroupId: 'sg_1',
        name: 'Fuel',
        quantity: 3,
        plannedPrice: 15.0,
        actualPrice: null,
        unitActualPrices: [12.5, null, 20.0],
        category: 'Fuel & Petrol',
        purchaseDates: [
          DateTime(2026, 10, 1, 9, 0),
          DateTime(2026, 10, 2, 9, 0),
          DateTime(2026, 10, 3, 9, 0),
        ],
        isCompleted: true,
        notes: null,
      );

      final restored = PurchaseItem.fromMap(item.toMap());
      expect(restored.id, equals('3'));
      expect(restored.groupId, equals('g_1'));
      expect(restored.subGroupId, equals('sg_1'));
      expect(restored.unitActualPrices, equals([12.5, null, 20.0]));
      expect(restored.actualPrice, isNull);
      expect(restored.notes, isNull);
      expect(restored.datePurchased, equals(DateTime(2026, 10, 3, 9, 0)));
    });

    test('ITM-04: migrates legacy isPurchased/datePurchased map without purchaseDates', () {
      final restored = PurchaseItem.fromMap({
        'id': '1',
        'name': 'X',
        'quantity': 2,
        'plannedPrice': 50,
        'isPurchased': true,
        'datePurchased': '2026-10-01T10:00:00',
      });

      expect(restored.isCompleted, isTrue);
      expect(restored.purchaseDates.length, equals(2));
      expect(restored.purchaseDates.first, equals(DateTime(2026, 10, 1, 10, 0)));
    });

    test('ITM-05: ignores unparseable purchaseDates and missing optional fields', () {
      final restored = PurchaseItem.fromMap({
        'id': '5',
        'name': 'BadDate',
        'plannedPrice': 20,
        'purchaseDates': ['not-a-date'],
      });

      expect(restored.purchaseDates, isEmpty);
      expect(restored.subGroupId, isNull);
      expect(restored.actualPrice, isNull);
      expect(restored.notes, isNull);
    });

    test('ITM-06: copyWith(isPurchased: true, quantity: 3) generates 3 purchase dates', () {
      final item = PurchaseItem(
        id: '6',
        name: 'Gloves',
        quantity: 1,
        plannedPrice: 100.0,
        category: 'Other',
      );

      final updated = item.copyWith(isPurchased: true, quantity: 3);
      expect(updated.purchaseDates.length, equals(3));
    });
  });

  group('PurchaseGroup & SubGroup Models', () {
    test('GRP-01: PurchaseGroup round-trips all fields cleanly', () {
      final group = PurchaseGroup(
        id: 'g1',
        name: 'Trip',
        description: 'North',
        targetBudget: 50000.0,
        isPinned: true,
        isTemplate: false,
        createdAt: DateTime(2026, 5, 1, 12, 0),
      );

      final restored = PurchaseGroup.fromMap(group.toMap());
      expect(restored.id, equals('g1'));
      expect(restored.name, equals('Trip'));
      expect(restored.description, equals('North'));
      expect(restored.targetBudget, equals(50000.0));
      expect(restored.isPinned, isTrue);
      expect(restored.isTemplate, isFalse);
      expect(restored.createdAt, equals(DateTime(2026, 5, 1, 12, 0)));
    });

    test('GRP-02: PurchaseGroup.fromMap handles invalid createdAt and omitted keys', () {
      final restored = PurchaseGroup.fromMap({'createdAt': 'invalid-iso'});
      expect(restored.id, equals(''));
      expect(restored.name, equals(''));
      expect(restored.iconName, equals('two_wheeler'));
      expect(restored.isTemplate, isFalse);
      expect(restored.isPinned, isFalse);
    });

    test('SGP-01: SubGroup round-trips all fields cleanly', () {
      final sg = SubGroup(
        id: 'sg1',
        groupId: 'g1',
        name: 'Oct',
        targetBudget: 1200.5,
        isPinned: true,
        createdAt: DateTime(2026, 10, 1),
      );

      final restored = SubGroup.fromMap(sg.toMap());
      expect(restored.id, equals('sg1'));
      expect(restored.groupId, equals('g1'));
      expect(restored.name, equals('Oct'));
      expect(restored.targetBudget, equals(1200.5));
      expect(restored.isPinned, isTrue);
      expect(restored.createdAt, equals(DateTime(2026, 10, 1)));
    });

    test('SGP-02: SubGroup.fromMap uses safe defaults on empty map', () {
      final restored = SubGroup.fromMap({});
      expect(restored.id, equals(''));
      expect(restored.groupId, equals(''));
      expect(restored.name, equals(''));
      expect(restored.targetBudget, isNull);
      expect(restored.isPinned, isFalse);
    });
  });

  group('PurchaseRepository', () {
    late PurchaseRepository repo;

    setUp(() {
      repo = PurchaseRepository();
    });

    test('REPO-01: seeds defaults on fresh install', () async {
      final groups = await repo.getGroups();
      final templates = await repo.getTemplateGroups();
      final items = await repo.getItems();

      expect(groups.single.id, equals('bike_touring'));
      expect(groups.single.name, equals('Main Purchase Group'));
      expect(templates.single.id, equals('template_general'));
      expect(items, isEmpty);
    });

    test('REPO-02: saveItemsForGroup replaces only items of the target group', () async {
      await repo.saveItems([
        PurchaseItem(id: 'a1', groupId: 'g1', name: 'Old', plannedPrice: 10, category: 'Other'),
        PurchaseItem(id: 'b1', groupId: 'g2', name: 'Keep', plannedPrice: 20, category: 'Other'),
      ]);

      await repo.saveItemsForGroup('g1', [
        PurchaseItem(id: 'a2', groupId: 'g1', name: 'New', plannedPrice: 30, category: 'Other'),
      ]);

      final g1Items = await repo.getItems(groupId: 'g1');
      final g2Items = await repo.getItems(groupId: 'g2');
      expect(g1Items.map((e) => e.id), equals(['a2']));
      expect(g2Items.map((e) => e.id), equals(['b1']));
    });

    test('REPO-03: deleteGroup cascades removal to items and subgroups for that group only', () async {
      await repo.saveGroups([
        PurchaseGroup(id: 'g1', name: 'G1'),
        PurchaseGroup(id: 'g2', name: 'G2'),
      ]);
      await repo.saveSubGroups([
        SubGroup(id: 'sg1', groupId: 'g1', name: 'SG1'),
        SubGroup(id: 'sg2', groupId: 'g2', name: 'SG2'),
      ]);
      await repo.saveItems([
        PurchaseItem(id: 'i1', groupId: 'g1', name: 'I1', plannedPrice: 10, category: 'Other'),
        PurchaseItem(id: 'i2', groupId: 'g2', name: 'I2', plannedPrice: 20, category: 'Other'),
      ]);

      await repo.deleteGroup('g1');

      expect((await repo.getGroups()).map((g) => g.id), equals(['g2']));
      expect((await repo.getSubGroups()).map((sg) => sg.id), equals(['sg2']));
      expect((await repo.getItems()).map((i) => i.id), equals(['i2']));
    });

    test('REPO-04: sorts pinned groups and subgroups first, then by createdAt ascending', () async {
      await repo.saveGroups([
        PurchaseGroup(id: 'u2', name: 'U2', createdAt: DateTime(2026, 1, 2), isPinned: false),
        PurchaseGroup(id: 'p1', name: 'P1', createdAt: DateTime(2026, 1, 5), isPinned: true),
        PurchaseGroup(id: 'u1', name: 'U1', createdAt: DateTime(2026, 1, 1), isPinned: false),
      ]);
      await repo.saveSubGroups([
        SubGroup(id: 'su2', groupId: 'u1', name: 'SU2', createdAt: DateTime(2026, 2, 2)),
        SubGroup(id: 'sp1', groupId: 'u1', name: 'SP1', createdAt: DateTime(2026, 2, 5), isPinned: true),
        SubGroup(id: 'su1', groupId: 'u1', name: 'SU1', createdAt: DateTime(2026, 2, 1)),
      ]);

      expect((await repo.getGroups()).map((g) => g.id), equals(['p1', 'u1', 'u2']));
      expect((await repo.getSubGroups(groupId: 'u1')).map((sg) => sg.id), equals(['sp1', 'su1', 'su2']));
    });

    test('REPO-05: getTemplateItems deduplicates items by groupId + lowercased name + plannedPrice', () async {
      await repo.getTemplateGroups();
      await repo.saveItems([
        PurchaseItem(id: 't1', groupId: 'template_general', name: 'Milk', plannedPrice: 50, category: 'Other'),
        PurchaseItem(id: 't2', groupId: 'template_general', name: ' milk ', plannedPrice: 50, category: 'Other'),
        PurchaseItem(id: 't3', groupId: 'template_general', name: 'Milk', plannedPrice: 60, category: 'Other'),
      ]);

      final templates = await repo.getTemplateItems(templateGroupId: 'template_general');
      expect(templates.length, equals(2));
    });

    test('REPO-06: returns empty list gracefully when storage JSON is corrupted', () async {
      SharedPreferences.setMockInitialValues({
        'purchase_items_v1': '{broken_json',
        'purchase_subgroups_v1': '{broken_json',
      });

      expect(await repo.getItems(), isEmpty);
      expect(await repo.getSubGroups(), isEmpty);
    });

    test('REPO-07: saveRegularGroups preserves template groups', () async {
      await repo.saveGroups([
        PurchaseGroup(id: 'g1', name: 'Regular 1'),
        PurchaseGroup(id: 'tpl_1', name: 'Master Template', isTemplate: true),
      ]);

      await repo.saveRegularGroups([
        PurchaseGroup(id: 'g1', name: 'Regular Updated', isPinned: true),
        PurchaseGroup(id: 'g2', name: 'Regular 2'),
      ]);

      final regular = await repo.getGroups(includeTemplates: false);
      final templates = await repo.getTemplateGroups();
      expect(regular.map((g) => g.id), equals(['g1', 'g2']));
      expect(templates.map((g) => g.id), equals(['tpl_1']));
      expect(templates.single.name, equals('Master Template'));
    });
  });

  group('CategoryManager & Formatters', () {
    test('CAT-01: merges custom categories, sorts alphabetically, and keeps Other last', () async {
      SharedPreferences.setMockInitialValues({
        'custom_categories_v1': jsonEncode(['Zebra', 'Alpha']),
      });

      final cats = await CategoryManager.loadCategories();
      expect(cats, containsAll(['Zebra', 'Alpha']));
      expect(cats.first, equals('Alpha'));
      expect(cats.last, equals('Other'));
    });

    test('CAT-02: saves custom category icon and falls back to keyword/default icons', () async {
      await CategoryManager.saveCategoryIcon('Fuel & Travel', Icons.flight);
      await CategoryManager.loadCategories();

      expect(CategoryConstants.getIcon('Fuel & Travel'), equals(Icons.flight));
      expect(CategoryConstants.getIcon('Car Loan'), equals(Icons.account_balance));
      expect(CategoryConstants.getIcon('Unrecognized Misc'), equals(Icons.category_outlined));
    });

    test('CAT-03: handles corrupted category JSON gracefully', () async {
      SharedPreferences.setMockInitialValues({
        'custom_categories_v1': '{bad',
        'custom_category_icons_v1': '{bad',
      });

      final cats = await CategoryManager.loadCategories();
      expect(cats.length, equals(CategoryConstants.defaultCategories.length));
      expect(cats.last, equals('Other'));
    });

    test('CAT-04: rename chain A->B->C, rename back A->B->A without cycle, and default suppression on reload', () async {
      await CategoryManager.loadCategories();

      // Rename default Camping -> Outdoors and verify reload does not re-add Camping
      await CategoryManager.renameCategory('Camping', 'Outdoors');
      final initialCats = await CategoryManager.loadCategories();
      final updated = initialCats.map((c) => c == 'Camping' ? 'Outdoors' : c).toList();
      await CategoryManager.saveCategories(updated);

      final reloaded = await CategoryManager.loadCategories();
      expect(reloaded, isNot(contains('Camping')));
      expect(reloaded, contains('Outdoors'));
      expect(await CategoryManager.loadRemovedDefaultCategories(), contains('Camping'));

      // Chain A -> B -> C
      await CategoryManager.renameCategory('CatA', 'CatB');
      await CategoryManager.renameCategory('CatB', 'CatC');
      expect(await CategoryManager.loadCategoryRenames(), containsPair('CatA', 'CatC'));
      expect(await CategoryManager.loadCategoryRenames(), containsPair('CatB', 'CatC'));

      // Rename back C -> CatA (no cycle, CatA key deleted)
      await CategoryManager.renameCategory('CatC', 'CatA');
      final renames = await CategoryManager.loadCategoryRenames();
      expect(renames.containsKey('CatA'), isFalse);
      expect(renames['CatB'], equals('CatA'));
      expect(renames['CatC'], equals('CatA'));
    });

    test('CAT-05: re-creating a previously renamed category keeps moved custom icon on renamed target', () async {
      await CategoryManager.saveCategoryIcon('Camping', Icons.flight);
      await CategoryManager.renameCategory('Camping', 'Wild Camping');
      final catsAfterRename = await CategoryManager.loadCategories();
      await CategoryManager.saveCategories(
        catsAfterRename.map((c) => c == 'Camping' ? 'Wild Camping' : c).toList(),
      );

      // Re-create Camping
      await CategoryManager.recreateCategory('Camping');
      final catsWithCamping = [...await CategoryManager.loadCategories(), 'Camping'];
      await CategoryManager.saveCategories(catsWithCamping);

      expect((await CategoryManager.loadCategoryRenames()).containsKey('Camping'), isFalse);
      expect(await CategoryManager.loadRemovedDefaultCategories(), isNot(contains('Camping')));
      await CategoryManager.loadCategories();
      // Custom icon moved onto Wild Camping and is no longer overriding Camping
      expect(CategoryConstants.getIcon('Wild Camping'), equals(Icons.flight));
      expect(CategoryConstants.getIcon('Camping'), equals(CategoryConstants.predefinedIcons['Camping']));
    });

    test('FMT-01: formats Indian grouping, decimals, and negative amounts', () async {
      await CurrencyManager.saveCurrencySymbol('₹');
      expect(formatCurrency(250000), equals('₹2,50,000'));
      expect(formatCurrency(49.5), equals('₹49.50'));
      expect(formatCurrency(-1200), equals('- ₹1,200'));
      expect(formatCurrencyWithDecimals(50), equals('₹50.00'));
    });

    test('FMT-02: formatPriceForInput preserves decimals cleanly and formatDate formats date', () async {
      await CurrencyManager.saveCurrencySymbol('\$');
      expect(formatPriceForInput(50.0), equals('50'));
      expect(formatPriceForInput(12.50), equals('12.5'));
      expect(formatPriceForInput(12.75), equals('12.75'));
      expect(formatDate(DateTime(2026, 12, 9)), equals('9 Dec 2026'));
    });
  });

  group('BackupService', () {
    late PurchaseRepository repo;
    late BackupService backupService;

    setUp(() {
      repo = PurchaseRepository();
      backupService = BackupService();
    });

    test('BKP-01: createBackupJson exports complete schema including non-default currency', () async {
      await CurrencyManager.saveCurrencySymbol('\$');
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Trip')]);
      await repo.saveSubGroups([SubGroup(id: 'sg1', groupId: 'g1', name: 'Day 1')]);
      await repo.saveItems([
        PurchaseItem(id: 'i1', groupId: 'g1', subGroupId: 'sg1', name: 'Tent', plannedPrice: 99, category: 'Camping'),
      ]);

      final decoded = jsonDecode(await backupService.createBackupJson()) as Map<String, dynamic>;
      expect(decoded['app'], equals('Purchase Tracker'));
      expect(decoded['version'], equals(AppConstants.appVersion));
      expect(decoded['currencySymbol'], equals('\$'));
      expect((decoded['groups'] as List).length, equals(1));
      expect((decoded['subGroups'] as List).length, equals(1));
      expect((decoded['items'] as List).length, equals(1));
    });

    test('BKP-02: always writes currencySymbol including default rupee symbol', () async {
      await CurrencyManager.saveCurrencySymbol('₹');
      final decoded = jsonDecode(await backupService.createBackupJson()) as Map<String, dynamic>;
      expect(decoded['currencySymbol'], equals('₹'));
    });

    test('BKP-08: round-trips customCategoryIcons, currencySymbol reset, and unknown root fields', () async {
      await CategoryManager.saveCategoryIcon('Food & Dining', Icons.flight);
      await CurrencyManager.saveCurrencySymbol('\$');

      final rawWithExtras = {
        'app': 'Purchase Tracker',
        'version': AppConstants.appVersion,
        'exportedAt': '2026-10-01T10:00:00.000',
        'groups': [
          {'id': 'g1', 'name': 'Trip'}
        ],
        'subGroups': [],
        'categories': ['Food & Dining', 'Other'],
        'customCategoryIcons': {
          'Food & Dining': 'restaurant',
          'FutureCat': 'future_web_icon_key',
        },
        'unknownTopLevelFlag': true,
        'webMetadata': {'layout': 'grid', 'count': 3},
        'items': [],
      };

      final restored = await backupService.restoreFromRawJson(
        jsonEncode(rawWithExtras),
        merge: false,
      );
      expect(restored, isTrue);
      // Missing currencySymbol resets to default ₹
      expect(CurrencyManager.currentSymbol, equals('₹'));
      await CategoryManager.loadCategories();
      expect(CategoryConstants.getIcon('Food & Dining'), equals(Icons.restaurant));

      final exported = jsonDecode(await backupService.createBackupJson()) as Map<String, dynamic>;
      expect(exported['currencySymbol'], equals('₹'));
      expect(exported['customCategoryIcons'], equals({
        'Food & Dining': 'restaurant',
        'FutureCat': 'future_web_icon_key',
      }));
      expect(exported['unknownTopLevelFlag'], isTrue);
      expect(exported['webMetadata'], equals({'layout': 'grid', 'count': 3}));
    });

    test('BKP-03: restoreFromRawJson(merge: false) clears existing items and subGroups when remote arrays are empty', () async {
      await repo.saveGroups([PurchaseGroup(id: 'g1', name: 'Trip')]);
      await repo.saveSubGroups([SubGroup(id: 'sg1', groupId: 'g1', name: 'Day 1')]);
      await repo.saveItems([
        PurchaseItem(id: 'i1', groupId: 'g1', subGroupId: 'sg1', name: 'Deleted', plannedPrice: 10, category: 'Other'),
      ]);

      final ok = await backupService.restoreFromRawJson(
        jsonEncode({
          'groups': [
            {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false}
          ],
          'subGroups': [],
          'items': [],
          'categories': ['Other'],
        }),
        merge: false,
      );

      expect(ok, isTrue);
      expect(await repo.getSubGroups(), isEmpty);
      expect(await repo.getItems(), isEmpty);
    });

    test('BKP-04: restoreFromRawJson(merge: false) adds fallback regular group if remote has templates only', () async {
      final ok = await backupService.restoreFromRawJson(
        jsonEncode({
          'groups': [
            {'id': 't1', 'name': 'T', 'isTemplate': true}
          ],
          'items': [
            {'id': 'i1', 'groupId': 't1', 'name': 'X', 'plannedPrice': 10}
          ],
        }),
        merge: false,
      );

      expect(ok, isTrue);
      final regularGroups = await repo.getGroups(includeTemplates: false);
      expect(regularGroups, isNotEmpty);
      expect(regularGroups.first.id, equals('bike_touring'));
    });

    test('BKP-05: merge mode matches groups by isTemplate flag so regular and template groups never collide', () async {
      await repo.saveGroups([
        PurchaseGroup(id: 'g_reg', name: 'Work', isTemplate: false),
        PurchaseGroup(id: 'g_tpl', name: 'Work', isTemplate: true),
      ]);

      final ok = await backupService.restoreFromRawJson(
        jsonEncode({
          'groups': [
            {'id': 'incoming_tpl', 'name': 'Work', 'isTemplate': true}
          ],
          'items': [
            {'id': 'i_tpl', 'groupId': 'incoming_tpl', 'name': 'Pen', 'plannedPrice': 5}
          ],
        }),
        merge: true,
      );

      expect(ok, isTrue);
      final items = await repo.getItems();
      expect(items.single.groupId, equals('g_tpl'));
    });

    test('BKP-06: rejects invalid JSON and empty objects without modifying existing data', () async {
      await repo.saveItems([
        PurchaseItem(id: 'keep', groupId: 'bike_touring', name: 'Keep', plannedPrice: 50, category: 'Other'),
      ]);

      expect(await backupService.restoreFromRawJson('not json', merge: false), isFalse);
      expect(await backupService.restoreFromRawJson('{}', merge: false), isFalse);
      expect(await backupService.restoreFromRawJson('{}', merge: true), isFalse);
      expect((await repo.getItems()).single.id, equals('keep'));
    });

    test('BKP-07: restoreFromRawJson imports legacy raw array of items', () async {
      final ok = await backupService.restoreFromRawJson(
        jsonEncode([
          {'id': 'arr1', 'groupId': 'bike_touring', 'name': 'Helmet', 'plannedPrice': 100}
        ]),
        merge: false,
      );

      expect(ok, isTrue);
      expect((await repo.getItems()).single.name, equals('Helmet'));
    });

    test('BKP-09: legacy backup without categoryRenames or removedDefaultCategories loads unchanged and merge normalizes old categories', () async {
      final oldJson = jsonEncode({
        'app': 'Purchase Tracker',
        'version': '2.3.0',
        'groups': [
          {'id': 'g_old', 'name': 'Old Trip'}
        ],
        'subGroups': [],
        'categories': ['Camping', 'Other'],
        'items': [
          {'id': 'i_old', 'groupId': 'g_old', 'name': 'Tent', 'plannedPrice': 99.0, 'category': 'Camping'}
        ],
      });

      final restored = await backupService.restoreFromRawJson(oldJson, merge: false);
      expect(restored, isTrue);
      expect(await CategoryManager.loadCategoryRenames(), isEmpty);
      expect(await CategoryManager.loadRemovedDefaultCategories(), isEmpty);
      expect((await repo.getItems()).single.category, equals('Camping'));

      // Rename Camping -> Outdoors locally, then merge-import old item with 'Camping'
      await CategoryManager.renameCategory('Camping', 'Outdoors');
      final cats = await CategoryManager.loadCategories();
      await CategoryManager.saveCategories(cats.where((c) => c != 'Camping').toList()..add('Outdoors'));
      await repo.saveItems([
        PurchaseItem(id: 'i_old', groupId: 'g_old', name: 'Tent', plannedPrice: 99, category: 'Outdoors'),
      ]);

      final mergeOld = await backupService.restoreFromRawJson(
        jsonEncode({
          'groups': [
            {'id': 'g_old', 'name': 'Old Trip'}
          ],
          'categories': ['Camping', 'Other'],
          'items': [
            {'id': 'i_incoming', 'groupId': 'g_old', 'name': 'Stove', 'plannedPrice': 50.0, 'category': 'Camping'}
          ],
        }),
        merge: true,
      );
      expect(mergeOld, isTrue);
      final mergedItems = await repo.getItems();
      expect(mergedItems.firstWhere((i) => i.name == 'Stove').category, equals('Outdoors'));
      final exported = await backupService.createBackupData();
      expect(exported['categories'], isNot(contains('Camping')));
    });
  });
}
