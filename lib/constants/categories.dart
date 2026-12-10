import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CategoryConstants {
  static const String all = 'All';

  static const List<String> defaultCategories = [
    'Bike Accessories',
    'Bike Tools & Parts',
    'Bills & Utilities',
    'Camera / Electronics',
    'Camping',
    'Clothing & Fashion',
    'Debt & Repayment',
    'Education & Books',
    'Entertainment',
    'Food & Dining',
    'Fuel & Petrol',
    'Gifts & Donations',
    'Groceries & Supplies',
    'Health & Medical',
    'Loan & EMI',
    'Luggage & Bags',
    'Rent & Housing',
    'Riding Gear',
    'Safety & Protection',
    'Services & Repair',
    'Sports & Fitness',
    'Travel & Hotels',
    'Other',
  ];

  static const Map<String, IconData> predefinedIcons = {
    'Bike Accessories': Icons.two_wheeler,
    'Bike Tools & Parts': Icons.build,
    'Bills & Utilities': Icons.receipt_long,
    'Camera / Electronics': Icons.photo_camera,
    'Camping': Icons.other_houses,
    'Clothing & Fashion': Icons.checkroom,
    'Debt & Repayment': Icons.request_quote,
    'Education & Books': Icons.school,
    'Entertainment': Icons.movie,
    'Food & Dining': Icons.restaurant,
    'Fuel & Petrol': Icons.local_gas_station,
    'Gifts & Donations': Icons.card_giftcard,
    'Groceries & Supplies': Icons.shopping_cart,
    'Health & Medical': Icons.medical_services,
    'Loan & EMI': Icons.account_balance,
    'Luggage & Bags': Icons.work,
    'Rent & Housing': Icons.home,
    'Riding Gear': Icons.sports_motorsports,
    'Safety & Protection': Icons.security,
    'Services & Repair': Icons.construction,
    'Sports & Fitness': Icons.fitness_center,
    'Travel & Hotels': Icons.hotel,
    'Other': Icons.category_outlined,
  };

  static const List<IconData> selectableIcons = [
    Icons.sports_motorsports,
    Icons.other_houses,
    Icons.photo_camera,
    Icons.work,
    Icons.build,
    Icons.two_wheeler,
    Icons.security,
    Icons.restaurant,
    Icons.shopping_cart,
    Icons.local_gas_station,
    Icons.hotel,
    Icons.checkroom,
    Icons.medical_services,
    Icons.receipt_long,
    Icons.home,
    Icons.account_balance,
    Icons.request_quote,
    Icons.credit_card,
    Icons.account_balance_wallet,
    Icons.movie,
    Icons.card_giftcard,
    Icons.fitness_center,
    Icons.school,
    Icons.construction,
    Icons.directions_car,
    Icons.flight,
    Icons.phone_iphone,
    Icons.laptop,
    Icons.pets,
    Icons.child_care,
    Icons.monetization_on,
    Icons.cleaning_services,
    Icons.local_mall,
    Icons.handshake,
    Icons.category_outlined,
  ];

  static const Map<String, IconData> selectableIconMap = {
    'sports_motorsports': Icons.sports_motorsports,
    'other_houses': Icons.other_houses,
    'photo_camera': Icons.photo_camera,
    'work': Icons.work,
    'build': Icons.build,
    'two_wheeler': Icons.two_wheeler,
    'security': Icons.security,
    'restaurant': Icons.restaurant,
    'shopping_cart': Icons.shopping_cart,
    'local_gas_station': Icons.local_gas_station,
    'hotel': Icons.hotel,
    'checkroom': Icons.checkroom,
    'medical_services': Icons.medical_services,
    'receipt_long': Icons.receipt_long,
    'home': Icons.home,
    'account_balance': Icons.account_balance,
    'request_quote': Icons.request_quote,
    'credit_card': Icons.credit_card,
    'account_balance_wallet': Icons.account_balance_wallet,
    'movie': Icons.movie,
    'card_giftcard': Icons.card_giftcard,
    'fitness_center': Icons.fitness_center,
    'school': Icons.school,
    'construction': Icons.construction,
    'directions_car': Icons.directions_car,
    'flight': Icons.flight,
    'phone_iphone': Icons.phone_iphone,
    'laptop': Icons.laptop,
    'pets': Icons.pets,
    'child_care': Icons.child_care,
    'monetization_on': Icons.monetization_on,
    'cleaning_services': Icons.cleaning_services,
    'local_mall': Icons.local_mall,
    'handshake': Icons.handshake,
    'category_outlined': Icons.category_outlined,
  };

  static String? iconKeyForCodePoint(int codePoint) {
    for (final entry in selectableIconMap.entries) {
      if (entry.value.codePoint == codePoint) {
        return entry.key;
      }
    }
    return null;
  }

  static IconData? iconForKey(String key) => selectableIconMap[key];

  static Map<String, int> _customIconsMap = {};

  static void setCustomIcons(Map<String, int> map) {
    _customIconsMap = map;
  }

  static IconData getIcon(String category) {
    if (_customIconsMap.containsKey(category)) {
      final code = _customIconsMap[category]!;
      for (final icon in selectableIcons) {
        if (icon.codePoint == code) return icon;
      }
    }
    if (predefinedIcons.containsKey(category)) {
      return predefinedIcons[category]!;
    }
    // Keyword match
    final lower = category.toLowerCase();
    if (lower.contains('loan') || lower.contains('emi') || lower.contains('bank') || lower.contains('mortgage')) {
      return Icons.account_balance;
    }
    if (lower.contains('debt') || lower.contains('repay') || lower.contains('credit') || lower.contains('borrow') || lower.contains('lend')) {
      return Icons.request_quote;
    }
    if (lower.contains('gear') || lower.contains('riding')) return Icons.sports_motorsports;
    if (lower.contains('camp')) return Icons.other_houses;
    if (lower.contains('camera') || lower.contains('phone') || lower.contains('electronic')) return Icons.photo_camera;
    if (lower.contains('luggage') || lower.contains('bag')) return Icons.work;
    if (lower.contains('tool') || lower.contains('repair')) return Icons.build;
    if (lower.contains('bike') || lower.contains('touring')) return Icons.two_wheeler;
    if (lower.contains('car') || lower.contains('auto')) return Icons.directions_car;
    if (lower.contains('food') || lower.contains('eat') || lower.contains('dine')) return Icons.restaurant;
    if (lower.contains('grocery') || lower.contains('supermarket')) return Icons.shopping_cart;
    if (lower.contains('fuel') || lower.contains('petrol') || lower.contains('gas')) return Icons.local_gas_station;
    if (lower.contains('hotel') || lower.contains('stay') || lower.contains('flight')) return Icons.hotel;
    if (lower.contains('cloth') || lower.contains('dress')) return Icons.checkroom;
    if (lower.contains('health') || lower.contains('doctor') || lower.contains('med')) return Icons.medical_services;
    if (lower.contains('bill') || lower.contains('utility')) return Icons.receipt_long;
    if (lower.contains('rent') || lower.contains('home') || lower.contains('house')) return Icons.home;

    return Icons.category_outlined;
  }
}

