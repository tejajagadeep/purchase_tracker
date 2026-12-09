import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:internet_connection_checker_plus/internet_connection_checker_plus.dart';
import '../services/backup_service.dart';

enum ConflictResolution { merge, useRemote, useLocal }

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
  static const String _apiBase = 'https://api.github.com';
  static const String _filePath = 'purchases.json';
  static const int _maxConflictRetries = 3;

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

  /// Saves current local app data to purchases.json on GitHub with 409/422 SHA-conflict retries.
  Future<String> pushToGitHub(GitHubSyncCredentials creds, {String? sha}) async {
    final hasInternet = await _hasInternetConnection();
    if (!hasInternet) {
      throw Exception('No internet connection. Please check your network and try again.');
    }

    final jsonString = await _backupService.createBackupJson();
    final base64Content = base64.encode(utf8.encode(jsonString));

    final url = Uri.parse(
      '$_apiBase/repos/${Uri.encodeComponent(creds.owner.trim())}/${Uri.encodeComponent(creds.repo.trim())}/contents/$_filePath',
    );

    String? currentSha = sha;

    for (int attempt = 0; attempt <= _maxConflictRetries; attempt++) {
      if (currentSha == null || currentSha.isEmpty || attempt > 0) {
        final existing = await fetchFromGitHub(creds);
        currentSha = existing?['_sha'] as String?;
      }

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
        return resData['content']?['sha'] ?? '';
      }

      if (response.statusCode == 409 || response.statusCode == 422) {
        if (attempt < _maxConflictRetries) {
          currentSha = null;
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
        // Merge remote data into local app storage
        await _backupService.restoreFromRawJson(remoteJsonString, merge: true);
        // Push merged result back to GitHub
        await pushToGitHub(creds, sha: remoteSha);
      } else if (mode == ConflictResolution.useRemote) {
        // Overwrite local app storage with remote data (never pushes back)
        await _backupService.restoreFromRawJson(remoteJsonString, merge: false);
      } else if (mode == ConflictResolution.useLocal) {
        // Overwrite remote GitHub file with local data
        await pushToGitHub(creds, sha: remoteSha);
      }
    } else {
      // purchases.json does not exist yet or is empty -> Create/update it with current local app data
      await pushToGitHub(creds, sha: remoteData?['_sha'] as String?);
    }

    await saveCredentials(creds);
    return true;
  }

  /// Fetches remote data and replaces local storage when Auto-Sync is enabled.
  /// Returns true if local data was updated from GitHub.
  Future<bool> fetchLatestIfAutoSync() async {
    final creds = await loadCredentials();
    if (creds == null || !creds.autoSync) return false;

    final int mutationBefore = _localMutationVersion;
    final remoteData = await fetchFromGitHub(creds);
    if (_localMutationVersion != mutationBefore) {
      // A local edit occurred while fetching; do not overwrite the user's new edit.
      return false;
    }

    if (remoteData != null && !isRemoteEmpty(remoteData)) {
      await syncWithResolution(
        creds,
        remoteData: remoteData,
        mode: ConflictResolution.useRemote,
      );
      return true;
    }
    return false;
  }

  /// Pushes current local data directly when Auto-Sync is enabled.
  /// Serializes concurrent calls so rapid edits never overwrite newer state or race on SHA.
  Future<bool> pushIfAutoSyncEnabled() async {
    markLocalMutation();
    final creds = await loadCredentials();
    if (creds == null || !creds.autoSync) return false;

    if (!identical(Zone.current, _pushChainZone)) {
      _pushChainZone = Zone.current;
      _pushChain = Future<void>.value();
    }

    bool pushed = false;
    final completer = _pushChain.then((_) async {
      final latestCreds = await loadCredentials();
      if (latestCreds == null || !latestCreds.autoSync) return;
      await pushToGitHub(latestCreds);
      pushed = true;
    });
    _pushChain = completer.catchError((_) {});
    await completer;
    return pushed;
  }
}
