import 'package:flutter/material.dart';
import '../repositories/purchase_repository.dart';
import '../services/github_sync_service.dart';

class GitHubSyncScreen extends StatefulWidget {
  final VoidCallback onDataSynced;
  final GitHubSyncService? syncService;

  const GitHubSyncScreen({
    super.key,
    required this.onDataSynced,
    this.syncService,
  });

  @override
  State<GitHubSyncScreen> createState() => _GitHubSyncScreenState();
}

class _GitHubSyncScreenState extends State<GitHubSyncScreen> {
  late final GitHubSyncService _syncService =
      widget.syncService ?? GitHubSyncService();
  final _formKey = GlobalKey<FormState>();

  late TextEditingController _ownerController;
  late TextEditingController _repoController;
  late TextEditingController _tokenController;

  bool _isLoading = true;
  bool _isSyncing = false;
  bool _showToken = false;
  GitHubSyncCredentials? _activeCredentials;

  @override
  void initState() {
    super.initState();
    _ownerController = TextEditingController();
    _repoController = TextEditingController(text: 'purchase-tracker-data');
    _tokenController = TextEditingController();
    _checkStatus();
  }

  @override
  void dispose() {
    _ownerController.dispose();
    _repoController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _checkStatus() async {
    final creds = await _syncService.loadCredentials();
    setState(() {
      _activeCredentials = creds;
      if (creds != null) {
        _ownerController.text = creds.owner;
        _repoController.text = creds.repo;
        _tokenController.text = creds.token;
      }
      _isLoading = false;
    });
  }

  Future<ConflictResolution?> _showConflictDialog(String owner, String repo) async {
    ConflictResolution selected = ConflictResolution.merge;

    return showDialog<ConflictResolution>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.sync_problem, color: Colors.orange),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Data Conflict Resolution',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Existing data was found on GitHub (@$owner/$repo) as well as locally on your device.\n\nWhich data would you like to keep?',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              RadioListTile<ConflictResolution>(
                contentPadding: EdgeInsets.zero,
                title: const Text('Merge Data (Recommended)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                subtitle: const Text('Combines local and GitHub data without deleting anything.', style: TextStyle(fontSize: 11)),
                value: ConflictResolution.merge,
                groupValue: selected,
                onChanged: (val) {
                  if (val != null) setDialogState(() => selected = val);
                },
              ),
              RadioListTile<ConflictResolution>(
                contentPadding: EdgeInsets.zero,
                title: const Text('Use Remote GitHub Data', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                subtitle: const Text('Replaces local data with data stored on GitHub.', style: TextStyle(fontSize: 11)),
                value: ConflictResolution.useRemote,
                groupValue: selected,
                onChanged: (val) {
                  if (val != null) setDialogState(() => selected = val);
                },
              ),
              RadioListTile<ConflictResolution>(
                contentPadding: EdgeInsets.zero,
                title: const Text('Use Local Device Data', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                subtitle: const Text('Overwrites GitHub purchases.json with local device data.', style: TextStyle(fontSize: 11)),
                value: ConflictResolution.useLocal,
                groupValue: selected,
                onChanged: (val) {
                  if (val != null) setDialogState(() => selected = val);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, null),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, selected),
              child: const Text('Apply Choice'),
            ),
          ],
        ),
      ),
    );
  }

  Future<ConflictResolution?> _showAutoSyncSourceDialog(
    String owner,
    String repo,
    Map<String, dynamic> remoteData,
  ) async {
    final repoSummary = GitHubSyncService.summarizeRemoteData(remoteData);
    final repoRef = PurchaseRepository();
    final localGroups = await repoRef.getGroups(includeTemplates: true);
    final localItems = await repoRef.getItems();
    if (!mounted) return null;

    ConflictResolution selected = ConflictResolution.useRemote;

    return showDialog<ConflictResolution>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.cloud_sync, color: Colors.blue),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Choose Sync Source',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: RadioGroup<ConflictResolution>(
            groupValue: selected,
            onChanged: (val) {
              if (val != null) setDialogState(() => selected = val);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Auto-Sync is being turned on for @$owner/$repo.\n\nWhich data should be kept as the starting point?',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                RadioListTile<ConflictResolution>(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Pick Repo (GitHub) Data',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  subtitle: Text(
                    'Replaces local data with GitHub (${repoSummary.groups} groups, ${repoSummary.items} items).',
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: ConflictResolution.useRemote,
                ),
                RadioListTile<ConflictResolution>(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Pick Local Device Data',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  subtitle: Text(
                    'Overwrites GitHub purchases.json with device data (${localGroups.length} groups, ${localItems.length} items).',
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: ConflictResolution.useLocal,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, null),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, selected),
              child: const Text('Enable Auto-Sync'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _connectRepository() async {
    if (!_formKey.currentState!.validate()) return;

    final messenger = ScaffoldMessenger.of(context);
    final owner = _ownerController.text.trim();
    final repo = _repoController.text.trim();
    final token = _tokenController.text.trim();

    final creds = GitHubSyncCredentials(owner: owner, repo: repo, token: token);

    setState(() {
      _isSyncing = true;
    });

    try {
      final remoteData = await _syncService.fetchFromGitHub(creds);

      ConflictResolution mode = ConflictResolution.useLocal;
      if (remoteData != null && !GitHubSyncService.isRemoteEmpty(remoteData)) {
        if (!mounted) return;
        setState(() {
          _isSyncing = false;
        });
        final choice = await _showConflictDialog(owner, repo);
        if (choice == null) return; // User cancelled dialog
        mode = choice;
        setState(() {
          _isSyncing = true;
        });
      }

      await _syncService.syncWithResolution(creds, remoteData: remoteData, mode: mode);
      widget.onDataSynced();
      setState(() {
        _activeCredentials = creds;
        _isSyncing = false;
      });
      messenger.showSnackBar(
        SnackBar(
          content: Text('Successfully connected and synced with @$owner/$repo!'),
        ),
      );
    } catch (e) {
      setState(() {
        _isSyncing = false;
      });
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text(e.toString().replaceAll('Exception: ', '')),
        ),
      );
    }
  }

  Future<void> _toggleAutoSync(bool value) async {
    if (_activeCredentials == null || _isSyncing) return;
    final messenger = ScaffoldMessenger.of(context);

    final updatedCreds = GitHubSyncCredentials(
      owner: _activeCredentials!.owner,
      repo: _activeCredentials!.repo,
      token: _activeCredentials!.token,
      autoSync: value,
    );

    if (!value) {
      await _syncService.saveCredentials(updatedCreds);
      if (!mounted) return;
      setState(() {
        _activeCredentials = updatedCreds;
      });
      messenger.showSnackBar(
        const SnackBar(content: Text('Auto-Sync Disabled (changes stay local only)')),
      );
      return;
    }

    setState(() {
      _isSyncing = true;
    });

    try {
      final remoteData = await _syncService.fetchFromGitHub(_activeCredentials!);
      final bool remoteEmpty = GitHubSyncService.isRemoteEmpty(remoteData);

      ConflictResolution mode = ConflictResolution.useLocal;
      if (!remoteEmpty && remoteData != null) {
        if (!mounted) return;
        setState(() {
          _isSyncing = false;
        });
        final choice = await _showAutoSyncSourceDialog(
          _activeCredentials!.owner,
          _activeCredentials!.repo,
          remoteData,
        );
        if (choice == null) return; // User cancelled — keep Auto-Sync OFF
        mode = choice;
        setState(() {
          _isSyncing = true;
        });
      }

      await _syncService.syncWithResolution(
        updatedCreds,
        remoteData: remoteData,
        mode: mode,
      );
      widget.onDataSynced();
      if (!mounted) return;
      setState(() {
        _activeCredentials = updatedCreds;
        _isSyncing = false;
      });

      messenger.showSnackBar(
        SnackBar(
          content: Text(
            remoteEmpty
                ? 'Repository was empty — pushed local data & enabled Auto-Sync!'
                : (mode == ConflictResolution.useRemote
                    ? 'Auto-Sync enabled using Repo data!'
                    : 'Auto-Sync enabled and pushed Local data to GitHub!'),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSyncing = false;
      });
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text(e.toString().replaceAll('Exception: ', '')),
        ),
      );
    }
  }

  Future<void> _syncNow() async {
    if (_activeCredentials == null) return;
    final messenger = ScaffoldMessenger.of(context);

    setState(() {
      _isSyncing = true;
    });

    try {
      final remoteData = await _syncService.fetchFromGitHub(_activeCredentials!);

      ConflictResolution mode = ConflictResolution.useLocal;
      if (remoteData != null && !GitHubSyncService.isRemoteEmpty(remoteData)) {
        if (!mounted) return;
        setState(() {
          _isSyncing = false;
        });
        final choice = await _showConflictDialog(_activeCredentials!.owner, _activeCredentials!.repo);
        if (choice == null) return; // User cancelled
        mode = choice;
        setState(() {
          _isSyncing = true;
        });
      }

      await _syncService.syncWithResolution(_activeCredentials!, remoteData: remoteData, mode: mode);
      widget.onDataSynced();
      setState(() {
        _isSyncing = false;
      });
      messenger.showSnackBar(
        const SnackBar(content: Text('Data synced successfully with GitHub!')),
      );
    } catch (e) {
      setState(() {
        _isSyncing = false;
      });
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text(e.toString().replaceAll('Exception: ', '')),
        ),
      );
    }
  }

  Future<void> _pushLocalData() async {
    if (_activeCredentials == null) return;
    final messenger = ScaffoldMessenger.of(context);

    setState(() {
      _isSyncing = true;
    });

    try {
      final result = await _syncService.pushToGitHub(_activeCredentials!);
      if (result.mergedLocally) {
        widget.onDataSynced();
      }
      setState(() {
        _isSyncing = false;
      });
      messenger.showSnackBar(
        const SnackBar(content: Text('Local data pushed to GitHub successfully!')),
      );
    } catch (e) {
      setState(() {
        _isSyncing = false;
      });
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red,
          content: Text(e.toString().replaceAll('Exception: ', '')),
        ),
      );
    }
  }

  Future<void> _disconnect() async {
    final messenger = ScaffoldMessenger.of(context);
    await _syncService.disconnect();
    setState(() {
      _activeCredentials = null;
      _ownerController.clear();
      _tokenController.clear();
      _repoController.text = 'purchase-tracker-data';
    });
    messenger.showSnackBar(
      const SnackBar(content: Text('Disconnected from GitHub repository.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('GitHub Cloud Sync'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header Banner
                  Card(
                    color: theme.colorScheme.primaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 22,
                            backgroundColor: theme.colorScheme.primary,
                            child: Icon(
                              Icons.cloud_sync,
                              color: theme.colorScheme.onPrimary,
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '100% Private GitHub Data Sync',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: theme.colorScheme.onPrimaryContainer,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Sync purchases, groups, and categories directly to purchases.json in your private GitHub repository. Zero 3rd-party servers!',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onPrimaryContainer
                                        .withValues(alpha: 0.8),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 16),

                  if (_activeCredentials != null) ...[
                    // Connected Status Card
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: Colors.green.shade100,
                                  child: Icon(
                                    Icons.check_circle,
                                    color: Colors.green.shade800,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '@${_activeCredentials!.owner}/${_activeCredentials!.repo}',
                                        style: theme.textTheme.titleMedium?.copyWith(
                                          fontWeight: FontWeight.bold,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const Text(
                                        'Connected & Synced with GitHub',
                                        style: TextStyle(
                                          color: Colors.green,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            SwitchListTile(
                              title: const Text('Auto-Sync Changes', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              subtitle: const Text('Fetch latest data from GitHub when opening the app, and push changes immediately. When off, changes stay local only.', style: TextStyle(fontSize: 11)),
                              value: _activeCredentials!.autoSync,
                              onChanged: _isSyncing ? null : _toggleAutoSync,
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: theme.colorScheme.primary,
                            ),
                            const Divider(height: 24),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton.icon(
                                onPressed: _isSyncing ? null : _syncNow,
                                icon: _isSyncing
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(Icons.sync),
                                label: Text(
                                  _isSyncing ? 'Syncing...' : 'Sync Now (Fetch & Merge)',
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton.icon(
                                onPressed: _isSyncing ? null : _pushLocalData,
                                icon: const Icon(Icons.cloud_upload_outlined),
                                label: const Text('Push Local Data to GitHub'),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Center(
                              child: TextButton.icon(
                                onPressed: _isSyncing ? null : _disconnect,
                                icon: const Icon(Icons.link_off, color: Colors.red),
                                label: const Text(
                                  'Disconnect Repository',
                                  style: TextStyle(color: Colors.red),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ] else ...[
                    // Credentials Login Form Card
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Connect Private Repository',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(height: 12),

                              // Username
                              TextFormField(
                                controller: _ownerController,
                                decoration: const InputDecoration(
                                  labelText: 'GitHub Username *',
                                  hintText: 'e.g. octocat',
                                  border: OutlineInputBorder(),
                                  prefixIcon: Icon(Icons.person_outline),
                                ),
                                validator: (val) {
                                  if (val == null || val.trim().isEmpty) {
                                    return 'Please enter GitHub username';
                                  }
                                  return null;
                                },
                              ),

                              const SizedBox(height: 12),

                              // Repo Name
                              TextFormField(
                                controller: _repoController,
                                decoration: const InputDecoration(
                                  labelText: 'Private Repository Name *',
                                  hintText: 'e.g. purchase-tracker-data',
                                  border: OutlineInputBorder(),
                                  prefixIcon: Icon(Icons.folder_outlined),
                                ),
                                validator: (val) {
                                  if (val == null || val.trim().isEmpty) {
                                    return 'Please enter repository name';
                                  }
                                  return null;
                                },
                              ),

                              const SizedBox(height: 12),

                              // PAT Token
                              TextFormField(
                                controller: _tokenController,
                                obscureText: !_showToken,
                                decoration: InputDecoration(
                                  labelText: 'Fine-Grained PAT Token *',
                                  hintText: 'github_pat_...',
                                  border: const OutlineInputBorder(),
                                  prefixIcon: const Icon(Icons.key_outlined),
                                  suffixIcon: IconButton(
                                    icon: Icon(
                                      _showToken ? Icons.visibility_off : Icons.visibility,
                                    ),
                                    onPressed: () {
                                      setState(() {
                                        _showToken = !_showToken;
                                      });
                                    },
                                  ),
                                ),
                                validator: (val) {
                                  if (val == null || val.trim().isEmpty) {
                                    return 'Please enter Personal Access Token';
                                  }
                                  return null;
                                },
                              ),

                              const SizedBox(height: 16),

                              SizedBox(
                                width: double.infinity,
                                child: FilledButton.icon(
                                  onPressed: _isSyncing ? null : _connectRepository,
                                  icon: _isSyncing
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(Icons.lock_outline),
                                  label: Text(
                                    _isSyncing
                                        ? 'Connecting & Verifying...'
                                        : 'Connect Private Repository',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),

                    // How to Create PAT Expansion Tile
                    Card(
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: theme.colorScheme.outlineVariant),
                      ),
                      child: ExpansionTile(
                        title: const Text(
                          'How to create a Fine-Grained Personal Access Token (PAT)',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        childrenPadding: const EdgeInsets.all(16),
                        children: const [
                          Text(
                            '1. Create a private repository on GitHub (e.g. purchase-tracker-data).\n'
                            '2. Go to GitHub Settings > Developer settings > Personal access tokens > Fine-grained tokens.\n'
                            '3. Click "Generate new token".\n'
                            '4. Under "Repository access", choose "Only select repositories" and select your private repo.\n'
                            '5. Under "Permissions > Repository permissions", set "Contents" to "Read and write".\n'
                            '6. Generate and copy the token into the form above.\n\n'
                            'Your credentials remain strictly local on your device!',
                            style: TextStyle(fontSize: 12, height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}