class CategoryManager {
  static const String _categoriesKey = 'custom_categories_v1';
  static const String _categoryIconsKey = 'custom_category_icons_v1';
  static const String _categoryIconKeysFallbackKey = 'custom_category_icon_keys_v1';
  static const String _categoryRenamesKey = 'custom_category_renames_v1';
  static const String _removedDefaultsKey = 'removed_default_categories_v1';

  static Map<String, String> resolveRenameChains(Map<String, String> rawRenames) {
    final cleaned = <String, String>{};
    rawRenames.forEach((k, v) {
      final key = k.trim();
      final val = v.trim();
      if (key.isNotEmpty && val.isNotEmpty && key != val) {
        cleaned[key] = val;
      }
    });

    final resolved = <String, String>{};
    for (final startKey in cleaned.keys) {
      String cur = startKey;
      final visited = <String>{cur};
      bool hitCycle = false;
      while (cleaned.containsKey(cur)) {
        final next = cleaned[cur]!;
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

  static Future<Map<String, String>> loadCategoryRenames({SharedPreferences? prefs}) async {
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final raw = p.getString(_categoryRenamesKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final map = <String, String>{};
          decoded.forEach((k, v) {
            final key = k.toString().trim();
            final val = v?.toString().trim() ?? '';
            if (key.isNotEmpty && val.isNotEmpty && key != val) {
              map[key] = val;
            }
          });
          return map;
        }
      }
    } catch (_) {}
    return {};
  }

  static Future<void> saveCategoryRenames(
    Map<String, String> renames, {
    SharedPreferences? prefs,
  }) async {
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final clean = <String, String>{};
      renames.forEach((k, v) {
        final key = k.trim();
        final val = v.trim();
        if (key.isNotEmpty && val.isNotEmpty && key != val) {
          clean[key] = val;
        }
      });
      if (clean.isEmpty) {
        await p.remove(_categoryRenamesKey);
      } else {
        await p.setString(_categoryRenamesKey, jsonEncode(clean));
      }
    } catch (_) {}
  }

