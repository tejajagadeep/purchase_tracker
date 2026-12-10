import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:internet_connection_checker_plus/internet_connection_checker_plus.dart';
import '../services/backup_service.dart';
import '../services/sync_merge.dart';

enum ConflictResolution { merge, useRemote, useLocal }

class GitHubPushResult {
  final String sha;
  final bool pushed;
  final bool mergedLocally;

  const GitHubPushResult({
    this.sha = '',
    this.pushed = false,
    this.mergedLocally = false,
  });
}

class GitHubPushException implements Exception {
  final Object cause;
  final bool mergedLocally;

  const GitHubPushException(this.cause, {this.mergedLocally = false});

  @override
  String toString() => cause.toString();
}

class GitHubSyncCredentials {
  final String owner;
  final String repo;
  final String token;
  final bool autoSync;

  GitHubSyncCredentials({
    required this.owner,
    required this.repo,
    required this.token,
    this.autoSync = false,
  });

  Map<String, dynamic> toMap() => {
        'owner': owner,
        'repo': repo,
        'token': token,
        'autoSync': autoSync,
      };

  factory GitHubSyncCredentials.fromMap(Map<String, dynamic> map) =>
      GitHubSyncCredentials(
        owner: map['owner'] ?? '',
        repo: map['repo'] ?? '',
        token: map['token'] ?? '',
        autoSync: map['autoSync'] ?? false,
      );
}

class GitHubSyncService {
  static const String _credsKey = 'github_sync_credentials_v1';
  static const String _lastSyncedShaKey = 'github_last_synced_sha_v1';
  static const String _lastSyncedSnapshotKey = 'github_last_synced_snapshot_v1';
  static const String _dirtyKey = 'github_dirty_pending_push_v1';
  static const String _apiBase = 'https://api.github.com';
  static const String _filePath = 'purchases.json';
  static const int _maxConflictRetries = 3;

  static bool areSnapshotsEqualIgnoringExportedAt(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
  ) {
    return SyncMerge.areSnapshotsEqualIgnoringExportedAt(a, b);
  }

  static int _localMutationVersion = 0;
  static Future<void> _pushChain = Future<void>.value();
  static Zone? _pushChainZone;

  static int get localMutationVersion => _localMutationVersion;

  static void markLocalMutation() {
    _localMutationVersion++;
  }

  final BackupService _backupService;
  final http.Client _client;
  final Future<bool> Function()? _internetChecker;

  GitHubSyncService({
    BackupService? backupService,
    http.Client? httpClient,
    Future<bool> Function()? internetCheckerOverride,
  })  : _backupService = backupService ?? BackupService(),
        _client = httpClient ?? http.Client(),
        _internetChecker = internetCheckerOverride;

  /// Returns true when the fetched repository payload has no file or no stored data.
  static bool isRemoteEmpty(Map<String, dynamic>? remoteData) {
    if (remoteData == null) return true;
    if (remoteData['_empty'] == true) return true;

    final groups = remoteData['groups'];
    final subGroups = remoteData['subGroups'];
    final items = remoteData['items'];

    final hasGroups = groups is List && groups.isNotEmpty;
    final hasSubGroups = subGroups is List && subGroups.isNotEmpty;
    final hasItems = items is List && items.isNotEmpty;

    return !hasGroups && !hasSubGroups && !hasItems;
  }

  /// Summarizes group/item counts for conflict selection UI.
  static ({int groups, int items}) summarizeRemoteData(Map<String, dynamic>? remoteData) {
    if (remoteData == null) return (groups: 0, items: 0);
    final groups = remoteData['groups'] is List ? (remoteData['groups'] as List).length : 0;
    final items = remoteData['items'] is List ? (remoteData['items'] as List).length : 0;
    return (groups: groups, items: items);
  }

