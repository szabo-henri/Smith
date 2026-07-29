import 'package:flutter/material.dart';

import '../../models/memory_models.dart';
import '../../theme/memory_theme.dart';

/// Current visualization of the knowledge graph: a flat, compact,
/// tabular list of entities. Deliberately isolated in its own file with a
/// narrow interface (just the entity list in, nothing about how the panel
/// fetched it) so a future graph visualization can replace *only* this
/// widget's implementation — [MemoryPanel] wouldn't need to change, only
/// which widget it places in that slot.
class EntityListView extends StatelessWidget {
  const EntityListView({super.key, required this.entities});

  final List<MemoryEntity> entities;

  @override
  Widget build(BuildContext context) {
    if (entities.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Center(
          child: Text('Aucune entité pour le moment.', style: MemoryTheme.textTheme.bodySmall),
        ),
      );
    }

    return Column(
      children: [
        for (final entity in entities) _EntityRow(entity: entity),
      ],
    );
  }
}

class _EntityRow extends StatelessWidget {
  const _EntityRow({required this.entity});

  final MemoryEntity entity;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              entity.name,
              style: MemoryTheme.textTheme.bodyMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 12),
          Text(
            entity.type,
            style: MemoryTheme.textTheme.labelSmall?.copyWith(fontFamily: 'monospace'),
          ),
        ],
      ),
    );
  }
}
