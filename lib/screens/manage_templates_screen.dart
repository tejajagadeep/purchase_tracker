import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../constants/categories.dart';
import '../models/purchase_group.dart';
import '../models/purchase_item.dart';
import '../repositories/purchase_repository.dart';
import '../services/github_sync_service.dart';
import '../utils/formatters.dart';

class ManageTemplatesScreen extends StatefulWidget {
  final GitHubSyncService? syncService;

  const ManageTemplatesScreen({super.key, this.syncService});

  @override
  State<ManageTemplatesScreen> createState() => _ManageTemplatesScreenState();
}

class _ManageTemplatesScreenState extends State<ManageTemplatesScreen> {
  final IPurchaseRepository _repository = PurchaseRepository();
  late final GitHubSyncService _syncService =
      widget.syncService ?? GitHubSyncService();

  List<PurchaseGroup> _templateGroups = [];
  PurchaseGroup? _selectedTemplate;
  List<PurchaseItem> _templateItems = [];
  List<String> _categories = List<String>.from(CategoryConstants.defaultCategories);
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadTemplates();
  }

  Future<void> _loadTemplates() async {
    try {
      await CurrencyManager.loadCurrencySymbol();
      final loadedCategories = await CategoryManager.loadCategories();
      var groups = await _repository.getTemplateGroups();

      if (groups.isEmpty) {
        final defaultTemplate = PurchaseGroup(
          id: 'template_general',
          name: 'General Master Template',
          description: 'Default master template',
          isTemplate: true,
        );
        groups = [defaultTemplate];
        final allGroups = await _repository.getGroups(includeTemplates: true);
        if (!allGroups.any((g) => g.id == defaultTemplate.id)) {
          allGroups.add(defaultTemplate);
          await _repository.saveGroups(allGroups);
        }
      }

      final activeTemplate = groups.firstWhere(
        (g) => g.id == _selectedTemplate?.id,
        orElse: () => groups.first,
      );
      final items = await _repository.getTemplateItems(templateGroupId: activeTemplate.id);

      if (mounted) {
        setState(() {
          _categories = loadedCategories;
          _templateGroups = groups;
          _selectedTemplate = activeTemplate;
          _templateItems = items;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _selectTemplate(PurchaseGroup group) async {
    setState(() {
      _isLoading = true;
    });
    final items = await _repository.getTemplateItems(templateGroupId: group.id);
    setState(() {
      _selectedTemplate = group;
      _templateItems = items;
      _isLoading = false;
    });
  }

  Future<void> _saveTemplateItems() async {
    if (_selectedTemplate == null) return;
    await _repository.saveItemsForGroup(_selectedTemplate!.id, _templateItems);
    bool mergedLocally = false;
    try {
      final result = await _syncService.pushIfAutoSyncEnabled();
      mergedLocally = result.mergedLocally;
    } on GitHubPushException catch (e) {
      mergedLocally = e.mergedLocally;
    } catch (_) {}
    if (mergedLocally && mounted) {
      await _loadTemplates();
    }
  }

  void _showAddTemplateItemDialog() {
    final nameController = TextEditingController();
    final qtyController = TextEditingController(text: '1');
    final priceController = TextEditingController();
    final notesController = TextEditingController();

    String category = _categories.first;
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final tQty = int.tryParse(qtyController.text) ?? 1;
          final tPrice = double.tryParse(priceController.text) ?? 0.0;
          final tTotal = tQty * tPrice;

          return AlertDialog(
            title: const Text('Add Template Item'),
            content: Form(
              key: formKey,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: nameController,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Item Name *',
                        hintText: 'e.g. Gym Fee, Dosa, Fuel',
                        border: OutlineInputBorder(),
                      ),
                      validator: (value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Please enter item name';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 1,
                          child: TextFormField(
                            controller: qtyController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(6),
                            ],
                            decoration: const InputDecoration(
                              labelText: 'Qty *',
                              border: OutlineInputBorder(),
                            ),
                            onChanged: (_) => setDialogState(() {}),
                            validator: (value) {
                              final n = int.tryParse(value ?? '');
                              if (n == null || n < 1) return 'Min 1';
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: TextFormField(
                            controller: priceController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'^\d{0,12}(\.\d{0,2})?'),
                              ),
                            ],
                            decoration: InputDecoration(
                              labelText: tQty > 1 && tTotal > 0
                                  ? 'Planned Price (${CurrencyManager.currentSymbol}) * (${formatCurrency(tTotal)})'
                                  : 'Planned Price (${CurrencyManager.currentSymbol}) *',
                              border: const OutlineInputBorder(),
                              prefixIcon: Padding(
                                padding: const EdgeInsets.all(12.0),
                                child: Text(
                                  CurrencyManager.currentSymbol,
                                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: Theme.of(context).colorScheme.primary,
                                  ),
                                ),
                              ),
                            ),
                            onChanged: (_) => setDialogState(() {}),
                            validator: (value) {
                              final p = double.tryParse(value ?? '');
                              if (p == null || p < 0) return 'Invalid price';
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: category,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        border: OutlineInputBorder(),
                      ),
                      items: _categories.map((c) {
                        return DropdownMenuItem(
                          value: c,
                          child: Text(c, overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) category = val;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: notesController,
                      decoration: const InputDecoration(
                        labelText: 'Notes (Optional)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  if (formKey.currentState!.validate() && _selectedTemplate != null) {
                    final cleanName = nameController.text.trim();
                    final lowerName = cleanName.toLowerCase();

                    final isDuplicate = _templateItems.any(
                      (i) => i.name.trim().toLowerCase() == lowerName,
                    );

                    if (isDuplicate) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('An item named "$cleanName" already exists in this template preset.'),
                        ),
                      );
                      return;
                    }

                    final qty = int.parse(qtyController.text.trim());
                    final price = double.parse(priceController.text.trim());
                    final notesText = notesController.text.trim();

                    final newItem = PurchaseItem(
                      id: DateTime.now().microsecondsSinceEpoch.toString(),
                      groupId: _selectedTemplate!.id,
                      name: cleanName,
                      quantity: qty,
                      plannedPrice: price,
                      category: category,
                      notes: notesText.isEmpty ? null : notesText,
                    );

                    setState(() {
                      _templateItems.add(newItem);
                    });

                    _saveTemplateItems();
                    Navigator.pop(context);
                  }
                },
                child: const Text('Add'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _deleteTemplateItem(PurchaseItem item) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${item.name}"?'),
        content: Text('Are you sure you want to delete "${item.name}" from this template?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() {
        _templateItems.removeWhere((i) => i.id == item.id);
      });
      await _saveTemplateItems();
      messenger.showSnackBar(
        SnackBar(content: Text('Deleted "${item.name}" from template.')),
      );
    }
  }

  void _deleteTemplateGroup() async {
    if (_selectedTemplate == null) return;
    if (_templateGroups.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('At least one master template must remain.')),
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final groupToDelete = _selectedTemplate!;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete Template "${groupToDelete.name}"?'),
        content: const Text(
          'Are you sure you want to delete this master template preset and all items inside it?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Delete Preset'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await _repository.deleteGroup(groupToDelete.id);
      bool mergedLocally = false;
      try {
        final result = await _syncService.pushIfAutoSyncEnabled();
        mergedLocally = result.mergedLocally;
      } on GitHubPushException catch (e) {
        mergedLocally = e.mergedLocally;
      } catch (_) {}
      if (mergedLocally && mounted) {
        await _loadTemplates();
      } else {
        final groups = await _repository.getTemplateGroups();
        if (!mounted) return;
        setState(() {
          _templateGroups = groups;
          _selectedTemplate = groups.isNotEmpty ? groups.first : null;
        });
        if (groups.isNotEmpty) {
          await _selectTemplate(groups.first);
        } else {
          await _loadTemplates();
        }
      }
      messenger.showSnackBar(
        SnackBar(content: Text('Deleted template preset "${groupToDelete.name}".')),
      );
    }
  }

  void _showAddTemplateGroupDialog() {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New Template Preset'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            inputFormatters: [LengthLimitingTextInputFormatter(30)],
            decoration: const InputDecoration(
              labelText: 'Template Name * (Max 30 chars)',
              hintText: 'e.g. Camping Trip Template',
              border: OutlineInputBorder(),
            ),
            validator: (value) {
              if (value == null || value.trim().isEmpty) return 'Please enter template name';
              if (value.trim().length > 30) return 'Name cannot exceed 30 characters';
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                final newGroup = PurchaseGroup(
                  id: 'template_${DateTime.now().millisecondsSinceEpoch}',
                  name: controller.text.trim(),
                  description: 'Custom master template',
                  isTemplate: true,
                );

                setState(() {
                  _templateGroups.add(newGroup);
                });

                _repository.getGroups(includeTemplates: true).then((allGroups) async {
                  allGroups.add(newGroup);
                  await _repository.saveGroups(allGroups);
                  bool mergedLocally = false;
                  try {
                    final result = await _syncService.pushIfAutoSyncEnabled();
                    mergedLocally = result.mergedLocally;
                  } on GitHubPushException catch (e) {
                    mergedLocally = e.mergedLocally;
                  } catch (_) {}
                  if (mergedLocally && mounted) {
                    await _loadTemplates();
                  }
                });

                Navigator.pop(context);
                _selectTemplate(newGroup);
              }
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Manage Master Templates'),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_forever_outlined, color: Colors.red),
            tooltip: 'Delete Master Template Preset',
            onPressed: _deleteTemplateGroup,
          ),
          IconButton(
            icon: const Icon(Icons.add_box_outlined),
            tooltip: 'New Template Preset',
            onPressed: _showAddTemplateGroupDialog,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                // Template Group Selector Bar
                Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: DropdownButtonFormField<String>(
                    initialValue: _selectedTemplate?.id,
                    decoration: const InputDecoration(
                      labelText: 'Select Master Template Preset',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.copy_outlined),
                    ),
                    items: _templateGroups.map((tg) {
                      return DropdownMenuItem(
                        value: tg.id,
                        child: Text(tg.name),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        final selected = _templateGroups.firstWhere((g) => g.id == val);
                        _selectTemplate(selected);
                      }
                    },
                  ),
                ),

                // Section Header
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Template Items (${_templateItems.length})',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _showAddTemplateItemDialog,
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Add Item'),
                      ),
                    ],
                  ),
                ),

                const Divider(),

                // Items List
                Expanded(
                  child: _templateItems.isEmpty
                      ? Center(
                          child: Text(
                            'No items in this template.\nTap + Add Item to add master items.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: _templateItems.length,
                          itemBuilder: (context, index) {
                            final item = _templateItems[index];
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: theme.colorScheme.primaryContainer,
                                  child: Icon(
                                    CategoryConstants.getIcon(item.category),
                                    color: theme.colorScheme.primary,
                                    size: 18,
                                  ),
                                ),
                                title: Text(
                                  item.name,
                                  style: const TextStyle(fontWeight: FontWeight.w600),
                                ),
                                subtitle: Text(
                                  'Qty: ${item.quantity} • ${formatCurrency(item.plannedPrice)} • ${item.category}',
                                ),
                                trailing: IconButton(
                                  icon: Icon(
                                    Icons.delete_outline,
                                    size: 20,
                                    color: theme.colorScheme.error,
                                  ),
                                  tooltip: 'Delete Item',
                                  onPressed: () => _deleteTemplateItem(item),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddTemplateItemDialog,
        icon: const Icon(Icons.add),
        label: const Text('Add Template Item'),
      ),
    );
  }
}