  /// Loads saved credentials from SharedPreferences
  Future<GitHubSyncCredentials?> loadCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final str = prefs.getString(_credsKey);
      if (str != null && str.isNotEmpty) {
        final map = jsonDecode(str);
        if (map is Map<String, dynamic>) {
          return GitHubSyncCredentials.fromMap(map);
        }
      }
    } catch (_) {}
    return null;
  }

  /// Saves credentials to SharedPreferences
  Future<void> saveCredentials(GitHubSyncCredentials creds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_credsKey, jsonEncode(creds.toMap()));
  }

  /// Clears credentials (disconnect / log out)
  Future<void> disconnect() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_credsKey);
    await prefs.remove(_lastSyncedShaKey);
    await prefs.remove(_lastSyncedSnapshotKey);
    await prefs.remove(_dirtyKey);
  }

  Future<bool> hasPendingChanges() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_dirtyKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> setPendingChanges(bool isDirty) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (isDirty) {
        await prefs.setBool(_dirtyKey, true);
      } else {
        await prefs.remove(_dirtyKey);
      }
    } catch (_) {}
  }

  Future<String?> loadLastSyncedSha() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final sha = prefs.getString(_lastSyncedShaKey);
      if (sha != null && sha.isNotEmpty) return sha;
    } catch (_) {}
    return null;
  }

  Future<void> saveLastSyncedSha(String? sha) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (sha == null || sha.isEmpty) {
        await prefs.remove(_lastSyncedShaKey);
      } else {
        await prefs.setString(_lastSyncedShaKey, sha);
      }
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> loadLastSyncedSnapshot() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final str = prefs.getString(_lastSyncedSnapshotKey);
      if (str != null && str.isNotEmpty) {
        final decoded = jsonDecode(str);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> saveLastSyncedSnapshot(Map<String, dynamic>? snapshot) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (snapshot == null) {
        await prefs.remove(_lastSyncedSnapshotKey);
      } else {
        final cleaned = Map<String, dynamic>.from(snapshot)
          ..remove('_sha')
          ..remove('_empty');
        await prefs.setString(_lastSyncedSnapshotKey, jsonEncode(cleaned));
      }
    } catch (_) {}
  }

  Map<String, String> _buildHeaders(String token) {
    return {
      'Authorization': 'Bearer $token',
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
      'Content-Type': 'application/json',
    };
  }

  Future<bool> _hasInternetConnection() async {
    if (_internetChecker != null) {
      return _internetChecker();
    }
    try {
      final bool isConnected = await InternetConnection().hasInternetAccess;
      return isConnected;
    } catch (_) {
      // Fallback if plugin fails
      try {
        final result = await InternetAddress.lookup('api.github.com');
        return result.isNotEmpty && result[0].rawAddress.isNotEmpty;
      } catch (_) {
        return false;
      }
    }
  }

  /// Fetches purchases.json from GitHub repo
  Future<Map<String, dynamic>?> fetchFromGitHub(GitHubSyncCredentials creds) async {
    final hasInternet = await _hasInternetConnection();
    if (!hasInternet) {
      throw Exception('No internet connection. Please check your network and try again.');
    }

    final url = Uri.parse(
      '$_apiBase/repos/${Uri.encodeComponent(creds.owner.trim())}/${Uri.encodeComponent(creds.repo.trim())}/contents/$_filePath?_t=${DateTime.now().millisecondsSinceEpoch}',
    );

    http.Response response;
    try {
      response = await _client
          .get(url, headers: _buildHeaders(creds.token.trim()))
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      throw Exception('Network timeout or error while connecting to GitHub. Please check your internet connection.');
    }

    if (response.statusCode == 404) {
      return null; // File doesn't exist yet
    }

    if (response.statusCode == 401) {
      throw Exception('Invalid or expired GitHub Personal Access Token (401).');
    }

    if (response.statusCode == 403) {
      throw Exception('Access denied (403). Ensure token has "Contents: Read and write" permission.');
    }

    if (response.statusCode != 200) {
      throw Exception('GitHub API error (${response.statusCode}): ${response.body}');
    }

    final data = jsonDecode(response.body);
    if (data is! Map<String, dynamic>) {
      throw Exception('Invalid repository file metadata.');
    }

    final String base64Content =
        (data['content'] ?? '').toString().replaceAll('\n', '').replaceAll('\r', '');
    final String sha = data['sha'] ?? '';
    final int size = (data['size'] is num) ? (data['size'] as num).toInt() : 0;

    String utf8String = '';
    if (base64Content.isNotEmpty) {
      final decodedBytes = base64.decode(base64Content);
      utf8String = utf8.decode(decodedBytes);
    } else if (size > 0 && sha.isNotEmpty) {
      // Fallback for files > 1 MB using Git Blobs API
      final blobUrl = Uri.parse(
        '$_apiBase/repos/${Uri.encodeComponent(creds.owner.trim())}/${Uri.encodeComponent(creds.repo.trim())}/git/blobs/$sha',
      );
      final blobHeaders = Map<String, String>.from(_buildHeaders(creds.token.trim()))
        ..['Accept'] = 'application/vnd.github.raw+json';
      final blobResp = await _client
          .get(blobUrl, headers: blobHeaders)
          .timeout(const Duration(seconds: 20));
      if (blobResp.statusCode != 200) {
        throw Exception('Failed to fetch repository file blob (${blobResp.statusCode}).');
      }
      utf8String = blobResp.body;
    }

    if (utf8String.trim().isEmpty) {
      return {'_empty': true, '_sha': sha};
    }

    final decoded = jsonDecode(utf8String);
    if (decoded is Map<String, dynamic>) {
      decoded['_sha'] = sha;
      return decoded;
    }
    if (decoded is List) {
      return {'items': decoded, '_sha': sha};
    }
    return {'_empty': true, '_sha': sha};
  }

  /// Saves current local app data to purchases.json on GitHub with 409/422 SHA-conflict three-way merge retries.
  Future<GitHubPushResult> pushToGitHub(
    GitHubSyncCredentials creds, {
    String? sha,
    bool skipIfUnchanged = true,
  }) async {
    final int mutationVersionAtStart = _localMutationVersion;
    var backupData = await _backupService.createBackupData();
    var lastSnapshot = await loadLastSyncedSnapshot();
    String? currentSha = (sha != null && sha.isNotEmpty) ? sha : await loadLastSyncedSha();
    bool mergedLocally = false;

    if (skipIfUnchanged &&
        lastSnapshot != null &&
        areSnapshotsEqualIgnoringExportedAt(backupData, lastSnapshot)) {
      if (_localMutationVersion == mutationVersionAtStart) {
        await setPendingChanges(false);
      }
      return GitHubPushResult(
        sha: currentSha ?? '',
        pushed: false,
        mergedLocally: false,
      );
    }

    final hasInternet = await _hasInternetConnection();
    if (!hasInternet) {
      throw Exception('No internet connection. Please check your network and try again.');
    }

    final url = Uri.parse(
      '$_apiBase/repos/${Uri.encodeComponent(creds.owner.trim())}/${Uri.encodeComponent(creds.repo.trim())}/contents/$_filePath',
    );

    try {
      for (int attempt = 0; attempt <= _maxConflictRetries; attempt++) {
        if (currentSha == null || currentSha.isEmpty) {
          final existing = await fetchFromGitHub(creds);
          currentSha = existing?['_sha'] as String?;
        }

        final jsonString = const JsonEncoder.withIndent('  ').convert(backupData);
        final base64Content = base64.encode(utf8.encode(jsonString));

        final body = {
          'message': 'Update purchases.json from Purchase Tracker App',
          'content': base64Content,
          if (currentSha != null && currentSha.isNotEmpty) 'sha': currentSha,
        };

        http.Response response;
        try {
          response = await _client
              .put(
                url,
                headers: _buildHeaders(creds.token.trim()),
                body: jsonEncode(body),
              )
              .timeout(const Duration(seconds: 15));
        } catch (_) {
          throw Exception('Network timeout or error while pushing to GitHub. Please check your internet connection.');
        }

        if (response.statusCode == 200 || response.statusCode == 201) {
          final resData = jsonDecode(response.body);
          final newSha = (resData['content']?['sha'] ?? '').toString();
          await saveLastSyncedSha(newSha);
          await saveLastSyncedSnapshot(backupData);
          if (_localMutationVersion == mutationVersionAtStart) {
            await setPendingChanges(false);
          }
          return GitHubPushResult(
            sha: newSha,
            pushed: true,
            mergedLocally: mergedLocally,
          );
        }

        if (response.statusCode == 409 || response.statusCode == 422) {
          if (attempt < _maxConflictRetries) {
            final latestRemote = await fetchFromGitHub(creds);
            currentSha = latestRemote?['_sha'] as String?;
            if (latestRemote != null && !isRemoteEmpty(latestRemote)) {
              final cleanedRemote = Map<String, dynamic>.from(latestRemote)
                ..remove('_sha')
                ..remove('_empty');
              backupData = await _backupService.createBackupData();
              final merged = SyncMerge.threeWayMerge(
                base: lastSnapshot,
                local: backupData,
                remote: cleanedRemote,
              );
              await _backupService.restoreFromRawJson(jsonEncode(merged), merge: false);
              lastSnapshot = cleanedRemote;
              backupData = merged;
              mergedLocally = true;
              await saveLastSyncedSha(currentSha);
              await saveLastSyncedSnapshot(cleanedRemote);

              if (areSnapshotsEqualIgnoringExportedAt(merged, cleanedRemote)) {
                if (_localMutationVersion == mutationVersionAtStart) {
                  await setPendingChanges(false);
                }
                return GitHubPushResult(
                  sha: currentSha ?? '',
                  pushed: false,
                  mergedLocally: true,
                );
              }
            }
            await Future.delayed(Duration(milliseconds: 250 * (attempt + 1)));
            continue;
          }
          throw Exception('Sync conflict (${response.statusCode}). Please try syncing again.');
        }

        if (response.statusCode == 401) {
          throw Exception('Invalid or expired GitHub token (401).');
        }

        if (response.statusCode == 403 || response.statusCode == 404) {
          throw Exception('Write permission error (${response.statusCode}). Ensure token has "Contents: Read and write" access.');
        }

        throw Exception('Failed to save to GitHub (${response.statusCode}): ${response.body}');
      }

      throw Exception('Failed to save to GitHub after conflict retries.');
    } catch (e) {
      if (mergedLocally && e is! GitHubPushException) {
        throw GitHubPushException(e, mergedLocally: true);
      }
      rethrow;
    }
  }

  /// Connects to GitHub with explicit conflict resolution mode
  Future<bool> syncWithResolution(
    GitHubSyncCredentials creds, {
    required Map<String, dynamic>? remoteData,
    required ConflictResolution mode,
  }) async {
    if (remoteData != null && !isRemoteEmpty(remoteData)) {
      final String? remoteSha = remoteData['_sha'] as String?;
      final cleanedRemote = Map<String, dynamic>.from(remoteData)
        ..remove('_sha')
        ..remove('_empty');
      final remoteJsonString = jsonEncode(cleanedRemote);

      if (mode == ConflictResolution.merge) {
        final baseSnapshot = await loadLastSyncedSnapshot();
        final localSnapshot = await _backupService.createBackupData();
        final merged = SyncMerge.threeWayMerge(
          base: baseSnapshot,
          local: localSnapshot,
          remote: cleanedRemote,
        );
        await _backupService.restoreFromRawJson(jsonEncode(merged), merge: false);
        await pushToGitHub(creds, sha: remoteSha, skipIfUnchanged: false);
      } else if (mode == ConflictResolution.useRemote) {
        // Overwrite local app storage with remote data (never pushes back)
        await _backupService.restoreFromRawJson(remoteJsonString, merge: false);
        await saveLastSyncedSha(remoteSha);
        await saveLastSyncedSnapshot(cleanedRemote);
        await setPendingChanges(false);
      } else if (mode == ConflictResolution.useLocal) {
        // Overwrite remote GitHub file with local data
        await pushToGitHub(creds, sha: remoteSha, skipIfUnchanged: false);
      }
    } else {
      // purchases.json does not exist yet or is empty -> Create/update it with current local app data
      await pushToGitHub(creds, sha: remoteData?['_sha'] as String?, skipIfUnchanged: false);
    }

    await saveCredentials(creds);
    return true;
  }

  /// Fetches remote data when Auto-Sync is enabled.
  /// If unsynced local changes exist, merges instead of overwriting and pushes the merged result.
  /// Returns true if local data was updated.
  Future<bool> fetchLatestIfAutoSync() async {
    final creds = await loadCredentials();
    if (creds == null || !creds.autoSync) return false;

    final bool isDirty = await hasPendingChanges();
    final int mutationBefore = _localMutationVersion;
    final remoteData = await fetchFromGitHub(creds);
    if (_localMutationVersion != mutationBefore) {
      // A local edit occurred while fetching; do not overwrite the user's new edit.
      return false;
    }

    if (isDirty) {
      if (remoteData != null && !isRemoteEmpty(remoteData)) {
        final String? remoteSha = remoteData['_sha'] as String?;
        final cleanedRemote = Map<String, dynamic>.from(remoteData)
          ..remove('_sha')
          ..remove('_empty');
        final baseSnapshot = await loadLastSyncedSnapshot();
        final localSnapshot = await _backupService.createBackupData();
        final merged = SyncMerge.threeWayMerge(
          base: baseSnapshot,
          local: localSnapshot,
          remote: cleanedRemote,
        );
        await _backupService.restoreFromRawJson(jsonEncode(merged), merge: false);
        await saveLastSyncedSha(remoteSha);
        await saveLastSyncedSnapshot(cleanedRemote);
        if (areSnapshotsEqualIgnoringExportedAt(merged, cleanedRemote)) {
          if (_localMutationVersion == mutationBefore) {
            await setPendingChanges(false);
          }
        } else {
          await pushToGitHub(creds, sha: remoteSha, skipIfUnchanged: false);
        }
        return true;
      } else {
        await pushToGitHub(
          creds,
          sha: remoteData?['_sha'] as String?,
          skipIfUnchanged: false,
        );
        return false;
      }
    }

    if (remoteData != null && !isRemoteEmpty(remoteData)) {
      final lastSha = await loadLastSyncedSha();
      final remoteSha = remoteData['_sha'] as String?;
      if (lastSha != null && remoteSha != null && remoteSha == lastSha) {
        return false;
      }
      await syncWithResolution(
        creds,
        remoteData: remoteData,
        mode: ConflictResolution.useRemote,
      );
      return true;
    }
    return false;
  }

  /// Retries pending offline/failed pushes when Auto-Sync is enabled (e.g. on resume or reconnect).
  Future<bool> retryPendingPushIfAutoSync() async {
    final creds = await loadCredentials();
    if (creds == null || !creds.autoSync) return false;
    if (!await hasPendingChanges()) return false;
    return await fetchLatestIfAutoSync();
  }

  /// Pushes current local data directly when Auto-Sync is enabled.
  /// Serializes concurrent calls so rapid edits never overwrite newer state or race on SHA.
  Future<GitHubPushResult> pushIfAutoSyncEnabled() async {
    markLocalMutation();
    final creds = await loadCredentials();
    if (creds == null || !creds.autoSync) {
      return const GitHubPushResult(pushed: false, mergedLocally: false);
    }

    await setPendingChanges(true);

    if (!identical(Zone.current, _pushChainZone)) {
      _pushChainZone = Zone.current;
      _pushChain = Future<void>.value();
    }

    GitHubPushResult result = const GitHubPushResult(pushed: false, mergedLocally: false);
    final completer = _pushChain.then((_) async {
      final latestCreds = await loadCredentials();
      if (latestCreds == null || !latestCreds.autoSync) return;
      result = await pushToGitHub(latestCreds);
    });
    _pushChain = completer.catchError((_) {});
    await completer;
    return result;
  }
}