  static Future<List<String>> loadRemovedDefaultCategories({SharedPreferences? prefs}) async {
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final raw = p.getString(_removedDefaultsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final seen = <String>{};
          final list = <String>[];
          for (final e in decoded) {
            final s = e.toString().trim();
            if (s.isNotEmpty && seen.add(s)) {
              list.add(s);
            }
          }
          list.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
          return list;
        }
      }
    } catch (_) {}
    return [];
  }

  static Future<void> saveRemovedDefaultCategories(
    List<String> removed, {
    SharedPreferences? prefs,
  }) async {
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final seen = <String>{};
      final clean = <String>[];
      for (final e in removed) {
        final s = e.trim();
        if (s.isNotEmpty && seen.add(s)) {
          clean.add(s);
        }
      }
      clean.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      if (clean.isEmpty) {
        await p.remove(_removedDefaultsKey);
      } else {
        await p.setString(_removedDefaultsKey, jsonEncode(clean));
      }
    } catch (_) {}
  }

  static Future<void> _moveOrDeleteCategoryIcon(
    String oldName,
    String? newName, {
    SharedPreferences? prefs,
  }) async {
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final Map<String, int> intMap = {};
      final String? rawInt = p.getString(_categoryIconsKey);
      if (rawInt != null && rawInt.isNotEmpty) {
        final decoded = jsonDecode(rawInt);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (v is int) intMap[k.toString()] = v;
          });
        }
      }

      final Map<String, dynamic> fallbackMap = {};
      final String? rawFallback = p.getString(_categoryIconKeysFallbackKey);
      if (rawFallback != null && rawFallback.isNotEmpty) {
        final decoded = jsonDecode(rawFallback);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (v != null) fallbackMap[k.toString()] = v;
          });
        }
      }

      if (newName != null && newName.isNotEmpty && oldName != newName) {
        if (intMap.containsKey(oldName)) {
          intMap[newName] = intMap[oldName]!;
          fallbackMap.remove(newName);
        } else if (fallbackMap.containsKey(oldName)) {
          fallbackMap[newName] = fallbackMap[oldName];
          intMap.remove(newName);
        }
      }
      intMap.remove(oldName);
      fallbackMap.remove(oldName);

      if (intMap.isEmpty) {
        await p.remove(_categoryIconsKey);
      } else {
        await p.setString(_categoryIconsKey, jsonEncode(intMap));
      }
      if (fallbackMap.isEmpty) {
        await p.remove(_categoryIconKeysFallbackKey);
      } else {
        await p.setString(_categoryIconKeysFallbackKey, jsonEncode(fallbackMap));
      }
      CategoryConstants.setCustomIcons(intMap);
    } catch (_) {}
  }

  /// Tracks a category rename (chaining, cycle prevention, default tracking, and icon move).
  static Future<void> renameCategory(String oldName, String newName) async {
    final prefs = await SharedPreferences.getInstance();
    final renames = await loadCategoryRenames(prefs: prefs);
    final removedDefaults = (await loadRemovedDefaultCategories(prefs: prefs)).toSet();

    // Re-point any existing entry whose target was oldName to newName
    final updated = <String, String>{};
    renames.forEach((k, v) {
      final target = (v == oldName) ? newName : v;
      if (k != newName && k != target) {
        updated[k] = target;
      }
    });
    if (oldName != newName) {
      updated[oldName] = newName;
    }
    updated.remove(newName);

    if (CategoryConstants.defaultCategories.contains(oldName)) {
      removedDefaults.add(oldName);
    }
    removedDefaults.remove(newName);

    await saveCategoryRenames(updated, prefs: prefs);
    await saveRemovedDefaultCategories(removedDefaults.toList(), prefs: prefs);
    await _moveOrDeleteCategoryIcon(oldName, newName, prefs: prefs);
  }

  /// Tracks a category deletion to [fallback] without overwriting [fallback]'s icon.
  static Future<void> deleteCategory(String catName, String fallback) async {
    final prefs = await SharedPreferences.getInstance();
    final renames = await loadCategoryRenames(prefs: prefs);
    final removedDefaults = (await loadRemovedDefaultCategories(prefs: prefs)).toSet();

    final updated = <String, String>{};
    renames.forEach((k, v) {
      final target = (v == catName) ? fallback : v;
      if (k != fallback && k != target) {
        updated[k] = target;
      }
    });
    if (catName != fallback) {
      updated[catName] = fallback;
    }
    updated.remove(fallback);

    if (CategoryConstants.defaultCategories.contains(catName)) {
      removedDefaults.add(catName);
    }
    removedDefaults.remove(fallback);

    await saveCategoryRenames(updated, prefs: prefs);
    await saveRemovedDefaultCategories(removedDefaults.toList(), prefs: prefs);
    await _moveOrDeleteCategoryIcon(catName, null, prefs: prefs);
  }

  /// Removes a re-created category name from [categoryRenames] and [removedDefaultCategories].
  static Future<void> recreateCategory(String name) async {
    final prefs = await SharedPreferences.getInstance();
    final renames = await loadCategoryRenames(prefs: prefs);
    final removedDefaults = await loadRemovedDefaultCategories(prefs: prefs);

    final hadRename = renames.remove(name) != null;
    final hadRemoved = removedDefaults.remove(name);
    if (hadRename) {
      await saveCategoryRenames(renames, prefs: prefs);
    }
    if (hadRemoved) {
      await saveRemovedDefaultCategories(removedDefaults, prefs: prefs);
    }
  }

  /// Clears removed defaults tracking and default-category rename entries on reset.
  static Future<void> resetCategoryTracking() async {
    final prefs = await SharedPreferences.getInstance();
    final renames = await loadCategoryRenames(prefs: prefs);
    renames.removeWhere((k, _) => CategoryConstants.defaultCategories.contains(k));
    await saveCategoryRenames(renames, prefs: prefs);
    await saveRemovedDefaultCategories(const [], prefs: prefs);
  }

  static Future<List<String>> loadCategories() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await loadCategoryIcons(prefs);
      final renames = resolveRenameChains(await loadCategoryRenames(prefs: prefs));
      final removedDefaults = await loadRemovedDefaultCategories(prefs: prefs);
      final skipDefaults = <String>{...renames.keys, ...removedDefaults};

      List<String> savedList = [];
      try {
        final String? jsonString = prefs.getString(_categoriesKey);
        if (jsonString != null && jsonString.isNotEmpty) {
          final List<dynamic> decoded = jsonDecode(jsonString);
          if (decoded.isNotEmpty) {
            savedList = decoded.map((e) => e.toString()).toList();
          }
        }
      } catch (_) {}

      final mergedSet = <String>{};
      final seenLower = <String>{};
      void addCat(String c) {
        final mapped = renames[c] ?? c;
        if (mapped.trim().isEmpty) return;
        if (seenLower.add(mapped.toLowerCase())) {
          mergedSet.add(mapped);
        }
      }

      for (final def in CategoryConstants.defaultCategories) {
        if (!skipDefaults.contains(def)) {
          addCat(def);
        }
      }
      for (final s in savedList) {
        addCat(s);
      }
      if (mergedSet.isEmpty) {
        mergedSet.addAll(CategoryConstants.defaultCategories);
      }

      final mergedList = mergedSet.toList()
        ..sort((a, b) {
          if (a.toLowerCase() == 'other') return 1;
          if (b.toLowerCase() == 'other') return -1;
          return a.toLowerCase().compareTo(b.toLowerCase());
        });

      await saveCategories(mergedList);
      return mergedList;
    } catch (_) {}

    final list = List<String>.from(CategoryConstants.defaultCategories)
      ..sort((a, b) {
        if (a.toLowerCase() == 'other') return 1;
        if (b.toLowerCase() == 'other') return -1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    return list;
  }

  static Future<void> loadCategoryIcons(SharedPreferences prefs) async {
    try {
      final String? jsonString = prefs.getString(_categoryIconsKey);
      if (jsonString != null && jsonString.isNotEmpty) {
        final Map<String, dynamic> decoded = jsonDecode(jsonString);
        final Map<String, int> map = {};
        decoded.forEach((key, value) {
          if (value is int) {
            map[key] = value;
          }
        });
        CategoryConstants.setCustomIcons(map);
      } else {
        CategoryConstants.setCustomIcons({});
      }
    } catch (_) {
      CategoryConstants.setCustomIcons({});
    }
  }

  static Future<Map<String, dynamic>> exportCustomIconsForJson() async {
    final Map<String, dynamic> result = {};
    try {
      final prefs = await SharedPreferences.getInstance();
      final String? rawFallback = prefs.getString(_categoryIconKeysFallbackKey);
      if (rawFallback != null && rawFallback.isNotEmpty) {
        final decodedFallback = jsonDecode(rawFallback);
        if (decodedFallback is Map) {
          decodedFallback.forEach((k, v) {
            if (v != null) result[k.toString()] = v;
          });
        }
      }
      final String? jsonString = prefs.getString(_categoryIconsKey);
      if (jsonString != null && jsonString.isNotEmpty) {
        final decoded = jsonDecode(jsonString);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (v is int) {
              final iconKey = CategoryConstants.iconKeyForCodePoint(v);
              result[k.toString()] = iconKey ?? v;
            }
          });
        }
      }
    } catch (_) {}
    return result;
  }

  static Future<void> importCustomIconsFromJson(
    dynamic rawIcons, {
    bool replace = true,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final Map<String, int> intMap = {};
      final Map<String, dynamic> fallbackMap = {};

      if (!replace) {
        final String? existingInt = prefs.getString(_categoryIconsKey);
        if (existingInt != null && existingInt.isNotEmpty) {
          final decoded = jsonDecode(existingInt);
          if (decoded is Map) {
            decoded.forEach((k, v) {
              if (v is int) intMap[k.toString()] = v;
            });
          }
        }
        final String? existingFallback = prefs.getString(_categoryIconKeysFallbackKey);
        if (existingFallback != null && existingFallback.isNotEmpty) {
          final decoded = jsonDecode(existingFallback);
          if (decoded is Map) {
            decoded.forEach((k, v) {
              fallbackMap[k.toString()] = v;
            });
          }
        }
      }

      if (rawIcons is Map) {
        rawIcons.forEach((key, value) {
          final cat = key.toString();
          if (value is String) {
            final icon = CategoryConstants.iconForKey(value);
            if (icon != null) {
              intMap[cat] = icon.codePoint;
              fallbackMap.remove(cat);
            } else {
              fallbackMap[cat] = value;
            }
          } else if (value is int) {
            intMap[cat] = value;
            fallbackMap.remove(cat);
          }
        });
      }

      if (intMap.isEmpty) {
        await prefs.remove(_categoryIconsKey);
      } else {
        await prefs.setString(_categoryIconsKey, jsonEncode(intMap));
      }
      if (fallbackMap.isEmpty) {
        await prefs.remove(_categoryIconKeysFallbackKey);
      } else {
        await prefs.setString(_categoryIconKeysFallbackKey, jsonEncode(fallbackMap));
      }
      CategoryConstants.setCustomIcons(intMap);
    } catch (_) {}
  }

  static Future<void> saveCategoryIcon(String category, IconData icon) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String? jsonString = prefs.getString(_categoryIconsKey);
      Map<String, dynamic> map = {};
      if (jsonString != null && jsonString.isNotEmpty) {
        map = jsonDecode(jsonString);
      }
      map[category] = icon.codePoint;
      await prefs.setString(_categoryIconsKey, jsonEncode(map));

      final Map<String, int> intMap = {};
      map.forEach((k, v) {
        if (v is int) intMap[k] = v;
      });
      CategoryConstants.setCustomIcons(intMap);

      final String? rawFallback = prefs.getString(_categoryIconKeysFallbackKey);
      if (rawFallback != null && rawFallback.isNotEmpty) {
        final fbDecoded = jsonDecode(rawFallback);
        if (fbDecoded is Map && fbDecoded.containsKey(category)) {
          fbDecoded.remove(category);
          if (fbDecoded.isEmpty) {
            await prefs.remove(_categoryIconKeysFallbackKey);
          } else {
            await prefs.setString(_categoryIconKeysFallbackKey, jsonEncode(fbDecoded));
          }
        }
      }
    } catch (_) {}
  }

  static Future<void> saveCategories(List<String> categories) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String encoded = jsonEncode(categories);
      await prefs.setString(_categoriesKey, encoded);
    } catch (_) {}
  }
}
