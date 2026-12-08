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

  final BackupService _backupService = BackupService();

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
      response = await http.get(url, headers: _buildHeaders(creds.token.trim()))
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

    final String base64Content = (data['content'] ?? '').toString().replaceAll('\n', '').replaceAll('\r', '');
    final String sha = data['sha'] ?? '';

    if (base64Content.isNotEmpty) {
      final decodedBytes = base64.decode(base64Content);
      final utf8String = utf8.decode(decodedBytes);
      final jsonMap = jsonDecode(utf8String);
      if (jsonMap is Map<String, dynamic>) {
        jsonMap['_sha'] = sha;
        return jsonMap;
      }
    }
    return null;
  }

  /// Saves current local app data to purchases.json on GitHub
  Future<String> pushToGitHub(GitHubSyncCredentials creds, {String? sha}) async {
    final hasInternet = await _hasInternetConnection();
    if (!hasInternet) {
      throw Exception('No internet connection. Please check your network and try again.');
    }

    final jsonString = await _backupService.createBackupJson();
    final base64Content = base64.encode(utf8.encode(jsonString));

    String? currentSha = sha;
    if (currentSha == null) {
      try {
        final existing = await fetchFromGitHub(creds);
        currentSha = existing?['_sha'];
      } catch (_) {}
    }

    final url = Uri.parse(
      '$_apiBase/repos/${Uri.encodeComponent(creds.owner.trim())}/${Uri.encodeComponent(creds.repo.trim())}/contents/$_filePath',
    );

    final body = {
      'message': 'Update purchases.json from Purchase Tracker App',
      'content': base64Content,
      if (currentSha != null && currentSha.isNotEmpty) 'sha': currentSha,
    };

    http.Response response;
    try {
      response = await http.put(
        url,
        headers: _buildHeaders(creds.token.trim()),
        body: jsonEncode(body),
      ).timeout(const Duration(seconds: 15));
    } catch (_) {
      throw Exception('Network timeout or error while pushing to GitHub. Please check your internet connection.');
    }

    if (response.statusCode == 200 || response.statusCode == 201) {
      final resData = jsonDecode(response.body);
      return resData['content']?['sha'] ?? '';
    }

    if (response.statusCode == 401) {
      throw Exception('Invalid or expired GitHub token (401).');
    }

    if (response.statusCode == 403 || response.statusCode == 404) {
      throw Exception('Write permission error (${response.statusCode}). Ensure token has "Contents: Read and write" access.');
    }

    throw Exception('Failed to save to GitHub (${response.statusCode}): ${response.body}');
  }

  /// Connects to GitHub with explicit conflict resolution mode
  Future<bool> syncWithResolution(
    GitHubSyncCredentials creds, {
    required Map<String, dynamic>? remoteData,
    required ConflictResolution mode,
  }) async {
    if (remoteData != null) {
      final remoteJsonString = jsonEncode(remoteData);

      if (mode == ConflictResolution.merge) {
        // Merge remote data into local app storage
        await _backupService.restoreFromRawJson(remoteJsonString, merge: true);
        // Push merged result back to GitHub
        await pushToGitHub(creds, sha: remoteData['_sha']);
      } else if (mode == ConflictResolution.useRemote) {
        // Overwrite local app storage with remote data
        await _backupService.restoreFromRawJson(remoteJsonString, merge: false);
      } else if (mode == ConflictResolution.useLocal) {
        // Overwrite remote GitHub file with local data
        await pushToGitHub(creds, sha: remoteData['_sha']);
      }
    } else {
      // purchases.json does not exist yet -> Create it with current local app data
      await pushToGitHub(creds);
    }

    await saveCredentials(creds);
    return true;
  }
}
