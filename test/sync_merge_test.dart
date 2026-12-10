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
  });
}
