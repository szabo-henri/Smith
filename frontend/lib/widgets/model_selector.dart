import 'package:flutter/material.dart';

import '../models/model_key.dart';

/// Always-visible control for choosing which model powers the next message.
/// The choice is purely client-side and persists until changed manually.
class ModelSelector extends StatelessWidget {
  const ModelSelector({super.key, required this.selected, required this.onChanged});

  final ModelKey selected;
  final ValueChanged<ModelKey> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<ModelKey>(
      segments: [
        for (final key in ModelKey.values)
          ButtonSegment(value: key, label: Text(key.displayName), tooltip: key.modelLabel),
      ],
      selected: {selected},
      onSelectionChanged: (selection) => onChanged(selection.first),
    );
  }
}
