import 'dart:convert';
import '../constants/app_constants.dart';

class SyncMerge {
  static const Set<String> knownRootKeys = {
    'app',
    'version',
    'exportedAt',
    'groups',
    'subGroups',
    'categories',
    'customCategoryIcons',
    'categoryRenames',
    'removedDefaultCategories',
    'currencySymbol',
    'items',
  };

  static const Set<String> _knownGroupKeys = {
    'id',
    'name',
    'description',
    'iconName',
    'targetBudget',
    'isTemplate',
    'isPinned',
    'createdAt',
  };

  static const Set<String> _knownSubGroupKeys = {
    'id',
    'groupId',
    'name',
    'targetBudget',
    'isPinned',
    'createdAt',
  };

  static const Set<String> _knownItemKeys = {
    'id',
    'groupId',
    'subGroupId',
    'name',
    'quantity',
    'plannedPrice',
    'actualPrice',
    'unitActualPrices',
    'category',
    'purchaseDates',
    'isPurchased',
    'isCompleted',
    'notes',
    'datePurchased',
  };

  static dynamic _cloneJson(dynamic val) {
    if (val == null) return null;
    return jsonDecode(jsonEncode(val));
  }

  static bool deepEquals(dynamic a, dynamic b) {
    if (identical(a, b)) return true;
    if (a is num && b is num) return a == b;
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (int i = 0; i < a.length; i++) {
        if (!deepEquals(a[i], b[i])) return false;
      }
      return true;
    }
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final key in a.keys) {
        if (!b.containsKey(key)) return false;
        if (!deepEquals(a[key], b[key])) return false;
      }
      return true;
    }
    return a == b;
  }

  static bool areSnapshotsEqualIgnoringExportedAt(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    final copyA = Map<String, dynamic>.from(a)..remove('exportedAt');
    final copyB = Map<String, dynamic>.from(b)..remove('exportedAt');
    return deepEquals(copyA, copyB);
  }

  static Map<String, dynamic> _canonicalizeGroup(
    Map<String, dynamic> g, [
    String _ = 'local',
  ]) {
    final out = <String, dynamic>{
      'id': (g['id'] ?? '').toString(),
      'name': (g['name'] ?? '').toString(),
      'description': g['description'],
      'iconName': (g['iconName'] ?? 'two_wheeler').toString(),
      'targetBudget': g['targetBudget'] is num ? (g['targetBudget'] as num).toDouble() : null,
      'isTemplate': g['isTemplate'] == true,
      'isPinned': g['isPinned'] == true,
      'createdAt': g['createdAt'],
    };
    for (final entry in g.entries) {
      if (!_knownGroupKeys.contains(entry.key)) {
        out[entry.key] = entry.value;
      }
    }
    return out;
  }

  static Map<String, dynamic> _canonicalizeSubGroup(
    Map<String, dynamic> sg, [
    String _ = 'local',
  ]) {
    final out = <String, dynamic>{
      'id': (sg['id'] ?? '').toString(),
      'groupId': (sg['groupId'] ?? '').toString(),
      'name': (sg['name'] ?? '').toString(),
      'targetBudget': sg['targetBudget'] is num ? (sg['targetBudget'] as num).toDouble() : null,
      'isPinned': sg['isPinned'] == true,
      'createdAt': sg['createdAt'],
    };
    for (final entry in sg.entries) {
      if (!_knownSubGroupKeys.contains(entry.key)) {
        out[entry.key] = entry.value;
      }
    }
    return out;
  }

  static Map<String, dynamic> _canonicalizeItem(
    Map<String, dynamic> item, {
    String Function(String)? categoryMapper,
  }) {
    final dates = item['purchaseDates'] is List
        ? List<dynamic>.from(item['purchaseDates'] as List)
        : <dynamic>[];
    final unitPrices = item['unitActualPrices'] is List
        ? (item['unitActualPrices'] as List)
            .map((p) => p is num ? p.toDouble() : null)
            .toList()
        : <double?>[];
    final bool isCompleted = item['isCompleted'] != null
        ? item['isCompleted'] == true
        : item['isPurchased'] == true;
    final int qty = item['quantity'] is num ? (item['quantity'] as num).toInt() : 1;
    final double plannedPrice =
        item['plannedPrice'] is num ? (item['plannedPrice'] as num).toDouble() : 0.0;
    final double? actualPrice =
        item['actualPrice'] is num ? (item['actualPrice'] as num).toDouble() : null;
    final rawCat = (item['category'] ?? 'Other').toString();
    final mappedCat = categoryMapper != null ? categoryMapper(rawCat) : rawCat;

    final out = <String, dynamic>{
      'id': (item['id'] ?? '').toString(),
      'groupId': (item['groupId'] ?? 'bike_touring').toString(),
      'subGroupId': item['subGroupId'],
      'name': (item['name'] ?? '').toString(),
      'quantity': qty < 1 ? 1 : qty,
      'plannedPrice': plannedPrice,
      'actualPrice': actualPrice,
      'unitActualPrices': unitPrices,
      'category': mappedCat,
      'purchaseDates': dates,
      'isCompleted': isCompleted,
      'notes': item['notes'],
      'datePurchased': item['datePurchased'] ?? (dates.isNotEmpty ? dates.last : null),
    };
    for (final entry in item.entries) {
      if (!_knownItemKeys.contains(entry.key)) {
        out[entry.key] = entry.value;
      }
    }
    return out;
  }

  static Map<String, Map<String, dynamic>> _toIdMap(dynamic list) {
    final map = <String, Map<String, dynamic>>{};
    if (list is! List) return map;
    for (final entry in list) {
      if (entry is! Map) continue;
      final typed = Map<String, dynamic>.from(entry);
      final id = (typed['id'] ?? '').toString();
      if (id.isEmpty) continue;
      map[id] = typed;
    }
    return map;
  }

  static ({
    List<Map<String, dynamic>> merged,
    List<({Map<String, dynamic> entity, String source})> sources,
  }) _mergeEntityList(
    dynamic baseList,
    dynamic localList,
    dynamic remoteList,
    Map<String, dynamic> Function(Map<String, dynamic>, String) canonicalize,
  ) {
    final baseById = _toIdMap(baseList);
    final localById = _toIdMap(localList);
    final remoteById = _toIdMap(remoteList);

    ({Map<String, dynamic> entity, String source})? resolve(String id) {
      final b = baseById[id];
      final l = localById[id];
      final r = remoteById[id];

      if (b != null) {
        final bCanon = canonicalize(b, 'base');
        if (l != null && r != null) {
          final localChanged = !deepEquals(bCanon, canonicalize(l, 'local'));
          final remoteChanged = !deepEquals(bCanon, canonicalize(r, 'remote'));
          if (!localChanged && remoteChanged) {
            return (
              entity: Map<String, dynamic>.from(_cloneJson(r) as Map),
              source: 'remote',
            );
          }
          return (
            entity: Map<String, dynamic>.from(_cloneJson(l) as Map),
            source: localChanged ? 'local' : 'unchanged',
          );
        }
        if (l != null && r == null) {
          final localChanged = !deepEquals(bCanon, canonicalize(l, 'local'));
          return localChanged
              ? (
                  entity: Map<String, dynamic>.from(_cloneJson(l) as Map),
                  source: 'local',
                )
              : null;
        }
        if (l == null && r != null) {
          final remoteChanged = !deepEquals(bCanon, canonicalize(r, 'remote'));
          return remoteChanged
              ? (
                  entity: Map<String, dynamic>.from(_cloneJson(r) as Map),
                  source: 'remote',
                )
              : null;
        }
        return null;
      }

      if (l != null) {
        return (
          entity: Map<String, dynamic>.from(_cloneJson(l) as Map),
          source: 'local',
        );
      }
      if (r != null) {
        return (
          entity: Map<String, dynamic>.from(_cloneJson(r) as Map),
          source: 'remote',
        );
      }
      return null;
    }

    final merged = <Map<String, dynamic>>[];
    final sources = <({Map<String, dynamic> entity, String source})>[];
    final seen = <String>{};

    for (final list in [
      if (localList is List) localList else const <dynamic>[],
      if (remoteList is List) remoteList else const <dynamic>[],
    ]) {
      for (final entry in list) {
        if (entry is! Map) continue;
        final id = (entry['id'] ?? '').toString();
        if (id.isEmpty || seen.contains(id)) continue;
        seen.add(id);
        final resolved = resolve(id);
        if (resolved != null) {
          merged.add(resolved.entity);
          sources.add(resolved);
        }
      }
    }

    return (merged: merged, sources: sources);
  }

  static List<String> _toCatList(Map<String, dynamic>? obj) {
    final raw = obj?['categories'];
    if (raw is! List) return <String>[];
    return raw.map((c) => c.toString()).where((c) => c.isNotEmpty).toList();
  }

  static List<String> _sortCategories(List<String> list) {
    final copy = List<String>.from(list);
    copy.sort((a, b) {
      if (a.toLowerCase() == 'other') return 1;
      if (b.toLowerCase() == 'other') return -1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
    return copy;
  }

  static List<String> _mergeCategories(
    Map<String, dynamic>? base,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
    List<({Map<String, dynamic> entity, String source})> itemSources,
  ) {
    final baseCats = base != null ? _toCatList(base) : <String>[];
    final localCats = _toCatList(local);
    final remoteCats = _toCatList(remote);

    final localSet = localCats.toSet();
    final remoteSet = remoteCats.toSet();

    final deletedByLocal = baseCats.where((c) => !localSet.contains(c)).toSet();
    final deletedByRemote = baseCats.where((c) => !remoteSet.contains(c)).toSet();

    final localUsedCats = <String>{};
    final remoteUsedCats = <String>{};
    for (final entry in itemSources) {
      final cat = entry.entity['category']?.toString();
      if (cat == null || cat.isEmpty) continue;
      if (entry.source == 'local') localUsedCats.add(cat);
      if (entry.source == 'remote') remoteUsedCats.add(cat);
    }

    final combined = <String>[];
    final seenLower = <String>{};
    void addCat(String c) {
      final lower = c.toLowerCase();
      if (seenLower.add(lower)) {
        combined.add(c);
      }
    }

    for (final c in localCats) {
      if (deletedByRemote.contains(c) && !localUsedCats.contains(c)) continue;
      addCat(c);
    }

    for (final c in remoteCats) {
      if (deletedByLocal.contains(c) && !remoteUsedCats.contains(c)) continue;
      addCat(c);
    }

    for (final entry in itemSources) {
      final cat = entry.entity['category']?.toString();
      if (cat != null &&
          cat.isNotEmpty &&
          (localSet.contains(cat) || remoteSet.contains(cat))) {
        addCat(cat);
      }
    }

    return _sortCategories(combined);
  }

  static String _normalizeCurrency(Map<String, dynamic>? obj) {
    final val = obj?['currencySymbol'];
    if (val is String && val.trim().isNotEmpty) {
      return val.trim();
    }
    return '₹';
  }

  static Map<String, dynamic> _normalizeCustomIcons(Map<String, dynamic>? obj) {
    final val = obj?['customCategoryIcons'];
    if (val is Map) {
      return Map<String, dynamic>.from(val);
    }
    return <String, dynamic>{};
  }

  static String _mergeCurrency(
    Map<String, dynamic>? base,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    if (base == null) {
      final localRaw = local['currencySymbol'];
      final remoteRaw = remote['currencySymbol'];
      final localHas = localRaw is String && localRaw.trim().isNotEmpty;
      final remoteHas = remoteRaw is String && remoteRaw.trim().isNotEmpty;
      if (localHas) return localRaw.trim();
      if (remoteHas) return remoteRaw.trim();
      return '₹';
    }
    final baseCur = _normalizeCurrency(base);
    final localCur = _normalizeCurrency(local);
    final remoteCur = _normalizeCurrency(remote);
    if (localCur != baseCur) return localCur;
    if (remoteCur != baseCur) return remoteCur;
    return localCur;
  }

  static Map<String, dynamic> _mergeCustomCategoryIcons(
    Map<String, dynamic>? base,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final localIcons = _normalizeCustomIcons(local);
    final remoteIcons = _normalizeCustomIcons(remote);
    if (base == null) {
      if (localIcons.isNotEmpty) {
        return Map<String, dynamic>.from(_cloneJson(localIcons) as Map);
      }
      return Map<String, dynamic>.from(_cloneJson(remoteIcons) as Map);
    }
    final baseIcons = _normalizeCustomIcons(base);
    final localChanged = !deepEquals(baseIcons, localIcons);
    final remoteChanged = !deepEquals(baseIcons, remoteIcons);
    if (localChanged) {
      return Map<String, dynamic>.from(_cloneJson(localIcons) as Map);
    }
    if (remoteChanged) {
      return Map<String, dynamic>.from(_cloneJson(remoteIcons) as Map);
    }
    return Map<String, dynamic>.from(_cloneJson(localIcons) as Map);
  }

  static Map<String, String> _normalizeCategoryRenamesMap(Map<String, dynamic>? obj) {
    final val = obj?['categoryRenames'];
    if (val is! Map) return <String, String>{};
    final out = <String, String>{};
    val.forEach((k, v) {
      final key = (k ?? '').toString().trim();
      final target = v is String ? v.trim() : '';
      if (key.isNotEmpty && target.isNotEmpty && key != target) {
        out[key] = target;
      }
    });
    return out;
  }

  static List<String> _normalizeRemovedDefaultsList(Map<String, dynamic>? obj) {
    final raw = obj?['removedDefaultCategories'];
    if (raw is! List) return <String>[];
    final seen = <String>{};
    final out = <String>[];
    for (final entry in raw) {
      final str = (entry ?? '').toString().trim();
      if (str.isNotEmpty && seen.add(str)) {
        out.add(str);
      }
    }
    out.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return out;
  }

  static Map<String, String> _mergeCategoryRenames(
    Map<String, dynamic>? base,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final localRenames = _normalizeCategoryRenamesMap(local);
    final remoteRenames = _normalizeCategoryRenamesMap(remote);

    if (base == null) {
      return <String, String>{...remoteRenames, ...localRenames};
    }

    final baseRenames = _normalizeCategoryRenamesMap(base);
    final allKeys = <String>{
      ...baseRenames.keys,
      ...localRenames.keys,
      ...remoteRenames.keys,
    };

    final result = <String, String>{};
    for (final k in allKeys) {
      final hasBase = baseRenames.containsKey(k);
      final hasLocal = localRenames.containsKey(k);
      final hasRemote = remoteRenames.containsKey(k);

      final bVal = baseRenames[k];
      final lVal = localRenames[k];
      final rVal = remoteRenames[k];

      final localChanged = hasBase != hasLocal || (hasBase && lVal != bVal);
      final remoteChanged = hasBase != hasRemote || (hasBase && rVal != bVal);

      if (localChanged) {
        if (hasLocal && lVal != null) result[k] = lVal;
      } else if (remoteChanged) {
        if (hasRemote && rVal != null) result[k] = rVal;
      } else if (hasLocal && lVal != null) {
        result[k] = lVal;
      }
    }

    return result;
  }

  static List<String> _mergeRemovedDefaultCategories(
    Map<String, dynamic>? base,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final localRemoved = _normalizeRemovedDefaultsList(local);
    final remoteRemoved = _normalizeRemovedDefaultsList(remote);

    if (base == null) {
      final union = <String>{...localRemoved, ...remoteRemoved}.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return union;
    }

    final baseSet = _normalizeRemovedDefaultsList(base).toSet();
    final localSet = localRemoved.toSet();
    final remoteSet = remoteRemoved.toSet();

    final deletedByLocal = baseSet.where((c) => !localSet.contains(c)).toSet();
    final deletedByRemote = baseSet.where((c) => !remoteSet.contains(c)).toSet();

    final union = <String>{};
    for (final c in localRemoved) {
      if (!deletedByRemote.contains(c)) union.add(c);
    }
    for (final c in remoteRemoved) {
      if (!deletedByLocal.contains(c)) union.add(c);
    }
    final list = union.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return list;
  }

  static Map<String, String> _resolveCategoryRenames(Map<String, String> cleanedRaw) {
    final resolved = <String, String>{};
    for (final startKey in cleanedRaw.keys) {
      String cur = startKey;
      final visited = <String>{cur};
      bool hitCycle = false;
      while (cleanedRaw.containsKey(cur)) {
        final next = cleanedRaw[cur]!;
        if (next.isEmpty || next == cur || visited.contains(next)) {
          hitCycle = true;
          break;
        }
        visited.add(next);
        cur = next;
      }
      if (!hitCycle && cur != startKey) {
        resolved[startKey] = cur;
      }
    }
    return resolved;
  }

  /// Pure normalization function resolving `categoryRenames` chains (with cycle guard)
  /// and rewriting items, categories, and customCategoryIcons consistently.
  static Map<String, dynamic> normalizeCategories(Map<String, dynamic> data) {
    final hasRenamesProp = data.containsKey('categoryRenames');
    final hasRemovedProp = data.containsKey('removedDefaultCategories');
    if (!hasRenamesProp && !hasRemovedProp) {
      return data;
    }

    final cleanedRaw = _normalizeCategoryRenamesMap(data);
    final resolvedRenames = _resolveCategoryRenames(cleanedRaw);
    final removedDefaults = _normalizeRemovedDefaultsList(data);

    final out = Map<String, dynamic>.from(data);

    if (resolvedRenames.isNotEmpty && data['items'] is List) {
      final rawItems = data['items'] as List;
      out['items'] = rawItems.map((entry) {
        if (entry is! Map) return entry;
        final item = Map<String, dynamic>.from(entry);
        final cat = (item['category'] ?? 'Other').toString();
        final mapped = resolvedRenames[cat] ?? cat;
        if (mapped != cat) {
          return <String, dynamic>{...item, 'category': mapped};
        }
        return item;
      }).toList();
    }

    if (resolvedRenames.isNotEmpty && data['categories'] is List) {
      final rawCats = data['categories'] as List;
      final nextCats = <String>[];
      final seenLower = <String>{};
      void addCat(String c) {
        final str = c.trim();
        if (str.isEmpty) return;
        if (seenLower.add(str.toLowerCase())) {
          nextCats.add(str);
        }
      }

      for (final c in rawCats) {
        final raw = c.toString().trim();
        if (raw.isEmpty) continue;
        final mapped = resolvedRenames[raw] ?? raw;
        addCat(mapped);
      }

      if (out['items'] is List && resolvedRenames.isNotEmpty) {
        for (final entry in (out['items'] as List)) {
          if (entry is Map && entry['category'] != null) {
            addCat(entry['category'].toString());
          }
        }
      }
      out['categories'] = _sortCategories(nextCats);
    }

    if (data['customCategoryIcons'] is Map && resolvedRenames.isNotEmpty) {
      final nextIcons = Map<String, dynamic>.from(data['customCategoryIcons'] as Map);
      for (final entry in resolvedRenames.entries) {
        final oldName = entry.key;
        final target = entry.value;
        if (nextIcons.containsKey(oldName)) {
          if (!nextIcons.containsKey(target) && target != 'Other') {
            nextIcons[target] = nextIcons[oldName];
          }
          nextIcons.remove(oldName);
        }
      }
      if (nextIcons.isNotEmpty) {
        out['customCategoryIcons'] = nextIcons;
      } else {
        out.remove('customCategoryIcons');
      }
    }

    if (resolvedRenames.isNotEmpty) {
      out['categoryRenames'] = resolvedRenames;
    } else {
      out.remove('categoryRenames');
    }

    if (removedDefaults.isNotEmpty) {
      out['removedDefaultCategories'] = removedDefaults;
    } else {
      out.remove('removedDefaultCategories');
    }

    return out;
  }

  static Map<String, dynamic> _mergeUnknownRootFields(
    Map<String, dynamic>? base,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final result = <String, dynamic>{};
    final keys = <String>{};
    for (final obj in [base, local, remote]) {
      if (obj == null) continue;
      for (final k in obj.keys) {
        if (!knownRootKeys.contains(k)) {
          keys.add(k);
        }
      }
    }

    for (final k in keys) {
      final inLocal = local.containsKey(k);
      final inRemote = remote.containsKey(k);

      if (base == null) {
        if (inLocal) {
          result[k] = _cloneJson(local[k]);
        } else if (inRemote) {
          result[k] = _cloneJson(remote[k]);
        }
        continue;
      }

      final inBase = base.containsKey(k);
      final localChanged = inBase != inLocal || (inBase && !deepEquals(base[k], local[k]));
      final remoteChanged = inBase != inRemote || (inBase && !deepEquals(base[k], remote[k]));

      if (localChanged) {
        if (inLocal) result[k] = _cloneJson(local[k]);
      } else if (remoteChanged) {
        if (inRemote) result[k] = _cloneJson(remote[k]);
      } else if (inLocal) {
        result[k] = _cloneJson(local[k]);
      }
    }

    return result;
  }

  static Set<String> _collectTemplateGroupIds(
    Map<String, dynamic>? base,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
  ) {
    final ids = <String>{};
    for (final snapshot in [base, local, remote]) {
      final rawGroups = snapshot?['groups'];
      if (rawGroups is List) {
        for (final g in rawGroups) {
          if (g is Map && g['id'] != null && g['isTemplate'] == true) {
            final id = g['id'].toString();
            if (id.isNotEmpty) ids.add(id);
          }
        }
      }
    }
    return ids;
  }

  static ({
    List<Map<String, dynamic>> groups,
    List<Map<String, dynamic>> subGroups,
    List<Map<String, dynamic>> items,
  }) _enforceReferentialIntegrity(
    List<Map<String, dynamic>> groups,
    List<Map<String, dynamic>> subGroups,
    List<Map<String, dynamic>> items,
    String fallbackCreatedAt, {
    Set<String> templateGroupIds = const <String>{},
  }) {
    const defaultGroupId = 'bike_touring';
    final validGroupIds = groups
        .map((g) => (g['id'] ?? '').toString())
        .where((id) => id.isNotEmpty)
        .toSet();

    final cleanedSubGroups = subGroups
        .where((sg) => validGroupIds.contains((sg['groupId'] ?? '').toString()))
        .toList();
    final validSubGroupsById = <String, Map<String, dynamic>>{
      for (final sg in cleanedSubGroups) (sg['id'] ?? '').toString(): sg,
    };

    final cleanedItems = <Map<String, dynamic>>[];
    for (final item in items) {
      final gId = (item['groupId'] ?? '').toString();
      if (!validGroupIds.contains(gId)) {
        if (templateGroupIds.contains(gId)) {
          continue;
        }
        if (!validGroupIds.contains(defaultGroupId)) {
          groups.add({
            'id': defaultGroupId,
            'name': 'Main Purchase Group',
            'description': 'Default purchase group',
            'iconName': 'folder_outlined',
            'targetBudget': null,
            'isTemplate': false,
            'isPinned': false,
            'createdAt': fallbackCreatedAt,
          });
          validGroupIds.add(defaultGroupId);
        }
        cleanedItems.add(<String, dynamic>{
          ...item,
          'groupId': defaultGroupId,
          'subGroupId': null,
        });
        continue;
      }

      if (item['subGroupId'] != null) {
        final sg = validSubGroupsById[item['subGroupId'].toString()];
        if (sg == null || (sg['groupId'] ?? '').toString() != gId) {
          cleanedItems.add(<String, dynamic>{
            ...item,
            'subGroupId': null,
          });
          continue;
        }
      }

      cleanedItems.add(item);
    }

    return (
      groups: groups,
      subGroups: cleanedSubGroups,
      items: cleanedItems,
    );
  }

  static Map<String, String> _collectSupersededRemoteTargets(
    Map<String, dynamic>? base,
    Map<String, dynamic> local,
    Map<String, dynamic> remote,
    Map<String, String> mergedRenames,
    Map<String, String> resolvedMerged,
  ) {
    final localRenames = _normalizeCategoryRenamesMap(local);
    final remoteRenames = _normalizeCategoryRenamesMap(remote);
    final resolvedLocal = _resolveCategoryRenames(localRenames);
    final resolvedRemote = _resolveCategoryRenames(remoteRenames);

    final baseCatsLower = _toCatList(base).map((c) => c.trim().toLowerCase()).toSet();
    final localCatsLower = _toCatList(local).map((c) => c.trim().toLowerCase()).toSet();

    final aliases = <String, String>{};
    resolvedLocal.forEach((k, lVal) {
      final rVal = resolvedRemote[k] ?? remoteRenames[k];
      final winTarget = resolvedMerged[k] ?? mergedRenames[k];
      if (winTarget == null || rVal == null || rVal == winTarget) return;
      if (lVal == winTarget &&
          !baseCatsLower.contains(rVal.toLowerCase()) &&
          !localCatsLower.contains(rVal.toLowerCase()) &&
          !mergedRenames.containsKey(rVal) &&
          !resolvedMerged.containsKey(rVal)) {
        aliases[rVal] = winTarget;
      }
    });
    return aliases;
  }

  /// Pure three-way merge for Purchase Tracker JSON snapshots.
  static Map<String, dynamic> threeWayMerge({
    Map<String, dynamic>? base,
    required Map<String, dynamic> local,
    required Map<String, dynamic> remote,
  }) {
    final baseCategoryRenames = _mergeCategoryRenames(base, local, remote);
    final resolvedBaseRenames = _resolveCategoryRenames(baseCategoryRenames);
    final supersededAliases = _collectSupersededRemoteTargets(
      base,
      local,
      remote,
      baseCategoryRenames,
      resolvedBaseRenames,
    );
    final categoryRenames = <String, String>{...baseCategoryRenames, ...supersededAliases};
    final resolvedRemoteRenames = _resolveCategoryRenames(categoryRenames);

    String mapLocalOrBaseCategory(String cat) => resolvedBaseRenames[cat] ?? cat;
    String mapRemoteCategory(String cat) => resolvedRemoteRenames[cat] ?? cat;
    Map<String, dynamic> canonicalizeMergedItem(Map<String, dynamic> item, String side) =>
        _canonicalizeItem(
          item,
          categoryMapper: side == 'remote' ? mapRemoteCategory : mapLocalOrBaseCategory,
        );

    final groupsRes = _mergeEntityList(
      base?['groups'],
      local['groups'],
      remote['groups'],
      _canonicalizeGroup,
    );
    final subGroupsRes = _mergeEntityList(
      base?['subGroups'],
      local['subGroups'],
      remote['subGroups'],
      _canonicalizeSubGroup,
    );
    final itemsRes = _mergeEntityList(
      base?['items'],
      local['items'],
      remote['items'],
      canonicalizeMergedItem,
    );

    final fallbackCreatedAt = (local['exportedAt'] ??
            remote['exportedAt'] ??
            DateTime.now().toIso8601String())
        .toString();
    final templateGroupIds = _collectTemplateGroupIds(base, local, remote);
    final cleaned = _enforceReferentialIntegrity(
      groupsRes.merged,
      subGroupsRes.merged,
      itemsRes.merged,
      fallbackCreatedAt,
      templateGroupIds: templateGroupIds,
    );

    final categories = _mergeCategories(base, local, remote, itemsRes.sources);
    final currencySymbol = _mergeCurrency(base, local, remote);
    final customCategoryIcons = _mergeCustomCategoryIcons(base, local, remote);
    final removedDefaultCategories = _mergeRemovedDefaultCategories(base, local, remote);
    final unknownFields = _mergeUnknownRootFields(base, local, remote);

    final out = <String, dynamic>{
      'app': local['app'] ?? remote['app'] ?? base?['app'] ?? AppConstants.appName,
      'version': local['version'] ?? remote['version'] ?? base?['version'] ?? AppConstants.appVersion,
      'exportedAt': local['exportedAt'] ?? remote['exportedAt'] ?? DateTime.now().toIso8601String(),
      'groups': cleaned.groups,
      'subGroups': cleaned.subGroups,
      'categories': categories,
      if (customCategoryIcons.isNotEmpty) 'customCategoryIcons': customCategoryIcons,
      if (categoryRenames.isNotEmpty) 'categoryRenames': categoryRenames,
      if (removedDefaultCategories.isNotEmpty) 'removedDefaultCategories': removedDefaultCategories,
      'currencySymbol': currencySymbol,
      'items': cleaned.items,
    };

    for (final entry in unknownFields.entries) {
      out[entry.key] = entry.value;
    }

    return normalizeCategories(out);
  }
}
