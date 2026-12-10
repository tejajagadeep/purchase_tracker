import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:purchase_tracker/constants/app_constants.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/categories.dart';
import '../models/purchase_group.dart';
import '../models/purchase_item.dart';
import '../models/sub_group.dart';
import '../repositories/purchase_repository.dart';
import '../utils/formatters.dart';

class BackupService {
  static const String _unknownRootFieldsKey = 'backup_unknown_root_fields_v1';
  static const Set<String> knownRootKeys = {
    'app',
    'version',
    'exportedAt',
    'groups',
    'subGroups',
    'categories',
    'customCategoryIcons',
    'currencySymbol',
    'items',
  };

  final IPurchaseRepository _repository = PurchaseRepository();

  Future<Map<String, dynamic>> loadUnknownRootFields() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_unknownRootFieldsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      }
    } catch (_) {}
    return {};
  }

  Future<void> saveUnknownRootFields(Map<String, dynamic> fields) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final sanitized = Map<String, dynamic>.from(fields)
        ..removeWhere((key, _) => knownRootKeys.contains(key));
      if (sanitized.isEmpty) {
        await prefs.remove(_unknownRootFieldsKey);
      } else {
        await prefs.setString(_unknownRootFieldsKey, jsonEncode(sanitized));
      }
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Android Native File Picker Channel
  // ---------------------------------------------------------------------------

  static const MethodChannel _fileChannel = MethodChannel(
    'com.pj.purchase_tracker/file_picker',
  );

  // ---------------------------------------------------------------------------
  // CREATE BACKUP JSON
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> createBackupData() async {
    await CurrencyManager.loadCurrencySymbol();
    final groups = await _repository.getGroups(includeTemplates: true);
    final subGroups = await _repository.getSubGroups();
    final items = await _repository.getItems();
    final categories = await CategoryManager.loadCategories();
    final customIcons = await CategoryManager.exportCustomIconsForJson();
    final unknownFields = await loadUnknownRootFields();

    final Map<String, dynamic> backupData = {
      'app': 'Purchase Tracker',
      'version': AppConstants.appVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'groups': groups.map((g) => g.toMap()).toList(),
      'subGroups': subGroups.map((sg) => sg.toMap()).toList(),
      'categories': categories,
      if (customIcons.isNotEmpty) 'customCategoryIcons': customIcons,
      'currencySymbol': CurrencyManager.currentSymbol,
      'items': items.map((i) => i.toMap()).toList(),
    };

    for (final entry in unknownFields.entries) {
      if (!knownRootKeys.contains(entry.key)) {
        backupData[entry.key] = entry.value;
      }
    }

    return backupData;
  }

  Future<String> createBackupJson() async {
    final backupData = await createBackupData();
    return const JsonEncoder.withIndent('  ').convert(backupData);
  }

  // ---------------------------------------------------------------------------
  // EXPORT / SHARE BACKUP
  // ---------------------------------------------------------------------------

  Future<bool> exportBackup() async {
    try {
      final jsonString = await createBackupJson();
      final bytes = Uint8List.fromList(utf8.encode(jsonString));
      final fileName =
          'Purchase_Tracker_Backup_${DateTime.now().millisecondsSinceEpoch}.json';

      final xFile = XFile.fromData(
        bytes,
        name: fileName,
        mimeType: 'application/json',
      );

      await SharePlus.instance.share(
        ShareParams(
          files: [xFile],
          text: 'Purchase Tracker Backup Data',
          subject: 'Purchase Tracker Backup',
        ),
      );

      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // SAVE BACKUP TO LOCAL FILE
  // ---------------------------------------------------------------------------

  Future<String?> saveBackupToLocalFile() async {
    try {
      final jsonString = await createBackupJson();
      final fileName =
          'Purchase_Tracker_Backup_${DateTime.now().millisecondsSinceEpoch}.json';

      if (Platform.isAndroid) {
        try {
          final result = await _fileChannel.invokeMethod<String>('saveFile', {
            'fileName': fileName,
            'content': jsonString,
            'mimeType': 'application/json',
          });

          if (result != null && result.isNotEmpty) {
            return result;
          }
        } catch (_) {}
      }

      if (Platform.isWindows) {
        final userProfile = Platform.environment['USERPROFILE'];
        if (userProfile != null) {
          final downloadsDir = Directory('$userProfile\\Downloads');
          if (await downloadsDir.exists()) {
            final file = File('${downloadsDir.path}\\$fileName');
            await file.writeAsString(jsonString);
            return file.path;
          }
        }
      }

      Directory? directory;
      try {
        directory = await getDownloadsDirectory();
      } catch (_) {
        directory = null;
      }

      directory ??= await getApplicationDocumentsDirectory();
      final file = File('${directory.path}/$fileName');
      await file.writeAsString(jsonString);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // RESTORE FROM RAW JSON
  // ---------------------------------------------------------------------------

  Future<bool> restoreFromRawJson(
    String jsonString, {
    bool merge = false,
  }) async {
    try {
      final decoded = jsonDecode(jsonString);

      List<PurchaseGroup> newGroups = [];
      List<SubGroup> newSubGroups = [];
      List<PurchaseItem> newItems = [];
      List<String> newCategories = [];
      String? newCurrencySymbol;
      Map<String, dynamic>? incomingCustomIcons;
      final Map<String, dynamic> incomingUnknownFields = {};
      bool hasSchemaMap = false;
      bool hasSubGroupsKey = false;
      bool hasItemsKey = false;

      if (decoded is Map<String, dynamic>) {
        hasSubGroupsKey = decoded['subGroups'] is List;
        hasItemsKey = decoded['items'] is List;
        hasSchemaMap = decoded['groups'] is List ||
            hasSubGroupsKey ||
            hasItemsKey ||
            decoded['categories'] is List;

        if (decoded['groups'] != null && decoded['groups'] is List) {
          for (final g in decoded['groups']) {
            if (g is Map) newGroups.add(PurchaseGroup.fromMap(Map<String, dynamic>.from(g)));
          }
        }

        if (hasSubGroupsKey) {
          for (final sg in decoded['subGroups']) {
            if (sg is Map) newSubGroups.add(SubGroup.fromMap(Map<String, dynamic>.from(sg)));
          }
        }

        if (hasItemsKey) {
          for (final i in decoded['items']) {
            if (i is Map) newItems.add(PurchaseItem.fromMap(Map<String, dynamic>.from(i)));
          }
        }

        if (decoded['categories'] != null && decoded['categories'] is List) {
          for (final c in decoded['categories']) {
            newCategories.add(c.toString());
          }
        }

        if (decoded['customCategoryIcons'] is Map) {
          incomingCustomIcons = Map<String, dynamic>.from(decoded['customCategoryIcons'] as Map);
        }

        if (decoded['currencySymbol'] is String &&
            (decoded['currencySymbol'] as String).trim().isNotEmpty) {
          newCurrencySymbol = (decoded['currencySymbol'] as String).trim();
        }

        for (final entry in decoded.entries) {
          if (!knownRootKeys.contains(entry.key)) {
            incomingUnknownFields[entry.key] = entry.value;
          }
        }
      } else if (decoded is List) {
        for (final i in decoded) {
          if (i is Map) newItems.add(PurchaseItem.fromMap(Map<String, dynamic>.from(i)));
        }
      }

      final bool allListsEmpty =
          newGroups.isEmpty && newSubGroups.isEmpty && newItems.isEmpty && newCategories.isEmpty;

      if (merge && allListsEmpty) {
        return false;
      }
      if (!merge && !hasSchemaMap && allListsEmpty) {
        return false;
      }

      if (merge) {
        final existingGroups = List<PurchaseGroup>.from(await _repository.getGroups(includeTemplates: true));
        final existingSubGroups = List<SubGroup>.from(await _repository.getSubGroups());
        final existingItems = List<PurchaseItem>.from(await _repository.getItems());
        final existingCategories = await CategoryManager.loadCategories();

        // 1. Merge Groups
        final Map<String, String> groupIdMap = {};
        for (final newG in newGroups) {
          final cleanName = newG.name.trim().toLowerCase();
          final match = existingGroups.where(
            (g) => g.isTemplate == newG.isTemplate && g.name.trim().toLowerCase() == cleanName,
          );
          if (match.isNotEmpty) {
            groupIdMap[newG.id] = match.first.id;
          } else {
            final freshGroup = newG.copyWith(
              id: 'group_${DateTime.now().microsecondsSinceEpoch}_${groupIdMap.length}',
            );
            existingGroups.add(freshGroup);
            groupIdMap[newG.id] = freshGroup.id;
          }
        }

        // 2. Merge Sub-Groups
        final Map<String, String> subGroupIdMap = {};
        for (final newSg in newSubGroups) {
          final cleanName = newSg.name.trim().toLowerCase();
          final targetGroupId = groupIdMap[newSg.groupId] ?? newSg.groupId;

          final match = existingSubGroups.where(
            (sg) => sg.groupId == targetGroupId && sg.name.trim().toLowerCase() == cleanName,
          );

          if (match.isNotEmpty) {
            subGroupIdMap[newSg.id] = match.first.id;
          } else {
            final freshSubGroup = newSg.copyWith(
              id: 'subgroup_${DateTime.now().microsecondsSinceEpoch}_${subGroupIdMap.length}',
              groupId: targetGroupId,
            );
            existingSubGroups.add(freshSubGroup);
            subGroupIdMap[newSg.id] = freshSubGroup.id;
          }
        }

        // 3. Merge Items
        final Set<String> existingItemKeys = existingItems.map((i) {
          return '${i.groupId}_${i.subGroupId}_${i.name.trim().toLowerCase()}';
        }).toSet();

        int freshItemCounter = 0;
        for (final newItem in newItems) {
          final targetGroupId = groupIdMap[newItem.groupId] ?? newItem.groupId;
          final targetSubGroupId = newItem.subGroupId != null
              ? (subGroupIdMap[newItem.subGroupId] ?? newItem.subGroupId)
              : null;
          final compositeKey = '${targetGroupId}_${targetSubGroupId}_${newItem.name.trim().toLowerCase()}';

          if (!existingItemKeys.contains(compositeKey)) {
            final freshItem = newItem.copyWith(
              id: 'item_${DateTime.now().microsecondsSinceEpoch}_${freshItemCounter++}',
              groupId: targetGroupId,
              subGroupId: targetSubGroupId,
            );
            existingItems.add(freshItem);
            existingItemKeys.add(compositeKey);
          }
        }

        // 4. Merge Categories
        final mergedCategories = {...existingCategories, ...newCategories}.toList();

        await _repository.saveGroups(existingGroups);
        await _repository.saveSubGroups(existingSubGroups);
        await _repository.saveItems(existingItems);
        await CategoryManager.saveCategories(mergedCategories);
        if (incomingCustomIcons != null) {
          await CategoryManager.importCustomIconsFromJson(incomingCustomIcons, replace: false);
        }
        if (incomingUnknownFields.isNotEmpty) {
          final existingUnknown = await loadUnknownRootFields();
          existingUnknown.addAll(incomingUnknownFields);
          await saveUnknownRootFields(existingUnknown);
        }
      } else {
        if (hasSchemaMap) {
          // Ensure at least one non-template group exists so HomeScreen always has an active group
          if (!newGroups.any((g) => !g.isTemplate)) {
            newGroups.insert(
              0,
              PurchaseGroup(
                id: 'bike_touring',
                name: 'Main Purchase Group',
                description: 'Default purchase group',
                iconName: 'folder_outlined',
              ),
            );
          }
          await _repository.saveGroups(newGroups);
          if (hasSubGroupsKey) {
            await _repository.saveSubGroups(newSubGroups);
          }
          if (hasItemsKey) {
            await _repository.saveItems(newItems);
          }
          if (newCategories.isNotEmpty) {
            await CategoryManager.saveCategories(newCategories);
          }
          await CategoryManager.importCustomIconsFromJson(
            incomingCustomIcons,
            replace: true,
          );
          await CurrencyManager.saveCurrencySymbol(newCurrencySymbol ?? '₹');
          await saveUnknownRootFields(incomingUnknownFields);
        } else if (newItems.isNotEmpty) {
          await _repository.saveItems(newItems);
        }
      }

      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // IMPORT JSON FILE
  // ---------------------------------------------------------------------------

  Future<bool> importFromFile({bool merge = false}) async {
    try {
      String? jsonString;

      if (Platform.isAndroid) {
        try {
          jsonString = await _fileChannel.invokeMethod<String>('pickJsonFile');
        } catch (_) {}
      } else if (Platform.isWindows) {
        final userProfile = Platform.environment['USERPROFILE'];
        if (userProfile != null) {
          final downloadsDir = Directory('$userProfile\\Downloads');
          if (await downloadsDir.exists()) {
            final jsonFiles = downloadsDir
                .listSync()
                .whereType<File>()
                .where((file) => file.path.toLowerCase().endsWith('.json'))
                .toList();

            if (jsonFiles.isNotEmpty) {
              jsonFiles.sort(
                (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
              );
              jsonString = await jsonFiles.first.readAsString();
            }
          }
        }
      }

      if (jsonString == null || jsonString.isEmpty) {
        return false;
      }

      return await restoreFromRawJson(jsonString, merge: merge);
    } catch (_) {
      return false;
    }
  }
}
