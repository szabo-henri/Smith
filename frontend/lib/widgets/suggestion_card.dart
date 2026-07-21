import 'package:flutter/material.dart';

import '../models/model_key.dart';

/// Shown after a `{"type": "suggestion", ...}` frame arrives. Purely
/// informative: the model only switches if the user taps "Passer à …" —
/// dismissing or ignoring it changes nothing.
class SuggestionCard extends StatelessWidget {
  const SuggestionCard({
    super.key,
    required this.suggestedModel,
    required this.reason,
    required this.onAccept,
    required this.onDismiss,
  });

  final ModelKey suggestedModel;
  final String reason;
  final VoidCallback onAccept;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: colorScheme.tertiaryContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: colorScheme.tertiary),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.psychology_outlined, color: colorScheme.onTertiaryContainer),
                const SizedBox(width: 8),
                Expanded(child: Text(reason)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: onDismiss, child: const Text('Ignorer')),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: onAccept,
                  child: Text('Passer à ${suggestedModel.modelLabel}'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
