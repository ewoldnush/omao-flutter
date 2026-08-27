import 'package:flutter/material.dart';

import '../../../../../core/theme/app_colors.dart';
import '../../../application/models/import_cover_match.dart';
import '../../../application/providers/import_providers.dart';
import 'import_cover_icons.dart';
import 'import_shared_widgets.dart';

/// 封面匹配音频选择及搜索页面
class ImportSelectMediaView extends StatelessWidget {
  const ImportSelectMediaView({
    super.key,
    required this.state,
    required this.coverId,
    required this.searchQuery,
    required this.onToggle,
    required this.onConfirm,
  });

  final ImportState state;
  final String coverId;
  final String searchQuery;
  final ValueChanged<int> onToggle;
  final VoidCallback onConfirm;

  List<ImportCoverMatchEntry> _filteredEntries() {
    final query = searchQuery.trim();
    if (query.isEmpty) {
      return state.importedEntries;
    }
    return state.importedEntries
        .where((entry) => entry.title.contains(query))
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final selectedIds = state.selectedEntryIdsForCover(coverId);
    final entries = _filteredEntries();

    return Column(
      key: ValueKey('cover-media-$coverId'),
      children: [
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            itemCount: entries.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final entry = entries[index];
              final claimedElsewhere = state.isEntryClaimedByOtherCover(
                entry.entryId,
                coverId,
              );
              final selected = selectedIds.contains(entry.entryId);

              return ImportCoverMediaTile(
                title: entry.title,
                artist: entry.displayArtist,
                entryId: entry.entryId,
                claimedElsewhere: claimedElsewhere,
                selected: selected,
                onTap:
                    claimedElsewhere ? null : () => onToggle(entry.entryId),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          child: ImportGradientButton(
            label: '确定并返回上一级',
            semanticsIdentifier: 'resonance.import.cover-media.confirm',
            onPressed: onConfirm,
          ),
        ),
      ],
    );
  }
}

class ImportCoverMediaTile extends StatelessWidget {
  const ImportCoverMediaTile({
    super.key,
    required this.title,
    required this.artist,
    required this.entryId,
    required this.claimedElsewhere,
    required this.selected,
    this.onTap,
  });

  final String title;
  final String artist;
  final int entryId;
  final bool claimedElsewhere;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textColor =
        claimedElsewhere ? AppColors.textHint : AppColors.textPrimary;
    final subtitleColor =
        claimedElsewhere ? AppColors.textHint : AppColors.textSecondary;

    final iconAsset =
        claimedElsewhere
            ? ImportCoverIcons.selected
            : selected
            ? ImportCoverIcons.select
            : ImportCoverIcons.selectNo;

    final label =
        claimedElsewhere
            ? '已被其他封面匹配，$title'
            : selected
            ? '已选中，$title，$artist'
            : '$title，$artist';

    return Semantics(
      button: true,
      enabled: onTap != null,
      checked: selected,
      label: label,
      identifier: 'resonance.import.cover-media.item.$entryId',
      child: ExcludeSemantics(
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              child: Row(
                children: [
                  Image.asset(iconAsset, width: 24, height: 24),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: textColor,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: subtitleColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
