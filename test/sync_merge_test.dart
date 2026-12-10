import 'package:flutter_test/flutter_test.dart';
import 'package:purchase_tracker/services/sync_merge.dart';

Map<String, dynamic> _makeSnapshot({
  List<Map<String, dynamic>> groups = const [],
  List<Map<String, dynamic>> subGroups = const [],
  List<Map<String, dynamic>> items = const [],
  List<String> categories = const ['Food & Dining', 'Riding Gear', 'Other'],
  String currencySymbol = '₹',
  Map<String, dynamic>? customCategoryIcons,
  Map<String, dynamic> extra = const {},
}) {
  return {
    'app': 'Purchase Tracker',
    'version': '2.3.6',
    'exportedAt': '2026-10-01T10:00:00.000',
    'groups': groups,
    'subGroups': subGroups,
    'categories': categories,
    if (customCategoryIcons != null) 'customCategoryIcons': customCategoryIcons,
    'currencySymbol': currencySymbol,
    'items': items,
    ...extra,
  };
}

void main() {
  group('SyncMerge.threeWayMerge', () {
    test('keeps local-only and remote-only modifications across entities', () {
      final base = _makeSnapshot(
        groups: [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false, 'createdAt': '2026-01-01T00:00:00.000'},
        ],
        subGroups: [
          {'id': 'sg1', 'groupId': 'g1', 'name': 'Oct', 'isPinned': false, 'createdAt': '2026-01-01T00:00:00.000'},
        ],
        items: [
          {'id': 'i1', 'groupId': 'g1', 'subGroupId': 'sg1', 'name': 'Jacket', 'plannedPrice': 5000.0, 'category': 'Riding Gear'},
          {'id': 'i2', 'groupId': 'g1', 'subGroupId': 'sg1', 'name': 'Helmet', 'plannedPrice': 3000.0, 'category': 'Riding Gear'},
        ],
      );

      final local = _makeSnapshot(
        groups: [
          {'id': 'g1', 'name': 'Trip Renamed Locally', 'isTemplate': false, 'isPinned': true, 'createdAt': '2026-01-01T00:00:00.000'},
        ],
        subGroups: [
          {'id': 'sg1', 'groupId': 'g1', 'name': 'Oct', 'isPinned': false, 'createdAt': '2026-01-01T00:00:00.000'},
        ],
        items: [
          {'id': 'i1', 'groupId': 'g1', 'subGroupId': 'sg1', 'name': 'Jacket', 'plannedPrice': 5500, 'category': 'Riding Gear'},
          {'id': 'i2', 'groupId': 'g1', 'subGroupId': 'sg1', 'name': 'Helmet', 'plannedPrice': 3000.0, 'category': 'Riding Gear'},
        ],
      );

      final remote = _makeSnapshot(
        groups: [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false, 'createdAt': '2026-01-01T00:00:00.000'},
        ],
        subGroups: [
          {'id': 'sg1', 'groupId': 'g1', 'name': 'October', 'isPinned': true, 'createdAt': '2026-01-01T00:00:00.000'},
        ],
        items: [
          {'id': 'i1', 'groupId': 'g1', 'subGroupId': 'sg1', 'name': 'Jacket', 'plannedPrice': 5000, 'category': 'Riding Gear'},
          {'id': 'i2', 'groupId': 'g1', 'subGroupId': 'sg1', 'name': 'Helmet', 'plannedPrice': 3500.0, 'isCompleted': true, 'category': 'Riding Gear'},
        ],
      );

      final merged = SyncMerge.threeWayMerge(base: base, local: local, remote: remote);
      final groups = merged['groups'] as List;
      final subGroups = merged['subGroups'] as List;
      final items = merged['items'] as List;

      expect(groups[0]['name'], equals('Trip Renamed Locally'));
      expect(groups[0]['isPinned'], isTrue);
      expect(subGroups[0]['name'], equals('October'));
      expect(subGroups[0]['isPinned'], isTrue);
      expect(items.firstWhere((i) => i['id'] == 'i1')['plannedPrice'], equals(5500));
      expect(items.firstWhere((i) => i['id'] == 'i2')['plannedPrice'], equals(3500.0));
      expect(items.firstWhere((i) => i['id'] == 'i2')['isCompleted'], isTrue);
    });

    test('prefers local version on conflicting modifications to same entity', () {
      final base = _makeSnapshot(
        items: [{'id': 'i1', 'groupId': 'g1', 'name': 'Coffee', 'plannedPrice': 20, 'category': 'Food & Dining'}],
      );
      final local = _makeSnapshot(
        items: [{'id': 'i1', 'groupId': 'g1', 'name': 'Coffee Local', 'plannedPrice': 25, 'category': 'Food & Dining'}],
      );
      final remote = _makeSnapshot(
        items: [{'id': 'i1', 'groupId': 'g1', 'name': 'Coffee Remote', 'plannedPrice': 30, 'category': 'Food & Dining'}],
      );

      final merged = SyncMerge.threeWayMerge(base: base, local: local, remote: remote);
      final items = merged['items'] as List;
      expect(items.length, equals(1));
      expect(items[0]['name'], equals('Coffee Local'));
      expect(items[0]['plannedPrice'], equals(25));
    });

    test('deletes entity when deleted on one side and unmodified on the other', () {
      final base = _makeSnapshot(
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Del Local', 'plannedPrice': 10, 'category': 'Other'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Del Remote', 'plannedPrice': 20, 'category': 'Other'},
        ],
      );
      final local = _makeSnapshot(
        items: [
          {'id': 'i2', 'groupId': 'g1', 'name': 'Del Remote', 'plannedPrice': 20, 'category': 'Other'},
        ],
      );
      final remote = _makeSnapshot(
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Del Local', 'plannedPrice': 10, 'category': 'Other'},
        ],
      );

      final merged = SyncMerge.threeWayMerge(base: base, local: local, remote: remote);
      expect(merged['items'], isEmpty);
    });

    test('preserves modified entity when deleted on the other side', () {
      final base = _makeSnapshot(
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Local Modified', 'plannedPrice': 10, 'category': 'Other'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Remote Modified', 'plannedPrice': 20, 'category': 'Other'},
        ],
      );
      final local = _makeSnapshot(
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Local Modified!', 'plannedPrice': 15, 'category': 'Other'},
        ],
      );
      final remote = _makeSnapshot(
        items: [
          {'id': 'i2', 'groupId': 'g1', 'name': 'Remote Modified!', 'plannedPrice': 25, 'category': 'Other'},
        ],
      );

      final merged = SyncMerge.threeWayMerge(base: base, local: local, remote: remote);
      final items = merged['items'] as List;
      expect(items.map((i) => i['id']), equals(['i1', 'i2']));
      expect(items[0]['name'], equals('Local Modified!'));
      expect(items[1]['name'], equals('Remote Modified!'));
    });

    test('keeps additions from both sides and matches by id rather than name', () {
      final base = _makeSnapshot(
        groups: [{'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false}],
      );
      final local = _makeSnapshot(
        groups: [
          {'id': 'g1', 'name': 'Trip Renamed', 'isTemplate': false, 'isPinned': false},
          {'id': 'g_loc', 'name': 'Shared Name', 'isTemplate': false, 'isPinned': false},
        ],
      );
      final remote = _makeSnapshot(
        groups: [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false},
          {'id': 'g_rem', 'name': 'Shared Name', 'isTemplate': false, 'isPinned': false},
        ],
      );

      final merged = SyncMerge.threeWayMerge(base: base, local: local, remote: remote);
      final groups = merged['groups'] as List;
      expect(groups.map((g) => g['id']), equals(['g1', 'g_loc', 'g_rem']));
      expect(groups[0]['name'], equals('Trip Renamed'));
    });

    test('merges categories as union, removes one-sided deletions, retains item-referenced categories, and deduplicates', () {
      final base = _makeSnapshot(
        categories: ['A', 'B', 'C', 'Other'],
        items: [],
      );
      final local = _makeSnapshot(
        categories: ['A', 'C', 'LocalCat', 'Other'],
        items: [],
      );
      final remote = _makeSnapshot(
        categories: ['A', 'A', 'B', 'RemoteCat', 'Other'],
        items: [],
      );

      final merged = SyncMerge.threeWayMerge(base: base, local: local, remote: remote);
      expect(merged['categories'], equals(['A', 'LocalCat', 'RemoteCat', 'Other']));

      final remoteWithItem = _makeSnapshot(
        categories: ['A', 'B', 'RemoteCat', 'Other'],
        items: [{'id': 'i_new', 'groupId': 'g1', 'name': 'New', 'plannedPrice': 10, 'category': 'B'}],
      );
      final mergedRetained = SyncMerge.threeWayMerge(base: base, local: local, remote: remoteWithItem);
      expect(mergedRetained['categories'], equals(['A', 'B', 'LocalCat', 'RemoteCat', 'Other']));
    });

    test('merges scalar fields currencySymbol, customCategoryIcons, and unknown root fields', () {
      final base = _makeSnapshot(
        currencySymbol: '₹',
        customCategoryIcons: {'Camping': 'other_houses'},
        extra: {'flagA': 1, 'flagB': 'base', 'flagDel': true},
      );
      final localUnchanged = _makeSnapshot(
        currencySymbol: '₹',
        customCategoryIcons: {'Camping': 'other_houses'},
        extra: {'flagA': 1, 'flagB': 'base', 'flagDel': true},
      );
      final remoteChanged = _makeSnapshot(
        currencySymbol: '\$',
        customCategoryIcons: {'Camping': 'flight'},
        extra: {'flagA': 1, 'flagB': 'remote', 'flagNew': 'hi'},
      );

      final resRemote = SyncMerge.threeWayMerge(base: base, local: localUnchanged, remote: remoteChanged);
      expect(resRemote['currencySymbol'], equals('\$'));
      expect(resRemote['customCategoryIcons'], equals({'Camping': 'flight'}));
      expect(resRemote['flagB'], equals('remote'));
      expect(resRemote['flagNew'], equals('hi'));
      expect(resRemote.containsKey('flagDel'), isFalse);

      final localChanged = _makeSnapshot(
        currencySymbol: '€',
        customCategoryIcons: {'Camping': 'build'},
        extra: {'flagA': 1, 'flagB': 'local', 'flagDel': true},
      );
      final resConflict = SyncMerge.threeWayMerge(base: base, local: localChanged, remote: remoteChanged);
      expect(resConflict['currencySymbol'], equals('€'));
      expect(resConflict['customCategoryIcons'], equals({'Camping': 'build'}));
      expect(resConflict['flagB'], equals('local'));
    });

    test('ignores exportedAt in snapshot equality comparison', () {
      final a = _makeSnapshot(groups: [{'id': 'g1', 'name': 'Trip'}]);
      final b = Map<String, dynamic>.from(_makeSnapshot(groups: [{'id': 'g1', 'name': 'Trip'}]))
        ..['exportedAt'] = '2026-12-10T12:00:00.000';
      expect(SyncMerge.areSnapshotsEqualIgnoringExportedAt(a, b), isTrue);

      final c = _makeSnapshot(groups: [{'id': 'g1', 'name': 'Trip Edited'}]);
      expect(SyncMerge.areSnapshotsEqualIgnoringExportedAt(a, c), isFalse);
    });

    test('enforces referential integrity cleanup for orphaned subgroups and items while keeping valid entities untouched', () {
      final base = _makeSnapshot(
        groups: [
          {'id': 'bike_touring', 'name': 'Main Purchase Group', 'isTemplate': false, 'isPinned': false},
          {'id': 'g_del', 'name': 'Deleted Group', 'isTemplate': false, 'isPinned': false},
          {'id': 'g_valid', 'name': 'Valid Group', 'isTemplate': false, 'isPinned': false},
        ],
        subGroups: [
          {'id': 'sg_orphan_parent', 'groupId': 'g_del', 'name': 'Orphan SG', 'isPinned': false},
          {'id': 'sg_del', 'groupId': 'g_valid', 'name': 'Deleted SG', 'isPinned': false},
          {'id': 'sg_valid', 'groupId': 'g_valid', 'name': 'Valid SG', 'isPinned': false},
        ],
        items: [
          {'id': 'i_valid', 'groupId': 'g_valid', 'subGroupId': 'sg_valid', 'name': 'Valid Item', 'plannedPrice': 100.0, 'category': 'Other'},
        ],
      );

      final local = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        subGroups: List<Map<String, dynamic>>.from(base['subGroups'] as List),
        items: [
          ...(base['items'] as List).cast<Map<String, dynamic>>(),
          {'id': 'i_orphan_group', 'groupId': 'g_del', 'subGroupId': 'sg_orphan_parent', 'name': 'Orphan Group Item', 'plannedPrice': 200.0, 'category': 'Other'},
          {'id': 'i_orphan_sg', 'groupId': 'g_valid', 'subGroupId': 'sg_del', 'name': 'Orphan SG Item', 'plannedPrice': 300.0, 'category': 'Other'},
        ],
      );

      final remote = _makeSnapshot(
        groups: [
          {'id': 'bike_touring', 'name': 'Main Purchase Group', 'isTemplate': false, 'isPinned': false},
          {'id': 'g_valid', 'name': 'Valid Group', 'isTemplate': false, 'isPinned': false},
        ],
        subGroups: [
          {'id': 'sg_valid', 'groupId': 'g_valid', 'name': 'Valid SG', 'isPinned': false},
        ],
        items: List<Map<String, dynamic>>.from(base['items'] as List),
      );

      final merged = SyncMerge.threeWayMerge(base: base, local: local, remote: remote);
      final subGroups = merged['subGroups'] as List;
      final items = merged['items'] as List;

      // 1. Subgroup whose parent group was deleted is removed
      expect(subGroups.any((sg) => sg['id'] == 'sg_orphan_parent'), isFalse);
      expect(subGroups.map((sg) => sg['id']), equals(['sg_valid']));

      // 2. Item whose parent group was deleted moves to default group ('bike_touring') with null subGroupId
      final orphanGroupItem = items.firstWhere((i) => i['id'] == 'i_orphan_group') as Map<String, dynamic>;
      expect(orphanGroupItem['groupId'], equals('bike_touring'));
      expect(orphanGroupItem['subGroupId'], isNull);

      // 3. Item whose parent subgroup was deleted moves to default subgroup (null)
      final orphanSgItem = items.firstWhere((i) => i['id'] == 'i_orphan_sg') as Map<String, dynamic>;
      expect(orphanSgItem['groupId'], equals('g_valid'));
      expect(orphanSgItem['subGroupId'], isNull);

      // 4 & 5. Valid entities remain unchanged
      final validItem = items.firstWhere((i) => i['id'] == 'i_valid') as Map<String, dynamic>;
      expect(validItem['groupId'], equals('g_valid'));
      expect(validItem['subGroupId'], equals('sg_valid'));
      expect(validItem['name'], equals('Valid Item'));
    });

    test('SM-09: drops orphaned items whose deleted parent group was a template group', () {
      final base = _makeSnapshot(
        groups: [
          {'id': 'bike_touring', 'name': 'Main Purchase Group', 'isTemplate': false, 'isPinned': false},
          {'id': 'tpl_del', 'name': 'Deleted Template', 'isTemplate': true, 'isPinned': false},
          {'id': 'g_del', 'name': 'Deleted Regular', 'isTemplate': false, 'isPinned': false},
        ],
        items: [
          {'id': 'i_tpl', 'groupId': 'tpl_del', 'name': 'Template Item', 'quantity': 1, 'plannedPrice': 100.0, 'category': 'Other'},
        ],
      );

      final local = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        items: [
          // Local modifies i_tpl and adds an item under g_del
          {'id': 'i_tpl', 'groupId': 'tpl_del', 'name': 'Template Item Edited', 'quantity': 2, 'plannedPrice': 100.0, 'category': 'Other'},
          {'id': 'i_reg_orphan', 'groupId': 'g_del', 'name': 'Regular Orphan', 'quantity': 1, 'plannedPrice': 50.0, 'category': 'Other'},
        ],
      );

      final remote = _makeSnapshot(
        groups: [
          {'id': 'bike_touring', 'name': 'Main Purchase Group', 'isTemplate': false, 'isPinned': false},
        ],
        items: [],
      );

      final merged = SyncMerge.threeWayMerge(base: base, local: local, remote: remote);
      final items = merged['items'] as List;

      // Orphaned template item must be dropped, not moved to bike_touring
      expect(items.any((i) => i['id'] == 'i_tpl'), isFalse);

      // Orphaned regular item still falls back to bike_touring
      final regularOrphan = items.firstWhere((i) => i['id'] == 'i_reg_orphan') as Map<String, dynamic>;
      expect(regularOrphan['groupId'], equals('bike_touring'));
    });

    test('SM-10: rename on device A merges with remote items carrying old name without re-adding old name', () {
      final base = _makeSnapshot(
        groups: [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false},
        ],
        categories: ['Camping', 'Riding Gear', 'Other'],
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Tent', 'plannedPrice': 100.0, 'category': 'Camping'},
        ],
      );

      final localA = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        categories: ['Riding Gear', 'Wilderness', 'Other'],
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Tent', 'plannedPrice': 100.0, 'category': 'Wilderness'},
        ],
        extra: {
          'categoryRenames': {'Camping': 'Wilderness'},
          'removedDefaultCategories': ['Camping'],
        },
      );

      final remoteB = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        categories: ['Camping', 'Riding Gear', 'Other'],
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Tent', 'plannedPrice': 150.0, 'category': 'Camping'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Sleeping Bag', 'plannedPrice': 80.0, 'category': 'Camping'},
        ],
      );

      final merged = SyncMerge.threeWayMerge(base: base, local: localA, remote: remoteB);
      final items = merged['items'] as List;
      final cats = merged['categories'] as List;

      expect(items.firstWhere((i) => i['id'] == 'i1')['category'], equals('Wilderness'));
      expect(items.firstWhere((i) => i['id'] == 'i2')['category'], equals('Wilderness'));
      expect(cats, contains('Wilderness'));
      expect(cats, isNot(contains('Camping')));
      expect(merged['categoryRenames'], equals({'Camping': 'Wilderness'}));
    });

    test('SM-11 & SM-12: resolves rename chains A->B->C and protects against cycles in normalizeCategories', () {
      final chained = _makeSnapshot(
        categories: ['CatA', 'CatB', 'CatC', 'Other'],
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Item1', 'plannedPrice': 10.0, 'category': 'CatA'},
          {'id': 'i2', 'groupId': 'g1', 'name': 'Item2', 'plannedPrice': 20.0, 'category': 'CatB'},
        ],
        extra: {
          'categoryRenames': {'CatA': 'CatB', 'CatB': 'CatC'},
        },
      );

      final normalized = SyncMerge.normalizeCategories(chained);
      final items = normalized['items'] as List;
      final cats = normalized['categories'] as List;
      expect(items.firstWhere((i) => i['id'] == 'i1')['category'], equals('CatC'));
      expect(items.firstWhere((i) => i['id'] == 'i2')['category'], equals('CatC'));
      expect(normalized['categoryRenames'], equals({'CatA': 'CatC', 'CatB': 'CatC'}));
      expect(cats, isNot(contains('CatA')));
      expect(cats, isNot(contains('CatB')));
      expect(cats, contains('CatC'));

      // Direct cycle + entry leading into cycle: drop all involved keys & idempotent
      final cyclic = _makeSnapshot(
        categories: ['Alpha', 'Beta', 'Gamma', 'Other'],
        items: [
          {'id': 'P', 'groupId': 'g1', 'name': 'Item P', 'plannedPrice': 10.0, 'category': 'Alpha'},
          {'id': 'Q', 'groupId': 'g1', 'name': 'Item Q', 'plannedPrice': 20.0, 'category': 'Beta'},
          {'id': 'R', 'groupId': 'g1', 'name': 'Item R', 'plannedPrice': 30.0, 'category': 'Gamma'},
        ],
        extra: {
          'categoryRenames': {'Alpha': 'Beta', 'Beta': 'Alpha', 'Gamma': 'Alpha'},
        },
      );
      final cycleSafe = SyncMerge.normalizeCategories(cyclic);
      final cycleItems = cycleSafe['items'] as List;
      expect(cycleItems.firstWhere((i) => i['id'] == 'P')['category'], equals('Alpha'));
      expect(cycleItems.firstWhere((i) => i['id'] == 'Q')['category'], equals('Beta'));
      expect(cycleItems.firstWhere((i) => i['id'] == 'R')['category'], equals('Gamma'));
      expect(cycleSafe.containsKey('categoryRenames'), isFalse);
      expect(SyncMerge.deepEquals(SyncMerge.normalizeCategories(cycleSafe), cycleSafe), isTrue);

      // General idempotence for chain & delete fixtures
      expect(SyncMerge.deepEquals(SyncMerge.normalizeCategories(normalized), normalized), isTrue);
      final deleteFixture = _makeSnapshot(
        categories: ['Entertainment', 'Other'],
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Movie', 'plannedPrice': 20.0, 'category': 'Entertainment'},
        ],
        extra: {
          'categoryRenames': {'Entertainment': 'Other'},
          'removedDefaultCategories': ['Entertainment'],
        },
      );
      final delOnce = SyncMerge.normalizeCategories(deleteFixture);
      expect(SyncMerge.deepEquals(SyncMerge.normalizeCategories(delOnce), delOnce), isTrue);
    });

    test('SM-15: rename-only change does not count as item edit in either merge direction while preserving real conflicts', () {
      final base = _makeSnapshot(
        groups: [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false},
        ],
        categories: ['Camping', 'Other'],
        items: [
          {'id': 'X', 'groupId': 'g1', 'name': 'Tent', 'plannedPrice': 100.0, 'category': 'Camping'},
        ],
      );

      final deviceA = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        categories: ['Hiking', 'Other'],
        items: [
          {'id': 'X', 'groupId': 'g1', 'name': 'Tent', 'plannedPrice': 100.0, 'category': 'Hiking'},
        ],
        extra: {
          'categoryRenames': {'Camping': 'Hiking'},
          'removedDefaultCategories': ['Camping'],
        },
      );

      final deviceB = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        categories: ['Camping', 'Other'],
        items: [
          {'id': 'X', 'groupId': 'g1', 'name': 'Tent', 'plannedPrice': 250.0, 'category': 'Camping'},
        ],
      );

      final mergeAB = SyncMerge.threeWayMerge(base: base, local: deviceA, remote: deviceB);
      final itemAB = (mergeAB['items'] as List).firstWhere((i) => i['id'] == 'X') as Map<String, dynamic>;
      expect(itemAB['category'], equals('Hiking'));
      expect(itemAB['plannedPrice'], equals(250.0));
      expect(mergeAB['categories'], isNot(contains('Camping')));
      expect(mergeAB['categories'], contains('Hiking'));

      final mergeBA = SyncMerge.threeWayMerge(base: base, local: deviceB, remote: deviceA);
      final itemBA = (mergeBA['items'] as List).firstWhere((i) => i['id'] == 'X') as Map<String, dynamic>;
      expect(itemBA['category'], equals('Hiking'));
      expect(itemBA['plannedPrice'], equals(250.0));
      expect(mergeBA['categories'], isNot(contains('Camping')));
      expect(mergeBA['categories'], contains('Hiking'));

      // Real conflicting edit (both sides change price) still prefers local
      final deviceAConflict = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        categories: ['Hiking', 'Other'],
        items: [
          {'id': 'X', 'groupId': 'g1', 'name': 'Tent', 'plannedPrice': 180.0, 'category': 'Hiking'},
        ],
        extra: {
          'categoryRenames': {'Camping': 'Hiking'},
          'removedDefaultCategories': ['Camping'],
        },
      );
      final mergeConflict = SyncMerge.threeWayMerge(base: base, local: deviceAConflict, remote: deviceB);
      final itemConflict = (mergeConflict['items'] as List).firstWhere((i) => i['id'] == 'X') as Map<String, dynamic>;
      expect(itemConflict['category'], equals('Hiking'));
      expect(itemConflict['plannedPrice'], equals(180.0));
    });

    test('SM-16: converges conflicting same-key category renames cleanly to local winner without leaving remote duplicate or reverting items', () {
      final base = _makeSnapshot(
        groups: [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false},
        ],
        categories: ['Camera / Electronics', 'Other'],
        items: [
          {'id': 'X', 'groupId': 'g1', 'name': 'GoPro', 'plannedPrice': 500.0, 'category': 'Camera / Electronics'},
        ],
      );

      final localMobile = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        categories: ['Camera', 'Other'],
        items: [
          {'id': 'X', 'groupId': 'g1', 'name': 'GoPro', 'plannedPrice': 500.0, 'category': 'Camera'},
        ],
        extra: {
          'categoryRenames': {'Camera / Electronics': 'Camera'},
          'removedDefaultCategories': ['Camera / Electronics'],
        },
      );

      final remoteWeb = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        categories: ['Electronics', 'Other'],
        items: [
          {'id': 'X', 'groupId': 'g1', 'name': 'GoPro', 'plannedPrice': 650.0, 'category': 'Electronics'},
        ],
        extra: {
          'categoryRenames': {'Camera / Electronics': 'Electronics'},
          'removedDefaultCategories': ['Camera / Electronics'],
        },
      );

      final merged = SyncMerge.threeWayMerge(base: base, local: localMobile, remote: remoteWeb);
      final itemX = (merged['items'] as List).firstWhere((i) => i['id'] == 'X') as Map<String, dynamic>;
      expect(itemX['category'], equals('Camera'));
      expect(itemX['plannedPrice'], equals(650.0));
      expect(merged['categories'], contains('Camera'));
      expect(merged['categories'], isNot(contains('Electronics')));
      expect(merged['categories'], isNot(contains('Camera / Electronics')));
      expect(merged['categoryRenames'], equals({
        'Camera / Electronics': 'Camera',
        'Electronics': 'Camera',
      }));

      // Pre-existing category in base is preserved
      final baseWithElectronics = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        categories: ['Camera / Electronics', 'Electronics', 'Other'],
        items: [
          {'id': 'X', 'groupId': 'g1', 'name': 'GoPro', 'plannedPrice': 500.0, 'category': 'Camera / Electronics'},
          {'id': 'Y', 'groupId': 'g1', 'name': 'Charger', 'plannedPrice': 50.0, 'category': 'Electronics'},
        ],
      );
      final localWithElectronics = <String, dynamic>{
        ...localMobile,
        'categories': ['Camera', 'Electronics', 'Other'],
        'items': [
          ...(localMobile['items'] as List),
          {'id': 'Y', 'groupId': 'g1', 'name': 'Charger', 'plannedPrice': 50.0, 'category': 'Electronics'},
        ],
      };
      final mergedExisting = SyncMerge.threeWayMerge(
        base: baseWithElectronics,
        local: localWithElectronics,
        remote: {
          ...remoteWeb,
          'items': [
            ...(remoteWeb['items'] as List),
            {'id': 'Y', 'groupId': 'g1', 'name': 'Charger', 'plannedPrice': 50.0, 'category': 'Electronics'},
          ],
        },
      );
      expect(mergedExisting['categories'], contains('Electronics'));
      final itemY = (mergedExisting['items'] as List).firstWhere((i) => i['id'] == 'Y') as Map<String, dynamic>;
      expect(itemY['category'], equals('Electronics'));
    });

    test('SM-13: moves late-arriving items from deleted category to fallback during three-way merge', () {
      final base = _makeSnapshot(
        groups: [
          {'id': 'g1', 'name': 'Trip', 'isTemplate': false, 'isPinned': false},
        ],
        categories: ['Entertainment', 'Other'],
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Movie', 'plannedPrice': 20.0, 'category': 'Entertainment'},
        ],
      );

      final localDeleted = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        categories: ['Other'],
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Movie', 'plannedPrice': 20.0, 'category': 'Other'},
        ],
        extra: {
          'categoryRenames': {'Entertainment': 'Other'},
          'removedDefaultCategories': ['Entertainment'],
        },
      );

      final remoteLate = _makeSnapshot(
        groups: List<Map<String, dynamic>>.from(base['groups'] as List),
        categories: ['Entertainment', 'Other'],
        items: [
          ...(base['items'] as List).cast<Map<String, dynamic>>(),
          {'id': 'i_late', 'groupId': 'g1', 'name': 'Concert', 'plannedPrice': 50.0, 'category': 'Entertainment'},
        ],
      );

      final merged = SyncMerge.threeWayMerge(base: base, local: localDeleted, remote: remoteLate);
      final items = merged['items'] as List;
      expect(items.firstWhere((i) => i['id'] == 'i_late')['category'], equals('Other'));
      expect(merged['categories'], isNot(contains('Entertainment')));
    });

    test('SM-14: old snapshot without categoryRenames or removedDefaultCategories passes normalizeCategories unchanged', () {
      final legacy = _makeSnapshot(
        categories: ['Camping', 'Other'],
        items: [
          {'id': 'i1', 'groupId': 'g1', 'name': 'Tent', 'plannedPrice': 100.0, 'category': 'Camping'},
        ],
      );

      final normalized = SyncMerge.normalizeCategories(legacy);
      expect(normalized.containsKey('categoryRenames'), isFalse);
      expect(normalized.containsKey('removedDefaultCategories'), isFalse);
      expect((normalized['items'] as List).single['category'], equals('Camping'));
      expect(normalized['categories'], equals(['Camping', 'Other']));
    });
  });
}
