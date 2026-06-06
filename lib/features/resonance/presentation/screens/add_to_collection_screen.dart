import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../shared/widgets/omao_back_button.dart';
import '../../../../shared/widgets/omao_toast.dart';
import '../../application/providers/collection_providers.dart';
import '../../application/providers/resonance_providers.dart';
import '../../domain/models/audio_entry.dart';

class AddToCollectionScreen extends ConsumerStatefulWidget {
  const AddToCollectionScreen({
    super.key,
    required this.collectionId,
  });

  final int collectionId;

  @override
  ConsumerState<AddToCollectionScreen> createState() =>
      _AddToCollectionScreenState();
}

class _AddToCollectionScreenState extends ConsumerState<AddToCollectionScreen> {
  final Set<int> _selectedIds = {};
  String _searchQuery = '';

  Set<int> _existingEntryIds(List<AudioEntry> collectionEntries) {
    return collectionEntries.map((entry) => entry.id).toSet();
  }

  @override
  Widget build(BuildContext context) {
    final entriesAsync = ref.watch(audioEntriesProvider);
    final collectionEntriesAsync = ref.watch(
      collectionEntriesProvider(widget.collectionId),
    );

    final isReady =
        entriesAsync.hasValue && collectionEntriesAsync.hasValue;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leadingWidth: 56,
        leading: const Padding(
          padding: EdgeInsets.only(left: 16),
          child: Center(child: OmaoBackButton()),
        ),
        title: const Text('添加音频'),
        actions: [
          TextButton(
            onPressed:
                !isReady || _selectedIds.isEmpty
                    ? null
                    : () => _confirm(
                      existingEntryIds: _existingEntryIds(
                        collectionEntriesAsync.requireValue,
                      ),
                    ),
            child: Text(
              '完成 (${_selectedIds.length})',
              style: TextStyle(
                color:
                    !isReady || _selectedIds.isEmpty
                        ? const Color(0xFF79747E)
                        : AppColors.primary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
      body: entriesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (entries) {
          return collectionEntriesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (collectionEntries) {
              if (entries.isEmpty) {
                return const Center(child: Text('暂无音频'));
              }

              final existingEntryIds = _existingEntryIds(collectionEntries);

              final selectableEntries =
                  entries
                      .where((e) => !existingEntryIds.contains(e.id))
                      .toList();

              final filteredEntries =
                  _searchQuery.isEmpty
                      ? entries
                      : entries
                          .where(
                            (e) =>
                                e.title.toLowerCase().contains(
                                  _searchQuery.toLowerCase(),
                                ) ||
                                (e.artist?.toLowerCase().contains(
                                      _searchQuery.toLowerCase(),
                                    ) ??
                                    false),
                          )
                          .toList();

              final allSelectableSelected =
                  selectableEntries.isNotEmpty &&
                  selectableEntries.every((e) => _selectedIds.contains(e.id));

              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: TextField(
                      decoration: InputDecoration(
                        hintText: '搜索音频',
                        prefixIcon: const Icon(Icons.search, size: 20),
                        filled: true,
                        fillColor: const Color(0xFFF5F5F5),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onChanged: (value) => setState(() => _searchQuery = value),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Text(
                          '共 ${selectableEntries.length} 首可添加',
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF79747E),
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed:
                              selectableEntries.isEmpty
                                  ? null
                                  : () {
                                    setState(() {
                                      if (allSelectableSelected) {
                                        _selectedIds.clear();
                                      } else {
                                        _selectedIds
                                          ..clear()
                                          ..addAll(
                                            selectableEntries.map((e) => e.id),
                                          );
                                      }
                                    });
                                  },
                          child: Text(
                            allSelectableSelected ? '取消全选' : '全选',
                            style: const TextStyle(
                              color: AppColors.primary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filteredEntries.length,
                      itemBuilder: (context, index) {
                        final entry = filteredEntries[index];
                        final isExisting = existingEntryIds.contains(entry.id);
                        final isSelected = _selectedIds.contains(entry.id);

                        return _SelectableEntryTile(
                          entry: entry,
                          isSelected: isSelected,
                          isDisabled: isExisting,
                          onTap:
                              isExisting
                                  ? null
                                  : () {
                                    setState(() {
                                      if (isSelected) {
                                        _selectedIds.remove(entry.id);
                                      } else {
                                        _selectedIds.add(entry.id);
                                      }
                                    });
                                  },
                        );
                      },
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _confirm({required Set<int> existingEntryIds}) async {
    final toAdd =
        _selectedIds.where((id) => !existingEntryIds.contains(id)).toList();
    if (toAdd.isEmpty) {
      if (mounted) {
        OmaoToast.show(context, '所选音频已在合集中', isSuccess: false);
      }
      return;
    }

    final service = ref.read(collectionServiceProvider);
    await service.addEntriesToCollection(toAdd, widget.collectionId);
    ref.invalidate(collectionsProvider);
    if (mounted) {
      OmaoToast.show(context, '已成功添加 ${toAdd.length} 条音频');
      Navigator.of(context).pop(true);
    }
  }
}

class _SelectableEntryTile extends StatelessWidget {
  const _SelectableEntryTile({
    required this.entry,
    required this.isSelected,
    required this.isDisabled,
    this.onTap,
  });

  final AudioEntry entry;
  final bool isSelected;
  final bool isDisabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final opacity = isDisabled ? 0.45 : 1.0;

    return Opacity(
      opacity: opacity,
      child: ListTile(
        leading: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 48,
              child: Center(
                child: _SelectionIndicator(
                  isSelected: isSelected,
                  isDisabled: isDisabled,
                ),
              ),
            ),
            const SizedBox(width: 8),
            _buildCover(theme),
          ],
        ),
        title: Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          entry.artist ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        onTap: onTap,
      ),
    );
  }

  Widget _buildCover(ThemeData theme) {
    if (entry.coverPath != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.file(
          File(entry.coverPath!),
          width: 48,
          height: 48,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _placeholderCover(theme),
        ),
      );
    }
    return _placeholderCover(theme);
  }

  Widget _placeholderCover(ThemeData theme) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.asset(
        'assets/figma/player/default_cover.png',
        width: 48,
        height: 48,
        fit: BoxFit.cover,
      ),
    );
  }
}

class _SelectionIndicator extends StatelessWidget {
  const _SelectionIndicator({
    required this.isSelected,
    required this.isDisabled,
  });

  final bool isSelected;
  final bool isDisabled;

  @override
  Widget build(BuildContext context) {
    final assetPath =
        isDisabled
            ? AppIcons.circleAdded
            : (isSelected ? AppIcons.circleCheck : AppIcons.circleUnchecked);
    return AppIcons.asset(assetPath, width: 24, height: 24);
  }
}
